# Patch notes

## v3.6.1 — December 2, 2026

### Improved
- Accessibility onboarding now uses the exact localized App Management and Device Control & Data Access labels shown in macOS. The manual Accessibility authorization option also disappears from the menu bar menu once access is granted.

## v3.6.0 — December 2, 2026

### New
- **One-time Accessibility onboarding**: new users see a compact Liquid Glass prompt on first launch explaining why Accessibility access is required for window snapping and resizing, and that macOS may also request App Management or Device Control & Data Access depending on the actions used. The prompt links directly to System Settings; existing users updating from an earlier version are not interrupted.
- **Multi-column Snap Divider**: support 3 or more windows side by side with independent divider pills per junction, scoped strictly to each adjacent pair so neighboring columns stay untouched.

### Improved
- **Liquid Glass Snap Divider**: redesigned the divider pill with higher contrast in dark and light appearances, a wider click target to prevent pass-through clicks, reliable focus persistence across left and right windows, and automatic snap-to-join when dragging windows separated by a gap.
- The manual Accessibility authorization option is automatically hidden from the menu bar menu once access is granted.

## v3.5.0 — November 29, 2026

### New
- Snap windows into upper and lower quarters, move them between sides, and cycle between quarter and half-screen layouts with the existing arrow shortcuts.
- Drag the divider between adjacent snapped windows to resize them together.

## v3.1.0 — November 29, 2026

### New
- Choose Clear (transparent), Regular (standard), or Opaque (neutral high-contrast) for the hold-to-peek HUD, with an optional shortcut-hints footer and per-app open-window indicators.
- Choose HUD apps with the number shortcuts or modifier-click an icon; arrow keys remain dedicated to window controls.
- Optionally center the active window with the configured modifiers plus C.
- Pin Dock apps to fixed number shortcuts; other eligible apps fill unpinned slots.
- Import and export preferences, and open the release page from Preferences without automatic network requests.

### Improved
- Dock state is monitored through workspace notifications and a file-system watcher rather than polling.
- HUD placement and adaptive appearance support multi-display setups.
- Changing the HUD glass style updates an already-visible HUD; Clear is more transparent than Regular, while Opaque uses an adaptive neutral frosted overlay. Existing Tinted settings are migrated to Opaque.

## v3.0.3 — November 28, 2026

### Improved
- The hold-to-peek HUD is centered on the display where the pointer is located, making it easier to find on multi-monitor setups.

## v3.0.2 — November 28, 2026

### Fixed
- The Peek menu delay control now appears directly beneath its toggle in Preferences.
- The Preferences sidebar now tracks the section visible while scrolling, including App order.

## v3.0.1 — November 28, 2026

### Fixed
- Preferences now updates its background colors when macOS switches between light and dark appearance, keeping text and controls readable.

## v3.0.0 — November 28, 2026

### Improved
- **A cleaner Preferences window**: Keyboard, Features, and App order now share one compact page, with a sidebar for quick navigation.
- **Section-aware navigation**: the sidebar highlights the section currently in view.
- **Eight supported languages**: the redesigned settings and shortcut hints are localized throughout.

### Removed
- The separate **Ignore Finder** option. Exclude Finder from App order, just like any other app.

## v2.1.0 — November 28, 2026

### Fixed
- Activating a running app with no windows sends the standard reopen event, then uses a targeted Command+N fallback if the app still has no window.

### Changed
- Depending on the actions used, macOS may request App Management or Device Control & Data Access; Accessibility access is required for window snapping and display movement.
- User preferences are backed up in `~/Library/Application Support/DockLauncher/UserPreferences.plist` and restored only when their UserDefaults values are missing.
- Window snapping and display movement use the selected DockLauncher modifier plus arrow keys. Add Shift to move displays, or Control when the selected modifiers already include Shift.
- Preferences now has independent switches for app shortcuts, windowless-app reopening, window snapping, display movement, the hold-to-peek menu, Option-click to quit, and Finder-specific behavior.
- Preferences shows each setting's shortcut beside it and updates the hint when the configured modifier changes.
- A windowless running app is reopened before the active-app toggle behavior is considered.
- The hold-to-peek delay is adjustable from 0.1 to 1.5 seconds in Preferences.
- Activating an app restores minimized windows through Accessibility when permitted, with an activate-all-windows fallback.
- The window-snap Up shortcut now restores minimized windows before attempting to maximize a focused window.
- For updates, replace the existing `/Applications/DockLauncher.app` and launch that copy; launching from a temporary folder can change which app instance macOS associates with its permissions.

## v2.0.1 — November 18, 2026

