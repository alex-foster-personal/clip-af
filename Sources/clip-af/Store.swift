import Foundation

// ----------------------------------------------------------------------------- CFG

enum CFG {
    static let bundleID = "io.github.alex-foster-personal.clip-af"
    static let standardRoot = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/\(bundleID)")
    /// The data folder. CLIP_AF_HOME moves it; the selftest and --screenshots use a temp folder.
    nonisolated(unsafe) static var root: URL = {
        if let set = ProcessInfo.processInfo.environment["CLIP_AF_HOME"], !set.isEmpty {
            return URL(fileURLWithPath: (set as NSString).expandingTildeInPath)
        }
        return standardRoot
    }()
    static var pinned: URL { root.appendingPathComponent("pinned.json") }
    static var pinnedFiles: URL { root.appendingPathComponent("pinned") }
    /// How far back the Clipboard tab reaches; older history is deleted.
    static let historyDays = 30
    static let listLimit = 2000
    static var config: URL { root.appendingPathComponent("config.json") }
    /// An unfinished snippet, kept on disk so losing focus (or a restart) never loses typing.
    static var draft: URL { root.appendingPathComponent("draft.json") }
    /// The AI rows are re-read when the panel opens and they are older than this, or on ⟳.
    static let aiRefreshSeconds: TimeInterval = 120
    /// A file bigger than this is not previewed or edited as text.
    static let textMaxBytes = 1 << 20
}

// ----------------------------------------------------------------------------- config

/// A global hotkey as Carbon wants it: a virtual key code and a modifier mask.
struct Hotkey: Codable, Equatable, Hashable {
    var key: Int
    var modifiers: Int

    static let cmd = 0x0100, shift = 0x0200, option = 0x0800, control = 0x1000   // Carbon masks
    static let names: [Int: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K", 37: "L", 46: "M",
        45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U", 9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z",
        29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        49: "Space", 36: "↩", 48: "⇥", 50: "`", 27: "-", 24: "=", 33: "[", 30: "]", 41: ";", 39: "'", 43: ",", 47: ".", 44: "/",
    ]

    /// "⌃⇧⌘H": the order macOS menus use.
    var label: String {
        var out = ""
        if modifiers & Self.control != 0 { out += "⌃" }
        if modifiers & Self.option != 0 { out += "⌥" }
        if modifiers & Self.shift != 0 { out += "⇧" }
        if modifiers & Self.cmd != 0 { out += "⌘" }
        return out + (Self.names[key] ?? "key \(key)")
    }

    /// "ctrl+cmd+v" from the command line. Nil when a part is not a modifier or a known key.
    static func parse(_ raw: String) -> Hotkey? {
        var mods = 0, key: Int?
        for part in raw.lowercased().split(separator: "+").map(String.init) {
            switch part {
            case "cmd", "command": mods |= cmd
            case "ctrl", "control": mods |= control
            case "opt", "option", "alt": mods |= option
            case "shift": mods |= shift
            default:
                guard key == nil, let found = names.first(where: { $0.value.lowercased() == part })?.key else { return nil }
                key = found
            }
        }
        return key.map { Hotkey(key: $0, modifiers: mods) }
    }

    /// A global hotkey needs Cmd or Ctrl: without one it would swallow ordinary typing, and
    /// macOS does not deliver Option-only hotkeys to apps that register them this way.
    var isUsable: Bool { modifiers & (Self.cmd | Self.control) != 0 && Self.names[key] != nil }
}

/// The global hotkeys, by what they do.
enum HotkeySlot: String, CaseIterable {
    case clipboard, snippets, copySelection
    /// The tab a panel hotkey opens; nil for the key that acts instead (copy selection).
    var tab: Tab? {
        switch self {
        case .clipboard: return .clipboard
        case .snippets: return .snippets
        case .copySelection: return nil
        }
    }
    var title: String {
        switch self {
        case .clipboard: return "Open Clipboard"
        case .snippets: return "Open Snippets"
        case .copySelection: return "Copy the selection (when an app will not)"
        }
    }
}

struct Config: Codable, Equatable {
    subscript(slot: HotkeySlot) -> Hotkey {
        get {
            switch slot {
            case .clipboard: return clipboard
            case .snippets: return snippets
            case .copySelection: return copySelection
            }
        }
        set {
            switch slot {
            case .clipboard: clipboard = newValue
            case .snippets: snippets = newValue
            case .copySelection: copySelection = newValue
            }
        }
    }

