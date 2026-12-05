// `PhotoSwipePage` 고정(#960): 사진 보기 좌우로 밀어 이전·다음 — 가로 최소 거리 · 가로 우세 · 방향 · 후보 순서(iOS `PhotoSwipePageTests` 와 같은 표).
// android.* 없이 JVM 에서 돈다(CI `:app:testDebugUnitTest`).
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class PhotoSwipePageTest {
    @Test fun leftSwipeGoesToNext() {
        assertEquals(1, PhotoSwipePage.step(-60f, 0f), "exactly the minimum distance")
        assertEquals(1, PhotoSwipePage.step(-200f, 30f))
    }

    @Test fun rightSwipeGoesToPrevious() {
        assertEquals(-1, PhotoSwipePage.step(60f, 0f), "exactly the minimum distance")
        assertEquals(-1, PhotoSwipePage.step(200f, -30f))
    }

    @Test fun shortSwipeDoesNotPage() {
        assertEquals(0, PhotoSwipePage.step(-59.9f, 0f))
        assertEquals(0, PhotoSwipePage.step(59.9f, 0f))
        assertEquals(0, PhotoSwipePage.step(0f, 0f))
    }

    @Test fun diagonalOrVerticalSwipeDoesNotPage() {
        assertEquals(0, PhotoSwipePage.step(-90f, 200f), "vertical")
        assertEquals(0, PhotoSwipePage.step(90f, -60f), "90 is not > 60 × 1.5")
        assertEquals(0, PhotoSwipePage.step(-90f, 60f), "90 is not > 60 × 1.5, left")
        assertEquals(-1, PhotoSwipePage.step(91f, -60f), "just past the dominance ratio")
        assertEquals(1, PhotoSwipePage.step(-91f, 60f), "just past the dominance ratio, left")
    }

    @Test fun candidatesNextAreNewerAscending() {
        assertEquals(listOf(9L, 12L), PhotoSwipePage.candidates(listOf(3L, 9L, 5L, 12L, 1L), from = 5L, step = 1))
    }

    @Test fun candidatesPreviousAreOlderDescending() {
        assertEquals(listOf(3L, 1L), PhotoSwipePage.candidates(listOf(3L, 9L, 5L, 12L, 1L), from = 5L, step = -1))
    }

    @Test fun candidatesAtEdgesAreEmpty() {
        assertEquals(emptyList(), PhotoSwipePage.candidates(listOf(3L, 5L, 9L), from = 9L, step = 1), "newest — nothing after")
        assertEquals(emptyList(), PhotoSwipePage.candidates(listOf(3L, 5L, 9L), from = 3L, step = -1), "oldest — nothing before")
        assertEquals(emptyList(), PhotoSwipePage.candidates(emptyList(), from = 3L, step = 1))
    }

    @Test fun candidatesWhenCurrentIsNotListedOrDuplicated() {
        assertEquals(listOf(8L), PhotoSwipePage.candidates(listOf(2L, 8L, 8L, 4L), from = 5L, step = 1))
        assertEquals(listOf(4L, 2L), PhotoSwipePage.candidates(listOf(2L, 8L, 8L, 4L), from = 5L, step = -1))
    }

    /** 끝에서 끌기(오너 2026-12-05 2차): 고무줄 — 같은 방향, 손가락보다 덜, 멀리 끌수록 더 무겁게, 화면 너비를 넘지 않게(iOS 와 같은 표). */
    @Test fun edgeOffsetFollowsLessThanFinger() {
        val width = 1080f
        assertEquals(0f, PhotoSwipePage.edgeOffset(0f, width))
        assertEquals(0f, PhotoSwipePage.edgeOffset(100f, 0f), "no width yet — do not move")
        assertEquals(width * 0.55f / 1.55f, PhotoSwipePage.edgeOffset(width, width), 0.01f, "a full screen of drag ≈ 0.35 screen")
        assertEquals(-width * 0.55f / 1.55f, PhotoSwipePage.edgeOffset(-width, width), 0.01f, "mirrored to the left")
        var previous = 0f
        for (i in 1..5000) {
            val dx = i.toFloat()
            val pulled = PhotoSwipePage.edgeOffset(dx, width)
            assertTrue(pulled > previous, "keeps moving the same way, dx=$dx")
            assertTrue(pulled <= dx * PhotoSwipePage.EDGE_RESISTANCE + 1e-3f, "never more than resistance × finger, dx=$dx")
            assertTrue(pulled < width, "never past one screen, dx=$dx")
            assertEquals(-pulled, PhotoSwipePage.edgeOffset(-dx, width))
            previous = pulled
        }
    }

    @Test fun candidatesForNoStepAreEmpty() {
        assertEquals(emptyList(), PhotoSwipePage.candidates(listOf(1L, 2L, 3L), from = 2L, step = 0))
        assertEquals(emptyList(), PhotoSwipePage.candidates(listOf(1L, 2L, 3L), from = 2L, step = 2))
    }
}
