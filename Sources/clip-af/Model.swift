import AppKit
import SwiftUI

enum Tab: String, CaseIterable {
    case clipboard, snippets, ai

    /// Names a script may use, including the ones from before the tabs were renamed.
    static func named(_ raw: String) -> Tab? {
        switch raw {
        case "clipboard", "history": return .clipboard
        case "snippets", "pinned": return .snippets
        case "ai": return .ai
        default: return nil
        }
    }
}

/// Everything the panel shows. Rows load off the main thread, so opening the panel never
/// waits on a month of history or on the skill index.
@MainActor
final class ClipModel: ObservableObject {
    @Published var tab: Tab = .clipboard
    @Published var query = ""
    /// The rows selected, in the order they sit in the list. The last one clicked or moved
    /// to is `cursor`; Shift extends from `anchor`.
    @Published var selection: [String] = []
    @Published var clipboardRows: [Row] = []
    @Published var snippetRows: [Row] = []
    @Published var aiRows: [Row] = []
    @Published var aiGroup = "Skills"
    @Published var editing: Draft? = Draft.load()   // unfinished typing survives a hide or a restart
    @Published var notice: Notice?
    @Published var showSettings = false
    @Published var recording: HotkeySlot?   // which hotkey the settings pane is waiting to hear
    @Published var config = Config.load()
    @Published var previewFile: URL?        // the skill file tab shown in the preview; nil is its SKILL.md
    @Published var focusSearch = 0          // bumped to pull focus back to the search field
    @Published var focusTitle = 0           // bumped to put focus in the editor's name field
    @Published var focusBody = 0            // bumped to put focus in the editor's text

    struct Notice: Equatable {
        var text: String
        var good = false
    }

    private var anchor: String?
    @Published private(set) var cursor: String? {
        didSet { if cursor != oldValue { previewFile = nil } }   // another row starts on its own main file
    }
    private var aiLoadedAt: Date?
    @Published private(set) var aiLoading = false
    /// The newest copy last seen. A new one moves the Clipboard selection to the top; otherwise
    /// the selection stays where it was, so several things can be pasted one after another.
    private var lastTop: String?
    let pinned = PinnedStore()
    let history = HistoryStore()
    var close: () -> Void = {}
    var reopen: () -> Void = {}   // the panel back up on Clipboard
    var comeBack: () -> Void = {}   // the panel back up as it was: same tab, search and selection
    var applyConfig: (Config) -> [String] = { _ in [] }   // re-registers hotkeys; returns the ones refused
    var resize: (Bool) -> Void = { _ in }
    /// Set by `--screenshots`: rows are fixtures and must not be replaced by the real stores.
    var frozen = false

    var rows: [Row] {
        switch tab {
        case .clipboard: return Rules.unified(history: clipboardRows, snippets: snippetRows, ai: aiRows, query: query,
                                              includeSnippets: config.unifiedSnippets, includeAI: config.unifiedAI)
        case .snippets: return Rules.filter(snippetRows, query: query)
        case .ai: return Rules.filter(aiRows.filter { $0.group == aiGroup }, query: query)
        }
    }

    var selectedRows: [Row] {
        let list = rows
        let chosen = list.filter { selection.contains($0.id) }
        return chosen.isEmpty ? Array(list.prefix(1)) : chosen
    }

    /// A draft waits on its own tab, so it never blocks a paste from the Clipboard tab.
    /// The editor shows on the tab the edit belongs to: Snippets for a snippet, the AI tab for a file.
    var isEditing: Bool { editing.map { ($0.tab ?? Tab.snippets.rawValue) == tab.rawValue } ?? false }

    /// The row the preview shows: the one the cursor is on.
    var current: Row? { rows.first { $0.id == cursor } ?? selectedRows.last }

    // -------------------------------------------------------------- loading

    func reload() {
        guard !frozen else { return }
        let store = pinned, past = history
        Task.detached(priority: .userInitiated) {
            let copies = HistoryRows.load(past)
            let pins = Rules.pinnedRows(store.load())
            await MainActor.run {
                self.clipboardRows = copies
                self.snippetRows = pins
                logLine("[OK] loaded \(copies.count) copies, \(pins.count) snippets; showing \(self.rows.count) on \(self.tab.rawValue), search \(self.query.count) chars")
                let top = copies.first?.id
                if top != self.lastTop {
                    self.lastTop = top
                    if self.tab == .clipboard && self.query.isEmpty { self.selectFirst(); return }
                }
                self.keepSelection()
            }
        }
    }

