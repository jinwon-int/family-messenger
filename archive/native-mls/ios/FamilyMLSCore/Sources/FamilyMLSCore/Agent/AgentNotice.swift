// 에이전트 글 → 알림 본문(#1184). 대화 화면이 그려 주는 서식 기호(`**` · 백틱 · `#` · 링크 주소)와 앱이 읽는 줄(「대체」 · 스킬 · `[음성]`
// 머리글)은 알림에서 글자로 보이므로 뺀다. 줄바꿈 · 목록 기호 · 번호는 남긴다 — 선택지 번호는 알림 버튼([1번])과 짝이다.
// 알림에 보이는 글만 바꾼다: 방에 저장한 글, 결정 버튼 판정, 버튼이 보내는 글은 원문 그대로다.
// 공유 벡터 tests/fixtures/agent-notice-vectors.json 이 Android `AgentNotice.kt` 와 같은 답을 고정한다.
import Foundation

public enum AgentNotice {
    /// Siri 가 소리로 읽을 줄의 머리글(ccc-node #3253).
    static let voiceHeader = "[음성]"

    /// 알림 본문. 남는 글자가 없으면 빈 문자열 — 호출 쪽이 기본 문구를 쓴다. `AgentMarkdown.maxSource` 를 넘는 글은 그대로 둔다.
    public static func text(_ source: String) -> String {
        guard source.utf16.count <= AgentMarkdown.maxSource else { return source }
        let body = AgentSkills.split(source).body.replacingOccurrences(of: "\r\n", with: "\n")
        var lines: [String] = []
        var fenced = false
        for raw in body.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { fenced.toggle(); continue }
            if line.isEmpty { continue }
            if fenced { lines.append(line); continue }
            if AgentMarkdown.isRule(line) || AgentChoices.supersede(line) != nil { continue }
            let shown = line.hasPrefix("|") ? row(line) : plain(line)
            if !shown.isEmpty { lines.append(shown) }
        }
        return lines.joined(separator: "\n")
    }

    /// 표 한 줄 → 칸을 ` · ` 로 이은 글. 구분줄은 빈 글.
    private static func row(_ line: String) -> String {
        if AgentMarkdown.isTableSeparator(line) { return "" }
        return AgentMarkdown.cells(line).map(unmarked).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// 줄머리의 제목 · 인용 기호와 `[음성]` 머리글, 줄 안 서식을 뺀 글.
    private static func plain(_ line: String) -> String {
        let bare = line.replacingOccurrences(of: "^(?:#{1,6}[ \\t]+|(?:>[ \\t]?)+)", with: "", options: .regularExpression)
        let text = unmarked(bare)
        return (text.hasPrefix(voiceHeader) ? String(text.dropFirst(voiceHeader.count)) : text).trimmingCharacters(in: .whitespaces)
    }

    /// 줄 안 서식 — 짝이 맞는 기호만 뺀다(`AgentMarkdown.hasInlineFormatting` 과 같은 규칙). 링크는 글자만 남긴다. 코드 조각은 먼저 떼어 두었다가
    /// 되돌린다: 그 안의 `*` · `__` 는 서식이 아니라 글자다.
    private static func unmarked(_ text: String) -> String {
        guard AgentMarkdown.hasInlineMarkup(text) else { return text }
        var rest = text.replacingOccurrences(of: slot, with: "")
        var codes: [String] = []
        while let span = rest.range(of: codeSpan, options: .regularExpression) {
            let ticks = rest[span].prefix(while: { $0 == "`" }).count
            codes.append(String(rest[span].dropFirst(ticks).dropLast(ticks)))
            rest.replaceSubrange(span, with: slot)
        }
        for rule in emphasis { rest = rest.replacingOccurrences(of: rule, with: "$1", options: .regularExpression) }
        return zip(rest.components(separatedBy: slot), codes + [""]).map { $0 + $1 }.joined()
    }

    /// 떼어 둔 코드 조각의 자리(사용자 정의 영역 글자 — 원문에 있으면 먼저 지운다).
    private static let slot = "\u{E000}"
    private static let codeSpan = "(`+)(?!`)[\\s\\S]*?[^`]\\1(?!`)"
    /// 남길 글이 1번 묶음인 서식: 링크 · 그림, 굵게 둘, 취소선, 기울임.
    private static let emphasis = [
        "!?\\[([^\\[\\]\\n]+)\\]\\([^\\s()<>]+(?:\\([^\\s()<>]*\\)[^\\s()<>]*)*\\)",
        "\\*\\*(?![\\s*])([\\s\\S]*?[^\\s*])\\*\\*",
        "__(?![\\s_])([\\s\\S]*?[^\\s_])__",
        "~~(?![\\s~])([\\s\\S]*?[^\\s~])~~",
        "(?<!\\*)\\*(?![\\s*])([^*\\n]*?[^\\s*])\\*(?!\\*)",
    ]
}
