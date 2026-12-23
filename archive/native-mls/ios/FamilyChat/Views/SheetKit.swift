// 시트의 틀과 그 안의 조각(「A 둘레」, #1174). 치수는 웹 styles.css 「시트」의 폰 값이다.
// 틀은 하나다: 머리(제목 · ✕) → 밀리는 본문 → 맨 아래에 붙은 단추 줄. 닫는 일은 ✕ 와 쓸어내리기가 맡는다 — 「닫기」 단추를 따로 두지 않는다.
import SwiftUI
import UIKit

// MARK: 틀

/// 시트 하나. 높이는 내용만큼이고, 화면보다 길면 본문만 안에서 밀린다.
struct HandeSheet<Action: View, Content: View, Foot: View>: View {
    private enum Part { case head, content, foot }

    private let title: String
    private let action: Action
    private let content: Content
    private let foot: Foot
    @Environment(\.hande) private var p
    @State private var heights: [Part: Double] = [:]

    init(title: String, @ViewBuilder content: () -> Content, @ViewBuilder action: () -> Action, @ViewBuilder foot: () -> Foot) {
        self.title = title
        self.action = action()
        self.content = content()
        self.foot = foot()
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHead(title: title) { action }.background(measure(.head))
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(EdgeInsets(top: 4, leading: 20, bottom: 12, trailing: 20))
                    .background(measure(.content))
            }
            .scrollDismissesKeyboard(.interactively)
            VStack(spacing: 0) { foot }.background(measure(.foot))
        }
        .font(.callout)
        .foregroundStyle(p.text)
        .background(p.surfaceRaised.ignoresSafeArea())
        .presentationDetents(detents)
    }

    /// 재기 전에는 화면 절반. 화면보다 큰 값은 시스템이 가장 큰 높이로 멈춘다.
    private var detents: Set<PresentationDetent> {
        guard let head = heights[.head], let content = heights[.content] else { return [.medium] }
        return [.height(CGFloat(head + content + (heights[.foot] ?? 0)).rounded(.up))]
    }

    private func measure(_ part: Part) -> some View {
        GeometryReader { geo in
            Measured(value: Double(geo.size.height)) { heights[part] = $0 }
        }
    }
}

extension HandeSheet where Action == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content, @ViewBuilder foot: () -> Foot) {
        self.init(title: title, content: content, action: { EmptyView() }, foot: foot)
    }
}

extension HandeSheet where Foot == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content, @ViewBuilder action: () -> Action) {
        self.init(title: title, content: content, action: action, foot: { EmptyView() })
    }
}

extension HandeSheet where Action == EmptyView, Foot == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, content: content, action: { EmptyView() }, foot: { EmptyView() })
    }
}

/// 시트의 머리: 제목과 ✕. 본문이 따로 있는 시트(글 선택 · 사진 묶음)는 이 머리만 쓴다.
struct SheetHead<Action: View>: View {
    let title: String
    /// ✕ 앞의 글자 단추(알림함의 「기록 복사」).
    @ViewBuilder let action: () -> Action
    @Environment(\.hande) private var p
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(p.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            action()
            Button { dismiss() } label: { HandeLineIcon(.close, size: 22) }
                .buttonStyle(HandeToolStyle(color: p.text2))
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(Strings.close)
                .accessibilityIdentifier("sheet-close")
        }
        .padding(EdgeInsets(top: 12, leading: 20, bottom: 4, trailing: 8))
    }
}

extension SheetHead where Action == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

/// 맨 아래에 붙은 단추 줄. 본문이 밀려도 늘 보인다.
struct SheetFoot<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 8) { content() }
            .padding(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
    }
}

// MARK: 묶음과 줄

/// 제목이 붙은 묶음(설정의 「이름」 「화면」 「기기」 …).
struct SheetSection<Content: View>: View {
    private let title: String
    private let content: Content
    @Environment(\.hande) private var p

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(p.text2)
                .accessibilityAddTraits(.isHeader)
            content
        }
    }
}

