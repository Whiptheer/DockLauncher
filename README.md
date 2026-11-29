# DockLauncher

<div align="center">
  <img src="docs/assets/docklauncher-icon.png" alt="DockLauncher app icon" width="144">
  <p><strong>Your Dock, one shortcut away.</strong><br>Launch, switch, and arrange your Mac apps from anywhere.</p>
  <p><a href="https://whiptheer.github.io/DockLauncher/">Website</a> · <a href="https://github.com/Whiptheer/DockLauncher/releases/latest">Download</a> · <a href="#installation">Installation</a></p>
</div>

DockLauncher brings your Dock apps to your keyboard. Press `⌘⌥1` for the first app, `⌘⌥2` for the second, and so on through `0`—10 shortcuts in total. Hold the modifiers to preview your apps in a floating HUD, or use the arrow keys to arrange windows. Requires macOS 11 or later.

## Features

- **10 global shortcuts**: the default combination is **⌘⌥1** through **⌘⌥9**, plus **⌘⌥0**.
- **Dock-aware app order**: Finder is first, followed by pinned Dock apps in Dock order.
- **Active app indicators**: running apps outside the Dock fill the remaining shortcut slots.
- **Option + click to quit**: hold Option and click a running app in the menu bar app list.
- **Floating shortcut menu / hold-to-peek HUD**: hold the configured modifier combination for 0.45 seconds by default to open the floating app menu; adjust the delay from 0.1 to 1.5 seconds in Preferences. By default, hold **⌘⌥**. Release the modifiers to close it.
- **HUD app indicators**: a status dot distinguishes apps with open windows, running apps without windows, and apps that are not running. Select apps only with their number shortcuts or by clicking an icon while holding **⌘ + Option**; arrow keys remain dedicated to window controls.
- **Liquid Glass styles**: choose Clear (transparent), Regular (standard), or Opaque (neutral high-contrast) for the HUD. The style is saved with your preferences and changing it updates a visible HUD without opening a preview.
- **Optional HUD shortcut hints**: show a localized reminder of the available window controls in the HUD footer.
- **Clickable floating app icons**: click an icon while holding **⌘ + Option** to activate the app exactly as if you had typed its number shortcut.
- **Finder-aware behavior**: pressing the Finder shortcut hides an active Finder window, and pressing it again restores that window without opening an unnecessary duplicate.
- **Window snapping**: use the configured modifier combination plus an arrow to snap left/right, maximize up, or restore/minimize down. From a snapped half, **Up/Down** moves to an upper/lower quarter; the arrows can cycle between halves and quarters or move a quarter to the opposite side.
- **Snap Divider**: drag the shared edge between adjacent snapped windows to resize them together.
- Add **Shift** to move the active window to an adjacent display; if the configured modifiers already include Shift, add **Control** instead (note: **Control + Left/Right Arrow** may conflict with default macOS Mission Control shortcuts for switching Spaces).
- **Window centering**: optionally press the configured modifiers plus **C** to center the active window on its display without maximizing it.
- **Window control**: macOS requests Accessibility access before DockLauncher resizes, minimizes or moves windows in other apps.
- **Feature switches**: independently enable or disable app shortcuts, windowless-app reopening, window snapping, display movement, window centering, the hold-to-peek menu, HUD shortcut hints, Option-click to quit, and Finder-specific behavior in Preferences.
- **Pinned shortcut slots**: assign Dock apps to fixed numbers in **Preferences > App order**. Unpinned Dock and running apps fill the remaining slots; changing a pin swaps the existing assignment when possible.
- **Preferences**: use the compact, single-page settings window to configure shortcuts and features, choose a language and HUD style, reorder apps, exclude apps, or reset to Dock order. Import or export the settings plist to transfer configuration between Macs.
- **Offline update link**: **Check for Updates…** opens the GitHub Releases page in your browser. Homebrew users can update with `brew upgrade --cask docklauncher`; DockLauncher does not check for updates over the network itself.
- **Settings backup**: preferences are backed up in your user Library's Application Support folder and restored when the app's normal preferences are missing.
- **8 languages**: English, French, Spanish, German, Japanese, Simplified Chinese, Portuguese and Russian.
- **Universal build**: arm64 and x86_64 in one app bundle.
- **Liquid Glass interface** with an AppKit fallback.
- macOS may request Accessibility and Automation consent for window control and app reopening.

## Installation

### With Homebrew

```bash
brew tap Whiptheer/tap
brew trust Whiptheer/tap
brew install --cask docklauncher
```

To update to a newer version:

```bash
brew upgrade --cask docklauncher
```

Because DockLauncher is ad-hoc signed, macOS may block it the first time you open it. In Finder, Control-click `DockLauncher.app` in `/Applications`, choose **Open**, then confirm (or run `xattr -dr com.apple.quarantine /Applications/DockLauncher.app` in Terminal). macOS may also ask for Accessibility access for window control or Automation consent to reopen apps.

### From a release

