// 등록 전 「이름 다시 입력」(#1031 B)이 SharedPreferences 에서 **남길** 값 — 순수(android.* 없음) → JVM 테스트(`RechoosePrefsTest`).
// `Settings.forgetDevice` 가 이 목록만 남기고 나머지(이름·기기 ID 접미·대기열·읽음 위치·방 순서·푸시 등록 기록 등 기기에 묶인 값)를 지운다.
// 남길 목록을 적는 방식이라 나중에 생기는 기기별 키는 기본으로 지워진다 — 새 키가 「같은 사람·같은 서버」 값이면 여기에 더한다.
package com.seoyoon_family.hande.core

object RechoosePrefs {
    /**
     * 서버(`relay_url`·`server_name`) · 봉인된 세션 값(`access_token_sealed` — Keystore 키는 허브가 남긴다) · 보기 설정(테마·↑/↓ 키 이동·
     * 「빠진 방 다시 찾기」 끄기) · 알림 권한을 물었음 · 릴레이 공통 닉네임 표·봇 주인 표.
     */
    val KEEP: Set<String> = setOf(
        "relay_url", "server_name", "access_token_sealed", "theme", HardwareKeys.ArrowScrollStep.STORAGE_KEY,
        "sibling_rescan_off", "notifications_asked", "nicknames", "nickname_owners",
    )

    /** `prefs.all` 에서 남길 값만(null 값은 뺀다). */
    fun kept(all: Map<String, *>): Map<String, Any> =
        all.filterKeys { it in KEEP }.mapNotNull { (k, v) -> v?.let { k to it } }.toMap()
}
