import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (`swift run`) rather than a .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
enum Entry {
    /// The app used to be called DiskSweep: keep its saved extension-usage history.
    static func migrateFromDiskSweep() {
        let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let old = support.appendingPathComponent("DiskSweep"), new = support.appendingPathComponent("MoltDisk")
        let fm = FileManager.default
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return }
        try? fm.moveItem(at: old, to: new)
    }

    static func main() {
        migrateFromDiskSweep()
        if CommandLine.arguments.contains("--check-guard") {
            Report.checkGuard()
        } else if CommandLine.arguments.contains("--report") {
            Report.run()
        } else {
            MoltDiskApp.main()
        }
    }
}

/// `MoltDisk --report` prints the scan to the terminal without opening a window.
enum Report {
    /// `--check-guard`: prints which sample paths SafetyGuard allows.
    static func checkGuard() {
        let cases: [(String, Bool)] = [
            ("Library/Application Support/Slack/Code Cache", true),
            ("Library/Application Support/Slack/Service Worker/CacheStorage", true),
            ("Library/Application Support/Google/Chrome/Default/GPUCache", true),
            ("Library/Application Support/Claude/Code Cache", true),
            ("Library/Application Support/Claude/GPUCache", true),
            ("Library/Application Support/Claude/Partitions/x/Cache", false),
            ("Library/Application Support/Claude/claude-code", false),
            ("Library/Application Support/Claude/Local Storage", false),
            ("Library/Application Support/Claude/logs", false),
            ("Library/Application Support/Claude", false),
            ("Library/Application Support/Spotify/PersistentCache", true),
            ("Library/Application Support/Spotify/Users", false),
            ("Library/Application Support/Google/GoogleUpdater/crx_cache", true),
            ("Library/Application Support/Google/GoogleUpdater/prefs.json", false),
            ("Library/Application Support/Slack/logs", true),
            ("Library/Application Support/Slack/logs/../Cookies", false),
            ("Library/Application Support/Slack/Data/logs", false),
            ("Library/Application Support/com.apple.foo/logs", false),
            ("Library/Application Support/Mail/logs", false),
            ("Library/Application Support/Code/logs", true),
            ("Library/Application Support/Code/Service Worker/CacheStorage", true),
            ("Library/Application Support/Code/Service Worker/Database", false),
            ("Library/Application Support/Cursor/CachedProfilesData", true),
            ("Library/Application Support/Slack/Cookies", false),
            ("Library/Application Support/Slack/Cache/../Local Storage", false),
            ("Library/Application Support/Code Cache", false),
            ("Library/Containers/net.whatsapp.WhatsApp/Data/Library/Caches", true),
            ("Library/Containers/net.whatsapp.WhatsApp/Data/Documents", false),
            ("Library/Caches/com.foo.app", true),
            ("Library/Application Support/JetBrains/WebStorm2024.3", true),
            ("Library/Application Support/JetBrains/Toolbox", false),
            ("Library/Application Support/JetBrains/WebStorm2024.3/options", false),
            ("Library/Application Support/Cursor/CachedData", true),
            ("Library/Application Support/Cursor/User", false),
            ("Library/Application Support/Google/AndroidStudio2024.2", true),
            ("Library/Application Support/Google/Chrome", false),
            ("Documents/Cache", false),
            ("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Library/Caches", true),
            ("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Message/Media/33612345678@s.whatsapp.net", true),
            ("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Message/Media", false),
            ("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Message/Media/x@s.whatsapp.net/a/b.jpg", false),
            ("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Message/Media/../../ChatStorage.sqlite", false),
            ("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/ChatStorage.sqlite", false),
            ("Library/Group Containers/group.net.whatsapp.WhatsApp.shared", false),
            ("Library/Group Containers/group.net.whatsapp.WhatsApp.private/Library/Caches", false),
            ("Library/Containers/net.whatsapp.WhatsApp.ServiceExtension/Data/Library/Caches", true),
        ]
        var ok = true
        for (rel, expected) in cases {
            let allowed = SafetyGuard.isAllowed(URL(fileURLWithPath: SafetyGuard.home + "/" + rel))
            if allowed != expected { ok = false }
            print("\(allowed == expected ? "PASS" : "FAIL")  \(allowed ? "allow " : "refuse")  ~/\(rel)")
        }
        // Uninstall rule: (bundle ID or developer prefix, app name, file under ~, bundle present?, expected).
        let uninstall: [(String, String, String, Bool, Bool)] = [
            ("com.foo.app", "Foo", "Library/Preferences/com.foo.app.plist", false, true),
            ("com.foo.app", "Foo", "Library/Preferences/ByHost/com.foo.app.1234-ABCD.plist", false, true),
            ("com.foo.app", "Foo", "Library/Containers/com.foo.app.ShareExtension", false, true),
            ("com.foo.app", "Foo", "Library/Group Containers/ABCDE12345.com.foo.app", false, true),
            ("com.foo.app", "Foo", "Library/Application Scripts/ABCDE12345.group.com.foo.app", false, true),
            ("com.foo", "", "Library/Caches/com.foo.helper", false, true),
            ("com.foo.app", "Foo", "Library/Preferences/com.foobar.plist", false, false),
            ("com.foo.app", "Foo", "Library/Containers/com.foo.app/Data/Documents", false, false),
            ("com.foo.app", "Foo", "Library/Application Support/Foo", false, false),
            ("com.foo.app", "Foo", "Library/Keychains/com.foo.app", false, false),
            ("com.foo.app", "Foo", "Documents/com.foo.app", false, false),
            ("com.apple.mail", "Mail", "Library/Containers/com.apple.mail", false, false),
            ("com.apple", "", "Library/Application Scripts/group.com.apple.Maps", false, false),
            ("group.com", "", "Library/Application Scripts/group.com.apple.Maps", false, false),
            ("developer.apple", "", "Library/HTTPStorages/developer.apple.wwdc-Release", false, false),
            ("is.workflow", "", "Library/Application Scripts/group.is.workflow.shortcuts", false, false),
            ("com.anthropic.claudefordesktop", "Claude", "Library/Application Support/Claude", false, false),
        ]
        for (id, name, rel, _, expected) in uninstall {
            let file = URL(fileURLWithPath: SafetyGuard.home + "/" + rel)
            let allowed = (try? SafetyGuard.validateUninstall(bundle: nil, bundleID: id, name: name, files: [file])) != nil
            if allowed != expected { ok = false }
            print("\(allowed == expected ? "PASS" : "FAIL")  \(allowed ? "allow " : "refuse")  uninstall \(id): ~/\(rel)")
        }
        // An app bundle outside an Applications folder is always refused.
        let mailApp = (try? SafetyGuard.validateUninstall(bundle: URL(fileURLWithPath: "/System/Applications/Mail.app"),
                                                          bundleID: "com.apple.mail", name: "Mail", files: [])) != nil
        if mailApp { ok = false }
        print("\(mailApp ? "FAIL" : "PASS")  \(mailApp ? "allow " : "refuse")  uninstall /System/Applications/Mail.app")
        // Outside home: only the Clang module cache itself, and old browser versions inside an app.
        var outside: [(String, Bool)] = [
            ("/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/Current", false),
            ("/Applications/Google Chrome.app/Contents/MacOS", false),
            ("/System/Library/Frameworks", false),
            ("/private/var/log", false),
        ]
        if let clang = SafetyGuard.clangModuleCache {
            outside += [(clang.path, true), (clang.deletingLastPathComponent().path, false),
                        (clang.deletingLastPathComponent().deletingLastPathComponent().path, false)]
        }
        // A fake browser under ~/Applications: Current -> 2.0.0.0, so 1.0.0.0 is old and 2.0.0.0 is not.
        let fm = FileManager.default
        let userApps = URL(fileURLWithPath: SafetyGuard.home + "/Applications")
        let createdApps = !fm.fileExists(atPath: userApps.path)
        let fake = userApps.appendingPathComponent("MoltDiskGuardTest-\(ProcessInfo.processInfo.processIdentifier).app")
        let versions = fake.appendingPathComponent("Contents/Frameworks/Test Framework.framework/Versions")
        try? fm.createDirectory(at: versions.appendingPathComponent("1.0.0.0"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: versions.appendingPathComponent("2.0.0.0"), withIntermediateDirectories: true)
        try? fm.createSymbolicLink(atPath: versions.appendingPathComponent("Current").path, withDestinationPath: "2.0.0.0")
        for (path, expected) in outside {
            let allowed = SafetyGuard.isAllowed(URL(fileURLWithPath: path))
            if allowed != expected { ok = false }
            print("\(allowed == expected ? "PASS" : "FAIL")  \(allowed ? "allow " : "refuse")  \(path)")
        }
        // ~/Applications is in the home folder, so test the browser-version rule itself rather than the whole guard.
        let browser: [(String, Bool)] = [("1.0.0.0", true), ("2.0.0.0", false), ("Current", false), ("3.0.0.0", false)]
        for (name, expected) in browser {
            let old = SafetyGuard.isOldBrowserVersion(versions.appendingPathComponent(name))
            if old != expected { ok = false }
            print("\(old == expected ? "PASS" : "FAIL")  \(old ? "old    " : "in use ")  browser version \(name)")
        }
        try? fm.removeItem(at: fake)
        if createdApps { try? fm.removeItem(at: userApps) }
        let brew = Scanner.brewSize("Would remove: /opt/homebrew/Cellar/node/22.1.0 (2,345 files, 98.7MB)")
        if brew != 103_494_451 { ok = false }
        print("\(brew == 103_494_451 ? "PASS" : "FAIL")  brew size parse: \(brew)")
        // brew cleanup must never uninstall formulae (Homebrew's autoremove).
        let noAutoremove = Scanner.brewEnvironment["HOMEBREW_NO_AUTOREMOVE"] == "1"
        if !noAutoremove { ok = false }
        print("\(noAutoremove ? "PASS" : "FAIL")  brew cleanup runs with HOMEBREW_NO_AUTOREMOVE")
        print(ok ? "All guard checks passed" : "GUARD CHECK FAILED")
    }

    static func run() {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            // `--root <folder>` (repeatable) overrides the project folders.
            let args = CommandLine.arguments
            let roots = args.indices.filter { args[$0] == "--root" && $0 + 1 < args.count }.map { URL(fileURLWithPath: args[$0 + 1]) }
            let scanner = Scanner(running: RunningApps.snapshot(), projectRoots: roots.isEmpty ? ProjectFolders.current : roots,
                                  includeContainers: args.contains("--containers"))
            var all: [CleanItem] = []
            await withTaskGroup(of: [CleanItem].self) { group in
                for job in scanner.jobs { group.addTask { await job.run() } }
                for await found in group { all += found }
            }
            for category in Category.allCases {
                let rows = all.filter { $0.category == category }.sorted { $0.size > $1.size }
                print("\n== \(category.rawValue): \(formatBytes(rows.reduce(0) { $0 + $1.size })) (\(rows.count) items)")
                for item in rows.prefix(args.contains("--all") ? rows.count : 12) {
                    let status = item.blockedReason.map { "LOCKED: \($0)" } ?? item.safety.label
                    print("  \(formatBytes(item.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(item.group.map { "[\($0)] " } ?? "")\(item.title) — \(status)")
                }
            }
            print("\nTotal: \(formatBytes(all.reduce(0) { $0 + $1.size }))")
            done.signal()
        }
        done.wait()
    }
}

struct MoltDiskApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = Store()

    var body: some Scene {
        WindowGroup("MoltDisk") {
            ContentView()
                .environment(store)
                .frame(minWidth: 960, minHeight: 600)
                .onAppear { SelfTest.runIfRequested(store) }
        }
        .windowToolbarStyle(.unified)

        Settings {
            SettingsView()
        }
    }
}
