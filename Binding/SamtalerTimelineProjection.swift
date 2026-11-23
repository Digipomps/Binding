// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import Foundation
import CellBase

/// The native twin of the live chat module in CellScaffold `porthole-webo.js`
/// (PDD chat-grunnmur WP10): turns `chatHub.state.conversation` as the server
/// sends it (ISO UTC times, messages with `seq`) into what the shared Samtaler
/// skeleton reads — `timeline` rows (day separator, «Nye meldinger», own
/// messages with «Sender …», «Sendt», «Ikke sendt»), `timeLabel` and
/// `hasUnread` on list rows, `hasFailed` and the connection line — in the
/// reader's own time zone. Event-driven: no timers here.
struct SamtalerLiveState: Equatable {
    struct OutboxEntry: Equatable {
        var threadID: String
        var body: String
        var createdAt: String
        var failed: Bool
    }

    var outbox: [String: OutboxEntry] = [:]
    var newMarkerAfter: [String: Int] = [:]
    var openedThreadID: String?
    var everConnected = false
    var socketLost = false
    var catchingUp = false
    var reconnectedAt: String?
}

enum SamtalerTimelineProjection {
    /// What to do with an incoming `message.appended` for the open conversation.
    enum Incoming: Equatable {
        case apply
        case ignore
        case resync(afterSeq: Int)
    }

    /// The contract's client rule: apply seq == lastKnown + 1, ignore seq <=
    /// lastKnown, and ask for `messages.since` only on a gap.
    static func classify(seq: Int, lastKnown: Int) -> Incoming {
        if seq <= lastKnown { return .ignore }
        if seq == lastKnown + 1 { return .apply }
        return .resync(afterSeq: lastKnown)
    }

    // MARK: Local time

