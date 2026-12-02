import Cocoa
import Carbon
import UniformTypeIdentifiers

enum PreferencesSection: Int, CaseIterable {
        case keyboard
        case features
        case appOrder

        var titleKey: String {
            switch self {
            case .keyboard: return "Keyboard shortcut"
            case .features: return "Features"
            case .appOrder: return "App order"
            }
        }

        var symbolName: String {
            switch self {
            case .keyboard: return "keyboard"
            case .features: return "slider.horizontal.3"
            case .appOrder: return "arrow.up.arrow.down"
            }
        }
    }


final class PreferencesDocumentView: NSView {
    override var isFlipped: Bool { true }
}

final class PreferencesColorView: NSView {
    var layerBackgroundColor: NSColor = .clear {
        didSet {
            updateLayerBackgroundColor()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLayerBackgroundColor()
    }

    private func updateLayerBackgroundColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = layerBackgroundColor.cgColor
        }
    }
}


extension AppDelegate {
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
        let visibleFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 900)
        let windowSize = NSSize(width: min(860, visibleFrame.width - 60),
                                height: min(480, visibleFrame.height - 60))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: windowSize),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered,
                              defer: false)
        window.title = tr("DockLauncher – Preferences")
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 800, height: 420)
        window.center()

        let contentView = PreferencesColorView()
        contentView.wantsLayer = true
        contentView.layerBackgroundColor = .underPageBackgroundColor
        window.contentView = contentView

        let rootStack = NSStackView()
        rootStack.orientation = .horizontal
        rootStack.alignment = .top
        rootStack.distribution = .fill
        rootStack.spacing = 0
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            rootStack.topAnchor.constraint(equalTo: contentView.topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])

        let sidebarContainer = PreferencesColorView()
        sidebarContainer.wantsLayer = true
        sidebarContainer.layerBackgroundColor = .controlBackgroundColor
        rootStack.addArrangedSubview(sidebarContainer)
        sidebarContainer.widthAnchor.constraint(equalToConstant: 190).isActive = true
        sidebarContainer.heightAnchor.constraint(equalTo: rootStack.heightAnchor).isActive = true

        let sidebar = makePreferencesStack(spacing: 18)
        sidebar.alignment = .leading
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        sidebarContainer.addSubview(sidebar)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor, constant: 14),
            sidebar.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor, constant: -14),
            sidebar.topAnchor.constraint(equalTo: sidebarContainer.topAnchor, constant: 18),
            sidebar.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor, constant: -18)
        ])

        let identity = NSStackView()
        identity.orientation = .horizontal
        identity.alignment = .centerY
        identity.spacing = 9
        let appIcon = NSImageView()
        appIcon.image = NSApp.applicationIconImage
        appIcon.imageScaling = .scaleProportionallyUpOrDown
        appIcon.widthAnchor.constraint(equalToConstant: 32).isActive = true
        appIcon.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let appName = NSTextField(labelWithString: "DockLauncher")
        appName.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        identity.addArrangedSubview(appIcon)
        identity.addArrangedSubview(appName)
        sidebar.addArrangedSubview(identity)

        let navigation = makePreferencesStack(spacing: 4)
        navigation.alignment = .centerX
        navigation.translatesAutoresizingMaskIntoConstraints = false
        sidebarContainer.addSubview(navigation)
        NSLayoutConstraint.activate([
            navigation.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor, constant: 6),
            navigation.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor, constant: -6),
            navigation.topAnchor.constraint(equalTo: identity.bottomAnchor, constant: 18)
        ])
        for section in PreferencesSection.allCases {
            let button = makePreferencesNavigationButton(for: section)
            let row = NSView()
            navigation.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: navigation.widthAnchor).isActive = true
            row.heightAnchor.constraint(equalToConstant: 34).isActive = true

            let background = PreferencesColorView()
            background.wantsLayer = true
            background.layer?.cornerRadius = 7
            background.layer?.masksToBounds = true
            background.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(background)
            NSLayoutConstraint.activate([
                background.centerXAnchor.constraint(equalTo: row.centerXAnchor),
                background.widthAnchor.constraint(equalTo: row.widthAnchor),
                background.topAnchor.constraint(equalTo: row.topAnchor),
                background.bottomAnchor.constraint(equalTo: row.bottomAnchor)
            ])

            button.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(button)
            NSLayoutConstraint.activate([
                button.centerXAnchor.constraint(equalTo: row.centerXAnchor),
                button.widthAnchor.constraint(equalTo: sidebar.widthAnchor),
                button.centerYAnchor.constraint(equalTo: row.centerYAnchor)
            ])
            preferencesSidebarButtons[section] = button
            preferencesSidebarBackgrounds[section] = background
        }
        let sidebarSpacer = NSView()
        sidebarSpacer.setContentHuggingPriority(.defaultLow, for: .vertical)
        sidebar.addArrangedSubview(sidebarSpacer)

        let sidebarDivider = NSBox()
        sidebarDivider.boxType = .separator
        rootStack.addArrangedSubview(sidebarDivider)
        sidebarDivider.widthAnchor.constraint(equalToConstant: 1).isActive = true
        sidebarDivider.heightAnchor.constraint(equalTo: rootStack.heightAnchor).isActive = true

        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        rootStack.addArrangedSubview(scrollView)
        scrollView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scrollView.heightAnchor.constraint(equalTo: rootStack.heightAnchor).isActive = true

        let documentView = PreferencesDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView
        NSLayoutConstraint.activate([
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor)
        ])

        let pageStack = makePreferencesStack(spacing: 18)
        pageStack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(pageStack)
        NSLayoutConstraint.activate([
            pageStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 24),
            pageStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -24),
            pageStack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 24),
            pageStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -24)
        ])

        let settingsContent = makePreferencesStack(spacing: 11)

        let popup = NSPopUpButton()
        popup.addItems(withTitles: modifierOptions.map { $0.title })
        popup.target = self
        popup.action = #selector(selectModifierFromPreferences(_:))
        shortcutPopup = popup
        let shortcutRow = makePreferencesRow(label: tr("Modifier"), control: popup)
        settingsContent.addArrangedSubview(shortcutRow)
        shortcutRow.widthAnchor.constraint(equalTo: settingsContent.widthAnchor).isActive = true

        let langPopup = NSPopUpButton()
        langPopup.addItems(withTitles: languageOptions.map { $0.code == nil ? tr("System default") : $0.name })
        langPopup.target = self
        langPopup.action = #selector(selectLanguageFromPreferences(_:))
        languagePopup = langPopup
        let languageRow = makePreferencesRow(label: tr("Language"), control: langPopup)
        settingsContent.addArrangedSubview(languageRow)
        languageRow.widthAnchor.constraint(equalTo: settingsContent.widthAnchor).isActive = true

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let versionLabel = NSTextField(labelWithString: String(format: tr("Current version: %@"), version))
        versionLabel.textColor = .secondaryLabelColor
        let updateButton = NSButton(title: tr("Check for Updates…"),
                                    target: self,
                                    action: #selector(checkForUpdates))
        updateButton.bezelStyle = .rounded
        let versionControl = NSStackView(views: [versionLabel, NSView(), updateButton])
        versionControl.orientation = .horizontal
        versionControl.alignment = .centerY
        versionControl.spacing = 8
        versionControl.subviews[1].setContentHuggingPriority(.defaultLow, for: .horizontal)
        let versionRow = makePreferencesRow(label: tr("Updates"), control: versionControl)
        settingsContent.addArrangedSubview(versionRow)
        versionRow.widthAnchor.constraint(equalTo: settingsContent.widthAnchor).isActive = true
        let updateHint = NSTextField(labelWithString: tr("Homebrew update command: brew upgrade --cask docklauncher"))
        updateHint.font = .systemFont(ofSize: 10)
        updateHint.textColor = .secondaryLabelColor
        settingsContent.addArrangedSubview(updateHint)
        updateHint.widthAnchor.constraint(equalTo: settingsContent.widthAnchor).isActive = true

        let exportButton = NSButton(title: tr("Export…"),
                                    target: self,
                                    action: #selector(exportUserPreferences))
        exportButton.bezelStyle = .rounded
        let importButton = NSButton(title: tr("Import…"),
                                    target: self,
                                    action: #selector(importUserPreferences))
        importButton.bezelStyle = .rounded
        let configurationControl = NSStackView(views: [exportButton, importButton])
        configurationControl.orientation = .horizontal
        configurationControl.alignment = .centerY
        configurationControl.spacing = 8
        let configurationRow = makePreferencesRow(label: tr("Configuration"), control: configurationControl)
        settingsContent.addArrangedSubview(configurationRow)
        configurationRow.widthAnchor.constraint(equalTo: settingsContent.widthAnchor).isActive = true

        featureCheckboxes.removeAll()
        featureShortcutHintLabels.removeAll()
        let featuresContent = makePreferencesStack(spacing: 8)

        let peekDelaySlider = NSSlider(value: peekDelay,
                                       minValue: 0.1,
                                       maxValue: 1.5,
                                       target: self,
                                       action: #selector(selectPeekDelay(_:)))
        peekDelaySlider.isContinuous = false
        self.peekDelaySlider = peekDelaySlider

        let peekDelayValue = NSTextField(labelWithString: peekDelayText)
        peekDelayValue.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        peekDelayValue.alignment = .right
        peekDelayValue.widthAnchor.constraint(equalToConstant: 56).isActive = true
        peekDelayValueLabel = peekDelayValue

        let delayControl = NSStackView(views: [peekDelaySlider, peekDelayValue])
        delayControl.orientation = .horizontal
        delayControl.alignment = .centerY
        delayControl.spacing = 12
        peekDelaySlider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let delayRow = makePreferencesRow(label: tr("Peek menu delay"), control: delayControl)
        let hudStylePopup = NSPopUpButton()
        hudStylePopup.addItems(withTitles: HUDGlassStyle.allCases.map { tr($0.titleKey) })
        hudStylePopup.target = self
        hudStylePopup.action = #selector(selectHUDGlassStyle(_:))
        self.hudGlassStylePopup = hudStylePopup
        let hudStyleRow = makePreferencesRow(label: tr("Liquid Glass style"), control: hudStylePopup)

        for feature in FeaturePreference.allCases {
            let checkbox = NSButton(checkboxWithTitle: tr(feature.titleKey),
                                    target: self,
                                    action: #selector(toggleFeatureFromPreferences(_:)))
            checkbox.tag = feature.rawValue
            featureCheckboxes[feature] = checkbox

            let hint = NSTextField(labelWithString: "")
            hint.font = NSFont.systemFont(ofSize: 10)
            hint.textColor = .secondaryLabelColor
            hint.alignment = .right
            hint.lineBreakMode = .byTruncatingTail
            hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            checkbox.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let spacer = NSView()
            let row = NSStackView(views: [checkbox, spacer, hint])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

            if feature == .peekMenu {
                let peekMenuGroup = makePreferencesStack(spacing: 4)
                peekMenuGroup.addArrangedSubview(row)
                peekMenuGroup.addArrangedSubview(delayRow)
                peekMenuGroup.addArrangedSubview(hudStyleRow)
                featuresContent.addArrangedSubview(peekMenuGroup)
                peekMenuGroup.widthAnchor.constraint(equalTo: featuresContent.widthAnchor).isActive = true
                row.widthAnchor.constraint(equalTo: peekMenuGroup.widthAnchor).isActive = true
                delayRow.widthAnchor.constraint(equalTo: peekMenuGroup.widthAnchor).isActive = true
                hudStyleRow.widthAnchor.constraint(equalTo: peekMenuGroup.widthAnchor).isActive = true
            } else {
                featuresContent.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: featuresContent.widthAnchor).isActive = true
            }
            featureShortcutHintLabels[feature] = hint
        }

        let orderContent = makePreferencesStack(spacing: 10)

        let hintLabel = NSTextField(labelWithString: tr("Drag and drop rows to reorder. Your Dock is not modified."))
        hintLabel.font = NSFont.systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor

        let table = NSTableView()
        let excludedColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("excluded"))
        excludedColumn.title = tr("Use shortcut")
        excludedColumn.width = 144
        excludedColumn.minWidth = 128
        let shortcutColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("shortcut"))
        shortcutColumn.title = tr("Shortcut")
        shortcutColumn.width = 108
        shortcutColumn.minWidth = 80
        let pinSlotColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("pinSlot"))
        pinSlotColumn.title = tr("Pin slot")
        pinSlotColumn.width = 96
        pinSlotColumn.minWidth = 84
        let appColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("app"))
        appColumn.title = tr("Application")
        appColumn.width = 280
        table.addTableColumn(excludedColumn)
        table.addTableColumn(shortcutColumn)
        table.addTableColumn(pinSlotColumn)
        table.addTableColumn(appColumn)
        table.rowHeight = 32
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.registerForDraggedTypes([rowDragType])
        table.draggingDestinationFeedbackStyle = .gap

        let tableScrollView = NSScrollView()
        tableScrollView.drawsBackground = false
        tableScrollView.hasVerticalScroller = true
        tableScrollView.borderType = .noBorder
        tableScrollView.documentView = table
        tableScrollView.heightAnchor.constraint(equalToConstant: 190).isActive = true
        orderContent.addArrangedSubview(hintLabel)
        orderContent.addArrangedSubview(tableScrollView)
        hintLabel.widthAnchor.constraint(equalTo: orderContent.widthAnchor).isActive = true
        tableScrollView.widthAnchor.constraint(equalTo: orderContent.widthAnchor).isActive = true
        orderTable = table

        let resetButton = NSButton(title: tr("Reset to Dock order"), target: self, action: #selector(resetOrder))
        resetButton.bezelStyle = .rounded
        let upButton = NSButton(title: tr("↑ Move up"), target: self, action: #selector(moveSelectedUp))
        upButton.bezelStyle = .rounded
        let downButton = NSButton(title: tr("↓ Move down"), target: self, action: #selector(moveSelectedDown))
        downButton.bezelStyle = .rounded
        let orderActions = NSStackView(views: [resetButton, NSView(), upButton, downButton])
        orderActions.orientation = .horizontal
        orderActions.alignment = .centerY
        orderActions.spacing = 8
        orderActions.subviews[1].setContentHuggingPriority(.defaultLow, for: .horizontal)
        orderContent.addArrangedSubview(orderActions)
        orderActions.widthAnchor.constraint(equalTo: orderContent.widthAnchor).isActive = true

        let sections: [(PreferencesSection, NSView)] = [
            (.keyboard, settingsContent),
            (.features, featuresContent),
            (.appOrder, orderContent)
        ]
        preferencesSectionAnchors.removeAll()
        for (section, content) in sections {
            let page = makePreferencesPage(section: section, content: content)
            pageStack.addArrangedSubview(page)
            page.widthAnchor.constraint(equalTo: pageStack.widthAnchor).isActive = true
        }

        preferencesScrollView = scrollView
        scrollView.contentView.postsBoundsChangedNotifications = true
        preferencesScrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            self?.updatePreferencesSidebarForScroll()
        }
        settingsWindow = window
        selectedPreferencesSection = .keyboard
        updatePreferencesSidebarSelection()
    }

    private func makePreferencesStack(spacing: CGFloat) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = spacing
        return stack
    }

    private func makePreferencesPage(section: PreferencesSection, content: NSView) -> NSStackView {
        let page = makePreferencesStack(spacing: 18)
        let heading = NSTextField(labelWithString: tr(section.titleKey))
        heading.font = NSFont.systemFont(ofSize: 20, weight: .semibold)
        page.addArrangedSubview(heading)
        heading.widthAnchor.constraint(equalTo: page.widthAnchor).isActive = true
        preferencesSectionAnchors[section] = heading

        let card = makePreferencesCard(content: content)
        page.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: page.widthAnchor).isActive = true
        return page
    }

    private func makePreferencesNavigationButton(for section: PreferencesSection) -> NSButton {
        let button = NSButton(title: tr(section.titleKey),
                              target: self,
                              action: #selector(selectPreferencesSection(_:)))
        button.tag = section.rawValue
        button.setButtonType(.toggle)
        button.bezelStyle = .rounded
        button.isBordered = false
        button.alignment = .left
        button.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        button.image = NSImage(systemSymbolName: section.symbolName,
                               accessibilityDescription: tr(section.titleKey))
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.imageScaling = .scaleProportionallyDown
        button.contentTintColor = .secondaryLabelColor
        button.wantsLayer = true
        button.layer?.backgroundColor = NSColor.clear.cgColor
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        return button
    }

    @objc private func selectPreferencesSection(_ sender: NSButton) {
        guard let section = PreferencesSection(rawValue: sender.tag) else { return }
        guard let scrollView = preferencesScrollView,
              let documentView = scrollView.documentView,
              let anchor = preferencesSectionAnchors[section] else { return }

        selectedPreferencesSection = section
        updatePreferencesSidebarSelection()
        let targetY = anchor.convert(.zero, to: documentView).y
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: max(0, targetY - 18)))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        updatePreferencesSidebarForScroll()
    }

    private func updatePreferencesSidebarForScroll() {
        guard let documentView = preferencesScrollView?.documentView else { return }

        let visibleRect = documentView.visibleRect
        let sectionThreshold = visibleRect.minY + visibleRect.height * 0.35
        var visibleSection: PreferencesSection = .keyboard
        for section in PreferencesSection.allCases {
            guard let anchor = preferencesSectionAnchors[section] else { continue }
            let headingFrame = anchor.convert(anchor.bounds, to: documentView)
            if headingFrame.minY > sectionThreshold {
                break
            }
            visibleSection = section
        }

        guard selectedPreferencesSection != visibleSection else { return }
        selectedPreferencesSection = visibleSection
        updatePreferencesSidebarSelection()
    }

    private func updatePreferencesSidebarSelection() {
        for (section, button) in preferencesSidebarButtons {
            let isSelected = section == selectedPreferencesSection
            let color: NSColor = isSelected ? .controlAccentColor : .secondaryLabelColor
            button.state = isSelected ? .on : .off
            button.contentTintColor = isSelected ? .controlAccentColor : .secondaryLabelColor
            preferencesSidebarBackgrounds[section]?.layerBackgroundColor = isSelected
                ? NSColor.controlAccentColor.withAlphaComponent(0.14)
                : .clear
            button.attributedTitle = NSAttributedString(
                string: tr(section.titleKey),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                    .foregroundColor: color
                ]
            )
        }
    }

    private func makePreferencesCard(content: NSView) -> NSBox {
        let card = NSBox()
        card.boxType = .custom
        card.borderWidth = 1
        card.borderColor = .separatorColor
        card.fillColor = .controlBackgroundColor
        card.cornerRadius = 10
        card.contentViewMargins = NSSize(width: 16, height: 13)
        card.contentView = content
        return card
    }

    private func makePreferencesRow(label: String, control: NSView) -> NSStackView {
        let title = NSTextField(labelWithString: label)
        title.widthAnchor.constraint(equalToConstant: 156).isActive = true

        let row = NSStackView(views: [title, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 14
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return row
    }

    func refreshPreferences() {
        shortcutPopup?.selectItem(at: selectedModifierIndex)
        languagePopup?.selectItem(at: selectedLanguageIndex)
        hudGlassStylePopup?.selectItem(at: HUDGlassStyle.allCases.firstIndex(of: hudGlassStyle) ?? 0)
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
                   let finderSlot = getActiveShortcutApps().first(where: { isFinder($0.url) }) {
                    let number = finderSlot.number == 10 ? "0" : "\(finderSlot.number)"
                    hint = String(format: tr("Finder: %@ + %@"), modifier, number)
                } else {
                    hint = tr("Finder: no number shortcut")
                }
            case .windowCentering:
                hint = String(format: tr("Center: %@ + C"), modifier)
            case .hudShortcutHints:
                hint = tr("HUD hints: window controls")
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
        if feature == .windowSnapping {
            refreshSnapDividerState()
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

    @objc func selectHUDGlassStyle(_ sender: NSPopUpButton) {
        guard HUDGlassStyle.allCases.indices.contains(sender.indexOfSelectedItem) else { return }
        let style = HUDGlassStyle.allCases[sender.indexOfSelectedItem]
        guard style != hudGlassStyle else { return }
        hudGlassStyle = style
        if peekPanel?.isVisible == true {
            showPeekHUD()
        }
    }

    @objc func setPinnedSlotFromPreferences(_ sender: NSPopUpButton) {
        guard prefApps.indices.contains(sender.tag) else { return }
        let selectedIndex = sender.indexOfSelectedItem
        let slot: Int? = selectedIndex == 0 ? nil : (selectedIndex == 10 ? 10 : selectedIndex)
        setPinnedSlot(slot, for: prefApps[sender.tag])
        refreshPreferences()
    }

    @objc func checkForUpdates() {
        guard let url = URL(string: "https://github.com/Whiptheer/DockLauncher/releases") else {
            NSLog("DockLauncher: the release URL is invalid")
            return
        }
        NSWorkspace.shared.open(url)
    }

    @objc func exportUserPreferences() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.propertyList]
        panel.nameFieldStringValue = "UserPreferences.plist"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        do {
            let snapshot = Dictionary(uniqueKeysWithValues: persistedPreferenceKeys.compactMap { key in
                UserDefaults.standard.object(forKey: key).map { (key, $0) }
            })
            let data = try PropertyListSerialization.data(fromPropertyList: snapshot,
                                                          format: .xml,
                                                          options: 0)
            try data.write(to: destination, options: .atomic)
        } catch {
            showPreferencesError(error)
        }
    }

    @objc func importUserPreferences() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.propertyList]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let source = panel.url else { return }

        do {
            let data = try Data(contentsOf: source)
            let propertyList = try PropertyListSerialization.propertyList(from: data,
                                                                          options: [],
                                                                          format: nil)
            guard let imported = propertyList as? [String: Any] else {
                throw NSError(domain: "DockLauncher.Preferences",
                              code: 1,
                              userInfo: [NSLocalizedDescriptionKey: tr("The selected file is not a DockLauncher preferences file.")])
            }
            let recognizedValues = persistedPreferenceKeys.compactMap { key in
                imported[key].map { (key, $0) }
            }
            guard !recognizedValues.isEmpty else {
                throw NSError(domain: "DockLauncher.Preferences",
                              code: 2,
                              userInfo: [NSLocalizedDescriptionKey: tr("The selected file contains no DockLauncher preferences.")])
            }

            for key in persistedPreferenceKeys {
                UserDefaults.standard.removeObject(forKey: key)
            }
            for (key, value) in recognizedValues {
                UserDefaults.standard.set(value, forKey: key)
            }
            backupUserSettings()
            if !isFeatureEnabled(.peekMenu) { cancelPeek() }
            registerHotKeys()
            refreshPreferences()
            if isFeatureEnabled(.peekMenu), peekPanel?.isVisible == true {
                showPeekHUD()
            }
        } catch {
            showPreferencesError(error)
        }
    }

    private func showPreferencesError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = tr("Could not update preferences")
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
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
            let slot = getActiveShortcutApps().first(where: { $0.url == url })?.number
            let hasShortcut = !excluded && slot != nil
            let shortcutNumber = slot.map { $0 == 10 ? "0" : "\($0)" } ?? ""
            let text = hasShortcut
                ? "\(modifierOptions[selectedModifierIndex].symbols)\(shortcutNumber)"
                : "—"
            let label = NSTextField(labelWithString: text)
            label.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .medium)
            label.textColor = hasShortcut ? .labelColor : .tertiaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        } else if identifier == "pinSlot" {
            let popup = NSPopUpButton()
            popup.addItems(withTitles: [tr("Automatic"), "1", "2", "3", "4", "5", "6", "7", "8", "9", "0"])
            popup.tag = row
            popup.target = self
            popup.action = #selector(setPinnedSlotFromPreferences(_:))
            let pinnedSlot = pinnedAppSlots[url.path]
            let selectedIndex = pinnedSlot.map { $0 == 10 ? 10 : $0 } ?? 0
            popup.selectItem(at: selectedIndex)
            popup.toolTip = tr("Pin this app to a fixed number shortcut slot.")
            popup.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(popup)
            NSLayoutConstraint.activate([
                popup.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                popup.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                popup.widthAnchor.constraint(lessThanOrEqualTo: cell.widthAnchor, constant: -8)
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

}
