import Darwin
import Foundation
import Observation

/// State, project inference, and background launching for saved server recipes.
@MainActor
@Observable
final class SavedServersModel {
    enum Failure: Equatable {
        case load
        case save
    }

    enum RunState: Equatable {
        case starting
        case failed(String)
    }

    enum BookmarkOutcome: Equatable {
        case saved(UUID)
        case removed
        case needsEditor
    }

    private struct ActiveLaunch {
        let token: UUID
        var pid: pid_t?
        var startedAt: Date?
    }

    private(set) var servers: [SavedServer] = []
    private(set) var customNames: [String: String] = [:]
    private(set) var isLoaded = false
    private(set) var error: Failure?
    private(set) var runStates: [UUID: RunState] = [:]

    /// Stored on the model so the form survives MenuBarExtra closing while NSOpenPanel is open.
    var draft = SavedServerDraft()
    var editingID: UUID?

    /// Keeps ServerMonitor's savedPorts synced so low ports (< minPort) and cargo/go binaries are scanned.
    @ObservationIgnored var onPortsChanged: ((Set<Int>) -> Void)?

    private let store: SavedServerStore
    private var activeLaunches: [UUID: ActiveLaunch] = [:]

    init(store: SavedServerStore = SavedServerStore()) {
        self.store = store
        self.customNames = store.loadCustomNames()
    }

    var editingServer: SavedServer? {
        guard let editingID else { return nil }
        return servers.first { $0.id == editingID }
    }

    func reload() {
        customNames = store.loadCustomNames()
        do {
            servers = try store.load()
            isLoaded = true
            error = nil
            onPortsChanged?(Set(servers.map(\.port)))
        } catch {
            isLoaded = false
            self.error = .load
        }
    }

    // MARK: - Draft lifecycle

    func beginAdd(from running: Server? = nil) {
        clearSaveError()
        editingID = nil
        if let running {
            var candidate = SavedServerDraft.from(runningServer: running)
            if let custom = customName(for: running) {
                candidate.name = custom
            }
            draft = candidate
        } else {
            draft = SavedServerDraft()
        }
    }

    func beginEdit(_ server: SavedServer) {
        clearSaveError()
        editingID = server.id
        draft = SavedServerDraft(from: server)
    }

    func applyPickedFolder(_ path: String) {
        draft.applyPickedDirectory(path)
    }

    @discardableResult
    func saveDraft() -> Bool {
        if let editingID {
            return update(id: editingID, with: draft)
        }
        return add(draft)
    }

    // MARK: - CRUD

    @discardableResult
    func add(_ draft: SavedServerDraft) -> Bool {
        guard isLoaded, draft.isValid else { return false }
        do {
            try store.add(draft.server())
            reload()
            return isLoaded
        } catch {
            self.error = .save
            return false
        }
    }

    @discardableResult
    func update(id: UUID, with draft: SavedServerDraft) -> Bool {
        guard isLoaded, draft.isValid else { return false }
        let updated = draft.server(id: id)
        do {
            try store.update(updated)
            store.setCustomName(updated.name, forKey: Self.customNameKey(port: updated.port, directory: updated.standardizedDirectory))
            runStates.removeValue(forKey: id)
            reload()
            return isLoaded
        } catch {
            self.error = .save
            return false
        }
    }

    @discardableResult
    func rename(id: UUID, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isLoaded, !trimmed.isEmpty else { return false }
        do {
            if let existing = servers.first(where: { $0.id == id }) {
                store.setCustomName(trimmed, forKey: Self.customNameKey(port: existing.port, directory: existing.standardizedDirectory))
            }
            try store.rename(id: id, to: trimmed)
            reload()
            return isLoaded
        } catch {
            self.error = .save
            return false
        }
    }

    @discardableResult
    func rename(server: Server, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard server.container == nil, !trimmed.isEmpty else { return false }
        if !isLoaded { reload() }
        if let key = Self.customNameKey(for: server) {
            store.setCustomName(trimmed, forKey: key)
            customNames[key] = trimmed
        }
        if let saved = matching(server) {
            return rename(id: saved.id, to: trimmed)
        }
        return true
    }