    static func date(_ iso: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: iso) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: iso)
    }

    static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "nb_NO")
        return calendar
    }

    static func daysAgo(_ date: Date, now: Date, timeZone: TimeZone) -> Int {
        let calendar = calendar(timeZone)
        let start = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        return calendar.dateComponents([.day], from: start, to: today).day ?? 0
    }

    private static func format(_ date: Date, _ template: String, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "nb_NO")
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    static func clockTime(_ iso: String, timeZone: TimeZone = .current) -> String {
        guard let date = date(iso) else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "nb_NO")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    static func dayLabel(_ iso: String, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        guard let date = date(iso) else { return "" }
        let ago = daysAgo(date, now: now, timeZone: timeZone)
        if ago == 0 { return "I dag" }
        if ago == 1 { return "I går" }
        let sameYear = calendar(timeZone).component(.year, from: date) == calendar(timeZone).component(.year, from: now)
        let text = format(date, sameYear ? "EEEEdMMMM" : "dMMMMy", timeZone)
            .replacingOccurrences(of: ",", with: "")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func listTimeLabel(_ iso: String, now: Date = Date(), timeZone: TimeZone = .current) -> String {
        guard let date = date(iso) else { return "" }
        let ago = daysAgo(date, now: now, timeZone: timeZone)
        if ago == 0 { return clockTime(iso, timeZone: timeZone) }
        if ago == 1 { return "I går" }
        if ago > 1 && ago < 7 {
            let weekday = format(date, "EEE", timeZone).replacingOccurrences(of: ".", with: "")
            return weekday.prefix(1).uppercased() + weekday.dropFirst() + "."
        }
        return format(date, "dMMM", timeZone)
    }

    // MARK: Projection

    /// Projects one `conversation` object in place. `me` is the account UUID.
    static func project(
        conversation input: Object,
        me: String,
        live: inout SamtalerLiveState,
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> Object {
        var conversation = input
        if case .list(let threads)? = conversation["threads"] {
            conversation["threads"] = .list(threads.map { value in
                guard case .object(var row) = value else { return value }
                let at = string(row["lastMessageAt"]) ?? ""
                row["timeLabel"] = .string(listTimeLabel(at, now: now, timeZone: timeZone))
                row["hasUnread"] = .bool(int(row["unread"]) > 0 && row["selected"] != .bool(true))
                return .object(row)
            })
        }
        let threadID = string(conversation["threadID"])
        if threadID != live.openedThreadID {
            live.openedThreadID = threadID
            if let threadID { live.newMarkerAfter[threadID] = int(conversation["readUptoSeq"]) }
        }
        var messages: [Object] = []
        if case .list(let values)? = conversation["messages"] {
            messages = values.compactMap { if case .object(let o) = $0 { return o } else { return nil } }
        }
        messages.sort { (intOrNil($0["seq"]) ?? Int.max) < (intOrNil($1["seq"]) ?? Int.max) }
        let stored = Set(messages.compactMap { string($0["clientMessageID"]) })
        for id in Array(live.outbox.keys) where stored.contains(id) { live.outbox.removeValue(forKey: id) }

        var timeline: [ValueType] = []
        var lastDay: Date?
        let markerAfter = threadID.flatMap { live.newMarkerAfter[$0] } ?? 0
        var markerPlaced = false
        let cal = calendar(timeZone)
        func pushDay(_ iso: String) {
            guard let date = date(iso) else { return }
            let day = cal.startOfDay(for: date)
            if day != lastDay {
                lastDay = day
                timeline.append(.object(["kind": .string("day"), "id": .string("day-\(Int(day.timeIntervalSince1970))"),
                                         "label": .string(dayLabel(iso, now: now, timeZone: timeZone)), "align": .string("center")]))
            }
        }
        for message in messages {
            let createdAt = string(message["createdAt"]) ?? ""
            pushDay(createdAt)
            let mine = message["mine"] == .bool(true) || string(message["author"]) == "Du"
                || (string(message["authorUUID"]).map { $0 == me } ?? false)
            if !markerPlaced, markerAfter > 0, int(message["seq"]) > markerAfter, !mine {
                markerPlaced = true
                timeline.append(.object(["kind": .string("new"), "id": .string("new-marker"), "align": .string("center")]))
            }
            var row = message
            row["kind"] = .string("message")
            row["time"] = .string(clockTime(createdAt, timeZone: timeZone))
            row["statusText"] = .string(mine ? "Sendt" : "")
            row["mine"] = .bool(mine)
            row["align"] = .string(mine ? "trailing" : "leading")
            row["bubble"] = .string(mine ? "#DBEAFE" : "#F1F5F9")
            timeline.append(.object(row))
        }
        var hasFailed = false
        for (id, entry) in live.outbox.sorted(by: { $0.value.createdAt < $1.value.createdAt }) where entry.threadID == threadID {
            pushDay(entry.createdAt)
            hasFailed = hasFailed || entry.failed
            timeline.append(.object([
                "kind": .string(entry.failed ? "failedMessage" : "message"),
                "id": .string("pending-\(id)"),
                "clientMessageID": .string(id),
                "author": .string("Du"),
                "body": .string(entry.body),
                "time": .string(clockTime(entry.createdAt, timeZone: timeZone)),
                "mine": .bool(true),
                "align": .string("trailing"),
                "bubble": .string("#DBEAFE"),
                "statusText": .string(entry.failed ? "Ikke sendt" : "Sender …"),
                "retryPayload": .object(["threadID": .string(entry.threadID), "body": .string(entry.body),
                                         "clientMessageID": .string(id), "retry": .bool(true)])
            ]))
        }
        conversation["timeline"] = .list(timeline)
        conversation["hasFailed"] = .bool(hasFailed)
        conversation["connection"] = .object(connection(live, timeZone: timeZone))
        return conversation
    }

    static func connection(_ live: SamtalerLiveState, timeZone: TimeZone = .current) -> Object {
        guard live.everConnected else {
            return ["visible": .bool(false), "label": .string(""), "color": .string("#94A3B8")]
        }
        if live.socketLost {
            return ["visible": .bool(true), "label": .string("Frakoblet. Kobler til igjen …"), "color": .string("#DC2626")]
        }
        if live.catchingUp, let at = live.reconnectedAt {
            return ["visible": .bool(true),
                    "label": .string("Tilkoblet igjen \(clockTime(at, timeZone: timeZone)). Henter det du gikk glipp av …"),
                    "color": .string("#D97706")]
        }
        return ["visible": .bool(true), "label": .string("Tilkoblet"), "color": .string("#16A34A")]
    }

    /// The last committed seq in the open conversation.
    static func lastSeq(_ conversation: Object) -> Int {
        guard case .list(let values)? = conversation["messages"] else { return 0 }
        return values.reduce(0) { max($0, { if case .object(let o) = $1 { return int(o["seq"]) } else { return 0 } }($1)) }
    }

    private static func string(_ value: ValueType?) -> String? {
        if case .string(let s)? = value { return s }
        return nil
    }

    private static func intOrNil(_ value: ValueType?) -> Int? {
        switch value {
        case .integer(let i)?: return i
        case .number(let n)?: return n
        case .float(let f)?: return Int(f)
        case .string(let s)?: return Int(s)
        default: return nil
        }
    }

    private static func int(_ value: ValueType?) -> Int { intOrNil(value) ?? 0 }
}
