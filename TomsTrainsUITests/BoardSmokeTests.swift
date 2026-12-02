import XCTest

@MainActor
final class BoardSmokeTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testChangingRouteDuringARefreshShowsTheNewRoute() {
        let app = launch("changeRoute")
        let toLondon = app.staticTexts["To London"]
        let toStNeots = app.staticTexts["To St Neots"]
        XCTAssertTrue(app.descendants(matching: .any)["board-loading"].waitForExistence(timeout: 8))
        let original = toLondon.exists ? toLondon : toStNeots
        let reversed = toLondon.exists ? toStNeots : toLondon
        XCTAssertTrue(original.exists)
        app.buttons["Reverse"].tap()
        XCTAssertTrue(reversed.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["No Upcoming Trains"].waitForExistence(timeout: 8))
        XCTAssertFalse(original.exists)
    }

    func testFailedRefreshKeepsTheLastLiveBoardWithItsCachedLabel() {
        let app = launch("cachedLive")
        app.tabBars.buttons["Live"].tap()
        let train = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fixture Destination")).firstMatch
        XCTAssertTrue(train.waitForExistence(timeout: 8))
        app.buttons["Refresh"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["live-board-refresh-error"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["live-board-cached"].waitForExistence(timeout: 8))
        XCTAssertTrue(train.exists)
    }

    func testLargestDynamicTypeKeepsCommuteHeaderAndControlsAccessible() {
        let app = launch("accessibility")
        XCTAssertTrue(app.buttons["Reverse"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["To London"].exists || app.staticTexts["To St Neots"].exists)
        XCTAssertTrue(app.buttons["Reverse"].isHittable)
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Starting Stations"].waitForExistence(timeout: 8))
    }

    private func launch(_ scenario: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["TOMS_TRAINS_UI_TEST"] = scenario
        app.launch()
        return app
    }
}
