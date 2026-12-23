// 공용 부품(디자인 2차-A 2026-10-31 → 「A 둘레」 색 2026-12-22, #1174) — iOS `OnboardingKit.swift` · `Theme.swift` 의 Material 3 판.
//   입력 칸 = M3 `OutlinedTextField`(56dp · 반경 14 · 떠 있는 라벨) · 버튼 = M3 `Button`/`OutlinedButton`/`TextButton`(높이 48 · 알약 = M3 기본 모양) ·
//   화면 고르기 = `SingleChoiceSegmentedButtonRow`(40dp). 색은 전부 역할 이름(`LocalHandeColors`)으로만 고른다.
//   꺼진 단추는 모두 바탕 없이 점선 테두리 + `disabledFg` 글자다(투명도로 흐리지 않는다). 낮불은 글자 단추에 밑줄, 위험 상자에 네모 표지를 더해 색이 없어도 읽힌다.
// 새 의존성 없음: Compose 안정 API 만 쓴다(SegmentedButton 은 material3 1.3 에서 안정).
package com.seoyoon_family.hande.ui.theme

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.inset
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.Strings

/** 점선 테두리(6 · 4) — 꺼진 것(단추 · 멈추거나 닫힌 방), 못 보낸 글, 못 읽는 글. M3 `BorderStroke` 는 점선을 못 그린다. 선은 안쪽으로 그린다(앞의 clip 에 반이 잘리지 않게). */
internal fun Modifier.dashedBorder(width: Dp, color: Color, shape: Shape): Modifier = drawBehind {
    val w = width.toPx()
    inset(w / 2f) {
        drawOutline(
            shape.createOutline(size, layoutDirection, this),
            color,
            style = Stroke(width = w, pathEffect = PathEffect.dashPathEffect(floatArrayOf(6.dp.toPx(), 4.dp.toPx()))),
        )
    }
}

// ---- 온보딩 조각(§A2) ----

/** 상단 진행 막대: 지난 칸 = 강조색 4dp, 남은 칸 = 선 2dp(낮불 1.5) — 색이 아니어도 굵기로 구별된다. 접근성 「4단계 중 n단계」. */
@Composable
fun StepBar(step: Int, of: Int = 4, modifier: Modifier = Modifier) {
    val colors = LocalHandeColors.current
    val label = Strings.onboardingStep(step, of)
    Row(
        modifier.fillMaxWidth().height(4.dp).semantics(mergeDescendants = true) { contentDescription = label },
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        repeat(of) { i ->
            val done = i < step
            Box(Modifier.weight(1f).height(if (done) 4.dp else if (colors.isDay) 1.5.dp else 2.dp).background(if (done) colors.accent else colors.lineStrong))
        }
    }
}

/** 워드마크 `hande`: Questrial 은 번들하지 않으므로 시스템 산세리프 가는 굵기 + 자간 0.04em. */
@Composable
fun HandeWordmark(size: TextUnit = 30.sp, modifier: Modifier = Modifier) {
    Text(
        Strings.wordmark, modifier,
        color = LocalHandeColors.current.onHead, fontSize = size, fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Light, letterSpacing = 0.04.em,
    )
}

/** 온보딩 제목 28/600(두 줄 허용). */
@Composable
fun OnboardingTitle(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier, color = LocalHandeColors.current.text, fontSize = 28.sp, lineHeight = 35.sp, fontWeight = FontWeight.SemiBold)
}

/** 카드·목록 위 라벨 13/500 보조색(입력 칸의 라벨은 M3 떠 있는 라벨이 맡는다). */
@Composable
fun FieldLabel(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier.padding(horizontal = 4.dp), color = LocalHandeColors.current.text2, fontSize = 13.sp, fontWeight = FontWeight.Medium)
}

/**
 * 입력 칸(3차-A): M3 `OutlinedTextField` 56dp · 반경 14 · 라벨이 선 위에 뜸(12~13sp) · 포커스와 오류는 굵은 선(M3 2dp) · 오류 = `isError` + `supportingText`.
 * 모노 선택 · 비밀 값(점) 선택. 자동 대문자 없음. 도움말(`supporting`)은 오류가 없을 때만 보조색으로 아래에.
 */
