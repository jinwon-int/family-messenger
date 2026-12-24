// 보고서 카드(#954 → 「A 둘레」 #1174): 에이전트의 긴 답(Core `AgentMarkdown.isReport` — 제목 · 표 · 코드 또는 12줄 초과)과 알림 봇의 글(#998).
// 대화 칸을 다 쓰는 카드 하나다. 에이전트의 보고서는 제목이 맨 위, 할 일(접기 · 복사 · 공유)이 맨 아래 줄이다 — 다 읽은 자리에 있어야 쓴다.
// 접힌 채로 온다(오너 2026-12-24): 제목 줄만 남고, 누르면 펼쳐지며 오른쪽 「공유」만 따로 눌린다. 보낸이 이름과 시각은 행(`MessageRow`)이 카드 위아래에 그린다(접힌 줄에만 시각이 들어 있다).
import SwiftUI
import FamilyMLSCore

struct AgentReportCard<Extra: View>: View {
    /// 카드에 보일 본문(Core `MessageShape.text`). 알림 봇의 글은 `plain` 으로 받는다.
    let text: String
    var skills: [String] = []
    /// 접힌 줄 오른쪽의 시각.
    var time: Date?
    /// 접힘(방이 글 seq 별로 들고 있다 — 이 방 화면이 열려 있는 동안만, 저장하지 않는다).
    @Binding var collapsed: Bool
    /// 「복사」·「공유」가 담을 글(꾹 누르기 메뉴의 「복사」·「공유」와 같은 글). 접힌 줄의 제목도 여기서 고른다. nil 이면 두 단추 모두 없음.
    var copyText: String?
    /// 복사한 뒤 방 화면의 「복사했습니다」 알림.
    var copied: () -> Void = {}
    /// 직접 답변을 기다리는 동안 본문의 「직접 답변」 줄은 아래 카드에 있다(복사할 글은 그대로).
    var hideAsk = false
    /// 알림 봇의 본문(웹 `ui.js` `fleetReport`): 마크다운으로 풀지 않은 글 그대로 — 허용 링크와 `#번호` 이동만 걸려 있다. nil 이면 에이전트의 보고서.
    var plain: AttributedString?
    /// 「내 차례」 카드 안에 든 알림 글. 상자는 카드 하나뿐이라 면 · 선 · 바깥 여백을 갖지 않는다.
    var inCard = false
    /// 카드 안 맨 아래(알림 봇 글의 링크 미리보기). 접으면 함께 숨는다.
    @ViewBuilder var extra: () -> Extra
    @Environment(\.hande) private var p
    @Environment(\.dynamicTypeSize) private var typeSize

    /// 접힌 카드의 한 줄: 첫 제목(없으면 첫 글줄). 알림 봇은 글의 첫 줄(`[<라벨>] #번호 …` — 웹 `reportText.split('\n', 1)[0]`)에서.
    private var summary: String {
        let whole = copyText ?? text
        guard plain != nil else { return AgentMarkdown.reportSummary(whole) }
        return AgentMarkdown.reportSummary(String(whole.unicodeScalars.prefix(while: { $0 != "\n" })))
    }

    /// 펼친 본문 블록 — 판정 상한(`maxSource`)을 넘는 긴 글은 블록으로 나누지 않고 한 문단(웹 `reportBody` 와 같다).
    private var blocks: [AgentMarkdown.Block] {
        if text.utf16.count > AgentMarkdown.maxSource { return [AgentMarkdown.Block.paragraph(text)] }
        let parsed = AgentMarkdown.parse(text)
        return hideAsk ? AgentMarkdown.withoutAsk(parsed) : parsed
    }

    var body: some View {
        if inCard {
            content
        } else {
            let shape = BubbleShape(mine: false)
            content
                .foregroundStyle(plain == nil ? p.text : p.onYou)
                .environment(\.bubbleTone, plain == nil ? .agent : .other)
                .background(shape.fill(plain == nil ? p.agentSoft : p.you))
                .overlay(shape.strokeBorder(plain == nil ? p.agentLine : p.youLine, lineWidth: p.lineWidth))
                .contentShape(.contextMenuPreview, shape)
        }
    }

