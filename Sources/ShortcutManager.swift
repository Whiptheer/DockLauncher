import Cocoa
import Carbon

extension AppDelegate {
    // MARK: - Global keyboard shortcuts

    func installEventHandler() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: OSType(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        let status = InstallEventHandler(GetApplicationEventTarget(), { (_, event, userData) -> OSStatus in
            guard let userData = userData else { return noErr }
            let mySelf = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()

            var hotKeyID = EventHotKeyID()
            GetEventParameter(event,
                              EventParamName(kEventParamDirectObject),
                              EventParamType(typeEventHotKeyID),
                              nil,
                              MemoryLayout<EventHotKeyID>.size,
                              nil,
                              &hotKeyID)

            DispatchQueue.main.async {
                if let action = WindowShortcutAction(rawValue: hotKeyID.id) {
                    mySelf.performWindowShortcut(action)
                    return
                }

                let slotNumber = Int(hotKeyID.id)
                if let app = mySelf.getActiveShortcutApps().first(where: { $0.number == slotNumber }) {
                    mySelf.cancelPeek()
                    mySelf.activateApplication(app.url)
                }
            }
            return noErr
        }, 1, &eventType, selfPtr, &eventHandlerRef)
        if status != noErr {
            print("Erreur installation gestionnaire raccourcis: code \(status)")
        }
    }

    func unregisterHotKeys() {
        for ref in hotKeyRefs {
            if let ref = ref { UnregisterEventHotKey(ref) }
        }
        hotKeyRefs.removeAll()
    }

    func registerHotKeys() {
        unregisterHotKeys()
        let modifiers = modifierOptions[selectedModifierIndex].flags

        func register(_ keyCode: UInt32, modifiers: UInt32, id: UInt32) {
            var hotKeyRef: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x646f636b), id: id) // 'dock'
            let status = RegisterEventHotKey(keyCode,
                                             modifiers,
                                             hotKeyID,
                                             GetApplicationEventTarget(),
                                             0,
                                             &hotKeyRef)
            if status != noErr {
                print("Erreur enregistrement raccourci \(id): code \(status)")
            }
            hotKeyRefs.append(hotKeyRef)
        }

        if isFeatureEnabled(.appShortcuts) {
            for (index, keyCode) in keyCodes {
                register(keyCode, modifiers: modifiers, id: UInt32(index))
            }
        }

        let snapActions: [(WindowShortcutAction, UInt32)] = [
            (.snapLeft, UInt32(kVK_LeftArrow)),
            (.snapRight, UInt32(kVK_RightArrow)),
            (.snapUp, UInt32(kVK_UpArrow)),
            (.snapDown, UInt32(kVK_DownArrow))
        ]
        let moveModifierFlags = modifiers & UInt32(shiftKey) == 0
            ? modifiers | UInt32(shiftKey)
            : modifiers | UInt32(controlKey)
        let moveActions: [(WindowShortcutAction, UInt32)] = [
            (.moveLeft, UInt32(kVK_LeftArrow)),
            (.moveRight, UInt32(kVK_RightArrow)),
            (.moveUp, UInt32(kVK_UpArrow)),
            (.moveDown, UInt32(kVK_DownArrow))
        ]

        if isFeatureEnabled(.windowSnapping) {
            for (action, keyCode) in snapActions {
                register(keyCode, modifiers: modifiers, id: action.rawValue)
            }
        }
        if isFeatureEnabled(.displayMovement) {
            for (action, keyCode) in moveActions {
                register(keyCode, modifiers: moveModifierFlags, id: action.rawValue)
            }
        }
        if isFeatureEnabled(.windowCentering) {
            register(UInt32(kVK_ANSI_C),
                     modifiers: modifiers,
                     id: WindowShortcutAction.center.rawValue)
        }

    }
}
