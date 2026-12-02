# DockLauncher

<div align="center">
  <img src="docs/assets/docklauncher-icon.png" alt="DockLauncher app icon" width="144">
  <p><strong>Your Dock, one shortcut away.</strong><br>Launch, switch, and arrange your Mac apps from anywhere.</p>
  <p><a href="https://whiptheer.github.io/DockLauncher/">Website</a> · <a href="https://github.com/Whiptheer/DockLauncher/releases/latest">Download</a> · <a href="#installation">Installation</a> · <a href="https://github.com/sponsors/Whiptheer">Sponsor</a></p>
  <a href="https://github.com/sponsors/Whiptheer"><img src="https://img.shields.io/badge/Sponsor-♥-ea4aaa?style=flat" alt="Sponsor on GitHub"></a>
</div>

DockLauncher brings your Dock apps to your keyboard. Press <kbd>⌘ Cmd</kbd> + <kbd>⌥ Option</kbd> + <kbd>1–9</kbd> or <kbd>⌘ Cmd</kbd> + <kbd>⌥ Option</kbd> + <kbd>0</kbd> to activate an app. Hold the modifiers to open a floating app HUD, or use the arrow keys to arrange windows. Requires macOS 11 or later.

## Features

### Shortcuts & Hold-to-Peek HUD

- Ten global app shortcuts follow Finder and your Dock order, with running apps filling available slots.
- Hold the configured modifiers to open a floating HUD with app status, optional shortcut hints, and Clear, Regular, or Opaque glass styles.
- Option-click a running app in the menu bar list to quit it.

### Window Snapping & Snap Divider

- Snap windows to halves or quarters, maximize or restore them, and move windows between displays.
- Drag a divider pill to resize adjacent snapped windows. Each junction is independent, including layouts with three or more windows.
- Center the active window with a shortcut; dragging a divider automatically snaps windows together when they are separated by a gap.

### Preferences & Localization

- Configure shortcuts, enable or disable features, reorder or pin apps, exclude apps, and import or export preferences.
- Choose from English, French, Spanish, German, Japanese, Simplified Chinese, Portuguese, and Russian.
- New users see a one-time Accessibility onboarding prompt; existing installations are not interrupted by updates.

## Usage

| Shortcut (default) | Action |
|---|---|
| <kbd>⌘ Cmd</kbd> + <kbd>⌥ Option</kbd> + <kbd>1–9</kbd>, <kbd>⌘ Cmd</kbd> + <kbd>⌥ Option</kbd> + <kbd>0</kbd> | Activate the app in that slot |
| Hold <kbd>⌘ Cmd</kbd> + <kbd>⌥ Option</kbd> | Open the floating app HUD |
| <kbd>⌘ Cmd</kbd> + <kbd>⌥ Option</kbd> + <kbd>←</kbd> / <kbd>→</kbd> | Snap the active window left or right |
| <kbd>⌘ Cmd</kbd> + <kbd>⌥ Option</kbd> + <kbd>↑</kbd> / <kbd>↓</kbd> | Maximize, restore, or move between half and quarter layouts |
| <kbd>⌘ Cmd</kbd> + <kbd>⌥ Option</kbd> + <kbd>C</kbd> | Center the active window |

> [!TIP]
> If you frequently snap windows or move them between displays—especially across multiple monitors—disable **Enable hold-to-peek app menu** in **Preferences > Features**. The HUD uses the same <kbd>⌘ Cmd</kbd> + <kbd>⌥ Option</kbd> modifiers, so holding them while chaining window actions can open the floating HUD unexpectedly.

- Drag a Snap Divider pill to resize the two adjacent windows; the divider stays scoped to that pair.
- Add <kbd>⇧ Shift</kbd> to the configured modifiers to move a window to an adjacent display. If Shift is already a configured modifier, use <kbd>⌃ Control</kbd> instead.
- While the HUD is open, select an app with its number shortcut or click an icon while holding <kbd>⌘ Cmd</kbd> + <kbd>⌥ Option</kbd>.
- Use <kbd>⌥ Option</kbd>-click on a running app in the menu bar list to quit it.
- Configure the modifier combination and feature switches in Preferences.

## Installation

### Homebrew

```bash
brew tap Whiptheer/tap
brew trust Whiptheer/tap
brew install --cask docklauncher
```

Update with `brew upgrade --cask docklauncher`.

### GitHub Releases

Download the latest `DockLauncher-v*.zip` from [Releases](https://github.com/Whiptheer/DockLauncher/releases), extract `DockLauncher.app` to `/Applications`, then launch that copy. The app is ad-hoc signed; if macOS blocks it, <kbd>⌃ Control</kbd>-click the app, choose **Open**, and confirm. Grant Accessibility access when prompted to use window controls.

### Build from source

Requires macOS 11 or later and Xcode Command Line Tools.

```bash
git clone https://github.com/Whiptheer/DockLauncher.git
cd DockLauncher
./build.sh
```

The script builds a universal `arm64`/`x86_64` app and signs it ad hoc.

## Uninstalling

With Homebrew, run `brew uninstall --cask --zap docklauncher`. Otherwise, quit DockLauncher and move `DockLauncher.app` to the Trash. To remove saved preferences and their backup:

```bash
defaults delete com.noam.docklauncher
rm -rf "$HOME/Library/Application Support/DockLauncher"
```

## Privacy

DockLauncher uses Accessibility only for window management and does not collect data, capture keystrokes, or make automatic network requests. Depending on the actions you use, macOS may also request **App Management** or **Device Control & Data Access** when inspecting or reopening apps.

## Repository contents

| File | Purpose |
|---|---|
| `.github/FUNDING.yml` | GitHub Sponsors profile |
| `.github/workflows/pages.yml`, `.github/workflows/release.yml` | Website and release workflows |
| `Sources/main.swift` | Application entry point |
| `Sources/AppDelegate.swift` | App lifecycle, menu bar, and Accessibility onboarding |
| `Sources/DockMonitor.swift` | Dock monitoring and app ordering |
| `Sources/ShortcutManager.swift` | Global shortcuts and HUD navigation |
| `Sources/WindowManager.swift` | Window snapping, display movement, and centering |
| `Sources/SnapDividerController.swift` | Divider overlays and multi-window resizing |
| `Sources/HUDWindow.swift` | Hold-to-peek HUD and glass styles |
| `Sources/PreferencesWindow.swift` | Preferences and app ordering |
| `Sources/PreferencesStore.swift` | Settings persistence and backup |
| `Sources/Localization.swift` | Localization and feature types |
| `Localizations/Localizable_*.strings` | Eight supported languages |
| `AppIcon.icns`, `AppIcon.iconset/*` | Application icon assets |
| `MenuBarIcon.png`, `MenuBarIcon@2x.png` | Menu bar icon assets |
| `docs/index.html`, `docs/styles.css`, `docs/{language,motion,theme}.js` | Project website |
| `docs/assets/*` | Website icons and social preview images |
| `DockLauncher.app.zip` | Packaged application archive |
| `Info.plist` | App metadata and version |
| `build.sh` | Universal build and ad-hoc signing |
| `README.md`, `PATCHNOTES.md` | Project guide and version history |

## Support

If DockLauncher is useful to you, consider supporting its development through [GitHub Sponsors](https://github.com/sponsors/Whiptheer). Thank you!
