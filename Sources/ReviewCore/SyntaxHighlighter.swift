import Foundation

/// A lightweight, line-oriented syntax highlighter for diff views.
/// It is a scanner, not a parser: good enough to color keywords, strings, comments,
/// numbers, types and calls in the common languages without any dependency.
public enum SyntaxKind: String, Sendable {
    case keyword, string, comment, number, type, function, attribute, constant
}

public struct SyntaxToken: Equatable, Sendable {
    /// Range in the line, counted in UTF-16 code units (matches NSString / AttributedString).
    public let start: Int
    public let length: Int
    public let kind: SyntaxKind
}

public struct SyntaxLanguage: Sendable {
    public let name: String
    var lineComments: [String] = []
    var blockComment: (open: String, close: String)? = nil
    var stringQuotes: [Character] = ["\"", "'"]
    var tripleQuotes: [String] = []
    var keywords: Set<String> = []
    var constants: Set<String> = ["true", "false", "null", "nil", "None", "True", "False", "undefined", "this", "self", "super"]
    var attributePrefix: Character? = nil
    var capitalizedIsType = true
    var caseInsensitiveKeywords = false
    var identifierExtra: Set<Character> = ["_"]

    public static func forPath(_ path: String) -> SyntaxLanguage? {
        let name = (path as NSString).lastPathComponent.lowercased()
        let ext = (name as NSString).pathExtension
        switch name {
        case "dockerfile": return .shell
        case "makefile", "gnumakefile": return .shell
        case "podfile", "gemfile", "fastfile": return .ruby
        default: break
        }
        switch ext {
        case "swift": return .swift
        case "kt", "kts": return .kotlin
        case "java": return .java
        case "groovy", "gradle": return .groovy
        case "scala", "sc": return .scala
        case "js", "jsx", "mjs", "cjs", "ts", "tsx", "mts", "cts", "vue", "svelte": return .javascript
        case "go": return .go
        case "py", "pyi": return .python
        case "rb", "rake", "gemspec": return .ruby
        case "rs": return .rust
        case "c", "h", "cc", "cpp", "cxx", "hpp", "hh", "m", "mm": return .cfamily
        case "cs": return .csharp
        case "php": return .php
        case "sh", "bash", "zsh", "fish", "env": return .shell
        case "sql": return .sql
        case "yml", "yaml", "toml", "ini", "properties", "conf", "cfg": return .config
        case "json", "jsonc", "json5": return .json
        case "css", "scss", "sass", "less": return .css
        case "html", "htm", "xml", "xib", "storyboard", "plist", "svg": return .markup
        case "dart": return .dart
        case "lua": return .lua
        default: return nil
        }
    }

    private static func kw(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }

    static let cKeywords = kw("if else for while do switch case default break continue return goto struct union enum typedef sizeof static const volatile extern register inline void char short int long float double signed unsigned auto")

