// 질문 관리번호 · 여러 질문 열림(규격 AGENT-CHOICES-V1 §10, #1039) — 웹·iOS 와 같은 공유 벡터 `archive/native-mls/tests/fixtures/agent-choices-vectors.json` 의
// `multiSince` · `multiStaleMs` · `multiState` · `multiRoomList` · `quoteRef` · `quoteCompose` · `supersede` 를 그대로 돌린다(기대값을 옮겨 적지 않는다).
// JSON 읽개는 AgentChoicesTest.kt 끝의 `MiniJson` 을 쓴다.
package com.seoyoon_family.hande.core

import java.io.File
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.test.fail

class AgentChoicesMultiTest {
    private val fixture: Map<*, *> by lazy {
        var dir: File? = File(".").absoluteFile
        while (dir != null) {
            val f = File(dir, "archive/native-mls/tests/fixtures/agent-choices-vectors.json")
            if (f.isFile) return@lazy MiniJson(f.readText(Charsets.UTF_8)).parse() as Map<*, *>
            dir = dir.parentFile
        }
        fail("agent-choices-vectors.json not found above ${File(".").absolutePath}")
    }

    private fun cases(group: String, atLeast: Int): List<Map<*, *>> {
        val list = (fixture[group] as List<*>? ?: fail("fixture must have a $group array")).map { it as Map<*, *> }
        assertTrue(list.size >= atLeast, "$group: at least $atLeast cases (got ${list.size})")
        return list
    }

    private fun stateName(state: AgentChoicesMulti.MultiState): String = when (state) {
        AgentChoicesMulti.MultiState.Open -> "open"
        is AgentChoicesMulti.MultiState.Answered -> "answered"
        AgentChoicesMulti.MultiState.Dismissed -> "dismissed"
        AgentChoicesMulti.MultiState.Superseded -> "superseded"
        AgentChoicesMulti.MultiState.Closed -> "closed"
    }

    // §10.7 — 공유 벡터 `multiSince`(2026-12-13 00:00 KST, 밀리초) · `multiStaleMs`(7일). `received_at`(초) → 밀리초 변환도 같은 경계를 지킨다.
    @Test fun constantsMatchVectors() {
        assertEquals(fixture["multiSince"] as Long, AgentChoicesMulti.MULTI_SINCE_MS)
        assertEquals(fixture["alertSince"] as Long, AgentChoicesMulti.ALERT_SINCE_MS)
        assertEquals(fixture["multiStaleMs"] as Long, AgentChoicesMulti.STALE_MS)
        assertEquals(
            LocalDateTime.of(2026, 12, 13, 0, 0),
            LocalDateTime.ofInstant(Instant.ofEpochMilli(AgentChoicesMulti.MULTI_SINCE_MS), ZoneId.of("Asia/Seoul")),
        )
        assertTrue(AgentChoicesMulti.MULTI_SINCE_MS > AgentChoices.STICKY_SINCE_MS, "§10 시작 시점은 §9 시작 시점 뒤")
        assertEquals(AgentChoicesMulti.MULTI_SINCE_MS, MessageSchema.receivedAtMs(1_797_087_600.0))
        assertEquals(AgentChoicesMulti.MULTI_SINCE_MS - 1, MessageSchema.receivedAtMs(1_797_087_599.999))
    }

