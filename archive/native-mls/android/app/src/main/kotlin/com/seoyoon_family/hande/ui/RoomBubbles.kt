// 방 화면의 말풍선 조각(「A 둘레」, #1174): 면과 선, 그 안에 쓰는 색 · 보낸 이 줄 · 시각 · 날짜 줄 · 빈 방 · 펼치는 줄 · 글의 폭.
// 치수와 색은 웹 styles.css 「대화 칸」의 폰 값이고 iOS `RoomBubbles.swift` 와 짝이다. 글자는 시스템 크기를 따르고 높이를 고정하지 않는다(#886).
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.offset
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeColors
import com.seoyoon_family.hande.ui.theme.HandeLine
import com.seoyoon_family.hande.ui.theme.HandeLineIcon
import com.seoyoon_family.hande.ui.theme.HandeType
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.SeatDot
import com.seoyoon_family.hande.ui.theme.dashedBorder
import com.seoyoon_family.hande.ui.theme.handeClickable

// ---- 면과 색 ----

/** 글이 놓인 면. 안쪽의 글자 · 인용 · 코드 · 표 · 링크 카드 색이 여기서 갈린다. */
internal enum class BubbleTone { AGENT, OTHER, MINE, PLAIN }

/** 말풍선 안의 색 한 벌. [rule] = 구분선과 표의 줄 · [ruleStrong] = 표 머리 아래 선 · [edge] = 안쪽 네모의 테두리(낮불만) · [tile] = 그림을 담는 작은 네모. */
@Immutable
internal data class BubbleInk(
    val text: Color, val soft: Color, val label: Color, val code: Color, val quote: Color, val edge: Color, val rule: Color, val ruleStrong: Color,
    val card: Color, val tile: Color,
)

internal fun HandeColors.ink(tone: BubbleTone): BubbleInk = when (tone) {
    BubbleTone.AGENT, BubbleTone.OTHER -> BubbleInk(
        text = if (tone == BubbleTone.AGENT) text else onYou, soft = text2, label = agentText, code = codeBg,
        // 낮불의 `chipBg` 는 투명이라 인용도 코드와 같은 회색을 쓴다.
        quote = if (tone == BubbleTone.AGENT && !isDay) chipBg else codeBg,
        edge = paneEdge, rule = agentInner, ruleStrong = lineStrong, card = linkBg, tile = surface2,
    )
    // 내 말풍선의 바탕은 테마마다 밝기도 하고 어둡기도 하다. 안쪽 면은 글자색을 옅게 깔아 어느 바탕에서도 갈라진다.
    BubbleTone.MINE, BubbleTone.PLAIN -> {
        val ink = if (tone == BubbleTone.MINE) onMe else text
        BubbleInk(
            text = ink, soft = ink, label = ink, code = ink.copy(alpha = 0.14f), quote = ink.copy(alpha = 0.14f), edge = Color.Transparent,
            rule = ink.copy(alpha = 0.35f), ruleStrong = ink.copy(alpha = 0.35f), card = ink.copy(alpha = 0.12f), tile = ink.copy(alpha = 0.12f),
        )
    }
}

/** 말풍선의 형편: 에이전트 · 다른 사람과 알림 봇 · 내 글 · 보내는 중 · 못 보냄 · 이 기기에서 열 수 없음. */
internal enum class BubbleLook { AGENT, OTHER, MINE, WAITING, FAILED, UNREADABLE }

@Immutable
internal data class BubbleFace(
    val tone: BubbleTone, val fill: Color, val line: Color, val width: Dp, val text: Color, val mine: Boolean = false, val dashed: Boolean = false,
) {
    /** 말한 쪽의 한 모서리만 작다: 남의 글은 이름 아래의 왼쪽 위, 내 글은 오른쪽 아래. */
    val shape: Shape get() = if (mine) MINE_SHAPE else OTHER_SHAPE
}

private val MINE_SHAPE = RoundedCornerShape(20.dp, 20.dp, 6.dp, 20.dp)
private val OTHER_SHAPE = RoundedCornerShape(6.dp, 20.dp, 20.dp, 20.dp)

/**
 * 형편마다의 면과 선. 아직 못 간 글은 흐리게 하지 않고 면을 비운다: 보내는 중 = 실선, 못 보냄 = 위험색 점선, 열 수 없음 = 점선 + 꺼진 글자색.
 * [mine] 은 [BubbleLook.UNREADABLE] 만 본다(내 글도 이 기기에서 못 열 수 있다).
 */