    private var content: some View {
        Group {
            if collapsed {
                folded
            } else if let plain {
                alert(plain)
            } else {
                report
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 에이전트의 보고서

    private var report: some View {
        var rest = blocks[...]
        var title: String?
        if case .heading(_, let text)? = rest.first {
            title = text
            rest = rest.dropFirst()
        }
        return VStack(alignment: .leading, spacing: 14) {
            if let title {
                InlineMarkdown(title).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
            } else {
                Text(Strings.reportLabel).font(.footnote.weight(.semibold)).foregroundStyle(p.text2)
            }
            if !rest.isEmpty { MarkdownBlocksView(blocks: Array(rest), report: true) }
            if !skills.isEmpty { SkillChipsRow(skills: skills) }
            extra()
            // 큰 글자에서 세 단추가 한 줄에 안 들어가면 그림만 남긴다.
            ViewThatFits(in: .horizontal) {
                actions(labels: true)
                actions(labels: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
            .overlay(alignment: .top) { Rectangle().fill(p.agentInner).frame(height: p.lineWidth) }
            .padding(.horizontal, -8)
            .padding(.vertical, -4)
        }
        .padding(EdgeInsets(top: 16, leading: 18, bottom: 14, trailing: 18))
    }

    private func actions(labels: Bool) -> some View {
        HStack(spacing: 4) {
            tool(.up, Strings.reportCollapse, labels, id: "report-toggle") { collapsed = true }
            if let copyText {
                tool(.copy, Strings.messageCopy, labels, id: "report-copy") { copy(copyText) }
                // 꾹 누르기 메뉴와 같은 iOS 공유 시트 — 복사와 같은 글(스킬 줄을 뗀 본문). ShareLink 가 아니라 평범한 Button 이다
                // (행마다 ShareLink 를 두면 접근성 순회가 무거워진다 — #927, `MessageCopy.share` 주석).
                tool(.share, Strings.messageShare, labels, id: "report-share") { MessageCopy.share(copyText) }
            }
        }
    }

    private func tool(_ icon: HandeLine, _ name: String, _ labelled: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                HandeLineIcon(icon, size: 18)
                if labelled { Text(name).font(.subheadline).fixedSize() }
            }
            .foregroundStyle(p.text2)
            .padding(.horizontal, 10)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityIdentifier(id)
    }

    private func copy(_ text: String) {
        MessageCopy.copy(text)
        copied()
    }

    // MARK: 알림 봇의 글

    /// 첫 줄이 제목이고 그 오른쪽에 「공유」와 「⋯」(접기, 복사). 본문은 글 그대로다.
    private func alert(_ plain: AttributedString) -> some View {
        let cut = plain.characters.firstIndex(of: "\n")
        let head = cut.map { AttributedString(plain[..<$0]) } ?? plain
        let rest = cut.map { AttributedString(plain[plain.characters.index(after: $0)...]) }
        return VStack(alignment: .leading, spacing: inCard ? 12 : 2) {
            // 제목이 두 줄이어도 첫 줄이 두 단추의 가운데에 선다.
            HStack(alignment: .top, spacing: 0) {
                Text(head).font(.callout.weight(.bold)).lineSpacing(3)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                if let copyText { shareTool(copyText) }
                Menu {
                    Button(Strings.reportCollapse) { collapsed = true }.accessibilityIdentifier("report-toggle")
                    if let copyText {
                        Button(Strings.messageCopy) { copy(copyText) }.accessibilityIdentifier("report-copy")
                    }
                } label: {
                    HandeLineIcon(.more).modifier(HandeToolFace(color: p.text2))
                }
                .accessibilityLabel(Strings.alertMore)
            }
            VStack(alignment: .leading, spacing: 12) {
                if let rest, !rest.characters.isEmpty {
                    Text(rest).font(.subheadline).lineSpacing(4)
                }
                extra()
            }
            .padding(.trailing, 10)
        }
        .tint(p.onYou)
        .padding(inCard ? EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: -10) : EdgeInsets(top: 8, leading: 18, bottom: 14, trailing: 8))
    }

    // MARK: 접힌 줄

    /// 줄을 누르면 펼쳐지고, 오른쪽 끝의 「공유」는 펼치지 않고 바로 보낸다(오너 2026-12-24).
    private var folded: some View {
        let large = typeSize.isAccessibilitySize
        return HStack(spacing: 0) {
            Button { collapsed = false } label: {
                HStack(spacing: 10) {
                    HandeLineIcon(.doc).foregroundStyle(plain == nil ? p.agentText : p.text2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary).font(.callout.weight(.bold)).lineLimit(large ? 3 : 2).truncationMode(.tail)
                        if large { stamp }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !large { stamp.fixedSize() }
                    HandeLineIcon(.down, size: 16).foregroundStyle(p.text2)
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, 4)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([summary, time.map { Strings.messageTime($0) }].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint(Strings.reportExpand)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("report-summary")
            if let copyText { shareTool(copyText) }
        }
        .padding(.leading, inCard ? 0 : 17)
        .padding(.trailing, (inCard ? 0 : 14) - (copyText == nil ? 0 : 12))   // 44 칸 안의 그림 끝을 카드 여백에 맞춘다
    }

    /// 그림만 있는 「공유」 — 알림의 제목 줄과 접힌 줄.
    private func shareTool(_ text: String) -> some View {
        Button { MessageCopy.share(text) } label: { HandeLineIcon(.share) }
            .buttonStyle(HandeToolStyle(color: p.text2))
            .accessibilityLabel(Strings.messageShare)
            .accessibilityIdentifier("report-share")
    }

    @ViewBuilder private var stamp: some View {
        if let time { Text(Strings.messageTime(time)).font(.footnote).foregroundStyle(p.text2) }
    }
}

private extension AgentMarkdown {
    /// 「직접 답변」 줄을 뺀 본문.
    static func withoutAsk(_ blocks: [Block]) -> [Block] {
        blocks.filter { block in
            if case .ask = block { return false }
            return true
        }
    }
}

/// #834: 답이 쓴 스킬 이름 줄 — 에이전트 색, 본문보다 작은 글씨. 많으면 다음 줄로 넘긴다.
struct SkillChipsRow: View {
    let skills: [String]
    @Environment(\.hande) private var p

    var body: some View {
        WrapLayout(spacing: 6) {
            ForEach(skills, id: \.self) { name in
                HStack(spacing: 5) {
                    HandeLineIcon(.book, size: 15)
                    Text(name).font(.footnote).lineLimit(1)
                }
                .foregroundStyle(p.agentText)
                .padding(EdgeInsets(top: 4, leading: 7, bottom: 4, trailing: 9))
                .background(Capsule().fill(p.chipBg))
                .overlay(Capsule().strokeBorder(p.isDay ? p.agent : .clear, lineWidth: p.lineWidth))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Strings.skillsLabel): \(skills.joined(separator: ", "))")
        .accessibilityIdentifier("skill-chips")
    }
}
