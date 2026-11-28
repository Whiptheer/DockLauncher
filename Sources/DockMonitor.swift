import Cocoa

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

}