    // §10.4 — 공유 벡터 `multiState`(웹 `questionStates` · iOS `multiStates`): §10 질문마다 {state, numbers?, by?}. 같은 판정이 카드(`cards`·`cardAt`)로도 나온다.
    @Test fun multiStateVectors() {
        val all = cases("multiState", 40) + cases("alertState", 20) // §11(#1269)
        for (state in listOf("open", "answered", "dismissed", "superseded", "closed")) {
            assertTrue(all.any { c -> (c["expected"] as List<*>).any { (it as Map<*, *>)["state"] == state } }, "multiState has a $state case")
        }
        for (c in all) {
            val name = c["name"] as String
            val timeline = MultiTimeline(c["entries"] as List<*>)
            val messages = timeline.messages
            val got = AgentChoicesMulti.multiStates(messages)
            val expected = (c["expected"] as List<*>).map { it as Map<*, *> }
            assertEquals(expected.size, got.size, "[$name] number of §10 questions")
            val cards = AgentChoices.cards(messages)
            for (want in expected) {
                val vectorIndex = (want["index"] as Long).toInt()
                val at = timeline.messageIndex(vectorIndex) ?: fail("[$name] expected index $vectorIndex is not a stored message")
                val result = got[at] ?: fail("[$name] no state for index $vectorIndex")
                val state = want["state"] as String
                assertEquals(state, stateName(result.state), "[$name] state at $vectorIndex")
                val wantNumbers = (want["numbers"] as List<*>?)?.map { (it as Long).toInt() }
                assertEquals(wantNumbers, (result.state as? AgentChoicesMulti.MultiState.Answered)?.numbers, "[$name] numbers at $vectorIndex")
                assertEquals((want["by"] as Long?)?.toInt(), result.by?.let { timeline.vectorIndex[it] }, "[$name] by at $vectorIndex")
                // 같은 판정이 카드로: 선택 카드 글만 카드가 있고, superseded·closed 는 카드 없음(§9.1 의 closed 와 같다).
                val choices = AgentChoices.parse(messages[at].text)
                val wantCard = if (choices == null) null else when (val s = result.state) {
                    AgentChoicesMulti.MultiState.Open -> AgentChoices.Card(choices, AgentChoices.State.Open)
                    is AgentChoicesMulti.MultiState.Answered -> AgentChoices.Card(choices, AgentChoices.State.Answered(s.numbers.orEmpty()), by = result.by)
                    AgentChoicesMulti.MultiState.Dismissed -> AgentChoices.Card(choices, AgentChoices.State.Dismissed, by = result.by)
                    else -> null
                }
                assertEquals(wantCard, cards[at], "[$name] card at $vectorIndex")
                assertEquals(cards[at], AgentChoices.cardAt(messages, at), "[$name] cardAt agrees with cards at $vectorIndex")
            }
        }
    }

    // §10.6 — 공유 벡터 `multiRoomList`(웹 `roomQuestions` · iOS `openTurns(…).filter(multi)`): 열린 §10 질문, 오래된 것 먼저.
    @Test fun multiRoomListVectors() {
        val all = cases("multiRoomList", 8) + cases("alertRoomList", 1) // §11(#1269)
        assertTrue(all.any { c -> (c["expected"] as List<*>).any { (it as Map<*, *>)["stale"] == true } }, "multiRoomList has a stale case")
        for (c in all) {
            val name = c["name"] as String
            val messages = MultiTimeline(c["entries"] as List<*>).messages
            val now = c["now"] as Long
            val open = AgentChoicesMulti.openTurns(messages, now)
            val turns = open.filter { it.multi }
            val expected = (c["expected"] as List<*>).map { it as Map<*, *> }
            assertEquals(expected.size, turns.size, "[$name] count")
            for ((turn, want) in turns.zip(expected)) {
                (want["seq"] as Long?)?.let { assertEquals(it, turn.turn.seq, "[$name] seq") }
                assertEquals(want["stale"] as Boolean, turn.stale, "[$name] stale")
                assertEquals(messages[turn.turn.index].seq, turn.turn.seq, "[$name] turn points at the question message")
                when (val t = turn.turn) {
                    is AgentChoices.Turn.Choice -> {
                        assertEquals("choice", want["kind"], "[$name] kind")
                        assertEquals(want["mode"], if (t.answer.mode == AgentChoices.Mode.ONE) "one" else "many", "[$name] mode")
                        assertEquals((want["count"] as Long).toInt(), t.answer.count, "[$name] count")
                        assertEquals((want["number"] as Long).toInt(), t.answer.number, "[$name] number")
                        assertEquals(want["label"] as String, t.answer.label, "[$name] label")
                    }
                    is AgentChoices.Turn.Ask -> {
                        assertEquals("ask", want["kind"], "[$name] kind")
                        assertEquals(want["ask"] as String, t.ask, "[$name] ask")
                    }
                    // §7.2(#1058): 허락 요청은 §10 질문이 아니다(`multi` = false) — 위 `filter { it.multi }` 를 지나면 안 된다.
                    is AgentChoices.Turn.Approval -> fail("[$name] an approval turn is never a §10 question")
                }
            }
            // 방 목록·도크의 한 개짜리 길(`openTurn`·`roomAnswer`·`roomAsk`)은 가장 오래된 열린 차례다(§10.6).
            val first = open.firstOrNull()?.turn
            assertEquals(first, AgentChoices.openTurn(messages), "[$name] openTurn = oldest")
            assertEquals((first as? AgentChoices.Turn.Choice)?.answer, AgentChoices.roomAnswer(messages), "[$name] roomAnswer = oldest choice")
            if (first is AgentChoices.Turn.Ask) assertEquals(first.ask, AgentChoices.roomAsk(messages), "[$name] roomAsk = oldest ask")
        }
    }

