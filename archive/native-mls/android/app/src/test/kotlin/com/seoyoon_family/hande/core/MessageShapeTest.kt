// 글 하나를 말풍선 · 보고서 카드 · 질문 카드 가운데 무엇으로 그리는가(「A 둘레」, #1174) — 웹 `ui.js` bubble · iOS `MessageShapeTests` 와 같은 판정.
// 낱개 규칙(마크다운 · 스킬 줄 · 답장 머리 · 알림 번호 · 카드에 담을 조각)은 각자의 테스트와 공유 벡터가 본다.
// 여기서는 그 규칙들이 얽힌 곳을 고정한다 — 누구의 글인가, 무엇으로 보고서를 가르는가, 카드가 열리면 무엇이 말풍선에서 빠지는가.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class MessageShapeTest {
    /** 공유 벡터와 같은 기기의 글 하나([VectorTimeline]). [who] = 벡터의 `isAgent` · `isService` · `isMe`, 없으면 다른 사람. */
    private fun from(who: String?, text: String, kind: String = "text"): MessageUi {
        val entry = buildMap<String, Any> {
            put("kind", kind)
            put("body", text)
            if (who != null) put(who, true)
        }
        return VectorTimeline(listOf(entry)).messages.single()
    }

    private fun agent(text: String) = from("isAgent", text)
    private fun fleet(text: String) = from("isService", text)
    private fun mine(text: String) = from("isMe", text)
    private fun person(text: String) = from(null, text)
    private fun cards(text: String) = person(text).copy(sender = "card-bot")

    /** 서식 없는 글 [n]줄(빈 줄 없음). */
    private fun lines(n: Int) = (1..n).joinToString("\n") { "${it}번째 줄" }
    private fun hasAsk(shape: MessageShape) = shape.blocks().orEmpty().any { it is AgentMarkdown.Block.Ask }
    private fun card(text: String, state: AgentChoices.State = AgentChoices.State.Open) = AgentChoices.Card(assertNotNull(AgentChoices.parse(text)), state)
    private fun approval(text: String, state: AgentApproval.State) = AgentApproval.Status(assertNotNull(AgentApproval.request(text)), state, null)

    private val report = "## 보고\n\n| 항목 | 값 |\n|---|---|\n| a | 1 |"
    private val choices = "**[답변 필요]** 하나만 선택\n1. (권장) 둥근 로고\n2. 네모난 로고"
    private val question = "예약 번호를 알려 주세요."
    private val ask = "**[직접 답변]** $question"
    private val alert = "[거실 서버] #k3m9x2 저장 공간 85%"
    private val reply = "> 엄마 #12: 내일 몇 시에 와?\n\n7시쯤!"

    // ---- 보통 글

    @Test fun plainAgentAnswerIsAnOrdinaryBubble() {
        val shape = MessageShape.of(agent("네, 켰습니다.\n\n📘 gh-pr-flow"))
        assertTrue(shape.agent)
        assertEquals("네, 켰습니다.", shape.text)
        assertEquals("네, 켰습니다.", shape.shared, "스킬 줄은 「복사」와 접힌 줄에도 없다")
        assertEquals(listOf("gh-pr-flow"), shape.skills)
        assertNull(shape.report)
        assertNull(shape.blocks(), "서식이 없는 글은 평문으로 그린다")
        assertFalse(shape.asking)
        assertTrue(shape.bubble)
        assertFalse(MessageShape.of(agent("네, 켰습니다.").copy(mine = true)).agent, "내 글이면 기기와 상관없이 에이전트의 글이 아니다")
    }

    @Test fun peopleAndServiceBotsKeepTheirTextAsIs() {
        val text = "## 결과\n- **하나**\n\n📘 gh-pr-flow"
        assertEquals(MessageShape.Report.AGENT, MessageShape.of(agent(text)).report, "에이전트가 쓰면 보고서인 글")
        for (m in listOf(person(text), mine(text), cards(text))) {
            val shape = MessageShape.of(m)
            assertFalse(shape.agent, m.sender)
            assertEquals(text, shape.text, m.sender)
            assertEquals(emptyList(), shape.skills, m.sender)
            assertNull(shape.report, m.sender)
            assertNull(shape.blocks(), m.sender)
        }
    }

    @Test fun replyIsSplitForBubblesButNotForAgents() {
        for (m in listOf(person(reply), mine(reply), cards(reply))) {
            val shape = MessageShape.of(m)
            assertEquals(12L, shape.reply?.seq, m.sender)
            assertEquals("7시쯤!", shape.text, m.sender)
            assertNull(shape.answer, "다른 글에 단 답장은 질문의 답이 아니다")
        }
        assertNull(MessageShape.of(agent(reply)).reply)
        assertEquals(reply, MessageShape.of(agent(reply)).text)
    }

    /** 첨부 자리의 글(파일 이름)과 복호화하지 못한 글은 해석하지 않는다. */
    @Test fun attachmentsAndUnreadableTextAreNeverInterpreted() {
        for (text in listOf("$reply\n\n## 제목\n\n📘 gh-pr-flow", alert, ask)) for (who in listOf("isAgent", "isService", "isMe", null)) {
            for (m in listOf(from(who, text, kind = "attachment"), from(who, text).copy(undecryptable = true))) {
                val shape = MessageShape.of(m, ask = question)
                assertEquals(MessageShape(agent = who == "isAgent", body = text, text = text), shape, "$who ${text.take(12)}")
                assertTrue(shape.bubble)
            }
        }
    }

    // ---- 보고서(#954)

    @Test fun reportIsJudgedAfterTheSkillLineIsRemoved() {
        val short = MessageShape.of(agent("${lines(12)}\n\n📘 gh-pr-flow · wiki-record"))
        assertEquals(listOf("gh-pr-flow", "wiki-record"), short.skills)
        assertNull(short.report, "12줄은 보고서가 아니다 — 스킬 줄까지 세면 13줄이 된다")
        val long = MessageShape.of(agent("${lines(13)}\n\n📘 gh-pr-flow"))
        assertEquals(MessageShape.Report.AGENT, long.report)
        assertEquals(lines(13), long.shared)
        assertEquals(listOf<AgentMarkdown.Block>(AgentMarkdown.Block.Paragraph(lines(13))), long.blocks(), "서식이 없어도 카드는 블록으로 그린다")
    }

    @Test fun reportOverTheSourceLimitHasNoBlocks() {
        fun ofLength(n: Int) = lines(13).let { it + "\n" + "가".repeat(n - it.length - 1) }
        assertNotNull(MessageShape.of(agent(ofLength(AgentMarkdown.MAX_SOURCE))).blocks())
        val over = MessageShape.of(agent(ofLength(AgentMarkdown.MAX_SOURCE + 1)))
        assertEquals(MessageShape.Report.AGENT, over.report, "상한을 넘어도 카드다")
        assertNull(over.blocks(), "블록 없이 평문 카드")
    }

    @Test fun alertCardIsForNodeAlertsAndLongRelayText() {
        assertEquals(MessageShape.Report.ALERT, MessageShape.of(fleet(alert)).report, "노드 알림은 짧아도")
        assertNull(MessageShape.of(fleet("#a1b2c3 ✅ #k3m9x2 ok 접수 11:15")).report, "회신 확인은 말풍선")
        assertEquals(MessageShape.Report.ALERT, MessageShape.of(fleet("#d1g3st 📋 다이제스트\n${lines(12)}")).report, "릴레이 글은 긴 것만")
        for (m in listOf(cards(alert), agent(alert), person(alert), mine(alert))) assertNull(MessageShape.of(m).report, m.sender)
        val quoted = MessageShape.of(fleet("> 하람 #12: 지난 알림\n\n${lines(13)}"))
        assertEquals(MessageShape.Report.ALERT, quoted.report)
        assertNull(quoted.reply, "카드는 인용 상자로 나누지 않는다")
        assertNotNull(MessageShape.of(fleet("> 하람 #12: 지난 알림\n\n짧은 글")).reply, "카드가 아니면 말풍선 규칙 그대로")
    }

    @Test fun alertIsSharedWithoutItsReplyBlock() {
        val text = "$alert\n\n[답변 필요] 하나만 선택\n1. ok k3m9x2\n2. hold k3m9x2"
        assertEquals(alert, MessageShape.of(fleet(text)).shared)
        assertEquals(text, MessageShape.of(agent(text)).shared, "같은 블록이 에이전트 글 끝에 있으면 떼지 않는다")
    }

    // ---- 선택지 카드

    /** 열린 질문은 글까지 카드 한 장, 답한 질문은 머리줄만 뺀 말풍선, 닫힌 질문은 원문 그대로. */
    @Test fun openQuestionTakesItsTextIntoTheCard() {
        val text = "로고를 골라 주세요.\n\n$choices"
        val open = MessageShape.of(agent("$text\n\n📘 gh-pr-flow"), card = card(text))
        assertTrue(open.asking)
        assertFalse(open.bubble)
        assertNull(open.text, "글이 모두 카드 안에 있다")
        assertEquals("로고를 골라 주세요.", open.layout?.question)
        assertEquals(listOf("gh-pr-flow"), open.skills)
        for (state in listOf(AgentChoices.State.Answered(listOf(1)), AgentChoices.State.Dismissed)) {
            val done = MessageShape.of(agent(text), card = card(text, state))
            assertFalse(done.asking)
            assertTrue(done.bubble)
            assertEquals("로고를 골라 주세요.\n\n1. (권장) 둥근 로고\n2. 네모난 로고", done.text)
        }
        val closed = MessageShape.of(agent(text))
        assertNull(closed.turn)
        assertEquals(text, closed.text)
    }

    /** 보고서에 든 질문: 나머지 글은 보고서 카드에, 질문은 그 아래 카드에. 질문과 선택지만으로는 보고서가 되지 않는다. */
    @Test fun reportKeepsItsOwnCardAboveTheQuestion() {
        val text = "$report\n\n로고를 골라 주세요.\n\n$choices\n\n내일 바꿉니다."
        val open = MessageShape.of(agent(text), card = card(text))
        assertEquals(MessageShape.Report.AGENT, open.report)
        assertEquals("$report\n\n내일 바꿉니다.", open.text)
        assertTrue(open.asking && open.bubble)
        assertFalse(open.alertAsks)
        val done = MessageShape.of(agent(text), card = card(text, AgentChoices.State.Answered(listOf(2))))
        assertEquals(MessageShape.Report.AGENT, done.report)
        assertEquals("$report\n\n로고를 골라 주세요.\n\n1. (권장) 둥근 로고\n2. 네모난 로고\n\n내일 바꿉니다.", done.text)

        val many = "로고를 골라 주세요.\n\n**[답변 필요]** 여러 개 선택 가능\n" + (1..9).joinToString("\n") { "$it. 로고 $it\n   설명 $it" }
        assertTrue(AgentMarkdown.isReport(many), "줄 수만 보면 보고서다")
        assertNull(MessageShape.of(agent(many), card = card(many)).report)
    }

    /** 플릿 알림은 알림 글도 카드에 들어간다 — 그 글에서 머리줄과 선택지만 뺀다. */
    @Test fun alertGoesIntoTheCardWithItsText() {
        val text = "$alert\n일주일 안에 가득 찹니다.\n\n**[답변 필요]** 하나만 선택\n1. ok k3m9x2\n2. hold k3m9x2"
        val open = MessageShape.of(fleet(text), card = card(text))
        assertTrue(open.alertAsks)
        assertEquals("$alert\n일주일 안에 가득 찹니다.", open.text)
        assertFalse(MessageShape.of(fleet(text), card = card(text, AgentChoices.State.Answered(listOf(1)))).alertAsks)
        // 다른 알림 봇의 질문은 보고서가 아니라서 글이 모두 카드 안에 있다.
        val other = MessageShape.of(cards(text), card = card(text))
        assertNull(other.report)
        assertNull(other.text)
        assertFalse(other.alertAsks)
    }

    /** 보고서 카드는 접힌 채로 온다(오너 2026-12-24). 질문이 든 보고서도 접힌다 — 질문은 아래 카드에 남는다. 알림의 질문만 답할 때까지 펼쳐 둔다. */
    @Test fun reportsStartFolded() {
        assertTrue(MessageShape.of(agent(report)).startsFolded)
        assertTrue(MessageShape.of(fleet(alert)).startsFolded)
        assertFalse(MessageShape.of(agent("짧은 답")).startsFolded, "보고서가 아니면 접을 것이 없다")
        val asking = "$report\n\n로고를 골라 주세요.\n\n$choices"
        assertTrue(MessageShape.of(agent(asking), card = card(asking)).startsFolded)
        val alertAsking = "$alert\n\n[답변 필요] 하나만 선택\n1. ok k3m9x2\n2. hold k3m9x2"
        assertFalse(MessageShape.of(fleet(alertAsking), card = card(alertAsking)).startsFolded)
        assertTrue(MessageShape.of(fleet(alertAsking), card = card(alertAsking, AgentChoices.State.Answered(listOf(1)))).startsFolded)
    }

    // ---- 직접 답변

    @Test fun directAnswerTakesTheTextIntoTheCard() {
        val text = "예약을 마무리하려면 하나가 더 필요합니다.\n$ask"
        val open = MessageShape.of(agent(text), ask = question)
        assertTrue(open.asking)
        assertFalse(open.bubble)
        assertEquals(text, open.body, "카드가 나머지 글을 여기서 읽는다")
        val closed = MessageShape.of(agent(text))
        assertFalse(closed.asking)
        assertEquals(text, closed.text)
        assertTrue(hasAsk(closed))
    }

    /** 보고서면 글은 보고서 카드에 있고, 그 줄만 아래의 카드로 옮긴다. */
    @Test fun askLineLeavesTheReportCardWhileItIsOpen() {
        val text = "$report\n\n$ask"
        val open = MessageShape.of(agent(text), ask = question)
        assertEquals(MessageShape.Report.AGENT, open.report)
        assertEquals(text, open.text)
        assertFalse(hasAsk(open))
        assertEquals(2, open.blocks()?.size, "제목과 표는 남는다")
        assertTrue(hasAsk(MessageShape.of(agent(text))))
    }

    /** 블록으로 나누지 않는 글(알림 봇 · 상한을 넘는 글)에서는 질문만 골라 담을 수 없다 — 말풍선이 사라지면 안 된다. */
    @Test fun askLineStaysInTextThatIsNotSplit() {
        for (m in listOf(cards(ask), fleet(ask), agent("$ask\n\n" + "가".repeat(AgentMarkdown.MAX_SOURCE)))) {
            val shape = MessageShape.of(m, ask = question)
            assertTrue(shape.asking && shape.bubble, m.sender)
            assertEquals(m.text, shape.text, m.sender)
        }
    }

    // ---- 카드에 담을 글

    private fun paragraph(text: String, question: Boolean = false) = MessageShape.CardText(listOf(AgentMarkdown.Block.Paragraph(text)), question = question)

    /** 글이 카드 안에만 있으면 앞뒤의 글을 모두 담고, 보고서 카드에 이미 보이는 글은 되풀이하지 않는다. */
    @Test fun cardHoldsTheTextThatIsNotShownOutside() {
        val asks = "예산은 그대로입니다.\n\n숙소를 골라 주세요. 둘 다 취소할 수 있습니다.\n\n**[답변 필요]** 하나만 선택\n" +
            "1. 바다 앞\n   - 아침 포함\n2. 역 앞\n\n금요일까지 정하면 됩니다."
        val question = listOf(paragraph("숙소를 골라 주세요.", question = true), paragraph("둘 다 취소할 수 있습니다."))
        val open = MessageShape.of(agent(asks), card = card(asks))
        assertEquals(listOf(paragraph("예산은 그대로입니다.")) + question, open.questionTexts())
        assertEquals(paragraph("금요일까지 정하면 됩니다."), open.belowText())
        assertTrue(open.noteUnder(1)?.blocks?.single() is AgentMarkdown.Block.Items)
        assertNull(open.noteUnder(2))

        val long = "$report\n\n$asks"
        val under = MessageShape.of(agent(long), card = card(long))
        assertEquals(MessageShape.Report.AGENT, under.report)
        assertEquals(question, under.questionTexts())
        assertNull(under.belowText())

        val bot = MessageShape.of(cards(asks), card = card(asks))
        assertEquals(listOf("예산은 그대로입니다.", "숙소를 골라 주세요.", "둘 다 취소할 수 있습니다."), bot.questionTexts().map { it.plain })
        assertTrue(bot.questionTexts().all { it.blocks == null }, "알림 봇의 글은 서식을 풀지 않는다")
        assertEquals("금요일까지 정하면 됩니다.", bot.belowText()?.plain)
        assertTrue(MessageShape.of(agent("네, 켰습니다.")).questionTexts().isEmpty())
    }

    @Test fun directAnswerCardKeepsTheOrderOfItsText() {
        val more = "좌석 번호도 알려 주세요."
        val text = "하나가 더 필요합니다.\n\n$ask\n\n표에 적혀 있습니다.\n\n**[직접 답변]** $more"
        val asked = listOf(paragraph(question, question = true), paragraph(more, question = true))
        assertEquals(
            listOf(paragraph("하나가 더 필요합니다."), asked[0], paragraph("표에 적혀 있습니다."), asked[1]),
            MessageShape.of(agent(text), ask = question).questionTexts(),
        )
        assertEquals(asked, MessageShape.of(agent("$report\n\n$text"), ask = question).questionTexts(), "보고서에는 질문만")
        for (m in listOf(cards(ask), agent("$ask\n\n" + "가".repeat(AgentMarkdown.MAX_SOURCE)))) {
            val only = MessageShape.of(m, ask = question).questionTexts().single()
            assertTrue(only.question, m.sender)
        }
    }

    // ---- 허락 요청(#1058)

    @Test fun approvalReplacesTheText() {
        val text = "⚠️ 승인 필요 #12: 사진 정리\n대상: 가족 사진첩\n${lines(14)}\n답장: 「승인 12」 또는 「거절 12」 (owner 만)"
        for (state in AgentApproval.State.entries) {
            val shape = MessageShape.of(agent(text), approval = approval(text, state))
            assertEquals(state == AgentApproval.State.OPEN, shape.asking, "$state")
            assertEquals(state != AgentApproval.State.OPEN, shape.bubble, "답한 요청은 기록이 말풍선에 남는다 — $state")
            assertNull(shape.report, "$state")
            assertNull(shape.text, "$state")
        }
        assertEquals(text, MessageShape.of(person(text)).text, "사람이 옮겨 적은 글은 요청이 아니다")
    }

    // ---- 질문에 답한 글

    @Test fun answerNamesTheQuestionInsteadOfTheQuote() {
        val quote = "> 하람 #301: [답변 필요] 하나만 선택 · 3개"
        val picked = MessageShape.of(mine("$quote\n\n1. (권장) 웹부터\n3. 앱은 다음 주"))
        assertEquals(MessageShape.Answer(301L, "Q301", listOf("웹부터", "앱은 다음 주")), picked.answer)
        assertEquals(listOf("답변 안 함"), MessageShape.of(mine("$quote\n\n답변 안 함")).answer?.picks)
        // 손으로 쓴 답은 글로 보인다(앞의 빈 줄은 뗀다).
        for (gap in listOf("\n\n", "\n\n\n")) {
            val written = MessageShape.of(mine("> 하람 #302: [직접 답변] $question${gap}K7M2Q9 입니다"))
            assertEquals(MessageShape.Answer(302L, "Q302", emptyList()), written.answer)
            assertEquals("K7M2Q9 입니다", written.text)
        }
        assertNull(MessageShape.of(fleet("$quote\n\n1. 웹부터")).answer, "알림 봇은 답하지 않는다")
        assertNull(MessageShape.of(agent("$quote\n\n1. 웹부터")).answer)
    }

    @Test fun approvalAnswerNamesTheRequest() {
        val request = assertNotNull(AgentApproval.request("⚠️ 승인 필요 #11: 새 기기를 가족 방에 초대"))
        fun answer(allowed: Boolean) = MessageShape.of(mine("승인 11"), answered = AgentApproval.Answer(0, 7L, request, allowed)).answer
        assertEquals(MessageShape.Answer(7L, "#11 새 기기를 가족 방에 초대", listOf("허락")), answer(true))
        assertEquals(listOf("거절"), answer(false)?.picks)
        assertEquals("#12", Strings.approvalAnswerLine(assertNotNull(AgentApproval.request("⚠️ 승인 필요 #12"))), "요약이 없으면 번호만")
        assertNull(MessageShape.of(mine("승인 11")).answer, "앞에 요청이 없으면 보통 글이다")
    }

    /** 보내는 중인 글도 저장된 내 글과 같은 모양이다. */
    @Test fun outgoingLooksLikeMyMessage() {
        for (text in listOf("안녕", reply, "> 하람 #301: [답변 필요] 하나만 선택 · 3개\n\n1. (권장) 웹부터")) {
            assertEquals(MessageShape.of(mine(text)), MessageShape.outgoing(text), text.take(12))
        }
    }
}
