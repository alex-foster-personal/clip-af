import AppKit
import SwiftUI

let usage = """
clip-af, a clipboard manager for macOS.

  clip-af                               run it: the recorder and the global hotkeys
  clip-af --show clipboard|snippets|ai|settings|hide    drive the running app
  clip-af --list clipboard|snippets|ai [--search WORDS]  rows as id<TAB>title<TAB>subtitle
  clip-af --copy ID [ID ...]            put rows on the clipboard, several joined by the delimiter
  clip-af --pause | --resume            stop or restart recording
  clip-af --clear-history               delete every recorded copy (snippets stay)
  clip-af --pin-text TEXT [--name N]    clip-af --pin-file PATH [--name N]    clip-af --unpin ID
  clip-af --import-raycast FILE         add snippets from a Raycast "Export Snippets" JSON file
  clip-af --config get | set KEY VALUE  keys: clipboard, snippets, copySelection, delimiter, expanded,
                                        unifiedSnippets, unifiedAI, paused, projectsDir, scriptDirs
  clip-af --selftest                    checks against temporary folders; exit 0 or 1
  clip-af --screenshots DIR             one PNG per tab and state, drawn from made-up rows
"""

let showNote = Notification.Name("\(CFG.bundleID).show")

/// Kept at file scope: NSApplication holds its delegate weakly.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller = PanelController()

    private var retry: Timer?
    private var watch: Timer?
    private var tidy: Timer?
    private var recorder: Recorder?

    /// A hotkey another app holds is tried again every 20 s, so it is taken over once it is free.
    func retryWhileTaken(_ failed: [String]) {
        retry?.invalidate()
        retry = nil
        guard !failed.isEmpty else { return }
        retry = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, Hotkeys.apply(self.controller.model.config).isEmpty else { return }
                logLine("[OK] hotkeys registered after another app let go")
                self.retry?.invalidate()
                self.retry = nil
            }
        }
    }

    private func prune() {
        do { try HistoryStore().prune() } catch { logLine("[ERROR] pruning history: \(error.localizedDescription)") }
    }

    private func record() {
        guard let recorder else { return }
        do {
            let paused = controller.model.config.paused || Config.load().paused
            guard try recorder.poll(paused: paused) != nil else { return }
            if controller.panel.isVisible { controller.model.reload() }
        } catch {
            logLine("[ERROR] recording: \(error.localizedDescription)")
            controller.model.notice = .init(text: "Could not record a copy: \(error.localizedDescription)")
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = EditMenu.make()
        do { try Private.directory(CFG.root) } catch { logLine("[ERROR] data folder: \(error.localizedDescription)") }
        prune()
        controller.build()
        recorder = Recorder(pasteboard: .general, store: HistoryStore())
        watch = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.record() }
        }
        tidy = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.prune() }
        }
        Hotkeys.onPress = { [weak self] slot in
            guard let tab = slot.tab else { self?.controller.model.copySelection(); return }
            self?.controller.toggle(tab)
        }
        controller.model.applyConfig = { [weak self] config in
            let failed = Hotkeys.apply(config)
            if !failed.isEmpty { logLine("[ERROR] hotkey(s) already taken by another app: \(failed.joined(separator: ", ")); retrying every 20 s") }
            self?.retryWhileTaken(failed)
            return failed
        }
        let config = controller.model.config
        let failed = Hotkeys.apply(config)
        logLine("\(Paste.canPressKeys ? "[OK]" : "[WARN]") accessibility trusted=\(Paste.canPressKeys) (without it Return only copies)")
        // Untrusted: ask macOS now, which lists the app under Accessibility.
        if !Paste.canPressKeys { Paste.askForKeys() }
        logLine(failed.isEmpty ? "[OK] running; hotkeys \(HotkeySlot.allCases.map { config[$0].label }.joined(separator: ", "))"
                               : "[ERROR] hotkey(s) already taken by another app: \(failed.joined(separator: ", ")); retrying every 20 s")
        retryWhileTaken(failed)
        // Any local process can post this, so it only shows, hides and re-reads the settings.
        DistributedNotificationCenter.default().addObserver(forName: showNote, object: nil, queue: .main) { [weak self] note in
            let what = note.object as? String ?? ""
            Task { @MainActor in
                guard let c = self?.controller else { return }
                if what == "hide" { c.hide() }
                else if what == "config" { c.model.reloadConfig(); logLine("[OK] settings re-read") }
                else if what == "settings" { c.show(c.model.tab); c.model.showSettings = true }
                else { c.show(Tab.named(what) ?? .clipboard) }
            }
        }
    }
}

func fail(_ message: String, _ code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("[ERROR] \(message)\n".utf8))
    exit(code)
}

/// The running app, other than this process.
func runningApp() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: CFG.bundleID)
        .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
}

/// Saves the settings and tells a running app to re-read them.
func apply(_ config: Config) {
    do { try config.save() } catch { fail("\(error.localizedDescription)") }
    DistributedNotificationCenter.default().postNotificationName(showNote, object: "config", userInfo: nil, deliverImmediately: true)
    Thread.sleep(forTimeInterval: 0.3)
}

let cli = Invocation(CommandLine.arguments)
let store = PinnedStore()

func allRows(includingAI: Bool) -> [Row] {
    HistoryRows.load() + Rules.pinnedRows(store.load()) + (includingAI ? AISources.all(AIPaths.from(Config.load())) : [])
}

