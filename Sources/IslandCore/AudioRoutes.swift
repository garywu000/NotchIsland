import Foundation

public enum AudioRouteKind: String, Sendable, Equatable {
    case builtInSpeaker, headphones, bluetooth, airPlay, display, usb, other
}

public struct AudioRoute: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let kind: AudioRouteKind
    public var isCurrent: Bool

    public init(id: String, name: String, kind: AudioRouteKind, isCurrent: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isCurrent = isCurrent
    }

    public var symbol: String {
        switch kind {
        case .builtInSpeaker: return "laptopcomputer"
        case .headphones: return "headphones"
        case .bluetooth:
            let label = name.lowercased()
            if label.contains("airpods") { return "airpods" }
            if label.contains("beats") { return "beats.headphones" }
            if label.contains("speaker") { return "hifispeaker.fill" }
            return "headphones"
        case .airPlay: return "airplayaudio"
        case .display: return "tv"
        case .usb: return "cable.connector"
        case .other: return "speaker.wave.2.fill"
        }
    }
}

public enum AudioRouteList {
    /// Current output first, followed by built-in speakers, then other outputs in natural name order.
    public static func sorted(_ routes: [AudioRoute]) -> [AudioRoute] {
        let ordered = routes.sorted { lhs, rhs in
            if lhs.isCurrent != rhs.isCurrent { return lhs.isCurrent }
            let lhsBuiltIn = lhs.kind == .builtInSpeaker, rhsBuiltIn = rhs.kind == .builtInSpeaker
            if lhsBuiltIn != rhsBuiltIn { return lhsBuiltIn }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
        // Sort first so the current entry wins if two devices report the same UID.
        var seen = Set<String>()
        return ordered.filter { seen.insert($0.id).inserted }
    }

    public static func kind(transport: UInt32, dataSource: UInt32?, name: String) -> AudioRouteKind {
        switch transport {
        case 0x626C746E: // 'bltn'
            if dataSource == 0x6864706E { return .headphones } // 'hdpn'
            if dataSource == nil && name.lowercased().contains("headphone") { return .headphones }
            return .builtInSpeaker
        case 0x626C7565, 0x626C6561: return .bluetooth // 'blue', 'blea'
        case 0x61697270: return .airPlay // 'airp'
        case 0x68646D69, 0x64707274: return .display // 'hdmi', 'dprt'
        case 0x75736220: return .usb // 'usb '
        default: return .other
        }
    }
}
