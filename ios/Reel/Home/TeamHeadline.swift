import SwiftUI

// 팀 자리(TeamSlot) 하나를 말하는 법: 부르는 이름, 지금 어디까지 왔는지 한마디, 이 자리에서 할 수 있는 일.
// 왼쪽 위 얼굴의 메뉴(FaceButton), "나" 화면의 내 팀, 알림함(NoticesView), 앱을 켤 때 먼저 열 팀을 고르는 일(AppStore.openFirstTeam)이 함께 쓴다.

/// 이 팀이 지금 어디까지 왔는지
struct TeamHeadline {
    var text: String
    /// 내가 해야 넘어가는 일이 있다.
    var needsMe = false
}

extension TeamSlot {
    /// 이 자리를 부르는 이름: 팀 이름, 없으면 팀원 이름, 받은 초대면 초대한 친구 이름, 그것도 없으면 "새 팀".
    var title: String {
        if let ending {
            switch ending.reason {
            case .inviteClosed, .inviteCancelled, .inviteExpired: return tr("\(ending.name) 님의 초대")
            case .sentExpired: return tr("보낸 초대")
            case .teamLeft, .selfLeft: break
            }
        }
        if let name = team?.name, !name.isEmpty { return name }
        if let mate = inviter, !mate.name.isEmpty { return tr("\(mate.name) 님과의 팀") }
        if let invite = pendingInvite ?? acceptedInvite { return tr("\(invite.name) 님의 초대") }
        return tr("새 팀")
    }

    var headline: TeamHeadline {
        if let ending, isFinished { return TeamHeadline(text: ending.rowStatus) }
        if pendingInvite != nil { return TeamHeadline(text: tr("함께할지 답해 주세요"), needsMe: true) }
        guard let mate = inviter else { return beforeTeam }
        if let room = match.room {
            if match.isNew { return TeamHeadline(text: tr("\(room.other.name) 팀과 매칭됐어요"), needsMe: true) }
            // 만남을 마쳤거나 약속한 날이 지났으면 방을 정리할 일이 남아 있다.
            return TeamHeadline(text: room.shortStatus, needsMe: room.closed == nil && (room.awaitsMe || [.done, .missedDay].contains(room.planStep)))
        }
        if plan != nil, approval == .needsMe { return TeamHeadline(text: reviewText, needsMe: true) }
        if let agreed { return TeamHeadline(text: tr("\(agreed.other.name) 팀과 네 명이 모두 동의했어요"), needsMe: true) }
        if let news = applicationNews { return TeamHeadline(text: news.text, needsMe: news.needsMe) }
        if plan != nil { return TeamHeadline(text: approval == .published ? tr("약속이 공개 중이에요") : plan?.asksDay == true ? tr("\(mate.name) 님이 날짜를 고르고 있어요") : tr("\(mate.name) 님의 확인을 기다려요")) }
        if idle != nil { return TeamHeadline(text: tr("새 약속을 올려 주세요"), needsMe: true) }
        // 첫 약속은 초대한 사람이 올린다. 초대받은 팀원은 기다렸다가 확인한다.
        if !isHost, sawTeamMade { return TeamHeadline(text: tr("\(mate.name) 님이 약속을 정하고 있어요")) }
        return TeamHeadline(text: team == nil ? tr("\(mate.name) 님과 팀이 됐어요") : tr("약속을 올릴 차례예요"), needsMe: true)
    }

    /// 팀원이 올리거나 고친 약속을 내가 확인할 차례일 때의 말. 확인하는 화면의 제목이기도 하다.
    var reviewText: String {
        let name = inviter?.name ?? ""
        if plan?.asksDay == true { return tr("\(name) 님이 날짜를 맡겼어요") }
        return isRevised ? tr("\(name) 님이 약속을 고쳤어요") : tr("\(name) 님이 약속을 올렸어요")
    }

    /// 아직 팀원이 없는 자리
    private var beforeTeam: TeamHeadline {
        if let invite = acceptedInvite { return TeamHeadline(text: tr("\(invite.name) 님의 선택을 기다려요")) }
        let accepted = invited.filter(\.hasAccepted), waiting = invited.filter { !$0.hasAccepted && !$0.hasDeclined }
        if let first = accepted.first {
            return TeamHeadline(text: accepted.count > 1 ? tr("누구랑 팀 할까요?") : tr("\(first.name) 님이 수락했어요!"), needsMe: true)
        }
        if let first = waiting.first {
            return TeamHeadline(text: waiting.count > 1 ? tr("친구들 답장을 기다려요!") : tr("\(first.name) 님 답장을 기다려요!"))
        }
        return TeamHeadline(text: invited.isEmpty ? tr("누구랑 나갈까요?") : tr("다른 친구를 초대해 볼까요?"), needsMe: true)
    }

