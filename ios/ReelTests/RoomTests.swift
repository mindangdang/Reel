import XCTest
@testable import Reel

/// 매칭 뒤의 방(보내기함, 뭐 할지 고르기, 맡긴 크레딧)과 팀 프로필, 알림함이 약속대로 움직이는지 시험한다.
@MainActor
final class RoomTests: XCTestCase {
    /// 방이 열린 팀 하나가 있는 앱 상태. 시연 서비스는 기다리지 않는다.
    private func makeStore() throws -> (store: AppStore, room: String, demo: DemoMeetService) {
        let store = AppStore()
        let demo = try XCTUnwrap(store.meet as? DemoMeetService)
        demo.pace = 0
        store.inviter = User(id: "friend", name: "지우", age: 24, gender: .other, colorIndex: 6)
        store.team = TeamProfile(name: "하늘지우")
        let room = DemoMeetService.room(with: DemoMeetService.openTeams(matching: TeamPlan(day: TeamPlan.choices()[3], activities: [.meal], place: .anywhere))[0])
        demo.adopt(room)
        store.match = MatchProgress(room: room)
        return (store, room.id, demo)
    }

    /// 뒤에서 하는 일이 끝나 조건이 맞을 때까지 기다린다.
    private func wait(for what: String, line: UInt = #line, until isDone: () -> Bool) async {
        for _ in 0..<500 where !isDone() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(isDone(), what, line: line)
    }

    // MARK: 출시 빌드용 서비스는 전부 막는다

    func testUnconnectedMeetServiceFailsClosed() async {
        let service = UnconnectedMeetService()
        let calls: [(String, () async throws -> Void)] = [
            ("약속 올리기", { try await service.postPlan(TeamPlan(), team: "t") }),
            ("약속 확인하기", { try await service.approvePlan(TeamPlan(), team: "t") }),
            ("약속 내리기", { try await service.closePlan(team: "t") }),
            ("둘러보기", { _ = try await service.matchingTeams(team: "t", activities: [], next: nil) }),
            ("신청하기", { _ = try await service.apply(to: "o", team: "t", terms: TeamPlan()) }),
            ("요즘 인기", { _ = try await service.popularActivities() }),
            ("신청에 답하기", { _ = try await service.answer("a", team: "t", agrees: true, terms: TeamPlan()) }),
            ("신청 거두기", { try await service.withdraw("a", team: "t") }),
            ("신청 목록", { _ = try await service.nextApplications(team: "t", known: []) }),
            ("1만 원 맡기기", { _ = try await service.payDeposit("a", team: "t") }),
            ("팀원이 바꾼 일", { _ = try await service.nextTeamChange(team: "t") }),
            ("글 보내기", { _ = try await service.send("안녕하세요", id: "1", room: "r") }),
            ("사진 보내기", { _ = try await service.send(.photo(UIImage()), id: "2", room: "r") }),
            ("새 말 받기", { _ = try await service.nextMessage(room: "r", known: []) }),
            ("오늘의 일상", { _ = try await service.postMoment(UIImage(), room: "r") }),
            ("뭐 할지 고르기", { _ = try await service.pickActivities(["산책"], room: "r") }),
            ("체크인", { _ = try await service.checkIn(room: "r", latitude: nil, longitude: nil) }),
            ("약속 소식", { _ = try await service.nextPlanChange(room: "r") }),
            ("신고", { try await service.report(person: "p", reason: .rude, detail: "") }),
            ("차단", { try await service.block(person: "p") }),
            ("차단 풀기", { try await service.unblock(person: "p") }),
            ("방 나가기", { try await service.leaveRoom("r") }),
            ("팀 프로필 고치기", { try await service.updateTeam(TeamEdit(from: TeamProfile(), to: TeamProfile(name: "하늘지우")), team: "t") }),
            ("팀 그만두기", { try await service.leaveTeam("t") }),
            ("또 만나요", { try await service.setWantsAgain(true, room: "r") }),
            ("자기소개 짓기", { _ = try await service.draftBio(answers: ["커피"]) }),
            ("알림함", { _ = try await service.notices() }),
            ("알림 읽음", { try await service.markNoticesRead(["n"]) })
        ]
        for (name, call) in calls {
            do {
                try await call()
                XCTFail("\(name): 연결 전에는 성공하면 안 된다")
            } catch {
                XCTAssertEqual(error as? OnboardingFailure, .notConnected, name)
            }
        }
    }

    // MARK: 보내기함

    func testMessagesArriveInTheOrderTheyWereSent() async throws {
        let (store, room, _) = try makeStore()
        let outbox = store.outbox(for: room)
        for text in ["하나", "둘", "셋"] { outbox.post([.text(text)]) }
        XCTAssertEqual(outbox.items.count, 3, "누르는 순간 대화에 놓인다")
        await wait(for: "모두 보낸다") { outbox.items.isEmpty }
        XCTAssertEqual(store.room(room)?.messages.map(\.text), ["하나", "둘", "셋"])
    }

