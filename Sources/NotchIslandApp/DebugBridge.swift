import ServiceManagement
import AppKit
import SwiftUI
import IslandCore
import IslandPlatform
import os.signpost

/// Milestone 1 debug channel for visual QA, off unless enabled with
/// `defaults write dev.notchisland.app DebugCommands -bool YES`.
/// Commands arrive as distributed notifications named "dev.notchisland.debug" with the command
/// as the object string, e.g. `SpikeLab island pin`.
@MainActor
final class DebugBridge {
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "DebugCommands") }

    private let island: IslandController
    private let settings: SettingsStore
    private var backdrop: NSWindow?
    private var idleCheck: Task<Void, Never>?
    private var benchmark: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var previousNotesScratch: String?
    private var notesSampleActive = false
    private var lastSampleAlert: TransientEvent?
    private static let sampleNotes = Array(repeating: "Welcome everyone.\n\nReview the agenda.\n\nDiscuss next steps and questions.", count: 5).joined(separator: "\n\n")

    init?(island: IslandController, settings: SettingsStore) {
        guard Self.isEnabled else { return nil }
        self.island = island
        self.settings = settings
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("dev.notchisland.debug"), object: nil, queue: .main) { [weak self] note in
            let command = note.object as? String ?? ""
            MainActor.assumeIsolated { self?.run(command) }
        }
    }

    /// Stops listening (called when the island is torn down) (Codex r2 #8).
    func invalidate() {
        benchmark?.cancel()
        stopIdleCheck()
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        showBackdrop(false)
    }

    private func run(_ command: String) {
        // Re-check on every command: turning DebugCommands off takes effect without a relaunch (Codex review M1 #12).
        guard Self.isEnabled else { return }
        let parts = command.split(separator: ":").map(String.init)
        switch parts.first {
        case "animation-check":
            let cycles = parts.count == 1 ? 50 : Int(parts[1]) ?? 0
            if (1...50).contains(cycles) { startAnimationCheck(cycles) }
        case "animation-check-stop": benchmark?.cancel()
        case "idle-check":
            stopIdleCheck()
            if parts.last == "on", benchmark == nil {
                island.hub.hidesNowPlayingForIdleCheck = true
                idleCheck = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .seconds(620)) } catch { return }
                    self?.stopIdleCheck()
                }
            }
        case "media-diagnostics":
            UserDefaults.standard.set(island.hub.mediaDiagnostics, forKey: "LastMediaDiagnostics")
        case "shelf-diagnostics":
            let counts = "files=\(island.hub.shelf.shelf.files.count) thumbnails=\(island.hub.shelf.thumbnails.count) armed=\(island.shelfApproaches) native=\(island.shelfDragCallbacks)"
            UserDefaults.standard.set(counts, forKey: "LastShelfDiagnostics")
        case "shelf-drop-target": island.send(.fileDragApproached)
        case "shelf-cancel": island.dropPreview = nil; island.send(.fileDragExited)
        case "shelf-preview":   // shelf-preview:<count>:<kind>  drop bloom with a preview, no real drag
            let count = parts.dropFirst().first.flatMap { Int($0) } ?? 3
            let kind = parts.dropFirst(2).first.flatMap(ShelfItem.Kind.init(rawValue:)) ?? .file
            island.dropPreview = ShelfDropPreview(count: count, kind: kind)
            island.send(.fileDragApproached)
        case "shelf-sample":    // adds generated sample files (never the user's files) for screenshots
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("NotchIslandShelfSample", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let names = ["Quarterly Report.txt", "Notes.md", "Itinerary.txt", "Readme.md", "Ideas.txt", "Todo.txt", "Draft.txt"]
            let urls = names.map { dir.appendingPathComponent($0) }
            for url in urls where !FileManager.default.fileExists(atPath: url.path) { try? "Sample".write(to: url, atomically: true, encoding: .utf8) }
            island.hub.shelf.add(fileURLs: urls)
        case "shelf-clear": island.hub.shelf.clear()
        case "login-on", "login-off":   // same as Settings → Launch at login, for the running bundle
            if parts[0] == "login-on" { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
            UserDefaults.standard.set("\(SMAppService.mainApp.status.rawValue) \(Bundle.main.bundlePath)", forKey: "LastLoginStatus")
        case "login-status":
            UserDefaults.standard.set("\(SMAppService.mainApp.status.rawValue) \(Bundle.main.bundlePath)", forKey: "LastLoginStatus")
        case "external-pill":
            if parts.last == "on" { settings.value.externalPillEnabled = true }
            if parts.last == "off" { settings.value.externalPillEnabled = false }
        case "open-settings":   // same path as the menu's Settings…, for checking it comes to the front
            NotificationCenter.default.post(name: .notchIslandOpenSettings, object: nil)
        case "settings-diagnostics":
            let value = settings.value
            UserDefaults.standard.set("hover=\(value.hoverDelay), volume=\(value.shows(.volume)), brightness=\(value.shows(.brightness)), nowPlaying=\(value.nowPlayingEnabled), onboarding=\(value.onboardingCompleted)", forKey: "LastSettingsDiagnostics")
        case "diagnostics":
            let text = "\(island.hub.keyDiagnostics); \(island.diagnosticSummary)"
            NSLog("NotchIsland diagnostics: \(text)")
            UserDefaults.standard.set(text, forKey: "LastDiagnostics")   // readable with `defaults read` (no media data)
        case "pin": if !island.presentation.isExpanded { island.togglePinned() }
        case "close": if island.presentation.isExpanded { island.togglePinned() }
        case "anticipate":   // simulate the pointer resting on the notch (real timers then run)
            let n = island.geometry.notchRect
            island.send(.pointerMoved(CGPoint(x: n.midX, y: n.midY), time: ProcessInfo.processInfo.systemUptime, buttonsDown: false))
        case "hover":        // simulate a completed dwell: hover-opened (no grabber)
            let n = island.geometry.notchRect
            island.send(.pointerMoved(CGPoint(x: n.midX, y: n.midY), time: ProcessInfo.processInfo.systemUptime, buttonsDown: false))
            island.send(.timerFired(.dwellOpen))
        case "notes-capture":   // notes-capture:on|off — allow screenshots of Camera Notes for QA
            island.debugAllowNotesCapture = parts.dropFirst().first == "on"
        case "wings-auto":   // clear a wings:/chin preview and go back to the measured layout
            island.compactOverride = nil
        case "wings":        // e.g. wings:38.5 or wings:67.5:0 — preview measured wings without Accessibility
            let l = parts.count > 1 ? Double(parts[1]) ?? 38.5 : 38.5
            let r = parts.count > 2 ? Double(parts[2]) ?? l : l
            guard l.isFinite, r.isFinite, (0...200).contains(l), (0...200).contains(r) else { return }
            island.compactOverride = .wings(leading: l, trailing: r)
        case "backdrop-dark": showBackdrop(true, white: 0.12)
        case "sample-track":   // privacy-safe Now Playing for screenshots
            let playing = parts.dropFirst().first != "paused"
            island.hub.sampleNowPlaying = NowPlayingInfo(title: "Midnight City", artist: "Sample Artist", album: "Sample",
                duration: 243, elapsed: 61, elapsedTimestamp: .now, isPlaying: playing, bundleID: "com.apple.Music",
                artwork: DebugBridge.sampleArtwork, artworkTint: RGB(r: 0.55, g: 0.35, b: 0.95))
        case "notes-sample":
            if !notesSampleActive { previousNotesScratch = island.hub.cameraNotes.scratchText }
            notesSampleActive = true
            island.hub.cameraNotes.scratchText = Self.sampleNotes
            island.openTab(.notes)
        case "agents-sample": island.hub.agents.injectSample(parts.last == "on")
        case "stats-sample": island.hub.systemStats.injectSample(parts.last == "on")
        case "batteries-sample": island.hub.deviceBatteries.injectSample(parts.last == "on")
        case "batteries":   // names hidden: kinds and levels only
            island.hub.deviceBatteries.refresh(force: true)
            UserDefaults.standard.set("us=\(island.hub.deviceBatteries.lastReadMicroseconds) " + island.hub.deviceBatteries.devices
                .map { "\($0.symbol):\($0.parts.map { "\($0.label)\($0.level)" }.joined(separator: ","))" }.joined(separator: " "),
                forKey: "LastDeviceBatteries")
        case "update-check":     // asks the feed now; the result lands in LastUpdateState
            island.hub.updates.check(userInitiated: true)
        case "update-install":
            island.hub.updates.install()
        case "update-state":
            UserDefaults.standard.set(String(describing: island.hub.updates.state), forKey: "LastUpdateState")
        case "waveform":   // waveform:on|off — in memory only, for A/B measurements
            LiveWaveform.shared.enabled = parts.last == "on"
        case "waveform-diagnostics":   // live waveform: tap state and the latest bar levels (numbers only)
            let w = LiveWaveform.shared
            let levels = w.frame().map { $0.map { String(format: "%.2f", $0) }.joined(separator: " ") } ?? "none"
            UserDefaults.standard.set("enabled=\(w.enabled) permitted=\(w.permitted) live=\(w.isLive) playing=\(w.source.playing) viewers=\(w.viewerCount) app=\(w.source.bundleID ?? "nil") levels=\(levels)", forKey: "LastWaveformDiagnostics")
        case "accent":   // accent:<white|blue|…|wallpaper> — same as Settings → Layout → Accent Color
            if let a = parts.dropFirst().first.flatMap({ IslandAccent(rawValue: String($0)) }) { island.hub.settingsStore?.value.accent = a }
        case "tab-order":   // tab-order:menuBar,shelf,clipboard or tab-order:default
            let list = parts.dropFirst().first.map { String($0) } ?? "default"
            island.hub.settingsStore?.value.tabOrder = list == "default" ? [] : list.split(separator: ",").map(String.init)
        case "wallpaper-sample":   // wallpaper-sample:0.1,0.2,0.6 or :off — a made-up wallpaper colour for renders
            let v = (parts.dropFirst().first.map { String($0) } ?? "off").split(separator: ",").compactMap { Double($0) }
            let rgb = v.count == 3 ? RGB(r: v[0], g: v[1], b: v[2]) : nil
            island.hub.wallpaper.inject(rgb?.isValid == true ? rgb : nil)
        case "wallpaper":   // the wallpaper read: file type, timing and the colour (no path)
            island.hub.wallpaper.refresh()
            let avg = island.hub.wallpaper.average.map { String(format: "%.2f,%.2f,%.2f", $0.r, $0.g, $0.b) } ?? "nil"
            let accent = island.hub.accentRGB.map { String(format: "%.2f,%.2f,%.2f", $0.r, $0.g, $0.b) } ?? "white"
            UserDefaults.standard.set("active=\(island.hub.wallpaper.active) ext=\(island.hub.wallpaper.lastURL?.pathExtension ?? "nil") us=\(island.hub.wallpaper.lastReadMicroseconds) avg=\(avg) accent=\(accent) tabs=\(island.machine.standardTabs.map(\.rawValue))", forKey: "LastWallpaper")
        case "idle-wings":   // idle-wings:time,battery or idle-wings:off — same as Settings → Layout → Idle Wings
            let items = (parts.dropFirst().first.map { String($0) } ?? "off").split(separator: ",").map { WingItem(rawValue: String($0)) ?? .none }
            island.hub.settingsStore?.value.idleWings = IdleWings(leading: items.first ?? .none, trailing: items.dropFirst().first ?? .none)
        case "motion":   // motion:snappy|natural|playful
            if let feel = parts.dropFirst().first.flatMap({ MotionFeel(rawValue: String($0)) }) { island.hub.settingsStore?.value.motionFeel = feel }
        case "profile":   // profile:<name> or profile:Default — switches like the menu
            let name = parts.dropFirst().joined(separator: ":")
            let match = island.hub.settings.profile(named: name)
            if match.found { island.hub.switchProfile(to: match.id) }
        case "profile-add":   // profile-add:<name> — saves the current look as a profile
            _ = island.hub.settingsStore?.value.addProfile(named: parts.dropFirst().joined(separator: ":"))
        case "profile-delete":   // profile-delete:<name>
            if let id = island.hub.settings.profile(named: parts.dropFirst().joined(separator: ":")).id { island.hub.settingsStore?.value.deleteProfile(id) }
        case "agents-hidden":   // agents-hidden:on|off — in memory only, until settings next change (idle-wings checks)
            island.hub.agents.enabled = parts.last != "on"
            island.hub.changed()
        case "personal-state":   // the 0.10.0 settings and what the wings show (no personal content)
            let s = island.hub.settings
            UserDefaults.standard.set("profile=\(s.activeProfileName) profiles=\(s.profiles.map(\.name)) wings=\(s.idleWings.leading.rawValue),\(s.idleWings.trailing.rawValue) content=\(String(describing: island.hub.idleWingContent)) battery=\(String(describing: island.hub.batteryPercent)) motion=\(s.motionFeel.rawValue) haptics=\(s.haptics) tiles=\(s.shortcutTiles.count) accent=\(s.accent.rawValue) simple=\(s.simpleLayout) presentation=\(island.presentation) layout=\(island.machine.compactStyle)", forKey: "LastPersonalState")
        case "render-personal":   // off-screen: ~/Library/Caches/NotchIsland/render-personal.png (idle wings and tiles)
            renderPersonal()
        case "simple":   // simple:on|off — same as Settings → Layout
            island.hub.settingsStore?.value.simpleLayout = parts.last == "on"
        case "render-simple":   // off-screen, sample data only: ~/Library/Caches/NotchIsland/render-simple-<n>.png
            renderSimple()
        case "render-narrow":   // off-screen: ~/Library/Caches/NotchIsland/render-narrow.png (narrow wings on a crowded menu bar)
            renderNarrow()
        case "render-m8":   // off-screen QA render (works with the display asleep): ~/Library/Caches/NotchIsland/render-m8.png
            renderM8()
        case "render-siri":   // listening glow on light/dark backdrops: ~/Library/Caches/NotchIsland/render-siri-<n>.png
            renderSiri()
        case "render-busy":   // busy Now tab scenarios with sample data: ~/Library/Caches/NotchIsland/render-busy-<n>.png
            renderBusy()
        case "routes-sample":   // routes-sample:on|off — sample outputs for the player's AirPlay menu
            island.hub.audioRoutes.stop()
            island.hub.audioRoutes = parts.last == "on" ? .sample() : AudioRouteService()
            island.hub.audioRoutes.start()
        case "meeting-active":
            island.hub.meetingSample = parts.last == "on"
        case "mixer-sample":
            island.hub.appVolume.injectSample(parts.last != "off")
            island.openTab(.audio)
        case "event-sample":   // event-sample:<minutes until start>[:<length in minutes>] | event-sample:off (sample data only)
            if parts.last == "off" { island.hub.setSampleEvent(nil); return }
            let minutes = parts.count > 1 ? Double(parts[1]) ?? 30 : 30, length = parts.count > 2 ? Double(parts[2]) ?? 30 : 30
            let start = Date.now.addingTimeInterval(minutes * 60)
            let event = CalendarEventInfo(id: "sample-event", title: "Design Review", start: start,
                                          end: start.addingTimeInterval(length * 60), calendarColor: RGB(r: 0.35, g: 0.6, b: 1),
                                          joinURL: URL(string: "https://meet.google.com/abc-defg-hij"))
            island.hub.setSampleEvent(event)
        case "calendar-diagnostics":   // account types and names with calendar counts; no event content
            UserDefaults.standard.set(island.hub.calendar.sourceSummary(), forKey: "LastCalendarDiagnostics")
        case "audio-diagnostics":
            let volume = island.hub.appVolume
            let apps = volume.apps.map { "\($0.id)[\($0.status) v=\($0.volume) m=\($0.isMuted)]" }.joined(separator: " ")
            UserDefaults.standard.set("\(volume.diagnosticSummary) | \(apps)", forKey: "LastAudioDiagnostics")
        case "app-volume":   // live tap checks: app-volume:<app id>:<0…1>|mute|unmute|reset, or app-volume:reset-all
            let volume = island.hub.appVolume
            if command == "app-volume:reset-all" { volume.resetAll(); return }
            // The id may itself contain a colon (pid:123), so the action is after the last one.
            let rest = command.dropFirst("app-volume:".count)
            guard let split = rest.lastIndex(of: ":") else { return }
            let id = String(rest[..<split]), action = String(rest[rest.index(after: split)...])
            // Only apps the mixer shows right now, under the same conditions as its controls (Codex audit r1 #3).
            guard volume.liveAvailabilityError == nil, volume.isSample || [.consented, .authorized].contains(volume.permissionState),
                  volume.apps.contains(where: { $0.id == id }) else { return }
            switch action {
            case "mute": volume.setMuted(true, for: id)
            case "unmute": volume.setMuted(false, for: id)
            case "reset": volume.reset(id)
            default: if let level = Double(action) { volume.setVolume(level, for: id) }
            }
        case "privacy-sample":
            let app = CaptureApp(pid: 4242, bundleID: "com.example.call", name: "Sample Call")
            let mode = parts.dropFirst().first
            guard ["mic", "camera", "both", "anon", "off"].contains(mode ?? "") else { return }
            let mic = mode == "mic" || mode == "both"
            let camera = mode == "camera" || mode == "both"
            island.hub.privacy.injectSample(.init(microphoneApps: mic ? [app] : [], microphoneInUseUnattributed: mode == "anon",
                                                  cameraOn: camera, cameraLikelyApp: camera ? app : nil))
        case "control":   // control:<QuickControl rawValue> toggles it like a tap; control-state records states
            if let c = parts.dropFirst().first.flatMap(QuickControl.init(rawValue:)) {
                Task { await island.hub.quickControls.toggle(c) }
            }
        case "control-state":
            island.hub.quickControls.refresh()
            let text = island.hub.quickControls.states.map { "\($0.control.rawValue)=\($0.isOn ? "on" : "off")" }.joined(separator: " ")
            UserDefaults.standard.set(text, forKey: "LastControlState")
        case "controls-sample": island.hub.quickControls.injectSample()
        case "sample-off":
            island.hub.focusSample = nil
            if island.hub.sampleEvent != nil { island.hub.setSampleEvent(nil) }
            if notesSampleActive, island.hub.cameraNotes.scratchText == Self.sampleNotes {
                island.hub.cameraNotes.scratchText = previousNotesScratch
            }
            notesSampleActive = false
            previousNotesScratch = nil
            island.hub.meetingSample = nil
            island.hub.appVolume.injectSample(false)
            island.hub.sampleNowPlaying = nil
            island.hub.privacy.injectSample(nil)
            island.hub.quickControls.injectSample(false)
        case "siri-notch":   // siri-notch <bottom radius> <top flare> [outset] [arc|cont]: fit the bare-notch glow to this Mac's notch
            guard parts.count >= 3, let r = Double(parts[1]), let f = Double(parts[2]),
                  (0...20).contains(r), (0...10).contains(f) else { return }
            let o = parts.count > 3 ? Double(parts[3]) ?? 2 : island.hub.hardwareNotchOutset
            guard (0...8).contains(o) else { return }
            let continuous = parts.count > 4 ? parts[4] == "cont" : island.hub.hardwareNotchContinuous
            UserDefaults.standard.set(continuous, forKey: "SiriNotchContinuous")
            island.hub.hardwareNotchContinuous = continuous
            UserDefaults.standard.set(r, forKey: "SiriNotchBottomRadius")
            UserDefaults.standard.set(f, forKey: "SiriNotchTopFlare")
            UserDefaults.standard.set(o, forKey: "SiriNotchOutset")
            island.hub.hardwareNotchRadius = r
            island.hub.hardwareNotchFlare = f
            island.hub.hardwareNotchOutset = o
        case "siri-sample":   // siri-sample on|off|live: forces the listening glow
            switch parts.dropFirst().first {
            case "on": island.hub.siriSample = true
            case "off": island.hub.siriSample = false
            default: island.hub.siriSample = nil
            }
        case "timer": island.hub.startTimer(parts.count > 1 ? Double(parts[1]) ?? 300 : 300)
        case "timer-cancel": island.hub.cancelTimer()
        case "timer-pause": island.hub.pauseResumeTimer()
        case "tray-scan":   // tray scan health (counts only)
            Task { @MainActor in
                let scan = await MenuBarService().scanItems(dividerID: nil, tucking: false, geometry: island.geometry)
                let text = scan.map { "items=\($0.items.count), complete=\($0.isComplete), canTuck=\($0.canTuck), retained=\($0.retainedIDs.count), invalidated=\($0.invalidatedIDs.count)" } ?? "no access"
                UserDefaults.standard.set(text, forKey: "LastTrayScan")
            }
        case "alert-sample":   // alert-sample:thermal|thermal-critical|memory|memory-critical|stuck|stuck-front
            if parts.last == "off" {   // dismiss only our own sample, never a real alert (Codex review r1 #12, r2 #8)
                if let sample = lastSampleAlert, island.machine.currentTransient == sample { island.send(.escape) }
                lastSampleAlert = nil
            } else if let event = Self.sampleAlert(parts.dropFirst().first ?? "") {
                lastSampleAlert = event
                island.showTransient(event)
            }
        case "caps-sample": island.showTransient(.capsLock(on: parts.last == "on"))
        case "space-sample":   // space-sample:<index>:<count>[:label]
            let index = parts.count > 1 ? Int(parts[1]) ?? 2 : 2, count = parts.count > 2 ? Int(parts[2]) ?? 4 : 4
            island.showTransient(.spaceSwitch(index: index, count: count, label: parts.count > 3 ? parts[3] : nil))
        case "focus-sample":   // focus-sample:on|off|clear
            island.hub.focusSample = parts.last == "clear" ? nil : parts.last == "on"
        case "render-drop":   // off-screen: ~/Library/Caches/NotchIsland/render-drop-<n>.png (sample actions only)
            renderDrop()
        case "render-onboarding":   // off-screen: ~/Library/Caches/NotchIsland/render-onboarding-<n>.png; :fresh = new-Mac look
            OnboardingView.renderFresh = parts.dropFirst().first == "fresh"
            defer { OnboardingView.renderFresh = false }
            renderOnboarding()
        case "render-tour":   // runs the live tour and renders each step off-screen: render-tour-<n>.png
            renderTour()
        case "render-settings":   // off-screen: ~/Library/Caches/NotchIsland/render-settings-<section>.png (render-settings:popups)
            renderSettings(section: SettingsSection(rawValue: parts.dropFirst().first ?? "") ?? .layout)
        case "menubar-frames":   // positions only, no app names: LastMenuBarFrames
            let pill = island.hub.islands.first { $0.geometry.isFloating }?.geometry
            let g = pill ?? NotchGeometry(floatingOn: NSScreen.screens[0].frame, menuBarInset: 24)
            let tucking = island.hub.notchedIsland?.tray.tucking
            Task.detached {
                let scanner = MenuBarScanner()
                let snap = await scanner.scan(geometry: g)
                let screens = await MainActor.run { NSScreen.screens.map { "\(Int($0.frame.minX))..\(Int($0.frame.maxX)) y\(Int($0.frame.minY))..\(Int($0.frame.maxY)) vis\(Int($0.visibleFrame.maxY))" } }
                let frames = await MainActor.run { NSScreen.screens.map(\.frame) }
                let status = snap.flatMap { ExternalMenuBar.statusItemsMinX($0.items, target: g.screenFrame, screens: frames) }
                let menus = ExternalMenuBar.menusMaxX(snap?.appMenusMaxX, target: g.screenFrame, screens: frames)
                let room = "estimate: statusMinX=\(status.map { Int($0) } ?? -1) menusMaxX=\(menus.map { Int($0) } ?? -1) mid=\(Int(g.screenFrame.midX)) fits=\(ExternalMenuBar.fitsInBar(statusMinX: status, menusMaxX: menus, screen: g.screenFrame)) tucking=\(String(describing: tucking)); "
                let items = (snap?.items ?? []).map { "\(Int($0.frame.minX))..\(Int($0.frame.maxX))@y\(Int($0.frame.minY))" }.sorted()
                let text = "screens=\(screens) pill=\(pill.map { "\(Int($0.notchRect.minX))..\(Int($0.notchRect.maxX)) y\(Int($0.notchRect.minY))..\(Int($0.notchRect.maxY))" } ?? "none") menusMaxX=\(String(describing: snap?.appMenusMaxX)) complete=\(String(describing: snap?.isComplete)) items=\(items)"
                UserDefaults.standard.set(room + text, forKey: "LastMenuBarFrames")
            }
        case "render-pill":   // the live external pill's own view, drawn off-screen (no screen capture): render-pill.png
            guard let pill = island.hub.islands.first(where: { $0.geometry.isFloating }),
                  let view = pill.panel.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland")
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("render-pill.png"))
            UserDefaults.standard.set("panel=\(pill.panel.frame) pill=\(pill.geometry.notchRect) style=\(pill.machine.compactStyle) presentation=\(pill.presentation) crowded=\(pill.pillCrowded) alpha=\(pill.panel.alphaValue) ignoresMouse=\(pill.panel.ignoresMouseEvents)", forKey: "LastPillRender")
        case "tuck":   // tuck:on|off, for checking the divider on this macOS
            guard let tray = island.hub.notchedIsland?.tray else { return }
            if parts.last == "on" { tray.setTucking(true) } else { tray.showTuckedIcons() }
        case "diagnostics-report":   // the Copy Diagnostics text, without touching the clipboard: LastDiagnosticsReport
            UserDefaults.standard.set(DiagnosticsReport.make(hub: island.hub, settings: settings.value), forKey: "LastDiagnosticsReport")
        case "render-external":   // the external display pill in a mock menu bar: render-external.png
            renderExternalPill()
        case "render-accent":   // volume and brightness with the current accent: render-accent-<n>.png
            renderAlerts(prefix: "render-accent", only: [("volume", .volume(level: 0.62, muted: false)), ("brightness", .brightness(level: 0.4))])
        case "render-alerts":   // off-screen: ~/Library/Caches/NotchIsland/render-alerts-<n>.png
            renderAlerts()
        case "render-notifications":   // off-screen, made-up text: ~/Library/Caches/NotchIsland/render-notifications-<n>.png
            let message = MirroredNotification(id: "1", app: "Messages", bundleID: "com.apple.MobileSMS",
                title: "Sample Contact", body: "Are we still on for 7? I booked the table by the window.")
            let reply = MirroredNotification(id: "5", app: "Messages", bundleID: "com.apple.MobileSMS",
                title: "Sample Contact", body: "I’m on my way.")
            renderAlerts(prefix: "render-notifications", only: [
                ("message", .appNotification(message)),
                ("app-only", .appNotification(MirroredNotification(id: "2", app: "Reminders", bundleID: "com.apple.reminders",
                    title: "", body: "Water the plants"))),
                ("call", .appNotification(MirroredNotification(id: "3", app: "FaceTime", bundleID: "com.apple.FaceTime",
                    title: "Sample Contact", body: "FaceTime Video", actions: ["Decline", "Accept"]))),
                ("unknown-app", .appNotification(MirroredNotification(id: "4", app: "Some Long App Name", title: "A rather long title that will not fit",
                    body: "And a body that goes on for quite a while so it has to be cut off somewhere"))),
                ("grouped", .appNotification(message.grouping(reply, keepCurrent: false) ?? reply)),
            ])
        case "transient":   // e.g. transient:volume:0.6, transient:charging, transient:bluetooth …
            let v = parts.count > 2 ? Double(parts[2]) ?? 0.6 : 0.6
            let event: TransientEvent? = switch parts.dropFirst().first {
            case "volume": .volume(level: v, muted: false)
            case "mute": .volume(level: v, muted: true)
            case "brightness": .brightness(level: v)
            case "charging": .charging(isCharging: true, percent: 82)
            case "battery": .charging(isCharging: false, percent: 64)
            case "low": .lowBattery(percent: 10)
            case "bluetooth": .bluetoothConnected(name: "AirPods Pro", symbol: "airpods.pro", batteryPercent: 85)
            case "copied": .copied(sequence: Int(Date().timeIntervalSince1970))
            case "input": .inputSource(name: "Pinyin – Simplified", shortName: "拼")
            case "done": .timerFinished(label: "5 min")
            case "full": .fullyCharged(percent: 100)
            case "hold": .notCharging(percent: 80)
            default: nil
            }
            if let event { island.showTransient(event) }
        case "chin-on": island.previewChin = true
        case "chin-off": island.previewChin = false
        case "clipboard-sample": island.hub.clipboard.addSample()
        case "clipboard-clear": island.hub.clipboard.clearSamples()
        case "activity":
            if parts.count == 4 {
                var components = URLComponents(string: "notchisland://activity")!
                components.queryItems = [URLQueryItem(name: "id", value: parts[1]), URLQueryItem(name: "title", value: "Sample activity"),
                                         URLQueryItem(name: "state", value: parts[2]), URLQueryItem(name: "progress", value: parts[3])]
                if let url = components.url { island.hub.activityAPI.handle(url) }
            }
        case "screenshot-sample": island.hub.screenshots.addSample()
        case "notification-sample":   // a made-up message, for screenshots of the mirrored pop-up
            island.showTransient(.appNotification(MirroredNotification(id: UUID().uuidString, app: "Messages",
                bundleID: "com.apple.MobileSMS", title: "Sample Contact", body: "Are we still on for 7? I booked the table.")))
        case "call-sample":
            island.showTransient(.appNotification(MirroredNotification(id: UUID().uuidString, app: "FaceTime",
                bundleID: "com.apple.FaceTime", title: "Sample Contact", body: "FaceTime Audio", actions: ["Decline", "Accept"])))
        case "hide-banners":   // hide-banners:on | :off — Settings → Notifications → Hide the macOS banner
            island.hub.settingsStore?.value.hideSystemBanners = parts.dropFirst().first == "on"
        case "mirror":   // mirror:on | mirror:off — the Settings switch
            island.hub.settingsStore?.value.setPopup(.notification, enabled: parts.dropFirst().first == "on")
        case "notification-trace":   // notification-trace:on | :dump (structure only, no text)
            let m = island.hub.notificationMirror
            if parts.dropFirst().first == "on" { m.tracing = true }
            else {
                let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("NotchIsland/notification-trace.txt")
                try? m.shapes.joined(separator: "\n\n=====\n").write(to: url, atomically: true, encoding: .utf8)
            }
        case "notification-state":
            let m = island.hub.notificationMirror
            UserDefaults.standard.set("running=\(m.isRunning) enabled=\(island.hub.settings.shows(.notification)) lastScanUs=\(m.lastScanMicroseconds) onScreen=\(m.lastFound) reported=\(m.reportedCount) hides=\(m.hidesBanners) closed=\(m.closedCount) closeUs=\(m.lastCloseMicroseconds) skip=\(m.lastCloseSkip.replacingOccurrences(of: " ", with: "_")) axErr=\(m.lastChildError) actions=\(m.lastBannerActions.joined(separator: "|"))",
                                      forKey: "LastNotificationState")
        case "meeting-sample":
            island.showTransient(.meetingStarting(CalendarEventInfo(id: "sample", title: "Sample meeting",
                start: .now.addingTimeInterval(120), end: .now.addingTimeInterval(1800),
                calendarColor: RGB(r: 0.3, g: 0.8, b: 0.4), joinURL: URL(string: "https://zoom.us/j/1234567890"))))
        case "tab": if let t = parts.dropFirst().first.flatMap(ExpandedTab.init(rawValue:)) { island.openTab(t) }
        case "swipe":   // swipe <dx> <dy> [screenshots|files]: a simulated two-finger swipe through the real routing
            guard parts.count >= 3, let dx = Double(parts[1]), let dy = Double(parts[2]) else { break }
            let size = island.panel.frame.size
            var at = CGPoint(x: size.width / 2, y: size.height - 150)   // middle of the open card's content
            if parts.count >= 4, let point = island.scrollRegions.center(tab: .shelf, id: parts[3]) { at = point }
            let steps = 8
            var taken = [island.routeScroll(dx: 0, dy: 0, phase: .began, location: at, onIsland: true)]
            for _ in 0..<steps {
                taken.append(island.routeScroll(dx: dx / Double(steps), dy: dy / Double(steps), phase: .changed, location: at, onIsland: true))
            }
            taken.append(island.routeScroll(dx: 0, dy: 0, phase: .ended, location: at, onIsland: true))
            let axis = island.scrollRegions.axis(island.presentation, location: at, window: island.panel)
            let target = parts.count >= 4 ? (island.scrollRegions.center(tab: .shelf, id: parts[3]) == nil ? " (\(parts[3]) not found)" : "") : ""
            UserDefaults.standard.set("\(taken.contains(true) ? "island" : "content") axis=\(axis.map { "\($0)" } ?? "none")\(target)",
                                      forKey: "LastSwipeOwner")
        case "swipe-state":   // tab and card height, to compare a swiped tab with a clicked one
            UserDefaults.standard.set("\(island.presentation) height=\(Int(island.machine.expandedHeight))", forKey: "LastSwipeState")
        case "backdrop-on": showBackdrop(true, white: 0.55)
        case "backdrop-off": showBackdrop(false)
        default: NSLog("NotchIsland debug: unknown command \(command)")
        }
    }

    private func stopIdleCheck() {
        idleCheck?.cancel()
        idleCheck = nil
        if island.hub.hidesNowPlayingForIdleCheck { island.hub.hidesNowPlayingForIdleCheck = false }
    }

    /// One signposted interval, counted at the state machine after each real open and close.
    private func startAnimationCheck(_ cycles: Int) {
        guard benchmark == nil, !island.machine.isFullScreen else { return }
        stopIdleCheck()
        benchmark = Task { @MainActor in
            island.isMeasuringAnimation = true
            defer {
                island.isMeasuringAnimation = false
                island.updateMouseHandling()
                benchmark = nil
            }
            let log = OSLog(subsystem: "dev.notchisland.app", category: .pointsOfInterest)
            let id = OSSignpostID(log: log)
            let sample = island.hub.sampleNowPlaying
            let style = island.compactOverride
            let tab = island.machine.lastTab
            defer {
                island.close()
                island.send(.selectTab(tab))
                island.compactOverride = style
                island.hub.sampleNowPlaying = sample
            }
            island.send(.escape)
            island.close()
            run("sample-track")
            run("wings:40:40")
            island.send(.selectTab(.now))
            do { try await Task.sleep(for: .seconds(0.8)) } catch { return }
            var count = 0
            os_signpost(.begin, log: log, name: "Island animation check", signpostID: id)
            for cycle in 0..<cycles {
                guard island.presentation == .compact else { break }
                island.togglePinned()
                guard island.presentation == .expanded(.pinned, .now) else { break }
                // Every fifth open reverses in flight. Other transitions have time to settle.
                do { try await Task.sleep(for: .milliseconds(cycle.isMultiple(of: 5) ? 150 : 550)) } catch { break }
                guard island.presentation == .expanded(.pinned, .now) else { break }
                island.togglePinned()
                do { try await Task.sleep(for: .milliseconds(550)) } catch { break }
                guard island.presentation == .compact else { break }
                count += 1
            }
            os_signpost(.end, log: log, name: "Island animation check", signpostID: id, "cycles=%d", count)
            UserDefaults.standard.set(count, forKey: "LastAnimationCheckCycles")
        }
    }

    /// The floating pill's real layout on a mock 900 pt wide display, light and dark menu bars, idle and compact.
    private func renderExternalPill() {
        let screen = CGRect(x: 0, y: 0, width: 900, height: 140)
        let g = NotchGeometry(floatingOn: screen, menuBarInset: 24)
        func strip(_ state: IslandPresentation, dark: Bool) -> some View {
            let spec = IslandLayout.spec(for: state, geometry: g, compactStyle: .wings(leading: 50, trailing: 50))
            let f = spec.frame
            return ZStack(alignment: .topLeading) {
                LinearGradient(colors: dark ? [Color(white: 0.18), Color(white: 0.3)] : [Color(red: 0.55, green: 0.7, blue: 0.85), Color(red: 0.8, green: 0.85, blue: 0.9)],
                               startPoint: .top, endPoint: .bottom)
                Rectangle().fill(dark ? Color(white: 0.12).opacity(0.85) : Color.white.opacity(0.7)).frame(height: 24)
                HStack(spacing: 14) {   // placeholder menus and status items, no real text
                    ForEach([18, 50, 34, 40, 46], id: \.self) { w in Capsule().fill((dark ? Color.white : Color.black).opacity(0.35)).frame(width: CGFloat(w), height: 7) }
                    Spacer()
                    ForEach([16, 16, 30, 70], id: \.self) { w in Capsule().fill((dark ? Color.white : Color.black).opacity(0.35)).frame(width: CGFloat(w), height: 7) }
                }.padding(.horizontal, 14).frame(height: 24)
                IslandSilhouette(bottomRadius: spec.bottomRadius, earRadius: spec.earRadius, isFloating: true)
                    .fill(.black)
                    .frame(width: f.width, height: f.height)
                    .offset(x: f.minX - screen.minX, y: screen.maxY - f.maxY)
            }
            .frame(width: screen.width, height: 60, alignment: .top).clipped()
        }
        let view = VStack(spacing: 10) {
            strip(.idle, dark: false); strip(.compact, dark: false); strip(.idle, dark: true); strip(.compact, dark: true)
        }.padding(10).background(Color.gray.opacity(0.2))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? png.write(to: dir.appendingPathComponent("render-external.png"))
    }

    /// A plain window just under the menu bar, so screenshots show the island but none of the user's windows.
    /// A generated gradient "album cover" (no real artwork leaves the machine).
    /// Renders the M8 views with sample data through ImageRenderer, so QA does not need a lit screen.
    private func renderSettings(section: SettingsSection) {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: SettingsWindow.size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let router = SettingsRouter()
        router.navigate(to: section)
        window.contentView = NSHostingView(rootView: SettingsView(store: settings, hub: island.hub, router: router))
        guard let view = window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("render-settings-\(section.rawValue).png"))
            window.close()
        }
    }

    private func renderOnboarding() {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for page in OnboardingView.Page.allCases {
            let window = OnboardingWindow.makeWindow(OnboardingView(store: settings, hub: island.hub, page: page) {})
            window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
            guard let view = window.contentView else { continue }
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("render-onboarding-\(page.rawValue).png"))
            window.close()
        }
    }

    private func renderTour() {
        NotificationCenter.default.post(name: .notchIslandStartTour, object: nil)
        Task { @MainActor [weak self] in
            guard let self, let tour = IslandTour.active, tour.isRunning else { return }
            let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var states: [String] = []
            for i in 0..<tour.debugStepCount {
                try? await Task.sleep(for: .seconds(1.3))
                guard tour.isRunning, let panel = tour.debugPanel, let tourView = panel.contentView,
                      let islandView = self.island.panel.contentView else { break }
                let frame = panel.frame
                let image = NSImage(size: frame.size)
                image.lockFocus()
                NSColor(white: 0.82, alpha: 1).setFill()
                CGRect(origin: .zero, size: frame.size).fill()
                for (view, origin) in [(islandView, self.island.panel.frame.origin), (tourView, frame.origin)] {
                    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    rep.draw(in: CGRect(x: origin.x - frame.minX, y: origin.y - frame.minY, width: view.bounds.width, height: view.bounds.height),
                             from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
                image.unlockFocus()
                if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: dir.appendingPathComponent("render-tour-\(i).png"))
                }
                states.append("\(i):\(self.island.presentation) spec=\(self.island.spec.frame.integral) panel=\(frame.integral) islandPanel=\(self.island.panel.frame) host=\(islandView.frame) flipped=\(islandView.isFlipped) screen=\(self.island.panel.screen?.frame ?? .zero) notch=\(self.island.geometry.notchRect)")
                if i < tour.debugStepCount - 1 { tour.debugNext() }
            }
            UserDefaults.standard.set(states.joined(separator: " | "), forKey: "LastTourState")
            tour.end()
        }
    }

    private func renderSimple() {
        let hub = island.hub
        let saved = hub.todayEvents
        let now = Date()
        hub.todayEvents = [
            CalendarEventInfo(id: "s1", title: "Design Review", start: now.addingTimeInterval(1800), end: now.addingTimeInterval(5400),
                              calendarColor: RGB(r: 1, g: 0.42, b: 0.4)),
            CalendarEventInfo(id: "s2", title: "Engineering Sync", start: now.addingTimeInterval(9000), end: now.addingTimeInterval(12600),
                              calendarColor: RGB(r: 0.35, g: 0.6, b: 1)),
        ]
        hub.deviceBatteries.injectSample(true)
        hub.systemStats.injectSample(true)
        // Never the user's real song: the sample track stands in unless one was already set.
        let savedTrack = hub.sampleNowPlaying
        if savedTrack == nil {
            hub.sampleNowPlaying = NowPlayingInfo(title: "Midnight City", artist: "Sample Artist", album: "Sample",
                duration: 243, elapsed: 61, elapsedTimestamp: .now, isPlaying: true, bundleID: "com.apple.Music",
                artwork: DebugBridge.sampleArtwork, artworkTint: RGB(r: 0.55, g: 0.35, b: 0.95))
        }
        defer {
            hub.todayEvents = saved; hub.deviceBatteries.injectSample(false); hub.systemStats.injectSample(false)
            hub.sampleNowPlaying = savedTrack
        }
        let notch = island.geometry.notchRect.width
        let pairs: [(SimpleWidget, SimpleWidget)] = [(.calendar, .agents), (.timer, .battery), (.system, .calendar)]
        func save(_ view: some View, _ name: String) {
            let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark).environment(\.islandAccent, IslandAccentStyle(rgb: hub.accentRGB)))
            renderer.scale = 2
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
            let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? png.write(to: dir.appendingPathComponent(name))
        }
        for (i, pair) in pairs.enumerated() {
            save(SimpleLayoutView(controller: island, topOverride: pair.0, bottomOverride: pair.1)
                    .frame(width: 480).padding(.vertical, 14)
                    .background(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28).fill(.black))
                    .padding(20).background(Color(white: 0.82)), "render-simple-\(i + 1).png")
        }
        let geometry = island.geometry
        let target = IslandLayout.spec(for: .transient(.bluetooth), geometry: geometry, compactStyle: .chin)
        let wing = IslandLayout.bluetoothWingWidth(for: geometry)
        let samples: [(String, String, Int?)] = [
            ("AirPods Pro", "airpods.pro", 82),
            ("AirPods Max", "airpodsmax", 13),
            ("Headphones", "headphones", nil),
        ]
        let frames = VStack(spacing: 10) {
            ForEach(samples.indices, id: \.self) { index in
                let (name, symbol, battery) = samples[index]
                DeviceConnectedView(name: name, symbol: symbol, batteryPercent: battery,
                                    notchWidth: notch, wingWidth: wing, animates: false)
                    .frame(width: target.frame.width, height: target.frame.height)
                    .background(Capsule().fill(.black))
            }
        }
        .padding(20).background(Color(white: 0.82))
        save(frames, "render-simple-airpods.png")
    }

    private func renderPersonal() {
        let notch = island.geometry.notchRect.width
        func wing(_ w: CGFloat, _ l: WingItem, _ t: WingItem, battery: Int? = 84) -> some View {
            IdleWingsCompactView(content: .items(leading: l, trailing: t), battery: battery,
                                 style: .wings(leading: w, trailing: w), notchWidth: notch)
                .frame(width: notch + 2 * w, height: 32).background(Capsule().fill(.black))
        }
        let tiles = [ShortcutTile(name: "Lights Off", symbol: "lightbulb.fill"), ShortcutTile(name: "Focus Music", symbol: "music.note"),
                     ShortcutTile(name: "Send ETA", symbol: "car.fill")]
        let view = VStack(alignment: .leading, spacing: 10) {
            wing(28.5, .date, .time)
            wing(28.5, .time, .battery)
            wing(36, .time, .battery, battery: 8)
            wing(44, .date, .time)
            wing(44, .none, .time)
            wing(67.5, .date, .battery)
            ShortcutTilesRow(tiles: tiles) { _ in true }
                .frame(width: 420).padding(10).background(RoundedRectangle(cornerRadius: 20).fill(.black))
        }
        .padding(20)
        .background(Color(white: 0.85))
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view.environment(\.islandAccent, IslandAccentStyle(rgb: island.hub.accentRGB)))
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? png.write(to: dir.appendingPathComponent("render-personal.png"))
    }

    private func renderNarrow() {
        let now = Date()
        let agent = AgentSession(id: "claude:qa", kind: .claude, project: "notch-island", state: .working,
                                 startedAt: now.addingTimeInterval(-60), updatedAt: now)
        let timer = TimerInfo(endDate: now.addingTimeInterval(12 * 60 + 34), totalDuration: 1500)
        let event = CalendarEventInfo(id: "qa", title: "Design Review", start: now.addingTimeInterval(9 * 60),
                                      end: now.addingTimeInterval(40 * 60), calendarColor: RGB(r: 0.3, g: 0.6, b: 1))
        let notch = island.geometry.notchRect.width
        func row(_ w: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
            HStack(spacing: 8) {
                Text("\(Int(w))").font(.caption.monospacedDigit()).foregroundStyle(.gray).frame(width: 22)
                content().frame(width: notch + 2 * w, height: 32).background(Capsule().fill(.black))
            }
        }
        let view = VStack(alignment: .leading, spacing: 10) {
            ForEach([26, 34] as [CGFloat], id: \.self) { w in
                row(w) { AgentCompactView(session: agent, style: .wings(leading: w, trailing: w), notchWidth: notch) { EmptyView() } }
            }
            // Now Playing with privacy dots at the narrowest wings the layout allows for one and two dots.
            let track = NowPlayingInfo(title: "QA", artist: "QA", isPlaying: true, artworkTint: RGB(r: 1, g: 0.5, b: 0.3))
            let mic = PrivacyUsage(microphoneInUseUnattributed: true)
            let both = PrivacyUsage(microphoneInUseUnattributed: true, cameraOn: true)
            ForEach([(28, mic), (37, both), (44, both)] as [(CGFloat, PrivacyUsage)], id: \.0) { w, usage in
                row(w) {
                    ConnectionMorphView(info: track, device: nil, compactLeading: w, compactTrailing: w,
                                        bluetoothWing: IslandLayout.bluetoothWingWidth, notchWidth: notch, privacy: usage)
                }
            }
            ForEach([32, 36] as [CGFloat], id: \.self) { w in
                row(w + 4) { TimerCompactView(info: timer, style: .wings(leading: w, trailing: w), notchWidth: notch) }
                row(w) { EventCompactView(info: event, style: .wings(leading: w, trailing: w), notchWidth: notch) }
            }
        }
        .padding(20)
        .background(Color(white: 0.85))
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view.environment(\.islandAccent, IslandAccentStyle(rgb: island.hub.accentRGB)))
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? png.write(to: dir.appendingPathComponent("render-narrow.png"))
    }

    private func renderM8() {
        // Isolated fixtures: never reads or changes the live agent board (it may hold real projects).
        let now = Date()
        let sessions = [
            AgentSession(id: "claude:qa1", kind: .claude, project: "notch-island", state: .needsInput, detail: "Needs permission",
                         startedAt: now.addingTimeInterval(-95), updatedAt: now),
            AgentSession(id: "codex:qa2", kind: .codex, project: "api", state: .working,
                         startedAt: now.addingTimeInterval(-720), updatedAt: now.addingTimeInterval(-5)),
            AgentSession(id: "claude:qa3", kind: .claude, project: "site", state: .done,
                         startedAt: now.addingTimeInterval(-300), updatedAt: now.addingTimeInterval(-48), finishedAt: now.addingTimeInterval(-48)),
        ]
        let finished = sessions[2]
        let stats = SystemStatsService()
        stats.injectSample(true)
        let notch = island.geometry.notchRect.width
        let view = VStack(alignment: .leading, spacing: 18) {
            ForEach(sessions) { s in
                HStack(spacing: 0) {
                    AgentCompactView(session: s, style: .wings(leading: 38.5, trailing: 38.5), notchWidth: notch) { EmptyView() }
                        .frame(width: notch + 77, height: 32)
                        .background(Capsule().fill(.black))
                }
                .frame(maxWidth: .infinity)
            }
            AgentGroupCard(sessions: sessions, expandFinished: .constant(false), onOpen: { _ in }, onDismiss: { _ in })
            SystemStatsStrip(service: stats)
            AgentFinishedRow(session: finished, compact: false, iconSlotWidth: 26)
        }
        .padding(22)
        .frame(width: 480)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.black))
        .padding(20)
        .background(Color(white: 0.16))
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view.environment(\.islandAccent, IslandAccentStyle(rgb: island.hub.accentRGB)))
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? png.write(to: dir.appendingPathComponent("render-m8.png"))
    }

    /// The Siri listening glow frozen at three moments, around the bare notch and the compact island, on a light
    /// and a dark page. The dashed line marks where Siri's own orb begins (about 40 pt below the notch).
    /// Sample alerts only (Safari stands in for any app; nothing real is measured or quit).
    static func sampleAlert(_ name: String) -> TransientEvent? {
        let safari = AlertApp(bundleID: "com.apple.Safari", name: "Safari", pid: 0)
        let front = AlertApp(bundleID: "com.apple.Safari", name: "Safari", pid: 0, isFrontmost: true)
        let alert: SystemAlert? = switch name {
        case "thermal": .thermal(.serious, topApp: nil)
        case "thermal-app": .thermal(.serious, topApp: safari)
        case "thermal-critical": .thermal(.critical, topApp: safari)
        case "memory": .memory(.warning, topApp: safari)
        case "memory-critical": .memory(.critical, topApp: nil)
        case "memory-front": .memory(.warning, topApp: front)
        case "stuck": .stuckApp(safari, cpuPercent: 104)
        case "stuck-long": .stuckApp(AlertApp(bundleID: "com.apple.Safari", name: "Safari Technology Preview Helper", pid: 0), cpuPercent: 312)
        default: nil
        }
        return alert.map(TransientEvent.systemAlert)
    }

    /// Every M9a pop-up, as the island and as the 28 pt banner, on light and dark pages (sample data only).
    private func renderDrop() {
        let actions: [DropAction] = [DropAction(.shelf), DropAction(.airDrop), DropAction(.moveTo(folder: "/Users/example/Downloads")),
                                     DropAction(.copyTo(folder: "/Users/example/Desktop")), DropAction(.zip), DropAction(.imageConvert(.web1600)),
                                     DropAction(.extractText), DropAction(.combinePDF), DropAction(.share), DropAction(.trash)]
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (index, hover) in [nil, 0, 2, 9].enumerated() {
            let layout = DropGridLayout(count: actions.count)
            let view = ZStack(alignment: .top) {
                Color(white: 0.55)
                DropGridView(actions: actions, hover: hover, count: 3, reduceMotion: false, animateIn: false)
                    .background(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28, style: .continuous).fill(.black))
            }
            .frame(width: DropGridLayout.width + 80, height: layout.height + 30)
            let renderer = ImageRenderer(content: view.environment(\.islandAccent, IslandAccentStyle(rgb: island.hub.accentRGB)))
            renderer.scale = 2
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: dir.appendingPathComponent("render-drop-\(index + 1).png"))
        }
        // The rename sheet with sample names (no real files are read).
        let names = ["IMG_4821.HEIC", "IMG_4822.HEIC", "Quarterly report.pdf", "notes.md", "logo.png", "draft.txt", "budget.xlsx"]
        let items = names.map { ShelfItem(kind: .file, displayName: $0, url: URL(fileURLWithPath: "/Users/example/Desktop/" + $0)) }
        let request = RenameSheetRequest(items: items, folder: nil)
        let height = DropActionInterface.rename(request).height(notch: 32)
        let sheet = ZStack(alignment: .top) {
            Color(white: 0.55)
            RenameDropSheet(controller: island, request: request)
                .frame(width: DropGridLayout.width, height: height, alignment: .top)
                .background(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28, style: .continuous).fill(.black))
        }
        .frame(width: DropGridLayout.width + 80, height: height + 30)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 2
        if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent("render-rename.png"))
        }
    }

    private func renderAlerts(prefix: String = "render-alerts", only: [(String, TransientEvent)]? = nil) {
        let events: [(String, TransientEvent)] = only ?? ["thermal", "thermal-app", "thermal-critical", "memory", "memory-critical",
                                                  "memory-front", "stuck", "stuck-long"].compactMap { name in Self.sampleAlert(name).map { (name, $0) } }
            + [("caps-on", .capsLock(on: true)), ("caps-off", .capsLock(on: false)),
               ("space", .spaceSwitch(index: 2, count: 4, label: nil)), ("space-label", .spaceSwitch(index: 3, count: 4, label: "Coding")),
               ("space-many", .spaceSwitch(index: 11, count: 12, label: nil)),
               ("space-6", .spaceSwitch(index: 6, count: 6, label: nil)),
               ("space-long-label", .spaceSwitch(index: 2, count: 5, label: "Research")),
               ("didnt-quit", .notice(title: SystemAlertCopy.didNotQuit(AlertApp(bundleID: nil, name: "Safari Technology Preview", pid: 0)), symbol: "exclamationmark.triangle"))]
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (index, (name, event)) in events.enumerated() {
            let kind = event.kind
            let view = VStack(alignment: .leading, spacing: 10) {
                Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.gray)
                HStack(alignment: .top, spacing: 16) {
                    ForEach([Color.white, Color(white: 0.11)], id: \.self) { page in
                        ZStack(alignment: .top) {
                            page
                            TransientView(event: event)
                                .frame(width: kind.islandWidth, height: 32 + kind.extraHeight)
                                .background(UnevenRoundedRectangle(bottomLeadingRadius: kind.bottomRadius, bottomTrailingRadius: kind.bottomRadius, style: .continuous).fill(.black))
                        }
                        .frame(width: 460, height: 100)
                    }
                }
                ZStack { Color.black; TransientBanner(event: event) }.frame(width: 500, height: 44)
            }
            .padding(14)
            .background(Color(white: 0.9))
            let renderer = ImageRenderer(content: view.environment(\.islandAccent, IslandAccentStyle(rgb: island.hub.accentRGB)))
            renderer.scale = 2
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: dir.appendingPathComponent("\(prefix)-\(index + 1).png"))
        }
    }

    private func renderSiri() {
        let notch = CGSize(width: 185, height: 32)
        // (title, page, width, bottom radius, ear radius, still, muted, floating)
        let scenarios: [(String, Color, CGFloat, CGFloat, CGFloat, Bool, Bool, Bool)] = [
            ("Bare notch · light page", .white, notch.width, 8, 4, false, false, false),
            ("Bare notch · dark page", Color(white: 0.11), notch.width, 8, 4, false, false, false),
            ("Compact island · light page", .white, 290, 12, 6, false, false, false),
            ("Compact island · dark page", Color(white: 0.11), 290, 12, 6, false, false, false),
            ("Compact island · microphone muted", .white, 290, 12, 6, false, true, false),
            ("Compact island · Reduce Motion", Color(white: 0.11), 290, 12, 6, true, false, false),
            ("Floating pill (display without a notch)", Color(white: 0.11), 290, 16, 0, false, false, true),
        ]
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (index, scenario) in scenarios.enumerated() {
            let (title, page, width, radius, ear, still, muted, floating) = scenario
            let bare = width == notch.width
            let fill = IslandSilhouette(bottomRadius: radius, earRadius: ear, minBodyWidth: notch.width, minHeight: notch.height,
                                        isFloating: floating)
            let shape = bare
                ? AnyShape(ContinuousNotchOutline(size: CGSize(width: notch.width + 4, height: notch.height + 2), bottomRadius: 12))
                : AnyShape(IslandSilhouette(bottomRadius: radius, earRadius: ear, minBodyWidth: notch.width, minHeight: notch.height,
                                            isFloating: floating, hardwareEdge: true))
            let dark = page != .white
            let view = VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(dark ? .white : .black)
                HStack(spacing: 16) {
                    ForEach([0.5, 1.4, 2.2], id: \.self) { t in
                        ZStack(alignment: .top) {
                            page
                            Rectangle().fill(dark ? Color(white: 0.2) : Color(white: 0.93)).frame(height: notch.height)
                            Rectangle().stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).fill(.gray)
                                .frame(height: 1).offset(y: notch.height + 40)
                            fill.fill(.black)
                                .background { SiriGlowLayer(part: .halo, shape: shape, active: true, muted: muted, edgeAnchored: !floating, reduceMotion: still, frozenTime: t) }
                                .overlay(alignment: .trailing) {   // compact island with something playing
                                    if width > notch.width {
                                        Capsule().fill(.white.opacity(0.8)).frame(width: 18, height: 10).padding(.trailing, 22)
                                    }
                                }
                                .overlay { SiriGlowLayer(part: .rim, shape: shape, active: true, muted: muted, edgeAnchored: !floating, reduceMotion: still, frozenTime: t) }
                                .frame(width: width + 2 * ear, height: notch.height)
                                .offset(y: floating ? notch.height + 6 : 0)
                        }
                        .frame(width: 360, height: 110)
                        .clipped()
                    }
                }
            }
            .padding(16)
            .background(Color(white: dark ? 0.05 : 0.85))
            let renderer = ImageRenderer(content: view.environment(\.islandAccent, IslandAccentStyle(rgb: island.hub.accentRGB)))
            renderer.scale = 2
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: dir.appendingPathComponent("render-siri-\(index + 1).png"))
        }
    }

    /// The Now tab as it lays out when several things happen at once, from sample data only (no
    /// real media, agents or apps). One PNG per scenario; the dashed line marks the scroll budget.
    private func renderBusy() {
        let now = Date()
        let track = NowPlayingInfo(title: "Midnight City", artist: "Sample Artist", album: "Sample",
            duration: 243, elapsed: 61, elapsedTimestamp: now, isPlaying: true, bundleID: "com.apple.Music",
            artwork: DebugBridge.sampleArtwork, artworkTint: RGB(r: 0.55, g: 0.35, b: 0.95))
        let mic = PrivacyUsage(microphoneApps: [CaptureApp(pid: 4242, bundleID: "com.example.call", name: "Sample Call")])
        func agent(_ id: String, _ kind: AgentKind, _ project: String, _ state: AgentState, started: TimeInterval,
                   finished: TimeInterval? = nil, detail: String? = nil) -> AgentSession {
            AgentSession(id: id, kind: kind, project: project, state: state, detail: detail,
                         startedAt: now.addingTimeInterval(-started), updatedAt: now.addingTimeInterval(-(finished ?? 1)),
                         finishedAt: finished.map { now.addingTimeInterval(-$0) })
        }
        let scenarios: [(PrivacyUsage, [AgentSession])] = [
            (.none, []),   // music alone: the full player
            (mic, [agent("c:1", .claude, "notch-island", .working, started: 190),
                   agent("c:2", .claude, "notch-island", .done, started: 300, finished: 208)]),   // the reported case
            (.none, [agent("c:3", .claude, "notch-island", .needsInput, started: 95, detail: "Needs permission"),
                     agent("x:1", .codex, "api", .working, started: 720),
                     agent("c:4", .claude, "site", .done, started: 400, finished: 48),
                     agent("x:2", .codex, "docs", .failed, started: 200, finished: 30)]),
            (mic, [agent("c:5", .claude, "notch-island", .needsInput, started: 95, detail: "Needs permission"),
                   agent("x:3", .codex, "api", .working, started: 720),
                   agent("c:6", .claude, "site", .working, started: 40),
                   agent("x:4", .codex, "docs", .working, started: 300)]),
            (.none, [agent("c:7", .claude, "notch-island", .working, started: 75)]),   // one other line: full player
            (.none, [agent("x:5", .codex, "api", .working, started: 260),
                     agent("c:8", .claude, "site", .failed, started: 140, finished: 12)]),   // a failed row
        ]
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var heights: [String] = []
        // Fixed controls and stats, so renders never show live state and always include the strip.
        let controls = [QuickControl.focus, .keepAwake, .muteMicrophone, .darkMode, .lockScreen]
            .map { QuickControlState(control: $0, isOn: false) }
        let stats = SystemStatsService()
        stats.injectSample(true)
        let batteries = DeviceBatteryService()
        batteries.injectSample(true)
        for (index, scenario) in scenarios.enumerated() {
            let tab = NowTabView(activities: [.nowPlaying(track)], showCalendarConnect: false, showTimerPresets: false,
                                 actions: NowTabActions(send: { _ in }, openApp: { _ in }, startTimer: { _ in }, cancelTimer: {}, join: { _ in },
                                                        openCalendar: {}, connectCalendar: {}, dismissCalendarConnect: {},
                                                        interacted: {}),
                                 controller: island, privacyUsage: scenario.0, canMutePrivacy: true,
                                 quickControlStates: controls, agentSessions: scenario.1, systemStats: stats,
                                 deviceBatteries: batteries)
                .frame(width: 436)
                .fixedSize(horizontal: false, vertical: true)
            let measure = ImageRenderer(content: tab)
            heights.append("\(index + 1):\(Int(measure.nsImage?.size.height ?? 0))")
            let view = tab
                .overlay(alignment: .topLeading) {
                    Rectangle().stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(.red.opacity(0.7))
                        .frame(width: 436, height: 1).offset(y: IslandController.expandedContentBudget)
                }
                .frame(minHeight: IslandController.expandedContentBudget + 1, alignment: .top)   // keeps the marker in frame
                .padding(22)
                .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.black))
                .padding(20)
                .background(Color(white: 0.16))
                .environment(\.colorScheme, ColorScheme.dark)
            let renderer = ImageRenderer(content: view.environment(\.islandAccent, IslandAccentStyle(rgb: island.hub.accentRGB)))
            renderer.scale = 2
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: dir.appendingPathComponent("render-busy-\(index + 1).png"))
        }
        UserDefaults.standard.set(heights.joined(separator: " "), forKey: "LastBusyRenderHeights")
    }

    static let sampleArtwork: Data? = {
        let img = NSImage(size: NSSize(width: 120, height: 120), flipped: false) { r in
            NSGradient(colors: [NSColor(calibratedRed: 0.95, green: 0.35, blue: 0.55, alpha: 1),
                                NSColor(calibratedRed: 0.35, green: 0.30, blue: 0.95, alpha: 1)])?.draw(in: r, angle: -45)
            return true
        }
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }()

    private func showBackdrop(_ on: Bool, white: CGFloat = 0.55) {
        backdrop?.orderOut(nil); backdrop = nil
        guard on, let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) else { return }
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) - 1)
        w.backgroundColor = NSColor(calibratedWhite: white, alpha: 1)
        w.ignoresMouseEvents = true
        w.collectionBehavior = [.canJoinAllSpaces, .stationary]
        w.orderFrontRegardless()
        backdrop = w
    }
}
