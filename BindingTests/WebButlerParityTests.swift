import XCTest
import CellBase
@testable import Binding

/// Butler-paritet (Kjetil 18.12.2026 14:38Z): «vi skal ha den samme butler
/// opplevelsen i app som på web». Release r2 (Developer ID) startet på den gamle
/// Arendalsuka-«Co-Pilot» og Butler-knappen åpnet den samme, fordi ingen test
/// prøvde Release-veien. Disse prøver nettopp den.
final class WebButlerParityTests: XCTestCase {

    private func webButler(
        source: String = "cell://haven.digipomps.org/PersonalChatHub",
        references: [String] = ["cell://haven.digipomps.org/PersonalChatHub", "cell://haven.digipomps.org/AIGateway"],
        name: String = "Co-Pilot Chat"
    ) -> CellConfiguration {
        var configuration = CellConfiguration(name: name)
        configuration.discovery = CellConfigurationDiscovery(
            sourceCellEndpoint: source,
            sourceCellName: "PersonalChatHubCell",
            purpose: "Central purpose-driven co-pilot chat",
            purposeDescription: "Web-Butleren.",
            interests: ["personal", "chat"],
            menuSlots: ["upperLeft"]
        )
        configuration.cellReferences = references.enumerated().map { index, endpoint in
            CellReference(endpoint: endpoint, label: index == 0 ? "chatHub" : "ref\(index)")
        }
        configuration.skeleton = .Text(SkeletonText(text: "Butler"))
        return configuration
    }

    // Developer ID (Release, HAVENDirectDistribution = YES) og Debug henter web-Butleren;
    // App Store-utgaven gjør det ikke.
    func testWebButlerIsUsedInDeveloperIDAndDebugButNotTheAppStoreBuild() {
        XCTAssertTrue(BindingPersonalCopilotV1Policy.webButlerEnabled(debugBuild: false, directDistribution: true))
        XCTAssertTrue(BindingPersonalCopilotV1Policy.webButlerEnabled(debugBuild: true, directDistribution: false))
        XCTAssertFalse(BindingPersonalCopilotV1Policy.webButlerEnabled(debugBuild: false, directDistribution: false))
    }

    // Feilen i r2: Release med gate og uten lagret flate startet på Arendalsuka-«Co-Pilot».
    func testDeveloperIDReleaseWithoutSavedSurfaceStartsOnTheWebButler() {
        let choice = ContentView.startupChoice(
            storedConfiguration: nil, releaseCatalogGate: true, directDistribution: true, webButler: true
        )
        guard case .webButler = choice else {
            return XCTFail("Developer ID skal starte på web-Butleren, ikke en innebygd flate: \(choice)")
        }
    }

    // En lagret Arendalsuka-flate eller innebygd Butler-kopi erstattes av web-Butleren.
    func testSavedOldDemoOrBuiltInCopyIsReplacedByTheWebButler() {
        for stored in [
            ConfigurationCatalogCell.arendalsukaCopilotMenuConfiguration(),
            ConfigurationCatalogCell.personalInviteChatMenuConfiguration()
        ] {
            let choice = ContentView.startupChoice(
                storedConfiguration: stored, releaseCatalogGate: true, directDistribution: true, webButler: true
            )
            guard case .webButler = choice else {
                return XCTFail("«\(stored.name)» skal ikke bli startflaten: \(choice)")
            }
        }
    }

    // «Default skal være Butleren eller hva man har konfigurert i Porthole» (Kjetil 14.12).
    func testSavedPortholeSurfaceIsKeptInDeveloperID() {
        let saved = webButler()
        let choice = ContentView.startupChoice(
            storedConfiguration: saved, releaseCatalogGate: true, directDistribution: true, webButler: true
        )
        guard case let .configuration(configuration) = choice else {
            return XCTFail("Den lagrede flaten skal beholdes: \(choice)")
        }
        XCTAssertEqual(configuration.name, "Co-Pilot Chat")
    }

    // App Store-utgaven er en egen avgjørelse og er uendret.
    func testAppStoreBuildIsUnchanged() {
        let choice = ContentView.startupChoice(
            storedConfiguration: nil, releaseCatalogGate: true, directDistribution: false, webButler: false
        )
        guard case let .configuration(configuration) = choice else {
            return XCTFail("App Store skal ikke hente fra katalogen: \(choice)")
        }
        XCTAssertEqual(configuration.name, ContentView.defaultDemoStartConfiguration().name)
    }

