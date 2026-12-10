import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SavedServersSection: View {
    let model: SavedServersModel
    @ObservedObject var monitor: ServerMonitor
    let add: () -> Void
    let edit: (SavedServer) -> Void
    let openLive: (Server) -> Void

    private var inactiveServers: [SavedServer] {
        model.servers.filter { model.liveServer(for: $0, in: monitor) == nil }
    }

    var body: some View {
        let inactive = inactiveServers
        let runningCount = model.servers.count - inactive.count
        VStack(alignment: .leading, spacing: 0) {
            if !model.isLoaded {
                HStack(spacing: 10) {
                    Text(L10n.text("Saved servers could not be read. Existing data has been preserved."))
                        .font(Theme.caption)
                        .foregroundStyle(Theme.amber)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(L10n.text("Retry")) { model.reload() }
                        .buttonStyle(PillButtonStyle())
                }
                .padding(.horizontal, Theme.inset)
                .padding(.vertical, 10)
            } else if inactive.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: runningCount > 0 ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.text3)
                    Text(L10n.text("Saved servers"))
                        .font(Theme.captionMedium)
                        .foregroundStyle(Theme.text2)
                    if runningCount > 0 {
                        Text("· \(L10n.format("%d running", runningCount))")
                            .font(Theme.caption)
                            .foregroundStyle(Theme.text3)
                    }
                    Spacer()
                    IconButton(systemName: "plus", tint: Theme.text2, background: Theme.fill, size: 22, help: L10n.text("Add saved server"), action: add)
                        .accessibilityLabel(L10n.text("Add saved server"))
                }
                .padding(.horizontal, Theme.inset)
                .frame(height: 38)
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 5) {
                        Text(L10n.text("Saved servers"))
                            .font(Theme.captionMedium)
                            .foregroundStyle(Theme.text1)
                            .lineLimit(1)
                        Text(String(inactive.count))
                            .font(Theme.monoCaption)
                            .foregroundStyle(Theme.text3)
                        if runningCount > 0 {
                            Text("· \(L10n.format("%d running", runningCount))")
                                .font(Theme.caption)
                                .foregroundStyle(Theme.text3)
                        }
                        Spacer(minLength: 6)
                        IconButton(systemName: "plus", tint: Theme.text2, background: Theme.fill, size: 20, help: L10n.text("Add saved server"), action: add)
                            .accessibilityLabel(L10n.text("Add saved server"))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 28)

                    if inactive.count > 3 {
                        ScrollView { rows(inactive) }.frame(height: 156)
                    } else {
                        rows(inactive)
                    }
                }
                .padding(6)
            }
        }
        .foregroundStyle(Theme.text1)
    }

    private func rows(_ items: [SavedServer]) -> some View {
        VStack(spacing: 0) {
            ForEach(items) { server in
                SavedServerRow(
                    server: server,
                    model: model,
                    monitor: monitor,
                    edit: { edit(server) },
                    openLive: openLive
                )
            }
        }
    }
}

private struct SavedServerRow: View {
    let server: SavedServer
    let model: SavedServersModel
    @ObservedObject var monitor: ServerMonitor
    let edit: () -> Void
    let openLive: (Server) -> Void
    @State private var isHovered = false

    var body: some View {
        let live = model.liveServer(for: server, in: monitor)
        let starting = model.isStarting(server.id)
        let failure = live == nil ? model.failureMessage(for: server.id) : nil
        let missingFolder = live == nil && !server.directoryExists

        HStack(spacing: 0) {
            portColumn(live: live, starting: starting, warning: failure != nil || missingFolder)
                .frame(width: 58, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(server.name)
                    .font(Theme.bodyMedium)
                    .foregroundStyle(Theme.text1)
                    .lineLimit(1)
                    .help(server.name)
                subtitle(live: live, starting: starting, failure: failure, missingFolder: missingFolder)
            }
            .padding(.trailing, 10)

            Spacer(minLength: 0)

            trailingControls(live: live, starting: starting, failure: failure, missingFolder: missingFolder)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .opacity(live == nil && !starting && !isHovered && failure == nil ? 0.85 : 1)
        .hoverHighlight(isHovered)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onChange(of: live != nil) { _, isLive in
            if isLive { model.clearFailure(for: server.id) }
        }
        .onTapGesture {
            if let live {
                openLive(live)
            } else {
                edit()
            }
        }
        .contextMenu {
            if let live {
                Button(L10n.text("Open in browser")) {
                    Usage.record(.openBrowser)
                    NSWorkspace.shared.open(live.url)
                }
                Button(L10n.text("Stop")) {
                    Usage.record(.stop)
                    monitor.stop(live)
                }
            } else if starting {
                Button(L10n.text("Stop")) {
                    model.stopStarting(server, monitor: monitor)
                }
            } else {
                Button(L10n.text("Start")) {
                    model.start(server, monitor: monitor)
                }
                .disabled(missingFolder)
            }

            if !missingFolder {
                Divider()
                Button(L10n.text("Open in editor")) {
                    Usage.record(.openEditor)
                    EditorLauncher.open(server.standardizedDirectory)
                }
                Button(L10n.text("Reveal in Finder")) {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: server.standardizedDirectory)
                }
            }

            if FileManager.default.fileExists(atPath: server.logURL.path) {
                Button(L10n.text("View log")) {
                    NSWorkspace.shared.open(server.logURL)
                }
            }

            Divider()
            Button(L10n.text("Edit…"), action: edit)
            Button(L10n.text("Remove"), role: .destructive) {
                _ = model.remove(id: server.id)
            }
        }
    }

