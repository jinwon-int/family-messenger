// 에이전트 대화 화면 조각(#405 P1): 에이전트 카드(마크다운) · 승인 카드(허락/거절) · 생각 중 · "내 마지막 말" 바.
// 판정은 모두 Core(AgentMarkdown·AgentApproval·LastSent)가 하고, 여기는 그리기만 한다.
// 받은 글은 신뢰하지 않는다(웹 rich-text.js 원칙): 이미지는 그리지 않는다. 링크는 http·https 주소만 누를 수 있게(어떤 호스트든 —
// 오너 2026-11-16, 규칙은 `ServiceLinks.agentLinks`), 그 밖의 스킴은 글자로만.
import SwiftUI
import Combine
import FamilyMLSCore

/// 에이전트 색(앱 아이콘의 파란 점) — 디자인 1차부터 `Hande`(밤 토큰)의 별칭. 테마를 따라야 하는 뷰는 `@Environment(\.hande)`.
enum AgentPalette {
    static let accent = Hande.agent
    static let cardFill = Hande.agent.opacity(0.10)
    static let cardStroke = Hande.agent.opacity(0.35)
    static let ember = Hande.ember
}

/// 에이전트 이름 머리줄: ● 공명 · 불지기
struct AgentHeader: View {
    let name: String
    @Environment(\.hande) private var p
    var body: some View {
        HStack(spacing: 6) {
            SeatDot(agent: true, size: 8)
            Text(name).font(.caption.weight(.semibold)).foregroundStyle(p.agentText)
            Text("· \(Strings.agentBadge)").font(.caption).foregroundStyle(p.agentText.opacity(0.8))
        }
        .accessibilityElement(children: .combine)
    }
}

/// 에이전트 답장: 말풍선 대신 화면 폭 카드 + 마크다운 블록. 밤 = 파랑 fill 10% / stroke 35%, 낮불 = 흰 면 + 파랑 점선(1d).
struct AgentMessageCard: View {
    let name: String
    let text: String
    var time: Date? = nil
    /// 리디자인 4차 1b(#954 ④): 이 글의 직접 답변 카드(`AgentAskCard`)가 열려 있다 — 본문의 「직접 답변」 줄은 카드로 옮긴다
    /// (웹 `.turn-ask-open .md-ask` 숨김 · 복사 글은 그대로). 본문이 그 줄뿐이면 본문 블록을 그리지 않는다.
    var hideAsk = false
    @Environment(\.hande) private var p

    var body: some View {
        // #834: 답 끝 `📘 a · b` 줄은 본문에서 떼어 카드 아래 칩으로(Core `AgentSkills`, 웹 `splitSkills` 와 같은 규칙).
        let split = AgentSkills.split(text)
        let blocks = hideAsk ? AgentMarkdown.withoutAsk(AgentMarkdown.parse(split.body)) : AgentMarkdown.parse(split.body)
        VStack(alignment: .leading, spacing: 8) {
            AgentHeader(name: name)
            if !blocks.isEmpty {
                MarkdownBlocksView(blocks: blocks)
                    // 링크 색 = 카드 글자색(+ InlineMarkdown 의 밑줄) — 디자인 시스템 「링크 = 밑줄(색 대신)」, 말풍선(#824)과 같다.
                    .tint(p.ink)
            }
            if !split.skills.isEmpty { SkillChipsRow(skills: split.skills) }
            // 시간은 카드 오른쪽 아래(오너 2026-10-30 — 전에는 머리줄 오른쪽 위). 글을 다 읽은 자리에 둔다.
            if let time {
                Text(Strings.messageTime(time)).font(.caption2).foregroundStyle(p.inkDim)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(p.ink)
        .background(RoundedRectangle(cornerRadius: 18).fill(p.agentFill))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(p.agentStroke, style: StrokeStyle(lineWidth: p.lineWidth, dash: p.agentDash)))
        // 복사는 카드 바깥(MessageRow)의 꾹 누르기 메뉴 「복사」·「선택해서 복사」가 맡는다(2026-10-30). 종전 `.textSelection(.enabled)` 는
        // 블록(문단)마다 따로 전체 복사만 됐고, 그 길게 누르기가 카드 메뉴를 가로채서 뺐다.
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 18))
    }
}

/// 리디자인 4차-3 결정 1(#954, 방향안 1c): 에이전트의 긴 답(Core `AgentMarkdown.isReport` — 제목·표·코드 또는 12줄 초과) = 보고서 카드.
/// 웹 `ui.js` `reportHead` · `reportSummary` · `reportBody` 와 같은 모양: 머리 「보고서 · 시각」 + 접기/펼치기 + 복사 + 공유(스킬 줄을 뗀 본문),
/// 접으면 한 줄 요약만, 코드는 「코드 N줄」로 접어 둔다. 시각은 카드 아래 대신 머리에. 면·선은 `AgentMessageCard` 와 같은 에이전트 토큰(낮불 점선).
/// 플릿 알림(#998, ALERT-REFS-V1 §3)도 같은 카드를 쓴다 — `plain` 을 주면 본문은 평문 그대로, 면·선은 서비스 봇 말풍선(에이전트 색을 쓰지 않는다).
struct AgentReportCard: View {
    let name: String
    /// 스킬 줄(#834)을 뗀 본문(`AgentSkills.split(_:).body`).
    let text: String
    var skills: [String] = []
    var time: Date? = nil
    /// 접힘(방이 글 seq 별로 들고 있다 — 이 방 화면이 열려 있는 동안만, 저장하지 않는다).
    @Binding var collapsed: Bool
    /// 「복사」·「공유」가 담을 글(꾹 누르기 메뉴의 「복사」·「공유」와 같은 글). nil 이면 두 버튼 모두 없음.
    var copyText: String? = nil
    /// 복사한 뒤 방 화면의 「복사했어요」 알림.
    var copied: () -> Void = {}
    /// #954 ④: 직접 답변 카드가 열려 있으면 본문의 「직접 답변」 줄은 카드로 옮긴다(`AgentMessageCard.hideAsk` 와 같다).
    var hideAsk = false
    /// 플릿 알림 보고서(#998 — 웹 `ui.js` `fleetReport`): 마크다운 블록 대신 그릴 평문 본문 — 서비스 봇 말풍선과 같은 글
    /// (`ServiceLinks.attributed`: 허용 링크 · `#번호` 이동). nil = 에이전트 보고서. 이때 `text` 는 복사 · 공유 글(`AlertRefs.shareText`)이고
    /// 접힌 한 줄은 그 첫 줄, 에이전트 머리줄은 없다(보낸이 이름은 행이 카드 위에 그린다).
    var plain: AttributedString? = nil
    @Environment(\.hande) private var p

