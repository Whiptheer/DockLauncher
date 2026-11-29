import Cocoa
import Carbon
import ApplicationServices

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var hotKeyRefs: [EventHotKeyRef?] = []
    var eventHandlerRef: EventHandlerRef?
    var restoreFrames: [CFHashCode: CGRect] = [:]
    var snappedFrames: [CFHashCode: CGRect] = [:]
    var snappedWindowGroups: [CGWindowID: SnappedWindowGroup] = [:]
    var snapDividerController: SnapDividerController?
    var snapDividerRefreshTimer: Timer?
    var lastSnapDividerResizeTime: TimeInterval = 0
    var statusItem: NSStatusItem!
    let settingsMenu = NSMenu()
    var globalFlagsMonitor: Any?
    var localFlagsMonitor: Any?
    var peekTimer: DispatchWorkItem?
    var peekPanel: NSPanel?
    var dockMonitor: DockMonitor?
    var settingsBackupWorkItem: DispatchWorkItem?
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
        settingsBackupWorkItem?.cancel()
        stopSnapDividerTracking()
        dockMonitor?.stop()
        backupUserSettings()
    }

    func dockStateDidChange() {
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
        settingsBackupWorkItem?.cancel()
        NotificationCenter.default.removeObserver(self,
                                                  name: UserDefaults.didChangeNotification,
                                                  object: UserDefaults.standard)
        unregisterHotKeys()
        stopSnapDividerTracking()
        dockMonitor?.stop()
        cancelPeek()
        if let eventHandlerRef = eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
        if let monitor = globalFlagsMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = localFlagsMonitor { NSEvent.removeMonitor(monitor) }
    }

    // MARK: - Barre des menus (même menu pour tous les types de clic)

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem.button {
            if let icon = NSImage(named: "MenuBarIcon") {
                icon.isTemplate = true
                button.image = icon
            } else {
                button.image = NSImage(systemSymbolName: "square.grid.3x3.fill", accessibilityDescription: "DockLauncher")
            }
        }

        settingsMenu.delegate = self
        statusItem.menu = settingsMenu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === settingsMenu {
            buildSettingsMenu()
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === settingsMenu {
            buildSettingsMenu()
        }
    }

    func buildSettingsMenu() {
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
