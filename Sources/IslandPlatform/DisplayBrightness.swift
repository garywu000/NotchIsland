import CoreGraphics
import Darwin

/// DisplayServices is private. A failed lookup or unsupported display leaves the key to macOS.
final class DisplayBrightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private let library: UnsafeMutableRawPointer
    private let get: Get
    private let set: Set
    private let setSmooth: Set?

    init?() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let library = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { return nil }
        guard let get = dlsym(library, "DisplayServicesGetBrightness"),
              let set = dlsym(library, "DisplayServicesSetBrightness") else {
            dlclose(library)
            return nil
        }
        self.library = library
        self.get = unsafeBitCast(get, to: Get.self)
        self.set = unsafeBitCast(set, to: Set.self)
        // Unlike the absolute setter, this native transition takes a relative change.
        self.setSmooth = dlsym(library, "DisplayServicesSetBrightnessSmooth").map {
            unsafeBitCast($0, to: Set.self)
        }
    }

    deinit { dlclose(library) }

    func adjust(by delta: Float) -> Double? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success,
              let id = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsAsleep($0) == 0 }) else { return nil }
        var level: Float = 0
        guard get(id, &level) == 0, level.isFinite else { return nil }
        let target = min(1, max(0, level + delta))
        if target == level { return Double(target) }
        // DisplayServices reports the requested level immediately, even while the panel
        // is transitioning. Repeated key presses therefore accumulate without a timer.
        if let setSmooth, setSmooth(id, target - level) == 0 { return Double(target) }
        // Older or unsupported systems retain the original behavior.
        return set(id, target) == 0 ? Double(target) : nil
    }
}
