// 시작 화면의 틀과 조각(「A 둘레」, #1174): 서버 → 이름 → 로그인 → 등록, 그리고 불을 피우는 중 · 열지 못함. 치수는 웹 styles.css 「시작 화면」의 폰 값이다.
// 틀은 하나다: 단계 막대 → 제목과 한 줄 → 밀리는 본문 → 맨 아래에 붙은 단추. 긴 설명은 접힌 줄(`SheetFold`)에 두고, 움직임은 없다.
import SwiftUI
import FamilyMLSCore
#if canImport(UIKit)
import UIKit
#endif

/// 지문 hex → 화면 행. `SelfService.fingerprintGroups`(4자 묶음 16개)를 둘씩 짝지어 「xxxx xxxx」 8행 — 393×852 에 승인 버튼까지 들어가게.
/// 짧은 입력은 있는 만큼만(채우지 않는다). 등록 화면(EnrollView)과 승인 시트(CandidateApprovalView)가 같은 행을 같은 번호로 보인다.
enum FingerprintRows {
    static let perRow = 2

    static func make(_ hex: String) -> [String] {
        let groups = SelfService.fingerprintGroups(hex).split(separator: " ").map(String.init)
        var rows: [String] = []
        var index = 0
        while index < groups.count {
            let end = min(index + perRow, groups.count)
            rows.append(groups[index..<end].joined(separator: " "))
            index = end
        }
        return rows
    }
}

/// 단계 막대: 「1 서버」 「2 이름」 「3 로그인」 「4 등록」. 지난 칸과 지금 칸은 굵고 남은 칸은 가늘다 — 색이 아니어도 갈린다(낮불은 두 색이 같은 먹이다).
struct StepBar: View {
    let step: Int
    @Environment(\.hande) private var p

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(Array(Strings.onboardingSteps.enumerated()), id: \.offset) { index, name in
                let done = index < step
                VStack(alignment: .leading, spacing: 8) {
                    Rectangle()
                        .fill(done ? p.accent : p.lineStrong)
                        .frame(height: Self.thickness(done: done, p))
                        .frame(height: Self.thickness(done: true, p), alignment: .top)
                    Text(verbatim: "\(index + 1) \(name)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(done ? p.text : p.text2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // 네 칸이 폭을 나눠 쓴다. 더 키우면 글자가 잘리므로 여기서 멈춘다 — 화면 읽기에는 아래 한 줄로 알린다.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Strings.onboardingStep(step, of: Strings.onboardingSteps.count))
    }

    static func thickness(done: Bool, _ p: HandePalette) -> CGFloat {
        if done { return 4 }
        return p.isDay ? 1.5 : 2
    }
}

/// 시작 화면 하나. 열지 못한 화면만 단계 막대가 없다.
struct OnboardingScreen<Content: View, Foot: View>: View {
    private let step: Int?
    private let title: String
    private let line: String?
    private let content: Content
    private let foot: Foot
    @Environment(\.hande) private var p

    init(step: Int?, title: String, line: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder foot: () -> Foot) {
        self.step = step
        self.title = title
        self.line = line
        self.content = content()
        self.foot = foot()
    }

    var body: some View {
        VStack(spacing: 0) {
            if let step {
                StepBar(step: step).padding(EdgeInsets(top: 12, leading: 22, bottom: 8, trailing: 22))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(title).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                        if let line { Text(line).foregroundStyle(p.text2).lineSpacing(3) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: step == nil ? 28 : 12, leading: 22, bottom: 12, trailing: 22))
            }
            .scrollDismissesKeyboard(.interactively)
            VStack(spacing: 10) { foot }
                .padding(EdgeInsets(top: 12, leading: 22, bottom: 12, trailing: 22))
        }
        .font(.callout)
        .foregroundStyle(p.text)
        .background(p.bg.ignoresSafeArea())
    }
}

/// 단추 아래의 글자 단추 줄. 한 줄에 다 못 서면 위아래로 놓는다.
struct StartMore<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { content() }
            VStack(spacing: 0) { content() }
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .buttonStyle(TextButtonStyle())
    }
}

/// 입력칸 위의 이름표.
struct FieldLabel: View {
    let text: String
    @Environment(\.hande) private var p
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(p.text)
    }
}

/// 입력칸: 높이 50 · 반지름 `radiusM` · 입력칸 면에 굵은 쪽 선. 포커스와 오류는 2 짜리 선이고, 꺼지면 면이 없어지고 점선이 된다.
/// 오류의 까닭은 `HandeFieldHelper` 가 밑에 적는다.
struct HandeField: View {
    let placeholder: String
    @Binding var text: String
    var mono = false
    var invalid = false
    var secure = false
    var keyboard: UIKeyboardType = .default
    var contentType: UITextContentType? = nil
    var onSubmit: () -> Void = {}
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool

