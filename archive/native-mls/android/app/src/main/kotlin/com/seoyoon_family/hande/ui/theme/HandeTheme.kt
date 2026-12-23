// 「한데」 모닥불 테마(디자인 1차 2026-10-31 → 「A 둘레」 2026-12-22, #1174): 색 · 글자 · 모양 토큰, 목록 배경, 자리 점, 불꽃 · 장작 그림.
// 색과 모양의 정본은 `docs/design/hande-tokens.json` v3 이다(iOS `Theme.swift` · 웹 `styles.css` 와 같은 값). 밤이 기본·고정이고 나머지는 설정에서 고른다(`Settings.theme`).
// 화면 코드는 `LocalHandeColors` 의 역할 이름만 쓴다. Material3 `colorScheme` 은 M3 위젯(버튼 · 입력칸 · 대화상자)이 스스로 고르는 색까지 토큰을 따르게 하는 다리다.
package com.seoyoon_family.hande.ui.theme

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.HandeThemeMode

/**
 * 색 토큰 한 벌(밤 / 낮불 / 볕). 이름과 값은 정본 `role.color` 55개 그대로다(`bg-pane` → `bgPane`). 바꿀 때는 정본부터 고친다 —
 * 웹 시험 web/hande/tests/app-tokens.test.mjs 가 이름과 값을 하나씩 대조한다. 색이 같아도 쓰임이 다르면 다른 역할을 쓴다(낮불에서 갈라진다).
 * `isDay` = 낮불(e-ink) 모양 규칙(점선 · ◆ · 굵은 선 · 움직임 0).
 */
