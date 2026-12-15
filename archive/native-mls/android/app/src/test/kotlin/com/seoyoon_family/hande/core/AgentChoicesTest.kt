// agent-choices-v1(#620) 판정 고정 — 웹·iOS 와 같은 공유 벡터 `archive/native-mls/tests/fixtures/agent-choices-vectors.json` 을 그대로 돌린다.
// JVM 단위 테스트의 org.json 은 Android 스텁(호출하면 예외)이라 아주 작은 JSON 읽개를 여기 둔다(객체·배열·문자열·정수·null·참거짓만).
package com.seoyoon_family.hande.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.test.fail

class AgentChoicesTest {
    private val fixture: Map<*, *> by lazy {
        var dir: File? = File(".").absoluteFile
        while (dir != null) {
            val f = File(dir, "archive/native-mls/tests/fixtures/agent-choices-vectors.json")
            if (f.isFile) return@lazy MiniJson(f.readText(Charsets.UTF_8)).parse() as Map<*, *>
            dir = dir.parentFile
        }
        fail("agent-choices-vectors.json not found above ${File(".").absolutePath}")
    }

    @Test fun parseVectors() {
        val cases = fixture["parse"] as List<*>
        assertTrue(cases.size >= 20, "벡터가 비어 있지 않다")
        for (c in cases) {
            c as Map<*, *>
            val name = c["name"] as String
            val got = AgentChoices.parse(c["text"] as String)
            val expected = c["expected"] as Map<*, *>?
            if (expected == null) {
                assertNull(got, name)
                continue
            }
            val items = (expected["items"] as List<*>).map {
                it as Map<*, *>
                AgentChoiceItem((it["number"] as Long).toInt(), it["label"] as String)
            }
            val recommended = (expected["recommended"] as Long?)?.toInt()
            val recommendedNumbers = (expected["recommendedNumbers"] as List<*>?)?.map { (it as Long).toInt() } ?: listOfNotNull(recommended)
            assertEquals(AgentChoices(items, recommended, recommendedNumbers = recommendedNumbers), got, name)
        }
    }

    // v2(#671, 규격 §5): `[답변 필요]` 머리줄 명시 블록 — 결과에 mode·explicit 가 붙는다.
    @Test fun explicitVectors() {
        val cases = fixture["explicit"] as List<*>
        assertTrue(cases.size >= 10, "explicit 벡터가 10개 이상")
        for (c in cases) {
            c as Map<*, *>
            val name = c["name"] as String
            val got = AgentChoices.parse(c["text"] as String)
            val expected = c["expected"] as Map<*, *>?
            if (expected == null) {
                assertNull(got, name)
                continue
            }
            val items = (expected["items"] as List<*>).map {
                it as Map<*, *>
                AgentChoiceItem((it["number"] as Long).toInt(), it["label"] as String)
            }
            val recommended = (expected["recommended"] as Long?)?.toInt()
            val mode = when (expected["mode"] as String) {
                "one" -> AgentChoices.Mode.ONE
                "many" -> AgentChoices.Mode.MANY
                else -> fail("$name: unknown mode ${expected["mode"]}")
            }
            assertEquals(true, expected["explicit"], name)
            // §1.7: 권장 번호 모두 — explicit 기대값에는 언제나 있다.
            val recommendedNumbers = (expected["recommendedNumbers"] as List<*>? ?: fail("$name: expected.recommendedNumbers"))
                .map { (it as Long).toInt() }
            assertEquals(recommendedNumbers, got?.recommendedNumbers, "$name recommendedNumbers")
            assertEquals(AgentChoices(items, recommended, mode, explicit = true, recommendedNumbers = recommendedNumbers), got, name)
        }
    }

    @Test fun replyVectors() {
        for (c in fixture["reply"] as List<*>) {
            c as Map<*, *>
            val text = c["text"] as String
            val count = (c["count"] as Long).toInt()
            val expected = (c["expected"] as List<*>?)?.map { (it as Long).toInt() }
            assertEquals(expected, AgentChoices.reply(text, count), "reply('${text.replace("\n", "\\n")}', $count)")
        }
    }

    @Test fun composeVectors() {
        val cases = fixture["compose"] as List<*>
        assertTrue(cases.isNotEmpty(), "compose 벡터가 비어 있지 않다")
        for (c in cases) {
            c as Map<*, *>
            val labels = (c["labels"] as List<*>).map { it as String }
            val numbers = (c["numbers"] as List<*>).map { (it as Long).toInt() }
            assertEquals(c["expected"] as String, AgentChoices.compose(numbers, labels), "compose($numbers, $labels)")
        }
    }

