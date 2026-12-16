// 테마 키 ↔ 모드 변환 고정(한데 디자인 1차): 없거나 모르는 값은 밤(기본·고정). android.*·Compose 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals

class HandeThemeModeTest {
    @Test fun nightIsTheDefault() {
        assertEquals(HandeThemeMode.NIGHT, HandeThemeMode.fromKey(null))
        assertEquals(HandeThemeMode.NIGHT, HandeThemeMode.fromKey(""))
        assertEquals(HandeThemeMode.NIGHT, HandeThemeMode.fromKey("night"))
        assertEquals(HandeThemeMode.NIGHT, HandeThemeMode.fromKey("garbage"))
    }

    @Test fun dayKeyRoundTrips() {
        assertEquals(HandeThemeMode.DAY, HandeThemeMode.fromKey("day"))
        assertEquals(HandeThemeMode.DAY, HandeThemeMode.fromKey(" Day "), "공백·대소문자는 너그럽게")
        for (mode in HandeThemeMode.entries) assertEquals(mode, HandeThemeMode.fromKey(mode.key))
    }

    /** 테마 리디자인 5차(2026-12-16): 볕 · 시스템 — 저장 키는 웹 `hande:theme` 과 같은 이름, office 는 웹 전용이라 밤으로. */
    @Test fun sunAndSystemFollow() {
        assertEquals(listOf("night", "day", "sun", "auto"), HandeThemeMode.entries.map { it.key }, "설정 목록 순서: 밤 · 낮불 · 볕 · 시스템")
        assertEquals(HandeThemeMode.SUN, HandeThemeMode.fromKey("sun"))
        assertEquals(HandeThemeMode.AUTO, HandeThemeMode.fromKey("auto"))
        assertEquals(HandeThemeMode.NIGHT, HandeThemeMode.fromKey("office"))
        assertEquals(HandeThemeMode.NIGHT, HandeThemeMode.AUTO.resolved(systemDark = true))
        assertEquals(HandeThemeMode.SUN, HandeThemeMode.AUTO.resolved(systemDark = false), "시스템 라이트 = 볕(낮불은 e-ink 전용)")
        assertEquals(HandeThemeMode.DAY, HandeThemeMode.DAY.resolved(systemDark = true))
        assertEquals(HandeThemeMode.NIGHT, HandeThemeMode.NIGHT.resolved(systemDark = false), "밤은 시스템 라이트를 따르지 않는다")
    }
}