@Immutable
data class HandeColors(
    // 바탕: 대화 칸과 시작 화면 · 목록 칸 · 목록 머리와 그 글자.
    val bg: Color, val bgPane: Color, val headBg: Color, val onHead: Color,
    // 면: 띠와 목록 속 알림 · 짙은 면(사진 자리, 떠 있는 알약) · 시트 · 시트 속 묶음.
    val surface: Color, val surface2: Color, val surfaceRaised: Color, val group: Color,
    // 면: 입력칸 · 코드 · 말풍선 안 링크 카드 · 스킬 이름 알약 · 누른 줄 · 시트 뒤 가림막.
    val fieldBg: Color, val codeBg: Color, val linkBg: Color, val chipBg: Color, val press: Color, val backdrop: Color,
    // 잉걸불: 밤의 목록 아래에만(낮불 · 볕은 null).
    val edgeGlow: Color?,
    // 글자: 본문 · 보조(시각, 설명) · 꺼진 단추와 멈춘 것(투명도로 흐리지 않는다).
    val text: Color, val text2: Color, val disabledFg: Color,
    // 선: 칸 사이 · 입력칸과 둘째 단추 테두리, 꺼진 단추 점선 · 시트 묶음 안 · 에이전트 말풍선 안.
    val line: Color, val lineStrong: Color, val sheetLine: Color, val agentInner: Color,
    // 사람 표지 ● · 에이전트 표지(낮불 ◆)와 이름 글자, 글자 단추 · 에이전트 말풍선의 면과 선. 사람과 AI 를 색과 모양으로 구별하는 것은 제품 원칙 1번이다.
    val person: Color, val agent: Color, val agentText: Color, val agentSoft: Color, val agentLine: Color,
    // 말풍선: 내 것 · 남의 것 · 내 말풍선 속 부른 이름과 그 앞 표지.
    val me: Color, val onMe: Color, val meLine: Color, val you: Color, val onYou: Color, val youLine: Color, val mentionText: Color, val mentionMark: Color,
    // 불: 보내기와 답 쓰기에만(낮불의 주황은 여기뿐) · 눌림 · 글자 · 테두리(낮불만).
    val primary: Color, val primaryPress: Color, val onPrimary: Color, val primaryLine: Color,
    // 강조: 주 단추 · 「내 차례」 「답변 필요」 알약 · 고른 칸 · 질문 카드 테두리와 그 글자 · 「새 글」 글자와 알림 점 · 「권장」 알약의 면과 글자.
    val accent: Color, val onAccent: Color, val accentText: Color, val accentSoft: Color, val recText: Color,
    // 둘레 표지: 가운데 불 · 바탕 · 고리. 목록에서 열린 방: 바탕 · 낮불의 안쪽 선.
    val flame: Color, val ringBg: Color, val ringLine: Color, val sel: Color, val selLine: Color,
    // 위험: 선 · 글자와 표시 · 바탕. 반드시 글자와 함께 쓴다(빨강과 초록의 짝을 만들지 않는다).
    val warn: Color, val warnText: Color, val warnSoft: Color,
    // 키보드로 움직일 때의 굵은 선 · 토스트의 면과 글자.
    val focus: Color, val toastBg: Color, val toastFg: Color,
    val isDay: Boolean,
) {
    // 모양(정본 `role.shape` 과 별칭) — 이것도 같은 시험이 대조한다.

    /** 선 굵기 `line-w` — 낮불은 e-ink 에서 1px 이 끊겨 1.5. */
    val lineWidth: Dp get() = if (isDay) 1.5.dp else 1.dp
    /** 질문 카드 테두리 `card-line-w`. */
    val cardLineWidth: Dp get() = if (isDay) 2.dp else 1.5.dp
    /** 위험 선 `warn-w`. */
    val warnLineWidth: Dp get() = if (isDay) 2.dp else 1.dp
    /** 선 아이콘의 굵기 `icon-w`(24 격자의 단위라 dp 가 아니다). */
    val iconWidth: Float get() = if (isDay) 2f else 1.75f
    /** 키보드 자리의 굵은 선 — 낮불은 e-ink 에서도 보이게 더 굵다(#640). 정본에 없는 값이고 iOS 목록과 같다. */
    val focusWidth: Dp get() = if (isDay) 4.5.dp else 3.dp
    /** 묶음 · 카드 · 띠의 테두리(`pane-edge-w`): 밤 · 볕은 면의 색으로 갈라지므로 선이 없고, 낮불은 면이 모두 흰색이라 먹 선으로 묶는다. */
    val paneEdge: Color get() = if (isDay) line else Color.Transparent
    /** 주 단추 눌림 `accent-press` — 낮불의 먹 단추는 더 어두워질 수 없어 그대로다. */
    val accentPress: Color get() = if (isDay) accent else primaryPress

    companion object {
        val Night = HandeColors(
            bg = Color(0xFF161B28), bgPane = Color(0xFF10141F), headBg = Color(0xFF10141F), onHead = Color(0xFFF1EEE7),
            surface = Color(0xFF212839), surface2 = Color(0xFF2B3348), surfaceRaised = Color(0xFF1D2434), group = Color(0xFF283045),
            fieldBg = Color(0xFF161B28), codeBg = Color(0xFF121724), linkBg = Color(0xFF1D2333), chipBg = Color(0xFF2A3E64),
            press = Color(0xFF2B3348), backdrop = Color(0xFF06080D).copy(alpha = 0.62f), edgeGlow = Color(0xFF4A2A14),
            text = Color(0xFFF1EEE7), text2 = Color(0xFFB0B5C3), disabledFg = Color(0xFFA5ABBC),
            line = Color(0xFF2E364A), lineStrong = Color(0xFF7682A0), sheetLine = Color(0xFF3A4560), agentInner = Color(0xFF3A4C6E),
            person = Color(0xFFF1DFBD), agent = Color(0xFF7FB0FF), agentText = Color(0xFFA9C9FF), agentSoft = Color(0xFF1E2D4C), agentLine = Color.Transparent,
            me = Color(0xFFEBD9B4), onMe = Color(0xFF231D11), meLine = Color.Transparent,
            you = Color(0xFF282F40), onYou = Color(0xFFF1EEE7), youLine = Color.Transparent,
            mentionText = Color(0xFF1D4C94), mentionMark = Color(0xFF2C66C4),
            primary = Color(0xFFF7A24B), primaryPress = Color(0xFFDE9244), onPrimary = Color(0xFF241604), primaryLine = Color.Transparent,
            accent = Color(0xFFF7A24B), onAccent = Color(0xFF241604), accentText = Color(0xFFF7A24B), accentSoft = Color(0xFF3B3226), recText = Color(0xFFFFC385),
            flame = Color(0xFFF7A24B), ringBg = Color(0xFF262D3F), ringLine = Color(0xFF465069), sel = Color(0xFF262E42), selLine = Color.Transparent,
            warn = Color(0xFFA8615A), warnText = Color(0xFFFFB3A3), warnSoft = Color(0xFF3A2529),
            focus = Color(0xFFF1DFBD), toastBg = Color(0xFF2B3348), toastFg = Color(0xFFF1EEE7),
            isDay = false,
        )

        val Day = HandeColors(
            bg = Color(0xFFFFFFFF), bgPane = Color(0xFFFFFFFF), headBg = Color(0xFFFFFFFF), onHead = Color(0xFF111111),
            surface = Color(0xFFFFFFFF), surface2 = Color(0xFFECECE8), surfaceRaised = Color(0xFFFFFFFF), group = Color(0xFFFFFFFF),
            fieldBg = Color(0xFFFFFFFF), codeBg = Color(0xFFECECE8), linkBg = Color.Transparent, chipBg = Color.Transparent,
            press = Color(0xFFECECE8), backdrop = Color.Transparent, edgeGlow = null,
            text = Color(0xFF111111), text2 = Color(0xFF3A3A38), disabledFg = Color(0xFF5C5C58),
            line = Color(0xFF111111), lineStrong = Color(0xFF111111), sheetLine = Color(0xFF111111), agentInner = Color(0xFF111111),
            person = Color(0xFF111111), agent = Color(0xFF1B4C9B), agentText = Color(0xFF1B4C9B), agentSoft = Color(0xFFFFFFFF), agentLine = Color(0xFF1B4C9B),
            me = Color(0xFF111111), onMe = Color(0xFFFFFFFF), meLine = Color(0xFF111111),
            you = Color(0xFFFFFFFF), onYou = Color(0xFF111111), youLine = Color(0xFF111111),
            mentionText = Color(0xFFBFD5FA), mentionMark = Color(0xFF7FB0FF),
            primary = Color(0xFFD9741A), primaryPress = Color(0xFFC36817), onPrimary = Color(0xFF111111), primaryLine = Color(0xFF111111),
            accent = Color(0xFF111111), onAccent = Color(0xFFFFFFFF), accentText = Color(0xFF111111), accentSoft = Color.Transparent, recText = Color(0xFF111111),
            flame = Color(0xFF111111), ringBg = Color(0xFFFFFFFF), ringLine = Color(0xFF9A9A96), sel = Color(0xFFECECE8), selLine = Color(0xFF111111),
            warn = Color(0xFF111111), warnText = Color(0xFF111111), warnSoft = Color(0xFFFFFFFF),
            focus = Color(0xFF111111), toastBg = Color(0xFF111111), toastFg = Color(0xFFFFFFFF),
            isDay = true,
        )

        /** 볕: 밝은 곳의 일반 화면. 모양 규칙은 밤과 같다(● · 실선). */
        val Sun = HandeColors(
            bg = Color(0xFFF6F9FC), bgPane = Color(0xFFE7EEF5), headBg = Color(0xFFE7EEF5), onHead = Color(0xFF1A212A),
            surface = Color(0xFFFFFFFF), surface2 = Color(0xFFDAE4EE), surfaceRaised = Color(0xFFFFFFFF), group = Color(0xFFEEF3F8),
            fieldBg = Color(0xFFFFFFFF), codeBg = Color(0xFFEDF2F7), linkBg = Color(0xFFEEF3F8), chipBg = Color(0xFFC9DDF7),
            press = Color(0xFFDAE4EE), backdrop = Color(0xFF141C26).copy(alpha = 0.42f), edgeGlow = null,
            text = Color(0xFF1A212A), text2 = Color(0xFF4B5866), disabledFg = Color(0xFF55616F),
            line = Color(0xFFD0DBE6), lineStrong = Color(0xFF718093), sheetLine = Color(0xFFD0DBE6), agentInner = Color(0xFFB4C9E6),
            person = Color(0xFF1A212A), agent = Color(0xFF1F62C4), agentText = Color(0xFF1A55AD), agentSoft = Color(0xFFDFEBFB), agentLine = Color.Transparent,
            me = Color(0xFF2A3441), onMe = Color(0xFFFFFFFF), meLine = Color.Transparent,
            you = Color(0xFFFFFFFF), onYou = Color(0xFF1A212A), youLine = Color(0xFFD0DBE6),
            mentionText = Color(0xFFA9C9FF), mentionMark = Color(0xFF7FB0FF),
            primary = Color(0xFFBF4C00), primaryPress = Color(0xFFAC4400), onPrimary = Color(0xFFFFFFFF), primaryLine = Color.Transparent,
            accent = Color(0xFFBF4C00), onAccent = Color(0xFFFFFFFF), accentText = Color(0xFFA84300), accentSoft = Color(0xFFFBE6D6), recText = Color(0xFF8F3A00),
            flame = Color(0xFFD9600F), ringBg = Color(0xFFFFFFFF), ringLine = Color(0xFFC3CFDB), sel = Color(0xFFFFFFFF), selLine = Color.Transparent,
            warn = Color(0xFFC4675D), warnText = Color(0xFFA3261B), warnSoft = Color(0xFFFBE8E5),
            focus = Color(0xFF1A212A), toastBg = Color(0xFF1A212A), toastFg = Color(0xFFFFFFFF),
            isDay = false,
        )
    }
}