    func testFailedMessageStaysUntilItIsSentAgain() async throws {
        let (store, room, demo) = try makeStore()
        let outbox = store.outbox(for: room)
        demo.forced = .failed
        outbox.post([.text("안녕하세요")])
        await wait(for: "보내지 못한 말이 남는다") { outbox.items.first?.hasFailed == true }
        XCTAssertEqual(store.room(room)?.messages.count, 0, "가지 않은 말은 방의 말이 되지 않는다")
        outbox.retry(try XCTUnwrap(outbox.items.first?.id))
        await wait(for: "다시 보낸다") { outbox.items.isEmpty }
        XCTAssertEqual(store.room(room)?.messages.map(\.text), ["안녕하세요"], "다시 보내도 한 번만 붙는다")
    }

    /// 보내는 사이 홈에서 다른 팀을 열어도 그 방의 대화에 붙는다.
    func testMessageLandsInItsOwnRoomWhileAnotherTeamIsOpen() async throws {
        let (store, room, _) = try makeStore()
        store.outbox(for: room).post([.text("안녕하세요")])
        XCTAssertTrue(store.addTeam())
        await wait(for: "보낸 방에 붙는다") { store.room(room)?.messages.count == 1 }
        XCTAssertNil(store.match.room, "새로 연 팀에는 방이 없다")
    }

    /// 방에서 나가면 올리던 말도, 줄 서 있던 말도 가지 않는다.
    func testLeavingStopsMessagesOnTheirWay() async throws {
        let (store, room, demo) = try makeStore()
        demo.pace = 1
        let outbox = store.outbox(for: room)
        for text in ["하나", "둘"] { outbox.post([.text(text)]) }
        store.closeOutbox(of: room)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(store.room(room)?.messages.count, 0)
        XCTAssertTrue(outbox.items.allSatisfy(\.hasFailed))
    }

    func testClosedRoomSendsNothing() async throws {
        let (store, room, _) = try makeStore()
        store.updateRoom(room) { $0.closed = .otherLeft }
        let outbox = store.outbox(for: room)
        outbox.post([.text("안녕하세요")])
        await wait(for: "보내지 못한다") { outbox.items.first?.hasFailed == true }
        XCTAssertEqual(store.room(room)?.messages.count, 0)
    }

    // MARK: 뭐 할지

    /// 네 명이 다 고르면 가장 많이 고른 것으로 정해진다. 새로 적은 것은 보기에 더해진다.
    func testTheMostPickedActivityWinsOnceEveryoneHasPicked() async throws {
        let (store, room, _) = try makeStore()
        var plan = try await store.meet.pickActivities(["노래방"], room: room)
        XCTAssertTrue(plan.options.contains("노래방"), "적은 것이 보기에 더해진다")
        XCTAssertNil(plan.activity, "다 고르기 전에는 정해지지 않는다")
        for _ in 0..<3 { plan = try await store.meet.nextPlanChange(room: room) }
        XCTAssertEqual(plan.picks.count, 4)
        XCTAssertEqual(plan.activity, "노래방")
        plan = try await store.meet.pickActivities([], room: room)
        XCTAssertNil(plan.activity, "한 사람이 모두 끄면 다시 고르는 중이 된다")
    }

    // MARK: 크레딧

    /// 예전 앱에서 맡겨 둔 크레딧은 한 번만 돌려준다. 새 기획에서는 크레딧을 새로 맡기지 않는다.
    func testHeldCreditsAreReturnedOnce() throws {
        let store = try makeStore().store
        let before = store.credits
        store.edit(slot: store.activeID) { $0.heldCredits = MeetPlan.deposit }
        XCTAssertTrue(store.releaseCredits(of: store.activeID))
        XCTAssertEqual(store.heldCredits, 0)
        XCTAssertFalse(store.releaseCredits(of: store.activeID), "두 번 돌려받지 않는다")
        XCTAssertEqual(store.credits, before + MeetPlan.deposit)
    }

    /// 취소하면 이틀 전까지 모두, 하루 전까지 절반, 그 뒤에는 돌려받지 못한다. 이미 도착했으면 언제든 모두 돌려받는다(2026-12-20 합의).
    func testRefundFollowsTheTimeLeft() {
        var plan = MeetPlan(day: Calendar.current.startOfDay(for: .now), place: "성동구", options: [])
        func refund(hoursBefore hours: Double) -> Int { plan.refund(at: plan.date.addingTimeInterval(-hours * 3_600)) }
        XCTAssertEqual(refund(hoursBefore: 48), MeetPlan.deposit)
        XCTAssertEqual(refund(hoursBefore: 47.9), MeetPlan.deposit / 2)
        XCTAssertEqual(refund(hoursBefore: 24), MeetPlan.deposit / 2)
        XCTAssertEqual(refund(hoursBefore: 23.9), 0)
        XCTAssertEqual(refund(hoursBefore: -5), 0)
        plan.checkedIn = [MeetRoom.me]
        XCTAssertEqual(refund(hoursBefore: -5), MeetPlan.deposit)
    }

