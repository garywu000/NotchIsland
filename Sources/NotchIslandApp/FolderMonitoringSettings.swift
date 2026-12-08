import AppKit
import IslandCore
import IslandPlatform
import SwiftUI

struct FolderMonitoringSettings: View {
    @Bindable var store: SettingsStore
    let downloads: DownloadsController

    private var actions: [DropAction] {
        [DropAction(.shelf)] + store.value.dropActions.filter { $0.enabled && $0.kind != .shelf && $0.folderWatchIssue == nil }
    }

    var body: some View {
        Section("Downloads") {
            if let folder = store.value.downloadsFolder {
                LabeledContent("Watching") {
                    Text(URL(fileURLWithPath: folder).lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(folder)
                }
                HStack {
                    Button("Change Folder…") { selectDownloadsFolder(startingAt: folder) }
                    Button("Turn Off") { store.value.downloadsFolder = nil }
                }
                if downloads.status == .unavailable {
                    Text("This folder is unavailable. Choose it again to resume watching.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Button("Choose Downloads Folder…") {
                    selectDownloadsFolder(startingAt: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path)
                }
            }
            Text("Show recognized downloads in the island and add new, finished files from this folder to the Shelf.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Section("Folder Monitoring") {
            ForEach($store.value.folderWatches) { $watch in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Toggle(isOn: $watch.enabled) {
                            Label(URL(fileURLWithPath: watch.folder).lastPathComponent, systemImage: "folder")
                                .lineLimit(1)
                                .help(watch.folder)
                        }
                        Spacer()
                        Button("Change…") {
                            if let folder = chooseFolder(startingAt: watch.folder) { watch.folder = folder }
                        }
                        Button {
                            let id = watch.id
                            store.value.folderWatches.removeAll { $0.id == id }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove folder watch")
                    }
                    Picker("Action", selection: $watch.actionID) {
                        ForEach(actions) { action in
                            Text(actionLabel(action)).tag(action.id)
                        }
                        if !actions.contains(where: { $0.id == watch.actionID }) {
                            Text("Unavailable action").tag(watch.actionID)
                        }
                    }
                    if let issue = store.value.dropActions.first(where: { $0.id == watch.actionID })?.folderWatchIssue {
                        Text(issue).foregroundStyle(.secondary)
                    }
                    Toggle("Include subfolders", isOn: $watch.includeSubfolders)
                }
                .controlSize(.small)
            }
            Button("Watch Folder…") {
                if let folder = chooseFolder() {
                    store.value.folderWatches.append(.init(folder: folder, actionID: "shelf"))
                }
            }
        }
    }

    private func selectDownloadsFolder(startingAt path: String?) {
        guard let folder = chooseFolder(startingAt: path) else { return }
        if store.value.downloadsFolder == folder {
            if downloads.status == .unavailable { downloads.configure(folder: folder) }
        } else {
            store.value.downloadsFolder = folder
        }
    }

    private func actionLabel(_ action: DropAction) -> String {
        if case let .rename(pattern, _) = action.kind, !pattern.isEmpty { return "\(action.title) · \(pattern)" }
        return action.title
    }

    private func chooseFolder(startingAt path: String? = nil) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        if let path { panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true) }
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
