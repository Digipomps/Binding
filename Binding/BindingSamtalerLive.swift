// SPDX-License-Identifier: Apache-2.0
// SPDX-FileCopyrightText: Copyright (c) 2026 Stiftelsen Digipomps and HAVEN contributors

import Foundation
import SwiftUI
import CellBase
#if canImport(Combine)
import Combine
#endif

/// Samtaler in Binding, live part (PDD chat-grunnmur WP10, A2).
///
/// State and actions go through the local `PersonalChatHub` over the
/// person-link HTTPS proof (as the account). Only the FlowElements of each
/// conversation come over bridge, straight from `cell://<host>/Conversation-<id>`,
/// with this device's key, which the scaffold has registered as linked to the
/// account. `message.appended` carries the whole message; `messages.since` is
/// asked for only on a gap in seq, after reconnect, or on return from
/// background. No timers, intervals or polling.
final class BindingSamtalerLive: @unchecked Sendable {
    static let changedNotification = Notification.Name("BindingSamtalerChanged")
    static let topic = "haven.chat.conversation"

    private let lock = NSLock()
    private var live = SamtalerLiveState()
    private var subscriptions: [String: AnyCancellable] = [:]
    private var connecting: Set<String> = []
    private var typedInviteName = ""

    /// «Hvem er lenken til?»: kept on the device and sent with «Lag lenke».
    var inviteName: String {
        get { lock.withLock { typedInviteName } }
        set { lock.withLock { typedInviteName = newValue } }
    }

