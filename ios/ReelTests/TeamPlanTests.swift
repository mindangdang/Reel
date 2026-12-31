import XCTest
@testable import Reel

/// 올리는 약속의 값과 동네 이름이 서버 규칙에 맞게 만들어지는지 시험한다.
@MainActor
final class TeamPlanTests: XCTestCase {
    /// 서버의 활동 코드 열두 가지와 같아야 한다. 이름이 바뀌면 서버가 약속을 받지 않는다.
    func testActivityCodesMatchTheServerCatalogue() {
        XCTAssertEqual(MeetActivity.allCases.map(\.rawValue).sorted(),
                       ["boardgame", "coffee", "culture", "drinks", "exercise", "exhibition", "meal", "performance", "photo", "picnic", "running", "walk"])
        XCTAssertEqual(Set(MeetActivity.allCases.map(\.title)).count, MeetActivity.allCases.count, "보이는 이름이 겹치지 않는다")
    }

    func testDaysStayInsideTheNextTwoWeeks() {
        let days = TeamPlan.choices(), today = Calendar.current.startOfDay(for: .now)
        XCTAssertEqual(days.count, TeamPlan.dayCount)
        XCTAssertEqual(days.first, today)
        XCTAssertTrue(days.allSatisfy { $0 == Calendar.current.startOfDay(for: $0) }, "날은 하루의 시작으로 맞춘다")
        XCTAssertTrue(TeamPlan.starts(on: today).allSatisfy { TeamPlan.date($0, after: today) > .now }, "오늘은 이미 지난 시각을 고를 수 없다")
        XCTAssertEqual(TeamPlan.starts(on: days[1]), TeamPlan.times)
    }

    // MARK: 날짜 넘기기 (의견 물어보기)

    /// 방장이 날짜를 넘기면 날은 비고, 시간대만 우리가 정한다.
    func testAskedDaysReplaceTheDay() {
        let days = TeamPlan.choices()
        var plan = TeamPlan(day: days[3], start: 18 * 60, length: 180)
        XCTAssertFalse(plan.asksDay)
        (plan.day, plan.openDays) = (nil, [days[2], days[5]])
        XCTAssertTrue(plan.asksDay && plan.hasWhen)
        XCTAssertFalse(plan.hasStarted, "고를 날이 남아 있으면 지난 약속이 아니다")
        XCTAssertEqual(plan.daysLeft, [days[2], days[5]], "이른 날부터 보여 준다")
        XCTAssertNotNil(plan.timeText, "날짜를 넘겨도 시간대는 보인다")
        let picked = plan.on(days[5])
        XCTAssertEqual(picked.day, days[5])
        XCTAssertFalse(picked.asksDay, "날을 고르면 여느 약속과 같다")
        XCTAssertEqual(picked.start, 18 * 60)
    }