### New
- **Clickable HUD app icons**: hold **⌘ + Option** and click an app icon in the floating shortcut menu to run the same action as its number shortcut.
- **Four-state Finder shortcut handling**: distinguishes a visible Finder window, a background or hidden visible window, an off-screen/minimized window and no Finder window.

### Improved
- Global shortcut handling now dispatches actions on the main thread and re-registers the hotkeys after the Mac wakes from sleep.
- Holding **⌘ + Option** for about half a second opens the floating shortcut menu; release the modifiers to close it.
- Finder window detection uses `CGWindowListCopyWindowInfo` and filters by PID, window layer and dimensions above `100 × 100`.

### Fixed
- A frontmost Finder window is hidden by the first shortcut press.
- A visible Finder window in the background or hidden state is restored with `activateIgnoringOtherApps`.
- An off-screen or minimized window is reopened through `NSWorkspace.openApplication`.
- When no Finder window exists, LaunchServices opens `FileManager.default.homeDirectoryForCurrentUser` through the Finder.

### Removed
- In v2.0, no Accessibility, Screen Recording, Input Monitoring, AppleScript or Automation permission was requested.
- No `kCGWindowName`, Accessibility API, event-tap, AppleScript or ScriptingBridge code is used.

### Requirements
- macOS 11 or later.
- No Accessibility permission.
- No Accessibility event tap.
- Existing UserDefaults settings are preserved.

## v2.0.0 — November 18, 2026

### New
- **10 shortcut slots** with support for keys 1 through 0.
- **Universal arm64/x86_64 build**.
- **Liquid Glass-style menu bar panel** with an AppKit fallback.
- **Floating shortcut menu / hold-to-peek HUD** showing Dock apps followed by active undocked apps. Hold the configured modifier combination for about half a second to open it; by default, hold **⌘⌥**. Release the modifiers to close it.
- **Option + click to quit** in the menu bar interface.
- **Active app indicators** for running applications.

### Improved
- The menu is shorter and fully localized in eight languages.
- The "Ignore Finder" setting remains available in Preferences.
- French menu wording is shorter: **Option + clic pour quitter**.

### Fixed
- **Finder shortcut behavior** now hides an active Finder instance on the first press.
- The second press restores the already-open Finder instance without opening a duplicate.
- Finder creates a new window only when no Finder window exists.
- Persisted shortcut modifier values outside the supported range are safely reset to the default.

### Removed
- Removed all Automation and AppleScript dependencies.
- Removed all Apps Management prompts and workflow.
- Finder and app behavior now use `NSRunningApplication`, `NSWorkspace` and `CGWindowListCopyWindowInfo` only.

### Requirements
- macOS 11 or later.
- No Accessibility permission.
- No Accessibility event tap.
- Existing UserDefaults settings are preserved.

## v1.1.0 — November 18, 2026

### New
- **App reordering**: a new list in Preferences, with drag and drop, Move up / Move down buttons and "Reset to Dock order". The order is stored by the app and **does not change your Dock**.
- **Preferences window**: graphical settings for the shortcut and the "Ignore Finder" option.
- **8 languages**: English, French, Spanish, German, Japanese, Simplified Chinese, Portuguese and Russian, following the Mac's language.
- **Manual language choice**: a "Language" submenu and a list in Preferences, with "System default" selected by default. Changes apply instantly and are remembered.

### Improved
- **A single menu** for every kind of click on the menu bar icon (left click now opens the same menu as right click). The app list now lives in Preferences.
- **New, more subdued app icon**: a stylized Dock on a graphite background, with the first tile in blue.
- **New menu bar icon**: same motif, monochrome, adapting to light and dark mode.
- **More robust `build.sh`**: installs the icons and translations (even when kept in a subfolder), reports how many languages were found, refreshes the Finder's icon cache and works from any folder.
- `Info.plist`: languages declared, version bumped to 1.1.0.

### Fixed
- The compiled app had **no icon**: the `CFBundleIconFile` key and the icon copy step in `build.sh` were missing.
- In Preferences, the "Ignore Finder" checkbox and the shortcut dropdown could be mixed up when the window refreshed.

### Upgrading from v1.0.0
- Your settings (key combination, "Ignore Finder") are kept.
- To build, you now also need `AppIcon.icns`, the two `MenuBarIcon*.png` files and the `Localizable_*.strings` files next to `build.sh`.

---

## v1.0.0 — August 25, 2026

- Global shortcuts **⌘⌥1 to ⌘⌥9** to launch the apps in the Dock (Finder in position 1).
- Menu bar icon: left click for the app list, right click for settings.
- Choice of key combination among 4 (⌘⌥, ⌘⌃, ⌘⇧, ⌘⇧⌥).
- "Ignore Finder" option.
- Settings saved between launches.
- App packaged as a real `.app` (`build.sh` + `Info.plist`), with no Dock icon.
