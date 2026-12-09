import Foundation

/// Targets found by comparing MoltDisk with Mole's cleanup: app caches outside the Chromium layout,
/// logs inside Application Support, old browser versions inside app bundles, the Clang module cache
/// and `brew cleanup`.
extension Scanner {
    /// Cache folders in Application Support that don't follow the Chromium layout (relative to Application Support).
    static let knownAppSupportCaches: [(path: String, title: String, note: String, owner: String?, process: String?)] = [
        ("Spotify/PersistentCache", "Spotify — streaming cache", "Songs and artwork Spotify cached while streaming. Downloaded playlists are kept elsewhere.",
         "com.spotify.client", nil),
        ("Google/GoogleUpdater/crx_cache", "Google Updater — download cache", "Update packages Google Updater already installed",
         nil, "GoogleUpdater"),
    ]

    /// Top-level Chromium cache folders of the Claude desktop app. The rest of its folder (settings,
    /// sessions, Claude Code) is never touched.
    static let claudeSupportDir = "Claude"
    static let claudeBundleID = "com.anthropic.claudefordesktop"

    func scanKnownAppSupportCaches() -> [CleanItem] {
        let support = url("Library/Application Support")
        var items: [CleanItem] = []
        for cache in Self.knownAppSupportCaches {
            let u = support.appendingPathComponent(cache.path)
            guard isDirectory(u) else { continue }
            items.append(item(u, .appCaches, title: cache.title, safety: .safe, note: cache.note,
                              owner: cache.owner, ownerProcess: cache.process, preselected: true))
        }

        // Google Updater keeps one folder per version next to crx_cache; only the newest is in use.
        let updater = support.appendingPathComponent("Google/GoogleUpdater")
        let old = SafetyGuard.oldVersionFolders(in: updater, keep: 1)
        if !old.isEmpty {
            items.append(CleanItem(
                category: .appCaches, title: "Google Updater — old versions",
                detail: "\(tilde(updater)) · \(old.map(\.lastPathComponent).joined(separator: ", "))",
                kind: old.count == 1 ? .path(old[0]) : .group(old), lastModified: old.compactMap(mtime).max(),
                safety: .safe, note: "Earlier copies of Google Updater; the newest one is kept",
                ownerProcess: "GoogleUpdater", preselected: true))
        }

        let claude = support.appendingPathComponent(Self.claudeSupportDir)
        let claudeCaches = children(of: claude).filter { isDirectory($0) && Self.chromiumCacheNames.contains($0.lastPathComponent) }
        if !claudeCaches.isEmpty {
            items.append(CleanItem(
                category: .appCaches, title: "Claude — app caches", detail: "\(tilde(claude)) · \(claudeCaches.count) folders",
                kind: claudeCaches.count == 1 ? .path(claudeCaches[0]) : .group(claudeCaches), lastModified: mtime(claude),
                safety: .safe,
                note: "Browser caches (\(claudeCaches.map(\.lastPathComponent).sorted().joined(separator: ", "))) — rebuilt when Claude runs. Chats, settings and Claude Code are kept.",
                owner: Self.claudeBundleID, preselected: true))
        }
        return items
    }

