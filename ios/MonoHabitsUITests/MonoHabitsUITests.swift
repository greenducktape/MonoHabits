import XCTest

/// End-to-end flows against a local backend (see .github/workflows/ios-ci.yml).
/// Env TEST_API_URL overrides the server (default http://localhost:3000).
final class MonoHabitsUITests: XCTestCase {
    private var server: String { ProcessInfo.processInfo.environment["TEST_API_URL"] ?? "http://localhost:3000" }
    private let email = "demo@example.com", password = "demodemo1"

    override func setUp() { continueAfterFailure = false }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-api_base_url", server, "-AppleLanguages", "(en)"] + extra
        app.launch()
        return app
    }

    private func launchSignedIn() -> XCUIApplication {
        launch(["-debug_email", email, "-debug_password", password, "-debug_tab", "today"])
    }

    private func unique(_ base: String) -> String { "\(base) \(Int(Date().timeIntervalSince1970) % 100000)" }

    /// Creates a habit through the editor and returns its row.
    @discardableResult
    private func createHabit(_ app: XCUIApplication, title: String, avoid: Bool = false, counted: Bool = false) -> XCUIElement {
        app.buttons["Add habit"].tap()
        let field = app.textFields["habitTitle"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(title)
        if avoid { app.buttons["Avoid it"].tap() }
        if counted { app.switches.firstMatch.tap() }
        app.buttons["Create"].tap()
        let row = app.descendants(matching: .any)[title].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), "new habit appears on Today")
        return row
    }

    func testLogIn() {
        let app = launch(["-debug_signed_out", "YES"])
        let mail = app.textFields["field-email"]
        XCTAssertTrue(mail.waitForExistence(timeout: 8))
        mail.tap(); mail.typeText(email)
        let pw = app.secureTextFields["field-password"]
        pw.tap(); pw.typeText(password)
        app.buttons["Log in"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Add habit"].waitForExistence(timeout: 10), "Today shows after logging in")
    }

    func testTickHabit() {
        let app = launchSignedIn()
        let row = createHabit(app, title: unique("Tick"))
        XCTAssertEqual(row.value as? String, "Not done")
        row.tap()
        wait(for: [expectation(for: NSPredicate(format: "value == 'Done'"), evaluatedWith: row)], timeout: 5)
        row.tap()
        wait(for: [expectation(for: NSPredicate(format: "value == 'Not done'"), evaluatedWith: row)], timeout: 5)
    }

    func testNumericHabit() {
        let app = launchSignedIn()
        let row = createHabit(app, title: unique("Pages"), counted: true)
        row.tap()
        let plus = app.buttons["Increase"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        plus.tap(); plus.tap(); plus.tap()
        app.buttons["Save"].tap()
        wait(for: [expectation(for: NSPredicate(format: "value == '3 / 1'"), evaluatedWith: row)], timeout: 5)
    }

    func testAvoidHabitSlip() {
        let app = launchSignedIn()
        let row = createHabit(app, title: unique("Smoking"), avoid: true)
        XCTAssertEqual(row.value as? String, "Clean")
        row.tap()
        wait(for: [expectation(for: NSPredicate(format: "value == 'Slipped'"), evaluatedWith: row)], timeout: 5)
    }

    func testArchiveAndRestore() {
        let app = launchSignedIn()
        let title = unique("Archive me")
        let row = createHabit(app, title: title)
        row.press(forDuration: 0.8)
        app.buttons["Archive"].firstMatch.tap()
        app.buttons["Archive"].firstMatch.tap() // confirm
        wait(for: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: row)], timeout: 8)
        app.buttons["SETTINGS"].tap()
        let restore = app.buttons["Restore"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 8))
    }
}

/// Slow walk through the app for the App Store preview video (recorded by the screenshots
/// workflow). Skipped unless PREVIEW_TOUR=1.
final class PreviewTour: XCTestCase {
    func testTour() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PREVIEW_TOUR"] == "1")
        let app = XCUIApplication()
        let server = ProcessInfo.processInfo.environment["TEST_API_URL"] ?? "http://localhost:3000"
        app.launchArguments = ["-api_base_url", server, "-debug_email", "demo@example.com", "-debug_password", "demodemo1", "-debug_tab", "today"]
        app.launch()
        XCTAssertTrue(app.buttons["Add habit"].waitForExistence(timeout: 15))
        sleep(3)
        // Tick an open habit
        if let open = app.descendants(matching: .any).matching(NSPredicate(format: "value == 'Not done'")).allElementsBoundByIndex.first {
            open.tap(); sleep(2)
        }
        app.buttons["TRENDS"].tap(); sleep(3)
        app.buttons.matching(NSPredicate(format: "label ==[c] 'year'")).firstMatch.tap(); sleep(4)
        app.buttons["WALL"].tap(); sleep(3)
        app.buttons["TODAY"].tap(); sleep(3)
    }
}