    var clipboard = Hotkey(key: 9, modifiers: Hotkey.cmd | Hotkey.control)                  // ⌃⌘V
    var snippets = Hotkey(key: 4, modifiers: Hotkey.cmd | Hotkey.option | Hotkey.shift)     // ⌥⇧⌘H
    /// Copies whatever is selected in the app in front, for the apps whose own copy fails.
    var copySelection = Hotkey(key: 8, modifiers: Hotkey.cmd | Hotkey.control | Hotkey.shift) // ⌃⇧⌘C
    /// Put between the items when several rows are pasted together.
    var delimiter = "\n"
    var expanded = false
    /// What the Clipboard tab's list and search also take in.
    var unifiedSnippets = true
    var unifiedAI = true
    /// The pause switch: nothing copied while it is on is recorded.
    var paused = false
    /// A folder of project checkouts whose skills and commands the AI tab also lists. Empty: none.
    var projectsDir = ""
    /// Folders whose executables are listed under Scripts.
    var scriptDirs = ["~/.local/bin"]

    init() {}

    /// Every key is optional, so a config.json written by an older version keeps its settings
    /// instead of being thrown away for the defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        clipboard = try c.decodeIfPresent(Hotkey.self, forKey: .clipboard) ?? d.clipboard
        snippets = try c.decodeIfPresent(Hotkey.self, forKey: .snippets) ?? d.snippets
        copySelection = try c.decodeIfPresent(Hotkey.self, forKey: .copySelection) ?? d.copySelection
        delimiter = try c.decodeIfPresent(String.self, forKey: .delimiter) ?? d.delimiter
        expanded = try c.decodeIfPresent(Bool.self, forKey: .expanded) ?? d.expanded
        unifiedSnippets = try c.decodeIfPresent(Bool.self, forKey: .unifiedSnippets) ?? d.unifiedSnippets
        unifiedAI = try c.decodeIfPresent(Bool.self, forKey: .unifiedAI) ?? d.unifiedAI
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? d.paused
        projectsDir = try c.decodeIfPresent(String.self, forKey: .projectsDir) ?? d.projectsDir
        scriptDirs = try c.decodeIfPresent([String].self, forKey: .scriptDirs) ?? d.scriptDirs
    }

    static let delimiters: [(label: String, value: String)] = [
        ("New line", "\n"), ("Blank line", "\n\n"), ("Space", " "), ("Comma", ", "), ("Tab", "\t"),
    ]

    static func load(_ url: URL = CFG.config) -> Config {
        guard let data = try? Data(contentsOf: url), let c = try? JSONDecoder().decode(Config.self, from: data) else { return Config() }
        return c
    }

    func save(_ url: URL = CFG.config) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try Private.write(try encoder.encode(self), to: url)
    }

    struct Invalid: LocalizedError {
        let errorDescription: String?
    }

    /// `--config set KEY VALUE`. Throws with the reason and leaves the settings unchanged.
    mutating func set(_ key: String, to raw: String) throws {
        var next = self
        func flag() throws -> Bool {
            guard raw == "true" || raw == "false" else { throw Invalid(errorDescription: "\(key) true|false") }
            return raw == "true"
        }
        switch key {
        case "clipboard", "snippets", "copySelection":
            guard let hotkey = Hotkey.parse(raw), hotkey.isUsable else {
                throw Invalid(errorDescription: "not a usable hotkey: \(raw) (for example ctrl+cmd+v; it needs cmd or ctrl)")
            }
            next[HotkeySlot(rawValue: key)!] = hotkey
            let keys = HotkeySlot.allCases.map { next[$0] }
            guard Set(keys).count == keys.count else { throw Invalid(errorDescription: "two hotkeys would be the same: \(raw)") }
        case "delimiter": next.delimiter = Config.unescape(raw)
        case "expanded": next.expanded = try flag()
        case "unifiedSnippets": next.unifiedSnippets = try flag()
        case "unifiedAI": next.unifiedAI = try flag()
        case "paused": next.paused = try flag()
        case "projectsDir":
            guard raw.isEmpty || raw.hasPrefix("/") || raw.hasPrefix("~/") else { throw Invalid(errorDescription: "projectsDir: a full path, ~/..., or \"\" for none") }
            next.projectsDir = raw
        case "scriptDirs":
            let dirs = raw.split(separator: ":").map(String.init)
            guard dirs.allSatisfy({ $0.hasPrefix("/") || $0.hasPrefix("~/") }) else { throw Invalid(errorDescription: "scriptDirs: full paths or ~/..., separated by colons") }
            next.scriptDirs = dirs
        default:
            throw Invalid(errorDescription: "unknown key \(key): clipboard, snippets, copySelection, delimiter, expanded, unifiedSnippets, unifiedAI, paused, projectsDir, scriptDirs")
        }
        self = next
    }

    /// The text a "set" on the command line gives for a delimiter: \\n and \\t are escapes.
    static func unescape(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t")
    }
}

