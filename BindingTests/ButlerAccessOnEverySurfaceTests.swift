import XCTest
import CellBase
import CellApple
@testable import Binding

/// HD-0696: the Butler is reachable from every surface in the app.
/// Goals B–E in CellProtocolDocuments/Deliverables/PDD_haven-app-butler-paa-alle-flater_2026-12-15.
final class ButlerAccessOnEverySurfaceTests: XCTestCase {

    // Goal C: panel on wide screens, sheet on iPhone.
    func testPanelOnWideScreensAndSheetOnCompactWidth() {
        XCTAssertEqual(BindingButlerPanelPresentation.choose(isCompactWidth: false), .trailingPanel)
        XCTAssertEqual(BindingButlerPanelPresentation.choose(isCompactWidth: true), .bottomSheet)
    }

    // Goal D: the panel says where you are, from the same payload «Hjelp» staged.
    func testContextLineNamesTheSurfaceAndEditMode() {
        XCTAssertEqual(
            BindingButlerAccess.contextLine(from: [
                "activeSurfaceName": .string("Utvid entiteten"),
                "editorMode": .string("view")
            ]),
            "Du står på: Utvid entiteten"
        )
        XCTAssertEqual(
            BindingButlerAccess.contextLine(from: [
                "activeSurfaceName": .string("Utvid entiteten"),
                "editorMode": .string("edit")
            ]),
            "Du står på: Utvid entiteten · redigering"
        )
        XCTAssertEqual(BindingButlerAccess.contextLine(from: [:]), "Du står på: ukjent flate")
    }

    // Goal B: one Butler button in every shell toolbar, and «Hjelp» is gone (not two buttons).
    func testEveryShellToolbarHasTheButlerButtonAndNoHelpButton() throws {
        let source = try contentViewSource()
        XCTAssertEqual(occurrences(of: "toggleButlerPanel()\n", in: source), 3,
                       "Personal shell, legacy toolbar and phone toolbar each call the panel")
        XCTAssertEqual(occurrences(of: ".accessibilityIdentifier(\"shell-butler-button\")", in: source), 3)
        XCTAssertFalse(source.contains("personalCopilotChromeLabel(\"Hjelp\""))
        XCTAssertFalse(source.contains("Label(\"Hjelp\", systemImage: \"questionmark.circle\")"))
        XCTAssertFalse(source.contains(".accessibilityLabel(\"Hjelp\")"))
        XCTAssertEqual(BindingButlerAccess.accessibilityLabel, "Butler")
    }

    // Goal E: full Butler Chat is still one press away from the panel.
    func testPanelOffersTheFullSurface() throws {
        let source = try contentViewSource()
        XCTAssertTrue(source.contains("""
        BindingButlerPanelView(model: butlerPanel) {
                    butlerPanel.close()
                    openContextualCopilotHelp()
                }
        """))
        XCTAssertEqual(BindingButlerAccess.openFullSurfaceTitle, "Åpne som full flate")
    }

    // Goal C: the Butler loads into its own orchestrator; the surface in cell:///Porthole stays.
    func testButlerLoadsIntoItsOwnPortholeAndLeavesTheSurfaceAlone() async throws {
        let resolver: CellResolver
        if let existing = CellBase.defaultCellResolver as? CellResolver {
            resolver = existing
        } else {
            resolver = CellResolver.sharedInstance
            CellBase.defaultCellResolver = resolver
        }
        if CellBase.defaultIdentityVault == nil {
            CellBase.defaultIdentityVault = await EphemeralIdentityVault().initialize()
        }
        let maybeIdentity = await CellBase.defaultIdentityVault?.identity(for: "private", makeNewIfNotFound: true)
        let identity = try XCTUnwrap(maybeIdentity)
        try? await resolver.addCellResolve(
            name: "Porthole",
            cellScope: .identityUnique,
            persistency: .persistant,
            identityDomain: "private",
            type: OrchestratorCell.self
        )
        await BindingButlerAccess.registerPorthole(on: resolver)
        // Registering twice is harmless (the app's bootstrap and the panel both do it).
        await BindingButlerAccess.registerPorthole(on: resolver)

        let maybeSurface = try await resolver.cellAtEndpoint(endpoint: "cell:///Porthole", requester: identity) as? OrchestratorCell
        let surface = try XCTUnwrap(maybeSurface)
        let maybeButler = try await resolver.cellAtEndpoint(endpoint: BindingButlerAccess.portholeEndpoint, requester: identity) as? OrchestratorCell
        let butler = try XCTUnwrap(maybeButler)
        XCTAssertFalse(surface === butler, "The Butler must not share the surface's Porthole")
        XCTAssertNotEqual(surface.uuid, butler.uuid)

        var surfaceConfiguration = CellConfiguration(name: "Utvid entiteten (test)")
        surfaceConfiguration.skeleton = .Text(SkeletonText(text: "flaten"))
        try await surface.loadCellConfiguration(surfaceConfiguration, requester: identity)

        var butlerConfiguration = CellConfiguration(name: "Butler (test)")
        butlerConfiguration.skeleton = .Text(SkeletonText(text: "butler"))
        try await butler.loadCellConfiguration(butlerConfiguration, requester: identity)

        let maybeAgain = try await resolver.cellAtEndpoint(endpoint: "cell:///Porthole", requester: identity) as? OrchestratorCell
        let again = try XCTUnwrap(maybeAgain)
        XCTAssertTrue(again === surface, "Opening the Butler must leave the surface's Porthole in place")
    }

    private func contentViewSource() throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Binding/ContentView.swift")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func occurrences(of needle: String, in haystack: String) -> Int {
        haystack.components(separatedBy: needle).count - 1
    }
}
