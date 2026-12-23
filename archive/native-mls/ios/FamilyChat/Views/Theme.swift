// 「한데」 모닥불 테마(#405 P2 → 디자인 1차 2026-10-31 → 「A 둘레」 2026-12-22, #1174): 불(주황) · 사람(크림색 점 ●) · 에이전트(파란 점 ●,
// 낮불에서는 ◆). 밤 테마가 기본·고정(오너 결정)이고, 낮불(e-ink·밝은 곳)은 설정에서 고르는 별도 고대비 테마다 —
// 밤을 그대로 밝게 뒤집은 라이트 모드가 아니다(그라데이션·반투명 0). 그림자와 빛남은 어느 테마에도 없다.
// 토큰 정본: docs/design/hande-tokens.json (iOS·Android·한데 웹이 같은 값을 쓴다).
import SwiftUI
import FamilyMLSCore

/// 테마 모드 — 설정 「화면」. `UserDefaults.standard` 키 `hande.theme`(서버 스코프 밖: 기기 표시 설정).
/// 테마 리디자인 5차(2026-12-16): 밤(기본·고정) · 낮불(e-ink) · 볕(밝은 곳 일반) · 시스템(auto — iPhone 이 라이트면 볕, 아니면 밤).
/// office 는 웹 전용이라 앱에는 없다. 저장값 문자열은 웹 `hande:theme` 과 같은 이름(night · day · sun · auto).
enum HandeThemeMode: String, CaseIterable, Identifiable {
    case night, day, sun, auto
    var id: String { rawValue }
    static let storageKey = "hande.theme"
    /// 저장값이 없거나 모르는 값이면 밤.
    static func from(_ raw: String?) -> HandeThemeMode { raw.flatMap(HandeThemeMode.init(rawValue:)) ?? .night }
    /// 실제로 그릴 테마 — 시스템 따라가기는 라이트면 볕, 아니면 밤(낮불은 e-ink 전용이라 고를 때만).
    func resolved(systemLight: Bool) -> HandeThemeMode {
        if self == .auto { return systemLight ? .sun : .night }
        return self
    }
    /// 이 모드의 팔레트. auto 는 `HandeThemeHost` 가 `resolved` 로 바꾼 뒤 부른다(바꾸기 전에는 밤).
    var palette: HandePalette {
        switch self {
        case .day: return .day
        case .sun: return .sun
        case .night, .auto: return .night
        }
    }
    /// 창의 색 체계. nil = 시스템을 따른다(auto).
    var colorScheme: ColorScheme? {
        switch self {
        case .night: return .dark
        case .day, .sun: return .light
        case .auto: return nil
        }
    }
}

/// 앱 뿌리에 테마를 건다(테마 리디자인 5차). 「시스템」은 색 체계를 비워 두고 iPhone 의 라이트/다크를 읽어 볕/밤 팔레트를 고른다.
struct HandeThemeHost: ViewModifier {
    let mode: HandeThemeMode
    @Environment(\.colorScheme) private var systemScheme
    func body(content: Content) -> some View {
        let drawn = mode.resolved(systemLight: systemScheme == .light)
        return content
            .environment(\.hande, drawn.palette)
            .preferredColorScheme(mode.colorScheme)
            .tint(drawn.palette.accentText)
    }
}

