// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@MainActor
final class RhythmUITests: XCTestCase {
    func testFreezeMarkersAndTemplates() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-test-draft", "-fresh"]
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 30))
        app.buttons["sample"].tap()
        let menu = app.buttons["Rhythm and templates"]
        XCTAssertTrue(menu.waitForExistence(timeout: 240))
        menu.tap()
        app.buttons["Speed & freeze"].tap()
        app.buttons["freezeFrame"].tap()
        app.buttons["Apply"].tap()
        let duration = app.staticTexts["duration"]
        XCTAssertTrue(duration.wait(for: \.label, toEqual: "00:07.00", timeout: 30))
        app.buttons["Undo"].tap()
        XCTAssertTrue(duration.wait(for: \.label, toEqual: "00:06.00", timeout: 30))
        menu.tap()
        app.buttons["Add beats"].tap()
        app.buttons["Apply"].tap()
        menu.tap()
        app.buttons["Split at nearest marker"].tap()
        XCTAssertTrue(app.staticTexts["selection"].wait(for: \.label, toEqual: "Clip 2 of 3", timeout: 30))
        menu.tap()
        app.buttons["Title styles"].tap()
        let title = app.descendants(matching: .any)["titleText"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        title.tap()
        title.typeText("Cutkind")
        app.buttons["Apply"].tap()
        menu.tap()
        app.buttons["Adjustment layers"].tap()
        let effect = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Effect'")).firstMatch
        XCTAssertTrue(effect.waitForExistence(timeout: 10))
        effect.tap()
        let sepia = app.buttons["Sepia"]
        XCTAssertTrue(sepia.waitForExistence(timeout: 5))
        let menuImage = XCTAttachment(screenshot: app.screenshot())
        menuImage.name = "Adjustment effect menu"
        menuImage.lifetime = .keepAlways
        add(menuImage)
        sepia.tap()
        let selected = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Effect' AND (value == 'Sepia' OR label CONTAINS 'Sepia')")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        app.buttons["Apply"].tap()
        menu.tap()
        app.buttons["Title styles"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        XCTAssertEqual(title.value as? String, "Cutkind")
    }
}
