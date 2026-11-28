import Cocoa
import Carbon
import ApplicationServices

final class PeekAppView: NSView {
    let appURL: URL
    var onActivate: ((URL) -> Void)?

    init(frame frameRect: NSRect, appURL: URL) {
        self.appURL = appURL
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        guard event.modifierFlags.contains(.command),
              event.modifierFlags.contains(.option) else {
            super.mouseDown(with: event)
            return
        }
        onActivate?(appURL)
    }

    @objc func activateWithGesture() {
        guard let event = NSApp.currentEvent,
              event.modifierFlags.contains(.command),
              event.modifierFlags.contains(.option) else {
            return
        }
        onActivate?(appURL)
    }

}

private final class HUDOpaqueOverlayView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        let neutralFrost = NSColor(name: nil) { appearance in
            let bestMatch = appearance.bestMatch(from: [.darkAqua, .aqua])
            return bestMatch == .darkAqua
                ? NSColor(calibratedWhite: 0.12, alpha: 0.62)
                : NSColor(calibratedWhite: 0.93, alpha: 0.72)
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = neutralFrost.cgColor
        }
    }
}

private struct HUDApp {
    let slot: AppShortcutSlot
    let hasOpenWindows: Bool
    let isRunning: Bool

    var indicatorColor: NSColor {
        if hasOpenWindows { return .systemGreen }
        return isRunning ? .systemYellow : .tertiaryLabelColor
    }

    var indicatorDescription: String {
        if hasOpenWindows { return tr("App has open windows") }
        return isRunning ? tr("App is running without windows") : tr("App is not running")
    }
}

extension AppDelegate {
    // MARK: - Hold-to-peek HUD