    @discardableResult
    func remove(id: UUID) -> Bool {
        guard isLoaded else { return false }
        do {
            try store.remove(id: id)
            let launch = activeLaunches.removeValue(forKey: id)
            runStates.removeValue(forKey: id)
            if let pid = launch?.pid {
                Self.terminateLaunch(pid: pid, startedAt: launch?.startedAt, monitor: nil)
            }
            if editingID == id { editingID = nil }
            reload()
            return isLoaded
        } catch {
            self.error = .save
            return false
        }
    }

    func clearSaveError() {
        if error == .save { error = nil }
    }

    func clearFailure(for id: UUID) {
        if case .failed = runStates[id] {
            runStates.removeValue(forKey: id)
        }
    }

    // MARK: - Matching & bookmarking running servers

    func customName(for server: Server) -> String? {
        guard server.container == nil else { return nil }
        if let saved = matching(server) {
            return saved.name
        }
        for dir in Self.candidateDirectories(for: server) {
            if let name = customNames[Self.customNameKey(port: server.port, directory: dir)] {
                return name
            }
        }
        if let cwd = server.cwd.map(Self.standardizePath) {
            let prefix = "\(server.port)|"
            for (key, name) in customNames where key.hasPrefix(prefix) {
                let target = String(key.dropFirst(prefix.count))
                guard target != "/", target != Self.homeStandardized else { continue }
                if cwd.hasPrefix(target + "/") { return name }
            }
        }
        return nil
    }

    private static func customNameKey(port: Int, directory: String) -> String {
        "\(port)|\(directory)"
    }

    private static func customNameKey(for server: Server) -> String? {
        guard let dir = candidateDirectories(for: server).first else { return nil }
        return customNameKey(port: server.port, directory: dir)
    }

    private static func candidateDirectories(for server: Server) -> [String] {
        [server.project.root, server.launchDirectory, server.cwd]
            .compactMap { $0 }
            .map(standardizePath)
            .filter { !$0.isEmpty }
    }

    func matching(_ server: Server) -> SavedServer? {
        guard server.container == nil else { return nil }
        return servers.first { saved in
            Self.matches(saved: saved, live: server)
        }
    }

    func liveServer(for saved: SavedServer, in monitor: ServerMonitor) -> Server? {
        if let launch = activeLaunches[saved.id], let pid = launch.pid,
           let byPid = monitor.servers.first(where: { live in
               guard live.container == nil else { return false }
               if let start = live.processStarts[pid], let expected = launch.startedAt {
                   return abs(start.timeIntervalSince(expected)) < 0.05
               }
               return live.rootPid == pid || live.pid == pid
           }) {
            return byPid
        }
        return monitor.servers.first { live in
            Self.matches(saved: saved, live: live)
        }
    }

    private static let homeStandardized = standardizePath(NSHomeDirectory())

    private static func matches(saved: SavedServer, live: Server) -> Bool {
        guard live.container == nil, live.port == saved.port else { return false }
        let target = saved.standardizedDirectory
        let cwd = live.cwd.map(standardizePath)
        let root = live.project.root.map(standardizePath)
        let launchDir = live.launchDirectory.map(standardizePath)
        let exact = [cwd, root, launchDir].compactMap { $0 }
        guard !exact.isEmpty else { return false }
        if exact.contains(target) { return true }
        // Allow a process running inside a subfolder of the saved project root,
        // but never treat `/` or `~` as a wildcard parent and never match a
        // sibling monorepo package via a shared parent `launchDirectory`.
        guard target != "/", target != homeStandardized else { return false }
        if let cwd, cwd.hasPrefix(target + "/") { return true }
        return false
    }

    @discardableResult
    func toggleBookmark(for server: Server) -> BookmarkOutcome {
        if !isLoaded { reload() }
        if let existing = matching(server) {
            return remove(id: existing.id) ? .removed : .needsEditor
        }
        var candidate = SavedServerDraft.from(runningServer: server)
        if let custom = customName(for: server) {
            candidate.name = custom
        }
        if candidate.isValid, candidate.hasVerifiedCommand, !SavedServerDraft.looksSensitive(candidate.command) {
            let previousIDs = Set(servers.map(\.id))
            if add(candidate), let created = servers.first(where: { !previousIDs.contains($0.id) }) {
                return .saved(created.id)
            }
        }
        editingID = nil
        draft = candidate
        return .needsEditor
    }

