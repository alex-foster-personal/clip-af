import Foundation

/// Where the AI tab looks. Everything is under `home` except what the settings add.
struct AIPaths {
    var home: URL
    /// A folder of project checkouts whose own .claude / .agents folders are listed too. Nil: none.
    var projectsDir: URL?
    var scriptDirs: [URL]

    static func from(_ config: Config, home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> AIPaths {
        func expand(_ path: String) -> URL {
            path.hasPrefix("~/") ? home.appendingPathComponent(String(path.dropFirst(2))) : URL(fileURLWithPath: path)
        }
        return AIPaths(home: home, projectsDir: config.projectsDir.isEmpty ? nil : expand(config.projectsDir),
                       scriptDirs: config.scriptDirs.map(expand))
    }

    func at(_ relative: String) -> URL { home.appendingPathComponent(relative) }
}

/// Skills, agents, commands, workflows, MCP servers and scripts, read from where the tools
/// already keep them. Nothing is copied. Read off the main thread, on demand.
enum AISources {
    static let groups = ["Skills", "Agents", "Commands", "Workflows", "MCP", "Scripts"]

    /// Checkouts directly under the projects folder. A git worktree has a .git FILE and repeats
    /// its main checkout, so only folders whose .git is a directory are read.
    static func projects(root: URL?) -> [URL] {
        guard let root else { return [] }
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted().compactMap { name in
            guard !name.hasPrefix(".") else { return nil }
            let dir = root.appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.appendingPathComponent(".git").path, isDirectory: &isDir), isDir.boolValue else { return nil }
            return dir
        }
    }

    /// The `description` from a file's frontmatter (markdown) or top level (toml), reading only its head.
    static func describe(_ url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
        for line in head.split(separator: "\n", omittingEmptySubsequences: false).prefix(40) {
            let t = line.trimmingCharacters(in: .whitespaces)
            for prefix in ["description:", "description ="] where t.hasPrefix(prefix) {
                let value = t.dropFirst(prefix.count).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                return Rules.oneLine(value, max: 200)
            }
        }
        return ""
    }

    /// Rows keyed by name (and project), so one thing installed for two agents is one row.
    private static func merged(_ rows: [Row]) -> [Row] {
        var order: [String] = []
        var byKey: [String: Row] = [:]
        for row in rows {
            if var have = byKey[row.id] {
                have.harnesses = Array(Set(have.harnesses + row.harnesses)).sorted()
                if have.subtitle.isEmpty { have.subtitle = row.subtitle }
                byKey[row.id] = have
            } else {
                order.append(row.id); byKey[row.id] = row
            }
        }
        return order.compactMap { byKey[$0] }.sorted { ($0.scope ?? "", $0.title.lowercased()) < ($1.scope ?? "", $1.title.lowercased()) }
    }

