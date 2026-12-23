// 「내 차례」 카드(「A 둘레」, #1174): 에이전트의 질문 · 허락 요청 · 알림 확인. 질문 글과 고를 것이 카드 한 장에 함께 있고, 답하면 보통 말풍선으로 돌아간다.
// 무엇을 담을지는 Core(`MessageShape` · `AgentChoices.layout`)가, 조각을 놓는 순서는 행(`MessageRow`)이 정한다. 여기는 조각을 그린다.
// 불색은 누를 것에만 쓴다: 보내기 · 답 쓰기는 `primary`(낮불에서 주황이 남는 자리), 알약 · 고른 칸 · 허락은 `accent`(낮불은 먹).
import SwiftUI
import FamilyMLSCore

// MARK: 카드 틀

/// 카드: 말풍선과 같은 면과 모서리에 불빛 테두리. 첫 줄은 「내 차례」 알약 · 종류 · 번호.
struct TurnCard<Content: View>: View {
    let kind: String
    /// 질문은 「Q305」, 허락 요청은 「#11」. 번호로 답하지 않는 질문에는 없다.
    var number: String?
    /// 알림 봇이 묻는가 — 에이전트의 파랑 대신 남의 말풍선 면이다.
    var service = false
    @ViewBuilder let content: () -> Content
    @Environment(\.hande) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: service ? 10 : 12) {
            TurnHead(kind: kind, number: number)
            content()
        }
        .padding(.bottom, service ? 4 : 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(BubbleBox(face: p.bubble(.asking(service: service)), insetX: 18, insetY: service ? 14 : 16))
        .accessibilityElement(children: .contain)
    }
}

/// 카드의 첫 줄. 큰 글자에서 한 줄에 넘치면 알약만 위로 올라간다.
private struct TurnHead: View {
    let kind: String
    let number: String?
    @Environment(\.hande) private var p

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                TurnPill()
                words
            }
            VStack(alignment: .leading, spacing: 8) {
                TurnPill()
                words
            }
        }
        .font(.footnote)
        .foregroundStyle(p.text2)
        .accessibilityElement(children: .combine)
    }

    private var words: some View {
        HStack(spacing: 10) {
            Text(kind).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
            if let number { Text(number).monospacedDigit().fixedSize().accessibilityIdentifier("turn-q") }
        }
    }
}

/// 차례 알약: 높이 24 · 13/700. 「내 차례」(카드 머리 · 도크 · 목록 맨 위)와 방 줄의 「답변 필요」가 같은 모양이다.
struct TurnPill: View {
    var text = Strings.turnPill
    var testID = "turn-pill"
    @Environment(\.hande) private var p

    var body: some View {
        Text(text)
            .font(.footnote.weight(.bold))
            .foregroundStyle(p.onAccent)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .frame(minHeight: 24)
            .background(Capsule().fill(p.accent))
            .fixedSize()
            .accessibilityIdentifier(testID)
    }
}

// MARK: 질문 글

/// 카드 안의 글 한 덩이. 에이전트의 글은 서식을 풀고, 알림 봇의 글은 글 그대로 둔다(누를 수 있는 링크만 걸려 있다).
enum TurnWords {
    case blocks([AgentMarkdown.Block])
    case plain(AttributedString)

    /// 첫 덩이와 끝 덩이가 문단인가.
    fileprivate var startsWithParagraph: Bool {
        if case .blocks(let blocks) = self { return Self.isParagraph(blocks.first) }
        return true
    }
    fileprivate var endsWithParagraph: Bool {
        if case .blocks(let blocks) = self { return Self.isParagraph(blocks.last) }
        return true
    }

    private static func isParagraph(_ block: AgentMarkdown.Block?) -> Bool {
        if case .paragraph? = block { return true }
        return false
    }
}

struct TurnWordsView: View {
    let words: TurnWords
    var font = Font.callout

    var body: some View {
        switch words {
        case .blocks(let blocks): MarkdownBlocksView(blocks: blocks, font: font)
        case .plain(let text): Text(text).font(font)
        }
    }
}

/// 질문 글. 묻는 문장만 굵고 둘레의 글은 한 단계 옅다 — 묻는 문장이 따로 없으면 모두 본문 그대로다.
struct TurnText: View {
    struct Piece {
        let words: TurnWords
        var question = false
    }

    let pieces: [Piece]
    @Environment(\.hande) private var p
    @Environment(\.bubbleTone) private var tone

