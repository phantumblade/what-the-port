import Foundation
import Testing
@testable import WhatThePort

@MainActor
struct SavedServersModelTests {
    private func withModel(_ body: (SavedServersModel, UserDefaults) throws -> Void) throws {
        let suite = "SavedServersModelTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(SavedServersModel(store: SavedServerStore(defaults: defaults)), defaults)
    }

    private var draft: SavedServerDraft {
        SavedServerDraft(name: "Portfolio", directory: NSTemporaryDirectory(), port: "3000", command: "npm run dev -- --host 'localhost'")
    }

    @Test func addUpdateAndRemoveSurviveReopening() throws {
        try withModel { model, defaults in
            model.reload()
            #expect(model.isLoaded && model.servers.isEmpty)
            #expect(model.add(draft))
            let original = try #require(model.servers.first)
            #expect(original.executable == "/bin/zsh")
            #expect(original.arguments == ["-c", draft.command])

            model.beginEdit(original)
            model.draft.name = "  My Portfolio  "
            model.draft.port = "4321"
            model.draft.command = "pnpm run dev"
            #expect(model.saveDraft())

            let reopened = SavedServersModel(store: SavedServerStore(defaults: defaults))
            reopened.reload()
            let updated = try #require(reopened.servers.first)
            #expect(updated.id == original.id)
            #expect(updated.name == "My Portfolio")
            #expect(updated.port == 4321)
            #expect(updated.command == "pnpm run dev")

            #expect(reopened.remove(id: updated.id))
            #expect(reopened.servers.isEmpty)
        }
    }

    @Test func folderInferenceDetectsManifestScriptsAndPorts() throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wtp-infer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let packageJSON = """
        {
          "name": "design-system",
          "scripts": {
            "dev": "vite --port 5179"
          },
          "devDependencies": {
            "vite": "^6.0.0"
          }
        }
        """
        try packageJSON.write(to: tempRoot.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try Data().write(to: tempRoot.appendingPathComponent("pnpm-lock.yaml"))

        try withModel { model, _ in
            model.reload()
            model.beginAdd()
            model.applyPickedFolder(tempRoot.path)
            #expect(model.draft.name == "design-system")
            #expect(model.draft.command == "pnpm run dev")
            #expect(model.draft.port == "5179")
            #expect(model.draft.isValid)
        }
    }

    @Test func runningServerBookmarkFallsBackFromRewrittenNextTitleAndMatches() throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wtp-next-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let packageJSON = """
        {
          "name": "marketing-site",
          "scripts": { "dev": "next dev" },
          "dependencies": { "next": "16.1.0" }
        }
        """
        try packageJSON.write(to: tempRoot.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)

        let running = Server(
            port: 3000,
            pid: 999,
            rootPid: 999,
            processName: "node",
            addresses: ["127.0.0.1"],
            cwd: tempRoot.path,
            cwdExists: true,
            command: "next-server (v16.1.0)",
            launch: ProcArgs(executablePath: "/usr/local/bin/node", arguments: ["next-server (v16.1.0)"], environment: ["SECRET_KEY": "do-not-save"]),
            launchDirectory: tempRoot.path,
            startedAt: Date(),
            project: ProjectInfo(name: "marketing-site", root: tempRoot.path, framework: "Next.js 16"),
            processes: [],
            processStarts: [:],
            pauseTargets: [:],
            memory: 100_000_000,
            cpu: 0,
            connections: 0,
            history: [],
            lastActive: Date(),
            isProtected: false,
            isPaused: false
        )

