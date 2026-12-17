import XCTest
import Foundation
@testable import CellBase
@testable import Binding

/// HD-0527 AP0 (M1): Feilsøking shows which identities the bridge involves, read-only.
final class BridgeIdentitySnapshotTests: XCTestCase {
    func testSameKeyInBothVaultsIsReportedAsSame() async {
        let vault = MeetingTestIdentityVault()
        let owner = await vault.identity(for: "private", makeNewIfNotFound: true)
        let snapshot = await BridgeIdentitySnapshot.collect(
            startupVault: vault, unlockedFaceIDVault: vault,
            pairingFileUUID: nil, ownerKeyAtAgent: nil, surfaceRequester: owner
        )
        XCTAssertEqual(snapshot.startupMatchesFaceID, .same)
        XCTAssertEqual(snapshot.rows.first { $0.title == "Linje 1 og 2" }?.value, "like")
    }

    func testDifferentKeysAreReportedAsDifferent() async {
        let startup = MeetingTestIdentityVault()
        let faceID = MeetingTestIdentityVault()
        _ = await startup.identity(for: "private", makeNewIfNotFound: true)
        let other = await faceID.identity(for: "private", makeNewIfNotFound: true)
        // Same UUID pattern in both test vaults: the comparison must use the key, not the UUID.
        let snapshot = await BridgeIdentitySnapshot.collect(
            startupVault: startup, unlockedFaceIDVault: faceID,
            pairingFileUUID: nil, ownerKeyAtAgent: nil, surfaceRequester: other
        )
        XCTAssertEqual(snapshot.startupMatchesFaceID, .different)
    }

    func testLockedFaceIDVaultIsNotAskedAndShowsNotUnlocked() async {
        let startup = MeetingTestIdentityVault()
        _ = await startup.identity(for: "private", makeNewIfNotFound: true)
        let snapshot = await BridgeIdentitySnapshot.collect(
            startupVault: startup, unlockedFaceIDVault: nil,
            pairingFileUUID: nil, ownerKeyAtAgent: nil, surfaceRequester: nil
        )
        XCTAssertEqual(snapshot.faceIDVault, .notUnlocked)
        XCTAssertEqual(snapshot.faceIDVault.text, "ikke låst opp")
        XCTAssertEqual(snapshot.startupMatchesFaceID, .unknown)
    }

    func testReadingNeverCreatesAnIdentity() async {
        let empty = MeetingTestIdentityVault()
        let snapshot = await BridgeIdentitySnapshot.collect(
            startupVault: empty, unlockedFaceIDVault: empty,
            pairingFileUUID: nil, ownerKeyAtAgent: nil, surfaceRequester: nil
        )
        XCTAssertEqual(snapshot.startupVault, .unavailable("ingen «private» i oppstartshvelvet"))
        let created = await empty.identity(for: "private", makeNewIfNotFound: false)
        XCTAssertNil(created)
    }

    func testNoPrivateKeyInOutput() async throws {
        let vault = MeetingTestIdentityVault()
        let ownerValue = await vault.identity(for: "private", makeNewIfNotFound: true)
        let owner = try XCTUnwrap(ownerValue)
        let privateKeyValue = try await vault.privateKeyData(for: owner, role: .signing)
        let privateKey = try XCTUnwrap(privateKeyValue)
        let snapshot = await BridgeIdentitySnapshot.collect(
            startupVault: vault, unlockedFaceIDVault: vault,
            pairingFileUUID: owner.uuid, ownerKeyAtAgent: ToolLinkSigner.publicKey(of: owner), surfaceRequester: owner
        )
        let text = snapshot.rows.map { "\($0.title) \($0.value)" }.joined(separator: "\n")
        for encoding in [privateKey.base64EncodedString(), ToolLinkCrypto.base64URL(privateKey),
                         privateKey.map { String(format: "%02x", $0) }.joined()] {
            XCTAssertFalse(text.contains(encoding), "privat nøkkel i utdata")
        }
        // The public key itself is not printed either, only its short fingerprint.
        let publicKey = try XCTUnwrap(ToolLinkSigner.publicKey(of: owner))
        XCTAssertFalse(text.contains(publicKey))
        XCTAssertTrue(text.contains(ToolLinkCrypto.fingerprint(of: publicKey)))
    }

    func testSurfaceIsComparedWithTheKeyTheAgentReports() async throws {
        let vault = MeetingTestIdentityVault()
        let ownerValue = await vault.identity(for: "private", makeNewIfNotFound: true)
        let owner = try XCTUnwrap(ownerValue)
        let strangerValue = await MeetingTestIdentityVault().identity(for: "private", makeNewIfNotFound: true)
        let stranger = try XCTUnwrap(strangerValue)
        let paired = await BridgeIdentitySnapshot.collect(
            startupVault: vault, unlockedFaceIDVault: nil,
            pairingFileUUID: owner.uuid, ownerKeyAtAgent: ToolLinkSigner.publicKey(of: owner), surfaceRequester: owner
        )
        XCTAssertEqual(paired.surfaceMatchesOperator, .same)
        let elsewhere = await BridgeIdentitySnapshot.collect(
            startupVault: vault, unlockedFaceIDVault: nil,
            pairingFileUUID: owner.uuid, ownerKeyAtAgent: ToolLinkSigner.publicKey(of: stranger), surfaceRequester: owner
        )
        XCTAssertEqual(elsewhere.surfaceMatchesOperator, .different)
    }

    func testOperatorLineSaysWhenNothingIsReadable() {
        let line = BridgeIdentitySnapshot.operatorLine(pairingFileUUID: nil, ownerKeyAtAgent: nil)
        guard case let .unavailable(reason) = line else { return XCTFail("forventet «ikke lesbar»") }
        XCTAssertTrue(reason.hasPrefix("ikke lesbar"))
        let fileOnly = BridgeIdentitySnapshot.operatorLine(pairingFileUUID: "2705D1FB-0000-0000-0000-000000000000", ownerKeyAtAgent: nil)
        XCTAssertEqual(fileOnly.uuid, "2705D1FB-0000-0000-0000-000000000000")
        XCTAssertNil(fileOnly.publicKey)
    }
}
