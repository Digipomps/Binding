// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import CellBase
import Testing
@testable import Binding

@MainActor
@Suite
struct CellConfigurationMenuNameTests {
    private func vault() -> CellConfiguration {
        var configuration = CellConfiguration(name: "Hvelv")
        configuration.setLocalizedNames(["nb-NO": "Hvelv", "en-US": "Vault"])
        return configuration
    }

    @Test func menuNameFollowsThePersonsLanguage() {
        #expect(vault().menuName(languages: ["en-GB"]) == "Vault")
        #expect(vault().menuName(languages: ["nb-NO", "en-US"]) == "Hvelv")
        #expect(vault().menuName(languages: ["no"]) == "Hvelv")
    }

    @Test func nextPreferredLanguageIsUsedBeforeTheIdentifier() {
        #expect(vault().menuName(languages: ["de-DE", "en-US"]) == "Vault")
        #expect(vault().menuName(languages: ["de-DE"]) == "Hvelv")
        #expect(vault().localizedName(languages: ["de-DE"]) == nil)
        #expect(CellConfiguration(name: "Catalog").menuName(languages: ["nb-NO"]) == "Catalog")
    }

    @Test func localVaultSurfacesKeepTheirIdentifierAndGetBothNames() {
        let workbench = ConfigurationCatalogCell.vaultWorkbenchMenuConfiguration()
        #expect(workbench.name == "Vault")
        #expect(workbench.menuName(languages: ["nb-NO"]) == "Hvelv")
        #expect(workbench.menuName(languages: ["en-US"]) == "Vault")

        let ideas = ConfigurationCatalogCell.personalVaultIdeasMenuConfiguration()
        #expect(ideas.name == "Vault / Ideas")
        #expect(ideas.menuName(languages: ["nb-NO"]) == "Hvelv / Ideer")
        #expect(ideas.menuName(languages: ["en-US"]) == "Vault / Ideas")
        #expect(ideas.discovery?.sourceCellName == "VaultCell")

        #expect(ConfigurationCatalogCell.vaultDisplayName(languages: ["nb-NO"]) == "Hvelv")
        #expect(ConfigurationCatalogCell.vaultDisplayName(languages: ["en-US"]) == "Vault")
        #expect(BindingPersonalCopilotDestination.vaultIdeas.title == "Vault / Ideas")
    }
}
