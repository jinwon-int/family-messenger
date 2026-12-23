// 「내 차례」 하나를 화면에서 한 줄로 부르는 글(규격 AGENT-CHOICES-V1.md §7.3, 「A 둘레」) — 「하나만 선택 · 3개」 같은 설명이 아니라 질문 문장이다.
// 방 목록의 미리보기가 쓴다. 화면에 보일 글만 정한다: 카드 판정과 보내는 글에는 쓰지 않는다.
// 웹 `agent-choices.js` turnQuestion · shownLabel 과 같은 답(공유 벡터 `agent-choices-vectors.json` `turnQuestion`).
// 정규식 대신 유니코드 스칼라를 직접 훑는다(까닭은 AgentChoices.swift 머리말).
import Foundation

extension AgentChoices {
    /// 직접 답변 → 질문 · 허락 요청 → 요청 글(없으면 빈 글 — 화면이 번호로 부른다) · 선택 카드 → 그 글의 질문 문장, 없으면 대표 선택지
    /// (권장이 먼저, 「(권장)」은 뗀다). `records` = 그 방의 글.
    public static func turnQuestion(_ turn: Turn, in records: [MessageRecord]) -> String {
        switch turn {
        case .ask(_, let question): return question
        case .approval(_, _, let label): return label
        case .choice(let seq, let answer):
            guard let body = records.last(where: { $0.seq == seq })?.body, let question = questionText(body) else {
                return shownLabel(answer.label)
            }
            return question
        }
    }

    /// 화면에 보일 선택지 글: 앞의 「(권장)」은 알약이 대신한다. 보내는 글은 라벨 그대로다.
    public static func shownLabel(_ label: String) -> String {
        let scalars = Array(label.unicodeScalars)
        guard scalars.starts(with: recommendedPrefix) else { return label }
        let rest = trimmed(scalars[recommendedPrefix.count...])
        return rest.isEmpty ? emptyLabel : string(rest)
    }

    /// 선택지가 든 글의 질문 문장: ① 머리줄에 같이 적은 문장 ② 머리줄 바로 위 문단의 문장. 없으면 nil.
    static func questionText(_ body: String) -> String? {
        questionMemo.value(for: body, compute: questionTextUncached)
    }

    private static let questionMemo = TextMemo<String?>(name: "question")

    static func questionTextUncached(_ body: String) -> String? {
        let lines = splitLines(body)
        guard let block = explicitBlock(lines) else { return nil }
        if let question = askingSentence(headerRest(lines[block.header])) { return question }
        let above = lines[..<block.header].map { string($0) }.joined(separator: "\n")
        guard case .paragraph(let paragraph)? = AgentMarkdown.parse(above).last else { return nil }
        return askingSentence(Array(paragraph.unicodeScalars))
    }

    // MARK: - 머리줄

    /// 머리줄이 카드의 종류를 말하는 낱말. 긴 것이 먼저다(왼쪽부터 처음 맞는 것을 뺀다). 영문은 소문자로 비교한다.
    private static let headerWords: [[Unicode.Scalar]] = [
        "[답변 필요]", "[answer needed]", "여러 개 선택 가능", "여러 개 선택", "하나만 선택", "하나만", "여러 개", "choose one", "pick one", "one only",
    ].map { Array($0.unicodeScalars) }

    /// 머리 낱말을 뺀 자리에 남는 구분 기호.
    private static let headerLead = Set(" \t#>*_·:,—–-".unicodeScalars)

    /// 머리줄에서 머리 낱말과 빈 괄호, 앞의 구분 기호를 뺀 나머지.
    static func headerRest(_ line: [Unicode.Scalar]) -> [Unicode.Scalar] {
        let lower = line.map(asciiLowercased)
        var plain: [Unicode.Scalar] = []
        var i = 0
        while i < line.count {
            if let word = headerWords.first(where: { lower[i...].starts(with: $0) }) {
                plain.append(" ")
                i += word.count
            } else {
                plain.append(line[i])
                i += 1
            }
        }
        var rest: [Unicode.Scalar] = []
        i = 0
        while i < plain.count {
            if plain[i] == "(" {
                var close = i + 1
                while close < plain.count, isSpaceOrTab(plain[close]) { close += 1 }
                if close < plain.count, plain[close] == ")" {
                    rest.append(" ")
                    i = close + 1
                    continue
                }
            }
            rest.append(plain[i])
            i += 1
        }
        return Array(rest.drop(while: { headerLead.contains($0) }))
    }