    // MARK: - Starting & stopping

    func isStarting(_ id: UUID) -> Bool {
        runStates[id] == .starting
    }

    func failureMessage(for id: UUID) -> String? {
        if case .failed(let message) = runStates[id] { return message }
        return nil
    }

    func start(_ saved: SavedServer, monitor: ServerMonitor) {
        if liveServer(for: saved, in: monitor) != nil {
            runStates.removeValue(forKey: saved.id)
            return
        }
        guard activeLaunches[saved.id] == nil, runStates[saved.id] != .starting else { return }
        guard saved.directoryExists else {
            runStates[saved.id] = .failed(L10n.text("Folder not found"))
            return
        }
        guard ProcessControl.isPortFree(saved.port) else {
            runStates[saved.id] = .failed(L10n.format("Port %d is already in use", saved.port))
            monitor.requestScan()
            return
        }

        let id = saved.id
        let token = UUID()
        activeLaunches[id] = ActiveLaunch(token: token, pid: nil, startedAt: nil)
        runStates[id] = .starting
        monitor.savedPorts.insert(saved.port)

        let directory = saved.standardizedDirectory
        let port = saved.port
        let logURL = saved.logURL
        let spec = ProcessControl.LaunchSpec(executable: saved.executable, arguments: saved.arguments)

        Task { [weak self] in
            let spawned = await Task.detached(priority: .userInitiated) { () -> (pid: pid_t, startedAt: Date?)? in
                let env = Shell.loginEnvironment()
                guard let pid = ProcessControl.spawn(spec, environment: env, cwd: directory, port: port) else {
                    return nil
                }
                let startedAt = ProcessInspector.snapshot(pid)?.startTime
                return (pid, startedAt)
            }.value

            guard let self else {
                if let spawned { Self.terminateLaunch(pid: spawned.pid, startedAt: spawned.startedAt, monitor: nil) }
                return
            }

            // Verify this exact start attempt wasn't cancelled or replaced while loginEnvironment ran.
            guard self.activeLaunches[id]?.token == token,
                  self.servers.contains(where: { $0.id == id }) else {
                if let spawned { Self.terminateLaunch(pid: spawned.pid, startedAt: spawned.startedAt, monitor: monitor) }
                return
            }

            guard let spawned else {
                self.activeLaunches.removeValue(forKey: id)
                self.runStates[id] = .failed(L10n.text("Could not start command"))
                return
            }

            let pid = spawned.pid
            let startedAt = spawned.startedAt
            self.activeLaunches[id] = ActiveLaunch(token: token, pid: pid, startedAt: startedAt)
            monitor.trackLaunchedRoot(pid: pid, startedAt: startedAt)

            // Poll up to 45s while the launcher or compiler is alive.
            for tick in 0..<90 {
                try? await Task.sleep(for: .milliseconds(500))
                guard self.activeLaunches[id]?.token == token else { return }

                if self.liveServer(for: saved, in: monitor) != nil {
                    self.activeLaunches.removeValue(forKey: id)
                    self.runStates.removeValue(forKey: id)
                    return
                }

                let portOpen = await Task.detached(priority: .utility) { !ProcessControl.isPortFree(port) }.value
                if portOpen {
                    monitor.requestScan()
                    // Wait briefly for ServerMonitor to publish the scanned Server so the UI
                    // transitions directly from Starting… to Running without flashing Stopped.
                    for _ in 0..<6 {
                        try? await Task.sleep(for: .milliseconds(250))
                        guard self.activeLaunches[id]?.token == token else { return }
                        if self.liveServer(for: saved, in: monitor) != nil { break }
                        monitor.requestScan()
                    }
                    if self.activeLaunches[id]?.token == token {
                        self.activeLaunches.removeValue(forKey: id)
                        self.runStates.removeValue(forKey: id)
                    }
                    return
                }

                let rootAlive = startedAt != nil ? ProcessControl.isSameProcess(pid, startedAt: startedAt) : (kill(pid, 0) == 0)
                let groupAlive = rootAlive || kill(-pid, 0) == 0
                if !groupAlive {
                    let detail = await Task.detached(priority: .utility) { Self.lastLogLine(at: logURL) }.value
                        ?? L10n.text("Command exited before listening")
                    guard self.activeLaunches[id]?.token == token else { return }
                    self.activeLaunches.removeValue(forKey: id)
                    self.runStates[id] = .failed(detail)
                    monitor.requestScan()
                    return
                }

                if tick % 3 == 2 {
                    monitor.requestScan()
                }
            }

            if self.activeLaunches[id]?.token == token {
                self.activeLaunches.removeValue(forKey: id)
                self.runStates.removeValue(forKey: id)
                monitor.requestScan()
            }
        }
    }

