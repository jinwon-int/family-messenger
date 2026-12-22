// 「한데」 모닥불 테마(#405 P2 → 디자인 1차 2026-10-31): 밤하늘 남색 위로 아래쪽 불빛이 번진다. 앱 아이콘과 같은 색 —
// 불(주황) · 사람(크림색 점 ●) · 에이전트(파란 점 ●, 낮불에서는 ◆). 밤 테마가 기본·고정(오너 결정)이고, 낮불(e-ink·밝은 곳)은
// 설정에서 고르는 별도 고대비 테마다 — 밤을 그대로 밝게 뒤집은 라이트 모드가 아니다(그라데이션·반투명·빛남·그림자 0).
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
            .tint(drawn.palette.ember)
    }
}

/// 색 토큰 한 벌(밤 / 낮불 / 볕). 뷰는 `@Environment(\.hande)` 로 받는다 — 정적 `Hande.*` 는 밤 값의 별칭(옛 호출부·오프닝).
/// 값의 정본은 docs/design/hande-tokens.json v2 `role`(테마 리디자인 2026-12-16). `isDay` = 낮불(e-ink) 모양 규칙(점선 · ◆ · 굵은 선 · 움직임 0),
/// `isLight` = 밝은 바탕(낮불 · 볕) — 밤 바탕을 전제한 색(흰 반투명 · 어두운 면)을 고를 때는 `isLight` 를 본다.
struct HandePalette: Equatable {
    /// 배경 위(밤하늘 / 종이).
    let bgTop: Color
    /// 배경 아래 불빛 땅 — 낮불은 nil(그라데이션 금지).
    let bgGlow: Color?
    /// 불 · 1차 강조(주 버튼·내 말풍선·포커스). 낮불은 포인트 1색(허락·보내기만).
    let ember: Color
    let emberDeep: Color
    let onEmber: Color
    /// 사람 점 ●(크림 / 먹).
    let person: Color
    /// 에이전트 점·카드(파랑). 사람과 AI 를 색으로 구별하는 것은 제품 원칙 1번 — 어떤 화면에서도 바꾸지 않는다.
    let agent: Color
    /// 에이전트 라벨 글자(파랑 위 가독용).
    let agentText: Color
    let ink: Color
    let inkDim: Color
    /// 면(카드·남의 말풍선·입력창) / 선.
    let surface: Color
    let stroke: Color
    /// 상태 · 주의/실패(붉은 잉걸) — 반드시 글자와 함께. 빨강/초록 신호등 조합 금지.
    let warn: Color
    /// 상태 · 정지/꺼짐(꺼진 재).
    let ash: Color
    let focus: Color
    /// v2 `--press` — 보조 · 크림 버튼 · 설정 행 눌림 면.
    let press: Color
    /// v2 `--accent-soft` — 표시된 행 · 고른 칸의 옅은 강조 면.
    let accentSoft: Color
    /// v2 `--surface-2` — 면 2(머리줄 · 볕 「내 마지막 말」 띠).
    let surface2: Color
    /// v2 `--agent-soft` · `--agent-line` — 에이전트 카드 · 말풍선 면과 선.
    let agentSoft: Color
    let agentLine: Color
    /// v2 `--agent-pick` — 「내 차례」 카드에서 고른 선택지 줄의 면.
    let agentPick: Color
    /// v2 `--warn-text` — 주의 · 실패 글자.
    let warnText: Color
    /// v2 `--primary-line` — 주 버튼 테두리(밤 없음 · 낮불 먹 · 볕 진한 불 #C26A12: 불 색이 밝은 바탕에서 2:1 이라).
    let primaryLine: Color
    /// v2 `--code-bg` — 코드 · 기기 정보 상자 면.
    let codeBg: Color
    /// v2 `--toast-bg` · `--toast-fg` — 토스트 면 · 글자(볕도 어두운 토스트). 선은 밤만.
    let toastFill: Color
    let toastText: Color
    let toastStroke: Color
    /// 빛남(그림자) 배율 — 밤 1 · 볕 0.4(작은 그림자 1단) · 낮불 0.
    let glow: CGFloat
    let isDay: Bool
    let isLight: Bool

