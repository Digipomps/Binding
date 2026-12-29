import CellBase
import Foundation

/// Decides, before the first lookup, whether the resolver may create a stored
/// shared Cell. `SharedCellRegister.json` says which stored Cell a shared name
/// points at. Installations from before that file have the names in the
/// Porthole's `NamedEmitters.json`, which is read only when a Porthole opens. A
/// lookup before that would create an empty Cell and hide the stored one.
///
/// Nothing here deletes, moves or rewrites a stored Cell or an old table.
@MainActor
enum BindingSharedCellNames {
    enum State: Equatable {
        case ready
        /// Earlier storage exists, but not a sure answer to which Cell a name
        /// points at. The resolver then refuses to create one.
        case unavailable(Reason)
    }

    enum Reason: String {
        case tableMissing, tableUnreadable, nameMissing, conflict, cellMissing, registerNotWritten
    }

    enum StoredNames: Equatable {
        case registered
        case neverUsed
        case names([String: String])
        case unavailable(Reason)
    }

    /// Every stored shared Cell this app has.
    static let persistentNames = ["TrustedIssuers"]

    static let registerFilename = "SharedCellRegister.json"
    private static let ownerBoundRegisterFilename = "OwnerBoundCellRegister.json"
    private static let scaffoldCellsFilename = "ScaffoldCells.json"
    private static let tableFilename = "NamedEmitters.json"

    private static var running: Task<State, Never>?

    @discardableResult
    static func prepare(on resolver: CellResolver) async -> State {
        await resolver.requireSharedCellRegister(true)
        if let running { return await running.value }
        let task = Task { await restore(on: resolver) }
        running = task
        let state = await task.value
        running = nil
        if case .unavailable(let reason) = state {
            print("HAVEN shared cell names are not available (\(reason.rawValue)). Stored content is kept and no new shared cell is created.")
        }
        return state
    }

    private static func restore(on resolver: CellResolver) async -> State {
        guard let root = CellBase.documentRootPath, !root.isEmpty else {
            return .unavailable(.tableMissing)
        }
        switch storedNames(in: URL(fileURLWithPath: root, isDirectory: true)) {
        case .registered:
            return .ready
        case .unavailable(let reason):
            return .unavailable(reason)
        case .neverUsed:
            return await provision(on: resolver)
        case .names(let names):
            guard let requester = await CellBase.defaultIdentityVault?.identity(
                for: "private",
                makeNewIfNotFound: true
            ) else {
                return .unavailable(.registerNotWritten)
            }
            // Only names with a registered persistent resolve enter the register.
            try? await resolver.addCellResolve(
                name: "TrustedIssuers",
                cellScope: .scaffoldUnique,
                persistency: .persistant,
                identityDomain: "private",
                type: TrustedIssuerCell.self
            )
            let current = await resolver.namedCells(requester: requester)
            await resolver.setNamedCells(current.merging(names) { _, stored in stored }, requester: requester)
            let restored = await resolver.namedCells(requester: requester)
            let registered = Set(await persistentSharedNames(on: resolver, requester: requester))
            guard names.allSatisfy({ restored[$0.key] == $0.value && registered.contains($0.key) }) else {
                return .unavailable(.registerNotWritten)
            }
            return await provision(on: resolver)
        }
    }

    private static func provision(on resolver: CellResolver) async -> State {
        do {
            try await resolver.provisionSharedCellRegister()
            return .ready
        } catch {
            return .unavailable(.registerNotWritten)
        }
    }

    static func persistentSharedNames(on resolver: CellResolver, requester: Identity) async -> [String] {
        await resolver.resolverRegistrySnapshot(requester: requester).resolves
            .filter { $0.cellScope == .scaffoldUnique && $0.persistancy == .persistant }
            .map(\.name)
    }

    /// Reads what earlier versions wrote. Only the Portholes this app has
    /// recorded are read; Cells are never searched for.
    static func storedNames(in root: URL) -> StoredNames {
        let files = FileManager.default
        func exists(_ filename: String) -> Bool {
            files.fileExists(atPath: root.appendingPathComponent(filename).path)
        }
        if exists(registerFilename) { return .registered }

        let container = root.appendingPathComponent("CellsContainer", isDirectory: true)
        do {
            // Cells are stored under CellsContainer; older ones directly in the root.
            var entries = files.fileExists(atPath: root.path) ? try files.contentsOfDirectory(atPath: root.path) : []
            if files.fileExists(atPath: container.path) {
                entries += try files.contentsOfDirectory(atPath: container.path)
            }
            guard entries.contains(where: { UUID(uuidString: $0) != nil })
                    || exists(ownerBoundRegisterFilename) || exists(scaffoldCellsFilename) else {
                return .neverUsed
            }

            var portholes = Set<String>()
            if exists(ownerBoundRegisterFilename) {
                let register: [String: [String: String]] = try decode(root.appendingPathComponent(ownerBoundRegisterFilename))
                portholes.formUnion(register.values.compactMap { $0["Porthole"] })
            }
            if exists(scaffoldCellsFilename) {
                let cells: [String: String] = try decode(root.appendingPathComponent(scaffoldCellsFilename))
                portholes.formUnion(cells.filter { $0.key == "Porthole" || $0.key.hasPrefix("Porthole|") }.values)
            }

            var tables: [[String: String]] = []
            for uuid in portholes where UUID(uuidString: uuid) != nil {
                for folder in [container, root] {
                    let table = folder.appendingPathComponent(uuid).appendingPathComponent(tableFilename)
                    if files.fileExists(atPath: table.path) { tables.append(try decode(table)) }
                }
            }
            guard !tables.isEmpty else { return .unavailable(.tableMissing) }

            var names: [String: String] = [:]
            for name in persistentNames {
                let uuids = Set(tables.compactMap { $0[name] })
                // Earlier versions could drop a valid name from the table, so an
                // absent name does not show that the Cell never existed.
                guard let uuid = uuids.first else { return .unavailable(.nameMissing) }
                guard uuids.count == 1 else { return .unavailable(.conflict) }
                guard UUID(uuidString: uuid) != nil, [container, root].contains(where: {
                    files.fileExists(atPath: $0.appendingPathComponent(uuid).appendingPathComponent("typedCell.json").path)
                }) else {
                    return .unavailable(.cellMissing)
                }
                names[name] = uuid
            }
            return .names(names)
        } catch {
            return .unavailable(.tableUnreadable)
        }
    }

    private static func decode<Value: Decodable>(_ url: URL) throws -> Value {
        try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
    }
}
