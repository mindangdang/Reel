import Foundation

// 올리는 약속의 값 (2026-12-25 새 기획). 친구와 이미 잡은 약속에서, 다른 팀과 같이 놀 시간만 올린다.
// 서버 규칙은 민준님 저장소 docs/migration/product-policy-delta/p0-b/13-sprint1-api-handoff.md의 2절(Plan)과 같다:
//   할 것은 정해진 12가지에서 1~5개, 시간은 60분 이상, 지역은 구·시·군 하나이거나 "어디든", 상대 팀의 성별 구성은 고르지 않아도 된다.
//   올린 사람과 팀원이 모두 확인해야 다른 팀에게 보이고, 고치면 둘 다 다시 확인할 때까지 보이지 않는다.

/// 같이 할 것. 서버에 정해 둔 목록이라 직접 적을 수 없다. rawValue가 서버의 활동 코드다.
enum MeetActivity: String, CaseIterable, Identifiable {
    case meal, coffee, drinks, culture, walk, running, picnic, boardgame, photo, performance, exercise, exhibition

    var id: String { rawValue }
    var title: String {
        switch self {
        case .meal: tr("식사")
        case .coffee: tr("카페")
        case .drinks: tr("술자리")
        case .culture: tr("문화생활")
        case .walk: tr("산책")
        case .running: tr("러닝")
        case .picnic: tr("피크닉")
        case .boardgame: tr("보드게임")
        case .photo: tr("활동: 사진 찍기") // 카메라 단추의 "사진 찍기"와 다른 나라 말에서 갈린다 (Photos / Take photo)
        case .performance: tr("공연")
        case .exercise: tr("운동")
        case .exhibition: tr("전시")
        }
    }
    var icon: String {
        switch self {
        case .meal: "fork.knife"
        case .coffee: "cup.and.saucer.fill"
        case .drinks: "wineglass.fill"
        case .culture: "theatermasks.fill"
        case .walk: "figure.walk"
        case .running: "figure.run"
        case .picnic: "basket.fill"
        case .boardgame: "dice.fill"
        case .photo: "camera.fill"
        case .performance: "music.mic"
        case .exercise: "dumbbell.fill"
        case .exhibition: "photo.artframe"
        }
    }
}

/// 만날 곳. 정확한 가게는 약속이 확정된 뒤에 정한다.
enum MeetingPlace: Equatable {
    /// 구·시·군 하나(예: "성동구"). 서버는 이 이름만 받는다. 좌표는 지도에 보여 줄 때만 쓴다.
    case area(name: String, latitude: Double?, longitude: Double?)
    case anywhere

    var title: String {
        switch self {
        case .area(let name, _, _): Districts.shown(name)
        case .anywhere: tr("어디든 좋아요")
        }
    }

    /// 이름이 같으면 같은 곳이다. 좌표는 이 휴대폰이 지도에서 찾은 것이라, 늦게 채워지기도 하고 서버가 돌려준 약속에는 없을 수도 있다.
    static func == (one: Self, other: Self) -> Bool {
        switch (one, other) {
        case (.area(let name, _, _), .area(let otherName, _, _)): name == otherName
        case (.anywhere, .anywhere): true
        default: false
        }
    }
}

/// 만나고 싶은 상대 팀의 구성. 하나가 서버의 allowedCompositions 하나다.
enum TeamMix: CaseIterable, Identifiable {
    case women, mixed, men

    var id: Self { self }
    var title: String {
        switch self {
        case .women: tr("여자 둘")
        case .mixed: tr("남녀 한 명씩")
        case .men: tr("남자 둘")
        }
    }
}

/// 올린 약속을 두 사람이 다 확인했는지. 서버의 공개 상태를 이 휴대폰에서 본 것이다.
enum PlanApproval {
    /// 나는 확인했고 팀원의 확인을 기다린다.
    case waitsForMate
    /// 팀원이 올렸거나 고쳐서, 내가 확인할 차례다.
    case needsMe
    /// 둘 다 확인해서 다른 팀에게 보인다.
    case published
}

struct TeamPlan: Equatable {
    /// 만나는 날(기기 시간대의 그날 0시). 아직 고르지 않았으면 nil이다.
    var day: Date?
    /// 같이 놀기 시작하는 시각. 그날 0시부터 센 분이다.
    var start = 18 * 60
    /// 같이 노는 길이(분)
    var length = 3 * 60
    var activities: [MeetActivity] = []
    /// 아직 고르지 않았으면 nil이다.
    var place: MeetingPlace?
    /// 만나고 싶은 팀의 구성. 비어 있으면 상관없다는 뜻이다.
    var mixes: Set<TeamMix> = []

    /// 고를 수 있는 날 수(오늘부터)와 할 것의 수
    static let dayCount = 14
    static let activityLimit = 5
    /// 시각은 30분마다 고르고, 한 번에 1시간부터 12시간까지 올린다.
    static let step = 30
    static let times = Array(stride(from: 0, to: 24 * 60, by: step))
    static let lengths = Array(stride(from: 60, through: 12 * 60, by: step))