    private fun modeOf(name: String) = when (name) {
        "one" -> AgentChoices.Mode.ONE
        "many" -> AgentChoices.Mode.MANY
        else -> fail("unknown mode $name")
    }

    // v2 §5.1(#671 PR B): 행 탭 → 새 선택. ONE 은 바꿔 고르기, MANY 는 켜고 끄기.
    @Test fun toggleVectors() {
        val cases = fixture["toggle"] as List<*>
        assertTrue(cases.size >= 8, "toggle 벡터가 8개 이상")
        for (c in cases) {
            c as Map<*, *>
            val mode = modeOf(c["mode"] as String)
            val selected = (c["selected"] as List<*>).map { (it as Long).toInt() }
            val number = (c["number"] as Long).toInt()
            val expected = (c["expected"] as List<*>).map { (it as Long).toInt() }
            assertEquals(expected, AgentChoices.toggle(selected, number, mode), "toggle($selected, $number, $mode)")
        }
    }

    // v2 §5.1: 답 판정 + ONE 규칙(번호 둘 이상이면 null).
    @Test fun answerVectors() {
        val cases = fixture["answer"] as List<*>
        assertTrue(cases.size >= 8, "answer 벡터가 8개 이상")
        for (c in cases) {
            c as Map<*, *>
            val name = c["name"] as String
            val choices = AgentChoices.parse(c["text"] as String) ?: fail("$name: parse 가 null")
            val expected = (c["expected"] as List<*>?)?.map { (it as Long).toInt() }
            assertEquals(expected, AgentChoices.answer(choices, c["reply"] as String), name)
        }
    }

    // §9.1(#1009): ONE 선택지에 번호를 둘 이상 보낸 글은 답이 아니다 — 카드는 열린 채 남는다(옛 §2 에서는 closed 였다).
    @Test fun oneModeSeveralNumbersAreNotAnAnswer() {
        val oneQuestion = "**[답변 필요]** 하나만 선택\n1. A\n2. B\n3. C"
        assertEquals(AgentChoices.Mode.ONE, AgentChoices.parse(oneQuestion)!!.mode)
        assertEquals(AgentChoices.State.Open, AgentChoices.cards(listOf(agent(1, oneQuestion), me(2, "1, 2")))[0]!!.state, "ONE + 번호 둘 → 아직 open")
        assertEquals(AgentChoices.State.Open, AgentChoices.cards(listOf(agent(1, oneQuestion), me(2, "1. A\n2. B")))[0]!!.state, "ONE + 줄 둘 → 아직 open")
        // 그 뒤에 하나만 보내면 그 글이 답이다(by = 그 글의 위치).
        val later = AgentChoices.cards(listOf(agent(1, oneQuestion), me(2, "1, 2"), me(3, "2")))[0]!!
        assertEquals(AgentChoices.State.Answered(listOf(2)), later.state)
        assertEquals(2, later.by)
        assertEquals(AgentChoices.State.Answered(listOf(2)), AgentChoices.cards(listOf(agent(1, oneQuestion), me(2, "2")))[0]!!.state)
        assertEquals(AgentChoices.State.Open, AgentChoices.cards(listOf(agent(1, oneQuestion)))[0]!!.state)
        // 시작 시점 전에 받은 글(§9.5)은 옛 규칙 그대로 closed.
        assertNull(AgentChoices.cards(listOf(old(agent(1, oneQuestion)), old(me(2, "1, 2"))))[0], "옛 글: ONE + 번호 둘 → closed")
        assertNull(AgentChoices.cards(listOf(old(agent(1, oneQuestion)), old(me(2, "1. A\n2. B"))))[0], "옛 글: ONE + 줄 둘 → closed")
    }

    @Test fun composeRoundTripsThroughReply() {
        val choices = AgentChoices.parse(question)!!
        val labels = choices.items.map { it.label }
        for (picked in listOf(setOf(2), setOf(3, 1), setOf(1, 2, 3))) {
            assertEquals(picked.sorted(), AgentChoices.reply(AgentChoices.compose(picked, labels), labels.size), "$picked")
        }
        // 빈 라벨도 `(내용 없음)` 줄로 왕복한다.
        assertEquals(listOf(1, 2), AgentChoices.reply(AgentChoices.compose(listOf(2, 1), listOf("**", "B")), 2))
    }

