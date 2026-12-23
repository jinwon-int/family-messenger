// 서식 글 그리기: 제목 · 문단 · 목록 · 표 · 코드 · 인용 · 「직접 답변」 줄. 나누는 것은 Core `AgentMarkdown` 이 하고 여기는 그리기만 한다.
// 에이전트의 말풍선과 보고서 카드, 사람이 붙여 넣은 서식 글이 같은 조각을 쓴다. 색은 놓인 면(`bubbleTone`)을 따른다.
// 받은 글은 신뢰하지 않는다(웹 rich-text.js 원칙): 이미지는 그리지 않는다. 링크는 http·https 주소만 누를 수 있게(어떤 호스트든 —
// 오너 2026-11-16, 규칙은 `ServiceLinks.agentLinks`), 그 밖의 스킴은 글자로만.
import SwiftUI
import FamilyMLSCore

struct MarkdownBlocksView: View {
    let blocks: [AgentMarkdown.Block]
    /// 보고서 카드(#954): 블록 사이를 넓게, 목록은 줄마다 띄우고, 코드는 「코드 N줄」로 접어 둔다.
    var report = false
    /// 문단과 목록의 글꼴 — 질문 카드는 질문을 굵게, 선택지에 딸린 글은 한 단계 작게 쓴다.
    var font = Font.callout
    @Environment(\.hande) private var p
    @Environment(\.bubbleTone) private var tone
    /// 목록 점 — 글자를 키우면 함께 커진다.
    @ScaledMetric(relativeTo: .callout) private var dot: CGFloat = 5
    @ScaledMetric(relativeTo: .callout) private var indent: CGFloat = 19

    private var ink: BubbleInk { p.ink(tone) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                blockView(block, index: index).padding(.top, gap(before: index))
            }
        }
        .lineSpacing(BubbleMetrics.lineSpacing)
        // 링크는 글자색에 밑줄이다(색으로 가르지 않는다).
        .tint(ink.text)
    }

    /// 블록 사이. 말풍선에서는 목록이 바로 앞 문단에 붙고, 제목은 앞 글에서 조금 더 떨어진다.
    private func gap(before index: Int) -> CGFloat {
        guard index > 0 else { return 0 }
        let usual: CGFloat = report ? 16 : 12
        switch (blocks[index - 1], blocks[index]) {
        case (.paragraph, .list): return report ? usual : BubbleMetrics.lineSpacing
        case (_, .heading): return usual + 4
        default: return usual
        }
    }

    @ViewBuilder private func blockView(_ block: AgentMarkdown.Block, index: Int) -> some View {
        switch block {
        case .heading(let level, let text):
            InlineMarkdown(text).font(level <= 1 ? .title3.weight(.bold) : .callout.weight(.bold))
        case .paragraph(let text):
            InlineMarkdown(text).font(font)
        case .list(let items):
            VStack(alignment: .leading, spacing: report ? 8 : BubbleMetrics.lineSpacing) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: report ? 10 : item.marker == nil ? 8 : 5) {
                        marker(item.marker)
                        InlineMarkdown(item.text).font(font)
                    }
                    .padding(.leading, CGFloat(item.level) * indent)
                }
            }
        case .table(let header, let rows):
            // 옆으로 미는 표만 자리를 알린다 — 접어 보이는 표 위에서는 밀어서 답장이 된다.
            if TableColumns.scrolls(header.count) {
                MarkdownTable(header: header, rows: rows).modifier(SideScrollZoneMark(id: index))
            } else {
                MarkdownTable(header: header, rows: rows)
            }
        case .code(let text):
            if report {
                ReportCodeBlock(text: text, index: index)
            } else {
                MarkdownCodeBox(text: text).modifier(SideScrollZoneMark(id: index))
            }
        case .quote(let text):
            InlineMarkdown(text).font(.subheadline)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: Hande.radiusS).fill(ink.quote))
        case .ask(let text):
            askView(text)
        case .rule:
            Rectangle().fill(ink.rule).frame(height: p.lineWidth)
        }
    }

    /// 목록 머리: 번호는 글자, 나머지는 점.
    @ViewBuilder private func marker(_ number: String?) -> some View {
        if let number {
            Text(number)
                .font(report ? .callout.weight(.semibold) : font)
                .foregroundStyle(report ? ink.soft : ink.text)
                .frame(minWidth: report ? 14 : nil, alignment: .leading)
        } else {
            Circle().fill(ink.soft)
                .frame(width: dot, height: dot)
                // 점의 가운데가 글자 높이의 가운데에 오게.
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + dot * 0.6 }
        }
    }

    /// #913: 「직접 답변」 — 라벨(굵게 · 에이전트 글자색) + 질문 전체 굵게 + 밑줄(웹 `.md-ask`). 한 `Text` 로 이어 붙여 줄바꿈이 자연스럽다.
    private func askView(_ text: String) -> some View {
        let label = Text(Strings.directAnswerLabel).bold().foregroundColor(ink.label)
        let question = InlineMarkdown.text(text, ink: ink).bold().underline()
        return Text("\(label) \(question)").font(.callout)
    }
}

