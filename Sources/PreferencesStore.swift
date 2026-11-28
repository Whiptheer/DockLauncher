import Cocoa

enum HUDGlassStyle: String, CaseIterable {
    case regular
    case clear
    case opaque

    var titleKey: String {
        switch self {
        case .regular: return "Regular"
        case .clear: return "Clear"
        case .opaque: return "Opaque"
        }
    }
}

extension AppDelegate {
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

    var peekDelay: TimeInterval {
        get {
            guard UserDefaults.standard.object(forKey: "peekDelay") != nil else { return 0.45 }
            return min(max(UserDefaults.standard.double(forKey: "peekDelay"), 0.1), 1.5)
        }
        set {
            let steppedValue = (newValue / 0.05).rounded() * 0.05
            UserDefaults.standard.set(min(max(steppedValue, 0.1), 1.5), forKey: "peekDelay")
        }
    }

    var peekDelayText: String {
        String(format: "%.2f s", peekDelay)
    }

    func isFeatureEnabled(_ feature: FeaturePreference) -> Bool {
        UserDefaults.standard.object(forKey: feature.defaultsKey) as? Bool ?? feature.defaultEnabled
    }

    func setFeature(_ feature: FeaturePreference, enabled: Bool) {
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

    var hudGlassStyle: HUDGlassStyle {
        get {
            guard let rawValue = UserDefaults.standard.string(forKey: "hudGlassStyle") else {
                UserDefaults.standard.set(HUDGlassStyle.regular.rawValue, forKey: "hudGlassStyle")
                return .regular
            }

            let style: HUDGlassStyle
            if rawValue == "tinted" {
                style = .opaque
            } else if let storedStyle = HUDGlassStyle(rawValue: rawValue) {
                style = storedStyle
            } else {
                UserDefaults.standard.set(HUDGlassStyle.regular.rawValue, forKey: "hudGlassStyle")
                return .regular
            }
            if rawValue != style.rawValue {
                UserDefaults.standard.set(style.rawValue, forKey: "hudGlassStyle")
            }
            return style
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "hudGlassStyle")
        }
    }

    var pinnedAppSlots: [String: Int] {
        get {
            guard let stored = UserDefaults.standard.dictionary(forKey: "pinnedAppSlots") else {
                return [:]
            }
            var result: [String: Int] = [:]
            for path in stored.keys.sorted() {
                guard let slot = stored[path] as? Int,
                      (1...10).contains(slot),
                      !result.values.contains(slot) else {
                    continue
                }
                result[path] = slot
            }
            return result
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "pinnedAppSlots")
        }
    }

    var selectedLanguageIndex: Int {
        let current = UserDefaults.standard.string(forKey: "language")
        return languageOptions.firstIndex(where: { $0.code == current }) ?? 0
    }

    private var userSettingsBackupURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("DockLauncher", isDirectory: true)
            .appendingPathComponent("UserPreferences.plist")
    }

    func restoreUserSettingsBackup() {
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

    func backupUserSettings() {
        guard let backupURL = userSettingsBackupURL else {
            NSLog("DockLauncher: could not locate Application Support for preference backup")
            return
        }

        _ = hudGlassStyle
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

}
