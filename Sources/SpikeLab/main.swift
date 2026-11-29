import AppKit
import ApplicationServices
import Foundation
import IslandCore
import Synchronization

// Milestone 0 spikes. Each command prints a verdict line starting with "VERDICT:".
// Usage: SpikeLab <geometry|nowplaying|menubar|menubar-press <owner>|keys|keys-swallow|focus|tap-probe|audio-meter|audio-privacy>

@MainActor func notchedScreen() -> (NSScreen, NotchGeometry)? {
    for s in NSScreen.screens {
        if let g = NotchGeometry(screenFrame: s.frame, leftAuxRect: s.auxiliaryTopLeftArea,
                                 rightAuxRect: s.auxiliaryTopRightArea, safeAreaTop: s.safeAreaInsets.top) { return (s, g) }
    }
    return nil
}

@MainActor func geometry() {
    guard let (s, g) = notchedScreen() else { print("VERDICT: no notched screen"); return }
    print("screen \(s.frame) notch \(g.notchRect) maxFPS \(s.maximumFramesPerSecond)")
    print("VERDICT: geometry OK")
}

// MARK: Spike A — Now Playing directly through MediaRemote (expected to be blocked since macOS 15.4)
func nowPlayingDirect() {
    typealias GetInfo = @convention(c) (DispatchQueue, @escaping @convention(block) (CFDictionary?) -> Void) -> Void
    guard let h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW),
          let sym = dlsym(h, "MRMediaRemoteGetNowPlayingInfo")
    else { print("VERDICT: MediaRemote symbol not found"); return }
    let getInfo = unsafeBitCast(sym, to: GetInfo.self)
    let done = DispatchSemaphore(value: 0)
    let keys = Mutex<[String]?>(nil)
    getInfo(DispatchQueue.global()) { info in
        let k = (info as? [String: Any])?.keys.sorted() ?? []
        keys.withLock { $0 = k }
        done.signal()
    }
    guard done.wait(timeout: .now() + 3) == .success else { print("VERDICT: direct MediaRemote call timed out"); return }
    let result = keys.withLock { $0 } ?? []
    print("direct call keys (\(result.count)): \(result.prefix(8).joined(separator: ", "))")
    print(result.isEmpty ? "VERDICT: direct MediaRemote returned nothing (blocked, or nothing playing)"
                         : "VERDICT: direct MediaRemote works")
}

// MARK: Spike B — menu bar status items via Accessibility