    /// 접힌 카드의 한 줄: 첫 제목(없으면 첫 글줄). 플릿 알림은 글의 첫 줄(`[<라벨>] #번호 …` — 웹 `reportText.split('\n', 1)[0]`)에서.
    private var summary: String {
        guard plain != nil else { return AgentMarkdown.reportSummary(text) }
        return AgentMarkdown.reportSummary(String(text.unicodeScalars.prefix(while: { $0 != "\n" })))
    }

    /// 머리 버튼(접기 · 복사 · 공유) 글자색: 에이전트 파랑은 에이전트 글에만(제품 원칙 1번) — 플릿 알림은 먹.
    private var actionColor: Color { plain == nil ? p.agentText : p.ink }

    /// 펼친 본문 블록 — 판정 상한(`maxSource`)을 넘는 긴 글은 블록으로 나누지 않고 한 문단(웹 `reportBody` 와 같다).
    private var blocks: [AgentMarkdown.Block] {
        if text.utf16.count > AgentMarkdown.maxSource { return [AgentMarkdown.Block.paragraph(text)] }
        let parsed = AgentMarkdown.parse(text)
        return hideAsk ? AgentMarkdown.withoutAsk(parsed) : parsed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if plain == nil { AgentHeader(name: name) }
            HStack(spacing: 12) {
                Text(Strings.reportHead(time)).font(.caption).foregroundStyle(p.inkDim)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button(collapsed ? Strings.reportExpand : Strings.reportCollapse) { collapsed.toggle() }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(actionColor)
                    .frame(minHeight: 32)
                    .accessibilityIdentifier("report-toggle")
                if let copyText {
                    Button(Strings.messageCopy) {
                        MessageCopy.copy(copyText)
                        copied()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(actionColor)
                    .frame(minHeight: 32)
                    .accessibilityIdentifier("report-copy")
                    // 「공유」: 꾹 누르기 메뉴와 같은 iOS 공유 시트 — 복사와 같은 글(스킬 줄을 뗀 본문). ShareLink 가 아니라
                    // 평범한 Button 이다(행마다 ShareLink 를 두면 접근성 순회가 무거워진다 — #927, `MessageCopy.share` 주석).
                    Button(Strings.messageShare) { MessageCopy.share(copyText) }
                        .buttonStyle(.borderless)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(actionColor)
                        .frame(minHeight: 32)
                        .accessibilityIdentifier("report-share")
                }
            }
            if collapsed {
                // 접힌 카드: 첫 제목(없으면 첫 글줄)을 굵게 한 줄.
                Text(summary).font(.body.weight(.semibold))
                    .lineLimit(1).truncationMode(.tail)
                    .accessibilityIdentifier("report-summary")
            } else if let plain {
                // 플릿 알림: 평문 그대로(허용 링크 · `#번호` 이동) — 마크다운으로 풀지 않는다(노드 출력은 서식 글이 아니다). 글 크기 · 줄 높이만 보고서에 맞춘다.
                Text(plain).font(.body)
                    .lineSpacing(6)
                    .tint(p.ink)
            } else {
                MarkdownBlocksView(blocks: blocks, report: true)
                    // 웹 보고서 줄 높이 1.7 에 가깝게.
                    .lineSpacing(6)
                    .tint(p.ink)
                if !skills.isEmpty { SkillChipsRow(skills: skills) }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(p.ink)
        // 플릿 알림 = 서비스 봇 말풍선의 면 · 실선(웹 `.fleet-report` — 종이 면).
        .background(RoundedRectangle(cornerRadius: 18).fill(plain == nil ? p.agentFill : p.surface))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(plain == nil ? p.agentStroke : p.stroke,
                                                           style: StrokeStyle(lineWidth: p.lineWidth, dash: plain == nil ? p.agentDash : [])))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 18))
    }
}

/// #834: 답이 쓴 스킬 칩 줄 — 에이전트 색 톤, 본문보다 작은 글씨. 많으면 가로로 민다.
struct SkillChipsRow: View {
    let skills: [String]
    @Environment(\.hande) private var p

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(skills, id: \.self) { name in
                    Text("📘 \(name)")
                        .font(.caption2)
                        .lineLimit(1)
                        .foregroundStyle(p.agentText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(p.agentFill))
                        .overlay(Capsule().stroke(p.agentStroke, style: StrokeStyle(lineWidth: p.lineWidth, dash: p.agentDash)))
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Strings.skillsLabel)
        .accessibilityIdentifier("skill-chips")
    }
}

struct MarkdownBlocksView: View {
    let blocks: [AgentMarkdown.Block]
    /// #954 보고서 카드(`AgentReportCard`): 본문 한 단계 크게(.body) · 제목 강조 · 블록 사이 넓게 · 코드는 「코드 N줄」로 접어 둔다.
    var report = false
    @Environment(\.hande) private var p
    /// 사람 말풍선이면 그 말풍선의 허용 호스트 — 「직접 답변」 질문을 `InlineMarkdown.text` 로 직접 그릴 때 넘긴다(#913).
    @Environment(\.markdownPersonHosts) private var personHosts

