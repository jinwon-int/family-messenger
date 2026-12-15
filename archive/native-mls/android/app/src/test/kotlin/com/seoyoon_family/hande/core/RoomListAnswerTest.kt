// #870(AGENT-CHOICES-V1 §7 · §9.4) 방 목록 「답변 필요」 — 웹 roomAnswerNeeded 와 같은 공유 벡터 `stickyRoomList`.
// §7.1 · §9.3(#954) 직접 답변 — 웹 roomAskNeeded 와 같은 공유 벡터 `stickyRoomListAsk`(`AgentChoices.roomAsk`).
// #1009: 옛 묶음 `roomList`·`roomListAsk` 는 「마지막 글일 때만 열림」(옛 §7)을 고정한다 — §9 로 옮겨 온 Android 는 웹처럼 `sticky…` 묶음을 돌린다.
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
     * 웹 벡터 entry({kind, body, isAgent, isService, isMe, ts?}) → MessageUi([VectorTimeline] — AgentChoicesTest.kt). Android 타임라인(`messages`)은
     * 저장된 글·첨부만이라 시스템 줄(`kind: system`)은 건너뛴다. `ts`(밀리초)는 `receivedAtMs` 로 — 시작 시점 전(§9.5) 사례가 옛 규칙으로 판정된다.
     */
    private fun toMessages(entries: List<*>): List<MessageUi> = VectorTimeline(entries).messages

    /** §9.4(#1009): 방의 가장 최근 질문의 카드가 열려 있으면 그 요약 — 웹 roomAnswerNeeded 와 같은 공유 벡터 `stickyRoomList`. */
    @Test fun stickyRoomListVectors() {
        val cases = fixture["stickyRoomList"] as List<*>
        assertTrue(cases.size >= 20, "stickyRoomList vectors loaded")
        assertTrue(cases.any { (it as Map<*, *>)["expected"] == null }, "stickyRoomList has null cases")
        assertTrue(cases.any { ((it as Map<*, *>)["expected"] as Map<*, *>?)?.get("mode") == "many" }, "stickyRoomList has a many-mode case")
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

    /**
     * §7.1 · §9.3(#954 · #1009): 직접 답변 — 웹 roomAskNeeded 와 같은 공유 벡터 `stickyRoomListAsk`. 시스템 줄 entry 는 `stickyRoomList` 와 같이
     * [toMessages] 가 건너뛴다.
     */
    @Test fun stickyRoomListAskVectors() {
        val cases = fixture["stickyRoomListAsk"] as List<*>
        assertTrue(cases.size >= 15, "stickyRoomListAsk vectors loaded")
        assertTrue(cases.any { (it as Map<*, *>)["expected"] == null }, "stickyRoomListAsk has null cases")
        assertTrue(cases.any { ((it as Map<*, *>)["expected"] as Map<*, *>?)?.get("ask") is String }, "stickyRoomListAsk has ask cases")
        for (c in cases) {
            c as Map<*, *>
            val name = c["name"] as String
            val got = AgentChoices.roomAsk(toMessages(c["entries"] as List<*>))
            val expected = c["expected"] as Map<*, *>?
            assertEquals(expected?.get("ask") as String?, got, "[$name]")
        }
    }

    /**
     * 옛 묶음 `roomListAsk` 의 「질문 글 하나만 있는 방」 사례는 §9 에서도 같은 답이다(웹 테스트와 같은 거름) — 표시 줄 읽기(영문 표시·굵게 감싼 줄·
     * 빈 표시 줄·스킬 줄·펜스·목록)가 바뀌지 않았는지 지킨다. 글이 둘 이상인 사례는 옛 「마지막 글」 규칙이라 돌리지 않는다.
     */
    @Test fun singleMessageAskVectorsStillHold() {
        val cases = (fixture["roomListAsk"] as List<*>).map { it as Map<*, *> }.filter { (it["entries"] as List<*>).size <= 1 }
        assertTrue(cases.size >= 10, "roomListAsk single-message vectors loaded")
        for (c in cases) {
            val name = c["name"] as String
            val got = AgentChoices.roomAsk(toMessages(c["entries"] as List<*>))
            val expected = c["expected"] as Map<*, *>?
            assertEquals(expected?.get("ask") as String?, got, "[$name]")
        }
    }

    /** §9.4: 방 목록·도크가 쓰는 `openTurn` 도 같은 벡터와 같은 답이다 — 카드가 먼저, 없으면 직접 답변, 위치는 가장 최근 질문 글. */
    @Test fun openTurnAgreesWithBothVectorGroups() {
        for (group in listOf("stickyRoomList", "stickyRoomListAsk")) {
            for (c in fixture[group] as List<*>) {
                c as Map<*, *>
                val name = c["name"] as String
                val messages = toMessages(c["entries"] as List<*>)
                val answer = AgentChoices.roomAnswer(messages)
                val ask = AgentChoices.roomAsk(messages)
                val turn = AgentChoices.openTurn(messages)
                when {
                    answer != null -> assertEquals(answer, (turn as? AgentChoices.Turn.Choice)?.answer, "[$group/$name] choice turn")
                    ask != null -> assertEquals(ask, (turn as? AgentChoices.Turn.Ask)?.ask, "[$group/$name] ask turn")
                    else -> assertNull(turn, "[$group/$name] no turn")
                }
                if (turn != null) {
                    assertEquals(messages[turn.index].seq, turn.seq, "[$group/$name] turn points at the question message")
                    assertTrue(AgentChoices.isAgentText(messages[turn.index]), "[$group/$name] the question is an agent/service text")
                }
            }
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

    /**
     * §7.1: 열린 카드가 먼저다 — 카드와 직접 답변이 한 글에 있으면 목록은 카드 요약(화면은 카드가 없을 때만 `roomAsk` 를 본다).
     * §9 질문(§10.7 시작 시점 전)은 같은 글의 직접 답변을 따로 본다. §10 질문은 카드가 있는 글이면 카드 질문 하나다(웹 `roomAskNeeded` · iOS `roomAsk`).
     */
    @Test fun openCardWinsOverDirectAnswer() {
        val body = "**[직접 답변]** 서버 주소를 알려 주세요.\n\n[답변 필요] 하나만 선택\n1. (권장) A안\n2. B안"
        val messages = listOf(MessageUi(seq = 1L, sender = "bot-gongmyoung", text = body, mine = false))
        val section9 = messages.map { it.copy(receivedAtMs = AgentChoices.STICKY_SINCE_MS) }
        assertEquals(AgentChoices.RoomAnswer(AgentChoices.Mode.ONE, 2, 1, "(권장) A안"), AgentChoices.roomAnswer(section9))
        assertEquals("서버 주소를 알려 주세요.", AgentChoices.roomAsk(section9), "roomAsk alone still sees the ask")
        val section10 = listOf(section9[0].copy(receivedAtMs = AgentChoicesMulti.MULTI_SINCE_MS))
        assertEquals(AgentChoices.RoomAnswer(AgentChoices.Mode.ONE, 2, 1, "(권장) A안"), AgentChoices.roomAnswer(section10))
        assertNull(AgentChoices.roomAsk(section10), "§10: the card question is the only question of that message")
    }
}
