import XCTest

final class IconComparisonUITests: XCTestCase {
    @MainActor
    func testNativeIconRoundTrip() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app.launch()
        XCTAssertTrue(app.staticTexts["iconAvailability"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["iconAvailability"].label, "Supported")
        XCTAssertEqual(app.staticTexts["activeIcon"].label, "Primary",
                       "Run on an erased or newly created simulator, not an already selected alternate.")
        capture("01-initial-primary")
        try switchIcon(app, home, button: "iconAlternate", expected: "ProbeAlternate", stage: "02-alternate")
        XCUIDevice.shared.press(.home)
        capture("03-springboard-after-alternate")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["activeIcon"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["activeIcon"].label, "ProbeAlternate")
        try switchIcon(app, home, button: "iconPrimary", expected: "Primary", stage: "04-primary")
        XCUIDevice.shared.press(.home)
        capture("05-springboard-after-primary")
    }

    @MainActor
    private func switchIcon(_ app: XCUIApplication, _ home: XCUIApplication,
                            button: String, expected: String, stage: String) throws {
        app.buttons[button].tap()
        let alert = app.alerts.firstMatch
        let systemAlert = home.alerts.firstMatch
        let result = app.staticTexts["requestResult"]
        let observed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            alert.exists || systemAlert.exists || (result.exists && result.label.hasPrefix("Failure:"))
        }, object: nil)
        let outcome = XCTWaiter.wait(for: [observed], timeout: 12)
        capture(stage + "-before-dismiss")
        let detail = result.exists ? result.label : "No callback"
        XCTAssertEqual(outcome, .completed, "No native confirmation observed; \(detail)")
        let visibleAlert = alert.exists ? alert : systemAlert
        XCTAssertTrue(visibleAlert.exists, "Missing native confirmation; \(detail)")
        let confirmation = visibleAlert.buttons.firstMatch
        XCTAssertTrue(confirmation.exists, "System confirmation has no button")
        confirmation.tap()
        let expectedResult = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            result.exists && (result.label == "Success" || result.label.hasPrefix("Failure:"))
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectedResult], timeout: 10), .completed)
        XCTAssertEqual(result.label, "Success")
        XCTAssertEqual(app.staticTexts["activeIcon"].label, expected)
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
