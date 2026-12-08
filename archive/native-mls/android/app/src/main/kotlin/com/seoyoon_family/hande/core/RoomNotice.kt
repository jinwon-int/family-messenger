// 대화방 머리 아래 안내(#942 2번 · #813 2단계) — 웹 app.js `notice`(어긋남 → warn 안내)와 같은 규칙. android.* 없이 JVM 에서 돈다.
// 어긋남은 코어 `MlsRoom.relayDiverged()` 의 판정 그대로다(영속하지 않음 — 다음 poll 이 다시 판정). 알리기만 한다(정지·복구 없음).
// 웹은 어긋남이 없을 때 같은 자리에 동기화 멈춤(#980 `syncStalled`)을 두지만 Android 에는 아직 멈춤 판정이 없다 — 생기면 어긋남 **뒤**에 둔다.
package com.seoyoon_family.hande.core

import com.seoyoon_family.hande.ui.Strings

object RoomNotice {
    /** [diverged] = 어긋남 사유(`epoch_regressed` · `not_a_member` · `undecryptable_run` …, 모르는 사유도 어긋남) 또는 null(맞음). 보일 글, 없으면 null. */
    fun of(diverged: String?): String? = if (diverged != null) Strings.relayDiverged else null
}
