import Cocoa
import Carbon
import ApplicationServices

private enum WindowSnapSide: Equatable {
    case left
    case right
}

private enum WindowSnapVertical: Equatable {
    case upper
    case lower
}

private struct WindowSnapRegion: Equatable {
    let side: WindowSnapSide
    let vertical: WindowSnapVertical?
}

private struct SnapDividerCandidate {
    let displayID: CGDirectDisplayID
    let axis: SnapDividerAxis
    let position: CGFloat
    let spanStart: CGFloat
    let spanEnd: CGFloat
    let leadingWindowID: CGWindowID
    let trailingWindowID: CGWindowID
}

private struct CurrentSpaceWindow {
    let pid: pid_t
    let id: CGWindowID
    let frame: CGRect
    let order: Int
}

private extension SnappedWindowSlot {
    var windowSnapRegion: WindowSnapRegion? {
        switch self {
        case .leftHalf: return WindowSnapRegion(side: .left, vertical: nil)
        case .rightHalf: return WindowSnapRegion(side: .right, vertical: nil)
        case .topLeft: return WindowSnapRegion(side: .left, vertical: .upper)
        case .bottomLeft: return WindowSnapRegion(side: .left, vertical: .lower)
        case .topRight: return WindowSnapRegion(side: .right, vertical: .upper)
        case .bottomRight: return WindowSnapRegion(side: .right, vertical: .lower)
        case .maximized: return nil
        }
    }
}

extension AppDelegate {
    // MARK: - App switching

