// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// Global shortcuts via Carbon hot keys (no extra permission needed), plus an
// Escape-twice watcher that stops everything.

import AppKit
import Carbon.HIToolbox

@MainActor
final class Hotkeys {
    enum Key: UInt32 { case talk = 1, type = 2, confirmYes = 10, confirmNo = 11 }

    var onTalkDown: (() -> Void)?
    var onTalkUp: (() -> Void)?
    var onType: (() -> Void)?
    var onConfirm: ((Bool) -> Void)?
    var onEscapeTwice: (() -> Void)?

    private var refs: [Key: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private var lastEscape = Date.distantPast
    private var monitors: [Any] = []

    static var shared: Hotkeys?
    /// Shortcuts another app already holds, so JustDive could not register them.
    private(set) var taken: [Key] = []

    func install() {
        Hotkeys.shared = self
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let kind = GetEventKind(event)
            MainActor.assumeIsolated {
                Hotkeys.shared?.fire(id.id, pressed: kind == UInt32(kEventHotKeyPressed))
            }
            return noErr
        }, 2, &specs, nil, &handler)

        register(.talk, keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey))
        register(.type, keyCode: UInt32(kVK_ANSI_T), modifiers: UInt32(controlKey | optionKey))

        let esc: (NSEvent) -> Void = { [weak self] e in
            guard e.keyCode == UInt16(kVK_Escape) else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                if Date().timeIntervalSince(self.lastEscape) < 0.6 { self.onEscapeTwice?(); self.lastEscape = .distantPast }
                else { self.lastEscape = Date() }
            }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: esc) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { esc($0); return $0 }) { monitors.append(l) }
    }

    /// While a confirmation is showing, Return and Escape answer it (and don't reach other apps).
    func captureConfirmKeys(_ on: Bool) {
        if on {
            register(.confirmYes, keyCode: UInt32(kVK_Return), modifiers: 0)
            register(.confirmNo, keyCode: UInt32(kVK_Escape), modifiers: 0)
        } else {
            unregister(.confirmYes)
            unregister(.confirmNo)
        }
    }

    private func register(_ key: Key, keyCode: UInt32, modifiers: UInt32) {
        unregister(key)
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x4A44_5645), id: key.rawValue) // "JDVE"
        if RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
            refs[key] = ref
            taken.removeAll { $0 == key }
        } else if !taken.contains(key) {
            taken.append(key)
        }
    }

    private func unregister(_ key: Key) {
        if let r = refs.removeValue(forKey: key) { UnregisterEventHotKey(r) }
    }

    private func fire(_ raw: UInt32, pressed: Bool) {
        guard let key = Key(rawValue: raw) else { return }
        switch key {
        case .talk: pressed ? onTalkDown?() : onTalkUp?()
        case .type: if pressed { onType?() }
        case .confirmYes: if pressed { onConfirm?(true) }
        case .confirmNo: if pressed { onConfirm?(false) }
        }
    }
}
