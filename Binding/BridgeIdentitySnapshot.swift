import CellBase
import Foundation

/// HD-0527 AP0: which identities the bridge involves, shown read-only in Feilsøking.
/// Four lines: the startup vault's "private", the Face ID vault's "private" (only when it is
/// already unlocked, so reading never triggers a Face ID prompt), the operator the agent is
/// paired with, and the identity the active surface uses as requester. Only public data:
/// display name, short UUID and the key fingerprint the pairing uses. Nothing is written.
nonisolated struct BridgeIdentitySnapshot: Equatable, Sendable {
    nonisolated enum Line: Equatable, Sendable {
        case identity(name: String, uuid: String, publicKey: String?)
        case notUnlocked
        case unavailable(String)

        var publicKey: String? {
            if case let .identity(_, _, key) = self { return key }
            return nil
        }

        var uuid: String? {
            if case let .identity(_, uuid, _) = self { return uuid }
            return nil
        }

        /// One line of text: never a private key, only name, short UUID and fingerprint.
        var text: String {
            switch self {
            case let .identity(name, uuid, key):
                let shortUUID = String(uuid.prefix(8)).uppercased()
                let fingerprint = key.map(ToolLinkCrypto.fingerprint(of:)) ?? "ingen nøkkel"
                return "\(name.isEmpty ? "uten navn" : name) · \(shortUUID) · \(fingerprint)"
            case .notUnlocked:
                return "ikke låst opp"
            case let .unavailable(reason):
                return reason
            }
        }

        static func describing(_ identity: Identity?, missing: String) -> Line {
            guard let identity else { return .unavailable(missing) }
            return .identity(name: identity.displayName, uuid: identity.uuid, publicKey: ToolLinkSigner.publicKey(of: identity))
        }
    }

    nonisolated enum Comparison: String, Equatable, Sendable {
        case same = "like"
        case different = "ulike"
        case unknown = "kan ikke sammenlignes"
    }

    var startupVault: Line
    var faceIDVault: Line
    /// From the agent's pairing file (UUID) and the agent's own report of its owner key.
    var pairedOperator: Line
    var surfaceRequester: Line

    static func compare(_ lhs: Line, _ rhs: Line) -> Comparison {
        if let left = lhs.publicKey, let right = rhs.publicKey { return left == right ? .same : .different }
        if let left = lhs.uuid, let right = rhs.uuid, left.isEmpty == false, right.isEmpty == false {
            return left.caseInsensitiveCompare(right) == .orderedSame ? .same : .different
        }
        return .unknown
    }

    var startupMatchesFaceID: Comparison { Self.compare(startupVault, faceIDVault) }
    var surfaceMatchesOperator: Comparison { Self.compare(surfaceRequester, pairedOperator) }

    var rows: [(title: String, value: String)] {
        [
            ("Oppstartshvelvet «private»", startupVault.text),
            ("Face ID-hvelvet «private»", faceIDVault.text),
            ("Operatør i agentens paring", pairedOperator.text),
            ("Flatens identitet mot agenten", surfaceRequester.text),
            ("Linje 1 og 2", startupMatchesFaceID.rawValue),
            ("Flaten og operatøren", surfaceMatchesOperator.rawValue)
        ]
    }

    /// The operator line: the agent's report of its owner key wins over the pairing file,
    /// because the key is what the agent checks. The file alone gives only a UUID.
    static func operatorLine(pairingFileUUID: String?, ownerKeyAtAgent: String?) -> Line {
        if let ownerKeyAtAgent, ownerKeyAtAgent.isEmpty == false {
            return .identity(name: "paret operatør", uuid: pairingFileUUID ?? "", publicKey: ownerKeyAtAgent)
        }
        if let pairingFileUUID, pairingFileUUID.isEmpty == false {
            return .identity(name: "paret operatør (fra paringsfila)", uuid: pairingFileUUID, publicKey: nil)
        }
        return .unavailable("ikke lesbar (agenten svarte ikke og paringsfila er ikke synlig for appen)")
    }

    /// Collects the four lines. `faceIDVault` is passed only when it is already the default vault,
    /// that is after a successful Face ID; otherwise the line is «ikke låst opp» and nothing is asked.
    static func collect(
        startupVault: IdentityVaultProtocol,
        unlockedFaceIDVault: IdentityVaultProtocol?,
        pairingFileUUID: String?,
        ownerKeyAtAgent: String?,
        surfaceRequester: Identity?
    ) async -> BridgeIdentitySnapshot {
        let startup = await startupVault.identity(for: "private", makeNewIfNotFound: false)
        let faceID: Line
        if let unlockedFaceIDVault {
            faceID = .describing(
                await unlockedFaceIDVault.identity(for: "private", makeNewIfNotFound: false),
                missing: "ingen «private» i Face ID-hvelvet"
            )
        } else {
            faceID = .notUnlocked
        }
        return BridgeIdentitySnapshot(
            startupVault: .describing(startup, missing: "ingen «private» i oppstartshvelvet"),
            faceIDVault: faceID,
            pairedOperator: operatorLine(pairingFileUUID: pairingFileUUID, ownerKeyAtAgent: ownerKeyAtAgent),
            surfaceRequester: .describing(surfaceRequester, missing: "flaten har ingen requester")
        )
    }

    /// HD-0527 AP4(a): the bridge check is red unless the key the surface signs with is the
    /// owner key the agent itself reports. Returns the reason when it is not, nil when equal.
    static func operatorMismatch(requesterKey: String?, agentOwnerKey: String?) -> String? {
        guard let requesterKey, requesterKey.isEmpty == false else {
            return "Flaten har ingen offentlig signeringsnøkkel å sammenligne med agentens paring."
        }
        guard let agentOwnerKey, agentOwnerKey.isEmpty == false else {
            return "Agenten oppga ingen paret eiernøkkel, så nøkkelen flaten bruker (\(ToolLinkCrypto.fingerprint(of: requesterKey))) kan ikke bekreftes."
        }
        guard requesterKey == agentOwnerKey else {
            return "Flaten signerer med nøkkel \(ToolLinkCrypto.fingerprint(of: requesterKey)), men agenten er paret med \(ToolLinkCrypto.fingerprint(of: agentOwnerKey))."
        }
        return nil
    }
}
