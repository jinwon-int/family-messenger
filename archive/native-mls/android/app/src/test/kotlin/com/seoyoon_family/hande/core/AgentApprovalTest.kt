// 허락 카드(#1058) · 「내 차례」의 허락 요청(#954 4번) — 웹 tests/approval-turns.test.mjs 와 같은 공유 벡터
// `archive/native-mls/tests/fixtures/agent-approval-vectors.json`(판정은 iOS FamilyMLSCore AgentApproval 과 같다).
package com.seoyoon_family.hande.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.test.fail

class AgentApprovalTest {
    private val fixture: Map<*, *> by lazy {
        var dir: File? = File(".").absoluteFile
        while (dir != null) {
            val f = File(dir, "archive/native-mls/tests/fixtures/agent-approval-vectors.json")
            if (f.isFile) return@lazy MiniJson(f.readText(Charsets.UTF_8)).parse() as Map<*, *>
            dir = dir.parentFile
        }
        fail("agent-approval-vectors.json not found above ${File(".").absolutePath}")
    }

    private fun cases(group: String): List<Map<*, *>> = (fixture[group] as List<*>).map { it as Map<*, *> }

    /** 공유 벡터와 같은 기기로 타임라인을 만든다([VectorTimeline] — 에이전트·내 기기 이름을 여기서 새로 쓰지 않는다). `agent` 가 아니면 내 글. */
    private fun timeline(vararg lines: Pair<Boolean, String>): List<MessageUi> =
        VectorTimeline(lines.map { (agent, body) -> mapOf("kind" to "text", "body" to body, "isAgent" to agent, "isMe" to !agent) }).messages

    private fun requestMap(r: AgentApproval.Request?): Map<String, Any?>? = r?.let {
        mapOf(
            "number" to it.number, "summary" to it.summary, "target" to it.target, "detail" to it.detail,
            "impact" to it.impact, "structured" to it.structured,
        )
    }

    private fun decisionMap(d: AgentApproval.Decision?): Map<String, Any?>? = d?.let { mapOf("number" to it.number, "allowed" to it.allowed) }

    @Test fun requestVectors() {
        val list = cases("request")
        assertTrue(list.size >= 5, "request vectors loaded")
        for (c in list) assertEquals(c["expected"], requestMap(AgentApproval.request(c["body"] as String)), "[${c["name"]}]")
    }

    @Test fun resolutionVectors() {
        for (c in cases("resolution")) assertEquals(c["expected"], decisionMap(AgentApproval.resolution(c["body"] as String)), "[${c["name"]}]")
    }

    @Test fun replyVectors() {
        val list = cases("reply")
        assertTrue(list.size >= 5, "reply vectors loaded")
        for (c in list) assertEquals(c["expected"], decisionMap(AgentApproval.reply(c["body"] as String)), "[${c["name"]}]")
    }

    @Test fun composeVectors() {
        for (c in cases("compose")) assertEquals(c["expected"], AgentApproval.compose(c["number"] as Long, c["allow"] as Boolean))
    }

    private fun turnShape(t: AgentChoices.Turn?, timeline: VectorTimeline): Map<String, Any?>? = when (t) {
        null -> null
        is AgentChoices.Turn.Approval -> mapOf("kind" to "approval", "index" to timeline.vectorIndex[t.index].toLong(), "number" to t.number, "label" to t.label)
        is AgentChoices.Turn.Choice -> mapOf("kind" to "choice", "index" to timeline.vectorIndex[t.index].toLong())
        is AgentChoices.Turn.Ask -> mapOf("kind" to "ask", "index" to timeline.vectorIndex[t.index].toLong())
    }

    /** #954 4번: 열린 허락 요청이 「내 차례」에 들고, 질문 차례와 함께 있으면 가장 오래된 것이 먼저다(웹 `openTurns[0]`). */
    @Test fun turnVectors() {
        val list = cases("turns")
        assertTrue(list.size >= 12, "turn vectors loaded")
        for (c in list) {
            val name = c["name"] as String
            val timeline = VectorTimeline(c["entries"] as List<*>)
            val expected = c["expected"] as Map<*, *>
            assertEquals(expected["first"], turnShape(AgentChoices.openTurn(timeline.messages), timeline), "[$name] first")
            assertEquals(
                expected["approvals"],
                AgentApproval.openTurns(timeline.messages).map { turnShape(it, timeline) },
                "[$name] approvals",
            )
            assertEquals(
                AgentApproval.openTurns(timeline.messages),
                AgentChoicesMulti.openTurns(timeline.messages).mapNotNull { it.turn as? AgentChoices.Turn.Approval },
                "[$name] the open-turn list carries the same approvals",
            )
            for (t in AgentApproval.openTurns(timeline.messages)) {
                assertEquals(timeline.messages[t.index].seq, t.seq, "[$name] seq is the request message's")
            }
        }
    }

