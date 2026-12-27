// 넓은 뒤로가기 판정(오너 2026-12-27) — iOS FamilyMLSCoreTests `BackSwipeTests` 이식(Android 해당분: 시작 자리 · 거리 · 각도 · 옆으로 밀리는 블록).
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class BackSwipeTest {
    private val width = 390.0

    @Test
    fun rightwardSwipeFromTheLeftThreeFifthsGoesBack() {
        assertTrue(BackSwipe.shouldGoBack(5.0, width, 120.0, 4.0), "edge start works too")
        assertTrue(BackSwipe.shouldGoBack(200.0, width, 120.0, 10.0))
        assertTrue(BackSwipe.shouldGoBack(234.0, width, 80.0, 0.0), "exactly 3/5 and exactly the minimum distance")
    }

    @Test
    fun startOutsideTheZoneStays() {
        assertFalse(BackSwipe.shouldGoBack(235.0, width, 150.0, 0.0))
        assertFalse(BackSwipe.shouldGoBack(-1.0, width, 150.0, 0.0))
        assertFalse(BackSwipe.shouldGoBack(0.0, 0.0, 150.0, 0.0), "width not measured yet")
    }

    @Test
    fun shortLeftwardOrDiagonalDragStays() {
        assertFalse(BackSwipe.shouldGoBack(100.0, width, 79.9, 0.0), "short")
        assertFalse(BackSwipe.shouldGoBack(100.0, width, -150.0, 0.0), "leftward is swipe-to-reply")
        assertFalse(BackSwipe.shouldGoBack(100.0, width, 120.0, 80.0), "120 is not > 80 × 1.5")
        assertFalse(BackSwipe.shouldGoBack(100.0, width, 90.0, -300.0), "timeline scroll")
        assertTrue(BackSwipe.shouldGoBack(100.0, width, 121.0, -80.0))
    }

    @Test
    fun dragThatMovesAWideBlockStays() {
        assertFalse(BackSwipe.shouldGoBack(100.0, width, 150.0, 0.0, startedOnSideScroll = true))
        assertTrue(BackSwipe.awayFromLeadingEdge(40.0), "scrolled table — a rightward drag moves it")
        assertFalse(BackSwipe.awayFromLeadingEdge(0.0), "nothing to pull back — the swipe goes back")
        assertFalse(BackSwipe.awayFromLeadingEdge(1.0), "rounding slack")
    }

    /** 한 번의 끌기가 답장과 뒤로가기를 함께 일으키지 않는다. */
    @Test
    fun neverBothReplyAndBack() {
        for (dx in -200..200 step 10) for (dy in -200..200 step 10) {
            assertFalse(BackSwipe.shouldGoBack(50.0, width, dx.toDouble(), dy.toDouble()) && SwipeReply.shouldReply(dx.toDouble(), dy.toDouble()), "$dx,$dy")
        }
    }
}
