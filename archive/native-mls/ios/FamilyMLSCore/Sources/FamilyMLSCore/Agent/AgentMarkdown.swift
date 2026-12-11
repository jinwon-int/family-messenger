// 에이전트 답장의 마크다운 → 블록(#405 P1). 순수 Swift(Linux `swift test`).
// 블록(제목·문단·목록·표·코드·인용·직접 답변(#913)·구분선)만 여기서 나누고, 굵게·기울임·`코드` 같은 줄 안 서식은
// 화면이 `AttributedString(markdown:, .inlineOnlyPreservingWhitespace)` 로 그린다.
// 웹 `rich-text.js` 와 같은 원칙: 받은 글은 신뢰하지 않는다 — 원격 이미지·링크 이동은 화면에서 끈다(텍스트로만 보임).
import Foundation

public enum AgentMarkdown {
    public enum Block: Equatable {
        case heading(level: Int, text: String)
        /// 줄바꿈은 그대로(채팅 글은 줄 단위로 쓴다).
        case paragraph(String)
        /// `level` = 들여쓰기 깊이(0부터). `marker` = 번호 목록이면 "1." 같은 원래 표시, 아니면 nil.
        case list([ListItem])
        case table(header: [String], rows: [[String]])
        case code(String)
        case quote(String)
        /// #913 「직접 답변」 줄 — 선택지 없이 오너가 직접 답해야 하는 필수 질문(표시는 뗀 질문 글, 줄바꿈 그대로). 화면은 라벨 + 굵게·밑줄.
        case ask(String)
        case rule
    }

    public struct ListItem: Equatable {
        public let level: Int
        public let marker: String?
        public let text: String
        public init(level: Int, marker: String?, text: String) { self.level = level; self.marker = marker; self.text = text }
    }

    /// 표가 아무리 길어도 화면이 감당할 만큼만(열 8 · 행 60). 넘치는 행은 버리고 끝에 "…" 행을 둔다.
    public static let maxColumns = 8
    public static let maxRows = 60

    /// #1029: 같은 글은 한 번만 나눈다(`TextMemo`) — 화면이 행을 다시 계산할 때마다 불린다.
    public static func parse(_ source: String) -> [Block] {
        blocksMemo.value(for: source, compute: parseUncached)
    }

    private static let blocksMemo = TextMemo<[Block]>(name: "blocks")
    private static let reportMemo = TextMemo<Bool>(name: "report")
    private static let markdownMemo = TextMemo<Bool>(name: "markdown")

    static func parseUncached(_ source: String) -> [Block] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [Block] = []
        var paragraph: [String] = []
        var list: [ListItem] = []
        var quote: [String] = []
        var i = 0