/** 반지름. 정본 `role.shape` 의 밤 · 낮불 · 볕 값이다(셋이 같다. office 만 다르고, office 는 웹 전용이다). */
object Hande {
    /** 단추. */
    val radiusS: Dp = 10.dp
    /** 목록 줄 · 띠 · 시트 단추. */
    val radiusM: Dp = 12.dp
    /** 묶음 · 카드. */
    val radius: Dp = 16.dp
    /** 시트 · 대화상자. */
    val radiusL: Dp = 20.dp
}

val LocalHandeColors = staticCompositionLocalOf { HandeColors.Night }

/** M3 위젯이 스스로 고르는 색. M3 는 이 색을 겹쳐 쓰므로 낮불에서 투명인 역할(`accentSoft` · `linkBg` · `chipBg`)은 넣지 않는다. */
private fun materialColors(c: HandeColors): ColorScheme = lightColorScheme(
    primary = c.accent, onPrimary = c.onAccent, primaryContainer = c.surface2, onPrimaryContainer = c.text, inversePrimary = c.primaryPress,
    secondary = c.person, onSecondary = c.bg, secondaryContainer = c.surface2, onSecondaryContainer = c.text,
    tertiary = c.agent, onTertiary = c.bg, tertiaryContainer = c.agentSoft, onTertiaryContainer = c.agentText,
    background = c.bg, onBackground = c.text, surface = c.bg, onSurface = c.text, surfaceVariant = c.surface2, onSurfaceVariant = c.text2,
    surfaceTint = c.surface2, inverseSurface = c.toastBg, inverseOnSurface = c.toastFg,
    error = c.warnText, onError = c.bg, errorContainer = c.warnSoft, onErrorContainer = c.warnText,
    outline = c.lineStrong, outlineVariant = c.line, scrim = Color.Black,
    // 대화상자 · 메뉴 · 시트는 모두 시트의 면이다.
    surfaceBright = c.surface2, surfaceDim = c.bgPane, surfaceContainer = c.surfaceRaised, surfaceContainerHigh = c.surfaceRaised,
    surfaceContainerHighest = c.surface2, surfaceContainerLow = c.surfaceRaised, surfaceContainerLowest = c.bg,
)