    /// 선 굵기: 밤 · 볕 1 · 낮불 1.5(e-ink 1px 끊김 방지).
    var lineWidth: CGFloat { isDay ? 1.5 : 1 }
    /// 에이전트 카드·말풍선: 면 `agentSoft` / 선 `agentLine`, 낮불은 흰 면 + 파랑 점선.
    var agentFill: Color { agentSoft }
    var agentStroke: Color { agentLine }
    var agentDash: [CGFloat] { isDay ? [6, 4] : [] }

    // MARK: 테마 리디자인 2단계 부품 모양(웹 HANDE-DESIGN-SYSTEM 5차-5 — 앱 쪽 반영).

    /// v2 `--card-line-w` — 「내 차례」 카드 선: 밤 · 볕 1.5 / 낮불 2(실선).
    var cardLineWidth: CGFloat { isDay ? 2 : 1.5 }
    /// 차례 표지(「내 차례」 · 「답변 필요」) `--turn-bg` · `--turn-fg` · `--turn-line`: 밤 · 볕 불 채움(볕은 진한 선 #C26A12), 낮불 먹 채움 + 종이 글자.
    var turnFill: Color { isDay ? ink : ember }
    var turnText: Color { isDay ? bgTop : onEmber }
    var turnLine: Color { isDay ? .clear : primaryLine }
    /// 「내 마지막 말」 띠 면 `--ls-bg`: 밤 · 낮불 면, 볕 면 2.
    var lastSentFill: Color { isLight && !isDay ? surface2 : surface }

    // MARK: 디자인 2차-B B3 상태표(2026-10-31) — 비활성·눌림·주의 값. 낮불은 투명도 대신 점선 + 회색 #8A8178.

    /// 비활성 면: 낮불 종이(#F7F3EA) / 밤 불 18%(주 버튼 기준 — 보조·위험·크림의 밤 값은 `buttonFace`).
    var disabledFill: Color { isDay ? bgTop : ember.opacity(0.18) }
    /// 비활성 선: 낮불 1.5 점선 #8A8178 / 밤 없음.
    var disabledStroke: Color { isDay ? ash : .clear }
    /// 비활성 글자: 낮불 #8A8178 / 밤 먹 45%.
    var disabledText: Color { isDay ? ash : ink.opacity(0.45) }
    /// 비활성 점선 — 낮불만.
    var disabledDash: [CGFloat] { isDay ? [5, 4] : [] }
    /// 눌림 면(보조·크림 버튼·설정 행) = v2 `--press`.
    var pressedSurface: Color { press }
    /// 주의 선 굵기: 낮불 2 / 밤 1.5(위험 버튼·오류 입력칸·실패 말풍선·경고 상자).
    var warnLineWidth: CGFloat { isDay ? 2 : 1.5 }
    /// 표시된 지문 행 면 = v2 `--accent-soft`.
    var tickedRowFill: Color { accentSoft }
    /// hande 워드마크 색(v2 `--on-head`): 밤 크림(오프닝과 같은 색) · 밝은 바탕(낮불 · 볕)은 먹. 볕은 종이 바탕이라 크림이면 묻힌다.
    var wordmarkColor: Color { isLight ? ink : OpeningArt.wordmark }

    enum ButtonKind: CaseIterable { case primary, secondary, danger, cream }

