# DockLauncher

<div align="center">
  <img src="docs/assets/docklauncher-icon.png" alt="DockLauncher app icon" width="144">
  <p><strong>Your Dock, one shortcut away.</strong><br>Launch, switch, and arrange your Mac apps from anywhere.</p>
  <p><a href="https://whiptheer.github.io/DockLauncher/">Website</a> · <a href="https://github.com/Whiptheer/DockLauncher/releases/latest">Download</a> · <a href="#installation">Installation</a> · <a href="https://github.com/sponsors/Whiptheer">Sponsor</a></p>
  <a href="https://github.com/sponsors/Whiptheer"><img src="https://img.shields.io/badge/Sponsor-♥-ea4aaa?style=flat" alt="Sponsor on GitHub"></a>
</div>

DockLauncher brings your Dock apps to your keyboard. Press **⌘⌥1–9** or **⌘⌥0** to activate an app. Hold the modifiers to open a floating app HUD, or use the arrow keys to arrange windows. Requires macOS 11 or later.

## Features

### Shortcuts & Hold-to-Peek HUD

- Ten global app shortcuts follow Finder and your Dock order, with running apps filling available slots.
- Hold the configured modifiers to open a floating HUD with app status, optional shortcut hints, and Clear, Regular, or Opaque glass styles.
- Option-click a running app in the menu bar list to quit it.

### Window Snapping & Snap Divider

- Snap windows to halves or quarters, maximize or restore them, and move windows between displays.
- Drag a divider pill to resize adjacent snapped windows. Each junction is independent, including layouts with three or more windows.
- Center the active window with a shortcut, and preserve the gap between windows when starting a divider drag.

### Preferences & Localization

- Configure shortcuts, enable or disable features, reorder or pin apps, exclude apps, and import or export preferences.
- Choose from English, French, Spanish, German, Japanese, Simplified Chinese, Portuguese, and Russian.
- New users see a one-time Accessibility onboarding prompt; existing installations are not interrupted by updates.

## Usage

| Shortcut (default) | Action |
|---|---|
| **⌘⌥1–9**, **⌘⌥0** | Activate the app in that slot |
| **Hold ⌘⌥** | Open the floating app HUD |
| **⌘⌥← / →** | Snap the active window left or right |
| **⌘⌥↑ / ↓** | Maximize, restore, or move between half and quarter layouts |
| **⌘⌥C** | Center the active window |

- Drag a Snap Divider pill to resize the two adjacent windows; the divider stays scoped to that pair.
- Add **Shift** to move a window to an adjacent display. If Shift is already a configured modifier, use **Control** instead.
- While the HUD is open, select an app with its number shortcut or click an icon while holding **⌘ + Option**.
- Use **Option-click** on a running app in the menu bar list to quit it.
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

Download the latest `DockLauncher-v*.zip` from [Releases](https://github.com/Whiptheer/DockLauncher/releases), extract `DockLauncher.app` to `/Applications`, then launch that copy. The app is ad-hoc signed; if macOS blocks it, Control-click the app, choose **Open**, and confirm. Grant Accessibility access when prompted to use window controls.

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

DockLauncher uses Accessibility only for window management and does not collect data, capture keystrokes, or make automatic network requests. macOS may also request Automation consent to reopen a running app without windows.

## Repository contents

| File | Purpose |
|---|---|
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
| `.github/FUNDING.yml` | GitHub Sponsors profile |
| `Info.plist` | App metadata and version |
| `build.sh` | Universal build and ad-hoc signing |
| `PATCHNOTES.md` | Version history |

## Support

If DockLauncher is useful to you, consider supporting its development through [GitHub Sponsors](https://github.com/sponsors/Whiptheer). Thank you!
