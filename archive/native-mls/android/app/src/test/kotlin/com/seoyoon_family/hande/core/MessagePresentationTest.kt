// 방 화면 한 줄의 판정(#1047 B-2, `MessagePresentation`). 낱개 규칙(마크다운 · 스킬 줄 · 답장 머리 · 알림 번호)은 각자의 테스트와 공유 벡터가 본다.
// 여기서는 그 규칙들이 얽힌 곳을 고정한다 — 누구의 글인가, 원문과 보일 글 중 무엇으로 판정하는가, 카드가 열리면 무엇이 빠지는가.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

class MessagePresentationTest {
    /** `MessageRow` 와 같은 순서 · 같은 인자로 13개 값을 낸다(화면에서는 그 인자가 `remember` 키다). */
    private class Row(m: MessageUi, hideAsk: Boolean = false) {
        val agent = MessagePresentation.isAgent(m)
        val fleetReport = MessagePresentation.isFleetReport(m)
        val reply = MessagePresentation.reply(m.text, agent, m.attachment, fleetReport)
        val skillSplit = MessagePresentation.skillSplit(m.text, agent, m.attachment)
        val shown = MessagePresentation.shown(m.text, reply, skillSplit)
        val markdown = MessagePresentation.markdown(shown, agent, m.attachment)
        val report = MessagePresentation.isReport(shown, agent, m.attachment)
        val reportBlocks = MessagePresentation.reportBlocks(shown, report, markdown)
        val askHidden = MessagePresentation.askHidden(hideAsk, agent, markdown)
        val bodyBlocks = MessagePresentation.visibleBlocks(markdown, askHidden)
        val shownReportBlocks = MessagePresentation.visibleBlocks(reportBlocks, askHidden)
        val reportText = MessagePresentation.reportText(shown, m.text, fleetReport)
        val askOnly = MessagePresentation.askOnly(askHidden, bodyBlocks)
    }

    private fun from(device: String, text: String) = MessageUi(seq = 1, sender = device, text = text, mine = false)
    private fun agent(text: String) = from("bot-gongmyoung", text)
    private fun fleet(text: String) = from("fleet-bot", text)
    private fun person(text: String) = from("mom-iphone-aaaaaa", text)
    private fun mine(text: String) = from("owner-phone", text).copy(mine = true)

    /** 서식 없는 글 [n]줄(빈 줄 없음). */
    private fun lines(n: Int) = (1..n).joinToString("\n") { "${it}번째 줄" }
    private fun hasAsk(blocks: List<AgentMarkdown.Block>?) = blocks.orEmpty().any { it is AgentMarkdown.Block.Ask }

    private val ask = "**[직접 답변]** 서버 주소를 알려 주세요."
    private val alert = "[서서] #7pdo6k 테스트 알림"

    @Test fun agentMeansSomeoneElsesAgentDevice() {
        assertTrue(Row(agent("확인했습니다.")).agent)
        assertFalse(Row(agent("확인했습니다.").copy(mine = true)).agent, "내 글이면 기기와 상관없이 아니다")
        assertFalse(Row(person("확인했어")).agent)
        for (bot in listOf("fleet-bot", "card-bot", "bunjang-bot", "insta-bot")) assertFalse(Row(from(bot, "알림")).agent, bot)
    }

    @Test fun plainAgentAnswerIsAnOrdinaryBubble() {
        val row = Row(agent("확인했습니다."), hideAsk = true)
        assertEquals("확인했습니다.", row.shown)
        assertEquals(emptyList(), row.skillSplit?.skills)
        assertNull(row.markdown)
        assertFalse(row.report)
        assertNull(row.reportBlocks)
        assertNull(row.bodyBlocks)
        assertFalse(row.askOnly, "블록이 없는 것과 본문이 비는 것은 다르다")
    }

    // ---- 사람 · 서비스 봇: 서식 · 스킬 줄 · 보고서로 풀지 않는다

    @Test fun peopleAndServiceBotsKeepTheirTextAsIs() {
        val text = "## 결과\n- **하나**\n\n📘 gh-pr-flow"
        assertTrue(Row(agent(text)).report, "에이전트가 쓰면 보고서인 글")
        for (m in listOf(person(text), mine(text), from("card-bot", text))) {
            val row = Row(m)
            assertNull(row.skillSplit, m.sender)
            assertEquals(text, row.shown, m.sender)
            assertNull(row.markdown, m.sender)
            assertFalse(row.report, m.sender)
            assertNull(row.shownReportBlocks, m.sender)
        }
    }

