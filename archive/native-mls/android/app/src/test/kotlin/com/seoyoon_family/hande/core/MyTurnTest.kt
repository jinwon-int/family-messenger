// 리디자인 4차 1b 「내 차례」(#954 조각 ④) — 웹 `tests/my-turn.test.mjs` 의 openTurn 사례와 같은 답(`AgentChoices.openTurn`).
// Android 타임라인(`messages`)은 저장된 글·첨부만이라 시스템 줄 사례는 없다. #1009(§9.4): 차례는 마지막 글이 아니라 방의 가장 최근 질문 글을 가리킨다.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class MyTurnTest {
    /** 에이전트 글은 §9 기간(§10.7 시작 시점 전)에 받은 글 — 이 파일은 §9 의 「방당 하나」를 고정한다(§10 여러 차례는 AgentChoicesMultiTest). */
    private fun agent(seq: Long, body: String) = MessageUi(seq = seq, sender = "bot-gongmyoung", text = body, mine = false)
        .copy(receivedAtMs = AgentChoices.STICKY_SINCE_MS + seq)
    private fun mine(seq: Long, body: String, device: String = "owner-iphone-27a879") = MessageUi(seq = seq, sender = device, text = body, mine = true)
    /** §9.5 시작 시점 바로 전에 받은 글(옛 규칙으로 판정된다). */
    private fun old(m: MessageUi) = m.copy(receivedAtMs = AgentChoices.STICKY_SINCE_MS - 1)
    private fun person(seq: Long, body: String) = MessageUi(seq = seq, sender = "jungin-iphone-1b89e3", text = body, mine = false)

    private val card = "고르세요\n\n**[답변 필요]** 하나만 선택\n1. 앱 먼저\n2. (권장) 웹부터 구현"
    private val ask = "정리했습니다.\n\n**[직접 답변]** 정부24 신청내역의 처리 상태를 알려 주세요."

    @Test fun openChoiceCardUsesFirstRecommended() {
        assertEquals(
            AgentChoices.Turn.Choice(0, 1L, AgentChoices.RoomAnswer(AgentChoices.Mode.ONE, 2, 2, "(권장) 웹부터 구현")),
            AgentChoices.openTurn(listOf(agent(1L, card))),
        )
    }

    @Test fun directAnswerIsTheFirstQuestionLine() {
        assertEquals(
            AgentChoices.Turn.Ask(0, 1L, "정부24 신청내역의 처리 상태를 알려 주세요."),
            AgentChoices.openTurn(listOf(agent(1L, ask))),
        )
    }

    @Test fun cardWinsOverDirectAnswer() {
        assertTrue(AgentChoices.openTurn(listOf(agent(1L, "$ask\n\n$card"))) is AgentChoices.Turn.Choice)
    }

    @Test fun answeredHumanMineOrEmptyIsNull() {
        assertNull(AgentChoices.openTurn(listOf(agent(1L, card), mine(2L, "2"))))
        assertNull(AgentChoices.openTurn(listOf(agent(1L, ask), mine(2L, "처리 중이에요"))))
        assertNull(AgentChoices.openTurn(listOf(person(1L, ask))))
        assertNull(AgentChoices.openTurn(listOf(MessageUi(seq = 1L, sender = "bot-gongmyoung", text = ask, mine = true))))
        assertNull(AgentChoices.openTurn(emptyList()))
    }

    /** §9.4(#1009): 차례의 위치·seq 는 그 질문 글의 것이다 — 뒤에 글이 쌓여도 도크의 「질문으로 가기」가 그 말풍선으로 간다. */
    @Test fun turnPointsAtTheQuestionMessage() {
        val turn = AgentChoices.openTurn(listOf(person(7L, "안녕"), agent(9L, ask)))
        assertEquals(1, turn?.index)
        assertEquals(9L, turn?.seq)
        // 질문 뒤에 에이전트의 일반 글·남의 글이 와도 차례는 그대로 그 질문 글이다(마지막 글이 아니다).
        val later = listOf(person(7L, "안녕"), agent(9L, ask), agent(10L, "기다리는 동안 다른 일을 했습니다."), person(11L, "제가 알아볼게요"))
        assertEquals(AgentChoices.Turn.Ask(1, 9L, "정부24 신청내역의 처리 상태를 알려 주세요."), AgentChoices.openTurn(later))
        val choice = AgentChoices.openTurn(listOf(agent(1L, card), agent(2L, "한 줄 더"), mine(3L, "잠깐, 로그부터 봐 줘")))
        assertEquals(AgentChoices.Turn.Choice(0, 1L, AgentChoices.RoomAnswer(AgentChoices.Mode.ONE, 2, 2, "(권장) 웹부터 구현")), choice)
        // 새 질문이 오면 차례는 그 새 질문으로 옮겨 간다(방당 많아야 하나).
        val replaced = AgentChoices.openTurn(listOf(agent(1L, card), agent(2L, "한 줄 더"), agent(3L, ask)))
        assertEquals(AgentChoices.Turn.Ask(2, 3L, "정부24 신청내역의 처리 상태를 알려 주세요."), replaced)
    }

    /** §9.1~§9.3: 차례가 사라지는 때 — 답했을 때, 「답변 안 함」을 보냈을 때(직접 답변은 내 글이면 무엇이든). 시작 시점 전의 글은 뒤에 글이 오면 사라진다. */
    @Test fun turnClosesOnAnswerDismissOrLegacyFollowUp() {
        assertNull(AgentChoices.openTurn(listOf(agent(1L, card), agent(2L, "한 줄 더"), mine(3L, "1"))), "나중에 온 답")
        assertNull(AgentChoices.openTurn(listOf(agent(1L, card), agent(2L, "한 줄 더"), mine(3L, AgentChoices.DISMISS_TEXT))), "답변 안 함")
        assertNull(AgentChoices.openTurn(listOf(agent(1L, ask), agent(2L, "한 줄 더"), mine(3L, AgentChoices.DISMISS_TEXT))), "직접 답변 + 답변 안 함")
        assertNull(AgentChoices.openTurn(listOf(old(agent(1L, card)), agent(2L, "한 줄 더"))), "옛 카드 뒤에 글 → 닫힘")
        assertNull(AgentChoices.openTurn(listOf(old(agent(1L, ask)), agent(2L, "한 줄 더"))), "옛 직접 답변 뒤에 글 → 닫힘")
        assertTrue(AgentChoices.openTurn(listOf(old(agent(1L, card)))) is AgentChoices.Turn.Choice, "옛 카드가 마지막 글 → 그대로 열림")
        assertTrue(AgentChoices.openTurn(listOf(old(agent(1L, ask)))) is AgentChoices.Turn.Ask, "옛 직접 답변이 마지막 글 → 그대로 열림")
        // 질문이 아닌 옛 글을 만나면 그 앞은 더 훑지 않는다 — 그 앞의 옛 질문은 이미 닫혔다.
        assertNull(AgentChoices.openTurn(listOf(old(agent(1L, card)), old(person(2L, "음")), person(3L, "새 글"))))
    }

    /** #1009: 「다른 기기에서 보냄」 꼬리말은 질문 다음 글이 아니라 답(또는 「답변 안 함」)으로 판정한 글(`Card.by`)의 보낸 기기로 정한다. */
    @Test fun sentElsewhereComparesTheAnsweringDevice() {
        val messages = listOf(agent(1L, card), mine(2L, "2", device = "owner-ipad-aaaaaa"))
        val by = AgentChoices.cards(messages)[0]!!.by
        assertEquals(1, by)
        assertTrue(AgentChoices.sentElsewhere(messages, by, "owner-iphone-27a879"), "내 다른 기기에서 답함")
        assertFalse(AgentChoices.sentElsewhere(messages, by, "owner-ipad-aaaaaa"), "이 기기에서 답함")
        assertFalse(AgentChoices.sentElsewhere(messages, by, null), "이 기기 ID 를 모르면 표시하지 않는다")
        assertFalse(AgentChoices.sentElsewhere(messages, null, "owner-iphone-27a879"), "답한 글 없음(open)")
        assertFalse(AgentChoices.sentElsewhere(messages, 2, "owner-iphone-27a879"), "범위 밖")
        // 답이 바로 다음 글이 아닐 때: 사이에 낀 글(에이전트·이 기기의 내 다른 말)이 아니라 답한 글의 기기를 본다.
        val apart = listOf(
            agent(1L, card), agent(2L, "한 줄 더"), mine(3L, "잠깐만요", device = "owner-iphone-27a879"),
            mine(4L, AgentChoices.DISMISS_TEXT, device = "owner-ipad-aaaaaa"),
        )
        val dismissed = AgentChoices.cards(apart)[0]!!
        assertEquals(AgentChoices.State.Dismissed, dismissed.state)
        assertEquals(3, dismissed.by)
        assertTrue(AgentChoices.sentElsewhere(apart, dismissed.by, "owner-iphone-27a879"), "「답변 안 함」을 내 다른 기기에서 보냄")
        assertFalse(AgentChoices.sentElsewhere(apart, dismissed.by, "owner-ipad-aaaaaa"))
    }
}
