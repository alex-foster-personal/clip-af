import SwiftUI

/// A minimal markdown reader for skills, agents and commands: frontmatter kept as key/value
/// lines, tight spacing, no big headers. Parsing is pure and line-based, and the view is lazy,
/// so a long SKILL.md only builds the lines on screen.
struct MDBlock: Identifiable, Equatable {
    enum Kind: Equatable {
        case meta(String)        // a frontmatter key; text is its value
        case heading(Int)
        case bullet(Int)         // nesting depth, 0 at the margin
        case numbered(String)    // the number as written
        case quote
        case code
        case table
        case rule
        case paragraph
        case gap                 // one or more blank lines
    }

    let id: Int
    let kind: Kind
    let text: String
    /// A code block's fence language ("bash", "swift"), for colouring.
    var lang: String = ""
}

enum MD {
    static func parse(_ source: String) -> [MDBlock] {
        var lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [(MDBlock.Kind, String)] = []
        var langs: [Int: String] = [:]

        // Frontmatter: everything between a leading --- and the next ---.
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            for line in lines[1..<end] {
                if let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") {
                    out.append((.meta(String(line[..<colon]).trimmingCharacters(in: .whitespaces)),
                                String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)))
                } else if case .meta(let key)? = out.last?.0 {
                    let value = out.removeLast().1
                    let more = line.trimmingCharacters(in: .whitespaces)
                    out.append((.meta(key), value.isEmpty ? more : value + " " + more))
                }
            }
            lines = Array(lines[(end + 1)...])
        }

        var code: [String]? = nil
        var fence = ""
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") {
                if let block = code { langs[out.count] = fence; out.append((.code, block.joined(separator: "\n"))); code = nil }
                else { code = []; fence = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
                continue
            }
            if code != nil { code!.append(line); continue }
            if t.isEmpty {
                if let last = out.last?.0, last != .gap { out.append((.gap, "")) }
                continue
            }
            let indent = line.prefix { $0 == " " || $0 == "\t" }.count
            if t.hasPrefix("#") {
                let level = t.prefix { $0 == "#" }.count
                if level <= 6, t.dropFirst(level).first == " " {
                    out.append((.heading(level), String(t.dropFirst(level + 1)))); continue
                }
            }
            if t == "---" || t == "***" || t == "___" { out.append((.rule, "")); continue }
            if t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("+ ") {
                out.append((.bullet(indent / 2), String(t.dropFirst(2)))); continue
            }
            if let dot = t.firstIndex(of: "."), t[..<dot].allSatisfy(\.isNumber), !t[..<dot].isEmpty,
               t[t.index(after: dot)...].first == " " {
                out.append((.numbered(String(t[..<dot])), String(t[t.index(dot, offsetBy: 2)...]))); continue
            }
            if t.hasPrefix(">") { out.append((.quote, String(t.dropFirst()).trimmingCharacters(in: .whitespaces))); continue }
            if t.hasPrefix("|") { out.append((.table, t)); continue }
            out.append((.paragraph, t))
        }
        if let block = code { langs[out.count] = fence; out.append((.code, block.joined(separator: "\n"))) }
        var trailing = out.count
        while trailing > 0, out[trailing - 1].0 == .gap { trailing -= 1 }
        var leading = 0
        while leading < trailing, out[leading].0 == .gap { leading += 1 }
        return (leading..<trailing).map { i in
            MDBlock(id: i, kind: out[i].0, text: out[i].1, lang: langs[i] ?? "")
        }
    }

    /// Bold, italic, code and links inside one line. Anything it cannot read stays plain.
    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

struct MarkdownView: View {
    let blocks: [MDBlock]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(blocks) { block in line(block) }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Metric.pad)
        }
    }

    @ViewBuilder private func line(_ block: MDBlock) -> some View {
        switch block.kind {
        case .meta(let key):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(key).font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
                Text(block.text).font(.system(size: 11)).foregroundStyle(Palette.fg)
            }
            .padding(.vertical, 1)
        case .heading(let level):
            Text(MD.inline(block.text)).font(.system(size: level <= 2 ? 13 : 12, weight: .semibold))
                .padding(.top, 3)
        case .bullet(let depth):
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(depth == 0 ? "•" : "◦").foregroundStyle(Palette.muted)
                Text(MD.inline(block.text))
            }
            .font(.system(size: 12)).padding(.leading, CGFloat(depth) * 12)
        case .numbered(let n):
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(n + ".").foregroundStyle(Palette.muted)
                Text(MD.inline(block.text))
            }
            .font(.system(size: 12))
        case .quote:
            Text(MD.inline(block.text)).font(.system(size: 12)).foregroundStyle(Palette.muted)
                .padding(.leading, 8).overlay(alignment: .leading) { Rectangle().fill(Palette.border).frame(width: 2) }
        case .code:
            Text(Code.lines(block.text, lang: Code.language(fence: block.lang)).reduce(into: AttributedString()) { all, line in
                if !all.characters.isEmpty { all += AttributedString("\n") }
                all += line
            })
            .font(.system(size: 11, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6).background(Palette.surface, in: .rect(cornerRadius: Metric.radiusSmall))
        case .table:
            Text(block.text).font(.system(size: 11, design: .monospaced))
        case .rule:
            Rectangle().fill(Palette.border).frame(height: Metric.hair).padding(.vertical, 3)
        case .paragraph:
            Text(MD.inline(block.text)).font(.system(size: 12))
        case .gap:
            Color.clear.frame(height: 4)
        }
    }
}