    private static func skills(in dir: URL, harness: String, scope: String?) -> [Row] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
        return names.compactMap { name in
            let file = dir.appendingPathComponent(name).appendingPathComponent("SKILL.md")
            guard !name.hasPrefix("."), FileManager.default.fileExists(atPath: file.path) else { return nil }
            return Row(id: "s:" + (scope.map { $0 + "/" } ?? "") + name, title: name, subtitle: describe(file), payload: .file(file),
                       pinnedID: nil, group: "Skills", source: file, harnesses: [harness], scope: scope)
        }
    }

    static func skills(_ paths: AIPaths) -> [Row] {
        var rows = skills(in: paths.at(".claude/skills"), harness: "Claude", scope: nil)
        rows += skills(in: paths.at(".codex/skills"), harness: "Codex", scope: nil)
        rows += skills(in: paths.at(".agents/skills"), harness: "Agents", scope: nil)
        for project in projects(root: paths.projectsDir) {
            let scope = project.lastPathComponent
            rows += skills(in: project.appendingPathComponent(".claude/skills"), harness: "Claude", scope: scope)
            rows += skills(in: project.appendingPathComponent(".agents/skills"), harness: "Agents", scope: scope)
        }
        return merged(rows)
    }

    /// Files in a folder (recursively), as rows of one group.
    private static func files(in dir: URL, ext: Set<String>, group: String, prefix: String, harness: String, scope: String?,
                              slash: Bool = false) -> [Row] {
        guard let walker = FileManager.default.enumerator(atPath: dir.path) else { return [] }
        var rows: [Row] = []
        // Relative paths from the enumerator: a temp or symlinked folder reports two spellings of one path.
        for case let name as String in walker where ext.contains((name as NSString).pathExtension.lowercased()) {
            let url = dir.appendingPathComponent(name)
            let rel = (name as NSString).deletingPathExtension.replacingOccurrences(of: "/", with: ":")
            let title = slash ? "/" + rel : rel
            rows.append(Row(id: prefix + (scope.map { $0 + "/" } ?? "") + rel, title: title, subtitle: describe(url),
                            payload: .text(title), pinnedID: nil, group: group, source: url, harnesses: [harness], scope: scope))
        }
        return rows
    }

    static func agents(_ paths: AIPaths) -> [Row] {
        var rows = files(in: paths.at(".claude/agents"), ext: ["md"], group: "Agents", prefix: "a:", harness: "Claude", scope: nil)
        rows += files(in: paths.at(".codex/agents"), ext: ["toml"], group: "Agents", prefix: "a:", harness: "Codex", scope: nil)
        for project in projects(root: paths.projectsDir) {
            rows += files(in: project.appendingPathComponent(".claude/agents"), ext: ["md"], group: "Agents", prefix: "a:",
                          harness: "Claude", scope: project.lastPathComponent)
        }
        return merged(rows)
    }

    static func commands(_ paths: AIPaths) -> [Row] {
        var rows = files(in: paths.at(".claude/commands"), ext: ["md"], group: "Commands", prefix: "c:", harness: "Claude", scope: nil, slash: true)
        for project in projects(root: paths.projectsDir) {
            rows += files(in: project.appendingPathComponent(".claude/commands"), ext: ["md"], group: "Commands", prefix: "c:",
                          harness: "Claude", scope: project.lastPathComponent, slash: true)
        }
        return merged(rows)
    }

    static func workflows(_ paths: AIPaths) -> [Row] {
        let ext: Set<String> = ["js", "mjs", "ts", "md"]
        var rows = files(in: paths.at(".claude/workflows"), ext: ext, group: "Workflows", prefix: "w:", harness: "Claude", scope: nil)
        for project in projects(root: paths.projectsDir) {
            rows += files(in: project.appendingPathComponent(".claude/workflows"), ext: ext, group: "Workflows", prefix: "w:",
                          harness: "Claude", scope: project.lastPathComponent)
        }
        return merged(rows)
    }

    /// What a server is, without the parts that carry secrets: a URL's host and path, or the
    /// command's name. Arguments, query strings and user names are never shown.
    static func describeServer(url: String?, command: String?) -> String {
        if let url, var parts = URLComponents(string: url) {
            parts.user = nil; parts.password = nil; parts.query = nil; parts.fragment = nil
            return parts.string ?? ""
        }
        return command ?? ""
    }

    /// MCP servers configured for Claude Code (~/.claude.json) and Codex (~/.codex/config.toml).
    static func mcp(_ paths: AIPaths) -> [Row] {
        var rows: [Row] = []
        if let data = try? Data(contentsOf: paths.at(".claude.json")),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let servers = root["mcpServers"] as? [String: Any] {
            for name in servers.keys.sorted() {
                let spec = servers[name] as? [String: Any] ?? [:]
                let how = describeServer(url: spec["url"] as? String, command: spec["command"] as? String)
                rows.append(Row(id: "m:" + name, title: name, subtitle: Rules.oneLine(how, max: 200), payload: .text(name), pinnedID: nil,
                                group: "MCP", harnesses: ["Claude"]))
            }
        }
        if let toml = try? String(contentsOf: paths.at(".codex/config.toml"), encoding: .utf8) {
            for line in toml.split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                guard t.hasPrefix("[mcp_servers."), t.hasSuffix("]") else { continue }
                let name = String(t.dropFirst("[mcp_servers.".count).dropLast()).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                guard !name.contains(".") else { continue }   // [mcp_servers.x.env] and friends
                rows.append(Row(id: "m:" + name, title: name, subtitle: "", payload: .text(name), pinnedID: nil, group: "MCP", harnesses: ["Codex"]))
            }
        }
        return merged(rows)
    }

    /// Executable files directly in the script folders.
    static func scripts(_ paths: AIPaths) -> [Row] {
        var rows: [Row] = []
        for dir in paths.scriptDirs {
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() where !name.hasPrefix(".") {
                let url = dir.appendingPathComponent(name)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue,
                      FileManager.default.isExecutableFile(atPath: url.path) else { continue }
                rows.append(Row(id: "x:" + url.path, title: name, subtitle: url.path, payload: .text(url.path), pinnedID: nil,
                                group: "Scripts", source: url))
            }
        }
        return rows
    }

    static func all(_ paths: AIPaths) -> [Row] {
        skills(paths) + agents(paths) + commands(paths) + workflows(paths) + mcp(paths) + scripts(paths)
    }
}