    var body: some View {
        let ink = p.ink(tone)
        let asks = pieces.contains { $0.question }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(pieces.enumerated()), id: \.offset) { index, piece in
                TurnWordsView(words: piece.words, font: piece.question ? .callout.weight(.bold) : .callout)
                    .foregroundStyle(asks && !piece.question ? ink.soft : ink.text)
                    .padding(.top, gap(before: index))
            }
        }
        .padding(.vertical, 2)
    }

    /// 질문과 바로 이어지는 문단은 한 문단처럼 붙는다.
    private func gap(before index: Int) -> CGFloat {
        guard index > 0 else { return 0 }
        let above = pieces[index - 1], below = pieces[index]
        let joined = (above.question || below.question) && above.words.endsWithParagraph && below.words.startsWithParagraph
        return joined ? 6 : 12
    }
}

// MARK: 선택지

/// 선택지 한 줄에 보일 것.
struct ChoiceLine: Identifiable {
    let number: Int
    /// 서식을 걷은 글. 줄 전체가 단추라서 글 속의 링크는 여기서 누를 수 없다.
    let text: String
    let recommended: Bool
    /// 줄 아래에 두는 글: 선택지 글에 들어 있던 링크, 들여쓴 글.
    var notes: [TurnWords] = []
    var id: Int { number }
}

/// 가로선만 그은 줄들. 줄 전체를 누르고, 고르는 칸은 하나만이면 동그라미, 여러 개면 네모다.
struct ChoiceList: View {
    let lines: [ChoiceLine]
    let mode: AgentChoices.Mode
    @Binding var selected: Set<Int>
    @Environment(\.hande) private var p
    @Environment(\.bubbleTone) private var tone
    @Environment(\.dynamicTypeSize) private var typeSize
    /// 고르는 칸과 번호가 차지하는 폭.
    @ScaledMetric(relativeTo: .callout) private var marks: CGFloat = 32

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: 0) {
                    row(line)
                    if !line.notes.isEmpty { notes(line.notes) }
                }
                .overlay(alignment: .top) {
                    Rectangle().fill(tone == .other ? p.sheetLine : p.agentInner).frame(height: p.lineWidth)
                }
            }
        }
    }

    private func row(_ line: ChoiceLine) -> some View {
        let picked = selected.contains(line.number)
        let one = mode == .one
        return Button {
            selected = Set(AgentChoices.toggle(selected: Array(selected), number: line.number, mode: mode))
        } label: {
            Text(verbatim: line.text)
        }
        .buttonStyle(ChoiceRowStyle(number: line.number, recommended: line.recommended, picked: picked, round: one))
        .accessibilityLabel(Strings.choiceRowA11y(line.number, label: line.text, recommended: line.recommended))
        .accessibilityValue(one ? Strings.choiceRadioA11yValue(picked) : Strings.choiceRowA11yValue(picked))
        .accessibilityHint(one ? Strings.choiceRadioA11yHint : Strings.choiceA11yHint)
        .accessibilityAddTraits(picked ? [.isSelected] : [])
    }

    private func notes(_ notes: [TurnWords]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(notes.enumerated()), id: \.offset) { _, words in
                TurnWordsView(words: words, font: .subheadline)
            }
        }
        .foregroundStyle(p.text2)
        // 선택지 글의 왼쪽에 맞춘다. 아주 큰 글자에서는 폭을 아낀다.
        .padding(.leading, typeSize.isAccessibilitySize ? 0 : marks + 24)
        .padding(.bottom, 12)
    }
}