    // §10.3 — 공유 벡터 `quoteRef`(웹 `quoteRef`): 답장 인용 v2 머리의 `#seq` + 글 앞 인용 줄을 뗀 본문.
    @Test fun quoteRefVectors() {
        val all = cases("quoteRef", 15)
        assertTrue(all.any { (it["expected"] as Map<*, *>)["seq"] == null } && all.any { (it["expected"] as Map<*, *>)["seq"] != null })
        for (c in all) {
            val text = c["text"] as String
            val want = c["expected"] as Map<*, *>
            assertEquals(
                AgentChoicesMulti.QuoteRef(want["seq"] as Long?, want["body"] as String),
                AgentChoicesMulti.quoteRef(text),
                "quoteRef('${text.replace("\n", "\\n")}')",
            )
        }
    }

    // §10.3 — 공유 벡터 `quoteCompose`(웹 `composeQuoted`): 카드가 보내는 번호 인용. 보낸 글을 `quoteRef` 로 읽으면 같은 번호·본문(왕복).
    @Test fun quoteComposeVectors() {
        val all = cases("quoteCompose", 10)
        for (c in all) {
            val name = c["name"] as String
            val question = c["question"] as Map<*, *>
            val quoted = if (question["kind"] == "ask") {
                AgentChoicesMulti.QuotedQuestion.Ask(question["ask"] as String)
            } else {
                AgentChoicesMulti.QuotedQuestion.Choice(
                    if (question["mode"] == "many") AgentChoices.Mode.MANY else AgentChoices.Mode.ONE,
                    (question["count"] as Long).toInt(),
                )
            }
            val seq = c["seq"] as Long?
            val body = c["body"] as String
            val got = AgentChoicesMulti.composeQuoted(c["sender"] as String? ?: "", seq, quoted, body)
            assertEquals(c["expected"] as String, got, "[$name]")
            if (seq != null) assertEquals(AgentChoicesMulti.QuoteRef(seq, body), AgentChoicesMulti.quoteRef(got), "[$name] roundtrip")
        }
    }

    // §10.5 — 공유 벡터 `supersede`(웹 `supersedeOf`): 「대체」 줄 → {seqs, previous} 또는 null.
    @Test fun supersedeVectors() {
        val all = cases("supersede", 20)
        assertTrue(all.any { it["expected"] == null } && all.any { it["expected"] != null })
        for (c in all) {
            val text = c["text"] as String
            val want = (c["expected"] as Map<*, *>?)?.let { e ->
                AgentChoicesMulti.Supersede((e["seqs"] as List<*>).map { it as Long }, e["previous"] as Boolean)
            }
            assertEquals(want, AgentChoicesMulti.supersede(text), "supersede('${text.replace("\n", "\\n")}')")
        }
    }

    // ---- 화면이 기대는 몇 가지(벡터 밖) ----