    func activateApplication(_ url: URL) {
        guard let bundleID = Bundle(url: url)?.bundleIdentifier else {
            NSWorkspace.shared.open(url)
            return
        }

        let frontmost = NSWorkspace.shared.frontmostApplication
        let runningApplications = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        if let running = runningApplications.first(where: {
            $0.processIdentifier == frontmost?.processIdentifier
        }) ?? runningApplications.first {
            if isFinder(url) && isFeatureEnabled(.finderHandling) {
                activateFinder(running: running)
            } else if frontmost?.processIdentifier == running.processIdentifier,
                      !running.isHidden {
                hideFrontmostApplication(running)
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

    private func hideFrontmostApplication(_ running: NSRunningApplication) {
        guard !running.hide() else { return }

        let application = AXUIElementCreateApplication(running.processIdentifier)
        let result = AXUIElementSetAttributeValue(application,
                                                  kAXHiddenAttribute as CFString,
                                                  kCFBooleanTrue)
        guard result == .success else {
            NSLog("DockLauncher: could not hide the active application %@ (NSWorkspace and Accessibility errors)",
                  running.bundleIdentifier ?? "application")
            return
        }
        NSLog("DockLauncher: hid %@ using the Accessibility fallback",
              running.bundleIdentifier ?? "application")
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

            guard AXIsProcessTrusted() else { return }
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
                  width.doubleValue > 0,
                  height.doubleValue > 0 else {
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
                  width.doubleValue > 0,
                  height.doubleValue > 0 else {
                return false
            }

            return true
        }
    }

    func performWindowShortcut(_ action: WindowShortcutAction) {
        guard AXIsProcessTrusted(),
              let running = NSWorkspace.shared.frontmostApplication,
              running.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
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
                _ = restoreMinimizedWindows(running)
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
        let currentScreen = screen(for: currentFrame)
        let currentDisplayID = currentScreen.flatMap { displayID(for: $0) }
        let snapState = currentDisplayID.flatMap {
            activeSnapState(for: windowKey, frame: currentFrame, displayID: $0)
        }
        let isTrackedSnap = snapState != nil
        let visibleFrame = currentScreen?.visibleFrame
        let currentSnapRegion = snapState?.slot.windowSnapRegion
            ?? visibleFrame.flatMap { snapRegion(for: currentFrame, within: $0) }

        if action == .snapUp, currentSnapRegion == nil, snapState == nil,
           restoreMinimizedWindows(running) {
            running.unhide()
            running.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
            return
        }

        if action == .snapUp,
           currentSnapRegion?.vertical == .upper,
           let visibleFrame {
            let target = accessibilityFrame(fromAppKitFrame: visibleFrame)
            if setWindowFrame(target, for: window, in: application, constrainedTo: visibleFrame) {
                if !isTrackedSnap {
                    restoreFrames[windowKey] = currentFrame
                }
                recordSnapState(.maximized,
                                for: window,
                                pid: running.processIdentifier,
                                windowKey: windowKey,
                                targetFrame: target)
            }
            return
        }

        if action == .snapUp, let currentSnapRegion, let visibleFrame {
            let vertical: WindowSnapVertical?
            switch currentSnapRegion.vertical {
            case .upper: return
            case .lower, nil: vertical = .upper
            }
            let shouldSaveRestoreFrame = !isTrackedSnap
            let target = accessibilityFrame(fromAppKitFrame: snapFrame(
                side: currentSnapRegion.side,
                vertical: vertical,
                within: visibleFrame,
                minimumSize: minimumWindowSize(of: window) ?? .zero
            ))
            if setWindowFrame(target, for: window, in: application, constrainedTo: visibleFrame) {
                if shouldSaveRestoreFrame {
                    restoreFrames[windowKey] = currentFrame
                }
                recordSnapState(snappedSlot(for: WindowSnapRegion(side: currentSnapRegion.side,
                                                                  vertical: vertical))!,
                                for: window,
                                pid: running.processIdentifier,
                                windowKey: windowKey,
                                targetFrame: target)
            }
            return
        }

        if action == .snapDown, let currentSnapRegion, let visibleFrame {
            let vertical: WindowSnapVertical?
            switch currentSnapRegion.vertical {
            case .upper, nil: vertical = .lower
            case .lower: return
            }
            let shouldSaveRestoreFrame = !isTrackedSnap
            let target = accessibilityFrame(fromAppKitFrame: snapFrame(
                side: currentSnapRegion.side,
                vertical: vertical,
                within: visibleFrame,
                minimumSize: minimumWindowSize(of: window) ?? .zero
            ))
            if setWindowFrame(target, for: window, in: application, constrainedTo: visibleFrame) {
                if shouldSaveRestoreFrame {
                    restoreFrames[windowKey] = currentFrame
                }
                recordSnapState(snappedSlot(for: WindowSnapRegion(side: currentSnapRegion.side,
                                                                  vertical: vertical))!,
                                for: window,
                                pid: running.processIdentifier,
                                windowKey: windowKey,
                                targetFrame: target)
            }
            return
        }

        if action == .snapUp {
            let shouldSaveRestoreFrame = !isTrackedSnap
            guard let screen = screen(for: currentFrame) else { return }
            let target = accessibilityFrame(fromAppKitFrame: screen.visibleFrame)
            if setWindowFrame(target, for: window, in: application, constrainedTo: screen.visibleFrame) {
                if shouldSaveRestoreFrame {
                    restoreFrames[windowKey] = currentFrame
                }
                recordSnapState(.maximized,
                                for: window,
                                pid: running.processIdentifier,
                                windowKey: windowKey,
                                targetFrame: target)
            }
            return
        }

        if action == .snapDown {
            if isTrackedSnap {
                guard let restoreFrame = restoreFrames[windowKey] else {
                    NSLog("DockLauncher: the snapped window has no saved restore frame")
                    return
                }
                if setWindowFrame(accessibilityFrame(fromAppKitFrame: restoreFrame),
                                  for: window,
                                  in: application) {
                    restoreFrames.removeValue(forKey: windowKey)
                    snappedFrames.removeValue(forKey: windowKey)
                    snappedWindowStates.removeValue(forKey: windowKey)
                    observedSnapDividerMinimums.removeValue(forKey: windowKey)
                    removeTrackedWindow(windowKey: windowKey)
                }
            } else {
                restoreFrames.removeValue(forKey: windowKey)
                snappedFrames.removeValue(forKey: windowKey)
                snappedWindowStates.removeValue(forKey: windowKey)
                removeTrackedWindow(windowKey: windowKey)
            }
            refreshSnapDividerState()
            return
        }

        switch action {
        case .snapLeft, .snapRight:
            let shouldSaveRestoreFrame = !isTrackedSnap
            guard let visibleFrame else { return }
            let targetSide: WindowSnapSide = action == .snapLeft ? .left : .right
            let transferAction: WindowShortcutAction?
            if targetSide == .left, currentSnapRegion?.side == .left {
                transferAction = .moveLeft
            } else if targetSide == .right, currentSnapRegion?.side == .right {
                transferAction = .moveRight
            } else {
                transferAction = nil
            }
            if let transferAction,
               let currentScreen,
               destinationScreen(from: currentScreen, action: transferAction) != nil {
                moveWindow(currentFrame,
                           action: transferAction,
                           window: window,
                           application: application,
                           pid: running.processIdentifier,
                           windowKey: windowKey,
                           snapSlot: snapState?.slot ?? currentSnapRegion.flatMap { snappedSlot(for: $0) })
                return
            }
            let targetVertical: WindowSnapVertical?
            if let currentSnapRegion, let currentVertical = currentSnapRegion.vertical {
                targetVertical = currentSnapRegion.side == targetSide ? nil : currentVertical
            } else {
                targetVertical = nil
            }
            let targetAXFrame = accessibilityFrame(fromAppKitFrame: snapFrame(
                side: targetSide,
                vertical: targetVertical,
                within: visibleFrame,
                minimumSize: minimumWindowSize(of: window) ?? .zero
            ))
            if setWindowFrame(targetAXFrame, for: window, in: application, constrainedTo: visibleFrame) {
                if shouldSaveRestoreFrame {
                    restoreFrames[windowKey] = currentFrame
                }
                recordSnapState(snappedSlot(for: WindowSnapRegion(side: targetSide,
                                                                  vertical: targetVertical))!,
                                for: window,
                                pid: running.processIdentifier,
                                windowKey: windowKey,
                                targetFrame: targetAXFrame)
                DispatchQueue.main.async { [weak self] in
                    self?.refreshSnapDividerState()
                }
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
                snappedWindowStates.removeValue(forKey: windowKey)
                removeTrackedWindow(windowKey: windowKey)
                refreshSnapDividerState()
            }
        case .snapUp, .snapDown:
            return
        case .moveLeft, .moveRight, .moveUp, .moveDown:
            moveWindow(currentFrame,
                       action: action,
                       window: window,
                       application: application,
                       pid: running.processIdentifier,
                       windowKey: windowKey,
                       snapSlot: snapState?.slot ?? currentSnapRegion.flatMap { snappedSlot(for: $0) })
        }
    }

    func startSnapDividerTracking() {
        guard snapDividerController == nil else { return }
        var enhancedInterfaceValues: [pid_t: Bool] = [:]
        snapDividerController = SnapDividerController(
            onDragStarted: { [weak self] seam in
                guard let self else { return }
                self.leftMinWidth = 120
                self.rightMinWidth = 120
                self.captureSnapDividerPairBounds(for: seam)
                enhancedInterfaceValues = self.disableEnhancedInterface(for: seam)
            },
            onDrag: { [weak self] seam, position, final in
                self?.resizeSnappedWindows(along: seam, to: position, final: final)
            },
            onDragEnded: { [weak self] _ in
                self?.restoreEnhancedInterface(enhancedInterfaceValues)
                enhancedInterfaceValues.removeAll()
                self?.snapDividerPairBounds = nil
                DispatchQueue.main.async { [weak self] in
                    self?.refreshSnapDividerState()
                }
            },
            onGlobalMouseUp: { [weak self] in self?.refreshSnapDividerState() }
        )
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleScreenParametersChanged()
        }
        snapDividerRefreshTimer = Timer.scheduledTimer(withTimeInterval: 0.1,
                                                       repeats: true) { [weak self] _ in
            self?.refreshSnapDividerState()
        }
        refreshSnapDividerState()
    }

    private func captureSnapDividerPairBounds(for seam: SnapDividerSeam) {
        snapDividerPairBounds = nil
        guard seam.axis == .vertical else {
            return
        }
        let leadingGroups = seam.leadingWindowIDs.compactMap { snappedWindowGroups[$0] }
        let trailingGroups = seam.trailingWindowIDs.compactMap { snappedWindowGroups[$0] }
        guard leadingGroups.count == seam.leadingWindowIDs.count,
              trailingGroups.count == seam.trailingWindowIDs.count else {
            snapDividerPairBounds = nil
            return
        }
        let leadingFrames = leadingGroups.compactMap { group -> CGRect? in
            guard let accessibilityFrame = accessibilityFrame(of: group.element) else { return nil }
            return appKitFrame(fromAccessibilityFrame: accessibilityFrame)
        }
        let trailingFrames = trailingGroups.compactMap { group -> CGRect? in
            guard let accessibilityFrame = accessibilityFrame(of: group.element) else { return nil }
            return appKitFrame(fromAccessibilityFrame: accessibilityFrame)
        }
        guard leadingFrames.count == leadingGroups.count,
              trailingFrames.count == trailingGroups.count,
              let leftOuter = leadingFrames.map(\.minX).min(),
              let leftInner = leadingFrames.map(\.maxX).max(),
              let rightInner = trailingFrames.map(\.minX).min(),
              let rightOuter = trailingFrames.map(\.maxX).max() else {
            NSLog("DockLauncher divider: could not read AX frames to capture pair bounds")
            snapDividerPairBounds = nil
            return
        }
        let initialGap = rightInner - leftInner
        if initialGap > 0.5 {
            let midX = round(leftInner + initialGap / 2)
            guard collapseDividerPair(leadingGroups,
                                      trailingGroups,
                                      pairMinX: leftOuter,
                                      pairMaxX: rightOuter,
                                      midX: midX,
                                      displayID: seam.displayID) else {
                NSLog("DockLauncher divider: could not close the initial gap without violating window minimum sizes")
                snapDividerPairBounds = nil
                return
            }
            snapDividerController?.setPosition(midX, for: seam.pairKey)
        }
        snapDividerPairBounds = (
            pairMinX: leftOuter,
            pairMaxX: rightOuter,
            gap: 0
        )
        reconcileTrackedWindowFrames(on: seam.displayID)
    }

    private func collapseDividerPair(_ leadingGroups: [SnappedWindowGroup],
                                    _ trailingGroups: [SnappedWindowGroup],
                                    pairMinX: CGFloat,
                                    pairMaxX: CGFloat,
                                    midX: CGFloat,
                                    displayID: CGDirectDisplayID) -> Bool {
        func readFrames(_ groups: [SnappedWindowGroup]) -> [CGWindowID: CGRect]? {
            var frames: [CGWindowID: CGRect] = [:]
            for group in groups {
                guard let frame = accessibilityFrame(of: group.element) else { return nil }
                frames[group.windowID] = appKitFrame(fromAccessibilityFrame: frame)
            }
            return frames
        }

        guard let originalLeftFrames = readFrames(leadingGroups),
              let originalRightFrames = readFrames(trailingGroups) else {
            NSLog("DockLauncher divider: could not read AX frames before closing the gap")
            return false
        }
        var originalFrames = originalLeftFrames
        originalFrames.merge(originalRightFrames) { _, latest in latest }

        func applyLeftWidth(_ width: CGFloat) -> [CGWindowID: CGRect]? {
            for group in leadingGroups {
                guard let currentAXFrame = accessibilityFrame(of: group.element) else { return nil }
                let currentFrame = appKitFrame(fromAccessibilityFrame: currentAXFrame)
                var targetSize = CGSize(width: width, height: currentFrame.height)
                guard let sizeValue = AXValueCreate(.cgSize, &targetSize) else { return nil }
                let result = AXUIElementSetAttributeValue(group.element,
                                                          kAXSizeAttribute as CFString,
                                                          sizeValue)
                if result != .success {
                    NSLog("DockLauncher divider: could not size a left window while closing the gap (AX error \(result.rawValue))")
                }
                guard let actualSize = accessibilitySize(of: group.element),
                      setDividerWindowPosition(CGPoint(x: pairMinX, y: currentFrame.minY),
                                               size: actualSize,
                                               for: group.element) else {
                    return nil
                }
                if actualSize.width > width + 1 {
                    leftMinWidth = max(leftMinWidth, actualSize.width)
                }
            }
            return readFrames(leadingGroups)
        }

        func applyRightEdge(at x: CGFloat) -> [CGWindowID: CGRect]? {
            let width = pairMaxX - x
            guard width > 0 else { return nil }
            for group in trailingGroups {
                guard let currentAXFrame = accessibilityFrame(of: group.element) else { return nil }
                let currentFrame = appKitFrame(fromAccessibilityFrame: currentAXFrame)
                guard setDividerWindowPosition(CGPoint(x: x, y: currentFrame.minY),
                                               size: currentFrame.size,
                                               for: group.element) else {
                    return nil
                }
                var targetSize = CGSize(width: width, height: currentFrame.height)
                guard let sizeValue = AXValueCreate(.cgSize, &targetSize) else { return nil }
                let result = AXUIElementSetAttributeValue(group.element,
                                                          kAXSizeAttribute as CFString,
                                                          sizeValue)
                if result != .success {
                    NSLog("DockLauncher divider: could not size a right window while closing the gap (AX error \(result.rawValue))")
                }
                guard let actualSize = accessibilitySize(of: group.element) else { return nil }
                if actualSize.width > width + 1 {
                    rightMinWidth = max(rightMinWidth, actualSize.width)
                }
                let actualX = pairMaxX - actualSize.width
                guard setDividerWindowPosition(CGPoint(x: actualX, y: currentFrame.minY),
                                               size: actualSize,
                                               for: group.element) else {
                    return nil
                }
            }
            return readFrames(trailingGroups)
        }

        func outerLeftEdge(in frames: [CGWindowID: CGRect]) -> CGFloat? {
            let edges = leadingGroups.compactMap { frames[$0.windowID]?.maxX }
            guard edges.count == leadingGroups.count else { return nil }
            return edges.max()
        }

        func innerRightEdge(in frames: [CGWindowID: CGRect]) -> CGFloat? {
            let edges = trailingGroups.compactMap { frames[$0.windowID]?.minX }
            guard edges.count == trailingGroups.count else { return nil }
            return edges.min()
        }

        let requestedLeftWidth = midX - pairMinX
        guard requestedLeftWidth > 0,
              var leftFrames = applyLeftWidth(requestedLeftWidth),
              var leftEdge = outerLeftEdge(in: leftFrames),
              let firstRightFrames = applyRightEdge(at: leftEdge) else {
            restoreAndReconcileSnapDividerResize(originalFrames, displayID: displayID)
            return false
        }
        var rightFrames = firstRightFrames
        for _ in 0..<3 {
            guard let rightEdge = innerRightEdge(in: rightFrames) else {
                restoreAndReconcileSnapDividerResize(originalFrames, displayID: displayID)
                return false
            }
            if abs(rightEdge - leftEdge) <= 0.5 {
                break
            }
            let correctedLeftWidth = rightEdge - pairMinX
            guard correctedLeftWidth > 0,
                  let correctedLeftFrames = applyLeftWidth(correctedLeftWidth),
                  let correctedLeftEdge = outerLeftEdge(in: correctedLeftFrames),
                  let correctedRightFrames = applyRightEdge(at: correctedLeftEdge) else {
                restoreAndReconcileSnapDividerResize(originalFrames, displayID: displayID)
                return false
            }
            leftFrames = correctedLeftFrames
            leftEdge = correctedLeftEdge
            rightFrames = correctedRightFrames
        }
        guard let finalLeftEdge = outerLeftEdge(in: leftFrames),
              let finalRightEdge = innerRightEdge(in: rightFrames),
              abs(finalRightEdge - finalLeftEdge) <= 0.5 else {
            restoreAndReconcileSnapDividerResize(originalFrames, displayID: displayID)
            return false
        }
        return true
    }

    func stopSnapDividerTracking() {
        snapDividerRefreshTimer?.invalidate()
        snapDividerRefreshTimer = nil
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
            self.screenParametersObserver = nil
        }
        snapDividerController?.hideAll()
        snapDividerController = nil
        snapDividerPairBounds = nil
        snappedWindowGroups.removeAll()
        snappedWindowStates.removeAll()
        observedSnapDividerMinimums.removeAll()
    }

    private func handleScreenParametersChanged() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.handleScreenParametersChanged() }
            return
        }
        guard !NSScreen.screens.isEmpty else {
            snapDividerController?.hideAll()
            return
        }

        for (windowKey, state) in Array(snappedWindowStates) {
            guard NSRunningApplication(processIdentifier: state.pid)?.isTerminated == false,
                  let currentAXFrame = accessibilityFrame(of: state.element) else {
                clearSnapState(for: windowKey)
                continue
            }
            let currentFrame = appKitFrame(fromAccessibilityFrame: currentAXFrame)
            guard let targetScreen = screen(for: currentFrame),
                  let targetDisplayID = displayID(for: targetScreen) else {
                clearSnapState(for: windowKey)
                continue
            }

            let targetFrame: CGRect
            if state.slot == .maximized {
                targetFrame = targetScreen.visibleFrame
            } else if let region = state.slot.windowSnapRegion {
                targetFrame = snapFrame(side: region.side,
                                        vertical: region.vertical,
                                        within: targetScreen.visibleFrame,
                                        minimumSize: minimumWindowSize(of: state.element) ?? .zero)
            } else {
                continue
            }

            if state.displayID != targetDisplayID
                || !framesAreWithinTolerance(currentFrame, targetFrame, tolerance: 8) {
                if let restoreFrame = restoreFrames[windowKey] {
                    let mappedRestoreFrame: CGRect
                    if let sourceScreen = screen(forDisplayID: state.displayID) {
                        mappedRestoreFrame = mapFrame(restoreFrame,
                                                      from: sourceScreen.visibleFrame,
                                                      to: targetScreen.visibleFrame)
                    } else {
                        mappedRestoreFrame = clampFrame(restoreFrame,
                                                        to: targetScreen.visibleFrame)
                    }
                    restoreFrames[windowKey] = mappedRestoreFrame
                }

                let targetAXFrame = accessibilityFrame(fromAppKitFrame: targetFrame)
                if setWindowFrame(targetAXFrame,
                                  for: state.element,
                                  in: AXUIElementCreateApplication(state.pid),
                                  constrainedTo: targetScreen.visibleFrame) {
                    recordSnapState(state.slot,
                                    for: state.element,
                                    pid: state.pid,
                                    windowKey: windowKey,
                                    targetFrame: targetAXFrame)
                } else {
                    snappedWindowStates[windowKey] = SnappedWindowState(
                        slot: state.slot,
                        displayID: targetDisplayID,
                        frame: currentFrame,
                        assignedAt: ProcessInfo.processInfo.systemUptime,
                        element: state.element,
                        pid: state.pid
                    )
                    snappedFrames[windowKey] = currentAXFrame
                    if let windowID = snappedWindowGroups.first(where: { $0.value.windowKey == windowKey })?.key,
                       var group = snappedWindowGroups[windowID] {
                        group.displayID = targetDisplayID
                        group.frame = currentFrame
                        snappedWindowGroups[windowID] = group
                    }
                }
            } else if let windowID = snappedWindowGroups.first(where: { $0.value.windowKey == windowKey })?.key,
                      var group = snappedWindowGroups[windowID] {
                group.displayID = targetDisplayID
                group.frame = currentFrame
                snappedWindowGroups[windowID] = group
            }
        }
        refreshSnapDividerState()
    }

    func refreshSnapDividerState() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.refreshSnapDividerState()
            }
            return
        }
        guard let controller = snapDividerController else { return }
        guard isFeatureEnabled(.windowSnapping) else {
            controller.hideAll()
            return
        }
        if controller.isDragging {
            controller.cancelDragIfTargetsAreUnavailable(using: dragSeamTargetsAreAvailable)
            guard !controller.isDragging else { return }
        }
        refreshTrackedWindows()
        let seams = adjacentSnapDividers()
        controller.update(seams: seams)
    }

    private func dragSeamTargetsAreAvailable(_ seam: SnapDividerSeam) -> Bool {
        let windowIDs = Set(seam.leadingWindowIDs + seam.trailingWindowIDs)
        guard !windowIDs.isEmpty else { return false }

        for windowID in windowIDs {
            guard let group = snappedWindowGroups[windowID],
                  NSRunningApplication(processIdentifier: group.pid)?.isTerminated == false else {
                return false
            }

            var minimizedValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(group.element,
                                                kAXMinimizedAttribute as CFString,
                                                &minimizedValue) == .success,
                  let isMinimized = minimizedValue as? Bool,
                  !isMinimized else {
                return false
            }

            var roleValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(group.element,
                                                kAXRoleAttribute as CFString,
                                                &roleValue) == .success,
                  let role = roleValue as? String,
                  !role.isEmpty else {
                return false
            }
        }
        return true
    }

    private func activeSnapState(for windowKey: CFHashCode,
                                 frame: CGRect,
                                 displayID: CGDirectDisplayID,
                                 preserveAdjacentResize: Bool = false) -> SnappedWindowState? {
        guard let state = snappedWindowStates[windowKey] else { return nil }
        guard state.displayID == displayID else {
            clearSnapState(for: windowKey)
            return nil
        }
        let age = ProcessInfo.processInfo.systemUptime - state.assignedAt
        guard age <= 0.75
                || frameRemainsInSnapSlot(frame, state: state)
                || framesAreWithinTolerance(frame, state.frame, tolerance: 48)
                || (preserveAdjacentResize
                    && hasAdjacentTrackedWindow(windowKey: windowKey,
                                                frame: frame,
                                                displayID: displayID)) else {
            clearSnapState(for: windowKey)
            return nil
        }
        return state
    }

    private func hasAdjacentTrackedWindow(windowKey: CFHashCode,
                                          frame: CGRect,
                                          displayID: CGDirectDisplayID) -> Bool {
        guard let (windowID, originalGroup) = snappedWindowGroups.first(where: {
            $0.value.windowKey == windowKey
        }) else {
            return false
        }
        var group = originalGroup
        group.frame = frame
        return snappedWindowGroups.contains { candidateID, candidate in
            guard candidateID != windowID, candidate.displayID == displayID else { return false }
            return verticalSeamCandidate(group, candidate) != nil
                || horizontalSeamCandidate(group, candidate) != nil
        }
    }

    private func frameRemainsInSnapSlot(_ frame: CGRect, state: SnappedWindowState) -> Bool {
        guard state.slot != .maximized,
              let display = screen(forDisplayID: state.displayID),
              let region = state.slot.windowSnapRegion else {
            return false
        }
        let expected = snapFrame(side: region.side,
                                 vertical: region.vertical,
                                 within: display.visibleFrame,
                                 minimumSize: .zero)
        let intersection = frame.intersection(expected)
        guard !intersection.isNull, frame.width > 0, frame.height > 0 else { return false }
        let overlapRatio = (intersection.width * intersection.height)
            / min(frame.width * frame.height, expected.width * expected.height)
        let edgeTolerance: CGFloat = 48
        let horizontalAligned = region.side == .left
            ? abs(frame.minX - expected.minX) <= edgeTolerance
            : abs(frame.maxX - expected.maxX) <= edgeTolerance
        let verticalAligned: Bool
        switch region.vertical {
        case .upper:
            verticalAligned = abs(frame.maxY - expected.maxY) <= edgeTolerance
        case .lower:
            verticalAligned = abs(frame.minY - expected.minY) <= edgeTolerance
        case nil:
            verticalAligned = abs(frame.minY - expected.minY) <= edgeTolerance
                && abs(frame.maxY - expected.maxY) <= edgeTolerance
        }
        return overlapRatio >= 0.35
            && horizontalAligned
            && verticalAligned
    }

    private func clearSnapState(for windowKey: CFHashCode) {
        restoreFrames.removeValue(forKey: windowKey)
        snappedFrames.removeValue(forKey: windowKey)
        snappedWindowStates.removeValue(forKey: windowKey)
        observedSnapDividerMinimums.removeValue(forKey: windowKey)
        removeTrackedWindow(windowKey: windowKey)
    }

    private func recordSnapState(_ slot: SnappedWindowSlot,
                                 for window: AXUIElement,
                                 pid: pid_t,
                                 windowKey: CFHashCode,
                                 targetFrame: CGRect) {
        let targetAppKitFrame = appKitFrame(fromAccessibilityFrame: targetFrame)
        let actualAXFrame = accessibilityFrame(of: window) ?? targetFrame
        let actualFrame = appKitFrame(fromAccessibilityFrame: actualAXFrame)
        let trackedFrame = actualFrame
        guard let display = screen(for: targetAppKitFrame),
              let screenID = displayID(for: display) else {
            NSLog("DockLauncher: could not determine the display for the snapped window")
            return
        }
        snappedFrames[windowKey] = actualAXFrame
        snappedWindowStates[windowKey] = SnappedWindowState(slot: slot,
                                                            displayID: screenID,
                                                            frame: trackedFrame,
                                                            assignedAt: ProcessInfo.processInfo.systemUptime,
                                                            element: window,
                                                            pid: pid)
        removeTrackedWindow(windowKey: windowKey)
        guard slot != .maximized else {
            refreshSnapDividerState()
            return
        }
        guard let windowID = windowID(for: window, pid: pid, frame: actualFrame) else {
            NSLog("DockLauncher: could not identify the snapped window for divider tracking")
            refreshSnapDividerState()
            return
        }
        snappedWindowGroups[windowID] = SnappedWindowGroup(element: window,
                                                           pid: pid,
                                                           windowID: windowID,
                                                           windowKey: windowKey,
                                                           displayID: screenID,
                                                           slot: slot,
                                                           frame: trackedFrame)
        refreshSnapDividerState()
    }

    private func removeTrackedWindow(windowKey: CFHashCode) {
        snappedWindowGroups = snappedWindowGroups.filter { $0.value.windowKey != windowKey }
    }

    private func discardStaleTrackedWindow(_ windowID: CGWindowID) {
        guard let group = snappedWindowGroups.removeValue(forKey: windowID) else { return }
        restoreFrames.removeValue(forKey: group.windowKey)
        snappedFrames.removeValue(forKey: group.windowKey)
        snappedWindowStates.removeValue(forKey: group.windowKey)
        observedSnapDividerMinimums.removeValue(forKey: group.windowKey)
    }

    private func refreshTrackedWindows() {
        for windowID in Array(snappedWindowGroups.keys) {
            guard var group = snappedWindowGroups[windowID] else { continue }
            if NSRunningApplication(processIdentifier: group.pid)?.isTerminated != false {
                discardStaleTrackedWindow(windowID)
                continue
            }
            var minimizedValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(group.element,
                                             kAXMinimizedAttribute as CFString,
                                             &minimizedValue) == .success,
               minimizedValue as? Bool == true {
                discardStaleTrackedWindow(windowID)
                continue
            }
            guard let axFrame = accessibilityFrame(of: group.element) else {
                discardStaleTrackedWindow(windowID)
                continue
            }
            let frame = appKitFrame(fromAccessibilityFrame: axFrame)
            guard let state = activeSnapState(for: group.windowKey,
                                              frame: frame,
                                              displayID: group.displayID,
                                              preserveAdjacentResize: true) else {
                discardStaleTrackedWindow(windowID)
                continue
            }
            let age = ProcessInfo.processInfo.systemUptime - state.assignedAt
            if age > 0.75 {
                guard let display = screen(for: frame),
                      displayID(for: display) == group.displayID else {
                    discardStaleTrackedWindow(windowID)
                    continue
                }
            }
            group.displayID = state.displayID
            let boundsAreSettled = framesAreWithinTolerance(frame, state.frame, tolerance: 48)
                || frameRemainsInSnapSlot(frame, state: state)
            group.frame = age <= 0.75 && !boundsAreSettled ? state.frame : frame
            snappedWindowGroups[windowID] = group
            if age > 0.75,
               hasAdjacentTrackedWindow(windowKey: group.windowKey,
                                        frame: frame,
                                        displayID: group.displayID),
               let currentState = snappedWindowStates[group.windowKey] {
                snappedWindowStates[group.windowKey] = SnappedWindowState(
                    slot: currentState.slot,
                    displayID: currentState.displayID,
                    frame: frame,
                    assignedAt: ProcessInfo.processInfo.systemUptime,
                    element: currentState.element,
                    pid: currentState.pid
                )
            }
        }
    }

    private func adjacentSnapDividers() -> [SnapDividerSeam] {
        var candidates: [SnapDividerCandidate] = []
        let currentSpaceWindows = currentSpaceWindowList()
        if let currentSpaceWindows {
            registerAdjacentWindowPairs(from: currentSpaceWindows)
        }
        let visibleGroups = snappedWindowGroups.values.filter { group in
            group.frame.width >= 120
                && group.frame.height >= 120
                && NSRunningApplication(processIdentifier: group.pid)?.isHidden != true
        }
        let groupsByDisplay = Dictionary(grouping: visibleGroups, by: \.displayID)

        for (displayID, groups) in groupsByDisplay {
            guard screen(forDisplayID: displayID) != nil else { continue }
            for firstIndex in groups.indices {
                for secondIndex in groups.indices where secondIndex > firstIndex {
                    let first = groups[firstIndex]
                    let second = groups[secondIndex]
                    if let candidate = verticalSeamCandidate(first, second) {
                        candidates.append(candidate)
                    }
                    if let candidate = horizontalSeamCandidate(first, second) {
                        candidates.append(candidate)
                    }
                }
            }
        }

        let sorted = candidates.sorted {
            if $0.displayID != $1.displayID { return $0.displayID < $1.displayID }
            if $0.axis != $1.axis { return $0.axis == .vertical }
            return $0.position < $1.position
        }
        var clusters: [[SnapDividerCandidate]] = []
        for candidate in sorted {
            if let lastIndex = clusters.indices.last,
               let last = clusters[lastIndex].last,
               last.displayID == candidate.displayID,
               last.axis == candidate.axis,
               abs(last.position - candidate.position) <= 8 {
                clusters[lastIndex].append(candidate)
            } else {
                clusters.append([candidate])
            }
        }

        return clusters.compactMap { cluster in
            guard let first = cluster.first else { return nil }
            guard let display = screen(forDisplayID: first.displayID) else { return nil }
            let visible = display.visibleFrame
            let requestedPosition = cluster.map(\.position).reduce(0, +) / CGFloat(cluster.count)
            let position: CGFloat
            let spanStart: CGFloat
            let spanEnd: CGFloat
            switch first.axis {
            case .vertical:
                position = min(max(requestedPosition, visible.minX), visible.maxX)
                spanStart = max(cluster.map(\.spanStart).min() ?? 0, visible.minY)
                spanEnd = min(cluster.map(\.spanEnd).max() ?? 0, visible.maxY)
            case .horizontal:
                position = min(max(requestedPosition, visible.minY), visible.maxY)
                spanStart = max(cluster.map(\.spanStart).min() ?? 0, visible.minX)
                spanEnd = min(cluster.map(\.spanEnd).max() ?? 0, visible.maxX)
            }
            guard spanEnd - spanStart > 8 else { return nil }
            let leadingIDs = Array(Set(cluster.map(\.leadingWindowID))).sorted()
            let trailingIDs = Array(Set(cluster.map(\.trailingWindowID))).sorted()
            let id = "\(first.displayID)-\(first.axis == .vertical ? "v" : "h")-\(Int(position.rounded()))"
            let pillFrame: CGRect
            switch first.axis {
            case .vertical:
                pillFrame = CGRect(x: position - 5,
                                   y: (spanStart + spanEnd) / 2 - 26,
                                   width: 10,
                                   height: 52)
            case .horizontal:
                pillFrame = CGRect(x: (spanStart + spanEnd) / 2 - 26,
                                   y: position - 5,
                                   width: 52,
                                   height: 10)
            }
            return SnapDividerSeam(id: id,
                                   displayID: first.displayID,
                                   axis: first.axis,
                                   isUnoccluded: seamIsUnoccluded(leadingIDs: leadingIDs,
                                                                  trailingIDs: trailingIDs,
                                                                  pillFrame: pillFrame,
                                                                  windows: currentSpaceWindows),
                                   position: position,
                                   spanStart: spanStart,
                                   spanEnd: spanEnd,
                                   leadingWindowIDs: leadingIDs,
                                   trailingWindowIDs: trailingIDs)
        }
    }

    private func verticalSeamCandidate(_ first: SnappedWindowGroup,
                                       _ second: SnappedWindowGroup) -> SnapDividerCandidate? {
        guard first.frame.width >= 120,
              first.frame.height >= 120,
              second.frame.width >= 120,
              second.frame.height >= 120 else {
            return nil
        }
        let left = first.frame.minX <= second.frame.minX ? first : second
        let right = left.windowID == first.windowID ? second : first
        let gap = right.frame.minX - left.frame.maxX
        let overlapStart = max(left.frame.minY, right.frame.minY)
        let overlapEnd = min(left.frame.maxY, right.frame.maxY)
        let overlapRatio = (overlapEnd - overlapStart) / min(left.frame.height, right.frame.height)
        guard gap >= -2, gap <= 24, overlapRatio >= 0.6 else { return nil }
        return SnapDividerCandidate(displayID: left.displayID,
                                    axis: .vertical,
                                    position: (left.frame.maxX + right.frame.minX) / 2,
                                    spanStart: overlapStart,
                                    spanEnd: overlapEnd,
                                    leadingWindowID: left.windowID,
                                    trailingWindowID: right.windowID)
    }

    private func horizontalSeamCandidate(_ first: SnappedWindowGroup,
                                         _ second: SnappedWindowGroup) -> SnapDividerCandidate? {
        let tolerance: CGFloat = 24
        let overlapStart = max(first.frame.minX, second.frame.minX)
        let overlapEnd = min(first.frame.maxX, second.frame.maxX)
        guard overlapEnd - overlapStart > 8 else { return nil }
        if abs(first.frame.minY - second.frame.maxY) <= tolerance {
            return SnapDividerCandidate(displayID: first.displayID,
                                        axis: .horizontal,
                                        position: (first.frame.minY + second.frame.maxY) / 2,
                                        spanStart: overlapStart,
                                        spanEnd: overlapEnd,
                                        leadingWindowID: first.windowID,
                                        trailingWindowID: second.windowID)
        }
        if abs(second.frame.minY - first.frame.maxY) <= tolerance {
            return SnapDividerCandidate(displayID: first.displayID,
                                        axis: .horizontal,
                                        position: (second.frame.minY + first.frame.maxY) / 2,
                                        spanStart: overlapStart,
                                        spanEnd: overlapEnd,
                                        leadingWindowID: second.windowID,
                                        trailingWindowID: first.windowID)
        }
        return nil
    }

    private func currentSpaceWindowList() -> [CurrentSpaceWindow]? {
        guard let windowInfo = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
            as? [[String: Any]] else {
            NSLog("DockLauncher: could not read current-Space window list for snap dividers")
            return nil
        }
        let dockLauncherPID = ProcessInfo.processInfo.processIdentifier
        return windowInfo.enumerated().compactMap { order, info in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid != dockLauncherPID,
                  let number = info[kCGWindowNumber as String] as? NSNumber,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: NSNumber] else {
                return nil
            }
            let accessibilityFrame = CGRect(x: bounds["X"]?.doubleValue ?? 0,
                                            y: bounds["Y"]?.doubleValue ?? 0,
                                            width: bounds["Width"]?.doubleValue ?? 0,
                                            height: bounds["Height"]?.doubleValue ?? 0)
            guard accessibilityFrame.width >= 120,
                  accessibilityFrame.height >= 120 else {
                return nil
            }
            return CurrentSpaceWindow(pid: pid,
                                      id: CGWindowID(number.uint32Value),
                                      frame: appKitFrame(fromAccessibilityFrame: accessibilityFrame),
                                      order: order)
        }
    }

    private func registerAdjacentWindowPairs(from windows: [CurrentSpaceWindow]) {
        let displayWindows = windows.compactMap { window -> (CGDirectDisplayID, CurrentSpaceWindow)? in
            guard let display = screen(for: window.frame),
                  let displayID = displayID(for: display) else {
                return nil
            }
            return (displayID, window)
        }
        let windowsByDisplay = Dictionary(grouping: displayWindows, by: { $0.0 })

        for (displayID, entries) in windowsByDisplay {
            let candidates = entries.map(\.1)
            for firstIndex in candidates.indices {
                for secondIndex in candidates.indices where secondIndex > firstIndex {
                    let first = candidates[firstIndex]
                    let second = candidates[secondIndex]
                    let left = first.frame.minX <= second.frame.minX ? first : second
                    let right = left.id == first.id ? second : first
                    let gap = right.frame.minX - left.frame.maxX
                    let overlap = max(0, min(left.frame.maxY, right.frame.maxY)
                        - max(left.frame.minY, right.frame.minY))
                    let overlapRatio = overlap / min(left.frame.height, right.frame.height)
                    guard gap >= -2, gap <= 24, overlapRatio >= 0.6,
                          let leftGroup = trackedWindowGroup(for: left,
                                                            displayID: displayID,
                                                            slot: .leftHalf),
                          let rightGroup = trackedWindowGroup(for: right,
                                                             displayID: displayID,
                                                             slot: .rightHalf) else {
                        continue
                    }
                    snappedWindowGroups[leftGroup.windowID] = leftGroup
                    snappedWindowGroups[rightGroup.windowID] = rightGroup
                }
            }
        }
    }

    private func trackedWindowGroup(for window: CurrentSpaceWindow,
                                    displayID: CGDirectDisplayID,
                                    slot: SnappedWindowSlot) -> SnappedWindowGroup? {
        if let group = snappedWindowGroups[window.id], group.pid == window.pid {
            return group
        }
        let existing = snappedWindowGroups.first { _, group in
            group.pid == window.pid && windowFramesAreClose(group.frame, window.frame)
        }
        if let existing {
            var group = existing.value
            group.frame = accessibilityFrame(of: group.element)
                .map(appKitFrame(fromAccessibilityFrame:)) ?? window.frame
            group.displayID = displayID
            return group
        }

        let application = AXUIElementCreateApplication(window.pid)
        var windowsValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application,
                                            kAXWindowsAttribute as CFString,
                                            &windowsValue) == .success,
              let elements = windowsValue as? [AXUIElement] else {
            return nil
        }

        let matchingElement = elements.compactMap { element -> (AXUIElement, CGRect, CGRect, CGFloat)? in
            guard let axFrame = accessibilityFrame(of: element) else { return nil }
            let frame = appKitFrame(fromAccessibilityFrame: axFrame)
            guard windowID(for: element, pid: window.pid, frame: frame) == window.id else {
                return nil
            }
            return (element, axFrame, frame, frameDistance(frame, from: window.frame))
        }.min { $0.3 < $1.3 }
        guard let (element, axFrame, frame, _) = matchingElement else { return nil }

        let windowKey = CFHash(element)
        let group = SnappedWindowGroup(element: element,
                                       pid: window.pid,
                                       windowID: window.id,
                                       windowKey: windowKey,
                                       displayID: displayID,
                                       slot: slot,
                                       frame: frame)
        snappedFrames[windowKey] = axFrame
        if snappedWindowStates[windowKey] == nil {
            snappedWindowStates[windowKey] = SnappedWindowState(
                slot: slot,
                displayID: displayID,
                frame: frame,
                assignedAt: ProcessInfo.processInfo.systemUptime,
                element: element,
                pid: window.pid
            )
        }
        return group
    }

    private func seamIsUnoccluded(leadingIDs: [CGWindowID],
                                  trailingIDs: [CGWindowID],
                                  pillFrame: CGRect,
                                  windows: [CurrentSpaceWindow]?) -> Bool {
        guard let windows else { return true }
        let seamIDs = Set(leadingIDs + trailingIDs)
        let seamGroups = snappedWindowGroups.values.filter { seamIDs.contains($0.windowID) }
        let participatingWindowIDs = Set(seamGroups.compactMap {
            currentSpaceWindow(for: $0, in: windows)?.id
        })
        guard !participatingWindowIDs.isEmpty else { return true }
        let seamOrders = windows.filter { participatingWindowIDs.contains($0.id) }.map(\.order)
        guard let frontmostSeamOrder = seamOrders.min() else { return false }
        return !windows.contains { window in
            guard window.order < frontmostSeamOrder,
                  window.frame.intersects(pillFrame),
                  !participatingWindowIDs.contains(window.id) else {
                return false
            }
            return !seamGroups.contains { group in
                guard window.pid == group.pid else { return false }
                let overlap = window.frame.intersection(group.frame)
                return !overlap.isNull && overlap.width > 0 && overlap.height > 0
            }
        }
    }

    private func currentSpaceWindow(for group: SnappedWindowGroup,
                                    in windows: [CurrentSpaceWindow]) -> CurrentSpaceWindow? {
        if let exactMatch = windows.first(where: {
            $0.id == group.windowID
                && $0.pid == group.pid
                && windowFramesAreClose($0.frame, group.frame)
        }) {
            return exactMatch
        }
        return windows
            .filter { $0.pid == group.pid && windowFramesAreClose($0.frame, group.frame) }
            .min { first, second in
                frameDistance(first.frame, from: group.frame) < frameDistance(second.frame, from: group.frame)
            }
    }

    private func frameDistance(_ first: CGRect, from second: CGRect) -> CGFloat {
        abs(first.minX - second.minX)
            + abs(first.minY - second.minY)
            + abs(first.width - second.width)
            + abs(first.height - second.height)
    }

    private func disableEnhancedInterface(for seam: SnapDividerSeam) -> [pid_t: Bool] {
        let windowIDs = Set(seam.leadingWindowIDs + seam.trailingWindowIDs)
        let processIDs = Set(windowIDs.compactMap { snappedWindowGroups[$0]?.pid })
        var originalValues: [pid_t: Bool] = [:]
        let attribute = "AXEnhancedUserInterface" as CFString
        for pid in processIDs {
            let application = AXUIElementCreateApplication(pid)
            var value: CFTypeRef?
            let readResult = AXUIElementCopyAttributeValue(application, attribute, &value)
            guard readResult == .success else {
                NSLog("DockLauncher divider: could not read AXEnhancedUserInterface for process \(pid) (AX error \(readResult.rawValue))")
                continue
            }
            guard value as? Bool == true else { continue }
            let setResult = AXUIElementSetAttributeValue(application,
                                                         attribute,
                                                         kCFBooleanFalse)
            if setResult == .success {
                originalValues[pid] = true
            } else {
                NSLog("DockLauncher divider: could not disable AXEnhancedUserInterface for process \(pid) (AX error \(setResult.rawValue))")
            }
        }
        return originalValues
    }

    private func restoreEnhancedInterface(_ originalValues: [pid_t: Bool]) {
        let attribute = "AXEnhancedUserInterface" as CFString
        for (pid, wasEnabled) in originalValues where wasEnabled {
            let application = AXUIElementCreateApplication(pid)
            let result = AXUIElementSetAttributeValue(application,
                                                      attribute,
                                                      kCFBooleanTrue)
            if result != .success {
                NSLog("DockLauncher divider: could not restore AXEnhancedUserInterface for process \(pid) (AX error \(result.rawValue))")
            }
        }
    }

    private func setDividerWindowFrame(_ targetFrame: CGRect,
                                       currentFrame: CGRect,
                                       for window: AXUIElement,
                                       in application: AXUIElement,
                                       anchorAtMaxX: Bool,
                                       anchorAtMaxY: Bool) -> (accessibility: CGRect, appKit: CGRect)? {
        var targetSize = targetFrame.size
        guard let sizeValue = AXValueCreate(.cgSize, &targetSize) else {
            NSLog("DockLauncher divider: could not create the target window size")
            return nil
        }

        func setPosition(for appKitFrame: CGRect) -> Bool {
            var position = accessibilityFrame(fromAppKitFrame: appKitFrame).origin
            guard let positionValue = AXValueCreate(.cgPoint, &position) else {
                NSLog("DockLauncher divider: could not create the target window position")
                return false
            }
            let result = AXUIElementSetAttributeValue(window,
                                                      kAXPositionAttribute as CFString,
                                                      positionValue)
            guard result == .success else {
                NSLog("DockLauncher divider: could not set the dragged window position (AX error \(result.rawValue))")
                return false
            }
            return true
        }

        func anchoredFrame(for accessibilityFrame: CGRect) -> CGRect {
            let actualFrame = appKitFrame(fromAccessibilityFrame: accessibilityFrame)
            return CGRect(x: anchorAtMaxX ? targetFrame.maxX - actualFrame.width : targetFrame.minX,
                          y: anchorAtMaxY ? targetFrame.maxY - actualFrame.height : targetFrame.minY,
                          width: actualFrame.width,
                          height: actualFrame.height)
        }

        let isShrinking = targetFrame.width < currentFrame.width
        if isShrinking {
            let result = AXUIElementSetAttributeValue(window,
                                                      kAXSizeAttribute as CFString,
                                                      sizeValue)
            if result != .success {
                NSLog("DockLauncher divider: could not shrink a dragged window (AX error \(result.rawValue))")
            }
            guard let resizedFrame = accessibilityFrame(of: window),
                  setPosition(for: anchoredFrame(for: resizedFrame)) else {
                return nil
            }
        } else {
            guard setPosition(for: targetFrame) else { return nil }
            let result = AXUIElementSetAttributeValue(window,
                                                      kAXSizeAttribute as CFString,
                                                      sizeValue)
            if result != .success {
                NSLog("DockLauncher divider: could not grow a dragged window (AX error \(result.rawValue))")
            }
            guard let resizedFrame = accessibilityFrame(of: window) else { return nil }
            let anchored = anchoredFrame(for: resizedFrame)
            let current = appKitFrame(fromAccessibilityFrame: resizedFrame)
            if abs(current.minX - anchored.minX) > 2 || abs(current.minY - anchored.minY) > 2 {
                guard setPosition(for: anchored) else { return nil }
            }
        }

        guard let actualAXFrame = accessibilityFrame(of: window) else { return nil }
        return (actualAXFrame, appKitFrame(fromAccessibilityFrame: actualAXFrame))
    }

    private func setDividerWindowPosition(_ position: CGPoint,
                                          size: CGSize,
                                          for window: AXUIElement) -> Bool {
        var accessibilityPosition = accessibilityFrame(
            fromAppKitFrame: CGRect(origin: position, size: size)
        ).origin
        guard let positionValue = AXValueCreate(.cgPoint, &accessibilityPosition) else {
            NSLog("DockLauncher divider: could not create the constrained window position")
            return false
        }
        let result = AXUIElementSetAttributeValue(window,
                                                  kAXPositionAttribute as CFString,
                                                  positionValue)
        guard result == .success else {
            NSLog("DockLauncher divider: could not apply the constrained window position (AX error \(result.rawValue))")
            return false
        }
        return true
    }

    private func resizeSnappedWindows(along seam: SnapDividerSeam,
                                      to requestedPosition: CGFloat,
                                      final: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let display = screen(forDisplayID: seam.displayID) else { return }
        let visible = display.visibleFrame
        let leadingIDs = Set(seam.leadingWindowIDs)
        let trailingIDs = Set(seam.trailingWindowIDs)
        let leadingGroups = leadingIDs.compactMap { snappedWindowGroups[$0] }
        let trailingGroups = trailingIDs.compactMap { snappedWindowGroups[$0] }
        guard !leadingGroups.isEmpty, !trailingGroups.isEmpty else { return }
        if seam.axis == .vertical, snapDividerPairBounds == nil {
            NSLog("DockLauncher divider: skipping drag because exact AX pair bounds are unavailable")
            return
        }
        guard let leftOuter = leadingGroups.map(\.frame.minX).min(),
              let leftInner = leadingGroups.map(\.frame.maxX).max(),
              let rightInner = trailingGroups.map(\.frame.minX).min(),
              let rightOuter = trailingGroups.map(\.frame.maxX).max() else {
            return
        }
        let pairBounds = snapDividerPairBounds ?? (
            pairMinX: leftOuter,
            pairMaxX: rightOuter,
            gap: max(0, rightInner - leftInner)
        )
        let pairMinX = pairBounds.pairMinX
        let pairMaxX = pairBounds.pairMaxX
        let gap = pairBounds.gap
        let halfGap = gap / 2

        let displayMinimum: CGFloat
        let displayMaximum: CGFloat
        let constraintMinimum: CGFloat
        let constraintMaximum: CGFloat
        switch seam.axis {
        case .vertical:
            displayMinimum = pairMinX + leftMinWidth + halfGap
            displayMaximum = pairMaxX - rightMinWidth - halfGap
            constraintMinimum = leadingGroups.map { group in
                let observedMinimum = observedSnapDividerMinimums[group.windowKey]?.width ?? 0
                let reportedMinimum = minimumWindowSize(of: group.element)?.width ?? 0
                return pairMinX + max(observedMinimum, reportedMinimum, leftMinWidth) + halfGap
            }.max() ?? displayMinimum
            constraintMaximum = trailingGroups.map { group in
                let observedMinimum = observedSnapDividerMinimums[group.windowKey]?.width ?? 0
                let reportedMinimum = minimumWindowSize(of: group.element)?.width ?? 0
                return pairMaxX - max(observedMinimum, reportedMinimum, rightMinWidth) - halfGap
            }.min() ?? displayMaximum
        case .horizontal:
            displayMinimum = visible.minY + visible.height * 0.2
            displayMaximum = visible.maxY - visible.height * 0.2
            constraintMinimum = trailingGroups.map { group in
                min(max(group.frame.minY, visible.minY), visible.maxY)
                    + resizeMinimumDimension(of: group.element,
                                             windowKey: group.windowKey,
                                             axis: .horizontal,
                                             visibleFrame: visible)
            }.max() ?? visible.minY
            constraintMaximum = leadingGroups.map { group in
                min(max(group.frame.maxY, visible.minY), visible.maxY)
                    - resizeMinimumDimension(of: group.element,
                                             windowKey: group.windowKey,
                                             axis: .horizontal,
                                             visibleFrame: visible)
            }.min() ?? visible.maxY
        }
        let minimumPosition = max(displayMinimum, constraintMinimum)
        let maximumPosition = min(displayMaximum, constraintMaximum)
        guard minimumPosition <= maximumPosition else { return }
        let position = min(max(requestedPosition, minimumPosition), maximumPosition)
        let movingRight = seam.axis == .vertical && position > seam.position
        snapDividerController?.setPosition(position, for: seam.pairKey)
        if !final, abs(position - seam.position) < 0.5 { return }
        if !final, now - lastSnapDividerResizeTime < 1.0 / 60.0 { return }
        lastSnapDividerResizeTime = now

        var targetFrames: [CGWindowID: CGRect] = [:]
        for (windowID, group) in snappedWindowGroups where leadingIDs.contains(windowID)
            || trailingIDs.contains(windowID) {
            var frame = group.frame
            if leadingIDs.contains(windowID) {
                switch seam.axis {
                case .vertical:
                    frame.origin.x = pairMinX
                    frame.size.width = position - halfGap - pairMinX
                case .horizontal:
                    frame.origin.y = position
                    let top = min(max(group.frame.maxY, position), visible.maxY)
                    frame.size.height = top - position
                }
            } else {
                switch seam.axis {
                case .vertical:
                    frame.origin.x = position + halfGap
                    frame.size.width = pairMaxX - frame.minX
                case .horizontal:
                    frame.origin.y = min(max(frame.minY, visible.minY), position)
                    frame.size.height = position - frame.minY
                }
            }
            guard frame.width > 0, frame.height > 0,
                  frame.minX >= visible.minX - 1,
                  frame.maxX <= visible.maxX + 1,
                  frame.minY >= visible.minY - 1,
                  frame.maxY <= visible.maxY + 1 else {
                return
            }
            targetFrames[windowID] = frame
        }

        guard targetFrames.count == leadingIDs.union(trailingIDs).count else { return }
        let originalFrames = Dictionary(uniqueKeysWithValues: targetFrames.keys.compactMap { id in
            snappedWindowGroups[id].map { (id, $0.frame) }
        })
        var acceptedFrames: [CGWindowID: (CGRect, CGRect)] = [:]
        if seam.axis == .vertical {
            guard let resizedFrames = resizeVerticalSnapDividerWindows(
                targetFrames: targetFrames,
                leadingIDs: leadingIDs,
                trailingIDs: trailingIDs,
                visibleFrame: visible,
                pairMinX: pairMinX,
                pairMaxX: pairMaxX,
                gap: gap,
                movingRight: movingRight,
                position: position
            ) else {
                restoreAndReconcileSnapDividerResize(originalFrames, displayID: seam.displayID)
                return
            }
            acceptedFrames = resizedFrames
        } else {
            for (windowID, targetFrame) in targetFrames {
                guard let group = snappedWindowGroups[windowID] else { continue }
                let application = AXUIElementCreateApplication(group.pid)
                guard let currentAXFrame = accessibilityFrame(of: group.element) else {
                    restoreAndReconcileSnapDividerResize(originalFrames, displayID: seam.displayID)
                    return
                }
                let isLeading = leadingIDs.contains(windowID)
                guard let appliedFrame = setDividerWindowFrame(
                    targetFrame,
                    currentFrame: appKitFrame(fromAccessibilityFrame: currentAXFrame),
                    for: group.element,
                    in: application,
                    anchorAtMaxX: false,
                    anchorAtMaxY: isLeading
                ) else {
                    restoreAndReconcileSnapDividerResize(originalFrames, displayID: seam.displayID)
                    return
                }
                let actualAXFrame = appliedFrame.accessibility
                let actualFrame = appliedFrame.appKit
                let minimumDimension = resizeMinimumDimension(of: group.element,
                                                              windowKey: group.windowKey,
                                                              axis: .horizontal,
                                                              visibleFrame: visible)
                let isWithinDisplay = actualFrame.minX >= visible.minX - 2
                    && actualFrame.maxX <= visible.maxX + 2
                    && actualFrame.minY >= visible.minY - 2
                    && actualFrame.maxY <= visible.maxY + 2
                let currentDimension = actualFrame.height
                let targetDimension = targetFrame.height
                if currentDimension > targetDimension + 8 {
                    learnSnapDividerMinimum(for: group.windowKey,
                                            axis: .horizontal,
                                            dimension: currentDimension)
                }
                let targetSeamPosition = isLeading ? targetFrame.minY : targetFrame.maxY
                let actualSeamPosition = isLeading ? actualFrame.minY : actualFrame.maxY
                guard isWithinDisplay,
                      currentDimension + 2 >= minimumDimension,
                      abs(actualSeamPosition - targetSeamPosition) <= 8 else {
                    restoreAndReconcileSnapDividerResize(originalFrames, displayID: seam.displayID)
                    return
                }
                acceptedFrames[windowID] = (actualAXFrame, actualFrame)
            }
        }

        let resultingPositions: [CGFloat]
        switch seam.axis {
        case .vertical:
            resultingPositions = leadingIDs.compactMap { acceptedFrames[$0]?.1.maxX }
                + trailingIDs.compactMap { acceptedFrames[$0]?.1.minX }
        case .horizontal:
            resultingPositions = leadingIDs.compactMap { acceptedFrames[$0]?.1.minY }
                + trailingIDs.compactMap { acceptedFrames[$0]?.1.maxY }
        }
        guard let lowestPosition = resultingPositions.min(),
              let highestPosition = resultingPositions.max(),
              highestPosition - lowestPosition <= 8 else {
            restoreAndReconcileSnapDividerResize(originalFrames, displayID: seam.displayID)
            return
        }

        for (windowID, (actualAXFrame, actualFrame)) in acceptedFrames {
            guard var group = snappedWindowGroups[windowID] else { continue }
            group.frame = actualFrame
            snappedWindowGroups[windowID] = group
            snappedFrames[group.windowKey] = actualAXFrame
            snappedWindowStates[group.windowKey] = SnappedWindowState(
                slot: group.slot,
                displayID: group.displayID,
                frame: actualFrame,
                assignedAt: ProcessInfo.processInfo.systemUptime,
                element: group.element,
                pid: group.pid
            )
        }

        let actualPosition = resultingPositions.reduce(0, +) / CGFloat(resultingPositions.count)
        snapDividerController?.setPosition(actualPosition, for: seam.pairKey)

        if final {
            refreshTrackedWindows()
            snapDividerController?.update(seams: adjacentSnapDividers())
        }
    }

    private func resizeVerticalSnapDividerWindows(
        targetFrames: [CGWindowID: CGRect],
        leadingIDs: Set<CGWindowID>,
        trailingIDs: Set<CGWindowID>,
        visibleFrame: CGRect,
        pairMinX: CGFloat,
        pairMaxX: CGFloat,
        gap: CGFloat,
        movingRight: Bool,
        position: CGFloat
    ) -> [CGWindowID: (CGRect, CGRect)]? {
        let halfGap = gap / 2

        func applyLeftSide(width: CGFloat) -> [CGWindowID: (CGRect, CGRect)]? {
            var frames: [CGWindowID: (CGRect, CGRect)] = [:]
            for windowID in leadingIDs.sorted() {
                guard var targetFrame = targetFrames[windowID] else { return nil }
                guard let group = snappedWindowGroups[windowID],
                      let currentAXFrame = accessibilityFrame(of: group.element) else {
                    return nil
                }
                let currentFrame = appKitFrame(fromAccessibilityFrame: currentAXFrame)
                targetFrame.origin.x = pairMinX
                targetFrame.size.width = width
                var targetSize = targetFrame.size
                guard let sizeValue = AXValueCreate(.cgSize, &targetSize) else { return nil }
                let result = AXUIElementSetAttributeValue(group.element,
                                                          kAXSizeAttribute as CFString,
                                                          sizeValue)
                if result != .success {
                    NSLog("DockLauncher divider: could not set a dragged left window size (AX error \(result.rawValue))")
                }
                guard let actualSize = accessibilitySize(of: group.element) else { return nil }
                if actualSize.width > width + 1 {
                    leftMinWidth = max(leftMinWidth, actualSize.width)
                }
                if abs(currentFrame.minX - pairMinX) > 0.5
                    || abs(currentFrame.minY - targetFrame.minY) > 0.5 {
                    guard setDividerWindowPosition(CGPoint(x: pairMinX, y: targetFrame.minY),
                                                   size: actualSize,
                                                   for: group.element) else {
                        return nil
                    }
                }
                guard let actualAXFrame = accessibilityFrame(of: group.element) else { return nil }
                frames[windowID] = (actualAXFrame, appKitFrame(fromAccessibilityFrame: actualAXFrame))
            }
            return frames
        }

        func applyRightSide(x: CGFloat,
                            width: CGFloat) -> [CGWindowID: (CGRect, CGRect)]? {
            var frames: [CGWindowID: (CGRect, CGRect)] = [:]
            for windowID in trailingIDs.sorted() {
                guard var targetFrame = targetFrames[windowID],
                      let group = snappedWindowGroups[windowID],
                      let currentAXFrame = accessibilityFrame(of: group.element) else {
                    return nil
                }
                let currentFrame = appKitFrame(fromAccessibilityFrame: currentAXFrame)
                targetFrame.origin.x = x
                targetFrame.size.width = width
                if movingRight {
                    var targetSize = targetFrame.size
                    guard let sizeValue = AXValueCreate(.cgSize, &targetSize) else { return nil }
                    let result = AXUIElementSetAttributeValue(group.element,
                                                              kAXSizeAttribute as CFString,
                                                              sizeValue)
                    if result != .success {
                        NSLog("DockLauncher divider: could not shrink a dragged right window (AX error \(result.rawValue))")
                    }
                    guard let actualSize = accessibilitySize(of: group.element) else { return nil }
                    if actualSize.width > width + 1 {
                        rightMinWidth = max(rightMinWidth, actualSize.width)
                    }
                    let actualX = pairMaxX - actualSize.width
                    if abs(currentFrame.minX - actualX) > 0.5
                        || abs(currentFrame.minY - targetFrame.minY) > 0.5 {
                        guard setDividerWindowPosition(CGPoint(x: actualX, y: targetFrame.minY),
                                                       size: actualSize,
                                                       for: group.element) else {
                            return nil
                        }
                    }
                } else {
                    let currentSize = currentFrame.size
                    guard setDividerWindowPosition(CGPoint(x: x, y: targetFrame.minY),
                                                   size: currentSize,
                                                   for: group.element) else {
                        return nil
                    }
                    var targetSize = targetFrame.size
                    guard let sizeValue = AXValueCreate(.cgSize, &targetSize) else { return nil }
                    let result = AXUIElementSetAttributeValue(group.element,
                                                              kAXSizeAttribute as CFString,
                                                              sizeValue)
                    if result != .success {
                        NSLog("DockLauncher divider: could not grow a dragged right window (AX error \(result.rawValue))")
                    }
                    guard let actualSize = accessibilitySize(of: group.element) else { return nil }
                    if actualSize.width > width + 1 {
                        rightMinWidth = max(rightMinWidth, actualSize.width)
                    }
                    let actualX = pairMaxX - actualSize.width
                    guard setDividerWindowPosition(CGPoint(x: actualX, y: targetFrame.minY),
                                                   size: actualSize,
                                                   for: group.element) else {
                        return nil
                    }
                }
                guard let actualAXFrame = accessibilityFrame(of: group.element) else { return nil }
                frames[windowID] = (actualAXFrame, appKitFrame(fromAccessibilityFrame: actualAXFrame))
            }
            return frames
        }

        func leftBoundary(in frames: [CGWindowID: (CGRect, CGRect)]) -> CGFloat? {
            let edges = leadingIDs.compactMap { frames[$0]?.1.maxX }
            guard edges.count == leadingIDs.count else { return nil }
            return edges.max()
        }

        let targetLeftWidth = position - halfGap - pairMinX
        guard targetLeftWidth > 0 else { return nil }
        guard var frames = applyLeftSide(width: targetLeftWidth),
              var actualLeftX = leftBoundary(in: frames) else {
            return nil
        }
        var actualRightX = actualLeftX + gap
        var actualRightWidth = pairMaxX - actualRightX
        guard actualRightWidth > 0,
              let rightFrames = applyRightSide(x: actualRightX, width: actualRightWidth) else {
            return nil
        }
        frames.merge(rightFrames) { _, latest in latest }

        for _ in 0..<3 {
            guard let rightEdges = trailingIDs.compactMap({ frames[$0]?.1.minX }).min() else {
                return nil
            }
            let correctedLeftWidth = rightEdges - gap - pairMinX
            guard correctedLeftWidth > 0 else { return nil }
            if abs(rightEdges - actualLeftX - gap) <= 2 {
                break
            }
            guard let correctedLeftFrames = applyLeftSide(width: correctedLeftWidth),
                  let correctedLeftX = leftBoundary(in: correctedLeftFrames) else {
                return nil
            }
            frames.merge(correctedLeftFrames) { _, latest in latest }
            actualLeftX = correctedLeftX
            actualRightX = actualLeftX + gap
            actualRightWidth = pairMaxX - actualRightX
            guard actualRightWidth > 0,
                  let correctedRightFrames = applyRightSide(x: actualRightX,
                                                           width: actualRightWidth) else {
                return nil
            }
            frames.merge(correctedRightFrames) { _, latest in latest }
        }

        guard let finalLeftX = leftBoundary(in: frames),
              let finalRightX = trailingIDs.compactMap({ frames[$0]?.1.minX }).min(),
              abs(finalRightX - finalLeftX - gap) <= 0.5 else {
            return nil
        }
        for windowID in leadingIDs.union(trailingIDs) {
            guard let frame = frames[windowID]?.1,
                  frame.minX >= visibleFrame.minX - 2,
                  frame.maxX <= visibleFrame.maxX + 2,
                  (leadingIDs.contains(windowID)
                    ? abs(frame.minX - pairMinX) <= 2
                    : abs(frame.maxX - pairMaxX) <= 2),
                  frame.minY >= visibleFrame.minY - 2,
                  frame.maxY <= visibleFrame.maxY + 2 else {
                return nil
            }
        }
        return frames
    }

    private func restoreAndReconcileSnapDividerResize(_ frames: [CGWindowID: CGRect],
                                                      displayID: CGDirectDisplayID) {
        for (windowID, frame) in frames {
            guard let group = snappedWindowGroups[windowID] else {
                continue
            }
            let application = AXUIElementCreateApplication(group.pid)
            _ = setWindowFrame(accessibilityFrame(fromAppKitFrame: frame),
                               for: group.element,
                               in: application)
        }
        reconcileTrackedWindowFrames(on: displayID)
    }

    private func reconcileTrackedWindowFrames(on displayID: CGDirectDisplayID) {
        let now = ProcessInfo.processInfo.systemUptime
        for windowID in Array(snappedWindowGroups.keys) {
            guard var group = snappedWindowGroups[windowID],
                  group.displayID == displayID else {
                continue
            }
            guard let actualAXFrame = accessibilityFrame(of: group.element) else { continue }
            let actualFrame = appKitFrame(fromAccessibilityFrame: actualAXFrame)
            group.frame = actualFrame
            snappedWindowGroups[windowID] = group
            snappedFrames[group.windowKey] = actualAXFrame
            snappedWindowStates[group.windowKey] = SnappedWindowState(slot: group.slot,
                                                                      displayID: displayID,
                                                                      frame: actualFrame,
                                                                      assignedAt: now,
                                                                      element: group.element,
                                                                      pid: group.pid)
        }
        snapDividerController?.update(seams: adjacentSnapDividers())
    }

    private func snappedSlot(for region: WindowSnapRegion) -> SnappedWindowSlot? {
        switch (region.side, region.vertical) {
        case (.left, nil): return .leftHalf
        case (.right, nil): return .rightHalf
        case (.left, .upper): return .topLeft
        case (.left, .lower): return .bottomLeft
        case (.right, .upper): return .topRight
        case (.right, .lower): return .bottomRight
        }
    }

    private func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
    }

    private func screen(forDisplayID requestedDisplayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { displayID(for: $0) == requestedDisplayID }
    }

    private func windowID(for window: AXUIElement,
                         pid: pid_t,
                         frame: CGRect) -> CGWindowID? {
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, "AXWindowNumber" as CFString, &value) == .success,
           let number = value as? NSNumber,
           number.uint32Value != 0 {
            return CGWindowID(number.uint32Value)
        }

        guard let windowInfo = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID)
            as? [[String: Any]] else {
            return fallbackTrackingWindowID(pid: pid, windowKey: CFHash(window))
        }
        let candidates = windowInfo.compactMap { info -> (CGWindowID, CGFloat, CGRect)? in
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let number = info[kCGWindowNumber as String] as? NSNumber,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: NSNumber] else {
                return nil
            }
            let candidateAXFrame = CGRect(x: bounds["X"]?.doubleValue ?? 0,
                                          y: bounds["Y"]?.doubleValue ?? 0,
                                          width: bounds["Width"]?.doubleValue ?? 0,
                                          height: bounds["Height"]?.doubleValue ?? 0)
            let candidateFrame = appKitFrame(fromAccessibilityFrame: candidateAXFrame)
            let distance = abs(candidateFrame.minX - frame.minX)
                + abs(candidateFrame.minY - frame.minY)
                + abs(candidateFrame.width - frame.width)
                + abs(candidateFrame.height - frame.height)
            return (CGWindowID(number.uint32Value), distance, candidateFrame)
        }
        guard let closest = candidates
            .filter({ windowFramesAreClose($0.2, frame) })
            .min(by: { $0.1 < $1.1 }) else {
            return fallbackTrackingWindowID(pid: pid, windowKey: CFHash(window))
        }
        return closest.0
    }

    private func fallbackTrackingWindowID(pid: pid_t, windowKey: CFHashCode) -> CGWindowID {
        var candidate = CGWindowID(truncatingIfNeeded: windowKey ^ CFHashCode(pid))
        if candidate == 0 { candidate = 1 }
        while let existing = snappedWindowGroups[candidate],
              existing.windowKey != windowKey || existing.pid != pid {
            candidate &+= 1
            if candidate == 0 { candidate = 1 }
        }
        return candidate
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

    private func accessibilitySize(of window: AXUIElement) -> CGSize? {
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window,
                                            kAXSizeAttribute as CFString,
                                            &sizeRef) == .success,
              let sizeRef,
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else {
            return nil
        }
        let sizeValue = sizeRef as! AXValue
        var size = CGSize.zero
        guard AXValueGetValue(sizeValue, .cgSize, &size),
              size.width.isFinite,
              size.height.isFinite,
              size.width > 0,
              size.height > 0 else {
            return nil
        }
        return size
    }

    private func accessibilityElement(from value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func setWindowFrame(_ frame: CGRect,
                                for window: AXUIElement,
                                in application: AXUIElement) -> Bool {
        guard frame.minX.isFinite,
              frame.minY.isFinite,
              frame.width.isFinite,
              frame.height.isFinite,
              frame.width > 0,
              frame.height > 0 else {
            NSLog("DockLauncher: refusing to set an invalid Accessibility window frame")
            return false
        }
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
        if sizeResult != .success {
            NSLog("DockLauncher: could not resize the focused window (AX error %d)", sizeResult.rawValue)
        }

        let finalPositionResult = AXUIElementSetAttributeValue(window,
                                                               kAXPositionAttribute as CFString,
                                                               positionValue)
        guard finalPositionResult == .success else {
            NSLog("DockLauncher: could not set the window's final position (AX error %d)",
                  finalPositionResult.rawValue)
            return false
        }
        if let actualFrame = accessibilityFrame(of: window),
           !framesAreWithinTolerance(actualFrame, frame, tolerance: 16) {
            NSLog("DockLauncher: the application adjusted the requested window frame")
        }
        return true
    }

    private func setWindowFrame(_ frame: CGRect,
                                for window: AXUIElement,
                                in application: AXUIElement,
                                constrainedTo visibleFrame: CGRect) -> Bool {
        guard frame.minX.isFinite,
              frame.minY.isFinite,
              frame.width.isFinite,
              frame.height.isFinite,
              frame.width > 0,
              frame.height > 0 else {
            NSLog("DockLauncher: refusing to set an invalid display-constrained frame")
            return false
        }
        let requestedAppKitFrame = appKitFrame(fromAccessibilityFrame: frame)

        var size = frame.size
        var position = frame.origin
        guard let sizeValue = AXValueCreate(.cgSize, &size),
              let positionValue = AXValueCreate(.cgPoint, &position) else {
            NSLog("DockLauncher: could not create display-constrained Accessibility values")
            return false
        }

        let firstSizeResult = AXUIElementSetAttributeValue(window,
                                                           kAXSizeAttribute as CFString,
                                                           sizeValue)
        let positionResult = AXUIElementSetAttributeValue(window,
                                                          kAXPositionAttribute as CFString,
                                                          positionValue)
        let finalSizeResult = AXUIElementSetAttributeValue(window,
                                                            kAXSizeAttribute as CFString,
                                                            sizeValue)
        guard positionResult == .success,
              let actualAXFrame = accessibilityFrame(of: window) else {
            NSLog("DockLauncher: could not apply the destination display frame (AX position error %d)",
                  positionResult.rawValue)
            return false
        }

        var actualFrame = appKitFrame(fromAccessibilityFrame: actualAXFrame)
        guard actualFrame.width <= visibleFrame.width + 2,
              actualFrame.height <= visibleFrame.height + 2 else {
            NSLog("DockLauncher: minimum window size exceeds the display visible frame")
            return false
        }

        let anchorTolerance: CGFloat = 8
        let anchorsLeft = abs(requestedAppKitFrame.minX - visibleFrame.minX) <= anchorTolerance
        let anchorsRight = abs(requestedAppKitFrame.maxX - visibleFrame.maxX) <= anchorTolerance
        let anchorsBottom = abs(requestedAppKitFrame.minY - visibleFrame.minY) <= anchorTolerance
        let anchorsTop = abs(requestedAppKitFrame.maxY - visibleFrame.maxY) <= anchorTolerance
        let anchoredX: CGFloat
        if anchorsLeft {
            anchoredX = visibleFrame.minX
        } else if anchorsRight {
            anchoredX = visibleFrame.maxX - actualFrame.width
        } else {
            anchoredX = min(max(requestedAppKitFrame.minX, visibleFrame.minX),
                            visibleFrame.maxX - actualFrame.width)
        }
        let anchoredY: CGFloat
        if anchorsBottom {
            anchoredY = visibleFrame.minY
        } else if anchorsTop {
            anchoredY = visibleFrame.maxY - actualFrame.height
        } else {
            anchoredY = min(max(requestedAppKitFrame.minY, visibleFrame.minY),
                            visibleFrame.maxY - actualFrame.height)
        }

        if abs(actualFrame.minX - anchoredX) > 2 || abs(actualFrame.minY - anchoredY) > 2 {
            let anchoredFrame = CGRect(x: anchoredX,
                                       y: anchoredY,
                                       width: actualFrame.width,
                                       height: actualFrame.height)
            var anchoredPosition = accessibilityFrame(fromAppKitFrame: anchoredFrame).origin
            guard let anchoredPositionValue = AXValueCreate(.cgPoint, &anchoredPosition) else {
                NSLog("DockLauncher: could not create the minimum-size anchor position")
                return false
            }
            let anchorResult = AXUIElementSetAttributeValue(window,
                                                            kAXPositionAttribute as CFString,
                                                            anchoredPositionValue)
            guard anchorResult == .success,
                  let reanchoredAXFrame = accessibilityFrame(of: window) else {
                NSLog("DockLauncher: could not anchor the minimum-size window to its target edge (AX error %d)",
                      anchorResult.rawValue)
                return false
            }
            actualFrame = appKitFrame(fromAccessibilityFrame: reanchoredAXFrame)
        }

        let isFullyVisible = actualFrame.minX >= visibleFrame.minX - 2
            && actualFrame.maxX <= visibleFrame.maxX + 2
            && actualFrame.minY >= visibleFrame.minY - 2
            && actualFrame.maxY <= visibleFrame.maxY + 2
        guard isFullyVisible else {
            NSLog("DockLauncher: destination window bounds exceed the display visible frame")
            return false
        }

        let positionMatches = (!anchorsLeft || abs(actualFrame.minX - visibleFrame.minX) <= 2)
            && (!anchorsRight || abs(actualFrame.maxX - visibleFrame.maxX) <= 2)
            && (!anchorsBottom || abs(actualFrame.minY - visibleFrame.minY) <= 2)
            && (!anchorsTop || abs(actualFrame.maxY - visibleFrame.maxY) <= 2)
        let sizeIsAtLeastTarget = actualFrame.width + 24 >= frame.width
            && actualFrame.height + 24 >= frame.height
        guard positionMatches, sizeIsAtLeastTarget else {
            NSLog("DockLauncher: destination display adjusted the requested window frame (size AX %d/%d)",
                  firstSizeResult.rawValue,
                  finalSizeResult.rawValue)
            return false
        }
        return true
    }

    private func minimumWindowSize(of window: AXUIElement) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window,
                                            "AXMinSize" as CFString,
                                            &value) == .success,
              let value,
              CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }

        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size),
              size.width.isFinite,
              size.height.isFinite,
              size.width >= 0,
              size.height >= 0 else {
            return nil
        }
        return size
    }

    private func resizeMinimumDimension(of window: AXUIElement,
                                        windowKey: CFHashCode,
                                        axis: SnapDividerAxis,
                                        visibleFrame: CGRect) -> CGFloat {
        let observedMinimum = observedSnapDividerMinimums[windowKey] ?? .zero
        let reportedMinimum: CGFloat
        let learnedMinimum: CGFloat
        let fallbackMinimum: CGFloat
        let available: CGFloat
        switch axis {
        case .vertical:
            reportedMinimum = minimumWindowSize(of: window)?.width ?? 0
            learnedMinimum = observedMinimum.width
            fallbackMinimum = visibleFrame.width * 0.2
            available = visibleFrame.width
        case .horizontal:
            reportedMinimum = minimumWindowSize(of: window)?.height ?? 0
            learnedMinimum = observedMinimum.height
            fallbackMinimum = visibleFrame.height * 0.2
            available = visibleFrame.height
        }
        return min(max(reportedMinimum, learnedMinimum, fallbackMinimum), available)
    }

    private func learnSnapDividerMinimum(for windowKey: CFHashCode,
                                         axis: SnapDividerAxis,
                                         dimension: CGFloat) {
        guard dimension.isFinite, dimension > 0 else { return }
        var observed = observedSnapDividerMinimums[windowKey] ?? .zero
        switch axis {
        case .vertical:
            observed.width = max(observed.width, dimension)
        case .horizontal:
            observed.height = max(observed.height, dimension)
        }
        observedSnapDividerMinimums[windowKey] = observed
    }

    private func framesAreWithinTolerance(_ first: CGRect,
                                          _ second: CGRect,
                                          tolerance: CGFloat) -> Bool {
        abs(first.minX - second.minX) <= tolerance
            && abs(first.maxX - second.maxX) <= tolerance
            && abs(first.minY - second.minY) <= tolerance
            && abs(first.maxY - second.maxY) <= tolerance
    }

    private func windowFramesAreClose(_ first: CGRect, _ second: CGRect) -> Bool {
        let tolerance: CGFloat = 40
        return abs(first.midX - second.midX) <= tolerance
            && abs(first.midY - second.midY) <= tolerance
            && abs(first.width - second.width) <= tolerance * 2
            && abs(first.height - second.height) <= tolerance * 2
    }

    private func snapRegion(for frame: CGRect, within visibleFrame: CGRect) -> WindowSnapRegion? {
        let halfWidth = visibleFrame.width / 2
        let halfHeight = visibleFrame.height / 2
        let candidates: [(CGRect, WindowSnapRegion)] = [
            (CGRect(x: visibleFrame.minX, y: visibleFrame.midY, width: halfWidth, height: halfHeight),
             WindowSnapRegion(side: .left, vertical: .upper)),
            (CGRect(x: visibleFrame.minX, y: visibleFrame.minY, width: halfWidth, height: halfHeight),
             WindowSnapRegion(side: .left, vertical: .lower)),
            (CGRect(x: visibleFrame.midX, y: visibleFrame.midY, width: halfWidth, height: halfHeight),
             WindowSnapRegion(side: .right, vertical: .upper)),
            (CGRect(x: visibleFrame.midX, y: visibleFrame.minY, width: halfWidth, height: halfHeight),
             WindowSnapRegion(side: .right, vertical: .lower)),
            (CGRect(x: visibleFrame.minX, y: visibleFrame.minY, width: halfWidth, height: visibleFrame.height),
             WindowSnapRegion(side: .left, vertical: nil)),
            (CGRect(x: visibleFrame.midX, y: visibleFrame.minY, width: halfWidth, height: visibleFrame.height),
             WindowSnapRegion(side: .right, vertical: nil))
        ]
        let tolerance: CGFloat = 4
        if let exactMatch = candidates.first(where: { target, _ in
            abs(frame.minX - target.minX) <= tolerance
                && abs(frame.maxX - target.maxX) <= tolerance
                && abs(frame.minY - target.minY) <= tolerance
                && abs(frame.maxY - target.maxY) <= tolerance
        })?.1 {
            return exactMatch
        }

        let anchorTolerance: CGFloat = 24
        guard frame.minX >= visibleFrame.minX - 2,
              frame.maxX <= visibleFrame.maxX + 2,
              frame.minY >= visibleFrame.minY - 2,
              frame.maxY <= visibleFrame.maxY + 2,
              frame.width >= halfWidth - anchorTolerance else {
            return nil
        }
        let leftAligned = abs(frame.minX - visibleFrame.minX) <= anchorTolerance
        let rightAligned = abs(frame.maxX - visibleFrame.maxX) <= anchorTolerance
        let spansHeight = abs(frame.minY - visibleFrame.minY) <= anchorTolerance
            && abs(frame.maxY - visibleFrame.maxY) <= anchorTolerance
        if spansHeight {
            if leftAligned { return WindowSnapRegion(side: .left, vertical: nil) }
            if rightAligned { return WindowSnapRegion(side: .right, vertical: nil) }
        }

        guard frame.height >= halfHeight - anchorTolerance else { return nil }
        let topAligned = abs(frame.maxY - visibleFrame.maxY) <= anchorTolerance
        let bottomAligned = abs(frame.minY - visibleFrame.minY) <= anchorTolerance
        if leftAligned, topAligned { return WindowSnapRegion(side: .left, vertical: .upper) }
        if leftAligned, bottomAligned { return WindowSnapRegion(side: .left, vertical: .lower) }
        if rightAligned, topAligned { return WindowSnapRegion(side: .right, vertical: .upper) }
        if rightAligned, bottomAligned { return WindowSnapRegion(side: .right, vertical: .lower) }
        return nil
    }

    private func snapFrame(side: WindowSnapSide,
                           vertical: WindowSnapVertical?,
                           within visibleFrame: CGRect,
                           minimumSize: CGSize) -> CGRect {
        let width = min(max(visibleFrame.width / 2, minimumSize.width), visibleFrame.width)
        let x = side == .left ? visibleFrame.minX : visibleFrame.maxX - width
        let y: CGFloat
        let height: CGFloat
        if let vertical {
            height = min(max(visibleFrame.height / 2, minimumSize.height), visibleFrame.height)
            y = vertical == .upper ? visibleFrame.maxY - height : visibleFrame.minY
        } else {
            y = visibleFrame.minY
            height = visibleFrame.height
        }
        return clampFrame(CGRect(x: x, y: y, width: width, height: height),
                          to: visibleFrame)
    }

    private var accessibilityDesktopTop: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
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
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        if let containingScreen = screens.first(where: { $0.frame.contains(center) }) {
            return containingScreen
        }
        let bestIntersection = screens.compactMap { candidate -> (NSScreen, CGFloat)? in
            let intersection = candidate.frame.intersection(frame)
            let area = intersection.isNull ? 0 : intersection.width * intersection.height
            return area > 0 ? (candidate, area) : nil
        }.max { $0.1 < $1.1 }?.0
        return bestIntersection ?? screens.min { first, second in
            distanceSquared(from: center, to: first.frame)
                < distanceSquared(from: center, to: second.frame)
        }
    }

    private func moveWindow(_ frame: CGRect,
                            action: WindowShortcutAction,
                            window: AXUIElement,
                            application: AXUIElement,
                            pid: pid_t,
                            windowKey: CFHashCode,
                            snapSlot: SnappedWindowSlot?) {
        guard let currentScreen = screen(for: frame) else { return }
        guard let destination = destinationScreen(from: currentScreen, action: action) else { return }
        applyCrossDisplayMove(frame,
                              to: destination,
                              action: action,
                              window: window,
                              application: application,
                              pid: pid,
                              windowKey: windowKey,
                              snapSlot: snapSlot)
    }

    private func applyCrossDisplayMove(_ frame: CGRect,
                                       to destination: NSScreen,
                                       action: WindowShortcutAction,
                                       window: AXUIElement,
                                       application: AXUIElement,
                                       pid: pid_t,
                                       windowKey: CFHashCode,
                                       snapSlot: SnappedWindowSlot?) {
        guard let currentScreen = screen(for: frame) else { return }
        let visible = destination.visibleFrame
        let destinationSlot = snapSlot.map { snapSlotAfterMoving($0, toward: action) }
        let target: CGRect
        if destinationSlot == .maximized {
            target = visible
        } else if let region = destinationSlot?.windowSnapRegion {
            target = snapFrame(side: region.side,
                               vertical: region.vertical,
                               within: visible,
                               minimumSize: minimumWindowSize(of: window) ?? .zero)
        } else {
            target = mapFrame(frame, from: currentScreen.visibleFrame, to: visible)
        }

        if snapSlot != nil {
            let restoreAppKitFrame = restoreFrames[windowKey] ?? frame
            restoreFrames[windowKey] = mapFrame(restoreAppKitFrame,
                                                from: currentScreen.visibleFrame,
                                                to: visible)
        }
        let targetAXFrame = accessibilityFrame(fromAppKitFrame: target)
        if setWindowFrame(targetAXFrame,
                          for: window,
                          in: application,
                          constrainedTo: visible) {
            if let destinationSlot {
                recordSnapState(destinationSlot,
                                for: window,
                                pid: pid,
                                windowKey: windowKey,
                                targetFrame: targetAXFrame)
            } else {
                restoreFrames.removeValue(forKey: windowKey)
                snappedFrames.removeValue(forKey: windowKey)
                snappedWindowStates.removeValue(forKey: windowKey)
                observedSnapDividerMinimums.removeValue(forKey: windowKey)
                removeTrackedWindow(windowKey: windowKey)
            }
            refreshSnapDividerState()
        }
    }

    private func snapSlotAfterMoving(_ slot: SnappedWindowSlot,
                                     toward action: WindowShortcutAction) -> SnappedWindowSlot {
        switch (slot, action) {
        case (.leftHalf, .moveLeft), (.rightHalf, .moveLeft):
            return .rightHalf
        case (.leftHalf, .moveRight), (.rightHalf, .moveRight):
            return .leftHalf
        case (.topLeft, .moveLeft), (.topRight, .moveLeft):
            return .topRight
        case (.topLeft, .moveRight), (.topRight, .moveRight):
            return .topLeft
        case (.bottomLeft, .moveLeft), (.bottomRight, .moveLeft):
            return .bottomRight
        case (.bottomLeft, .moveRight), (.bottomRight, .moveRight):
            return .bottomLeft
        case (.topLeft, .moveUp):
            return .bottomLeft
        case (.topRight, .moveUp):
            return .bottomRight
        case (.bottomLeft, .moveDown):
            return .topLeft
        case (.bottomRight, .moveDown):
            return .topRight
        case (.topLeft, .moveDown), (.topRight, .moveDown),
             (.bottomLeft, .moveUp), (.bottomRight, .moveUp):
            return slot
        case (.maximized, _):
            return .maximized
        default:
            return slot
        }
    }

    private func destinationScreen(from currentScreen: NSScreen,
                                   action: WindowShortcutAction) -> NSScreen? {
        let current = currentScreen.frame
        let screens = NSScreen.screens.filter { $0 !== currentScreen }
        let candidates = screens.compactMap { candidate -> (NSScreen, Int, CGFloat, CGFloat, CGFloat)? in
            let frame = candidate.frame
            let deltaX = frame.midX - current.midX
            let deltaY = frame.midY - current.midY
            let isInDirection: Bool
            let primaryGap: CGFloat
            let perpendicularGap: CGFloat
            switch action {
            case .moveLeft:
                isInDirection = deltaX < 0
                primaryGap = max(0, current.minX - frame.maxX)
                perpendicularGap = intervalGap(current.minY, current.maxY, frame.minY, frame.maxY)
            case .moveRight:
                isInDirection = deltaX > 0
                primaryGap = max(0, frame.minX - current.maxX)
                perpendicularGap = intervalGap(current.minY, current.maxY, frame.minY, frame.maxY)
            case .moveUp:
                isInDirection = deltaY > 0
                primaryGap = max(0, frame.minY - current.maxY)
                perpendicularGap = intervalGap(current.minX, current.maxX, frame.minX, frame.maxX)
            case .moveDown:
                isInDirection = deltaY < 0
                primaryGap = max(0, current.minY - frame.maxY)
                perpendicularGap = intervalGap(current.minX, current.maxX, frame.minX, frame.maxX)
            default:
                return nil
            }
            guard isInDirection else { return nil }
            let overlapPriority = perpendicularGap <= 1 ? 0 : 1
            let dx = frame.midX - current.midX
            let dy = frame.midY - current.midY
            return (candidate, overlapPriority, primaryGap, perpendicularGap, dx * dx + dy * dy)
        }
        return candidates.min { left, right in
            if left.1 != right.1 { return left.1 < right.1 }
            if abs(left.2 - right.2) > 1 { return left.2 < right.2 }
            if abs(left.3 - right.3) > 1 { return left.3 < right.3 }
            return left.4 < right.4
        }?.0
    }

    private func intervalGap(_ firstStart: CGFloat,
                             _ firstEnd: CGFloat,
                             _ secondStart: CGFloat,
                             _ secondEnd: CGFloat) -> CGFloat {
        if firstEnd < secondStart { return secondStart - firstEnd }
        if secondEnd < firstStart { return firstStart - secondEnd }
        return 0
    }

    private func distanceSquared(from point: CGPoint, to frame: CGRect) -> CGFloat {
        let dx = max(max(frame.minX - point.x, 0), point.x - frame.maxX)
        let dy = max(max(frame.minY - point.y, 0), point.y - frame.maxY)
        return dx * dx + dy * dy
    }

    private func mapFrame(_ frame: CGRect, from source: CGRect, to destination: CGRect) -> CGRect {
        let width = min(frame.width, destination.width)
        let height = min(frame.height, destination.height)
        let normalizedX = source.width > 0
            ? min(max((frame.midX - source.minX) / source.width, 0), 1)
            : 0.5
        let normalizedY = source.height > 0
            ? min(max((frame.midY - source.minY) / source.height, 0), 1)
            : 0.5
        let mapped = CGRect(x: destination.minX + normalizedX * destination.width - width / 2,
                            y: destination.minY + normalizedY * destination.height - height / 2,
                            width: width,
                            height: height)
        return clampFrame(mapped, to: destination)
    }

    private func clampFrame(_ frame: CGRect, to visible: CGRect) -> CGRect {
        let width = min(max(frame.width, 1), visible.width)
        let height = min(max(frame.height, 1), visible.height)
        return CGRect(x: min(max(frame.minX, visible.minX), visible.maxX - width),
                      y: min(max(frame.minY, visible.minY), visible.maxY - height),
                      width: width,
                      height: height)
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
