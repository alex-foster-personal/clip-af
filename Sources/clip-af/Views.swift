import SwiftUI
import UniformTypeIdentifiers

struct PanelView: View {
    @ObservedObject var model: ClipModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            HairDivider()
            if model.showSettings {
                SettingsView(model: model)
            } else {
                if model.tab == .ai { groups; HairDivider() }
                HStack(spacing: 0) {
                    list.frame(width: model.config.expanded ? 440 : 360)
                    Rectangle().fill(Palette.border).frame(width: Metric.hair)
                    Group {
                        if model.isEditing { EditorView(model: model) }
                        else if model.selectedRows.count > 1 { GroupPreview(rows: model.selectedRows, delimiter: model.config.delimiter) }
                        else { PreviewView(row: model.current, chosen: $model.previewFile) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            HairDivider()
            footer
        }
        .background(Palette.bg)
        .clipShape(.rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.borderStrong))
        .panelStyle()
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            Task { await model.drop(urls(from: providers)) }
            return true
        }
        .onChange(of: model.focusSearch) { searchFocused = true }
        .onAppear { searchFocused = true }
    }

    private var placeholder: String {
        switch model.tab {
        case .clipboard: return "Search what you copied   (image:  file:  link:  >1h ago  today)"
        case .snippets: return "Search snippets and files"
        case .ai: return "Search \(model.aiGroup.lowercased())"
        }
    }