/// 선택지 한 줄의 모양: 고르는 칸 · 번호 · 글 · 「권장」. 잠기면 고르지 않은 줄만 꺼진 글자와 점선 칸이 되고, 고른 줄은 그대로 남는다.
private struct ChoiceRowStyle: ButtonStyle {
    let number: Int
    let recommended: Bool
    let picked: Bool
    let round: Bool
    @Environment(\.hande) private var p
    @Environment(\.bubbleTone) private var tone
    @Environment(\.isEnabled) private var enabled
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeBody(configuration: Configuration) -> some View {
        let off = !enabled && !picked
        let large = typeSize.isAccessibilitySize
        let ink = p.ink(tone)
        return HStack(spacing: 12) {
            PickMark(round: round, picked: picked, pressed: configuration.isPressed, off: off)
            Text("\(number)")
                .font(.callout.weight(.semibold).monospacedDigit())
                .foregroundStyle(off ? p.disabledFg : ink.soft)
                .frame(minWidth: 10, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                if large, recommended { RecommendedPill() }
                configuration.label
                    .font(.callout)
                    .foregroundStyle(off ? p.disabledFg : ink.text)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !large, recommended { RecommendedPill() }
        }
        .lineSpacing(1.5)
        .padding(.vertical, 9)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

private struct RecommendedPill: View {
    @Environment(\.hande) private var p

    var body: some View {
        Text(Strings.choiceRecommended)
            .font(.footnote.weight(.bold))
            .foregroundStyle(p.recText)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .frame(minHeight: 24)
            .background(Capsule().fill(p.accentSoft))
            .overlay(Capsule().strokeBorder(p.isDay ? p.recText : .clear, lineWidth: p.lineWidth))
            .fixedSize()
    }
}

/// 고르는 칸 22: 여러 개면 네모에 체크, 하나만이면 동그라미에 점.
private struct PickMark: View {
    let round: Bool
    let picked: Bool
    let pressed: Bool
    let off: Bool
    @ScaledMetric(relativeTo: .callout) private var size: CGFloat = 22
    @Environment(\.hande) private var p

    var body: some View {
        let unit = size / 22
        // 칸 안은 밤에는 카드와 같은 면, 볕과 낮불에는 흰 면이다.
        let paper = p.edgeGlow == nil ? p.surface : p.agentSoft
        let line = picked || pressed ? p.accent : p.lineStrong
        let edge = StrokeStyle(lineWidth: 2 * unit, dash: off ? [4 * unit, 3 * unit] : [])
        Group {
            if round {
                Circle().fill(picked ? p.accent : paper)
                    .overlay {
                        if picked {
                            Circle().fill(paper).padding(2 * unit)
                            Circle().fill(p.accent).padding(6 * unit)
                        }
                    }
                    .overlay(Circle().strokeBorder(line, style: edge))
            } else {
                let box = RoundedRectangle(cornerRadius: 5 * unit)
                box.fill(picked ? p.accent : paper)
                    .overlay {
                        if picked { PickCheck().fill(paper).padding(2 * unit) }
                    }
                    .overlay(box.strokeBorder(line, style: edge))
            }
        }
        .frame(width: size, height: size)
    }
}

/// 네모 칸의 체크(웹 `.choice-check` 와 같은 모양).
private struct PickCheck: Shape {
    func path(in rect: CGRect) -> Path {
        let corners: [CGPoint] = [
            CGPoint(x: 0.12, y: 0.50), CGPoint(x: 0.24, y: 0.38), CGPoint(x: 0.42, y: 0.56),
            CGPoint(x: 0.76, y: 0.18), CGPoint(x: 0.88, y: 0.30), CGPoint(x: 0.42, y: 0.80),
        ]
        var path = Path()
        path.addLines(corners.map { CGPoint(x: rect.minX + rect.width * $0.x, y: rect.minY + rect.height * $0.y) })
        path.closeSubpath()
        return path
    }
}

/// 답한 질문의 말풍선 아래 한 줄: 「✓ 2번 선택 — 보류」 · 「— 답변 안 함」.
struct ChoiceResult: View {
    let text: String
    let testID: String
    /// 그 답을 내 다른 기기에서 보냈다.
    let elsewhere: Bool
    @Environment(\.hande) private var p
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                .truncationMode(.tail)
                .accessibilityIdentifier(testID)
            if elsewhere { Text(Strings.turnElsewhere).accessibilityIdentifier("choice-elsewhere") }
        }
        .font(.footnote)
        .foregroundStyle(p.text2)
        .padding(.horizontal, 4)
    }
}

// MARK: 단추

/// 카드와 도크의 단추. 보내기 · 답 쓰기는 `.send`, 허락 · 「질문으로 가기」는 `.primary`, 「답변 안 함」 · 거절은 `.secondary`.
struct TurnButtonStyle: ButtonStyle {
    let kind: HandePalette.ButtonKind
    /// 허락 카드의 두 단추는 한 단계 크다.
    var large = false
    var insetX: CGFloat = 20
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let face = p.buttonFace(kind, pressed: configuration.isPressed, enabled: enabled)
        let box = RoundedRectangle(cornerRadius: large ? Hande.radiusM : Hande.radiusS)
        let font = large ? Font.callout : Font.subheadline
        return configuration.label
            .font(font.weight(kind == .secondary ? .semibold : .bold))
            .foregroundStyle(face.text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, insetX)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: large ? 46 : 44)
            .background(box.fill(face.fill))
            .overlay(box.strokeBorder(face.stroke, style: face.strokeStyle))
            .contentShape(box)
    }
}