    // ---- 카드인가: 줄이 스스로 정하는 것(`report` · `fleetReport`)과 언제나 같다

    @Test fun cardsAreTheRowsThatDrawACard() {
        val rows = listOf(
            agent("확인했습니다."), agent("## 결과\n본문"), agent("## 결과\n본문").copy(mine = true), agent(lines(13)), agent(lines(12)), agent(lines(12) + "\n\n📘 gh-pr-flow"),
            person("## 결과\n본문"), person(lines(30)), fleet(alert), fleet("ok 받았습니다"), fleet(lines(30)), from("card-bot", lines(30)), mine(lines(30)),
        )
        for (m in rows) assertEquals(Row(m).run { report || fleetReport }, MessagePresentation.isCard(m), "${m.sender} ${m.text.take(20)}")
        assertTrue(rows.count { MessagePresentation.isCard(it) } >= 3)
    }

    // ---- 답장(#880)

    @Test fun replyIsSplitForBubblesButNotForAgents() {
        val text = "> 엄마 #12: 내일 몇 시에 와?\n\n7시쯤!"
        for (m in listOf(person(text), mine(text), from("card-bot", text))) {
            val row = Row(m)
            assertEquals(12L, row.reply?.seq, m.sender)
            assertEquals("7시쯤!", row.shown, m.sender)
        }
        val row = Row(agent(text))
        assertNull(row.reply)
        assertEquals(text, row.shown)
    }

    // ---- 스킬 줄(#887) · 보고서 카드(#954)

    @Test fun reportIsJudgedAfterTheSkillLineIsRemoved() {
        val row = Row(agent("${lines(12)}\n\n📘 gh-pr-flow · wiki-record"))
        assertEquals(listOf("gh-pr-flow", "wiki-record"), row.skillSplit?.skills)
        assertEquals(lines(12), row.shown)
        assertFalse(row.report, "12줄은 보고서가 아니다 — 스킬 줄까지 세면 13줄이 된다")
        val long = Row(agent("${lines(13)}\n\n📘 gh-pr-flow"))
        assertTrue(long.report)
        assertEquals(lines(13), long.reportText, "「복사」·「공유」 글에도 스킬 줄이 없다")
    }

    @Test fun reportCardReusesTheBlocksOrParsesPlainText() {
        val titled = Row(agent("## 결과\n좋습니다."))
        assertTrue(titled.report)
        assertNotNull(titled.markdown)
        assertSame(titled.markdown, titled.reportBlocks, "같은 글을 두 번 나누지 않는다")
        val plain = Row(agent(lines(13)))
        assertTrue(plain.report)
        assertNull(plain.markdown, "서식은 없다")
        assertEquals(listOf<AgentMarkdown.Block>(AgentMarkdown.Block.Paragraph(lines(13))), plain.reportBlocks)
        val bold = Row(agent("**완료**했습니다."))
        assertNotNull(bold.markdown)
        assertFalse(bold.report)
        assertNull(bold.reportBlocks, "보고서가 아니면 카드 블록도 없다")
    }

    @Test fun reportOverTheSourceLimitHasNoBlocks() {
        fun ofLength(n: Int) = lines(13).let { it + "\n" + "가".repeat(n - it.length - 1) }
        val fits = Row(agent(ofLength(AgentMarkdown.MAX_SOURCE)))
        assertTrue(fits.report)
        assertNotNull(fits.reportBlocks)
        val over = Row(agent(ofLength(AgentMarkdown.MAX_SOURCE + 1)))
        assertTrue(over.report, "상한을 넘어도 카드다")
        assertNull(over.reportBlocks, "블록 없이 평문 카드")
    }

    // ---- 플릿 알림 카드(ALERT-REFS-V1 §3)

    @Test fun fleetCardIsForNodeAlertsAndLongRelayText() {
        assertTrue(Row(fleet(alert)).fleetReport, "노드 알림은 짧아도")
        assertFalse(Row(fleet("#a1b2c3 ✅ #7pdo6k ok 접수 11:15")).fleetReport, "회신 확인은 말풍선")
        assertTrue(Row(fleet("#d1g3st 📋 다이제스트\n${lines(12)}")).fleetReport, "릴레이 글은 긴 것만")
        assertFalse(Row(fleet(alert).copy(undecryptable = true)).fleetReport)
        for (m in listOf(from("card-bot", alert), agent(alert), person(alert))) assertFalse(Row(m).fleetReport, m.sender)
    }

