// 화면 테마 모드(테마 리디자인 5차 2026-12-16, docs/design/hande-tokens.json v2): 밤(기본·고정 — 시스템 라이트 모드를 따르지 않는다) ·
// 낮불(e-ink · 강한 햇빛) · 볕(밝은 곳 일반) · 시스템(기기가 다크면 밤, 아니면 볕). office 는 웹 전용이라 앱에는 없다.
// Compose 의존 없음 — `Settings.theme` 의 키 ↔ enum 변환만. JVM 테스트 `HandeThemeModeTest`.
package com.seoyoon_family.hande.core

enum class HandeThemeMode(val key: String) {
    NIGHT("night"),
    DAY("day"),
    SUN("sun"),
    AUTO("auto");

    /** 실제로 그릴 모드 — 시스템 따라가기는 기기가 다크면 밤, 아니면 볕(낮불은 e-ink 전용이라 고를 때만). */
    fun resolved(systemDark: Boolean): HandeThemeMode = if (this == AUTO) (if (systemDark) NIGHT else SUN) else this

    companion object {
        /** 저장된 키 → 모드. 없거나 모르는 값은 밤(기본). */
        fun fromKey(key: String?): HandeThemeMode {
            val k = key?.trim()?.lowercase() ?: return NIGHT
            return entries.firstOrNull { it.key == k } ?: NIGHT
        }
    }
}
