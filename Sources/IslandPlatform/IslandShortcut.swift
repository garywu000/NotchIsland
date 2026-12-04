import Carbon

/// Carbon registers island shortcuts with WindowServer without activating the app.
@MainActor
public final class IslandShortcut {
    private var hotKey: EventHotKeyRef?
    private var mirrorKey: EventHotKeyRef?
    private var dropKey: EventHotKeyRef?
    private let mirrorAction: @MainActor () -> Void
    private let dropAction: @MainActor () -> Void
    private var handler: EventHandlerRef?
    private let action: @MainActor () -> Void
    private static let signature: OSType = 0x4E49736C // NIsl
    public var registered: Bool { hotKey != nil }

    public init(action: @escaping @MainActor () -> Void, mirrorAction: @escaping @MainActor () -> Void = {},
                dropAction: @escaping @MainActor () -> Void = {}) {
        self.action = action
        self.mirrorAction = mirrorAction
        self.dropAction = dropAction
    }

    /// Safe to call again: it only registers what is missing, so a key another process held (for example the
    /// previous copy of the app while it hands over) is picked up on a later call.
    public func start() {
        let target = GetApplicationEventTarget()
        if handler == nil, !installHandler(target) { return }
        let exclusive = OptionBits(kEventHotKeyExclusive)
        if hotKey == nil {
            _ = RegisterEventHotKey(UInt32(kVK_ANSI_N), UInt32(optionKey | cmdKey), EventHotKeyID(signature: Self.signature, id: 1), target, exclusive, &hotKey)
        }
        if mirrorKey == nil {
            _ = RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(optionKey | cmdKey), EventHotKeyID(signature: Self.signature, id: 2), target, exclusive, &mirrorKey)
        }
        if dropKey == nil {
            _ = RegisterEventHotKey(UInt32(kVK_ANSI_D), UInt32(optionKey | cmdKey), EventHotKeyID(signature: Self.signature, id: 3), target, exclusive, &dropKey)
        }
    }

    private func installHandler(_ target: EventTargetRef?) -> Bool {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        let result = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            return MainActor.assumeIsolated {
                guard status == noErr, id.signature == IslandShortcut.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let shortcut = Unmanaged<IslandShortcut>.fromOpaque(context).takeUnretainedValue()
                switch id.id {
                case 1: shortcut.action()
                case 2: shortcut.mirrorAction()
                case 3: shortcut.dropAction()
                default: return OSStatus(eventNotHandledErr)
                }
                return noErr
            }
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if result != noErr { handler = nil }
        return result == noErr
    }

    public func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let mirrorKey { UnregisterEventHotKey(mirrorKey) }
        if let dropKey { UnregisterEventHotKey(dropKey) }
        mirrorKey = nil
        dropKey = nil
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }

    isolated deinit { stop() }
}
