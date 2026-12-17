import SwiftUI
import Combine
import CellBase
import CellApple

enum BindingDiagnosticSeverity: String, Hashable {
    case info
    case warning
    case error

    var tint: Color {
        switch self {
        case .info:
            return .accentColor
        case .warning:
            return .orange
        case .error:
            return .red
        }
    }

    var symbolName: String {
        switch self {
        case .info:
            return "info.circle.fill"
        case .warning:
            return "exclamationmark.triangle.fill"
        case .error:
            return "xmark.octagon.fill"
        }
    }
}

struct BindingDiagnosticEntry: Identifiable, Hashable {
    let id = UUID()
    var timestamp: Date
    let severity: BindingDiagnosticSeverity
    let domain: String
    let message: String
    var occurrenceCount: Int = 1
}

struct CellConfigurationValidationIssue: Identifiable, Hashable {
    let id = UUID()
    let severity: BindingDiagnosticSeverity
    let title: String
    let detail: String
}

struct CellConfigurationValidationReport: Hashable {
    let configurationName: String
    let referenceCount: Int
    let bindingValueCount: Int
    let referencedLabels: [String]
    let unusedLabels: [String]
    let issues: [CellConfigurationValidationIssue]

    var errorCount: Int {
        issues.filter { $0.severity == .error }.count
    }

    var warningCount: Int {
        issues.filter { $0.severity == .warning }.count
    }
}

enum CellConfigurationValidationService {
    private struct CollectedBindingValue: Hashable {
        let value: String
        let insideFlowElementContext: Bool
    }

    private static let referenceSensitiveKeys: Set<String> = [
        "keypath",
        "sourceKeypath",
        "targetKeypath",
        "valueKeypath",
        "stateKeypath",
        "actionKeypath",
        "topic",
        "url",
        "selectionValueKeypath",
        "selectionStateKeypath",
        "selectionActionKeypath",
        "activationActionKeypath"
    ]

    private static let ownerAccessAffordanceElements: Set<String> = [
        "Button",
        "Reference",
        "TextArea",
        "TextField",
        "List",
        "Grid",
        "Picker",
        "Tabs"
    ]

    private static let ownerAccessAffordanceKeys: Set<String> = [
        "label",
        "keypath",
        "url",
        "payload",
        "placeholder",
        "sourceKeypath",
        "targetKeypath",
        "topic",
        "tabsKeypath",
        "selectionActionKeypath",
        "activationActionKeypath"
    ]

    private static let ownerAccessAffordanceNeedles: [String] = [
        "co-pilot",
        "copilot",
        "chat",
        "chathub",
        "entity",
        "entityanchor",
        "entityextension",
        "owner",
        "ownentity",
        "egen entitet",
        "min entitet",
        "eier-entitet",
        "eierentitet",
        "assistent"
    ]