@Composable
fun HandeOutlinedField(
    value: String,
    onValueChange: (String) -> Unit,
    label: String,
    modifier: Modifier = Modifier,
    placeholder: String? = null,
    mono: Boolean = false,
    error: String? = null,
    supporting: String? = null,
    secure: Boolean = false,
    enabled: Boolean = true,
    keyboardType: KeyboardType = KeyboardType.Text,
    onDone: (() -> Unit)? = null,
) {
    val c = LocalHandeColors.current
    val family = if (mono) FontFamily.Monospace else FontFamily.Default
    val help = error ?: supporting
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        modifier = modifier.fillMaxWidth(),
        enabled = enabled,
        textStyle = TextStyle(fontSize = 17.sp, fontFamily = family),
        label = { Text(label) },
        placeholder = placeholder?.let { { Text(it, fontFamily = family, maxLines = 1, overflow = TextOverflow.Ellipsis) } },
        supportingText = help?.let { { Text(it, fontSize = 13.sp, lineHeight = 18.sp) } },
        isError = error != null,
        visualTransformation = if (secure) PasswordVisualTransformation() else VisualTransformation.None,
        keyboardOptions = KeyboardOptions(
            capitalization = KeyboardCapitalization.None,
            keyboardType = if (secure) KeyboardType.Password else keyboardType,
            imeAction = if (onDone != null) ImeAction.Done else ImeAction.Default,
        ),
        keyboardActions = KeyboardActions(onDone = { onDone?.invoke() }),
        singleLine = true,
        shape = RoundedCornerShape(14.dp),
        colors = OutlinedTextFieldDefaults.colors(
            focusedTextColor = c.text, unfocusedTextColor = c.text, disabledTextColor = c.disabledFg, errorTextColor = c.text,
            focusedContainerColor = c.fieldBg, unfocusedContainerColor = c.fieldBg, disabledContainerColor = c.fieldBg, errorContainerColor = c.fieldBg,
            cursorColor = c.accentText, errorCursorColor = c.accentText,
            focusedBorderColor = c.focus, unfocusedBorderColor = c.lineStrong, disabledBorderColor = c.lineStrong, errorBorderColor = c.warn,
            focusedLabelColor = c.text, unfocusedLabelColor = c.text2, disabledLabelColor = c.disabledFg, errorLabelColor = c.warnText,
            focusedPlaceholderColor = c.text2, unfocusedPlaceholderColor = c.text2, disabledPlaceholderColor = c.disabledFg, errorPlaceholderColor = c.text2,
            focusedSupportingTextColor = c.text2, unfocusedSupportingTextColor = c.text2, disabledSupportingTextColor = c.disabledFg, errorSupportingTextColor = c.warnText,
        ),
    )
}

/** 카드: 반경 16 · 면(기본 `surface`, 시트 자리에서는 `group`을 넘긴다) · 테두리는 낮불만(`paneEdge`). 안은 세로 배치. */
@Composable
fun HandeCard(
    modifier: Modifier = Modifier,
    fill: Color? = null,
    stroke: Color? = null,
    lineWidth: Dp? = null,
    padding: Dp = 14.dp,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radius)
    Column(
        modifier
            .fillMaxWidth()
            .clip(shape)
            .background(fill ?: colors.surface)
            .border(lineWidth ?: colors.lineWidth, stroke ?: colors.paneEdge, shape)
            .padding(padding),
        content = content,
    )
}

/**
 * 1줄 안내 + 「자세히」(글자 단추 색 — 낮불은 밑줄 600, 펼치면 「접기」) → 아래로 펼침(시트 아님, 3차-A). 설명은 1줄 + 자세히 규칙(2차-A). `hint` 가 null 이면 링크만.
 */
@Composable
fun DetailDisclosure(hint: String?, detail: String, modifier: Modifier = Modifier, hintSize: TextUnit = 14.sp, hintColor: Color? = null) {
    val colors = LocalHandeColors.current
    var expanded by rememberSaveable { mutableStateOf(false) }
    val lineHeight = hintSize * 1.45f
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.padding(horizontal = 4.dp), verticalAlignment = Alignment.Top) {
            if (hint != null) {
                Text(hint, Modifier.weight(1f, fill = false), color = hintColor ?: colors.text2, fontSize = hintSize, lineHeight = lineHeight)
                Spacer(Modifier.width(6.dp))
            }
            Text(
                if (expanded) Strings.onboardingLess else Strings.onboardingMore,
                Modifier.clip(RoundedCornerShape(6.dp)).clickable(role = Role.Button) { expanded = !expanded }.padding(horizontal = 2.dp),
                color = colors.agentText, fontSize = hintSize, lineHeight = lineHeight,
                fontWeight = if (colors.isDay) FontWeight.SemiBold else FontWeight.Medium,
                textDecoration = if (colors.isDay) TextDecoration.Underline else null,
            )
        }
        if (expanded) {
            HandeCard(padding = 12.dp) { Text(detail, color = colors.text2, fontSize = 14.sp, lineHeight = 21.sp) }
        }
    }
}

