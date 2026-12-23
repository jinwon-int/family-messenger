// 말풍선의 모양 한 벌(「A 둘레」, #1174): 놓인 면마다의 색 짝 · 모서리 · 보낸이 줄 · 부른 에이전트 줄 · 날짜 줄.
// 누가 말했는지는 면의 색이 가른다 — 사람은 크림색(나)과 짙은 면(남), 에이전트는 파랑. 상자는 한 겹이다: 말풍선 안에 드는 것(코드 · 인용 · 링크 카드)은
// 면만 다르게 깔고, 말풍선 바깥에 또 다른 상자를 붙이지 않는다. 못 보낸 글과 읽을 수 없는 글만 점선이다.
import SwiftUI
import FamilyMLSCore

/// 글이 놓인 면. 같은 서식 글이라도 면에 따라 보조 글자 · 코드 상자 · 표 선의 색이 갈린다(`HandePalette.ink`).
enum BubbleTone {
    /// 에이전트의 말풍선과 보고서 카드.
    case agent
    /// 남의 말풍선과 알림 봇의 글.
    case other
    /// 내 말풍선.
    case mine
    /// 면이 비었거나 종이 면인 내 글: 아직 못 간 글, 붙여 넣은 긴 보고서.
    case plain
}

/// 한 면 위에 쓰는 색 한 벌.
struct BubbleInk: Equatable {
    let text: Color
    /// 보조 글자: 표 머리 · 목록 점 · 취소선 · 파일 크기.
    let soft: Color
    /// 글자 단추와 라벨.
    let label: Color
    /// 코드 상자와 글 속 코드, 인용의 면.
    let code, quote: Color
    /// 코드 상자의 테두리(낮불만).
    let edge: Color
    /// 표 칸 사이 · 구분선, 표 머리 아래.
    let rule, ruleStrong: Color
    /// 말풍선 안 링크 카드, 아이콘 상자.
    let card, tile: Color
}

extension HandePalette {
    func ink(_ tone: BubbleTone) -> BubbleInk {
        switch tone {
        case .agent, .other:
            return BubbleInk(text: tone == .agent ? text : onYou, soft: text2, label: agentText, code: codeBg,
                             quote: tone == .agent && !isDay ? chipBg : codeBg, edge: paneEdge, rule: agentInner, ruleStrong: lineStrong,
                             card: linkBg, tile: surface2)
        case .mine, .plain:
            // 내 글 위의 것은 역할색을 쓰지 않고 글자색을 옅게 깐다 — 크림색 · 먹색 · 종이 면 어디에서나 읽힌다.
            let ink = tone == .mine ? onMe : text
            return BubbleInk(text: ink, soft: ink, label: ink, code: ink.opacity(0.14), quote: ink.opacity(0.14), edge: .clear,
                             rule: ink.opacity(0.35), ruleStrong: ink.opacity(0.35), card: ink.opacity(0.12), tile: ink.opacity(0.12))
        }
    }
}

private struct BubbleToneKey: EnvironmentKey {
    static let defaultValue = BubbleTone.agent
}

extension EnvironmentValues {
    /// 지금 그리는 글이 놓인 면.
    var bubbleTone: BubbleTone {
        get { self[BubbleToneKey.self] }
        set { self[BubbleToneKey.self] = newValue }
    }
}

/// 말풍선 모양: 모서리 20, 말한 쪽 귀퉁이 하나만 6 — 남과 에이전트는 왼쪽 위, 나는 오른쪽 아래.
/// 종이 면의 긴 보고서는 오른쪽에 내 색 줄이 서므로 오른쪽 두 귀퉁이가 모두 6 이다.
struct BubbleShape: InsettableShape {
    enum Kind { case other, mine, paper }

    let kind: Kind
    private var inset: CGFloat = 0

    init(_ kind: Kind) { self.kind = kind }
    init(mine: Bool) { self.init(mine ? .mine : .other) }

    func inset(by amount: CGFloat) -> BubbleShape {
        var shape = self
        shape.inset += amount
        return shape
    }

