import Foundation

/// A saved server recipe. Never copy ProcArgs environment wholesale: only the
/// explicit working directory, port, and command are persisted.
struct SavedServer: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var directory: String
    var port: Int
    var executable: String
    var arguments: [String]

    init(id: UUID = UUID(), name: String, directory: String, port: Int,
         executable: String, arguments: [String]) {
        self.id = id
        self.name = name
        self.directory = directory
        self.port = port
        self.executable = executable
        self.arguments = arguments
    }

    init(id: UUID = UUID(), name: String, directory: String, port: Int, command: String) {
        self.init(id: id, name: name, directory: directory, port: port,
                  executable: "/bin/zsh", arguments: ["-c", command])
    }

    /// Human-readable shell command for editing and display.
    var command: String {
        if arguments.count >= 2, arguments[0] == "-c" || arguments[0] == "-lc" {
            return arguments[1]
        }
        return ([executable] + arguments).map(Shell.quote).joined(separator: " ")
    }

    var standardizedDirectory: String {
        URL(fileURLWithPath: (directory as NSString).expandingTildeInPath)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
    }

    var directoryExists: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: standardizedDirectory, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/WhatThePort/port-\(port).log")
    }
}
