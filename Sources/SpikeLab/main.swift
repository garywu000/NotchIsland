import AppKit
import ApplicationServices
import Foundation
import IslandCore

// Milestone 0 spikes. Each command prints a verdict line starting with "VERDICT:".
// Usage: SpikeLab <geometry|nowplaying|menubar|keys|focus>

@MainActor func geometry() {
    guard let s = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }),
          let g = NotchGeometry(screenFrame: s.frame, leftAuxRect: s.auxiliaryTopLeftArea,
                                rightAuxRect: s.auxiliaryTopRightArea, safeAreaTop: s.safeAreaInsets.top)
    else { print("VERDICT: no notched screen"); return }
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
    nonisolated(unsafe) var keys: [String] = []
    getInfo(DispatchQueue.global()) { info in
        if let d = info as? [String: Any] { keys = d.keys.sorted() }
        done.signal()
    }
    _ = done.wait(timeout: .now() + 3)
    print("direct call keys (\(keys.count)): \(keys.prefix(8).joined(separator: ", "))")
    print(keys.isEmpty ? "VERDICT: direct MediaRemote returned nothing (blocked, or nothing playing)"
                       : "VERDICT: direct MediaRemote works")
}

// MARK: Spike B — menu bar status items via Accessibility
struct BarItem: Codable { let owner: String; let bundleID: String?; let title: String; let x: Double; let width: Double; let hiddenByNotch: Bool }

@MainActor func menuBar() {
    let trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    guard trusted else { print("VERDICT: needs Accessibility permission (prompted). Grant it, then run again."); return }
    guard let s = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }),
          let g = NotchGeometry(screenFrame: s.frame, leftAuxRect: s.auxiliaryTopLeftArea,
                                rightAuxRect: s.auxiliaryTopRightArea, safeAreaTop: s.safeAreaInsets.top)
    else { print("VERDICT: no notched screen"); return }
    let start = Date()
    var items: [BarItem] = []
    for app in NSWorkspace.shared.runningApplications {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.25)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, "AXExtrasMenuBar" as CFString, &bar) == .success, let bar else { continue }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success,
              let list = children as? [AXUIElement] else { continue }
        for el in list {
            var pos: CFTypeRef?, size: CFTypeRef?, title: CFTypeRef?, desc: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &pos)
            AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &size)
            AXUIElementCopyAttributeValue(el, kAXTitleAttribute as CFString, &title)
            AXUIElementCopyAttributeValue(el, kAXDescriptionAttribute as CFString, &desc)
            var p = CGPoint.zero, sz = CGSize.zero
            if let pos { AXValueGetValue(pos as! AXValue, .cgPoint, &p) }
            if let size { AXValueGetValue(size as! AXValue, .cgSize, &sz) }
            let frame = CGRect(x: p.x, y: g.notchRect.minY, width: sz.width, height: sz.height) // only x matters
            let name = (title as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (desc as? String) ?? "?"
            items.append(BarItem(owner: app.localizedName ?? "?", bundleID: app.bundleIdentifier, title: name,
                                 x: p.x, width: sz.width, hiddenByNotch: g.isHiddenByNotch(frame) || p.x < g.notchRect.minX && p.x > g.leftAuxRect.midX))
        }
    }
    items.sort { $0.x < $1.x }
    let ms = Int(Date().timeIntervalSince(start) * 1000)
    for i in items { print(String(format: "%7.1f w%5.1f %@ — %@ %@", i.x, i.width, i.owner, i.title, i.hiddenByNotch ? "<-- HIDDEN by notch" : "")) }
    let hidden = items.filter(\.hiddenByNotch).count
    print("VERDICT: \(items.count) status items via AX in \(ms) ms, \(hidden) hidden by the notch")
}

// MARK: Spike C — can we see (and swallow) volume/brightness keys before the system HUD?
func keys() {
    let mask = CGEventMask(1 << 14) // NX_SYSDEFINED (media keys)
    let cb: CGEventTapCallBack = { _, type, event, _ in
        if type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 {
            let code = (ns.data1 & 0xFFFF0000) >> 16, down = ((ns.data1 & 0xFF00) >> 8) == 0xA
            if down { print("media key \(code) (0=vol up, 1=vol down, 7=mute, 2/3=brightness)") }
        }
        return Unmanaged.passUnretained(event)
    }
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                      eventsOfInterest: mask, callback: cb, userInfo: nil)
    else { print("VERDICT: cannot create event tap — needs Accessibility/Input Monitoring"); return }
    let src = CFMachPortCreateRunLoopSource(nil, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
    print("Listening 15 s — press volume and brightness keys…")
    CFRunLoopRunInMode(.defaultMode, 15, false)
    print("VERDICT: event tap works; see which keys arrived above")
}

// MARK: Spike D — Focus state
func focus() {
    let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/DoNotDisturb/DB")
    for f in ["Assertions.json", "ModeConfigurations.json"] {
        let url = base.appendingPathComponent(f)
        do { let d = try Data(contentsOf: url); print("\(f): readable, \(d.count) bytes") }
        catch { print("\(f): \((error as NSError).localizedDescription)") }
    }
    print("VERDICT: see above — readable only with Full Disk Access")
}

setvbuf(stdout, nil, _IONBF, 0)
let cmd = CommandLine.arguments.dropFirst().first ?? "geometry"
MainActor.assumeIsolated {
    switch cmd {
    case "geometry": geometry()
    case "nowplaying": nowPlayingDirect()
    case "menubar": menuBar()
    case "keys": keys()
    case "focus": focus()
    default: print("usage: SpikeLab <geometry|nowplaying|menubar|keys|focus>")
    }
}
