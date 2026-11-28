import Cocoa
import Carbon
import ApplicationServices

struct ModifierOption {
    let title: String
    let symbols: String
    let flags: UInt32
}

private enum WindowShortcutAction: UInt32 {
    case snapLeft = 100
    case snapRight
    case snapUp
    case snapDown
    case moveLeft = 110
    case moveRight
    case moveUp
    case moveDown
}

private enum FeaturePreference: Int, CaseIterable {
    case appShortcuts
    case windowlessReopening
    case windowSnapping
    case displayMovement
    case peekMenu
    case optionClickQuit
    case finderHandling

    var defaultsKey: String {
        switch self {
        case .appShortcuts: return "enableAppShortcuts"
        case .windowlessReopening: return "enableWindowlessReopening"
        case .windowSnapping: return "enableWindowSnapping"
        case .displayMovement: return "enableDisplayMovement"
        case .peekMenu: return "enablePeekMenu"
        case .optionClickQuit: return "enableOptionClickQuit"
        case .finderHandling: return "enableFinderHandling"
        }
    }

    var titleKey: String {
        switch self {
        case .appShortcuts: return "Enable app number shortcuts"
        case .windowlessReopening: return "Open apps with no windows"
        case .windowSnapping: return "Enable window snapping"
        case .displayMovement: return "Enable moving windows between displays"
        case .peekMenu: return "Enable hold-to-peek app menu"
        case .optionClickQuit: return "Enable Option-click to quit"
        case .finderHandling: return "Enable special Finder behavior"
        }
    }
}

let modifierOptions: [ModifierOption] = [
    ModifierOption(title: "⌘⌥  (Cmd + Option)", symbols: "⌘⌥", flags: UInt32(cmdKey | optionKey)),
    ModifierOption(title: "⌘⌃  (Cmd + Control)", symbols: "⌘⌃", flags: UInt32(cmdKey | controlKey)),
    ModifierOption(title: "⌘⇧  (Cmd + Shift)", symbols: "⌘⇧", flags: UInt32(cmdKey | shiftKey)),
    ModifierOption(title: "⌘⇧⌥  (Cmd + Shift + Option)", symbols: "⌘⇧⌥", flags: UInt32(cmdKey | shiftKey | optionKey)),
]

let rowDragType = NSPasteboard.PasteboardType("com.noam.docklauncher.row")

struct LanguageOption {
    let code: String?   // nil = suivre la langue du système
    let name: String    // nom affiché dans sa propre langue
}

let languageOptions: [LanguageOption] = [
    LanguageOption(code: nil, name: ""),
    LanguageOption(code: "en", name: "English"),
    LanguageOption(code: "fr", name: "Français"),
    LanguageOption(code: "es", name: "Español"),
    LanguageOption(code: "de", name: "Deutsch"),
    LanguageOption(code: "ja", name: "日本語"),
    LanguageOption(code: "zh-Hans", name: "简体中文"),
    LanguageOption(code: "pt", name: "Português"),
    LanguageOption(code: "ru", name: "Русский"),
]