    func path(in rect: CGRect) -> Path {
        guard rect.width > inset * 2, rect.height > inset * 2 else { return Path() }
        let box = rect.insetBy(dx: inset, dy: inset)
        let round = max(0, min(Hande.bubbleRadius - inset, box.width / 2, box.height / 2))
        let tail = max(0, min(Hande.bubbleTail - inset, round))
        let topLeft = CGPoint(x: box.minX, y: box.minY), topRight = CGPoint(x: box.maxX, y: box.minY)
        let bottomRight = CGPoint(x: box.maxX, y: box.maxY), bottomLeft = CGPoint(x: box.minX, y: box.maxY)
        var path = Path()
        path.move(to: CGPoint(x: box.midX, y: box.minY))
        path.addArc(tangent1End: topRight, tangent2End: bottomRight, radius: kind == .paper ? tail : round)
        path.addArc(tangent1End: bottomRight, tangent2End: bottomLeft, radius: kind == .other ? round : tail)
        path.addArc(tangent1End: bottomLeft, tangent2End: topLeft, radius: round)
        path.addArc(tangent1End: topLeft, tangent2End: topRight, radius: kind == .other ? tail : round)
        path.closeSubpath()
        return path
    }
}

/// 말풍선 하나의 면 · 선 · 글자.
struct BubbleFace: Equatable {
    let tone: BubbleTone
    let fill: Color
    let line: Color
    var lineWidth: CGFloat
    var dash: [CGFloat] = []
    let text: Color
    var shape = BubbleShape.Kind.other
    /// 오른쪽 끝에 서는 줄(내가 붙여 넣은 긴 보고서).
    var stripe: Color?
}

extension HandePalette {
    enum BubbleLook {
        case agent, other, mine
        /// 내가 붙여 넣은 긴 보고서: 크림색 덩어리 대신 종이 면에 내 색 줄.
        case paper
        /// 아직 못 간 글(보내는 중 · 연결되면 보냄) · 보내지 못한 글. 면을 비우고 선으로 말한다 — 투명도로 흐리지 않는다.
        case waiting, failed
        /// 이 기기에서 열 수 없는 글.
        case unreadable(mine: Bool)
        /// 답을 기다리는 글(「내 차례」 카드): 말한 쪽의 면에 불빛 테두리(낮불은 먹 2).
        case asking(service: Bool)
    }

    func bubble(_ look: BubbleLook) -> BubbleFace {
        switch look {
        case .agent: return BubbleFace(tone: .agent, fill: agentSoft, line: agentLine, lineWidth: lineWidth, text: text)
        case .other: return BubbleFace(tone: .other, fill: you, line: youLine, lineWidth: lineWidth, text: onYou)
        case .mine: return BubbleFace(tone: .mine, fill: me, line: meLine, lineWidth: lineWidth, text: onMe, shape: .mine)
        case .paper: return BubbleFace(tone: .plain, fill: surface, line: line, lineWidth: lineWidth, text: text, shape: .paper, stripe: person)
        case .waiting: return BubbleFace(tone: .plain, fill: .clear, line: lineStrong, lineWidth: lineWidth, text: text, shape: .mine)
        case .failed:
            return BubbleFace(tone: .plain, fill: .clear, line: warn, lineWidth: cardLineWidth, dash: [5, 4], text: text, shape: .mine)
        case .unreadable(let mine):
            return BubbleFace(tone: .plain, fill: .clear, line: lineStrong, lineWidth: lineWidth, dash: [5, 4], text: disabledFg,
                              shape: mine ? .mine : .other)
        case .asking(let service):
            return BubbleFace(tone: service ? .other : .agent, fill: service ? you : agentSoft, line: accent, lineWidth: cardLineWidth,
                              text: service ? onYou : text)
        }
    }
}

/// 말풍선 상자: 안쪽 여백 · 면 · 선 · 모서리와, 안에 드는 것이 쓸 글자색.
struct BubbleBox: ViewModifier {
    let face: BubbleFace
    var insetX: CGFloat = 17
    /// 글은 줄 높이(1.6)의 위아래 틈까지 더한 값이다.
    var insetY: CGFloat = 13
    @Environment(\.hande) private var p

    func body(content: Content) -> some View {
        let shape = BubbleShape(face.shape)
        return content
            .font(.callout)
            .lineSpacing(BubbleMetrics.lineSpacing)
            .foregroundStyle(face.text)
            .tint(face.text)
            .environment(\.bubbleTone, face.tone)
            .padding(.horizontal, insetX)
            .padding(.vertical, insetY)
            .background {
                shape.fill(face.fill)
                    .overlay(alignment: .trailing) {
                        if let stripe = face.stripe { Rectangle().fill(stripe).frame(width: 4) }
                    }
                    .clipShape(shape)
            }
            .overlay(shape.strokeBorder(face.line, style: StrokeStyle(lineWidth: face.lineWidth, dash: face.dash)))
            .contentShape(.contextMenuPreview, shape)
    }
}

