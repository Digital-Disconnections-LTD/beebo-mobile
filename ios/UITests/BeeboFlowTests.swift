import XCTest

@MainActor
final class BeeboFlowTests: XCTestCase {
    private func start() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-DuoDemo", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["BEEBO_TEST_NOTEBOOK"] = UUID().uuidString
        app.launch()
        return app
    }

    private func find(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 {
            if element.exists && element.isHittable { return }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.exists && element.isHittable, element.description)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func importSample(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["record"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["import"].exists)
        let button = app.buttons["sample"]
        reveal(button, in: app)
        button.tap()
        XCTAssertTrue(app.buttons["export"].waitForExistence(timeout: 8))
        let completed = app.buttons["transcribe"]
        for _ in 0..<2 {
            if completed.waitForExistence(timeout: 12) { break }
            app.swipeUp()
        }
        XCTAssertTrue(completed.waitForExistence(timeout: 65))
        let words = app.buttons.matching(identifier: "cue-words").firstMatch
        reveal(words, in: app)
        XCTAssertFalse(words.label.isEmpty)
        XCTAssertFalse(words.label.contains("Add words"))
    }

    func testAboutShowsHackPGHAndSourceWithoutAnAutomaticReminder() {
        let app = start()
        let about = app.buttons["about"]
        XCTAssertTrue(about.waitForExistence(timeout: 8))
        about.tap()
        let local = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@", "Your recordings, transcripts and notes stay on this device."
        )).firstMatch
        XCTAssertTrue(local.waitForExistence(timeout: 5))
        capture("About this device")
        XCTAssertTrue(app.staticTexts["Support HackPGH"].waitForExistence(timeout: 5))
        let donate = app.buttons["Donate to HackPGH"]
        reveal(donate, in: app)
        XCTAssertFalse(app.buttons["Not Now"].exists)
        XCTAssertFalse(app.buttons["Don’t Ask Again"].exists)
        let source = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "View source on GitHub")).firstMatch
        reveal(source, in: app)
        capture("05 About Beebo and HackPGH")
        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(about.waitForExistence(timeout: 5))
    }

    func testSpeakerNamesStayOutOfExportsUntilChosen() {
        let app = start()
        importSample(app)
        let name = app.buttons.matching(identifier: "speaker-cue").firstMatch
        reveal(name, in: app)
        name.tap()
        let edit = app.textFields["speaker-name"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        edit.typeText("North Desk")
        app.buttons["speaker-save"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        XCTAssertTrue(name.label.contains("North Desk"))
        app.buttons["export"].tap()
        let toggle = app.switches["include-speakers"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "1")
        app.navigationBars.buttons["Done"].tap()
        app.buttons["export"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        app.navigationBars.buttons["Done"].tap()
        reveal(name, in: app)
        name.tap()
        let remove = app.buttons["speaker-remove"]
        reveal(remove, in: app)
        remove.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertFalse(name.label.contains("North Desk"))
    }

    func testFromColdLaunchToTimedTranscriptionAndExport() {
        let app = start()
        XCTAssertTrue(app.buttons["record"].waitForExistence(timeout: 8))
        capture("01 Beebo notebook")
        importSample(app)
        capture("02 Timed transcript")
        app.buttons["export"].tap()
        XCTAssertTrue(app.buttons["copy-text"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["save-txt"].isEnabled)
        reveal(app.buttons["save-srt"], in: app)
        XCTAssertTrue(app.buttons["save-vtt"].exists)
        XCTAssertFalse(find("include-notes", in: app).exists)
        capture("03 Export")
        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["export"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testPrivateNoteRelaunchSearchAndDelete() {
        let app = start()
        importSample(app)
        let notes = app.segmentedControls.buttons["Notes"]
        if !notes.isHittable { app.swipeDown() }
        reveal(notes, in: app)
        notes.tap()
        let field = find("private-notes", in: app)
        reveal(field, in: app)
        field.tap()
        field.typeText("Orchard 842")
        app.buttons["export"].tap()
        let optIn = app.switches["include-notes"]
        XCTAssertTrue(optIn.waitForExistence(timeout: 5))
        XCTAssertEqual(optIn.value as? String, "0")
        app.terminate()
        app.launch()
        let search = app.textFields["search"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        search.typeText("842")
        let result = find("open-note", in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 4))
        result.tap()
        XCTAssertTrue(app.buttons["options"].waitForExistence(timeout: 5))
        XCTAssertTrue(notes.wait(for: \.isSelected, toEqual: true, timeout: 5))
        let term = app.textFields.matching(NSPredicate(format: "label == %@", "Find in transcript and notes")).firstMatch
        XCTAssertEqual(term.value as? String, "842")
        let reopened = find("private-notes", in: app)
        reveal(reopened, in: app)
        XCTAssertTrue(String(describing: reopened.value).contains("842"))
        capture("04 Search result in Notes")
        app.buttons["options"].tap()
        app.buttons["Delete note"].tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 6))
        XCTAssertFalse(find("open-note", in: app).exists)
    }
}
