import Combine
import SwiftUI
import CellBase
import CellApple

/// HD-0696: the Butler is reachable from every surface of the app.
///
/// One «Butler» button in the shell replaces the old «Hjelp» button. It opens the
/// existing Butler Chat configuration in its own Porthole, as a panel over the
/// surface (trailing on Mac and iPad, a sheet on iPhone). The surface underneath
/// keeps its configuration, selection and drafts, because the main Porthole is
/// never touched. «Åpne som full flate» still replaces the surface, as «Hjelp» did.
enum BindingButlerAccess {
    static let buttonTitle = "Butler"
    static let accessibilityLabel = "Butler"
    static let systemImage = "bubble.left.and.text.bubble.right"
    static let help = "Åpne Butleren over flaten du står på. Flaten beholder det du har gjort."
    static let openFullSurfaceTitle = "Åpne som full flate"
    static let closeTitle = "Lukk Butler"
    static let panelWidth: CGFloat = 380

    /// A separate orchestrator, so loading the Butler never replaces the surface
    /// in `cell:///Porthole`.
    static let portholeCellName = "ButlerPorthole"
    static let portholeEndpoint = "cell:///ButlerPorthole"

    static func registerPorthole(on resolver: CellResolver) async {
        do {
            try await resolver.addCellResolve(
                name: portholeCellName,
                cellScope: .identityUnique,
                persistency: .ephemeral,
                identityDomain: "private",
                type: OrchestratorCell.self
            )
        } catch {
            let description = String(describing: error).lowercased()
            guard !description.contains("duplicatedendpointname"),
                  !description.contains("registeratalreadytakenendpoint"),
                  !description.contains("duplicatedcodingname") else {
                return
            }
            print("HAVEN local cell registration failed for \(portholeCellName): \(error)")
        }
    }

    /// The line at the top of the panel, built from the same payload that is
    /// staged in PersonalChatHub (`chatHub.help.openContextual`).
    static func contextLine(from payload: Object) -> String {
        let surface = string(payload["activeSurfaceName"]) ?? "ukjent flate"
        var line = "Du står på: \(surface)"
        if string(payload["editorMode"]) == "edit" {
            line += " · redigering"
        }
        return line
    }

    private static func string(_ value: ValueType?) -> String? {
        guard case .string(let text)? = value else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum BindingButlerPanelPresentation: Equatable {
    case trailingPanel
    case bottomSheet

    static func choose(isCompactWidth: Bool) -> BindingButlerPanelPresentation {
        isCompactWidth ? .bottomSheet : .trailingPanel
    }
}

@MainActor
final class BindingButlerPanelModel: ObservableObject {
    enum State: Equatable {
        case closed
        case loading
        case ready
        case failed(String)
    }

    @Published private(set) var state: State = .closed
    @Published private(set) var portholeViewModel: PortholeViewModel?
    @Published private(set) var skeleton: SkeletonElement?
    @Published private(set) var contextLine = ""
    private var loadedConfigurationName: String?
    private var chatHubEndpoint = BindingWebButlerSource.localChatHubEndpoint
    private var loadTask: Task<Void, Never>?

    var isOpen: Bool { state != .closed }

    func toggle(configuration: CellConfiguration, context: Object) {
        if isOpen {
            close()
        } else {
            open(configuration: configuration, context: context)
        }
    }

    func open(configuration: CellConfiguration, context: Object) {
        contextLine = BindingButlerAccess.contextLine(from: context)
        if portholeViewModel != nil, skeleton != nil, loadedConfigurationName == configuration.name {
            state = .ready
            loadTask = Task { [weak self] in
                await self?.stageContext(context)
            }
            return
        }
        state = .loading
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            await self?.load(configuration: configuration, context: context)
        }
    }

    /// Butler-paritet: konfigurasjonen hentes fra samme katalog som web når
    /// panelet åpnes. Feiler hentingen, viser panelet årsaken.
    func toggle(
        loader: @escaping @MainActor () async -> Result<CellConfiguration, BindingWebButlerSource.Failure>,
        context: Object
    ) {
        if isOpen {
            close()
            return
        }
        contextLine = BindingButlerAccess.contextLine(from: context)
        if portholeViewModel != nil, skeleton != nil,
           loadedConfigurationName == BindingWebButlerSource.configurationName {
            state = .ready
            loadTask = Task { [weak self] in
                await self?.stageContext(context)
            }
            return
        }
        state = .loading
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            let result = await loader()
            guard let self, !Task.isCancelled, self.state == .loading else { return }
            switch result {
            case let .success(configuration):
                await self.load(configuration: configuration, context: context)
            case let .failure(failure):
                self.fail(failure.message)
            }
        }
    }