// ---- 타이포(인계 노트): displaySmall 32/600 · titleLarge 22/600 · bodyLarge 17/400 행간 24 · labelLarge 15/500 · bodySmall 13/400. 나머지 슬롯은 M3 기본.
//      sp 단위 — 시스템 글꼴 크기 설정을 따른다. 글꼴은 FontFamily.Default = Roboto + Noto Sans KR(시스템) — Pretendard 번들 안 함.
//      자간은 모두 0 이다: M3 는 본문을 0.5 까지 벌리는데 웹과 iOS 에는 없는 간격이라, 같은 글이 여기서만 넓게 퍼져 줄이 먼저 바뀐다.
//      줄은 웹(`word-break: keep-all`)과 iOS 처럼 낱말 사이에서만 바꾼다. 이것을 모르는 옛 기기에서는 글자 사이에서도 바뀐다. 한 줄보다 긴 낱말(주소)은 어디서나 글자 사이에서 바뀐다.
private val WordByWord: LineBreak = LineBreak(LineBreak.Strategy.Simple, LineBreak.Strictness.Normal, LineBreak.WordBreak.Phrase)
private val HandeTypography: Typography = Typography().let { base ->
    fun TextStyle.even(): TextStyle = copy(letterSpacing = 0.sp, lineBreak = WordByWord)
    fun TextStyle.sized(size: Int, line: Int, weight: FontWeight): TextStyle = even().copy(fontSize = size.sp, lineHeight = line.sp, fontWeight = weight)
    Typography(
        displayLarge = base.displayLarge.even(),
        displayMedium = base.displayMedium.even(),
        displaySmall = base.displaySmall.sized(32, 40, FontWeight.SemiBold),
        headlineLarge = base.headlineLarge.sized(32, 40, FontWeight.SemiBold),
        headlineMedium = base.headlineMedium.even(),
        headlineSmall = base.headlineSmall.even(),
        titleLarge = base.titleLarge.sized(22, 28, FontWeight.SemiBold),
        titleMedium = base.titleMedium.even(),
        titleSmall = base.titleSmall.even(),
        bodyLarge = base.bodyLarge.sized(17, 24, FontWeight.Normal),
        bodyMedium = base.bodyMedium.even(),
        bodySmall = base.bodySmall.sized(13, 18, FontWeight.Normal),
        labelLarge = base.labelLarge.sized(15, 20, FontWeight.Medium),
        labelMedium = base.labelMedium.even(),
        labelSmall = base.labelSmall.sized(13, 18, FontWeight.Normal),
    )
}