/// 코드 상자: 가로로 넘치면 옆으로 민다(말풍선 · 보고서 카드 공용).
struct MarkdownCodeBox: View {
    let text: String
    @Environment(\.hande) private var p
    @Environment(\.bubbleTone) private var tone

    var body: some View {
        let ink = p.ink(tone)
        let box = RoundedRectangle(cornerRadius: Hande.radiusS)
        ScrollView(.horizontal, showsIndicators: false) {
            Text(text)
                .font(.system(.footnote, design: .monospaced))
                .lineSpacing(3.5)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
        }
        .background(box.fill(ink.code))
        .overlay(box.strokeBorder(ink.edge, lineWidth: p.lineWidth))
        .clipShape(box)
    }
}

/// 보고서 카드의 코드(#954, 웹 `reportCodeBlock`): 「코드 N줄」만 보이다가 누르면 상자가 펼쳐진다.
/// 펼침은 이 블록이 화면에 있는 동안만 기억한다(웹 `<details>` 와 같이 저장하지 않는다).
struct ReportCodeBlock: View {
    let text: String
    /// 카드 안 블록 번호 — 펼친 코드 상자의 옆 밀기 영역 보고(#737 `SideScrollZoneMark`).
    let index: Int
    @State private var expanded = false
    @Environment(\.hande) private var p

    /// 웹과 같은 줄 수: 빈 코드는 0, 아니면 `\n` 으로 나눈 줄 수.
    private var lineCount: Int { text.isEmpty ? 0 : text.components(separatedBy: "\n").count }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 6) {
                    HandeLineIcon(expanded ? .down : .next, size: 16)
                    Text(Strings.reportCode(lineCount))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(p.text2)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? Strings.disclosureOpen : Strings.disclosureClosed)
            .accessibilityIdentifier("report-code")
            if expanded {
                MarkdownCodeBox(text: text).modifier(SideScrollZoneMark(id: index))
            }
        }
    }
}

/// 표. 네 칸까지는 카드 폭 안에서 줄을 바꾸고, 다섯 칸부터만 옆으로 민다(칸 폭은 Core `TableColumns`).
/// 머리는 작은 글씨에 진한 선, 첫 칸은 굵게, 줄 사이는 가는 선.
struct MarkdownTable: View {
    let header: [String]
    let rows: [[String]]
    @Environment(\.hande) private var p
    @Environment(\.bubbleTone) private var tone

    var body: some View {
        if TableColumns.scrolls(header.count) {
            ScrollView(.horizontal, showsIndicators: false) {
                grid.frame(width: CGFloat(TableColumns.wide) * CGFloat(header.count))
            }
        } else {
            grid
        }
    }