    var body: some View {
        VStack(alignment: .leading, spacing: report ? 12 : 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                blockView(block, index: index)
            }
        }
    }

    @ViewBuilder private func blockView(_ block: AgentMarkdown.Block, index: Int) -> some View {
        switch block {
        case .heading(let level, let text):
            InlineMarkdown(text).font(headingFont(level))
        case .paragraph(let text):
            InlineMarkdown(text).font(bodyFont)
        case .list(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.marker ?? "•").font(bodyFont).foregroundStyle(.secondary)
                            .frame(minWidth: item.marker == nil ? 10 : 18, alignment: .trailing)
                        InlineMarkdown(item.text).font(bodyFont)
                    }
                    .padding(.leading, CGFloat(item.level) * 14)
                }
            }
        case .table(let header, let rows):
            MarkdownTable(header: header, rows: rows)
                .modifier(SideScrollZoneMark(id: index))
        case .code(let text):
            if report {
                ReportCodeBlock(text: text, index: index)
            } else {
                MarkdownCodeBox(text: text)
                    .modifier(SideScrollZoneMark(id: index))
            }
        case .quote(let text):
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1).fill(p.agent.opacity(0.6)).frame(width: 3)
                InlineMarkdown(text).font(bodyFont).foregroundStyle(.secondary)
            }
        case .ask(let text):
            askView(text)
        case .rule:
            Divider()
        }
    }

    /// #913: 「직접 답변」 — 라벨(굵게 · 에이전트 글자색) + 질문 전체 굵게 + 밑줄(웹 `.md-ask`). 한 `Text` 로 이어 붙여 줄바꿈이 자연스럽다.
    /// `.callout` 은 시스템 산세리프(고딕)라 굵게가 늘 그려진다 — 따로 글꼴을 바꾸지 않는다.
    private func askView(_ text: String) -> Text {
        let label = Text(Strings.directAnswerLabel).bold().foregroundColor(p.agentText)
        let question = InlineMarkdown.text(text, personHosts: personHosts).bold().underline()
        return Text("\(label) \(question)").font(bodyFont)
    }

    /// 본문 글자: 평소 `.callout`, 보고서는 한 단계 큰 `.body`(웹 보고서 16px · 줄 높이 1.7 — 줄 간격은 카드가 `.lineSpacing` 으로 준다).
    private var bodyFont: Font { report ? .body : .callout }

    /// 제목: 보고서는 한 단계씩 크게(웹 보고서 h1 22px · h2 18px, 650).
    private func headingFont(_ level: Int) -> Font {
        if report {
            return level <= 1 ? .title2.weight(.semibold) : level == 2 ? .title3.weight(.semibold) : .headline
        }
        return level <= 1 ? .title3.weight(.bold) : level == 2 ? .headline : .subheadline.weight(.semibold)
    }
}

/// 코드 상자: 가로로 넘치면 옆으로 민다(말풍선 · 보고서 카드 공용).
struct MarkdownCodeBox: View {
    let text: String
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(text).font(.system(.caption, design: .monospaced)).padding(8)
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
    }
}

/// #954 보고서 카드의 코드(방향안 1c, 웹 `reportCodeBlock`): 「코드 N줄」 머리 + 접힘이 기본. 펼치면 평소 코드 상자.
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
        VStack(alignment: .leading, spacing: 6) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption2.weight(.semibold))
                    Text(Strings.reportCode(lineCount))
                }
            }
            .buttonStyle(.borderless)
            .font(.footnote)
            .foregroundStyle(p.inkDim)
            .accessibilityIdentifier("report-code")
            if expanded {
                MarkdownCodeBox(text: text)
                    .lineSpacing(0)
                    .modifier(SideScrollZoneMark(id: index))
            }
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

/// 표: 가로로 넘치면 옆으로 민다. 머리줄은 흐린 글씨, 행 사이 가는 선.
struct MarkdownTable: View {
    let header: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { _, cell in
                        InlineMarkdown(cell).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                Divider()
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            InlineMarkdown(cell).font(.caption)
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }
}

/// 줄 안 서식(굵게·기울임·`코드`·취소선·링크). 해석이 안 되면 원문.
/// 링크(오너 2026-11-16): `[글자](주소)` 와 글 속 주소 모두 http·https 면 어떤 호스트든 누를 수 있다(`ServiceLinks.agentURL`·`agentLinks`).
/// 다른 스킴(javascript: 등)·상대 경로는 글자만 남긴다(사용자 정보가 붙은 주소는 링크). 코드 안 주소는 글자 그대로.
struct InlineMarkdown: View {
    let source: String
    init(_ source: String) { self.source = source }
    /// 사람 말풍선의 서식 글이면 그 말풍선의 허용 호스트(`markdownPersonHosts`), 에이전트 카드면 nil.
    @Environment(\.markdownPersonHosts) private var personHosts

    var body: some View { Self.text(source, personHosts: personHosts) }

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

    /// 인라인 코드 배경 — 코드 블록(`Color.primary.opacity(0.06)`)과 같은 계열, 줄 안이라 조금 진하게. 새 색 토큰 없음.
    static var codeBackground: Color { Color.primary.opacity(0.10) }

    /// 해석 결과(`attributed`)를 서식이 같은 연속 구간으로 나눈다(링크는 이미 http·https 만 남았다).
    /// #1029: 에이전트 카드의 글(호스트 규칙 없음)은 같은 글을 한 번만 해석한다(Core `TextMemo`) — 행이 다시 만들어질 때마다
    /// `AttributedString(markdown:)` 을 다시 돌리지 않는다. 사람 말풍선의 서식 글은 허용 호스트에 따라 결과가 달라 종전대로 계산한다.
    static func segments(_ source: String, personHosts: Set<String>? = nil) -> [Segment] {
        guard personHosts == nil else { return segmentsUncached(source, personHosts: personHosts) }
        return segmentsMemo.value(for: source) { segmentsUncached($0, personHosts: nil) }
    }

    private static let segmentsMemo = TextMemo<[Segment]>(name: "inline")

    static func segmentsUncached(_ source: String, personHosts: Set<String>?) -> [Segment] {
        let value = attributed(source, personHosts: personHosts)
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

    /// 구간을 이어 붙인 한 `Text` — 바깥 `.font(...)`(본문·제목·표 크기)를 그대로 물려받는다.
    static func text(_ source: String, personHosts: Set<String>? = nil) -> Text {
        segments(source, personHosts: personHosts).reduce(Text(verbatim: "")) { joined, segment in
            Text("\(joined)\(piece(segment))")
        }
    }

    static func piece(_ segment: Segment) -> Text {
        var text: Text
        if segment.code {
            var value = AttributedString(segment.text)
            value.backgroundColor = codeBackground
            text = Text(value)
            if #available(iOS 16.4, *) {
                text = text.monospaced()
            } else {
                text = text.font(.system(.callout, design: .monospaced))
            }
        } else if let link = segment.link {
            var value = AttributedString(segment.text)
            value.link = link
            value.underlineStyle = .single
            text = Text(value)
        } else {
            text = Text(verbatim: segment.text)
        }
        if segment.bold { text = text.bold() }
        if segment.italic { text = text.italic() }
        if segment.strike { text = text.strikethrough() }
        return text
    }

    static func attributed(_ source: String, personHosts: Set<String>? = nil) -> AttributedString {
        var value = AttributedString(source)
        if AgentMarkdown.hasInlineMarkup(source),
           let parsed = try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            value = parsed
        }
        if let personHosts { return personLinked(value, hosts: personHosts) }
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