/** M3 슬롯 밖의 글자 스타일: 말풍선 글 16(줄 1.6) · 지문 모노 19 자간 .06em(등록·승인 화면의 8행) · 기기 ID 모노 13. */
object HandeType {
    /** 대화 칸의 글. */
    val bubble: TextStyle = HandeTypography.bodyLarge.copy(fontSize = 16.sp, lineHeight = 25.6.sp)
    val fingerprint: TextStyle = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 19.sp, letterSpacing = 0.06.em)
    val mono: TextStyle = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 13.sp)
}

// ---- 반지름: M3 자리마다 정본 값. 버튼은 M3 기본(알약)을 쓴다.
private val HandeShapes: Shapes = Shapes(
    small = RoundedCornerShape(Hande.radiusS),
    medium = RoundedCornerShape(Hande.radius),
    large = RoundedCornerShape(Hande.radiusL),
    extraLarge = RoundedCornerShape(Hande.radiusL),
)

/** 토큰(`LocalHandeColors`)과 M3 테마를 함께 제공한다. `LocalContentColor` 도 본문 글자색으로 — 투명한 `Scaffold` 아래 글자가 검정으로 떨어지지 않게. */
@Composable
fun HandeTheme(mode: HandeThemeMode, content: @Composable () -> Unit) {
    // 시스템 따라가기(AUTO)는 기기 다크 설정을 읽어 밤 / 볕으로 푼다 — 기기 설정이 바뀌면 다시 그린다.
    val colors = handeColorsFor(mode.resolved(systemDark = isSystemInDarkTheme()))
    CompositionLocalProvider(LocalHandeColors provides colors, LocalContentColor provides colors.text) {
        MaterialTheme(
            colorScheme = remember(colors) { materialColors(colors) },
            typography = HandeTypography,
            shapes = HandeShapes,
            content = content,
        )
    }
}

