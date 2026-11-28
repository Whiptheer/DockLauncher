import Cocoa
import Carbon
import ApplicationServices

struct ModifierOption {
    let title: String
    let symbols: String
    let flags: UInt32
}

enum WindowShortcutAction: UInt32 {
    case snapLeft = 100
    case snapRight
    case snapUp
    case snapDown
    case moveLeft = 110
    case moveRight
    case moveUp
    case moveDown
    case center = 120
}

enum FeaturePreference: Int, CaseIterable {
    case appShortcuts
    case windowlessReopening
    case windowSnapping
    case displayMovement
    case peekMenu
    case optionClickQuit
    case finderHandling
    case windowCentering
    case hudShortcutHints

    var defaultsKey: String {
        switch self {
        case .appShortcuts: return "enableAppShortcuts"
        case .windowlessReopening: return "enableWindowlessReopening"
        case .windowSnapping: return "enableWindowSnapping"
        case .displayMovement: return "enableDisplayMovement"
        case .peekMenu: return "enablePeekMenu"
        case .optionClickQuit: return "enableOptionClickQuit"
        case .finderHandling: return "enableFinderHandling"
        case .windowCentering: return "enableWindowCentering"
        case .hudShortcutHints: return "showHUDShortcutHints"
        }
    }

    var defaultEnabled: Bool {
        switch self {
        case .windowCentering, .hudShortcutHints: return false
        default: return true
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
        case .windowCentering: return "Enable window centering"
        case .hudShortcutHints: return "Show HUD shortcut hints"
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

