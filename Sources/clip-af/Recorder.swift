import AppKit
import CryptoKit

/// One line of history.jsonl.
struct HistoryEntry: Codable, Equatable {
    var id: String
    var ts: String
    var kind: String            // "text" | "link" | "image" | "file"
    var text: String? = nil     // text and link
    var file: String? = nil     // image: a file name under images/
    var paths: [String]? = nil  // file: what was copied, by reference

    /// Two entries with the same key are the same copy.
    var contentKey: String {
        if let text { return "t:" + text }
        if let file { return "i:" + file }
        return "f:" + (paths ?? []).joined(separator: "\n")
    }
}

struct HistoryLimits {
    var textBytes = 1 << 20          // one text
    var imageBytes = 20 << 20        // one image, as PNG
    var filesPerCopy = 100
    var entries = 5000
    var totalBytes = 500 << 20       // all text and images together
    var days = CFG.historyDays
}

/// history.jsonl plus the images/ folder beside it.
struct HistoryStore {
    var root: URL = CFG.root
    var limits = HistoryLimits()

    var file: URL { root.appendingPathComponent("history.jsonl") }
    var images: URL { root.appendingPathComponent("images") }

    /// Oldest first. A line that does not parse (a half-written one, say) is skipped.
    func entries() -> [HistoryEntry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return Rules.parseHistory(String(decoding: data, as: UTF8.self))
    }

    private func encode(_ entry: HistoryEntry) throws -> Data {
        var line = try JSONEncoder().encode(entry)
        line.append(0x0A)
        return line
    }

    func append(_ entry: HistoryEntry) throws {
        try Private.append(try encode(entry), to: file)
    }

    /// Named by its content, so the same picture copied twice is stored once.
    func saveImage(_ png: Data) throws -> String {
        let name = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined() + ".png"
        try Private.write(png, to: images.appendingPathComponent(name))
        return name
    }

    /// The name under images/ when this path is one of the history's own pictures.
    func ownImage(_ path: String) -> String? {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return url.deletingLastPathComponent().path == images.resolvingSymlinksInPath().path ? url.lastPathComponent : nil
    }

    private func rewrite(_ kept: [HistoryEntry]) throws {
        var data = Data()
        for entry in kept { data.append(try encode(entry)) }
        try Private.write(data, to: file)
        // A picture pasted along with other rows comes back as a path in a file entry.
        let wanted = Set(kept.compactMap(\.file) + kept.flatMap { $0.paths ?? [] }.compactMap(ownImage))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: images.path)) ?? [] where !wanted.contains(name) {
            try FileManager.default.removeItem(at: images.appendingPathComponent(name))
        }
    }

    /// Forgets these entries. An image goes with the last entry that used it.
    func remove(ids: Set<String>) throws {
        let all = entries()
        // The list shows one row for repeated copies, so removing it removes every repeat.
        let keys = Set(all.filter { ids.contains($0.id) }.map(\.contentKey))
        try rewrite(all.filter { !keys.contains($0.contentKey) })
    }

    func clear() throws {
        let fm = FileManager.default
        for url in [file, images] where fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
    }

    /// Drops what is older than the window, repeats (the newest stays), and the oldest
    /// entries beyond the count and size caps.
    func prune(now: Date = Date()) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let cutoff = now.addingTimeInterval(-Double(limits.days) * 86400)
        var seen = Set<String>(), kept: [HistoryEntry] = [], bytes = 0
        for entry in entries().reversed() {
            guard let date = Rules.iso.date(from: entry.ts), date >= cutoff, seen.insert(entry.contentKey).inserted else { continue }
            var size = entry.text?.utf8.count ?? 0
            if let name = entry.file {
                size += (try? images.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            }
            if kept.count >= limits.entries || bytes + size > limits.totalBytes { break }
            bytes += size
            kept.append(entry)
        }
        try rewrite(kept.reversed())
    }
}

/// Watches a pasteboard by its change count and appends each new copy to the history.
final class Recorder {
    /// The conventions password managers and other apps use to say "do not keep this"
    /// (see nspasteboard.org), with some older app-specific spellings.
    static let privateTypes: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType",
        "de.petermaurer.TransientPasteboardType", "com.typeit4me.clipping", "Pasteboard generator type", "com.agilebits.onepassword",
    ]

    private let pasteboard: NSPasteboard
    let store: HistoryStore
    private var seen: Int

    /// Whatever is on the pasteboard already is left alone: recording starts with the next copy.
    init(pasteboard: NSPasteboard, store: HistoryStore) {
        self.pasteboard = pasteboard
        self.store = store
        seen = pasteboard.changeCount
    }

    /// Returns what was recorded. While paused a change is noted and forgotten, so resuming
    /// does not pick up something copied during the pause.
    @discardableResult
    func poll(paused: Bool, now: Date = Date()) throws -> HistoryEntry? {
        let count = pasteboard.changeCount
        guard count != seen else { return nil }
        seen = count
        guard !paused, !isPrivate else { return nil }
        guard var entry = try capture() else { return nil }
        // The pasteboard moved on while we were reading: the next poll takes the new content.
        guard pasteboard.changeCount == count else { return nil }
        entry.id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        entry.ts = Rules.iso.string(from: now)
        try store.append(entry)
        return entry
    }

    private var isPrivate: Bool {
        let types = (pasteboard.types ?? []) + (pasteboard.pasteboardItems ?? []).flatMap(\.types)
        return types.contains { Self.privateTypes.contains($0.rawValue) }
    }

    /// Files first (Finder also puts their names on as text), then text, then a picture.
    private func capture() throws -> HistoryEntry? {
        var entry = HistoryEntry(id: "", ts: "", kind: "")
        let paths = (pasteboard.pasteboardItems ?? []).compactMap { item -> String? in
            guard let raw = item.string(forType: .fileURL), let url = URL(string: raw), url.isFileURL else { return nil }
            return (url as NSURL).filePathURL?.path
        }
        // Pasting a picture from the history puts its file on too: it is still that picture.
        if paths.count == 1, let name = store.ownImage(paths[0]) {
            entry.kind = "image"
            entry.file = name
            return entry
        }
        if !paths.isEmpty {
            entry.kind = "file"
            entry.paths = Array(paths.prefix(store.limits.filesPerCopy))
            return entry
        }
        let text = pasteboard.string(forType: .string).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        let hasImage = pasteboard.availableType(from: [.png, .tiff]) != nil
        // "Copy image" in a browser brings the picture and its address: the picture is what was meant.
        if let text, !(hasImage && SearchQuery.isLink(text)) {
            guard text.utf8.count <= store.limits.textBytes else { return nil }
            entry.kind = SearchQuery.isLink(text) ? "link" : "text"
            entry.text = text
            return entry
        }
        guard hasImage, let png = pngData() else { return nil }
        entry.kind = "image"
        entry.file = try store.saveImage(png)
        return entry
    }

    private func pngData() -> Data? {
        let limit = store.limits.imageBytes
        if let png = pasteboard.data(forType: .png) { return png.count <= limit ? png : nil }
        // TIFF is uncompressed, so it may be much larger than the PNG it becomes.
        guard let tiff = pasteboard.data(forType: .tiff), tiff.count <= limit * 8,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
              png.count <= limit else { return nil }
        return png
    }
}