    /// 버튼 4종의 기본/눌림/비활성 값(B3 상태표 `prim`/`sec`/`dan`/`crm` 그대로). 낮불 비활성은 넷 다 종이 + 1.5 점선 #8A8178 + 회색 글자.
    func buttonFace(_ kind: ButtonKind, pressed: Bool, enabled: Bool = true) -> HandeButtonFace {
        if !enabled && isDay {
            return HandeButtonFace(fill: bgTop, stroke: ash, text: ash, lineWidth: 1.5, dash: disabledDash)
        }
        switch kind {
        case .primary:
            // 낮불: #D97A1E + 1.5 먹 선 · 눌림 #B8650F / 밤: #F59E42 · 눌림 #E8833A · 비활성 면 18% + 글자 45%.
            guard enabled else { return HandeButtonFace(fill: ember.opacity(0.18), stroke: .clear, text: ink.opacity(0.45), lineWidth: 0) }
            return HandeButtonFace(fill: pressed ? emberDeep : ember, stroke: primaryLine, text: onEmber, lineWidth: lineWidth)
        case .secondary:
            // 낮불: 흰 면 + 1.5 먹 · 눌림 #E9E4DA / 밤: 흰 7% + 선 14% · 눌림 흰 13% · 비활성 흰 4% + 글자 40%.
            guard enabled else { return HandeButtonFace(fill: isLight ? press : Color.white.opacity(0.04), stroke: stroke, text: ink.opacity(0.4), lineWidth: lineWidth) }
            return HandeButtonFace(fill: pressed ? pressedSurface : surface, stroke: stroke, text: ink, lineWidth: lineWidth)
        case .danger:
            if isDay {
                // 흰 면 + 2px #A8321C + 글자 #A8321C · 눌림 = #A8321C 면 + 종이 글자.
                return HandeButtonFace(fill: pressed ? warn : surface, stroke: warn, text: pressed ? bgTop : warn, lineWidth: 2)
            }
            // 밤: 면 8% + 선 1.5 60% + 글자 #F08A70 · 눌림 면 22% + 선 100% + 글자 #FFD0C2 · 비활성 면 없음 + 선 25% + 글자 40%.
            guard enabled else { return HandeButtonFace(fill: .clear, stroke: warn.opacity(0.25), text: warnText.opacity(0.4), lineWidth: 1.5) }
            return HandeButtonFace(fill: warn.opacity(pressed ? 0.22 : 0.08), stroke: pressed ? warn : warn.opacity(0.6),
                                   text: pressed ? (isLight ? warnText : Color(hande: 0xFFD0C2)) : warnText, lineWidth: 1.5)
        case .cream:
            if isLight {
                // 낮불: 흰 면 + 2px 먹 + 먹 글자(한 화면 단일 행동용) · 눌림 #E9E4DA. 볕: 같은 모양에 1px 선(밤의 크림 면은 밝은 바탕에서 안 보인다).
                return HandeButtonFace(fill: pressed ? pressedSurface : surface, stroke: stroke, text: ink, lineWidth: isDay ? 2 : 1)
            }
            // 밤: #F3E6D3 · 눌림 #E3D3BA · 글자 #1B0F06 · 비활성 크림 18% + 글자 45%.
            guard enabled else { return HandeButtonFace(fill: ink.opacity(0.18), stroke: .clear, text: ink.opacity(0.45), lineWidth: 0) }
            return HandeButtonFace(fill: pressed ? Color(hande: 0xE3D3BA) : ink, stroke: .clear, text: onEmber, lineWidth: 0)
        }
    }

    // v2 role 값(hande-tokens.json). 밤 토스트 면 · 선은 1차 값 그대로(HandeToast.nightFill · nightStroke).
    static let night = HandePalette(
        bgTop: Color(hande: 0x0F1324), bgGlow: Color(hande: 0x5A2C12),
        ember: Color(hande: 0xF59E42), emberDeep: Color(hande: 0xE8833A), onEmber: Color(hande: 0x1B0F06),
        person: Color(hande: 0xFFD79A), agent: Color(hande: 0x61A6FA), agentText: Color(hande: 0x9CC8FF),
        ink: Color(hande: 0xF3E6D3), inkDim: Color(hande: 0xC9B89C),
        surface: Color(hande: 0x1C2030), stroke: Color(hande: 0x352F31),
        warn: Color(hande: 0xD9583B), ash: Color(hande: 0x8E7B66), focus: Color(hande: 0xFFD79A),
        press: Color(hande: 0x353947), accentSoft: Color(hande: 0x342929), surface2: Color(hande: 0x272B3A),
        agentSoft: Color(hande: 0x19253E), agentLine: Color(hande: 0x3F68A0), agentPick: Color(hande: 0x233657),
        warnText: Color(hande: 0xF08A70), primaryLine: .clear, codeBg: Color(hande: 0x0A0C17),
        toastFill: Color(hande: 0x1C2136), toastText: Color(hande: 0xF3E6D3), toastStroke: Color(hande: 0xFFBF78).opacity(0.3),
        glow: 1, isDay: false, isLight: false)