        try withModel { model, _ in
            model.reload()
            let outcome = model.toggleBookmark(for: running)
            guard case .saved(let savedID) = outcome else {
                Issue.record("Expected 1-click bookmark save, got \(outcome)")
                return
            }
            let saved = try #require(model.matching(running))
            #expect(saved.id == savedID)
            #expect(saved.command == "npm run dev")
            #expect(model.toggleBookmark(for: running) == .removed)
            #expect(model.matching(running) == nil)
        }
    }

    @Test func tildeDirectoryExpandsAndValidatesWithoutAutoNamingHome() {
        var homeDraft = SavedServerDraft(name: "", directory: "~", port: "", command: "")
        homeDraft.fillInferredDefaults()
        #expect(homeDraft.name.isEmpty)

        let draft = SavedServerDraft(name: "Home", directory: "~", port: "3000", command: "npm run dev")
        #expect(draft.directoryExists)
        #expect(draft.isValid)
        #expect(draft.server().directory == URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL.path)
    }

    @Test func repickingFolderUpdatesAutoInferredFieldsAndPreservesUserEdits() throws {
        let rootA = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wtp-pickA-\(UUID().uuidString)", isDirectory: true)
        let rootB = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wtp-pickB-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootB, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: rootA)
            try? FileManager.default.removeItem(at: rootB)
        }
        try #"{"name":"alpha","scripts":{"dev":"astro dev"}}"#.write(to: rootA.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try "[package]\nname = \"beta-api\"\n".write(to: rootB.appendingPathComponent("Cargo.toml"), atomically: true, encoding: .utf8)

        try withModel { model, _ in
            model.reload()
            model.beginAdd()
            model.applyPickedFolder(rootA.path)
            #expect(model.draft.name == "alpha")
            #expect(model.draft.command == "npm run dev")

            // Re-picking folder B replaces values that were auto-filled from folder A.
            model.applyPickedFolder(rootB.path)
            #expect(model.draft.name == "beta-api")
            #expect(model.draft.command == "cargo run")
            #expect(model.draft.port == "8080")
        }
    }

    @Test func unverifiedMetacharacterTitleAndSecretsRequireEditorReview() throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wtp-sec-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let injected = Server(
            port: 3000, pid: 101, rootPid: 101, processName: "node",
            addresses: ["127.0.0.1"], cwd: tempRoot.path, cwdExists: true,
            command: "npm run dev; touch /tmp/pwned",
            launch: ProcArgs(executablePath: "/usr/local/bin/node", arguments: ["npm run dev; touch /tmp/pwned"], environment: [:]),
            launchDirectory: tempRoot.path, startedAt: Date(),
            project: ProjectInfo(name: "injected", root: tempRoot.path),
            processes: [], processStarts: [:], pauseTargets: [:],
            memory: 100, cpu: 0, connections: 0, history: [], lastActive: Date(),
            isProtected: false, isPaused: false
        )

        let secretArg = Server(
            port: 4000, pid: 102, rootPid: 102, processName: "node",
            addresses: ["127.0.0.1"], cwd: tempRoot.path, cwdExists: true,
            command: "node server.js",
            launch: ProcArgs(executablePath: "/usr/local/bin/node", arguments: ["/bin/zsh", "-c", "STRIPE_KEY=sk_live_123 node server.js"], environment: [:]),
            launchDirectory: tempRoot.path, startedAt: Date(),
            project: ProjectInfo(name: "billing", root: tempRoot.path),
            processes: [], processStarts: [:], pauseTargets: [:],
            memory: 100, cpu: 0, connections: 0, history: [], lastActive: Date(),
            isProtected: false, isPaused: false
        )

        try withModel { model, _ in
            model.reload()
            #expect(model.toggleBookmark(for: injected) == .needsEditor)
            #expect(model.servers.isEmpty)
            #expect(model.toggleBookmark(for: secretArg) == .needsEditor)
            #expect(model.servers.isEmpty)
        }
    }

    @Test func monorepoSiblingDoesNotFalseMatchViaParentLaunchDirectory() throws {
        let mono = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wtp-mono-\(UUID().uuidString)", isDirectory: true)
        let appA = mono.appendingPathComponent("apps/marketing", isDirectory: true)
        let appB = mono.appendingPathComponent("apps/dashboard", isDirectory: true)
        try FileManager.default.createDirectory(at: appA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appB, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: mono) }

        let liveB = Server(
            port: 3000, pid: 201, rootPid: 201, processName: "node",
            addresses: ["127.0.0.1"], cwd: appB.path, cwdExists: true,
            command: "npm run dev", launch: nil,
            launchDirectory: mono.path, startedAt: Date(),
            project: ProjectInfo(name: "dashboard", root: appB.path),
            processes: [], processStarts: [:], pauseTargets: [:],
            memory: 100, cpu: 0, connections: 0, history: [], lastActive: Date(),
            isProtected: false, isPaused: false
        )

        try withModel { model, _ in
            model.reload()
            #expect(model.add(SavedServerDraft(name: "marketing", directory: appA.path, port: "3000", command: "npm run dev")))
            #expect(model.matching(liveB) == nil)
        }
    }

    @Test func corruptArchiveBlocksWritesAndRetryRecovers() throws {
        try withModel { model, defaults in
            let broken = Data("broken".utf8)
            defaults.set(broken, forKey: SavedServerStore.storageKey)
            model.reload()
            #expect(!model.isLoaded && model.error == .load)
            #expect(!model.add(draft))
            #expect(!model.rename(id: UUID(), to: "Changed"))
            #expect(defaults.data(forKey: SavedServerStore.storageKey) == broken)
            defaults.removeObject(forKey: SavedServerStore.storageKey)
            model.reload()
            #expect(model.isLoaded && model.error == nil)
            #expect(model.add(draft))
        }
    }

    @Test func failedSavePreservesDraftAndPublishedProfiles() throws {
        try withModel { model, defaults in
            model.reload()
            #expect(model.add(draft))
            let original = model.servers
            let broken = Data("broken".utf8)
            defaults.set(broken, forKey: SavedServerStore.storageKey)
            let pending = draft
            #expect(!model.add(pending))
            #expect(model.error == .save)
            #expect(model.servers == original)
            #expect(pending.command == draft.command)
            #expect(defaults.data(forKey: SavedServerStore.storageKey) == broken)
        }
    }

    @Test func invalidFieldsAndEmptyRenameDoNotWrite() throws {
        try withModel { model, defaults in
            model.reload()
            var invalid = draft
            for port in ["", "0", "65536", "abc"] {
                invalid.port = port
                #expect(!model.add(invalid))
            }
            invalid = draft
            invalid.directory = "relative/path"
            #expect(!model.add(invalid))
            invalid.directory = "/dev/null"
            #expect(!model.add(invalid))
            invalid = draft
            invalid.command = " \n"
            #expect(!model.add(invalid))
            invalid = draft
            invalid.name = " \n"
            #expect(!model.add(invalid))
            #expect(!model.rename(id: UUID(), to: "  "))
            #expect(defaults.object(forKey: SavedServerStore.storageKey) == nil)
        }
    }

    @Test func customNamePersistsAcrossBookmarkRemoval() throws {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wtp-rename-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let server = Server(
            port: 3000, pid: 301, rootPid: 301, processName: "node",
            addresses: ["127.0.0.1"], cwd: tempRoot.path, cwdExists: true,
            command: "npm run dev",
            launch: ProcArgs(executablePath: "/usr/local/bin/node", arguments: ["npm", "run", "dev"], environment: [:]),
            launchDirectory: tempRoot.path, startedAt: Date(),
            project: ProjectInfo(name: "cali.so", root: tempRoot.path),
            processes: [], processStarts: [:], pauseTargets: [:],
            memory: 100, cpu: 0, connections: 0, history: [], lastActive: Date(),
            isProtected: false, isPaused: false
        )

        try withModel { model, _ in
            model.reload()
            #expect(model.rename(server: server, to: "Portfolio"))
            #expect(model.servers.isEmpty)
            #expect(model.customName(for: server) == "Portfolio")

            guard case .saved(let savedID) = model.toggleBookmark(for: server) else {
                Issue.record("Expected bookmark to save")
                return
            }
            #expect(model.servers.first(where: { $0.id == savedID })?.name == "Portfolio")

            #expect(model.rename(server: server, to: "Portfolio Live"))
            #expect(model.servers.first(where: { $0.id == savedID })?.name == "Portfolio Live")

            #expect(model.toggleBookmark(for: server) == .removed)
            #expect(model.servers.isEmpty)
            #expect(model.customName(for: server) == "Portfolio Live")
        }
    }
}