/// An unfinished edit.
struct Draft: Codable, Equatable {
    var pinnedID: String?
    var name: String
    var text: String
    /// Set when the edit is a file in place (a skill, agent, command): saving writes it back.
    var file: String? = nil
    /// The tab the edit belongs to; nil is Snippets.
    var tab: String? = nil

    static func load(_ url: URL = CFG.draft) -> Draft? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Draft.self, from: data)
    }

    func save(_ url: URL = CFG.draft) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        do { try Private.write(data, to: url) } catch { logLine("[ERROR] draft: \(error.localizedDescription)") }
    }

    static func clear(_ url: URL = CFG.draft) { try? FileManager.default.removeItem(at: url) }
}

// ----------------------------------------------------------------------------- model

struct PinnedItem: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var kind: String          // "text" | "file"
    var text: String?
    var file: String?         // path under pinnedFiles: "<id>/<original name>"
    var added: String
    var updated: String?      // set by an edit
    var used: String? = nil   // set when pasted or copied: its place in the Clipboard timeline

    /// The latest of added, edited and used.
    var lastTouched: String { [added, updated ?? "", used ?? ""].max() ?? added }
}

/// What a row can put on the clipboard.
enum Payload: Equatable {
    case text(String)
    case image(URL)
    case file(URL)
    case files([URL])       // several files copied in one go

    /// The files this payload points at.
    var urls: [URL] {
        switch self {
        case .text: return []
        case .image(let url), .file(let url): return [url]
        case .files(let urls): return urls
        }
    }
}

/// A row in either tab.
struct Row: Identifiable, Equatable {
    let id: String
    let title: String
    var subtitle: String
    let payload: Payload
    let pinnedID: String?
    /// The AI tab's section (AISources.groups). Nil elsewhere.
    var group: String? = nil
    /// The file behind an AI row, previewed and edited (⌘E) even when what pastes is a name.
    var source: URL? = nil
    /// Which agents have it installed: "Claude", "Codex", "Agents" (the shared .agents folder).
    var harnesses: [String] = []
    /// Nil when installed globally, else the project it is local to.
    var scope: String? = nil
    /// When it was copied, or for a snippet when it was last used or edited: its place in the
    /// Clipboard tab's timeline.
    var date: Date? = nil
}

// ----------------------------------------------------------------------------- command line (pure)

/// The command line, read by position: the first argument is the command, so a value that looks
/// like a flag (`--pin-text "--clear-history"`) stays a value and is never run.
struct Invocation {
    let command: String
    /// Everything after the command.
    let operands: [String]

    init(_ arguments: [String]) {
        command = arguments.count > 1 ? arguments[1] : ""
        operands = Array(arguments.dropFirst(2))
    }

    var operand: String? { operands.first }

    /// `--name VALUE` and the like, in the pairs that follow the first operand.
    func option(_ flag: String) -> String? {
        stride(from: 1, to: operands.count - 1, by: 2).first { operands[$0] == flag }.map { operands[$0 + 1] }
    }
}

// ----------------------------------------------------------------------------- rules (pure)

enum Rules {
    static let iso: ISO8601DateFormatter = ISO8601DateFormatter()

    static func parseHistory(_ text: String) -> [HistoryEntry] {
        text.split(separator: "\n").compactMap { try? JSONDecoder().decode(HistoryEntry.self, from: Data($0.utf8)) }
    }

