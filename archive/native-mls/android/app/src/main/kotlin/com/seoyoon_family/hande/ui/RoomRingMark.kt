// 둘레 표지(「A 둘레」, #1174): 불을 둘러앉은 모양으로 「누가 있는 방인가」를 보인다. 첫 글자를 딴 표지를 대신한다.
// 모양과 치수는 웹 `icons.js` ringMark · bigRing, iOS `RoomRingMark.swift` 와 같다. 누가 어디에 앉는지는 `core/RoomRing` 이 정한다.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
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
import com.seoyoon_family.hande.core.RoomBoard
import com.seoyoon_family.hande.core.RoomRing
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.HandeColors
import com.seoyoon_family.hande.ui.theme.HandeLine
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.drawLineIcon
import com.seoyoon_family.hande.ui.theme.linePath

/** 가운데 불(24 격자) — 웹 `icons.js` RING_FIRE. */
private const val RING_FIRE = "M12 2.5c4.3 4 6.6 7.2 6.6 11a6.6 6.6 0 0 1-13.2 0c0-2.4 1.1-4.2 2.6-5.8.5 1.3 1.2 2 2.1 2.3-.4-2.9.2-5.4 1.9-7.5z"
private val ringFire by lazy { linePath(RING_FIRE) }

/** 방의 형편: 들어와 있음 · 초대를 기다림 · 멈춤이나 닫힘. */
internal enum class RingState { JOINED, PENDING, OUT }

/**
 * 방 앞의 동그라미(44 격자로 그려 목록에서 42). 둘레의 점이 멤버이고 나는 늘 맨 아래다. 답변 필요이거나 다 말한 새 글이 있으면([lit]) 가운데 불이 켜진다 —
 * 불만으로 알리지 않는다: 켜질 때는 오른쪽에 「답변 필요」나 「새 글」 글자가 늘 같이 있다.
 * 초대를 기다리는 방은 점선 고리에 점이 없고, 멈춘 방은 속이 빈 점, 알림만 오는 방은 둥근 네모에 종이다. 그림은 장식이라 보조기기에는 방의 종류만 읽힌다.
 */
@Composable
internal fun RoomRingMark(
    kind: RoomBoard.RoomKind, seats: List<RoomRing.Seat>, modifier: Modifier = Modifier, lit: Boolean = false, state: RingState = RingState.JOINED, size: Dp = 42.dp,
) {
    val colors = LocalHandeColors.current
    val label = Strings.roomKindLabel(kind)
    Canvas(modifier.size(size).clearAndSetSemantics { contentDescription = label }) {
        scale(this.size.width / 44f, pivot = Offset.Zero) {
            if (kind == RoomBoard.RoomKind.SERVICE) drawBellBox(colors, state) else drawRing(colors, seats, lit, state)
        }
    }
}

private fun DrawScope.drawRing(colors: HandeColors, seats: List<RoomRing.Seat>, lit: Boolean, state: RingState) {
    val center = Offset(22f, 22f)
    drawCircle(colors.ringBg, 21f, center)
    drawCircle(colors.paneEdge, 21f, center, style = Stroke(colors.lineWidth.value))
    if (state == RingState.PENDING) {
        drawCircle(colors.lineStrong, 14f, center, style = Stroke(1.5f, pathEffect = PathEffect.dashPathEffect(floatArrayOf(3f, 4f))))
        return
    }
    drawCircle(colors.ringLine, 14f, center, style = Stroke(1.5f))
    val out = state == RingState.OUT
    if (lit && !out) translate(14.2f, 13.4f) { scale(0.65f, pivot = Offset.Zero) { drawPath(ringFire, colors.flame) } }
    for ((seat, at) in seats.zip(RoomRing.points(seats.size))) {
        drawSeat(seat, at, MARK_SEAT, colors, if (out) colors.ringBg else colors.seat(seat))
        // 바탕색 테두리가 점을 고리에서 떼어 놓는다. 멈춘 방은 이 선만 남아 속이 빈 점이 된다.
        drawSeat(seat, at, MARK_SEAT, colors, if (out) colors.lineStrong else colors.ringBg, Stroke(if (out) 1.5f else 2f))
    }
}

private fun DrawScope.drawBellBox(colors: HandeColors, state: RingState) {
    val out = state == RingState.OUT
    val width = if (out) 1.5f else colors.lineWidth.value
    drawRoundRect(colors.ringBg, size = Size(44f, 44f), cornerRadius = CornerRadius(10f))
    drawRoundRect(
        if (out) colors.lineStrong else colors.paneEdge, topLeft = Offset(width / 2, width / 2), size = Size(44f - width, 44f - width),
        cornerRadius = CornerRadius(10f - width / 2), style = Stroke(width),
    )
    translate(11f, 11f) { scale(22f / 24f, pivot = Offset.Zero) { drawLineIcon(HandeLine.BELL, colors.text2, colors.iconWidth) } }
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
