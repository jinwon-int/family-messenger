// 누르는 것 한 벌(「A 둘레」, #1174): 누르는 반응 · 글자 단추([ButtonKind] 넷과 글자만 있는 것) · 고르는 줄과 그 표시 · 아이콘만 있는 도구 단추 · 펼치는 메뉴. 웹 styles.css · iOS `HandeButtons.swift` 와 같은 모양이다.
// M3 단추(HandeKit)는 알약 모양에 리플이 번진다. 아직 옮기지 않은 화면이 쓰고, 화면을 옮기는 묶음마다 이것으로 바꾼다.
package com.seoyoon_family.hande.ui.theme

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.IndicationNodeFactory
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.FocusInteraction
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MenuDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.inset
import androidx.compose.ui.node.DelegatableNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch

/**
 * 누르는 반응: 누르는 동안 [press] 면을 깔고, 키보드로 오면 안쪽에 굵은 선을 두른다. 번지는 움직임이 없어 e-ink 에 잔상이 남지 않는다.
 * (리플을 끄기만 하면 키보드 자리 표시까지 사라진다.)
 */
@Immutable
private data class HandePress(val press: Color, val focus: Color, val focusWidth: Dp, val shape: Shape) : IndicationNodeFactory {
    override fun create(interactionSource: InteractionSource): DelegatableNode = HandePressNode(this, interactionSource)
}

private class HandePressNode(private val look: HandePress, private val source: InteractionSource) : Modifier.Node(), DrawModifierNode {
    private var pressed by mutableStateOf(false)
    private var focused by mutableStateOf(false)

    override fun onAttach() {
        coroutineScope.launch {
            source.interactions.collect {
                when (it) {
                    is PressInteraction.Press -> pressed = true
                    is PressInteraction.Release, is PressInteraction.Cancel -> pressed = false
                    is FocusInteraction.Focus -> focused = true
                    is FocusInteraction.Unfocus -> focused = false
                }
            }
        }
    }

    override fun ContentDrawScope.draw() {
        if (pressed) drawOutline(look.shape.createOutline(size, layoutDirection, this), look.press)
        drawContent()
        if (focused) {
            val width = look.focusWidth.toPx()
            inset(width / 2f) { drawOutline(look.shape.createOutline(size, layoutDirection, this), look.focus, style = Stroke(width)) }
        }
    }
}

/** 누르는 자리 하나. [fill] = 평소의 면, [press] = 누르는 동안의 면, [hint] = 누르면 무슨 일이 생기는지(보조기기에 읽힌다). */
internal fun Modifier.handeClickable(
    colors: HandeColors, shape: Shape, fill: Color = Color.Transparent, press: Color = colors.press, enabled: Boolean = true, hint: String? = null,
    onClick: () -> Unit,
): Modifier = clip(shape)
    .background(fill)
    .clickable(null, HandePress(press, colors.focus, colors.focusWidth, shape), enabled = enabled, onClickLabel = hint, role = Role.Button, onClick = onClick)

enum class ButtonKind {
    /** 주 단추: 강조색 채움. 낮불에서는 먹색이다. */
    PRIMARY,

    /** 보내기와 답 쓰기: 불색 채움. 낮불에서 주황이 남는 단추는 이것뿐이다. */
    SEND,

    /** 둘째 단추: 바탕 없이 선. */
    SECONDARY,

    /** 되돌릴 수 없는 일: 위험 면 · 선 · 글자. 낮불에서는 더 굵은 선(2)이 둘째 단추와 가른다. */
    DANGER,
}

/** 단추의 면과 선. 꺼지면 어느 것이든 바탕 없이 점선이다(투명도로 흐리지 않는다). */
internal fun Modifier.handeButton(
    colors: HandeColors, shape: Shape, kind: ButtonKind, enabled: Boolean = true, hint: String? = null, onClick: () -> Unit,
): Modifier {
    val line = if (!enabled) {
        Modifier.dashedBorder(colors.lineWidth, colors.lineStrong, shape)
    } else when (kind) {
        ButtonKind.PRIMARY -> Modifier
        ButtonKind.SEND -> Modifier.border(colors.lineWidth, colors.primaryLine, shape)
        ButtonKind.SECONDARY -> Modifier.border(colors.lineWidth, colors.lineStrong, shape)
        ButtonKind.DANGER -> Modifier.border(colors.warnLineWidth, colors.warn, shape)
    }
    val fill = when (kind) {
        ButtonKind.PRIMARY -> colors.accent
        ButtonKind.SEND -> colors.primary
        ButtonKind.SECONDARY -> Color.Transparent
        ButtonKind.DANGER -> colors.warnSoft
    }
    val press = when (kind) {
        ButtonKind.PRIMARY -> colors.accentPress
        ButtonKind.SEND -> colors.primaryPress
        ButtonKind.SECONDARY, ButtonKind.DANGER -> colors.press
    }
    return then(line).handeClickable(colors, shape, if (enabled) fill else Color.Transparent, press, enabled, hint, onClick)
}