/// 색 토큰 한 벌(밤 / 낮불 / 볕). 뷰는 `@Environment(\.hande)` 로 받는다.
/// 이름과 값은 정본 docs/design/hande-tokens.json v3 `role.color` 55개 그대로다(`bg-pane` → `bgPane`). 바꿀 때는 정본부터 고친다 —
/// 웹 시험 web/hande/tests/app-tokens.test.mjs 가 이름과 값을 하나씩 대조한다. 색이 같아도 쓰임이 다르면 다른 역할을 쓴다(낮불에서 갈라진다).
/// `isDay` = 낮불(e-ink) 모양 규칙(◆ · 굵은 선 · 움직임 0).
struct HandePalette: Equatable {
    // 바탕: 대화 칸과 시작 화면 · 목록 칸 · 목록 머리와 그 글자.
    let bg, bgPane, headBg, onHead: Color
    // 면: 띠와 목록 속 알림 · 짙은 면(파일 그림 자리, 떠 있는 알약) · 시트 · 시트 속 묶음 · 입력칸 · 코드 · 말풍선 안 링크 카드 · 스킬 이름 알약 · 누른 줄 · 시트 뒤 가림막.
    let surface, surface2, surfaceRaised, group, fieldBg, codeBg, linkBg, chipBg, press, backdrop: Color
    // 잉걸불: 밤의 목록 아래에만(낮불 · 볕은 nil).
    let edgeGlow: Color?
    // 글자: 본문 · 보조(시각, 설명) · 꺼진 단추와 멈춘 것(투명도로 흐리지 않는다).
    let text, text2, disabledFg: Color
    // 선: 칸 사이 · 입력칸과 둘째 단추 테두리, 꺼진 단추 점선 · 시트 묶음 안 · 에이전트 말풍선 안.
    let line, lineStrong, sheetLine, agentInner: Color
    // 사람 표지 ● · 에이전트 표지(낮불 ◆)와 이름 글자, 글자 단추 · 에이전트 말풍선의 면과 선. 사람과 AI 를 색과 모양으로 구별하는 것은 제품 원칙 1번이다.
    let person, agent, agentText, agentSoft, agentLine: Color
    // 말풍선: 내 것 · 남의 것 · 내 말풍선 속 부른 이름과 그 앞 표지.
    let me, onMe, meLine, you, onYou, youLine, mentionText, mentionMark: Color
    // 불: 보내기와 답 쓰기에만(낮불의 주황은 여기뿐) · 눌림 · 글자 · 테두리(낮불만).
    let primary, primaryPress, onPrimary, primaryLine: Color
    // 강조: 주 단추 · 「내 차례」 「답변 필요」 알약 · 고른 칸 · 질문 카드 테두리와 그 글자 · 「새 글」 글자와 알림 점 · 「권장」 알약의 면과 글자.
    let accent, onAccent, accentText, accentSoft, recText: Color
    // 둘레 표지: 가운데 불 · 바탕 · 고리. 목록에서 열린 방: 바탕 · 낮불의 안쪽 선.
    let flame, ringBg, ringLine, sel, selLine: Color
    // 위험: 선 · 글자와 표시 · 바탕. 반드시 글자와 함께 쓴다(빨강과 초록의 짝을 만들지 않는다).
    let warn, warnText, warnSoft: Color
    // 키보드로 움직일 때의 굵은 선 · 토스트의 면과 글자.
    let focus, toastBg, toastFg: Color
    let isDay: Bool

    // MARK: 모양(정본 `role.shape` 과 별칭) — 이것도 같은 시험이 대조한다.

    /// 선 굵기 `line-w` — 낮불은 e-ink 에서 1px 이 끊겨 1.5.
    var lineWidth: CGFloat { isDay ? 1.5 : 1 }
    /// 질문 카드 테두리 `card-line-w`.
    var cardLineWidth: CGFloat { isDay ? 2 : 1.5 }
    /// 위험 선 `warn-w`.
    var warnLineWidth: CGFloat { isDay ? 2 : 1 }
    /// 선 아이콘 굵기 `icon-w`(24 격자).
    var iconWidth: CGFloat { isDay ? 2 : 1.75 }
    /// 묶음 · 카드 · 띠의 테두리(`pane-edge-w`): 밤 · 볕은 면의 색으로 갈라지므로 선이 없고, 낮불은 면이 모두 흰색이라 먹 선으로 묶는다.
    var paneEdge: Color { isDay ? line : .clear }
    /// 주 단추 눌림 `accent-press` — 낮불의 먹 단추는 더 어두워질 수 없어 그대로다.
    var accentPress: Color { isDay ? accent : primaryPress }

    enum ButtonKind: CaseIterable { case primary, send, secondary, danger }

    /// 단추 네 종의 기본 · 눌림 · 꺼짐(웹 styles.css 의 `button.primary` · 보내기 · `.secondary` · `.danger` 와 같다).
    /// 꺼진 단추는 넷 다 바탕 없이 점선 테두리에 `disabledFg` 글자다. 투명도로 흐리지 않는다.
    func buttonFace(_ kind: ButtonKind, pressed: Bool, enabled: Bool = true) -> HandeButtonFace {
        guard enabled else {
            return HandeButtonFace(fill: .clear, stroke: lineStrong, text: disabledFg, lineWidth: lineWidth, dash: [5, 4])
        }
        switch kind {
        case .primary: return HandeButtonFace(fill: pressed ? accentPress : accent, stroke: .clear, text: onAccent, lineWidth: 0)
        // 보내기 · 답 쓰기. 낮불에서 주황은 이 단추뿐이다.
        case .send: return HandeButtonFace(fill: pressed ? primaryPress : primary, stroke: primaryLine, text: onPrimary, lineWidth: lineWidth)
        case .secondary: return HandeButtonFace(fill: pressed ? press : .clear, stroke: lineStrong, text: text, lineWidth: lineWidth)
        case .danger: return HandeButtonFace(fill: warnSoft, stroke: pressed ? warnText : warn, text: warnText, lineWidth: warnLineWidth)
        }
    }