    // Release-gaten slipper web-Butleren bare i Developer ID, og bare med kilde
    // PersonalChatHub og endepunkter på godkjente verter.
    func testReleaseGateAdmitsTheWebButlerOnlyInDeveloperIDAndOnlyFromApprovedHosts() {
        let butler = webButler()
        XCTAssertTrue(BindingPersonalCopilotV1Policy.isAllowedInPersonalCopilotV1(butler, directDistribution: true))
        XCTAssertFalse(BindingPersonalCopilotV1Policy.isAllowedInPersonalCopilotV1(butler, directDistribution: false))

        let foreignHost = webButler(references: ["cell://evil.example/PersonalChatHub"])
        XCTAssertFalse(BindingPersonalCopilotV1Policy.isAllowedInPersonalCopilotV1(foreignHost, directDistribution: true))

        let wrongSource = webButler(source: "cell://haven.digipomps.org/WorkflowStudio")
        XCTAssertFalse(BindingPersonalCopilotV1Policy.isAllowedInPersonalCopilotV1(wrongSource, directDistribution: true))
    }

    // Katalogvalget tar «Co-Pilot Chat» på PersonalChatHub, ikke et annet navn på samme kilde.
    func testCatalogSelectionPicksCoPilotChatOnPersonalChatHub() {
        let candidates = [
            webButler(name: "Samtaler"),
            webButler(source: "cell://haven.digipomps.org/WorkflowStudio"),
            webButler()
        ]
        let selected = BindingWebButlerSource.select(from: candidates)
        XCTAssertEqual(selected?.name, "Co-Pilot Chat")
        XCTAssertEqual(selected?.discovery?.sourceCellEndpoint, "cell://haven.digipomps.org/PersonalChatHub")
        XCTAssertNil(BindingWebButlerSource.select(from: [webButler(name: "Samtaler")]))
    }

    func testCatalogEndpointIsProductionInReleaseStagingInDebugAndOverridable() {
        XCTAssertEqual(
            BindingWebButlerSource.catalogEndpoint(debugBuild: false, environment: [:]),
            "cell://haven.digipomps.org/ConfigurationCatalog"
        )
        XCTAssertEqual(
            BindingWebButlerSource.catalogEndpoint(debugBuild: true, environment: [:]),
            "cell://staging.haven.digipomps.org/ConfigurationCatalog"
        )
        XCTAssertEqual(
            BindingWebButlerSource.catalogEndpoint(
                debugBuild: false,
                environment: [BindingWebButlerSource.catalogEndpointOverrideKey: "cell://staging.haven.digipomps.org/ConfigurationCatalog"]
            ),
            "cell://staging.haven.digipomps.org/ConfigurationCatalog"
        )
    }

    // Hjelpekonteksten går til samme PersonalChatHub som den lastede Butleren viser.
    func testHelpContextGoesToTheChatHubTheButlerUses() {
        XCTAssertEqual(
            BindingWebButlerSource.chatHubEndpoint(in: webButler()),
            "cell://haven.digipomps.org/PersonalChatHub"
        )
        XCTAssertEqual(BindingWebButlerSource.chatHubEndpoint(in: nil), "cell:///PersonalChatHub")
    }

    // Butler-knappen, «Åpne som full flate» og sidepanelet bruker web-Butleren når den er på,
    // og det finnes ingen stille reserve til Arendalsuka-flaten på den veien.
    func testButlerEntriesUseTheWebButlerPath() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Binding/ContentView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(source.contains("loader: { await loadWebButlerForPanel() }"))
        XCTAssertTrue(source.contains("guard await openWebButlerSurface() else { return }"))
        XCTAssertTrue(source.contains("if destination == .inviteChat, BindingPersonalCopilotV1Policy.webButlerEnabled {"))
        guard let start = source.range(of: "private func openWebButlerSurface() async -> Bool {"),
              let end = source.range(of: "private func openContextualCopilotHelp() {", range: start.upperBound..<source.endIndex) else {
            return XCTFail("openWebButlerSurface mangler")
        }
        let body = source[start.upperBound..<end.lowerBound]
        XCTAssertFalse(body.contains("arendalsukaCopilotMenuConfiguration"))
        XCTAssertFalse(body.contains("personalInviteChatMenuConfiguration"))
    }
}
