import Foundation
import XCTest
@_spi(Testing) import CellBase
import CellApple
@testable import Binding

final class BindingEntityDataExplorerXCTest: XCTestCase {
    private let endpoint = "cell:///EntityDataExplorer"

    @MainActor
    func testBuiltInDestinationUsesLocalExplorerWithinCatalogPolicy() {
        let destination = BindingPersonalCopilotDestination.entityDataExplorer
        let configuration = destination.configuration
        XCTAssertEqual(configuration.name, "Entitetsdata")
        XCTAssertEqual(BindingPersonalCopilotDestination.matching(configurationName: configuration.name), destination)
        XCTAssertNotNil(configuration.skeleton)
        XCTAssertEqual(configuration.discovery?.sourceCellEndpoint, endpoint)
        XCTAssertEqual(configuration.cellReferences?.first(where: { $0.label == "explorer" })?.endpoint, endpoint)
        let workspace = BindingPersonalCopilotDestination.visibleDestinations(appStoreCatalogGateEnabled: false)
        let restricted = BindingPersonalCopilotDestination.visibleDestinations(appStoreCatalogGateEnabled: true)
        XCTAssertTrue(workspace.contains(destination))
        XCTAssertFalse(restricted.contains(destination))
        XCTAssertFalse(BindingPersonalCopilotV1Policy.isAllowedInPersonalCopilotV1(configuration))
    }

    @MainActor
    func testOwnerReadsAppleAnchorAndStrangerCannotReadOwnersExplorer() async throws {
        // Drain app-host registration before replacing the shared runtime for this test.
        let registration = BindingLocalCellRegistration.shared
        await registration.ensureLocallyRegistered()
        let previousVault = CellBase.defaultIdentityVault
        let previousResolver = CellBase.defaultCellResolver
        let previousUtility = CellBase.typedCellUtility
        let resolver = CellResolver.sharedInstance
        addTeardownBlock { @MainActor in
            CellBase.defaultIdentityVault = previousVault
            CellBase.defaultCellResolver = previousResolver
            CellBase.typedCellUtility = previousUtility
            await resolver.resetRuntimeStateForTesting()
            await registration.ensureLocallyRegistered()
        }

        await resolver.resetRuntimeStateForTesting()
        let vault = BindingStartupIdentityVault(durable: false)
        CellBase.defaultIdentityVault = vault
        CellBase.defaultCellResolver = resolver
        let registered = await registration.ensureLocallyRegistered()
        XCTAssertTrue(registered)
        XCTAssertFalse(CellBase.debugValidateAccessForEverything)
        let privateIdentity = await vault.identity(for: "private", makeNewIfNotFound: true)
        let otherIdentity = await vault.identity(for: "explorer-stranger", makeNewIfNotFound: true)
        let owner = try XCTUnwrap(privateIdentity)
        let stranger = try XCTUnwrap(otherIdentity)
        XCTAssertNotEqual(owner.uuid, stranger.uuid)

        let resolved = try await resolver.cellAtEndpoint(endpoint: endpoint, requester: owner)
        let explorer = try XCTUnwrap(resolved as? EntityDataExplorerCell)
        XCTAssertTrue(explorer.storedOwnerIdentity.referencesSameSigningIdentity(as: owner))
        XCTAssertEqual(explorer.cellScope, .identityUnique)
        XCTAssertEqual(explorer.persistancy, .ephemeral)

        let source = try await resolver.cellAtEndpoint(endpoint: "cell:///EntityAnchor", requester: owner)
        let anchor = try XCTUnwrap(source as? EntityAnchorCell)
        guard anchor.storedOwnerIdentity.referencesSameSigningIdentity(as: owner) else {
            return XCTFail("Expected the synthetic owner's anchor")
        }
        let marker = ValueType.string(UUID().uuidString)
        _ = try await anchor.set(keypath: "person.displayName", value: marker, requester: owner)
        let stored = try await anchor.get(keypath: "person.displayName", requester: owner)
        XCTAssertEqual(stored, marker)

        let initial = try await explorer.get(keypath: "state", requester: owner)
        let person = try row("person", in: initial)
        XCTAssertEqual(person["level"], .integer(1))
        XCTAssertEqual(person["status"], .string("available"))
        _ = try await explorer.set(keypath: "expansionAction", value: .object([
            "nodeID": .string("person"), "expanded": .bool(true)
        ]), requester: owner)

        // A separate identityUnique lookup could give the stranger their own explorer.
        do {
            _ = try await explorer.get(keypath: "state", requester: stranger)
            XCTFail("Stranger could read the owner's expanded state")
        } catch CellAuthorizationError.denied {} catch KeypathStorageErrors.denied {}

        let expanded = try await explorer.get(keypath: "state", requester: owner)
        let child = try row("person.displayName", in: expanded)
        XCTAssertEqual(child["parentID"], .string("person"))
        XCTAssertEqual(child["valueText"], stored)
    }

    private func row(_ id: String, in state: ValueType) throws -> Object {
        let object = try XCTUnwrap(ExploreContract.object(from: state))
        let rows = try XCTUnwrap(ExploreContract.list(from: object["rows"]))
        return try XCTUnwrap(rows.compactMap { ExploreContract.object(from: $0) }
            .first { $0["id"] == .string(id) }, id)
    }
}
