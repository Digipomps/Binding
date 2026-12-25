import XCTest

final class MeldFeilUITests: XCTestCase {
    @MainActor
    func testMeldFeilIsVisibleImmediatelyBesideHelp() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["BINDING_VERIFIER_IDENTITY_MODE"] = "test"
        app.launchArguments.append("--haven-ephemeral-identity")
        app.launch()

        let help = app.buttons["binding.contextHelp"].firstMatch
        let report = app.buttons["binding.meldFeil"].firstMatch
        XCTAssertTrue(help.waitForExistence(timeout: 20))
        XCTAssertTrue(report.waitForExistence(timeout: 20))
        XCTAssertEqual(help.label, "Hjelp")
        XCTAssertEqual(report.label, "Meld feil eller ønske")
        XCTAssertTrue(help.isHittable)
        XCTAssertTrue(report.isHittable)
        XCTAssertEqual(report.frame.midY, help.frame.midY, accuracy: 4)
        let gap = help.frame.minX - report.frame.maxX
        XCTAssertGreaterThanOrEqual(gap, 0)
        XCTAssertLessThanOrEqual(gap, 20)
    }
}
