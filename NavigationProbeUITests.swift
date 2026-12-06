import XCTest

final class NavigationProbeUITests: XCTestCase {
    private func start(tint: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--interaction-check"] + (tint ? ["--anchored"] : [])
        app.launch()
        return app
    }

    private func record(_ title: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = title
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func addButton(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["Add"]
    }

    func testRecordsNativePlusPress() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait

        for tinted in [false, true] {
            let mode = tinted ? "circle" : "system"
            let app = start(tint: tinted)
            let add = addButton(app)
            XCTAssertTrue(add.waitForExistence(timeout: 20), app.debugDescription)
            XCTAssertTrue(add.isHittable)
            record("\(mode)-before")

            // simctl records continuously because XCTest returns from press only
            // after lifting the touch. These attachments are just baseline markers.
            XCTContext.runActivity(named: "\(mode): hold Plus for 1.2 seconds") { _ in
                add.press(forDuration: 1.2)
            }
            let dialog = app.alerts["Add"]
            if dialog.exists {
                dialog.buttons["Close"].tap()
                XCTAssertTrue(dialog.waitForNonExistence(timeout: 8))
            }
            record("\(mode)-after-hold")

            XCTContext.runActivity(named: "\(mode): tap Plus") { _ in
                add.tap()
            }
            XCTAssertTrue(dialog.waitForExistence(timeout: 8))
            dialog.buttons["Close"].tap()
            XCTAssertTrue(dialog.waitForNonExistence(timeout: 8))
            record("\(mode)-after-tap")
            app.terminate()
        }
    }

    func testNativeTabsAndPlusModal() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = start(tint: true)
        let first = app.buttons["One"]
        XCTAssertTrue(first.waitForExistence(timeout: 20), app.debugDescription)
        first.tap()
        XCTAssertTrue(app.staticTexts["One • Row 2"].waitForExistence(timeout: 8))
        let fourth = app.buttons["Four"]
        fourth.tap()
        XCTAssertTrue(app.staticTexts["Four • Row 2"].waitForExistence(timeout: 8))
        XCTAssertTrue(fourth.isSelected)
        let add = addButton(app)
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        XCTAssertTrue(add.isHittable)
        record("portrait-selected")
        add.tap()
        let dialog = app.alerts["Add"]
        XCTAssertTrue(dialog.waitForExistence(timeout: 8))
        let field = dialog.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("Test")
        XCTAssertEqual(field.value as? String, "Test")
        print("UIKIT_SOFTWARE_KEYBOARD_VISIBLE \(app.keyboards.firstMatch.exists)")
        record("plus-dialog-and-input")
        dialog.buttons["Close"].tap()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 8))
        XCTAssertTrue(fourth.isSelected, "Plus should not switch tabs")
        XCTAssertTrue(add.isHittable)
        add.tap()
        XCTAssertTrue(dialog.waitForExistence(timeout: 8), "Plus must be tappable again")
        dialog.buttons["Close"].tap()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 8))
        record("returned-from-plus")
    }

    func testLandscapeKeepsApplesHitFrame() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let reference = start(tint: false)
        XCTAssertTrue(addButton(reference).waitForExistence(timeout: 20), reference.debugDescription)
        let frame = addButton(reference).frame
        let window = reference.windows.firstMatch.frame
        XCTAssertGreaterThan(window.width, window.height)
        record("landscape-native-reference")
        reference.terminate()
        let candidate = start(tint: true)
        let add = addButton(candidate)
        XCTAssertTrue(add.waitForExistence(timeout: 20), candidate.debugDescription)
        let changed = add.frame
        XCTAssertTrue(candidate.windows.firstMatch.frame.contains(changed))
        for (lhs, rhs) in zip([frame.minX, frame.minY, frame.width, frame.height],
                              [changed.minX, changed.minY, changed.width, changed.height]) {
            XCTAssertEqual(lhs, rhs, accuracy: 1)
        }
        XCTAssertTrue(add.isHittable)
        record("landscape-approved")
        add.tap()
        XCTAssertTrue(candidate.alerts["Add"].waitForExistence(timeout: 8))
    }
}