    static let day = HandePalette(
        bgTop: Color(hande: 0xF7F3EA), bgGlow: nil,
        ember: Color(hande: 0xD97A1E), emberDeep: Color(hande: 0xC46E16), onEmber: Color(hande: 0x1A1510),
        person: Color(hande: 0x1A1510), agent: Color(hande: 0x2F6FC4), agentText: Color(hande: 0x255FAD),
        ink: Color(hande: 0x1A1510), inkDim: Color(hande: 0x3A322B),
        surface: Color.white, stroke: Color(hande: 0x1A1510),
        warn: Color(hande: 0xA8321C), ash: Color(hande: 0x6E665E), focus: Color(hande: 0x1A1510),
        press: Color(hande: 0xE9E4DA), accentSoft: Color(hande: 0xEFE8DB), surface2: Color(hande: 0xEFE8DB),
        agentSoft: Color.white, agentLine: Color(hande: 0x2F6FC4), agentPick: Color(hande: 0xEFE8DB),
        warnText: Color(hande: 0xA8321C), primaryLine: Color(hande: 0x1A1510), codeBg: Color(hande: 0xF7F3EA),
        toastFill: Color(hande: 0x1A1510), toastText: Color(hande: 0xF7F3EA), toastStroke: .clear,
        glow: 0, isDay: true, isLight: true)

    /// 볕(테마 리디자인 5차): 밝은 곳의 일반 화면 — 부드러운 종이, 불 색 · 내 말풍선은 밤과 같고 진한 선(#C26A12)을 두른다. 모양 규칙은 밤과 같다(● · 실선).
    static let sun = HandePalette(
        bgTop: Color(hande: 0xFBF7EF), bgGlow: Color(hande: 0xF3D9B4),
        ember: Color(hande: 0xF59E42), emberDeep: Color(hande: 0xE8833A), onEmber: Color(hande: 0x1B0F06),
        person: Color(hande: 0x4A3828), agent: Color(hande: 0x2F6FC4), agentText: Color(hande: 0x255FAD),
        ink: Color(hande: 0x2A2119), inkDim: Color(hande: 0x5A4E42),
        surface: Color.white, stroke: Color(hande: 0xE6DCCB),
        warn: Color(hande: 0xB3401F), ash: Color(hande: 0x756858), focus: Color(hande: 0x2A2119),
        press: Color(hande: 0xEDE5D6), accentSoft: Color(hande: 0xFCEBD3), surface2: Color(hande: 0xF4EEE2),
        agentSoft: Color(hande: 0xEEF4FC), agentLine: Color(hande: 0x5C8FD3), agentPick: Color(hande: 0xD9E7F8),
        warnText: Color(hande: 0xA8321C), primaryLine: Color(hande: 0xC26A12), codeBg: Color(hande: 0xF4EEE2),
        toastFill: Color(hande: 0x2A2119), toastText: Color(hande: 0xFBF7EF), toastStroke: .clear,
        glow: 0.4, isDay: false, isLight: true)
}

/// 버튼 한 상태의 면·선·글자(디자인 2차-B B3). `dash` 가 비어 있지 않으면 점선(낮불 비활성).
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

/// 밤 값의 정적 별칭 + 반경. 테마를 따라 바뀌어야 하는 뷰는 `@Environment(\.hande)` 를 쓴다.
enum Hande {
    static let night = HandePalette.night.bgTop
    static let glow = HandePalette.night.bgGlow ?? HandePalette.night.bgTop
    static let ember = HandePalette.night.ember
    static let emberDeep = HandePalette.night.emberDeep
    static let onEmber = HandePalette.night.onEmber
    static let cream = HandePalette.night.person
    static let agent = HandePalette.night.agent
    static let agentText = HandePalette.night.agentText
    static let ink = HandePalette.night.ink
    static let inkDim = HandePalette.night.inkDim
    static let surface = HandePalette.night.surface
    static let stroke = HandePalette.night.stroke
    static let warn = HandePalette.night.warn
    static let ash = HandePalette.night.ash
    /// 반경 S 10 / M 16 / L 24 (4pt 그리드).
    static let radiusS: CGFloat = 10
    static let radiusM: CGFloat = 16
    static let radiusL: CGFloat = 24
    /// 바 오른쪽 아이콘 묶음(오너 2026-11-19 — 대화방·목록 같게): 칸 폭 34 · 칸 사이 2 · 높이 44(누르는 영역, HIG 최소).
    /// 따로 둔 ToolbarItem 들의 시스템 간격보다 좁아 오른쪽이 짧아진다.
    static let toolbarIconWidth: CGFloat = 34
    static let toolbarIconSpacing: CGFloat = 2
}