    // MARK: - 질문 문장

    private static let sentenceEnds = Set(".!?。？！".unicodeScalars)
    private static let sentenceClosers = Set(")]」』”\"'".unicodeScalars)
    /// 문장 끝에서 떼고 보는 글자 — 물음표는 남긴다(묻는 문장의 표시다).
    private static let sentenceTail = Set(".!。！)]」』”\"' \t".unicodeScalars)
    /// 묻는 문장의 끝.
    private static let asking: [[Unicode.Scalar]] = ["?", "？", "까요", "나요", "가요"].map { Array($0.unicodeScalars) }
    /// 해 달라는 문장의 끝.
    private static let requesting: [[Unicode.Scalar]] = [
        "세요", "십시오", "바랍니다", "부탁드립니다", "부탁합니다", "부탁드려요",
    ].map { Array($0.unicodeScalars) }

    /// 글에서 질문 문장 하나: 묻는 문장이 먼저, 없으면 해 달라는 문장. 없으면 nil.
    static func askingSentence(_ text: [Unicode.Scalar]) -> String? {
        let all = sentences(Array(cleanLabel(removingLinks(text)).unicodeScalars))
        let found = all.first { ends($0, with: asking) } ?? all.first { ends($0, with: requesting) }
        return found.map { string($0) }
    }

    /// 마침표 뒤의 공백에서만 나눈다(판 번호 `0.1.0` 을 자르지 않게). 양끝 공백을 떼고 빈 것은 버린다.
    private static func sentences(_ text: [Unicode.Scalar]) -> [[Unicode.Scalar]] {
        var out: [[Unicode.Scalar]] = []
        var current: [Unicode.Scalar] = []
        func finish() {
            let sentence = trimmed(current[...])
            if !sentence.isEmpty { out.append(sentence) }
            current = []
        }
        var i = 0
        while i < text.count {
            let mark = text[i]
            current.append(mark)
            i += 1
            guard sentenceEnds.contains(mark) else { continue }
            while i < text.count, sentenceClosers.contains(text[i]) {
                current.append(text[i])
                i += 1
            }
            if i < text.count, isSpaceOrTab(text[i]) { finish() }
        }
        finish()
        return out
    }

    private static func ends(_ sentence: [Unicode.Scalar], with endings: [[Unicode.Scalar]]) -> Bool {
        var count = sentence.count
        while count > 0, sentenceTail.contains(sentence[count - 1]) { count -= 1 }
        let bare = sentence[..<count]
        return endings.contains { bare.count >= $0.count && Array(bare.suffix($0.count)) == $0 }
    }

    /// `[글](주소)` · `![글](주소)` → 글만. 주소에는 괄호와 공백이 없다.
    private static func removingLinks(_ text: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        var i = 0
        while i < text.count {
            if let link = link(text, at: text[i] == "!" ? i + 1 : i) {
                out.append(contentsOf: link.text)
                i = link.end
            } else {
                out.append(text[i])
                i += 1
            }
        }
        return out
    }

    private static func link(_ text: [Unicode.Scalar], at open: Int) -> (text: ArraySlice<Unicode.Scalar>, end: Int)? {
        guard open < text.count, text[open] == "[" else { return nil }
        var close = open + 1
        while close < text.count, text[close] != "]", text[close] != "\n" { close += 1 }
        guard close + 1 < text.count, text[close] == "]", text[close + 1] == "(" else { return nil }
        var end = close + 2
        while end < text.count, text[end] != "(", text[end] != ")", !isAnySpace(text[end]) { end += 1 }
        guard end < text.count, text[end] == ")" else { return nil }
        return (text: text[(open + 1)..<close], end: end + 1)
    }

    /// JS `\s` · `trim()` 의 공백(전각 공백 · 줄 나눔 기호 포함).
    private static func isAnySpace(_ s: Unicode.Scalar) -> Bool {
        (s.properties.isWhitespace && s.value != 0x85) || s.value == 0xFEFF
    }

    private static func trimmed(_ text: ArraySlice<Unicode.Scalar>) -> [Unicode.Scalar] {
        var rest = text.drop(while: isAnySpace)
        while let last = rest.last, isAnySpace(last) { rest.removeLast() }
        return Array(rest)
    }

    private static func string(_ scalars: [Unicode.Scalar]) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }
}