    private val cardA = "결과를 정리했습니다.\n\n**[답변 필요]** 하나만 선택\n1. (권장) A안으로 진행\n2. B안으로 진행\n3. 보류"
    private val cardB = "배포 시점을 정해 주세요.\n\n**[답변 필요]** 하나만 선택\n1. (권장) 지금 배포\n2. 내일 배포"
    private val ask = "조사했습니다.\n\n**[직접 답변]** 처리 상태를 알려 주세요."
    private fun agent(seq: Long, text: String, at: Long? = null) = MessageUi(seq, "bot-alpha", text, mine = false, receivedAtMs = at)
    private fun me(seq: Long, text: String) = MessageUi(seq, "owner-phone", text, mine = true)

    /** §10.6 단축키(§3.1): 대상 = 열린 선택 카드 가운데 가장 최근 것 — 대화방은 `cards` 에서 마지막 open 카드를 고른다. */
    @Test fun keyboardTargetIsTheLatestOpenCard() {
        val cards = AgentChoices.cards(listOf(agent(4821, cardA), agent(4822, ask), agent(4823, cardB), me(4824, "안녕")))
        assertEquals(AgentChoices.State.Open, cards[0]?.state)
        assertNull(cards[1], "직접 답변 글은 선택 카드가 아니다")
        assertEquals(AgentChoices.State.Open, cards[2]?.state)
        assertEquals(2, cards.indexOfLast { it?.state == AgentChoices.State.Open })
    }

    /** §10.3: [보내기]·[답변 안 함]·「답 쓰기」가 보내는 번호 인용은 그 질문 하나만 닫는다 — 앞 질문이라도. */
    @Test fun numberedRepliesCloseOnlyTheirQuestion() {
        val first = agent(4821, cardA)
        val second = agent(4822, cardB)
        val pick = AgentChoicesMulti.composeQuoted(
            AgentActors.displayName(first.sender), 4821, AgentChoicesMulti.QuotedQuestion.Choice(AgentChoices.Mode.ONE, 3), "2. B안으로 진행",
        )
        val picked = AgentChoices.cards(listOf(first, second, me(4823, pick)))
        assertEquals(AgentChoices.State.Answered(listOf(2)), picked[0]?.state)
        assertEquals(2, picked[0]?.by)
        assertEquals(AgentChoices.State.Open, picked[1]?.state, "뒤 질문은 열린 채")
        val skip = AgentChoicesMulti.composeQuoted("", 4821, AgentChoicesMulti.QuotedQuestion.Choice(AgentChoices.Mode.ONE, 3), AgentChoices.DISMISS_TEXT)
        assertEquals("> #4821: [답변 필요] 하나만 선택 · 3개\n\n답변 안 함", skip)
        assertEquals(AgentChoices.State.Dismissed, AgentChoices.cards(listOf(first, second, me(4823, skip)))[0]?.state)
        // 번호 없는 답(손으로 친 `1`)은 가장 최근에 열린 질문의 답이다.
        val plain = AgentChoices.cards(listOf(first, second, me(4823, "1")))
        assertEquals(AgentChoices.State.Open, plain[0]?.state)
        assertEquals(AgentChoices.State.Answered(listOf(1)), plain[1]?.state)
        // 직접 답변 「답 쓰기」의 답장(iOS `testAskReplyComposesNumberedQuote` 와 같은 글) — 앱 답장과 같은 꼴로 읽힌다.
        val reply = AgentChoicesMulti.composeQuoted("에이전트", 4822, AgentChoicesMulti.QuotedQuestion.Ask("처리 상태를 알려 주세요."), "접수 완료")
        assertEquals("> 에이전트 #4822: [직접 답변] 처리 상태를 알려 주세요.\n\n접수 완료", reply)
        assertEquals(4822L, ReplyQuote.parse(reply)?.seq)
        assertEquals("접수 완료", ReplyQuote.visibleText(reply))
        val answered = AgentChoicesMulti.openTurns(listOf(agent(4821, cardA), agent(4822, ask), me(4823, reply)))
        assertEquals(listOf(4821L), answered.map { it.turn.seq }, "직접 답변 질문만 닫혔다")
    }

