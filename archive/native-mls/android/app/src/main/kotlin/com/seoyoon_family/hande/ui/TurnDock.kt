// 입력줄 위의 도크(「A 둘레」, #1174): 답을 기다리는 카드가 대화 칸에 보이지 않을 때만 그 질문을 한 줄로 부르고 「질문으로 가기」를 둔다.
// 카드가 보이는지([TurnCardsInView])도 여기서 본다. 웹 `styles.css .turn-dock` · iOS `TurnDock.swift` 와 같은 모양이다.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeButton
import com.seoyoon_family.hande.ui.theme.LocalHandeColors

/** 도크 한 줄: 질문 글의 자리(「질문으로 가기」) · 질문 · 관리번호(열린 차례가 여럿일 때만 — 하나뿐이면 부를 이름이 필요 없다) · 7일 넘게 열린 질문인가. */
internal data class TurnDockRow(val index: Int, val question: String, val number: Long?, val stale: Boolean)

/** 오래된 것부터 이만큼만 줄로 보이고 나머지는 「외 N건」(§11 — 알림이 몰린 방에서 도크가 대화를 덮지 않게). */
private const val DOCK_ROWS = 3

/** [rows] = 화면 밖에 있는 열린 차례들, 오래된 것 먼저. */
@Composable
internal fun TurnDock(rows: List<TurnDockRow>, onJump: (Int) -> Unit) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radiusM)
    val box = Modifier
        .padding(start = 10.dp, top = 10.dp, end = 10.dp)
        .fillMaxWidth()
        .background(colors.surface, shape)
        .border(if (colors.isDay) colors.cardLineWidth else colors.lineWidth, colors.accent, shape)
    if (bigText()) {
        Column(box.padding(start = 14.dp, top = 12.dp, end = 14.dp, bottom = 14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            TurnPill()
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                for (row in rows.take(DOCK_ROWS)) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        DockMarks(row, stacked = false)
                        DockQuestion(row.question, lines = 2)
                        DockJump(Modifier.fillMaxWidth()) { onJump(row.index) }
                    }
                }
                DockMore(rows.size - DOCK_ROWS)
            }
        }
    } else {
        val several = rows.size > 1
        Row(box.padding(start = 14.dp, top = 6.dp, end = 6.dp, bottom = 6.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.padding(top = 10.dp)) { TurnPill() }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                for (row in rows.take(DOCK_ROWS)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                        DockMarks(row, stacked = several)
                        DockQuestion(row.question, lines = if (several) 2 else 1, Modifier.weight(1f))
                        DockJump { onJump(row.index) }
                    }
                }
                DockMore(rows.size - DOCK_ROWS)
            }
        }
    }
}

@Composable
private fun DockMore(count: Int) {
    if (count > 0) Text(Strings.choiceDockMore(count), color = LocalHandeColors.current.text2, fontSize = 13.sp, lineHeight = 18.sp)
}

@Composable
private fun DockQuestion(text: String, lines: Int, modifier: Modifier = Modifier) =
    Text(text, modifier, color = LocalHandeColors.current.text, fontSize = 15.sp, lineHeight = 20.sp, maxLines = lines, overflow = TextOverflow.Ellipsis)

@Composable
private fun DockJump(modifier: Modifier = Modifier, onClick: () -> Unit) =
    HandeButton(Strings.choiceDockJump, modifier, radius = Hande.radiusS, insetX = 14.dp, onClick = onClick)

/** 번호와 「오래됨」. 줄이 여럿이면 위아래로 모아([stacked]) 질문 글의 폭을 남긴다. */
@Composable
private fun DockMarks(row: TurnDockRow, stacked: Boolean) {
    if (row.number == null && !row.stale) return
    val colors = LocalHandeColors.current
    val marks: @Composable () -> Unit = {
        if (row.number != null) {
            Text(
                Strings.questionNumber(row.number), color = colors.text2, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold, maxLines = 1,
                softWrap = false, style = Figures,
            )
        }
        if (row.stale) {
            Text(
                Strings.turnStale, Modifier.border(colors.lineWidth, colors.lineStrong, CircleShape).padding(horizontal = 7.dp, vertical = 1.dp),
                color = colors.text2, fontSize = 13.sp, lineHeight = 18.sp, maxLines = 1, softWrap = false,
            )
        }
    }
    if (stacked) {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) { marks() }
    } else {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) { marks() }
    }
}

// ---- 카드가 보이는가 ----

/**
 * 답을 기다리는 카드 가운데 지금 대화 칸에 보이는 것(글 seq). 글이 아니라 카드의 자리로 본다 — 긴 보고서 아래의 카드는 그 글이 보여도 화면 밖일 수 있다.
 * 위아래 끝의 8 은 보이지 않는 것으로 친다(웹 `syncTurnDock` · iOS `TurnCardSpan`).
 */
@Stable
internal class TurnCardsInView {
    private var list: LayoutCoordinates? = null
    private val seen = mutableStateMapOf<Long, Unit>()

    operator fun contains(seq: Long): Boolean = seen.containsKey(seq)

    fun listPlaced(at: LayoutCoordinates) {
        list = at
    }

    fun cardPlaced(seq: Long, at: LayoutCoordinates, margin: Float) {
        val frame = list?.takeIf { it.isAttached && at.isAttached } ?: return
        val top = frame.localPositionOf(at, Offset.Zero).y
        val shown = top + at.size.height > margin && top < frame.size.height - margin
        if (!shown) seen.remove(seq) else if (seq !in this) seen[seq] = Unit
    }

    fun gone(seq: Long) {
        seen.remove(seq)
    }
}

/** 카드의 자리를 [cards] 에 적어 둔다. 줄이 대화 칸을 벗어나 그려지지 않거나 카드가 닫히면 지운다. */
@Composable
internal fun Modifier.trackTurnCard(cards: TurnCardsInView, seq: Long): Modifier {
    val margin = with(LocalDensity.current) { 8.dp.toPx() }
    DisposableEffect(cards, seq) { onDispose { cards.gone(seq) } }
    return onGloballyPositioned { cards.cardPlaced(seq, it, margin) }
}
