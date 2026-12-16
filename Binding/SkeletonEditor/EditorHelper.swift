import CellBase
import Combine
import Foundation

/// WP5 consumes the cell projection. Validation and model calls stay in SkeletonEditor.
struct EditorHelperState: Decodable {
    struct Preview: Decodable {
        let kind: String
        let json: String?
    }
    struct Reply: Decodable {
        let question, kind, text, model, provider: String
        let alternative: String?
        let sources: [String]
    }
    struct Proposal: Decodable {
        struct Diff: Decodable { let removed, added: [String] }
        let id, summary: String
        let diff: Diff
        let checkClean: Bool
        let findings, unknownKeypaths, uncheckedEndpoints: [String]

        var issues: [String] { findings + unknownKeypaths.map { "\($0): cellen har ingen slik nøkkel." } }
        var clean: Bool { checkClean && issues.isEmpty && uncheckedEndpoints.isEmpty }
    }
    struct Helper: Decodable {
        let modelLine: String?
        let disclosure, scriptID: String
        let noModel: Bool
        let conversation: [Reply]
        let proposal: Proposal?
        let findings, elementNames: [String]?
    }
    let documentID, json: String
    let selectionKind: String?
    let helper: Helper
    let preview: Preview?

    var proposalJSON: String? {
        guard helper.proposal != nil, preview?.kind == "proposal" else { return nil }
        return preview?.json
    }

    /// Binding edits the skeleton only. Never silently accept a partial configuration,
    /// introduce new host bindings or let a model replace the source of a page.
    func checkedSkeleton() -> SkeletonElement? {
        guard let proposalJSON,
              var draft = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              var proposed = try? JSONSerialization.jsonObject(with: Data(proposalJSON.utf8)) as? [String: Any],
              let config = try? JSONDecoder().decode(CellConfiguration.self, from: Data(proposalJSON.utf8)),
              let skeleton = config.skeleton else { return nil }
        draft.removeValue(forKey: "skeleton")
        proposed.removeValue(forKey: "skeleton")
        guard NSDictionary(dictionary: draft).isEqual(to: proposed) else { return nil }
        var subtree = CellConfiguration(name: "Preview")
        subtree.skeleton = skeleton
        guard CellConfigurationEndpointRetargeting.isSafeForUntrustedImport(subtree) else { return nil }
        return skeleton
    }

    var examples: [String] {
        let page = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        let label = (page?["cellReferences"] as? [[String: Any]])?.first?["label"] as? String
        return [
            selectionKind?.lowercased() == "list" ? "Hvorfor vises ikke listen?" : "Hva gjør dette elementet?",
            page?["name"] as? String == "Intervjuer" ? "Lag et skjema for nytt intervju" : "Hvordan kan jeg forbedre siden?",
            label.map { "Hva kan cellen \($0) gjøre?" } ?? "Hva kan jeg legge til her?"
        ]
    }
}

enum EditorHelperError: LocalizedError {
    case unavailable, stale, rejected(String)
    var errorDescription: String? {
        switch self {
        case .unavailable: "Kunne ikke hente hjelperen over broen."
        case .stale: "Utkastet eller forslaget er endret. Hent hjelperen på nytt."
        case .rejected(let message): message
        }
    }
}

struct EditorHelperBridge {
    typealias Call = @MainActor (String, Object?) async throws -> ValueType
    let call: Call

    init(call: @escaping Call) { self.call = call }

    init(editor: String, chat: String, resolver: CellResolver, requester: Identity) {
        call = { key, payload in
            let endpoint = key.hasPrefix("chatHub.") ? chat : editor
            guard let payload else {
                return try await RemoteEndpointAccessSupport.readValue(
                    endpoint: endpoint, keypath: key, resolver: resolver,
                    requester: requester, accessLabel: "Hjelper"
                )
            }
            let cell = try await RemoteEndpointAccessSupport.resolveMeddle(
                endpoint: endpoint, resolver: resolver, requester: requester, accessLabel: "Hjelper"
            )
            return try await cell.set(keypath: key, value: .object(payload), requester: requester) ?? .null
        }
    }

    func request(_ key: String, _ payload: Object? = nil) async throws -> Object {
        guard case .object(let result) = try await call(key, payload) else { throw EditorHelperError.unavailable }
        if case .bool(false)? = result["ok"] {
            if case .string(let message)? = result["message"] { throw EditorHelperError.rejected(message) }
            throw EditorHelperError.unavailable
        }
        if payload != nil && key.hasPrefix("editor.") {
            guard case .bool(true)? = result["ok"], result["superseded"] != .bool(true) else {
                throw EditorHelperError.stale
            }
        }
        return result
    }
}

@MainActor
final class EditorHelperSession: ObservableObject {
    enum Action {
        case ask(String), adjust(String, String), reject(String), accept(String)
    }
    static let choiceScript = "choose-language-model-v1"
    @Published private(set) var state: EditorHelperState? {
        didSet { checkedPreview = state?.checkedSkeleton() }
    }
    private var checkedPreview: SkeletonElement?
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var revision: Int?
    private var bridge: EditorHelperBridge?
    private var documentID = UUID().uuidString
    private var ticket = UUID()

    static func selectedPath(_ path: SkeletonNodePath?) -> String? {
        path.map { SkeletonEditPath(indices: $0.indices).description }
    }

    static func canAccept(_ editor: EditorState) -> Bool {
        editor.workingCopy != nil && editor.currentSourceBackedContext?.canEdit != false
            && editor.sourceBackedChangeNotice == nil
    }