    static func choices() -> [Date] {
        let today = Calendar.current.startOfDay(for: .now)
        return (0..<dayCount).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }

    /// 그날 시작할 수 있는 시각들. 오늘이면 이미 지난 시각은 빠진다.
    static func starts(on day: Date) -> [Int] {
        times.filter { date($0, after: day) > .now }
    }

    /// 그날 0시부터 센 분을 시각으로. 1440을 넘으면 다음 날이다.
    static func date(_ minute: Int, after day: Date) -> Date {
        let calendar = Calendar.current
        let that = calendar.date(byAdding: .day, value: minute / 1_440, to: day) ?? day
        return calendar.date(bySettingHour: minute % 1_440 / 60, minute: minute % 60, second: 0, of: that) ?? that
    }

    var startsAt: Date? { day.map { Self.date(start, after: $0) } }
    var endsAt: Date? { day.map { Self.date(start + length, after: $0) } }
    /// 시작 시각이 지났다. 이런 약속은 새로 공개할 수 없다.
    var hasStarted: Bool { startsAt.map { $0 <= .now } ?? false }

    /// 고른 날에 없는 시각이면(오늘로 바꿨는데 이미 지났으면) 그 뒤로 고를 수 있는 가장 이른 시각으로 옮긴다.
    mutating func settle() {
        guard let day else { return }
        let starts = Self.starts(on: day)
        if !starts.contains(start), let next = starts.first(where: { $0 >= start }) ?? starts.last { start = next }
    }

    // MARK: 화면에 보이는 말

    /// "12월 27일 (일)"
    var dayText: String? { day?.formatted(.dateTime.month().day().weekday(.abbreviated)) }
    /// "오후 6:00~9:00". 끝이 자정이거나 그 뒤면 "오후 9:00~다음 날 오전 1:00"
    var timeText: String? { text(from: .dateTime.hour().minute(), sameDay: .interval.hour().minute()) }
    /// "12월 27일 (일) 오후 6:00~9:00"
    var whenText: String? {
        text(from: .dateTime.month().day().weekday(.abbreviated).hour().minute(), sameDay: .interval.month().day().weekday(.abbreviated).hour().minute())
    }

    /// 자정부터는 날짜를 두 번 적는 대신 끝 시각에 "다음 날"을 붙인다.
    private func text(from: Date.FormatStyle, sameDay: Date.IntervalFormatStyle) -> String? {
        guard let startsAt, let endsAt, startsAt < endsAt else { return nil }
        guard start + length >= 1_440 else { return (startsAt..<endsAt).formatted(sameDay) }
        return tr("\(startsAt.formatted(from))~다음 날 \(endsAt.formatted(date: .omitted, time: .shortened))")
    }

    var mixText: String {
        mixes.isEmpty ? tr("어떤 팀이든 좋아요") : TeamMix.allCases.filter(mixes.contains).map(\.title).dotted()
    }

    /// 한눈에 줄인 말들: 언제, 뭐 하고, 어디서. 상대 팀을 골랐으면 그것까지.
    var summary: [String] {
        var items: [String] = []
        if let whenText { items.append(whenText) }
        if let first = activities.first {
            items.append(activities.count > 1 ? tr("\(first.title) 외 \(activities.count - 1)개") : first.title)
        }
        if let place { items.append(place.title) }
        if !mixes.isEmpty { items.append(mixText) }
        return items
    }

    /// 어디서, 뭐 하고. 만남 조건의 둘째 줄이다.
    var whereAndWhat: String { ([place?.title].compactMap { $0 } + activities.map(\.title)).dotted() }

    // MARK: 다른 팀의 약속과 견주기

    /// 이 약속으로 저 약속에 신청하면 정해지는 만남 조건. 함께 있을 수 있는 시간이 1시간이 안 되거나 지역이 다르면 nil이다.
    /// 규칙은 서버의 termsPreview와 같다: 시간은 겹치는 만큼, 지역은 같은 곳(한쪽이 어디든 좋으면 다른 쪽 지역), 할 것은 겹치는 것(없으면 신청한 쪽의 것).
    func overlap(with other: TeamPlan) -> TeamPlan? {
        guard let startsAt, let endsAt, let otherStart = other.startsAt, let otherEnd = other.endsAt, let place, let otherPlace = other.place else { return nil }
        guard place == otherPlace || place == .anywhere || otherPlace == .anywhere else { return nil }
        let from = max(startsAt, otherStart), minutes = Int(min(endsAt, otherEnd).timeIntervalSince(from) / 60)
        guard minutes >= 60 else { return nil }
        let day = Calendar.current.startOfDay(for: from), clock = Calendar.current.dateComponents([.hour, .minute], from: from)
        let shared = activities.filter(other.activities.contains)
        return TeamPlan(day: day, start: (clock.hour ?? 0) * 60 + (clock.minute ?? 0), length: minutes,
                        activities: shared.isEmpty ? activities : shared, place: place == .anywhere ? otherPlace : place)
    }
}
