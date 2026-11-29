import AppKit
import IslandCore
import IslandPlatform
import SwiftUI
import UniformTypeIdentifiers

struct NotesChip: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label("Notes", systemImage: "note.text")
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 7).frame(height: 22)
                .fixedSize()
                .background(.white.opacity(0.14), in: Capsule())
        }.buttonStyle(.plain)
    }
}

struct AppVolumeView: View {
    let controller: IslandController
    private var service: AppVolumeService { controller.hub.appVolume }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("App Volume").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Reset All") { service.resetAll() }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            if let reason = service.liveAvailabilityError {
                Text(reason).font(.system(size: 12)).foregroundStyle(.orange)
            } else if !service.isSample && (service.permissionState == .notDetermined || service.permissionState == .denied) {
                Text("Adjusting an app requires System Audio Recording Only access. Audio is processed locally and never saved. macOS may display a recording indicator.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                if service.permissionState == .denied {
                    Button("Open System Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") { NSWorkspace.shared.open(url) }
                    }.buttonStyle(.borderedProminent)
                    Button("Retry after granting access") { _ = service.requestPermissionIfNeeded() }.buttonStyle(.plain)
                } else {
                    Button("Allow App Volume") { _ = service.requestPermissionIfNeeded() }.buttonStyle(.borderedProminent)
                }
            } else if service.apps.isEmpty {
                Text("Play audio in an app to adjust its volume.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 7) {
                        ForEach(service.apps) { state in
                            HStack(spacing: 8) {
                                if let id = state.app.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 24, height: 24)
                                } else { Image(systemName: "speaker.wave.2").frame(width: 24) }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(state.app.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                    if case let .failed(message) = state.status {
                                        Text(message).font(.system(size: 9)).foregroundStyle(.orange).lineLimit(2)
                                    }
                                }.frame(width: 105, alignment: .leading)
                                Circle().fill(state.isOutputtingAudio ? .green : .gray).frame(width: 5, height: 5)
                                Slider(value: Binding(get: { state.volume }, set: { service.setVolume($0, for: state.id) }), in: 0...1)
                                    .accessibilityLabel("\(state.app.name) volume")
                                Text("\(state.volumePercent)%").monospacedDigit().font(.system(size: 11)).frame(width: 38)
                                Button { service.setMuted(!state.isMuted, for: state.id) } label: {
                                    Image(systemName: state.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                }.buttonStyle(.plain).accessibilityLabel(state.isMuted ? "Unmute" : "Mute")
                            }
                        }
                    }
                }.frame(height: min(170, CGFloat(service.apps.count) * 42))
            }
            if let error = service.lastError { Text(error).font(.caption).foregroundStyle(.orange).lineLimit(2) }
        }
        .padding(.horizontal, 22)
        .onAppear { service.refresh() }
    }
}

