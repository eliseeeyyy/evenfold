import XCTest

/// Checks "How Europe sees it" end to end, against the live server: opens a UK story that has a
/// server Europe view, taps How Europe sees it, and waits for the country cards.
/// Runs with Evenfold+ on ("Pretend I have Evenfold+"), the UK picked and onboarding skipped,
/// all set through launch arguments (they only last for this run; nothing on the device changes).
final class HowEuropeUITests: XCTestCase {

    override func setUp() {
        continueAfterFailure = false
    }

    /// Starts the app on Today (UK) with Evenfold+ on.
    /// - Parameter todayFails: Today's download from the server fails (as after a dropped connection
    ///   on a phone), so Today shows the copy saved on disk by an earlier run.
    private func launchApp(todayFails: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-hasEvenfoldPlus", "YES",
            "-hasFinishedOnboarding", "YES",
            "-selectedCountryCode", "gb",
            "-debugTodayFails", todayFails ? "YES" : "NO",
        ]
        app.launch()
        return app
    }

    /// Scrolls Today until a story whose label contains `headline` is on screen, then opens it.
    private func openStory(_ headline: String, in app: XCUIApplication) {
        let story = app.buttons.containing(NSPredicate(format: "label CONTAINS[c] %@", headline)).firstMatch
        XCTAssertTrue(app.staticTexts["More Folds"].waitForExistence(timeout: 30), "Today didn't appear")
        for _ in 0..<40 where !story.isHittable {
            app.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(story.isHittable, "Couldn't find the story \"\(headline)\" on Today")
        story.tap()
    }

    /// Opens How Europe sees it on the open Fold page and waits for country cards (up to 45 seconds).
    private func checkCountryCards(for headline: String, in app: XCUIApplication) {
        let button = app.buttons["how-europe-button"]
        for _ in 0..<10 where !button.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(button.waitForExistence(timeout: 10), "No How Europe sees it button on \"\(headline)\"")
        button.tap()

        let card = app.descendants(matching: .any).matching(identifier: "europe-country-card").firstMatch
        let message = app.descendants(matching: .any).matching(identifier: "europe-message").firstMatch
        // Whichever comes first: the country cards (pass) or a message instead (fail, and say which).
        let deadline = Date.now.addingTimeInterval(45)
        while Date.now < deadline, !card.exists, !message.exists {
            RunLoop.current.run(until: .now.addingTimeInterval(0.5))
        }
        // On failure, the test log shows everything on screen, to see what appeared instead.
        if !card.exists { print("SCREEN:\n" + app.debugDescription) }
        XCTAssertFalse(message.exists, "\"\(headline)\": showed a message instead of country cards: \(message.label)")
        XCTAssertTrue(card.exists, "\"\(headline)\": no country cards after 45 seconds")
    }

    func testTeslaShowsCountryCards() {
        let app = launchApp()
        openStory("Tesla and SpaceX", in: app)
        checkCountryCards(for: "Tesla and SpaceX", in: app)
    }

    /// After one failed download of Today (the app then thinks it's offline), the server's view still shows.
    func testTeslaShowsCountryCardsAfterTodayFailed() {
        let app = launchApp(todayFails: true)
        openStory("Tesla and SpaceX", in: app)
        checkCountryCards(for: "Tesla and SpaceX", in: app)
    }

    func testZelenskyHybridAttacksShowsCountryCards() {
        let app = launchApp()
        openStory("hybrid attacks", in: app)
        checkCountryCards(for: "hybrid attacks", in: app)
    }

    func testEisenkotShowsCountryCards() {
        let app = launchApp()
        openStory("Eisenkot", in: app)
        checkCountryCards(for: "Eisenkot", in: app)
    }
}
