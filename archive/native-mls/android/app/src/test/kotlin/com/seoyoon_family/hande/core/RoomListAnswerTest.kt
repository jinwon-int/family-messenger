// #870(AGENT-CHOICES-V1 §7) 방 목록 「답변 필요」 — 웹 roomAnswerNeeded · iOS AgentChoices.roomAnswer 와 같은 공유 벡터 `roomList`.
// §7.1(#954) 직접 답변 — 웹 roomAskNeeded 와 같은 공유 벡터 `roomListAsk`(`AgentChoices.roomAsk`).
package com.seoyoon_family.hande.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.test.fail

class RoomListAnswerTest {
    private val fixture: Map<*, *> by lazy {
        var dir: File? = File(".").absoluteFile
        while (dir != null) {
            val f = File(dir, "archive/native-mls/tests/fixtures/agent-choices-vectors.json")
            if (f.isFile) return@lazy MiniJson(f.readText(Charsets.UTF_8)).parse() as Map<*, *>
            dir = dir.parentFile
        }
        fail("agent-choices-vectors.json not found above ${File(".").absolutePath}")
    }

    /**
     * 웹 벡터 entry({kind, body, isAgent, isService, isMe}) → MessageUi. Android 타임라인(`messages`)은 저장된 글·첨부만이라
     * 시스템 줄(`kind: system`)은 애초에 없다 → 건너뛴다(규격 §2 「저장된 메시지」와 같은 뜻).
     */
    private fun toMessages(entries: List<*>): List<MessageUi> = entries.mapIndexedNotNull { i, raw ->
        raw as Map<*, *>
        val kind = raw["kind"] as String
        if (kind == "system") return@mapIndexedNotNull null
        val mine = raw["isMe"] == true
        val sender = when {
            mine -> "owner-iphone-27a879"
            raw["isAgent"] == true -> "bot-gongmyoung"
            raw["isService"] == true -> "fleet-bot"
            else -> "jungin-iphone-1b89e3"
        }
        MessageUi(seq = i + 1L, sender = sender, text = raw["body"] as String, mine = mine, attachment = kind == "attachment")
    }

    @Test fun roomListVectors() {
        val cases = fixture["roomList"] as List<*>
        assertTrue(cases.size >= 12, "roomList vectors loaded")
        for (c in cases) {
            c as Map<*, *>
            val name = c["name"] as String
            val got = AgentChoices.roomAnswer(toMessages(c["entries"] as List<*>))
            val expected = c["expected"] as Map<*, *>?
            if (expected == null) {
                assertNull(got, "[$name]")
                continue
            }
            val mode = if (expected["mode"] == "one") AgentChoices.Mode.ONE else AgentChoices.Mode.MANY
            val want = AgentChoices.RoomAnswer(mode, (expected["count"] as Long).toInt(), (expected["number"] as Long).toInt(), expected["label"] as String)
            assertEquals(want, got, "[$name]")
        }
    }

    /** §7.1(#954): 직접 답변 — 웹 roomAskNeeded 와 같은 공유 벡터 `roomListAsk`. 시스템 줄 entry 는 `roomList` 와 같이 [toMessages] 가 건너뛴다. */
    @Test fun roomListAskVectors() {
        val cases = fixture["roomListAsk"] as List<*>
        assertTrue(cases.size >= 18, "roomListAsk vectors loaded")
        for (c in cases) {
            c as Map<*, *>
            val name = c["name"] as String
            val got = AgentChoices.roomAsk(toMessages(c["entries"] as List<*>))
            val expected = c["expected"] as Map<*, *>?
            assertEquals(expected?.get("ask") as String?, got, "[$name]")
        }
    }

    private val answer = AgentChoices.RoomAnswer(AgentChoices.Mode.ONE, 3, 1, "(권장) A안")

    @Test fun answerComesBeforeWaitingLine() {
        assertEquals(RoomListSlot.Kind.ANSWER, RoomListSlot.kind(halted = false, joined = true, working = "⏳ 대기 중 · PR CI", answer = answer))
        assertEquals(RoomListSlot.Kind.WORKING, RoomListSlot.kind(halted = false, joined = true, working = "⏳ Working — 10s", answer = null))
        assertEquals(RoomListSlot.Kind.PREVIEW, RoomListSlot.kind(halted = false, joined = true, working = null, answer = null))
        // §7.1: 직접 답변도 같은 자리(Working/대기 줄보다 먼저).
        assertEquals(RoomListSlot.Kind.ANSWER, RoomListSlot.kind(halted = false, joined = true, working = "⏳ 대기 중", answer = null, ask = "서버 주소?"))
    }

    @Test fun haltedAndNotJoinedWin() {
        assertEquals(RoomListSlot.Kind.HALTED, RoomListSlot.kind(halted = true, joined = true, working = "⏳", answer = answer))
        assertEquals(RoomListSlot.Kind.NOT_JOINED, RoomListSlot.kind(halted = false, joined = false, working = "⏳", answer = answer))
        assertEquals(RoomListSlot.Kind.HALTED, RoomListSlot.kind(halted = true, joined = true, working = null, answer = null, ask = "서버 주소?"))
        assertEquals(RoomListSlot.Kind.NOT_JOINED, RoomListSlot.kind(halted = false, joined = false, working = null, answer = null, ask = "서버 주소?"))
    }

    /** §7.1: 열린 카드가 먼저다 — 카드와 직접 답변이 한 글에 있으면 목록은 카드 요약(화면은 카드가 없을 때만 `roomAsk` 를 본다). */
    @Test fun openCardWinsOverDirectAnswer() {
        val body = "**[직접 답변]** 서버 주소를 알려 주세요.\n\n[답변 필요] 하나만 선택\n1. (권장) A안\n2. B안"
        val messages = listOf(MessageUi(seq = 1L, sender = "bot-gongmyoung", text = body, mine = false))
        assertEquals(AgentChoices.RoomAnswer(AgentChoices.Mode.ONE, 2, 1, "(권장) A안"), AgentChoices.roomAnswer(messages))
        assertEquals("서버 주소를 알려 주세요.", AgentChoices.roomAsk(messages), "roomAsk alone still sees the ask")
    }
}