    /// 지난 날은 고를 수 없고, 고를 날이 남지 않으면 지난 약속이다.
    func testAskedDaysDropThePast() throws {
        let days = TeamPlan.choices(), past = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: days[0]))
        var plan = TeamPlan(start: 18 * 60, length: 180)
        plan.openDays = [past]
        XCTAssertTrue(plan.hasStarted)
        plan.openDays = [past, days[4]]
        plan.settle()
        XCTAssertEqual(plan.openDays, [days[4]])
        XCTAssertFalse(plan.hasStarted)
    }

    /// 날짜를 맡은 팀원은 맡긴 날 가운데 하루로만 정할 수 있고, 다른 것은 바꿀 수 없다.
    func testMatePicksOneOfTheOpenDays() {
        let days = TeamPlan.choices()
        let place = MeetingPlace.area(name: "성동구", latitude: nil, longitude: nil)
        var plan = TeamPlan(start: 18 * 60, length: 180, activities: [.meal], place: place)
        plan.openDays = [days[2], days[5]]
        XCTAssertTrue(plan.matches(plan.on(days[5])))
        XCTAssertFalse(plan.matches(plan.on(days[4])), "방장이 뺀 날은 고를 수 없다")
        XCTAssertFalse(plan.matches(plan), "고르지 않으면 정해진 것이 아니다")
        var later = plan.on(days[5])
        later.start = 19 * 60
        XCTAssertFalse(plan.matches(later), "시간은 방장이 정한 그대로다")

        // 고른 뒤에도 공개하기 전까지는 다시 고를 수 있게 맡긴 날들이 남아 있다.
        plan.day = days[2]
        XCTAssertFalse(plan.asksDay)
        XCTAssertTrue(plan.matches(plan.on(days[2])))
        XCTAssertFalse(plan.matches(plan.on(days[5])))
    }

    /// 날짜를 맡긴 약속은 다른 팀의 약속과 견줄 수 없다. 팀원이 고른 뒤에 공개된다.
    func testAskedPlanWaitsForTheMate() throws {
        let days = TeamPlan.choices()
        let place = MeetingPlace.area(name: "성동구", latitude: nil, longitude: nil)
        let other = TeamPlan(day: days[5], start: 18 * 60, length: 180, activities: [.meal], place: place)
        var plan = TeamPlan(start: 18 * 60, length: 180, activities: [.meal], place: place)
        plan.openDays = [days[2], days[5]]
        XCTAssertNil(plan.overlap(with: other))

        let store = AppStore(), id = store.activeID
        store.edit(slot: id) { slot in
            slot.inviter = User(id: "friend", name: "지우", age: 24, gender: .other, colorIndex: 6)
            slot.team = TeamProfile(name: "하늘지우")
        }
        store.post(plan, of: id)
        store.publish(plan.on(days[4]), of: id)
        XCTAssertEqual(store.slot(id)?.approval, .waitsForMate, "맡기지 않은 날로는 공개되지 않는다")
        store.publish(plan.on(days[5]), of: id)
        let posted = try XCTUnwrap(store.slot(id))
        XCTAssertEqual(posted.approval, .published)
        XCTAssertEqual(posted.plan, plan.on(days[5]))
        XCTAssertNotNil(posted.plan?.overlap(with: other))
    }

    /// 날짜를 맡은 팀원은 날부터 고르고, 고르면 약속을 확인하는 화면으로 간다.
    func testMateSeesTheDayQuestionFirst() {
        let days = TeamPlan.choices()
        var plan = TeamPlan(start: 18 * 60, length: 180, activities: [.meal], place: .anywhere)
        plan.openDays = [days[2], days[5]]
        var slot = TeamSlot(inviter: User(id: "friend", name: "지우", age: 24, gender: .other, colorIndex: 6), isHost: false, plan: plan, approval: .needsMe)
        XCTAssertEqual(slot.stage, .picks)
        slot.plan?.day = days[5]
        XCTAssertEqual(slot.stage, .review)
    }

    func testPlanEndsAfterItsLength() throws {
        let day = TeamPlan.choices()[3]
        let plan = TeamPlan(day: day, start: 23 * 60, length: 120)
        XCTAssertEqual(try XCTUnwrap(plan.endsAt).timeIntervalSince(try XCTUnwrap(plan.startsAt)), 7_200)
        XCTAssertFalse(plan.hasStarted)
        XCTAssertGreaterThanOrEqual(TeamPlan.lengths.min() ?? 0, 60, "서버는 60분부터 받는다")
    }

    /// 다른 나라 말 화면에서 로마자로 적어도 서버에는 늘 한국어 이름이 간다.
    func testLatinDistrictNamesTurnIntoKorean() {
        XCTAssertEqual(Districts.stored("Mapo-gu"), "마포구")
        XCTAssertEqual(Districts.stored("mapo gu"), "마포구")
        XCTAssertEqual(Districts.stored("마포구"), "마포구")
        XCTAssertEqual(Districts.stored("Mapo"), "Mapo", "다 적기 전에는 바꾸지 않는다")
        XCTAssertEqual(Districts.stored("Sejong-si"), "세종시")
        XCTAssertEqual(Districts.seoul(startingWith: "gang"), ["강북구", "강서구", "강남구", "강동구"])
        XCTAssertEqual(Districts.seoul(startingWith: "강"), ["강북구", "강서구", "강남구", "강동구"])
        for name in Districts.all {
            let roman = Districts.roman(name)
            XCTAssertNotNil(roman, "로마자 이름이 없다: \(name)")
            if name != "세종특별자치시" { XCTAssertEqual(Districts.stored(roman ?? ""), name) }
        }
    }

    // MARK: 큰 글자로 줄인 날짜

    /// 오전과 오후, 요일과 달이 줄인 뒤에도 서로 다르게 읽혀야 한다.
    func testShortWhenStaysUnambiguousInEveryLanguage() throws {
        let calendar = Calendar.current
        func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour, minute: minute)))
        }
        // 2027년 1월 3일은 일요일이다.
        let sunday = try at(1, 3, 18)
        XCTAssertEqual(sunday.bigWhen(in: Locale(identifier: "ko_KR")), "일요일6시")
        XCTAssertEqual(sunday.bigWhen(in: Locale(identifier: "en_US")), "SUN6PM")
        XCTAssertEqual(try at(1, 3, 11, 30).bigWhen(in: Locale(identifier: "en_US")), "SUN11:30AM")
        XCTAssertEqual(try at(1, 3, 23, 30).bigWhen(in: Locale(identifier: "en_US")), "SUN11:30PM")
        XCTAssertEqual(sunday.bigWhen(in: Locale(identifier: "ja_JP")), "日18時")
        XCTAssertEqual(sunday.bigWhen(in: Locale(identifier: "vi_VN")), "CN18H")
        for id in ["ko_KR", "en_US", "en_GB", "ja_JP", "zh_CN", "zh_TW", "de_DE", "es_ES", "fr_FR", "th_TH", "vi_VN"] {
            let locale = Locale(identifier: id)
            XCTAssertEqual(Set(try (3...9).map { try at(1, $0, 18).bigWhen(in: locale) }).count, 7, "요일이 겹친다: \(id)")
            XCTAssertEqual(Set(try (1...12).map { try at($0, 5, 18).bigDay(in: locale) }).count, 12, "달이 겹친다: \(id)")
        }
    }

    func testShortDayNamesTheMonth() throws {
        let day = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2027, month: 12, day: 28)))
        XCTAssertEqual(day.bigDay(in: Locale(identifier: "ko_KR")), "12월28일")
        XCTAssertEqual(day.bigDay(in: Locale(identifier: "en_US")), "DEC28")
        XCTAssertEqual(day.bigDay(in: Locale(identifier: "ja_JP")), "12月28日")
        XCTAssertEqual(day.bigDay(in: Locale(identifier: "vi_VN")), "28/12")
    }

    /// 뒤로 갔다 와도 만든 카드는 다시 만들지 않고, 앞 단계를 다시 지나오면 새로 만든다.
    func testCardIsRebuiltOnlyAfterPassingEarlierSteps() {
        // 단계가 바뀔 때마다 적던 내용이 저장되므로, 앱의 저장 공간을 더럽히지 않게 따로 만든 곳을 쓴다.
        let name = "card-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = OnboardingModel(service: UnconnectedOnboardingService(), defaults: defaults)
        model.hasConsented = true
        model.path = [.extras]
        model.advance(from: .extras)
        XCTAssertEqual(model.path.last, .done)
        XCTAssertFalse(model.isCardMade)
        model.isCardMade = true
        model.advance(from: .done)
        XCTAssertEqual(model.path.last, .friend)
        model.path.removeLast()
        XCTAssertTrue(model.isCardMade, "친구 초대에서 돌아오면 그대로다")
        model.path.removeLast()
        model.advance(from: .extras)
        XCTAssertFalse(model.isCardMade, "앞 단계를 지나오면 새로 만든다")
    }
}