    static func validate(_ configuration: CellConfiguration) -> CellConfigurationValidationReport {
        let references = configuration.cellReferences ?? []
        let trimmedLabels = references
            .map { $0.label.trimmingCharacters(in: .whitespacesAndNewlines) }
        let topLevelLabels = trimmedLabels.filter { !$0.isEmpty }
        let duplicateLabels = Dictionary(grouping: topLevelLabels, by: { $0 })
            .filter { $1.count > 1 }
            .keys
            .sorted()
        let blankLabelCount = trimmedLabels.count - topLevelLabels.count
        let bindingValues = referencedValues(in: configuration.skeleton)
        let usageReport = ReferenceUsageAnalyzer.analyze(
            skeleton: configuration.skeleton,
            references: references
        )

        var issues: [CellConfigurationValidationIssue] = []

        if configuration.skeleton == nil {
            issues.append(
                CellConfigurationValidationIssue(
                    severity: .error,
                    title: "Mangler skeleton",
                    detail: "Konfigurasjonen kan ikke rendres uten et skeleton-tre."
                )
            )
        }

        if references.isEmpty && !bindingValues.isEmpty {
            issues.append(
                CellConfigurationValidationIssue(
                    severity: .error,
                    title: "Mangler CellReferences",
                    detail: "Skeletonet peker på \(bindingValues.count) keypaths eller topics, men konfigurasjonen har ingen top-level references."
                )
            )
        }

        if blankLabelCount > 0 {
            issues.append(
                CellConfigurationValidationIssue(
                    severity: .error,
                    title: "Tom reference-label",
                    detail: "\(blankLabelCount) reference(r) mangler label. Skeleton-keypaths kan da ikke matches stabilt."
                )
            )
        }

        if !duplicateLabels.isEmpty {
            issues.append(
                CellConfigurationValidationIssue(
                    severity: .error,
                    title: "Dupliserte labels",
                    detail: duplicateLabels.joined(separator: ", ")
                )
            )
        }

        let invalidEndpoints = references
            .map(\.endpoint)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { endpoint in
                guard !endpoint.isEmpty else { return true }
                guard let scheme = URLComponents(string: endpoint)?.scheme?.lowercased() else { return true }
                return !["cell", "ws", "wss"].contains(scheme)
            }

        if !invalidEndpoints.isEmpty {
            issues.append(
                CellConfigurationValidationIssue(
                    severity: .warning,
                    title: "Uvanlige endpoints",
                    detail: invalidEndpoints.prefix(3).joined(separator: ", ")
                )
            )
        }

        let unresolvedBindings = unresolvedBindingValues(bindingValues, labels: Set(topLevelLabels))
        if !unresolvedBindings.isEmpty {
            issues.append(
                CellConfigurationValidationIssue(
                    severity: .error,
                    title: "Bindings uten matchende reference",
                    detail: unresolvedBindings.prefix(4).joined(separator: ", ")
                )
            )
        }

        if !usageReport.unusedTopLevelLabels.isEmpty {
            issues.append(
                CellConfigurationValidationIssue(
                    severity: .warning,
                    title: "Ubrukte references",
                    detail: usageReport.unusedTopLevelLabels.sorted().joined(separator: ", ")
                )
            )
        }

        if let sourceEndpoint = configuration.discovery?.sourceCellEndpoint?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !sourceEndpoint.isEmpty,
           !references.contains(where: { endpointIdentity($0.endpoint) == endpointIdentity(sourceEndpoint) })
        {
            issues.append(
                CellConfigurationValidationIssue(
                    severity: .info,
                    title: "Discovery skiller seg fra references",
                    detail: "Discovery peker på \(sourceEndpoint), men ingen top-level reference bruker samme endpoint."
                )
            )
        }

        if configuration.skeleton != nil,
           !hasOwnerEntityAccessAffordance(in: configuration)
        {
            issues.append(
                CellConfigurationValidationIssue(
                    severity: .warning,
                    title: "Mangler eier-entitet tilgang",
                    detail: "Produksjons-skeletons bør ha en synlig vei til egen entitet, Co-Pilot eller en dokumentert shell-affordance, ellers kan AI-/brukerredigert UI låse brukeren ute."
                )
            )
        }

        if issues.isEmpty {
            issues.append(
                CellConfigurationValidationIssue(
                    severity: .info,
                    title: "Ingen åpenbare strukturelle feil",
                    detail: "Skeleton, references og labels ser konsistente ut i denne lokale valideringen."
                )
            )
        }

        let presentationSafeIssues = issues.map { issue in
            CellConfigurationValidationIssue(
                severity: issue.severity,
                title: issue.title,
                detail: CellConfigurationEndpointRetargeting.redactedTextForDisplay(issue.detail)
            )
        }

        return CellConfigurationValidationReport(
            configurationName: configuration.name,
            referenceCount: references.count,
            bindingValueCount: bindingValues.count,
            referencedLabels: usageReport.referencedLabels.sorted(),
            unusedLabels: usageReport.unusedTopLevelLabels.sorted(),
            issues: presentationSafeIssues
        )
    }