    /// Newest first, inside the window, with the same content shown once.
    static func historyRows(_ entries: [HistoryEntry], now: Date, images: URL, days: Int = CFG.historyDays,
                            limit: Int = CFG.listLimit) -> [Row] {
        let cutoff = now.addingTimeInterval(-Double(days) * 86400)
        var seen = Set<String>()
        var rows: [Row] = []
        for e in entries.reversed() {
            if let date = iso.date(from: e.ts), date < cutoff { continue }
            let payload: Payload
            let title: String
            let label: String
            if e.kind == "text" || e.kind == "link", let text = e.text, !text.isEmpty {
                payload = .text(text)
                title = oneLine(text)
                label = e.kind == "link" ? "Link" : "Text"
            } else if e.kind == "image", let file = e.file {
                payload = .image(images.appendingPathComponent(file))
                title = "Image"
                label = "Image"
            } else if e.kind == "file", let paths = e.paths, let first = paths.first {
                let urls = paths.map { URL(fileURLWithPath: $0) }
                payload = urls.count == 1 ? .file(urls[0]) : .files(urls)
                title = (first as NSString).lastPathComponent + (urls.count > 1 ? " and \(urls.count - 1) more" : "")
                label = urls.count > 1 ? "Files" : "File"
            } else {
                continue
            }
            guard seen.insert(e.contentKey).inserted else { continue }
            rows.append(Row(id: e.id, title: title, subtitle: "\(label)  \(short(e.ts))", payload: payload, pinnedID: nil,
                            date: iso.date(from: e.ts)))
            if rows.count >= limit { break }
        }
        return rows
    }

    /// Most recently used, edited or added first, so a snippet just pasted, copied, edited or
    /// made is at the top of the Snippets tab. Ties keep the stored order.
    static func pinnedRows(_ items: [PinnedItem], filesRoot: URL = CFG.pinnedFiles) -> [Row] {
        let ordered = items.enumerated().sorted { a, b in
            a.element.lastTouched != b.element.lastTouched ? a.element.lastTouched > b.element.lastTouched : a.offset < b.offset
        }.map(\.element)
        return ordered.compactMap { item in
            let date = iso.date(from: item.lastTouched)
            if item.kind == "text", let text = item.text {
                return Row(id: "p:" + item.id, title: item.name, subtitle: oneLine(text), payload: .text(text), pinnedID: item.id, date: date)
            } else if item.kind == "file", let file = item.file {
                let url = filesRoot.appendingPathComponent(file)
                return Row(id: "p:" + item.id, title: item.name, subtitle: file, payload: isImage(url) ? .image(url) : .file(url),
                           pinnedID: item.id, date: date)
            } else {
                return nil
            }
        }
    }

