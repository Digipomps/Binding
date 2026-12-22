import SwiftUI
import CellBase

struct EditorToolsPanel<Inspector: View>: View {
    @ObservedObject var editor: EditorState
    @ObservedObject var session: EditorHelperSession
    let compact: Bool
    let connect: () async throws -> EditorHelperBridge
    @ViewBuilder let inspector: () -> Inspector
    @State private var tab = "Inspektør"

    var body: some View {
        VStack(spacing: 8) {
            Picker("Verktøy", selection: $tab) {
                Text("Inspektør").tag("Inspektør")
                if compact { Text("Elementer").tag("Elementer") }
                Text("JSON").tag("JSON")
                Text("Hjelper").tag("Hjelper")
            }
            .labelsHidden().pickerStyle(.segmented).padding(.horizontal, 8).padding(.top, 8)
            switch tab {
            case "Hjelper":
                helper.task(id: "\(editor.revision):\(editor.selectionSummary)") {
                    await session.load(editor, connect: connect)
                }
            case "Elementer":
                SkeletonTreePanel(editorState: editor)
            case "JSON":
                ScrollView {
                    VStack(alignment: .leading) {
                        if let proposal = active?.helper.proposal {
                            EditorProposalBadge()
                            EditorHelperDiff(diff: proposal.diff)
                        }
                        Text(verbatim: active?.proposalJSON ?? localJSON)
                            .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }.padding(10)
                }
            default: inspector()
            }
        }
    }

    private var active: EditorHelperState? {
        session.revision == editor.revision ? session.state : nil
    }

    private var localJSON: String {
        guard let draft = editor.workingConfiguration else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let safe = CellConfigurationEndpointRetargeting.removingRuntimeCredentials(from: draft)
        return (try? String(decoding: encoder.encode(safe), as: UTF8.self)) ?? ""
    }

