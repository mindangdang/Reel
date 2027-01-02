import SwiftUI

// 서버가 준 상대 팀과 만남 조건을 우리 카드에 맞게 옮긴다. 서버와 이어진 둘러보기(DiscoveryViews)와 신청 현황(ApplicationViews)이 함께 쓴다.

/// 서버에서 받은 사진을 그림으로 풀어 둔다. 화면을 다시 그릴 때마다 풀지 않게 하고, 서버가 사진을 거두면(바이트가 사라지면) 그림도 바로 버린다.
@MainActor
final class PhotoBook {
    private var made: [UUID: (data: Data, image: UIImage)] = [:]

    func image(_ id: UUID, from data: Data?) -> UIImage? {
        guard let data else { made[id] = nil; return nil }
        if let old = made[id], old.data == data { return old.image }
        made[id] = UIImage(data: data).map { (data, $0) }
        return made[id]?.image
    }

    /// 이 사진들만 남긴다.
    func keep(_ ids: Set<UUID>) { made = made.filter { ids.contains($0.key) } }
}

extension MatchPerson {
    /// 카드에는 첫 사진이 보인다. AI로 만든 사진은 어디에 있든 표시를 붙인다(PP-OD-14-S2).
    fileprivate init(_ member: DiscoveryMember, at index: Int, photo: UIImage?) {
        self.init(id: member.slot ?? "\(index)", name: member.nickname, age: member.age ?? 0, bio: member.intro ?? "",
                  tags: ([member.genderLabel.map { tr(.init($0)) }].compactMap { $0 }) + member.interestLabels.map(InterestCategory.label(for:)),
                  photo: photo, isAIPhoto: member.photos.first?.kind.requiresAILabel == true,
                  hasOtherAIPhoto: member.photos.first?.kind.requiresAILabel != true && member.photos.contains { $0.kind.requiresAILabel }, colorIndex: index)
    }
}

extension CandidateTeam {
    /// 둘러보기에 온 팀
    init(_ card: DiscoveryCard, photo: (UUID) -> UIImage?) {
        self.init(id: card.id.uuidString, name: card.teamName, intro: card.teamIntro ?? "",
                  members: card.members.enumerated().map { MatchPerson($1, at: $0, photo: $1.photos.first.flatMap { photo($0.id) }) },
                  plan: TeamPlan(from: card.startsAt, to: card.endsAt, activities: card.activityTitles, region: card.regionLabel), days: [],
                  activities: TermsSnapshot.titles(card.activityTitles), area: TermsSnapshot.place(card.regionLabel))
    }

    /// 신청이 오간 팀. 서버가 두 사람을 보여 주지 않는 신청이면 사람이 비어 있고, 카드는 엎어 둔다.
    init(_ detail: ApplicationDetail, photo: (UUID) -> UIImage?) {
        let terms = detail.summary.snapshot
        self.init(id: detail.id.uuidString, name: detail.summary.opponentTeamName, intro: "",
                  members: detail.opponentMembers.enumerated().map { MatchPerson($1, at: $0, photo: $1.photos.first.flatMap { photo($0.id) }) },
                  plan: terms.map { TeamPlan($0) }, days: [],
                  activities: terms.map { TermsSnapshot.titles($0.activityTitles) } ?? [], area: terms.map { TermsSnapshot.place($0.regionLabel) } ?? "")
    }
}

extension TeamPlan {
    /// 서버의 시작·끝 시각을 이 휴대폰의 날짜와 분으로 옮긴다. 보여 줄 때만 쓰고 서버에 되돌려 보내지 않는다.
    fileprivate init(from start: Date, to end: Date, activities: [String], region: String) {
        let clock = Calendar.current.dateComponents([.hour, .minute], from: start)
        self.init(day: Calendar.current.startOfDay(for: start), start: (clock.hour ?? 0) * 60 + (clock.minute ?? 0), length: Int(end.timeIntervalSince(start) / 60),
                  activities: activities.map(MeetActivity.init(server:)), place: region == "어디서나" ? .anywhere : .area(name: region, latitude: nil, longitude: nil))
    }

    /// 신청하고 동의하는 조건
    init(_ terms: TermsSnapshot) {
        self.init(from: terms.startsAt, to: terms.endsAt, activities: terms.activityTitles, region: terms.regionLabel)
    }
}

extension MeetActivity {
    /// 서버는 활동을 우리말 이름으로 준다. 앱이 모르는 이름이면 온 그대로 쓴다.
    init(server title: String) { self = TermsSnapshot.activity(title) ?? MeetActivity(typed: title) }
}

// MARK: - 만남 조건

/// 두 약속이 겹치는 만큼의 조건. 신청과 동의는 이 내용에 하는 것이라, 앱이 모르는 활동이 와도 빼지 않고 온 그대로 적는다.
extension TermsSnapshot {
    var whenText: String { PlanFormat.range(startsAt, endsAt) }
    var whereAndWhat: String { ([Self.place(regionLabel)] + Self.titles(activityTitles)).filter { !$0.isEmpty }.dotted() }
    /// 함께 있는 시간이 1시간은 돼야 신청할 수 있다.
    var isLongEnough: Bool { endsAt.timeIntervalSince(startsAt) >= 3600 }

    /// 서버 쪽 코드는 활동을 우리말 이름으로 준다. 앱의 이름(열 개 언어)으로 바꾼다.
    static func activity(_ title: String) -> MeetActivity? {
        PlanCatalog.activities.first { $0.label == title }.flatMap { MeetActivity(rawValue: $0.id) }
    }
    static func titles(_ titles: [String]) -> [String] { titles.map { activity($0)?.title ?? $0 } }
    static func place(_ region: String) -> String { region == "어디서나" ? MeetingPlace.anywhere.title : Districts.shown(region) }
}

extension FormationFailure {
    /// 실패한 까닭을 고른 언어로
    var text: String { tr(.init(userMessage)) }
}

extension FormationHomeStore {
    /// 이 팀에서 나와 함께하는 팀원의 이름
    func mateName(of teamId: UUID?) -> String {
        activeTeams.first { $0.teamId == teamId }?.partnerSummary.nickname ?? tr("팀원")
    }
}
