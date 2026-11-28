import Cocoa
import Carbon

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
        if current != configured {
            cancelPeek()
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

    func showPeekHUD() {
        guard isFeatureEnabled(.peekMenu) else { return }

        let apps: [(url: URL, badge: String)] = getActiveShortcutApps().enumerated().map { index, url in
            (url, index == 9 ? "0" : "\(index + 1)")
        }

        guard !apps.isEmpty else { return }
        let itemSize: CGFloat = 80
        let size = NSSize(width: itemSize * CGFloat(apps.count), height: 92)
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

        let visual: NSView
        if let glassType = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassType.init(frame: NSRect(origin: .zero, size: size))
            if glass.responds(to: NSSelectorFromString("setCornerRadius:")) {
                glass.setValue(22, forKey: "cornerRadius")
            }
            if glass.responds(to: NSSelectorFromString("setTintColor:")) {
                glass.setValue(NSColor.white.withAlphaComponent(0.12), forKey: "tintColor")
            }
            glass.wantsLayer = true
            glass.layer?.cornerRadius = 22
            glass.layer?.masksToBounds = true
            glass.layer?.borderWidth = 0.6
            glass.layer?.borderColor = NSColor.white.withAlphaComponent(0.38).cgColor
            visual = glass
        } else {
            let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .followsWindowActiveState
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 22
            effect.layer?.masksToBounds = true
            effect.layer?.borderWidth = 0.6
            effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.38).cgColor
            visual = effect
        }

        var x: CGFloat = 0
        for app in apps {
            let container = PeekAppView(frame: NSRect(x: x, y: 0, width: itemSize, height: 92),
                                        appURL: app.url)
            container.onActivate = { [weak self] url in
                self?.cancelPeek()
                self?.activateApplication(url)
            }
            container.wantsLayer = true
            container.addGestureRecognizer(NSClickGestureRecognizer(target: container,
                                                                    action: #selector(PeekAppView.activateWithGesture)))
            let icon = NSImageView(frame: NSRect(x: 16, y: 28, width: 48, height: 48))
            icon.image = NSWorkspace.shared.icon(forFile: app.url.path)
            icon.imageScaling = .scaleAxesIndependently
            icon.imageAlignment = .alignCenter

            let badge = CATextLayer()
            badge.string = app.badge
            badge.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            badge.fontSize = 12
            badge.foregroundColor = NSColor.labelColor.cgColor
            badge.alignmentMode = .center
            badge.contentsScale = activeScreen?.backingScaleFactor ?? 2
            badge.frame = NSRect(x: 8, y: 4, width: itemSize - 16, height: 18)
            badge.truncationMode = .none
            badge.shadowColor = NSColor.black.withAlphaComponent(0.35).cgColor
            badge.shadowOpacity = 0.7
            badge.shadowRadius = 1
            badge.shadowOffset = CGSize(width: 0, height: -1)

            container.addSubview(icon)
            container.layer?.addSublayer(badge)
            visual.addSubview(container)
            x += itemSize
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
    }

}