internal fun HandeColors.bubble(look: BubbleLook, mine: Boolean = false): BubbleFace = when (look) {
    BubbleLook.AGENT -> BubbleFace(BubbleTone.AGENT, agentSoft, agentLine, lineWidth, text)
    BubbleLook.OTHER -> BubbleFace(BubbleTone.OTHER, you, youLine, lineWidth, onYou)
    BubbleLook.MINE -> BubbleFace(BubbleTone.MINE, me, meLine, lineWidth, onMe, mine = true)
    BubbleLook.WAITING -> BubbleFace(BubbleTone.PLAIN, Color.Transparent, lineStrong, lineWidth, text, mine = true)
    BubbleLook.FAILED -> BubbleFace(BubbleTone.PLAIN, Color.Transparent, warn, cardLineWidth, text, mine = true, dashed = true)
    BubbleLook.UNREADABLE -> BubbleFace(BubbleTone.PLAIN, Color.Transparent, lineStrong, lineWidth, disabledFg, mine = mine, dashed = true)
}

/** 답을 기다리는 카드: 묻는 쪽의 말풍선 면에 불빛 테두리. [service] = 알림 봇이 확인을 청하는 카드. */
internal fun HandeColors.asking(service: Boolean): BubbleFace =
    bubble(if (service) BubbleLook.OTHER else BubbleLook.AGENT).copy(line = accent, width = cardLineWidth)

internal fun Modifier.bubbleFace(face: BubbleFace): Modifier = clip(face.shape)
    .background(face.fill)
    .then(if (face.dashed) Modifier.dashedBorder(face.width, face.line, face.shape) else Modifier.border(face.width, face.line, face.shape))

// ---- 말풍선 둘레의 글 ----

internal enum class Speaker { PERSON, AGENT, SERVICE }

/** 보낸 이를 읽어 줄 말. 표지의 색과 모양을 못 보는 화면 낭독기에는 에이전트라고 말해 준다. */
internal fun spokenSender(speaker: Speaker, name: String): String = if (speaker == Speaker.AGENT) "$name, ${Strings.agentBadge}" else name

/** 말풍선 위의 보낸 이: 표지(사람 ● · 에이전트 ●, 낮불은 ◆ · 알림 봇은 빈 네모)와 이름. */
@Composable
internal fun SenderLine(speaker: Speaker, name: String) {
    val colors = LocalHandeColors.current
    Row(
        Modifier.padding(horizontal = 4.dp).clearAndSetSemantics { contentDescription = spokenSender(speaker, name) },
        horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        if (speaker == Speaker.SERVICE) {
            Box(Modifier.size(9.dp).border(2.dp, colors.text2, RoundedCornerShape(2.dp)))
        } else {
            SeatDot(agent = speaker == Speaker.AGENT, size = 9.dp)
        }
        Text(
            name, color = if (speaker == Speaker.AGENT) colors.agentText else colors.text2, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold,
        )
    }
}

/** 글의 시각(「오후 3:05」) · 「보내는 중…」. */
@Composable
internal fun BubbleStamp(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier, color = LocalHandeColors.current.text2, fontSize = 13.sp, lineHeight = 17.sp, maxLines = 1, softWrap = false)

/** 날짜가 바뀌는 자리의 줄. 화면 낭독기에서는 머리글이라 날짜 단위로 건너뛸 수 있다. */
@Composable
internal fun DayDivider(text: String, modifier: Modifier = Modifier) {
    val colors = LocalHandeColors.current
    val line = Modifier.height(colors.lineWidth).background(colors.line)
    Row(
        modifier.fillMaxWidth().semantics(mergeDescendants = true) { heading() },
        horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.weight(1f).then(line))
        Text(text, color = colors.text2, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
        Box(Modifier.weight(1f).then(line))
    }
}

/** 글이 하나도 없는 방: 꺼진 큰 둘레와 한마디. 쓸 수 있는 방에서만 인사를 권한다. */
@Composable
internal fun EmptyTimeline(canWrite: Boolean, modifier: Modifier = Modifier) {
    Column(
        modifier.fillMaxWidth().padding(horizontal = 28.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp, Alignment.CenterVertically), horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        BigRingArt(lit = false, size = 148.dp)
        Text(
            if (canWrite) "${Strings.roomEmptyTitle}\n${Strings.roomEmptyBody}" else Strings.roomEmptyTitle,
            color = LocalHandeColors.current.text2, textAlign = TextAlign.Center, style = HandeType.bubble,
        )
    }
}