    /** §10.2 · §10.6: 시작 시점 전의 에이전트 질문은 §9 그대로(새 질문이 대신함) — 열린 차례 목록에는 `multi = false` 로, 번호 없이. */
    @Test fun questionsBeforeMultiSinceKeepSection9() {
        val before = AgentChoicesMulti.MULTI_SINCE_MS - 60_000
        val legacy = listOf(agent(10, cardA, before), agent(11, cardB, before + 1))
        val cards = AgentChoices.cards(legacy)
        assertNull(cards[0], "§9: 새 질문이 대신한다")
        assertEquals(AgentChoices.State.Open, cards[1]?.state)
        val turns = AgentChoicesMulti.openTurns(legacy, now = before + 2)
        assertEquals(1, turns.size)
        assertEquals(11L, turns[0].turn.seq)
        assertEquals(false, turns[0].multi)
        assertTrue(AgentChoicesMulti.multiStates(legacy).isEmpty(), "§10 결과에 넣지 않는다")
        // 같은 글이 시작 시점 이후면 §10 — 둘 다 열린다.
        val multi = listOf(agent(10, cardA, AgentChoicesMulti.MULTI_SINCE_MS), agent(11, cardB, AgentChoicesMulti.MULTI_SINCE_MS + 1))
        val both = AgentChoicesMulti.openTurns(multi, now = AgentChoicesMulti.MULTI_SINCE_MS + 2)
        assertEquals(listOf(10L to true, 11L to true), both.map { it.turn.seq to it.multi })
        // 오래됨: 7일 이상이면 표시만(닫지 않는다). 시각을 모르는 글은 오래되지 않았다.
        assertEquals(listOf(true, false), AgentChoicesMulti.openTurns(multi, now = AgentChoicesMulti.MULTI_SINCE_MS + 1 + AgentChoicesMulti.STALE_MS - 1).map { it.stale })
        assertEquals(listOf(false), AgentChoicesMulti.openTurns(listOf(agent(12, cardA)), now = Long.MAX_VALUE).map { it.stale })
    }

    /** 복호화 실패 줄은 저장된 메시지로 세지 않는다(§2) — 질문도 답도 아니다. */
    @Test fun undecryptableRowsAreSkipped() {
        val broken = MessageUi(4823, "owner-phone", "1", mine = true, undecryptable = true)
        val turns = AgentChoicesMulti.openTurns(listOf(agent(4821, cardA), broken))
        assertEquals(1, turns.size)
        assertNotNull(turns[0].turn as? AgentChoices.Turn.Choice)
    }
}

/**
 * §10 벡터 entries({kind, body, isAgent, isService, isMe, seq?, sender?, ts?}) → Android 타임라인(`MessageUi`). seq 는 벡터의 `seq`(질문 번호로 쓰인다),
 * 없으면 겹치지 않는 임시 번호. 보낸 기기는 `isMe`·`isService`·`isAgent`·`sender` 로 정한다 — 에이전트 둘(`agent-a`·`agent-b`)은 같은 actor(`bot`)의 다른 기기라
 * 「대체」의 같은 보낸 사람(기기) 판정을 가른다(iOS 테스트와 같은 배정). 시스템 줄은 Android 타임라인에 없어 건너뛰고, 위치를 두 방향으로 둔다([VectorTimeline] 과 같다).
 */
internal class MultiTimeline(entries: List<*>) {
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
            check(kind == "text" || kind == "attachment") { "unknown vector entry kind $kind" }
            val mine = raw["isMe"] == true
            val sender = when {
                mine -> "owner-phone"
                raw["isService"] == true -> "fleet-bot"
                raw["isAgent"] == true -> if (raw["sender"] == "agent-b") "bot-beta" else "bot-alpha"
                else -> "guest-phone"
            }
            kept += i
            out += MessageUi(
                seq = raw["seq"] as Long? ?: (1_000_000L + i), sender = sender, text = raw["body"] as String, mine = mine,
                attachment = kind == "attachment", receivedAtMs = raw["ts"] as Long?,
            )
        }
        vectorIndex = kept
        messages = out
    }

    /** 벡터 entries 위치 → 타임라인 위치. 건너뛴 줄(시스템 줄)이나 범위 밖이면 null. */
    fun messageIndex(vector: Int): Int? = vectorIndex.indexOf(vector).takeIf { it >= 0 }
}