    private static func unresolvedBindingValues(_ values: [CollectedBindingValue], labels: Set<String>) -> [String] {
        var result: [String] = []
        for value in values {
            guard let label = inferredLabel(from: value.value) else { continue }
            guard !labels.contains(label) else { continue }
            // Bindings inside flowElementSkeleton are relative to the current item snapshot,
            // so they are not expected to resolve against top-level CellReference labels.
            if value.insideFlowElementContext {
                continue
            }
            if !result.contains(value.value) {
                result.append(value.value)
            }
        }
        return result
    }

    private static func inferredLabel(from bindingValue: String) -> String? {
        let trimmed = bindingValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("cell:///Porthole/") {
            let remainder = String(trimmed.dropFirst("cell:///Porthole/".count))
            return remainder.split(separator: ".").first.map(String.init)
        }

        if trimmed.hasPrefix("cell://") || trimmed.hasPrefix("ws://") || trimmed.hasPrefix("wss://") || trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return nil
        }

        guard trimmed.contains(".") else { return nil }
        return trimmed.split(separator: ".").first.map(String.init)
    }

    private static func endpointIdentity(_ endpoint: String) -> String {
        endpoint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func hasOwnerEntityAccessAffordance(in configuration: CellConfiguration) -> Bool {
        guard let skeleton = configuration.skeleton,
              let rawObject = rawObject(from: skeleton)
        else {
            return false
        }
        return containsOwnerEntityAccessAffordance(in: rawObject)
    }

    private static func containsOwnerEntityAccessAffordance(in value: Any) -> Bool {
        switch value {
        case let dictionary as [String: Any]:
            if dictionary.count == 1,
               let elementName = dictionary.keys.first,
               let payload = dictionary[elementName] as? [String: Any]
            {
                if payloadIsHidden(payload) {
                    return false
                }
                if ownerAccessAffordanceElements.contains(elementName),
                   payloadContainsOwnerAccessSignal(payload)
                {
                    return true
                }
            }

            for child in dictionary.values {
                if containsOwnerEntityAccessAffordance(in: child) {
                    return true
                }
            }
            return false
        case let array as [Any]:
            return array.contains { containsOwnerEntityAccessAffordance(in: $0) }
        default:
            return false
        }
    }

    private static func payloadIsHidden(_ payload: [String: Any]) -> Bool {
        guard let modifiers = payload["modifiers"] as? [String: Any] else {
            return false
        }
        return modifiers["hidden"] as? Bool == true
    }

    private static func payloadContainsOwnerAccessSignal(_ payload: [String: Any]) -> Bool {
        for (key, value) in payload where ownerAccessAffordanceKeys.contains(key) {
            if valueContainsOwnerAccessSignal(value) {
                return true
            }
        }
        return false
    }

    private static func valueContainsOwnerAccessSignal(_ value: Any) -> Bool {
        switch value {
        case let string as String:
            let normalized = normalizeOwnerAccessSignal(string)
            return ownerAccessAffordanceNeedles
                .map { normalizeOwnerAccessSignal($0) }
                .contains(where: { needle in
                    !needle.isEmpty && normalized.contains(needle)
                })
        case let dictionary as [String: Any]:
            return dictionary.values.contains { valueContainsOwnerAccessSignal($0) }
        case let array as [Any]:
            return array.contains { valueContainsOwnerAccessSignal($0) }
        default:
            return false
        }
    }

    private static func normalizeOwnerAccessSignal(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
    }

    private static func referencedValues(in skeleton: SkeletonElement?) -> [CollectedBindingValue] {
        guard let skeleton,
              let rawObject = rawObject(from: skeleton)
        else {
            return []
        }

        var collected: [CollectedBindingValue] = []
        collectValues(from: rawObject, into: &collected)
        return collected
    }

    private static func rawObject<T: Encodable>(from value: T) -> Any? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private static func collectValues(
        from value: Any,
        into collected: inout [CollectedBindingValue],
        insideDispatchActionPayload: Bool = false,
        insideFlowElementContext: Bool = false,
        insideNavigationButton: Bool = false
    ) {
        switch value {
        case let dictionary as [String: Any]:
            let keypathValue = (dictionary["keypath"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let isDispatchActionContainer = keypathValue == "dispatchAction" ||
                keypathValue?.hasSuffix(".dispatchAction") == true
            for (key, child) in dictionary {
                let childInsideDispatchActionPayload = insideDispatchActionPayload || (isDispatchActionContainer && key == "payload")
                let childInsideFlowElementContext = insideFlowElementContext || key == "flowElementSkeleton"
                let childInsideNavigationButton = insideNavigationButton || (key == "Button" && isSafeNavigationButtonPayload(child))
                if let stringValue = child as? String,
                   referenceSensitiveKeys.contains(key) {
                    if insideDispatchActionPayload && key == "keypath" {
                        continue
                    }
                    if insideNavigationButton && (key == "keypath" || key == "url") {
                        continue
                    }
                    collected.append(
                        CollectedBindingValue(
                            value: stringValue,
                            insideFlowElementContext: insideFlowElementContext
                        )
                    )
                } else {
                    collectValues(
                        from: child,
                        into: &collected,
                        insideDispatchActionPayload: childInsideDispatchActionPayload,
                        insideFlowElementContext: childInsideFlowElementContext,
                        insideNavigationButton: childInsideNavigationButton
                    )
                }
            }
        case let array as [Any]:
            for child in array {
                collectValues(
                    from: child,
                    into: &collected,
                    insideDispatchActionPayload: insideDispatchActionPayload,
                    insideFlowElementContext: insideFlowElementContext,
                    insideNavigationButton: insideNavigationButton
                )
            }
        default:
            break
        }
    }

    private static func isSafeNavigationButtonPayload(_ value: Any) -> Bool {
        guard let payload = value as? [String: Any],
              let keypath = payload["keypath"] as? String,
              let label = payload["label"] as? String,
              let url = payload["url"] as? String
        else {
            return false
        }
        let button = SkeletonButton(keypath: keypath, label: label, url: url)
        return SkeletonButtonNavigation.resolveURL(
            for: button,
            relativeTo: URL(string: "https://binding-navigation.invalid")
        ) != nil
    }
}

@MainActor
final class BindingRuntimeDiagnostics: ObservableObject {
    static let shared = BindingRuntimeDiagnostics()
    private static let maximumEntries = 140

    @Published var panelVisible = false
    @Published private(set) var entries: [BindingDiagnosticEntry] = []
    @Published private(set) var validationReport: CellConfigurationValidationReport?

    private var configured = false
    private var previousHandler: ((CellBase.DiagnosticLogDomain, String) -> Void)?

    private init() {}

    func configureIfNeeded() {
        guard !configured else { return }
        configured = true
        previousHandler = CellBase.diagnosticLogHandler
        CellBase.enabledDiagnosticLogDomains.formUnion([.resolver, .skeleton, .flow, .identity, .agreement])

        CellBase.diagnosticLogHandler = { [weak self] domain, message in
            let safeMessage = CellConfigurationEndpointRetargeting.redactedTextForDisplay(message)
            self?.previousHandler?(domain, safeMessage)
            Task { @MainActor [weak self] in
                guard let self else {
                    return
                }
                guard self.panelVisible else {
                    return
                }
                guard !Self.shouldSuppress(domain: domain, message: safeMessage) else {
                    return
                }
                self.append(
                    severity: Self.severity(for: domain, message: safeMessage),
                    domain: domain.rawValue,
                    message: safeMessage
                )
            }
        }
    }

    func record(
        severity: BindingDiagnosticSeverity = .info,
        domain: String = "binding",
        message: String
    ) {
        append(severity: severity, domain: domain, message: message)
    }

    func refreshValidation(for configuration: CellConfiguration?) {
        validationReport = configuration.map(CellConfigurationValidationService.validate)
    }

    func clearLogs() {
        entries.removeAll()
    }

    func handleMemoryPressure() {
        let retained = Array(entries.prefix(24))
        entries = retained
    }

    private func append(
        severity: BindingDiagnosticSeverity,
        domain: String,
        message: String
    ) {
        let now = Date()
        let safeMessage = CellConfigurationEndpointRetargeting.redactedTextForDisplay(message)
        if let existingIndex = entries.firstIndex(where: {
            $0.severity == severity &&
                $0.domain == domain &&
                $0.message == safeMessage
        }) {
            var existing = entries.remove(at: existingIndex)
            existing.timestamp = now
            existing.occurrenceCount += 1
            entries.insert(existing, at: 0)
            return
        }

        let entry = BindingDiagnosticEntry(
            timestamp: now,
            severity: severity,
            domain: domain,
            message: safeMessage
        )
        entries.insert(entry, at: 0)
        if entries.count > Self.maximumEntries {
            entries.removeLast(entries.count - Self.maximumEntries)
        }
    }

    private static func severity(
        for domain: CellBase.DiagnosticLogDomain,
        message: String
    ) -> BindingDiagnosticSeverity {
        let normalized = message.lowercased()
        if normalized.contains("failed") ||
            normalized.contains("timeout") ||
            normalized.contains("notfound") ||
            normalized.contains("denied") ||
            normalized.contains("bad response from the server") ||
            normalized.contains("notconnected") ||
            normalized.contains("502") {
            return .error
        }
        if normalized.contains("skip") || normalized.contains("missing") || normalized.contains("reconnect") || normalized.contains("fallback") {
            return .warning
        }
        switch domain {
        case .resolver, .skeleton:
            return .warning
        default:
            return .info
        }
    }

    private static func shouldSuppress(
        domain: CellBase.DiagnosticLogDomain,
        message: String
    ) -> Bool {
        guard domain == .skeleton else {
            return false
        }

        return message.hasPrefix("SkeletonText loading cellName=") ||
            message.hasPrefix("SkeletonText loading keypath=") ||
            message.hasPrefix("SkeletonText fetched content for keypath=")
    }
}

struct BindingDiagnosticsPanel: View {
    @ObservedObject var diagnostics: BindingRuntimeDiagnostics
    let bridgeStatus: LightweightBridgeConnectionStatus?
    let onRefreshValidation: () -> Void
    let runtimeIdentityTitle: String
    let runtimeIdentitySubtitle: String
    let onResetToDemoLauncher: () -> Void

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        let panelShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Label("Debug", systemImage: "ladybug.fill")
                    .font(.headline)
                Spacer(minLength: 0)
                Button("Refresh") {
                    onRefreshValidation()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button {
                    diagnostics.panelVisible = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            if let bridgeStatus {
                diagnosticChip(
                    title: bridgeStatus.titleText,
                    subtitle: bridgeStatus.subtitleText,
                    tint: bridgeStatus.tintColor
                )
            }

#if os(macOS)
            if BindingPersonalCopilotV1Policy.bridgeDiagnosticsEnabled {
                BindingBridgeCheck()
                BridgeIdentitySection()
            }
#endif

            diagnosticChip(
                title: runtimeIdentityTitle,
                subtitle: runtimeIdentitySubtitle,
                tint: .cyan
            )

            HStack(spacing: 8) {
                Button("Reset til Demo Launcher") {
                    onResetToDemoLauncher()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Spacer(minLength: 0)
            }

            if let report = diagnostics.validationReport {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(report.configurationName)
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 0)
                        if report.errorCount > 0 {
                            countBadge("\(report.errorCount) feil", tint: .red)
                        }
                        if report.warningCount > 0 {
                            countBadge("\(report.warningCount) advarsler", tint: .orange)
                        }
                    }

                    Text("\(report.referenceCount) references, \(report.bindingValueCount) bindings")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    ForEach(report.issues.prefix(5)) { issue in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: issue.severity.symbolName)
                                .foregroundStyle(issue.severity.tint)
                                .font(.caption)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(issue.title)
                                    .font(.caption.weight(.semibold))
                                Text(issue.detail)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                            }
                        }
                    }
                }
                .padding(10)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Runtime logg")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    Button("Clear") {
                        diagnostics.clearLogs()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                }

                if diagnostics.entries.isEmpty {
                    Text("Ingen diagnoselinjer ennå.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(diagnostics.entries.prefix(24)) { entry in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 8) {
                                        Text(Self.timestampFormatter.string(from: entry.timestamp))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                        Text(entry.domain.uppercased())
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(entry.severity.tint)
                                        if entry.occurrenceCount > 1 {
                                            countBadge("x\(entry.occurrenceCount)", tint: entry.severity.tint)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    Text(entry.message)
                                        .font(.caption2)
                                        .foregroundStyle(.primary)
                                        .textSelection(.enabled)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(entry.severity.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }
                    .frame(maxHeight: 280)
                    .clipped()
                }
            }
        }
        .padding(14)