/**
 * 글자 단추. 글자가 커지면 높이도 자란다. [label] = 보이는 글과 다르게 읽어 줄 이름, [hint] = 누르면 무슨 일이 생기는지(보조기기에 읽힌다),
 * [ink] = 종류가 정한 것과 다른 글자색.
 */
@Composable
fun HandeButton(
    text: String, modifier: Modifier = Modifier, kind: ButtonKind = ButtonKind.PRIMARY, enabled: Boolean = true, minHeight: Dp = 44.dp,
    radius: Dp = Hande.radiusM, insetX: Dp = 18.dp, fontSize: TextUnit = 15.sp, label: String? = null, hint: String? = null, ink: Color? = null, onClick: () -> Unit,
) {
    val colors = LocalHandeColors.current
    val words = ink ?: when (kind) {
        ButtonKind.PRIMARY -> colors.onAccent
        ButtonKind.SEND -> colors.onPrimary
        ButtonKind.SECONDARY -> colors.text
        ButtonKind.DANGER -> colors.warnText
    }
    Box(
        modifier
            .heightIn(min = minHeight)
            .handeButton(colors, RoundedCornerShape(radius), kind, enabled, hint, onClick)
            .then(if (label != null) Modifier.semantics { contentDescription = label } else Modifier)
            .padding(horizontal = insetX, vertical = 6.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text, color = if (enabled) words else colors.disabledFg, fontSize = fontSize, lineHeight = fontSize * 4 / 3,
            fontWeight = if (kind == ButtonKind.PRIMARY || kind == ButtonKind.SEND) FontWeight.Bold else FontWeight.SemiBold, textAlign = TextAlign.Center,
        )
    }
}

/** 고르는 줄: 하나만([one]) 고르는 것은 라디오, 여러 개는 체크 상자로 읽힌다. 고른 표시는 줄이 스스로 그린다. */
internal fun Modifier.handeChoosable(
    colors: HandeColors, shape: Shape, chosen: Boolean, one: Boolean, enabled: Boolean, onClick: () -> Unit,
): Modifier {
    val press = HandePress(colors.press, colors.focus, colors.focusWidth, shape)
    return if (one) {
        selectable(chosen, interactionSource = null, indication = press, enabled = enabled, role = Role.RadioButton, onClick = onClick)
    } else {
        toggleable(chosen, interactionSource = null, indication = press, enabled = enabled, role = Role.Checkbox, onValueChange = { onClick() })
    }
}

/**
 * 고르는 칸: 하나만([round]) 고르면 동그라미에 점, 여러 개면 네모에 체크. 글자를 따라 자라고, 잠기면([off]) 점선이다. [side] = 한 변(질문 카드 22 ·
 * 시트의 네모 24 · 동그라미 18), [paper] = 칸 속의 색(기본은 밤에는 질문 카드와 같은 면, 볕과 낮불에는 흰 면). 읽어 주는 일은 줄([handeChoosable])이 한다.
 */
@Composable
internal fun PickMark(round: Boolean, picked: Boolean, off: Boolean = false, side: TextUnit = 22.sp, paper: Color? = null) {
    val colors = LocalHandeColors.current
    val face = paper ?: if (colors.edgeGlow == null) colors.surface else colors.agentSoft
    Canvas(Modifier.size(with(LocalDensity.current) { side.toDp() })) {
        val whole = size.width
        val unit = whole / side.value
        val edge = Stroke(2f * unit, pathEffect = if (off) PathEffect.dashPathEffect(floatArrayOf(4f * unit, 3f * unit)) else null)
        val line = if (picked) colors.accent else colors.lineStrong
        if (round) {
            drawCircle(face)
            drawCircle(line, radius = whole / 2f - unit, style = edge)
            if (picked) drawCircle(colors.accent, radius = whole / 2f - 6f * unit)
        } else if (picked) {
            drawRoundRect(colors.accent, cornerRadius = CornerRadius(5f * unit))
            drawPath(checkMark(inset = 2f * unit, side = whole - 4f * unit), face)
        } else {
            drawRoundRect(face, cornerRadius = CornerRadius(5f * unit))
            drawRoundRect(line, Offset(unit, unit), Size(whole - 2f * unit, whole - 2f * unit), CornerRadius(4f * unit), edge)
        }
    }
}