    /// 사람 말풍선의 서식 글(전달·붙여넣은 에이전트 보고서): 링크는 사람 말풍선 규칙(#690) 그대로 — 허용 호스트의 https 만 링크.
    /// 그 밖의 `[글자](주소)` 는 링크를 풀고 「글자 (주소)」로 둬 주소를 잃지 않는다(웹 `personMarkdownLink` 와 같다).
    static func personLinked(_ parsed: AttributedString, hosts: Set<String>) -> AttributedString {
        var value = AttributedString()
        // 한 링크가 서식 때문에 여러 run 으로 나뉘어도(`[**굵게** 글](주소)`) 주소는 끝에 한 번만 붙인다.
        var pending: (url: URL, label: String)?
        func flush() {
            if let open = pending, open.label != open.url.absoluteString {
                value.append(AttributedString(" (\(open.url.absoluteString))"))
            }
            pending = nil
        }
        for run in parsed.runs {
            var piece = AttributedString(parsed[run.range])
            if let open = pending, open.url != run.link { flush() }
            if let url = run.link {
                if let allowed = ServiceLinks.allowedURL(url.absoluteString, hosts: hosts) {
                    piece.link = allowed
                } else {
                    piece.link = nil
                    pending = (url, (pending?.label ?? "") + String(piece.characters))
                }
            }
            value.append(piece)
        }
        flush()
        // 글 속 주소: 허용 호스트만. 이미 링크인 곳·코드 안은 건드리지 않는다.
        for link in ServiceLinks.links(in: String(value.characters), hosts: hosts) {
            guard let range = Range(link.range, in: value) else { continue }
            let skip = value[range].runs.contains { run in
                run.link != nil || (run.inlinePresentationIntent?.contains(.code) ?? false)
            }
            if !skip { value[range].link = link.url }
        }
        return value
    }
}

private struct MarkdownPersonHostsKey: EnvironmentKey {
    static let defaultValue: Set<String>? = nil
}

extension EnvironmentValues {
    /// 마크다운 블록을 사람 말풍선 안에 그릴 때의 링크 허용 호스트(`ServiceLinks.personHosts`). nil = 에이전트 카드 규칙(어떤 호스트든).
    var markdownPersonHosts: Set<String>? {
        get { self[MarkdownPersonHostsKey.self] }
        set { self[MarkdownPersonHostsKey.self] = newValue }
    }
}

/// 봇의 `⚠️ 승인 필요 #n` 을 카드로. 버튼은 「승인 n」/「거절 n」 글을 대신 보낸다(봇이 owner actor 의 답만 받는다).
/// 디자인 1차 1c 허락 카드: 에이전트 파랑 테두리 + fill · 머리 「공명이 허락을 구합니다」 · 본문 줄(머리말 + 내용) · 허락(불)/거절(면) 48pt
/// → 처리 기다림 → 결과(글자·아이콘으로만, 초록/빨강 없음). 본문은 봇이 보낸 대상·내용·영향 3줄(#619, 방 명령), 없으면 「내용」 1줄.
struct ApprovalCard: View {
    let name: String
    let request: AgentApproval.Request
    let state: AgentApproval.State
    let enabled: Bool
    var time: Date? = nil
    let decide: (Bool) -> Void
    @Environment(\.hande) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                SeatDot(agent: true, size: 8)
                Text(Strings.approvalTitle(name)).font(.subheadline.weight(.semibold)).foregroundStyle(p.agentText)
                Spacer()
                Text("#\(request.number)").font(.caption).foregroundStyle(p.inkDim)
            }
            // #619: 봇이 대상·내용·영향 줄을 보냈으면 3줄(디자인 1c 고정 순서), 아니면 지금처럼 「내용」 1줄(요약).
            if request.isStructured {
                if let target = request.target { row(Strings.approvalTargetLabel, target) }
                row(Strings.approvalSummaryLabel, request.detail ?? request.summary)
                if let impact = request.impact { row(Strings.approvalImpactLabel, impact) }
            } else if !request.summary.isEmpty {
                row(Strings.approvalSummaryLabel, request.summary)
            }
            switch state {
            case .open:
                HStack(spacing: 10) {
                    Button { decide(true) } label: { Text(Strings.approvalAllow) }
                        .buttonStyle(HandePrimaryButtonStyle())
                    Button { decide(false) } label: { Text(Strings.approvalDeny) }
                        .buttonStyle(HandeSecondaryButtonStyle())
                }
                .disabled(!enabled)
            case .answered:
                Label(Strings.approvalSending, systemImage: "hourglass").font(.footnote).foregroundStyle(p.inkDim)
            case .allowed:
                Label(Strings.approvalAllowed, systemImage: "checkmark.circle").font(.footnote).foregroundStyle(p.ink)
            case .denied:
                Label(Strings.approvalDenied, systemImage: "xmark.circle").font(.footnote).foregroundStyle(p.ink)
            case .closed:
                Label(Strings.approvalClosed, systemImage: "minus.circle").font(.footnote).foregroundStyle(p.inkDim)
            }
            // 시간은 카드 오른쪽 아래(오너 2026-10-30, AgentMessageCard 와 같은 자리).
            if let time {
                Text(Strings.messageTime(time)).font(.caption2).foregroundStyle(p.inkDim)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20).fill(p.isDay ? p.surface : p.agent.opacity(state == .open ? 0.08 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(state == .open ? p.agent.opacity(p.isDay ? 1 : 0.45) : p.agentStroke,
                                                          lineWidth: state == .open ? p.lineWidth + 0.5 : p.lineWidth))
    }

    /// 본문 한 줄: 머리말(대상·내용·영향) + 값.
    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(.subheadline).foregroundStyle(p.inkDim).frame(width: 40, alignment: .leading)
            Text(value).font(.subheadline).foregroundStyle(p.ink).textSelection(.enabled)
        }
    }
}

