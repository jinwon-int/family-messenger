// 리디자인 4차 1b 「내 차례」(#954 조각 ④) — 웹 `tests/my-turn.test.mjs` 의 openTurn 사례와 같은 답(`AgentChoices.openTurn`).
// Android 타임라인(`messages`)은 저장된 글·첨부만이라 시스템 줄 사례는 「마지막 저장 글의 위치·seq」 로 본다.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class MyTurnTest {
    private fun agent(seq: Long, body: String) = MessageUi(seq = seq, sender = "bot-gongmyoung", text = body, mine = false)
    private fun mine(seq: Long, body: String, device: String = "owner-iphone-27a879") = MessageUi(seq = seq, sender = device, text = body, mine = true)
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

    @Test fun turnPointsAtTheLastStoredMessage() {
        val turn = AgentChoices.openTurn(listOf(person(7L, "안녕"), agent(9L, ask)))
        assertEquals(1, turn?.index)
        assertEquals(9L, turn?.seq)
    }

    @Test fun answeredElsewhereComparesTheAnswerDevice() {
        val messages = listOf(agent(1L, card), mine(2L, "2", device = "owner-ipad-aaaaaa"))
        assertTrue(AgentChoices.answeredElsewhere(messages, 0, "owner-iphone-27a879"), "내 다른 기기에서 답함")
        assertFalse(AgentChoices.answeredElsewhere(messages, 0, "owner-ipad-aaaaaa"), "이 기기에서 답함")
        assertFalse(AgentChoices.answeredElsewhere(messages, 0, null), "이 기기 ID 를 모르면 표시하지 않는다")
        assertFalse(AgentChoices.answeredElsewhere(messages, 1, "owner-iphone-27a879"), "다음 글 없음")
    }
}
