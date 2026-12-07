import AppKit
import ApplicationServices

/// Asking for Accessibility so it works on the first click, every time (testers on new Macs clicked Allow and saw
/// nothing). macOS shows its own prompt only the first time an app asks; after that the call does nothing. So the first
/// click asks, and if no prompt took over the screen within a second — or it was asked before — the app opens the exact
/// switch in System Settings instead.
@MainActor
enum PermissionRequests {
    private static let askedKey = "AskedAccessibility"
    static let accessibilityPane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    static func accessibility() {
        guard !AXIsProcessTrusted() else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: askedKey) else { NSWorkspace.shared.open(accessibilityPane); return }
        defaults.set(true, forKey: askedKey)
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            // The prompt is another process's window: while it shows, this app isn't active.
            if !AXIsProcessTrusted(), NSApp.isActive { NSWorkspace.shared.open(accessibilityPane) }
        }
    }

    /// Brings a window of ours back in front after the person flipped a switch in System Settings.
    static func bringBack(_ title: String) {
        guard let window = NSApp.windows.first(where: { $0.title == title && $0.isVisible }) else { return }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
