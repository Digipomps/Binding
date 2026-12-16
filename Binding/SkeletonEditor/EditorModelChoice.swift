import SwiftUI
import CellBase

/// The existing Butler conversation stays on the same bridge as the editor.
/// Only Butler's own options and explicit confirmation are forwarded here.
struct EditorModelChoice: View {
    let choose: (String, Object) async throws -> Object
    @Environment(\.dismiss) private var dismiss
    @State private var dialog: Object = [:]
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Butler · Velg språkmodell").font(.headline)
                Spacer()
                Button("Lukk") { dismiss() }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let message = BindingChatValue.string(dialog["message"]) { Text(verbatim: message) }
                    if let error { Text(verbatim: error).foregroundStyle(.orange) }
                    if let dryRun = BindingChatValue.object(dialog["lastDryRun"]),
                       let id = BindingChatValue.string(dryRun["id"]),
                       let summary = BindingChatValue.string(dryRun["understoodSummary"]) {
                        Text(verbatim: summary)
                        Button("Lagre dette steget") { run("confirmStep", ["id": .string(id)]) }.buttonStyle(.borderedProminent)
                    } else if let step = BindingChatValue.object(dialog["currentStep"]) {
                        Text(verbatim: BindingChatValue.string(step["prompt"]) ?? "")
                        let options = BindingChatValue.list(step["options"]) ?? []
                        ForEach(options.indices, id: \.self) { index in
                            if let row = BindingChatValue.object(options[index]),
                               let label = BindingChatValue.string(row["label"]),
                               let payload = BindingChatValue.object(row["selectPayload"]) {
                                Button(label) { run("answer", payload) }.buttonStyle(.bordered)
                            }
                        }
                    }
                    if busy { ProgressView() }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding().disabled(busy)
#if os(macOS)
        .frame(width: 380, height: 460)
#endif
        .task { await request("start", ["scriptID": .string(EditorHelperSession.choiceScript)]) }
    }

    private func run(_ key: String, _ payload: Object = [:]) {
        Task { await request(key, payload) }
    }

    private func request(_ key: String, _ payload: Object) async {
        busy = true
        defer { busy = false }
        do {
            dialog = try await choose(key, payload)
            error = nil
            if key == "confirmStep" { dismiss() }
        } catch {
            self.error = "Kunne ikke fortsette modellvalget her. Åpne Butler for å fortsette."
        }
    }
}
