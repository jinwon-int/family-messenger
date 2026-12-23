// 내 글이 부른 에이전트(「A 둘레」, #1174). 여럿이 쓰는 방에서는 이름을 부른 에이전트만 답하므로, 누구를 부른 글인지 내 말풍선에 보인다:
// 글 속 이름은 굵게 앞에 표지를 찍고(조사는 그대로), 말풍선 아래에 「하람에게」. 판정은 봇과 같은 Core `Mention` 이고 표시 전용이다 — 누가 답할지는
// 봇이 정한다(웹 strings.js `callableAgents` · mention.js 와 같은 규칙).
import SwiftUI
import FamilyMLSCore

/// 이 방에서 이름을 불러 말을 걸 수 있는 에이전트. 개인방(1:1)은 부르지 않아도 답하므로 비어 있다.
final class CalledAgents: Equatable {
    struct Agent: Equatable {
        /// 보여 줄 이름.
        let name: String
        /// 봇이 알아듣는 이름.
        let words: [String]
    }

    static let none = CalledAgents([])

    private let agents: [Agent]
    private let words: [String]
    /// 방을 다시 그릴 때마다 긴 글을 다시 훑지 않는다. 부를 수 있는 이름이 바뀌면 이 값이 통째로 새로 만들어진다.
    private let found = TextMemo<[Mention.Match]>(name: "called", registered: false)

    init(_ agents: [Agent]) {
        self.agents = agents.filter { !$0.words.isEmpty }
        words = self.agents.flatMap(\.words)
    }

    convenience init(roster: RoomRoster, names: PersonNames) {
        self.init(roster.callable.map { agent in
            Agent(name: agent.devices.first.map { names.participant(device: $0) } ?? agent.key, words: Self.words(node: agent.key))
        })
    }

    static func == (a: CalledAgents, b: CalledAgents) -> Bool { a === b || a.agents == b.agents }

    var isEmpty: Bool { agents.isEmpty }

    /// 글에서 이름을 부른 자리(앞에서부터).
    func matches(in text: String) -> [Mention.Match] {
        isEmpty ? [] : found.value(for: text) { Mention.matches($0, wakeWords: words) }
    }

    /// 글이 부른 에이전트의 이름. 부른 차례대로, 같은 에이전트는 한 번.
    func names(in text: String) -> [String] {
        matches(in: text).reduce(into: []) { names, match in
            guard let agent = agents.first(where: { $0.words.contains(match.word) }), !names.contains(agent.name) else { return }
            names.append(agent.name)
        }
    }

    /// 봇이 알아듣는 이름: 고정 이름표에서 앞뒤 이모지 · 계정 마커를 뗀 것과 노드 이름. 앱에서 바꾼 닉네임은 봇이 모르므로 넣지 않는다 —
    /// 답하지 않을 이름에 표지를 붙이지 않는다.
    static func words(node: String, table: [String: String] = Strings.agentNames) -> [String] {
        let isMark: (Character) -> Bool = { !$0.isLetter && !$0.isNumber }
        var name = Substring(table[node] ?? "").drop(while: isMark)
        while let last = name.last, isMark(last) { name.removeLast() }
        return (name == node ? [node] : [String(name), node]).filter { !$0.isEmpty }
    }
}

/// 부른 이름을 글 속에 그리는 법. 서식 글의 구간(`InlineMarkdown`)에도 같은 표지가 찍히게 환경값으로 내린다.
struct CalledInk: Equatable {
    let agents: CalledAgents
    /// 이름과 그 앞 표지의 색. 내 말풍선 위와 빈 면(보내는 중) 위에서 다르다.
    let name: Color
    let mark: Color
    /// 낮불의 에이전트 표지는 마름모다.
    let diamond: Bool
    /// 표지의 글자 크기(글자 크기 설정을 따라 커진 값).
    let size: CGFloat

    /// 글을 한 `Text` 로. 부른 이름이 없으면 글 그대로다.
    func text(_ source: String) -> Text {
        let matches = agents.matches(in: source)
        guard !matches.isEmpty else { return Text(verbatim: source) }
        var out = Text(verbatim: "")
        var at = source.startIndex
        for match in matches {
            let dot = Text(Image(systemName: diamond ? "diamond.fill" : "circle.fill"))
                .font(.system(size: diamond ? size * 1.25 : size))
                .baselineOffset(diamond ? size * 0.3 : size * 0.44)
                .foregroundColor(mark)
            // 줄을 바꾸지 않는 빈칸 — 표지와 이름이 갈라지지 않는다.
            let called = Text(verbatim: "\u{00A0}\(source[match.range])").bold().foregroundColor(name)
            out = Text("\(out)\(Text(verbatim: String(source[at..<match.range.lowerBound])))\(dot)\(called)")
            at = match.range.upperBound
        }
        return Text("\(out)\(Text(verbatim: String(source[at...])))")
    }

    /// 링크가 든 평문: 링크는 그대로 두고 나머지 구간에서만 부른 이름을 찾는다.
    func text(_ source: AttributedString) -> Text {
        source.runs.reduce(Text(verbatim: "")) { out, run in
            let piece = run.link == nil ? text(String(source[run.range].characters)) : Text(AttributedString(source[run.range]))
            return Text("\(out)\(piece)")
        }
    }
}

private struct CalledInkKey: EnvironmentKey {
    static let defaultValue: CalledInk? = nil
}

extension EnvironmentValues {
    /// 부른 이름에 표지를 찍을 글인가(에이전트를 부른 내 글만). nil 이면 찍지 않는다.
    var calledInk: CalledInk? {
        get { self[CalledInkKey.self] }
        set { self[CalledInkKey.self] = newValue }
    }
}