    private var grid: some View {
        let ink = p.ink(tone)
        return TableLayout(columns: header.count) {
            ForEach(Array(header.enumerated()), id: \.offset) { _, text in
                InlineMarkdown(text)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(ink.soft)
                    .modifier(TableCell(top: 0, bottom: 8, line: ink.ruleStrong))
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                ForEach(Array(row.enumerated()), id: \.offset) { column, text in
                    InlineMarkdown(text)
                        .font(column == 0 ? .subheadline.weight(.semibold) : .subheadline)
                        .modifier(TableCell(top: 10, bottom: 10, line: ink.rule))
                }
            }
        }
        .lineSpacing(2.5)
    }
}

/// 표의 한 칸: 왼쪽 위부터 채우고, 아래 선은 줄의 높이에 맞춰 칸 끝에 붙는다.
private struct TableCell: ViewModifier {
    let top: CGFloat
    let bottom: CGFloat
    let line: Color
    @Environment(\.hande) private var p

    func body(content: Content) -> some View {
        content
            .padding(EdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 12))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .bottom) { Rectangle().fill(line).frame(height: p.lineWidth) }
    }
}

/// 표의 칸 놓기. 칸 폭은 Core `TableColumns` 가 정하고, 줄 높이는 그 줄에서 가장 높은 칸이다. 칸은 왼쪽 위부터 한 줄씩 순서대로 온다.
struct TableLayout: Layout {
    let columns: Int
    /// 칸 하나가 이보다 좁게 놓이지는 않는다(가로 묶음이 얼마나 줄어드는지 0 으로 재어 볼 때 글자 하나짜리 줄을 만들지 않게).
    private static let least: CGFloat = 24

    /// 재어 둔 값. 같은 폭이면 다시 재지 않는다.
    struct Plan {
        var ideal: [Double] = []
        var width: CGFloat = -1
        var columns: [CGFloat] = []
        var rows: [CGFloat] = []
    }

    func makeCache(subviews: Subviews) -> Plan { Plan() }
    func updateCache(_ cache: inout Plan, subviews: Subviews) { cache = Plan() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Plan) -> CGSize {
        measure(subviews, width: proposal.width, into: &cache)
        return CGSize(width: cache.width, height: cache.rows.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Plan) {
        measure(subviews, width: bounds.width, into: &cache)
        var y = bounds.minY
        for (row, height) in cache.rows.enumerated() {
            var x = bounds.minX
            for (column, width) in cache.columns.enumerated() {
                let index = row * columns + column
                guard index < subviews.count else { break }
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: height))
                x += width
            }
            y += height
        }
    }

    private func measure(_ subviews: Subviews, width asked: CGFloat?, into plan: inout Plan) {
        guard columns > 0, !subviews.isEmpty else {
            plan.width = 0
            return
        }
        if plan.ideal.isEmpty {
            plan.ideal = (0..<columns).map { column in
                stride(from: column, to: subviews.count, by: columns)
                    .map { Double(subviews[$0].sizeThatFits(.unspecified).width) }
                    .max() ?? 0
            }
        }
        // 폭을 정해 주지 않으면 줄을 바꾸지 않은 제 폭.
        let own = CGFloat(plan.ideal.reduce(0, +))
        let width = max(asked.flatMap { $0.isFinite ? $0 : nil } ?? own, Self.least * CGFloat(columns))
        guard width != plan.width else { return }
        plan.width = width
        plan.columns = TableColumns.widths(ideal: plan.ideal, available: Double(width)).map { CGFloat($0) }
        plan.rows = stride(from: 0, to: subviews.count, by: columns).map { first in
            (first..<min(first + columns, subviews.count))
                .map { subviews[$0].sizeThatFits(ProposedViewSize(width: plan.columns[$0 - first], height: nil)).height }
                .max() ?? 0
        }
    }
}