    private var helper: some View {
        VStack {
            if let error = session.error {
                Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                Button("Hent hjelperen") { Task { await session.load(editor, connect: connect) } }
            }
            if let state = active {
                EditorHelperPanel(state: state, name: editor.workingConfiguration?.name ?? "",
                                  canEdit: EditorHelperSession.canAccept(editor) && session.preview(in: editor) != nil,
                                  busy: session.busy, send: { await session.perform($0, in: editor) },
                                  choose: session.choose, refresh: { await session.load(editor, connect: connect) })
                    .id(state.documentID)
            } else if session.busy {
                ProgressView("Henter hjelperen …")
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct EditorProposalBadge: View {
    var body: some View {
        Text("Forslag fra hjelperen, forhåndsvist, ikke brukt")
            .font(.caption.bold()).foregroundStyle(Color(red: 0.56, green: 0.24, blue: 0.03))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Color(red: 1, green: 0.95, blue: 0.76), in: Capsule())
    }
}

private struct EditorHelperDiff: View {
    let diff: EditorHelperState.Proposal.Diff
    var body: some View {
        VStack(spacing: 0) {
            lines(diff.removed, removed: true)
            lines(diff.added, removed: false)
        }.font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            .accessibilityLabel("Endringer i JSON")
    }
    private func lines(_ rows: [String], removed: Bool) -> some View {
        ForEach(rows.indices, id: \.self) { index in
            Text(verbatim: (removed ? "− " : "+ ") + rows[index])
                .strikethrough(removed).padding(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((removed ? Color.red : Color.green).opacity(0.15))
        }
    }
}

struct EditorHelperPanel: View {
    let state: EditorHelperState
    let name: String
    let canEdit, busy: Bool
    let send: (EditorHelperSession.Action) async -> Bool
    let choose: (String, Object) async throws -> Object
    let refresh: () async -> Void
    @State private var input = ""
    @State private var adjustingID: String?
    @State private var choosing = false
    @State private var dismissed = false
    @FocusState private var focused: Bool

    private var helper: EditorHelperState.Helper { state.helper }
    private var adjusting: Bool { adjustingID != nil && adjustingID == helper.proposal?.id }
    private var followUp: Bool {
        guard !helper.noModel, !dismissed, let latest = helper.conversation.last else { return false }
        return latest.kind != "proposal" && (latest.kind != "cannot" || latest.alternative != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            disclosure
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if helper.noModel { offline }
                    else if helper.conversation.isEmpty { suggestions }
                    if helper.conversation.count > 1 {
                        DisclosureGroup("Tidligere spørsmål") {
                            ForEach(0..<(helper.conversation.count - 1), id: \.self) { index in
                                message(helper.conversation[index])
                            }
                        }
                    }
                    if let latest = helper.conversation.last { message(latest) }
                    if let proposal = helper.proposal { decisions(proposal) }
                    else if followUp, let latest = helper.conversation.last {
                        let audio = latest.alternative?.range(of: #"\b(audio|lyd)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
                        let title = audio ? "Forslag med lyd" : "Lag forslag"
                        HStack {
                            Button(title) { submit(title) }.buttonStyle(.borderedProminent)
                            if latest.kind == "cannot" { Button("Nei takk") { dismissed = true } }
                        }
                    }
                    if busy { ProgressView("Hjelperen svarer …").controlSize(.small) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if !helper.noModel { composer }
        }
        .buttonStyle(.bordered)
        .padding(9)
        .disabled(busy)
        .sheet(isPresented: $choosing, onDismiss: { Task { await refresh() } }) {
            EditorModelChoice(choose: choose)
        }
        .onChange(of: helper.proposal?.id) { _, _ in adjustingID = nil }
    }

    private var disclosure: some View {
        VStack(alignment: .leading, spacing: 4) {
            if helper.noModel {
                Text("Du har ikke valgt en språkmodell. Sjekken og elementlista virker uten modell.")
            } else {
                let line = helper.modelLine ?? ""
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: line.hasSuffix(" · Bytt") ? String(line.dropLast(4)) : line)
                    Button("Bytt") { choosing = true }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                }
                if helper.conversation.isEmpty { Text(verbatim: helper.disclosure) }
            }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(.secondary.opacity(0.3)))
    }

    @ViewBuilder private var suggestions: some View {
        let kind = helperSelection
        Text(kind + "Du kan for eksempel spørre:").foregroundStyle(.secondary)
        ForEach(state.examples, id: \.self) { question in
            Button(question) { submit(question) }.foregroundStyle(Color.accentColor)
        }
    }
    private var helperSelection: String {
        guard let kind = state.selectionKind else { return "" }
        return "Valgt: \(kind.prefix(1).uppercased() + kind.dropFirst())\(name.isEmpty ? "" : " · " + name). "
    }

    @ViewBuilder private var offline: some View {
        let findings = helper.findings ?? []
        let names = helper.elementNames ?? []
        Text("Sjekk av siden · \(findings.count) funn").bold()
        ForEach(findings.indices, id: \.self) { warning(findings[$0]) }
        Text("Elementer du kan bruke her").bold()
        Text(names.prefix(11).joined(separator: ", ")).foregroundStyle(.secondary)
        if names.count > 11 {
            DisclosureGroup("Se alle") { Text(names.joined(separator: ", ")) }
        }
        Text("Med en språkmodell kan hjelperen forklare og lage forslag til endringer. Du velger én modell, og den brukes i alle verktøyene i HAVEN.")
            .padding(9).background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        Button("Velg språkmodell") { choosing = true }.buttonStyle(.borderedProminent)
    }

    @ViewBuilder private func message(_ reply: EditorHelperState.Reply) -> some View {
        Text(verbatim: reply.question).padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 8)).padding(.leading, 24)
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: reply.text + (reply.alternative.map { " " + $0 } ?? "")).textSelection(.enabled)
            if !reply.sources.isEmpty { Text("Grunnlag: " + reply.sources.joined(separator: " · ")).font(.caption) }
            Text("\(reply.model) (\(reply.provider)) · Din rute").font(.caption).foregroundStyle(.secondary)
        }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8)).padding(.trailing, 24)
    }

    private func warning(_ message: String) -> some View {
        Text(verbatim: message).padding(7).frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.17), in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder private func decisions(_ proposal: EditorHelperState.Proposal) -> some View {
        EditorHelperDiff(diff: proposal.diff)
        if proposal.clean {
            Text("Sjekket før du ser det: skeleton-check ingen funn · alle nøkler finnes i cellene.")
                .font(.callout).padding(7).frame(maxWidth: .infinity, alignment: .leading)
                .background(.green.opacity(0.11), in: RoundedRectangle(cornerRadius: 6))
        }
        if !proposal.issues.isEmpty {
            warning("\(proposal.issues.count) funn jeg ikke fikk rettet: " + proposal.issues.joined(separator: " "))
        }
        if !proposal.uncheckedEndpoints.isEmpty {
            warning("Ikke sjekket: " + proposal.uncheckedEndpoints.joined(separator: ", "))
        }
        if !canEdit { Text("Godta krever skrivetilgang og et forslag som bare endrer sidens skeleton.").font(.caption) }
        ViewThatFits(in: .horizontal) {
            HStack { buttons(proposal) }.fixedSize()
            VStack(alignment: .leading) { buttons(proposal) }
        }
    }

    @ViewBuilder private func buttons(_ proposal: EditorHelperState.Proposal) -> some View {
        let accept = Button("Godta") { act(.accept(proposal.id)) }
        let reject = Button("Avvis") { act(.reject(proposal.id)) }
        let adjust = Button("Juster…") { adjustingID = proposal.id; focused = true }
        if proposal.clean {
            if canEdit {
                if helper.noModel || adjusting { accept } else { accept.buttonStyle(.borderedProminent) }
            }
            reject
            if !helper.noModel && !adjusting { adjust }
        } else {
            if !helper.noModel && !adjusting { adjust.buttonStyle(.borderedProminent) }
            reject
            if canEdit { Button("Godta likevel") { act(.accept(proposal.id)) }.tint(.orange) }
        }
    }

    private var composer: some View {
        HStack {
            TextField(adjusting ? "Hva vil du justere?" : "Spør om siden eller valgt element …", text: $input, axis: .vertical)
                .lineLimit(1...4).textFieldStyle(.roundedBorder).focused($focused)
                .accessibilityLabel("Spør hjelperen")
            let button = Button(adjusting ? "Juster" : "Spør") { submit(input) }
                .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if adjusting || (helper.proposal == nil && !followUp) { button.buttonStyle(.borderedProminent) }
            else { button }
        }
    }

    private func submit(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        if adjusting, let adjustingID { act(.adjust(question, adjustingID)) }
        else { act(.ask(question)) }
    }

    private func act(_ action: EditorHelperSession.Action) {
        Task {
            if await send(action) {
                input = ""
                dismissed = false
                adjustingID = nil
            }
        }
    }
}
