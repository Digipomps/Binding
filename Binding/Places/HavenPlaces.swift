// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import Foundation

/// The owner's own named places and what the phone believes right now.
///
/// Pure state: no Core Location, no network, no clock of its own. Coordinates
/// live here and in the file `HavenPlaceStore` writes, and nowhere else. They
/// are never put in Flow, cell state, logs or anything that leaves the phone.
nonisolated struct HavenPlace: Codable, Equatable, Identifiable, Sendable {
    /// Random. This, never the name, is what iOS is given as identifier.
    let id: String
    var name: String
    var latitude: Double
    var longitude: Double
    var radius: Double
}

nonisolated enum HavenPlaceError: Error, Equatable {
    case emptyName, nameTooLong, reservedName, nameInUse, tooMany, invalidArea, unknownPlace

    var message: String {
        switch self {
        case .emptyName: return "Gi stedet et navn først."
        case .nameTooLong: return "Navnet er for langt."
        case .reservedName: return "Navnet kan ikke begynne med «haven:»."
        case .nameInUse: return "Du har allerede et sted med det navnet."
        case .tooMany: return "iPhone kan følge med på høyst 20 steder. Slett et sted for å lage et nytt."
        case .invalidArea: return "Telefonen fant ikke ut hvor du er. Prøv igjen."
        case .unknownPlace: return "Stedet finnes ikke lenger."
        }
    }
}

nonisolated struct HavenPlaces: Codable, Equatable, Sendable {
    /// Apple's limit on monitored conditions per app.
    static let maximumPlaces = 20
    static let radii: [Double] = [100, 200, 500]
    /// Approved by the owner 2026-12-28: unknown after a day without confirmation.
    static let lifetime: TimeInterval = 24 * 60 * 60

    enum Current: Codable, Equatable, Sendable {
        case unknown
        /// Known not to be at any named place. Something else than unknown.
        case elsewhere
        case at(placeID: String)
    }
    enum Source: String, Codable, Sendable { case phone, owner }

    private(set) var places: [HavenPlace] = []
    private(set) var current: Current = .unknown
    /// When the owner arrived or left. Confirmation does not move it.
    private(set) var changedAt: Date?
    private(set) var confirmedAt: Date?
    private(set) var source: Source = .phone
    private(set) var paused = false
    /// What iOS last said about each area. An area it has not spoken about is absent.
    private(set) var inside: [String: Bool] = [:]

    // MARK: - The owner's places

    @discardableResult
    mutating func add(name: String, latitude: Double, longitude: Double, radius: Double, id: String = UUID().uuidString) throws -> HavenPlace {
        guard places.count < Self.maximumPlaces else { throw HavenPlaceError.tooMany }
        let name = try validated(name, except: nil)
        try Self.validateArea(latitude: latitude, longitude: longitude, radius: radius)
        let place = HavenPlace(id: id, name: name, latitude: latitude, longitude: longitude, radius: radius)
        places.append(place)
        return place
    }

    /// Without new coordinates only name and size change.
    mutating func update(id: String, name: String, radius: Double, latitude: Double? = nil, longitude: Double? = nil) throws {
        guard let index = places.firstIndex(where: { $0.id == id }) else { throw HavenPlaceError.unknownPlace }
        var place = places[index]
        place.name = try validated(name, except: id)
        place.radius = radius
        if let latitude, let longitude { place.latitude = latitude; place.longitude = longitude }
        try Self.validateArea(latitude: place.latitude, longitude: place.longitude, radius: radius)
        let moved = place.latitude != places[index].latitude || place.longitude != places[index].longitude || place.radius != places[index].radius
        places[index] = place
        // The old answer was about another area.
        if moved { inside[id] = nil }
    }

    mutating func remove(id: String, at now: Date) {
        places.removeAll { $0.id == id }
        inside[id] = nil
        if current == .at(placeID: id) { set(.unknown, source: .phone, at: now) }
    }

    func place(_ id: String) -> HavenPlace? { places.first { $0.id == id } }

    private func validated(_ raw: String, except id: String?) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw HavenPlaceError.emptyName }
        guard name.utf8.count <= 256 else { throw HavenPlaceError.nameTooLong }
        guard !name.lowercased().hasPrefix("haven:") else { throw HavenPlaceError.reservedName }
        guard !places.contains(where: { $0.id != id && $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame })
        else { throw HavenPlaceError.nameInUse }
        return name
    }

    private static func validateArea(latitude: Double, longitude: Double, radius: Double) throws {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude), (100...1000).contains(radius) else {
            throw HavenPlaceError.invalidArea
        }
    }

    // MARK: - What the phone notices

    /// One answer from iOS about one area. Returns true when where the owner
    /// is changed, so a repeated answer never looks like a new arrival.
    @discardableResult
    mutating func observe(placeID: String, isInside: Bool, at date: Date) -> Bool {
        guard !paused, place(placeID) != nil else { return false }
        // The first answer about a newly monitored area is a reading, not a crossing.
        let crossed = inside[placeID].map { $0 != isInside } ?? false
        inside[placeID] = isInside
        let derived = derivedCurrent
        // The owner's own words hold until the phone sees a real crossing.
        if source == .owner, !crossed { return false }
        guard derived != current || source == .owner else {
            if derived != .unknown { confirmedAt = max(confirmedAt ?? date, date) }
            return false
        }
        let changed = derived != current
        set(derived, source: .phone, at: date)
        return changed
    }

    /// iOS still says the same as before; only the deadline moves.
    mutating func confirm(at now: Date) {
        guard !paused, current != .unknown, source == .phone, !isExpired(at: now) else { return }
        confirmedAt = now
    }

    /// The phone can no longer follow: permission withdrawn or monitoring lost.
    mutating func loseTrack(at now: Date) {
        inside = [:]
        if source == .phone { set(.unknown, source: .phone, at: now) }
    }

    /// Inside several areas, the smallest one is the most specific answer.
    private var derivedCurrent: Current {
        let hits = places.filter { inside[$0.id] == true }
        if let best = hits.min(by: { ($0.radius, $0.name) < ($1.radius, $1.name) }) { return .at(placeID: best.id) }
        // «Elsewhere» needs an answer about every area; silence is not absence.
        return !places.isEmpty && places.allSatisfy { inside[$0.id] == false } ? .elsewhere : .unknown
    }

    // MARK: - What the owner says

    mutating func correct(to value: Current, at now: Date) throws {
        if case let .at(id) = value, place(id) == nil { throw HavenPlaceError.unknownPlace }
        set(value, source: .owner, at: now)
    }

    mutating func pause(at now: Date) {
        paused = true
        inside = [:]
        set(.unknown, source: .owner, at: now)
    }

    mutating func resume(at now: Date) {
        paused = false
        set(.unknown, source: .phone, at: now)
    }

    // MARK: - Reading

    func isExpired(at now: Date) -> Bool {
        guard let confirmedAt else { return true }
        return now >= confirmedAt.addingTimeInterval(Self.lifetime)
    }

    /// The only answer others should use. Old evidence is unknown, never «still there».
    func effective(at now: Date) -> Current {
        paused || isExpired(at: now) ? .unknown : current
    }

    private mutating func set(_ value: Current, source: Source, at date: Date) {
        current = value
        self.source = source
        changedAt = date
        confirmedAt = value == .unknown ? nil : date
    }
}