    static let night = HandePalette(
        bg: Color(hande: 0x161B28), bgPane: Color(hande: 0x10141F), headBg: Color(hande: 0x10141F), onHead: Color(hande: 0xF1EEE7),
        surface: Color(hande: 0x212839), surface2: Color(hande: 0x2B3348), surfaceRaised: Color(hande: 0x1D2434), group: Color(hande: 0x283045),
        fieldBg: Color(hande: 0x161B28), codeBg: Color(hande: 0x121724), linkBg: Color(hande: 0x1D2333), chipBg: Color(hande: 0x2A3E64),
        press: Color(hande: 0x2B3348), backdrop: Color(hande: 0x06080D).opacity(0.62),
        edgeGlow: Color(hande: 0x4A2A14),
        text: Color(hande: 0xF1EEE7), text2: Color(hande: 0xB0B5C3), disabledFg: Color(hande: 0xA5ABBC),
        line: Color(hande: 0x2E364A), lineStrong: Color(hande: 0x7682A0), sheetLine: Color(hande: 0x3A4560), agentInner: Color(hande: 0x3A4C6E),
        person: Color(hande: 0xF1DFBD), agent: Color(hande: 0x7FB0FF), agentText: Color(hande: 0xA9C9FF), agentSoft: Color(hande: 0x1E2D4C),
        agentLine: .clear,
        me: Color(hande: 0xEBD9B4), onMe: Color(hande: 0x231D11), meLine: .clear, you: Color(hande: 0x282F40),
        onYou: Color(hande: 0xF1EEE7), youLine: .clear, mentionText: Color(hande: 0x1D4C94), mentionMark: Color(hande: 0x2C66C4),
        primary: Color(hande: 0xF7A24B), primaryPress: Color(hande: 0xDE9244), onPrimary: Color(hande: 0x241604), primaryLine: .clear,
        accent: Color(hande: 0xF7A24B), onAccent: Color(hande: 0x241604), accentText: Color(hande: 0xF7A24B), accentSoft: Color(hande: 0x3B3226),
        recText: Color(hande: 0xFFC385),
        flame: Color(hande: 0xF7A24B), ringBg: Color(hande: 0x262D3F), ringLine: Color(hande: 0x465069), sel: Color(hande: 0x262E42),
        selLine: .clear,
        warn: Color(hande: 0xA8615A), warnText: Color(hande: 0xFFB3A3), warnSoft: Color(hande: 0x3A2529),
        focus: Color(hande: 0xF1DFBD), toastBg: Color(hande: 0x2B3348), toastFg: Color(hande: 0xF1EEE7),
        isDay: false)

    static let day = HandePalette(
        bg: Color(hande: 0xFFFFFF), bgPane: Color(hande: 0xFFFFFF), headBg: Color(hande: 0xFFFFFF), onHead: Color(hande: 0x111111),
        surface: Color(hande: 0xFFFFFF), surface2: Color(hande: 0xECECE8), surfaceRaised: Color(hande: 0xFFFFFF), group: Color(hande: 0xFFFFFF),
        fieldBg: Color(hande: 0xFFFFFF), codeBg: Color(hande: 0xECECE8), linkBg: .clear, chipBg: .clear,
        press: Color(hande: 0xECECE8), backdrop: .clear,
        edgeGlow: nil,
        text: Color(hande: 0x111111), text2: Color(hande: 0x3A3A38), disabledFg: Color(hande: 0x5C5C58),
        line: Color(hande: 0x111111), lineStrong: Color(hande: 0x111111), sheetLine: Color(hande: 0x111111), agentInner: Color(hande: 0x111111),
        person: Color(hande: 0x111111), agent: Color(hande: 0x1B4C9B), agentText: Color(hande: 0x1B4C9B), agentSoft: Color(hande: 0xFFFFFF),
        agentLine: Color(hande: 0x1B4C9B),
        me: Color(hande: 0x111111), onMe: Color(hande: 0xFFFFFF), meLine: Color(hande: 0x111111), you: Color(hande: 0xFFFFFF),
        onYou: Color(hande: 0x111111), youLine: Color(hande: 0x111111), mentionText: Color(hande: 0xBFD5FA), mentionMark: Color(hande: 0x7FB0FF),
        primary: Color(hande: 0xD9741A), primaryPress: Color(hande: 0xC36817), onPrimary: Color(hande: 0x111111), primaryLine: Color(hande: 0x111111),
        accent: Color(hande: 0x111111), onAccent: Color(hande: 0xFFFFFF), accentText: Color(hande: 0x111111), accentSoft: .clear,
        recText: Color(hande: 0x111111),
        flame: Color(hande: 0x111111), ringBg: Color(hande: 0xFFFFFF), ringLine: Color(hande: 0x9A9A96), sel: Color(hande: 0xECECE8),
        selLine: Color(hande: 0x111111),
        warn: Color(hande: 0x111111), warnText: Color(hande: 0x111111), warnSoft: Color(hande: 0xFFFFFF),
        focus: Color(hande: 0x111111), toastBg: Color(hande: 0x111111), toastFg: Color(hande: 0xFFFFFF),
        isDay: true)

