import Darwin
import Foundation
import IOKit.ps
import IslandCore
import Observation

@MainActor @Observable
public final class SystemStatsService {
    public private(set) var snapshot = SystemSnapshot()
    public private(set) var history: [SystemSnapshot] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var previousCPU: [CPUTicks] = []
    @ObservationIgnored private var previousTraffic: [String: Traffic] = [:]
    @ObservationIgnored private var previousTime: TimeInterval?
    @ObservationIgnored private var samplingFixture = false

    private struct Traffic {
        let down, up: UInt64
    }

    public init() {}

    @ObservationIgnored private var viewers = 0
    /// Reference-counted start/stop for views: every visible strip (one per display) adds a viewer.
    public func addViewer() { viewers += 1; if viewers == 1 { start() } }
    public func removeViewer() { viewers = max(0, viewers - 1); if viewers == 0 { stop() } }

    public func start() {
        guard timer == nil else { return }
        sampleNow()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleNow() }
        }
        timer.tolerance = 0.1
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        previousCPU = []
        previousTraffic = [:]
        previousTime = nil
    }

    isolated deinit { stop() }

    public static func sample() -> SystemStatsService {
        let service = SystemStatsService()
        service.injectSample(true)
        return service
    }

    public func injectSample(_ on: Bool) {
        guard on != samplingFixture else { return }
        samplingFixture = on
        previousCPU = []
        previousTraffic = [:]
        previousTime = nil
        history = []
        if on {
            snapshot = SystemSnapshot(cpu: 0.37, memoryUsed: 0.61, memoryPressure: .normal,
                                      netDown: 12_400_000, netUp: 840_000, battery: 78, isCharging: false, batteryMinutes: 200)
            history = Array(repeating: snapshot, count: 30)
        } else if timer != nil {
            sampleNow()
        } else {
            snapshot = SystemSnapshot()
        }
    }

    private func sampleNow() {
        guard !samplingFixture else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let cpu = Self.cpuTicks()
        var next = SystemSnapshot(cpu: SystemStatsMath.cpuUsage(previous: previousCPU, current: cpu))
        previousCPU = cpu
        next.memoryUsed = Self.memoryUsage()
        next.memoryPressure = Self.pressure()
        let traffic = Self.networkTraffic()
        if let previousTime, !traffic.isEmpty, traffic.keys == previousTraffic.keys {
            let interval = now - previousTime
            func totalRate(_ key: KeyPath<Traffic, UInt64>) -> Double? {
                var total = 0.0
                for (name, reading) in traffic {
                    guard let previous = previousTraffic[name],
                          let rate = SystemStatsMath.rate(previousBytes: previous[keyPath: key],
                                                          currentBytes: reading[keyPath: key], interval: interval) else { return nil }
                    total += rate
                }
                return total
            }
            next.netDown = totalRate(\.down)
            next.netUp = totalRate(\.up)
        }
        previousTraffic = traffic
        previousTime = now
        Self.readBattery(into: &next)
        snapshot = next
        history.append(next)
        if history.count > 30 { history.removeFirst() }
    }

    private static func cpuTicks() -> [CPUTicks] {
        var cores: natural_t = 0
        var count: mach_msg_type_number_t = 0
        var info: processor_info_array_t?
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cores, &info, &count) == KERN_SUCCESS,
              let info else { return [] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(Int(count) * MemoryLayout<integer_t>.stride)) }
        let stride = Int(CPU_STATE_MAX)
        guard Int(count) >= Int(cores) * stride else { return [] }
        return (0..<Int(cores)).map { core in
            func ticks(_ state: Int32) -> UInt64 { UInt64(UInt32(bitPattern: info[core * stride + Int(state)])) }
            return CPUTicks(user: ticks(CPU_STATE_USER), system: ticks(CPU_STATE_SYSTEM),
                            idle: ticks(CPU_STATE_IDLE), nice: ticks(CPU_STATE_NICE))
        }
    }

    private static func memoryUsage() -> Double? {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let status = withUnsafeMutablePointer(to: &vm) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var size: vm_size_t = 0
        var physical: UInt64 = 0
        var length = MemoryLayout.size(ofValue: physical)
        guard status == KERN_SUCCESS, host_page_size(host, &size) == KERN_SUCCESS,
              sysctlbyname("hw.memsize", &physical, &length, nil, 0) == 0, physical > 0 else { return nil }
        let pages = UInt64(vm.active_count) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
        return min(1, Double(pages) * Double(size) / Double(physical))
    }

    private static func pressure() -> MemoryPressure? {
        var level: Int32 = 0
        var length = MemoryLayout.size(ofValue: level)
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &length, nil, 0) == 0 else { return nil }
        switch level { case 1: return .normal; case 2: return .warning; case 4: return .critical; default: return nil }
    }

    /// 64-bit byte counters from NET_RT_IFLIST2 (getifaddrs' if_data counters are 32-bit and wrap at 4 GiB).
    private static func networkTraffic() -> [String: Traffic] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        var buffer: [UInt8] = []
        for _ in 0..<2 {   // the list can grow between the size query and the read (ENOMEM): retry once
            guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return [:] }
            length += 512
            buffer = [UInt8](repeating: 0, count: length)
            if sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 { break }
            guard errno == ENOMEM else { return [:] }
            buffer = []
        }
        guard !buffer.isEmpty else { return [:] }
        var result: [String: Traffic] = [:]
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let size = Int(header.ifm_msglen)
                guard size > 0, offset + size <= length else { break }
                defer { offset += size }
                // sockaddr_dl is variable length: only its 8-byte fixed header is guaranteed.
                let dataStart = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data)!
                guard Int32(header.ifm_type) == RTM_IFINFO2,
                      size >= MemoryLayout<if_msghdr2>.size + dataStart else { continue }
                let info = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                guard info.ifm_flags & (IFF_UP | IFF_LOOPBACK) == IFF_UP, info.ifm_addrs & RTA_IFP != 0 else { continue }
                let dlOffset = offset + MemoryLayout<if_msghdr2>.size
                let family = raw.load(fromByteOffset: dlOffset + 1, as: UInt8.self)
                let dlLength = Int(raw.load(fromByteOffset: dlOffset, as: UInt8.self))
                let nameLength = Int(raw.load(fromByteOffset: dlOffset + 5, as: UInt8.self))   // sdl_nlen
                let nameStart = dlOffset + dataStart
                guard family == UInt8(AF_LINK), nameLength > 0,
                      nameStart + nameLength <= dlOffset + dlLength, dlOffset + dlLength <= offset + size else { continue }
                let name = String(decoding: UnsafeRawBufferPointer(rebasing: raw[nameStart..<(nameStart + nameLength)]), as: UTF8.self)
                guard !["lo", "utun", "awdl", "llw", "bridge", "ap"].contains(where: name.hasPrefix) else { continue }
                result[name] = Traffic(down: info.ifm_data.ifi_ibytes, up: info.ifm_data.ifi_obytes)
            }
        }
        return result
    }

    private static func readBattery(into snapshot: inout SystemSnapshot) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for source in sources {
            guard let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  data[kIOPSTypeKey] as? String == kIOPSInternalBatteryType, data[kIOPSIsPresentKey] as? Bool != false,
                  let current = data[kIOPSCurrentCapacityKey] as? Int, let max = data[kIOPSMaxCapacityKey] as? Int,
                  max > 0, (0...max).contains(current) else { continue }
            snapshot.battery = current * 100 / max
            let charging = data[kIOPSIsChargingKey] as? Bool == true
            let onBattery = data[kIOPSPowerSourceStateKey] as? String != kIOPSACPowerValue
            snapshot.isCharging = charging
            snapshot.isCharged = !onBattery && data[kIOPSIsChargedKey] as? Bool == true
            // Time to empty is only meaningful while drawing from the battery; on AC (full or paused)
            // there is no countdown to show.
            let key: String? = charging ? kIOPSTimeToFullChargeKey : onBattery ? kIOPSTimeToEmptyKey : nil
            if let key, let minutes = data[key] as? Int, minutes > 0 { snapshot.batteryMinutes = minutes }
            return
        }
    }
}