    @ViewBuilder
    private func portColumn(live: Server?, starting: Bool, warning: Bool) -> some View {
        if let live {
            PortLabel(
                port: live.port,
                status: monitor.status(of: live),
                color: Theme.portColor(at: monitor.colorIndex(for: live.port)),
                shimmering: live.agent?.isWorking == true
            )
        } else if starting {
            HStack(spacing: 5) {
                DotSpinner(size: 10, color: Theme.text2)
                Text(String(server.port))
                    .font(Theme.monoMedium)
                    .foregroundStyle(Theme.text2)
            }
            .environment(\.layoutDirection, .leftToRight)
        } else if warning {
            PortLabel(port: server.port, status: .attention, color: Theme.amber)
        } else {
            PortLabel(port: server.port, status: .idle, color: Theme.text3)
        }
    }

    @ViewBuilder
    private func subtitle(live: Server?, starting: Bool, failure: String?, missingFolder: Bool) -> some View {
        if let live {
            HStack(spacing: 4) {
                Text(server.command)
                    .font(Theme.monoCaption)
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
                Text("· " + Format.bytesString(live.memory))
                    .font(Theme.monoCaption)
                    .foregroundStyle(Theme.text3)
                    .fixedSize()
            }
            .environment(\.layoutDirection, .leftToRight)
            .help("\(server.command)\n\(server.directory)")
        } else if starting {
            Text(L10n.text("Starting…"))
                .font(Theme.caption)
                .foregroundStyle(Theme.text2)
                .lineLimit(1)
        } else if let failure {
            Text(failure)
                .font(Theme.caption)
                .foregroundStyle(Theme.amber)
                .lineLimit(1)
                .help(failure)
        } else if missingFolder {
            Text(L10n.text("Folder not found"))
                .font(Theme.caption)
                .foregroundStyle(Theme.amber)
                .lineLimit(1)
        } else {
            HStack(spacing: 4) {
                Text(server.command)
                    .font(Theme.monoCaption)
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
                Text("· " + Self.shortFolder(server.directory))
                    .font(Theme.caption)
                    .foregroundStyle(Theme.text3)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .environment(\.layoutDirection, .leftToRight)
            .help("\(server.command)\n\(server.directory)")
        }
    }

    @ViewBuilder
    private func trailingControls(live: Server?, starting: Bool, failure: String?, missingFolder: Bool) -> some View {
        if let live {
            if isHovered {
                HStack(spacing: 2) {
                    IconButton(systemName: "pencil", tint: Theme.text1.opacity(0.8), background: .clear, size: 22, help: L10n.text("Edit"), action: edit)
                        .accessibilityLabel(L10n.format("Edit %@", server.name))
                    IconButton(systemName: "stop.fill", tint: Theme.text1.opacity(0.8), background: .clear, size: 22, help: L10n.text("Stop")) {
                        Usage.record(.stop)
                        monitor.stop(live)
                    }
                    IconButton(systemName: "arrow.up.right", size: 22, help: L10n.text("Open in browser")) {
                        Usage.record(.openBrowser)
                        NSWorkspace.shared.open(live.url)
                    }
                }
            } else {
                Text(L10n.text("Running"))
                    .font(Theme.caption)
                    .foregroundStyle(Theme.text3)
            }
        } else if starting {
            if isHovered {
                IconButton(systemName: "stop.fill", tint: Theme.text1.opacity(0.8), background: .clear, size: 22, help: L10n.text("Stop")) {
                    model.stopStarting(server, monitor: monitor)
                }
            }
        } else {
            // Keep Start pinned at the rightmost edge both idle and hovered so
            // moving the pointer onto Start never shifts another action under it.
            HStack(spacing: 2) {
                if isHovered {
                    if failure != nil, FileManager.default.fileExists(atPath: server.logURL.path) {
                        IconButton(systemName: "doc.text", tint: Theme.text1.opacity(0.8), background: .clear, size: 22, help: L10n.text("View log")) {
                            NSWorkspace.shared.open(server.logURL)
                        }
                    }
                    IconButton(systemName: "pencil", tint: Theme.text1.opacity(0.8), background: .clear, size: 22, help: L10n.text("Edit"), action: edit)
                        .accessibilityLabel(L10n.format("Edit %@", server.name))
                }
                IconButton(
                    systemName: "play.fill",
                    tint: isHovered ? Theme.text1 : Theme.text2,
                    background: Theme.fill,
                    size: 22,
                    help: L10n.text("Start")
                ) {
                    model.start(server, monitor: monitor)
                }
                .disabled(missingFolder)
                .opacity(missingFolder ? 0.4 : 1)
                .accessibilityLabel(L10n.format("Start %@", server.name))
            }
        }
    }

    private static func shortFolder(_ path: String) -> String {
        let abbreviated = (path as NSString).abbreviatingWithTildeInPath
        let parts = abbreviated.split(separator: "/")
        guard parts.count > 3 else { return abbreviated }
        return "\(parts.first!)/…/" + parts.suffix(2).joined(separator: "/")
    }
}

struct SavedServerEditor: View {
    @Bindable var model: SavedServersModel
    @ObservedObject var monitor: ServerMonitor
    let back: () -> Void
    @State private var isDropTargeted = false
    private static weak var activeOpenPanel: NSOpenPanel?