    /// 볕: 밝은 곳의 일반 화면. 모양 규칙은 밤과 같다(● · 실선).
    static let sun = HandePalette(
        bg: Color(hande: 0xF6F9FC), bgPane: Color(hande: 0xE7EEF5), headBg: Color(hande: 0xE7EEF5), onHead: Color(hande: 0x1A212A),
        surface: Color(hande: 0xFFFFFF), surface2: Color(hande: 0xDAE4EE), surfaceRaised: Color(hande: 0xFFFFFF), group: Color(hande: 0xEEF3F8),
        fieldBg: Color(hande: 0xFFFFFF), codeBg: Color(hande: 0xEDF2F7), linkBg: Color(hande: 0xEEF3F8), chipBg: Color(hande: 0xC9DDF7),
        press: Color(hande: 0xDAE4EE), backdrop: Color(hande: 0x141C26).opacity(0.42),
        edgeGlow: nil,
        text: Color(hande: 0x1A212A), text2: Color(hande: 0x4B5866), disabledFg: Color(hande: 0x55616F),
        line: Color(hande: 0xD0DBE6), lineStrong: Color(hande: 0x718093), sheetLine: Color(hande: 0xD0DBE6), agentInner: Color(hande: 0xB4C9E6),
        person: Color(hande: 0x1A212A), agent: Color(hande: 0x1F62C4), agentText: Color(hande: 0x1A55AD), agentSoft: Color(hande: 0xDFEBFB),
        agentLine: .clear,
        me: Color(hande: 0x2A3441), onMe: Color(hande: 0xFFFFFF), meLine: .clear, you: Color(hande: 0xFFFFFF),
        onYou: Color(hande: 0x1A212A), youLine: Color(hande: 0xD0DBE6), mentionText: Color(hande: 0xA9C9FF), mentionMark: Color(hande: 0x7FB0FF),
        primary: Color(hande: 0xBF4C00), primaryPress: Color(hande: 0xAC4400), onPrimary: Color(hande: 0xFFFFFF), primaryLine: .clear,
        accent: Color(hande: 0xBF4C00), onAccent: Color(hande: 0xFFFFFF), accentText: Color(hande: 0xA84300), accentSoft: Color(hande: 0xFBE6D6),
        recText: Color(hande: 0x8F3A00),
        flame: Color(hande: 0xD9600F), ringBg: Color(hande: 0xFFFFFF), ringLine: Color(hande: 0xC3CFDB), sel: Color(hande: 0xFFFFFF),
        selLine: .clear,
        warn: Color(hande: 0xC4675D), warnText: Color(hande: 0xA3261B), warnSoft: Color(hande: 0xFBE8E5),
        focus: Color(hande: 0x1A212A), toastBg: Color(hande: 0x1A212A), toastFg: Color(hande: 0xFFFFFF),
        isDay: false)
}

/// 버튼 한 상태의 면·선·글자. `dash` 가 비어 있지 않으면 점선(꺼진 단추).
struct HandeButtonFace: Equatable {
    let fill: Color
    let stroke: Color
    let text: Color
    let lineWidth: CGFloat
    var dash: [CGFloat] = []
    var strokeStyle: StrokeStyle { StrokeStyle(lineWidth: lineWidth, dash: dash) }
}

extension Color {
    /// 토큰 JSON 의 `#RRGGBB` 그대로.
    init(hande hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
}

private struct HandePaletteKey: EnvironmentKey {
    static let defaultValue = HandePalette.night
}

extension EnvironmentValues {
    var hande: HandePalette {
        get { self[HandePaletteKey.self] }
        set { self[HandePaletteKey.self] = newValue }
    }
}

/// 테마와 무관한 치수. 반지름은 정본 `role.shape` 의 밤 · 낮불 · 볕 값이다(셋이 같다. office 만 다르고, office 는 웹 전용이다).
enum Hande {
    /// 단추.
    static let radiusS: CGFloat = 10
    /// 목록 줄 · 띠 · 시트 단추.
    static let radiusM: CGFloat = 12
    /// 묶음 · 카드.
    static let radius: CGFloat = 16
    /// 시트 · 질문 카드.
    static let radiusL: CGFloat = 20
    /// 말풍선의 큰 모서리와, 말한 쪽을 가리키는 작은 모서리 하나(남의 말은 왼쪽 위, 내 말은 오른쪽 아래).
    static let bubbleRadius: CGFloat = 20
    static let bubbleTail: CGFloat = 6
}

/// 대화 목록의 배경: 목록 칸 바탕 + 밤에만 맨 아래에 깔리는 잉걸불(웹 폰과 같은 높이 64). 낮불 · 볕은 단색이다.
/// 방과 시작 화면은 `bg`, 시트는 `surfaceRaised` 단색을 쓴다.
struct CampfireBackground: View {
    @Environment(\.hande) private var p
    var body: some View {
        p.bgPane
            .overlay(alignment: .bottom) {
                if let glow = p.edgeGlow {
                    LinearGradient(colors: [glow, glow.opacity(0)], startPoint: .bottom, endPoint: .top).frame(height: 64)
                }
            }
            .ignoresSafeArea()
    }
}

/// 자리 점 하나: 사람 ● / 에이전트 ● · 낮불의 에이전트는 ◆(회색 16단계 e-ink 에서도 모양으로 구별).
struct SeatDot: View {
    var agent = false
    /// 대기 중인 에이전트는 속이 비어 있다.
    var hollow = false
    var size: CGFloat = 8
    @Environment(\.hande) private var p

