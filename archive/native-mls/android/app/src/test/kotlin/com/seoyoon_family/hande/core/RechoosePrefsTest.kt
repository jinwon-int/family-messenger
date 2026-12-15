// 등록 전 「이름 다시 입력」(#1031 B)이 남기는 설정 — `Settings.forgetDevice` 의 남길 목록(`RechoosePrefs`). android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals

class RechoosePrefsTest {
    @Test fun keepsServerSessionAndViewSettingsButNotTheNameOrDeviceBoundValues() {
        val all: Map<String, Any?> = mapOf(
            // 남긴다 — 같은 사람·같은 서버
            "relay_url" to "https://relay.example.com", "server_name" to "가족 서버", "access_token_sealed" to "c2VhbGVk",
            "theme" to "day", HardwareKeys.ArrowScrollStep.STORAGE_KEY to "half", "sibling_rescan_off" to true,
            "notifications_asked" to true, "nicknames" to """{"mom":"엄마"}""", "nickname_owners" to """{"bot":"mom"}""",
            // 지운다 — 이름·기기 ID 접미와 기기에 묶인 값
            "actor" to "mother", "device_suffix" to "a1b2c3", "login_state" to "s", "sibling_invites" to "q",
            "welcome_retried" to "w", "sibling_rescan" to "r", "sibling_repair" to "p", "dismissed_candidates" to "d",
            "read_seq:family" to 12L, "room_order" to "[]", "room_order_revision" to 3L, "room_order_pending" to true,
            "push_registered" to "ok|ab|1", "some_future_key" to "x",
            // null 값은 옮기지 않는다
            "server_name_null" to null,
        )
        val kept = RechoosePrefs.kept(all)
        assertEquals(
            setOf("relay_url", "server_name", "access_token_sealed", "theme", HardwareKeys.ArrowScrollStep.STORAGE_KEY,
                  "sibling_rescan_off", "notifications_asked", "nicknames", "nickname_owners"),
            kept.keys,
        )
        assertEquals("https://relay.example.com", kept["relay_url"])
        assertEquals("c2VhbGVk", kept["access_token_sealed"], "the sealed session value is carried over as-is")
        assertEquals(true, kept["sibling_rescan_off"])
    }

    @Test fun nothingToKeepOnAFreshInstall() {
        assertEquals(emptyMap<String, Any>(), RechoosePrefs.kept(mapOf("actor" to "mother", "device_suffix" to "a1b2c3")))
    }
}