    private var existing: SavedServer? { model.editingServer }

    private var unsavedRunningServers: [Server] {
        monitor.servers.filter { $0.container == nil && model.matching($0) == nil }
    }

    private var canSave: Bool {
        model.isLoaded && model.draft.isValid
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                PageHeader(title: L10n.text(existing == nil ? "New saved server" : "Edit saved server"), back: back)
            }
            .padding(EdgeInsets(top: 12, leading: Theme.inset, bottom: 12, trailing: Theme.inset))

            SectionDivider()

            VStack(alignment: .leading, spacing: 11) {
                if existing == nil, !unsavedRunningServers.isEmpty {
                    Menu {
                        ForEach(unsavedRunningServers) { running in
                            Button(":\(String(running.port))  \(running.project.name)") {
                                model.draft = SavedServerDraft.from(runningServer: running)
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.text2)
                            Text(L10n.text("Fill from running server"))
                                .font(Theme.captionMedium)
                                .foregroundStyle(Theme.text1)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Theme.text3)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(Theme.fill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                }

                PopoverField(title: L10n.text("Name"), text: $model.draft.name, prompt: "Portfolio", mono: false)

                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.text("Folder"))
                        .font(Theme.captionMedium)
                        .foregroundStyle(Theme.text2)
                    HStack(spacing: 6) {
                        PopoverTextInput(
                            label: L10n.text("Folder"),
                            text: $model.draft.directory,
                            prompt: "~/Projects/portfolio",
                            mono: true,
                            highlighted: isDropTargeted,
                            onFocusLost: {
                                if model.draft.directoryExists {
                                    model.draft.fillInferredDefaults()
                                }
                            }
                        )
                        .environment(\.layoutDirection, .leftToRight)
                        .onChange(of: model.draft.directory) { _, _ in
                            model.draft.applyTypedDirectory()
                        }
                        .onSubmit {
                            if model.draft.directoryExists {
                                model.draft.fillInferredDefaults()
                            }
                        }

                        Button(action: chooseFolder) {
                            HStack(spacing: 5) {
                                Image(systemName: "folder")
                                    .font(.system(size: 11, weight: .medium))
                                Text(L10n.text("Choose Folder") + "…")
                            }
                        }
                        .buttonStyle(PillButtonStyle())
                    }
                    .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                        handleDroppedFolder(providers)
                    }

                    folderCaption
                }

                HStack(alignment: .top, spacing: 8) {
                    PopoverField(title: L10n.text("Command"), text: $model.draft.command, prompt: "npm run dev", mono: true, ltr: true)
                    PopoverField(title: L10n.text("Port"), text: $model.draft.port, prompt: "3000", mono: true, ltr: true)
                        .frame(width: 84)
                }

                Text(L10n.text("Runs in your login shell. Keep tokens and secrets out of the command."))
                    .font(Theme.caption)
                    .foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)

                if let failure = model.error {
                    Text(L10n.text(failure == .load
                        ? "Saved servers could not be read. Existing data has been preserved."
                        : "Could not save. Your changes are still here. Try again."))
                        .font(Theme.caption)
                        .foregroundStyle(Theme.softRed)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Theme.inset)

            SectionDivider()