        func flushParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
        }
        func flushList() {
            if !list.isEmpty { blocks.append(.list(list)); list = [] }
        }
        func flushQuote() {
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))); quote = [] }
        }
        func flushAll() { flushParagraph(); flushList(); flushQuote() }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 코드 울타리: 닫는 ``` 까지(없으면 끝까지) 그대로.
            if trimmed.hasPrefix("```") {
                flushAll()
                var body: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    body.append(lines[i]); i += 1
                }
                blocks.append(.code(body.joined(separator: "\n")))
                i += 1
                continue
            }
            if trimmed.isEmpty { flushAll(); i += 1; continue }

            // 표: 이 줄에 `|` 가 있고 다음 줄이 구분선(|---|:--:|)이면.
            if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                flushAll()
                let header = Array(cells(trimmed).prefix(maxColumns))
                var rows: [[String]] = []
                var truncated = false
                i += 2
                while i < lines.count {
                    let row = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !row.isEmpty, row.contains("|") else { break }
                    if rows.count < maxRows { rows.append(normalize(cells(row), to: header.count)) } else { truncated = true }
                    i += 1
                }
                if truncated { rows.append(normalize(["…"], to: header.count)) }
                blocks.append(.table(header: header, rows: rows))
                continue
            }
            if let level = headingLevel(trimmed) {
                flushAll()
                let text = trimmed.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                blocks.append(.heading(level: level, text: text))
                i += 1
                continue
            }
            if isRule(trimmed) { flushAll(); blocks.append(.rule); i += 1; continue }
            if trimmed.hasPrefix(">") {
                flushParagraph(); flushList()
                quote.append(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
                i += 1
                continue
            }
            if let item = listItem(line) {
                flushParagraph(); flushQuote()
                list.append(item)
                i += 1
                continue
            }
            // 목록 바로 뒤의 들여쓴 이어지는 줄은 앞 항목에 붙인다.
            if !list.isEmpty, line.first == " " || line.first == "\t" {
                let last = list.removeLast()
                list.append(ListItem(level: last.level, marker: last.marker, text: last.text + "\n" + trimmed))
                i += 1
                continue
            }
            // #913: 「직접 답변」 줄은 따로 한 블록(화면이 굵게 + 밑줄). 표시 뒤가 비면 다음 줄부터 빈 줄 전까지가 질문이다.
            if let ask = askText(trimmed) {
                flushAll()
                i += 1
                var text = ask
                if text.isEmpty {
                    var body: [String] = []
                    while i < lines.count {
                        let next = lines[i].trimmingCharacters(in: .whitespaces)
                        if next.isEmpty || next.hasPrefix("```") { break }
                        body.append(next); i += 1
                    }
                    text = body.joined(separator: "\n")
                }
                blocks.append(text.isEmpty ? .paragraph(line) : .ask(text))
                continue
            }
            flushList(); flushQuote()
            paragraph.append(line)
            i += 1
        }
        flushAll()
        return blocks
    }

    /// #913 「직접 답변」 줄(ccc-node#2971 에이전트 형식 `**[직접 답변]** 질문`) — 웹 `agent-markdown.js` `askText`(ASK_RE)와 같은 판정.
    /// 앞뒤 공백을 뺀 줄이 `[직접 답변]`(영문 `[direct answer]`, 대소문자 무시)으로 시작하면 — 바깥 `**`·`__` 은 걷어낸다 — 표시 뒤 글을
    /// 돌려준다(빈 글일 수 있다). 아니면 nil. `[답변 필요]` 는 선택지 카드 머리줄(agent-choices §5)이라 여기서 보지 않는다.
    public static func askText(_ trimmed: String) -> String? {
        var rest = Substring(trimmed)
        let wrappers = ["**", "__"]
        let opener = wrappers.first(where: { rest.hasPrefix($0) })
        if let opener { rest = rest.dropFirst(opener.count) }
        let korean = "[직접 답변]"
        let english = "[direct answer]"
        if rest.hasPrefix(korean) {
            rest = rest.dropFirst(korean.count)
        } else if rest.prefix(english.count).lowercased() == english {
            rest = rest.dropFirst(english.count)
        } else {
            return nil
        }
        let closer = wrappers.first(where: { rest.hasPrefix($0) })
        if let closer { rest = rest.dropFirst(closer.count) }
        rest = rest.drop(while: { $0 == " " || $0 == "\t" })
        // 줄 전체를 굵게 감싼 꼴(`**[직접 답변] 질문**`): 여는 기호만 있고 닫는 기호가 끝에 있으면 끝의 짝을 뗀다.
        if let opener, closer == nil, rest.hasSuffix(opener) { rest = rest.dropLast(opener.count) }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    /// 줄 안 서식이 하나라도 있는가(화면이 AttributedString 변환을 건너뛸지 판단).
    public static func hasInlineMarkup(_ text: String) -> Bool {
        text.contains("**") || text.contains("`") || text.contains("__") || text.contains("*") || text.contains("~~") || text.contains("[")
    }

    /// 사람 말풍선을 블록으로 그릴지(에이전트 보고서를 전달·붙여넣은 글 등) — 웹 `agent-markdown.js` `hasMarkdown` 과 같은 판정.
    /// 문단 아닌 블록(제목·목록·표·코드·인용·구분선)이 있거나, 문단에 짝이 맞는 줄 안 서식(`코드`·굵게·취소선·기울임·`[글자](http(s)://…)`)이
    /// 있을 때만 참. 평범한 대화는 거짓 — 지금처럼 한 덩어리 평문으로 그린다. 너무 긴 글(`maxSource` 초과)도 평문.
    public static func hasMarkdown(_ source: String) -> Bool {
        markdownMemo.value(for: source, compute: hasMarkdownUncached)
    }

    static func hasMarkdownUncached(_ source: String) -> Bool {
        guard !source.isEmpty, source.utf16.count <= maxSource else { return false }
        let blocks = parse(source)
        for block in blocks {
            guard case .paragraph(let text) = block else { return true }
            if hasInlineFormatting(text) { return true }
        }
        return false
    }

    /// 이보다 긴 글은 사람 말풍선에서 블록으로 나누지 않는다(렌더 비용 상한, 웹 `MAX_SOURCE` 와 같다).
    public static let maxSource = 100_000

    /// 보고서 카드 줄 수 문턱(리디자인 4차-3 결정 1, #954 — 웹 `REPORT_MIN_LINES`): 빈 줄을 뺀 줄이 이보다 많으면 보고서.
    public static let reportMinLines = 12

    /// 보고서 카드로 그릴 글인가(4차-3 결정 1 · 방향안 1c — 웹 `agent-markdown.js` `isReport` 와 같은 판정, 공유 벡터 `report`).
    /// **에이전트 글에만** 쓴다(사람·서비스 봇 여부는 호출 쪽이 본다). 스킬 줄(#834)은 호출 쪽이 떼고 준다.
    /// 제목 · 표 · 코드 블록이 하나라도 있거나, 빈 줄(스페이스·탭만)을 뺀 줄이 `reportMinLines` 를 넘으면 참.
    /// `maxSource` 를 넘는 글은 블록을 보지 않고 줄 수로만 본다.
    public static func isReport(_ source: String) -> Bool {
        reportMemo.value(for: source, compute: isReportUncached)
    }

    static func isReportUncached(_ source: String) -> Bool {
        guard !source.isEmpty else { return false }
        let blankChars = CharacterSet(charactersIn: " \t")
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: blankChars).isEmpty }.count
        if lines > reportMinLines { return true }
        if source.utf16.count > maxSource { return false }
        return parse(source).contains { block in
            switch block {
            case .heading, .table, .code: return true
            default: return false
            }
        }
    }

    /// 접힌 보고서 카드의 한 줄(웹 `ui.js` `reportSummary` 와 같은 규칙): 첫 제목, 없으면 첫 글줄. 첫 글줄은 줄머리 표시
    /// (`# ` · `> ` · `- ` · `* ` · `+ ` · `1. ` · `1) `)만 뗀다 — 제목 글 안의 `#947` 같은 글자는 그대로. `**` · `__` · `` ` `` 는 걷어내고
    /// 연속 스페이스·탭은 한 칸, 120자를 넘으면 119자 + 「…」. `maxSource` 를 넘는 글은 블록을 보지 않는다(첫 글줄).
    public static func reportSummary(_ source: String) -> String {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = text.utf16.count > maxSource ? [] : parse(text)
        var heading: String?
        for block in blocks {
            if case .heading(_, let title) = block { heading = title; break }
        }
        let raw: String
        if let heading {
            raw = heading
        } else {
            let line = text.components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
            let marker = "^[ \\t]*(?:#{1,6}[ \\t]+|>[ \\t]?|[-*+][ \\t]+|[0-9]{1,3}[.)][ \\t]+)"
            if let range = line.range(of: marker, options: .regularExpression) {
                raw = String(line[range.upperBound...])
            } else {
                raw = line
            }
        }
        let plain = raw.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.count > 120 ? String(plain.prefix(119)) + "…" : plain
    }

    /// 짝이 맞는 줄 안 서식 — 웹 `inlineSpans` 의 규칙(INLINE · LINK)을 옮겼다. 밑줄 하나(_x_)는 snake_case 를 깨뜨리므로 보지 않는다.
    private static let inlinePatterns: [NSRegularExpression] = [
        "(`+)(?!`)[\\s\\S]*?[^`]\\1(?!`)",
        "\\*\\*(?![\\s*])[\\s\\S]*?[^\\s*]\\*\\*",
        "__(?![\\s_])[\\s\\S]*?[^\\s_]__",
        "~~(?![\\s~])[\\s\\S]*?[^\\s~]~~",
        "(?<!\\*)\\*(?![\\s*])[^*\\n]*?[^\\s*]\\*(?!\\*)",
        "(?<!!)\\[[^\\[\\]\\n]+\\]\\(https?://[^\\s()<>]+(?:\\([^\\s()<>]*\\)[^\\s()<>]*)*\\)",
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    static func hasInlineFormatting(_ text: String) -> Bool {
        guard hasInlineMarkup(text) else { return false }
        let whole = NSRange(text.startIndex..<text.endIndex, in: text)
        return inlinePatterns.contains { $0.firstMatch(in: text, range: whole) != nil }
    }

    static func cells(_ row: String) -> [String] {
        var s = Substring(row.trimmingCharacters(in: .whitespaces))
        if s.hasPrefix("|") { s = s.dropFirst() }
        if s.hasSuffix("|") && !s.hasSuffix("\\|") { s = s.dropLast() }
        // `\|` 는 칸 안의 글자.
        let placeholder = "\u{0}"
        let protected = s.replacingOccurrences(of: "\\|", with: placeholder)
        return protected.components(separatedBy: "|").map {
            $0.replacingOccurrences(of: placeholder, with: "|").trimmingCharacters(in: .whitespaces)
        }
    }

    static func normalize(_ row: [String], to width: Int) -> [String] {
        guard width > 0 else { return row }
        if row.count >= width { return Array(row.prefix(width)) }
        return row + Array(repeating: "", count: width - row.count)
    }

    static func isTableSeparator(_ line: String) -> Bool {
        let parts = cells(line)
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { part in
            var p = Substring(part)
            if p.hasPrefix(":") { p = p.dropFirst() }
            if p.hasSuffix(":") { p = p.dropLast() }
            return p.count >= 3 && p.allSatisfy { $0 == "-" }
        }
    }

    static func headingLevel(_ trimmed: String) -> Int? {
        let hashes = trimmed.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        return rest.first == " " ? hashes : nil
    }

    static func isRule(_ trimmed: String) -> Bool {
        let compact = trimmed.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3, let c = compact.first, "-*_".contains(c) else { return false }
        return compact.allSatisfy { $0 == c }
    }

    static func listItem(_ line: String) -> ListItem? {
        let indent = line.prefix(while: { $0 == " " || $0 == "\t" }).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let body = line.drop(while: { $0 == " " || $0 == "\t" })
        let level = min(indent / 2, 4)
        if let first = body.first, "-*•+".contains(first), body.dropFirst().first == " " {
            return ListItem(level: level, marker: nil, text: body.dropFirst(2).trimmingCharacters(in: .whitespaces))
        }
        let digits = body.prefix(while: { $0.isASCII && $0.isNumber })
        if (1...3).contains(digits.count) {
            let after = body.dropFirst(digits.count)
            if let p = after.first, p == "." || p == ")", after.dropFirst().first == " " {
                return ListItem(level: level, marker: "\(digits)\(p)", text: after.dropFirst(2).trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }
}