    func stopStarting(_ saved: SavedServer, monitor: ServerMonitor) {
        let launch = activeLaunches.removeValue(forKey: saved.id)
        runStates.removeValue(forKey: saved.id)
        if let pid = launch?.pid {
            Self.terminateLaunch(pid: pid, startedAt: launch?.startedAt, monitor: monitor)
        }
    }

    /// Terminates an in-flight spawned process tree safely, checking startTime on
    /// every PID before sending SIGTERM or SIGKILL, and signalling PGID `-pid` while
    /// XNU still holds that process group alive (reparented children after launcher exit).
    private static func terminateLaunch(pid: pid_t, startedAt: Date?, monitor: ServerMonitor?) {
        guard pid > 1 else { return }
        let all = ProcessInspector.allProcesses()
        var targets: [pid_t: Date] = [:]
        if let startedAt, ProcessControl.isSameProcess(pid, startedAt: startedAt) {
            targets[pid] = startedAt
            var childrenByParent: [pid_t: [ProcSnapshot]] = [:]
            for proc in all.values { childrenByParent[proc.ppid, default: []].append(proc) }
            var queue: [pid_t] = [pid]
            var seen: Set<pid_t> = [pid]
            while !queue.isEmpty {
                let current = queue.removeFirst()
                for child in childrenByParent[current] ?? [] where seen.insert(child.pid).inserted {
                    targets[child.pid] = child.startTime
                    queue.append(child.pid)
                }
            }
        }
        let hasLiveGroup = kill(-pid, 0) == 0
        guard !targets.isEmpty || hasLiveGroup else { return }

        if hasLiveGroup {
            _ = kill(-pid, SIGTERM)
            _ = kill(-pid, SIGCONT)
        }
        for (targetPid, start) in targets where ProcessControl.isSameProcess(targetPid, startedAt: start) {
            _ = kill(targetPid, SIGTERM)
            _ = kill(targetPid, SIGCONT)
        }

        let delay = ProcessControl.forceQuitDelay
        let deadline = Date().addingTimeInterval(delay)
        DispatchQueue.global(qos: .utility).async {
            while Date() < deadline {
                let anyTargetAlive = targets.contains { ProcessControl.isSameProcess($0.key, startedAt: $0.value) }
                let pgrpAlive = kill(-pid, 0) == 0
                if !anyTargetAlive && !pgrpAlive {
                    if let monitor { Task { @MainActor in monitor.requestScan() } }
                    return
                }
                usleep(50_000)
            }
            if kill(-pid, 0) == 0 {
                _ = kill(-pid, SIGKILL)
            }
            for (targetPid, start) in targets where ProcessControl.isSameProcess(targetPid, startedAt: start) {
                _ = kill(targetPid, SIGKILL)
            }
            if let monitor { Task { @MainActor in monitor.requestScan() } }
        }
    }

    private static func standardizePath(_ path: String) -> String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
    }

    nonisolated private static func lastLogLine(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data.suffix(4096), encoding: .utf8) else { return nil }
        let cleaned = Shell.sanitizeTerminalText(text)
        let line = cleaned
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty }
        guard let line, !line.isEmpty else { return nil }
        return line.count > 84 ? String(line.prefix(83)) + "…" : line
    }
}

