import Carbon

/// Carbon registers one chord with WindowServer and leaves keyboard focus in the current app.
@MainActor
public final class IslandShortcut {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: @MainActor () -> Void
    private static let signature: OSType = 0x4E49736C // NIsl
    public var registered: Bool { hotKey != nil }

    public init(action: @escaping @MainActor () -> Void) { self.action = action }

    public func start() {
        guard hotKey == nil else { return }
        let target = GetApplicationEventTarget()
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        let result = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            return MainActor.assumeIsolated {
                guard status == noErr, id.signature == IslandShortcut.signature, id.id == 1 else {
                    return OSStatus(eventNotHandledErr)
                }
                Unmanaged<IslandShortcut>.fromOpaque(context).takeUnretainedValue().action()
                return noErr
            }
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else { return }
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        if RegisterEventHotKey(UInt32(kVK_ANSI_N), UInt32(optionKey | cmdKey), id, target, OptionBits(kEventHotKeyExclusive), &hotKey) != noErr {
            stop()
        }
    }

    public func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }

    isolated deinit { stop() }
}