    static let textTypes: Set<String> = ["md", "markdown", "txt", "sh", "py", "json", "yaml", "yml", "toml", "js", "mjs", "ts", "swift", "zsh", ""]
    static let imageTypes: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "tiff", "tif", "webp", "bmp"]
    static func isImage(_ url: URL) -> Bool { imageTypes.contains(url.pathExtension.lowercased()) }
    static func isMarkdown(_ url: URL) -> Bool { ["md", "markdown"].contains(url.pathExtension.lowercased()) }

    /// The file ⌘E edits in place: the file tab shown for an AI row (its own file by default).
    /// Nil for everything else, and for a file that is not text.
    static func editableFile(_ row: Row, chosen: URL? = nil) -> URL? {
        guard row.group != nil else { return nil }
        let url: URL?
        if let chosen { url = chosen } else if let source = row.source { url = source } else if case .file(let file) = row.payload { url = file } else { url = nil }
        guard let url else { return nil }
        let ext = url.pathExtension.lowercased()
        guard textTypes.contains(ext) || Code.hashExts.contains(ext) || Code.slashExts.contains(ext) else { return nil }
        return url
    }

    /// The files of a skill's folder, SKILL.md first, then by path. Hidden files and folders are
    /// left out, and so is everything past `limit`.
    static func skillFiles(_ skill: URL, limit: Int = 60) -> [URL] {
        let root = skill.deletingLastPathComponent()
        // Relative paths, so the files keep the folder's own spelling (a temp folder is /var and /private/var).
        guard let walker = FileManager.default.enumerator(atPath: root.path) else { return [skill] }
        var found: [URL] = []
        for case let rel as String in walker {
            if rel.split(separator: "/").contains(where: { $0.hasPrefix(".") }) || rel.hasPrefix("node_modules") {
                if (walker.fileAttributes?[.type] as? FileAttributeType) == .typeDirectory { walker.skipDescendants() }
                continue
            }
            guard (walker.fileAttributes?[.type] as? FileAttributeType) == .typeRegular, rel != "SKILL.md" else { continue }
            found.append(root.appendingPathComponent(rel))
            if found.count >= limit { break }
        }
        return [skill] + found.sorted { $0.path.lowercased() < $1.path.lowercased() }
    }

    /// The tab order: Clipboard, Snippets, then each AI section, then round again.
    static func nextStop(tab: String, group: String, delta: Int, groups: [String]) -> (tab: String, group: String) {
        let stops = [("clipboard", group), ("snippets", group)] + groups.map { ("ai", $0) }
        let here = stops.firstIndex { name, section in name == tab && (name != "ai" || section == group) } ?? 0
        let next = stops[((here + delta) % stops.count + stops.count) % stops.count]
        return (next.0, next.1)
    }

    /// Every word of the query must appear, in any order, case ignored; type and time filters
    /// (`image:`, `>1h ago`, `today`...) narrow it further. Grammar: SearchQuery.
    static func filter(_ rows: [Row], query: String, now: Date = Date(), calendar: Calendar = .current) -> [Row] {
        let parsed = SearchQuery.parse(query, now: now, calendar: calendar)
        guard !parsed.isEmpty else { return rows }
        return rows.filter(parsed.matches)
    }

    static func oneLine(_ text: String, max: Int = 140) -> String {
        let flat = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ⏎ ")
        return flat.count > max ? String(flat.prefix(max)) + "…" : flat
    }

    /// One `--list` line. A tab or line break inside a field would read as another column or row,
    /// and an escape code in copied text would be obeyed by the terminal: all become spaces.
    static func listLine(_ fields: [String]) -> String {
        fields.map { $0.split(omittingEmptySubsequences: false, whereSeparator: { $0.unicodeScalars.contains { $0.properties.generalCategory == .control } || $0.isNewline })
            .joined(separator: " ") }
            .joined(separator: "\t")
    }

    static func short(_ ts: String) -> String {
        guard let date = iso.date(from: ts) else { return ts }
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "EEE d MMM HH:mm"
        return f.string(from: date)
    }

    /// What several rows become on the clipboard: every file and image as a file, and one
    /// text made of each row's text (or path), joined by the delimiter.
    static func combined(_ payloads: [Payload], delimiter: String) -> (files: [URL], text: String) {
        var files: [URL] = []
        var parts: [String] = []
        for payload in payloads {
            switch payload {
            case .text(let text): parts.append(text)
            case .image, .file, .files: files += payload.urls; parts += payload.urls.map(\.path)
            }
        }
        return (files, parts.joined(separator: delimiter))
    }

    /// The Clipboard tab: copies and (optionally) snippets on one timeline, newest first, a
    /// snippet placed by when it was last used or edited. Skills, commands and the rest join only
    /// a search, after the timeline, because a thousand of them would bury every copy.
    static func unified(history: [Row], snippets: [Row], ai: [Row], query: String,
                        includeSnippets: Bool, includeAI: Bool) -> [Row] {
        var timeline = history
        if includeSnippets {
            timeline = (history + snippets).enumerated().sorted { a, b in
                let da = a.element.date ?? .distantPast, db = b.element.date ?? .distantPast
                return da != db ? da > db : a.offset < b.offset
            }.map(\.element)
        }
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        var rows = filter(timeline, query: query)
        if includeAI && searching { rows += filter(ai, query: query) }
        return rows
    }

    /// The rows between two ids, inclusive, in list order: what Shift selects.
    static func range(in rows: [Row], from anchor: String, to target: String) -> [String] {
        guard let a = rows.firstIndex(where: { $0.id == anchor }), let b = rows.firstIndex(where: { $0.id == target }) else { return [target] }
        return rows[min(a, b)...max(a, b)].map(\.id)
    }

    /// A pinned name from the first line of a text, for a snippet pinned without one.
    static func defaultName(for text: String) -> String {
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = first.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "Snippet" : String(trimmed.prefix(48))
    }

    /// A file name safe to keep under the pinned folder: no path separators, not hidden.
    static func safeName(_ name: String) -> String? {
        let last = (name as NSString).lastPathComponent
        guard !last.isEmpty, last != ".", last != "..", !last.hasPrefix(".") else { return nil }
        return last
    }
}