    var body: some View {
        let box = RoundedRectangle(cornerRadius: Hande.radiusM)
        // 시스템 자리글은 밤에 흐리다.
        let prompt = Text(placeholder).foregroundColor(p.text2)
        Group {
            if secure {
                SecureField(placeholder, text: $text, prompt: prompt)
            } else {
                TextField(placeholder, text: $text, prompt: prompt)
            }
        }
        .font(mono ? .system(.callout, design: .monospaced) : .callout)
        .foregroundStyle(enabled ? p.text : p.disabledFg)
        .keyboardType(keyboard)
        .textContentType(contentType)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .focused($focused)
        .onSubmit(onSubmit)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 50)
        .background(box.fill(enabled ? p.fieldBg : Color.clear))
        .overlay(box.strokeBorder(line, style: StrokeStyle(lineWidth: invalid || focused ? 2 : p.lineWidth, dash: enabled ? [] : [5, 4])))
    }

    private var line: Color {
        if invalid { return p.warn }
        return focused ? p.focus : p.lineStrong
    }
}

/// 입력칸 밑의 까닭: 느낌표와 글. 칸의 굵은 선과 함께 선다 — 색만으로 알리지 않는다.
struct HandeFieldHelper: View {
    let text: String
    @Environment(\.hande) private var p
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            HandeLineIcon(.alert, size: 18).padding(.top, 1)
            Text(text).font(.subheadline.weight(.semibold)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(p.warnText)
        .accessibilityElement(children: .combine)
    }
}

/// 지문 여덟 줄이 한 칸에 위에서 아래로 선다. `ticked` 를 주면 줄 전체가 단추이고 오른쪽에 고르는 칸이 있다.
/// 등록 화면(칸 없음)과 승인 시트(칸 있음)가 같은 줄 · 같은 번호를 보인다(§A1 ①).
struct FingerprintList: View {
    let groups: [String]
    var ticked: Binding<Set<Int>>? = nil
    var disabled = false
    @Environment(\.hande) private var p
    @ScaledMetric(relativeTo: .subheadline) private var numberWidth: CGFloat = 14

    var body: some View {
        SheetCard {
            ForEach(Array(groups.enumerated()), id: \.offset) { index, value in
                row(index, value).sheetRule()
            }
        }
    }

    @ViewBuilder
    private func row(_ index: Int, _ value: String) -> some View {
        if let ticked {
            let on = ticked.wrappedValue.contains(index)
            Button {
                if ticked.wrappedValue.contains(index) {
                    ticked.wrappedValue.remove(index)
                } else {
                    ticked.wrappedValue.insert(index)
                }
            } label: {
                rowBody(index, value, height: 44) { PickMark(picked: on, off: disabled && !on, side: 24) }
            }
            .buttonStyle(RowPressStyle())
            .disabled(disabled)
            .accessibilityLabel(Strings.fingerprintRowLabel(index + 1, value, ticked: on))
        } else {
            rowBody(index, value, height: 36) { EmptyView() }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Strings.fingerprintRowLabel(index + 1, value, ticked: nil))
        }
    }

    private func rowBody<Mark: View>(_ index: Int, _ value: String, height: CGFloat, @ViewBuilder mark: () -> Mark) -> some View {
        HStack(spacing: 14) {
            Text("\(index + 1)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(p.text2)
                .frame(minWidth: numberWidth, alignment: .leading)
            Text(verbatim: value)
                .font(.system(.body, design: .monospaced).weight(.semibold))
                .foregroundStyle(p.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
            mark()
        }
        .frame(minHeight: height)
        .contentShape(Rectangle())
    }
}

/// 점 3개(정지 — #601: 움직이는 점은 일하는 중을 암시하므로 대기 문구 옆에는 고정).
struct DotsRow: View {
    let color: Color
    var size: CGFloat = 6
    var body: some View {
        HStack(spacing: size / 2) {
            ForEach(0..<3, id: \.self) { _ in
                Circle().fill(color).frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// 「불을 피우는 중…」: 이름을 정한 뒤 암호 키를 만들고 처음 연결하는 동안. 둘러앉은 큰 둘레와 글뿐이고 움직임은 없다.
struct KindlingView: View {
    @Environment(\.hande) private var p

    var body: some View {
        VStack(spacing: 26) {
            BigRingArt()
            VStack(spacing: 8) {
                Text(Strings.kindlingTitle).font(.title2.weight(.bold)).foregroundStyle(p.text)
                Text(Strings.kindlingBody).font(.callout).foregroundStyle(p.text2)
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.bg.ignoresSafeArea())
        .accessibilityElement(children: .combine)
    }
}

/// 열지 못함. 까닭의 첫 문단은 읽는 글이고, 빈 줄 뒤는 운영자에게 보낼 기록이라 고정폭 칸에 담는다(길게 누르면 고를 수 있다).
struct FatalView: View {
    let reason: String
    @Environment(\.hande) private var p

    var body: some View {
        let parts = reason.components(separatedBy: "\n\n")
        let record = parts.dropFirst().joined(separator: "\n\n")
        let box = RoundedRectangle(cornerRadius: Hande.radiusM)
        OnboardingScreen(step: nil, title: Strings.fatalTitle, line: parts[0]) {
            if !record.isEmpty {
                Text(verbatim: record)
                    .font(.system(.footnote, design: .monospaced))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(box.fill(p.surface))
                    .overlay(box.strokeBorder(p.paneEdge, lineWidth: p.lineWidth))
            }
        } foot: {
            EmptyView()
        }
    }
}
