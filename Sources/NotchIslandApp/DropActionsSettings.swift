import AppKit
import IslandCore
import IslandPlatform
import SwiftUI
import UniformTypeIdentifiers

struct DropActionsSettings: View {
    @Bindable var store: SettingsStore
    let shortcuts: QuickControlsService

    @State private var showShortcuts = false
    @State private var presetID = ImagePreset.web1600.id
    private static let presets: [ImagePreset] = [.web1600, .half, .png, .jpeg, .compressed]

    var body: some View {
        Section("Drop Actions") {
            Toggle("Show actions when dragging to the notch", isOn: $store.value.dropGridEnabled)
            ForEach(Array(store.value.dropActions.enumerated()), id: \.offset) { index, action in
                actionRow(action, at: index)
                if action.kind == .trash {
                    Toggle("Show Trash on the drag grid", isOn: $store.value.trashOnDropGrid)
                        .disabled(!action.enabled || !store.value.dropGridEnabled)
                }
            }

            HStack {
                Menu("Add Action…") {
                    ForEach(addableActions) { action in
                        Button(action.title) { add(action) }
                    }
                }
                .disabled(addableActions.isEmpty)
                Button("Add Folder…", action: addFolder)
                Button("Add Shortcut…") { showShortcuts = true }
                Button("Add App…", action: addApp)
                Menu("Add Rename Preset…") {
                    ForEach(RenamePattern.presets, id: \.self) { pattern in
                        let action = DropAction(.rename(pattern: pattern, folder: nil))
                        Button(pattern) { add(action) }.disabled(contains(action.id))
                    }
                }
            }
            .controlSize(.small)

            HStack {
                Picker("Image preset", selection: $presetID) {
                    ForEach(Self.presets, id: \.id) { Text($0.title).tag($0.id) }
                }
                Button("Add Image Preset") {
                    if let preset = Self.presets.first(where: { $0.id == presetID }) { add(.init(.imageConvert(preset))) }
                }
                .disabled(contains("imageConvert:\(presetID)"))
            }
        }
        .sheet(isPresented: $showShortcuts) {
            DropShortcutPicker(shortcuts: shortcuts) { add(.init(.runShortcut(name: $0))) }
        }
    }

    private var addableActions: [DropAction] {
        let builtIns: [DropAction] = [.init(.airDrop), .init(.zip), .init(.extractText), .init(.combinePDF)]
            + DropActionsController.shelfActions + [.init(.trash)]
        return builtIns.filter { !contains($0.id) }
    }

    private func actionRow(_ action: DropAction, at index: Int) -> some View {
        let actions = store.value.dropActions
        let isShelf = action.kind == .shelf
        return HStack(spacing: 8) {
            Toggle(isOn: Binding(
                get: { isShelf || store.value.dropActions.first(where: { $0.id == action.id })?.enabled == true },
                set: { enabled in
                    if let storedIndex = store.value.dropActions.firstIndex(where: { $0.id == action.id }) {
                        store.value.dropActions[storedIndex].enabled = enabled
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(action.title, systemImage: action.symbol).lineLimit(1)
                    if case let .rename(pattern, _) = action.kind, !pattern.isEmpty {
                        Text(pattern).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .disabled(isShelf)

            Spacer()
            Button {
                shift(action, by: -1)
            } label: {
                Image(systemName: "chevron.up")
            }
            .disabled(isShelf || index == 0 || actions[index - 1].kind == .shelf)
            .accessibilityLabel("Move \(action.title) up")

            Button {
                shift(action, by: 1)
            } label: {
                Image(systemName: "chevron.down")
            }
            .disabled(isShelf || index == actions.count - 1 || actions[index + 1].kind == .shelf)
            .accessibilityLabel("Move \(action.title) down")

            Button {
                store.value.dropActions.removeAll { $0.id == action.id }
            } label: {
                Image(systemName: "minus.circle")
            }
            .disabled(isShelf)
            .accessibilityLabel("Remove \(action.title)")
        }
        .buttonStyle(.borderless)
    }

    private func contains(_ id: String) -> Bool { store.value.dropActions.contains { $0.id == id } }

    private func shift(_ action: DropAction, by delta: Int) {
        let actions = store.value.dropActions
        guard let original = actions.firstIndex(where: { $0.id == action.id }) else { return }
        let destination = original + delta
        guard actions.indices.contains(destination), actions[destination].kind != .shelf else { return }
        store.value.dropActions.swapAt(original, destination)
    }

    private func add(_ action: DropAction) { store.value.addDropAction(action) }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Add"
        let operation = NSPopUpButton()
        operation.addItems(withTitles: ["Move to Folder", "Copy to Folder"])
        operation.selectItem(at: 0)
        operation.sizeToFit()
        panel.accessoryView = operation
        panel.isAccessoryViewDisclosed = true
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        add(.init(operation.indexOfSelectedItem == 0 ? .moveTo(folder: folder.path) : .copyTo(folder: folder.path)))
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        add(.init(.openWith(bundleID: id, appName: url.deletingPathExtension().lastPathComponent)))
    }
}

private struct DropShortcutPicker: View {
    let shortcuts: QuickControlsService
    let onAdd: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var names: [String]?
    @State private var selected = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Shortcut").font(.headline)
            if let names {
                if names.isEmpty {
                    Text("No shortcuts found.").foregroundStyle(.secondary)
                } else {
                    Picker("Shortcut", selection: $selected) {
                        ForEach(names, id: \.self) { Text($0).tag($0) }
                    }
                }
            } else {
                ProgressView("Loading shortcuts…").controlSize(.small)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") { onAdd(selected); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
        .task {
            let values = await shortcuts.availableShortcuts()
            names = Array(Set(values)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            selected = names?.first ?? ""
        }
    }
}