/// agent-choices(#620 · 복수 선택 #624 · §6 #671 PR D): 에이전트가 `[답변 필요]` 로 명시한 번호 선택지 — 말풍선 아래 카드. 행을 누르면 그 행 체크 토글(여러 개 가능),
/// 하나라도 체크돼 있으면 [보내기]가 고른 번호를 넘기고, 방 화면이 줄마다 `N. 라벨`(`AgentChoices.composeReply`)을 평소 전송 경로로 보낸다.
/// 판정·상태는 Core `AgentChoices`, 여기는 그리기만. #671 PR B: 「하나만」(`mode == .one`) 블록은 라디오 — 행 탭은 바꿔 고르기(`AgentChoices.toggle`).
/// open =선택 카드 · answered(S) = 한 줄 「✓ N번 선택 — 라벨」 / 「✓ 1, 3번 선택 — 라벨1 · 라벨3」 · dismissed = 한 줄 「— 답변 안 함」(#1009) ·
/// closed = 그리지 않는다. 열린 카드에는 [보내기] 옆에 조용한 둘째 버튼 [답변 안 함](규격 §9.2) — 잠김은 [보내기]와 같다.
struct AgentChoicesCard: View {
    let choices: AgentChoices
    let state: AgentChoices.State
    /// 방이 준비됐고 보내는 중이 아니다(보내는 동안 카드 비활성).
    let enabled: Bool
    /// 체크한 번호 — 대화방이 글 seq 별로 들고 있다(§3.1 #629: ⌥1~9 단축키도 같은 선택을 토글한다).
    @Binding var selected: Set<Int>
    /// 고른 번호(오름차순).
    let send: ([Int]) -> Void
    /// 리디자인 4차 1b(#954 ④): 「보내기」로 보내는 중 — 카드 전체 잠김 + 버튼 「보내는 중…」(`enabled` 는 이때 false 로 온다).
    var sending = false
    /// 묻는 쪽 이름 — 머리 아래 줄 「공명이 선택을 기다립니다」(서비스 봇은 「…확인을 기다립니다」). nil 이면 그 줄 없음.
    var asker: String? = nil
    /// 묻는 쪽이 알림 전용 서비스 봇(플릿 알림) — 종류 앞 「알림 확인 · 」 + 파랑 대신 중립 선(사람도 에이전트도 아님).
    var service = false
    /// answered·dismissed 로 판정된 내 글을 이 기기가 아닌 곳(내 다른 기기)에서 보냈다 — 접힌 줄 아래 「다른 기기에서 보냄」.
    var elsewhere = false
    /// [답변 안 함](#1009, 규격 §9.2): 방 화면이 `답변 안 함` 한 줄을 [보내기]와 같은 전송 경로로 보낸다.
    var dismiss: () -> Void = {}
    @Environment(\.hande) private var p

    var body: some View {
        switch state {
        case .open:
            VStack(alignment: .leading, spacing: 4) {
                openCard
                // §3.1(#629): 하드웨어 키보드가 있으면 카드 아래 작은 안내.
                if HardwareKeyboard.isConnected {
                    Text(Strings.choiceKeyHint)
                        .font(.caption2)
                        .foregroundStyle(p.inkDim)
                        .padding(.horizontal, 4)
                }
            }
        case .answered(let numbers):
            // 보냄 — 한 줄로 접히고 차례 표지는 사라진다(4차 1b). 내 다른 기기에서 답했으면 꼬리말.
            foldedLine(Strings.choiceAnswered(numbers, labels: numbers.map { choices.label(of: $0) ?? "" }), id: "choice-answered")
        case .dismissed:
            // 「답변 안 함」으로 닫음(#1009, 규격 §9.2) — 답한 카드처럼 한 줄로 접힌다.
            foldedLine(Strings.choiceDismissed, id: "choice-dismissed")
        case .closed:
            EmptyView()
        }
    }

    /// 접힌 한 줄(답함 · 답변 안 함) + 그 글을 내 다른 기기에서 보냈으면 꼬리말 「다른 기기에서 보냄」.
    private func foldedLine(_ line: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line)
                .font(.footnote)
                .foregroundStyle(p.inkDim)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityIdentifier(id)
            if elsewhere {
                Text(Strings.turnElsewhere)
                    .font(.caption2)
                    .foregroundStyle(p.inkDim)
                    .accessibilityIdentifier("choice-elsewhere")
            }
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// [보내기] 가능: many = 하나 이상 · one = 정확히 하나(규격 §5.1).
    private var canSend: Bool { isOne ? selected.count == 1 : !selected.isEmpty }

