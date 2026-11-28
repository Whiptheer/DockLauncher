import Cocoa
import Darwin

struct AppShortcutSlot {
    let number: Int
    let url: URL
}

final class DockMonitor {
    private let onChange: () -> Void
    private var workspaceObservers: [NSObjectProtocol] = []
    private var dockPreferencesWatcher: DispatchSourceFileSystemObject?
    private var isStarted = false

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        let notificationCenter = NSWorkspace.shared.notificationCenter
        let applicationEvents: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didDeactivateApplicationNotification
        ]
        workspaceObservers = applicationEvents.map { name in
            notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.onChange()
            }
        }
        startWatchingDockPreferences()
    }

    func stop() {
        isStarted = false
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()
        stopWatchingDockPreferences()
    }

    private func startWatchingDockPreferences() {
        guard isStarted, dockPreferencesWatcher == nil else { return }
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/com.apple.dock.plist")
            .path
        let descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else {
            NSLog("DockLauncher: could not watch the Dock preferences file at %@",
                  path)
            return
        }

        let watcher = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .delete, .rename],
            queue: .main
        )
        watcher.setEventHandler { [weak self, weak watcher] in
            guard let self, let watcher else { return }
            let events = watcher.data
            self.onChange()
            if events.contains(.delete) || events.contains(.rename) {
                self.dockPreferencesWatcher = nil
                watcher.cancel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.startWatchingDockPreferences()
                }
            }
        }
        watcher.setCancelHandler {
            close(descriptor)
        }
        dockPreferencesWatcher = watcher
        watcher.resume()
    }

    private func stopWatchingDockPreferences() {
        dockPreferencesWatcher?.cancel()
        dockPreferencesWatcher = nil
    }

    deinit {
        stop()
    }
}

extension AppDelegate {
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

    func getActiveShortcutApps() -> [AppShortcutSlot] {
        var slots = Array<URL?>(repeating: nil, count: 10)
        let dockApps = getDockApps()
        let pinned = pinnedAppSlots
        var pinnedPaths = Set<String>()
        for app in dockApps {
            guard let slot = pinned[app.path],
                  slots[slot - 1] == nil else {
                continue
            }
            slots[slot - 1] = app
            pinnedPaths.insert(app.path)
        }

        for app in dockApps where !pinnedPaths.contains(app.path) && pinned[app.path] == nil {
            guard let slot = slots.firstIndex(where: { $0 == nil }) else { break }
            slots[slot] = app
        }

        let dockBundleIDs = Set(dockAppsAll().compactMap { Bundle(url: $0)?.bundleIdentifier })
        let runningUndocked = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap(\.bundleURL)
            .filter { url in
                guard let bundleID = Bundle(url: url)?.bundleIdentifier else { return false }
                return !dockBundleIDs.contains(bundleID)
            }

        var seenBundleIDs = dockBundleIDs
        for url in runningUndocked {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier,
                  !seenBundleIDs.contains(bundleID) else { continue }
            guard let slot = slots.firstIndex(where: { $0 == nil }) else { break }
            seenBundleIDs.insert(bundleID)
            slots[slot] = url
        }

        return slots.enumerated().compactMap { index, url in
            url.map { AppShortcutSlot(number: index + 1, url: $0) }
        }
    }

    func setPinnedSlot(_ slot: Int?, for app: URL) {
        var pins = pinnedAppSlots
        let currentSlot = pins[app.path]
            ?? getActiveShortcutApps().first(where: { $0.url == app })?.number
        if let slot {
            if let otherPath = pins.first(where: { $0.value == slot && $0.key != app.path })?.key {
                if let currentSlot, currentSlot != slot {
                    pins[otherPath] = currentSlot
                } else {
                    pins.removeValue(forKey: otherPath)
                }
            }
            pins[app.path] = slot
        } else {
            pins.removeValue(forKey: app.path)
        }
        pinnedAppSlots = pins
    }

    func saveOrder() {
        UserDefaults.standard.set(prefApps.map { $0.path }, forKey: "customOrder")
    }

}