    /// 팀을 그만둬도 이미 열린 방은 남는다(R2 Q3). 방이 없으면 자리가 없어지고 맡긴 크레딧을 돌려받는다.
    func testLeavingATeamKeepsItsOpenRoom() throws {
        let (store, room, _) = try makeStore()
        store.edit(slot: store.activeID) { $0.heldCredits = MeetPlan.deposit }
        let id = store.activeID, left = store.credits
        store.leftTeam(id: id)
        XCTAssertEqual(store.ending?.reason, .selfLeft)
        XCTAssertNotNil(store.room(room))
        XCTAssertEqual(store.credits, left, "약속이 남아 있으니 아직 돌려받지 않는다")
        store.match.room = nil
        store.leftTeam(id: id)
        XCTAssertFalse(store.slots.contains { $0.id == id })
        XCTAssertEqual(store.credits, left + MeetPlan.deposit)
    }

    // MARK: 팀 프로필

    /// 저장하는 사이 다른 팀을 열어도 고치던 팀만 바뀐다.
    func testEditingATeamChangesOnlyThatTeam() throws {
        let store = try makeStore().store
        let first = store.activeID
        XCTAssertTrue(store.addTeam())
        store.team = TeamProfile(name: "주말 러닝")
        store.updateTeam(id: first, TeamEdit(from: store.slots[0].team ?? TeamProfile(), to: TeamProfile(name: "새 이름", photo: DemoFace.day)))
        XCTAssertEqual(store.slots.map(\.team?.name), ["새 이름", "주말 러닝"])
        XCTAssertNotNil(store.slots[0].team?.photo)
        XCTAssertNil(store.team?.photo)
        store.updateTeam(id: UUID(), TeamEdit(from: TeamProfile(), to: TeamProfile(name: "없는 팀")))
        XCTAssertEqual(store.slots.map(\.team?.name), ["새 이름", "주말 러닝"], "없어진 팀이면 아무 일도 하지 않는다")
    }

    /// 고친 것만 보내고 적는다. 그 사이 팀원이 바꾼 이름이나 사진을 옛 값으로 덮어쓰지 않는다.
    func testEditingKeepsWhatTheTeammateChanged() {
        let old = TeamProfile(name: "하늘지우")
        let mate = TeamProfile(name: "하늘지우", photo: DemoFace.day)
        let renamed = TeamEdit(from: old, to: TeamProfile(name: "새 이름"))
        XCTAssertEqual(renamed.photo, .same)
        XCTAssertEqual(renamed.applied(to: mate), TeamProfile(name: "새 이름", photo: DemoFace.day))
        let photoOnly = TeamEdit(from: old, to: mate)
        XCTAssertNil(photoOnly.name)
        XCTAssertEqual(photoOnly.applied(to: TeamProfile(name: "팀원이 지은 이름")), TeamProfile(name: "팀원이 지은 이름", photo: DemoFace.day))
        XCTAssertEqual(TeamEdit(from: mate, to: old).photo, .removed)
        XCTAssertNil(TeamEdit(from: mate, to: old).applied(to: mate).photo)
    }

    func testOnlyNamedAndLivingTeamsCanBeEdited() {
        var slot = TeamSlot()
        XCTAssertNil(slot.editableTeam, "아직 이름을 짓기 전")
        slot.team = TeamProfile(name: "하늘지우")
        XCTAssertEqual(slot.editableTeam?.name, "하늘지우")
        slot.ending = TeamEnding(reason: .teamLeft, name: "지우")
        XCTAssertNil(slot.editableTeam, "끝난 팀")
    }

    // MARK: 알림함

    func testNoticesFindTheirTeamAndStayRead() {
        let store = AppStore()
        let id = store.activeID
        store.mergeNotices([ReelNotice(id: "a", kind: .matched, date: .now, target: id.uuidString)])
        XCTAssertEqual(store.notices.first?.slot, id, "서버가 알려 준 팀과 잇는다")
        XCTAssertEqual(store.unreadNotices, 1)
        store.markNoticesRead()
        store.mergeNotices([ReelNotice(id: "a", kind: .matched, date: .now), ReelNotice(id: "b", kind: .planPublished, date: .now.addingTimeInterval(60))])
        XCTAssertEqual(store.notices.map(\.id), ["b", "a"], "새것이 위에 온다")
        XCTAssertEqual(store.unreadNotices, 1, "이미 읽은 알림은 읽은 채로 둔다")
        XCTAssertEqual(store.notices.last?.slot, id, "이어 둔 팀을 잃지 않는다")
    }
}
