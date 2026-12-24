// 둘레 표지(「A 둘레」 #1174, 「불씨」 #1233): 에이전트의 지금 상태를 모닥불로, 누가 있는 방인가를 둘레의 점으로 보인다.
// 모양과 치수는 웹 `icons.js` ringMark · bigRing, iOS `RoomRingMark.swift` 와 같다. 누가 어디에 앉는지는 `core/RoomRing` 이 정한다.
package com.seoyoon_family.hande.ui

import android.animation.ValueAnimator
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.DrawStyle
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.seoyoon_family.hande.core.EmberMotion
import com.seoyoon_family.hande.core.RoomBoard
import com.seoyoon_family.hande.core.RoomRing
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.HandeColors
import com.seoyoon_family.hande.ui.theme.HandeLine
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.drawLineIcon
import com.seoyoon_family.hande.ui.theme.linePath

/** 큰 둘레 그림의 불(24 격자) — 웹 `icons.js` RING_FIRE. */
private const val RING_FIRE = "M12 2.5c4.3 4 6.6 7.2 6.6 11a6.6 6.6 0 0 1-13.2 0c0-2.4 1.1-4.2 2.6-5.8.5 1.3 1.2 2 2.1 2.3-.4-2.9.2-5.4 1.9-7.5z"
private val ringFire by lazy { linePath(RING_FIRE) }

/** 방의 형편: 들어와 있음 · 초대를 기다림 · 멈춤이나 닫힘. */
internal enum class RingState { JOINED, PENDING, OUT }

/**
 * 방 앞의 동그라미(44 격자로 그려 목록에서 42) 「불씨」(#1233): 에이전트의 지금 상태([mark])를 모닥불로 보인다. 오른쪽 상태 글자와 같은 값에서 나온다.
 * 에이전트와 둘이 쓰는 방은 그림만 크게, 사람들이 있는 방은 둘레의 점(누가 있나, 나는 늘 맨 아래)을 두고 가운데에 작게 그린다. 원의 바탕을 칠하는 것은
 * 답변 필요뿐이다. 상태를 보이지 않는 곳(순서 바꾸기)은 읽은 모습이다. 초대를 기다리는 방은 점선 고리에 점이 없고, 멈춘 방은 속이 빈 점, 알림만 오는 방은
 * 둥근 네모에 종이다(새 글이나 답할 것이 있으면 불색). 그림은 장식이라 보조기기에는 방의 종류만 읽힌다(상태는 곁의 글자가 말한다).
 */
@Composable
internal fun RoomRingMark(
    kind: RoomBoard.RoomKind, seats: List<RoomRing.Seat>, modifier: Modifier = Modifier, mark: RoomBoard.Mark = RoomBoard.Mark.READ,
    state: RingState = RingState.JOINED, size: Dp = 42.dp,
) {
    val colors = LocalHandeColors.current
    val label = Strings.roomKindLabel(kind)
    // 화면에 보이는 줄에서 상태가 바뀐 그때만 움직인다. 처음 열거나 밀어서 나타난 줄, 낮불, 「애니메이션 삭제」에서는 멈춘 그림이다.
    val held = remember { HeldMark(mark) }
    val change = remember(mark) {
        val from = held.mark.takeIf { it != mark && state == RingState.JOINED && !colors.isDay && ValueAnimator.areAnimatorsEnabled() }
        held.mark = mark
        MarkChange(from)
    }
    LaunchedEffect(change) {
        if (change.from != null) change.clock.animateTo(EmberMotion.DURATION_MS.toFloat(), tween(EmberMotion.DURATION_MS, easing = LinearEasing))
    }
    Canvas(modifier.size(size).clearAndSetSemantics { contentDescription = label }) {
        scale(this.size.width / 44f, pivot = Offset.Zero) {
            when {
                kind == RoomBoard.RoomKind.SERVICE -> drawBellBox(colors, state, mark)
                state == RingState.JOINED -> drawEmber(colors, seats, alone = kind == RoomBoard.RoomKind.AGENT, mark, change.from, change.clock.value)
                else -> drawSeats(colors, seats, state)
            }
        }
    }
}

/** 마지막으로 그린 그림. */
private class HeldMark(var mark: RoomBoard.Mark)

