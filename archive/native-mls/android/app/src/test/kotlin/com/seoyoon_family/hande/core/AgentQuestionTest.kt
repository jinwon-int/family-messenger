// 「내 차례」를 한 줄로 부르는 글(규격 AGENT-CHOICES-V1 §7.3) — 웹 · iOS 와 같은 공유 벡터 `agent-choices-vectors.json` 의 `turnQuestion` 을 그대로 돌린다.
// JSON 읽개(`MiniJson`)와 벡터 → 타임라인(`VectorTimeline`)은 AgentChoicesTest.kt 끝의 것을 쓴다.
package com.seoyoon_family.hande.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.test.fail

class AgentQuestionTest {
    private val fixture: Map<*, *> by lazy {
        var dir: File? = File(".").absoluteFile
        while (dir != null) {
            val f = File(dir, "archive/native-mls/tests/fixtures/agent-choices-vectors.json")
            if (f.isFile) return@lazy MiniJson(f.readText(Charsets.UTF_8)).parse() as Map<*, *>
            dir = dir.parentFile
        }
        fail("agent-choices-vectors.json not found above ${File(".").absolutePath}")
    }

    @Test fun turnQuestionVectors() {
        val cases = fixture["turnQuestion"] as List<*>
        assertTrue(cases.size >= 17, "turnQuestion 벡터가 17개 이상")
        for (c in cases) {
            c as Map<*, *>
            val name = c["name"] as String
            val messages = VectorTimeline(c["entries"] as List<*>).messages
            val turn = AgentChoices.openTurn(messages) ?: fail("[$name] 열린 차례가 있어야 한다")
            assertEquals(c["expected"] as String, AgentQuestion.turnQuestion(turn, messages), "[$name]")
        }
    }

    private fun agent(text: String) = listOf(MessageUi(seq = 1L, sender = "bot-gongmyoung", text = text, mine = false))
    private fun question(text: String) = agent(text).let { AgentQuestion.turnQuestion(AgentChoices.openTurn(it) ?: fail("열린 차례가 있어야 한다"), it) }

    /** 질문 글을 찾지 못하면 대표 선택지로 부른다. 「(권장)」은 떼고, 떼고 나서 빈 항목은 「(내용 없음)」. */
    @Test fun fallsBackToTheShownOption() {
        val answer = AgentChoices.RoomAnswer(AgentChoices.Mode.ONE, 2, 2, "(권장) 웹부터 구현")
        assertEquals("웹부터 구현", AgentQuestion.turnQuestion(AgentChoices.Turn.Choice(0, 7L, answer), emptyList()))
        assertEquals("웹부터 구현", AgentQuestion.shownLabel("(권장) 웹부터 구현"))
        assertEquals(AgentChoices.EMPTY_LABEL, AgentQuestion.shownLabel("(권장)"))
        assertEquals("앱 먼저 (권장)", AgentQuestion.shownLabel("앱 먼저 (권장)"), "뒤에 붙은 글은 라벨의 일부다")
        assertEquals("나중에", AgentQuestion.shownLabel("나중에"))
    }

    /** 질문 문장을 찾아도 카드의 판정은 그대로다. */
    @Test fun doesNotChangeTheCard() {
        val body = "어느 쪽으로 할까요?\n\n**[답변 필요]** 하나만 선택\n1. 앱 먼저\n2. (권장) 웹부터 구현"
        assertEquals(AgentChoices.RoomAnswer(AgentChoices.Mode.ONE, 2, 2, "(권장) 웹부터 구현"), AgentChoices.roomAnswer(agent(body)))
        assertEquals("어느 쪽으로 할까요?", question(body))
    }

    /** 링크처럼 보이지만 링크가 아닌 글은 그대로 두고, 카드가 여럿이면 마지막 블록의 머리줄을 본다. */
    @Test fun keepsPlainBracketsAndUsesTheLastBlock() {
        fun ask(line: String) = question("$line\n\n**[답변 필요]** 하나만 선택\n1. 네\n2. 아니요")
        assertEquals("[초안] (둘째 판)을 올릴까요?", ask("[초안] (둘째 판)을 올릴까요?"))
        assertEquals("[초안](둘째 판)을 올릴까요?", ask("[초안](둘째 판)을 올릴까요?"), "주소에는 공백이 없다")
        assertEquals("그림을 올릴까요?", ask("다 됐습니다! ![그림](https://example.com/a.png)을 올릴까요?"))
        assertEquals(
            "언제 할까요?",
            question("[답변 필요] 하나만 선택 — 무엇을 할까요?\n1. 가\n2. 나\n\n[답변 필요] 하나만 선택 — 언제 할까요?\n1. 지금\n2. 내일"),
        )
    }
}