#if os(macOS)
        .frame(width: 360, alignment: .leading)
#else
        .frame(maxWidth: .infinity, alignment: .leading)
#endif
        .background(.ultraThinMaterial, in: panelShape)
        .overlay {
            panelShape
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        }
        .compositingGroup()
        .clipShape(panelShape)
        .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
    }

    private func diagnosticChip(title: String, subtitle: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func countBadge(_ title: String, tint: Color) -> some View {
        Text(title)
            .font(.caption2.monospacedDigit())
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint.opacity(0.12), in: Capsule())
    }
}

#if os(macOS)
/// Status notifications are synchronous and can arrive off the main actor.
/// Watch the entire route: the resolver may already hold a connected bridge,
/// and BridgeBase.uuid becomes the cell's UUID after description discovery.
private nonisolated final class BindingBridgeCheckEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var connects = 0
    private var connected = 0
    private var frozen = false
    private var interrupted = false

    func receive(_ phase: LightweightBridgeConnectionStatus.Phase) {
        lock.withLock {
            switch phase {
            case .connecting: connects += 1
            case .connected: connected += 1
            case .failed, .reconnecting, .disconnected: interrupted = true
            }
            if frozen || connects > 1 || connected > 1 { interrupted = true }
        }
    }

    func checkAfterAdmission() throws {
        try lock.withLock {
            guard !interrupted else { throw BindingBridgeCheckFailure.connectionChanged }
            frozen = true
        }
    }
}