// ---- 지문 1열(§A1 ①) ----

/**
 * 지문 1열: 행 42dp · 번호 13(28dp 칸) · 값 모노 19 자간 .06em(`HandeType.fingerprint`). `ticked` 를 주면 행마다 눌러 표시(표시 원 22dp, 표시된 행은 옅은 강조 면 — 낮불은 굵게).
 * 등록 화면(표시 없음)과 승인 화면(표시 있음)이 같은 행·같은 번호를 보인다. 접근성 「N번, 값, 맞춤 표시 됨/안 됨」.
 */
@Composable
fun FingerprintList(
    rows: List<String>,
    modifier: Modifier = Modifier,
    ticked: Set<Int>? = null,
    enabled: Boolean = true,
    onToggle: ((Int) -> Unit)? = null,
) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radius)
    Column(modifier.fillMaxWidth().clip(shape).background(colors.group).border(colors.lineWidth, colors.paneEdge, shape)) {
        rows.forEachIndexed { index, value ->
            if (index > 0) Box(Modifier.fillMaxWidth().height(colors.lineWidth).background(colors.sheetLine))
            val on: Boolean? = ticked?.contains(index)
            val label = Strings.fingerprintRowLabel(index + 1, value, on)
            val tap = if (ticked != null && onToggle != null) Modifier.clickable(enabled = enabled, role = Role.Checkbox) { onToggle(index) } else Modifier
            Row(
                Modifier
                    .fillMaxWidth()
                    .height(42.dp)
                    .then(tap)
                    .background(if (on == true) colors.accentSoft else Color.Transparent)
                    .padding(horizontal = 14.dp)
                    .semantics(mergeDescendants = true) { contentDescription = label },
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("${index + 1}", Modifier.width(28.dp), color = colors.text2, fontSize = 13.sp)
                Text(
                    value, Modifier.weight(1f), color = colors.text, style = HandeType.fingerprint,
                    fontWeight = if (on == true && colors.isDay) FontWeight.Bold else FontWeight.Normal, maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
                if (on != null) TickCircle(on)
            }
        }
    }
}

/**
 * 고정 크기(dp) 상자 안에 넣는 표시 글리프(✓ 등)의 글자 크기: 시스템 글자 크기 배율을 상쇄해 언제나 [size] dp 로 그린다.
 * 글이 아니라 아이콘 노릇을 하는 글자에만 쓴다 — 읽는 글은 sp 그대로(배율을 따른다).
 */
@Composable
fun fixedSp(size: Dp): TextUnit = with(LocalDensity.current) { size.toSp() }

/** 표시 원 22dp: 빈 원(선 1.5dp) / 켜짐(강조 채움 + ✓). */
@Composable
fun TickCircle(on: Boolean, modifier: Modifier = Modifier) {
    val colors = LocalHandeColors.current
    Box(
        modifier.size(22.dp).drawBehind {
            if (on) {
                drawCircle(colors.accent)
            } else {
                val w = 1.5.dp.toPx()
                drawCircle(colors.lineStrong, radius = size.minDimension / 2f - w / 2f, style = Stroke(width = w))
            }
        },
        contentAlignment = Alignment.Center,
    ) {
        if (on) Text("✓", color = colors.onAccent, fontSize = fixedSp(12.dp), fontWeight = FontWeight.Bold) // 고정 22dp 원 안의 표시 — 글자 크기 설정을 따라 커지지 않게
    }
}

/** 점 N개(고정 — #601: 움직이는 점은 일하는 중을 암시하므로 대기 문구 옆에는 고정). */
@Composable
fun DotsRow(color: Color, size: Dp = 6.dp, count: Int = 3, modifier: Modifier = Modifier) {
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(size / 2), verticalAlignment = Alignment.CenterVertically) {
        repeat(count) { Box(Modifier.size(size).clip(CircleShape).background(color)) }
    }
}

