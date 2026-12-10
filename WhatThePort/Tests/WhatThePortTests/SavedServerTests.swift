import Foundation
import Testing
@testable import WhatThePort

struct SavedServerTests {
    private func withStore(_ body: (SavedServerStore, UserDefaults) throws -> Void) throws {
        let suite = "SavedServerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(SavedServerStore(defaults: defaults), defaults)
    }

    private var portfolio: SavedServer {
        SavedServer(name: "Portfolio", directory: "/tmp/portfolio", port: 3000,
                    executable: "/usr/local/bin/npm", arguments: ["run", "dev"])
    }

    @Test func newStoreStartsEmptyWithoutWriting() throws {
        try withStore { store, defaults in
            let loaded = try store.load()
            #expect(loaded.isEmpty)
            #expect(defaults.object(forKey: SavedServerStore.storageKey) == nil)
        }
    }

    @Test func recipesSurviveReopeningStore() throws {
        try withStore { store, defaults in
            let server = portfolio
            try store.add(server)
            let loaded = try SavedServerStore(defaults: defaults).load()
            #expect(loaded == [server])
        }
    }

    @Test func updateAndRemoveMutateTargetedRecipeOnly() throws {
        try withStore { store, defaults in
            let first = portfolio
            let second = SavedServer(name: "API", directory: "/tmp/api", port: 8000, command: "uv run fastapi dev")
            try store.add(first)
            try store.add(second)

            var edited = first
            edited.name = "My Portfolio"
            edited.port = 4000
            edited.arguments = ["-c", "pnpm run dev"]
            edited.executable = "/bin/zsh"
            try store.update(edited)

            var loaded = try SavedServerStore(defaults: defaults).load()
            #expect(loaded == [edited, second])
            #expect(edited.command == "pnpm run dev")

            try store.remove(id: first.id)
            loaded = try SavedServerStore(defaults: defaults).load()
            #expect(loaded == [second])
        }
    }

    @Test func renameChangesOnlyName() throws {
        try withStore { store, defaults in
            let original = portfolio
            try store.add(original)
            try store.rename(id: original.id, to: "Il mio Portfolio")
            var expected = original
            expected.name = "Il mio Portfolio"
            let loaded = try SavedServerStore(defaults: defaults).load()
            #expect(loaded == [expected])
        }
    }

    @Test func encodedRecipeContainsOnlyExplicitFields() throws {
        let data = try JSONEncoder().encode(portfolio)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == Set(["id", "name", "directory", "port", "executable", "arguments"]))
    }

    @Test func unreadableDataThrowsAndIsNeverOverwritten() throws {
        try withStore { store, defaults in
            let server = portfolio
            for original in [Data("not JSON".utf8), Data("{}".utf8), Data("[{}]".utf8)] {
                defaults.set(original, forKey: SavedServerStore.storageKey)
                #expect(throws: SavedServerStore.StoreError.unreadableData) { try store.load() }
                #expect(throws: SavedServerStore.StoreError.unreadableData) { try store.add(server) }
                #expect(throws: SavedServerStore.StoreError.unreadableData) { try store.update(server) }
                #expect(throws: SavedServerStore.StoreError.unreadableData) { try store.remove(id: server.id) }
                #expect(throws: SavedServerStore.StoreError.unreadableData) {
                    try store.rename(id: server.id, to: "Changed")
                }
                #expect(defaults.data(forKey: SavedServerStore.storageKey) == original)
            }
        }
    }

    @Test func wrongStorageTypeIsPreserved() throws {
        try withStore { store, defaults in
            defaults.set("unreadable", forKey: SavedServerStore.storageKey)
            #expect(throws: SavedServerStore.StoreError.unreadableData) { try store.add(portfolio) }
            #expect(defaults.string(forKey: SavedServerStore.storageKey) == "unreadable")
        }
    }

    @Test func duplicateAndMissingIDsDoNotChangeStorage() throws {
        try withStore { store, defaults in
            let server = portfolio
            try store.add(server)
            let original = defaults.data(forKey: SavedServerStore.storageKey)
            #expect(throws: SavedServerStore.StoreError.duplicateID) { try store.add(server) }
            #expect(throws: SavedServerStore.StoreError.serverNotFound) {
                try store.rename(id: UUID(), to: "Unknown")
            }
            #expect(throws: SavedServerStore.StoreError.serverNotFound) {
                try store.remove(id: UUID())
            }
            #expect(defaults.data(forKey: SavedServerStore.storageKey) == original)
        }
    }
}
