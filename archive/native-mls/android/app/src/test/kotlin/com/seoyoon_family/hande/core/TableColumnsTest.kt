// 표 칸 폭 규칙 고정(#1174) — iOS `TableColumnsTests` 와 같은 사례 · 같은 답.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class TableColumnsTest {
    private fun widths(available: Double, vararg ideal: Double) = TableColumns.widths(ideal.toList(), available)

    private fun check(expected: List<Double>, actual: List<Double>) {
        assertEquals(expected.size, actual.size)
        expected.zip(actual).forEach { (e, a) -> assertEquals(e, a, 0.001, "$expected != $actual") }
    }

    @Test fun spareRoomIsSharedInProportion() {
        check(listOf(100.0, 300.0), widths(400.0, 50.0, 150.0))
        check(listOf(100.0, 100.0), widths(200.0, 100.0, 100.0))
        check(listOf(320.0), widths(320.0, 80.0))
    }

    @Test fun narrowColumnsKeepTheirWidthWhenItOverflows() {
        check(listOf(40.0, 60.0, 240.0), widths(340.0, 40.0, 60.0, 400.0))
        check(listOf(150.0, 150.0, 40.0), widths(340.0, 300.0, 500.0, 40.0))
        check(listOf(20.0, 130.0, 180.0), widths(330.0, 20.0, 130.0, 400.0))
        check(listOf(100.0, 115.0, 115.0), widths(330.0, 100.0, 130.0, 400.0))
    }

    @Test fun emptyAndZeroAreSafe() {
        assertEquals(emptyList(), TableColumns.widths(emptyList(), 300.0))
        check(listOf(150.0, 150.0), widths(300.0, 0.0, 0.0))
        check(listOf(0.0, 0.0), widths(0.0, 40.0, 50.0))
    }

    @Test fun theSumIsAlwaysTheRoom() {
        for (available in 100..900 step 37) {
            for (ideal in listOf(doubleArrayOf(12.0), doubleArrayOf(40.0, 300.0), doubleArrayOf(500.0, 60.0, 61.0), doubleArrayOf(90.0, 91.0, 92.0, 4000.0))) {
                val got = widths(available.toDouble(), *ideal)
                assertEquals(available.toDouble(), got.sum(), 0.001, "$available ${ideal.toList()} -> $got")
                assertTrue(got.all { it > 0 }, "$got")
            }
        }
    }

    @Test fun fiveColumnsScroll() {
        assertFalse(TableColumns.scrolls(4))
        assertTrue(TableColumns.scrolls(5))
    }
}
