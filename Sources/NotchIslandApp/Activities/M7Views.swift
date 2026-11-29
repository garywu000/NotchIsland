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
    @State private var replayFromTop = false
    private var hub: ActivityHub { controller.hub }
    private var store: CameraNotesStore { hub.cameraNotes }
    private var config: TeleprompterConfig { hub.settings.cameraNotesConfig }
    private var text: String { store.scratchText ?? store.activeNote?.body ?? hub.meetingContext.agendaText ?? "" }
    private static let speedSteps: [Double] = [14, 21, 28, 42, 56, 84]
    private var speedLabel: String {
        let x = (config.scrollSpeed / 28 * 100).rounded() / 100   // 0.5×, 0.75×, 1×, 1.5×, 1.29×
        return x.formatted(.number.precision(.fractionLength(0...2))) + "\u{00D7}"
    }
    /// The next preset strictly faster/slower than the current (possibly custom) speed.
    private func steppedSpeed(_ delta: Int) -> Double? {
        delta > 0 ? Self.speedSteps.first { $0 > config.scrollSpeed + 0.01 }
                  : Self.speedSteps.last { $0 < config.scrollSpeed - 0.01 }
    }
    private var noteTitle: String {
        store.scratchText != nil ? store.scratchTitle
            : store.activeNote?.title ?? (hub.meetingContext.agendaText != nil ? "Calendar Agenda" : "Camera Notes")
    }
    private var progress: Double { maxOffset > 0 ? min(1, offset / maxOffset) : 0 }

    var body: some View {
        VStack(spacing: 10) {
            header
            if text.isEmpty { emptyState } else { reader }
            if !text.isEmpty { footer }
            if let error = error ?? store.lastError {
                Text(error).font(.system(size: 11)).foregroundStyle(.orange).lineLimit(1)
            }
        }
        .padding(.horizontal, 22)
        // On the persistent container so switching through an empty note still resets playback.
        .onChange(of: text) { _, _ in
            playing = false; replayFromTop = false; targetOffset = 0; offset = 0; maxOffset = 0
            position.scrollTo(edge: .top)
        }
    }

    // MARK: Header — source menu on the left, round controls on the right (Dynamic Island style).

    private var header: some View {
        HStack(spacing: 10) {
            Menu {
                if !store.notes.isEmpty {
                    Section("Notes") {
                        ForEach(store.notes) { note in
                            Toggle(note.title, isOn: Binding(
                                get: { store.scratchText == nil && store.activeNoteID == note.id },
                                set: { if $0 { store.activeNoteID = note.id; store.scratchText = nil } }))
                        }
                    }
                }
                if let agenda = hub.meetingContext.agendaText {
                    Button { store.selectScratch(agenda, title: "Calendar Agenda") } label: { Label("Calendar Agenda", systemImage: "calendar") }
                }
                Divider()
                Button { if !store.loadFromClipboard() { error = "The clipboard has no text." } } label: { Label("Paste Text", systemImage: "doc.on.clipboard") }
                Button { importText() } label: { Label("Import File\u{2026}", systemImage: "square.and.arrow.down") }
                Button { newNote() } label: { Label("New Note\u{2026}", systemImage: "square.and.pencil") }
            } label: {
                HStack(spacing: 9) {
                    Circle()
                        .fill(Color.yellow.opacity(0.18))
                        .frame(width: 30, height: 30)
                        .overlay(Image(systemName: "text.alignleft").font(.system(size: 12, weight: .semibold)).foregroundStyle(.yellow))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(noteTitle).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1).truncationMode(.tail)
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                        }
                        HStack(spacing: 5) {
                            Text(subtitle)
                            if config.hideFromScreenShare && !text.isEmpty {
                                // sharingType = .none: honoured by screenshots and most sharing apps, not guaranteed.
                                Image(systemName: "eye.slash").help("Hidden from screenshots and most screen-sharing apps")
                                    .accessibilityLabel("Hidden from most screen sharing")
                            }
                        }
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("Choose notes")
            .accessibilityValue(noteTitle)
            NotesRoundButton(symbol: "square.and.pencil", label: "Edit notes") {
                hub.noteEditor.show(store: store, note: store.scratchText == nil ? store.activeNote : nil,
                                    hideFromScreenShare: config.hideFromScreenShare, initialText: text)
            }
            .disabled(text.isEmpty && (store.scratchText != nil || store.activeNote == nil))
            NotesRoundButton(symbol: playing ? "pause.fill" : "play.fill", label: playing ? "Pause auto-scroll" : "Start auto-scroll", prominent: true) {
                if !playing && maxOffset > 0 && offset >= maxOffset - 1 {
                    position.scrollTo(edge: .top)
                    replayFromTop = true
                }
                playing.toggle()
            }
            .disabled(text.isEmpty)
        }
    }

    private var subtitle: String {
        if text.isEmpty { return "Paste text or choose a note" }
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        let minutes = max(1, Int((Double(words) / 140).rounded()))
        return "\(minutes) min read"
    }

    // MARK: Reader — soft fades at both edges and a hairline progress rail.

    private var reader: some View {
        ScrollView {
            Text(text)
                .font(.system(size: config.fontSize))
                .lineSpacing(config.fontSize * 0.3)
                .foregroundStyle(.white.opacity(0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 16)
                .padding(.trailing, 14)
                .textSelection(.disabled)
        }
        .scrollIndicators(.never)
        .frame(height: 150)
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                   .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .overlay(alignment: .trailing) {
            GeometryReader { geo in
                ZStack(alignment: .top) {
                    let thumb = min(geo.size.height, max(16, geo.size.height * 150 / (150 + maxOffset)))
                    Capsule().fill(.white.opacity(0.16))
                    Capsule().fill(.white.opacity(0.55))
                        .frame(height: thumb)
                        .offset(y: (geo.size.height - thumb) * progress)
                }
            }
            .frame(width: 3)
            .padding(.vertical, 16)
            .opacity(maxOffset > 0 ? 1 : 0)
            .accessibilityHidden(true)
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGPoint.self) { geometry in
            CGPoint(x: max(0, geometry.contentSize.height - geometry.containerSize.height), y: max(0, geometry.contentOffset.y + geometry.contentInsets.top))
        } action: { _, point in maxOffset = point.x; offset = point.y }
        .onScrollPhaseChange { _, phase in
            manuallyScrolling = phase == .tracking || phase == .interacting || phase == .decelerating
        }
        .onHover { hovered = $0 }
        .task(id: playing && !(hovered && config.pauseOnHover) && !manuallyScrolling) {
            guard playing && !(hovered && config.pauseOnHover) && !manuallyScrolling else { return }
            targetOffset = replayFromTop ? 0 : offset
            replayFromTop = false
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
                targetOffset = config.nextScrollOffset(from: targetOffset, maximum: maxOffset, elapsed: 0.033)
                position.scrollTo(y: targetOffset)
                if targetOffset >= maxOffset { playing = false; return }
            }
        }
    }

    // MARK: Footer — two quiet capsules instead of sliders.

    private var footer: some View {
        HStack(spacing: 10) {
            NotesStepper(decrease: "textformat.size.smaller", increase: "textformat.size.larger",
                         value: "\(Int(config.fontSize)) pt",
                         decreaseLabel: "Smaller text", increaseLabel: "Larger text",
                         canDecrease: config.fontSize > 13, canIncrease: config.fontSize < 24) { delta in
                hub.updateNotesConfig { $0.fontSize += Double(delta) * 1 }
            }
            NotesStepper(decrease: "tortoise.fill", increase: "hare.fill", value: speedLabel,
                         decreaseLabel: "Scroll slower", increaseLabel: "Scroll faster",
                         canDecrease: steppedSpeed(-1) != nil, canIncrease: steppedSpeed(1) != nil) { delta in
                if let next = steppedSpeed(delta) { hub.updateNotesConfig { $0.scrollSpeed = next } }
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(spacing: 6) {
            Text("Nothing to read yet")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            Text("Notes appear right under the camera, so you can keep eye contact on calls.")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                NotesPillButton(title: "Paste Text", symbol: "doc.on.clipboard") {
                    if !store.loadFromClipboard() { error = "The clipboard has no text." }
                }
                NotesPillButton(title: "New Note", symbol: "square.and.pencil") { newNote() }
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: 320)
        .frame(height: 150)
        .frame(maxWidth: .infinity)
    }

    private func newNote() {
        hub.noteEditor.show(store: store, note: nil, hideFromScreenShare: config.hideFromScreenShare)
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

private struct NotesRoundButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let symbol: String
    let label: String
    var prominent = false
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .foregroundStyle(prominent ? Color.black : Color.white.opacity(0.9))
                .offset(x: symbol == "play.fill" ? 1 : 0)
                .frame(width: 30, height: 30)
                .background(Circle().fill(prominent ? Color.white.opacity(hovered ? 1 : 0.92)
                                                    : Color.white.opacity(hovered ? 0.2 : 0.12)))
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { hovered = $0 }
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct NotesStepper: View {
    let decrease: String
    let increase: String
    let value: String
    let decreaseLabel: String
    let increaseLabel: String
    let canDecrease: Bool
    let canIncrease: Bool
    let step: (Int) -> Void
    var body: some View {
        HStack(spacing: 0) {
            segment(decrease, decreaseLabel, enabled: canDecrease) { step(-1) }
            Text(value)
                .font(.system(size: 11, weight: .medium)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.6))
                .frame(minWidth: 40)
                .contentTransition(.numericText())
            segment(increase, increaseLabel, enabled: canIncrease) { step(1) }
        }
        .frame(height: 30)
        .background(Capsule().fill(.white.opacity(0.10)))
    }
    private func segment(_ symbol: String, _ label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(enabled ? 0.8 : 0.3))
                .frame(width: 36, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressButtonStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct NotesPillButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12).frame(height: 28)
                .background(Capsule().fill(.white.opacity(hovered ? 0.2 : 0.12)))
        }
        .buttonStyle(IslandPressButtonStyle())
        .onHover { hovered = $0 }
    }
}
