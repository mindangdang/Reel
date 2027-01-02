import SwiftUI

// 신청 한 건과, 팀 자리가 신청을 어떻게 보는지 (2026-12-25 새 기획).
// 서버 규칙은 민준님 저장소 docs/migration/product-policy-delta/p0-b/13-sprint1-api-handoff.md의 4절(Application / Consent / Reservation)과 같다:
//   팀원 한 사람이 신청하면 그 사람은 동의한 것이고, 나머지 세 사람이 각자 동의해야 한다. 여러 팀에 신청할 수 있다(동시에 10곳까지).
//   우리 팀에서 누가 동의했는지는 보이지만, 상대 팀은 두 사람을 묶어서만 보인다. 끝난 까닭(거절·만료·취소)은 말해 주지 않는다.
//   네 명이 모두 동의하면 자리를 잠시 잡아 두고, 정해진 때까지 한 사람에 1만 원을 맡겨야 약속이 확정된다. 그 전에는 "확정"이라고 하지 않는다.
//   약속을 고치면 진행 중인 신청은 바뀐 내용으로 네 명이 다시 동의해야 한다.

struct TeamApplication: Identifiable, Equatable {
    enum Direction { case sent, received }
    enum State {
        /// 동의를 모으는 중
        case consenting
        /// 네 명이 모두 동의했다. 기한 안에 한 사람에 1만 원씩 맡기면 확정된다.
        case paying
        /// 이어지지 않았다. 까닭은 서버가 말해 주지 않는다.
        case ended
    }

    /// 동시에 보낼 수 있는 신청의 수
    static let limit = 10

    let id: String
    var direction: Direction
    /// 상대 팀
    var other: CandidateTeam
    /// 만남 조건: 두 약속이 겹치는 시간, 지역, 같이 할 것. 동의는 이 내용에 하는 것이다.
    var terms: TeamPlan
    var sentAt = Date.now
    /// 동의를 받는 기한. 네 명이 모두 동의한 뒤에는 1만 원을 맡기는 기한이다.
    var deadline: Date
    var mine = false
    var mate = false
    /// 상대 팀 두 사람이 모두 동의했는지
    var theirs = false
    var state = State.consenting
    /// 약속이 바뀌어 다시 동의를 받는 중인지
    var needsAgain = false

    /// 내가 답할 차례다.
    var needsMe: Bool { state == .consenting && !mine }
}

/// 올린 약속이 없는 팀이 그렇게 된 까닭
enum TeamIdle: Equatable {
    /// 약속을 내렸다. 팀원이 내렸으면 그 사람의 이름, 내가 내렸으면 nil.
    case closed(by: String?)
    /// 약속한 시간이 지났다.
    case expired
    /// 만남을 마쳤거나 방이 닫혔다.
    case met
}

extension TeamSlot {
    /// 첫 약속은 호스트가 정하니, 초대받은 팀원은 그동안 기다린다.
    var waitsForHost: Bool { inviter != nil && !isHost && plan == nil && idle == nil && match.room == nil }
    /// 이 팀이 지금 약속을 올릴 수 있는지: 팀이 됐고, 올린 약속도 열린 방도 없다.
    var canPost: Bool { inviter != nil && ending == nil && match.room == nil && plan == nil && !waitsForHost }
    /// 약속이 공개돼 있어서 다른 팀을 둘러보고, 신청하고, 신청을 받을 수 있다.
    var isPublic: Bool { inviter != nil && ending == nil && match.room == nil && plan != nil && approval == .published }

    /// 네 명이 모두 동의해서 1만 원을 맡길 차례인 신청
    var agreed: TeamApplication? { isPublic ? applications.first { $0.state == .paying } : nil }

    /// 화면에 보여 줄 신청들. 내가 답할 것부터, 끝난 것, 답을 기다리는 것의 차례다.
    /// 끝난 신청은 내가 동의했던 것만 한 번 알려 준다. 내가 동의한 적 없는 신청이 사라진 것은 알릴 일이 아니다.
    /// 약속을 고쳐 팀원의 확인을 기다리는 동안에는 보이지 않는다: 바뀐 내용이 정해져야 다시 동의할 수 있다.
    var openApplications: [TeamApplication] {
        guard isPublic else { return [] }
        func rank(_ one: TeamApplication) -> Int { one.needsMe ? 0 : one.state == .ended ? 1 : 2 }
        return applications.filter(isOpen)
            .sorted { (rank($0), $1.sentAt) < (rank($1), $0.sentAt) }
    }

    /// 진행 중이거나, 끝났는데 내가 아직 그 말을 못 본 신청
    private func isOpen(_ one: TeamApplication) -> Bool { one.state != .ended || one.mine && !seenEnds.contains(one.id) }

    /// 이 상대 팀과 오간 신청. 끝난 것도 그 말을 볼 때까지는 있는 것으로 친다: 둘러보기의 단추가 말없이 "신청하기"로 돌아가지 않게.
    func application(with team: String) -> TeamApplication? {
        guard isPublic else { return nil }
        let all = applications.filter { $0.other.id == team && isOpen($0) }
        return all.first { $0.state != .ended } ?? all.first
    }

    /// 지금 보내 둔 신청의 수
    var sentCount: Int { applications.filter { $0.direction == .sent && $0.state != .ended }.count }

    /// 신청들을 한마디로. 메인의 신청 줄과 팀 바꾸기 메뉴가 함께 쓴다. 보여 줄 신청이 없으면 nil이다.
    var applicationNews: (team: CandidateTeam, text: String, needsMe: Bool)? {
        let all = openApplications
        guard let first = all.first else { return nil }
        let name = first.other.name, mateName = inviter?.name ?? tr("팀원")
        let asking = all.filter(\.needsMe)
        if asking.count > 1 {
            // 모두 새로 들어온 신청이면 팀 이름을, 섞여 있으면 수만 말한다.
            let isAllNew = asking.allSatisfy { $0.direction == .received && !$0.needsAgain }
            return (first.other, isAllNew ? tr("\(name) 팀 외 \(asking.count - 1)팀이 신청했어요") : tr("답할 신청이 \(asking.count)개 있어요"), true)
        }
        if first.needsMe {
            if first.needsAgain { return (first.other, tr("바뀐 약속을 확인해 주세요"), true) }
            return (first.other, first.direction == .received ? tr("\(name) 팀이 신청했어요") : tr("\(mateName) 님이 \(name) 팀에 신청했어요"), true)
        }
        if first.state == .ended { return (first.other, tr("\(name) 팀과는 이어지지 않았어요"), false) }
        // 상대 팀들은 모두 동의했고 우리 팀원만 남았으면 그렇게 말한다.
        if all.count > 1, !all.allSatisfy(\.theirs) { return (first.other, tr("\(all.filter { !$0.theirs }.count)팀의 답을 기다려요"), false) }
        return (first.other, first.theirs ? tr("\(mateName) 님의 동의를 기다려요") : tr("\(name) 팀의 답을 기다려요"), false)
    }
}
