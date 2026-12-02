import Cocoa
import Carbon
import ApplicationServices

private final class AccessibilityOnboardingBadgeView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5))
        NSGradient(colors: [.systemBlue, .systemIndigo])?.draw(in: circle, angle: -45)
        NSColor.separatorColor.withAlphaComponent(0.7).setStroke()
        circle.lineWidth = 1
        circle.stroke()
    }
}

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var hotKeyRefs: [EventHotKeyRef?] = []
    var eventHandlerRef: EventHandlerRef?
    var restoreFrames: [CFHashCode: CGRect] = [:]
    var snappedFrames: [CFHashCode: CGRect] = [:]
    var snappedWindowStates: [CFHashCode: SnappedWindowState] = [:]
    var snappedWindowGroups: [CGWindowID: SnappedWindowGroup] = [:]
    var observedSnapDividerMinimums: [CFHashCode: CGSize] = [:]
    var snapDividerController: SnapDividerController?
    var snapDividerRefreshTimer: Timer?
    var screenParametersObserver: NSObjectProtocol?
    var lastSnapDividerResizeTime: TimeInterval = 0
    var leftMinWidth: CGFloat = 120
    var rightMinWidth: CGFloat = 120
    var snapDividerPairBounds: (pairMinX: CGFloat, pairMaxX: CGFloat, gap: CGFloat)?
    var statusItem: NSStatusItem!
    let settingsMenu = NSMenu()
    var isBuildingSettingsMenu = false
    var globalFlagsMonitor: Any?
    var localFlagsMonitor: Any?
    var peekTimer: DispatchWorkItem?
    var peekPanel: NSPanel?
    var dockMonitor: DockMonitor?
    var settingsBackupWorkItem: DispatchWorkItem?
    private var accessibilityOnboardingWindow: NSWindow?
    private var accessibilityPermissionTimer: Timer?
    private let accessibilityOnboardingDefaultsKey = "hasCompletedInitialAccessibilityOnboarding"
    var peekDelaySlider: NSSlider?
    var peekDelayValueLabel: NSTextField?
    var hudGlassStylePopup: NSPopUpButton?
    let persistedPreferenceKeys = [
        "modifierIndex",
        "peekDelay",
        "hudGlassStyle",
        "enableAppShortcuts",
        "enableWindowlessReopening",
        "enableWindowSnapping",
        "enableDisplayMovement",
        "enablePeekMenu",
        "showHUDShortcutHints",
        "enableWindowCentering",
        "enableOptionClickQuit",
        "enableFinderHandling",
        "ignoreFinder",
        "language",
        "excludedAppPaths",
        "customOrder",
        "pinnedAppSlots"
    ]

    // Fenêtre de préférences
    var settingsWindow: NSWindow?
    var shortcutPopup: NSPopUpButton?
    var languagePopup: NSPopUpButton?
    var featureCheckboxes: [FeaturePreference: NSButton] = [:]
    var featureShortcutHintLabels: [FeaturePreference: NSTextField] = [:]
    var preferencesSidebarButtons: [PreferencesSection: NSButton] = [:]
    var preferencesSidebarBackgrounds: [PreferencesSection: PreferencesColorView] = [:]
    var preferencesSectionAnchors: [PreferencesSection: NSView] = [:]
    var preferencesScrollView: NSScrollView?
    var preferencesScrollObserver: NSObjectProtocol?
    var selectedPreferencesSection: PreferencesSection = .keyboard
    var orderTable: NSTableView?
    var prefApps: [URL] = []

    let keyCodes: [Int: UInt32] = [
        1: 18, 2: 19, 3: 20, 4: 21, 5: 23,
        6: 22, 7: 26, 8: 28, 9: 25, 10: 29
    ]

    // MARK: - Cycle de vie

    func applicationDidFinishLaunching(_ notification: Notification) {
        let shouldPresentAccessibilityOnboarding = shouldShowInitialAccessibilityOnboarding()
        restoreUserSettingsBackup()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(userDefaultsDidChange(_:)),
            name: UserDefaults.didChangeNotification,
            object: UserDefaults.standard
        )
        setupStatusItem()
        installEventHandler()
        registerHotKeys()
        startSnapDividerTracking()
        installModifierMonitors()
        dockMonitor = DockMonitor { [weak self] in
            self?.dockStateDidChange()
        }
        dockMonitor?.start()
        backupUserSettings()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(workspaceDidWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        if shouldPresentAccessibilityOnboarding {
            DispatchQueue.main.async { [weak self] in
                self?.showInitialAccessibilityOnboarding()
            }
        }
    }

    @objc private func userDefaultsDidChange(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.refreshSnapDividerState()
        }
        settingsBackupWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.backupUserSettings()
        }
        settingsBackupWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    func applicationWillTerminate(_ notification: Notification) {
        cleanupRuntimeResources()
        backupUserSettings()
    }

    private func cleanupRuntimeResources() {
        settingsBackupWorkItem?.cancel()
        settingsBackupWorkItem = nil
        NotificationCenter.default.removeObserver(self,
                                                  name: UserDefaults.didChangeNotification,
                                                  object: UserDefaults.standard)
        NSWorkspace.shared.notificationCenter.removeObserver(
            self,
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        if let preferencesScrollObserver {
            NotificationCenter.default.removeObserver(preferencesScrollObserver)
            self.preferencesScrollObserver = nil
        }
        unregisterHotKeys()
        stopSnapDividerTracking()
        dockMonitor?.stop()
        dockMonitor = nil
        cancelPeek()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        if let globalFlagsMonitor {
            NSEvent.removeMonitor(globalFlagsMonitor)
            self.globalFlagsMonitor = nil
        }
        if let localFlagsMonitor {
            NSEvent.removeMonitor(localFlagsMonitor)
            self.localFlagsMonitor = nil
        }
        accessibilityPermissionTimer?.invalidate()
        accessibilityPermissionTimer = nil
    }

    private func shouldShowInitialAccessibilityOnboarding() -> Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: accessibilityOnboardingDefaultsKey) as? Bool != true else {
            return false
        }

        let hasExistingConfiguration = defaults.object(forKey: "customOrder") != nil
        guard !AXIsProcessTrusted(), !hasExistingConfiguration else {
            defaults.set(true, forKey: accessibilityOnboardingDefaultsKey)
            return false
        }
        return true
    }

    private func showInitialAccessibilityOnboarding() {
        guard accessibilityOnboardingWindow == nil else { return }
        let onboardingWidth: CGFloat = 420
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: onboardingWidth, height: 300),
                              styleMask: [.titled, .fullSizeContentView],
                              backing: .buffered,
                              defer: false)
        window.title = tr("Accessibility Access")
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = true
        window.level = .floating
        window.standardWindowButton(.closeButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true

        let glassSurface: NSView
        if let glassType = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassType.init(frame: NSRect(x: 0, y: 0, width: onboardingWidth, height: 300))
            if glass.responds(to: NSSelectorFromString("setCornerRadius:")) {
                glass.setValue(20, forKey: "cornerRadius")
            }
            glassSurface = glass
        } else {
            let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: onboardingWidth, height: 300))
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            glassSurface = effect
        }
        glassSurface.wantsLayer = true
        glassSurface.layer?.cornerRadius = 20
        glassSurface.layer?.masksToBounds = true
        glassSurface.layer?.borderWidth = 1
        glassSurface.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        window.contentView = glassSurface

        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        let appIcon = NSImageView()
        appIcon.translatesAutoresizingMaskIntoConstraints = false
        appIcon.image = NSApp.applicationIconImage
        appIcon.imageScaling = .scaleProportionallyUpOrDown
        header.addSubview(appIcon)

        let badge = AccessibilityOnboardingBadgeView()
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 11
        badge.layer?.masksToBounds = true
        header.addSubview(badge)

        let accessibilitySymbol = NSImageView()
        accessibilitySymbol.translatesAutoresizingMaskIntoConstraints = false
        let symbol = NSImage(systemSymbolName: "accessibility",
                             accessibilityDescription: tr("Accessibility Access"))
            ?? NSImage(systemSymbolName: "hand.raised.fill",
                       accessibilityDescription: tr("Accessibility Access"))
        accessibilitySymbol.image = symbol?.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        accessibilitySymbol.contentTintColor = .white
        badge.addSubview(accessibilitySymbol)

        let title = NSTextField(labelWithString: tr("Accessibility onboarding title"))
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.alignment = .center
        title.maximumNumberOfLines = 0
        title.preferredMaxLayoutWidth = onboardingWidth - 56
        title.cell?.wraps = true
        title.cell?.isScrollable = false

        let message = NSTextField(wrappingLabelWithString: tr("Accessibility onboarding message"))
        message.font = .systemFont(ofSize: 13)
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        message.maximumNumberOfLines = 0
        message.preferredMaxLayoutWidth = 310
        message.setContentCompressionResistancePriority(.required, for: .vertical)

        let continueButton = NSButton(title: tr("Continue Without"),
                                      target: self,
                                      action: #selector(continueWithoutAccessibility))
        continueButton.bezelStyle = .rounded
        continueButton.controlSize = .large
        continueButton.keyEquivalent = "\u{1b}"

        let allowButton = NSButton(title: tr("Allow Accessibility Access"),
                                   target: self,
                                   action: #selector(authorizeAccessibilityFromOnboarding))
        allowButton.bezelStyle = .rounded
        allowButton.bezelColor = .controlAccentColor
        allowButton.contentTintColor = .white
        allowButton.controlSize = .large
        allowButton.keyEquivalent = "\r"

        let actions = NSStackView(views: [continueButton, allowButton])
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.distribution = .fill
        actions.spacing = 10

        let stack = NSStackView(views: [header, title, message, actions])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.distribution = .fill
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setCustomSpacing(14, after: header)
        stack.setCustomSpacing(10, after: title)
        stack.setCustomSpacing(22, after: message)

        glassSurface.addSubview(stack)
        NSLayoutConstraint.activate([
            header.widthAnchor.constraint(equalToConstant: 64),
            header.heightAnchor.constraint(equalToConstant: 64),
            appIcon.widthAnchor.constraint(equalToConstant: 64),
            appIcon.heightAnchor.constraint(equalToConstant: 64),
            appIcon.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            appIcon.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 22),
            badge.heightAnchor.constraint(equalToConstant: 22),
            badge.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            badge.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            accessibilitySymbol.widthAnchor.constraint(equalToConstant: 14),
            accessibilitySymbol.heightAnchor.constraint(equalToConstant: 14),
            accessibilitySymbol.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            accessibilitySymbol.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            title.widthAnchor.constraint(lessThanOrEqualToConstant: onboardingWidth - 56),
            message.widthAnchor.constraint(lessThanOrEqualToConstant: 310),
            actions.widthAnchor.constraint(lessThanOrEqualToConstant: onboardingWidth - 56),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: glassSurface.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: glassSurface.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: glassSurface.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: glassSurface.bottomAnchor, constant: -24),
            stack.centerXAnchor.constraint(equalTo: glassSurface.centerXAnchor)
        ])

        glassSurface.layoutSubtreeIfNeeded()
        window.setContentSize(NSSize(width: onboardingWidth, height: stack.fittingSize.height + 48))
        window.center()
        accessibilityOnboardingWindow = window
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self,
                  let window,
                  self.accessibilityOnboardingWindow === window else {
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func authorizeAccessibilityFromOnboarding() {
        completeInitialAccessibilityOnboarding()
        requestAccessibilityPermission()
    }

    @objc private func continueWithoutAccessibility() {
        completeInitialAccessibilityOnboarding()
    }

    private func completeInitialAccessibilityOnboarding() {
        UserDefaults.standard.set(true, forKey: accessibilityOnboardingDefaultsKey)
        accessibilityOnboardingWindow?.close()
        accessibilityOnboardingWindow = nil
    }

    @objc private func requestAccessibilityPermissionFromMenu() {
        requestAccessibilityPermission()
    }

    private func requestAccessibilityPermission() {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)

        if let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
           !NSWorkspace.shared.open(settingsURL) {
            NSLog("DockLauncher: could not open Accessibility settings")
        }
        monitorAccessibilityPermission()
    }

    private func monitorAccessibilityPermission() {
        accessibilityPermissionTimer?.invalidate()
        if AXIsProcessTrusted() {
            accessibilityPermissionDidBecomeTrusted()
            return
        }

        var remainingChecks = 60
        accessibilityPermissionTimer = Timer.scheduledTimer(withTimeInterval: 1,
                                                             repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            if AXIsProcessTrusted() {
                timer.invalidate()
                self.accessibilityPermissionTimer = nil
                self.accessibilityPermissionDidBecomeTrusted()
                return
            }
            remainingChecks -= 1
            if remainingChecks == 0 {
                timer.invalidate()
                self.accessibilityPermissionTimer = nil
            }
        }
    }

    private func accessibilityPermissionDidBecomeTrusted() {
        accessibilityPermissionTimer?.invalidate()
        accessibilityPermissionTimer = nil
        registerHotKeys()
        refreshSnapDividerState()
        buildSettingsMenu()
    }

    func dockStateDidChange() {
        refreshSnapDividerState()
        if settingsWindow?.isVisible == true {
            refreshPreferences()
        }
        if peekPanel?.isVisible == true {
            showPeekHUD()
        }
    }

    @objc func workspaceDidWake(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.registerHotKeys()
        }
    }

    deinit {
        cleanupRuntimeResources()
    }

    // MARK: - Barre des menus (même menu pour tous les types de clic)

    func setupStatusItem() {
        if statusItem == nil {
            statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            settingsMenu.delegate = self
            statusItem.menu = settingsMenu
        }

        if let button = statusItem.button {
            if let icon = NSImage(named: "MenuBarIcon") {
                icon.isTemplate = true
                button.image = icon
            } else {
                button.image = NSImage(systemSymbolName: "square.grid.3x3.fill", accessibilityDescription: "DockLauncher")
            }
        }

    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === settingsMenu else { return }
        buildSettingsMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === settingsMenu else { return }
        buildSettingsMenu()
    }

    func buildSettingsMenu() {
        guard !isBuildingSettingsMenu else { return }
        isBuildingSettingsMenu = true
        defer { isBuildingSettingsMenu = false }
        settingsMenu.removeAllItems()

        let shortcutHeader = NSMenuItem(title: tr("Keyboard shortcut"), action: nil, keyEquivalent: "")
        shortcutHeader.isEnabled = false
        settingsMenu.addItem(shortcutHeader)

        for (index, option) in modifierOptions.enumerated() {
            let item = NSMenuItem(title: option.title, action: #selector(selectModifier(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = (index == selectedModifierIndex) ? .on : .off
            settingsMenu.addItem(item)
        }

        settingsMenu.addItem(NSMenuItem.separator())

        let appsHeader = NSMenuItem(title: tr("Applications"), action: nil, keyEquivalent: "")
        appsHeader.isEnabled = false
        settingsMenu.addItem(appsHeader)

        if isFeatureEnabled(.optionClickQuit) {
            let appsHint = NSMenuItem(title: tr("Option-click a running app to quit"), action: nil, keyEquivalent: "")
            appsHint.isEnabled = false
            settingsMenu.addItem(appsHint)
        }

        let running = NSWorkspace.shared.runningApplications
        let runningBundles = Set(running.compactMap { $0.bundleIdentifier })
        let dockPaths = Set(getDockApps().map(\.path))
        for app in getActiveShortcutApps() where dockPaths.contains(app.url.path) {
            let url = app.url
            let displayName = FileManager.default.displayName(atPath: url.path)
            guard let bundleID = Bundle(url: url)?.bundleIdentifier else { continue }
            let isRunning = runningBundles.contains(bundleID)
            let shortcutLabel = app.number == 10 ? "0" : "\(app.number)"
            let title = (isRunning ? "● " : "") + "\(shortcutLabel). " + displayName
            let item = NSMenuItem(title: title, action: #selector(menuAppItemClicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.isEnabled = true
            settingsMenu.addItem(item)
        }

        settingsMenu.addItem(NSMenuItem.separator())
        let languageItem = NSMenuItem(title: tr("Language"), action: nil, keyEquivalent: "")
        let languageSubmenu = NSMenu()
        for (index, option) in languageOptions.enumerated() {
            let title = option.code == nil ? tr("System default") : option.name
            let item = NSMenuItem(title: title, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = (index == selectedLanguageIndex) ? .on : .off
            languageSubmenu.addItem(item)
            if index == 0 { languageSubmenu.addItem(NSMenuItem.separator()) }
        }
        languageItem.submenu = languageSubmenu
        settingsMenu.addItem(languageItem)

        settingsMenu.addItem(NSMenuItem.separator())
        let preferencesItem = NSMenuItem(title: tr("Preferences…"), action: #selector(showPreferences), keyEquivalent: ",")
        preferencesItem.target = self
        settingsMenu.addItem(preferencesItem)

        if !AXIsProcessTrusted() {
            settingsMenu.addItem(NSMenuItem.separator())
            let accessibilityItem = NSMenuItem(title: tr("Allow Accessibility…"),
                                               action: #selector(requestAccessibilityPermissionFromMenu),
                                               keyEquivalent: "")
            accessibilityItem.target = self
            settingsMenu.addItem(accessibilityItem)
        }

        settingsMenu.addItem(NSMenuItem.separator())
        let quitItem = NSMenuItem(title: tr("Quit DockLauncher"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        settingsMenu.addItem(quitItem)
    }

    @objc func quitApp() {
        NSApp.terminate(nil)
    }

    @objc func selectModifier(_ sender: NSMenuItem) {
        selectedModifierIndex = sender.tag
        registerHotKeys() // ré-applique immédiatement le nouveau raccourci
        refreshPreferences()
    }

    @objc func toggleIgnoreFinder(_ sender: NSMenuItem) {
        ignoreFinder.toggle()
        syncFinderExclusion(ignoreFinder)
        refreshPreferences()
    }

    @objc func menuAppItemClicked(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        if isFeatureEnabled(.optionClickQuit),
           NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            quitApplication(url)
        } else {
            activateApplication(url)
        }
    }

    @objc func menuAppQuitClicked(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        quitApplication(url)
    }

    // MARK: - Langue

    @objc func selectLanguage(_ sender: NSMenuItem) {
        applyLanguage(languageOptions[sender.tag].code)
    }

    @objc func selectLanguageFromPreferences(_ sender: NSPopUpButton) {
        applyLanguage(languageOptions[sender.indexOfSelectedItem].code)
    }

    func applyLanguage(_ code: String?) {
        if let code = code {
            UserDefaults.standard.set(code, forKey: "language")
        } else {
            UserDefaults.standard.removeObject(forKey: "language")
        }

        // La fenêtre de préférences est reconstruite pour prendre la nouvelle langue
        let wasVisible = settingsWindow?.isVisible ?? false
        let oldOrigin = settingsWindow?.frame.origin
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.settingsWindow?.close()
            self.settingsWindow = nil
            self.shortcutPopup = nil
            self.languagePopup = nil
            self.hudGlassStylePopup = nil
            self.featureCheckboxes.removeAll()
            self.featureShortcutHintLabels.removeAll()
            self.preferencesSidebarButtons.removeAll()
            self.preferencesSidebarBackgrounds.removeAll()
            self.preferencesSectionAnchors.removeAll()
            if let observer = self.preferencesScrollObserver {
                NotificationCenter.default.removeObserver(observer)
            }
            self.preferencesScrollObserver = nil
            self.preferencesScrollView = nil
            self.orderTable = nil
            if wasVisible {
                self.showPreferences()
                if let origin = oldOrigin { self.settingsWindow?.setFrameOrigin(origin) }
            }
        }
    }

}
