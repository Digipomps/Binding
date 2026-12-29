@_spi(Testing) import CellBase
import CellApple
import Foundation
import XCTest
@testable import Binding

/// Upgrading an installation from before `SharedCellRegister.json`.
@MainActor
final class BindingSharedCellNamesXCTest: XCTestCase {
    private let resolver = CellResolver.sharedInstance
    private var root: URL!
    private var owner: Identity!
    private var restore: (() -> Void)!

    override func setUp() async throws {
        await BindingLocalCellRegistration.shared.ensureLocallyRegistered()
        let vault = CellBase.defaultIdentityVault, path = CellBase.documentRootPath
        let key = CellBase.persistedCellMasterKey, defaultResolver = CellBase.defaultCellResolver
        let utility = resolver.tcUtility, globalUtility = CellBase.typedCellUtility
        let resolver = resolver
        restore = {
            CellBase.defaultIdentityVault = vault
            CellBase.documentRootPath = path
            CellBase.persistedCellMasterKey = key
            CellBase.defaultCellResolver = defaultResolver
            resolver.tcUtility = utility
            CellBase.typedCellUtility = globalUtility
        }
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("shared-names-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        CellBase.documentRootPath = root.path
        CellBase.persistedCellMasterKey = Data(repeating: 0x51, count: 32)
        CellBase.defaultCellResolver = resolver
        let storage = TypedCellUtility(storage: FileSystemCellStorage())
        resolver.tcUtility = storage
        CellBase.typedCellUtility = storage
        let ephemeral = EphemeralIdentityVault()
        CellBase.defaultIdentityVault = ephemeral
        let identity = await ephemeral.identity(for: "private", makeNewIfNotFound: true)
        owner = try XCTUnwrap(identity)
        await resolver.resetRuntimeStateForTesting()
    }

    override func tearDown() async throws {
        restore()
        await resolver.resetRuntimeStateForTesting()
        await BindingLocalCellRegistration.shared.ensureLocallyRegistered()
        try? FileManager.default.removeItem(at: root)
    }

    func testNewInstallationMayCreateAndFindsTheSameCellAfterRestart() async throws {
        let state = await BindingSharedCellNames.prepare(on: resolver)
        XCTAssertEqual(state, .ready)
        let created = try await issuers()
        await restart()
        let again = await BindingSharedCellNames.prepare(on: resolver)
        XCTAssertEqual(again, .ready)
        let found = try await issuers()
        XCTAssertEqual(found.uuid, created.uuid)
    }

    func testUpgradeKeepsTheStoredCellWhenItIsLookedUpBeforeThePorthole() async throws {
        let stored = try await makeEarlierInstallation()
        try writeTable(["TrustedIssuers": stored, "Chat": UUID().uuidString], porthole: UUID().uuidString)
        let bytes = try cellBytes(stored)

        let state = await BindingSharedCellNames.prepare(on: resolver)
        XCTAssertEqual(state, .ready)
        let found = try await issuers()
        XCTAssertEqual(found.uuid, stored)
        let foundOwner = try await found.getOwner(requester: owner)
        XCTAssertTrue(foundOwner.referencesSameSigningIdentity(as: owner))
        XCTAssertEqual(try cellBytes(stored), bytes)
        let register = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: registerURL))
        XCTAssertEqual(register, ["TrustedIssuers": stored])

