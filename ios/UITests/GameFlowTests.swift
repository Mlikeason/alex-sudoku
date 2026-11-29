import XCTest

final class GameFlowTests: XCTestCase {
    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }

    private func startFree(_ app: XCUIApplication) {
        let start = app.buttons["Start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
    }

    private func resumeFree(_ app: XCUIApplication) {
        let resume = app.buttons["Resume free play"]
        if resume.waitForExistence(timeout: 3) { resume.tap() } else { startFree(app) }
    }

    func testFixedBoardAcrossOrientations() {
        let app = launchApp()
        defer { XCUIDevice.shared.orientation = .portrait }
        for pose in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = pose
            let last = app.buttons["key-9"]
            XCTAssertTrue(last.waitForExistence(timeout: 10))
            XCTAssertTrue(last.isHittable)
            XCTAssertTrue(app.windows.firstMatch.frame.contains(last.frame))
            XCTAssertFalse(app.scrollViews.firstMatch.exists)
            let sideBySide = NSPredicate { _, _ in
                app.buttons["key-1"].frame.minX > app.buttons["cell-8"].frame.maxX
            }
            let layout = pose == .landscapeLeft ? sideBySide : NSCompoundPredicate(notPredicateWithSubpredicate: sideBySide)
            XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: layout, object: app)], timeout: 8), .completed)
            let first = app.buttons["cell-0"]
            let position = first.frame
            first.swipeDown()
            XCTAssertEqual(position, first.frame)
            capture(app, pose == .portrait ? "portrait" : "landscape")
        }
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testDifficultyPreviewsAndGameOptions() {
        let app = launchApp()
        for name in ["Easy", "Medium", "Hard"] {
            let freePlay = app.buttons["Free play"]
            XCTAssertTrue(freePlay.waitForExistence(timeout: 10))
            freePlay.tap()
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 4))
            app.buttons[name].tap()
            capture(app, name + "-drawer")
            startFree(app)
            let newGame = app.buttons["new-game"]
            XCTAssertTrue(newGame.waitForExistence(timeout: 5))
            XCTAssertEqual(newGame.label, "Choose difficulty")
            XCTAssertEqual(newGame.value as? String, name)
            XCTAssertTrue(app.buttons["key-1"].isHittable)
            capture(app, name + "-board")
        }
        app.buttons["new-game"].tap()
        XCTAssertTrue(app.buttons["Easy"].waitForExistence(timeout: 4))
        app.buttons["Easy"].tap()
        app.buttons["Close"].tap()
        XCTAssertEqual(app.buttons["new-game"].value as? String, "Hard")
    }

    func testDailyChallengeKeepsFreePlay() {
        let app = launchApp()
        let freePlayBtn = app.buttons["Free play"]
        XCTAssertTrue(freePlayBtn.waitForExistence(timeout: 10))
        if !app.buttons["new-game"].exists {
            freePlayBtn.tap()
            resumeFree(app)
        }
        let headerBtn = app.buttons["new-game"]
        XCTAssertTrue(headerBtn.waitForExistence(timeout: 5))
        let freeLevel = headerBtn.value as? String
        app.buttons["Daily challenge"].tap()
        XCTAssertTrue(app.buttons["daily-easy"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Check in"].isEnabled)
        XCTAssertTrue(app.buttons["daily-medium"].exists)
        XCTAssertTrue(app.buttons["daily-hard"].exists)
        capture(app, "Daily-challenge")
        app.buttons["daily-easy"].tap()
        let dailyHeader = app.descendants(matching: .any)["new-game"]
        XCTAssertTrue(dailyHeader.waitForExistence(timeout: 5))
        XCTAssertEqual(dailyHeader.label, "Daily challenge")
        app.terminate()
        let relaunched = launchApp()
        let dailyHeader2 = relaunched.descendants(matching: .any)["new-game"]
        XCTAssertTrue(dailyHeader2.waitForExistence(timeout: 5))
        XCTAssertEqual(dailyHeader2.label, "Daily challenge")
        relaunched.buttons["Daily challenge"].tap()
        XCTAssertTrue(relaunched.buttons["daily-easy"].waitForExistence(timeout: 5))
        XCTAssertEqual(relaunched.buttons["daily-easy"].value as? String, "In progress")
        relaunched.buttons["Close"].tap()
        relaunched.buttons["Free play"].tap()
        resumeFree(relaunched)
        let headerBtn2 = relaunched.buttons["new-game"]
        XCTAssertTrue(headerBtn2.waitForExistence(timeout: 5))
        XCTAssertEqual(headerBtn2.label, "Choose difficulty")
        XCTAssertEqual(headerBtn2.value as? String, freeLevel)
        relaunched.buttons["Top scores"].tap()
        XCTAssertTrue(relaunched.staticTexts["Top scores"].waitForExistence(timeout: 5))
        XCTAssertTrue(relaunched.staticTexts["#5"].exists)
        capture(relaunched, "Top-scores")
    }

    func testNotesUndoAndResume() throws {
        let app = launchApp()
        let freePlay = app.buttons["Free play"]
        XCTAssertTrue(freePlay.waitForExistence(timeout: 10))
        freePlay.tap()
        XCTAssertTrue(app.buttons["Easy"].waitForExistence(timeout: 4))
        app.buttons["Easy"].tap()
        startFree(app)
        let cells = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'cell-'"))
        let empty = cells.matching(NSPredicate(format: "value == 'Empty'")).firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 10))
        let cellID = empty.identifier
        let cell = app.buttons[cellID]
        cell.tap()
        app.buttons["Notes"].tap()
        let digit = try XCTUnwrap((1...9).first { app.buttons["key-\($0)"].isEnabled })
        app.buttons["key-\(digit)"].tap()
        XCTAssertEqual(cell.value as? String, "Notes \(digit)")
        Thread.sleep(forTimeInterval: 0.25)
        app.terminate()
        let relaunched = launchApp()
        let restoredCell = relaunched.buttons[cellID]
        XCTAssertTrue(restoredCell.waitForExistence(timeout: 10))
        XCTAssertEqual(restoredCell.value as? String, "Notes \(digit)")
        relaunched.buttons["Undo"].tap()
        XCTAssertEqual(restoredCell.value as? String, "Empty")
        relaunched.buttons["Pause"].tap()
        XCTAssertTrue(relaunched.buttons["Resume"].exists)
        relaunched.buttons["Resume"].tap()
        XCTAssertTrue(restoredCell.exists)
        relaunched.buttons["Top scores"].tap()
        XCTAssertTrue(relaunched.staticTexts["Top scores"].exists)
    }
}
