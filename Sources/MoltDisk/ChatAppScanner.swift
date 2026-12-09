import Foundation

/// WhatsApp for Mac keeps almost everything in its shared group container:
///   ~/Library/Group Containers/group.net.whatsapp.WhatsApp.shared/
///     ChatStorage.sqlite        the chats themselves — never touched
///     Message/Media/<chat JID>/ photos, videos, voice notes and documents, one folder per chat
///     Library/Caches/           caches
/// plus a sandbox container per app extension (~/Library/Containers/net.whatsapp.WhatsApp*/Data/Library/Caches).
/// Reading other apps' containers needs the "sandboxed apps" setting (macOS asks once) or Full Disk Access.
enum WhatsApp {
    static let bundleID = "net.whatsapp.WhatsApp"
    static let group = "WhatsApp"
    static let sharedContainer = "Library/Group Containers/group.net.whatsapp.WhatsApp.shared"
    static let mediaFolder = sharedContainer + "/Message/Media"
    static let cachesFolder = sharedContainer + "/Library/Caches"

    /// Whether `rel` (relative to home) is something the WhatsApp scan may offer: the shared container's
    /// Library/Caches, or one chat's folder directly inside Message/Media. Nothing else in the container.
    static func isCleanable(_ rel: String) -> Bool {
        if rel == cachesFolder { return true }
        guard rel.hasPrefix(mediaFolder + "/") else { return false }
        let chat = rel.dropFirst(mediaFolder.count + 1)
        return !chat.isEmpty && !chat.contains("/") && chat != "." && chat != ".."
    }
}

extension Scanner {
    func scanChatApps() async -> [CleanItem] {
        let installed = SafetyGuard.appFolders.contains { FileManager.default.fileExists(atPath: $0 + "/WhatsApp.app") }
        let container = url(WhatsApp.sharedContainer)
        guard installed || exists(container) else { return [] }

        guard includeContainers else {
            return [CleanItem(category: .chatApps, title: "WhatsApp — not scanned",
                              detail: "Turn on “Include sandboxed apps” in Settings (⌘,), then rescan",
                              kind: .path(container), safety: .review,
                              note: "WhatsApp keeps its photos, videos and caches in its own container.",
                              blockedReason: "Turn on “Include sandboxed apps” in Settings (⌘,) to scan WhatsApp",
                              group: WhatsApp.group)]
        }
        guard (try? FileManager.default.contentsOfDirectory(atPath: container.path)) != nil else {
            return [CleanItem(category: .chatApps, title: "WhatsApp — can't read its data",
                              detail: "Give MoltDisk Full Disk Access in System Settings › Privacy & Security, then reopen it and rescan",
                              kind: .path(container), safety: .review,
                              note: "macOS didn't let MoltDisk read WhatsApp's container.",
                              blockedReason: "Grant Full Disk Access in System Settings › Privacy & Security, then rescan",
                              group: WhatsApp.group)]
        }

        var items: [CleanItem] = []
        // Caches: the shared container's and every WhatsApp sandbox container's.
        var caches: [URL] = []
        let shared = url(WhatsApp.cachesFolder)
        if isDirectory(shared) { caches.append(shared) }
        for box in children(of: url("Library/Containers")) where box.lastPathComponent.lowercased().hasPrefix(WhatsApp.bundleID.lowercased()) {
            let c = box.appendingPathComponent("Data/Library/Caches")
            if isDirectory(c) { caches.append(c) }
        }
        if !caches.isEmpty {
            items.append(CleanItem(category: .chatApps, title: "WhatsApp — caches", detail: "\(caches.count) folders",
                                   kind: caches.count == 1 ? .path(caches[0]) : .group(caches),
                                   lastModified: caches.compactMap(mtime).max(), safety: .safe,
                                   note: "Thumbnails, link previews and other caches — WhatsApp rebuilds them. Chats and media are kept.",
                                   owner: WhatsApp.bundleID, preselected: true, group: WhatsApp.group))
        }

        // Media, one row per chat, named from the chat list when it can be read.
        let names = await chatNames(container.appendingPathComponent("ChatStorage.sqlite"))
        for chat in children(of: url(WhatsApp.mediaFolder)) where isDirectory(chat) {
            let jid = chat.lastPathComponent
            let name = names[jid].flatMap { $0.isEmpty ? nil : $0 } ?? Self.readableJID(jid)
            var entry = item(chat, .chatApps, title: "\(name) — media", safety: .review,
                             note: "Photos, videos, voice notes and documents from this chat. The messages stay, but the files show as unavailable; recent ones can be downloaded again from the chat, older ones may be gone. Save anything you want to keep first.",
                             owner: WhatsApp.bundleID)
            entry.detail = jid.contains("@g.us") ? "Group · \(jid)" : jid
            entry.group = WhatsApp.group
            items.append(entry)
        }
        return await finalize(items)
    }

    /// Chat JID -> display name, read from WhatsApp's database without writing to it (immutable: no locks, no WAL changes).
    private func chatNames(_ db: URL) async -> [String: String] {
        guard exists(db) else { return [:] }
        let uri = db.absoluteString + "?mode=ro&immutable=1"
        let result = await Shell.run("/usr/bin/sqlite3", ["-separator", "\t", uri,
                                                          "SELECT ZCONTACTJID, ZPARTNERNAME FROM ZWACHATSESSION WHERE ZCONTACTJID IS NOT NULL;"])
        guard result.status == 0 else { return [:] }
        var names: [String: String] = [:]
        for line in result.output.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 { names[String(parts[0])] = String(parts[1]) }
        }
        return names
    }

    /// "33612345678@s.whatsapp.net" -> "+33612345678"; groups and anything else stay as they are.
    static func readableJID(_ jid: String) -> String {
        if jid.hasSuffix("@s.whatsapp.net"), let number = jid.split(separator: "@").first, number.allSatisfy(\.isNumber) {
            return "+" + number
        }
        return jid.hasSuffix("@g.us") ? "Group chat" : jid
    }
}
