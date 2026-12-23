// 질문 카드에 담을 글(규격 AGENT-CHOICES-V1 §3 · §10.6, 「A 둘레」) — 웹 · iOS 와 같은 공유 벡터 `agent-question-card-vectors.json` 을 그대로 돌린다.
// JSON 읽개(`MiniJson`)는 AgentChoicesTest.kt 끝의 것을 쓴다.
package com.seoyoon_family.hande.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlin.test.fail

class AgentQuestionCardTest {
    private val fixture: Map<*, *> by lazy {
        var dir: File? = File(".").absoluteFile
        while (dir != null) {
            val f = File(dir, "archive/native-mls/tests/fixtures/agent-question-card-vectors.json")
            if (f.isFile) return@lazy MiniJson(f.readText(Charsets.UTF_8)).parse() as Map<*, *>
            dir = dir.parentFile
        }
        fail("agent-question-card-vectors.json not found above ${File(".").absolutePath}")
    }

    private fun cases(group: String, atLeast: Int): List<Map<*, *>> {
        val list = (fixture[group] as List<*>).map { it as Map<*, *> }
        assertTrue(list.size >= atLeast, "$group 벡터가 ${atLeast}개 이상")
        return list
    }

    @Test fun layoutVectors() {
        for (c in cases("layout", 32)) {
            val expected = (c["expected"] as Map<*, *>?)?.let { e ->
                AgentQuestionCard.Layout(
                    question = e["question"] as String?,
                    above = e["above"] as String,
                    parts = (e["parts"] as List<*>).map { it as Map<*, *> }.map { AgentQuestionCard.Layout.Part(it["text"] as String, it["main"] as Boolean) },
                    more = (e["more"] as Map<*, *>).entries.associate { (number, text) -> (number as String).toInt() to text as String },
                    below = e["below"] as String,
                    rest = e["rest"] as String,
                    plain = e["plain"] as String,
                )
            }
            assertEquals(expected, AgentQuestionCard.layout(c["text"] as String), "[${c["name"]}]")
        }
    }

    @Test fun answerVectors() {
        for (c in cases("answer", 21)) {
            val expected = (c["expected"] as Map<*, *>?)?.let { e ->
                AgentQuestionCard.Answer(e["seq"] as Long, e["body"] as String, (e["picks"] as List<*>?)?.map { it as String })
            }
            assertEquals(expected, AgentQuestionCard.answer(c["text"] as String), "[${c["name"]}]")
        }
    }

    /** 카드 머리가 대신하는 머리줄 말고는 글을 버리지 않는다: 카드에 담은 조각과 답한 뒤의 글에 원문의 모든 줄이 있다. */
    @Test fun nothingIsLostBesidesTheHeader() {
        val body = "먼저 알릴 것이 있습니다.\n\n어느 것으로 할까요? 나머지는 지웁니다.\n\n**[답변 필요]** 하나만 선택 · 오늘까지\n" +
            "1. (권장) 둥근 로고\n   배경은 투명합니다.\n2. 네모난 로고\n\n내일 바꿉니다."
        val layout = assertNotNull(AgentQuestionCard.layout(body))
        val card = listOf(layout.above, layout.below) + layout.parts.map { it.text } + layout.more.values
        for (kept in listOf("먼저 알릴 것이 있습니다.", "어느 것으로 할까요?", "나머지는 지웁니다.", "오늘까지", "배경은 투명합니다.", "내일 바꿉니다.")) {
            assertEquals(1, card.count { kept in it }, "카드: $kept")
            assertTrue(kept in layout.plain, "답한 뒤: $kept")
        }
        assertFalse("답변 필요" in layout.plain)
        assertTrue("1. (권장) 둥근 로고" in layout.plain, "답한 뒤에는 에이전트가 쓴 목록 그대로다")
    }

    /** 카드의 판정 · 보내는 글과 따로다: 나누기는 카드가 있는 글에만 있고, 보내는 글은 「(권장)」이 든 라벨 그대로다. */
    @Test fun layoutFollowsTheCardAndDoesNotTouchTheReply() {
        val body = "어느 쪽으로 할까요?\n\n**[답변 필요]** 하나만 선택\n1. 앱 먼저\n2. (권장) 웹부터 구현"
        val choices = assertNotNull(AgentChoices.parse(body))
        assertNotNull(AgentQuestionCard.layout(body))
        val reply = AgentChoices.compose(listOf(2), choices.items.map { it.label })
        assertEquals("2. (권장) 웹부터 구현", reply)
        fun sent(text: String) = AgentChoicesMulti.composeQuoted("하람", 41L, AgentChoicesMulti.QuotedQuestion.Choice(AgentChoices.Mode.ONE, 2), text)
        assertEquals(AgentQuestionCard.Answer(41L, reply, listOf("웹부터 구현")), AgentQuestionCard.answer(sent(reply)))
        assertEquals(listOf(AgentChoices.DISMISS_TEXT), AgentQuestionCard.answer(sent(AgentChoices.DISMISS_TEXT))?.picks)
    }
}
