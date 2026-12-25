// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@MainActor
final class EditorTests: XCTestCase {
    func testClipMenu() {
        continueAfterFailure = false
        let app = XCUIApplication()
        func captureMenu(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        app.launchArguments = ["-test-draft", "-fresh"]
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 30))
        app.buttons["sample"].tap()
        let video = app.descendants(matching: .any)["Video timeline"].firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 240))
        video.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).press(forDuration: 1)
        let split = app.buttons["Split track here"]
        XCTAssertTrue(split.waitForExistence(timeout: 8))
        captureMenu("Clip actions")
        split.tap()
        XCTAssertTrue(app.staticTexts["selection"].wait(for: \.label, toEqual: "Clip 3 of 3", timeout: 20))
        video.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.5)).press(forDuration: 1)
        app.buttons["Add transition"].tap()
        XCTAssertTrue(app.buttons["Dip to black"].waitForExistence(timeout: 8))
        captureMenu("Transition submenu")
        app.buttons["Dip to black"].tap()
        XCTAssertTrue(app.staticTexts["duration"].wait(for: \.label, toEqual: "00:05.15", timeout: 20))
    }

    func testMotionGraphics() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-test-draft", "-fresh"]
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 30))
        app.buttons["sample"].tap()
        let graphics = app.buttons["Graphics"]
        XCTAssertTrue(graphics.waitForExistence(timeout: 240))
        graphics.tap()
        let field = app.textFields["graphicText"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
        field.typeText("Maya Chen")
        app.buttons["Apply"].tap()
        XCTAssertTrue(graphics.waitForExistence(timeout: 30))
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["Redo"].waitForExistence(timeout: 15))
        app.buttons["Redo"].tap()
        graphics.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        XCTAssertEqual(field.value as? String, "Maya Chen")
    }

    func testEditCaptions() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-test-draft", "-fresh"]
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 30))
        app.buttons["sample"].tap()
        let captions = app.buttons["Captions"]
        XCTAssertTrue(captions.waitForExistence(timeout: 240))
        captions.tap()
        let field = app.descendants(matching: .any)["captionText"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Morning")
        app.buttons["Apply"].tap()
        XCTAssertTrue(captions.waitForExistence(timeout: 15))
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["Redo"].waitForExistence(timeout: 10))
        app.buttons["Redo"].tap()
        captions.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, "Morning")
        app.buttons["Cancel"].tap()

        // From a gap, fix a line without seeking back or creating a new cue.
        let video = app.descendants(matching: .any)["Video timeline"].firstMatch
        video.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        captions.tap()
        let line = app.descendants(matching: .any)["captionLine-0"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        line.tap()
        line.typeText("s")
        let correction = try XCTUnwrap(line.value as? String)
        XCTAssertEqual(correction.count, "Morning".count + 1)
        app.buttons["Apply"].tap()
        XCTAssertTrue(captions.waitForExistence(timeout: 15))
        captions.tap()
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertEqual(line.value as? String, correction)
        app.buttons["Cancel"].tap()
        app.buttons["Undo"].tap()
        captions.tap()
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertEqual(line.value as? String, "Morning")
    }

    func testProjectSaveBeforeNewEdit() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-test-draft", "-fresh"]
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 30))
        app.buttons["sample"].tap()
        let selection = app.staticTexts["selection"]
        XCTAssertTrue(selection.waitForExistence(timeout: 360))

        // Exercise both paths without creating a document in the tester's Files.
        for startNew in [true, false] {
            app.buttons["Project menu"].tap()
            XCTAssertTrue(app.buttons["Open Project"].exists)
            if startNew {
                app.buttons["New edit"].tap()
                app.buttons["Save to Files and start new edit"].tap()
            } else {
                app.buttons["Save Project to Files"].tap()
            }
            let save = app.buttons["Save"]
            XCTAssertTrue(save.waitForExistence(timeout: 90))
            // Files can expose both a sidebar and a document navigation bar on iPad.
            let options = app.buttons.matching(identifier: "Cancel").allElementsBoundByIndex
            try XCTUnwrap(options.first(where: { $0.isHittable })).tap()
            XCTAssertTrue(save.waitForNonExistence(timeout: 20))
            XCTAssertTrue(selection.waitForExistence(timeout: 15))
            XCTAssertEqual(selection.label, "Clip 1 of 2")
        }
    }

    func testPreviewDragAndPinch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-test-draft", "-fresh"]
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 15))
        app.buttons["sample"].tap()
        let preview = app.buttons["Video preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 360))
        app.buttons["aspect"].tap()
        app.buttons["Landscape 16:9"].tap()
        app.buttons["Fill"].tap()

        func zoom() throws -> Int {
            XCTAssertTrue(preview.waitForExistence(timeout: 10))
            let value = try XCTUnwrap(preview.value as? String)
            return try XCTUnwrap(Int(value.dropLast()))
        }
        func checkPicture(shifted: Bool) throws {
            XCTAssertTrue(preview.waitForExistence(timeout: 15))
            // Replacing an AVPlayerItem can briefly leave the whole layer black.
            let rendered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard let image = preview.screenshot().image.cgImage,
                      let center = try? red(image, x: image.width / 2),
                      let left = try? red(image, x: image.width / 6) else { return false }
                return center > 45 && (shifted ? left < 20 : left > 45)
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [rendered], timeout: 15), .completed)
        }
        func red(_ image: CGImage, x: Int) throws -> UInt8 {
            let patch = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: image.height * 2 / 5,
                                                               width: 12, height: 12)))
            let pixel = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                                 bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            pixel.draw(patch, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return try XCTUnwrap(pixel.data).load(as: UInt8.self)
        }

        XCTAssertEqual(try zoom(), 100)
        try checkPicture(shifted: false)
        let start = preview.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        let end = preview.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.6))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(app.buttons["Play"].exists)
        try checkPicture(shifted: true)
        app.buttons["Undo"].tap()
        try checkPicture(shifted: false)
        app.buttons["Redo"].tap()
        try checkPicture(shifted: true)

        preview.pinch(withScale: 1.7, velocity: 1.5)
        let enlarged = try zoom()
        XCTAssertGreaterThan(enlarged, 120)
        preview.pinch(withScale: 0.5, velocity: -1)
        let reduced = try zoom()
        XCTAssertLessThan(reduced, enlarged - 20)
        app.buttons["Undo"].tap()
        XCTAssertEqual(try zoom(), enlarged)
        app.buttons["Redo"].tap()
        XCTAssertEqual(try zoom(), reduced)
        app.buttons["Next clip"].tap()
        XCTAssertEqual(try zoom(), 100)
        app.terminate()
        app.launchArguments = ["-test-draft"]
        app.launch()
        XCTAssertEqual(try zoom(), reduced)
        app.buttons["Fit"].tap()
        XCTAssertEqual(try zoom(), 100)
        preview.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
    }

    func testBothTimelineRowsScrubTheSameEdit() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-test-draft", "-fresh"]
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 15))
        app.buttons["sample"].tap()
        let selection = app.staticTexts["selection"]
        // The simulator renders and encodes all 180 sample frames before the editor appears.
        XCTAssertTrue(selection.waitForExistence(timeout: 240))
        let video = app.descendants(matching: .any)["Video timeline"]
        let audio = app.descendants(matching: .any)["Audio timeline"]
        XCTAssertTrue(video.isHittable)
        XCTAssertTrue(audio.isHittable)
        XCTAssertGreaterThanOrEqual(audio.frame.minY, video.frame.maxY)
        XCTAssertEqual(audio.frame.minX, video.frame.minX, accuracy: 1)
        XCTAssertEqual(audio.frame.width, video.frame.width, accuracy: 1)
        XCTAssertTrue((audio.value as? String)?.contains("No audio") == true)
        audio.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).tap()
        XCTAssertTrue(selection.wait(for: \.label, toEqual: "Clip 2 of 2", timeout: 8))
        video.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        XCTAssertTrue(selection.wait(for: \.label, toEqual: "Clip 1 of 2", timeout: 8))
        let start = audio.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
        let end = audio.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(selection.wait(for: \.label, toEqual: "Clip 2 of 2", timeout: 8))
    }

    func testEditReopenAndExport() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-test-draft", "-fresh"]
        app.launch()
        let sample = app.buttons["sample"]
        XCTAssertTrue(sample.waitForExistence(timeout: 15))
        sample.tap()
        let selection = app.staticTexts["selection"]
        XCTAssertTrue(selection.waitForExistence(timeout: 40))
        XCTAssertEqual(selection.label, "Clip 1 of 2")
        app.buttons["Play"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        // Play can change the button label even if the video compositor has failed.
        let playhead = app.staticTexts["playhead"]
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != '00:00.00'"), object: playhead)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 3), .completed)
        app.buttons["Pause"].tap()
        XCTAssertNotEqual(playhead.label, "00:00.00")
        // Waiting for Pause can take longer than the first three-second scene.
        // Place the split inside that scene independently of simulator speed.
        let video = app.descendants(matching: .any)["Video timeline"].firstMatch
        video.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        XCTAssertTrue(selection.wait(for: \.label, toEqual: "Clip 1 of 2", timeout: 8))
        let screen = try XCTUnwrap(app.screenshot().image.cgImage)
        let sampleRect = CGRect(x: screen.width / 2, y: screen.height / 3, width: 12, height: 12)
        let sky = try XCTUnwrap(screen.cropping(to: sampleRect))
        let pixel = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                            bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        pixel.draw(sky, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let red = try XCTUnwrap(pixel.data).load(as: UInt8.self)
        XCTAssertGreaterThan(red, 70, "The sample’s sunset should be visible in the preview")
        app.buttons["Split"].tap()
        XCTAssertEqual(selection.label, "Clip 2 of 3")
        app.buttons["Undo"].tap()
        XCTAssertEqual(selection.label, "Clip 1 of 2")
        app.buttons["Redo"].tap()
        XCTAssertEqual(selection.label, "Clip 2 of 3")
        app.buttons["Trim"].tap()
        app.buttons["End earlier"].tap()
        app.buttons["Apply"].tap()
        let duration = app.staticTexts["duration"]
        XCTAssertEqual(duration.label, "00:05.29")
        app.buttons["Delete"].tap()
        XCTAssertEqual(selection.label, "Clip 2 of 2")
        app.buttons["Undo"].tap()
        XCTAssertEqual(duration.label, "00:05.29")
        app.terminate()
        app.launchArguments = ["-test-draft"]
        app.launch()
        XCTAssertTrue(selection.waitForExistence(timeout: 15))
        XCTAssertEqual(selection.label, "Clip 1 of 3")
        XCTAssertEqual(duration.label, "00:05.29")
        app.buttons["Next clip"].tap()
        XCTAssertEqual(selection.label, "Clip 2 of 3")
        app.buttons["Move clip"].tap()
        app.buttons["Move earlier"].tap()
        XCTAssertEqual(selection.label, "Clip 1 of 3")
        app.buttons["Undo"].tap()
        XCTAssertEqual(selection.label, "Clip 2 of 3")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["export"].tap()
        XCTAssertTrue(app.staticTexts["Your video is ready"].waitForExistence(timeout: 60))
        app.buttons["Done"].tap()
    }

    func testShareExport() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-test-draft", "-fresh"]
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 30))
        app.buttons["sample"].tap()
        XCTAssertTrue(app.buttons["export"].waitForExistence(timeout: 360))
        // Only the handoff needs checking here. Keep a short, real movie on slow simulators.
        let selection = app.staticTexts["selection"]
        let film = app.descendants(matching: .any)["Video timeline"].firstMatch
        film.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap()
        app.buttons["Split"].tap()
        for count in [3, 2] {
            XCTAssertTrue(selection.wait(for: \.label, toEqual: "Clip 2 of \(count)", timeout: 15))
            app.buttons["Delete"].tap()
        }
        XCTAssertTrue(selection.wait(for: \.label, toEqual: "Clip 1 of 1", timeout: 15))
        XCTAssertFalse(app.buttons["shareMovie"].exists)
        app.buttons["export"].tap()
        XCTAssertTrue(app.staticTexts["Your video is ready"].waitForExistence(timeout: 120))
        XCTAssertTrue(app.buttons["shareMovie"].exists)
        XCTAssertTrue(app.buttons["Save to Photos"].exists)
        for service in ["TikTok", "YouTube", "Instagram", "Facebook", "X"] {
            XCTAssertTrue(app.buttons["shareTo" + service].exists)
        }
        let share = XCTAttachment(screenshot: app.screenshot())
        share.lifetime = .keepAlways
        add(share)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Your video is ready"].waitForNonExistence(timeout: 5))
    }
}