    private val question = "어떻게 할까요?\n**[답변 필요]** 여러 개 선택 가능\n1. 유지\n2. (권장) 롤백\n3. 보류"
    /**
     * 에이전트 글은 §9 기간(§9.5 시작 시점 이후 · §10.7 시작 시점 전)에 받은 글로 둔다 — 이 파일은 §9 판정을 고정한다(§10 은 AgentChoicesMultiTest).
     * 시각을 모르는 글은 §10 이다(§10.7). iOS 테스트의 기본 시각(`stickySince + seq`)과 같은 뜻.
     */
    private fun agent(seq: Long, text: String = question) = MessageUi(seq, "gongmyoung-ab12", text, mine = false)
        .copy(receivedAtMs = AgentChoices.STICKY_SINCE_MS + seq)
    private fun me(seq: Long, text: String, attachment: Boolean = false) = MessageUi(seq, "owner-cd34", text, mine = true, attachment = attachment)
    private fun person(seq: Long, text: String) = MessageUi(seq, "jungin-ef56", text, mine = false)
    /** §9.5 시작 시점 바로 전에 받은 글(옛 §2 규칙으로 판정된다). */
    private fun old(m: MessageUi) = m.copy(receivedAtMs = AgentChoices.STICKY_SINCE_MS - 1)

    @Test fun openWhenNothingFollows() {
        val cards = AgentChoices.cards(listOf(me(1, "상태?"), agent(2)))
        assertNull(cards[0])
        val card = cards[1]!!
        assertEquals(AgentChoices.State.Open, card.state)
        assertEquals(3, card.choices.items.size)
        assertEquals(2, card.choices.recommended)
        assertEquals(listOf(2), card.choices.recommendedNumbers)
        assertEquals("(권장) 롤백", card.choices.labelOf(2))
    }

    // §1.7(#876): 접두 `(권장)` 만 권장 — 부정 표현·다른 뜻·옛 접미·본문 `권장 N번` 은 알약을 받지 않는다.
    @Test fun recommendedIsPrefixOnly() {
        val parsed = AgentChoices.parse("권장: 2번\n**[답변 필요]** 여러 개 선택 가능\n1. **(권장)** 측정부터\n2. 그대로 작성 (권장하지 않음)\n3. 둘 다 추가(비권장)\n4. 재배포 (권장)")!!
        assertEquals(1, parsed.recommended)
        assertEquals(listOf(1), parsed.recommendedNumbers)
        assertEquals("(권장) 측정부터", parsed.labelOf(1))
        val none = AgentChoices.parse("**[답변 필요]** 하나만 선택\n1. 이슈 코멘트에서 권장한 안\n2. 보류")!!
        assertNull(none.recommended)
        assertEquals(emptyList<Int>(), none.recommendedNumbers)
    }

    // §1.7: 접두 `N. (권장) …` 여러 항목은 모두 권장 — `recommended` 는 예전처럼 첫 항목 하나(하위 호환).
    @Test fun severalPrefixRecommendations() {
        val parsed = AgentChoices.parse("**[답변 필요]** 여러 개 선택 가능\n1. (권장) PR #12 머지 승인\n2. (권장) 노드 재시작 승인\n3. 보류")!!
        assertEquals(1, parsed.recommended)
        assertEquals(listOf(1, 2), parsed.recommendedNumbers)
        assertEquals("(권장) PR #12 머지 승인", parsed.labelOf(1))
        // recommendedNumbers 를 주지 않은 옛 생성자는 recommended 하나(또는 빈 목록)로 채운다.
        assertEquals(listOf(2), AgentChoices(emptyList(), 2).recommendedNumbers)
        assertEquals(emptyList<Int>(), AgentChoices(emptyList(), null).recommendedNumbers)
    }

    @Test fun answeredWhenMyNextMessageIsTheNumber() {
        for (reply in listOf("2", " 2번 ", "2.", "2 번.")) {
            val cards = AgentChoices.cards(listOf(agent(1), me(2, reply)))
            assertEquals(AgentChoices.State.Answered(listOf(2)), cards[0]!!.state, reply)
            assertNull(cards[1])
        }
    }

    @Test fun answeredWithSeveralNumbers() {
        for (reply in listOf("1, 3", "3,1", "1 3", "1/3", "1번, 3번", "3, 1, 3.")) {
            val cards = AgentChoices.cards(listOf(agent(1), me(2, reply)))
            assertEquals(AgentChoices.State.Answered(listOf(1, 3)), cards[0]!!.state, reply)
        }
        val all = AgentChoices.cards(listOf(agent(1), me(2, "1 → 2 → 3")))
        assertEquals(AgentChoices.State.Answered(listOf(1, 2, 3)), all[0]!!.state)
    }

