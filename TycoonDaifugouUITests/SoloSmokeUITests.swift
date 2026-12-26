import XCTest

/// Opens Settings and a solo match as a guest and checks that the controls at the
/// edges of the screen can be reached on whatever device this runs on.
final class SoloSmokeUITests: XCTestCase {
    @MainActor
    func testSettingsAndClassicGameFitTheScreen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-useFirebaseEmulators", "YES", "-hasCompletedTutorial", "YES", "-auth.guestModeEnabled", "YES",
        ]
        app.launch()

        app.buttons["gearshape"].tap()
        XCTAssertTrue(app.staticTexts["Version"].waitForExistence(timeout: 5))
        capture(app, "S1 Settings")
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Version"].isHittable)
        capture(app, "S2 Settings end")
        app.buttons["chevron.left"].tap()

        app.staticTexts["Classic"].tap()
        let easy = app.staticTexts["Easy"]
        XCTAssertTrue(easy.waitForExistence(timeout: 5))
        capture(app, "S3 Difficulty")
        easy.tap()
        let card = app.buttons.matching(identifier: "hand-card").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        capture(app, "S4 Solo game")
        XCTAssertTrue(app.buttons["Quit game"].isHittable, "The way out is off screen")
    }

    @MainActor
    func testSwappingEmotes() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-useFirebaseEmulators", "YES", "-hasCompletedTutorial", "YES", "-auth.guestModeEnabled", "YES",
        ]
        app.launch()
        app.buttons["Profile"].tap()
        app.buttons["Customize"].tap()
        app.staticTexts["Emotes"].tap()

        let first = app.buttons["emote-slot-1"]
        let fourth = app.buttons["emote-slot-4"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        capture(app, "S5 Emotes")
        let before = (first.label, fourth.label)
        first.tap()
        let fourthName = String(before.1.dropFirst("Slot 4, ".count))
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'emote-' AND label == %@", fourthName)).firstMatch.tap()
        XCTAssertEqual(first.label, "Slot 1, " + fourthName)
        XCTAssertEqual(fourth.label, "Slot 4, " + before.0.dropFirst("Slot 1, ".count))
        capture(app, "S6 Emotes swapped")
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