    /// Tell the visible Samtaler canvas to read the hub again (main thread).
    static func changed() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: changedNotification, object: nil) }
    }

    func project(_ conversation: Object) -> Object {
        lock.withLock {
            SamtalerTimelineProjection.project(conversation: conversation, me: "", live: &live)
        }
    }

    // MARK: Bridge subscriptions

    /// Subscribes once to every conversation in the list. A subscription that
    /// ends (bridge closed) is dropped; the next state read subscribes again
    /// and asks for `messages.since` once, which is the catch-up after reconnect.
    func follow(threadIDs: [String], hub: BindingPersonalChatHubCell) {
        let wanted = lock.withLock { () -> [String] in
            threadIDs.filter { subscriptions[$0] == nil && !connecting.contains($0) }
        }
        guard !wanted.isEmpty, let origin = Self.scaffoldOrigin(), let resolver = CellBase.defaultCellResolver else { return }
        lock.withLock { wanted.forEach { connecting.insert($0) } }
        let owner = hub.owner
        for threadID in wanted {
            Task { [weak self, weak hub] in
                guard let self else { return }
                defer { _ = self.lock.withLock { self.connecting.remove(threadID) } }
                let endpoint = "cell://\(origin)/Conversation-\(threadID)"
                RemoteEndpointAccessSupport.registerRemoteRouteIfNeeded(for: endpoint, resolver: resolver)
                guard let emit = try? await resolver.cellAtEndpoint(endpoint: endpoint, requester: owner),
                      let stream = try? await emit.flow(requester: owner) else { return }
                let reconnected = self.lock.withLock { () -> Bool in
                    let wasLost = self.live.everConnected && self.live.socketLost
                    self.live.everConnected = true
                    self.live.socketLost = false
                    if wasLost { self.live.catchingUp = true; self.live.reconnectedAt = ISO8601DateFormatter().string(from: Date()) }
                    return wasLost
                }
                let subscription = stream.sink(receiveCompletion: { [weak self] _ in
                    guard let self else { return }
                    self.lock.withLock {
                        self.subscriptions.removeValue(forKey: threadID)
                        self.live.socketLost = true
                    }
                    Self.changed()
                }, receiveValue: { [weak self, weak hub] element in
                    guard let self, let hub else { return }
                    Task { await self.handle(element, threadID: threadID, hub: hub) }
                })
                self.lock.withLock { self.subscriptions[threadID] = subscription }
                if reconnected, let hub { await self.catchUp(hub: hub) }
                Self.changed()
            }
        }
    }

    /// The scaffold host from the active person link (the same origin the HTTPS proof uses).
    static func scaffoldOrigin() -> String? {
        let entries = IdentityLinkCompletionStore.entries().filter {
            $0.record.status == .active && $0.personEvidenceReference != nil && IdentityLinkTrust.isTrustedOrigin($0.origin)
        }
        guard let origin = entries.last.flatMap({ URL(string: $0.origin) }), origin.scheme == "https",
              let host = origin.host else { return nil }
        return origin.port.map { "\(host):\($0)" } ?? host
    }

    // MARK: Events

    private func handle(_ element: FlowElement, threadID: String, hub: BindingPersonalChatHubCell) async {
        guard element.topic == Self.topic, case .object(let content) = element.content,
              BindingChatValue.string(content["conversationID"]) == threadID else { return }
        var conversation = hub.samtalerConversation
        let isOpen = BindingChatValue.string(conversation["threadID"]) == threadID
        switch element.title {
        case "member.changed":
            _ = await hub.refreshSharedChat()
        case "read.updated":
            Self.updateRow(threadID, in: &conversation) { row in
                if BindingSamtalerLive.int(content["uptoSeq"]) ?? 0 >= BindingSamtalerLive.int(row["lastSeq"]) ?? 0 {
                    row["unread"] = .integer(0)
                }
            }
            hub.setSamtalerConversation(project(conversation))
        case "message.appended":
            guard case .object(var message)? = content["message"],
                  let seq = BindingSamtalerLive.int(content["seq"]) else { return }
            let mine = message["authorUUID"] == conversation["accountUUID"]
            Self.updateRow(threadID, in: &conversation) { row in
                guard seq > (BindingSamtalerLive.int(row["lastSeq"]) ?? 0) else { return }
                row["lastSeq"] = .integer(seq)
                row["lastMessageAt"] = message["createdAt"] ?? .null
                row["preview"] = .string("\(mine ? "Du" : BindingChatValue.string(message["authorDisplayName"]) ?? ""): \(BindingChatValue.string(message["content"]) ?? "")")
                if !isOpen && !mine { row["unread"] = .integer((BindingSamtalerLive.int(row["unread"]) ?? 0) + 1) }
            }
            if isOpen {
                switch SamtalerTimelineProjection.classify(seq: seq, lastKnown: SamtalerTimelineProjection.lastSeq(conversation)) {
                case .ignore:
                    break
                case .apply:
                    message["id"] = message["messageID"] ?? .null
                    message["body"] = message["content"] ?? .null
                    message["author"] = mine ? .string("Du") : (message["authorDisplayName"] ?? .null)
                    message["mine"] = .bool(mine)
                    var messages = BindingChatValue.list(conversation["messages"]) ?? []
                    messages.append(.object(message))
                    conversation["messages"] = .list(messages)
                    if !mine { _ = await hub.handleSamtalerSet(key: "conversation.markRead", value: .object(["threadID": .string(threadID), "uptoSeq": .integer(seq)])) }
                case .resync(let afterSeq):
                    hub.setSamtalerConversation(project(conversation))
                    await since(threadID: threadID, afterSeq: afterSeq, hub: hub)
                    return
                }
            }
            hub.setSamtalerConversation(project(conversation))
        default:
            return
        }
        Self.changed()
    }

    /// One `messages.since` for the open conversation.
    func catchUp(hub: BindingPersonalChatHubCell) async {
        let conversation = hub.samtalerConversation
        guard let threadID = BindingChatValue.string(conversation["threadID"]) else { return }
        await since(threadID: threadID, afterSeq: SamtalerTimelineProjection.lastSeq(conversation), hub: hub)
    }

    private func since(threadID: String, afterSeq: Int, hub: BindingPersonalChatHubCell) async {
        let result = await hub.handleSamtalerSet(key: "conversation.since", value: .object(["threadID": .string(threadID), "afterSeq": .integer(afterSeq)]))
        var conversation = hub.samtalerConversation
        if case .object(let page)? = result, case .list(let added)? = page["messages"],
           BindingChatValue.string(conversation["threadID"]) == threadID {
            var messages = BindingChatValue.list(conversation["messages"]) ?? []
            let known = Set(messages.compactMap { BindingSamtalerLive.int(BindingChatValue.object($0)?["seq"]) })
            for value in added {
                guard case .object(var message) = value, let seq = BindingSamtalerLive.int(message["seq"]), !known.contains(seq) else { continue }
                let mine = message["authorUUID"] == conversation["accountUUID"]
                message["id"] = message["messageID"] ?? .null
                message["body"] = message["content"] ?? .null
                message["author"] = mine ? .string("Du") : (message["authorDisplayName"] ?? .null)
                message["mine"] = .bool(mine)
                messages.append(.object(message))
            }
            conversation["messages"] = .list(messages)
        }
        lock.withLock { live.catchingUp = false }
        hub.setSamtalerConversation(project(conversation))
        Self.changed()
    }

    // MARK: Sending: «Sender …», «Sendt», «Ikke sendt» + «Prøv igjen»

    func send(value: ValueType, hub: BindingPersonalChatHubCell) async -> ValueType {
        let conversation = hub.samtalerConversation
        var payload = BindingChatValue.object(value) ?? [:]
        let retry = payload["retry"] == .bool(true)
        let body: String = {
            if case .string(let text) = value { return text }
            return BindingChatValue.string(payload["body"]) ?? BindingChatValue.string(hub.composerDraft) ?? ""
        }()
        guard let threadID = BindingChatValue.string(payload["threadID"]) ?? BindingChatValue.string(conversation["threadID"]),
              !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .object(["ok": .bool(false), "code": .string("invalid_payload")])
        }
        let clientMessageID = retry ? (BindingChatValue.string(payload["clientMessageID"]) ?? UUID().uuidString) : UUID().uuidString
        lock.withLock {
            let createdAt = live.outbox[clientMessageID]?.createdAt ?? ISO8601DateFormatter().string(from: Date())
            live.outbox[clientMessageID] = .init(threadID: threadID, body: body, createdAt: createdAt, failed: false)
        }
        hub.setSamtalerConversation(project(conversation))
        Self.changed()
        payload = ["threadID": .string(threadID), "body": .string(body), "clientMessageID": .string(clientMessageID)]
        let result: Object = await (try? hub.chatTransport?.request(BindingPersonalChatHubCell.samtalerSendRoute, payload: payload)) ?? ["ok": .bool(false)]
        if result["ok"] == .bool(true), case .object(var stored)? = result["message"] {
            var latest = hub.samtalerConversation
            stored["mine"] = .bool(true)
            stored["author"] = .string("Du")
            var messages = BindingChatValue.list(latest["messages"]) ?? []
            if !messages.contains(where: { BindingChatValue.object($0)?["seq"] == stored["seq"] }) { messages.append(.object(stored)) }
            latest["messages"] = .list(messages)
            lock.withLock { _ = live.outbox.removeValue(forKey: clientMessageID) }
            hub.setSamtalerConversation(project(latest))
        } else {
            lock.withLock { live.outbox[clientMessageID]?.failed = true }
            hub.setSamtalerConversation(project(hub.samtalerConversation))
        }
        Self.changed()
        return .object(result)
    }

    static func int(_ value: ValueType?) -> Int? {
        switch value {
        case .integer(let i)?: return i
        case .number(let n)?: return n
        case .float(let f)?: return Int(f)
        case .string(let s)?: return Int(s)
        default: return nil
        }
    }

    private static func updateRow(_ threadID: String, in conversation: inout Object, _ change: (inout Object) -> Void) {
        guard var rows = BindingChatValue.list(conversation["threads"]),
              let index = rows.firstIndex(where: { BindingChatValue.string(BindingChatValue.object($0)?["id"]) == threadID }),
              var row = BindingChatValue.object(rows[index]) else { return }
        change(&row)
        rows.remove(at: index)
        rows.insert(.object(row), at: 0)
        conversation["threads"] = .list(rows)
    }
}

