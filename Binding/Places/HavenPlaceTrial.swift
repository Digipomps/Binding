// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import Foundation

/// The trial log (T-A2): how long the phone takes to notice a crossing.
///
/// Holds clock times and place names, never coordinates. It stays on the phone
/// until the owner shares it, and goes away with the trial.
nonisolated struct HavenPlaceTrial: Codable, Equatable, Sendable {
    static let goal = 20
    static let matchWindow: TimeInterval = 30 * 60
    static let promptDelay: TimeInterval = 10 * 60
    private static let maximumEntries = 2_000

    enum Kind: String, Codable, Sendable {
        /// The owner pressed «Jeg kom nå» / «Jeg dro nå».
        case markArrived, markLeft
        /// iOS reported a crossing.
        case phoneArrived, phoneLeft
        /// The process started, and whether iOS or the owner started it.
        case launchedInBackground, launchedByOwner
        case permission
        /// iOS gave HAVEN a moment in the background to renew the deadline.
        case refreshed
        /// iOS could no longer answer for an area.
        case lostTrack
    }

    struct Entry: Codable, Equatable, Sendable {
        var kind: Kind
        /// When it happened, by the source's own clock.
        var at: Date
        /// When HAVEN handled it. Later than `at` when the phone was slow to wake the app.
        var handledAt: Date
        var place: String?
        var inBackground: Bool
        /// Seconds since the phone was restarted.
        var sinceBoot: TimeInterval
        var note: String?
    }

    struct Crossing: Equatable, Sendable {
        var arrived: Bool
        var markedAt: Date
        var place: String?
        /// Nil when the phone did not notice within the window.
        var noticedAt: Date?
        /// Zero when the phone was first: an area starts before the door.
        var delay: TimeInterval? { noticedAt.map { max(0, $0.timeIntervalSince(markedAt)) } }
    }

    private(set) var entries: [Entry] = []

    mutating func append(_ entry: Entry) {
        entries.append(entry)
        if entries.count > Self.maximumEntries { entries.removeFirst(entries.count - Self.maximumEntries) }
    }

    /// Pairs each press with the nearest unused report in the same direction.
    /// `handledAt` counts, not `at`: a crossing HAVEN hears of late is late.
    var crossings: [Crossing] {
        var used = Set<Int>()
        return entries.filter { $0.kind == .markArrived || $0.kind == .markLeft }.map { mark in
            let wanted: Kind = mark.kind == .markArrived ? .phoneArrived : .phoneLeft
            let match = entries.indices
                .filter { entries[$0].kind == wanted && !used.contains($0) && abs(entries[$0].handledAt.timeIntervalSince(mark.at)) <= Self.matchWindow }
                .min { abs(entries[$0].handledAt.timeIntervalSince(mark.at)) < abs(entries[$1].handledAt.timeIntervalSince(mark.at)) }
            if let match { used.insert(match) }
            return Crossing(arrived: mark.kind == .markArrived, markedAt: mark.at,
                            place: match.flatMap { entries[$0].place }, noticedAt: match.map { entries[$0].handledAt })
        }
    }

    /// Crossings noticed in time, of those that have had their window.
    func score(at now: Date) -> (inTime: Int, judged: Int) {
        let judged = crossings.filter { $0.noticedAt != nil || now.timeIntervalSince($0.markedAt) > Self.matchWindow }
        return (judged.filter { ($0.delay ?? .infinity) <= Self.promptDelay }.count, judged.count)
    }

    /// What the owner shares. Plain rows, one per entry.
    func csv() -> String {
        let format = ISO8601DateFormatter()
        func quoted(_ value: String) -> String { "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let rows = entries.map { entry in
            [entry.kind.rawValue, format.string(from: entry.at), format.string(from: entry.handledAt), quoted(entry.place ?? ""),
             entry.inBackground ? "bakgrunn" : "apen", String(Int(entry.sinceBoot)), quoted(entry.note ?? "")].joined(separator: ",")
        }
        return (["hva,skjedde,behandlet,sted,app,sekunder_siden_omstart,merknad"] + rows).joined(separator: "\n") + "\n"
    }
}