    @Test fun answeredWhenMyNextMessageIsComposedLines() {
        // 카드 [보내기] 가 보내는 글(줄마다 `N. 라벨`) — 라벨 글은 비교하지 않는다.
        val sent = AgentChoices.compose(setOf(3, 1), listOf("유지", "(권장) 롤백", "보류"))
        assertEquals("1. 유지\n3. 보류", sent)
        val cards = AgentChoices.cards(listOf(agent(1), me(2, sent)))
        assertEquals(AgentChoices.State.Answered(listOf(1, 3)), cards[0]!!.state)
        assertNull(cards[1])
        // 줄 형식이 아닌 줄이 섞이면 답이 아니다 — §9.1: 카드는 열린 채 남는다(시작 시점 전의 글은 옛 규칙대로 closed).
        assertEquals(AgentChoices.State.Open, AgentChoices.cards(listOf(agent(1), me(2, "$sent\n그리고 빨리요")))[0]!!.state)
        assertNull(AgentChoices.cards(listOf(old(agent(1)), old(me(2, "$sent\n그리고 빨리요"))))[0])
    }

    private val notAnswers = listOf(
        "다른 사람의 숫자" to person(2, "2"),
        "범위 밖" to me(2, "4"),
        "여럿 중 하나가 범위 밖" to me(2, "1, 4"),
        "끝이 구분자" to me(2, "1,"),
        "하이픈은 구분자가 아님" to me(2, "1-2"),
        "문장" to me(2, "2번으로 해 주세요"),
        "첨부" to me(2, "2", attachment = true),
        "에이전트의 다음 글" to agent(2, "작업을 시작합니다."),
    )

    // §9.1(#1009): 답이 아닌 글(남의 글·범위 밖·서술·첨부·에이전트의 일반 글)은 카드를 닫지 않는다 — 답할 때까지 열려 있다.
    @Test fun staysOpenWhenWhatFollowsIsNotAnAnswer() {
        for ((name, next) in notAnswers) {
            val card = AgentChoices.cards(listOf(agent(1), next))[0]
            assertEquals(AgentChoices.State.Open, card?.state, name)
            assertNull(card?.by, name)
        }
        // 답은 바로 다음 글이 아니어도 된다 — 남의 글 뒤에 온 내 답도 answered, by 는 그 글의 위치.
        val later = AgentChoices.cards(listOf(agent(1), person(2, "음"), me(3, "1")))[0]!!
        assertEquals(AgentChoices.State.Answered(listOf(1)), later.state)
        assertEquals(2, later.by)
    }

    // §9.5: 시작 시점 전에 받은 글은 옛 §2 — 바로 다음 글이 내 답이 아니면 closed, 남의 글 뒤에 온 내 답은 answered 가 아니다.
    @Test fun legacyClosedWhenNextIsSomethingElse() {
        for ((name, next) in notAnswers) {
            assertNull(AgentChoices.cards(listOf(old(agent(1)), old(next)))[0], name)
        }
        assertNull(AgentChoices.cards(listOf(old(agent(1)), old(person(2, "음")), old(me(3, "1"))))[0])
        // 옛 글도 뒤에 글이 없으면 open, 바로 다음 내 답이면 answered(by = 다음 글).
        assertEquals(AgentChoices.State.Open, AgentChoices.cards(listOf(old(agent(1))))[0]!!.state)
        val answered = AgentChoices.cards(listOf(old(agent(1)), me(2, "2")))[0]!!
        assertEquals(AgentChoices.State.Answered(listOf(2)), answered.state)
        assertEquals(1, answered.by)
        // 옛 글에서는 「답변 안 함」도 보통 글이다 → closed.
        assertNull(AgentChoices.cards(listOf(old(agent(1)), me(2, AgentChoices.DISMISS_TEXT)))[0])
    }