    func installModifierMonitors() {
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.modifierFlagsChanged(event.modifierFlags)
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.modifierFlagsChanged(event.modifierFlags)
            return event
        }
    }

    func configuredModifierFlags() -> NSEvent.ModifierFlags {
        let carbon = modifierOptions[selectedModifierIndex].flags
        var result: NSEvent.ModifierFlags = []
        if carbon & UInt32(cmdKey) != 0 { result.insert(.command) }
        if carbon & UInt32(optionKey) != 0 { result.insert(.option) }
        if carbon & UInt32(controlKey) != 0 { result.insert(.control) }
        if carbon & UInt32(shiftKey) != 0 { result.insert(.shift) }
        return result
    }

    func modifierFlagsChanged(_ flags: NSEvent.ModifierFlags) {
        guard isFeatureEnabled(.peekMenu) else {
            cancelPeek()
            return
        }

        let relevant: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
        let current = flags.intersection(relevant)
        let configured = configuredModifierFlags()
        let configuredPressed = current.intersection(configured)

        if configuredPressed.isEmpty {
            cancelPeek()
            return
        }

        guard configuredPressed == configured, current == configured else {
            peekTimer?.cancel()
            peekTimer = nil
            return
        }

        peekTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.showPeekHUD()
        }
        peekTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + peekDelay, execute: work)
    }

    func cancelPeek() {
        peekTimer?.cancel()
        peekTimer = nil
        peekPanel?.orderOut(nil)
    }

    private func hudApps() -> [HUDApp] {
        let runningApps = NSWorkspace.shared.runningApplications
        let runningByBundleID = Dictionary(
            runningApps.compactMap { app in
                app.bundleIdentifier.map { ($0, app) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        let openWindowPIDs = Set(
            (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements],
                                        kCGNullWindowID) as? [[String: Any]] ?? [])
                .compactMap { window -> pid_t? in
                    guard let layer = window[kCGWindowLayer as String] as? Int,
                          layer == 0 else { return nil }
                    return window[kCGWindowOwnerPID as String] as? pid_t
                }
        )

        return getActiveShortcutApps().map { slot in
            let bundleID = Bundle(url: slot.url)?.bundleIdentifier
            let runningApp = bundleID.flatMap { runningByBundleID[$0] }
            return HUDApp(slot: slot,
                          hasOpenWindows: runningApp.map { openWindowPIDs.contains($0.processIdentifier) } ?? false,
                          isRunning: runningApp != nil)
        }
    }

    func showPeekHUD() {
        guard isFeatureEnabled(.peekMenu) else { return }

        let apps = hudApps()
        guard !apps.isEmpty else { return }

        let itemSize: CGFloat = 80
        let contentHeight: CGFloat = 100
        let showShortcutHints = isFeatureEnabled(.hudShortcutHints)
            && (isFeatureEnabled(.windowSnapping)
                || isFeatureEnabled(.windowCentering)
                || isFeatureEnabled(.displayMovement))
        let footerHeight: CGFloat = showShortcutHints ? 26 : 0
        let size = NSSize(width: itemSize * CGFloat(apps.count),
                          height: contentHeight + footerHeight)
        let mouseLocation = NSEvent.mouseLocation
        let activeScreen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        let panel: NSPanel
        if let existing = peekPanel {
            panel = existing
        } else {
            panel = NSPanel(contentRect: .zero,
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered,
                            defer: false)
            panel.level = .floating
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            peekPanel = panel
        }
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true

        let visual: NSView
        if let glassType = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassType.init(frame: NSRect(origin: .zero, size: size))
            if glass.responds(to: NSSelectorFromString("setCornerRadius:")) {
                glass.setValue(22, forKey: "cornerRadius")
            }
            if glass.responds(to: NSSelectorFromString("setStyle:")) {
                glass.setValue(NSNumber(value: hudGlassStyle == .regular ? 1 : 0),
                               forKey: "style")
            }
            if glass.responds(to: NSSelectorFromString("setTintColor:")) {
                glass.setValue(nil, forKey: "tintColor")
            }
            visual = glass
        } else {
            let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
            switch hudGlassStyle {
            case .regular: effect.material = .underWindowBackground
            case .clear: effect.material = .hudWindow
            case .opaque: effect.material = .hudWindow
            }
            effect.alphaValue = 1.0
            effect.blendingMode = .behindWindow
            effect.state = .followsWindowActiveState
            visual = effect
        }

        visual.wantsLayer = true
        visual.layer?.cornerRadius = 22
        visual.layer?.masksToBounds = true
        visual.layer?.borderWidth = 0.5
        visual.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor

        if hudGlassStyle == .opaque {
            let overlay = HUDOpaqueOverlayView(frame: visual.bounds)
            overlay.autoresizingMask = [.width, .height]
            overlay.wantsLayer = true
            visual.addSubview(overlay, positioned: .below, relativeTo: nil)
        }

        var x: CGFloat = 0
        for app in apps {
            let frame = NSRect(x: x, y: footerHeight, width: itemSize, height: contentHeight)
            let container = PeekAppView(frame: frame, appURL: app.slot.url)
            container.onActivate = { [weak self] url in
                self?.cancelPeek()
                self?.activateApplication(url)
            }
            container.wantsLayer = true
            container.addGestureRecognizer(NSClickGestureRecognizer(
                target: container,
                action: #selector(PeekAppView.activateWithGesture)
            ))
            container.setAccessibilityLabel(
                "\(FileManager.default.displayName(atPath: app.slot.url.path)), \(app.indicatorDescription)"
            )

            let icon = NSImageView(frame: NSRect(x: 16, y: 42, width: 48, height: 48))
            icon.image = NSWorkspace.shared.icon(forFile: app.slot.url.path)
            icon.imageScaling = .scaleAxesIndependently
            icon.imageAlignment = .alignCenter
            container.addSubview(icon)

            let badge = CATextLayer()
            badge.string = app.slot.number == 10 ? "0" : "\(app.slot.number)"
            badge.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            badge.fontSize = 12
            badge.foregroundColor = NSColor.labelColor.cgColor
            badge.alignmentMode = .center
            badge.contentsScale = activeScreen?.backingScaleFactor ?? 2
            badge.frame = NSRect(x: 8, y: 8, width: itemSize - 16, height: 16)
            badge.truncationMode = .none
            badge.shadowColor = NSColor.black.withAlphaComponent(0.35).cgColor
            badge.shadowOpacity = 0.7
            badge.shadowRadius = 1
            badge.shadowOffset = CGSize(width: 0, height: -1)
            container.layer?.addSublayer(badge)

            let statusDot = CALayer()
            statusDot.backgroundColor = app.indicatorColor.cgColor
            statusDot.cornerRadius = 3
            statusDot.contentsScale = activeScreen?.backingScaleFactor ?? 2
            statusDot.frame = NSRect(x: 37, y: 30, width: 6, height: 6)
            container.layer?.addSublayer(statusDot)

            visual.addSubview(container)
            x += itemSize
        }

        if footerHeight > 0 {
            var hints: [String] = []
            if isFeatureEnabled(.windowSnapping) {
                hints.append(tr("Snap: ← → ↑ ↓"))
            }
            if isFeatureEnabled(.windowCentering) {
                hints.append(tr("Center: C"))
            }
            if isFeatureEnabled(.displayMovement) {
                hints.append(tr("Move display: ⇧ + arrows"))
            }
            let footer = NSTextField(labelWithString: hints.joined(separator: " · "))
            footer.frame = NSRect(x: 8, y: 4, width: size.width - 16, height: 18)
            footer.font = .systemFont(ofSize: 10, weight: .medium)
            footer.textColor = .secondaryLabelColor
            footer.alignment = .center
            visual.addSubview(footer)
        }

        panel.contentView = visual
        panel.setContentSize(size)
        if let screen = activeScreen {
            let visibleFrame = screen.visibleFrame
            let origin = NSPoint(x: visibleFrame.midX - size.width / 2,
                                 y: visibleFrame.midY - size.height / 2)
            panel.setFrameOrigin(origin)
        }
        panel.orderFrontRegardless()
        registerHotKeys()
    }
}
