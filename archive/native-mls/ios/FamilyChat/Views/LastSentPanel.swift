// 「내 마지막 말」(#405 P1): 최근에 내가 한 말이 맨 위부터 한 줄씩이고, 누르면 그 자리로 간다. 방 머리의 단추를 누를 때만 위에서 내려온다
// (오너 2026-11-19 — 웹은 내 글이 화면 위로 지나가면 저절로 나온다). 모양은 웹 `.last-sent` 와 같다(「A 둘레」, #1174).
import SwiftUI
import FamilyMLSCore

struct LastSentPanel: View {
    let room: RoomID
    /// 가장 최근에 한 말.
    let latest: LastSent
    /// 그 전에 한 말. 최신순이다.
    let earlier: [LastSent]
    /// 그 메시지(seq)로 스크롤.
    let jump: (Int64) -> Void
    /// 내려올 때는 펼쳐져 있다. 접으면 가장 최근 말 한 줄만 남는다.
    @State private var expanded = true
    @Environment(\.hande) private var p
    @Environment(\.dynamicTypeSize) private var typeSize

    /// 펼친 목록의 최대 높이 — 말이 많아도 대화 칸을 남긴다.
    static let listLimit: CGFloat = 335

    /// 종전(방별 펼침 기억) 저장 키 — 이제 읽지 않고 지우기만 한다.
    static func legacyExpandedKey(_ room: RoomID) -> String { "hande.lastSent.expanded.\(room)" }

    var body: some View {
        VStack(spacing: 0) {
            head
            if expanded {
                CappedScroll(limit: Self.listLimit) {
                    VStack(spacing: 0) {
                        ForEach([latest] + earlier, id: \.panelRowID) { row($0) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Strings.lastSentEarlierRegion)
                .accessibilityIdentifier("last-sent-earlier")
            }
            Rectangle().fill(p.line).frame(height: p.lineWidth).accessibilityHidden(true)
        }
        .background(p.surface)
        .onAppear { UserDefaults.standard.removeObject(forKey: Self.legacyExpandedKey(room)) }
    }

    /// 머리 줄: 접혀 있으면 가장 최근 말과 답장 수, 펼쳐 있으면 안내.
    private var head: some View {
        Button { expanded.toggle() } label: {
            HStack(spacing: 10) {
                Text(Strings.lastSentLabel).font(.footnote.weight(.semibold)).foregroundStyle(p.text2)
                if expanded {
                    Spacer(minLength: 0)
                    note(Strings.lastSentGuide)
                } else {
                    said(latest).frame(maxWidth: .infinity, alignment: .leading)
                    note(Strings.lastSentReplies(latest.repliesAfter))
                }
                HandeLineIcon(expanded ? .up : .down, size: 18).foregroundStyle(p.text2)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
        }
        .buttonStyle(PanelRowStyle())
        .accessibilityValue(expanded ? Strings.disclosureOpen : Strings.disclosureClosed)
        .accessibilityHint(expanded ? Strings.lastSentCollapse : Strings.lastSentExpand)
        .accessibilityIdentifier("last-sent-toggle")
    }

    /// 말 하나. 글자를 키우면 답장 수와 시각이 아래로 내려간다.
    private func row(_ item: LastSent) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
        return Button { jump(item.record.seq) } label: {
            layout {
                said(item).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 12) {
                    note(Strings.lastSentReplies(item.repliesAfter))
                    note(Strings.lastSentTime(item.record.receivedAt))
                }
            }
            .padding(.vertical, 6)
            .frame(minHeight: 60)
        }
        .buttonStyle(PanelRowStyle())
        .overlay(alignment: .top) { Rectangle().fill(p.sheetLine).frame(height: p.lineWidth).accessibilityHidden(true) }
        .accessibilityHint(Strings.lastSentJumpHint)
        .accessibilityIdentifier("last-sent-jump")
    }

    private func said(_ item: LastSent) -> some View {
        Text(Self.text(item.record)).font(.subheadline.weight(.semibold)).foregroundStyle(p.text).lineLimit(1)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(p.text2).lineLimit(1).fixedSize()
    }

    /// 한 줄로 줄인 말: 답장 인용 줄은 떼고 내가 한 말만. 질문에 한 답이면 앞에 그 번호를 붙인다(「Q302 답변 안 함」 — 웹 last-sent.js `previewOf`).
    static func text(_ record: MessageRecord) -> String {
        if record.kind.isFile { return Strings.attachmentKind(mime: record.body) }
        let quoted = ReplyQuote.parse(record.body)
        let said = oneLine(quoted?.text ?? record.body)
        if let quoted, let seq = quoted.seq, quoted.snippet.hasPrefix("[답변 필요]") || quoted.snippet.hasPrefix("[직접 답변]") {
            return "\(Strings.questionNumber(seq)) \(said)"
        }
        return said
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// 줄 전체가 눌리는 단추. 누르는 동안만 면을 깐다.
private struct PanelRowStyle: ButtonStyle {
    @Environment(\.hande) private var p
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? p.press : Color.clear)
            .contentShape(Rectangle())
    }
}

private extension LastSent {
    /// 목록 줄의 identity — 타임라인 행 `.id(seq)`(`Int64`)와 타입부터 달라 `scrollTo(seq)` 가 이 줄을 잡지 않는다.
    var panelRowID: String { "last-sent-\(record.seq)" }
}
