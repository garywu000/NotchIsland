import IslandCore
import SwiftUI

enum DropActionInterface {
    case grid(actions: [DropAction], items: [ShelfItem])
    case rename(RenameSheetRequest)

    func height(notch: CGFloat) -> CGFloat {
        switch self {
        case let .grid(actions, _): DropGridLayout(count: actions.count).height
        case let .rename(request): notch + 196 + CGFloat(request.previewItems.count) * 20 + (request.items.count > request.previewItems.count ? 16 : 0)
        }
    }
}

struct RenameSheetRequest {
    struct PreviewItem: Identifiable {
        let id: UUID
        let name: String
        let isFolder: Bool
        let parent: String
    }

    let items: [ShelfItem]
    let folder: String?
    let date = Date()
    let previewItems: [PreviewItem]

    init(items: [ShelfItem], folder: String?) {
        self.items = items
        self.folder = folder
        previewItems = items.prefix(5).map { item in
            .init(id: item.id, name: item.url.lastPathComponent,
                  isFolder: (try? item.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  parent: item.url.deletingLastPathComponent().lastPathComponent)
        }
    }
}

struct RenameDropSheet: View {
    let controller: IslandController
    let request: RenameSheetRequest
    @State private var pattern = "{name}"
    @State private var folder: String
    @FocusState private var focused: Bool

    init(controller: IslandController, request: RenameSheetRequest) {
        self.controller = controller
        self.request = request
        _folder = State(initialValue: request.folder ?? "")
    }

    private var folders: [String] {
        var paths = Set(controller.hub.settings.dropActions.compactMap { action -> String? in
            switch action.kind {
            case let .moveTo(folder), let .copyTo(folder): folder
            case let .rename(_, folder): folder
            default: nil
            }
        })
        if let folder = request.folder { paths.insert(folder) }
        return paths.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static let tokens = ["{name}", "{ext}", "{date}", "{time}", "{n}", "{n:3}", "{parent}"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "character.cursor.ibeam").font(.system(size: 13, weight: .semibold))
                Text(request.items.count == 1 ? "Rename 1 item" : "Rename \(request.items.count) items")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                destinationMenu
            }
            .foregroundStyle(.white.opacity(0.9))

            // Pattern field: island glass instead of the system bezel.
            HStack(spacing: 7) {
                Image(systemName: "textformat").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                TextField("", text: $pattern, prompt: Text("Name pattern").foregroundStyle(.white.opacity(0.35)))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .focused($focused)
                    .onSubmit(rename)
                if !pattern.isEmpty {
                    Button { pattern = "" ; focused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.4))
                    }
                    .buttonStyle(.plain).accessibilityLabel("Clear pattern")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(.white.opacity(focused ? 0.28 : 0.1), lineWidth: 1))
            .animation(.easeOut(duration: 0.15), value: focused)

            // Insert tokens, then one-tap presets.
            HStack(spacing: 5) {
                ForEach(Self.tokens, id: \.self) { token in chip(token, mono: true) { pattern += token } }
            }
            HStack(spacing: 5) {
                ForEach(RenamePattern.presets, id: \.self) { preset in chip(preset, mono: false, filled: pattern == preset) { pattern = preset } }
            }

            // Live preview: before → after; names that change are bright, unchanged ones stay quiet.
            VStack(spacing: 2) {
                ForEach(Array(request.previewItems.enumerated()), id: \.element.id) { index, item in
                    let after = RenamePattern.apply(pattern, name: item.name, isFolder: item.isFolder,
                                                    date: request.date, index: index + 1, parent: item.parent)
                    HStack(spacing: 8) {
                        Text(item.name).foregroundStyle(.white.opacity(0.45))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.3))
                        Text(after).foregroundStyle(.white.opacity(after == item.name ? 0.5 : 0.95))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentTransition(.opacity)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1).truncationMode(.middle)
                    .frame(height: 18)
                }
                if request.items.count > request.previewItems.count {
                    Text("and \(request.items.count - request.previewItems.count) more")
                        .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.4))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(0.05)))
            .animation(.easeOut(duration: 0.12), value: pattern)

            HStack(spacing: 8) {
                Text("Originals can be restored with Undo").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.38))
                Spacer()
                Button("Cancel") { controller.dismissDropInterface() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(PillButtonStyle(primary: false))
                Button(folder.isEmpty ? "Rename" : "Rename & Move", action: rename)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(PillButtonStyle(primary: true))
                    .disabled(!canRename)
                    .opacity(canRename ? 1 : 0.45)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, controller.geometry.notchRect.height + 10)
        .frame(width: DropGridLayout.width)
        .onAppear { focused = true }
    }

    private var destinationMenu: some View {
        Menu {
            Picker("Destination", selection: $folder) {
                Text("Same folder").tag("")
                ForEach(folders, id: \.self) { path in Text(URL(fileURLWithPath: path).lastPathComponent).tag(path) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: folder.isEmpty ? "folder" : "folder.fill").font(.system(size: 10, weight: .semibold))
                Text(folder.isEmpty ? "Same folder" : URL(fileURLWithPath: folder).lastPathComponent)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.6)
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 9).frame(height: 22)
            .background(Capsule().fill(.white.opacity(0.1)))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Destination")
    }

    private func chip(_ text: String, mono: Bool, filled: Bool = false, action: @escaping () -> Void) -> some View {
        Button { action(); focused = true } label: {
            Text(text)
                .font(.system(size: 10.5, weight: .medium, design: mono ? .monospaced : .default))
                .foregroundStyle(filled ? .black : .white.opacity(0.85))
                .padding(.horizontal, 7).frame(height: 20)
                .background(Capsule().fill(filled ? .white : .white.opacity(0.1)))
        }
        .buttonStyle(IslandPressButtonStyle())
        .accessibilityLabel(mono ? "Insert \(text)" : "Use pattern \(text)")
    }

    private var canRename: Bool {
        !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !controller.hub.dropActions.isRunning
    }

    private func rename() {
        guard canRename else { return }
        controller.submitRename(request, pattern: pattern, folder: folder.isEmpty ? nil : folder)
    }
}

/// Island pill buttons: white primary, quiet glass secondary.
private struct PillButtonStyle: ButtonStyle {
    let primary: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(primary ? .black : .white.opacity(0.85))
            .padding(.horizontal, 13).frame(height: 26)
            .background(Capsule().fill(primary ? .white.opacity(configuration.isPressed ? 0.8 : 1) : .white.opacity(configuration.isPressed ? 0.18 : 0.1)))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
