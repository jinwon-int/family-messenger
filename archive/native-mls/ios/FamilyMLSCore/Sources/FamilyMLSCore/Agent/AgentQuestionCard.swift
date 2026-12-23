// 질문 카드에 담을 글(규격 AGENT-CHOICES-V1.md §3 · §10.6, 「A 둘레」) — 질문 글과 선택지를 카드 한 장에 합치고, 답한 글은 고른 답만 보인다.
// 화면에 보일 글만 정한다: 카드 판정과 답 판정, 보내는 글에는 쓰지 않는다.
// 웹 `agent-choices.js` choiceLayout · questionAnswer 와 같은 답(공유 벡터 `agent-question-card-vectors.json`).
// 정규식 대신 유니코드 스칼라를 직접 훑는다(까닭은 AgentChoices.swift 머리말).
import Foundation

extension AgentChoices {
    /// 선택지가 든 글을 카드 한 장에 나눠 담을 조각. 카드 머리가 대신하는 머리줄 「[답변 필요] 하나만 선택 · 3개」 말고는 글을 버리지 않는다.
    public struct Layout: Equatable {
        public struct Part: Equatable {
            public let text: String
            /// 굵게 보일 질문인가.
            public let main: Bool

            public init(text: String, main: Bool) {
                self.text = text
                self.main = main
            }
        }

        /// 질문 문장(서식 기호를 걷은 글): ① 머리줄에 같이 적은 문장 ② 머리줄 바로 위 문단의 문장. 없으면 nil.
        public let question: String?
        /// 질문 문단 위의 글 — 보고서면 화면이 카드 밖에 따로 그린다.
        public let above: String
        /// 질문 문단과 머리줄에 덧붙은 글.
        public let parts: [Part]
        /// 번호 → 그 선택지 아래에 들여쓴 글(라벨에는 들지 않는다).
        public let more: [Int: String]
        /// 선택지 아래의 글.
        public let below: String
        /// 머리줄과 선택지를 뺀 글 — 알림 카드의 본문.
        public let rest: String
        /// 머리줄만 뺀 글 — 답한 뒤의 보통 말풍선.
        public let plain: String

        /// 질문 문단과 선택지를 뺀 위아래의 글 — 보고서인지는 이것으로 정한다.
        public var around: String { [above, below].filter { !$0.isEmpty }.joined(separator: "\n\n") }
    }

    /// 에이전트 글 → 카드에 담을 조각. 선택지(§5 명시 블록)가 없으면 nil. 같은 글은 한 번만 나눈다(`TextMemo`).
    public static func layout(_ body: String) -> Layout? {
        layoutMemo.value(for: body, compute: layoutUncached)
    }

    private static let layoutMemo = TextMemo<Layout?>(name: "choice-layout")

    static func layoutUncached(_ body: String) -> Layout? {
        let lines = splitLines(body)
        guard let block = explicitBlock(lines) else { return nil }
        let above = lines[..<block.header]
        let header = headerRest(lines[block.header])
        let note = [tidy(droppingTail(header))].filter { !$0.isEmpty && !isCountOnly($0) }

        var from = block.header   // 여기부터 머리줄까지가 질문 문단이다
        var split = splitQuestion(header)
        var parts: [Piece] = []
        if let split {
            parts = split.parts.map { Piece(text: droppingTail(Array($0.text.drop { headerLead.contains($0) })), main: $0.main) }
        } else {
            if case .paragraph(let paragraph)? = AgentMarkdown.parse(string(Array(above.joined(separator: ["\n"])))).last {
                let text = Array(paragraph.unicodeScalars)
                split = splitQuestion(text)
                if let split {
                    var end = block.header
                    while end > 0, isBlank(lines[end - 1]) { end -= 1 }
                    from = end - (text.filter { $0 == "\n" }.count + 1)
                    parts = split.parts
                }
            }
            parts += note.map { Piece(text: $0, main: false) }
        }

        return Layout(
            question: split.map { string($0.question) },
            above: joined(lines[..<from]),
            parts: parts.map { Layout.Part(text: string(tidy($0.text)), main: $0.main) }.filter { !$0.text.isEmpty },
            more: block.more.mapValues { joined($0[...]) },
            below: joined(lines[block.end...]),
            rest: joined(above + note + lines[block.end...]),
            plain: joined(above + note + lines[(block.header + 1)...])
        )
    }

    // MARK: - 질문 문단 나누기

    private struct Piece {
        let text: [Unicode.Scalar]
        let main: Bool
    }

    /// 글 한 덩이 → 앞 글 · 질문 · 뒤 글. 질문 문장이 없으면 nil, 원문에서 그 자리를 못 찾으면(링크 글자 안에서 문장이 나뉘는 글) 나누지 않는다.
    private static func splitQuestion(_ text: [Unicode.Scalar]) -> (question: [Unicode.Scalar], parts: [Piece])? {
        guard let question = askingSentence(text).map({ Array($0.unicodeScalars) }) else { return nil }
        var from = 0
        for end in rawSentenceEnds(text) + [text.count] {
            if trimmed(plain(Array(text[from..<end]))[...]) == question {
                return (question, [Piece(text: Array(text[..<from]), main: false), Piece(text: Array(text[from..<end]), main: true),
                                   Piece(text: Array(text[end...]), main: false)])
            }
            from = end
        }
        return (question, [Piece(text: text, main: false)])
    }