        await restart()
        await BindingSharedCellNames.prepare(on: resolver)
        let afterRestart = try await issuers()
        XCTAssertEqual(afterRestart.uuid, stored)
    }

    func testMissingTableCreatesNothing() async throws {
        let stored = try await makeEarlierInstallation()
        try await assertUnavailable(.tableMissing, keeping: stored)
    }

    func testUnreadableTableCreatesNothingAndIsKept() async throws {
        let stored = try await makeEarlierInstallation()
        let table = try writeTable(["TrustedIssuers": stored], porthole: UUID().uuidString)
        try Data("not json".utf8).write(to: table)
        try await assertUnavailable(.tableUnreadable, keeping: stored)
        XCTAssertEqual(try Data(contentsOf: table), Data("not json".utf8))
    }

    func testNameThatEarlierVersionsDroppedCreatesNothing() async throws {
        let stored = try await makeEarlierInstallation()
        try writeTable(["Chat": UUID().uuidString], porthole: UUID().uuidString)
        try await assertUnavailable(.nameMissing, keeping: stored)
    }

    func testTwoTablesThatDisagreeCreateNothing() async throws {
        let stored = try await makeEarlierInstallation()
        try writeTable(["TrustedIssuers": stored], porthole: UUID().uuidString, identity: "first")
        try writeTable(["TrustedIssuers": UUID().uuidString], porthole: UUID().uuidString, identity: "second")
        try await assertUnavailable(.conflict, keeping: stored)
    }

    func testTableThatPointsAtAMissingCellCreatesNothing() async throws {
        let stored = try await makeEarlierInstallation()
        try writeTable(["TrustedIssuers": UUID().uuidString], porthole: UUID().uuidString)
        try await assertUnavailable(.cellMissing, keeping: stored)
    }

    func testEveryStoredSharedCellOfTheAppIsCovered() async throws {
        restore()
        await resolver.resetRuntimeStateForTesting()
        await BindingLocalCellRegistration.shared.ensureLocallyRegistered()
        let names = await BindingSharedCellNames.persistentSharedNames(on: resolver, requester: owner)
        XCTAssertEqual(names.sorted(), BindingSharedCellNames.persistentNames.sorted())
    }

    func testAppStartPreparesTheRegister() async throws {
        await BindingRuntimeBootstrap.ensureInfrastructureBaseline()
        let started = URL(fileURLWithPath: try XCTUnwrap(CellBase.documentRootPath))
        XCTAssertEqual(BindingSharedCellNames.storedNames(in: started), .registered)
    }

    // MARK: Helpers

    private var registerURL: URL { root.appendingPathComponent(BindingSharedCellNames.registerFilename) }

    /// A stored TrustedIssuers as an earlier version left it: no shared register.
    private func makeEarlierInstallation() async throws -> String {
        try await registerIssuers()
        let cell = try await issuers()
        try FileManager.default.removeItem(at: registerURL)
        // After the file is gone, so the resolver does not remember its content.
        await resolver.resetRuntimeStateForTesting()
        return cell.uuid
    }

    private func restart() async {
        await resolver.resetRuntimeStateForTesting()
        try? await registerIssuers()
    }

    private func registerIssuers() async throws {
        try await resolver.addCellResolve(
            name: "TrustedIssuers", cellScope: .scaffoldUnique, persistency: .persistant,
            identityDomain: "private", type: TrustedIssuerCell.self
        )
    }

    private func issuers() async throws -> Emit {
        try? await registerIssuers()
        return try await resolver.cellAtEndpoint(endpoint: "cell:///TrustedIssuers", requester: owner)
    }

    private func cellBytes(_ uuid: String) throws -> Data {
        try Data(contentsOf: root.appendingPathComponent("CellsContainer/\(uuid)/typedCell.json"))
    }

    @discardableResult
    private func writeTable(_ table: [String: String], porthole: String, identity: String = "owner") throws -> URL {
        let registerURL = root.appendingPathComponent("OwnerBoundCellRegister.json")
        var register = (try? JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: registerURL))) ?? [:]
        register[identity] = ["Porthole": porthole]
        try JSONEncoder().encode(register).write(to: registerURL)
        let folder = root.appendingPathComponent("CellsContainer/\(porthole)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("NamedEmitters.json")
        try JSONEncoder().encode(table).write(to: url)
        return url
    }

    private func assertUnavailable(
        _ reason: BindingSharedCellNames.Reason, keeping stored: String,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let container = root.appendingPathComponent("CellsContainer").path
        let before = try FileManager.default.contentsOfDirectory(atPath: container).sorted()
        let bytes = try cellBytes(stored)

        let state = await BindingSharedCellNames.prepare(on: resolver)
        XCTAssertEqual(state, .unavailable(reason), file: file, line: line)
        do {
            _ = try await issuers()
            XCTFail("a new Cell would hide the stored one", file: file, line: line)
        } catch CellSetupError.persistedCellUnavailable {}

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: container).sorted(), before, file: file, line: line)
        XCTAssertEqual(try cellBytes(stored), bytes, file: file, line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: registerURL.path), file: file, line: line)
    }
}