/// #737: 옆으로 미는 블록(표·코드)이 자기 영역을 「밀어서 답장」(`SwipeToReply`)에 알리는 통로. 카드 단위로 밀기를 끄던 #730 대신
/// 끌기 시작점이 이 영역 안일 때만 밀기를 끈다(`SwipeReply.startsInSideScroll`). 밀어서 답장이 없는 곳(nil)에서는 재지 않는다.
struct SideScrollZoneReporter {
    /// 블록 번호(카드 안 순서)별 영역 — nil 이면 그 블록이 사라졌다.
    let report: (_ id: Int, _ zone: SwipeReply.Zone?) -> Void
}

private struct SideScrollZoneReporterKey: EnvironmentKey {
    static let defaultValue: SideScrollZoneReporter? = nil
}

extension EnvironmentValues {
    var sideScrollZoneReporter: SideScrollZoneReporter? {
        get { self[SideScrollZoneReporterKey.self] }
        set { self[SideScrollZoneReporterKey.self] = newValue }
    }
}

/// 블록의 영역을 행 좌표(`SwipeReply.rowSpace`)로 재어 바로 보고한다(처음 한 번 + 바뀔 때마다 — `Measured` 와 같은 이유로
/// PreferenceKey 를 쓰지 않는다). 행 좌표라 타임라인을 스크롤해도 값이 바뀌지 않아 스크롤 중 보고가 생기지 않는다.
struct SideScrollZoneMark: ViewModifier {
    let id: Int
    @Environment(\.sideScrollZoneReporter) private var reporter

    @ViewBuilder func body(content: Content) -> some View {
        if let reporter {
            content
                .background(GeometryReader { geo in
                    MeasuredZone(zone: SwipeReply.Zone(geo.frame(in: .named(SwipeReply.rowSpace)))) { reporter.report(id, $0) }
                })
                .onDisappear { reporter.report(id, nil) }
        } else {
            content
        }
    }
}

/// `Measured` 의 영역판.
struct MeasuredZone: View {
    let zone: SwipeReply.Zone
    let report: (SwipeReply.Zone) -> Void
    var body: some View {
        Color.clear
            .onAppear { report(zone) }
            .onChange(of: zone) { report($0) }
    }
}

extension SwipeReply.Zone {
    init(_ rect: CGRect) {
        self.init(minX: Double(rect.minX), minY: Double(rect.minY), maxX: Double(rect.maxX), maxY: Double(rect.maxY))
    }
}

/// 줄 안 서식(굵게·기울임·`코드`·취소선·링크). 해석이 안 되면 원문.
/// 링크(오너 2026-11-16): `[글자](주소)` 와 글 속 주소 모두 http·https 면 어떤 호스트든 누를 수 있다(`ServiceLinks.agentURL`·`agentLinks`).
/// 다른 스킴(javascript: 등)·상대 경로는 글자만 남긴다(사용자 정보가 붙은 주소는 링크). 코드 안 주소는 글자 그대로.
struct InlineMarkdown: View {
    let source: String
    init(_ source: String) { self.source = source }
    @Environment(\.hande) private var p
    @Environment(\.bubbleTone) private var tone
    @Environment(\.calledInk) private var called

    var body: some View {
        let text = Self.text(source, ink: p.ink(tone), called: called)
        // 부른 이름 앞의 표지는 그림이라 읽을 글에서 뺀다.
        if let called, !called.agents.matches(in: source).isEmpty {
            text.accessibilityLabel(Self.segments(source).map(\.text).joined())
        } else {
            text
        }
    }

    /// #711: 해석된 한 구간과 그 서식. 실기기(iOS 27)에서 `Text(AttributedString)`이 굵게만 그리고 기울임·코드는
    /// 기호만 지운 채 일반 글씨로 그려서, 서식을 SwiftUI 기본 처리에 맡기지 않고 구간마다 직접 건다.
    struct Segment: Equatable {
        var text: String
        var bold = false
        var italic = false
        var code = false
        var strike = false
        var link: URL? = nil

        func sameStyle(as other: Segment) -> Bool {
            bold == other.bold && italic == other.italic && code == other.code && strike == other.strike && link == other.link
        }
    }