/** 바뀌기 전의 그림([from], 움직이지 않으면 null)과 바뀐 뒤 흐른 시간(ms). */
private class MarkChange(val from: RoomBoard.Mark?) {
    val clock = Animatable(if (from == null) EmberMotion.DURATION_MS.toFloat() else 0f)
}

private val CENTER = Offset(22f, 22f)

/** 바탕 원. 낮불만 먹 테두리가 있다. */
private fun DrawScope.drawDisc(color: Color, colors: HandeColors) {
    drawCircle(color, 21f, CENTER)
    drawCircle(colors.paneEdge, 21f, CENTER, style = Stroke(colors.lineWidth.value))
}

/** [alone] = 에이전트와 둘이 쓰는 방(큰 그림만). [ms] 동안 앞 그림([from])에서 새 그림([mark])으로 바뀐다. */
private fun DrawScope.drawEmber(colors: HandeColors, seats: List<RoomRing.Seat>, alone: Boolean, mark: RoomBoard.Mark, from: RoomBoard.Mark?, ms: Float) {
    val motion = EmberMotion(ms)
    val before = from.takeIf { ms < EmberMotion.DURATION_MS }
    val full = alone || mark == RoomBoard.Mark.ANSWER
    val wasFull = alone || before == RoomBoard.Mark.ANSWER
    drawDisc(colors.ringBg, colors)
    if (mark == RoomBoard.Mark.ANSWER) {
        // 새 원이 가운데에서 차며 앞 그림을 덮는다.
        if (before != null) {
            if (!wasFull) drawRing(colors, seats, out = false)
            drawMark(colors, before, wasFull)
        }
        scale(motion.fill, pivot = CENTER) { drawDisc(colors.accent, colors) }
        drawMark(colors, mark, full = true, alpha = motion.ask)
        return
    }
    if (!full) drawRing(colors, seats, out = false)
    if (before != null && before != RoomBoard.Mark.ANSWER && !(before.burns && mark.burns)) {
        if (before.burns) {
            onFoot(wasFull, 1 - 0.3f * motion.fall, 1 - 0.9f * motion.fall) { drawMark(colors, before, wasFull, alpha = 1 - motion.fall) }
        } else {
            drawMark(colors, before, wasFull, alpha = 1 - motion.cool)
        }
    }
    when {
        mark.burns -> onFoot(full, 0.7f + 0.3f * motion.rise, 0.15f + 0.85f * motion.rise) { drawMark(colors, mark, full) }
        mark == RoomBoard.Mark.UNREAD -> drawMark(colors, mark, full, alpha = motion.embers, smoke = motion.smoke)
        else -> drawMark(colors, mark, full, alpha = motion.cool)
    }
    if (before == RoomBoard.Mark.ANSWER) scale(1 - motion.drain, pivot = CENTER) { drawDisc(colors.accent, colors) }
}

/** 불은 바닥을 딛고 서고 주저앉는다. */
private fun DrawScope.onFoot(full: Boolean, x: Float, y: Float, draw: DrawScope.() -> Unit) = scale(x, y, Offset(22f, if (full) 37.6f else 28.9f), draw)