    @Test fun fleetCardShowsTheOriginalAndSharesWithoutTheReplyBlock() {
        val text = "$alert\n\n[답변 필요] 하나만 선택\n1. ok 7pdo6k\n2. hold 7pdo6k"
        val row = Row(fleet(text))
        assertTrue(row.fleetReport)
        assertFalse(row.report, "에이전트 보고서와는 다른 갈래")
        assertEquals(text, row.shown)
        assertNull(row.shownReportBlocks, "본문은 평문으로 그린다")
        assertEquals(alert, row.reportText)
        // 같은 블록이 에이전트 글 끝에 있으면 떼지 않는다.
        assertEquals(text, Row(agent(text)).reportText)
    }

    @Test fun fleetCardIsNotSplitIntoAReply() {
        val text = "> 서서 #12: 지난 알림\n\n${lines(13)}"
        val row = Row(fleet(text))
        assertTrue(row.fleetReport)
        assertNull(row.reply)
        assertEquals(text, row.shown)
        assertNotNull(Row(fleet("> 서서 #12: 지난 알림\n\n짧은 글")).reply, "카드가 아니면 말풍선 규칙 그대로")
    }

    // ---- 직접 답변 카드(#954 ④)

    @Test fun askLineLeavesTheBodyOnlyWhileItsCardIsOpen() {
        val text = "확인했습니다.\n\n$ask"
        val open = Row(agent(text), hideAsk = true)
        assertTrue(open.askHidden)
        assertEquals(listOf<AgentMarkdown.Block>(AgentMarkdown.Block.Paragraph("확인했습니다.")), open.bodyBlocks)
        assertFalse(open.askOnly)
        assertEquals(text, open.shown, "글 자체는 그대로다")
        val closed = Row(agent(text))
        assertFalse(closed.askHidden)
        assertSame(closed.markdown, closed.bodyBlocks)
        assertTrue(hasAsk(closed.bodyBlocks))
    }

    @Test fun askLineLeavesTheReportCardToo() {
        val open = Row(agent("## 결과\n좋습니다.\n\n$ask"), hideAsk = true)
        assertTrue(open.report)
        assertTrue(hasAsk(open.reportBlocks))
        assertFalse(hasAsk(open.shownReportBlocks))
        assertEquals(2, open.shownReportBlocks?.size, "제목과 문단은 남는다")
    }

    @Test fun askOnlyTextDrawsNoBubbleWhileItsCardIsOpen() {
        assertTrue(Row(agent(ask), hideAsk = true).askOnly)
        assertTrue(Row(agent("$ask\n\n📘 gh-pr-flow"), hideAsk = true).askOnly, "스킬 줄은 본문이 아니다")
        assertFalse(Row(agent(ask)).askOnly, "카드가 닫히면 말풍선으로 돌아온다")
    }

    @Test fun askLineStaysInTextThatIsNotDrawnAsBlocks() {
        // 알림 봇의 직접 답변도 카드는 열리지만 본문은 평문이라 뺄 블록이 없다. 상한을 넘는 에이전트 글도 같다 — 말풍선이 사라지면 안 된다.
        for (m in listOf(fleet(ask), person(ask), agent("$ask\n\n" + "가".repeat(AgentMarkdown.MAX_SOURCE)))) {
            val row = Row(m, hideAsk = true)
            assertFalse(row.askHidden, m.sender)
            assertFalse(row.askOnly, m.sender)
            assertEquals(m.text, row.shown, m.sender)
        }
    }

    // ---- 첨부

    @Test fun attachmentPlaceholderIsNeverInterpreted() {
        val quoted = "> 엄마 #12: 사진\n\n## 제목\n\n📘 gh-pr-flow"
        for (m in listOf(agent(quoted), person(quoted), mine(quoted), fleet(alert)).map { it.copy(attachment = true) }) {
            val row = Row(m, hideAsk = true)
            assertFalse(row.fleetReport, m.sender)
            assertNull(row.reply, m.sender)
            assertNull(row.skillSplit, m.sender)
            assertEquals(m.text, row.shown, m.sender)
            assertNull(row.markdown, m.sender)
            assertFalse(row.report, m.sender)
            assertFalse(row.askOnly, m.sender)
        }
    }
}