    /// 4차 1b 「내 차례」 카드: 머리(차례 표지 · 종류 · 누가) → 한 묶음(반경 14) 안 줄 선으로 나눈 행 → 불 버튼 하나(48 · 반경 16)
    /// + 그 옆 조용한 [답변 안 함](#1009). 카드 전체가 `enabled` 로 잠기므로 두 버튼은 같이 잠긴다(보내는 중 · 참여 전 · 꺼진 자리).
    private var openCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            TurnHead(kind: Strings.turnKind(choices.mode, service: service),
                     who: asker.map { service ? Strings.turnConfirmWho($0) : Strings.turnChooseWho($0) })
            VStack(spacing: 0) {
                ForEach(Array(choices.items.enumerated()), id: \.element.number) { index, item in
                    if index > 0 {
                        Rectangle().fill(p.stroke).frame(height: p.lineWidth).accessibilityHidden(true)
                    }
                    row(item)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(p.stroke, lineWidth: p.lineWidth))
            .opacity(sending ? 0.7 : 1)
            HStack(spacing: 10) {
                Button {
                    if canSend { send(selected.sorted()) }
                } label: {
                    // 고르기 전 「고른 뒤 보내기」(비활성) → 「1, 3번 보내기」 → 보내는 중 「보내는 중…」.
                    Text(Strings.turnSendLabel(selected.sorted(), sending: sending))
                }
                .buttonStyle(TurnPrimaryButtonStyle())
                .disabled(!canSend)
                .accessibilityLabel(Strings.choiceSendA11y(selected.sorted()))
                .accessibilityIdentifier("choice-send")
                // #1009: 고르지 않고 닫는 길 — 체크와 상관없이 누를 수 있다(카드가 잠겼을 때만 비활성).
                TurnDismissButton(action: dismiss)
            }
        }
        .modifier(TurnCardFrame(service: service))
        .disabled(!enabled)
        .opacity(enabled || sending ? 1 : 0.6)
    }

    /// #671 PR B(규격 §5.1): 「하나만」 블록 = 라디오(바꿔 고르기). many·v1 은 체크 상자 그대로.
    private var isOne: Bool { choices.mode == .one }

    /// 행 = 체크 상자(둥근 사각 — 복수 선택 관례, `one` 이면 둥근 라디오) + 번호 + 라벨(최대 3줄) + 권장 알약.
    /// 선택 표시는 에이전트 파랑 20% 면(주황은 보내기 버튼만) — 4차 1b: 행 테두리 없이 묶음 안에서 줄 선으로 나눈다, 최소 높이 50.
    /// 탭은 Core `AgentChoices.toggle`(⌥N 과 같은 규칙).
    private func row(_ item: AgentChoices.Item) -> some View {
        let isSelected = selected.contains(item.number)
        let isRecommended = choices.recommendedNumbers.contains(item.number)   // 권장 번호 모두(§1.7 — 접두 `(권장)` 여럿)
        return Button {
            selected = Set(AgentChoices.toggle(selected: Array(selected), number: item.number, mode: choices.mode))
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: isOne ? (isSelected ? "largecircle.fill.circle" : "circle")
                                        : (isSelected ? "checkmark.square.fill" : "square"))
                    .font(.system(size: 20))
                    .frame(width: 20, height: 20)
                    .foregroundStyle(isSelected ? p.agent : p.inkDim)
                Text("\(item.number)")
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(p.ink)
                Text(item.label)
                    .font(.callout)
                    .foregroundStyle(p.ink)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isRecommended {
                    Text(Strings.choiceRecommended)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(p.agentText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(p.agent.opacity(0.14)))
                        .overlay(Capsule().stroke(p.agent.opacity(0.5), lineWidth: 1))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            .background(isSelected ? p.agent.opacity(0.2) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Strings.choiceRowA11y(item.number, label: item.label, recommended: isRecommended))
        .accessibilityValue(isOne ? Strings.choiceRadioA11yValue(isSelected) : Strings.choiceRowA11yValue(isSelected))
        .accessibilityHint(isOne ? Strings.choiceRadioA11yHint : Strings.choiceA11yHint)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

// MARK: - 리디자인 4차 1b 「내 차례」 가족(#954 조각 ④) — 웹 ui.js turnHead · askCard · turnDock · styles.css .turn-*

/// 차례 표지(불 알약): 높이 20 · 반경 10 · 면 불(#F59E42) · 글자 #1B0F06 12/700. 카드 머리와 입력창 위 도크에 같은 모양.
struct TurnPill: View {
    @Environment(\.hande) private var p
    var body: some View {
        Text(Strings.turnPill)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(p.onEmber)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(RoundedRectangle(cornerRadius: 10).fill(p.ember))
            .fixedSize()
            .accessibilityIdentifier("turn-pill")
    }
}

/// 「내 차례」 머리: 차례 표지 · 종류 → 아래 줄 「누가 무엇을 기다립니다」(없으면 줄 없음).
struct TurnHead: View {
    let kind: String
    var who: String? = nil
    @Environment(\.hande) private var p
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                TurnPill()
                Text(kind).font(.subheadline.weight(.semibold)).foregroundStyle(p.ink).lineLimit(1)
            }
            if let who {
                Text(who).font(.caption).foregroundStyle(p.inkDim)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// 「내 차례」 카드 틀: 반경 20 · 선 1.5 · 안쪽 14/16/16. 묻는 쪽이 에이전트면 파랑 선 45% + 면 8%(낮불: 흰 면 + 파랑 점선),
/// 서비스 봇(플릿 알림)이면 따뜻한 중립 선(#FFBF78 40%) + 면(흰 7%).
struct TurnCardFrame: ViewModifier {
    let service: Bool
    @Environment(\.hande) private var p

    func body(content: Content) -> some View {
        content
            .padding(EdgeInsets(top: 14, leading: 16, bottom: 16, trailing: 16))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(stroke, style: StrokeStyle(lineWidth: 1.5, dash: service ? [] : p.agentDash)))
    }

    private var fill: Color { service || p.isDay ? p.surface : p.agent.opacity(0.08) }
    private var stroke: Color {
        if service { return p.isDay ? p.stroke : Color(hande: 0xFFBF78).opacity(0.4) }
        return p.isDay ? p.agent : p.agent.opacity(0.45)
    }
}

/// 「내 차례」 주 버튼: 높이 48 · 반경 16 · 불(#F59E42) / 눌림 #E8833A / 비활성 면 18% — 면·글자는 `HandePrimaryButtonStyle` 과 같은 상태표.
struct TurnPrimaryButtonStyle: ButtonStyle {
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let face = p.buttonFace(.primary, pressed: configuration.isPressed, enabled: enabled)
        return configuration.label
            .font(.body.weight(.bold))
            .foregroundStyle(face.text)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 16).fill(face.fill))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(face.stroke, style: face.strokeStyle))
            .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}

/// [답변 안 함](#1009, 규격 §9.2) — 열린 선택 카드의 [보내기] 옆 · 직접 답변 카드의 「답 쓰기」 옆 조용한 둘째 버튼(웹 ui.js `dismissButton`).
/// 누르면 방 화면이 평소 전송 경로로 `답변 안 함` 한 줄을 내 글로 보낸다 — 내 다른 기기에서도 같이 닫히고 에이전트도 글로 안다.
/// 잠김(보내는 중 · 참여 전 · 꺼진 자리)은 둘러싼 카드의 `disabled` 를 그대로 따른다.
struct TurnDismissButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(Strings.choiceDismiss)
        }
        .buttonStyle(TurnQuietButtonStyle())
        .accessibilityHint(Strings.choiceDismissHint)
        .accessibilityIdentifier("turn-dismiss")
    }
}

/// 「내 차례」 둘째 버튼: 높이 48 · 반경 16 · 면 없음 + 선 · 흐린 글자 600 — 불(주황)은 주 버튼에만 쓴다(웹 styles.css `.turn-skip`).
/// 글자만큼만 차지한다(주 버튼이 남은 폭을 쓴다). 비활성은 55% 흐림.
struct TurnQuietButtonStyle: ButtonStyle {
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(configuration.isPressed ? p.ink : p.inkDim)
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 16).fill(configuration.isPressed ? p.surface : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(p.stroke, lineWidth: p.lineWidth))
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .opacity(enabled ? 1 : 0.55)
            .fixedSize()
    }
}

