import Foundation

public struct CPUTicks: Sendable, Equatable {
    public var user, system, idle, nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }
}

public enum MemoryPressure: String, Sendable { case normal, warning, critical }

public struct SystemSnapshot: Sendable, Equatable {
    public var cpu: Double?
    public var memoryUsed: Double?
    public var memoryPressure: MemoryPressure?
    public var netDown: Double?
    public var netUp: Double?
    public var battery: Int?
    public var isCharging: Bool?
    public var batteryMinutes: Int?
    /// On AC power and reported full by IOKit (may be below 100% with Optimized Charging).
    public var isCharged: Bool? = nil

    public init(cpu: Double? = nil, memoryUsed: Double? = nil, memoryPressure: MemoryPressure? = nil,
                netDown: Double? = nil, netUp: Double? = nil, battery: Int? = nil,
                isCharging: Bool? = nil, batteryMinutes: Int? = nil) {
        self.cpu = cpu
        self.memoryUsed = memoryUsed
        self.memoryPressure = memoryPressure
        self.netDown = netDown
        self.netUp = netUp
        self.battery = battery
        self.isCharging = isCharging
        self.batteryMinutes = batteryMinutes
    }
}

public enum SystemStatsMath {
    public static func cpuUsage(previous: [CPUTicks], current: [CPUTicks]) -> Double? {
        guard previous.count == current.count else { return nil }
        var busy = 0.0
        var idle = 0.0
        for (p, c) in zip(previous, current) {
            guard c.user >= p.user, c.system >= p.system, c.nice >= p.nice, c.idle >= p.idle else { return nil }
            busy += Double(c.user - p.user) + Double(c.system - p.system) + Double(c.nice - p.nice)
            idle += Double(c.idle - p.idle)
        }
        return busy + idle > 0 ? min(1, max(0, busy / (busy + idle))) : nil
    }

    public static func rate(previousBytes: UInt64, currentBytes: UInt64, interval: TimeInterval) -> Double? {
        guard interval.isFinite, interval > 0, currentBytes >= previousBytes else { return nil }
        return Double(currentBytes - previousBytes) / interval
    }
}

public enum SystemStatsFormat {
    public static func percent(_ v: Double) -> String {
        "\(Int((min(1, max(0, v)) * 100).rounded()))%"
    }

    public static func rate(_ bytesPerSecond: Double) -> String {
        let bytes = bytesPerSecond.isFinite ? max(0, bytesPerSecond) : 0
        let (scale, unit): (Double, String) = bytes >= 1e9 ? (1e9, "GB/s") : bytes >= 1e6 ? (1e6, "MB/s") : (1e3, "KB/s")
        let value = bytes / scale
        return String(format: unit == "KB/s" || value >= 100 ? "%.0f" : "%.1f", value) + " " + unit
    }

    public static func duration(minutes: Int) -> String {
        if minutes < 60 { return "\(max(0, minutes))m" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(rest)m"
    }
}