/// Editable value for creating or updating a saved server.
struct SavedServerDraft: Equatable {
    var name = ""
    var directory = ""
    var port = ""
    var command = ""
    /// True when `command` came from a verified ProcArgs spec or manifest script rather than an unquoted process title.
    var hasVerifiedCommand = true
    private var lastAutoInferred: InferredProject?

    init(name: String = "", directory: String = "", port: String = "", command: String = "", hasVerifiedCommand: Bool = true) {
        self.name = name
        self.directory = directory
        self.port = port
        self.command = command
        self.hasVerifiedCommand = hasVerifiedCommand
    }

    init(from saved: SavedServer) {
        self.name = saved.name
        self.directory = saved.directory
        self.port = String(saved.port)
        self.command = saved.command
        self.hasVerifiedCommand = true
    }

    var normalizedDirectory: String {
        let trimmed = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let expanded = (trimmed as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return trimmed }
        return URL(fileURLWithPath: expanded)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
    }

    var directoryExists: Bool {
        let path = normalizedDirectory
        guard path.hasPrefix("/") else { return false }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    var parsedPort: Int? {
        guard let value = Int(port.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...65535).contains(value) else { return nil }
        return value
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && directoryExists
            && parsedPort != nil
            && !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func server(id: UUID = UUID()) -> SavedServer {
        SavedServer(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            directory: normalizedDirectory,
            port: parsedPort ?? 0,
            command: command.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    // MARK: - Project & running-server inference

    /// Runs as the user types a folder path: auto-fills only when the typed folder
    /// actually contains a recognized project manifest, so intermediate paths like
    /// `~`, `/`, or `~/Projects` never poison Name before typing finishes.
    mutating func applyTypedDirectory() {
        let path = normalizedDirectory
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL.path
        guard directoryExists, path != "/", path != home else { return }
        let inferred = Self.inferProject(at: path)
        guard inferred.command != nil || inferred.framework != nil else { return }
        applyInferred(inferred)
    }

    /// Explicit folder picker / drag-drop selection: updates fields that are still
    /// blank OR that still match the previous auto-inferred folder values.
    mutating func applyPickedDirectory(_ path: String) {
        directory = path
        guard directoryExists else { return }
        let inferred = Self.inferProject(at: normalizedDirectory)
        applyInferred(inferred)
    }

    private mutating func applyInferred(_ inferred: InferredProject) {
        let prev = lastAutoInferred
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty || (prev?.name != nil && trimmedName == prev?.name) {
            if let suggestedName = inferred.name { name = suggestedName }
        }
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedCommand.isEmpty || (prev?.command != nil && trimmedCommand == prev?.command) {
            if let suggestedCommand = inferred.command { command = suggestedCommand }
        }
        let trimmedPort = port.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedPort.isEmpty || (prev?.port != nil && trimmedPort == prev?.port.map(String.init)) {
            if let suggestedPort = inferred.port { port = String(suggestedPort) }
        }
        lastAutoInferred = inferred
    }

    /// Fills any still-blank Name, Command, or Port fields once typing finishes,
    /// skipping `/` and `~` so intermediate prefixes don't name the server after the user's home directory.
    mutating func fillInferredDefaults() {
        let path = normalizedDirectory
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL.path
        guard directoryExists, path != "/", path != home else { return }
        let inferred = Self.inferProject(at: path)
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let suggestedName = inferred.name {
            name = suggestedName
        }
        if command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let suggestedCommand = inferred.command {
            command = suggestedCommand
        }
        if port.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let suggestedPort = inferred.port {
            port = String(suggestedPort)
        }
        if lastAutoInferred == nil { lastAutoInferred = inferred }
    }

    var detectedFramework: String? {
        guard directoryExists else { return nil }
        return ProjectResolver().resolve(cwd: normalizedDirectory, command: command.isEmpty ? nil : command).framework
    }

    static func from(runningServer server: Server) -> SavedServerDraft {
        let folder = server.launchDirectory ?? server.project.root ?? server.cwd ?? ""
        let standardized = folder.isEmpty ? "" : URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
        let inferred = standardized.isEmpty ? InferredProject() : inferProject(at: standardized)
        let verifiedShell = server.launch.flatMap(ProcessControl.shellCommand(for:))

        let chosenCommand: String
        let verified: Bool
        if let verifiedShell, isRunnableCommand(verifiedShell) {
            chosenCommand = verifiedShell
            verified = true
        } else if let manifestCommand = inferred.command {
            chosenCommand = manifestCommand
            verified = true
        } else {
            // Fall back to raw display string ONLY for pre-filling the editor,
            // never for unattended 1-click saving.
            chosenCommand = verifiedShell ?? server.command ?? ""
            verified = false
        }

        return SavedServerDraft(
            name: server.project.name,
            directory: standardized,
            port: String(server.port),
            command: chosenCommand,
            hasVerifiedCommand: verified
        )
    }

    struct InferredProject: Equatable {
        var name: String?
        var command: String?
        var port: Int?
        var framework: String?
    }

    static func inferProject(at directory: String) -> InferredProject {
        let resolver = ProjectResolver()
        let info = resolver.resolve(cwd: directory, command: nil)
        let root = info.root ?? directory
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL.path
        let safeName = (directory == "/" || directory == home) ? nil : info.name
        var result = InferredProject(name: safeName, framework: info.framework)
        let fm = FileManager.default

        // 1. JavaScript / TypeScript (package.json)
        for folder in unique([directory, root]) {
            let pkgPath = folder + "/package.json"
            if let data = fm.contents(atPath: pkgPath),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let scripts = json["scripts"] as? [String: String] ?? [:]
                let manager = detectPackageManager(startingAt: folder, root: root)
                if let scriptName = ["dev", "start", "serve", "storybook", "preview"].first(where: { scripts[$0] != nil }),
                   let scriptBody = scripts[scriptName] {
                    result.command = formatPackageCommand(manager: manager, script: scriptName)
                    result.port = parsePort(in: scriptBody) ?? defaultPort(for: info.framework, scriptName: scriptName, scriptBody: scriptBody)
                } else {
                    result.port = defaultPort(for: info.framework, scriptName: nil, scriptBody: nil)
                }
                return result
            }
        }

        // 2. Python (manage.py / pyproject.toml)
        for folder in unique([directory, root]) {
            let hasUv = fm.fileExists(atPath: folder + "/uv.lock") || fm.fileExists(atPath: root + "/uv.lock")
            let prefix = hasUv ? "uv run " : ""
            if fm.fileExists(atPath: folder + "/manage.py") {
                result.command = "\(prefix)python3 manage.py runserver"
                result.port = 8000
                return result
            }
            if let toml = try? String(contentsOfFile: folder + "/pyproject.toml", encoding: .utf8) {
                let lower = toml.lowercased()
                if lower.contains("fastapi") {
                    result.command = "\(prefix)fastapi dev"
                    result.port = 8000
                } else if lower.contains("flask") {
                    result.command = "\(prefix)flask run"
                    result.port = 5000
                } else if lower.contains("uvicorn") {
                    result.command = "\(prefix)uvicorn main:app --reload"
                    result.port = 8000
                }
                return result
            }
        }

        // 3. Rust (Cargo.toml)
        if fm.fileExists(atPath: directory + "/Cargo.toml") || fm.fileExists(atPath: root + "/Cargo.toml") {
            result.command = "cargo run"
            result.port = 8080
            return result
        }

        // 4. Go (go.mod)
        if fm.fileExists(atPath: directory + "/go.mod") || fm.fileExists(atPath: root + "/go.mod") {
            result.command = "go run ."
            result.port = 8080
            return result
        }

        // 5. Ruby / Rails (Gemfile)
        if fm.fileExists(atPath: directory + "/Gemfile") || fm.fileExists(atPath: root + "/Gemfile") {
            if fm.fileExists(atPath: root + "/bin/dev") {
                result.command = "bin/dev"
            } else if fm.fileExists(atPath: root + "/config/application.rb") {
                result.command = "bin/rails server"
            }
            result.port = 3000
            return result
        }

        return result
    }

    private static func unique(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }

    private static func detectPackageManager(startingAt folder: String, root: String) -> String {
        let fm = FileManager.default
        var current = URL(fileURLWithPath: folder)
        let stop = URL(fileURLWithPath: root).deletingLastPathComponent().path
        while current.path != "/" && current.path != stop {
            let p = current.path
            if fm.fileExists(atPath: p + "/bun.lock") || fm.fileExists(atPath: p + "/bun.lockb") { return "bun" }
            if fm.fileExists(atPath: p + "/pnpm-lock.yaml") { return "pnpm" }
            if fm.fileExists(atPath: p + "/yarn.lock") { return "yarn" }
            if fm.fileExists(atPath: p + "/package-lock.json") { return "npm" }
            current.deleteLastPathComponent()
        }
        return "npm"
    }

    private static func formatPackageCommand(manager: String, script: String) -> String {
        switch manager {
        case "pnpm": return "pnpm run \(script)"
        case "yarn": return "yarn \(script)"
        case "bun": return "bun run \(script)"
        default: return script == "start" ? "npm start" : "npm run \(script)"
        }
    }

    private static func parsePort(in script: String) -> Int? {
        let patterns = [
            #"(?:--port|-p|PORT)(?:\s+|=)(\d{2,5})\b"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: script, range: NSRange(script.startIndex..., in: script)),
                  let range = Range(match.range(at: 1), in: script),
                  let port = Int(script[range]),
                  (1...65535).contains(port) else { continue }
            return port
        }
        return nil
    }

    private static func defaultPort(for framework: String?, scriptName: String?, scriptBody: String?) -> Int {
        if scriptName == "storybook" || (scriptBody?.contains("storybook") == true) { return 6006 }
        let fw = (framework ?? "").lowercased()
        if fw.hasPrefix("storybook") { return 6006 }
        if fw.hasPrefix("astro") { return 4321 }
        if fw.hasPrefix("angular") { return 4200 }
        if fw.hasPrefix("vite") || fw.hasPrefix("sveltekit") { return 5173 }
        if fw.hasPrefix("expo") { return 8081 }
        if fw.hasPrefix("django") || fw.hasPrefix("fastapi") || fw.hasPrefix("uvicorn") { return 8000 }
        if fw.hasPrefix("flask") { return 5000 }
        if fw.hasPrefix("rust") || fw.hasPrefix("go") { return 8080 }
        return 3000
    }

    /// Rewritten process titles like `next-server` are not real executables and
    /// must fall back to the project's package.json / manifest launch script.
    private static func isRunnableCommand(_ command: String) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let rawFirst = trimmed.split(whereSeparator: \.isWhitespace).first else { return false }
        let first = String(rawFirst).trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
        if first.hasPrefix("next-server") || first.hasPrefix("next-router") { return false }
        if first.hasPrefix("/") || first.hasPrefix("./") || first.hasPrefix("bin/") {
            return !first.contains("next-server")
        }
        let knownRunners: Set<String> = [
            "npm", "npx", "pnpm", "yarn", "bun", "bunx", "node", "deno",
            "python", "python3", "uv", "poetry", "pipenv", "uvicorn", "gunicorn", "flask", "fastapi",
            "ruby", "rails", "bundle", "puma", "unicorn",
            "cargo", "go", "air", "php", "java", "gradle", "mvn", "dotnet", "mix", "elixir",
        ]
        return knownRunners.contains(first)
    }

    static func looksSensitive(_ command: String) -> Bool {
        let upper = command.uppercased()
        let markers = [
            "API_KEY=", "_KEY=", "SECRET=", "_SECRET", "TOKEN=", "_TOKEN",
            "PASSWORD=", "_PASSWORD", "--TOKEN", "--API-KEY", "--PASSWORD", "--SECRET", "BEARER ",
        ]
        if markers.contains(where: { upper.contains($0) }) { return true }
        // Credentialed URLs such as https://user:token@host
        if let scheme = command.range(of: "://") {
            let after = command[scheme.upperBound...]
            let authority = after.prefix { !$0.isWhitespace && $0 != "/" }
            if authority.contains("@") { return true }
        }
        return false
    }
}