/** 그릴 모드(`resolved` 뒤) → 색 한 벌. 설정의 테마 미리보기도 이것으로 그 테마 색을 얻는다. */
fun handeColorsFor(mode: HandeThemeMode): HandeColors = when (mode) {
    HandeThemeMode.DAY -> HandeColors.Day
    HandeThemeMode.SUN -> HandeColors.Sun
    else -> HandeColors.Night
}

/**
 * 대화 목록의 배경: 목록 칸 바탕 + 밤에만 맨 아래에 깔리는 잉걸불(웹 폰과 같은 높이 64). 낮불 · 볕은 단색이다.
 * 방과 시작 화면은 `bg`, 설정과 기기 화면(웹 · iOS 에서는 시트)은 `surfaceRaised` 단색을 쓴다.
 */
fun Modifier.campfireBackground(colors: HandeColors): Modifier = background(colors.bgPane).drawBehind {
    val glow = colors.edgeGlow ?: return@drawBehind
    val top = size.height - 64.dp.toPx()
    drawRect(Brush.verticalGradient(0f to glow.copy(alpha = 0f), 1f to glow, startY = top, endY = size.height), topLeft = Offset(0f, top))
}

/**
 * 자리 점 하나: 사람 ●(`person`) / 에이전트 ●(`agent`), 낮불의 에이전트는 ◆(회색 16단계 e-ink 에서도 모양으로 구별한다).
 * 대기 중인 에이전트는 속이 비어 있다([hollow]). [size] 는 점의 지름이고, 곁에 늘 글자가 있는 장식이라 보조기기에는 숨는다.
 */
@Composable
fun SeatDot(agent: Boolean, size: Dp = 8.dp, modifier: Modifier = Modifier, hollow: Boolean = false) {
    val colors = LocalHandeColors.current
    val color = if (agent) colors.agent else colors.person
    val diamond = agent && colors.isDay
    val shape = if (diamond) RoundedCornerShape(1.dp) else CircleShape
    Box(
        modifier
            .size(size)
            .then(if (diamond) Modifier.rotate(45f) else Modifier)
            .then(if (hollow) Modifier.border(2.dp, color, shape) else Modifier.padding(if (diamond) 0.5.dp else 0.dp).background(color, shape)),
    )
}

/**
 * 「오늘의 불 세기」 1~3단 불꽃(숫자 없음) — 2차-B 아이콘 `flame-1/2/3`(`HandeIcons.flame`). 1단 = 가운데 불꽃만, 2단 = 가운데+왼쪽, 3단 = 셋 다.
 * 켜진 갈래 = 채움, 꺼진 갈래 = 선만. `dim`(꺼진 자리)이면 켜진 갈래도 `disabledFg`. 접근성 문구는 `contentDescription` 으로(조용함/보통/활발).
 */
@Composable
fun FlameIcon(level: Int, dim: Boolean, size: Dp = 26.dp, contentDescription: String? = null, modifier: Modifier = Modifier) {
    val colors = LocalHandeColors.current
    val icon = remember(colors, level, dim) { HandeIcons.flame(level, colors, dim) }
    Icon(imageVector = icon, contentDescription = contentDescription, modifier = modifier.size(size), tint = Color.Unspecified)
}