/// The Samtaler canvas in Binding: the shared skeleton with the hub's state as
/// root data (root-scope visibility needs it), redrawn when a live event or an
/// action changed the hub. A return to the foreground asks for one catch-up.
struct BindingSamtalerCanvas: View {
    let element: SkeletonElement
    @State private var root: ValueType?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        BindingSkeletonView(element: element, userInfoValue: root)
            .task { await reload() }
            .onReceive(NotificationCenter.default.publisher(for: BindingSamtalerLive.changedNotification)) { _ in
                Task { await reload() }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task {
                    if let hub = await Self.hub() { await hub.samtaler.catchUp(hub: hub) }
                }
            }
    }

    private static func hub() async -> BindingPersonalChatHubCell? {
        guard let resolver = CellBase.defaultCellResolver,
              let identity = await CellBase.defaultIdentityVault?.identity(for: "private", makeNewIfNotFound: false) else { return nil }
        return try? await resolver.cellAtEndpoint(endpoint: "cell:///PersonalChatHub", requester: identity) as? BindingPersonalChatHubCell
    }

    private func reload() async {
        guard let resolver = CellBase.defaultCellResolver,
              let identity = await CellBase.defaultIdentityVault?.identity(for: "private", makeNewIfNotFound: false),
              let hub = try? await resolver.cellAtEndpoint(endpoint: "cell:///PersonalChatHub", requester: identity) as? Meddle,
              let state = try? await hub.get(keypath: "state", requester: identity) else { return }
        await MainActor.run { root = .object(["chatHub": .object(["state": state])]) }
    }
}
