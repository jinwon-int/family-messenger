// 이어 쓴 글 규칙 고정(#1174) — iOS `MessageRunsTests` 와 같은 사례 · 같은 답(기준 1792306680 초 = 2026-10-18 15:58 KST).
package com.seoyoon_family.hande.core

import java.time.ZoneId
import kotlin.test.Test
import kotlin.test.assertEquals

class MessageRunsTest {
    private val seoul = ZoneId.of("Asia/Seoul")
    private val base = 1_792_306_680_000L

    private fun row(seconds: Long, sender: String, mine: Boolean = false, card: Boolean = false, ends: Boolean = false) =
        MessageRuns.Row(at = base + seconds * 1000, mine = mine, sender = sender, card = card, ends = ends)

    private fun followUps(vararg rows: MessageRuns.Row) = MessageRuns.followUps(rows.toList(), seoul)

    @Test fun samePersonWithinTenMinutesContinues() {
        // 딱 10분(600초)은 잇고, 앞 글에서 10분 1초 뒤(1201초)는 잇지 않는다.
        assertEquals(setOf(1), followUps(row(0, "엄마"), row(600, "엄마"), row(1201, "엄마")))
        assertEquals(emptySet(), followUps())
    }

    @Test fun someoneElseInBetweenStartsAgain() {
        assertEquals(emptySet(), followUps(row(0, "엄마"), row(10, "아빠"), row(20, "엄마"), row(30, "", mine = true)))
    }

    @Test fun twoDevicesOfOnePersonAreOneRun() {
        // 내 글은 기기 이름을 보지 않고, 남의 글은 보이는 이름으로 묶는다.
        assertEquals(
            setOf(1, 3),
            followUps(row(0, "내 폰", mine = true), row(5, "내 노트북", mine = true), row(10, "엄마"), row(15, "엄마")),
        )
    }

    @Test fun midnightBreaksTheRun() {
        // 23:59 와 00:01 — 2분 사이지만 날짜 줄이 들어간다.
        assertEquals(emptySet(), followUps(row(8 * 3600 + 60, "엄마"), row(8 * 3600 + 180, "엄마")))
        assertEquals(setOf(1), followUps(row(8 * 3600 + 180, "엄마"), row(8 * 3600 + 300, "엄마")))
    }

    @Test fun cardsStandAloneAndALineBelowEndsTheRun() {
        val four = (0L..3L).map { row(it, "하람") }
        assertEquals(setOf(1, 2, 3), MessageRuns.followUps(four, seoul))
        assertEquals(setOf(3), MessageRuns.followUps(four.mapIndexed { i, r -> r.copy(card = i == 1) }, seoul), "카드는 앞뒤와 잇지 않는다")
        val mine = (0L..2L).map { row(it, "", mine = true) }
        assertEquals(setOf(1), MessageRuns.followUps(mine.mapIndexed { i, r -> r.copy(ends = i == 1) }, seoul), "아래에 줄이 붙는 글은 앞 글에는 붙고 다음 글은 떼어 놓는다")
    }

    @Test fun unknownOrBackwardTimesDoNotContinue() {
        assertEquals(emptySet(), followUps(row(60, "엄마"), row(0, "엄마")))
        assertEquals(emptySet(), followUps(row(0, "엄마"), row(1, "엄마").copy(at = null), row(2, "엄마")))
    }
}
