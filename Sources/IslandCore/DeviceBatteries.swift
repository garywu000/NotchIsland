import Foundation

/// A connected accessory's charge, shown in the open island: AirPods (each bud and the case), headphones,
/// keyboards, mice and trackpads. Read from what macOS already exposes; nothing new is asked for.
public struct DeviceBattery: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var symbol: String
    /// One level for single-battery devices (keyboard, mouse, headphones without buds).
    public var level: Int?
    public var left: Int?
    public var right: Int?
    public var caseLevel: Int?

    public init(id: String, name: String, symbol: String, level: Int? = nil,
                left: Int? = nil, right: Int? = nil, caseLevel: Int? = nil) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.level = DeviceBatteryRules.valid(level)
        self.left = DeviceBatteryRules.valid(left)
        self.right = DeviceBatteryRules.valid(right)
        self.caseLevel = DeviceBatteryRules.valid(caseLevel)
    }

    /// The number that matters most: the lower earbud (the pair stops when it does), else the single level.
    public var headline: Int? { [left, right].compactMap { $0 }.min() ?? level ?? caseLevel }
    public var hasBuds: Bool { left != nil || right != nil }
    public var isLow: Bool { (headline ?? 100) <= 20 }

    /// The parts as short labels: "L 80%", "R 82%", "Case 45%"; or just "60%".
    public var parts: [(label: String, level: Int)] {
        if hasBuds || caseLevel != nil && level == nil {
            return [("L", left), ("R", right), ("Case", caseLevel)].compactMap { p in p.1.map { (p.0, $0) } }
        }
        return level.map { [("", $0)] } ?? []
    }

    public var accessibilityText: String {
        let detail = parts.map { $0.label.isEmpty ? "\($0.level)%" : "\($0.label == "L" ? "left" : $0.label == "R" ? "right" : "case") \($0.level)%" }
        return "\(name), " + detail.joined(separator: ", ")
    }

    public static func == (a: DeviceBattery, b: DeviceBattery) -> Bool {
        a.id == b.id && a.name == b.name && a.symbol == b.symbol && a.level == b.level
            && a.left == b.left && a.right == b.right && a.caseLevel == b.caseLevel
    }
}

public enum DeviceBatteryRules {
    static func valid(_ v: Int?) -> Int? { v.flatMap { (1...100).contains($0) ? $0 : nil } }

    /// An SF Symbol for an accessory by its name or Bluetooth class.
    public static func symbol(name: String, minorType: String? = nil) -> String {
        let n = name.lowercased(), t = minorType?.lowercased() ?? ""
        if n.contains("airpods") {
            if n.contains("max") { return "airpodsmax" }
            return n.contains("pro") ? "airpods.pro" : "airpods"
        }
        if n.contains("beats") { return "beats.headphones" }
        if n.contains("trackpad") { return "rectangle.and.hand.point.up.left" }
        if n.contains("mouse") || t.contains("mouse") { return n.contains("magic") ? "magicmouse" : "computermouse" }
        if n.contains("keyboard") || t.contains("keyboard") { return "keyboard" }
        if n.contains("pencil") { return "applepencil" }
        if ["controller", "gamepad", "joystick"].contains(where: { n.contains($0) || t.contains($0) }) { return "gamecontroller" }
        return "headphones"
    }

    /// "Sam's AirPods Pro" → "AirPods Pro": the owner's name adds nothing on their own Mac.
    public static func shortName(_ name: String) -> String {
        for mark in ["'s ", "’s ", "s' ", "s’ "] {
            if let range = name.range(of: mark), name.distance(from: name.startIndex, to: range.lowerBound) <= 24 {
                let rest = name[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { return rest }
            }
        }
        return name
    }

    /// One entry per device (the same accessory can be seen by Bluetooth and the IO registry), headphones first,
    /// then lowest charge first, and only devices with something to show.
    public static func merged(_ lists: [DeviceBattery]...) -> [DeviceBattery] {
        // Records that share an id or a name are one device, even through a third record that bridges them
        // (Codex review r1 #6). Each group keeps its richest reading; the earliest wins a tie.
        var groups: [[(order: Int, device: DeviceBattery)]] = []
        for (order, device) in lists.joined().enumerated() where device.headline != nil {
            func same(_ other: DeviceBattery) -> Bool {
                other.id == device.id || other.name.caseInsensitiveCompare(device.name) == .orderedSame
            }
            let hits = groups.indices.filter { groups[$0].contains { same($0.device) } }
            var merged = hits.flatMap { groups[$0] } + [(order, device)]
            merged.sort { $0.order < $1.order }
            for index in hits.reversed() { groups.remove(at: index) }
            groups.append(merged)
        }
        let out = groups.map { group in
            group.dropFirst().reduce(group[0].device) { best, next in next.device.parts.count > best.parts.count ? next.device : best }
        }
        func audio(_ d: DeviceBattery) -> Int { d.hasBuds || ["headphones", "beats.headphones", "airpodsmax"].contains(d.symbol) ? 0 : 1 }
        return out.sorted { (audio($0), $0.headline ?? 100, $0.name) < (audio($1), $1.headline ?? 100, $1.name) }
    }
}
