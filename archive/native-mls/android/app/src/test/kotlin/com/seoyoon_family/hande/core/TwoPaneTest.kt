// 가로 화면 2단 판단(오너 요청 2026-12-04). android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class TwoPaneTest {
    @Test fun landscapePhoneIsTwoPane() {
        // 보통 폰 가로(약 800~915dp)는 2단.
        assertTrue(TwoPane.enabled(landscape = true, screenWidthDp = 800))
        assertTrue(TwoPane.enabled(landscape = true, screenWidthDp = TwoPane.MIN_WIDTH_DP))
    }

    @Test fun portraitStaysSinglePaneEvenWhenWide() {
        assertFalse(TwoPane.enabled(landscape = false, screenWidthDp = 411))
        assertFalse(TwoPane.enabled(landscape = false, screenWidthDp = 800))
    }

    @Test fun narrowLandscapeStaysSinglePane() {
        assertFalse(TwoPane.enabled(landscape = true, screenWidthDp = TwoPane.MIN_WIDTH_DP - 1))
    }

    @Test fun listWidthFollowsTheScreenWithinBounds() {
        assertEquals(304, TwoPane.listWidthDp(800))
        assertEquals(TwoPane.LIST_MIN_DP, TwoPane.listWidthDp(560))
        assertEquals(TwoPane.LIST_MAX_DP, TwoPane.listWidthDp(1280))
    }

    @Test fun conversationPaneKeepsMostOfTheWidth() {
        for (w in listOf(560, 640, 800, 915, 1280)) {
            assertTrue(w - TwoPane.listWidthDp(w) >= w / 2, "width $w")
        }
    }
}
