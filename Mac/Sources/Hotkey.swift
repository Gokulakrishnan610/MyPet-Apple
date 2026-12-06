import Carbon.HIToolbox

/// System-wide shortcuts (⌥Space opens Rova, ⌥⇧Space explains the front window). Carbon hot keys need no extra permission.
final class GlobalHotkey {
    nonisolated(unsafe) private static var actions: [UInt32: () -> Void] = [:]
    nonisolated(unsafe) private static var handler: EventHandlerRef?
    private var refs: [EventHotKeyRef] = []

    func register(id: UInt32 = 1, keyCode: UInt32 = UInt32(kVK_Space), modifiers: UInt32 = UInt32(optionKey), action: @escaping () -> Void) {
        Self.actions[id] = action
        if Self.handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hotKey = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
                let id = hotKey.id
                DispatchQueue.main.async { GlobalHotkey.actions[id]?() }
                return noErr
            }, 1, &spec, nil, &Self.handler)
        }
        var ref: EventHotKeyRef?
        RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: OSType(0x4E4F5641), id: id),
                            GetApplicationEventTarget(), 0, &ref)
        if let ref { refs.append(ref) }
    }

    func unregister() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        if let handler = Self.handler { RemoveEventHandler(handler) }
        Self.handler = nil
        Self.actions.removeAll()
    }
}