extension View {
    /// 바 오른쪽 아이콘 한 칸(`Hande.toolbarIconWidth` × 44). 묶음 HStack 은 `Hande.toolbarIconSpacing` + `.imageScale(.large)`.
    func handeToolbarIcon() -> some View {
        frame(width: Hande.toolbarIconWidth, height: 44).contentShape(Rectangle())
    }
}

/// 화면 배경: 밤 남색 → 아래 가운데에서 번지는 불빛. 낮불은 종이 단색.
struct CampfireBackground: View {
    @Environment(\.hande) private var p
    var body: some View {
        ZStack {
            p.bgTop
            if let glow = p.bgGlow {
                RadialGradient(colors: [glow, glow.opacity(0.45), .clear],
                               center: .bottom, startRadius: 0, endRadius: 520)
            }
        }
        .ignoresSafeArea()
    }
}

/// 자리 점 하나: 사람 ● / 에이전트 ●(밤, 빛남) · ◆(낮불 — 회색 16단계 e-ink 에서도 모양으로 구별).
struct SeatDot: View {
    var agent = false
    var size: CGFloat = 8
    var dim = false
    @Environment(\.hande) private var p
    var body: some View {
        Group {
            if agent && p.isDay {
                Rectangle().fill(p.agent).frame(width: size * 0.8, height: size * 0.8).rotationEffect(.degrees(45))
                    .frame(width: size, height: size)
            } else if agent {
                Circle().fill(p.agent).frame(width: size, height: size)
                    .shadow(color: p.agent.opacity(0.8 * p.glow), radius: size / 3)
            } else {
                Circle().fill(p.person).frame(width: size, height: size)
            }
        }
        .opacity(dim ? 0.5 : 1)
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

/// 아이콘 그리기: 24 뷰박스를 `size` 로 비례, 선 1.6×배율 둥근 끝/모서리 `color ?? p.ink`. 역할색 채움은 팔레트
/// (밤: 불·깊은 불·크림·파랑·먹 / 낮불: ember·ember-deep·person·ink = 먹, agent = 파랑). 불꽃: 켜진 갈래 = 채움(낮불은 먹 채움 + 먹 선),
/// 꺼진 갈래 = 선만(밤 먹 35% / 낮불 먹). 낮불 `seat` 의 에이전트 점은 ◆. `dim` 은 불꽃을 재 색으로(꺼진 자리).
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
                        path.fill(dim ? p.ash : fillColor(tongue.role))
                        if p.isDay {
                            path.stroke(dim ? p.ash : lineColor, style: line)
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

    private var lineColor: Color { color ?? p.ink }

    private func fillColor(_ role: HandeIconArt.Role) -> Color {
        switch role {
        case .agent: return p.agent
        case .ink: return lineColor
        case .ember: return p.isDay ? p.ink : p.ember
        case .emberDeep: return p.isDay ? p.ink : p.emberDeep
        case .person: return p.isDay ? p.ink : p.person
        }
    }
}

/// 오늘의 불 세기(1~3단, 숫자 없음) — 목록 방 아이콘. 꺼진 자리는 재 색(`dim`). 이모지 🔥 대신 벡터(디자인 1차 1b → 2차-B 정본 불꽃).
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

/// 꺼진 자리 아이콘(엇갈린 장작 + 연기, 재 색) — 이모지 🪵 대신 벡터(2차-B `embers-out`).
struct LogIcon: View {
    var size: CGFloat = 24
    @Environment(\.hande) private var p
    var body: some View {
        HandeIconView(.embersOut, size: size, color: p.ash)
    }
}

/// hande 워드마크(오프닝·대화 목록 머리 공용): Questrial 윤곽(HandeWordmarkArt) · 크림색(낮불 · 볕은 먹 — `wordmarkColor`) · 은은한 불빛 번짐.
/// `size` 는 글자 크기(1em)와 같다 — 높이는 어센더까지 약 0.71em.
struct HandeWordmark: View {
    var size: CGFloat = 32
    @Environment(\.hande) private var p
    var body: some View {
        let scale = size / 1000
        HandeWordmarkShape()
            .fill(p.wordmarkColor)
            .frame(width: HandeWordmarkArt.width * scale, height: HandeWordmarkArt.height * scale)
            .shadow(color: p.ember.opacity(0.18 * p.glow), radius: size / 3)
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

/// 주 버튼(불): 48pt · 반경 16(테마 리디자인 2차 iOS 화면 — 버튼 반경 16) · 불 채움 · 불 위 글자(낮불 17/700 + 1.5 먹 선). 한 화면에 큰 주황 면은 1~2개.
/// 비활성(2차-B B3): 낮불 = 종이 면 + 1.5 **점선** #8A8178 + 회색 글자(투명도 0) / 밤 = 불 18% 면 + 먹 45% 글자.
struct HandePrimaryButtonStyle: ButtonStyle {
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let face = p.buttonFace(.primary, pressed: configuration.isPressed, enabled: enabled)
        return configuration.label
            .font(.body.weight(p.isDay ? .bold : .semibold))
            .foregroundStyle(face.text)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: Hande.radiusM).fill(face.fill))
            .overlay(RoundedRectangle(cornerRadius: Hande.radiusM).stroke(face.stroke, style: face.strokeStyle))
    }
}

/// 보조 버튼(면 + 선, 반경 16): 눌림 낮불 #E9E4DA / 밤 흰 13% · 비활성 낮불 점선 / 밤 흰 4% + 글자 40%.
struct HandeSecondaryButtonStyle: ButtonStyle {
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let face = p.buttonFace(.secondary, pressed: configuration.isPressed, enabled: enabled)
        return configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(face.text)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: Hande.radiusM).fill(face.fill))
            .overlay(RoundedRectangle(cornerRadius: Hande.radiusM).stroke(face.stroke, style: face.strokeStyle))
    }
}