    public static let swift = SyntaxLanguage(
        name: "swift", lineComments: ["//"], blockComment: ("/*", "*/"), stringQuotes: ["\""], tripleQuotes: ["\"\"\""],
        keywords: kw("import let var func class struct enum protocol extension init deinit return if else guard switch case default for in while repeat break continue fallthrough where throw throws rethrows try catch do defer as is async await actor public private fileprivate internal open static final override mutating nonmutating lazy weak unowned inout some any typealias associatedtype subscript get set willSet didSet convenience required indirect operator precedencegroup nonisolated isolated consuming borrowing macro"),
        attributePrefix: "@")
    public static let kotlin = SyntaxLanguage(
        name: "kotlin", lineComments: ["//"], blockComment: ("/*", "*/"), tripleQuotes: ["\"\"\""],
        keywords: kw("package import class interface object fun val var return if else when for while do break continue throw try catch finally in is as typealias constructor init companion data sealed enum annotation open abstract override private protected public internal final lateinit inline noinline crossinline reified suspend operator infix tailrec vararg by get set where out const external expect actual value"),
        attributePrefix: "@")
    public static let java = SyntaxLanguage(
        name: "java", lineComments: ["//"], blockComment: ("/*", "*/"), tripleQuotes: ["\"\"\""],
        keywords: kw("package import class interface enum record extends implements new return if else switch case default for while do break continue throw throws try catch finally instanceof public private protected static final abstract synchronized volatile transient native strictfp void boolean byte char short int long float double var yield sealed permits non-sealed assert"),
        attributePrefix: "@")
    public static let groovy = SyntaxLanguage(
        name: "groovy", lineComments: ["//"], blockComment: ("/*", "*/"), tripleQuotes: ["\"\"\"", "'''"],
        keywords: kw("package import class interface enum def return if else switch case default for in while do break continue throw throws try catch finally new instanceof as public private protected static final abstract void boolean int long double"),
        attributePrefix: "@")
    public static let scala = SyntaxLanguage(
        name: "scala", lineComments: ["//"], blockComment: ("/*", "*/"), tripleQuotes: ["\"\"\""],
        keywords: kw("package import class trait object case def val var lazy return if else match for yield while do throw try catch finally new extends with override private protected sealed abstract final implicit given using type then enum export"),
        attributePrefix: "@")
    public static let javascript = SyntaxLanguage(
        name: "javascript", lineComments: ["//"], blockComment: ("/*", "*/"), stringQuotes: ["\"", "'", "`"],
        keywords: kw("import export from default as const let var function return if else switch case for of in while do break continue throw try catch finally new delete typeof instanceof void class extends static get set async await yield interface type enum implements namespace declare abstract readonly public private protected keyof infer satisfies"),
        attributePrefix: "@")
    public static let go = SyntaxLanguage(
        name: "go", lineComments: ["//"], blockComment: ("/*", "*/"), stringQuotes: ["\"", "'", "`"],
        keywords: kw("package import func var const type struct interface map chan return if else switch case default for range break continue goto fallthrough defer go select"),
        capitalizedIsType: false)
    public static let python = SyntaxLanguage(
        name: "python", lineComments: ["#"], tripleQuotes: ["\"\"\"", "'''"],
        keywords: kw("import from as def class return if elif else for in while break continue pass raise try except finally with lambda yield global nonlocal assert del not and or is async await match case"),
        attributePrefix: "@")
    public static let ruby = SyntaxLanguage(
        name: "ruby", lineComments: ["#"],
        keywords: kw("def class module end if elsif else unless case when while until for in do return yield begin rescue ensure raise then and or not require require_relative include extend attr_reader attr_writer attr_accessor private protected public lambda proc"))
    public static let rust = SyntaxLanguage(
        name: "rust", lineComments: ["//"], blockComment: ("/*", "*/"), stringQuotes: ["\""],
        keywords: kw("use mod pub crate fn let mut const static struct enum trait impl type where return if else match for in while loop break continue as ref move unsafe async await dyn extern"),
        attributePrefix: "#")
    public static let cfamily = SyntaxLanguage(
        name: "c", lineComments: ["//"], blockComment: ("/*", "*/"),
        keywords: cKeywords.union(kw("class namespace template typename public private protected virtual override new delete using this nullptr constexpr noexcept explicit friend operator try catch throw bool true false #include #define #if #ifdef #ifndef #endif #else #pragma #import @interface @implementation @end @property")),
        attributePrefix: "@")
    public static let csharp = SyntaxLanguage(
        name: "csharp", lineComments: ["//"], blockComment: ("/*", "*/"),
        keywords: kw("using namespace class struct interface enum record return if else switch case default for foreach in while do break continue throw try catch finally new public private protected internal static readonly const sealed abstract virtual override async await var void bool int long string object is as out ref params get set init"))
    public static let php = SyntaxLanguage(
        name: "php", lineComments: ["//", "#"], blockComment: ("/*", "*/"),
        keywords: kw("namespace use class interface trait function return if else elseif switch case default for foreach as while do break continue throw try catch finally new public private protected static final abstract echo extends implements fn match"))
    public static let shell = SyntaxLanguage(
        name: "shell", lineComments: ["#"],
        keywords: kw("if then else elif fi for in do done while until case esac function return local export readonly set unset source exit FROM RUN CMD COPY ADD ENV ARG WORKDIR EXPOSE ENTRYPOINT USER LABEL VOLUME"),
        capitalizedIsType: false)
    public static let sql = SyntaxLanguage(
        name: "sql", lineComments: ["--"], blockComment: ("/*", "*/"),
        keywords: kw("select from where and or not insert into values update set delete create alter drop table index view join left right inner outer on group by order having limit offset as distinct union all case when then else end primary key foreign references null default is in like between exists"),
        capitalizedIsType: false, caseInsensitiveKeywords: true)
    public static let config = SyntaxLanguage(
        name: "config", lineComments: ["#"], capitalizedIsType: false)
    public static let json = SyntaxLanguage(
        name: "json", lineComments: ["//"], stringQuotes: ["\""], capitalizedIsType: false)
    public static let css = SyntaxLanguage(
        name: "css", lineComments: ["//"], blockComment: ("/*", "*/"),
        keywords: kw("@media @import @keyframes @font-face @include @mixin @extend !important"),
        capitalizedIsType: false, identifierExtra: ["_", "-"])
    public static let markup = SyntaxLanguage(
        name: "markup", blockComment: ("<!--", "-->"), capitalizedIsType: false)
    public static let dart = SyntaxLanguage(
        name: "dart", lineComments: ["//"], blockComment: ("/*", "*/"), tripleQuotes: ["\"\"\"", "'''"],
        keywords: kw("import export library part class mixin extends implements with enum abstract static final const var late required return if else switch case default for in while do break continue throw try catch finally new async await yield void dynamic get set typedef"),
        attributePrefix: "@")
    public static let lua = SyntaxLanguage(
        name: "lua", lineComments: ["--"],
        keywords: kw("local function return if then else elseif end for in do while repeat until break and or not"))
}

