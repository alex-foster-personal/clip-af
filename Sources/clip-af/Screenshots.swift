import AppKit

/// `--screenshots DIR`: the panel drawn from made-up rows. The window is never put on screen,
/// the recorder and hotkeys are not started, and the data folder is a temporary one.
@MainActor
enum Screenshots {
    static func run(into dir: URL) {
        // A plain path, because the AI tab's preview shows it. An existing folder is an error, never overwritten.
        let temp = URL(fileURLWithPath: "/tmp/clip-af-example")
        CFG.root = temp.appendingPathComponent("data")
        do {
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        } catch {
            fail("screenshots: cannot make \(temp.path): \(error.localizedDescription)")
        }
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            NSApplication.shared.setActivationPolicy(.prohibited)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            let skill = temp.appendingPathComponent("skills/release-notes")
            let script = skill.appendingPathComponent("scripts/collect.py")
            try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
            let skillFile = skill.appendingPathComponent("SKILL.md")
            try "---\nname: release-notes\ndescription: Draft release notes for the Example Widget project.\n---\n\n# release-notes\n\nWrite **short** notes a user can act on.\n\n## Steps\n\n1. Collect the merged changes.\n2. Group them by kind.\n   - new\n   - fixed\n3. Link each one.\n\n```bash\npython3 scripts/collect.py --since v1.0\n```\n\n> Leave internal refactors out.\n"
                .write(to: skillFile, atomically: true, encoding: .utf8)
            try "#!/usr/bin/env python3\n\"\"\"Collect change titles.\"\"\"\nimport sys  # stdlib only\n\n\ndef titles(lines: list, limit: int = 20) -> list:\n    return [line.strip() for line in lines if line.strip()][:limit]\n\n\nprint(\"\\n\".join(titles(sys.stdin.readlines())))\n"
                .write(to: script, atomically: true, encoding: .utf8)

            let now = Date()
            func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
            func copied(_ id: String, _ title: String, _ label: String, _ minutes: Double, _ payload: Payload) -> Row {
                Row(id: id, title: title, subtitle: "\(label)  \(Rules.short(Rules.iso.string(from: ago(minutes))))", payload: payload,
                    pinnedID: nil, date: ago(minutes))
            }
            let history = [
                copied("demo1", "https://example.com/widgets/changelog", "Link", 2, .text("https://example.com/widgets/changelog")),
                copied("demo2", "Meet Example Person at the north door, 555-0100.", "Text", 9, .text("Meet Example Person at the north door, 555-0100.")),
                copied("demo3", "widget-mockup.png", "File", 41, .file(URL(fileURLWithPath: "/tmp/example/widget-mockup.png"))),
                copied("demo5", "https://example.com/recipe-site/plan", "Link", 48, .text("https://example.com/recipe-site/plan")),
                copied("demo6", "npm test -- fractions", "Text", 55, .text("npm test -- fractions")),
                copied("demo4", "SELECT name FROM widgets ⏎ WHERE colour = 'teal';", "Text", 75, .text("SELECT name FROM widgets\nWHERE colour = 'teal';")),
                copied("demo7", "https://example.com/photo-album/issues/12", "Link", 83, .text("https://example.com/photo-album/issues/12")),
                copied("demo8", "chess-game: castling is still allowed after the king moves", "Text", 96, .text("chess-game: castling is still allowed after the king moves")),
                copied("demo9", "https://example.com/chess-game/rules", "Link", 60 * 26, .text("https://example.com/chess-game/rules")),
                copied("demo10", "Bake at 180 for 25 minutes, then rest it for 10.", "Text", 60 * 27, .text("Bake at 180 for 25 minutes, then rest it for 10.")),
            ]
            let snippets = [
                Row(id: "p:1", title: "Sign-off", subtitle: "Thanks, ⏎ Example Person", payload: .text("Thanks,\nExample Person"), pinnedID: "1", date: ago(20)),
                Row(id: "p:2", title: "Support address", subtitle: "help@example.com", payload: .text("help@example.com"), pinnedID: "2", date: ago(90)),
            ]
            func ai(_ id: String, _ title: String, _ subtitle: String, _ group: String, _ harnesses: [String] = ["Claude"], source: URL? = nil) -> Row {
                Row(id: id, title: title, subtitle: subtitle, payload: source.map(Payload.file) ?? .text(title), pinnedID: nil,
                    group: group, source: source, harnesses: harnesses)
            }
            let aiRows = [
                ai("s:release-notes", "release-notes", "Draft release notes for the Example Widget project.", "Skills", ["Claude", "Codex"], source: skillFile),
                ai("s:tidy-imports", "tidy-imports", "Sort and prune imports", "Skills"),
                ai("c:changelog", "/changelog", "Summarise what changed", "Commands"),
                ai("m:docs-search", "docs-search", "https://mcp.example.com/docs", "MCP"),
                ai("x:tidy", "tidy-downloads", "~/.local/bin/tidy-downloads", "Scripts", []),
            ]

            let c = PanelController()
            c.pinnedOpen = true
            c.model.frozen = true
            c.build()
            c.panel.setFrame(CGRect(origin: .zero, size: PanelController.size), display: false)

            func fill(_ tab: Tab) {
                c.model.open(tab)
                c.model.clipboardRows = history
                c.model.snippetRows = snippets
                c.model.aiRows = aiRows
                c.model.selectFirst()
            }
            func shot(_ name: String, after wait: TimeInterval = 0.8) throws {
                RunLoop.current.run(until: Date().addingTimeInterval(wait))   // let the views and previews settle
                guard let view = c.panel.contentView else { throw CocoaError(.fileWriteUnknown) }
                view.layoutSubtreeIfNeeded()
                guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileWriteUnknown) }
                view.cacheDisplay(in: view.bounds, to: image)
                guard let png = image.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
                let url = dir.appendingPathComponent("\(name).png")
                try png.write(to: url)
                print("[OK] \(url.path)")
            }

            for tab in Tab.allCases { fill(tab); try shot(tab.rawValue) }
            fill(.clipboard)
            c.model.move(2, extend: true)
            try shot("several")
            c.model.showSettings = true
            try shot("settings")
            fill(.clipboard)
            let query = "link: today"
            for count in 1...query.count {
                c.model.query = String(query.prefix(count))
                try shot("search-\(count)", after: 0.3)
            }
            c.model.move(1, extend: true)
            try shot("search-two", after: 0.3)
            c.model.move(1, extend: true)
            try shot("search-three", after: 0.3)
            fill(.clipboard)
            c.model.togglePaused()
            try shot("paused")
            c.model.togglePaused()
            fill(.snippets)
            c.model.editing = Draft(pinnedID: nil, name: "Sign-off", text: "Thanks,\nExample Person")
            try shot("editor")
            c.model.editing = nil
            c.model.notice = .init(text: "Saved: Sign-off", good: true)
            try shot("saved")
            fill(.ai)
            c.model.previewFile = script
            try shot("ai-code")
            c.model.previewFile = nil
            c.model.beginEdit()
            try shot("ai-edit")
            c.model.cancelEdit()
        } catch {
            fail("screenshots: \(error)")
        }
    }
}
