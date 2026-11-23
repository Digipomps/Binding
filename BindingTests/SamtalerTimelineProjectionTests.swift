// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import XCTest
import CellBase
@testable import Binding

/// PDD chat-grunnmur WP10 (native): the same rules as the web client's tests
/// in CellScaffold `scripts/porthole-conversation-live.test.js`.
/// test.chat.local-time (Binding), test.chat.catch-up (client rule), delivery status.
final class SamtalerTimelineProjectionTests: XCTestCase {
    private let oslo = TimeZone(identifier: "Europe/Oslo")!
    private let now = SamtalerTimelineProjection.date("2026-11-23T13:53:00Z")!

    func testLocalTimeInOsloWinterAndSummerAndDayLabels() {
        XCTAssertEqual(SamtalerTimelineProjection.clockTime("2026-11-23T13:52:00Z", timeZone: oslo), "14:52")
        XCTAssertEqual(SamtalerTimelineProjection.clockTime("2026-07-01T13:52:00Z", timeZone: oslo), "15:52")
        XCTAssertEqual(SamtalerTimelineProjection.dayLabel("2026-11-23T08:00:00Z", now: now, timeZone: oslo), "I dag")
        XCTAssertEqual(SamtalerTimelineProjection.dayLabel("2026-11-22T23:30:00Z", now: now, timeZone: oslo), "I dag",
                       "23:30 UTC on the 22nd is 00:30 on the 23rd in Oslo")
        XCTAssertEqual(SamtalerTimelineProjection.dayLabel("2026-11-22T08:00:00Z", now: now, timeZone: oslo), "I går")
        XCTAssertEqual(SamtalerTimelineProjection.listTimeLabel("2026-11-22T08:00:00Z", now: now, timeZone: oslo), "I går")
        XCTAssertTrue(SamtalerTimelineProjection.dayLabel("2026-11-10T08:00:00Z", now: now, timeZone: oslo).hasPrefix("Tirsdag 10"))
    }

    func testClientRuleAppliesIgnoresAndAsksOnlyOnAGap() {
        XCTAssertEqual(SamtalerTimelineProjection.classify(seq: 3, lastKnown: 2), .apply)
        XCTAssertEqual(SamtalerTimelineProjection.classify(seq: 3, lastKnown: 3), .ignore)
        XCTAssertEqual(SamtalerTimelineProjection.classify(seq: 2, lastKnown: 3), .ignore)
        XCTAssertEqual(SamtalerTimelineProjection.classify(seq: 5, lastKnown: 2), .resync(afterSeq: 2))
    }

    func testTimelineHasDaySeparatorsNewMarkerAndOwnStatus() {
        var live = SamtalerLiveState(everConnected: true)
        let conversation = projected(live: &live, messages: [
            message(1, mine: false, at: "2026-11-22T17:04:00Z"),
            message(2, mine: true, at: "2026-11-22T17:10:00Z"),
            message(3, mine: false, at: "2026-11-23T13:31:00Z")
        ], readUpto: 2)
        let kinds = rows(conversation).map { $0["kind"] }
        XCTAssertEqual(kinds, [.string("day"), .string("message"), .string("message"), .string("day"), .string("new"), .string("message")])
        let own = rows(conversation)[2]
        XCTAssertEqual(own["statusText"], .string("Sendt"))
        XCTAssertEqual(own["align"], .string("trailing"))
        XCTAssertEqual(own["time"], .string("18:10"))
        XCTAssertEqual(conversation["connection"].flatMap(object)?["label"], .string("Tilkoblet"))
    }

    func testPendingFailedAndRetryPayloadKeepTheClientMessageID() {
        var live = SamtalerLiveState(everConnected: true)
        live.outbox["c-9"] = .init(threadID: "t1", body: "Vedlegget kommer", createdAt: "2026-11-23T13:52:00Z", failed: false)
        var conversation = projected(live: &live, messages: [message(1, mine: false, at: "2026-11-23T13:31:00Z")], readUpto: 1)
        XCTAssertEqual(rows(conversation).last?["statusText"], .string("Sender …"))
        live.outbox["c-9"]?.failed = true
        conversation = projected(live: &live, messages: [message(1, mine: false, at: "2026-11-23T13:31:00Z")], readUpto: 1)
        let failed = rows(conversation).last
        XCTAssertEqual(failed?["kind"], .string("failedMessage"))
        XCTAssertEqual(failed?["statusText"], .string("Ikke sendt"))
        XCTAssertEqual(conversation["hasFailed"], .bool(true))
        XCTAssertEqual(failed?["retryPayload"].flatMap(object)?["clientMessageID"], .string("c-9"))
        var stored = message(2, mine: true, at: "2026-11-23T13:52:00Z")
        stored["clientMessageID"] = .string("c-9")
        conversation = projected(live: &live, messages: [message(1, mine: false, at: "2026-11-23T13:31:00Z"), stored], readUpto: 1)
        XCTAssertEqual(conversation["hasFailed"], .bool(false), "the stored message replaces the outbox entry")
        XCTAssertTrue(live.outbox.isEmpty)
    }

    func testConnectionLineAfterReconnect() {
        var live = SamtalerLiveState(everConnected: true, socketLost: true)
        XCTAssertEqual(SamtalerTimelineProjection.connection(live, timeZone: oslo)["label"], .string("Frakoblet. Kobler til igjen …"))
        live.socketLost = false
        live.catchingUp = true
        live.reconnectedAt = "2026-11-23T13:53:00Z"
        XCTAssertEqual(SamtalerTimelineProjection.connection(live, timeZone: oslo)["label"],
                       .string("Tilkoblet igjen 14:53. Henter det du gikk glipp av …"))
    }

    // MARK: Helpers

    private func message(_ seq: Int, mine: Bool, at: String) -> Object {
        ["id": .string("m\(seq)"), "seq": .integer(seq), "clientMessageID": .string("c\(seq)"), "createdAt": .string(at),
         "author": .string(mine ? "Du" : "Vegar"), "body": .string("melding \(seq)"), "mine": .bool(mine)]
    }

    private func projected(live: inout SamtalerLiveState, messages: [Object], readUpto: Int) -> Object {
        SamtalerTimelineProjection.project(
            conversation: ["threadID": .string("t1"), "readUptoSeq": .integer(readUpto), "messages": .list(messages.map(ValueType.object))],
            me: "me", live: &live, now: now, timeZone: oslo)
    }

    private func rows(_ conversation: Object) -> [Object] {
        guard case .list(let values)? = conversation["timeline"] else { return [] }
        return values.compactMap(object)
    }

    private func object(_ value: ValueType) -> Object? {
        if case .object(let o) = value { return o }
        return nil
    }
}