enum BubbleMetrics {
    /// 본문 줄 사이에 더하는 틈 — 16pt 글의 줄 높이가 1.6 이 된다.
    static let lineSpacing: CGFloat = 4.5
}

/// 말풍선 위 이름 줄: 표지 + 이름. 표지는 모양으로도 갈린다 — 사람 ●, 에이전트 ●(낮불 ◆), 알림 봇은 속 빈 네모.
/// 「에이전트」라는 말은 화면에 쓰지 않고(오너 결정 2026-12-05) 화면 낭독기에만 읽힌다.
struct SenderLine: View {
    enum Speaker { case person, agent, service }

    let speaker: Speaker
    let name: String
    @Environment(\.hande) private var p

    var body: some View {
        HStack(spacing: 7) {
            switch speaker {
            case .person: SeatDot(size: 9)
            case .agent: SeatDot(agent: true, size: 9)
            case .service: RoundedRectangle(cornerRadius: 2).strokeBorder(p.text2, lineWidth: 2).frame(width: 9, height: 9)
            }
            Text(name).font(.footnote.weight(.semibold)).foregroundStyle(speaker == .agent ? p.agentText : p.text2)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(speaker, name))
    }

    static func spoken(_ speaker: Speaker, _ name: String) -> String {
        speaker == .agent ? "\(name), \(Strings.agentBadge)" : name
    }
}

/// 내 말풍선 아래 「하람에게」 — 이 글이 부른 에이전트.
struct CalledLine: View {
    let names: [String]
    @Environment(\.hande) private var p

    var body: some View {
        HStack(spacing: 6) {
            SeatDot(agent: true, size: 8)
            Text(Strings.calledTo(names.joined(separator: ", "))).font(.footnote).foregroundStyle(p.text2)
        }
        .padding(.trailing, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("called")
    }
}

/// 아직 아무 말도 없는 방: 점선 고리에 내 자리 하나와 두 줄 안내.
struct EmptyTimeline: View {
    /// 보낼 수 없는 방에서는 인사를 권하지 않는다.
    let canWrite: Bool
    @Environment(\.hande) private var p

    var body: some View {
        VStack(spacing: 20) {
            BigRingArt(seats: [.person], lit: false, size: 148)
            Text(canWrite ? "\(Strings.roomEmptyTitle)\n\(Strings.roomEmptyBody)" : Strings.roomEmptyTitle)
                .font(.callout)
                .lineSpacing(BubbleMetrics.lineSpacing)
                .foregroundStyle(p.text2)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 28)
    }
}

/// 날짜가 바뀌는 자리: 날짜와 그 양쪽 선.
struct DayDivider: View {
    let text: String
    @Environment(\.hande) private var p

    var body: some View {
        HStack(spacing: 14) {
            line
            Text(text).font(.footnote.weight(.semibold)).foregroundStyle(p.text2).fixedSize(horizontal: false, vertical: true)
            line
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var line: some View { Rectangle().fill(p.line).frame(height: p.lineWidth) }
}

/// 말풍선 아래와 안의 작은 단추(「다시 보내기」 · 「삭제」 · 「다시 불러오기」): 선만 있고 높이 44.
struct RowButtonStyle: ButtonStyle {
    @Environment(\.hande) private var p
    @Environment(\.bubbleTone) private var tone
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let face = p.buttonFace(.secondary, pressed: configuration.isPressed, enabled: enabled)
        // 내 말풍선 위에서는 테마의 글자색이 읽히지 않는다 — 말풍선의 글자색으로 그린다.
        let ink: BubbleInk? = tone == .mine ? p.ink(.mine) : nil
        let box = RoundedRectangle(cornerRadius: Hande.radiusS)
        return configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink?.text ?? face.text)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(box.fill(ink.map { configuration.isPressed ? $0.code : Color.clear } ?? face.fill))
            .overlay(box.strokeBorder(ink?.text ?? face.stroke, style: face.strokeStyle))
    }
}

/// 왼쪽부터 놓다가 넘치면 다음 줄로 넘기는 배치(스킬 이름).
struct WrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, spot) in zip(subviews, arrange(subviews, width: bounds.width).spots) {
            view.place(at: CGPoint(x: bounds.minX + spot.minX, y: bounds.minY + spot.minY), proposal: ProposedViewSize(spot.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (size: CGSize, spots: [CGRect]) {
        var spots: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            // 한 줄보다 긴 이름은 줄 폭에 맞춘다(말줄임).
            if size.width > width { size = view.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            spots.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, spots[spots.count - 1].maxX)
        }
        return (CGSize(width: widest, height: y + rowHeight), spots)
    }
}
