// 말풍선 시각 · 날짜 구분선 규칙 고정(#1128) — iOS `TimelineStampsTests`(#405)와 같은 답. android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class TimelineStampsTest {
    private val seoul = ZoneId.of("Asia/Seoul")
    private var nextSeq = 1L

    private fun at(y: Int, mo: Int, d: Int, h: Int, mi: Int, s: Int = 0): Long =
        LocalDateTime.of(y, mo, d, h, mi, s).atZone(seoul).toInstant().toEpochMilli()

    private fun msg(sender: String, time: Long?): MessageUi =
        MessageUi(seq = nextSeq++, sender = sender, text = "글", mine = false, receivedAtMs = time)

    // iOS `TimelineStampsTests.testTimeOnLastOfSameSenderSameMinuteRun` 과 같은 사례 · 같은 답(기준 2026-10-18 15:58:00 KST = 1792306680 초).
    @Test fun sameAnswersAsIos() {
        val base = 1_792_306_680_000L
        assertEquals(at(2026, 10, 18, 15, 58), base)
        val s = TimelineStamps.compute(
            listOf(msg("me", base), msg("me", base + 20_000), msg("bot", base + 30_000), msg("bot", base + 70_000), msg("me", base + 75_000)),
            seoul,
        )
        assertEquals(listOf(false, true, true, true, true), s.map { it.showTime })
        // testDayDividerOnFirstRowAndWhenTheDateChanges: 첫 행 · 다음날 00:01 KST 행 위에만.
        val d = TimelineStamps.compute(listOf(msg("me", base), msg("me", base + 60_000), msg("me", base + (8 * 3600 + 3 * 60) * 1000L)), seoul)
        assertEquals(listOf(LocalDate.of(2026, 10, 18), null, LocalDate.of(2026, 10, 19)), d.map { it.day })
    }

    @Test fun emptyIsEmpty() {
        assertEquals(emptyList(), TimelineStamps.compute(emptyList(), seoul))
    }

    @Test fun singleRowHasTimeAndDivider() {
        val s = TimelineStamps.compute(listOf(msg("a", at(2026, 12, 18, 15, 5))), seoul)
        assertEquals(listOf(TimelineStamps.Stamp(showTime = true, day = LocalDate.of(2026, 12, 18))), s)
    }

    @Test fun sameDeviceSameMinuteShowsTimeOnlyOnLast() {
        val s = TimelineStamps.compute(
            listOf(msg("a", at(2026, 12, 18, 15, 5, 1)), msg("a", at(2026, 12, 18, 15, 5, 30)), msg("a", at(2026, 12, 18, 15, 5, 59))),
            seoul,
        )
        assertEquals(listOf(false, false, true), s.map { it.showTime })
        assertEquals(listOf(LocalDate.of(2026, 12, 18), null, null), s.map { it.day }, "구분선은 첫 글 위에만")
    }

    @Test fun minuteIsCalendarMinuteNotSixtySeconds() {
        // 15:05:59 와 15:06:00 은 1초 차이지만 다른 분 — 둘 다 시각을 보인다(iOS `toGranularity: .minute`).
        val s = TimelineStamps.compute(listOf(msg("a", at(2026, 12, 18, 15, 5, 59)), msg("a", at(2026, 12, 18, 15, 6, 0))), seoul)
        assertEquals(listOf(true, true), s.map { it.showTime })
    }

    @Test fun otherDeviceBreaksTheGroup() {
        val t = at(2026, 12, 18, 15, 5)
        val s = TimelineStamps.compute(listOf(msg("a", t), msg("b", t), msg("a", t)), seoul)
        assertEquals(listOf(true, true, true), s.map { it.showTime })
    }

    @Test fun dividerWhenTheDateChanges() {
        val s = TimelineStamps.compute(
            listOf(msg("a", at(2026, 12, 17, 23, 59)), msg("a", at(2026, 12, 18, 0, 0)), msg("b", at(2026, 12, 18, 9, 0))),
            seoul,
        )
        assertEquals(listOf(LocalDate.of(2026, 12, 17), LocalDate.of(2026, 12, 18), null), s.map { it.day })
        assertEquals(listOf(true, true, true), s.map { it.showTime }, "자정을 넘으면 같은 기기라도 다른 분")
    }

    @Test fun dateFollowsTheGivenZone() {
        // 같은 순간이 UTC 로는 12-17, 서울로는 12-18.
        val t = at(2026, 12, 18, 3, 0)
        assertEquals(LocalDate.of(2026, 12, 18), TimelineStamps.compute(listOf(msg("a", t)), seoul).single().day)
        assertEquals(LocalDate.of(2026, 12, 17), TimelineStamps.compute(listOf(msg("a", t)), ZoneId.of("UTC")).single().day)
    }

    @Test fun unknownTimeHasNothingAndDoesNotRepeatTheDivider() {
        val s = TimelineStamps.compute(
            listOf(msg("a", at(2026, 12, 18, 15, 5)), msg("a", null), msg("a", at(2026, 12, 18, 15, 5)), msg("a", at(2026, 12, 19, 8, 0))),
            seoul,
        )
        assertEquals(TimelineStamps.Stamp(showTime = false, day = null), s[1], "시각을 모르는 글은 시각도 구분선도 없다")
        assertTrue(s[0].showTime, "다음 글이 시각을 모르면 묶음이 끊긴다")
        assertNull(s[2].day, "모르는 글을 사이에 둬도 같은 날이면 구분선을 다시 두지 않는다")
        assertEquals(LocalDate.of(2026, 12, 19), s[3].day)
    }

    @Test fun firstKnownRowAfterUnknownGetsTheDivider() {
        val s = TimelineStamps.compute(listOf(msg("a", null), msg("a", at(2026, 12, 18, 15, 5))), seoul)
        assertNull(s[0].day)
        assertEquals(LocalDate.of(2026, 12, 18), s[1].day)
    }

    @Test fun sameGroupNeedsBothTimes() {
        assertFalse(TimelineStamps.sameGroup(msg("a", null), msg("a", null), seoul))
        assertTrue(TimelineStamps.sameGroup(msg("a", at(2026, 12, 18, 15, 5, 0)), msg("a", at(2026, 12, 18, 15, 5, 59)), seoul))
    }
}