/** 그림 하나. [smoke] = 연기를 이만큼만 그린다(null 이면 [alpha] 를 따른다). */
private fun DrawScope.drawMark(colors: HandeColors, mark: RoomBoard.Mark, full: Boolean, alpha: Float = 1f, smoke: Float? = null) {
    for (stroke in (if (full) EMBER else EMBER_SMALL)[mark].orEmpty()) {
        val pen = { width: Float -> Stroke(width, cap = StrokeCap.Round, join = StrokeJoin.Round) }
        when (stroke.ink) {
            Ink.SEED -> drawPath(stroke.path, colors.onAccent, alpha)
            Ink.FLAME -> drawPath(stroke.path, colors.agent, alpha)
            Ink.HEART -> drawPath(stroke.path, colors.ringBg, alpha)
            Ink.ASK -> drawPath(stroke.path, colors.onAccent, alpha, pen(4.2f))
            Ink.HOLLOW -> drawPath(stroke.path, colors.agent, alpha, Stroke(if (full) 2.6f else 1.8f, join = StrokeJoin.Round))
            Ink.HOT -> drawPath(stroke.path, colors.flame, alpha, pen(if (full) 5.2f else 2.5f))
            Ink.GAP -> drawPath(stroke.path, colors.ringBg, alpha, pen(if (mark == RoomBoard.Mark.READ) 7.6f else if (full) 8f else 4f))
            Ink.COOL -> drawPath(stroke.path, colors.coal, alpha, pen(4.8f))
            // 낮불은 식은 숯의 속을 비워 달아오른 숯과 가른다.
            Ink.CORE -> if (colors.isDay) drawPath(stroke.path, colors.ringBg, alpha, pen(1.8f))
            Ink.SMOKE -> {
                val width = if (full) 3.8f else 2f
                if (smoke == null || smoke >= 1f) {
                    drawPath(stroke.path, colors.flame, if (smoke == null) alpha else 1f, pen(width))
                } else if (smoke > 0f) {
                    val drawn = PathEffect.dashPathEffect(floatArrayOf(SMOKE_LENGTH, SMOKE_LENGTH), SMOKE_LENGTH * (1 - smoke))
                    drawPath(stroke.path, colors.flame, style = Stroke(width, cap = StrokeCap.Round, join = StrokeJoin.Round, pathEffect = drawn))
                }
            }
        }
    }
}

/** 연기 선보다 긴 길이 — 이만큼의 점선을 밀어 넣어 선이 그려지는 모습을 만든다(웹 stroke-dasharray 30 과 같다). */
private const val SMOKE_LENGTH = 30f

private enum class Ink { ASK, SEED, FLAME, HEART, SMOKE, HOT, GAP, HOLLOW, COOL, CORE }

private class EmberStroke(val ink: Ink, d: String) {
    val path = linePath(d)
}

/** 「불씨」의 도형(44 격자) — 웹 `icons.js` EMBER · EMBER_SMALL 과 같은 글자다. 먼저 적은 것이 아래에 그려진다. */
private val EMBER by lazy {
    mapOf(
        RoomBoard.Mark.ANSWER to listOf(
            EmberStroke(Ink.ASK, "M14.6 14.8 c0.3 -4.3 3.5 -7.1 7.6 -7.1 4.3 0 7.5 2.8 7.5 6.6 0 5 -7.7 5.2 -7.7 10"),
            EmberStroke(Ink.SEED, "M22.22 27.41 C25.11 29.7 26.44 31.55 26.44 33.92 A4.44 4.44 0 0 1 17.56 33.92 c0 -1.48 0.67 -2.59 1.63 -3.55 0.3 0.67 0.74 1.04 1.33 1.18 C20.37 30 20.89 28.45 22.22 27.41 z"),
        ),
        RoomBoard.Mark.WORK to listOf(
            EmberStroke(Ink.FLAME, "M22 5.51 c1.12 5.12 6.32 7.44 7.44 13.21 1.21 -0.93 1.86 -2.33 2.05 -4.28 2.42 2.79 3.72 6.04 3.72 9.67 C35.21 31.83 29.44 37.6 22 37.6 S8.79 31.83 8.79 24.2 c0 -3.72 1.4 -7.07 3.91 -9.77 0.19 1.95 0.84 3.44 2.05 4.37 C15.49 13.42 17.82 8.95 22 5.51 z"),
            EmberStroke(Ink.HEART, "M22.28 22.25 c3.26 2.7 5.12 5.02 5.12 7.91 a5.3 5.3 0 0 1 -10.7 0 c0 -1.86 0.74 -3.26 1.95 -4.56 0.47 1.02 1.02 1.58 1.86 1.77 -0.19 -1.95 0.37 -3.72 1.77 -5.12 z"),
        ),
        RoomBoard.Mark.UNREAD to listOf(
            EmberStroke(Ink.SMOKE, "M22 23 c-5.1 -3.06 -5.1 -5.78 0 -8.5 s5.1 -5.61 0 -8.5"),
            EmberStroke(Ink.HOT, "M11.8 28.4 L32.2 35.6"),
            EmberStroke(Ink.GAP, "M11.8 35.6 L32.2 28.4"),
            EmberStroke(Ink.HOT, "M11.8 35.6 L32.2 28.4"),
        ),
        RoomBoard.Mark.WAIT to listOf(
            EmberStroke(Ink.HOLLOW, "M22 7.07 c1.01 4.62 5.71 6.72 6.72 11.93 1.09 -0.84 1.68 -2.1 1.85 -3.86 2.18 2.52 3.36 5.46 3.36 8.74 C33.93 30.84 28.72 36.05 22 36.05 S10.07 30.84 10.07 23.95 c0 -3.36 1.26 -6.38 3.53 -8.82 0.17 1.76 0.76 3.11 1.85 3.95 C16.12 14.21 18.22 10.18 22 7.07 z"),
        ),
        RoomBoard.Mark.READ to listOf(
            EmberStroke(Ink.COOL, "M12 22.3 L32 29.7"),
            EmberStroke(Ink.CORE, "M12 22.3 L32 29.7"),
            EmberStroke(Ink.GAP, "M12 29.7 L32 22.3"),
            EmberStroke(Ink.COOL, "M12 29.7 L32 22.3"),
            EmberStroke(Ink.CORE, "M12 29.7 L32 22.3"),
        ),
    )
}