/// 직접 답변 카드(§8 「직접 답변」 줄 · 4차 1b ②): 질문(굵게 + 밑줄) + 안내 + 「답 쓰기」 — 작성창 맨 앞에 질문을 `> 질문` 으로 인용하고
/// 커서를 둔다(방 화면 `quoteIntoDraft`). 답은 평소처럼 쓴다 — 보내는 글은 사용자가 친 그대로.
/// #1009: 「답 쓰기」 옆 [답변 안 함] — 내 글은 무엇이든 이 질문을 닫으므로(§9.3) `답변 안 함` 한 줄도 닫는다.
struct AgentAskCard: View {
    let question: String
    /// 묻는 쪽 이름 — 「순욱이 답을 기다립니다」. nil 이면 그 줄 없음.
    var asker: String? = nil
    var service = false
    /// 방이 준비됐다(쓸 수 있다) — [답변 안 함]을 보내는 중이거나 꺼진 자리면 false(두 버튼이 같이 잠긴다).
    var enabled = true
    /// [답변 안 함](#1009, 규격 §9.2): 방 화면이 `답변 안 함` 한 줄을 평소 전송 경로로 보낸다.
    var dismiss: () -> Void = {}
    let write: () -> Void
    @Environment(\.hande) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TurnHead(kind: Strings.turnAskKind, who: asker.map { Strings.turnAskWho($0) })
            Text(question).bold().underline()
                .foregroundStyle(p.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ask-question")
            Text(Strings.turnAskHint).font(.caption).foregroundStyle(p.inkDim)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(action: write) {
                    Text(Strings.turnAskWrite)
                }
                .buttonStyle(TurnPrimaryButtonStyle())
                .accessibilityIdentifier("ask-write")
                TurnDismissButton(action: dismiss)
            }
            .disabled(!enabled)
        }
        .modifier(TurnCardFrame(service: service))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ask-card")
    }
}

/// 입력창 위 「내 차례」 도크: 열린 카드가 타임라인 보이는 칸 밖일 때만(방 화면이 `TurnCardSpan` 으로 판정). 표지 + 한 줄 요약 +
/// 「질문으로 가기」(그 카드로 스크롤).
struct TurnDock: View {
    let summary: String
    let jump: () -> Void
    @Environment(\.hande) private var p

    var body: some View {
        HStack(spacing: 8) {
            TurnPill()
            Text(summary)
                .font(.footnote)
                .foregroundStyle(p.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(Strings.turnDockJump, action: jump)
                .buttonStyle(.borderless)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(p.agentText)
                .frame(minHeight: 32)
                .fixedSize()
                .accessibilityIdentifier("turn-dock-jump")
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 14).fill(p.isDay ? p.surface : p.agent.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(p.isDay ? p.agent : p.agent.opacity(0.45),
                                                          style: StrokeStyle(lineWidth: 1.5, dash: p.agentDash)))
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("turn-dock")
    }
}

/// 열린 「내 차례」 카드의 세로 자리(타임라인 스크롤 뷰 좌표 `timeline` — 스크롤하면 바뀐다).
struct TurnCardSpan: Equatable {
    let minY: Double
    let maxY: Double

    /// 타임라인 보이는 칸(높이 `viewport`)과 겹치는가 — 웹 `syncTurnDock` 와 같이 위아래 8pt 여유. 칸 높이를 아직 모르면(0) 보인다고 본다
    /// (방 진입 첫 프레임에 도크가 깜빡이지 않게).
    func visible(viewport: Double) -> Bool {
        viewport <= 0 || (maxY > 8 && minY < viewport - 8)
    }
}

/// 카드 뒤에 깔아 자리를 보고한다: 처음 한 번 + 바뀔 때마다, 카드가 빠지면(lazy 행이 사라짐 · 카드 닫힘) nil.
struct TurnCardSpanReporter: View {
    let span: TurnCardSpan
    let report: (TurnCardSpan?) -> Void
    var body: some View {
        Color.clear
            .onAppear { report(span) }
            .onChange(of: span) { report($0) }
            .onDisappear { report(nil) }
    }
}

extension View {
    /// 열린 「내 차례」 카드면(`report` 가 nil 이 아니면) 그 세로 자리를 방 화면에 보고한다.
    @ViewBuilder func reportTurnCardSpan(_ report: ((TurnCardSpan?) -> Void)?) -> some View {
        if let report {
            background(GeometryReader { geo in
                TurnCardSpanReporter(span: TurnCardSpan(minY: Double(geo.frame(in: .named("timeline")).minY),
                                                        maxY: Double(geo.frame(in: .named("timeline")).maxY)),
                                     report: report)
            })
        } else {
            self
        }
    }
}

/// 「내 차례」 화면 판정(화면 없이 테스트) — 웹 app.js `quoteIntoDraft` · `answeredElsewhere` 와 같은 규칙.
enum MyTurn {
    /// 「답 쓰기」(4차 1b): 질문을 `> 질문` 한 줄로 작성창 맨 앞에 인용한다 — 이미 그 인용으로 시작하면 두 번 넣지 않는다.
    static func quotedDraft(_ draft: String, quoting question: String) -> String {
        let flat = question.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r\n" || $0 == "\r" })
            .joined(separator: " ")
        let quote = "> \(flat)\n"
        return draft.hasPrefix(quote) ? draft : quote + draft
    }