    /// 이 자리에서 할 수 있는 일. 팀이 끝났어도 방이 남은 자리는 없다: 팀은 이미 끝났고, 방에서 나가는 일은 방 안에서 한다.
    var rowAction: TeamRowAction? {
        if ending != nil { return isFinished ? .remove : nil }
        if pendingInvite != nil { return .decline }
        if inviter != nil { return .leave }
        if acceptedInvite != nil { return .withdraw }
        return invited.isEmpty ? .remove : .cancelInvites
    }
}

extension TeamSlot {
    /// 이 자리를 나타내는 동그라미에 넣을 팀 사진. 팀을 그만뒀어도 방이 남아 있으면 그대로 보여 준다: 같은 약속이 다른 팀처럼 보이지 않게 한다.
    var shownPhoto: UIImage? { isFinished ? nil : team?.photo }

    /// 이 자리를 나타내는 동그라미에 들어갈 얼굴들: 팀이면 나와 팀원, 아직 팀이 아니면 초대를 주고받은 친구, 빈 자리면 나.
    func faces(me: User) -> [UIImage?] {
        if let mate = inviter { return [me.photo, mate.photo] }
        if let invite = pendingInvite ?? acceptedInvite { return [invite.photo] }
        if let ending { return [ending.photo] }
        return [(invited.first { $0.hasAccepted } ?? invited.first { !$0.hasDeclined } ?? invited.first).map(\.photo) ?? me.photo]
    }
}

extension [TeamSlot] {
    /// 내 팀들을 늘어놓는 차례: 진행 중인 팀 다음에 끝난 자리. 팀이 끝났어도 방이 남은 자리는 진행 중이다.
    var inOrder: [TeamSlot] { filter { !$0.isFinished } + filter(\.isFinished) }
}

/// "나" 화면의 내 팀에서 할 수 있는 일. 자리 상태마다 하나다 (2026-12-22, 민준님 R2 Q2-B·Q3).
enum TeamRowAction {
    /// 팀 그만두기(팀이 끝난다)
    case leave
    /// 내가 보낸 초대를 모두 취소하기(아직 팀이 되기 전)
    case cancelInvites
    /// 받은 초대에 한 수락을 취소하기(팀이 되기 전)
    case withdraw
    /// 받은 초대를 거절하기
    case decline
    /// 끝난 자리나 빈 자리를 지우기
    case remove

    var title: String {
        switch self {
        case .leave: tr("팀 그만두기")
        case .cancelInvites: tr("초대 취소하기")
        case .withdraw: tr("수락 취소하기")
        case .decline: tr("초대 거절하기")
        case .remove: tr("지우기")
        }
    }

    /// 확인 창의 빨간 단추
    var confirmTitle: String {
        switch self {
        case .leave: tr("그만두기")
        case .decline: tr("거절하기")
        default: title
        }
    }

    func question(for slot: TeamSlot) -> String {
        switch self {
        case .leave: tr("이 팀을 그만둘까요?")
        case .cancelInvites: tr("보낸 초대를 취소할까요?")
        case .withdraw: tr("수락을 취소할까요?")
        case .decline: tr("\(slot.pendingInvite?.name ?? "") 님의 초대를 거절할까요?")
        case .remove: ""
        }
    }

    /// 무엇이 바뀌는지 미리 알려 준다 (민준님 R2 Q2-B·Q3: 팀이 끝나도 이미 열린 방과 정한 약속은 그대로다).
    func message(for slot: TeamSlot) -> String {
        switch self {
        case .leave: tr("팀원에게도 알려요. 되돌릴 수 없지만, 이미 열린 방과 정한 약속은 그대로 남아요.")
        case .cancelInvites: tr("아직 답하지 않은 친구는 초대를 열 수 없게 되고, 수락한 친구에게도 초대가 끝났다고 알려요.")
        case .withdraw: tr("\(slot.acceptedInvite?.name ?? "") 님의 팀원 후보에서 빠져요. 다시 함께하려면 새 초대를 받아야 해요.")
        case .decline: tr("\(slot.pendingInvite?.name ?? "") 님에게 이번엔 어렵다고 전해요. 다시 함께하려면 새 초대를 받아야 해요.")
        case .remove: ""
        }
    }

    var failure: String {
        switch self {
        case .leave: tr("그만두지 못했어요. 다시 눌러 주세요.")
        case .cancelInvites: tr("초대를 취소하지 못했어요. 다시 눌러 주세요.")
        case .withdraw: tr("수락을 취소하지 못했어요. 다시 눌러 주세요.")
        case .decline, .remove: tr("답을 보내지 못했어요. 다시 눌러 주세요.")
        }
    }
}