/** 사람들이 있는 방의 가운데. 답변 필요는 큰 그림을 쓰고, 읽은 방은 점만 둔다. */
private val EMBER_SMALL by lazy {
    mapOf(
        RoomBoard.Mark.WORK to listOf(
            EmberStroke(Ink.FLAME, "M22 15.08 c0.48 2.2 2.72 3.2 3.2 5.68 0.52 -0.4 0.8 -1 0.88 -1.84 1.04 1.2 1.6 2.6 1.6 4.16 C27.68 26.4 25.2 28.88 22 28.88 S16.32 26.4 16.32 23.12 c0 -1.6 0.6 -3.04 1.68 -4.2 0.08 0.84 0.36 1.48 0.88 1.88 C19.2 18.48 20.2 16.56 22 15.08 z"),
        ),
        RoomBoard.Mark.UNREAD to listOf(
            EmberStroke(Ink.SMOKE, "M22 22 c-2.64 -1.58 -2.64 -2.99 0 -4.4 s2.64 -2.9 0 -4.4"),
            EmberStroke(Ink.HOT, "M17.6 25.2 L26.4 27.8"),
            EmberStroke(Ink.GAP, "M17.6 27.8 L26.4 25.2"),
            EmberStroke(Ink.HOT, "M17.6 27.8 L26.4 25.2"),
        ),
        RoomBoard.Mark.WAIT to listOf(
            EmberStroke(Ink.HOLLOW, "M22 15.77 c0.43 1.98 2.45 2.88 2.88 5.11 0.47 -0.36 0.72 -0.9 0.79 -1.66 0.94 1.08 1.44 2.34 1.44 3.74 C27.11 25.96 24.88 28.19 22 28.19 S16.89 25.96 16.89 23.01 c0 -1.44 0.54 -2.74 1.51 -3.78 0.07 0.76 0.32 1.33 0.79 1.69 C19.48 18.83 20.38 17.1 22 15.77 z"),
        ),
    )
}

/** 초대를 기다리는 방과 멈춘 방: 그림 없이 둘레만. */
private fun DrawScope.drawSeats(colors: HandeColors, seats: List<RoomRing.Seat>, state: RingState) {
    drawDisc(colors.ringBg, colors)
    if (state == RingState.PENDING) {
        drawCircle(colors.lineStrong, 14f, CENTER, style = Stroke(1.5f, pathEffect = PathEffect.dashPathEffect(floatArrayOf(3f, 4f))))
    } else {
        drawRing(colors, seats, out = true)
    }
}

private fun DrawScope.drawRing(colors: HandeColors, seats: List<RoomRing.Seat>, out: Boolean) {
    drawCircle(colors.ringLine, 14f, CENTER, style = Stroke(1.5f))
    for ((seat, at) in seats.zip(RoomRing.points(seats.size))) {
        drawSeat(seat, at, MARK_SEAT, colors, if (out) colors.ringBg else colors.seat(seat))
        // 바탕색 테두리가 점을 고리에서 떼어 놓는다. 멈춘 방은 이 선만 남아 속이 빈 점이 된다.
        drawSeat(seat, at, MARK_SEAT, colors, if (out) colors.lineStrong else colors.ringBg, Stroke(if (out) 1.5f else 2f))
    }
}

