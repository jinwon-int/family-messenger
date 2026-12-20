// 방 목록 미리보기 자리(RoomListSlot) — 우선순위와 에이전트 색(#1137: 작업 중 · 대기 중이면 내용이 없어도 파랑, iOS 와 같게).
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class RoomListSlotTest {
    private fun kind(working: String?, halted: Boolean = false, joined: Boolean = true, ask: String? = null) =
        RoomListSlot.kind(halted = halted, joined = joined, working = working, answer = null, ask = ask)

    @Test fun workingWithoutDetailIsStillAgentTinted() {
        val k = kind("⏳ Working — 10s")
        assertEquals(RoomListSlot.Kind.WORKING, k)
        assertEquals("", RoomListSlot.detail("⏳ Working — 10s"), "내용 없음 — 화면은 평소 미리보기를 둔다")
        assertTrue(RoomListSlot.agentTinted(k), "내용이 없어도 미리보기 줄은 파랑(iOS previewText)")
    }

    @Test fun workingWithDetailIsAgentTinted() {
        val k = kind("⏳ Working — 10s | Bash: ls")
        assertEquals(RoomListSlot.Kind.WORKING, k)
        assertEquals("Bash: ls", RoomListSlot.detail("⏳ Working — 10s | Bash: ls"))
        assertTrue(RoomListSlot.agentTinted(k))
    }

    @Test fun waitingIsAgentTinted() {
        val k = kind("⏳ Waiting for results · PR #963 CI")
        assertEquals(RoomListSlot.Kind.WAITING, k)
        assertTrue(RoomListSlot.agentTinted(k))
    }

    @Test fun otherSlotsAreNotAgentTinted() {
        assertEquals(RoomListSlot.Kind.PREVIEW, kind(null))
        assertFalse(RoomListSlot.agentTinted(RoomListSlot.Kind.PREVIEW))
        assertFalse(RoomListSlot.agentTinted(kind("⏳ Working — 10s", ask = "이름?")), "답변 필요가 앞선다")
        assertFalse(RoomListSlot.agentTinted(kind("⏳ Working — 10s", halted = true)))
        assertFalse(RoomListSlot.agentTinted(kind("⏳ Working — 10s", joined = false)))
    }
}