    /// The AI sources are read when the panel opens and the last read is older than
    /// CFG.aiRefreshSeconds (never at launch), or at once with `force` (the ⟳ button).
    func loadAIIfNeeded(force: Bool = false) {
        guard !frozen, !aiLoading else { return }
        if !force, let at = aiLoadedAt, Date().timeIntervalSince(at) < CFG.aiRefreshSeconds { return }
        aiLoading = true
        let started = Date()
        let paths = AIPaths.from(config)
        Task.detached(priority: .userInitiated) {
            let rows = AISources.all(paths)
            await MainActor.run {
                let first = self.aiLoadedAt == nil
                self.aiRows = rows
                self.aiLoadedAt = Date()
                self.aiLoading = false
                logLine("[OK] read \(rows.count) AI items in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
                if self.tab == .ai { if first { self.selectFirst() } else { self.keepSelection() } }
            }
        }
    }

    /// The ⟳ button: re-read everything now.
    func refresh() {
        loadAIIfNeeded(force: true)
        reload()
        notice = Notice(text: "Refreshed", good: true)
    }

    /// The selection survives a reload or a reopen as long as its rows are still listed.
    func keepSelection() {
        let ids = Set(rows.map(\.id))
        let kept = selection.filter { ids.contains($0) }
        if kept.isEmpty { selectFirst() } else if kept != selection { selection = kept }
    }

    func open(_ tab: Tab) {
        self.tab = tab
        if !query.isEmpty { query = "" }
        notice = nil
        showSettings = false
        recording = nil
        if isEditing { focusBody += 1 } else { focusSearch += 1 }
        keepSelection()
        loadAIIfNeeded()   // the Clipboard search reaches skills too; read once, off the main thread
        reload()
    }

    func setTab(_ new: Tab) {
        tab = new
        if new == .ai { loadAIIfNeeded() }
        selectFirst()
    }

    /// Tab / Shift+Tab: Clipboard, Snippets, then each AI section, then round again.
    func step(_ delta: Int) {
        let next = Rules.nextStop(tab: tab.rawValue, group: aiGroup, delta: delta, groups: AISources.groups)
        aiGroup = next.group
        setTab(Tab(rawValue: next.tab) ?? .clipboard)
    }

    func cycleGroup(_ delta: Int) {
        let groups = AISources.groups
        aiGroup = groups[(groups.firstIndex(of: aiGroup)! + delta + groups.count) % groups.count]
        selectFirst()
    }

    // -------------------------------------------------------------- selection

    func selectFirst() {
        let first = rows.first?.id
        selection = first.map { [$0] } ?? []
        anchor = first
        cursor = first
    }

    func select(_ id: String, extend: Bool) {
        if extend, let anchor {
            selection = Rules.range(in: rows, from: anchor, to: id)
        } else {
            selection = [id]
            anchor = id
        }
        cursor = id
    }

    func move(_ delta: Int, extend: Bool) {
        let list = rows
        guard !list.isEmpty else { return }
        let i = list.firstIndex { $0.id == cursor } ?? 0
        select(list[max(0, min(list.count - 1, i + delta))].id, extend: extend)
    }

    // -------------------------------------------------------------- actions

    /// Return: paste at the cursor and close. Option+Return: paste, then come back as it was.
    /// With several rows selected they go together, joined by the configured delimiter.
    private func markUsed(_ rows: [Row]) {
        let ids = rows.compactMap(\.pinnedID)
        guard !ids.isEmpty else { return }
        ids.forEach { try? pinned.markUsed(id: $0) }
        reload()
    }

    /// History keeps files by reference, so one may have moved or been deleted since.
    private func allPresent(_ rows: [Row]) -> Bool {
        guard let gone = rows.flatMap(\.payload.urls).first(where: { !FileManager.default.fileExists(atPath: $0.path) }) else { return true }
        notice = Notice(text: "The file is no longer there: \(gone.path)")
        return false
    }

    func paste(keepOpen: Bool) {
        let chosen = selectedRows
        guard !chosen.isEmpty, allPresent(chosen) else { return }
        markUsed(chosen)
        Paste.copy(chosen.map(\.payload), delimiter: config.delimiter)
        guard Paste.canPressKeys else {
            Paste.askForKeys()
            notice = Notice(text: "Copied. To paste at the cursor, allow clip-af under Privacy & Security > Accessibility.")
            return
        }
        if keepOpen {
            // Step aside for a moment: while the panel is up it holds the keyboard, so Cmd+V would
            // land in its own search field.
            close()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))   // the app's window takes the keyboard back
                Paste.pressPaste()
                try? await Task.sleep(for: .milliseconds(150))   // and handles the paste before losing it again
                comeBack()
                notice = Notice(text: chosen.count > 1 ? "Pasted \(chosen.count) items" : "Pasted: \(chosen[0].title.prefix(60))", good: true)
            }
        } else {
            close()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { Paste.pressPaste() }
        }
    }

    /// Cmd+Return: put it on the clipboard and close, without pasting.
    func copyOnly() {
        let chosen = selectedRows
        guard !chosen.isEmpty, allPresent(chosen) else { return }
        Paste.copy(chosen.map(\.payload), delimiter: config.delimiter)
        markUsed(chosen)
        notice = Notice(text: chosen.count > 1 ? "Copied \(chosen.count) items to the clipboard" : "Copied to the clipboard", good: true)
        // Say so, then get out of the way: the app underneath gets its focus and cursor back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.notice?.text.hasPrefix("Copied") == true else { return }
            self.close()
        }
    }

    /// The Copy selection button, ⌘⇧C in the panel, ⌃⇧⌘C anywhere.
    /// The panel steps aside first: while it is up it holds the keyboard, so a Cmd+C would land
    /// in the panel's own search field instead of the app. It comes back on Clipboard with the result.
    func copySelection() {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier != Bundle.main.bundleIdentifier else {
            logLine("[WARN] copy selection: no other app in front")
            notice = Notice(text: "No app in front to copy from.")
            return
        }
        let name = app.localizedName ?? "the app in front"
        guard Paste.canPressKeys else {
            Paste.askForKeys()
            logLine("[WARN] copy selection: clip-af is not allowed under Accessibility")
            notice = Notice(text: "Copy selection needs clip-af allowed under Privacy & Security > Accessibility.")
            return
        }
        close()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))   // the app's window takes the keyboard back
            let result = await Self.grabSelection(pid: app.processIdentifier)
            reopen()
            switch result {
            case .accessibility(let text):
                Paste.copy(.text(text))
                selectionCopied(text.count, from: name, how: "accessibility")
            case .copied(let chars):
                selectionCopied(chars, from: name, how: "Cmd+C")
            case .nothing:
                notice = Notice(text: "Nothing selected in \(name), or it would not copy.")
                logLine("[WARN] copy selection: \(name) gave no selection (accessibility empty, Cmd+C changed nothing)")
            }
        }
    }

    enum Grab { case accessibility(String), copied(Int), nothing }

    /// Accessibility first; then a Cmd+C, watching the clipboard for up to 0.6 s.
    static func grabSelection(pid: pid_t) async -> Grab {
        if let text = Selection.accessibilityText(pid: pid) { return .accessibility(text) }
        let before = NSPasteboard.general.changeCount
        Selection.pressCopy()
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(50))
            if NSPasteboard.general.changeCount != before { return .copied(NSPasteboard.general.string(forType: .string)?.count ?? 0) }
        }
        return .nothing
    }

    private func selectionCopied(_ chars: Int, from name: String, how: String) {
        notice = Notice(text: "Copied the selection from \(name)", good: true)
        logLine("[OK] copy selection: \(chars) chars from \(name) via \(how)")
        // The recorder picks it up within half a second; then it is the top row.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.reload() }
    }

    // -------------------------------------------------------------- editing

    /// Cmd+E: edit the current text in place. A clipboard row becomes a new snippet when
    /// saved; a snippet is changed.
    func beginEdit() {
        if let row = current, let file = Rules.editableFile(row, chosen: previewFile) {
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= CFG.textMaxBytes,
                  let text = try? String(contentsOf: file, encoding: .utf8) else {
                notice = Notice(text: "Cannot edit \(file.lastPathComponent): not a readable text file under 1 MB.")
                return
            }
            setDraft(Draft(pinnedID: nil, name: previewFile == nil ? row.title : "\(row.title) / \(file.lastPathComponent)",
                           text: text, file: file.path, tab: tab.rawValue))
            focusBody += 1
            return
        }
        guard let row = current, case .text(let text) = row.payload else {
            notice = Notice(text: "Only text can be edited.")
            return
        }
        setDraft(Draft(pinnedID: row.pinnedID, name: row.pinnedID == nil ? "" : row.title, text: text))
        tab = .snippets
        if row.pinnedID == nil { focusTitle += 1 } else { focusBody += 1 }
    }

    func newSnippet() {
        tab = .snippets
        setDraft(Draft(pinnedID: nil, name: "", text: ""))
        focusTitle += 1
    }

    /// Every keystroke in the editor lands here, so the draft on disk is never behind.
    func setDraft(_ draft: Draft) {
        editing = draft
        draft.save()
    }

    /// Cmd+Return in the editor: save, say so, and go back to the list.
    func saveEdit() {
        guard let draft = editing else { return }
        if let path = draft.file {
            do {
                try Private.writeInPlace(draft.text, to: URL(fileURLWithPath: path))
                editing = nil
                Draft.clear()
                notice = Notice(text: "Saved: \(draft.name)", good: true)
                focusSearch += 1
                loadAIIfNeeded(force: true)
            } catch {
                notice = Notice(text: "Could not save \(path): \(error.localizedDescription)")
            }
            return
        }
        do {
            var name = draft.name
            if let id = draft.pinnedID {
                try pinned.update(id: id, name: draft.name, text: draft.text)
            } else if !draft.text.isEmpty {
                name = try pinned.pinText(draft.text, name: draft.name).name
            } else {
                notice = Notice(text: "Nothing to save: the snippet is empty.")
                return
            }
            editing = nil
            Draft.clear()
            tab = .snippets
            notice = Notice(text: "Saved: \(name)", good: true)
            focusSearch += 1
            reload()
        } catch {
            notice = Notice(text: "Could not save: \(error.localizedDescription)")
        }
    }

    /// Esc in the editor: throw the draft away.
    func cancelEdit() {
        editing = nil
        Draft.clear()
        focusSearch += 1
    }

    /// Cmd+P: keep the selected clipboard rows as snippets.
    func pinSelected() {
        let chosen = selectedRows.filter { $0.pinnedID == nil }
        guard !chosen.isEmpty else { return }
        var count = 0
        for row in chosen {
            switch row.payload {
            case .text(let text): if (try? pinned.pinText(text)) != nil { count += 1 }
            case .image(let url), .file(let url): if (try? pinned.pinFile(url)) != nil { count += 1 }
            case .files(let urls): if urls.allSatisfy({ (try? pinned.pinFile($0)) != nil }) { count += 1 }
            }
        }
        notice = Notice(text: "Saved \(count) to Snippets", good: count == chosen.count)
        reload()
    }

    /// Cmd+Delete: remove the selected snippets, and forget the selected copies.
    func removeSelected() {
        let chosen = selectedRows
        let snippetIDs = chosen.compactMap(\.pinnedID)
        let copyIDs = Set(chosen.filter { $0.pinnedID == nil && $0.group == nil }.map(\.id))
        guard !snippetIDs.isEmpty || !copyIDs.isEmpty else { return }
        do {
            for id in snippetIDs { try pinned.unpin(id: id) }
            if !copyIDs.isEmpty { try history.remove(ids: copyIDs) }
        } catch {
            notice = Notice(text: "Could not remove: \(error.localizedDescription)")
        }
        clipboardRows.removeAll { copyIDs.contains($0.id) }
        keepSelection()
        reload()
    }

    /// Files or folders dragged onto the panel.
    func drop(_ urls: [URL]) {
        var count = 0
        for url in urls where (try? pinned.pinFile(url)) != nil { count += 1 }
        tab = .snippets
        notice = Notice(text: count == urls.count ? "Saved \(count) to Snippets" : "Saved \(count) of \(urls.count); the rest could not be copied",
                        good: count == urls.count)
        reload()
    }

    // -------------------------------------------------------------- settings

    func toggleSettings() {
        showSettings.toggle()
        recording = nil
        if !showSettings { focusSearch += 1 }
    }

    func update(_ change: (inout Config) -> Void) {
        var next = config
        change(&next)
        guard next != config else { return }
        let refused = applyConfig(next)
        guard refused.isEmpty else {
            notice = Notice(text: "\(refused.joined(separator: ", ")) is already used by another app; kept the old hotkey.")
            _ = applyConfig(config)
            return
        }
        config = next
        do {
            try next.save()
            notice = Notice(text: "Settings saved", good: true)
        } catch {
            notice = Notice(text: "Settings not saved: \(error.localizedDescription)")
        }
    }

    func setHotkey(_ hotkey: Hotkey, for slot: HotkeySlot) {
        guard hotkey.isUsable else {
            notice = Notice(text: "A hotkey needs ⌘ or ⌃ plus a letter, digit or symbol.")
            return
        }
        recording = nil
        update { $0[slot] = hotkey }
    }

    func setUnified(snippets: Bool? = nil, ai: Bool? = nil) {
        update {
            if let snippets { $0.unifiedSnippets = snippets }
            if let ai { $0.unifiedAI = ai }
        }
        keepSelection()
    }

    /// The pause switch: while it is on nothing that is copied gets recorded.
    func togglePaused() {
        update { $0.paused.toggle() }
    }

    /// `clip-af --config set` changed the file: pick it up in the running app.
    func reloadConfig() {
        let next = Config.load()
        _ = applyConfig(next)
        config = next
        aiLoadedAt = nil   // the folders the AI tab reads may have changed
        resize(next.expanded)
    }

    func toggleExpanded() {
        update { $0.expanded.toggle() }
        resize(config.expanded)
    }
}
