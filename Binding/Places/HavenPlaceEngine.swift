// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import Foundation

nonisolated enum HavenPlacePermission: String, Equatable, Sendable {
    case notAsked, denied
    /// Follows along only while HAVEN is open.
    case whileOpen
    case always
    /// Allowed, but «Nøyaktig posisjon» is off, and then iOS does not watch areas.
    case imprecise
    /// This device cannot watch areas (Mac, simulator without support).
    case unsupported
}

nonisolated struct HavenPlaceFix: Equatable, Sendable {
    var latitude: Double
    var longitude: Double
    var accuracy: Double
}

/// The only door to the phone's location system. HAVEN never asks for running
/// updates: it hands over areas and takes one fix when the owner says «her».
@MainActor
protocol HavenPlaceDriver: AnyObject {
    var permission: HavenPlacePermission { get }
    var onPermissionChange: (() -> Void)? { get set }
    var onArea: ((_ placeID: String, _ isInside: Bool?, _ at: Date) -> Void)? { get set }
    func askPermission()
    func fix() async throws -> HavenPlaceFix
    /// Makes iOS watch exactly these areas. Empty stops everything.
    func watch(_ places: [HavenPlace]) async
    /// What iOS last answered about each area, without a new measurement.
    func lastAnswers() async -> [String: Bool]
    var inBackground: Bool { get }
}

