// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import CellBase
import Foundation

/// «Stedene mine»: the owner's door to `HavenPlaceEngine`.
///
/// The cell keeps nothing of its own. Its encoding holds no names and no
/// coordinates, so neither a cell backup nor an export can carry them away.
final class MyPlacesCell: GeneralCell {
    static let endpoint = MyPlacesSurface.endpoint

    required init(owner: Identity) async {
        await super.init(owner: owner)
        try? await ensureRuntimeReady()
    }

    nonisolated required init(from decoder: Decoder) throws { try super.init(from: decoder) }

    override func installCellRuntimeBindingsForAccess() async throws {
        let owner = storedOwnerIdentity
        agreementTemplate.addGrant("r---", for: "state")
        await addInterceptForGet(requester: owner, key: "state") { [weak self] _, requester in
            guard let self, await self.requesterProvesOwnership(requester) else { return .string("denied") }
            return .object(await MyPlacesModel.shared.surface().state())
        }
        for key in ["act", "draft.setName", "selectTab"] {
            agreementTemplate.addGrant("rw--", for: key)
            await addInterceptForSet(requester: owner, key: key) { [weak self] _, value, requester in
                guard let self, await self.requesterProvesOwnership(requester) else { return .string("denied") }
                return await MyPlacesModel.shared.handle(key: key, value: value)
            }
        }
    }
}

/// The surface's answers to the owner's presses, over the engine.
@MainActor
final class MyPlacesModel {
    static let shared = MyPlacesModel(engine: HavenPlacesRuntime.engine)

    private let engine: HavenPlaceEngine
    private let now: () -> Date
    /// The open screen. The native text field only hands its text to the cell
    /// when the owner presses return, and nobody does that before «Lagre».
    struct Screen {
        var typedName: () async -> String?
        var showName: (String) async -> Void
        var refresh: () -> Void
    }
    var screen: Screen?
    var openSettings: () -> Void = {}
    var shareLog: (String) -> Void = { _ in }
    private(set) var draft = MyPlacesDraft()
    private var postponedPermission = false

    init(engine: HavenPlaceEngine, now: @escaping () -> Date = Date.init) {
        self.engine = engine
        self.now = now
        // An arrival must show on a screen that is already open.
        engine.onChange = { [weak self] in self?.screen?.refresh() }
    }

    func surface() async -> MyPlacesSurface {
        // The phone may have been locked when iOS started HAVEN.
        if !engine.isLoaded { await engine.start() }
        return MyPlacesSurface(places: engine.places, permission: postponedPermission && engine.permission == .notAsked ? .denied : engine.permission,
                               trial: engine.trial, draft: draft, isLoaded: engine.isLoaded, saveFailed: engine.saveFailed, now: now())
    }

    func handle(key: String, value: ValueType) async -> ValueType {
        switch key {
        case "draft.setName":
            guard case let .string(name) = value, name.utf8.count <= 256 else { return Self.failure("Navnet er for langt.") }
            draft.name = name
            return Self.ok
        case "selectTab":
            return Self.ok
        default:
            guard case let .object(payload) = value, case let .string(action)? = payload["do"], MyPlacesSurface.actions.contains(action) else {
                return Self.failure("Ukjent handling.")
            }
            return await act(action, payload)
        }
    }

    private func act(_ action: String, _ payload: Object) async -> ValueType {
        func text(_ key: String) -> String? { if case let .string(value)? = payload[key] { return value } else { return nil } }
        let place = text("place").flatMap(engine.places.place)
        do {
            switch action {
            case "new":
                draft = MyPlacesDraft(mode: .new)
                await screen?.showName("")
            case "edit":
                guard let place else { throw HavenPlaceError.unknownPlace }
                draft = MyPlacesDraft(mode: .edit(id: place.id), name: place.name, radius: place.radius)
                await screen?.showName(place.name)
            case "askDelete":
                guard let place else { throw HavenPlaceError.unknownPlace }
                draft = MyPlacesDraft(mode: .delete(id: place.id))
            case "cancel", "later":
                if action == "later" { postponedPermission = true }
                draft = MyPlacesDraft()
            case "correct":
                draft = MyPlacesDraft(mode: .correct)
            case "where":
                draft.moveHere = text("value") == "Her jeg er nå"
            case "radius":
                guard let radius = HavenPlaces.radii.first(where: { MyPlacesSurface.size($0) == text("value") }) else { throw HavenPlaceError.invalidArea }
                draft.radius = radius
            case "save":
                return await save()
            case "delete":
                guard case let .delete(id) = draft.mode else { return Self.failure("Velg stedet du vil slette først.") }
                try await engine.removePlace(id: id)
                draft = MyPlacesDraft()
            case "set":
                let value: HavenPlaces.Current
                switch (text("place"), text("value")) {
                case let (id?, _): value = .at(placeID: id)
                case (nil, "other"): value = .elsewhere
                case (nil, "unknown"): value = .unknown
                default: return Self.failure("Ukjent sted.")
                }
                try await engine.correct(to: value)
                draft = MyPlacesDraft()
            case "pause":
                try await engine.pause()
            case "resume":
                try await engine.resume()
            case "askPermission":
                postponedPermission = false
                draft = MyPlacesDraft()
                engine.askPermission()
            case "openSettings":
                openSettings()
            case "trialMark":
                guard engine.trial != nil, let value = text("value"), ["arrived", "left"].contains(value) else { return Self.failure("Ukjent handling.") }
                try engine.mark(arrived: value == "arrived")
            case "trialShare":
                guard let trial = engine.trial else { return Self.failure("Ukjent handling.") }
                shareLog(trial.csv())
            default:
                return Self.failure("Ukjent handling.")
            }
            return Self.ok
        } catch {
            return Self.failure(Self.message(error))
        }
    }

    private func save() async -> ValueType {
        guard !draft.busy else { return Self.ok }
        if let typed = await screen?.typedName() { draft.name = typed }
        // iPhone must have been asked before it can say where «her» is.
        if engine.permission == .notAsked {
            engine.askPermission()
            draft.problem = "Svar på spørsmålet fra iPhone, og trykk «Lagre stedet» igjen."
            return Self.ok
        }
        let wanted = draft
        draft.busy = true
        draft.problem = nil
        do {
            switch wanted.mode {
            case .new: try await engine.addPlaceHere(name: wanted.name, radius: wanted.radius)
            case let .edit(id): try await engine.updatePlace(id: id, name: wanted.name, radius: wanted.radius, moveHere: wanted.moveHere)
            default: draft.busy = false; return Self.failure("Det er ikke noe sted å lagre.")
            }
            // The owner may have pressed something else while the phone was measuring.
            if draft.mode == wanted.mode { draft = MyPlacesDraft() } else { draft.busy = false }
            return Self.ok
        } catch {
            draft.busy = false
            draft.problem = Self.message(error)
            return Self.failure(Self.message(error))
        }
    }

    private static let ok = ValueType.object(["status": .string("ok")])
    private static func failure(_ message: String) -> ValueType { .object(["status": .string("error"), "message": .string(message)]) }
    private static func message(_ error: Error) -> String {
        switch error {
        case let error as HavenPlaceError: return error.message
        case HavenPlaceEngine.Failure.noFix: return "Telefonen fant ikke ut hvor du er. Gå gjerne ut eller nær et vindu, og prøv igjen."
        case HavenPlaceEngine.Failure.storeLocked: return "Lås opp telefonen og prøv igjen."
        default: return "Det ble ikke lagret. Prøv igjen."
        }
    }
}