@MainActor final class NoteEditorWindow {
    private var window: NSWindow?
    func updateSharing(hideFromScreenShare: Bool) {
        window?.sharingType = hideFromScreenShare ? .none : .readOnly
    }
    func show(store: CameraNotesStore, note: CameraNote?, hideFromScreenShare: Bool, initialText: String? = nil) {
        let window = self.window ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 360),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Camera Notes"
        window.isReleasedWhenClosed = false
        window.sharingType = hideFromScreenShare ? .none : .readOnly
        window.contentView = NSHostingView(rootView: NoteEditorView(store: store, note: note, initialText: initialText, close: { [weak window] in window?.close() }))
        self.window = window
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

private struct NoteEditorView: View {
    let store: CameraNotesStore
    let note: CameraNote?
    let close: () -> Void
    @State private var title: String
    @State private var text: String
    init(store: CameraNotesStore, note: CameraNote?, initialText: String?, close: @escaping () -> Void) {
        self.store = store; self.note = note; self.close = close
        _title = State(initialValue: note?.title ?? "")
        _text = State(initialValue: note?.body ?? initialText ?? "")
    }
    var body: some View {
        VStack(alignment: .leading) {
            TextField("Title", text: $title)
            TextEditor(text: $text)
                .font(.body).border(.secondary.opacity(0.3))
            HStack {
                if let note {
                    Button("Delete", role: .destructive) { store.delete(note.id); close() }
                }
                Spacer()
                Button("Cancel", action: close)
                Button("Save") {
                    if var note { note.title = title; note.body = text; store.update(note) }
                    else { store.create(title: title.isEmpty ? "Untitled" : title, body: text) }
                    close()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(16)
    }
}

struct CameraNotesView: View {
    let controller: IslandController
    @State private var playing = false
    @State private var hovered = false
    @State private var position = ScrollPosition()
    @State private var offset: CGFloat = 0
    @State private var maxOffset: CGFloat = 0
    @State private var targetOffset: CGFloat = 0
    @State private var manuallyScrolling = false
    @State private var error: String?
    private var hub: ActivityHub { controller.hub }
    private var store: CameraNotesStore { hub.cameraNotes }
    private var config: TeleprompterConfig { hub.settings.cameraNotesConfig }
    private var text: String { store.scratchText ?? store.activeNote?.body ?? hub.meetingContext.agendaText ?? "" }
    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 9) {
                Menu {
                    ForEach(store.notes) { note in
                        Button(note.title) { store.activeNoteID = note.id; store.scratchText = nil }
                    }
                    Button("Paste") { if !store.loadFromClipboard() { error = "Clipboard has no text" } }
                    Button("Import Text…") { importText() }
                    if let agenda = hub.meetingContext.agendaText {
                        Button("Calendar Agenda") { store.selectScratch(agenda, title: "Calendar Agenda") }
                    }
                    Button("New Note…") { hub.noteEditor.show(store: store, note: nil, hideFromScreenShare: config.hideFromScreenShare) }
                } label: {
                    Label(store.scratchText != nil ? store.scratchTitle : store.activeNote?.title ?? (hub.meetingContext.agendaText != nil ? "Calendar Agenda" : "Choose notes"), systemImage: "note.text").lineLimit(1)
                }.menuStyle(.borderlessButton)
                Spacer()
                Button { hub.noteEditor.show(store: store, note: store.scratchText == nil ? store.activeNote : nil, hideFromScreenShare: config.hideFromScreenShare, initialText: text) } label: { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.plain).help("Edit in separate window").accessibilityLabel("Edit notes")
                Button { playing.toggle() } label: { Image(systemName: playing ? "pause.fill" : "play.fill") }
                    .buttonStyle(.plain).help("Auto-scroll").accessibilityLabel(playing ? "Pause auto-scroll" : "Play auto-scroll")
            }
            ScrollView {
                Text(text.isEmpty ? "Choose a note, paste text, or import a file." : text)
                    .font(.system(size: config.fontSize)).lineSpacing(4)
                    .foregroundStyle(text.isEmpty ? Color.gray : Color.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            }
            .frame(width: 320, height: 155)
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGPoint.self) { geometry in
                CGPoint(x: max(0, geometry.contentSize.height - geometry.containerSize.height), y: max(0, geometry.contentOffset.y + geometry.contentInsets.top))
            } action: { _, point in maxOffset = point.x; offset = point.y }
            .onScrollPhaseChange { _, phase in
                manuallyScrolling = phase == .tracking || phase == .interacting || phase == .decelerating
            }
            .onHover { hovered = $0 }
            .onChange(of: text) { _, _ in playing = false; targetOffset = 0; position.scrollTo(edge: .top) }
            .task(id: playing && !(hovered && config.pauseOnHover) && !manuallyScrolling) {
                guard playing && !(hovered && config.pauseOnHover) && !manuallyScrolling else { return }
                targetOffset = offset
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
                    targetOffset = config.nextScrollOffset(from: targetOffset, maximum: maxOffset, elapsed: 0.033)
                    position.scrollTo(y: targetOffset)
                    if targetOffset >= maxOffset { playing = false; return }
                }
            }
            HStack {
                Image(systemName: "textformat.size")
                Slider(value: Binding(get: { config.fontSize }, set: { size in hub.updateNotesConfig { $0.fontSize = size } }), in: 13...24).accessibilityLabel("Font size")
                Image(systemName: "speedometer")
                Slider(value: Binding(get: { config.scrollSpeed }, set: { speed in hub.updateNotesConfig { $0.scrollSpeed = speed } }), in: 10...90).accessibilityLabel("Scroll speed")
            }.font(.caption)
            if let error = error ?? store.lastError { Text(error).font(.caption).foregroundStyle(.orange) }
        }
        .padding(.horizontal, 22)
    }
    private func importText() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "md") ?? .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { _ = try store.importFile(at: url); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }
}
