// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import CellBase
import Foundation

/// Names shown to people in menus and the library. `CellConfiguration.name` stays the
/// identifier: lookup, allowlists, stored state and logs keep using it.
extension CellConfiguration {
    /// The name in the first of the person's languages that the configuration has a name in,
    /// or nil when it has none of them.
    nonisolated func localizedName(languages: [String] = Locale.preferredLanguages) -> String? {
        // With an empty identifier, `displayName(locale:)` answers empty instead of falling back.
        var probe = CellConfiguration(name: "")
        probe.discovery = discovery
        for language in languages {
            let name = probe.displayName(locale: language)
            if !name.isEmpty { return name }
        }
        return nil
    }

    nonisolated func menuName(languages: [String] = Locale.preferredLanguages) -> String {
        localizedName(languages: languages) ?? name
    }

    nonisolated mutating func setLocalizedNames(_ names: [String: String]) {
        var updated = discovery ?? CellConfigurationDiscovery()
        for (locale, name) in names {
            var text = updated.localizedText[locale] ?? CellConfigurationDiscoveryLocalization()
            text.name = name
            updated.localizedText[locale] = text
        }
        discovery = updated
    }
}