// MARK: - 디자인 2차-A(2026-10-31) 공용 부품: 위험 버튼 · 배너 · 토스트 · 설정 카드.

// 위험 버튼 `HandeDangerButtonStyle`(46pt · 밤 warn 8% 면 + 1.5pt warn 60% 선 / 낮불 흰 면 + 2px warn)과 정적 점 3개 `DotsRow(color:size:)` 는
// 온보딩 부품(OnboardingKit.swift)에 있다 — 설정 「위험 구역」·배너·알림함도 같은 것을 쓴다. 상태별 값은 `HandePalette.buttonFace`(2차-B B3).

/// 한 줄 배너(방 화면 제목 아래 · 설정): 반경 12. info = 면 + 선, warn = 밤 붉은 잉걸 10% 면 + 45% 선 / 낮불 흰 면 + 2px #A8321C + 글자 600,
/// 앞에 작은 점 3개(정적).
struct HandeBanner: View {
    enum Kind: Equatable { case info, warn }
    let kind: Kind
    let text: String
    @Environment(\.hande) private var p

    init(kind: Kind, text: String) {
        self.kind = kind
        self.text = text
    }

    private var warnDay: Bool { kind == .warn && p.isDay }

    var body: some View {
        HStack(spacing: 10) {
            if kind == .warn { DotsRow(color: p.warn, size: 6) }
            Text(text).font(.subheadline.weight(warnDay ? .semibold : .regular)).foregroundStyle(p.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 12).fill(kind == .warn && !p.isDay ? p.warn.opacity(0.10) : p.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(kind == .warn ? (p.isDay ? p.warn : p.warn.opacity(0.45)) : p.stroke,
                                                          lineWidth: warnDay ? 2 : p.lineWidth))
        .accessibilityElement(children: .combine)
    }
}

/// 토스트 한 줄(「복사했습니다」): 아래 입력창 자리, 14pt, 2초 뒤 사라진다(`handeToast`).
/// 밤 = 면 #1C2136 + 선 #FFBF78 30% / 낮불 = 먹 면 + 종이 글자, 선 없음(2차-B B3).
struct HandeToast: View {
    let text: String
    @Environment(\.hande) private var p
    /// 밤 토스트 면 — 밤하늘보다 한 단 밝은 남색(디자인 2차 2e, 팔레트 `toastFill`).
    static let nightFill = HandePalette.night.toastFill
    /// 밤 토스트 선 — 따뜻한 선 30%(「새 메시지」 알약과 같다, 팔레트 `toastStroke`).
    static let nightStroke = HandePalette.night.toastStroke
    var body: some View {
        // 볕도 어두운 토스트(v2 `--toast-bg`) — 밝은 바탕 위에서 눈에 띄게.
        Text(text)
            .font(.subheadline)
            .foregroundStyle(p.toastText)
            .padding(.horizontal, 16)
            .frame(minHeight: 40)
            .background(Capsule().fill(p.toastFill))
            .overlay(Capsule().stroke(p.toastStroke, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.35 * p.glow), radius: 8, y: 4)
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
    /// 카드 면(면 + 따뜻한 선, 반경 16) — 알림함 카드·빈 상태 안내 카드·순서 행. `lineWidth` 를 주지 않으면 테마 선 굵기(밤 1 / 낮불 1.5).
    func handeCard(radius: CGFloat = Hande.radiusM, fill: Color? = nil, stroke: Color? = nil, lineWidth: CGFloat? = nil) -> some View {
        modifier(HandeCardModifier(radius: radius, fill: fill, stroke: stroke, lineWidth: lineWidth))
    }
}

struct HandeCardModifier: ViewModifier {
    var radius: CGFloat = Hande.radiusM
    var fill: Color? = nil
    var stroke: Color? = nil
    var lineWidth: CGFloat? = nil
    @Environment(\.hande) private var p
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius).fill(fill ?? p.surface))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(stroke ?? p.stroke, lineWidth: lineWidth ?? p.lineWidth))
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
            .foregroundStyle(color ?? p.inkDim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// 설정 카드(반경 16 면 + 선) — 안은 `SectionRow` 를 세로로 쌓는다. 좌우 16pt 여백은 카드가 가진다.
struct SectionCard<Content: View>: View {
    private let content: Content
    @Environment(\.hande) private var p
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: Hande.radiusM).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: Hande.radiusM).stroke(p.stroke, lineWidth: p.lineWidth))
            .clipShape(RoundedRectangle(cornerRadius: Hande.radiusM))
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
            if divider { Rectangle().fill(p.stroke).frame(height: p.lineWidth) }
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

/// 미리보기 한 칸: 머리줄(에이전트 표지 + 제목 막대) · 선 · 남의 말풍선 · 에이전트 말풍선(낮불 점선) · 내 말풍선 · 입력창.
private struct HandeThemePreviewPane: View {
    let p: HandePalette
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                agentMark(size: 6)
                Capsule().fill(p.inkDim.opacity(0.6)).frame(width: 36, height: 4)
            }
            Rectangle().fill(p.stroke).frame(height: 1)
            Capsule().fill(p.surface).overlay(Capsule().stroke(p.stroke, lineWidth: 1)).frame(width: 52, height: 9)
            HStack(spacing: 4) {
                agentMark(size: 5)
                Capsule().fill(p.agentFill)
                    .overlay(Capsule().stroke(p.agentStroke, style: StrokeStyle(lineWidth: 1, dash: p.agentDash)))
                    .frame(width: 60, height: 9)
            }
            HStack {
                Spacer(minLength: 0)
                Capsule().fill(p.isDay ? p.ink : p.ember).frame(width: 44, height: 9)
            }
            Spacer(minLength: 0)
            Capsule().stroke(p.stroke, lineWidth: 1).frame(height: 9)
        }
        .padding(7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(p.bgTop)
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
