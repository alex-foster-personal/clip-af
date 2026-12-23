import SwiftUI

/// A small, fast syntax colourer: one pass per line over its characters, no regex, no grammar.
/// It knows comments, strings, numbers and a shared keyword list, which is most of what makes
/// code readable at a glance. Pure, so the selftest drives it; the view builds lines lazily.
enum Code {
    enum Lang { case hash, slash, plain }
    enum Kind: Equatable { case plain, keyword, string, comment, number }

    /// Carried from one line to the next: inside a /* */ comment, or a """ string.
    struct State: Equatable {
        var blockComment = false
        var tripleQuote: Character? = nil
    }

    static let hashExts: Set<String> = ["sh", "bash", "zsh", "py", "rb", "yaml", "yml", "toml", "ps1", "psm1", "pl", "r", "conf", "ini", "env", "mk", "justfile"]
    static let slashExts: Set<String> = ["js", "mjs", "cjs", "ts", "tsx", "jsx", "swift", "go", "rs", "c", "h", "cc", "cpp", "hpp", "m", "mm",
                                         "java", "kt", "kts", "cs", "css", "scss", "json", "jsonc", "php", "dart", "scala", "zig", "svelte", "vue", "gradle"]

    static let keywords: Set<String> = [
        "if", "else", "elif", "for", "while", "do", "return", "func", "function", "def", "class", "struct", "enum", "protocol",
        "extension", "interface", "type", "let", "var", "const", "import", "from", "export", "in", "of", "try", "catch", "except",
        "finally", "throw", "throws", "raise", "guard", "switch", "case", "default", "break", "continue", "true", "false", "nil",
        "null", "None", "True", "False", "self", "this", "async", "await", "static", "public", "private", "fileprivate",
        "internal", "local", "then", "fi", "done", "esac", "echo", "new", "package", "use", "mod", "impl", "fn", "pub", "match",
        "where", "with", "as", "is", "not", "and", "or", "lambda", "yield", "pass", "go", "defer", "select", "chan", "map",
        "set", "unset", "readonly", "export", "source", "param", "foreach", "begin", "end", "module", "require", "undefined",
    ]

    static func language(for url: URL, firstLine: Substring? = nil) -> Lang? {
        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent.lowercased()
        if hashExts.contains(ext) || ["justfile", "makefile", "dockerfile", ".zshrc", ".bashrc"].contains(name) { return .hash }
        if slashExts.contains(ext) { return .slash }
        if ext.isEmpty, firstLine?.hasPrefix("#!") == true { return .hash }
        return nil
    }

    /// A markdown fence's language word to a family.
    static func language(fence: String) -> Lang {
        let word = fence.lowercased()
        if hashExts.contains(word) || ["shell", "console", "python", "ruby", "powershell", "pwsh"].contains(word) { return .hash }
        if slashExts.contains(word) || ["javascript", "typescript", "rust", "kotlin", "csharp", "c++"].contains(word) { return .slash }
        return word.isEmpty ? .plain : .slash
    }

    /// One line as (text, kind) runs. Joining the texts gives back the line exactly.
    static func tokens(_ line: Substring, lang: Lang, state: inout State) -> [(String, Kind)] {
        guard lang != .plain else { return [(String(line), .plain)] }
        let chars = Array(line)
        var out: [(String, Kind)] = []
        var i = 0
        func emit(_ from: Int, _ to: Int, _ kind: Kind) {
            guard to > from else { return }
            let text = String(chars[from..<to])
            if let last = out.last, last.1 == kind { out[out.count - 1].0 += text } else { out.append((text, kind)) }
        }
        func starts(_ s: String, at k: Int) -> Bool {
            var j = k
            for c in s {
                guard j < chars.count, chars[j] == c else { return false }
                j += 1
            }
            return true
        }
        while i < chars.count {
            if state.blockComment {
                var j = i
                while j < chars.count, !starts("*/", at: j) { j += 1 }
                if j < chars.count { j += 2; state.blockComment = false }
                emit(i, j, .comment); i = j; continue
            }
            if let q = state.tripleQuote {
                let close = String(repeating: String(q), count: 3)
                var j = i
                while j < chars.count, !starts(close, at: j) { j += 1 }
                if j < chars.count { j += 3; state.tripleQuote = nil }
                emit(i, j, .string); i = j; continue
            }
            let c = chars[i]
            if (lang == .hash && c == "#") || (lang == .slash && starts("//", at: i)) {
                emit(i, chars.count, .comment); i = chars.count; continue
            }
            if lang == .slash && starts("/*", at: i) { state.blockComment = true; emit(i, i + 2, .comment); i += 2; continue }
            if c == "\"" || c == "'" || c == "`" {
                if lang == .hash || c == "\"", starts(String(repeating: String(c), count: 3), at: i) {
                    state.tripleQuote = c; emit(i, i + 3, .string); i += 3; continue
                }
                var j = i + 1
                while j < chars.count, chars[j] != c { j += chars[j] == "\\" ? 2 : 1 }
                j = min(j + 1, chars.count)
                emit(i, j, .string); i = j; continue
            }
            if c.isNumber {
                var j = i
                while j < chars.count, chars[j].isNumber || chars[j] == "." || chars[j] == "_" || chars[j] == "x" || chars[j].isHexDigit { j += 1 }
                emit(i, j, .number); i = j; continue
            }
            if c.isLetter || c == "_" || c == "$" || c == "@" {
                var j = i + 1
                while j < chars.count, chars[j].isLetter || chars[j].isNumber || chars[j] == "_" { j += 1 }
                let word = String(chars[i..<j])
                emit(i, j, keywords.contains(word) ? .keyword : .plain); i = j; continue
            }
            emit(i, i + 1, .plain); i += 1
        }
        return out
    }

    /// Every line coloured, for the lazy view. Lines past `maxLines` are left out.
    static func lines(_ text: String, lang: Lang, maxLines: Int = 20000) -> [AttributedString] {
        var state = State()
        return text.split(separator: "\n", omittingEmptySubsequences: false).prefix(maxLines).map { line in
            var out = AttributedString()
            for (piece, kind) in tokens(line, lang: lang, state: &state) {
                var run = AttributedString(piece)
                switch kind {
                case .plain: break
                case .keyword: run.foregroundColor = Palette.accent
                case .string: run.foregroundColor = Palette.ok
                case .comment: run.foregroundColor = Palette.muted
                case .number: run.foregroundColor = Palette.warn
                }
                out += run
            }
            return out
        }
    }
}

/// Code with line numbers, built line by line as it scrolls into view.
struct CodeView: View {
    let lines: [AttributedString]

    var body: some View {
        GeometryReader { geo in
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lines.indices, id: \.self) { i in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1)").foregroundStyle(Palette.muted.opacity(0.6))
                            .frame(width: CGFloat(String(lines.count).count) * 7 + 4, alignment: .trailing)
                        Text(lines[i]).fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
            .font(.system(size: 11, design: .monospaced))
            .textSelection(.enabled)
            .padding(Metric.pad)
            // A short file starts top left instead of floating in the middle of the pane.
            .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
        }
        }
    }
}
