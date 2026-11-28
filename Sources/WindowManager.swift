import Cocoa
import Carbon
import ApplicationServices

extension AppDelegate {
    // MARK: - App switching

    func activateApplication(_ url: URL) {
        guard let bundleID = Bundle(url: url)?.bundleIdentifier else {
            NSWorkspace.shared.open(url)
            return
        }

        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            if isFinder(url) && isFeatureEnabled(.finderHandling) {
                activateFinder(running: running)
            } else if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID
                        && applicationHasVisibleWindow(running) {
                running.hide()
            } else {
                let restoredMinimizedWindow = restoreMinimizedWindows(running)
                running.unhide()
                running.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])

                if !restoredMinimizedWindow,
                   !applicationHasWindow(running),
                   isFeatureEnabled(.windowlessReopening) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                        guard let self,
                              self.isFeatureEnabled(.windowlessReopening),
                              !self.applicationHasWindow(running) else {
                            return
                        }
                        self.reopenApplication(running)
                    }
                }
            }
            return
        }

        if isFinder(url) && isFeatureEnabled(.finderHandling) {
            openFinderWindow()
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    func activateFinder(running: NSRunningApplication) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true

        let finderURL = running.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        guard let finderURL = finderURL else { return }

        let windowInfo = detectFinderWindows(finderPID: running.processIdentifier)
        let hasVisibleWindow = windowInfo.hasVisibleWindow

        if running.isActive && !running.isHidden && hasVisibleWindow {
            running.hide()
            return
        }

        if restoreMinimizedWindows(running) {
            running.unhide()
            running.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
            return
        }

        if hasVisibleWindow {
            if running.isHidden {
                running.unhide()
            }
            running.activate(options: [.activateIgnoringOtherApps])
            return
        }

        if windowInfo.hasAnyWindow {
            running.unhide()
            running.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
            NSWorkspace.shared.openApplication(at: finderURL, configuration: configuration) { _, _ in }
            return
        }

        let homeURL = FileManager.default.homeDirectoryForCurrentUser
        NSWorkspace.shared.open([homeURL],
                                withApplicationAt: finderURL,
                                configuration: configuration) { _, _ in }
    }

    private struct FinderWindowInfo {
        let hasAnyWindow: Bool
        let hasVisibleWindow: Bool
    }

    private func detectFinderWindows(finderPID: pid_t) -> FinderWindowInfo {
        let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
        guard let windowList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return FinderWindowInfo(hasAnyWindow: false, hasVisibleWindow: false)
        }

        var hasAnyWindow = false
        var hasVisibleWindow = false

        for info in windowList {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid == finderPID,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: NSNumber],
                  let widthNumber = boundsDict["Width"],
                  let heightNumber = boundsDict["Height"],
                  CGFloat(truncating: widthNumber) > 100,
                  CGFloat(truncating: heightNumber) > 100 else {
                continue
            }

            hasAnyWindow = true
            if (info[kCGWindowIsOnscreen as String] as? Bool) ?? false {
                hasVisibleWindow = true
            }
        }

        return FinderWindowInfo(hasAnyWindow: hasAnyWindow,
                                hasVisibleWindow: hasVisibleWindow)
    }

    func finderHasWindow(for running: NSRunningApplication) -> Bool {
        detectFinderWindows(finderPID: running.processIdentifier).hasAnyWindow
    }

    private func reopenApplication(_ running: NSRunningApplication) {
        let target = NSAppleEventDescriptor(processIdentifier: running.processIdentifier)
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEReopenApplication),
            targetDescriptor: target,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        do {
            _ = try event.sendEvent(options: .noReply, timeout: 1)
        } catch {
            NSLog("DockLauncher: failed to send an app reopen event to %@: %@",
                  running.bundleIdentifier ?? "application",
                  error.localizedDescription)
        }

        running.unhide()
        running.activate(options: [.activateIgnoringOtherApps])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self,
                  self.isFeatureEnabled(.windowlessReopening),
                  !self.applicationHasWindow(running) else {
                return
            }

            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            guard AXIsProcessTrustedWithOptions(options) else { return }
            self.postNewWindowShortcut(to: running.processIdentifier,
                                       appName: running.localizedName ?? "application")
        }
    }

    private func postNewWindowShortcut(to processIdentifier: pid_t, appName: String) {
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil,
                                      virtualKey: CGKeyCode(kVK_ANSI_N),
                                      keyDown: keyDown) else {
                NSLog("DockLauncher: could not create Command+N for %@", appName)
                return
            }
            event.flags = .maskCommand
            event.postToPid(processIdentifier)
        }
    }

    private func restoreMinimizedWindows(_ running: NSRunningApplication) -> Bool {
        guard AXIsProcessTrusted() else { return false }

        let application = AXUIElementCreateApplication(running.processIdentifier)
        var windowsValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application,
                                            kAXWindowsAttribute as CFString,
                                            &windowsValue) == .success,
              let windows = windowsValue as? [AXUIElement] else {
            return false
        }

        var restoredAnyWindow = false
        for window in windows {
            var minimizedValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window,
                                                kAXMinimizedAttribute as CFString,
                                                &minimizedValue) == .success,
                  let isMinimized = minimizedValue as? Bool,
                  isMinimized else {
                continue
            }

            let result = AXUIElementSetAttributeValue(window,
                                                      kAXMinimizedAttribute as CFString,
                                                      kCFBooleanFalse)
            guard result == .success else {
                NSLog("DockLauncher: could not restore a minimized window for %@ (AX error %d)",
                      running.bundleIdentifier ?? "application",
                      result.rawValue)
                continue
            }

            restoredAnyWindow = true
            let raiseResult = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            if raiseResult != .success {
                NSLog("DockLauncher: could not raise a restored window for %@ (AX error %d)",
                      running.bundleIdentifier ?? "application",
                      raiseResult.rawValue)
            }
        }

        return restoredAnyWindow
    }

    private func applicationHasVisibleWindow(_ running: NSRunningApplication) -> Bool {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windowList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return false
        }

        return windowList.contains { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid == running.processIdentifier,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: NSNumber],
                  let width = bounds["Width"],
                  let height = bounds["Height"],
                  width.doubleValue > 100,
                  height.doubleValue > 100 else {
                return false
            }

            return (info[kCGWindowIsOnscreen as String] as? Bool) ?? false
        }
    }

    private func applicationHasWindow(_ running: NSRunningApplication) -> Bool {
        let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
        guard let windowList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return false
        }

        return windowList.contains { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid == running.processIdentifier,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: NSNumber],
                  let width = bounds["Width"],
                  let height = bounds["Height"],
                  width.doubleValue > 100,
                  height.doubleValue > 100 else {
                return false
            }

            return true
        }
    }

    func performWindowShortcut(_ action: WindowShortcutAction) {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(options),
              let running = NSWorkspace.shared.frontmostApplication,
              running.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return
        }

        if action == .snapUp, restoreMinimizedWindows(running) {
            running.unhide()
            running.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
            return
        }

        let application = AXUIElementCreateApplication(running.processIdentifier)
        var focusedWindow: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application,
                                            kAXFocusedWindowAttribute as CFString,
                                            &focusedWindow) == .success,
              let window = accessibilityElement(from: focusedWindow),
              let currentAXFrame = accessibilityFrame(of: window) else {
            if action == .snapUp {
                running.unhide()
                running.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
                return
            }
            NSLog("DockLauncher: could not read the focused window for %@",
                  running.bundleIdentifier ?? "application")
            return
        }

        let windowKey = CFHash(window)
        let currentFrame = appKitFrame(fromAccessibilityFrame: currentAXFrame)
        let isTrackedSnap = snappedFrames[windowKey].map {
            framesMatch(currentAXFrame, $0)
        } ?? false
        if action == .snapUp {
            if !isTrackedSnap {
                restoreFrames[windowKey] = currentAXFrame
            }
            guard let screen = screen(for: currentFrame) else { return }
            let target = accessibilityFrame(fromAppKitFrame: screen.visibleFrame)
            if setWindowFrame(target, for: window, in: application) {
                snappedFrames[windowKey] = target
            }
            return
        }

        if action == .snapDown {
            if isTrackedSnap {
                guard let restoreFrame = restoreFrames[windowKey] else {
                    NSLog("DockLauncher: the snapped window has no saved restore frame")
                    return
                }
                if setWindowFrame(restoreFrame, for: window, in: application) {
                    restoreFrames.removeValue(forKey: windowKey)
                    snappedFrames.removeValue(forKey: windowKey)
                }
            } else {
                restoreFrames.removeValue(forKey: windowKey)
                snappedFrames.removeValue(forKey: windowKey)
                minimizeWindow(window)
            }
            return
        }

        switch action {
        case .snapLeft, .snapRight:
            if !isTrackedSnap {
                restoreFrames[windowKey] = currentAXFrame
            }
            guard let screen = screen(for: currentFrame) else { return }
            let visible = screen.visibleFrame
            let target: CGRect
            switch action {
            case .snapLeft:
                target = CGRect(x: visible.minX, y: visible.minY,
                                width: visible.width / 2, height: visible.height)
            case .snapRight:
                target = CGRect(x: visible.midX, y: visible.minY,
                                width: visible.width / 2, height: visible.height)
            default: return
            }
            let targetAXFrame = accessibilityFrame(fromAppKitFrame: target)
            if setWindowFrame(targetAXFrame, for: window, in: application) {
                snappedFrames[windowKey] = targetAXFrame
            }
        case .center:
            guard let screen = screen(for: currentFrame) else { return }
            let visible = screen.visibleFrame
            let width = min(currentFrame.width, visible.width * 0.70)
            let height = min(currentFrame.height, visible.height * 0.75)
            let target = CGRect(x: visible.midX - width / 2,
                                y: visible.midY - height / 2,
                                width: width,
                                height: height)
            if setWindowFrame(accessibilityFrame(fromAppKitFrame: target),
                              for: window,
                              in: application) {
                restoreFrames.removeValue(forKey: windowKey)
                snappedFrames.removeValue(forKey: windowKey)
            }
        case .snapUp, .snapDown:
            return
        case .moveLeft, .moveRight, .moveUp, .moveDown:
            moveWindow(currentFrame,
                       action: action,
                       window: window,
                       application: application,
                       windowKey: windowKey)
        }
    }

    private func minimizeWindow(_ window: AXUIElement) {
        var minimizeButtonRef: CFTypeRef?
        let buttonResult = AXUIElementCopyAttributeValue(window,
                                                         kAXMinimizeButtonAttribute as CFString,
                                                         &minimizeButtonRef)
        if buttonResult == .success,
           let minimizeButton = accessibilityElement(from: minimizeButtonRef) {
            let result = AXUIElementPerformAction(minimizeButton, kAXPressAction as CFString)
            if result != .success {
                NSLog("DockLauncher: could not minimize the focused window (AX error %d)", result.rawValue)
            }
        } else {
            NSLog("DockLauncher: the focused window has no accessible minimize button")
        }
    }

    private func accessibilityFrame(of window: AXUIElement) -> CGRect? {
        var positionRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let positionRef,
              let sizeRef,
              CFGetTypeID(positionRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else {
            return nil
        }

        let positionValue = positionRef as! AXValue
        let sizeValue = sizeRef as! AXValue
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &position),
              AXValueGetValue(sizeValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: position, size: size)
    }

    private func accessibilityElement(from value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func setWindowFrame(_ frame: CGRect,
                                for window: AXUIElement,
                                in application: AXUIElement) -> Bool {
        var size = frame.size
        var position = frame.origin
        guard let sizeValue = AXValueCreate(.cgSize, &size),
              let positionValue = AXValueCreate(.cgPoint, &position) else {
            NSLog("DockLauncher: could not create an Accessibility window frame")
            return false
        }

        let enhancedInterfaceAttribute = "AXEnhancedUserInterface" as CFString
        var enhancedInterfaceValue: CFTypeRef?
        let wasEnhanced = AXUIElementCopyAttributeValue(application,
                                                        enhancedInterfaceAttribute,
                                                        &enhancedInterfaceValue) == .success
            && (enhancedInterfaceValue as? Bool == true)
        var disabledEnhancedInterface = false
        if wasEnhanced {
            let result = AXUIElementSetAttributeValue(application,
                                                      enhancedInterfaceAttribute,
                                                      kCFBooleanFalse)
            if result == .success {
                disabledEnhancedInterface = true
            } else {
                NSLog("DockLauncher: could not disable enhanced Accessibility UI during frame update (AX error %d)",
                      result.rawValue)
            }
        }
        defer {
            if disabledEnhancedInterface {
                let result = AXUIElementSetAttributeValue(application,
                                                          enhancedInterfaceAttribute,
                                                          kCFBooleanTrue)
                if result != .success {
                    NSLog("DockLauncher: could not restore enhanced Accessibility UI after frame update (AX error %d)",
                          result.rawValue)
                }
            }
        }

        let firstPositionResult = AXUIElementSetAttributeValue(window,
                                                               kAXPositionAttribute as CFString,
                                                               positionValue)
        guard firstPositionResult == .success else {
            NSLog("DockLauncher: could not set the window's initial position (AX error %d)",
                  firstPositionResult.rawValue)
            return false
        }

        let sizeResult = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        guard sizeResult == .success else {
            NSLog("DockLauncher: could not resize the focused window (AX error %d)", sizeResult.rawValue)
            return false
        }

        let finalPositionResult = AXUIElementSetAttributeValue(window,
                                                               kAXPositionAttribute as CFString,
                                                               positionValue)
        guard finalPositionResult == .success else {
            NSLog("DockLauncher: could not set the window's final position (AX error %d)",
                  finalPositionResult.rawValue)
            return false
        }
        return true
    }

    private func framesMatch(_ first: CGRect, _ second: CGRect) -> Bool {
        let tolerance: CGFloat = 5
        return abs(first.origin.x - second.origin.x) <= tolerance
            && abs(first.origin.y - second.origin.y) <= tolerance
            && abs(first.width - second.width) <= tolerance
            && abs(first.height - second.height) <= tolerance
    }

    private var accessibilityDesktopTop: CGFloat {
        NSScreen.screens.first?.frame.maxY ?? NSScreen.main?.frame.maxY ?? 0
    }

    private func appKitFrame(fromAccessibilityFrame frame: CGRect) -> CGRect {
        CGRect(x: frame.minX,
               y: accessibilityDesktopTop - frame.maxY,
               width: frame.width,
               height: frame.height)
    }

    private func accessibilityFrame(fromAppKitFrame frame: CGRect) -> CGRect {
        CGRect(x: frame.minX,
               y: accessibilityDesktopTop - frame.maxY,
               width: frame.width,
               height: frame.height)
    }

    private func screen(for frame: CGRect) -> NSScreen? {
        NSScreen.screens.first(where: { $0.frame.intersects(frame) }) ?? NSScreen.main
    }

    private func moveWindow(_ frame: CGRect,
                            action: WindowShortcutAction,
                            window: AXUIElement,
                            application: AXUIElement,
                            windowKey: CFHashCode) {
        guard let currentScreen = screen(for: frame) else { return }
        let destination: NSScreen? = NSScreen.screens
            .filter { $0 !== currentScreen }
            .filter { screen in
                let deltaX = screen.frame.midX - currentScreen.frame.midX
                let deltaY = screen.frame.midY - currentScreen.frame.midY
                switch action {
                case .moveLeft: return deltaX < 0
                case .moveRight: return deltaX > 0
                case .moveUp: return deltaY > 0
                case .moveDown: return deltaY < 0
                default: return false
                }
            }
            .min { first, second in
                let firstDX = first.frame.midX - currentScreen.frame.midX
                let firstDY = first.frame.midY - currentScreen.frame.midY
                let secondDX = second.frame.midX - currentScreen.frame.midX
                let secondDY = second.frame.midY - currentScreen.frame.midY
                return firstDX * firstDX + firstDY * firstDY < secondDX * secondDX + secondDY * secondDY
            }
        guard let destination = destination else { return }

        let visible = destination.visibleFrame
        let width = min(frame.width, visible.width)
        let height = min(frame.height, visible.height)
        let target = CGRect(x: visible.midX - width / 2,
                            y: visible.midY - height / 2,
                            width: width,
                            height: height)
        let deltaX = target.minX - frame.minX
        let deltaY = target.minY - frame.minY
        if let restoreFrame = restoreFrames[windowKey] {
            let restoreAppKitFrame = appKitFrame(fromAccessibilityFrame: restoreFrame)
                .offsetBy(dx: deltaX, dy: deltaY)
            restoreFrames[windowKey] = accessibilityFrame(fromAppKitFrame: restoreAppKitFrame)
        }
        let targetAXFrame = accessibilityFrame(fromAppKitFrame: target)
        if setWindowFrame(targetAXFrame, for: window, in: application),
           restoreFrames[windowKey] != nil {
            snappedFrames[windowKey] = targetAXFrame
        }
    }

    func openFinderWindow(running: NSRunningApplication? = nil) {
        if let running = running {
            running.unhide()
        }

        let homeURL = FileManager.default.homeDirectoryForCurrentUser
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        if let finderURL = running?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") {
            NSWorkspace.shared.open([homeURL],
                                    withApplicationAt: finderURL,
                                    configuration: configuration) { _, _ in }
        } else {
            NSWorkspace.shared.open(homeURL)
        }

        if let running = running {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                running.activate(options: [.activateAllWindows])
            }
        }
    }


    func quitApplication(_ url: URL) {
        guard let bundleID = Bundle(url: url)?.bundleIdentifier,
              let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return }
        running.terminate()
    }

}
