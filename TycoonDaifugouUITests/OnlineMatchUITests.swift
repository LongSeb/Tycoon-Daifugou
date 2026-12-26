import XCTest

/// Plays a whole online match, from creating an account to the final results,
/// against the local Firebase emulators. See TESTING.md for how to run it.
final class OnlineMatchUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["FIREBASE_EMULATORS"] == "1",
            "Needs the Firebase emulators"
        )
    }

    @MainActor
    func testQuickPlayMatchFromSignUpToResults() throws {
        app = XCUIApplication()
        app.launchArguments = ["-useFirebaseEmulators", "YES", "-hasCompletedTutorial", "YES", "-auth.guestModeEnabled", "NO"]
        app.launch()
        capture("01 Sign in")

        signUp()
        capture("03 Home")
        openOnlineMenu()
        capture("04 Online menu")

        app.staticTexts["Quick Play"].tap()
        let ready = app.buttons["Ready"]
        XCTAssertTrue(ready.waitForExistence(timeout: 20), "Never reached the waiting room")
        capture("05 Waiting room")
        ready.tap()

        let handCard = app.buttons.matching(identifier: "hand-card").firstMatch
        XCTAssertTrue(handCard.waitForExistence(timeout: 40), "The match never started")
        capture("06 Match")
        XCTAssertTrue(app.buttons["Leave game"].isHittable, "The way out is off screen")

        app.buttons["Emotes"].tap()
        app.buttons["Laugh"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Laugh"].waitForExistence(timeout: 3), "The emote never showed")
        capture("06a Emote")

        playUntilGameOver()
        capture("09 Game over")

        app.buttons["Return Home"].tap()
        XCTAssertTrue(app.staticTexts["Quick Play"].waitForExistence(timeout: 10))
        app.buttons["Back"].tap()
        XCTAssertTrue(app.staticTexts["LAST GAME"].waitForExistence(timeout: 10), "The match wasn't saved")
        capture("10 Home after match")

        deleteAccount()
    }

    // MARK: - Steps

    /// A wrong password must leave the account alone; the right one removes it.
    @MainActor
    private func deleteAccount() {
        app.buttons["Gear Shape"].firstMatch.tap()
        confirmDeletion(password: "not-the-password")
        let refusal = app.alerts["Account problem"]
        XCTAssertTrue(refusal.waitForExistence(timeout: 15), "A wrong password wasn't refused")
        capture("11 Wrong password")
        refusal.buttons["OK"].tap()

        confirmDeletion(password: "test-password-1")
        XCTAssertTrue(
            app.buttons["Continue with Email"].waitForExistence(timeout: 20), "The account wasn't deleted"
        )
    }

    @MainActor
    private func confirmDeletion(password: String) {
        let row = app.staticTexts["Delete account"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        if !row.isHittable { app.swipeUp() }
        row.tap()
        let alert = app.alerts["Delete account?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let field = alert.secureTextFields.firstMatch
        field.tap()
        field.typeText(password)
        alert.buttons["Delete"].tap()
    }

    @MainActor
    private func signUp() {
        app.buttons["Continue with Email"].tap()
        app.buttons["Create one"].tap()
        let email = app.textFields.firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.tap()
        email.typeText("player\(UUID().uuidString.prefix(8).lowercased())@example.com")
        let password = app.secureTextFields.firstMatch
        password.tap()
        // iOS may cover the form with its own strong-password offer.
        if app.staticTexts["Use Strong Password?"].waitForExistence(timeout: 4) {
            app.buttons["Close"].firstMatch.tap()
            password.tap()
        }
        password.typeText("test-password-1")
        capture("02 Create account")
        app.buttons["Create Account"].tap()

        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 20), "Username setup never appeared")
        // The avatar picker has a text field of its own, so find this one by its default name.
        let username = app.textFields.matching(NSPredicate(format: "value == 'TycoonPlayer'")).firstMatch
        // iOS offers to save the new password on its own schedule and can swallow taps.
        let notNow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Not Now"]
        for _ in 0..<5 where !app.keyboards.firstMatch.exists {
            if notNow.exists { notNow.tap() }
            if app.buttons["Not Now"].exists { app.buttons["Not Now"].tap() }
            username.tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 2)
        }
        capture("02a Username focus")
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20))
        capture("02b Username")
        app.typeText("p\(UUID().uuidString.prefix(8).lowercased())")
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: done)
        wait(for: [enabled], timeout: 10)
        done.tap()
        XCTAssertTrue(app.staticTexts["GAMES WON"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func openOnlineMenu() {
        let classic = app.staticTexts["Classic"]
        XCTAssertTrue(classic.waitForExistence(timeout: 10))
        classic.swipeLeft()
        let online = app.staticTexts["Online"]
        XCTAssertTrue(online.waitForExistence(timeout: 5))
        online.tap()
        XCTAssertTrue(app.staticTexts["Quick Play"].waitForExistence(timeout: 10))
    }

    /// Passes whenever that's allowed and leads a single card otherwise, which is
    /// enough to finish any match.
    @MainActor
    private func playUntilGameOver() {
        let gameOver = app.staticTexts["Game Over"]
        let nextRound = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Start Round' OR label == 'See Final Results'")
        ).firstMatch
        let pass = app.buttons["PASS"]
        let play = app.buttons["Play selected cards"]
        let hand = app.buttons.matching(identifier: "hand-card")
        let deadline = Date().addingTimeInterval(420)
        var capturedSelection = false

        while Date() < deadline {
            if gameOver.exists { return }
            XCTAssertFalse(app.alerts.firstMatch.exists, "Unexpected alert: \(app.alerts.firstMatch.debugDescription)")
            if nextRound.exists {
                capture("08 Round results")
                nextRound.tap()
            } else if pass.exists, pass.isEnabled {
                pass.tap()
            } else if app.staticTexts["Lead any hand"].exists, hand.firstMatch.exists {
                hand.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap()
                if !capturedSelection {
                    capture("07 Card selected")
                    capturedSelection = true
                }
                if play.exists, play.isEnabled { play.tap() }
            }
        }
        XCTFail("The match didn't finish in time")
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