    // §9.2(#1009): 「답변 안 함」 — 내 텍스트 글일 때만, 답과 가운데 먼저 온 것이 이긴다. 새 질문이 오면 앞 카드는 닫힌다.
    @Test fun dismissedAndReplacedCards() {
        val dismissed = AgentChoices.cards(listOf(agent(1), agent(2, "한 줄 더"), me(3, " 답변안함. "), me(4, "1")))[0]!!
        assertEquals(AgentChoices.State.Dismissed, dismissed.state)
        assertEquals(2, dismissed.by)
        assertEquals(AgentChoices.State.Open, AgentChoices.cards(listOf(agent(1), person(2, "답변 안 함")))[0]!!.state, "남의 「답변 안 함」은 닫지 않는다")
        assertEquals(AgentChoices.State.Open, AgentChoices.cards(listOf(agent(1), me(2, "답변 안 함", attachment = true)))[0]!!.state, "첨부는 글이 아니다")
        val replaced = AgentChoices.cards(listOf(agent(1), agent(2, "다시 묻습니다.\n\n[답변 필요] 하나만 선택\n1. 가\n2. 나"), me(3, "1")))
        assertNull(replaced[0], "새 질문이 대신한다")
        assertEquals(AgentChoices.State.Answered(listOf(1)), replaced[1]!!.state)
        assertEquals(2, replaced[1]!!.by)
        assertNull(AgentChoices.cards(listOf(agent(1), agent(2, "**[직접 답변]** 서버 주소를 알려 주세요.")))[0], "직접 답변 질문도 앞 카드를 대신한다")
        assertEquals(AgentChoices.State.Open, AgentChoices.cards(listOf(agent(1), me(2, question)))[0]!!.state, "내 글의 머리줄은 질문이 아니다")
    }

    // §9.2 보낼 글 — 공유 벡터 `dismissCompose`(웹 `composeDismiss`). 보낸 글은 다시 「답변 안 함」으로 판정된다(왕복).
    @Test fun dismissComposeVectors() {
        val cases = fixture["dismissCompose"] as List<*>
        assertTrue(cases.size >= 6, "dismissCompose 벡터가 6개 이상")
        val kinds = mutableSetOf<String>()
        for (c in cases) {
            c as Map<*, *>
            val name = c["name"] as String
            val question = c["question"] as Map<*, *>?
            val kind = if (question == null) "none" else question["kind"] as String
            val sent = if (question == null) {
                AgentChoices.DISMISS_TEXT // 질문을 모르면 한 줄만
            } else if (kind == "choice") {
                AgentChoices.composeDismiss(
                    if (question["mode"] == "many") AgentChoices.Mode.MANY else AgentChoices.Mode.ONE,
                    (question["count"] as Number).toInt(),
                )
            } else {
                AgentChoices.composeDismissAsk(question["ask"] as String)
            }
            kinds += kind
            assertEquals(c["expected"] as String, sent, name)
            assertTrue(AgentChoices.isDismiss(sent), "$name — 왕복")
        }
        assertEquals(setOf("choice", "ask", "none"), kinds)
    }

    // §9.2 — 선택 카드의 인용 줄에는 선택지 라벨이 실리지 않는다(승인 문구가 내 글에 들어가지 않게). 인용 꼴은 답 판정으로 읽히지 않는다.
    @Test fun dismissQuoteCarriesNoOptionLabel() {
        val choices = AgentChoices.parse("**[답변 필요]** 하나만 선택\n1. (권장) #39 relay 머지\n2. 보류")!!
        val sent = AgentChoices.composeDismiss(choices.mode, choices.items.size)
        assertEquals("> [답변 필요] 하나만 선택 · 2개\n답변 안 함", sent)
        for (item in choices.items) assertTrue(!sent.contains(item.label), item.label)
        assertNull(AgentChoices.answer(choices, sent))
        assertTrue(AgentChoices.isDismiss(sent))
    }

    // §9.2 — 공유 벡터 `dismiss`(웹 `isDismissReply`).
    @Test fun dismissVectors() {
        val cases = fixture["dismiss"] as List<*>
        assertTrue(cases.size >= 18, "dismiss 벡터가 18개 이상")
        assertTrue(cases.any { (it as Map<*, *>)["expected"] == true } && cases.any { (it as Map<*, *>)["expected"] == false })
        for (c in cases) {
            c as Map<*, *>
            val text = c["text"] as String
            assertEquals(c["expected"] as Boolean, AgentChoices.isDismiss(text), "isDismiss('${text.replace("\n", "\\n").replace("\t", "\\t")}')")
        }
    }