// ----------------------------------------------------------------------------- stores (effects)

enum HistoryRows {
    static func load(_ store: HistoryStore = HistoryStore(), now: Date = Date()) -> [Row] {
        Rules.historyRows(store.entries(), now: now, images: store.images)
    }
}

struct PinnedStore {
    var url: URL = CFG.pinned
    var filesRoot: URL = CFG.pinnedFiles

    func load() -> [PinnedItem] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([PinnedItem].self, from: data)) ?? []
    }

    func save(_ items: [PinnedItem]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try Private.write(try encoder.encode(items), to: url)
    }

    static func newID() -> String { String(UUID().uuidString.prefix(8)).lowercased() }
    static func stamp() -> String { Rules.iso.string(from: Date()) }

    @discardableResult
    func pinText(_ text: String, name: String? = nil) throws -> PinnedItem {
        var items = load()
        let clean = name?.trimmingCharacters(in: .whitespaces) ?? ""
        let item = PinnedItem(id: Self.newID(), name: clean.isEmpty ? Rules.defaultName(for: text) : clean,
                              kind: "text", text: text, file: nil, added: Self.stamp())
        items.insert(item, at: 0)
        try save(items)
        return item
    }

    /// Copies a file or a whole folder into the pinned store, so the original can move or go.
    @discardableResult
    func pinFile(_ source: URL, name: String? = nil) throws -> PinnedItem {
        guard let leaf = Rules.safeName(source.lastPathComponent) else {
            throw NSError(domain: "clip-af", code: 1, userInfo: [NSLocalizedDescriptionKey: "cannot pin \(source.path): not a usable file name"])
        }
        let id = Self.newID()
        let folder = filesRoot.appendingPathComponent(id)
        try Private.directory(filesRoot)
        try Private.directory(folder)
        try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(leaf))
        var items = load()
        let clean = name?.trimmingCharacters(in: .whitespaces) ?? ""
        let item = PinnedItem(id: id, name: clean.isEmpty ? leaf : clean, kind: "file", text: nil, file: "\(id)/\(leaf)", added: Self.stamp())
        items.insert(item, at: 0)
        try save(items)
        return item
    }

    func update(id: String, name: String? = nil, text: String? = nil) throws {
        var items = load()
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { items[i].name = name }
        if let text, items[i].kind == "text" { items[i].text = text }
        items[i].updated = Self.stamp()
        try save(items)
    }

    /// A snippet was pasted or copied: it moves to the top of the Clipboard timeline.
    func markUsed(id: String) throws {
        var items = load()
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].used = Self.stamp()
        try save(items)
    }

    func unpin(id: String) throws {
        var items = load()
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let gone = items.remove(at: i)
        if gone.kind == "file" { try? FileManager.default.removeItem(at: filesRoot.appendingPathComponent(gone.id)) }
        try save(items)
    }
}

// ----------------------------------------------------------------------------- import

/// Raycast's own "Export Snippets" command writes a JSON array of {name, text, keyword?}.
struct RaycastSnippet: Codable {
    var name: String
    var text: String
    var keyword: String?
}

extension PinnedStore {
    /// Adds every snippet not already pinned under the same name with the same text.
    /// Returns (added, skipped). Run it twice and the second run adds nothing.
    func importRaycast(_ data: Data) throws -> (added: Int, skipped: Int) {
        let snippets = try JSONDecoder().decode([RaycastSnippet].self, from: data)
        var items = load()
        var added = 0, skipped = 0
        for snippet in snippets {
            let name = snippet.keyword.map { $0.isEmpty ? snippet.name : "\(snippet.name)  \($0)" } ?? snippet.name
            if items.contains(where: { $0.kind == "text" && $0.text == snippet.text && $0.name == name }) {
                skipped += 1
            } else {
                items.append(PinnedItem(id: Self.newID(), name: name, kind: "text", text: snippet.text, file: nil, added: Self.stamp()))
                added += 1
            }
        }
        try save(items)
        return (added, skipped)
    }
}
