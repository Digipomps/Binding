// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import CellApple
import CellBase

extension MyPlacesModel.Screen {
    /// The key the native renderer keeps unsent text under.
    private static let nameField = "cell:///Porthole/myPlaces.draft.setName"

    @MainActor
    static func porthole(_ model: @escaping () -> PortholeViewModel) -> Self {
        Self(
            typedName: { if case let .string(text)? = await model().cache.get(nameField) { return text } else { return nil } },
            showName: { await model().cache.set(.string($0), for: nameField) },
            refresh: { model().markLocalMutation() }
        )
    }
}