/// 답하는 단추는 넓게, 답하지 않는 단추는 제 글자만큼. 아주 큰 글자에서는 위아래로 놓는다.
struct TurnActions<Main: View, Other: View>: View {
    @ViewBuilder let main: () -> Main
    @ViewBuilder let other: () -> Other
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                main()
                other()
            }
        } else {
            HStack(spacing: 8) {
                main()
                other().fixedSize(horizontal: true, vertical: false)
            }
        }
    }
}

// MARK: 허락 요청

/// 허락 요청의 제목과 대상 · 내용 · 영향. 세 줄은 늘 모두 보인다 — 봇이 방 명령에만 보내고(#619), 그 밖의 요청은 제목뿐이다.
struct ApprovalDetails: View {
    let request: AgentApproval.Request
    /// 답한 뒤의 기록: 선과 여백을 걷고 한 단계 옅게 쓴다.
    var settled = false
    @Environment(\.hande) private var p
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var nameWidth: CGFloat = 36

    private struct Line: Identifiable {
        let name: String
        let value: String
        var id: String { name }
    }

    private var lines: [Line] {
        guard request.isStructured else { return [] }
        let all: [(name: String, value: String?)] = [
            (Strings.approvalTargetLabel, request.target),
            (Strings.approvalSummaryLabel, request.detail ?? request.summary),
            (Strings.approvalImpactLabel, request.impact),
        ]
        return all.compactMap { entry -> Line? in
            guard let value = entry.value, !value.isEmpty else { return nil }
            return Line(name: entry.name, value: value)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: settled ? 5 : 12) {
            if !request.summary.isEmpty { Text(request.summary).font(.callout.weight(settled ? .semibold : .bold)) }
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: settled ? 5 : 0) {
                    ForEach(lines) { line in
                        if settled {
                            row(line)
                        } else {
                            row(line)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 12)
                                .overlay(alignment: .top) { rule }
                        }
                    }
                }
                .overlay(alignment: .bottom) { if !settled { rule } }
            }
        }
    }

    @ViewBuilder private func row(_ line: Line) -> some View {
        let name = Text(line.name).font(.subheadline.weight(.semibold)).foregroundStyle(p.text2)
        let value = Text(line.value)
            .font(settled ? .subheadline : .callout)
            .foregroundStyle(settled ? p.text2 : p.text)
            .textSelection(.enabled)
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                name
                value
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                name.frame(minWidth: nameWidth, alignment: .leading)
                value
            }
        }
    }

    private var rule: some View { Rectangle().fill(p.agentInner).frame(height: p.lineWidth) }
}

/// 답했거나 더는 답할 수 없는 허락 요청: 카드가 아니라 보통 말풍선에 결과를 적는다.
/// 봇의 처리 글을 받기 전에는 성공처럼 쓰지 않는다(「처리 기다리는 중」).
struct ApprovalRecord: View {
    let request: AgentApproval.Request
    let state: AgentApproval.State
    @Environment(\.hande) private var p

    var body: some View {
        let number = Text(Strings.approvalNumber(request.number)).monospacedDigit()
        VStack(alignment: .leading, spacing: 5) {
            // 번호는 말풍선의 오른쪽 끝에 선다. 자리만 여기서 잡는다 — 늘어나는 빈칸을 두면 짧은 기록도 칸을 다 쓴다.
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                Text(Strings.approvalStatus(state)).fontWeight(.semibold)
                number.hidden()
            }
            .font(.footnote)
            .foregroundStyle(p.text2)
            ApprovalDetails(request: request, settled: true)
        }
        .overlay(alignment: .topTrailing) { number.font(.footnote).foregroundStyle(p.text2) }
    }
}

// MARK: 내 답

/// 질문이나 허락 요청에 답한 글의 첫 줄: 「Q301」 · 「#11 새 기기를 가족 방에 초대」. 누르면 그 글로 간다.
struct AnswerSource: View {
    let text: String
    let open: () -> Void

    var body: some View {
        Text(text)
            .font(.footnote)
            // 줄은 낮아도 누르는 자리는 넉넉하게.
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(Strings.replyQuoteOpenHint)
            .padding(.vertical, -12)
    }
}