// ---- 버튼(3차-A: M3 Button/OutlinedButton/TextButton — 알약은 M3 기본 모양, 높이 48; 글자 labelLarge 15) ----

@Composable
private fun ButtonLabel(text: String, weight: FontWeight, size: TextUnit = 15.sp) {
    Text(text, fontSize = size, fontWeight = weight, letterSpacing = 0.01.em, maxLines = 1, overflow = TextOverflow.Ellipsis)
}

/** 꺼진 단추의 점선 테두리(알약 = M3 버튼의 기본 모양). 켜져 있으면 아무것도 그리지 않는다. */
internal fun Modifier.disabledOutline(enabled: Boolean, c: HandeColors): Modifier =
    if (enabled) this else dashedBorder(c.lineWidth, c.lineStrong, CircleShape)

/**
 * 주 버튼 = M3 Filled 48dp(로그인은 52): 강조 채움(밤 · 볕 불색, 낮불 먹) + 그 위 글자 15/600(낮불 700). 꺼지면 점선 +
 * `disabledText`(예: 「8줄을 모두 맞춰 보세요」). 눌림은 M3 리플. 한 화면에 큰 강조 면은 1~2개다.
 */
@Composable
fun PrimaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, height: Dp = 48.dp, disabledText: String? = null, onClick: () -> Unit) {
    val c = LocalHandeColors.current
    Button(
        onClick = onClick,
        modifier = modifier.fillMaxWidth().height(height).disabledOutline(enabled, c),
        enabled = enabled,
        colors = ButtonDefaults.buttonColors(
            containerColor = c.accent, contentColor = c.onAccent, disabledContainerColor = Color.Transparent, disabledContentColor = c.disabledFg,
        ),
    ) {
        ButtonLabel(if (enabled) text else (disabledText ?: text), if (c.isDay) FontWeight.Bold else FontWeight.SemiBold)
    }
}

/** 보조 버튼 = M3 Outlined 48dp: 바탕 없이 선 + 글자 15/500, 꺼지면 점선. `icon` 을 주면 글자 앞에(「등록 정보 공유」의 share). */
@Composable
fun SecondaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, height: Dp = 48.dp, icon: (@Composable () -> Unit)? = null, onClick: () -> Unit) {
    val c = LocalHandeColors.current
    OutlinedButton(
        onClick = onClick,
        modifier = modifier.fillMaxWidth().height(height).disabledOutline(enabled, c),
        enabled = enabled,
        colors = ButtonDefaults.outlinedButtonColors(
            containerColor = Color.Transparent, contentColor = c.text, disabledContainerColor = Color.Transparent, disabledContentColor = c.disabledFg,
        ),
        border = if (enabled) BorderStroke(c.lineWidth, c.lineStrong) else null,
    ) {
        if (icon != null) {
            icon()
            Spacer(Modifier.width(8.dp))
        }
        ButtonLabel(text, FontWeight.Medium)
    }
}

/** 위험 버튼 46dp(「다릅니다」·「이 기기 지우기」): 위험 면 + 위험 선(낮불 2dp) + 위험 글자 15/600, 꺼지면 점선. */
@Composable
fun DangerButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, height: Dp = 46.dp, onClick: () -> Unit) {
    val c = LocalHandeColors.current
    OutlinedButton(
        onClick = onClick,
        modifier = modifier.fillMaxWidth().height(height).disabledOutline(enabled, c),
        enabled = enabled,
        colors = ButtonDefaults.outlinedButtonColors(
            containerColor = c.warnSoft, contentColor = c.warnText, disabledContainerColor = Color.Transparent, disabledContentColor = c.disabledFg,
        ),
        border = if (enabled) BorderStroke(c.warnLineWidth, c.warn) else null,
    ) {
        ButtonLabel(text, FontWeight.SemiBold)
    }
}

