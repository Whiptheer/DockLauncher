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
        let isTrackedSnap = snappedFrames[windowKey].map {
            framesMatch(currentAXFrame, $0)
        } ?? false
        let visibleFrame = screen(for: currentFrame)?.visibleFrame
        let currentSnapRegion = visibleFrame.flatMap {
            snapRegion(for: currentFrame, within: $0)
        }

        if action == .snapUp, currentSnapRegion == nil, restoreMinimizedWindows(running) {
            running.unhide()
            running.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
            return
        }

        if action == .snapUp, let currentSnapRegion, let visibleFrame {
            let vertical: WindowSnapVertical?
            switch currentSnapRegion.vertical {
            case .upper: vertical = nil
            case .lower, nil: vertical = .upper
            }
            if !isTrackedSnap {
                restoreFrames[windowKey] = currentAXFrame
            }
            let target = accessibilityFrame(fromAppKitFrame: snapFrame(
                side: currentSnapRegion.side,
                vertical: vertical,
                within: visibleFrame
            ))
            if setWindowFrame(target, for: window, in: application) {
                snappedFrames[windowKey] = target
                trackSnappedWindow(window,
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
            case .lower: vertical = nil
            }
            if !isTrackedSnap {
                restoreFrames[windowKey] = currentAXFrame
            }
            let target = accessibilityFrame(fromAppKitFrame: snapFrame(
                side: currentSnapRegion.side,
                vertical: vertical,
                within: visibleFrame
            ))
            if setWindowFrame(target, for: window, in: application) {
                snappedFrames[windowKey] = target
                trackSnappedWindow(window,
                                   pid: running.processIdentifier,
                                   windowKey: windowKey,
                                   targetFrame: target)
            }
            return
        }

        if action == .snapUp {
            if !isTrackedSnap {
                restoreFrames[windowKey] = currentAXFrame
            }
            guard let screen = screen(for: currentFrame) else { return }
            let target = accessibilityFrame(fromAppKitFrame: screen.visibleFrame)
            if setWindowFrame(target, for: window, in: application) {
                snappedFrames[windowKey] = target
                removeTrackedWindow(windowKey: windowKey)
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
                    removeTrackedWindow(windowKey: windowKey)
                }
            } else {
                restoreFrames.removeValue(forKey: windowKey)
                snappedFrames.removeValue(forKey: windowKey)
                removeTrackedWindow(windowKey: windowKey)
                minimizeWindow(window)
            }
            return
        }

        switch action {
        case .snapLeft, .snapRight:
            if !isTrackedSnap {
                restoreFrames[windowKey] = currentAXFrame
            }
            guard let visibleFrame else { return }
            let targetSide: WindowSnapSide = action == .snapLeft ? .left : .right
            let targetVertical: WindowSnapVertical?
            if let currentSnapRegion, let currentVertical = currentSnapRegion.vertical {
                targetVertical = currentSnapRegion.side == targetSide ? nil : currentVertical
            } else {
                targetVertical = nil
            }
            let targetAXFrame = accessibilityFrame(fromAppKitFrame: snapFrame(
                side: targetSide,
                vertical: targetVertical,
                within: visibleFrame
            ))
            if setWindowFrame(targetAXFrame, for: window, in: application) {
                snappedFrames[windowKey] = targetAXFrame
                trackSnappedWindow(window,
                                   pid: running.processIdentifier,
                                   windowKey: windowKey,
                                   targetFrame: targetAXFrame)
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
                removeTrackedWindow(windowKey: windowKey)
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

    func startSnapDividerTracking() {
        guard snapDividerController == nil else { return }
        snapDividerController = SnapDividerController(
            onDragStarted: { _ in },
            onDrag: { [weak self] seam, position, final in
                self?.resizeSnappedWindows(along: seam, to: position, final: final)
            },
            onDragEnded: { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    self?.refreshSnapDividerState()
                }
            }
        )
        snapDividerRefreshTimer = Timer.scheduledTimer(withTimeInterval: 0.35,
                                                       repeats: true) { [weak self] _ in
            self?.refreshSnapDividerState()
        }
        refreshSnapDividerState()
    }

    func stopSnapDividerTracking() {
        snapDividerRefreshTimer?.invalidate()
        snapDividerRefreshTimer = nil
        snapDividerController?.hideAll()
        snapDividerController = nil
        snappedWindowGroups.removeAll()
    }

    func refreshSnapDividerState() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.refreshSnapDividerState()
            }
            return
        }
        guard let controller = snapDividerController, !controller.isDragging else { return }
        refreshTrackedWindows()
        guard isFeatureEnabled(.windowSnapping) else {
            controller.hideAll()
            return
        }
        controller.update(seams: adjacentSnapDividers())
    }

    private func trackSnappedWindow(_ window: AXUIElement,
                                    pid: pid_t,
                                    windowKey: CFHashCode,
                                    targetFrame: CGRect) {
        let frame = appKitFrame(fromAccessibilityFrame: targetFrame)
        guard let display = screen(for: frame),
              let displayID = displayID(for: display),
              let region = snapRegion(for: frame, within: display.visibleFrame),
              let slot = snappedSlot(for: region) else {
            NSLog("DockLauncher: could not classify the snapped window for divider tracking")
            return
        }
        guard let windowID = windowID(for: window, pid: pid, frame: frame) else {
            NSLog("DockLauncher: could not identify the snapped window for divider tracking")
            return
        }
        snappedWindowGroups[windowID] = SnappedWindowGroup(element: window,
                                                           pid: pid,
                                                           windowID: windowID,
                                                           windowKey: windowKey,
                                                           displayID: displayID,
                                                           slot: slot,
                                                           frame: frame)
    }

    private func removeTrackedWindow(windowKey: CFHashCode) {
        snappedWindowGroups = snappedWindowGroups.filter { $0.value.windowKey != windowKey }
    }

    private func refreshTrackedWindows() {
        for windowID in Array(snappedWindowGroups.keys) {
            guard var group = snappedWindowGroups[windowID] else { continue }
            var minimizedValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(group.element,
                                             kAXMinimizedAttribute as CFString,
                                             &minimizedValue) == .success,
               minimizedValue as? Bool == true {
                snappedWindowGroups.removeValue(forKey: windowID)
                continue
            }
            guard let axFrame = accessibilityFrame(of: group.element) else {
                snappedWindowGroups.removeValue(forKey: windowID)
                continue
            }
            let frame = appKitFrame(fromAccessibilityFrame: axFrame)
            guard let display = screen(for: frame),
                  let displayID = displayID(for: display),
                      displayID == group.displayID,
                      framesMatch(frame, group.frame) else {
                snappedWindowGroups.removeValue(forKey: windowID)
                continue
            }
            group.displayID = displayID
            group.frame = frame
            snappedWindowGroups[windowID] = group
        }
    }

    private func adjacentSnapDividers() -> [SnapDividerSeam] {
        var candidates: [SnapDividerCandidate] = []
        let groupsByDisplay = Dictionary(grouping: snappedWindowGroups.values, by: \.displayID)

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
            let position = cluster.map(\.position).reduce(0, +) / CGFloat(cluster.count)
            let leadingIDs = Array(Set(cluster.map(\.leadingWindowID))).sorted()
            let trailingIDs = Array(Set(cluster.map(\.trailingWindowID))).sorted()
            let id = "\(first.displayID)-\(first.axis == .vertical ? "v" : "h")-\(Int(position.rounded()))"
            return SnapDividerSeam(id: id,
                                   displayID: first.displayID,
                                   axis: first.axis,
                                   position: position,
                                   spanStart: cluster.map(\.spanStart).min() ?? 0,
                                   spanEnd: cluster.map(\.spanEnd).max() ?? 0,
                                   leadingWindowIDs: leadingIDs,
                                   trailingWindowIDs: trailingIDs)
        }
    }

    private func verticalSeamCandidate(_ first: SnappedWindowGroup,
                                       _ second: SnappedWindowGroup) -> SnapDividerCandidate? {
        let tolerance: CGFloat = 8
        let firstOverlapStart = max(first.frame.minY, second.frame.minY)
        let firstOverlapEnd = min(first.frame.maxY, second.frame.maxY)
        guard firstOverlapEnd - firstOverlapStart > tolerance else { return nil }
        if abs(first.frame.maxX - second.frame.minX) <= tolerance {
            return SnapDividerCandidate(displayID: first.displayID,
                                        axis: .vertical,
                                        position: (first.frame.maxX + second.frame.minX) / 2,
                                        spanStart: firstOverlapStart,
                                        spanEnd: firstOverlapEnd,
                                        leadingWindowID: first.windowID,
                                        trailingWindowID: second.windowID)
        }
        if abs(second.frame.maxX - first.frame.minX) <= tolerance {
            return SnapDividerCandidate(displayID: first.displayID,
                                        axis: .vertical,
                                        position: (second.frame.maxX + first.frame.minX) / 2,
                                        spanStart: firstOverlapStart,
                                        spanEnd: firstOverlapEnd,
                                        leadingWindowID: second.windowID,
                                        trailingWindowID: first.windowID)
        }
        return nil
    }

    private func horizontalSeamCandidate(_ first: SnappedWindowGroup,
                                         _ second: SnappedWindowGroup) -> SnapDividerCandidate? {
        let tolerance: CGFloat = 8
        let overlapStart = max(first.frame.minX, second.frame.minX)
        let overlapEnd = min(first.frame.maxX, second.frame.maxX)
        guard overlapEnd - overlapStart > tolerance else { return nil }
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

    private func resizeSnappedWindows(along seam: SnapDividerSeam,
                                      to requestedPosition: CGFloat,
                                      final: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if !final, now - lastSnapDividerResizeTime < 1.0 / 60.0 { return }
        lastSnapDividerResizeTime = now
        guard let display = screen(forDisplayID: seam.displayID) else { return }
        let visible = display.visibleFrame
        let minimum: CGFloat
        let maximum: CGFloat
        switch seam.axis {
        case .vertical:
            minimum = visible.minX + visible.width * 0.2
            maximum = visible.minX + visible.width * 0.8
        case .horizontal:
            minimum = visible.minY + visible.height * 0.2
            maximum = visible.minY + visible.height * 0.8
        }
        let position = min(max(requestedPosition, minimum), maximum)

        for windowID in seam.leadingWindowIDs + seam.trailingWindowIDs {
            guard var group = snappedWindowGroups[windowID] else { continue }
            var frame = group.frame
            if seam.leadingWindowIDs.contains(windowID) {
                switch seam.axis {
                case .vertical:
                    frame.size.width = position - frame.minX
                case .horizontal:
                    frame.origin.y = position
                    frame.size.height = group.frame.maxY - position
                }
            } else {
                switch seam.axis {
                case .vertical:
                    frame.origin.x = position
                    frame.size.width = group.frame.maxX - position
                case .horizontal:
                    frame.size.height = position - frame.minY
                }
            }
            guard frame.width > 0, frame.height > 0 else { continue }
            let application = AXUIElementCreateApplication(group.pid)
            let axFrame = accessibilityFrame(fromAppKitFrame: frame)
            if setWindowFrame(axFrame, for: group.element, in: application) {
                group.frame = frame
                snappedWindowGroups[windowID] = group
                snappedFrames[group.windowKey] = axFrame
            }
        }

        if final {
            refreshTrackedWindows()
            snapDividerController?.update(seams: adjacentSnapDividers())
        }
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

        guard let windowInfo = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
            as? [[String: Any]] else {
            return nil
        }
        let candidates = windowInfo.compactMap { info -> (CGWindowID, CGFloat)? in
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let number = info[kCGWindowNumber as String] as? NSNumber,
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
            return (CGWindowID(number.uint32Value), distance)
        }
        return candidates.min { $0.1 < $1.1 }?.0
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
        return candidates.first { target, _ in
            abs(frame.minX - target.minX) <= tolerance
                && abs(frame.minY - target.minY) <= tolerance
                && abs(frame.width - target.width) <= tolerance
                && abs(frame.height - target.height) <= tolerance
        }?.1
    }

    private func snapFrame(side: WindowSnapSide,
                           vertical: WindowSnapVertical?,
                           within visibleFrame: CGRect) -> CGRect {
        let x = side == .left ? visibleFrame.minX : visibleFrame.midX
        let y: CGFloat
        let height: CGFloat
        if let vertical {
            y = vertical == .upper ? visibleFrame.midY : visibleFrame.minY
            height = visibleFrame.height / 2
        } else {
            y = visibleFrame.minY
            height = visibleFrame.height
        }
        return CGRect(x: x, y: y, width: visibleFrame.width / 2, height: height)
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
        let pointerLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.intersects(frame) })
            ?? NSScreen.screens.first(where: { $0.frame.contains(pointerLocation) })
            ?? NSScreen.main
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
            removeTrackedWindow(windowKey: windowKey)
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