    private var diamond: Bool { agent && p.isDay }

    var body: some View {
        Group {
            switch (diamond, hollow) {
            case (true, true): RoundedRectangle(cornerRadius: 1).strokeBorder(p.agent, lineWidth: 2).rotationEffect(.degrees(45))
            case (true, false): RoundedRectangle(cornerRadius: 1).fill(p.agent).padding(0.5).rotationEffect(.degrees(45))
            case (false, true): Circle().strokeBorder(p.agent, lineWidth: 2)
            case (false, false): Circle().fill(agent ? p.agent : p.person)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 둘러앉은 자리 점 나열: 사람 먼저, 에이전트 뒤. `RoomGlance.maxSeats` 까지만.
struct SeatDots: View {
    let people: Int
    let agents: Int
    var size: CGFloat = 8

    var body: some View {
        HStack(spacing: size / 2) {
            ForEach(0..<min(people, RoomGlance.maxSeats), id: \.self) { _ in SeatDot(size: size) }
            ForEach(0..<min(agents, max(0, RoomGlance.maxSeats - people)), id: \.self) { _ in SeatDot(agent: true, size: size) }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 한데 고유 UI 아이콘 세트(디자인 2차-B B2, 2026-10-31). path 정본은 HandeIconArt(docs/design/icons/ui/*.svg 그대로).

/// 아이콘 14종: 불 세기 1~3 · 꺼진 자리 · 불지기 · 지문(대조) · 기기 4종 · 자리 · 초대 벨 · 순서 편집 · 덮어 두기.
enum HandeIcon: Equatable, CaseIterable {
    case flame(Int)
    case embersOut, keeper, fingerprintRows, deviceIPhone, deviceAndroid, devicePC, deviceWeb, seat, inviteBell, reorder, cover

    static let allCases: [HandeIcon] = [.flame(1), .flame(2), .flame(3), .embersOut, .keeper, .fingerprintRows,
                                        .deviceIPhone, .deviceAndroid, .devicePC, .deviceWeb, .seat, .inviteBell, .reorder, .cover]

    /// 불꽃을 뺀 아이콘의 정본(선 + 역할색 채움). 불꽃은 `HandeIconArt.tongues`.
    var art: HandeIconArt.Icon? {
        switch self {
        case .flame: return nil
        case .embersOut: return HandeIconArt.embersOut
        case .keeper: return HandeIconArt.keeper
        case .fingerprintRows: return HandeIconArt.fingerprintRows
        case .deviceIPhone: return HandeIconArt.deviceIPhone
        case .deviceAndroid: return HandeIconArt.deviceAndroid
        case .devicePC: return HandeIconArt.devicePC
        case .deviceWeb: return HandeIconArt.deviceWeb
        case .seat: return HandeIconArt.seat
        case .inviteBell: return HandeIconArt.inviteBell
        case .reorder: return HandeIconArt.reorder
        case .cover: return HandeIconArt.cover
        }
    }

    /// 이 아이콘이 쓰는 path 문자열 전부(파서 검사용).
    var paths: [String] {
        if case .flame = self { return HandeIconArt.tongues.map(\.d) }
        return art?.paths ?? []
    }
}

/// 아이콘 그리기: 24 뷰박스를 `size` 로 비례, 선 1.6×배율 둥근 끝/모서리 `color ?? p.text`. 역할색 채움은 팔레트
/// (불 `flame` · 깊은 불 `accentPress` · 사람 · 에이전트 · 글자 — 낮불은 에이전트만 파랑이고 나머지는 먹이다). 불꽃: 켜진 갈래 = 채움(낮불은 먹 채움 + 먹 선),
/// 꺼진 갈래 = 선만(밤 글자색 35% / 낮불 먹). 낮불 `seat` 의 에이전트 점은 ◆. `dim` 은 불꽃을 멈춘 색으로(꺼진 자리).
struct HandeIconView: View {
    let icon: HandeIcon
    var size: CGFloat = 24
    var color: Color? = nil
    var dim = false
    @Environment(\.hande) private var p

    init(_ icon: HandeIcon, size: CGFloat = 24, color: Color? = nil, dim: Bool = false) {
        self.icon = icon
        self.size = size
        self.color = color
        self.dim = dim
    }

    var body: some View {
        let scale = size / 24
        let transform = CGAffineTransform(scaleX: scale, y: scale)
        let line = StrokeStyle(lineWidth: 1.6 * scale, lineCap: .round, lineJoin: .round)
        ZStack {
            if case .flame(let level) = icon {
                ForEach(Array(HandeIconArt.tongues.enumerated()), id: \.offset) { _, tongue in
                    let path = OpeningArt.path(tongue.d).applying(transform)
                    if level >= tongue.litFrom {
                        path.fill(dim ? p.disabledFg : fillColor(tongue.role))
                        if p.isDay {
                            path.stroke(dim ? p.disabledFg : lineColor, style: line)
                        }
                    } else {
                        path.stroke(p.isDay ? lineColor : lineColor.opacity(0.35), style: line)
                    }
                }
            } else if let art = icon.art {
                ForEach(Array(art.strokes.enumerated()), id: \.offset) { _, d in
                    OpeningArt.path(d).applying(transform).stroke(lineColor, style: line)
                }
                ForEach(Array(art.fills.enumerated()), id: \.offset) { _, item in
                    OpeningArt.path(p.isDay ? (item.dayDiamond ?? item.d) : item.d).applying(transform).fill(fillColor(item.role))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var lineColor: Color { color ?? p.text }

    private func fillColor(_ role: HandeIconArt.Role) -> Color {
        switch role {
        case .agent: return p.agent
        case .ink: return lineColor
        case .ember: return p.flame
        case .emberDeep: return p.accentPress
        case .person: return p.person
        }
    }
}

/// 오늘의 불 세기(1~3단, 숫자 없음) — 목록 방 아이콘. 꺼진 자리는 멈춘 색(`dim`). 이모지 🔥 대신 벡터(디자인 1차 1b → 2차-B 정본 불꽃).
struct FlameIcon: View {
    let level: Int
    var dim = false
    var size: CGFloat = 26

    /// 24×24 뷰박스의 불꽃 세 갈래(왼쪽·가운데·오른쪽, 정본 path) — 파서 검사용.
    static let tongues = HandeIconArt.tongues.map(\.d)

    var body: some View {
        HandeIconView(.flame(level), size: size, dim: dim)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Strings.fireLevelLabel(level))
    }
}

/// 꺼진 자리 아이콘(엇갈린 장작 + 연기, 멈춘 색) — 이모지 🪵 대신 벡터(2차-B `embers-out`).
struct LogIcon: View {
    var size: CGFloat = 24
    @Environment(\.hande) private var p
    var body: some View {
        HandeIconView(.embersOut, size: size, color: p.disabledFg)
    }
}

/// hande 워드마크(오프닝 · 시작 화면 · 목록 머리 공용): Questrial 윤곽(HandeWordmarkArt) · 머리 글자색 `onHead`.
/// `size` 는 글자 크기(1em)와 같다 — 높이는 어센더까지 약 0.71em. 오프닝은 그림에 맞춘 크림색을 `color` 로 준다.
struct HandeWordmark: View {
    var size: CGFloat = 32
    var color: Color? = nil
    @Environment(\.hande) private var p
    var body: some View {
        let scale = size / 1000
        HandeWordmarkShape()
            .fill(color ?? p.onHead)
            .frame(width: HandeWordmarkArt.width * scale, height: HandeWordmarkArt.height * scale)
            .accessibilityElement()
            .accessibilityLabel(Strings.appName)
    }
}

/// HandeWordmarkArt 윤곽을 주어진 칸에 비율 그대로 맞춘다.
struct HandeWordmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / HandeWordmarkArt.width, rect.height / HandeWordmarkArt.height)
        return OpeningArt.path(HandeWordmarkArt.d)
            .applying(CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: rect.minX / scale, y: rect.minY / scale))
    }
}

/// 주 버튼: 48pt(로그인은 52) · 반경 16 · 강조 채움(밤 · 볕 불색, 낮불 먹) + 그 위 글자. 한 화면에 큰 강조 면은 1~2개.
/// 꺼지면 바탕 없이 점선(`HandePalette.buttonFace`).
struct HandePrimaryButtonStyle: ButtonStyle {
    var minHeight: CGFloat = 48
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let face = p.buttonFace(.primary, pressed: configuration.isPressed, enabled: enabled)
        return configuration.label
            .font(.body.weight(p.isDay ? .bold : .semibold))
            .foregroundStyle(face.text)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .background(RoundedRectangle(cornerRadius: Hande.radius).fill(face.fill))
            .overlay(RoundedRectangle(cornerRadius: Hande.radius).stroke(face.stroke, style: face.strokeStyle))
    }
}

/// 보조 버튼(선만, 반경 16): 눌림은 `press` 면, 꺼지면 점선.
struct HandeSecondaryButtonStyle: ButtonStyle {
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let face = p.buttonFace(.secondary, pressed: configuration.isPressed, enabled: enabled)
        return configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(face.text)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: Hande.radius).fill(face.fill))
            .overlay(RoundedRectangle(cornerRadius: Hande.radius).stroke(face.stroke, style: face.strokeStyle))
    }
}

// MARK: - 디자인 2차-A(2026-10-31) 공용 부품: 위험 버튼 · 배너 · 토스트 · 설정 카드.

// 위험 버튼 `HandeDangerButtonStyle`(46pt)과 정적 점 3개 `DotsRow(color:size:)` 는 온보딩 부품(OnboardingKit.swift)에 있다 —
// 설정 「위험 구역」·배너·알림함도 같은 것을 쓴다. 상태별 값은 `HandePalette.buttonFace`.

/// 머리 바로 아래에 화면 폭 전체로 깔리는 띠: 연결 끊김 · 기록 어긋남 · 멈춘 방. 느낌표와 글이 뜻을 전하고, 색은 거든다.
/// 첫 문장(또는 제목)이 굵다. 「자세히」는 제자리에서 펼치거나(`details`) 다른 창을 연다(`more`).
struct HandeStrip<Details: View>: View {
    private let lead: String
    private let rest: String
    private let more: (() -> Void)?
    /// 제자리에서 펼치는 띠만 값이 있다.
    private let expanded: Bool?
    private let details: Details
    @Environment(\.hande) private var p

    /// 굵은 제목과 그 아래 설명. 「자세히」를 누르면 띠 안에서 펼친다.
    init(title: String, text: String, open: Binding<Bool>, @ViewBuilder details: () -> Details) {
        lead = title
        rest = "\n" + text
        more = { open.wrappedValue.toggle() }
        expanded = open.wrappedValue
        self.details = details()
    }

    var body: some View {
        Group {
            // 펼치면 길어질 수 있는 띠만 높이를 묶는다 — 대화가 밀려나지 않게.
            if expanded == nil { line } else { CappedScroll(limit: 300) { line } }
        }
        .background(p.warnSoft)
        .overlay(alignment: .bottom) { Rectangle().fill(p.warn).frame(height: p.warnLineWidth) }
    }

    private var line: some View {
        HStack(alignment: .top, spacing: 11) {
            HandeLineIcon(.alert).foregroundStyle(p.warnText)
            VStack(alignment: .leading, spacing: 0) {
                (Text(lead).fontWeight(.semibold) + Text(rest))
                    .font(.subheadline)
                    .foregroundStyle(p.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let more {
                    Button(action: more) {
                        HStack(spacing: 6) {
                            HandeLineIcon(expanded == true ? .down : .next, size: 16)
                            Text(Strings.haltedDetails)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(p.text2)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(expanded.map { $0 ? Strings.disclosureOpen : Strings.disclosureClosed } ?? "")
                    if expanded == true { details.padding(.leading, 22).padding(.bottom, 8) }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

extension HandeStrip where Details == EmptyView {
    /// 한 줄 안내. 문장이 둘 이상이면 첫 문장이 굵다.
    init(_ text: String) {
        if let gap = text.range(of: ". ") {
            lead = text[..<gap.lowerBound] + "."
            rest = " " + text[gap.upperBound...]
        } else {
            lead = ""
            rest = text
        }
        more = nil
        expanded = nil
        details = EmptyView()
    }

    /// 굵은 제목과 그 아래 설명. 「자세히」를 누르면 다른 창을 연다.
    init(title: String, text: String, more: @escaping () -> Void) {
        lead = title
        rest = "\n" + text
        self.more = more
        expanded = nil
        details = EmptyView()
    }
}

/// 내용만큼 자라다가 `limit` 에서 멈추고, 넘치면 그 안에서 위아래로 넘기는 칸.
struct CappedScroll<Content: View>: View {
    let limit: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        Cap(limit: limit) { ScrollView(.vertical) { content } }
    }

    /// 스크롤 칸은 받은 높이를 다 쓰므로, 내용의 높이를 물어 `limit` 과 견준 만큼만 준다.
    private struct Cap: Layout {
        let limit: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let full = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
            return CGSize(width: full.width, height: min(full.height, limit))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// 토스트 한 줄(「복사했습니다」): 아래 입력창 자리, 14pt, 2초 뒤 사라진다(`handeToast`). 밝은 테마도 어두운 면이라 눈에 띈다.
struct HandeToast: View {
    let text: String
    @Environment(\.hande) private var p
    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(p.toastFg)
            .padding(.horizontal, 16)
            .frame(minHeight: 40)
            .background(Capsule().fill(p.toastBg))
            .overlay(Capsule().stroke(p.lineStrong, lineWidth: p.lineWidth))
    }
}

/// `message` 가 생기면 아래에 토스트를 띄우고 `duration` 뒤 지운다(새 글이 오면 시간을 다시 센다).
struct HandeToastModifier: ViewModifier {
    @Binding var message: String?
    var duration: TimeInterval = 2
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message {
                    HandeToast(text: message)
                        .padding(.bottom, 24)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: message)
            .task(id: message) {
                guard message != nil else { return }
                try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
                if !Task.isCancelled { message = nil }
            }
    }
}

extension View {
    func handeToast(_ message: Binding<String?>, duration: TimeInterval = 2) -> some View {
        modifier(HandeToastModifier(message: message, duration: duration))
    }
    /// 카드 면(반경 16, 테두리는 낮불만 — `paneEdge`) — 빈 상태 안내 카드·순서 행. 시트 안의 카드는 `fill: p.group`. `lineWidth` 를 주지 않으면 테마 선 굵기.
    func handeCard(radius: CGFloat = Hande.radius, fill: Color? = nil, stroke: Color? = nil, lineWidth: CGFloat? = nil) -> some View {
        modifier(HandeCardModifier(radius: radius, fill: fill, stroke: stroke, lineWidth: lineWidth))
    }
}

struct HandeCardModifier: ViewModifier {
    var radius: CGFloat = Hande.radius
    var fill: Color? = nil
    var stroke: Color? = nil
    var lineWidth: CGFloat? = nil
    @Environment(\.hande) private var p
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius).fill(fill ?? p.surface))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(stroke ?? p.paneEdge, lineWidth: lineWidth ?? p.lineWidth))
    }
}

/// 설정 구역 머리(13/600 보조색 — 낮불 13/700, 여백 0 20 8).
struct SectionHeader: View {
    let text: String
    var color: Color? = nil
    @Environment(\.hande) private var p
    init(_ text: String, color: Color? = nil) {
        self.text = text
        self.color = color
    }
    var body: some View {
        Text(text)
            .font(.footnote.weight(p.isDay ? .bold : .semibold))
            .foregroundStyle(color ?? p.text2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// 설정 카드(시트 속 묶음, 반경 16 · 테두리는 낮불만) — 안은 `SectionRow` 를 세로로 쌓는다. 좌우 16pt 여백은 카드가 가진다.
struct SectionCard<Content: View>: View {
    private let content: Content
    @Environment(\.hande) private var p
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: Hande.radius).fill(p.group))
            .overlay(RoundedRectangle(cornerRadius: Hande.radius).stroke(p.paneEdge, lineWidth: p.lineWidth))
            .clipShape(RoundedRectangle(cornerRadius: Hande.radius))
            .padding(.horizontal, 16)
    }
}

/// 설정 카드의 한 행(48pt 이상, 여백 10 16). 첫 행 뒤의 행은 위에 선 하나(`divider`).
struct SectionRow<Content: View>: View {
    private let divider: Bool
    private let content: Content
    @Environment(\.hande) private var p
    init(divider: Bool = true, @ViewBuilder content: () -> Content) {
        self.divider = divider
        self.content = content()
    }
    var body: some View {
        VStack(spacing: 0) {
            if divider { Rectangle().fill(p.sheetLine).frame(height: p.lineWidth) }
            HStack(spacing: 12) { content }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
    }
}

/// 테마 고르기 미리보기(테마 리디자인 5차): 그 테마의 실제 팔레트로 그린 목록 머리 + 대화 축소판. 「시스템」은 반은 밤, 반은 볕.
struct HandeThemePreview: View {
    let mode: HandeThemeMode
    var body: some View {
        Group {
            if mode == .auto {
                HStack(spacing: 0) {
                    HandeThemePreviewPane(p: .night)
                    HandeThemePreviewPane(p: .sun)
                }
            } else {
                HandeThemePreviewPane(p: mode.palette)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
    }
}

/// 미리보기 한 칸: 머리줄(에이전트 표지 + 제목 막대) · 선 · 남의 말풍선 · 에이전트 말풍선 · 내 말풍선 · 입력창.
private struct HandeThemePreviewPane: View {
    let p: HandePalette
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                agentMark(size: 6)
                Capsule().fill(p.text2).frame(width: 36, height: 4)
            }
            Rectangle().fill(p.line).frame(height: 1)
            Capsule().fill(p.you).overlay(Capsule().stroke(p.youLine, lineWidth: 1)).frame(width: 52, height: 9)
            HStack(spacing: 4) {
                agentMark(size: 5)
                Capsule().fill(p.agentSoft)
                    .overlay(Capsule().stroke(p.agentLine, lineWidth: 1))
                    .frame(width: 60, height: 9)
            }
            HStack {
                Spacer(minLength: 0)
                Capsule().fill(p.me).frame(width: 44, height: 9)
            }
            Spacer(minLength: 0)
            Capsule().stroke(p.lineStrong, lineWidth: 1).frame(height: 9)
        }
        .padding(7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(p.bg)
    }

    /// 에이전트 표지: 밤 · 볕 ●, 낮불 ◆(모양으로 구별).
    @ViewBuilder private func agentMark(size: CGFloat) -> some View {
        if p.isDay {
            Rectangle().fill(p.agent).frame(width: size, height: size).rotationEffect(.degrees(45))
        } else {
            Circle().fill(p.agent).frame(width: size, height: size)
        }
    }
}