    func close() {
        loadTask?.cancel()
        loadTask = nil
        state = .closed
    }

    private func load(configuration: CellConfiguration, context: Object) async {
        await BindingRuntimeBootstrap.ensureInfrastructureBaseline()
        guard await BindingLocalCellRegistration.shared.ensureLocallyRegistered() else {
            fail("De lokale HAVEN-cellene kunne ikke valideres, så Butleren kan ikke åpnes.")
            return
        }
        guard let resolver = CellBase.defaultCellResolver as? CellResolver else {
            fail("CellResolver er ikke klar.")
            return
        }
        await BindingButlerAccess.registerPorthole(on: resolver)
        guard let requester = await Self.requester() else {
            fail("HAVEN mangler requester-identitet.")
            return
        }
        do {
            guard let porthole = try await resolver.cellAtEndpoint(
                endpoint: BindingButlerAccess.portholeEndpoint,
                requester: requester
            ) as? OrchestratorCell else {
                fail("Butler-portholen er ikke tilgjengelig.")
                return
            }
            try await porthole.loadCellConfiguration(configuration, requester: requester)
            guard !Task.isCancelled, state == .loading else { return }
            portholeViewModel = PortholeViewModel(
                loadedPorthole: porthole,
                requester: requester,
                configuration: configuration
            )
            skeleton = configuration.skeleton
            loadedConfigurationName = configuration.name
            chatHubEndpoint = BindingWebButlerSource.chatHubEndpoint(in: configuration)
            state = .ready
        } catch {
            fail("Butleren kunne ikke åpnes: \(error.localizedDescription)")
            return
        }
        await stageContext(context)
    }

    /// Same staging as «Hjelp» did, so the Butler knows which surface you are on.
    private func stageContext(_ payload: Object) async {
        guard let resolver = CellBase.defaultCellResolver as? CellResolver,
              let requester = await Self.requester(),
              let chat = try? await resolver.cellAtEndpoint(
                endpoint: chatHubEndpoint,
                requester: requester
              ) as? Meddle else {
            return
        }
        _ = try? await chat.set(
            keypath: "chatHub.help.openContextual",
            value: .object(payload),
            requester: requester
        )
        portholeViewModel?.markLocalMutation()
    }

    private static func requester() async -> Identity? {
        if let identity = await BindingStartupIdentityVault.shared.identity(for: "private", makeNewIfNotFound: true) {
            return identity
        }
        return await CellBase.defaultIdentityVault?.identity(for: "private", makeNewIfNotFound: true)
    }

    private func fail(_ message: String) {
        guard state != .closed else { return }
        state = .failed(message)
    }
}

struct BindingButlerPanelView: View {
    @ObservedObject var model: BindingButlerPanelModel
    var onOpenFullSurface: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label(BindingButlerAccess.buttonTitle, systemImage: BindingButlerAccess.systemImage)
                    .font(.headline)
                Spacer(minLength: 8)
                Button(BindingButlerAccess.openFullSurfaceTitle, action: onOpenFullSurface)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("butler-panel-open-full")
                Button {
                    model.close()
                } label: {
                    Image(systemName: "xmark")
                        .frame(minWidth: 24, minHeight: 24)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(BindingButlerAccess.closeTitle)
                .accessibilityIdentifier("butler-panel-close")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 4)

            Text(model.contextLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
                .accessibilityIdentifier("butler-panel-context")

            Divider()

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("butler-panel")
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .closed, .loading:
            ProgressView("Åpner Butleren…")
                .padding(24)
                .frame(maxWidth: .infinity)
        case .failed(let message):
            Text(message)
                .font(.callout)
                .foregroundStyle(.red)
                .padding(14)
        case .ready:
            if let viewModel = model.portholeViewModel, let skeleton = model.skeleton {
                BindingSkeletonView(element: skeleton)
                    .environmentObject(viewModel)
            } else {
                Text("Butler Chat har ingen flate å vise.")
                    .foregroundStyle(.secondary)
                    .padding(14)
            }
        }
    }
}
