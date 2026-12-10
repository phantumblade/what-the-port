import Foundation

/// Persistence for saved server recipes in UserDefaults.
struct SavedServerStore {
    enum StoreError: Error, Equatable {
        case unreadableData
        case duplicateID
        case serverNotFound
    }

    static let storageKey = "servers.saved"
    static let customNamesKey = "servers.customNames"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() throws -> [SavedServer] {
        guard let stored = defaults.object(forKey: Self.storageKey) else { return [] }
        guard let data = stored as? Data,
              let servers = try? JSONDecoder().decode([SavedServer].self, from: data),
              Set(servers.map(\.id)).count == servers.count else {
            throw StoreError.unreadableData
        }
        return servers
    }

    func add(_ server: SavedServer) throws {
        var servers = try load()
        guard !servers.contains(where: { $0.id == server.id }) else {
            throw StoreError.duplicateID
        }
        servers.append(server)
        try save(servers)
    }

    func update(_ server: SavedServer) throws {
        var servers = try load()
        guard let index = servers.firstIndex(where: { $0.id == server.id }) else {
            throw StoreError.serverNotFound
        }
        servers[index] = server
        try save(servers)
    }

    func rename(id: UUID, to name: String) throws {
        var servers = try load()
        guard let index = servers.firstIndex(where: { $0.id == id }) else {
            throw StoreError.serverNotFound
        }
        servers[index].name = name
        try save(servers)
    }

    func remove(id: UUID) throws {
        var servers = try load()
        guard let index = servers.firstIndex(where: { $0.id == id }) else {
            throw StoreError.serverNotFound
        }
        servers.remove(at: index)
        try save(servers)
    }

    private func save(_ servers: [SavedServer]) throws {
        // Encode before writing. A failed load must never be treated as an
        // empty collection and overwrite the user's existing data.
        let data = try JSONEncoder().encode(servers)
        defaults.set(data, forKey: Self.storageKey)
    }

    func loadCustomNames() -> [String: String] {
        guard let dict = defaults.dictionary(forKey: Self.customNamesKey) as? [String: String] else {
            return [:]
        }
        return dict
    }

    func setCustomName(_ name: String?, forKey key: String) {
        var names = loadCustomNames()
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            names.removeValue(forKey: key)
        } else {
            names[key] = trimmed
        }
        defaults.set(names, forKey: Self.customNamesKey)
    }
}