1. Download the latest `DockLauncher-v*.zip` from the [Releases](https://github.com/Whiptheer/DockLauncher/releases) page.
2. Unzip it and move `DockLauncher.app` to `/Applications`, replacing the previous copy when updating.
3. Launch DockLauncher from `/Applications` rather than from the ZIP, Downloads folder or a temporary extracted folder. macOS permissions are associated with the app's location and signature, so launching a different copy may require granting permissions again.
4. On the first launch, macOS may open Privacy & Security instead of launching the app because the release uses an ad-hoc signature.
5. Open **System Settings > Privacy & Security**, then click **Open Anyway** for DockLauncher.
6. Optionally add it to **System Settings > General > Login Items**.

### From source

Requirements: macOS 11 or later and Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/Whiptheer/DockLauncher.git
cd DockLauncher
chmod +x build.sh
./build.sh
```

The script creates a universal `DockLauncher.app`, signs it ad-hoc and installs all icons and available translations.

## Usage

- Press the configured modifier combination plus a number to activate the app in that slot.
- Press the configured modifier combination plus **Left/Right Arrow** to snap the active window to that half of the screen; from a half, **Up/Down** snaps it to a quarter, and the arrows can move between quarter positions or back to a half. **Up** on an unsnapped window maximizes it; **Down** restores a snapped window or minimizes an unsnapped one. Drag a shared edge between adjacent snapped windows to resize both sides together. Add **Shift** (or **Control** when your configured modifiers already include Shift) to move it to an adjacent display—note that **Control + Left/Right Arrow** can conflict with macOS's default Mission Control shortcuts for switching Spaces unless disabled in **System Settings > Keyboard > Keyboard Shortcuts > Mission Control**.
- If enabled, press the configured modifiers plus **C** to center the active window on its current display.
- Hold the configured modifier combination to open the floating app menu. The default delay is 0.45 seconds and can be adjusted from 0.1 to 1.5 seconds in Preferences. By default, hold **⌘⌥**; the menu closes when the modifiers are released.
- While the HUD is open, use its **1–0** number shortcuts or click an app icon while holding **⌘ + Option**. Arrow keys remain dedicated to window controls. Choose the Liquid Glass style and optional shortcut-hint footer in Preferences.
- With **⌘ + Option** held, click an app icon in the floating menu to perform the same action as typing that app's number shortcut.
- Use the menu bar icon to open Preferences, change the language or quit.
- In **Preferences > App order**, drag rows to reorder apps, use **Pin slot** to keep an app on a fixed number, uncheck **Use shortcut** to exclude an app (including Finder), or reset the order to match the Dock. Pinned apps reserve their numbers; other eligible apps fill available slots.
- Use **Export…** and **Import…** in Preferences to transfer settings. **Check for Updates…** opens Releases in your browser; the app makes no automatic network requests.

DockLauncher does not request Apps Management permission. macOS may request Accessibility permission for window control, restoring minimized windows and reopening windowless apps, and Automation consent for the standard app-reopen event.

Preferences are stored by macOS and backed up to `~/Library/Application Support/DockLauncher/UserPreferences.plist`. The backup is used only to restore preference values missing from UserDefaults; it does not overwrite existing settings.

## Privacy and security

DockLauncher uses `NSRunningApplication`, `NSWorkspace`, window information from `CGWindowListCopyWindowInfo`, the standard macOS app-reopen event, Accessibility APIs and targeted Command+N keystrokes as a fallback for apps that do not reopen a window themselves. It does not install an event tap, collect keystrokes or make automatic network requests. The optional update action opens the Releases page in the user's default browser.

## Repository contents

| File | Purpose |
|---|---|
| `Sources/main.swift` | Application entry point |
| `Sources/AppDelegate.swift` | Application lifecycle and menu bar interface |
| `Sources/DockMonitor.swift` | Event-driven Dock monitoring, shortcut slots and app ordering |
| `Sources/ShortcutManager.swift` | Global shortcuts and HUD keyboard navigation |
| `Sources/WindowManager.swift` | App activation, reopening, snapping, display movement and centering |
| `Sources/HUDWindow.swift` | Styled hold-to-peek HUD, app indicators and shortcut hints |
| `Sources/PreferencesWindow.swift` | Preferences, pinned app slots and configuration import/export |
| `Sources/PreferencesStore.swift` | Persisted settings and settings backup |
| `Sources/Localization.swift` | Shared feature, shortcut and localization types |
| `Info.plist` | App metadata, version and declared languages |
| `build.sh` | Universal build and ad-hoc signing script |
| `AppIcon.icns` | App icon |
| `MenuBarIcon.png`, `MenuBarIcon@2x.png` | Menu bar icons |
| `Localizations/Localizable_*.strings` | Translations |
| `PATCHNOTES.md` | English version history |

## Uninstalling

If installed with Homebrew:

```bash
brew uninstall --cask --zap docklauncher
```

Otherwise, quit DockLauncher from its menu and move `DockLauncher.app` to the Trash. To remove saved settings and their backup:

```bash
defaults delete com.noam.docklauncher
rm -rf "$HOME/Library/Application Support/DockLauncher"
```