/// The one file with coordinates in it.
nonisolated struct HavenPlaceStore: Sendable {
    struct Contents: Codable, Equatable, Sendable {
        var schema = "haven.my-places.v1"
        var places = HavenPlaces()
        var trial: HavenPlaceTrial?
    }
    let file: URL

    static var standard: HavenPlaceStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return HavenPlaceStore(file: base.appendingPathComponent("HAVEN/MyPlaces/places.json"))
    }

    /// Nil when there is no file yet. Throws when there is one we cannot read,
    /// for instance before the first unlock after a restart.
    func load() throws -> Contents? {
        do { return try JSONDecoder().decode(Contents.self, from: Data(contentsOf: file)) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == CocoaError.fileReadNoSuchFile.rawValue { return nil }
    }

    func save(_ contents: Contents) throws {
        var directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        #if !os(Linux)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        #endif
        let data = try JSONEncoder().encode(contents)
        #if os(iOS)
        // iOS may wake the app while the phone is locked, so «complete» would lock us out.
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: [.atomic])
        #endif
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

@MainActor
final class HavenPlaceEngine {
    enum Failure: Error { case storeLocked, noFix }

    private let store: HavenPlaceStore
    private let driver: HavenPlaceDriver
    private let now: () -> Date
    private let sinceBoot: () -> TimeInterval
    private let trialEnabled: Bool
    private var contents = HavenPlaceStore.Contents()
    /// False until the file has been read. Nothing is written before that, so
    /// a locked phone can never replace the owner's places with an empty list.
    private(set) var isLoaded = false
    private(set) var saveFailed = false
    var onChange: (() -> Void)?

    init(store: HavenPlaceStore, driver: HavenPlaceDriver, trialEnabled: Bool, now: @escaping () -> Date = Date.init,
         sinceBoot: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.store = store
        self.driver = driver
        self.trialEnabled = trialEnabled
        self.now = now
        self.sinceBoot = sinceBoot
        driver.onArea = { [weak self] id, inside, date in self?.heard(placeID: id, isInside: inside, at: date) }
        driver.onPermissionChange = { [weak self] in self?.permissionChanged() }
    }

    var places: HavenPlaces { contents.places }
    var trial: HavenPlaceTrial? { trialEnabled ? contents.trial ?? HavenPlaceTrial() : nil }
    var permission: HavenPlacePermission { driver.permission }
    var current: HavenPlaces.Current { contents.places.effective(at: now()) }
    /// iOS watches only while it is allowed to and the owner has not paused.
    private var follows: Bool { !contents.places.paused && (permission == .always || permission == .whileOpen) }

    /// Runs on every launch, also when iOS starts HAVEN in the background.
    /// Apple requires the monitor to be created and listened to again each time.
    func start() async {
        if !isLoaded {
            guard let saved = try? store.load() ?? HavenPlaceStore.Contents() else { return }
            contents = saved
            isLoaded = true
            if !contents.places.places.isEmpty {
                log(driver.inBackground ? .launchedInBackground : .launchedByOwner)
                save()
            }
        }
        await rewatch()
        await confirm()
    }

    /// Moves the 24-hour deadline if iOS still says the same as we do.
    func confirm(refreshed: Bool = false) async {
        guard isLoaded, permission == .always, !contents.places.places.isEmpty else { return }
        let answers = await driver.lastAnswers()
        if refreshed { log(.refreshed) }
        // A crossing told while the file was locked was not heard. Take it now.
        for (id, isInside) in answers where contents.places.inside[id] != isInside { heard(placeID: id, isInside: isInside, at: now()) }
        let known = contents.places.inside
        if !known.isEmpty, known.allSatisfy({ answers[$0.key] == $0.value }) { contents.places.confirm(at: now()) }
        save()
    }

    // MARK: - From iOS

    private func heard(placeID: String, isInside: Bool?, at date: Date) {
        guard isLoaded, let place = contents.places.place(placeID) else { return }
        guard let isInside else {
            // iOS cannot answer for this area any longer. Do not guess.
            log(.lostTrack, at: date, place: place.name)
            contents.places.loseTrack(at: now())
            return save()
        }
        if let before = contents.places.inside[placeID], before != isInside, !contents.places.paused {
            log(isInside ? .phoneArrived : .phoneLeft, at: date, place: place.name)
        }
        contents.places.observe(placeID: placeID, isInside: isInside, at: date)
        save()
    }

    private func permissionChanged() {
        guard isLoaded else { return }
        log(.permission, note: permission.rawValue)
        if !follows { contents.places.loseTrack(at: now()) }
        save()
        Task { await rewatch() }
    }

    private func rewatch() async {
        guard isLoaded else { return }
        await driver.watch(follows ? contents.places.places : [])
    }

    // MARK: - From the owner

    func askPermission() { driver.askPermission() }

    func addPlaceHere(name: String, radius: Double) async throws {
        try requireLoaded()
        // Refuse a bad name before asking the phone for anything.
        var rehearsal = contents.places
        try rehearsal.add(name: name, latitude: 0, longitude: 0, radius: radius)
        let fix = try await goodFix(for: radius)
        try await change { try $0.add(name: name, latitude: fix.latitude, longitude: fix.longitude, radius: radius) }
    }

    func updatePlace(id: String, name: String, radius: Double, moveHere: Bool) async throws {
        try requireLoaded()
        let fix = moveHere ? try await goodFix(for: radius) : nil
        try await change { try $0.update(id: id, name: name, radius: radius, latitude: fix?.latitude, longitude: fix?.longitude) }
    }

    func removePlace(id: String) async throws { let date = now(); try await change { $0.remove(id: id, at: date) } }
    func correct(to value: HavenPlaces.Current) async throws { let date = now(); try await change { try $0.correct(to: value, at: date) } }
    func pause() async throws { let date = now(); try await change { $0.pause(at: date) } }
    func resume() async throws { let date = now(); try await change { $0.resume(at: date) } }

    func mark(arrived: Bool) throws {
        try requireLoaded()
        log(arrived ? .markArrived : .markLeft)
        save()
    }

    private func requireLoaded() throws { guard isLoaded else { throw Failure.storeLocked } }

    /// A fix less precise than the area itself would put the area somewhere else.
    private func goodFix(for radius: Double) async throws -> HavenPlaceFix {
        let fix = try await driver.fix()
        guard fix.accuracy >= 0, fix.accuracy <= radius else { throw Failure.noFix }
        return fix
    }

    private func change(_ mutate: (inout HavenPlaces) throws -> Void) async throws {
        try requireLoaded()
        var candidate = contents
        try mutate(&candidate.places)
        // Saved before it counts.
        try store.save(candidate)
        contents = candidate
        saveFailed = false
        onChange?()
        await rewatch()
    }

    private func save() {
        do { try store.save(contents); saveFailed = false } catch { saveFailed = true }
        onChange?()
    }

    private func log(_ kind: HavenPlaceTrial.Kind, at date: Date? = nil, place: String? = nil, note: String? = nil) {
        guard trialEnabled else { return }
        var trial = contents.trial ?? HavenPlaceTrial()
        trial.append(.init(kind: kind, at: date ?? now(), handledAt: now(), place: place, inBackground: driver.inBackground, sinceBoot: sinceBoot(), note: note))
        contents.trial = trial
    }
}
