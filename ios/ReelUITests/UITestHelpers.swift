import XCTest

/// Shared screen-operation helpers for ReelUITests (S4-A).
/// OnboardingSmokeTests keeps its original private helpers; new
/// screen tests use this driver so identifier lookup, hittable
/// waits, screenshots and system-prompt handling stay identical.
///
/// Checkpoint contract for live journeys: when the harness sets
/// REEL_LOCAL_CHECKPOINT_BASE (e.g. http://127.0.0.1:PORT), a test
/// may call `waitCheckpoint("stage-name")`; the harness fixture
/// server answers 200 only after it has performed/verified the
/// fixture-side action for that stage (other users, provider,
/// clock). Without the env var this is a no-op and the harness
/// verifies checkpoints over HTTP after the run instead
/// (run-screen-e2e.sh). Never fake a checkpoint pass: a timeout
/// is a test failure.
struct UITestDriver {
    let app: XCUIApplication

    func pullToRefresh() {
        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: Self.patience))
        let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
        let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        start.press(forDuration: 0.1, thenDragTo: end)
    }

    func enableConsent(_ policy: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.switches["foundation-consent-" + policy]
        guard row.waitForExistence(timeout: Self.patience) else {
            XCTFail("동의 항목이 없다: \(policy)", file: file, line: line)
            return
        }
        // SwiftUI exposes the label and the actual switch as nested elements.
        let control = row.switches.firstMatch
        if row.value as? String == "0" {
            (control.exists ? control : row).tap()
        }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: row)
        XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: 10), .completed,
                       "동의 상태가 바뀌지 않았다: \(policy)", file: file, line: line)
    }
    /// Busy CI machines can take ~10s for one accessibility read;
    /// waits return as soon as the element is ready.
    static let patience: TimeInterval = 30

    func element(id: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: id).firstMatch
    }

    @discardableResult
    func waitExists(id: String, timeout: TimeInterval = UITestDriver.patience,
                    file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(id: id)
        XCTAssertTrue(found.waitForExistence(timeout: timeout),
                      "식별자 요소가 없다: \(id)", file: file, line: line)
        return found
    }

    func tap(id: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = waitExists(id: id, file: file, line: line)
        // An element mid-animation is briefly not hittable;
        // swiping then can scroll a top-of-screen control away.
        // Give it a short chance to settle first, and only
        // scroll when it stays unhittable (below the fold).
        if !target.isHittable {
            let settled = XCTNSPredicateExpectation(
                predicate: NSPredicate(
                    format: "exists == true AND hittable == true"),
                object: target)
            if XCTWaiter().wait(for: [settled], timeout: 5) != .completed {
                app.swipeUp()
            }
        }
        tap(target, id, file: file, line: line)
    }

    func tap(label: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(app.buttons[label].firstMatch, label, file: file, line: line)
    }

    func tap(_ target: XCUIElement, _ name: String,
             file: StaticString = #filePath, line: UInt = #line) {
        // Existence is not enough: wait until actually hittable so
        // animation/occlusion does not eat the tap.
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND hittable == true"),
            object: target)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: Self.patience),
                       .completed, "누를 수 있는 요소가 없다: \(name)",
                       file: file, line: line)
        target.tap()
    }

    func see(_ text: String, timeout: TimeInterval = UITestDriver.patience,
             file: StaticString = #filePath, line: UInt = #line) {
        let found = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: timeout),
                      "글이 보이지 않는다: \(text)", file: file, line: line)
    }

    func type(_ text: String, intoId id: String,
              file: StaticString = #filePath, line: UInt = #line) {
        let field = waitExists(id: id, file: file, line: line)
        field.tap()
        field.typeText(text)
    }

    func type(_ text: String, intoLabel label: String,
              file: StaticString = #filePath, line: UInt = #line) {
        let field = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ OR placeholderValue == %@",
                        label, label)).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: Self.patience),
                      "글칸이 없다: \(label)", file: file, line: line)
        field.tap()
        field.typeText(text)
    }

    /// NavigationStack back button (first button in the top bar).
    func back(file: StaticString = #filePath, line: UInt = #line) {
        tap(app.navigationBars.buttons.element(boundBy: 0), "뒤로",
            file: file, line: line)
    }

    func shot(_ name: String, in testCase: XCTestCase) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        testCase.add(attachment)
    }

    // System permission prompts belong to SpringBoard, not Reel.
    var systemAlert: XCUIElement {
        XCUIApplication(bundleIdentifier: "com.apple.springboard")
            .alerts.firstMatch
    }

    func denySystemPrompt(file: StaticString = #filePath, line: UInt = #line) {
        let alert = systemAlert
        XCTAssertTrue(alert.waitForExistence(timeout: 20),
                      "시스템 권한 창이 나타나야 한다", file: file, line: line)
        let deny = alert.buttons.matching(NSPredicate(
            format: "label IN %@",
            ["Don’t Allow", "Don't Allow", "허용 안 함"])).firstMatch
        XCTAssertTrue(deny.waitForExistence(timeout: 5),
                      "권한 창의 거절 버튼이 없다", file: file, line: line)
        deny.tap()
        let dismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: alert)
        XCTAssertEqual(XCTWaiter().wait(for: [dismissed], timeout: 10),
                       .completed, "권한 창이 닫혀야 한다",
                       file: file, line: line)
    }

    /// See the checkpoint contract in the type documentation.
    func waitCheckpoint(_ stage: String, timeout: TimeInterval = 60,
                        file: StaticString = #filePath, line: UInt = #line) {
        guard let base = ProcessInfo.processInfo
            .environment["REEL_LOCAL_CHECKPOINT_BASE"],
              let url = URL(string: base + "/" + stage) else { return }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            var request = URLRequest(url: url)
            request.timeoutInterval = 5
            let done = DispatchSemaphore(value: 0)
            let box = CheckpointStatusBox()
            URLSession.shared.dataTask(with: request) { _, response, _ in
                box.status = (response as? HTTPURLResponse)?.statusCode ?? 0
                done.signal()
            }.resume()
            _ = done.wait(timeout: .now() + 6)
            if box.status == 200 { return }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTFail("체크포인트 시간 초과: \(stage)", file: file, line: line)
    }
    /// 4-person journey barrier: announce this role's arrival, then
    /// wait until every role arrived and the harness fixture hook +
    /// independent server assertions for the stage passed. A closed
    /// stage (hook failure) fails the test on timeout, never passes.
    func sync(_ stage: String, role: String, timeout: TimeInterval = 300,
              file: StaticString = #filePath, line: UInt = #line) {
        guard let base = ProcessInfo.processInfo
            .environment["REEL_LOCAL_CHECKPOINT_BASE"] else {
            XCTFail("체크포인트 서버가 없다: \(stage)", file: file, line: line)
            return
        }
        if let url = URL(string: base + "/arrive/" + stage + "/" + role) {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 10
            let done = DispatchSemaphore(value: 0)
            URLSession.shared.dataTask(with: request) { _, _, _ in
                done.signal()
            }.resume()
            _ = done.wait(timeout: .now() + 11)
        }
        waitCheckpoint(stage, timeout: timeout, file: file, line: line)
    }

    /// Fixture-created value (e.g. invite link URL) from the harness.
    func fetchValue(_ name: String, timeout: TimeInterval = 60,
                    file: StaticString = #filePath,
                    line: UInt = #line) -> String {
        guard let base = ProcessInfo.processInfo
            .environment["REEL_LOCAL_CHECKPOINT_BASE"],
              let url = URL(string: base + "/value/" + name) else {
            XCTFail("체크포인트 서버가 없다: \(name)", file: file, line: line)
            return ""
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            var request = URLRequest(url: url)
            request.timeoutInterval = 5
            let done = DispatchSemaphore(value: 0)
            let box = CheckpointValueBox()
            URLSession.shared.dataTask(with: request) { data, response, _ in
                if (response as? HTTPURLResponse)?.statusCode == 200,
                   let data {
                    box.value = String(decoding: data, as: UTF8.self)
                }
                done.signal()
            }.resume()
            _ = done.wait(timeout: .now() + 6)
            if let value = box.value, !value.isEmpty { return value }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTFail("fixture 값을 받지 못했다: \(name)", file: file, line: line)
        return ""
    }
}

/// Sendable box for the checkpoint response status, written by the
/// URLSession completion handler and read after the semaphore.
private final class CheckpointStatusBox: @unchecked Sendable {
    var status = 0
}

private final class CheckpointValueBox: @unchecked Sendable {
    var value: String?
}