    func preview(in editor: EditorState) -> SkeletonElement? {
        revision == editor.revision ? checkedPreview : nil
    }

    func reset() {
        let oldID = documentID
        if let bridge {
            Task { _ = try? await bridge.request("editor.close", ["documentID": .string(oldID)]) }
        }
        ticket = UUID()
        documentID = UUID().uuidString
        bridge = nil
        state = nil
        error = nil
        busy = false
        revision = nil
    }

    func load(_ editor: EditorState, connect: () async throws -> EditorHelperBridge) async {
        guard let draft = editor.workingConfiguration else { return }
        if revision != editor.revision { reset() }
        revision = editor.revision
        let id = documentID
        let token = UUID()
        ticket = token
        busy = true
        error = nil
        defer { if token == ticket { busy = false } }
        do {
            let connection: EditorHelperBridge
            if let bridge { connection = bridge }
            else {
                connection = try await connect()
                guard token == ticket, revision == editor.revision else { return }
                let safe = CellConfigurationEndpointRetargeting.removingRuntimeCredentials(from: draft)
                let value = try JSONDecoder().decode(ValueType.self, from: JSONEncoder().encode(safe))
                _ = try await connection.request("editor.open", ["documentID": .string(id), "configuration": value])
                guard token == ticket, revision == editor.revision else {
                    if documentID != id { _ = try? await connection.request("editor.close", ["documentID": .string(id)]) }
                    return
                }
                bridge = connection
            }
            let path = Self.selectedPath(editor.selectedNodePath)
            _ = try await connection.request("editor.select", ["documentID": .string(id), "path": path.map(ValueType.string) ?? .null])
            let result = try await read(connection, id)
            guard ticket == token, revision == editor.revision else { return }
            state = result
        } catch {
            if token == ticket {
                state = nil
                self.error = message(error)
            }
        }
    }

    private func read(_ connection: EditorHelperBridge, _ id: String) async throws -> EditorHelperState {
        let result = try await connection.request("editor.state")
        let value = try JSONDecoder().decode(EditorHelperState.self, from: JSONEncoder().encode(result))
        guard value.documentID == id else { throw EditorHelperError.stale }
        return value
    }

    private func message(_ failure: Error) -> String {
        CellConfigurationEndpointRetargeting.redactedTextForDisplay(
            (failure as? EditorHelperError ?? .unavailable).localizedDescription
        )
    }

    @discardableResult
    func perform(_ action: Action, in editor: EditorState) async -> Bool {
        guard let bridge, let current = state, revision == editor.revision, !busy else { return false }
        let id = documentID
        let token = ticket
        let helper = current.helper
        var payload: Object = ["documentID": .string(id)]
        let key: String
        switch action {
        case .ask(let text), .adjust(let text, _):
            guard !helper.noModel, let line = helper.modelLine, !text.isEmpty else { return false }
            payload["modelLine"] = .string(line)
            payload["selectionPath"] = Self.selectedPath(editor.selectedNodePath).map(ValueType.string)
            if case .adjust(_, let proposal) = action {
                guard proposal == helper.proposal?.id else { return false }
                key = "editor.helper.adjust"
                payload["text"] = .string(text)
                payload["proposalID"] = .string(proposal)
            } else {
                key = "editor.helper.ask"
                payload["question"] = .string(text)
            }
        case .reject(let proposal), .accept(let proposal):
            guard proposal == helper.proposal?.id else { return false }
            payload["proposalID"] = .string(proposal)
            if case .accept = action {
                guard Self.canAccept(editor), preview(in: editor) != nil else { return false }
                key = "editor.helper.accept"
            } else { key = "editor.helper.reject" }
        }
        busy = true
        error = nil
        defer { if token == ticket { busy = false } }
        do {
            _ = try await bridge.request(key, payload)
            let next = try await read(bridge, id)
            guard ticket == token, revision == editor.revision else { return false }
            if case .accept = action {
                // Keep the local source, permissions, bindings and credential-bearing references.
                guard Self.canAccept(editor), next.json == current.proposalJSON,
                      next.helper.proposal == nil, let skeleton = preview(in: editor) else {
                    throw EditorHelperError.stale
                }
                editor.replaceWorkingCopy(with: skeleton)
                revision = editor.revision
            }
            state = next
            return true
        } catch {
            if token == ticket { self.error = message(error) }
            return false
        }
    }

    func choose(_ key: String, payload: Object) async throws -> Object {
        guard let bridge, state?.helper.scriptID == Self.choiceScript else { throw EditorHelperError.unavailable }
        let token = ticket
        if key == "confirmStep" {
            let current = try await bridge.request("chatHub.state")
            guard case .object(let active)? = current["onboarding"],
                  case .object(let dryRun)? = active["lastDryRun"],
                  case .string(let id)? = payload["id"], dryRun["id"] == .string(id),
                  token == ticket else { throw EditorHelperError.stale }
        }
        let response = try await bridge.request("chatHub.onboarding." + key, payload)
        let chat = try await bridge.request("chatHub.state")
        guard token == ticket else { throw EditorHelperError.stale }
        guard case .object(var dialog)? = chat["onboarding"],
              case .object(let script)? = dialog["script"],
              case .string(Self.choiceScript)? = script["scriptID"] else { throw EditorHelperError.stale }
        dialog["message"] = response["message"]
        return dialog
    }
}