    private var header: some View {
        HStack(spacing: Metric.gap) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
            TextField(placeholder, text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($searchFocused)
                .onChange(of: model.query) { model.selectFirst() }
            TabStrip(model: model)
            iconButton(model.config.paused ? "play.fill" : "pause.fill",
                       help: model.config.paused ? "Resume recording copies" : "Pause recording copies") { model.togglePaused() }
            iconButton("text.cursor", help: "Copy the selection in the app in front, for when its own copy will not (⌘⇧C, or ⌃⇧⌘C anywhere)") { model.copySelection() }
            iconButton(model.config.expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                       help: model.config.expanded ? "Shrink" : "Expand") { model.toggleExpanded() }
            iconButton("gearshape", help: "Settings (⌘,)") { model.toggleSettings() }
        }
        .padding(.horizontal, Metric.pad)
        .padding(.vertical, 10)
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).frame(width: 24, height: 24)
                .foregroundStyle(Palette.muted).contentShape(.rect)
        }
        .buttonStyle(.plain).help(help)
    }

    /// The AI tab's sections.
    private var groups: some View {
        HStack(spacing: 4) {
            ForEach(AISources.groups, id: \.self) { group in
                let on = group == model.aiGroup
                Button { model.aiGroup = group; model.selectFirst() } label: {
                    Text("\(group)  \(model.aiRows.lazy.filter { $0.group == group }.count)")
                        .font(.system(size: 11, weight: on ? .semibold : .regular))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .foregroundStyle(on ? Palette.fg : Palette.muted)
                        .background(on ? Palette.surfaceHigh : .clear, in: .rect(cornerRadius: Metric.radiusSmall))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Button { model.refresh() } label: {
                Group {
                    if model.aiLoading { ProgressView().controlSize(.mini) }
                    else { Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .medium)) }
                }
                .frame(width: 22, height: 20).foregroundStyle(Palette.muted).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Re-read skills, agents, commands, workflows, MCP servers and scripts (⌘R). They are also re-read when the panel opens and the last read is over 2 minutes old.")
        }
        .padding(.horizontal, Metric.pad).padding(.vertical, 6)
        .background(Palette.surface)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Lazy: only the rows on screen are ever built, so a thousand skills cost the same as a dozen.
                LazyVStack(spacing: 1) {
                    ForEach(model.rows) { row in
                        RowView(row: row, selected: model.selection.contains(row.id), current: row.id == model.cursor)
                            .id(row.id)
                            .onTapGesture { model.select(row.id, extend: NSEvent.modifierFlags.contains(.shift)) }
                    }
                }
                .padding(6)
            }
            .onChange(of: model.cursor) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .overlay {
                if model.rows.isEmpty {
                    Text(emptyText).font(.system(size: 12)).foregroundStyle(Palette.muted).padding()
                }
            }
        }
    }

    private var emptyText: String {
        let q = model.query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { return "Nothing matches “\(q)”. Esc clears the search." }
        switch model.tab {
        case .clipboard: return model.config.paused ? "Recording is paused" : "Nothing copied yet. Copies made from now on show here."
        case .snippets: return "No snippets. Drag a file here, or press ⌘N."
        case .ai: return model.aiRows.isEmpty ? "Loading…" : "Nothing here"
        }
    }

    private var footer: some View {
        HStack(spacing: Metric.pad) {
            if let notice = model.notice {
                Label(notice.text, systemImage: notice.good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(notice.good ? Palette.ok : Palette.warn).lineLimit(1)
            } else if model.showSettings {
                hint("esc", "back")
            } else if model.isEditing {
                hint("⌘↩", "save"); hint("esc", "discard")
                if model.editing?.file == nil { hint("⇥", "name ⇄ text") }
            } else {
                hint("↩", "paste"); hint("⌥↩", "paste, come back"); hint("⌘↩", "copy"); hint("⇧↑↓", "select several")
                hint("⌘E", "edit"); hint("⌘P", "save as snippet"); hint("⌘N", "new"); hint("⌘⌫", "remove"); hint("⇥ ⇧⇥", "next / previous")
            }
            Spacer()
            if model.config.paused { Label("Recording paused", systemImage: "pause.circle.fill").foregroundStyle(Palette.warn) }
            if !model.showSettings {
                if model.selection.count > 1 { Text("\(model.selection.count) selected").foregroundStyle(Palette.fg) }
                Text("\(model.rows.count)").foregroundStyle(Palette.muted)
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, Metric.pad)
        .frame(height: 28)
        .background(Palette.surface)
    }

    private func hint(_ key: String, _ what: String) -> some View {
        HStack(spacing: 4) {
            Text(key).font(.system(size: 10, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(Palette.surfaceHigh, in: .rect(cornerRadius: 3))
            Text(what).foregroundStyle(Palette.muted)
        }
    }

    private func urls(from providers: [NSItemProvider]) async -> [URL] {
        var out: [URL] = []
        for provider in providers {
            if let url = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? URL {
                out.append(url)
            } else if let data = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) {
                out.append(url)
            }
        }
        return out
    }
}

struct RowView: View {
    let row: Row
    let selected: Bool
    let current: Bool

    var body: some View {
        HStack(spacing: Metric.gap) {
            Image(systemName: symbol).frame(width: 16).foregroundStyle(current ? Palette.accent : Palette.muted)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(row.subtitle).font(.system(size: 10)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(selected ? Palette.surfaceHigh : .clear, in: .rect(cornerRadius: Metric.radiusSmall))
        .contentShape(.rect)
    }

    private var symbol: String {
        switch row.group {
        case "Skills": return "sparkles"
        case "Agents": return "person.crop.circle"
        case "Workflows": return "point.topleft.down.to.point.bottomright.curvepath"
        case "Commands": return "terminal"
        case "MCP": return "point.3.connected.trianglepath.dotted"
        case "Scripts": return "scroll"
        default: break
        }
        if row.pinnedID != nil, case .file = row.payload { return "pin.square" }
        switch row.payload {
        case .text: return row.pinnedID == nil ? "doc.on.doc" : "pin"
        case .image: return "photo"
        case .file: return "doc"
        case .files: return "doc.on.doc"
        }
    }
}

/// Several rows selected: what one paste will produce.
struct GroupPreview: View {
    let rows: [Row]
    let delimiter: String

    var body: some View {
        let combined = Rules.combined(rows.map(\.payload), delimiter: delimiter)
        VStack(alignment: .leading, spacing: Metric.gap) {
            SectionTitle(combined.files.isEmpty ? "\(rows.count) items, pasted as one text"
                                                  : "\(rows.count) items: \(combined.files.count) file(s), plus this text")
            ScrollView {
                Text(combined.text.count > 20000 ? String(combined.text.prefix(20000)) + "\n…" : combined.text)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(Metric.pad)
    }
}

/// The right-hand pane. Only the current row's content is ever loaded, off the main thread,
/// and nothing is kept once another row is chosen: a picture is a 1600 px decode, any other
/// file a Quick Look thumbnail, text, markdown and code capped at CFG.textMaxBytes. A skill
/// shows its other files as tabs; the chosen one is what ⌘E edits.
struct PreviewView: View {
    let row: Row?
    @Binding var chosen: URL?
    @ViewState private var loaded: Loaded?
    @ViewState private var siblings: [URL] = []

    enum Loaded {
        case text(String)
        case markdown([MDBlock])
        case code([AttributedString])
        case picture(NSImage)
        case icon
    }

    /// The file this row shows, when it has one.
    private var rowFile: URL? {
        guard let row else { return nil }
        if let source = row.source, row.group != nil { return source }
        switch row.payload {
        case .image(let url), .file(let url): return url
        case .text: return nil
        case .files(let urls): return urls.first
        }
    }

    private var file: URL? { chosen ?? rowFile }

    var body: some View {
        Group {
            if let row, rowFile == nil, case .text(let text) = row.payload {
                textPane(text, caption: row.group == nil ? nil : row.subtitle)
            } else if let row, case .files(let urls) = row.payload {
                textPane(urls.map(\.path).joined(separator: "\n"), caption: "\(urls.count) files")
            } else if let file {
                VStack(spacing: 0) {
                    if siblings.count > 1, let root = rowFile?.deletingLastPathComponent() { fileTabs(root: root, current: file) }
                    switch loaded {
                    case .markdown(let blocks)?: MarkdownView(blocks: blocks)
                    case .code(let lines)?: CodeView(lines: lines)
                    case .text(let text)?: textPane(text, caption: nil)
                    case .picture(let image)?:
                        Image(nsImage: image).resizable().scaledToFit().padding(Metric.pad).frame(maxHeight: .infinity)
                    case .icon?:
                        VStack(spacing: Metric.gap) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 64, height: 64)
                            Text(file.lastPathComponent).font(.system(size: 13, weight: .semibold))
                        }
                        .frame(maxHeight: .infinity)
                    case nil:
                        ProgressView().controlSize(.small).frame(maxHeight: .infinity)
                    }
                    Text(file.path).font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Metric.pad).padding(.vertical, 6)
                }
                .task(id: file) {
                    loaded = nil
                    loaded = await Self.load(file)
                }
            } else {
                Text("Nothing selected").font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            if let row, row.group != nil, siblings.count <= 1 { InstallBadges(row: row).padding(8) }
        }
        .task(id: row?.id) {
            siblings = []
            guard let main = rowFile, main.lastPathComponent == "SKILL.md" else { return }
            siblings = await Task.detached { Rules.skillFiles(main) }.value
        }
    }

    /// A skill's files, SKILL.md first, as small tabs along the top; the badges sit at the end.
    private func fileTabs(root: URL, current: URL) -> some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(siblings, id: \.self) { url in
                        let on = url == current
                        Button { chosen = url == rowFile ? nil : url } label: {
                            Text(String(url.path.dropFirst(root.path.count + 1)))
                                .font(.system(size: 10, weight: on ? .semibold : .regular, design: .monospaced))
                                .lineLimit(1)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .foregroundStyle(on ? Palette.fg : Palette.muted)
                                .background(on ? Palette.surfaceHigh : .clear, in: .rect(cornerRadius: Metric.radiusSmall))
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
            }
            if let row { InstallBadges(row: row).padding(.trailing, 8) }
        }
        .background(Palette.surface)
    }

    static func load(_ url: URL) async -> Loaded {
        let ext = url.pathExtension.lowercased()
        if Rules.isImage(url), let image = await Task.detached(operation: { Images.thumbnail(url) }).value { return .picture(image) }
        let text = await Task.detached { () -> String? in
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= CFG.textMaxBytes else { return nil }
            return try? String(contentsOf: url, encoding: .utf8)
        }.value
        if let text {
            if Rules.isMarkdown(url) { return .markdown(await Task.detached { MD.parse(text) }.value) }
            if let lang = Code.language(for: url, firstLine: text.split(separator: "\n", maxSplits: 1).first) {
                return .code(await Task.detached { Code.lines(text, lang: lang) }.value)
            }
            if Rules.textTypes.contains(ext) { return .text(text) }
        }
        if let image = await Images.quickLook(url) { return .picture(image) }
        return .icon
    }

    private func textPane(_ text: String, caption: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let caption {
                Text(caption).font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
                    .lineLimit(2).textSelection(.enabled).padding([.horizontal, .top], Metric.pad)
            }
            ScrollView {
                Text(text.count > 20000 ? String(text.prefix(20000)) + "\n…" : text)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Metric.pad)
            }
        }
    }
}

struct EditorView: View {
    @ObservedObject var model: ClipModel
    enum Field { case name, text }
    @FocusState private var focus: Field?

    var body: some View {
        VStack(alignment: .leading, spacing: Metric.gap) {
            HStack {
                SectionTitle(model.editing?.file != nil ? "Edit \(model.editing?.name ?? "")"
                               : model.editing?.pinnedID == nil ? "New snippet" : "Edit snippet")
                Spacer()
                Text("Draft kept as you type").font(.system(size: 10)).foregroundStyle(Palette.muted)
            }
            if let path = model.editing?.file {
                Text(path).font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
                    .lineLimit(1).truncationMode(.middle)
            } else {
                TextField("Name", text: bind(\.name))
                    .textFieldStyle(.plain).font(.system(size: 13, weight: .medium))
                    .padding(6).well()
                    .focused($focus, equals: .name)
            }
            TextEditor(text: bind(\.text))
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(4).well()
                .focused($focus, equals: .text)
        }
        .padding(Metric.pad)
        .onAppear { focus = model.editing?.file == nil && (model.editing?.name.isEmpty ?? true) ? .name : .text }
        .onChange(of: model.focusTitle) { focus = .name }
        .onChange(of: model.focusBody) { focus = .text }
    }

    /// Every change goes through the model, which writes the draft to disk.
    private func bind(_ path: WritableKeyPath<Draft, String>) -> Binding<String> {
        Binding(get: { model.editing?[keyPath: path] ?? "" },
                set: { value in
                    guard var draft = model.editing else { return }
                    draft[keyPath: path] = value
                    model.setDraft(draft)
                })
    }
}

struct SettingsView: View {
    @ObservedObject var model: ClipModel
    @ViewState private var custom = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Metric.pad) {
            SectionTitle("Hotkeys")
            ForEach(HotkeySlot.allCases, id: \.self) { slot in hotkeyRow(slot) }

            SectionTitle("Clipboard tab also shows")
            HStack(spacing: 14) {
                Toggle("Snippets, by when last used", isOn: Binding(get: { model.config.unifiedSnippets }, set: { model.setUnified(snippets: $0) }))
                Toggle("Skills, commands, MCP and scripts, when searching", isOn: Binding(get: { model.config.unifiedAI }, set: { model.setUnified(ai: $0) }))
            }
            .toggleStyle(.checkbox).font(.system(size: 12))

            SectionTitle("Pasting several rows at once")
            HStack(spacing: 6) {
                Text("Put between items").font(.system(size: 12)).frame(width: 150, alignment: .leading)
                ForEach(Config.delimiters, id: \.value) { option in
                    Button(option.label) { model.update { $0.delimiter = option.value } }
                        .buttonStyle(model.config.delimiter == option.value ? .filled : .quiet)
                }
            }
            HStack(spacing: 6) {
                Text("Or your own").font(.system(size: 12)).frame(width: 150, alignment: .leading)
                TextField(#"e.g.  |  or \n---\n"#, text: $custom)
                    .textFieldStyle(.plain).font(.system(size: 12, design: .monospaced))
                    .padding(6).frame(width: 220).well()
                    .onSubmit { apply() }
                Button("Use") { apply() }.buttonStyle(.quiet).disabled(custom.isEmpty)
                if !Config.delimiters.contains(where: { $0.value == model.config.delimiter }) {
                    Text("in use: \(escaped(model.config.delimiter))").font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
                }
            }

            SectionTitle("Recording")
            Toggle("Pause recording (nothing copied while paused is kept)", isOn: Binding(get: { model.config.paused }, set: { _ in model.togglePaused() }))
                .toggleStyle(.checkbox).font(.system(size: 12))

            SectionTitle("Window")
            HStack(spacing: 6) {
                Text("Size").font(.system(size: 12)).frame(width: 150, alignment: .leading)
                Button("Normal") { if model.config.expanded { model.toggleExpanded() } }
                    .buttonStyle(model.config.expanded ? .quiet : .filled)
                Button("Expanded") { if !model.config.expanded { model.toggleExpanded() } }
                    .buttonStyle(model.config.expanded ? .filled : .quiet)
            }
            Button("Quit clip-af") { NSApp.terminate(nil) }.buttonStyle(.quiet)
                .help("Stops recording and the hotkeys until you open it again")
            Spacer()
            Text("From a script: clip-af --config get, clip-af --config set KEY VALUE")
                .font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
        }
        .padding(Metric.pad * 1.5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func hotkeyRow(_ slot: HotkeySlot) -> some View {
        HStack(spacing: 6) {
            Text(slot.title).font(.system(size: 12)).frame(width: 190, alignment: .leading)
            Text(model.recording == slot ? "Press the new keys…" : model.config[slot].label)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .frame(width: 170, height: Metric.controlHeight)
                .well()
            Button(model.recording == slot ? "Cancel" : "Change") { model.recording = model.recording == slot ? nil : slot }
                .buttonStyle(.quiet)
        }
    }

    private func apply() {
        guard !custom.isEmpty else { return }
        model.update { $0.delimiter = Config.unescape(custom) }
        custom = ""
    }

    private func escaped(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\t", with: "\\t")
    }
}

/// Clipboard / Snippets / AI. The checkbox on Snippets and on AI says whether that kind also
/// shows up in the Clipboard tab (snippets in the timeline, AI rows in a search).
struct TabStrip: View {
    @ObservedObject var model: ClipModel

    var body: some View {
        HStack(spacing: 2) {
            tab(.clipboard, "Clipboard", "clock", include: nil)
            tab(.snippets, "Snippets", "pin", include: Binding(get: { model.config.unifiedSnippets }, set: { model.setUnified(snippets: $0) }))
            tab(.ai, "AI", "sparkles", include: Binding(get: { model.config.unifiedAI }, set: { model.setUnified(ai: $0) }))
        }
        .padding(2)
        .background(Palette.surface, in: .rect(cornerRadius: Metric.radiusSmall + 2))
        .overlay(RoundedRectangle(cornerRadius: Metric.radiusSmall + 2).strokeBorder(Palette.border))
    }

    private func tab(_ which: Tab, _ title: String, _ symbol: String, include: Binding<Bool>?) -> some View {
        let on = model.tab == which
        return HStack(spacing: 6) {
            if let include {
                Toggle("", isOn: include).toggleStyle(.checkbox).labelsHidden().controlSize(.small)
                    .help("Also show \(title.lowercased()) in the Clipboard tab")
            }
            Button { model.setTab(which) } label: {
                Label(title, systemImage: symbol).font(.system(size: 12, weight: on ? .semibold : .medium))
                    .foregroundStyle(on ? Palette.accent : Palette.muted)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(height: Metric.controlHeight)
        .background(on ? Palette.surfaceHigh : .clear, in: .rect(cornerRadius: Metric.radiusSmall))
    }
}

/// Top right of an AI row's preview: global or which project, and which agents have it.
struct InstallBadges: View {
    let row: Row

    private static let short = ["Claude": "CC", "Codex": "CX", "Agents": "AG"]
    private static let full = ["Claude": "Claude Code", "Codex": "Codex", "Agents": "the shared .agents folder (Codex and others)"]

    var body: some View {
        HStack(spacing: 3) {
            badge(Image(systemName: row.scope == nil ? "globe" : "folder"), text: row.scope,
                  help: row.scope.map { "Local to the \($0) project" } ?? "Installed globally")
            ForEach(row.harnesses, id: \.self) { h in
                badge(nil, text: Self.short[h] ?? h, help: "Installed for \(Self.full[h] ?? h)")
            }
        }
    }

    private func badge(_ icon: Image?, text: String?, help: String) -> some View {
        HStack(spacing: 2) {
            icon?.font(.system(size: 8, weight: .semibold))
            if let text { Text(text).font(.system(size: 8, weight: .semibold, design: .monospaced)).lineLimit(1) }
        }
        .padding(.horizontal, 4).padding(.vertical, 2)
        .foregroundStyle(Palette.muted)
        .background(Palette.surfaceHigh, in: .rect(cornerRadius: 3))
        .help(help)
    }
}