/** 글자 링크 = M3 TextButton(「자세히」·「복사」·「등록 확인」): 파란 글자 15/500 — 낮불은 밑줄 600. 터치 높이 40. */
@Composable
fun LinkButton(text: String, modifier: Modifier = Modifier, size: TextUnit = 15.sp, enabled: Boolean = true, color: Color? = null, onClick: () -> Unit) {
    val c = LocalHandeColors.current
    TextButton(
        onClick = onClick,
        modifier = modifier,
        enabled = enabled,
        colors = ButtonDefaults.textButtonColors(contentColor = color ?: c.agentText, disabledContentColor = c.disabledFg),
        contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp),
    ) {
        Text(
            text, fontSize = size, fontWeight = if (c.isDay) FontWeight.SemiBold else FontWeight.Medium,
            textDecoration = if (c.isDay) TextDecoration.Underline else null, maxLines = 1, overflow = TextOverflow.Ellipsis,
        )
    }
}

// ---- 설정 칸(§A5) ----

/** 칸 머리 14/500 보조색. 위험 구역은 `color = warnText`. */
@Composable
fun SectionHeader(text: String, modifier: Modifier = Modifier, color: Color? = null) {
    Text(
        text, modifier.fillMaxWidth().padding(start = 20.dp, end = 20.dp, bottom = 8.dp),
        color = color ?: LocalHandeColors.current.text2, fontSize = 14.sp, fontWeight = FontWeight.Medium, letterSpacing = 0.02.em,
    )
}

/** 칸 카드(시트 속 묶음: 좌우 16 여백 · 반경 16 · 테두리는 낮불만) — 안에 `SectionRow` 를 쌓는다. */
@Composable
fun SectionCard(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    val c = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radius)
    Column(modifier.fillMaxWidth().padding(horizontal = 16.dp).clip(shape).background(c.group).border(c.lineWidth, c.paneEdge, shape), content = content)
}

/** 칸 행(M3 ListItem 크기): 높이 56 이상 · 좌우 16 · 위에 구분선(첫 행은 `divider = false`). `onClick` 을 주면 행 전체가 눌린다. */
@Composable
fun SectionRow(divider: Boolean = true, onClick: (() -> Unit)? = null, modifier: Modifier = Modifier, content: @Composable RowScope.() -> Unit) {
    val c = LocalHandeColors.current
    Column(modifier.fillMaxWidth()) {
        if (divider) Box(Modifier.fillMaxWidth().height(c.lineWidth).background(c.sheetLine))
        Row(
            Modifier
                .fillMaxWidth()
                .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
                .defaultMinSize(minHeight = 56.dp)
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            content = content,
        )
    }
}