    /// 문장이 끝나는 자리를 서식 기호가 남은 원문에서 찾는다: 마침표 · 닫는 기호와 서식 기호 · 공백.
    private static func rawSentenceEnds(_ text: [Unicode.Scalar]) -> [Int] {
        var ends: [Int] = []
        var i = 0
        while i < text.count {
            guard sentenceEnds.contains(text[i]) else {
                i += 1
                continue
            }
            i += 1
            while i < text.count, sentenceClosers.contains(text[i]) || text[i] == "*" || text[i] == "_" || text[i] == "`" { i += 1 }
            if i < text.count, isSpaceOrNewline(text[i]) { ends.append(i) }
        }
        return ends
    }

    private static let pairedMarks: [[Unicode.Scalar]] = [["*", "*"], ["_", "_"], ["`"]]

    /// 문장을 나누면 굵게 · 코드 · 링크 기호의 짝이 갈라질 수 있다 — 그런 조각은 기호를 걷은 글로 보인다.
    private static func tidy(_ text: [Unicode.Scalar]) -> [Unicode.Scalar] {
        let paired = pairedMarks.allSatisfy { count(of: $0, in: text).isMultiple(of: 2) }
            && count(of: ["["], in: text) == count(of: ["]"], in: text)
        return paired ? trimmed(text[...]) : plain(text)
    }

    /// 겹치지 않게 왼쪽부터 센다.
    private static func count(of mark: [Unicode.Scalar], in text: [Unicode.Scalar]) -> Int {
        var found = 0
        var i = 0
        while i + mark.count <= text.count {
            if text[i..<(i + mark.count)].elementsEqual(mark) {
                found += 1
                i += mark.count
            } else {
                i += 1
            }
        }
        return found
    }

    /// 끝에 남은 구분 기호를 뗀다(`#` 과 `>` 는 글의 일부다).
    private static func droppingTail(_ text: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var rest = text
        while let last = rest.last, headerLead.contains(last), last != "#", last != ">" { rest.removeLast() }
        return rest
    }

    /// 「하나만 선택 · 3개」의 개수.
    private static func isCountOnly(_ text: [Unicode.Scalar]) -> Bool {
        text.count > 1 && text.last == "개" && text.dropLast().allSatisfy { digitValue($0) != nil }
    }

    /// 줄들을 한 글로. 앞의 빈 줄과 끝의 공백 · 빈 줄은 뗀다(첫 줄의 들여쓰기는 남는다).
    private static func joined(_ lines: ArraySlice<[Unicode.Scalar]>) -> String {
        var rest = lines
        while rest.count > 1, let first = rest.first, isBlank(first) { rest.removeFirst() }
        var text = Array(rest.joined(separator: ["\n"]))
        while let last = text.last, isSpaceOrNewline(last) { text.removeLast() }
        return string(text)
    }

    // MARK: - 질문에 답한 내 글(규격 §10.6)

    /// 질문 카드가 보낸 답을 화면에 보일 꼴.
    public struct QuestionAnswer: Equatable {
        /// 답한 질문의 번호.
        public let seq: Int64
        /// 인용을 뗀 답 본문.
        public let body: String
        /// 고른 선택지 글(`N. (권장) 라벨` → 라벨)이나 「답변 안 함」. 손으로 쓴 답이면 nil 이고 `body` 를 보인다.
        public let picks: [String]?

        public init(seq: Int64, body: String, picks: [String]?) {
            self.seq = seq
            self.body = body
            self.picks = picks
        }
    }

    /// 질문에 답한 글이면 그 번호와 답, 아니면 nil. 다른 글에 단 답장의 번호는 질문 번호가 아니다.
    /// 번호가 없는 옛 인용(§9.2)은 질문 글이 거기에만 있으므로 nil 이다(글 그대로 보인다).
    public static func questionAnswer(_ text: String) -> QuestionAnswer? {
        guard quotesQuestion(text) else { return nil }
        let ref = quoteRef(text)
        guard let seq = ref.seq, !trimmed(Array(ref.body.unicodeScalars)[...]).isEmpty else { return nil }
        if isDismiss(ref.body) { return QuestionAnswer(seq: seq, body: ref.body, picks: [dismissText]) }
        let lines = splitLines(ref.body).filter { !isBlank($0) }
        let items = lines.compactMap(itemLine)
        return QuestionAnswer(seq: seq, body: ref.body, picks: items.count == lines.count ? items.map { shownLabel(cleanLabel($0.rest)) } : nil)
    }

    private static let questionQuotes: [[Unicode.Scalar]] = [": [답변 필요]", ": [직접 답변]"].map { Array($0.unicodeScalars) }

    /// 질문 카드가 붙인 인용 머리(§9.2 · §10.3)로 시작하는가: `> 이름 #번호: [답변 필요] …`.
    private static func quotesQuestion(_ text: String) -> Bool {
        let head = Array(text.unicodeScalars.prefix { $0 != "\r" && $0 != "\n" })
        guard head.starts(with: [">", " "]) else { return false }
        return questionQuotes.contains { scalarsContain(Array(head.dropFirst(2)), $0) }
    }
}
