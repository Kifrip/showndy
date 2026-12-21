import AppKit
import Carbon

/// Carbon uses the physical ANSI V key, independent of the current keyboard layout.
/// Register both edges and latch until release: held keys never toggle repeatedly.
final class GlobalHotKey {
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var held = false
    var onPress: (() -> Void)?

    func register() -> OSStatus {
        var kinds = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let context = Unmanaged.passUnretained(self).toOpaque()
        let install = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let hotkey = Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue()
            var identifier = EventHotKeyID()
            let read = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                        EventParamType(typeEventHotKeyID), nil,
                                        MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            guard read == noErr, identifier.signature == 0x53484E44, identifier.id == 1 else {
                return OSStatus(eventNotHandledErr)
            }
            if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
                hotkey.held = false
            } else if !hotkey.held {
                hotkey.held = true
                hotkey.onPress?()
            }
            return noErr
        }, kinds.count, &kinds, context, &handler)
        guard install == noErr else { return install }
        let result = RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(optionKey),
                                         EventHotKeyID(signature: 0x53484E44, id: 1),
                                         GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &reference)
        if result != noErr, let handler { RemoveEventHandler(handler); self.handler = nil }
        return result
    }

    deinit {
        if let reference { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
    }
}