/** 오른쪽(›) / 아래(⌄) 꺾쇠 16dp — 행 끝·접힘 표시. 이미지 리소스 없이 선으로 그린다. */
@Composable
fun Chevron(down: Boolean = false, modifier: Modifier = Modifier, color: Color? = null) {
    val tint = color ?: LocalHandeColors.current.text2
    Canvas(modifier.size(16.dp)) {
        val w = size.width
        val h = size.height
        val p = Path()
        if (down) {
            p.moveTo(w * 0.25f, h * 0.38f); p.lineTo(w * 0.5f, h * 0.62f); p.lineTo(w * 0.75f, h * 0.38f)
        } else {
            p.moveTo(w * 0.38f, h * 0.25f); p.lineTo(w * 0.62f, h * 0.5f); p.lineTo(w * 0.38f, h * 0.75f)
        }
        drawPath(p, tint, style = Stroke(width = 2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

/** 한 줄 고르기 = M3 `SingleChoiceSegmentedButtonRow` 40dp: 고른 칸 = 강조 채움 + ✓(M3 기본 아이콘) + 글자 600, 나머지 = 입력칸 면 + 보조 글자. 낮불은 먹 선 · 반경 12(알약 아님 — 2차-B). */
@Composable
fun HandeSegmented(options: List<String>, selected: Int, modifier: Modifier = Modifier, onSelect: (Int) -> Unit) {
    val c = LocalHandeColors.current
    val colors = SegmentedButtonDefaults.colors(
        activeContainerColor = c.accent, activeContentColor = c.onAccent, activeBorderColor = c.paneEdge,
        inactiveContainerColor = c.fieldBg, inactiveContentColor = c.text2, inactiveBorderColor = c.paneEdge,
    )
    SingleChoiceSegmentedButtonRow(modifier.fillMaxWidth().height(40.dp)) {
        options.forEachIndexed { i, label ->
            val on = i == selected
            SegmentedButton(
                selected = on,
                onClick = { onSelect(i) },
                shape = if (c.isDay) SegmentedButtonDefaults.itemShape(index = i, count = options.size, baseShape = RoundedCornerShape(Hande.radiusM))
                else SegmentedButtonDefaults.itemShape(index = i, count = options.size),
                colors = colors,
                border = SegmentedButtonDefaults.borderStroke(c.paneEdge, c.lineWidth),
                label = { Text(label, fontSize = 14.sp, fontWeight = if (on) FontWeight.SemiBold else FontWeight.Medium) },
            )
        }
    }
}

// ---- 경고 · 배너 · 토스트 ----

/** 경고 상자: 위험 면 + 위험 선(낮불 2dp) + 표지 + 글자 15/500(낮불 600). 표지는 점 8dp, 낮불은 네모 9dp(사람 ●·에이전트 ◆와 다른 모양). 문구 고정, 닫기 없음. */
@Composable
fun WarnBox(text: String, modifier: Modifier = Modifier) {
    val c = LocalHandeColors.current
    val shape = RoundedCornerShape(14.dp)
    Row(
        modifier
            .fillMaxWidth()
            .clip(shape)
            .background(c.warnSoft)
            .border(c.warnLineWidth, c.warn, shape)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.Top,
    ) {
        if (c.isDay) {
            Box(Modifier.padding(top = 7.dp).size(9.dp).background(c.warnText))
        } else {
            Box(Modifier.padding(top = 7.dp).size(8.dp).clip(CircleShape).background(c.warnText))
        }
        Text(text, color = c.text, fontSize = 15.sp, lineHeight = 22.sp, fontWeight = if (c.isDay) FontWeight.SemiBold else FontWeight.Medium)
    }
}

/** 배너(반경 12): 보통 = 면(낮불은 먹 선) · 주의(`warn = true`) = 위험 면 + 위험 선(낮불 2dp · 글자 600). 점 3개 + 글자 14. */
@Composable
fun HandeBanner(text: String, warn: Boolean = false, modifier: Modifier = Modifier) {
    val c = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radiusM)
    Row(
        modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (warn) c.warnSoft else c.surface)
            .border(if (warn) c.warnLineWidth else c.lineWidth, if (warn) c.warn else c.paneEdge, shape)
            .padding(horizontal = 14.dp, vertical = 9.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        DotsRow(if (warn) c.warnText else c.person)
        Text(text, color = c.text, fontSize = 14.sp, fontWeight = if (warn && c.isDay) FontWeight.SemiBold else FontWeight.Normal)
    }
}

/** 토스트 한 줄(「복사했습니다」 등): 토스트 면 + 진한 선 · 반경 20. 밝은 테마도 어두운 면이라 눈에 띈다. 사라짐은 호출처가(`NoticeHost`). */
@Composable
fun HandeToast(text: String, modifier: Modifier = Modifier) {
    val c = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radiusL)
    Box(
        modifier
            .padding(12.dp)
            .fillMaxWidth()
            .clip(shape)
            .background(c.toastBg)
            .border(c.lineWidth, c.lineStrong, shape)
            .padding(horizontal = 16.dp, vertical = 11.dp),
    ) {
        Text(text, color = c.toastFg, fontSize = 14.sp)
    }
}

// ---- 빈 상태 그림(§A3) ----

/** 디자인 원문 SVG(96×64): 꺼진 장작 2 + 가지 2(선 3, `disabledFg`) + 남은 불씨 1점(`flame` 70%) + 둘러앉을 자리 점 2(사람·에이전트 50%). 불 그림은 목록 빈 상태에만. */
private const val EMPTY_LOGS_PATH = "M18 50h60M22 58h52M30 46l14-12M66 46L52 34"

@Composable
fun EmptyCampfireArt(modifier: Modifier = Modifier) {
    val c = LocalHandeColors.current
    val logs = remember { PathParser().parsePathString(EMPTY_LOGS_PATH).toPath() }
    Canvas(modifier.size(96.dp, 64.dp)) {
        val s = size.width / 96f
        scale(s, s, pivot = Offset.Zero) {
            drawPath(logs, c.disabledFg, style = Stroke(width = 3f, cap = StrokeCap.Round))
            drawCircle(c.flame.copy(alpha = 0.7f), radius = 3f, center = Offset(48f, 30f))
            drawCircle(c.person.copy(alpha = 0.5f), radius = 4f, center = Offset(20f, 40f))
            drawCircle(c.agent.copy(alpha = 0.5f), radius = 4f, center = Offset(76f, 40f))
        }
    }
}