private fun DrawScope.drawBellBox(colors: HandeColors, state: RingState, mark: RoomBoard.Mark) {
    val out = state == RingState.OUT
    val width = if (out) 1.5f else colors.lineWidth.value
    drawRoundRect(colors.ringBg, size = Size(44f, 44f), cornerRadius = CornerRadius(10f))
    drawRoundRect(
        if (out) colors.lineStrong else colors.paneEdge, topLeft = Offset(width / 2, width / 2), size = Size(44f - width, 44f - width),
        cornerRadius = CornerRadius(10f - width / 2), style = Stroke(width),
    )
    val lit = state == RingState.JOINED && (mark == RoomBoard.Mark.UNREAD || mark == RoomBoard.Mark.ANSWER)
    translate(11f, 11f) { scale(22f / 24f, pivot = Offset.Zero) { drawLineIcon(HandeLine.BELL, if (lit) colors.flame else colors.text2, colors.iconWidth) } }
}

/** 자리 하나의 크기: ● 의 반지름 · ◆ 의 한 변. */
private class SeatSize(val radius: Float, val side: Float)

private val MARK_SEAT = SeatSize(5.4f, 8.4f)
private val BIG_SEAT = SeatSize(11f, 18f)

/** 자리 하나를 그린다: 사람 ● · 에이전트 ●, 낮불의 에이전트는 ◆. */
private fun DrawScope.drawSeat(seat: RoomRing.Seat, at: RoomRing.Point, look: SeatSize, colors: HandeColors, color: Color, style: DrawStyle = Fill) {
    val center = Offset(at.x.toFloat(), at.y.toFloat())
    if (seat == RoomRing.Seat.AGENT && colors.isDay) {
        rotate(45f, center) { drawRect(color, center - Offset(look.side / 2, look.side / 2), Size(look.side, look.side), style = style) }
    } else {
        drawCircle(color, look.radius, center, style = style)
    }
}

private fun HandeColors.seat(seat: RoomRing.Seat): Color = if (seat == RoomRing.Seat.AGENT) agent else person

/** 큰 그림에 둘러앉은 여섯: 사람 넷과 에이전트 둘. */
private val SIX = listOf(RoomRing.Seat.PERSON, RoomRing.Seat.AGENT, RoomRing.Seat.PERSON, RoomRing.Seat.AGENT, RoomRing.Seat.PERSON, RoomRing.Seat.PERSON)

/**
 * 큰 둘레 그림(웹 `bigRing` — 220 격자에서 여백 10 을 잘라 200 으로 그린다). 불이 켜지면([lit]) 실선 고리에 여섯이 둘러앉고,
 * 꺼지면 점선 고리에 내 자리 하나다(빈 목록). 장식이라 보조기기에는 아무것도 읽히지 않는다.
 */
@Composable
internal fun BigRingArt(lit: Boolean, modifier: Modifier = Modifier, size: Dp = 200.dp) {
    val colors = LocalHandeColors.current
    val seats = if (lit) SIX else listOf(RoomRing.Seat.PERSON)
    // 점선의 색은 웹과 같다: 볕만 고리 색 그대로이고, 밤과 낮불은 더 진한 선이다.
    val line = if (lit || colors == HandeColors.Sun) colors.ringLine else colors.lineStrong
    Canvas(modifier.size(size)) {
        scale(this.size.width / 200f, pivot = Offset.Zero) {
            drawCircle(line, 78f, Offset(100f, 100f), style = Stroke(1.5f, pathEffect = if (lit) null else PathEffect.dashPathEffect(floatArrayOf(4f, 6f))))
            if (lit) translate(64f, 60f) { scale(3f, pivot = Offset.Zero) { drawPath(ringFire, colors.flame) } }
            for ((seat, at) in seats.zip(RoomRing.points(seats.size, 100.0, 78.0))) drawSeat(seat, at, BIG_SEAT, colors, colors.seat(seat))
        }
    }
}