    /// 해석 결과(`attributed`)를 서식이 같은 연속 구간으로 나눈다(링크는 이미 http·https 만 남았다).
    /// #1029: 같은 글은 한 번만 해석한다(Core `TextMemo`) — 행이 다시 만들어질 때마다 `AttributedString(markdown:)` 을 다시 돌리지 않는다.
    /// 에이전트 카드와 사람 말풍선의 서식 글은 같은 링크 규칙이라(#1033) 결과를 함께 쓴다.
    static func segments(_ source: String) -> [Segment] {
        segmentsMemo.value(for: source) { segmentsUncached($0) }
    }

    private static let segmentsMemo = TextMemo<[Segment]>(name: "inline")

    static func segmentsUncached(_ source: String) -> [Segment] {
        let value = attributed(source)
        var out: [Segment] = []
        for run in value.runs {
            let intent = run.inlinePresentationIntent ?? []
            let piece = Segment(
                text: String(value[run.range].characters),
                bold: intent.contains(.stronglyEmphasized),
                italic: intent.contains(.emphasized),
                code: intent.contains(.code),
                strike: intent.contains(.strikethrough),
                link: intent.contains(.code) ? nil : run.link
            )
            if let last = out.last, last.sameStyle(as: piece) {
                out[out.count - 1].text += piece.text
            } else {
                out.append(piece)
            }
        }
        return out
    }

    /// 구간을 이어 붙인 한 `Text` — 바깥 `.font(...)`(본문·제목·표 크기)를 그대로 물려받는다. 글 속 코드의 면과 취소선의 색은 놓인 면의 것(`ink`).
    static func text(_ source: String, ink: BubbleInk, called: CalledInk? = nil) -> Text {
        segments(source).reduce(Text(verbatim: "")) { joined, segment in
            Text("\(joined)\(piece(segment, ink: ink, called: called))")
        }
    }

    private static func piece(_ segment: Segment, ink: BubbleInk, called: CalledInk?) -> Text {
        var text: Text
        if segment.code {
            func onCode(_ part: String) -> Text {
                var value = AttributedString(part)
                value.backgroundColor = ink.code
                return Text(value)
            }
            let code: Text
            if #available(iOS 16.4, *) {
                code = onCode(segment.text).monospaced()
            } else {
                code = onCode(segment.text).font(.system(.callout, design: .monospaced))
            }
            // 면의 양옆에 줄을 바꾸지 않는 빈칸 하나씩 — 글자가 면 끝에 붙지 않게. 고정폭 글꼴의 빈칸은 글자 하나만큼 넓어 본문 글꼴로 둔다.
            let pad = onCode("\u{00A0}")
            text = Text("\(pad)\(code)\(pad)")
        } else if let link = segment.link {
            var value = AttributedString(segment.text)
            value.link = link
            value.underlineStyle = .single
            text = Text(value)
        } else {
            text = called?.text(segment.text) ?? Text(verbatim: segment.text)
        }
        if segment.bold { text = text.bold() }
        if segment.italic { text = text.italic() }
        if segment.strike { text = text.strikethrough().foregroundColor(ink.soft) }
        return text
    }

    static func attributed(_ source: String) -> AttributedString {
        var value = AttributedString(source)
        if AgentMarkdown.hasInlineMarkup(source),
           let parsed = try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            value = parsed
        }
        // 마크다운 링크: http·https 만 남기고, 나머지는 글자만.
        let linked = value.runs.compactMap { run in run.link.map { (run.range, $0) } }
        for (range, url) in linked { value[range].link = ServiceLinks.agentURL(url.absoluteString) }
        // 글 속 주소: 이미 링크인 곳·코드 안은 건드리지 않는다.
        for link in ServiceLinks.agentLinks(in: String(value.characters)) {
            guard let range = Range(link.range, in: value) else { continue }
            let skip = value[range].runs.contains { run in
                run.link != nil || (run.inlinePresentationIntent?.contains(.code) ?? false)
            }
            if !skip { value[range].link = link.url }
        }
        return value
    }
}