// ---- 펼치는 줄 · 배치 ----

/** 접었다 펴는 한 줄(「코드 12줄」 · 「자세히」). 누르는 자리는 양옆으로 8 넓되 꺾쇠는 글의 왼쪽 끝에 맞춘다. */
@Composable
internal fun Disclosure(text: String, open: Boolean, onToggle: () -> Unit) {
    val colors = LocalHandeColors.current
    Row(
        Modifier
            .offset(x = (-8).dp)
            .heightIn(min = 44.dp)
            .handeClickable(colors, RoundedCornerShape(Hande.radiusS), onClick = onToggle)
            .semantics {
                val toggle = { onToggle(); true }
                if (open) collapse(action = toggle) else expand(action = toggle)
            }
            .padding(horizontal = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        HandeLineIcon(if (open) HandeLine.DOWN else HandeLine.NEXT, size = 16.dp, color = colors.text2)
        Text(text, color = colors.text2, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold)
    }
}

/**
 * 왼쪽부터 놓고 넘치면 줄을 바꾸는 배치(Compose 의 FlowRow 는 아직 실험 API 라 쓰지 않는다 — 필요한 것은 이것뿐이다).
 * 칸마다 줄 너비까지만 재므로, 줄보다 긴 칸은 제 안에서 말줄임한다.
 */
@Composable
internal fun WrapRow(modifier: Modifier = Modifier, gap: Dp, content: @Composable () -> Unit) {
    Layout(content = content, modifier = modifier) { measurables, constraints ->
        val gapPx = gap.roundToPx()
        val maxWidth = constraints.maxWidth
        val placeables = measurables.map { it.measure(Constraints(maxWidth = maxWidth)) }
        val xs = IntArray(placeables.size)
        val ys = IntArray(placeables.size)
        var x = 0
        var y = 0
        var rowHeight = 0
        var width = 0
        placeables.forEachIndexed { i, placeable ->
            if (x > 0 && x + placeable.width > maxWidth) {
                x = 0
                y += rowHeight + gapPx
                rowHeight = 0
            }
            xs[i] = x
            ys[i] = y
            x += placeable.width + gapPx
            rowHeight = maxOf(rowHeight, placeable.height)
            width = maxOf(width, x - gapPx)
        }
        layout(width.coerceIn(constraints.minWidth, maxWidth), maxOf(y + rowHeight, constraints.minHeight)) {
            placeables.forEachIndexed { i, placeable -> placeable.place(xs[i], ys[i]) }
        }
    }
}

/** 놓인 폭보다 양옆으로 [start] · [end] 만큼 넓게 쓴다: 누르는 면은 넓히고 그 안의 글은 다른 글과 왼쪽 끝을 맞출 때. */
internal fun Modifier.outset(start: Dp = 0.dp, end: Dp = start): Modifier = layout { measurable, constraints ->
    val left = start.roundToPx()
    val spare = left + end.roundToPx()
    val placeable = measurable.measure(constraints.offset(horizontal = spare))
    layout((placeable.width - spare).coerceAtLeast(0), placeable.height) { placeable.place(-left, 0) }
}

/** 대화 칸의 좌우 여백: 폰은 14, 가로 2단([paned])은 웹 PC 의 24. */
internal fun roomSide(paned: Boolean): Dp = if (paned) 24.dp else 14.dp

/** 대화의 폭: 넓은 화면에서도 한 줄이 길어지지 않게 760 까지만 쓰고 가운데에 둔다. 띠와 입력 자리도 같은 폭이다. [margin] = 안쪽 조각이 따로 갖는 좌우 여백. */
internal fun Modifier.readingColumn(margin: Dp = 0.dp): Modifier =
    fillMaxWidth().wrapContentWidth(Alignment.CenterHorizontally).widthIn(max = 760.dp + margin * 2).fillMaxWidth()

/** 내 글이 왼쪽 끝까지 닿지 않게 폭을 줄인다(폰 28, 넓은 화면은 다섯째). 오른쪽으로 붙이는 것은 놓는 쪽이 한다. */
internal fun Modifier.mineWidth(): Modifier = layout { measurable, constraints ->
    val spare = if (constraints.maxWidth > 600.dp.roundToPx()) constraints.maxWidth / 5 else 28.dp.roundToPx()
    val placeable = measurable.measure(constraints.offset(horizontal = -spare))
    layout(placeable.width, placeable.height) { placeable.place(0, 0) }
}