    /// `logs` / `Logs` folders apps keep in Application Support, one row per app.
    func scanAppSupportLogs() async -> [CleanItem] {
        let support = url("Library/Application Support")
        var items: [CleanItem] = []
        for appDir in children(of: support) where isDirectory(appDir) {
            let name = appDir.lastPathComponent
            if Self.appSupportSkip.contains(name) || name.hasPrefix("com.apple.") || name == "JetBrains" { continue }
            // Editors list their own logs.
            if CodeEditor.all.contains(where: { $0.supportDir == name }) { continue }
            for folder in SafetyGuard.appSupportLogNames {
                let logs = appDir.appendingPathComponent(folder)
                // A real folder only, never a symlink to somewhere else.
                guard (try? logs.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true, isDirectory(logs) else { continue }
                items.append(item(logs, .logs, title: "\(name) logs", safety: .safe,
                                  note: "Log files — the app writes new ones as needed",
                                  owner: Self.appSupportOwners[name] ?? name, preselected: true))
            }
        }
        return await finalize(items)
    }

    /// Chromium browsers (Chrome, Edge, Brave…) keep the previous version inside the app after an update,
    /// in Contents/Frameworks/<Name> Framework.framework/Versions/<version>. Only the one `Current` points to is used.
    func scanOldBrowserVersions() async -> [CleanItem] {
        var items: [CleanItem] = []
        for folder in SafetyGuard.appFolders {
            for app in children(of: URL(fileURLWithPath: folder)) where app.pathExtension == "app" {
                let frameworks = app.appendingPathComponent("Contents/Frameworks")
                for framework in children(of: frameworks) where framework.pathExtension == "framework" {
                    let versions = framework.appendingPathComponent("Versions")
                    let old = children(of: versions).filter { SafetyGuard.isOldBrowserVersion($0) }
                    guard !old.isEmpty else { continue }
                    let plist = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
                    let bundleID = plist?["CFBundleIdentifier"] as? String
                    let name = app.deletingPathExtension().lastPathComponent
                    for version in old {
                        items.append(item(version, .appCaches, title: "\(name) — old version \(version.lastPathComponent)",
                                          safety: .safe,
                                          note: "Left inside the app by an update; \(name) runs the newer version. Locked while \(name) is open, since it may still be running the old one.",
                                          owner: bundleID ?? name, preselected: true))
                    }
                }
            }
        }
        return await finalize(items)
    }

    // MARK: - Clang module cache

    /// Clang and Swift's shared module cache, in the per-user cache folder under /var/folders.
    func scanClangModuleCache() -> [CleanItem] {
        guard let cache = SafetyGuard.clangModuleCache, isDirectory(cache) else { return [] }
        var entry = item(cache, .xcode, title: "Clang module cache", safety: .safe,
                         note: "Precompiled modules shared by clang and swiftc — rebuilt on the next build",
                         owner: "com.apple.dt.Xcode", preselected: true)
        entry.detail = cache.path
        return [entry]
    }

    // MARK: - Homebrew

    static let brewCandidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
    /// HOMEBREW_NO_AUTOREMOVE: without it, `brew cleanup` also uninstalls formulae nothing depends on anymore,
    /// which is more than "old versions" and not what the row promises.
    static let brewEnvironment = [
        "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_AUTOREMOVE": "1", "HOMEBREW_NO_ENV_HINTS": "1", "HOMEBREW_NO_ANALYTICS": "1",
        "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
    ]

    /// What `brew cleanup` would remove beyond the download cache (which Package Caches lists on its own):
    /// old versions of installed formulae and casks.
    func scanBrewCleanup() async -> [CleanItem] {
        guard let brew = Self.brewCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return [] }
        let result = await Shell.run(brew, ["cleanup", "--dry-run"], environment: Self.brewEnvironment)
        guard result.status == 0 else { return [] }
        let downloads = url("Library/Caches/Homebrew").path
        var size: Int64 = 0
        var count = 0
        for line in result.output.split(separator: "\n") where line.hasPrefix("Would remove: ") {
            let path = line.dropFirst("Would remove: ".count).split(separator: " (").first.map(String.init) ?? ""
            if path.hasPrefix(downloads) { continue }
            count += 1
            size += Self.brewSize(String(line))
        }
        guard size >= 1_000_000 else { return [] }
        return [CleanItem(category: .packageCaches, title: "Homebrew — old versions (brew cleanup)",
                          detail: "\(count) items · \(brew)", kind: .brewCleanup(URL(fileURLWithPath: brew)), size: size,
                          safety: .safe,
                          note: "Old versions of formulae and casks you've upgraded. Runs brew cleanup (nothing you have installed is uninstalled; pinned formulae are kept). Deleted for good, not moved to the Trash.",
                          preselected: false)]
    }

    /// "Would remove: /opt/homebrew/Cellar/node/22.1.0 (2,345 files, 98.7MB)" -> 103_494_451
    static func brewSize(_ line: String) -> Int64 {
        guard let match = line.firstMatch(of: #/([\d.,]+)(B|KB|MB|GB|TB)\)\s*$/#) else { return 0 }
        let number = Double(match.1.replacingOccurrences(of: ",", with: "")) ?? 0
        let unit: Double = switch match.2 {
        // Homebrew counts in powers of 1024.
        case "KB": 1024
        case "MB": 1_048_576
        case "GB": 1_073_741_824
        case "TB": 1_099_511_627_776
        default: 1
        }
        return Int64(number * unit)
    }
}