            HStack(spacing: 8) {
                if let existing {
                    IconButton(
                        systemName: "trash",
                        tint: Theme.softRed,
                        background: Theme.red.opacity(0.14),
                        size: 30,
                        help: L10n.text("Remove")
                    ) {
                        if model.remove(id: existing.id) { back() }
                    }
                    .accessibilityLabel(L10n.format("Remove %@", existing.name))
                }

                Button(L10n.text("Cancel"), action: back)
                    .buttonStyle(PillButtonStyle())

                Button {
                    if model.saveDraft() { back() }
                } label: {
                    Text(L10n.text("Save")).frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
                .opacity(canSave ? 1 : 0.5)
            }
            .padding(12)
        }
    }

    @ViewBuilder
    private var folderCaption: some View {
        let trimmed = model.draft.directory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && !model.draft.directoryExists {
            Text(L10n.text("Folder not found"))
                .font(Theme.caption)
                .foregroundStyle(Theme.amber)
        } else if let framework = model.draft.detectedFramework {
            Text(L10n.format("Detected %@", framework))
                .font(Theme.caption)
                .foregroundStyle(Theme.text3)
        }
    }

    /// Presents NSOpenPanel reliably from an LSUIElement MenuBarExtra(.window).
    /// Attaching a sheet to MenuBarExtra's borderless panel fails or dismisses the
    /// panel; instead we open a top-level modal-level panel and reopen the popover
    /// onto the model's preserved draft as soon as the user finishes choosing.
    private func chooseFolder() {
        if let existingPanel = Self.activeOpenPanel, existingPanel.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            existingPanel.makeKeyAndOrderFront(nil)
            return
        }

        let popoverWindow = NSApp.keyWindow ?? NSApp.windows.first {
            $0.isVisible && abs($0.frame.width - Theme.popoverWidth) < 8
        }

        let panel = NSOpenPanel()
        Self.activeOpenPanel = panel
        panel.title = L10n.text("Choose Folder")
        panel.prompt = L10n.text("Choose Folder")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        panel.level = .modalPanel

        let candidate = model.draft.normalizedDirectory
        var isDir: ObjCBool = false
        if candidate.hasPrefix("/"),
           FileManager.default.fileExists(atPath: candidate, isDirectory: &isDir),
           isDir.boolValue {
            panel.directoryURL = URL(fileURLWithPath: candidate, isDirectory: true)
        } else if candidate.hasPrefix("/") {
            let parent = (candidate as NSString).deletingLastPathComponent
            if FileManager.default.fileExists(atPath: parent, isDirectory: &isDir), isDir.boolValue {
                panel.directoryURL = URL(fileURLWithPath: parent, isDirectory: true)
            } else {
                panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            }
        } else {
            panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        }

        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak popoverWindow] response in
            Task { @MainActor in
                if response == .OK, let url = panel.url {
                    model.applyPickedFolder(url.path(percentEncoded: false))
                }
                DispatchQueue.main.async {
                    if let popoverWindow, popoverWindow.isVisible {
                        NSApp.activate(ignoringOtherApps: true)
                        popoverWindow.makeKeyAndOrderFront(nil)
                    } else {
                        StatusItemOpener.open()
                    }
                }
            }
        }
    }

    private func handleDroppedFolder(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let direct = item as? URL {
                url = direct
            } else {
                url = nil
            }
            guard let url else { return }
            let path = url.path(percentEncoded: false)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return }
            let directory = isDir.boolValue ? path : (path as NSString).deletingLastPathComponent
            Task { @MainActor in
                model.applyPickedFolder(directory)
            }
        }
        return true
    }
}

private struct PopoverField: View {
    let title: String
    @Binding var text: String
    let prompt: String
    var mono = false
    var ltr = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(Theme.captionMedium)
                .foregroundStyle(Theme.text2)
            if ltr {
                PopoverTextInput(label: title, text: $text, prompt: prompt, mono: mono)
                    .environment(\.layoutDirection, .leftToRight)
            } else {
                PopoverTextInput(label: title, text: $text, prompt: prompt, mono: mono)
            }
        }
    }
}

private struct PopoverTextInput: View {
    let label: String
    @Binding var text: String
    let prompt: String
    var mono = false
    var highlighted = false
    var onFocusLost: (() -> Void)? = nil
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(label, text: $text, prompt: Text(verbatim: prompt).foregroundStyle(Theme.text3))
            .labelsHidden()
            .textFieldStyle(.plain)
            .font(mono ? Theme.mono : Theme.body)
            .foregroundStyle(Theme.text1)
            .focused($isFocused)
            .onChange(of: isFocused) { _, focused in
                if !focused { onFocusLost?() }
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(highlighted || isFocused ? Theme.text2 : Theme.separator, lineWidth: highlighted || isFocused ? 1 : 0.5)
            }
            .accessibilityLabel(label)
    }
}
