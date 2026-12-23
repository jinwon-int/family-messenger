// 방 목록 미리보기 자리(RoomListSlot) — 우선순위와 하고 있는 일의 내용.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals

class RoomListSlotTest {
    private fun kind(working: String?, halted: Boolean = false, joined: Boolean = true, ask: String? = null) =
        RoomListSlot.kind(halted = halted, joined = joined, working = working, answer = null, ask = ask)

    @Test fun workingAndWaitingCarryTheirDetail() {
        assertEquals(RoomListSlot.Kind.WORKING, kind("⏳ Working — 10s | Bash: ls"))
        assertEquals("Bash: ls", RoomListSlot.detail("⏳ Working — 10s | Bash: ls"))
        assertEquals(RoomListSlot.Kind.WORKING, kind("⏳ Working — 10s"))
        assertEquals("", RoomListSlot.detail("⏳ Working — 10s"), "내용 없음 — 화면은 마지막 글을 둔다")
        assertEquals(RoomListSlot.Kind.WAITING, kind("⏳ Waiting for results · PR #963 CI"))
        assertEquals("PR #963 CI", RoomListSlot.detail("⏳ Waiting for results · PR #963 CI"))
    }

    @Test fun haltedAndPendingAndAnswerComeFirst() {
        assertEquals(RoomListSlot.Kind.PREVIEW, kind(null))
        assertEquals(RoomListSlot.Kind.ANSWER, kind("⏳ Working — 10s", ask = "이름?"))
        assertEquals(RoomListSlot.Kind.HALTED, kind("⏳ Working — 10s", halted = true, ask = "이름?"))
        assertEquals(RoomListSlot.Kind.NOT_JOINED, kind("⏳ Working — 10s", joined = false, ask = "이름?"))
    }
}