if cli.command == "--help" || cli.command == "-h" {
    print(usage)
    exit(0)
} else if cli.command == "--selftest" {
    exit(MainActor.assumeIsolated { SelfTest.run() })
} else if cli.command == "--screenshots", let dir = cli.operand {
    MainActor.assumeIsolated { Screenshots.run(into: URL(fileURLWithPath: (dir as NSString).expandingTildeInPath)) }
    exit(0)
} else if cli.command == "--list", let which = cli.operand {
    guard let tab = Tab.named(which) else { fail("--list clipboard|snippets|ai", 64) }
    let config = Config.load()
    let rows: [Row]
    switch tab {
    case .clipboard:
        let search = cli.option("--search") ?? ""
        let ai = search.isEmpty || !config.unifiedAI ? [] : AISources.all(AIPaths.from(config))
        rows = Rules.unified(history: HistoryRows.load(), snippets: Rules.pinnedRows(store.load()), ai: ai,
                             query: search, includeSnippets: config.unifiedSnippets, includeAI: config.unifiedAI)
    case .snippets: rows = Rules.filter(Rules.pinnedRows(store.load()), query: cli.option("--search") ?? "")
    case .ai: rows = Rules.filter(AISources.all(AIPaths.from(config)), query: cli.option("--search") ?? "")
    }
    for row in rows {
        // AI rows add their section, the tools that have them, and global or the project.
        let extra = tab == .ai ? [row.group ?? "", row.harnesses.joined(separator: ","), row.scope ?? "global"] : []
        print(Rules.listLine([row.pinnedID ?? row.id, row.title, row.subtitle] + extra))
    }
    exit(0)
} else if cli.command == "--pause" || cli.command == "--resume" {
    var config = Config.load()
    config.paused = cli.command == "--pause"
    apply(config)
    print(config.paused ? "[OK] recording paused" : "[OK] recording resumed")
    exit(0)
} else if cli.command == "--clear-history" {
    do { try HistoryStore().clear() } catch { fail("\(error.localizedDescription)") }
    print("[OK] history cleared; snippets kept")
    exit(0)
} else if cli.command == "--pin-text", let text = cli.operand {
    do { print(try store.pinText(text, name: cli.option("--name")).id); exit(0) } catch { fail("\(error.localizedDescription)") }
} else if cli.command == "--pin-file", let path = cli.operand {
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    do { print(try store.pinFile(url, name: cli.option("--name")).id); exit(0) } catch { fail("\(error.localizedDescription)") }
} else if cli.command == "--unpin", let id = cli.operand {
    guard store.load().contains(where: { $0.id == id }) else { fail("no snippet \(id)") }
    do { try store.unpin(id: id); exit(0) } catch { fail("\(error.localizedDescription)") }
} else if cli.command == "--import-raycast", let path = cli.operand {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: (path as NSString).expandingTildeInPath)) else { fail("cannot read \(path)") }
    do {
        let result = try store.importRaycast(data)
        print("[OK] imported \(result.added) snippet(s), skipped \(result.skipped) already there")
        exit(0)
    } catch { fail("not a Raycast snippets export: \(error.localizedDescription)") }
} else if cli.command == "--copy" {
    let ids = cli.operands.prefix { !$0.hasPrefix("--") }
    guard !ids.isEmpty else { fail("--copy ID [ID ...]", 64) }
    let rows = allRows(includingAI: ids.contains { $0.contains(":") })
    let chosen = ids.map { id in rows.first { $0.id == id || $0.pinnedID == id } }
    if let missing = zip(ids, chosen).first(where: { _, row in row == nil }) { fail("no row \(missing.0)") }
    let payloads = chosen.compactMap { $0?.payload }
    if let gone = payloads.flatMap(\.urls).first(where: { !FileManager.default.fileExists(atPath: $0.path) }) {
        fail("the file is no longer there: \(gone.path)")
    }
    Paste.copy(payloads, delimiter: Config.load().delimiter)
    print("[OK] copied \(chosen.compactMap { $0?.title }.joined(separator: " + "))")
    exit(0)
} else if cli.command == "--config", let verb = cli.operand {
    var config = Config.load()
    if verb == "get" {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        print(String(decoding: (try? encoder.encode(config)) ?? Data(), as: UTF8.self))
        print(HotkeySlot.allCases.map { "\($0.rawValue) = \(config[$0].label)" }.joined(separator: "   "))
        exit(0)
    }
    guard verb == "set", cli.operands.count == 3 else { fail("--config get | set KEY VALUE", 64) }
    let (key, raw) = (cli.operands[1], cli.operands[2])
    do { try config.set(key, to: raw) } catch { fail("\(error.localizedDescription)", 64) }
    apply(config)
    print("[OK] \(key) set")
    exit(0)
} else if cli.command == "--show", let tab = cli.operand {
    guard Tab.named(tab) != nil || tab == "hide" || tab == "settings" else { fail("--show clipboard|snippets|ai|settings|hide", 64) }
    guard !runningApp().isEmpty else { fail("clip-af is not running; nothing to show") }
    DistributedNotificationCenter.default().postNotificationName(showNote, object: tab, userInfo: nil, deliverImmediately: true)
    Thread.sleep(forTimeInterval: 0.3)
    exit(0)
} else if cli.command.hasPrefix("--") {
    fail("unknown or incomplete option \(cli.command)\n\(usage)", 64)
}

// Two copies would record everything twice.
if !runningApp().isEmpty { fail("clip-af is already running") }

let delegate = MainActor.assumeIsolated { AppDelegate() }
MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    app.run()
}
