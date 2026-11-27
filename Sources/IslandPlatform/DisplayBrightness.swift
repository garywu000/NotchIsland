import CoreGraphics
import Darwin

/// DisplayServices is private. A failed lookup or unsupported display leaves the key to macOS.
final class DisplayBrightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private let library: UnsafeMutableRawPointer
    private let get: Get
    private let set: Set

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
        level = min(1, max(0, level + delta))
        return set(id, level) == 0 ? Double(level) : nil
    }
}
