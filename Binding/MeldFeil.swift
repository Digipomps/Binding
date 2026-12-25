import CellBase
import Foundation

/// The scaffold owns the form, draft, purpose consent and delivery. Binding
/// supplies only the fields that MeldFeilDraft.open can show before submission.
nonisolated enum MeldFeil {
    static let title = "Meld feil eller ønske"
    static let formID = "b8744d9b-5513-44c7-a252-7d871ceb36ea"

    static func isForm(_ configuration: CellConfiguration) -> Bool {
        guard configuration.uuid.lowercased() == formID,
              configuration.name == title,
              case .VStack? = configuration.skeleton,
              let references = configuration.cellReferences, references.count == 1,
              let reference = references.first, reference.label == "meldFeil",
              reference.subscribeFeed, reference.subscriptions.isEmpty,
              reference.setKeysAndValues == [KeyValue(key: "state")],
              configuration.discovery?.sourceCellName == "MeldFeilCell",
              configuration.discovery?.sourceCellEndpoint == reference.endpoint,
              let host = URLComponents(string: reference.endpoint)?.host,
              BindingPersonalCopilotV1Policy.approvedRemoteHosts.contains(host)
        else { return false }
        return reference.endpoint == "cell://\(host)/MeldFeil"
    }

    static func draft(
        help: Object, navigation: [String], lastError: String?,
        device: String, screen: CGSize, version: String, build: String,
        now: Date = Date(), language: String = Locale.preferredLanguages.first ?? Locale.current.identifier
    ) -> Object {
        let size = screen.width > 0 && screen.height > 0
            ? ", \(Int(screen.width)) × \(Int(screen.height)) pt" : ""
        var fields: Object = [
            "client": .string("Binding, \(device)\(size)"),
            "version": .string("\(version) (\(build))"),
            "timestamp": .string(now.ISO8601Format()),
            "language": .string(language)
        ]
        for key in ["activeSurfaceName", "surfaceDescription"] {
            if case let .string(value)? = help[key] {
                fields[key] = .string(displayText(value))
            }
        }
        if case let .string(mode)? = help["editorMode"] {
            fields["editorMode"] = .string(mode == "edit" ? "Redigering" : "Visning")
        }
        if case let .string(endpoint)? = help["sourceEndpoint"],
           let source = portableCellName(endpoint) {
            fields["sourceCellEndpoint"] = .string(source)
        }
        var stack = navigation.map(displayText)
        if !stack.isEmpty, case let .string(active)? = fields["activeSurfaceName"], stack.last != active {
            stack.append(active)
        }
        fields["navigationStack"] = .list(stack.map(ValueType.string))
        if let lastError {
            fields["lastError"] = .string(displayText(lastError))
        }
        return fields
    }

    // Reconstruct the portable name only. Never copy credentials, host,
    // arbitrary URL paths, query parameters or fragments into the draft.
    private static func portableCellName(_ endpoint: String) -> String? {
        guard let parts = URLComponents(string: endpoint),
              let scheme = parts.scheme?.lowercased(), ["cell", "ws", "wss"].contains(scheme)
        else { return nil }
        let path = parts.percentEncodedPath.split(separator: "/")
        guard path.count == 1 || (path.count == 2 && path.first == "bridgehead"),
              let name = path.last.map(String.init),
              name.range(of: #"^[A-Za-z][A-Za-z0-9_-]{0,79}$"#, options: .regularExpression) != nil
        else { return nil }
        return "cell:///" + name
    }

    private static func displayText(_ text: String) -> String {
        let withoutLinks = text.replacingOccurrences(
            of: #"(?i)(?:[a-z][a-z0-9+.-]*://|www\.|//)\S+|[?#]\S+"#,
            with: "[lenke]", options: .regularExpression
        )
        return CellConfigurationEndpointRetargeting.redactedTextForDisplay(withoutLinks)
    }
}
