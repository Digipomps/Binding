import XCTest
@testable import Binding

/// HD-0527 AP2 (M2) and AP4(a) (M4).
final class BridgeReleaseGateTests: XCTestCase {
    func testPairingAndBridgeCheckAreInDebugAndDeveloperIDButNotInTheAppStoreBuild() {
        let gate = { (debug: Bool, mac: Bool, direct: Bool, optIn: Bool) in
            BindingPersonalCopilotV1Policy.agentPairingEnabled(debugBuild: debug, macOS: mac, directDistribution: direct, workbenchOptIn: optIn)
        }
        // App Store archive: no AgentEnrollment, no bridge check.
        XCTAssertFalse(gate(false, true, false, false))
        // Developer ID (HAVENDirectDistribution = YES).
        XCTAssertTrue(gate(false, true, true, false))
        // The owner's Debug build.
        XCTAssertTrue(gate(true, true, false, false))
        // Explicit workbench opt-in.
        XCTAssertTrue(gate(false, true, false, true))
        // Never outside macOS, where no agent runs.
        XCTAssertFalse(gate(true, false, true, true))
    }

    func testDirectDistributionFlagIsReadFromInfoPlistValue() {
        XCTAssertTrue(BindingPersonalCopilotV1Policy.directDistributionEnabled(infoValue: "YES"))
        XCTAssertFalse(BindingPersonalCopilotV1Policy.directDistributionEnabled(infoValue: nil))
    }

    func testBridgeCheckIsRedWhenTheKeyDiffersFromThePairedOperator() {
        let here = ToolLinkCrypto.base64URL(Data(repeating: 1, count: 32))
        let there = ToolLinkCrypto.base64URL(Data(repeating: 2, count: 32))
        XCTAssertNil(BridgeIdentitySnapshot.operatorMismatch(requesterKey: here, agentOwnerKey: here))
        let mismatch = BridgeIdentitySnapshot.operatorMismatch(requesterKey: here, agentOwnerKey: there)
        XCTAssertNotNil(mismatch)
        XCTAssertTrue(mismatch?.contains(ToolLinkCrypto.fingerprint(of: there)) == true)
        XCTAssertNotNil(BridgeIdentitySnapshot.operatorMismatch(requesterKey: here, agentOwnerKey: nil))
        XCTAssertNotNil(BridgeIdentitySnapshot.operatorMismatch(requesterKey: nil, agentOwnerKey: here))
    }
}
