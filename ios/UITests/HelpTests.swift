// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@MainActor
final class HelpTests: XCTestCase {
    func testHelpFromWelcome() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-test-draft", "-fresh"]
        app.launch()
        let help = app.buttons["Cutkind Help"]
        XCTAssertTrue(help.waitForExistence(timeout: 40))
        help.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        search.tap()
        search.typeText("duck music\n")
        // The iPad sheet moves as the software keyboard retracts.
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.buttons["help-start"].waitForNonExistence(timeout: 15))
        let result = app.buttons["help-sound"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        result.tap()
        let enlarge = app.buttons["Enlarge screenshot"]
        XCTAssertTrue(enlarge.waitForExistence(timeout: 15))
        for _ in 0..<5 where !enlarge.isHittable { app.swipeUp() }
        enlarge.tap()
        XCTAssertTrue(app.navigationBars["Screenshot"].waitForExistence(timeout: 15))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(enlarge.waitForExistence(timeout: 15))
    }

    // Always capture the local sample, never a user's draft or photo library.
    func testGuideScreenshots() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-test-draft", "-fresh"]
        app.launch()
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "guide-" + name
            shot.lifetime = .keepAlways
            add(shot)
        }
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 30))
        app.buttons["sample"].tap()
        XCTAssertTrue(app.staticTexts["selection"].waitForExistence(timeout: 240))
        let video = app.descendants(matching: .any)["Video timeline"].firstMatch
        video.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        capture("editor")
        for name in ["Trim", "Captions", "Graphics", "Color"] {
            app.buttons[name].tap()
            XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 15))
            if name == "Color" {
                XCTAssertTrue(app.progressIndicators.firstMatch.waitForNonExistence(timeout: 30))
            }
            capture(name.lowercased())
            app.buttons["Cancel"].tap()
        }
        app.buttons["Rhythm and templates"].tap()
        XCTAssertTrue(app.buttons["Speed & freeze"].waitForExistence(timeout: 15))
        capture("rhythm")
        app.buttons["Speed & freeze"].tap()
        app.buttons["Cancel"].tap()
        app.buttons["Project menu"].tap()
        app.buttons["Cutkind Help"].tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 20))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertEqual(app.staticTexts["selection"].label, "Clip 1 of 2")
        // EditorTests.testShareExport already captures the finished movie sheet.
    }
}
