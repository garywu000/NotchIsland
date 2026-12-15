import AppKit
import ApplicationServices
import IslandCore
import IslandPlatform

/// Settings → About → "Copy Diagnostics": a plain-text report for friend bug reports (1.0 checklist).
/// Only the app's own state: versions, displays, permissions, settings and island layout. Never notification
/// text, song titles, clipboard items, calendar events, file names or anything else the user reads in the island.
@MainActor
enum DiagnosticsReport {
    static func make(hub: ActivityHub, settings: AppSettings) -> String {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var lines = [
            "Notch Island \(version) (build \(build))",
            "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(hardwareModel()), \(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB",
            "Running \(Int(ProcessInfo.processInfo.systemUptime - launchUptime) / 60) min, memory \(residentMegabytes()) MB",
            "",
            "Displays:",
        ]
        for screen in NSScreen.screens {
            let notch = NotchGeometry(screen: screen) != nil
            let bar = Int(screen.frame.maxY - screen.visibleFrame.maxY)
            lines.append("  \(Int(screen.frame.width))×\(Int(screen.frame.height)) pt @\(Int(screen.backingScaleFactor))x, "
                         + "\(CGDisplayIsBuiltin(screen.displayID) != 0 ? "built-in" : "external"), notch=\(notch), menuBar=\(bar) pt")
        }
        lines += ["", "Islands:"]
        for island in hub.islands {
            lines.append("  \(island.geometry.isFloating ? "pill" : "notch"): \(plain(island.presentation)), \(plain(island.machine.compactStyle))"
                         + (island.geometry.isFloating ? ", crowdedBar=\(island.pillCrowded)" : ""))
        }
        lines += [
            "",
            "Permissions: accessibility=\(AXIsProcessTrusted()), calendar=\(hub.calendarAccess), screenRecording=\(CGPreflightScreenCaptureAccess())",
            "Keys: \(hub.keyDiagnostics)",
            "",
            "Settings: layout=\(settings.simpleLayout ? "simple" : "standard"), accent=\(settings.accent.rawValue), "
                + "customTabOrder=\(!settings.tabOrder.isEmpty), hiddenTabs=\(settings.hiddenStandardTabs.sorted()), "
                + "externalPill=\(settings.externalPillEnabled), updateChecks=\(settings.updateChecksEnabled), "
                + "autoInstall=\(settings.autoInstallUpdates), nowPlaying=\(settings.nowPlayingEnabled), "
                + "idleWings=\(settings.idleWings.leading.rawValue)/\(settings.idleWings.trailing.rawValue), motion=\(settings.motionFeel.rawValue), "
                + "haptics=\(settings.haptics), shortcutTiles=\(settings.shortcutTiles.count), profiles=\(settings.profiles.count), "
                + "profileOn=\(settings.activeProfileID != nil)",
        ]
        return lines.joined(separator: "\n")
    }

    /// Copies the report, marked transient so clipboard managers (ours included) don't keep it.
    static func copy(hub: ActivityHub, settings: AppSettings) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(make(hub: hub, settings: settings), forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pasteboard.writeObjects([item])
    }

    static let launchUptime = ProcessInfo.processInfo.systemUptime

    private static func hardwareModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "Mac" }
        var model = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(cString: model)
    }

    private static func residentMegabytes() -> Int {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.resident_size / 1_048_576) : -1
    }

    /// "transient(IslandCore.TransientKind.inputSource)" → "transient(inputSource)": readable in a bug report.
    private static func plain(_ value: Any) -> String {
        String(describing: value).replacing(/[A-Za-z]+\.(?:[A-Za-z]+\.)*([a-z][A-Za-z]*)/) { $0.output.1 }
            .replacing("Optional(", with: "(")
    }
}