/// 묶음 카드: 여러 줄을 한 칸에 담고 줄 사이에만 선을 긋는다. 줄은 저마다 제 위에 선을 긋고(`sheetRule`), 첫 줄의 선은 카드가 밀어 올려 잘라 낸다.
/// 그래서 조건에 따라 줄이 빠져도 선이 남거나 모자라지 않는다.
struct SheetCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.hande) private var p

    var body: some View {
        let box = RoundedRectangle(cornerRadius: Hande.radius)
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.top, -p.lineWidth)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(p.group)
            .clipShape(box)
            .overlay(box.strokeBorder(p.paneEdge, lineWidth: p.lineWidth))
    }
}

private struct SheetRule: ViewModifier {
    @Environment(\.hande) private var p

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) { Rectangle().fill(p.sheetLine).frame(height: p.lineWidth) }
    }
}

extension View {
    /// 묶음 카드 속 줄의 위쪽 선.
    func sheetRule() -> some View { modifier(SheetRule()) }
}

/// 카드 속 한 줄: 왼쪽에 말, 오른쪽에 단추나 표지. 아주 큰 글자에서는 위아래로 놓는다.
struct SheetRow<Main: View, Aside: View>: View {
    @ViewBuilder let main: () -> Main
    @ViewBuilder let aside: () -> Aside
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            main().padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            aside().multilineTextAlignment(stacked ? .leading : .trailing)
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .sheetRule()
    }
}

/// 줄의 말: 이름 아래에 설명, 또는 이름 옆에 이어 쓰는 고정폭 글(기기 이름 · 서버 주소).
struct SheetWords: View {
    let title: String
    var sub: String?
    var code: String?
    @Environment(\.hande) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let code {
                (Text(title) + Text(" ") + Text(verbatim: code).font(.system(.footnote, design: .monospaced)))
            } else {
                Text(title)
            }
            if let sub { Text(sub).font(.subheadline).foregroundStyle(p.text2) }
        }
        .font(.callout)
        .foregroundStyle(p.text)
    }
}

/// 누구인지: 점(사람 · 에이전트) · 이름 · 「나」. 점은 보기만 하는 표지라, 화면 읽기에는 에이전트라고 말로 알린다.
struct SheetWho: View {
    let agent: Bool
    let name: String
    var note: String?
    @Environment(\.hande) private var p