private fun checkMark(inset: Float, side: Float): Path = Path().apply {
    CHECK_CORNERS.forEachIndexed { i, (x, y) -> if (i == 0) moveTo(inset + side * x, inset + side * y) else lineTo(inset + side * x, inset + side * y) }
    close()
}

private val CHECK_CORNERS = listOf(0.12f to 0.50f, 0.24f to 0.38f, 0.42f to 0.56f, 0.76f to 0.18f, 0.88f to 0.30f, 0.42f to 0.80f)

/** 글자만 있는 단추: 면도 선도 없이 글자색으로 말하고, 누르는 동안만 면을 깐다. [label] = 「열기」처럼 짧은 글을 무엇을 여는지까지 읽어 줄 이름. */
@Composable
fun HandeTextButton(
    text: String, modifier: Modifier = Modifier, color: Color = LocalHandeColors.current.agentText, enabled: Boolean = true, insetX: Dp = 12.dp,
    label: String? = null, onClick: () -> Unit,
) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radiusS)
    Box(
        modifier
            .heightIn(min = 44.dp)
            .then(if (enabled) Modifier else Modifier.dashedBorder(colors.lineWidth, colors.lineStrong, shape))
            .handeClickable(colors, shape, enabled = enabled, onClick = onClick)
            .then(if (label != null) Modifier.semantics { contentDescription = label } else Modifier)
            .padding(horizontal = insetX, vertical = 6.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text, color = if (enabled) color else colors.disabledFg, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold,
            textAlign = TextAlign.Center,
        )
    }
}

/**
 * 눌러서 펼치는 메뉴: 시트의 면에 진한 테두리(웹 `dialog.sheet.menu`). 낮불은 면이 모두 흰색이라 선이 없으면 어디까지가 메뉴인지 알 수 없다 — 그림자는 e-ink 에서 번진다.
 */
@Composable
fun HandeMenu(expanded: Boolean, onDismiss: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    val colors = LocalHandeColors.current
    DropdownMenu(
        expanded, onDismiss, shape = RoundedCornerShape(Hande.radius), containerColor = colors.surfaceRaised, tonalElevation = 0.dp,
        shadowElevation = if (colors.isDay) 0.dp else MenuDefaults.ShadowElevation, border = BorderStroke(colors.lineWidth, colors.lineStrong), content = content,
    )
}

/** 메뉴 한 줄. 닫는 것은 부르는 쪽이 한다. */
@Composable
fun HandeMenuItem(label: String, line: HandeLine? = null, onClick: () -> Unit) {
    val colors = LocalHandeColors.current
    DropdownMenuItem(
        text = { Text(label, color = colors.text, fontSize = 16.sp, lineHeight = 22.sp, fontWeight = FontWeight.Normal) },
        leadingIcon = if (line == null) null else ({ HandeLineIcon(line, color = colors.text2) }),
        onClick = onClick,
    )
}

/**
 * 아이콘만 있는 단추 한 칸([side], 보통 44): 평소에는 면이 없고 누르는 동안만 깐다. 꺼지면 다른 단추처럼 점선이다. [label] 은 보조기기에 읽힌다.
 * [held] = 꺼진 것이 아니라 이미 그렇게 되어 있는 것(맨 위에 고정된 방의 핀) — 누를 수 없지만 색을 그대로 두고 그림을 채운다.
 */
@Composable
fun HandeTool(
    line: HandeLine, label: String, modifier: Modifier = Modifier, color: Color = LocalHandeColors.current.onHead, enabled: Boolean = true, held: Boolean = false,
    side: Dp = 44.dp, icon: Dp = 20.dp, onClick: () -> Unit,
) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radiusS)
    val off = !enabled && !held
    Box(
        modifier
            .size(side)
            .then(if (off) Modifier.dashedBorder(colors.lineWidth, colors.lineStrong, shape) else Modifier)
            .handeClickable(colors, shape, enabled = enabled && !held, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) { HandeLineIcon(line, size = icon, color = if (off) colors.disabledFg else color, filled = held) }
}
