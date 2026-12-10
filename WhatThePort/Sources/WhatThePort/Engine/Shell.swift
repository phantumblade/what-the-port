import Darwin
import Foundation

/// Shared shell-quoting, identifier validation, terminal sanitization, and
/// bounded subprocess helpers used across Engine, Cloud, and Terminal.
enum Shell {
    /// Quotes a single shell word for POSIX `/bin/sh` / `/bin/zsh` / `/bin/bash`.
    /// Empty strings are always quoted as `''`.
    static func quote(_ value: String) -> String {
        guard !value.isEmpty else { return "''" }
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./:=@%+,"))
        if value.unicodeScalars.allSatisfy(safe.contains) { return value }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Strict allowlist for agent session IDs (UUIDs and safe slug IDs).
    /// Rejects leading `-` (CLI flag injection), path separators, `..`,
    /// whitespace, and shell metacharacters.
    static func isSafeSessionID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 128, !id.contains("..") else { return false }
        guard let first = id.unicodeScalars.first, CharacterSet.alphanumerics.contains(first) else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return id.unicodeScalars.allSatisfy(allowed.contains)
    }

    /// Strict allowlist for Docker/container IDs interpolated into Unix-socket HTTP paths.
    static func isSafeContainerID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 128, !id.contains("..") else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return id.unicodeScalars.allSatisfy(allowed.contains)
    }

    /// Strict allowlist for Colima profile names interpolated into `~/.colima/<profile>/docker.sock`.
    static func isSafeProfileName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 64, name != ".", name != "..", !name.contains("..") else { return false }
        guard let first = name.unicodeScalars.first, CharacterSet.alphanumerics.contains(first) else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return name.unicodeScalars.allSatisfy(allowed.contains)
    }

    /// Strips ANSI CSI/OSC escape sequences and C0/C1 control characters from
    /// untrusted text (repo names, branches, PR titles, commands) before writing
    /// to a terminal.
    static func sanitizeTerminalText(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        let scalars = Array(text.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let s = scalars[i]
            if s.value == 0x1B {
                i += 1
                guard i < scalars.count else { break }
                let next = scalars[i].value
                if next == 0x5B { // CSI: ESC [ ... final byte 0x40..0x7E
                    i += 1
                    while i < scalars.count, !(0x40...0x7E).contains(scalars[i].value) { i += 1 }
                    if i < scalars.count { i += 1 }
                } else if next == 0x5D { // OSC: ESC ] ... BEL or ST (ESC \)
                    i += 1
                    while i < scalars.count {
                        if scalars[i].value == 0x07 { i += 1; break }
                        if scalars[i].value == 0x1B, i + 1 < scalars.count, scalars[i + 1].value == 0x5C { i += 2; break }
                        i += 1
                    }
                } else {
                    i += 1
                }
                continue
            }
            if s.value == 0x09 { // Tab -> single space
                result.append(" ")
            } else if s.value >= 0x20, s.value != 0x7F, !(0x80...0x9F).contains(s.value) {
                result.unicodeScalars.append(s)
            }
            i += 1
        }
        return result
    }

    /// Marks a file descriptor close-on-exec so spawned children never inherit it.
    static func setCloseOnExec(_ fd: Int32) {
        let flags = fcntl(fd, F_GETFD)
        if flags >= 0 { _ = fcntl(fd, F_SETFD, flags | FD_CLOEXEC) }
    }

    private static let envLock = NSLock()
    nonisolated(unsafe) private static var cachedLoginEnv: (env: [String: String], checkedAt: Date)?

    /// Environment for launching user commands from the menu bar app. Apps opened
    /// from Finder or Login Items inherit only `/usr/bin:/bin:/usr/sbin:/sbin`, so
    /// resolve PATH from the user's shell (cached for 60s) with standard fallbacks.
    static func loginEnvironment(fresh: Bool = false) -> [String: String] {
        if !fresh {
            let hit: [String: String]? = envLock.withLock {
                if let cached = cachedLoginEnv, Date().timeIntervalSince(cached.checkedAt) < 60 { return cached.env }
                return nil
            }
            if let hit { return hit }
        }
        let resolved = resolveLoginEnvironment()
        envLock.withLock { cachedLoginEnv = (resolved, Date()) }
        return resolved
    }

    private static func resolveLoginEnvironment() -> [String: String] {
        let current = ProcessInfo.processInfo.environment
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let posixShells: Set<String> = ["zsh", "bash", "sh", "dash"]

        let validUserShell: String? = current["SHELL"].flatMap { candidate in
            guard candidate.hasPrefix("/"), fm.isExecutableFile(atPath: candidate) else { return nil }
            return candidate
        }
        let userShellName = validUserShell.map { ($0 as NSString).lastPathComponent }
        let posixShell: String = {
            if let validUserShell, let userShellName, posixShells.contains(userShellName) {
                return validUserShell
            }
            return "/bin/zsh"
        }()

        // Discover latest nvm Node bin if installed, plus common version-manager shims.
        var nvmBins: [String] = []
        let nvmVersions = home + "/.nvm/versions/node"
        if let entries = try? fm.contentsOfDirectory(atPath: nvmVersions) {
            for version in entries.sorted(by: { $0.localizedStandardCompare($1) == .orderedDescending }).prefix(2) {
                let bin = "\(nvmVersions)/\(version)/bin"
                if fm.fileExists(atPath: bin) { nvmBins.append(bin) }
            }
        }

        let fallbackFolders = nvmBins + [
            home + "/.local/share/mise/shims",
            home + "/.asdf/shims",
            home + "/.pyenv/shims",
            home + "/.rbenv/shims",
            home + "/.local/bin",
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            home + "/homebrew/bin",
            home + "/.bun/bin",
            home + "/Library/pnpm",
            home + "/.volta/bin",
            home + "/.npm-global/bin",
            home + "/.yarn/bin",
            home + "/.cargo/bin",
            home + "/go/bin",
            "/usr/bin", "/bin", "/usr/sbin", "/sbin",
        ]

        let allowedImportedKeys: Set<String> = [
            "PATH", "LANG", "LC_ALL",
            "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY", "https_proxy", "http_proxy", "no_proxy",
            "NODE_EXTRA_CA_CERTS", "SSL_CERT_FILE", "XDG_CONFIG_HOME", "XDG_DATA_HOME",
            "JAVA_HOME", "NVM_DIR", "FNM_DIR", "VOLTA_HOME", "PNPM_HOME", "BUN_INSTALL",
            "GOPATH", "GOROOT", "CARGO_HOME", "RUSTUP_HOME", "PYENV_ROOT", "RBENV_ROOT",
            "ASDF_DIR", "MISE_DATA_DIR", "DOCKER_HOST",
        ]

        var imported: [String: String] = [:]
        // Use non-interactive login shell (-lc / fish -l -c) so background job control
        // never stalls on /dev/tty SIGTTIN/SIGTTOU when launched from a terminal.
        let probes: [(exe: String, args: [String])] = {
            if let validUserShell, userShellName == "fish" {
                return [(validUserShell, ["-l", "-c", "/usr/bin/env -0"]), (posixShell, ["-lc", "/usr/bin/env -0"])]
            }
            return [(posixShell, ["-lc", "/usr/bin/env -0"])]
        }()

        for probe in probes {
            if let res = run(probe.exe, arguments: probe.args, timeout: 4), res.status == 0, !res.output.isEmpty {
                for entry in res.output.split(separator: 0) {
                    guard let pair = String(bytes: entry, encoding: .utf8),
                          let eq = pair.firstIndex(of: "=") else { continue }
                    let key = String(pair[..<eq])
                    let value = String(pair[pair.index(after: eq)...])
                    if allowedImportedKeys.contains(key), !value.isEmpty {
                        imported[key] = value
                    }
                }
                if imported["PATH"] != nil { break }
            }
        }

        var pathEntries: [String] = []
        var seen = Set<String>()
        let discoveredPath = imported["PATH"]?.split(separator: ":").map(String.init) ?? []
        for entry in discoveredPath + fallbackFolders where !entry.isEmpty {
            if seen.insert(entry).inserted { pathEntries.append(entry) }
        }

        var env: [String: String] = [
            "PATH": pathEntries.joined(separator: ":"),
            "HOME": home,
            "USER": NSUserName(),
            "SHELL": validUserShell ?? posixShell,
            "LANG": imported["LANG"] ?? current["LANG"] ?? "en_US.UTF-8",
        ]
        for key in allowedImportedKeys where key != "PATH" && key != "LANG" {
            if let value = imported[key] ?? current[key], !value.isEmpty {
                env[key] = value
            }
        }
        for key in ["TMPDIR", "SSH_AUTH_SOCK"] {
            if let value = current[key], !value.isEmpty { env[key] = value }
        }
        return env
    }

    /// Runs a subprocess with a wall-clock timeout and `stdin = /dev/null`,
    /// draining stdout concurrently so pipe buffers never deadlock.
    static func run(_ executable: String, arguments: [String], directory: String? = nil,
                    timeout: TimeInterval = 10) -> (status: Int32, output: Data)? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = URL(fileURLWithPath: directory) }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var data = Data()
            var timedOut = false
        }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }

        do {
            try process.run()
        } catch {
            try? pipe.fileHandleForReading.close()
            try? pipe.fileHandleForWriting.close()
            return nil
        }
        try? pipe.fileHandleForWriting.close()

        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
            try? pipe.fileHandleForReading.close()
            box.lock.withLock { box.data = data }
            readGroup.leave()
        }

        if done.wait(timeout: .now() + timeout) == .timedOut {
            box.lock.withLock { box.timedOut = true }
            let pid = process.processIdentifier
            if pid > 0 { kill(pid, SIGTERM) }
            if done.wait(timeout: .now() + 1) == .timedOut, pid > 0 {
                kill(pid, SIGKILL)
                _ = done.wait(timeout: .now() + 1)
            }
            _ = readGroup.wait(timeout: .now() + 1)
            return nil
        }
        _ = readGroup.wait(timeout: .now() + 2)
        let timedOut = box.lock.withLock { box.timedOut }
        guard !timedOut else { return nil }
        return (process.terminationStatus, box.lock.withLock { box.data })
    }
}