    /// answered·dismissed 카드 가운데 그렇게 판정된 내 글(`Card.by` — 답 또는 「답변 안 함」)을 이 기기가 아닌 곳에서 보낸 카드의 글 seq.
    /// #1009(규격 §9.1): 답은 바로 다음 글이 아닐 수 있다 — 「다음 글」이 아니라 Core 가 준 그 글(`by`)의 보낸 기기를 본다(웹 `sentElsewhere`).
    /// `records` 는 저장된 글만. 「내 답」 판정(같은 사람의 다른 기기 포함)은 Core `AgentChoices.cards` 가 이미 했다 — 여기서는 보낸 기기만 본다.
    static func answeredElsewhere(_ records: [MessageRecord], cards: [Int64: AgentChoices.Card], myDevice: DeviceID) -> Set<Int64> {
        let answering = Set(cards.values.compactMap { $0.by })
        guard !answering.isEmpty else { return [] }
        var senders: [Int64: DeviceID] = [:]
        for record in records where answering.contains(record.seq) { senders[record.seq] = record.senderDevice }
        var result: Set<Int64> = []
        for (seq, card) in cards {
            guard let by = card.by, let sender = senders[by] else { continue }
            if !sender.isEmpty && sender != myDevice { result.insert(seq) }
        }
        return result
    }
}

extension AgentMarkdown {
    /// 「직접 답변」 블록을 뺀 본문 블록 — 직접 답변 카드가 열린 동안 그 줄은 카드로 옮긴다(웹 `.turn-ask-open .md-ask` 숨김).
    static func withoutAsk(_ blocks: [AgentMarkdown.Block]) -> [AgentMarkdown.Block] {
        blocks.filter { block in
            if case .ask = block { return false }
            return true
        }
    }
}

/// 대화창 위 "내 마지막 말" 바(웹 last-sent.js). 오너 2026-11-01: 한 줄만 보이던 것을 웹처럼 펼쳐 **이전에 내가 한 말**(오늘 말 전부,
/// 적으면 지난 날 말로 10개까지 — `LastSent.earlier`)을 보인다.
/// - 접힘(기본)에서 바를 누르면 이동 대신 펼친다. 이전 말이 없으면 예전처럼 바로 그 메시지로 간다.
/// - 펼친 뒤 바를 누르면 가장 최근 내 말로, 목록 항목을 누르면 그 말로 간다. 접기는 오른쪽 화살표로만(웹과 같음).
/// - 펼침 상태는 **방에 머무는 동안만** 유지한다 — 방을 나갔다 오면 다시 접힘(오너 2026-11-14). 종전엔 방별로 저장해(UserDefaults)
///   나갔다 와도 펼쳐져 있었다. 그때 남은 저장값(`legacyExpandedKey`)은 바가 보일 때 지운다.
/// - 목록은 높이 상한 안에서 스크롤 — 펼쳐도 대화가 가려지지 않게.
/// - 목록 행의 identity 는 타임라인 행 id(seq, `Int64`)와 **다른 값**(`barRowID`)이어야 한다. 같으면 둘러싼 `ScrollViewReader` 의
///   `scrollTo(seq)` 가 먼저 만나는 이 목록의 ScrollView 를 움직여, 항목을 눌러도 대화가 그 말로 가지 않았다(오너 2026-11-14).
struct LastSentBar: View {
    let room: RoomID
    let lastSent: LastSent
    let earlier: [LastSent]
    /// 그 메시지(seq)로 스크롤.
    let jump: (Int64) -> Void
    @Environment(\.hande) private var p
    @State private var expanded = false

    /// 펼친 목록이 차지하는 최대 높이(pt) — 10개 이상이어도 대화 칸을 남긴다.
    static let earlierMaxHeight: CGFloat = 260
    /// 이 개수까지는 스크롤 없이 그린다(한 줄 ≈ 40pt → 상한 안).
    static let earlierUnscrolledMax = 5

    /// - startExpanded: 처음부터 펼친 채로 그린다(우측 상단 버튼으로 연 패널 — 오너 2026-11-19).
    init(room: RoomID, lastSent: LastSent, startExpanded: Bool = false, earlier: [LastSent], jump: @escaping (Int64) -> Void) {
        self.room = room
        self.lastSent = lastSent
        self.earlier = earlier
        self.jump = jump
        _expanded = State(initialValue: startExpanded)
    }

    /// 종전(방별 펼침 기억) 저장 키 — 이제 읽지 않고 지우기만 한다.
    static func legacyExpandedKey(_ room: RoomID) -> String { "hande.lastSent.expanded.\(room)" }

    private var showsEarlier: Bool { expanded && !earlier.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: tapBar) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.turn.down.right").font(.caption).foregroundStyle(p.ember)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Strings.lastSentLabel).font(.caption2).foregroundStyle(.secondary)
                            Text(Self.preview(lastSent.record)).font(.footnote).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Text(Strings.lastSentReplies(lastSent.repliesAfter)).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, earlier.isEmpty ? 14 : 4)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(earlier.isEmpty || expanded ? Strings.lastSentJumpHint : Strings.lastSentExpand)
                .accessibilityIdentifier("last-sent-jump")
                if !earlier.isEmpty {
                    Button { setExpanded(!expanded) } label: {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(expanded ? Strings.lastSentCollapse : Strings.lastSentExpand)
                    .accessibilityIdentifier("last-sent-toggle")
                }
            }
            if showsEarlier {
                Divider()
                // 몇 개뿐이면 그대로, 많으면(보통 10개 이상) 높이 상한 안에서 스크롤 — ScrollView 는 내용이 짧아도 상한까지 늘어나므로 나눈다.
                Group {
                    if earlier.count > Self.earlierUnscrolledMax {
                        ScrollView { earlierList }.frame(height: Self.earlierMaxHeight)
                    } else {
                        earlierList
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Strings.lastSentEarlierRegion)
                .accessibilityIdentifier("last-sent-earlier")
            }
        }
        .background(.ultraThinMaterial)
        .onAppear { UserDefaults.standard.removeObject(forKey: Self.legacyExpandedKey(room)) }
        // 방을 떠나면 접는다(iPad 처럼 화면이 남아 있어도). 사진 전체 화면 보기로 가려진 것은 떠난 것이 아니다(RoomView.onDisappear 와 같은 기준).
        .onDisappear { if !PhotoViewerPresence.active { expanded = false } }
    }

    private var earlierList: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(earlier, id: \.barRowID) { item in
                Button { jump(item.record.seq) } label: { earlierRow(item) }
                    .buttonStyle(.plain)
                    .accessibilityHint(Strings.lastSentJumpHint)
                Divider().padding(.leading, 14)
            }
        }
    }

    private func earlierRow(_ item: LastSent) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Self.preview(item.record)).font(.footnote).lineLimit(2)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(Strings.lastSentReplies(item.repliesAfter)).font(.caption2).foregroundStyle(.secondary)
                Text(Strings.lastSentTime(item.record.receivedAt)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    private func tapBar() {
        if earlier.isEmpty || expanded { jump(lastSent.record.seq) } else { setExpanded(true) }
    }

    private func setExpanded(_ next: Bool) {
        withAnimation(.easeOut(duration: 0.15)) { expanded = next }
    }

    static func preview(_ record: MessageRecord) -> String {
        record.kind.isFile ? Strings.attachmentImage : record.body.replacingOccurrences(of: "\n", with: " ")
    }
}

private extension LastSent {
    /// 펼친 목록 행의 identity — 타임라인 행 `.id(seq)`(`Int64`)와 타입부터 달라 `scrollTo(seq)` 가 이 행을 잡지 않는다.
    var barRowID: String { "last-sent-earlier-\(record.seq)" }
}