    // §9.5 — 공유 벡터 `stickySince`(2026-12-10 00:00 KST, 밀리초). `received_at`(초) → 밀리초 변환도 같은 경계를 지켜야 한다.
    @Test fun stickySinceVector() {
        assertEquals(fixture["stickySince"] as Long, AgentChoices.STICKY_SINCE_MS)
        assertEquals(AgentChoices.STICKY_SINCE_MS, MessageSchema.receivedAtMs(1_796_828_400.0))
        assertEquals(AgentChoices.STICKY_SINCE_MS - 1, MessageSchema.receivedAtMs(1_796_828_399.999))
        assertEquals(AgentChoices.STICKY_SINCE_MS + 5, MessageSchema.receivedAtMs(1_796_828_400.005))
        assertNull(MessageSchema.receivedAtMs(null))
        assertNull(MessageSchema.receivedAtMs(0.0))
        assertNull(MessageSchema.receivedAtMs(Double.NaN))
    }

    /** `stickyState` 기대값·판정 결과를 같은 모양으로: 상태 이름 + 고른 번호(answered) + 답한 글의 **벡터 entries 위치**(`by`). */
    private data class Verdict(val state: String, val numbers: List<Int>?, val by: Int?)

    // §9.1 — 공유 벡터 `stickyState`(웹 `choiceState`): {state, numbers?, by?} 만 비교한다. Android 타임라인에는 시스템 줄이 없어
    // [VectorTimeline] 이 그 entry 를 건너뛴다 — 벡터의 `index` 는 걸러 낸 목록의 위치로 옮기고, 결과의 `by` 는 벡터 위치로 되돌려 비교한다.
    @Test fun stickyStateVectors() {
        val cases = (fixture["stickyState"] as List<*>).map { it as Map<*, *> }
        assertTrue(cases.size >= 35, "stickyState 벡터가 35개 이상")
        for (state in listOf("open", "answered", "dismissed")) {
            assertTrue(cases.any { (it["expected"] as Map<*, *>?)?.get("state") == state }, "stickyState 에 $state 사례")
        }
        assertTrue(cases.any { it["expected"] == null }, "stickyState 에 null 사례")
        assertTrue(
            cases.any { c -> (c["entries"] as List<*>).any { e -> ((e as Map<*, *>)["ts"] as Long?)?.let { it < AgentChoices.STICKY_SINCE_MS } == true } },
            "stickyState 에 시작 시점 전(ts) 사례",
        )
        assertTrue(cases.any { c -> (c["entries"] as List<*>).any { e -> (e as Map<*, *>)["kind"] == "system" } }, "stickyState 에 시스템 줄 사례")
        for (c in cases) {
            val name = c["name"] as String
            val timeline = VectorTimeline(c["entries"] as List<*>)
            // 시스템 줄을 가리키는 index 는 Android 타임라인에 없는 글이다 → 카드 없음(웹도 null).
            val at = timeline.messageIndex((c["index"] as Long).toInt())
            val card = if (at == null) null else AgentChoices.cardAt(timeline.messages, at)
            val got = card?.let { found ->
                val state = found.state
                Verdict(
                    state = when (state) {
                        AgentChoices.State.Open -> "open"
                        is AgentChoices.State.Answered -> "answered"
                        AgentChoices.State.Dismissed -> "dismissed"
                    },
                    numbers = (state as? AgentChoices.State.Answered)?.numbers,
                    by = found.by?.let { timeline.vectorIndex[it] },
                )
            }
            val want = (c["expected"] as Map<*, *>?)?.let { expected ->
                Verdict(
                    state = expected["state"] as String,
                    numbers = (expected["numbers"] as List<*>?)?.map { (it as Long).toInt() },
                    by = (expected["by"] as Long?)?.toInt(),
                )
            }
            assertEquals(want, got, "[$name]")
            // `cards` 도 같은 판정이다(대화방 화면이 쓰는 길).
            if (at != null) assertEquals(card, AgentChoices.cards(timeline.messages)[at], "[$name] cards")
        }
    }

    // [VectorTimeline]: 시스템 줄을 건너뛰어도 위치가 어긋나지 않는다 — 벡터 위치 ↔ Android 타임라인 위치.
    @Test fun vectorTimelineMapsIndicesAcrossSkippedSystemLines() {
        fun entry(kind: String, body: String, isAgent: Boolean = false, isMe: Boolean = false, ts: Long? = null): Map<String, Any?> {
            val raw = linkedMapOf<String, Any?>("kind" to kind, "body" to body, "isAgent" to isAgent, "isService" to false, "isMe" to isMe)
            if (ts != null) raw["ts"] = ts
            return raw
        }
        val timeline = VectorTimeline(
            listOf(
                entry("system", "입장"),
                entry("text", question, isAgent = true, ts = AgentChoices.STICKY_SINCE_MS),
                entry("system", "입장"),
                entry("text", "3", isMe = true),
            ),
        )
        assertEquals(2, timeline.messages.size)
        assertEquals(listOf(1, 3), timeline.vectorIndex)
        assertNull(timeline.messageIndex(0), "시스템 줄은 Android 타임라인에 없다")
        assertEquals(0, timeline.messageIndex(1))
        assertEquals(1, timeline.messageIndex(3))
        assertEquals(AgentChoices.STICKY_SINCE_MS, timeline.messages[0].receivedAtMs)
        assertNull(timeline.messages[1].receivedAtMs, "ts 가 없는 entry 는 시각 모름(§9 규칙)")
        assertFalse(timeline.messages[0].mine)
        val card = AgentChoices.cardAt(timeline.messages, 0)!!
        assertEquals(AgentChoices.State.Answered(listOf(3)), card.state)
        assertEquals(1, card.by, "Android 타임라인 위치")
        assertEquals(3, timeline.vectorIndex[card.by!!], "벡터 entries 위치")
    }