    /**
     * §7.2: 열린 허락 요청은 열린 차례 목록([AgentChoicesMulti.openTurns])에 `multi` = false 로 든다 — 직접 답변 카드·도크·목록이 같은 목록을 본다.
     * 뒤의 에이전트 글(질문 포함)은 요청을 닫는다. 가장 오래된 차례가 허락 요청이면 `roomAnswer`·`roomAsk` 는 null(웹과 같다).
     */
    @Test fun approvalTurnsJoinTheOpenTurnList() {
        val req = cases("request").first { (it["expected"] as Map<*, *>?)?.get("structured") == true }["body"] as String
        val ask = "정리했습니다.\n\n**[직접 답변]** 서버 주소를 알려 주세요."
        val closed = timeline(true to req, true to ask)
        assertEquals(listOf(AgentChoices.Turn.Ask(1, 2L, "서버 주소를 알려 주세요.")), AgentChoicesMulti.openTurns(closed).map { it.turn })
        val alone = timeline(true to req)
        val turns = AgentChoicesMulti.openTurns(alone)
        assertEquals(listOf(AgentChoices.Turn.Approval(0, 1L, 3L, "기기를 방에 초대")), turns.map { it.turn })
        assertTrue(turns.none { it.multi }, "approval turns are never §10 questions")
        assertTrue(AgentChoices.openTurn(alone) is AgentChoices.Turn.Approval)
        assertNull(AgentChoices.roomAnswer(alone))
        assertNull(AgentChoices.roomAsk(alone))
    }

    /** 상태: 답장 → answered(내가 고른 답) → 처리 글 → allowed/denied. 같은 번호를 다시 물으면 앞 요청은 closed. */
    @Test fun statesFollowRepliesAndResolutions() {
        val req = cases("request").first { (it["expected"] as Map<*, *>?)?.get("number") == 3L }["body"] as String
        val answered = AgentApproval.states(timeline(true to req, false to "거절 3"))
        assertEquals(AgentApproval.State.ANSWERED, answered[0]?.state)
        assertEquals(false, answered[0]?.allowed)
        val allowed = AgentApproval.states(timeline(true to req, false to "승인 3", true to "승인 #3: 허용했습니다."))
        assertEquals(AgentApproval.State.ALLOWED, allowed[0]?.state)
        val denied = AgentApproval.states(timeline(true to req, true to "승인 #3: 거절했습니다."))
        assertEquals(AgentApproval.State.DENIED, denied[0]?.state)
        val again = AgentApproval.states(timeline(true to req, true to req))
        assertEquals(AgentApproval.State.CLOSED, again[0]?.state)
        assertEquals(AgentApproval.State.OPEN, again[1]?.state)
        assertEquals(setOf(0, 1), again.keys, "only request messages have a state")
    }

    /** 「승인 11」이 답한 요청 — iOS `testApprovalAnswers` 와 같은 사례. 보내는 중인 글의 위치는 저장된 글 뒤로 잇는다. */
    @Test fun answersPointAtTheRequestBeforeThem() {
        val rows = timeline(
            false to "승인 11", // 앞에 요청이 없다
            true to "⚠️ 승인 필요 #11: 기기 초대\n답장: 「승인 11」 또는 「거절 11」 (owner 만)",
            false to "승인 11",
            true to "승인 #11: 허용했습니다.",
            true to "⚠️ 승인 필요 #11: 사진 정리\n답장: 「승인 11」 또는 「거절 11」 (owner 만)",
            false to "승인 12",
        )
        val answers = AgentApproval.answers(rows, outgoing = listOf("사진은 확인했어요", "거절 #11"))
        assertEquals(listOf(2, 7), answers.keys.toList())
        assertEquals(AgentApproval.Answer(1, rows[1].seq, requireNotNull(AgentApproval.request(rows[1].text)), allowed = true), answers[2])
        assertEquals("사진 정리", answers[7]?.request?.summary)
        assertEquals(4, answers[7]?.index)
        assertEquals(false, answers[7]?.allowed)
        // 첨부의 이름이 요청이나 답처럼 보여도 아니다.
        assertTrue(AgentApproval.answers(rows.map { it.copy(attachment = true) }, outgoing = listOf("승인 11")).isEmpty())
    }

    /** 방 목록: 허락 요청도 「답변 필요」 자리(꺼진 자리·참여 전이 먼저) — 웹 `roomPreviewSlot` 과 같은 글. */
    @Test fun roomListSlot() {
        val approval = AgentChoices.Turn.Approval(0, 1L, 3L, "기기를 방에 초대")
        assertEquals(RoomListSlot.Kind.ANSWER, RoomListSlot.kind(halted = false, joined = true, working = "⏳ Working — 10s", answer = null, approval = approval))
        assertEquals(RoomListSlot.Kind.HALTED, RoomListSlot.kind(halted = true, joined = true, working = null, answer = null, approval = approval))
        assertEquals(RoomListSlot.Kind.NOT_JOINED, RoomListSlot.kind(halted = false, joined = false, working = null, answer = null, approval = approval))
        assertEquals("승인 3", AgentApproval.compose(3L, true))
    }
}
