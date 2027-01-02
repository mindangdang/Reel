import CoreLocation
import XCTest
@testable import Reel

/// 넷이서 할 것의 목록과, 직접 적은 것·자세한 놀거리가 섞인 약속
final class PlayCatalogTests: XCTestCase {
    private var ids: [String] { PlayCatalog.all.flatMap(\.items) }

    func testEveryPlayHasAKindAndAName() {
        XCTAssertGreaterThan(ids.count, 200)
        XCTAssertEqual(Set(ids).count, ids.count, "같은 놀거리가 두 번 들어 있다")
        for id in ids {
            let play = MeetActivity(play: id)
            XCTAssertNotNil(play?.kind, id)
            XCTAssertNotEqual(play?.title, id, "\(id)의 이름이 없다")
        }
        XCTAssertEqual(Set(ids.compactMap { MeetActivity(play: $0)?.title }).count, ids.count, "이름이 겹치는 놀거리가 있다")
        for section in PlayCatalog.all { XCTAssertNotEqual(section.label, "cat." + section.id) }
    }

    /// 읽어야 뜻이 통하는 큰 글자(동네, 할 것, 만날 팀, 같이 가는 친구)는 늘 화면의 말로 쓴다. 분위기를 내는 낱말만 우리말 화면에서도 영어다.
    func testBigWordsThatInformStayInTheScreenLanguage() throws {
        try XCTSkipUnless(BigWords.isEnglish)
        let isKorean = AppLanguage.shared.isKorean
        XCTAssertEqual(MeetActivity.coffee.bigWord, isKorean ? "카페" : MeetActivity.coffee.title.folding(options: .diacriticInsensitive, locale: nil))
        XCTAssertEqual(MeetActivity(typed: "연날리기").bigWord, "연날리기", "직접 적은 것은 적힌 그대로 선다")
        XCTAssertEqual(bigLabel("누구나"), isKorean ? "누구나" : "ANYONE")
        XCTAssertEqual("지우".withFriend, isKorean ? "지우랑" : "WITH 지우")
        XCTAssertEqual("소담".withFriend, isKorean ? "소담이랑" : "WITH 소담")
        XCTAssertEqual(poster("골라줘요"), "PICK")
        XCTAssertEqual(TeamPlan(start: 18 * 60).bigHour, isKorean ? "6시" : "6PM")
        XCTAssertEqual(TeamPlan(start: 11 * 60 + 30).bigHour, isKorean ? "11시반" : "11:30AM")
        XCTAssertEqual(TeamPlan(start: 24 * 60).bigHour, isKorean ? "12시" : "12AM")
    }

    func testServerCodesAreAllReachable() {
        for activity in MeetActivity.allCases {
            XCTAssertTrue(ids.contains(activity.rawValue))
            XCTAssertEqual(MeetActivity(play: activity.rawValue), activity)
        }
        XCTAssertNil(MeetActivity(rawValue: "tteokbokki"), "서버 코드가 아닌 이름은 서버 값으로 읽지 않는다")
    }

    func testTypedActivityKeepsItsWords() {
        let typed = MeetActivity(typed: "한강에서 연날리기")
        XCTAssertEqual(typed.title, "한강에서 연날리기")
        XCTAssertNil(typed.broad)
        XCTAssertNotEqual(typed, MeetActivity(typed: "연날리기"))
    }

    func testOverlapPrefersTheSameThenTheSameKind() throws {
        func plan(_ activities: [MeetActivity]) -> TeamPlan { TeamPlan(day: TeamPlan.choices()[3], activities: activities, place: .anywhere) }
        let tteokbokki = try XCTUnwrap(MeetActivity(play: "tteokbokki")), kite = MeetActivity(typed: "연날리기")
        XCTAssertEqual(plan([.meal, .coffee]).overlap(with: plan([.coffee]))?.activities, [.coffee])
        XCTAssertEqual(plan([kite, tteokbokki]).overlap(with: plan([.meal]))?.activities, [tteokbokki])
        XCTAssertEqual(plan([kite]).overlap(with: plan([.meal]))?.activities, [kite])
    }

    func testSeoulDistrictsHaveASpotAwayFromEachOther() throws {
        for name in RegionStepView.seoulDistricts { XCTAssertNotNil(Districts.spot(name), name) }
        // 지도에 적은 이름을 눌러 고르므로, 이름끼리 너무 가까이 있으면 안 된다.
        let all = RegionStepView.seoulDistricts.compactMap(Districts.spot).map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        for (i, a) in all.enumerated() { for b in all[(i + 1)...] { XCTAssertGreaterThan(a.distance(from: b), 2_500) } }
        XCTAssertNil(Districts.spot("분당구"))
    }
}