public enum SyntaxHighlighter {
    /// State carried between lines (inside a block comment or a multi-line string).
    public enum State: Equatable, Sendable {
        case normal
        case blockComment
        case multiString(String)
    }

    /// Highlights consecutive lines, carrying block-comment / multi-line-string state across them.
    public static func highlight(lines: [String], language: SyntaxLanguage) -> [[SyntaxToken]] {
        var state = State.normal
        return lines.map { line in
            let (tokens, next) = highlight(line: line, language: language, state: state)
            state = next
            return tokens
        }
    }

    public static func highlight(line: String, language lang: SyntaxLanguage, state initial: State = .normal) -> ([SyntaxToken], State) {
        let u = Array(line.utf16)
        var tokens: [SyntaxToken] = []
        var i = 0
        var state = initial

        func matches(_ s: String, at pos: Int) -> Bool {
            let p = Array(s.utf16)
            guard pos + p.count <= u.count else { return false }
            for k in 0..<p.count where u[pos + k] != p[k] { return false }
            return true
        }
        func find(_ s: String, from pos: Int) -> Int? {
            var k = pos
            while k < u.count { if matches(s, at: k) { return k }; k += 1 }
            return nil
        }
        func add(_ start: Int, _ end: Int, _ kind: SyntaxKind) {
            if end > start { tokens.append(SyntaxToken(start: start, length: end - start, kind: kind)) }
        }
        func isIdentStart(_ c: UInt16) -> Bool {
            guard let s = Unicode.Scalar(c) else { return false }
            let ch = Character(s)
            return ch.isLetter || lang.identifierExtra.contains(ch) || ch == "$"
        }
        func isIdent(_ c: UInt16) -> Bool {
            guard let s = Unicode.Scalar(c) else { return false }
            let ch = Character(s)
            return ch.isLetter || ch.isNumber || lang.identifierExtra.contains(ch) || ch == "$"
        }
        func isDigit(_ c: UInt16) -> Bool { c >= 48 && c <= 57 }

        // Continue a construct opened on an earlier line.
        switch state {
        case .blockComment:
            guard let close = lang.blockComment?.close else { state = .normal; break }
            if let end = find(close, from: 0) {
                add(0, end + close.utf16.count, .comment); i = end + close.utf16.count; state = .normal
            } else {
                add(0, u.count, .comment); return (tokens, state)
            }
        case .multiString(let q):
            if let end = find(q, from: 0) {
                add(0, end + q.utf16.count, .string); i = end + q.utf16.count; state = .normal
            } else {
                add(0, u.count, .string); return (tokens, state)
            }
        case .normal: break
        }

        let quoteUnits = Set(lang.stringQuotes.compactMap { $0.utf16.first })
        var prevSignificant: UInt16? = nil

        scan: while i < u.count {
            let c = u[i]
            // Comments
            if let bc = lang.blockComment, matches(bc.open, at: i) {
                if let end = find(bc.close, from: i + bc.open.utf16.count) {
                    add(i, end + bc.close.utf16.count, .comment); i = end + bc.close.utf16.count; continue
                }
                add(i, u.count, .comment); state = .blockComment; break scan
            }
            for lc in lang.lineComments where matches(lc, at: i) {
                // `#` in shell-like languages only starts a comment at a word boundary.
                if lc == "#", lang.name == "shell", i > 0, let prev = Unicode.Scalar(u[i - 1]), !Character(prev).isWhitespace { break }
                add(i, u.count, .comment); break scan
            }
            // Triple-quoted strings
            for tq in lang.tripleQuotes where matches(tq, at: i) {
                let len = tq.utf16.count
                if let end = find(tq, from: i + len) {
                    add(i, end + len, .string); i = end + len
                } else {
                    add(i, u.count, .string); state = .multiString(tq); break scan
                }
                prevSignificant = 34
                continue scan
            }
            // Strings
            if quoteUnits.contains(c) {
                // Rust/Swift-style lifetimes and char literals: treat ' carefully in Rust.
                if lang.name == "rust", c == 39, !(i + 2 < u.count && (u[i + 2] == 39 || u[i + 1] == 92)) {
                    i += 1; continue
                }
                var k = i + 1
                while k < u.count {
                    if u[k] == 92 { k += 2; continue }          // backslash escape
                    if u[k] == c { k += 1; break }
                    k += 1
                }
                let end = min(k, u.count)
                // JSON keys read better as a distinct color.
                var kind = SyntaxKind.string
                if lang.name == "json" || lang.name == "config" {
                    var j = end
                    while j < u.count, u[j] == 32 || u[j] == 9 { j += 1 }
                    if j < u.count, u[j] == 58 { kind = .attribute }
                }
                add(i, end, kind); i = end; prevSignificant = c; continue
            }
            // Numbers
            if isDigit(c) || (c == 46 && i + 1 < u.count && isDigit(u[i + 1]) && !(prevSignificant.map(isIdent) ?? false)) {
                if i > 0, isIdent(u[i - 1]) { i += 1; continue }
                var k = i + 1
                while k < u.count, isIdent(u[k]) || u[k] == 46 { k += 1 }
                add(i, k, .number); i = k; prevSignificant = 48; continue
            }
            // Attributes / annotations / decorators
            if let ap = lang.attributePrefix, let apu = ap.utf16.first, c == apu,
               i + 1 < u.count, isIdentStart(u[i + 1]) || (ap == "#" && u[i + 1] == 91) {
                var k = i + 1
                if ap == "#" {  // Rust #[...]
                    if let end = find("]", from: k) { k = end + 1 }
                } else {
                    while k < u.count, isIdent(u[k]) || u[k] == 46 { k += 1 }
                }
                add(i, k, .attribute); i = k; continue
            }
            // Preprocessor / at-keywords and shell variables
            if (c == 35 && lang.name == "c") || (c == 64 && (lang.name == "c" || lang.name == "css")) {
                var k = i + 1
                while k < u.count, isIdent(u[k]) { k += 1 }
                let word = String(utf16CodeUnits: Array(u[i..<k]), count: k - i)
                if lang.keywords.contains(word) { add(i, k, .keyword); i = k; continue }
            }
            if c == 36, lang.name == "shell" || lang.name == "php" {
                var k = i + 1
                if k < u.count, u[k] == 123, let end = find("}", from: k) { k = end + 1 }
                else { while k < u.count, isIdent(u[k]) { k += 1 } }
                if k > i + 1 { add(i, k, .constant); i = k; continue }
            }
            // Identifiers
            if isIdentStart(c) {
                var k = i + 1
                while k < u.count, isIdent(u[k]) { k += 1 }
                let word = String(utf16CodeUnits: Array(u[i..<k]), count: k - i)
                let key = lang.caseInsensitiveKeywords ? word.lowercased() : word
                var next = k
                while next < u.count, u[next] == 32 { next += 1 }
                let afterDot = prevSignificant == 46
                if !afterDot, lang.keywords.contains(key) {
                    add(i, k, .keyword)
                } else if !afterDot, lang.constants.contains(word) {
                    add(i, k, .constant)
                } else if lang.name == "css" || lang.name == "config", next < u.count, u[next] == 58 {
                    add(i, k, .attribute)
                } else if lang.capitalizedIsType, let f = word.unicodeScalars.first,
                          CharacterSet.uppercaseLetters.contains(f),
                          word.unicodeScalars.contains(where: { CharacterSet.lowercaseLetters.contains($0) }) {
                    add(i, k, .type)
                } else if next < u.count, u[next] == 40 {
                    add(i, k, .function)
                } else if lang.name == "go", let f = word.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(f), afterDot {
                    add(i, k, .type)
                }
                i = k; prevSignificant = 97; continue
            }
            if c != 32 && c != 9 { prevSignificant = c }
            i += 1
        }
        return (tokens, state)
    }
}