/// Traduction avec langue forcée par l'utilisateur (sinon langue du système).
func tr(_ key: String) -> String {
    if let code = UserDefaults.standard.string(forKey: "language"),
       let path = Bundle.main.path(forResource: code, ofType: "lproj"),
       let bundle = Bundle(path: path) {
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
    return Bundle.main.localizedString(forKey: key, value: key, table: nil)
}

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

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var hotKeyRefs: [EventHotKeyRef?] = []
    var eventHandlerRef: EventHandlerRef?
    var restoreFrames: [CFHashCode: CGRect] = [:]
    var statusItem: NSStatusItem!
    let settingsMenu = NSMenu()
    var globalFlagsMonitor: Any?
    var localFlagsMonitor: Any?
    var peekTimer: DispatchWorkItem?
    var peekPanel: NSPanel?
    private var settingsBackupWorkItem: DispatchWorkItem?
    private var peekDelaySlider: NSSlider?
    private var peekDelayValueLabel: NSTextField?
    private let persistedPreferenceKeys = [
        "modifierIndex",
        "peekDelay",
        "enableAppShortcuts",
        "enableWindowlessReopening",
        "enableWindowSnapping",
        "enableDisplayMovement",
        "enablePeekMenu",
        "enableOptionClickQuit",
        "enableFinderHandling",
        "ignoreFinder",
        "language",
        "excludedAppPaths",
        "customOrder"
    ]

    // Fenêtre de préférences
    var settingsWindow: NSWindow?
    var shortcutPopup: NSPopUpButton?
    var languagePopup: NSPopUpButton?
    var finderCheckbox: NSButton?
    private var finderShortcutHintLabel: NSTextField?
    private var featureCheckboxes: [FeaturePreference: NSButton] = [:]
    private var featureShortcutHintLabels: [FeaturePreference: NSTextField] = [:]
    var orderTable: NSTableView?
    var prefApps: [URL] = []

    let keyCodes: [Int: UInt32] = [
        1: 18, 2: 19, 3: 20, 4: 21, 5: 23,
        6: 22, 7: 26, 8: 28, 9: 25, 10: 29
    ]

    // MARK: - Préférences persistées

    var selectedModifierIndex: Int {
        get {
            let value = UserDefaults.standard.integer(forKey: "modifierIndex")
            if modifierOptions.indices.contains(value) {
                return value
            }
            UserDefaults.standard.set(0, forKey: "modifierIndex")
            return 0
        }
        set {
            let safeValue = modifierOptions.indices.contains(newValue) ? newValue : 0
            UserDefaults.standard.set(safeValue, forKey: "modifierIndex")
        }
    }

    private var peekDelay: TimeInterval {
        get {
            guard UserDefaults.standard.object(forKey: "peekDelay") != nil else { return 0.45 }
            return min(max(UserDefaults.standard.double(forKey: "peekDelay"), 0.1), 1.5)
        }
        set {
            let steppedValue = (newValue / 0.05).rounded() * 0.05
            UserDefaults.standard.set(min(max(steppedValue, 0.1), 1.5), forKey: "peekDelay")
        }
    }

    private var peekDelayText: String {
        String(format: "%.2f s", peekDelay)
    }

    private func isFeatureEnabled(_ feature: FeaturePreference) -> Bool {
        UserDefaults.standard.object(forKey: feature.defaultsKey) as? Bool ?? true
    }

    private func setFeature(_ feature: FeaturePreference, enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: feature.defaultsKey)
    }

    var ignoreFinder: Bool {
        get { UserDefaults.standard.bool(forKey: "ignoreFinder") }
        set { UserDefaults.standard.set(newValue, forKey: "ignoreFinder") }
    }

    var excludedAppPaths: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "excludedAppPaths") ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: "excludedAppPaths") }
    }

    var selectedLanguageIndex: Int {
        let current = UserDefaults.standard.string(forKey: "language")
        return languageOptions.firstIndex(where: { $0.code == current }) ?? 0
    }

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
        installModifierMonitors()
        backupUserSettings()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(workspaceDidWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    @objc private func userDefaultsDidChange(_ notification: Notification) {
        settingsBackupWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.backupUserSettings()
        }
        settingsBackupWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    func applicationWillTerminate(_ notification: Notification) {
        settingsBackupWorkItem?.cancel()
        backupUserSettings()
    }

    private var userSettingsBackupURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("DockLauncher", isDirectory: true)
            .appendingPathComponent("UserPreferences.plist")
    }

    private func restoreUserSettingsBackup() {
        guard let backupURL = userSettingsBackupURL,
              FileManager.default.fileExists(atPath: backupURL.path) else {
            return
        }

        do {
            let data = try Data(contentsOf: backupURL)
            let propertyList = try PropertyListSerialization.propertyList(from: data,
                                                                          options: [],
                                                                          format: nil)
            guard let backup = propertyList as? [String: Any] else {
                NSLog("DockLauncher: preference backup has an invalid format")
                return
            }

            for key in persistedPreferenceKeys where UserDefaults.standard.object(forKey: key) == nil {
                if let value = backup[key] {
                    UserDefaults.standard.set(value, forKey: key)
                }
            }
        } catch {
            NSLog("DockLauncher: could not restore preference backup: %@",
                  error.localizedDescription)
        }
    }

    private func backupUserSettings() {
        guard let backupURL = userSettingsBackupURL else {
            NSLog("DockLauncher: could not locate Application Support for preference backup")
            return
        }

        var snapshot: [String: Any] = [:]
        for key in persistedPreferenceKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                snapshot[key] = value
            }
        }

        do {
            try FileManager.default.createDirectory(at: backupURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: snapshot,
                                                          format: .xml,
                                                          options: 0)
            try data.write(to: backupURL, options: .atomic)
        } catch {
            NSLog("DockLauncher: could not save preference backup: %@",
                  error.localizedDescription)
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
        for (slot, url) in getDockApps().prefix(10).enumerated() {
            let displayName = FileManager.default.displayName(atPath: url.path)
            guard let bundleID = Bundle(url: url)?.bundleIdentifier else { continue }
            let isRunning = runningBundles.contains(bundleID)
            let shortcutLabel = slot == 9 ? "0" : "\(slot + 1)"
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
            self.finderCheckbox = nil
            self.featureCheckboxes.removeAll()
            self.orderTable = nil
            if wasVisible {
                self.showPreferences()
                if let origin = oldOrigin { self.settingsWindow?.setFrameOrigin(origin) }
            }
        }
    }

    // MARK: - Fenêtre de préférences

    @objc func showPreferences() {
        if settingsWindow == nil {
            buildPreferencesWindow()
        }
        refreshPreferences()
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func buildPreferencesWindow() {
        let width: CGFloat = 620
        let height: CGFloat = 760

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.title = tr("DockLauncher – Preferences")
        window.isReleasedWhenClosed = false
        window.center()

        let contentView = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        window.contentView = contentView

        let titleLabel = NSTextField(labelWithString: tr("DockLauncher Settings"))
        titleLabel.font = NSFont.boldSystemFont(ofSize: 16)
        titleLabel.frame = NSRect(x: 24, y: 716, width: 572, height: 24)
        contentView.addSubview(titleLabel)

        let shortcutLabel = NSTextField(labelWithString: tr("Keyboard shortcut"))
        shortcutLabel.frame = NSRect(x: 24, y: 674, width: 150, height: 20)
        contentView.addSubview(shortcutLabel)

        let popup = NSPopUpButton(frame: NSRect(x: 190, y: 670, width: 406, height: 26))
        popup.addItems(withTitles: modifierOptions.map { $0.title })
        popup.target = self
        popup.action = #selector(selectModifierFromPreferences(_:))
        contentView.addSubview(popup)
        shortcutPopup = popup

        let languageLabel = NSTextField(labelWithString: tr("Language"))
        languageLabel.frame = NSRect(x: 24, y: 638, width: 150, height: 20)
        contentView.addSubview(languageLabel)

        let langPopup = NSPopUpButton(frame: NSRect(x: 190, y: 634, width: 406, height: 26))
        langPopup.addItems(withTitles: languageOptions.map { $0.code == nil ? tr("System default") : $0.name })
        langPopup.target = self
        langPopup.action = #selector(selectLanguageFromPreferences(_:))
        contentView.addSubview(langPopup)
        languagePopup = langPopup

        let checkbox = NSButton(checkboxWithTitle: tr("Ignore Finder in the app list"),
                                target: self,
                                action: #selector(toggleIgnoreFinderFromPreferences(_:)))
        checkbox.frame = NSRect(x: 24, y: 598, width: 340, height: 20)
        contentView.addSubview(checkbox)
        finderCheckbox = checkbox

        let finderHint = NSTextField(labelWithString: tr("Removes Finder from numbered shortcuts"))
        finderHint.font = NSFont.systemFont(ofSize: 10)
        finderHint.textColor = .secondaryLabelColor
        finderHint.alignment = .right
        finderHint.lineBreakMode = .byTruncatingTail
        finderHint.frame = NSRect(x: 370, y: 598, width: 226, height: 20)
        contentView.addSubview(finderHint)
        finderShortcutHintLabel = finderHint

        let featuresLabel = NSTextField(labelWithString: tr("Features"))
        featuresLabel.font = NSFont.boldSystemFont(ofSize: 13)
        featuresLabel.frame = NSRect(x: 24, y: 562, width: 572, height: 18)
        contentView.addSubview(featuresLabel)

        featureCheckboxes.removeAll()
        featureShortcutHintLabels.removeAll()
        for (index, feature) in FeaturePreference.allCases.enumerated() {
            let checkbox = NSButton(checkboxWithTitle: tr(feature.titleKey),
                                    target: self,
                                    action: #selector(toggleFeatureFromPreferences(_:)))
            checkbox.tag = feature.rawValue
            checkbox.frame = NSRect(x: 24, y: 536 - CGFloat(index) * 26, width: 340, height: 20)
            contentView.addSubview(checkbox)
            featureCheckboxes[feature] = checkbox

            let hint = NSTextField(labelWithString: "")
            hint.font = NSFont.systemFont(ofSize: 10)
            hint.textColor = .secondaryLabelColor
            hint.alignment = .right
            hint.lineBreakMode = .byTruncatingTail
            hint.frame = NSRect(x: 370, y: 536 - CGFloat(index) * 26, width: 226, height: 20)
            contentView.addSubview(hint)
            featureShortcutHintLabels[feature] = hint
        }

        let peekDelayLabel = NSTextField(labelWithString: tr("Peek menu delay"))
        peekDelayLabel.frame = NSRect(x: 24, y: 340, width: 150, height: 20)
        contentView.addSubview(peekDelayLabel)

        let peekDelaySlider = NSSlider(value: peekDelay,
                                       minValue: 0.1,
                                       maxValue: 1.5,
                                       target: self,
                                       action: #selector(selectPeekDelay(_:)))
        peekDelaySlider.isContinuous = false
        peekDelaySlider.frame = NSRect(x: 190, y: 338, width: 300, height: 24)
        contentView.addSubview(peekDelaySlider)
        self.peekDelaySlider = peekDelaySlider

        let peekDelayValue = NSTextField(labelWithString: peekDelayText)
        peekDelayValue.alignment = .right
        peekDelayValue.frame = NSRect(x: 500, y: 340, width: 96, height: 20)
        contentView.addSubview(peekDelayValue)
        peekDelayValueLabel = peekDelayValue

        let sectionLabel = NSTextField(labelWithString: tr("App order"))
        sectionLabel.font = NSFont.boldSystemFont(ofSize: 13)
        sectionLabel.frame = NSRect(x: 24, y: 302, width: 572, height: 18)
        contentView.addSubview(sectionLabel)

        let hintLabel = NSTextField(labelWithString: tr("Drag and drop rows to reorder. Your Dock is not modified."))
        hintLabel.font = NSFont.systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.frame = NSRect(x: 24, y: 282, width: 452, height: 16)
        contentView.addSubview(hintLabel)

        // Tableau réordonnable
        let table = NSTableView()
        let excludedColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("excluded"))
        excludedColumn.title = tr("Use shortcut")
        excludedColumn.width = 82
        excludedColumn.minWidth = 82
        let shortcutColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("shortcut"))
        shortcutColumn.title = tr("Shortcut")
        shortcutColumn.width = 90
        shortcutColumn.minWidth = 70
        let appColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("app"))
        appColumn.title = tr("Application")
        appColumn.width = 258
        table.addTableColumn(excludedColumn)
        table.addTableColumn(shortcutColumn)
        table.addTableColumn(appColumn)
        table.rowHeight = 30
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.registerForDraggedTypes([rowDragType])
        table.draggingDestinationFeedbackStyle = .gap

        let scrollView = NSScrollView(frame: NSRect(x: 24, y: 64, width: 572, height: 200))
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        contentView.addSubview(scrollView)
        orderTable = table

        let resetButton = NSButton(title: tr("Reset to Dock order"), target: self, action: #selector(resetOrder))
        resetButton.bezelStyle = .rounded
        resetButton.frame = NSRect(x: 24, y: 24, width: 216, height: 28)
        contentView.addSubview(resetButton)

        let upButton = NSButton(title: tr("↑ Move up"), target: self, action: #selector(moveSelectedUp))
        upButton.bezelStyle = .rounded
        upButton.frame = NSRect(x: 248, y: 24, width: 110, height: 28)
        contentView.addSubview(upButton)

        let downButton = NSButton(title: tr("↓ Move down"), target: self, action: #selector(moveSelectedDown))
        downButton.bezelStyle = .rounded
        downButton.frame = NSRect(x: 366, y: 24, width: 110, height: 28)
        contentView.addSubview(downButton)

        settingsWindow = window
    }

    func refreshPreferences() {
        shortcutPopup?.selectItem(at: selectedModifierIndex)
        languagePopup?.selectItem(at: selectedLanguageIndex)
        finderCheckbox?.state = ignoreFinder ? .on : .off
        finderShortcutHintLabel?.stringValue = tr("Removes Finder from numbered shortcuts")
        finderShortcutHintLabel?.toolTip = finderShortcutHintLabel?.stringValue
        for (feature, checkbox) in featureCheckboxes {
            checkbox.state = isFeatureEnabled(feature) ? .on : .off
        }
        peekDelaySlider?.doubleValue = peekDelay
        peekDelaySlider?.isEnabled = isFeatureEnabled(.peekMenu)
        peekDelayValueLabel?.stringValue = peekDelayText
        refreshFeatureShortcutHints()
        prefApps = orderedApps()
        orderTable?.reloadData()
    }

    private func refreshFeatureShortcutHints() {
        let modifier = modifierOptions[selectedModifierIndex].symbols
        let displayMoveModifier = modifierOptions[selectedModifierIndex].flags & UInt32(shiftKey) == 0
            ? "⇧"
            : "⌃"

        for (feature, label) in featureShortcutHintLabels {
            let hint: String
            switch feature {
            case .appShortcuts:
                hint = String(format: tr("Apps: %@ + 1–0"), modifier)
            case .windowlessReopening:
                hint = String(format: tr("No-window apps: %@ + number"), modifier)
            case .windowSnapping:
                hint = String(format: tr("Snap: %@ + arrows"), modifier)
            case .displayMovement:
                hint = String(format: tr("Move display: %@ + %@ + arrows"),
                              modifier,
                              displayMoveModifier)
            case .peekMenu:
                hint = String(format: tr("Peek: hold %@ (%@)"), modifier, peekDelayText)
            case .optionClickQuit:
                hint = tr("Quit: ⌥-click a running app")
            case .finderHandling:
                if isFeatureEnabled(.appShortcuts),
                   let finderIndex = getActiveShortcutApps().firstIndex(where: { isFinder($0) }),
                   finderIndex < 10 {
                    let number = finderIndex == 9 ? "0" : "\(finderIndex + 1)"
                    hint = String(format: tr("Finder: %@ + %@"), modifier, number)
                } else {
                    hint = tr("Finder: no number shortcut")
                }
            }
            label.stringValue = hint
            label.toolTip = hint
        }
    }

    @objc func toggleFeatureFromPreferences(_ sender: NSButton) {
        guard let feature = FeaturePreference(rawValue: sender.tag) else { return }
        let enabled = sender.state == .on
        setFeature(feature, enabled: enabled)
        if feature == .peekMenu && !enabled {
            cancelPeek()
        }
        if feature == .peekMenu {
            peekDelaySlider?.isEnabled = enabled
        }
        registerHotKeys()
        refreshFeatureShortcutHints()
    }

    @objc func selectModifierFromPreferences(_ sender: NSPopUpButton) {
        selectedModifierIndex = sender.indexOfSelectedItem
        registerHotKeys()
        refreshFeatureShortcutHints()
        orderTable?.reloadData() // met à jour les libellés de raccourci
    }

    @objc func selectPeekDelay(_ sender: NSSlider) {
        peekDelay = sender.doubleValue
        sender.doubleValue = peekDelay
        peekDelayValueLabel?.stringValue = peekDelayText
        refreshFeatureShortcutHints()
    }

    @objc func toggleIgnoreFinderFromPreferences(_ sender: NSButton) {
        ignoreFinder = (sender.state == .on)
        syncFinderExclusion(ignoreFinder)
        refreshPreferences()
    }

    @objc func toggleAppExclusion(_ sender: NSButton) {
        guard sender.tag >= 0 && sender.tag < prefApps.count else { return }
        let url = prefApps[sender.tag]
        var excluded = excludedAppPaths
        if sender.state == .off {
            excluded.insert(url.path)
        } else {
            excluded.remove(url.path)
        }
        excludedAppPaths = excluded
        if isFinder(url) {
            ignoreFinder = excluded.contains(url.path)
            finderCheckbox?.state = ignoreFinder ? .on : .off
        }
        registerHotKeys()
        refreshPreferences()
    }

    @objc func resetOrder() {
        UserDefaults.standard.removeObject(forKey: "customOrder")
        refreshPreferences()
    }

    @objc func moveSelectedUp() { moveSelected(by: -1) }
    @objc func moveSelectedDown() { moveSelected(by: 1) }

    func moveSelected(by delta: Int) {
        guard let table = orderTable else { return }
        let row = table.selectedRow
        guard row >= 0 else { return }
        let target = row + delta
        guard target >= 0 && target < prefApps.count else { return }
        prefApps.swapAt(row, target)
        saveOrder()
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
    }

    // MARK: - Tableau : source de données

    func numberOfRows(in tableView: NSTableView) -> Int {
        return prefApps.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < prefApps.count, let identifier = tableColumn?.identifier.rawValue else { return nil }
        let url = prefApps[row]
        let cell = NSTableCellView()

        let excluded = isExcluded(url)
        if identifier == "excluded" {
            let checkbox = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleAppExclusion(_:)))
            checkbox.tag = row
            checkbox.state = excluded ? .off : .on
            checkbox.translatesAutoresizingMaskIntoConstraints = false
            checkbox.toolTip = tr("Use shortcut")
            cell.addSubview(checkbox)
            NSLayoutConstraint.activate([
                checkbox.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 28),
                checkbox.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        } else if identifier == "shortcut" {
            var slot = 0
            for app in prefApps.prefix(row + 1) {
                if !isExcluded(app) { slot += 1 }
            }
            let hasShortcut = !excluded && slot >= 1 && slot <= 10
            let text = hasShortcut ? "\(modifierOptions[selectedModifierIndex].symbols)\(slot == 10 ? "0" : "\(slot)")" : "—"
            let label = NSTextField(labelWithString: text)
            label.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .medium)
            label.textColor = hasShortcut ? .labelColor : .tertiaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        } else {
            let iconView = NSImageView()
            iconView.image = NSWorkspace.shared.icon(forFile: url.path)
            iconView.translatesAutoresizingMaskIntoConstraints = false

            let name = NSTextField(labelWithString: FileManager.default.displayName(atPath: url.path))
            name.lineBreakMode = .byTruncatingTail
            name.translatesAutoresizingMaskIntoConstraints = false
            name.textColor = excluded ? .tertiaryLabelColor : .labelColor

            cell.addSubview(iconView)
            cell.addSubview(name)
            NSLayoutConstraint.activate([
                iconView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                iconView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                iconView.widthAnchor.constraint(equalToConstant: 22),
                iconView.heightAnchor.constraint(equalToConstant: 22),
                name.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
                name.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
                name.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        }
        return cell
    }

    // MARK: - Tableau : glisser-déposer

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let item = NSPasteboardItem()
        item.setString(String(row), forType: rowDragType)
        return item
    }

    func tableView(_ tableView: NSTableView,
                   validateDrop info: NSDraggingInfo,
                   proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        if dropOperation == .on {
            tableView.setDropRow(row, dropOperation: .above)
        }
        return .move
    }

    func tableView(_ tableView: NSTableView,
                   acceptDrop info: NSDraggingInfo,
                   row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard let items = info.draggingPasteboard.pasteboardItems,
              let from = items.compactMap({ $0.string(forType: rowDragType) }).compactMap({ Int($0) }).first,
              from >= 0 && from < prefApps.count else { return false }

        var apps = prefApps
        let moved = apps.remove(at: from)
        var destination = row
        if from < row { destination -= 1 }
        destination = max(0, min(destination, apps.count))
        apps.insert(moved, at: destination)

        prefApps = apps
        saveOrder()
        tableView.reloadData()
        tableView.selectRowIndexes(IndexSet(integer: destination), byExtendingSelection: false)
        return true
    }

    // MARK: - Ordre des applications (indépendant du Dock)

    func isFinder(_ url: URL) -> Bool {
        return url.lastPathComponent == "Finder.app"
    }

    func isExcluded(_ url: URL) -> Bool {
        if isFinder(url) && ignoreFinder { return true }
        return excludedAppPaths.contains(url.path)
    }

    func syncFinderExclusion(_ excluded: Bool) {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") else { return }
        var paths = excludedAppPaths
        if excluded {
            paths.insert(finderURL.path)
        } else {
            paths.remove(finderURL.path)
        }
        excludedAppPaths = paths
    }

    /// Finder + apps épinglées, dans l'ordre réel du Dock.
    func dockAppsAll() -> [URL] {
        var apps: [URL] = []

        if let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") {
            apps.append(finderURL)
        }

        guard let dockDefaults = UserDefaults(suiteName: "com.apple.dock"),
              let persistentApps = dockDefaults.array(forKey: "persistent-apps") as? [[String: Any]] else {
            return apps
        }

        for entry in persistentApps {
            if let tileData = entry["tile-data"] as? [String: Any],
               let fileData = tileData["file-data"] as? [String: Any],
               let urlString = fileData["_CFURLString"] as? String,
               let url = URL(string: urlString) {
                apps.append(url)
            }
        }

        return apps
    }

    /// Applique l'ordre personnalisé (s'il existe) par-dessus l'ordre du Dock.
    /// Les apps ajoutées au Dock depuis passent à la fin, celles retirées disparaissent.
    func orderedApps() -> [URL] {
        let all = dockAppsAll()
        let saved = UserDefaults.standard.stringArray(forKey: "customOrder") ?? []
        guard !saved.isEmpty else { return all }

        var remaining = all
        var result: [URL] = []
        for path in saved {
            if let index = remaining.firstIndex(where: { $0.path == path }) {
                result.append(remaining.remove(at: index))
            }
        }
        result.append(contentsOf: remaining)
        return result
    }

    /// Liste finale utilisée par les raccourcis (ordre perso, Finder filtré si besoin).
    func getDockApps() -> [URL] {
        let apps = orderedApps()
        return apps.filter { !isExcluded($0) }
    }

    func getActiveShortcutApps() -> [URL] {
        var apps = getDockApps()
        let dockBundleIDs = Set(apps.compactMap { Bundle(url: $0)?.bundleIdentifier })
        let runningUndocked = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap(\.bundleURL)
            .filter { url in
                guard let bundleID = Bundle(url: url)?.bundleIdentifier else { return false }
                return !dockBundleIDs.contains(bundleID)
            }

        var seenBundleIDs = dockBundleIDs
        for url in runningUndocked where apps.count < 10 {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier,
                  !seenBundleIDs.contains(bundleID) else { continue }
            seenBundleIDs.insert(bundleID)
            apps.append(url)
        }
        return apps
    }

    func saveOrder() {
        UserDefaults.standard.set(prefApps.map { $0.path }, forKey: "customOrder")
    }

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

    private func performWindowShortcut(_ action: WindowShortcutAction) {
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
        switch action {
        case .snapLeft, .snapRight, .snapUp:
            if restoreFrames[windowKey] == nil {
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
            default:
                target = visible
            }
            setWindowFrame(accessibilityFrame(fromAppKitFrame: target), for: window)
        case .snapDown:
            if let restoreFrame = restoreFrames.removeValue(forKey: windowKey) {
                setWindowFrame(restoreFrame, for: window)
            } else {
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
        case .moveLeft, .moveRight, .moveUp, .moveDown:
            moveWindow(currentFrame, action: action, window: window, windowKey: windowKey)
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

    private func setWindowFrame(_ frame: CGRect, for window: AXUIElement) {
        var size = frame.size
        var position = frame.origin
        guard let sizeValue = AXValueCreate(.cgSize, &size),
              let positionValue = AXValueCreate(.cgPoint, &position) else {
            NSLog("DockLauncher: could not create an Accessibility window frame")
            return
        }

        let sizeResult = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        guard sizeResult == .success else {
            NSLog("DockLauncher: could not resize the focused window (AX error %d)", sizeResult.rawValue)
            return
        }
        let positionResult = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue)
        if positionResult != .success {
            NSLog("DockLauncher: could not move the focused window (AX error %d)", positionResult.rawValue)
        }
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
        setWindowFrame(accessibilityFrame(fromAppKitFrame: target), for: window)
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
            badge.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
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
        if let screen = NSScreen.main {
            let origin = NSPoint(x: screen.visibleFrame.midX - size.width / 2,
                                 y: screen.visibleFrame.minY + 24)
            panel.setFrameOrigin(origin)
        }
        panel.orderFrontRegardless()
    }

    // MARK: - Raccourcis clavier globaux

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

                let index = Int(hotKeyID.id)
                let apps = mySelf.getActiveShortcutApps()
                if index > 0 && index <= apps.count {
                    mySelf.cancelPeek()
                    mySelf.activateApplication(apps[index - 1])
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
            let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID,
                                              GetApplicationEventTarget(), 0, &hotKeyRef)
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
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