    var body: some View {
        HStack(spacing: 9) {
            SeatDot(agent: agent, size: 9)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(name).font(.callout.weight(.semibold)).foregroundStyle(p.text)
                if let note { Text(note).font(.subheadline).foregroundStyle(p.text2) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([name, note, agent ? Strings.agentBadge : nil].compactMap { $0 }.joined(separator: ", "))
    }
}

/// 작은 표지: 「이 기기」 · 「승인 담당」 · 「폐기됨」.
struct SheetPill: View {
    enum Look { case line, filled, dashed }

    let text: String
    var look = Look.line
    @Environment(\.hande) private var p

    var body: some View {
        let filled = look == .filled
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(filled ? p.surfaceRaised : p.text2)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .frame(minHeight: 22)
            .background(Capsule().fill(filled ? p.text : Color.clear))
            .overlay(Capsule().strokeBorder(filled ? Color.clear : p.lineStrong, style: StrokeStyle(lineWidth: p.lineWidth, dash: look == .dashed ? [4, 3] : [])))
            .fixedSize()
    }
}

// MARK: 글

extension Text {
    /// 글 속의 낱말 하나만 굵게.
    init(_ text: String, strong word: String) {
        guard let at = text.range(of: word) else { self.init(verbatim: text); return }
        self = Text(verbatim: String(text[..<at.lowerBound])) + Text(verbatim: word).bold() + Text(verbatim: String(text[at.upperBound...]))
    }
}

/// 안내 글(15). 글 속에 굵은 낱말이 있으면 `Text` 로 넘긴다.
struct SheetHint: View {
    private let text: Text
    @Environment(\.hande) private var p

    init(_ text: String) { self.text = Text(verbatim: text) }
    init(_ text: Text) { self.text = text }

    var body: some View {
        text
            .font(.subheadline)
            .foregroundStyle(p.text2)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 접힌 줄: 기술 설명 · 지문 · 운영자용 정보. 누르면 제자리에서 펼친다.
struct SheetFold<Content: View>: View {
    private let title: String
    private let testID: String
    private let content: () -> Content
    @State private var open: Bool
    @Environment(\.hande) private var p

    init(_ title: String, testID: String, open: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.testID = testID
        self.content = content
        _open = State(initialValue: open)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    HandeLineIcon(open ? .down : .next, size: 16)
                    Text(title).multilineTextAlignment(.leading)
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? Strings.disclosureOpen : Strings.disclosureClosed)
            .accessibilityIdentifier(testID)
            if open {
                VStack(alignment: .leading, spacing: 10) { content() }
                    .font(.subheadline)
                    .lineSpacing(3)
                    .padding(.leading, 22)
                    .padding(.bottom, 8)
            }
        }
        .foregroundStyle(p.text2)
    }
}

/// 늘 보이는 경고(새 기기 승인).
struct WarnBox: View {
    let text: String
    @Environment(\.hande) private var p

    var body: some View {
        let box = RoundedRectangle(cornerRadius: Hande.radiusM)
        HStack(alignment: .top, spacing: 10) {
            HandeLineIcon(.alert, size: 20).foregroundStyle(p.warnText)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(p.text)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(box.fill(p.warnSoft))
        .overlay(box.strokeBorder(p.warn, lineWidth: p.warnLineWidth))
    }
}

/// 시트에서 한 일의 결과. 실패는 위험 면과 선으로, 성공은 글로만 알린다.
struct SheetMessage: View {
    let text: String
    var failed = true
    @Environment(\.hande) private var p

    var body: some View {
        let box = RoundedRectangle(cornerRadius: Hande.radius)
        Text(text)
            .font(.subheadline)
            .foregroundStyle(p.text)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(box.fill(failed ? p.warnSoft : p.group))
            .overlay(box.strokeBorder(failed ? p.warn : p.paneEdge, lineWidth: failed ? p.warnLineWidth : p.lineWidth))
    }
}

/// 본문 대신 가운데에 서는 글: 새 알림이 없을 때, 새 기기를 승인하거나 거절한 뒤.
struct SheetState: View {
    let title: String
    let text: String
    @Environment(\.hande) private var p

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.callout.weight(.bold)).foregroundStyle(p.text)
            Text(text).font(.subheadline).foregroundStyle(p.text2).lineSpacing(3)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        .padding(.bottom, 28)
        .accessibilityElement(children: .combine)
    }
}

// MARK: 입력과 알림 카드

/// 이름표 · 입력칸 · 안내 한 벌. `problem` 이 있으면 칸의 선이 굵어지고 바로 밑에 까닭이 선다.
struct SheetField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var hint: String?
    var problem: String?
    var mono = false
    var keyboard: UIKeyboardType = .default
    var contentType: UITextContentType?
    var testID: String
    var onSubmit: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            FieldLabel(label).accessibilityHidden(true)
            HandeField(placeholder: placeholder, text: $text, mono: mono, invalid: problem != nil, keyboard: keyboard, contentType: contentType, onSubmit: onSubmit)
                .accessibilityLabel(label)
                .accessibilityIdentifier(testID)
            if let problem { HandeFieldHelper(problem) }
            if let hint { SheetHint(hint) }
        }
    }
}

/// 알림 카드(받은 초대 · 새 기기 · 설정의 경고): 제목 한 줄, 설명, 단추 줄. 실패한 카드만 느낌표와 위험 선이 있다.
struct NoticeCard<Actions: View>: View {
    let title: String
    var text: String?
    var failed = false
    /// 하는 중이면 단추 대신 점 셋과 이 글이 선다.
    var busy: String?
    @ViewBuilder let actions: () -> Actions
    @Environment(\.hande) private var p

    var body: some View {
        let box = RoundedRectangle(cornerRadius: Hande.radius)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                if failed { HandeLineIcon(.alert, size: 20).foregroundStyle(p.warnText) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.callout.weight(.bold)).foregroundStyle(p.text)
                    if let text { Text(text).font(.subheadline).foregroundStyle(p.text2).lineSpacing(3) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            if let busy {
                HStack(spacing: 10) {
                    DotsRow(color: p.person, size: 8)
                    Text(busy).font(.subheadline).foregroundStyle(p.text2)
                }
                .frame(minHeight: 28)
                .accessibilityElement(children: .combine)
            } else {
                actions()
            }
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 16, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(box.fill(p.group))
        .overlay(box.strokeBorder(failed ? p.warn : p.paneEdge, lineWidth: failed ? p.warnLineWidth : p.lineWidth))
    }
}