    @Test fun onlyAgentTextMessagesGetCards() {
        val cards = AgentChoices.cards(
            listOf(
                person(1, question),
                me(2, question),
                MessageUi(3, "gongmyoung-ab12", question, mine = false, attachment = true),
                MessageUi(4, "bot-seoseo-1", question, mine = false),
            ),
        )
        assertEquals(listOf(null, null, null), cards.take(3))
        assertEquals(AgentChoices.State.Open, cards[3]!!.state, "옛 bot-<node> 기기도 에이전트")
    }

    // §6(#671 PR D): 머리줄 없는 끝 목록은 단서어가 있어도 카드가 아니다.
    @Test fun unheadedTrailingListGetsNoCard() {
        val v1Style = "어떻게 할까요? 권장: 2번\n1. 유지\n2. 롤백\n3. 보류"
        assertNull(AgentChoices.parse(v1Style))
        assertNull(AgentChoices.cards(listOf(agent(1, v1Style)))[0])
        assertEquals(true, AgentChoices.parse(question)!!.explicit)
    }

    // §6.1(ccc-node#2700): 알림 전용 서비스 봇(플릿 알림)의 명시 블록도 카드 — ok/hold 를 눌러 고른다.
    @Test fun serviceBotExplicitBlockIsACard() {
        val alert = "#69pgri ⏰ 재통지 1/3 #6c9kzj (action) — 아래에서 고르거나 답하면 멈춥니다.\n\n[답변 필요] 하나만 선택\n1. ok 6c9kzj\n2. hold 6c9kzj"
        val fleet = MessageUi(1, "fleet-bot", alert, mine = false)
        val card = AgentChoices.cards(listOf(fleet))[0]!!
        assertEquals(AgentChoices.State.Open, card.state)
        assertEquals(AgentChoices.Mode.ONE, card.choices.mode)
        assertEquals(listOf("ok 6c9kzj", "hold 6c9kzj"), card.choices.items.map { it.label })
        val sent = AgentChoices.compose(setOf(2), card.choices.items.map { it.label })
        assertEquals("2. hold 6c9kzj", sent)
        assertEquals(AgentChoices.State.Answered(listOf(2)), AgentChoices.cards(listOf(fleet, me(2, sent)))[0]!!.state)
        assertNull(AgentChoices.cards(listOf(MessageUi(1, "fleet-bot", "알림\n1. 하나\n2. 둘", mine = false)))[0])
        assertNull(AgentChoices.cards(listOf(MessageUi(1, "jungin-ef56", alert, mine = false)))[0], "사람 글은 카드가 아니다")
    }

    @Test fun earlierAnsweredAndLaterOpenCoexist() {
        val cards = AgentChoices.cards(listOf(agent(1), me(2, "1"), agent(3)))
        assertEquals(AgentChoices.State.Answered(listOf(1)), cards[0]!!.state)
        assertEquals(AgentChoices.State.Open, cards[2]!!.state)
    }
}

/**
 * 공유 벡터 entries({kind, body, isAgent, isService, isMe, ts?}) → Android 타임라인(`MessageUi` 목록). RoomListAnswerTest 도 쓴다.
 * Android 타임라인(`messages`)은 저장된 글·첨부만이라 시스템 줄(`kind: system`)은 애초에 없다 → 건너뛴다(규격 §2 「저장된 메시지」와 같은 뜻).
 * 건너뛰면 위치가 밀리므로 두 방향의 위치를 함께 둔다: [messageIndex](벡터 `index` → 타임라인 위치) · [vectorIndex](타임라인 위치 → 벡터 위치,
 * 결과의 `by` 를 벡터 기대값과 비교할 때). `ts`(epoch 밀리초, 없을 수 있다)는 `receivedAtMs` 로 — 없으면 null(시각 모름 = §9 규칙).
 */