/// Reads an AX attribute and checks its CoreFoundation type before casting.
func axValue(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
    return v
}
func axString(_ el: AXUIElement, _ attr: String) -> String? {
    guard let v = axValue(el, attr), CFGetTypeID(v) == CFStringGetTypeID() else { return nil }
    let s = v as! String
    return s.isEmpty ? nil : s
}
func axFrame(_ el: AXUIElement) -> (CGPoint, CGSize)? {
    guard let p = axValue(el, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
          let z = axValue(el, kAXSizeAttribute), CFGetTypeID(z) == AXValueGetTypeID() else { return nil }
    var pt = CGPoint.zero, sz = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(z as! AXValue, .cgSize, &sz) else { return nil }
    return (pt, sz)
}

struct BarItem { let owner: String; let title: String; let element: AXUIElement; let frame: CGRect?; let hiddenByNotch: Bool }

@MainActor func scanMenuBar() -> [BarItem]? {
    guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else {
        print("VERDICT: needs Accessibility permission (prompted). Grant it to \"NotchIslandSpikeLab\", then run again.")
        return nil
    }
    guard let (_, g) = notchedScreen(), let primaryHeight = NSScreen.screens.first?.frame.height else {
        print("VERDICT: no notched screen"); return nil
    }
    var items: [BarItem] = []
    for app in NSWorkspace.shared.runningApplications {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.25)
        guard let bar = axValue(ax, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let kids = axValue(bar as! AXUIElement, kAXChildrenAttribute), CFGetTypeID(kids) == CFArrayGetTypeID()
        else { continue }
        for case let el as AXUIElement in (kids as! [AnyObject]) where CFGetTypeID(el) == AXUIElementGetTypeID() {
            let frame = axFrame(el).map { NotchGeometry.appKitFrame(fromAX: $0.0, size: $0.1, primaryScreenHeight: primaryHeight) }
            let title = axString(el, kAXTitleAttribute) ?? axString(el, kAXDescriptionAttribute) ?? axString(el, kAXIdentifierAttribute) ?? "?"
            items.append(BarItem(owner: app.localizedName ?? "?", title: title, element: el, frame: frame,
                                 hiddenByNotch: frame.map(g.isHiddenByNotch) ?? false))
        }
    }
    return items.sorted { ($0.frame?.minX ?? -1) < ($1.frame?.minX ?? -1) }
}

@MainActor func menuBar() {
    let start = Date()
    guard let items = scanMenuBar() else { return }
    let ms = Int(Date().timeIntervalSince(start) * 1000)
    for i in items {
        let f = i.frame.map { String(format: "x %7.1f y %6.1f w %5.1f", $0.minX, $0.minY, $0.width) } ?? "frame unavailable"
        print("\(f)  \(i.owner) — \(i.title)\(i.hiddenByNotch ? "   <-- under the notch" : "")")
    }
    let noFrame = items.filter { $0.frame == nil }.count
    print("VERDICT: \(items.count) status items via AX in \(ms) ms; \(items.filter(\.hiddenByNotch).count) overlap the notch; \(noFrame) without a frame. Compare with what you see: items macOS hides may sit under the notch or have off-screen frames.")
}

/// Opt-in: presses the first status item whose owner or title contains `query` (opens its real menu).
@MainActor func menuBarPress(_ query: String) {
    guard let items = scanMenuBar() else { return }
    guard !query.isEmpty else { print("VERDICT: give an item, e.g. make spike-press ITEM=WeChat"); return }
    let matches = items.filter { $0.owner.localizedCaseInsensitiveContains(query) || $0.title.localizedCaseInsensitiveContains(query) }
    guard matches.count == 1, let item = matches.first else {
        print(matches.isEmpty ? "VERDICT: no status item matches \"\(query)\""
                              : "VERDICT: \(matches.count) items match \"\(query)\" — be more specific:")
        for m in matches { print("  \(m.owner) — \(m.title)") }
        return
    }
    let err = AXUIElementPerformAction(item.element, kAXPressAction as CFString)
    print("pressed \(item.owner) — \(item.title) (hidden by notch: \(item.hiddenByNotch)) → AXError \(err.rawValue)")
    print(err == .success ? "VERDICT: AXPress accepted — check on screen whether its menu opened (and where)"
                          : "VERDICT: AXPress failed (\(err.rawValue)); this item needs the reveal-and-click fallback")
}

// MARK: Spike C — media keys: can we see them, and can we swallow them before the system HUD?
let keyCount = Mutex(0)        // volume/brightness/mute presses seen
let swallowedCount = Mutex(0)  // of those, how many we swallowed
let swallow = Mutex(false)

func keys(swallowing: Bool) {
    swallow.withLock { $0 = swallowing }
    let mask = CGEventMask(1 << 14) // NX_SYSDEFINED (media keys)
    let cb: CGEventTapCallBack = { _, type, event, _ in
        guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }
        let code = (ns.data1 & 0xFFFF0000) >> 16, down = ((ns.data1 & 0xFF00) >> 8) == 0xA
        // 0 = volume up, 1 = volume down, 7 = mute, 2/3 = brightness up/down
        let isVolumeOrBrightness = [0, 1, 2, 3, 7].contains(code)
        guard isVolumeOrBrightness else { return Unmanaged.passUnretained(event) } // play/pause etc. ignored
        let swallowing = swallow.withLock { $0 }
        if down {
            keyCount.withLock { $0 += 1 }
            if swallowing { swallowedCount.withLock { $0 += 1 } }
            print("volume/brightness key \(code)\(swallowing ? " (swallowed)" : "")")
        }
        return swallowing ? nil : Unmanaged.passUnretained(event)
    }
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                      options: swallowing ? .defaultTap : .listenOnly,
                                      eventsOfInterest: mask, callback: cb, userInfo: nil)
    else { print("VERDICT: cannot create event tap — needs Accessibility/Input Monitoring"); return }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    print(swallowing ? "Swallowing volume/brightness keys for 10 s — press them; did the system HUD appear? Did the volume change?"
                     : "Listening 10 s — press volume and brightness keys…")
    CFRunLoopRunInMode(.defaultMode, 10, false)
    let n = keyCount.withLock { $0 }, swallowed = swallowedCount.withLock { $0 }
    if n == 0 { print("VERDICT: tap created but 0 volume/brightness keys received — not delivered without permission (or none pressed)") }
    else if swallowing { print("VERDICT: saw \(n) volume/brightness presses, swallowed \(swallowed). Suppression works only if the system HUD did NOT appear and the level did NOT change — note what you saw.") }
    else { print("VERDICT: saw \(n) volume/brightness presses — observation works") }
}

// MARK: Spike D — Focus state
func focus() {
    let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/DoNotDisturb/DB")
    var readable = 0
    for f in ["Assertions.json", "ModeConfigurations.json"] {
        do { let d = try Data(contentsOf: base.appendingPathComponent(f)); readable += 1; print("\(f): readable, \(d.count) bytes") }
        catch { print("\(f): \((error as NSError).localizedDescription)") }
    }
    print(readable == 2 ? "VERDICT: Focus database readable" : "VERDICT: Focus database not readable (needs Full Disk Access); other routes untested")
}

setvbuf(stdout, nil, _IONBF, 0)
let args = Array(CommandLine.arguments.dropFirst())
MainActor.assumeIsolated {
    switch args.first ?? "geometry" {
    case "geometry": geometry()
    case "nowplaying": nowPlayingDirect()
    case "menubar": menuBar()
    case "menubar-press": menuBarPress(args.dropFirst().first ?? "")
    case "keys": keys(swallowing: false)
    case "keys-swallow": keys(swallowing: true)
    case "focus": focus()
    case "tap-probe": audioProbe(Array(args.dropFirst()), meter: false)
    case "audio-meter": audioProbe(Array(args.dropFirst()), meter: true)
    case "audio-privacy": audioPrivacyProbe(Array(args.dropFirst()))
    case "island":   // debug channel to a running NotchIsland (needs DebugCommands enabled)
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("dev.notchisland.debug"), object: args.dropFirst().first ?? "", userInfo: nil, deliverImmediately: true)
    default: print("usage: SpikeLab <geometry|nowplaying|menubar|menubar-press <owner>|keys|keys-swallow|focus|tap-probe|audio-meter|audio-privacy>")
    }
}