private nonisolated enum BindingBridgeCheckFailure: String, Error {
    case routeUnavailable = "Identitetsruten er utilgjengelig."
    case identityUnavailable = "Den aktive flaten mangler en requester med signeringsnøkkel."
    case requesterChanged = "Flaten skiftet requester under kontrollen."
    case unauthenticated = "Broen mangler en autentisert kanal."
    case connectionChanged = "En transporthendelse avbrøt kontrollen på identitetsruten."
    case invalidDescriptor = "Agenten returnerte en ugyldig identitetsbeskrivelse."
    case changedDescriptor = "Agentens identitet endret seg mellom lesingene."
}

/// AP4(a): the surface's key is not the owner key the agent reports.
private nonisolated struct BindingBridgeCheckKeyMismatch: Error, CustomStringConvertible {
    let description: String
}

@MainActor
private struct BindingBridgeCheck: View {
    @EnvironmentObject private var porthole: PortholeViewModel
    @State private var runID: UUID?
    @State private var status = ""

    var body: some View {
        VStack(alignment: .leading) {
            Button("Kontroller singelbroen") { runID = UUID() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(runID != nil)
            if !status.isEmpty {
                Text(status).font(.caption).textSelection(.enabled)
            }
        }
        .task(id: runID) {
            guard let id = runID else { return }
            var stage = "Henter identitet og rute"
            var checkedRequester: Identity?
            status = stage
            do {
                guard let requester = await porthole.executionRequesterIdentity(),
                      requester.signingPublicKeyFingerprint != nil else {
                    throw BindingBridgeCheckFailure.identityUnavailable
                }
                checkedRequester = requester
                let originalRequester = requester.publicIdentitySnapshot()
                guard let resolver = CellBase.defaultCellResolver as? CellResolver,
                      let endpoint = AgentLocalControlBridgeEndpointSupport.rewriteEndpoint("cell:///agent/identity"),
                      let route = URL(string: endpoint), route.scheme == "ws", route.query == nil else {
                    throw BindingBridgeCheckFailure.routeUnavailable
                }
                let events = BindingBridgeCheckEvents()
                let token = NotificationCenter.default.addObserver(
                    forName: .lightweightBridgeConnectionStatusDidChange, object: nil, queue: nil
                ) { notification in
                    guard let event = LightweightBridgeConnectionStatus(notification: notification),
                          let url = URL(string: event.endpoint),
                          url.deletingLastPathComponent().absoluteURL == route.appendingPathComponent("", isDirectory: true).absoluteURL else { return }
                    events.receive(event.phase)
                }
                defer { NotificationCenter.default.removeObserver(token) }
                try Task.checkCancellation()
                stage = "Sammenligner nøkkelen med agentens paring"
                status = stage
                let requesterKey = ToolLinkSigner.publicKey(of: requester)
                let links = BindingToolLinkController()
                if let requesterKey { await links.refresh(ownerKey: requesterKey, timeout: 5) }
                if let mismatch = BridgeIdentitySnapshot.operatorMismatch(
                    requesterKey: requesterKey, agentOwnerKey: links.ownerKeyReportedByAgent()
                ) {
                    throw BindingBridgeCheckKeyMismatch(description: mismatch)
                }
                try Task.checkCancellation()
                stage = "Åpner broen og inngår leseavtale"
                status = stage
                let emit = try await RemoteEndpointAccessSupport.resolveEmit(
                    endpoint: endpoint, resolver: resolver, requester: requester, accessLabel: "agentEnrollment.identityBridge"
                )
                guard let bridge = emit as? BridgeBase, bridge.hasAuthenticatedChannel else {
                    throw BindingBridgeCheckFailure.unauthenticated
                }
                try events.checkAfterAdmission()
                var identity: String?
                for index in 1...3 {
                    try Task.checkCancellation()
                    if index == 3 {
                        status = "To lesinger godkjent. Venter 60 sekunder før siste lesing."
                        try await Task.sleep(nanoseconds: 60_000_000_000)
                    }
                    stage = "Lesing \(index) av 3"
                    status = stage
                    try events.checkAfterAdmission()
                    let descriptor = try await bridge.get(keypath: "descriptor", requester: requester)
                    guard case let .object(fields) = descriptor,
                          case let .string(uuid)? = fields["identityUUID"], UUID(uuidString: uuid) != nil,
                          case let .string(publicKey)? = fields["publicKeyBase64URL"], !publicKey.isEmpty else {
                        throw BindingBridgeCheckFailure.invalidDescriptor
                    }
                    let observed = uuid + "." + publicKey
                    guard identity == nil || identity == observed else { throw BindingBridgeCheckFailure.changedDescriptor }
                    identity = observed
                    guard let activeRequester = await porthole.executionRequesterIdentity(),
                          originalRequester.referencesSameSigningIdentity(as: activeRequester) else {
                        throw BindingBridgeCheckFailure.requesterChanged
                    }
                    guard bridge.hasAuthenticatedChannel else { throw BindingBridgeCheckFailure.unauthenticated }
                    try events.checkAfterAdmission()
                }
                try Task.checkCancellation()
                finish(id, "Tre lesinger godkjent med flatens requester på samme bro, med 60 sekunders pause og null observerte brudd. Nøkkelen er den agenten er paret med.", .info)
            } catch {
                guard !Task.isCancelled else { return }
                // Name the error itself, not only its type: «Failure» told the owner nothing (HD-0527).
                var reason = (error as? BindingBridgeCheckFailure)?.rawValue ?? String(describing: error)
                if !(error is BindingBridgeCheckKeyMismatch), let cause = await Self.pairingCause(for: checkedRequester) {
                    reason += " " + cause
                }
                guard !Task.isCancelled else { return }
                finish(id, "\(stage) feilet. \(reason)", .error)
            }
        }
        .task(id: runID) {
            guard let id = runID else { return }
            do { try await Task.sleep(nanoseconds: 150_000_000_000) } catch { return }
            finish(id, "Tidsavbrudd. Siste trinn var «\(status)».", .error)
        }
        .onDisappear { runID = nil }
    }

    /// Why the agent turned the surface away, when the agent itself can tell: it admits one paired
    /// operator, and the surface may be using another identity (the owner after Face ID, while the
    /// agent was paired with the startup identity). The agent reports the paired key; nothing is guessed.
    private static func pairingCause(for requester: Identity?) async -> String? {
        guard let requester, let hereKey = ToolLinkSigner.publicKey(of: requester) else { return nil }
        let links = BindingToolLinkController()
        _ = await links.refresh(ownerKey: hereKey, timeout: 5)
        guard links.pairingState() == .elsewhere else { return nil }
        return "Årsak: HAVEN Agent er paret med en annen identitet enn den flaten bruker nå (nøkkel \(ToolLinkCrypto.fingerprint(of: hereKey))). "
            + "Løsning: åpne paringsvinduet (haven-agentd open-pairing-window), gå til «Utvid entiteten» og trykk «Par agenten med denne HAVEN-en»."
    }

    private func finish(_ id: UUID, _ message: String, _ severity: BindingDiagnosticSeverity) {
        guard runID == id else { return }
        status = message
        BindingRuntimeDiagnostics.shared.record(severity: severity, domain: "BridgeCell", message: message)
        runID = nil
    }
}
#endif

#if os(macOS)
/// HD-0527 AP0: the identities the bridge involves, read-only. Read once when the panel opens
/// and again when the owner presses «Les på nytt»; no timer. The Face ID vault is read only when
/// it is already the default vault (after Face ID), so this never prompts.
@MainActor
private struct BridgeIdentitySection: View {
    @EnvironmentObject private var porthole: PortholeViewModel
    @State private var snapshot: BridgeIdentitySnapshot?
    @State private var readID = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Identiteter").font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Button("Les på nytt") { readID = UUID() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if let snapshot {
                ForEach(snapshot.rows, id: \.title) { row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.title).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(row.value).textSelection(.enabled)
                    }
                    .font(.caption)
                }
            } else {
                Text("Leser identitetene …").font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: readID) {
            let surface = await porthole.executionRequesterIdentity()
            let defaultVault = CellBase.defaultIdentityVault
            let unlocked: IdentityVaultProtocol? = defaultVault is BindingStartupIdentityVault ? nil : defaultVault
            let links = BindingToolLinkController()
            if let surface, let key = ToolLinkSigner.publicKey(of: surface) {
                await links.refresh(ownerKey: key, timeout: 5)
            }
            let collected = await BridgeIdentitySnapshot.collect(
                startupVault: BindingStartupIdentityVault.shared,
                unlockedFaceIDVault: unlocked,
                pairingFileUUID: BindingToolLinkController.bridgeOperatorUUID(),
                ownerKeyAtAgent: links.ownerKeyReportedByAgent(),
                surfaceRequester: surface
            )
            guard !Task.isCancelled else { return }
            snapshot = collected
        }
    }
}
#endif
