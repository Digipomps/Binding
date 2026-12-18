//
//  WebButlerSource.swift
//  Binding
//
//  Butler-paritet (Kjetil 18.12.2026 14:38Z): «vi skal ha den samme butler
//  opplevelsen i app som på web». Web-Butleren er konfigurasjonen «Co-Pilot Chat»
//  på cell:///PersonalChatHub i CellScaffold-katalogen
//  (PersonalCopilotConfigurationFactory). Appen henter den samme konfigurasjonen
//  fra samme katalog i stedet for å bruke en innebygd kopi. Hentes den ikke, vises
//  årsaken: appen faller ikke stille tilbake til en gammel flate.
//

import Foundation
import CellBase

enum BindingWebButlerSource {
    static let configurationName = "Co-Pilot Chat"
    static let sourceCellName = "personalchathub"
    static let localChatHubEndpoint = "cell:///PersonalChatHub"
    static let catalogEndpointOverrideKey = "BINDING_BUTLER_CATALOG_ENDPOINT"
    static let productionCatalogEndpoint = "cell://haven.digipomps.org/ConfigurationCatalog"
    static let stagingCatalogEndpoint = "cell://staging.haven.digipomps.org/ConfigurationCatalog"

    enum Failure: Error, Equatable {
        case runtimeUnavailable
        case catalogUnavailable(endpoint: String, reason: String)
        case missingInCatalog(endpoint: String)
        case rejected(reason: String)

        var message: String {
            switch self {
            case .runtimeUnavailable:
                return "Butleren kunne ikke hentes: HAVEN-runtime eller identiteten er ikke klar."
            case let .catalogUnavailable(endpoint, reason):
                return "Butleren kunne ikke hentes fra \(endpoint): \(reason)"
            case let .missingInCatalog(endpoint):
                return "Butleren («\(BindingWebButlerSource.configurationName)») finnes ikke i katalogen \(endpoint)."
            case let .rejected(reason):
                return "Butleren fra katalogen ble avvist: \(reason)"
            }
        }
    }

    /// Developer ID og App Store er begge Release. Developer ID henter fra
    /// produksjonskatalogen (godkjent vert i Release), Debug fra staging.
    /// `BINDING_BUTLER_CATALOG_ENDPOINT` overstyrer for prøver.
    static func catalogEndpoint(
        debugBuild: Bool = BindingPersonalCopilotV1Policy.isDebugBuild,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        if let override = environment[catalogEndpointOverrideKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            return override
        }
        return debugBuild ? stagingCatalogEndpoint : productionCatalogEndpoint
    }

    /// Velger web-Butleren blant katalogens konfigurasjoner: navnet «Co-Pilot Chat»
    /// og kilden PersonalChatHub. Et annet navn på samme kilde (f.eks. «Samtaler»)
    /// er ikke Butleren.
    static func select(from candidates: [CellConfiguration]) -> CellConfiguration? {
        candidates.first { candidate in
            normalized(candidate.name) == normalized(configurationName)
                && lastPathComponent(candidate.discovery?.sourceCellEndpoint) == sourceCellName
        }
    }

    /// Hvilken PersonalChatHub den lastede Butleren bruker, så hjelpekonteksten
    /// havner i samme samtale som flaten viser.
    static func chatHubEndpoint(in configuration: CellConfiguration?) -> String {
        let references = configuration?.cellReferences ?? []
        if let reference = references.first(where: { lastPathComponent($0.endpoint) == sourceCellName }) {
            return reference.endpoint
        }
        if let source = configuration?.discovery?.sourceCellEndpoint,
           lastPathComponent(source) == sourceCellName {
            return source
        }
        return localChatHubEndpoint
    }

    static func isWebButler(_ configuration: CellConfiguration?) -> Bool {
        guard let configuration else { return false }
        return normalized(configuration.name) == normalized(configurationName)
    }

    static func lastPathComponent(_ endpoint: String?) -> String? {
        guard let endpoint, let components = URLComponents(string: endpoint) else { return nil }
        let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return path.split(separator: "/").last.map { $0.lowercased() }
    }

    private static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
