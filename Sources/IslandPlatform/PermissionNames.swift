import Foundation

/// What System Settings calls the permissions, so instructions match what people see. macOS 27 renamed
/// Privacy & Security → Accessibility to "Device Control and Data Access" (the sidebar's own Accessibility
/// item is the assistive-features pane, the wrong place).
public enum PermissionNames {
    public static func accessibility(osMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion) -> String {
        osMajor >= 27 ? "Device Control and Data Access" : "Accessibility"
    }

    public static func accessibilityPath(osMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion) -> String {
        "Privacy & Security → \(accessibility(osMajor: osMajor))"
    }
}