internal class VectorTimeline(entries: List<*>) {
    /** 타임라인 위치 → 벡터 entries 위치. */
    val vectorIndex: List<Int>
    val messages: List<MessageUi>

    init {
        val kept = ArrayList<Int>()
        val out = ArrayList<MessageUi>()
        entries.forEachIndexed { i, raw ->
            raw as Map<*, *>
            val kind = raw["kind"] as String
            if (kind == "system") return@forEachIndexed
            val mine = raw["isMe"] == true
            val sender = when {
                mine -> "owner-iphone-27a879"
                raw["isAgent"] == true -> "bot-gongmyoung"
                raw["isService"] == true -> "fleet-bot"
                else -> "jungin-iphone-1b89e3"
            }
            kept += i
            out += MessageUi(
                seq = i + 1L, sender = sender, text = raw["body"] as String, mine = mine, attachment = kind == "attachment",
                receivedAtMs = raw["ts"] as Long?,
            )
        }
        vectorIndex = kept
        messages = out
    }

    /** 벡터 entries 위치 → 타임라인 위치. 건너뛴 줄(시스템 줄)이나 범위 밖이면 null. */
    fun messageIndex(vector: Int): Int? = vectorIndex.indexOf(vector).takeIf { it >= 0 }
}

/** 테스트 전용 최소 JSON 읽개: 객체 → Map, 배열 → List, 문자열 → String, 정수 → Long, true/false → Boolean, null → null. */
internal class MiniJson(private val s: String) {   // alert-refs AlertRefsTest 도 쓴다
    private var i = 0

    fun parse(): Any? {
        val v = value()
        ws()
        check(i == s.length) { "trailing data at $i" }
        return v
    }

    private fun ws() {
        while (i < s.length && s[i] in " \t\r\n") i++
    }

    private fun value(): Any? {
        ws()
        check(i < s.length) { "unexpected end" }
        return when (val c = s[i]) {
            '{' -> obj()
            '[' -> arr()
            '"' -> str()
            't' -> lit("true", true)
            'f' -> lit("false", false)
            'n' -> lit("null", null)
            else -> if (c == '-' || c in '0'..'9') num() else error("unexpected '$c' at $i")
        }
    }

    private fun lit(word: String, v: Any?): Any? {
        check(s.startsWith(word, i)) { "bad literal at $i" }
        i += word.length
        return v
    }

    private fun num(): Long {
        val start = i
        if (s[i] == '-') i++
        while (i < s.length && s[i] in '0'..'9') i++
        return s.substring(start, i).toLong()
    }

    private fun str(): String {
        i++ // "
        val sb = StringBuilder()
        while (true) {
            check(i < s.length) { "unterminated string" }
            val c = s[i++]
            when (c) {
                '"' -> return sb.toString()
                '\\' -> {
                    when (val e = s[i++]) {
                        'n' -> sb.append('\n')
                        'r' -> sb.append('\r')
                        't' -> sb.append('\t')
                        'b' -> sb.append('\b')
                        'f' -> sb.append('\u000C')
                        '/' -> sb.append('/')
                        '\\' -> sb.append('\\')
                        '"' -> sb.append('"')
                        'u' -> {
                            sb.append(s.substring(i, i + 4).toInt(16).toChar())
                            i += 4
                        }
                        else -> error("bad escape \\$e at $i")
                    }
                }
                else -> sb.append(c)
            }
        }
    }

    private fun arr(): List<Any?> {
        i++ // [
        val out = ArrayList<Any?>()
        ws()
        if (s[i] == ']') { i++; return out }
        while (true) {
            out += value()
            ws()
            when (s[i++]) {
                ',' -> continue
                ']' -> return out
                else -> error("expected , or ] at ${i - 1}")
            }
        }
    }

    private fun obj(): Map<String, Any?> {
        i++ // {
        val out = LinkedHashMap<String, Any?>()
        ws()
        if (s[i] == '}') { i++; return out }
        while (true) {
            ws()
            check(s[i] == '"') { "expected key at $i" }
            val k = str()
            ws()
            check(s[i++] == ':') { "expected : at ${i - 1}" }
            out[k] = value()
            ws()
            when (s[i++]) {
                ',' -> continue
                '}' -> return out
                else -> error("expected , or } at ${i - 1}")
            }
        }
    }
}
