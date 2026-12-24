// 글 하나를 무엇으로 그릴지(「A 둘레」, #1174): 말풍선 · 보고서 카드 · 질문 카드. 웹 `ui.js` bubble · iOS Core `MessageShape` 와 같은 판정이다.
// - 답을 기다리는 질문은 글까지 카드 한 장에 담는다. 나머지 글이 보고서면 그 글은 보고서 카드로 위에 따로 선다.
// - 답한 질문은 머리줄만 뺀 보통 말풍선이다. 닫힌 선택지는 질문이 아니라 보통 글이다.
// 방 화면이 글마다 한 번 만들어 줄(`ui/MessageRow.kt`)과 이어 쓴 글(`MessageRuns`)에 넘긴다. android.* · Compose · `ui` 를 쓰지 않는다 → JVM 테스트(MessageShapeTest).
package com.seoyoon_family.hande.core

data class MessageShape(
    /** 남이 보낸 에이전트의 글인가(알림 전용 서비스 봇은 아니다). */
    val agent: Boolean,
    /** 글 전체. 에이전트의 글이면 끝의 스킬 줄(#887)을 뗀 것이다. */
    val body: String,
    /** 카드 밖(말풍선이나 보고서 카드)에 보일 글. 카드나 허락 기록이 글을 대신하면 null. */
    val text: String?,
    /** 답이 쓴 스킬 이름. */
    val skills: List<String> = emptyList(),
    val turn: Turn? = null,
    val report: Report? = null,
    /** 선택지가 든 글을 카드에 나눠 담을 조각. */
    val layout: AgentQuestionCard.Layout? = null,
    /** 답장 글의 인용(#880) — 이때 [text] 는 인용을 뺀 내 글이다. */
    val reply: ReplyQuote.Parsed? = null,
    /** 질문이나 허락 요청에 답한 사람의 글이면 그 질문. */
    val answer: Answer? = null,
) {
    /** 글에 걸린 질문. */
    sealed interface Turn {
        /** 봇의 허락 요청(#1058). */
        data class Approval(val status: AgentApproval.Status) : Turn
        data class Choices(val card: AgentChoices.Card) : Turn
        /** 「직접 답변」의 질문 한 줄. */
        data class Ask(val question: String) : Turn
    }

    enum class Report {
        /** 에이전트의 긴 답(제목 · 표 · 코드가 있거나 12줄 초과, #954). */
        AGENT,

        /** 플릿 알림(ALERT-REFS-V1 §3): 노드 알림(`[노드] #번호` 머리)은 길이와 상관없이, 릴레이가 만든 글은 긴 것만. */
        ALERT,
    }

    /**
     * 답한 글의 첫 줄과 그 답: 인용 줄 대신 어느 질문인지([source] — 「Q301」 · 「#11 새 기기를 가족 방에 초대」)를 적는다. 누르면 [seq] 글로 간다.
     * [picks] = 고른 답(한 줄에 하나). 비어 있으면 손으로 쓴 답이고, 그 글은 [MessageShape.text] 에 있다.
     */
    data class Answer(val seq: Long, val source: String, val picks: List<String>)

    /** 질문 카드에 담을 글 한 덩이: 에이전트의 글은 서식 [blocks], 알림 봇의 글은 풀지 않은 [plain]([blocks] 가 null). [question] = 굵게 보일 질문. */
    data class CardText(val blocks: List<AgentMarkdown.Block>?, val plain: String = "", val question: Boolean = false)

    /** 답을 기다리는가 — 말풍선이 아니라 카드로 보인다. */
    val asking: Boolean get() = asks(turn)

    /** 말풍선이나 보고서 카드가 있는가. 답을 기다리는 질문은 글이 카드 밖에 남을 때만 둘 다 보인다. */
    val bubble: Boolean get() = !asking || text != null

    /** 알림의 질문: 알림 글까지 카드 한 장이다. 에이전트의 보고서는 한 열을 다 쓰는 카드라 질문 카드를 그 아래에 둔다. */
    val alertAsks: Boolean get() = report == Report.ALERT && asking && layout != null

    /** 보고서 카드가 접힌 채로 오는가(오너 2026-12-24 — 어느 방에서나, 읽는 이가 손대기 전). 답을 기다리는 알림은 글이 곧 질문이라 펼쳐 둔다. */
    val startsFolded: Boolean get() = report != null && !alertAsks

    /** 카드의 「복사」 · 「공유」가 담는 글: 플릿 알림은 끝의 ok/hold 블록을 뗀다(그 답은 플릿 알림 방에서만 뜻이 있다). 접힌 줄의 제목도 여기서 고른다. */
    val shared: String get() = if (report == Report.ALERT) AlertRefs.shareText(body) else body

    /**
     * 카드 밖의 글을 서식 블록으로 — null 이면 평문으로 그린다: 사람과 알림 봇의 글, 서식이 없는 말풍선, 상한([AgentMarkdown.MAX_SOURCE])을 넘는 글.
     * 직접 답변을 기다리는 보고서에서는 그 줄이 아래 카드에 있으므로 뺀다.
     */
    fun blocks(): List<AgentMarkdown.Block>? {
        if (!agent || text == null) return null
        if (report == null) return AgentMarkdown.blocksIfMarkdown(text)
        if (text.length > AgentMarkdown.MAX_SOURCE) return null
        return AgentMarkdown.parseBlocks(text).filterNot { turn is Turn.Ask && it is AgentMarkdown.Block.Ask }
    }

    /**
     * 선택지나 「답 쓰기」 위의 질문 글. 질문 둘레의 글은 카드 밖(말풍선 · 보고서 카드)에 보이지 않을 때만 담는다.
     * 알림의 질문([alertAsks])에는 쓰지 않는다 — 알림 글이 통째로 카드에 들어간다.
     */
    fun questionTexts(): List<CardText> = when (turn) {
        is Turn.Choices -> {
            val above = layout?.above?.takeIf { text == null && it.isNotEmpty() }
            listOfNotNull(above?.let(::words)) + layout?.parts.orEmpty().map { line(it.text, question = it.main) }
        }
        is Turn.Ask -> askTexts(turn.question)
        else -> emptyList()
    }

    /** 선택지 아래에 이어진 글. 카드 밖에 보이면 null. */
    fun belowText(): CardText? = layout?.below?.takeIf { text == null && it.isNotEmpty() }?.let(::words)

    /** [number] 번 선택지에 딸린 들여쓴 글. */
    fun noteUnder(number: Int): CardText? = layout?.more?.get(number)?.takeIf { it.isNotEmpty() }?.let(::words)

    private fun words(text: String) = if (agent) CardText(AgentMarkdown.parseBlocks(text)) else CardText(null, text)

    /** 줄 안의 서식만 푸는 한 문단. */
    private fun line(text: String, question: Boolean) =
        if (agent) CardText(listOf(AgentMarkdown.Block.Paragraph(text)), question = question) else CardText(null, text, question)

    /** 「직접 답변」 줄은 모두 질문이고, 나머지 글은 그 사이에 순서대로 둔다. */
    private fun askTexts(question: String): List<CardText> {
        // 블록으로 나누지 않는 글(알림 봇 · 상한을 넘는 글)은 말풍선에 그대로 있다.
        if (!agent || body.length > AgentMarkdown.MAX_SOURCE) return listOf(line(question, question = true))
        val out = mutableListOf<CardText>()
        var rest = emptyList<AgentMarkdown.Block>()
        for (block in AgentMarkdown.parseBlocks(body)) {
            if (block !is AgentMarkdown.Block.Ask) {
                if (text == null) rest = rest + block
                continue
            }
            if (rest.isNotEmpty()) out += CardText(rest)
            rest = emptyList()
            out += line(block.text, question = true)
        }
        if (rest.isNotEmpty()) out += CardText(rest)
        return out
    }

    companion object {
        /** 에이전트의 글인가 — 내 글 · 사람 · 알림 전용 서비스 봇은 아니다. */
        private fun byAgent(m: MessageUi): Boolean = !m.mine && AgentActors.isAgentDevice(m.sender)

        /**
         * [approval] = 이 허락 요청의 상태(`AgentApproval.states`) · [card] = 선택지 카드(`AgentChoices.cards` — 닫힌 것은 null) ·
         * [ask] = 열린 직접 답변의 질문 · [answered] = 이 글이 답한 허락 요청(`AgentApproval.answers`).
         */
        fun of(
            m: MessageUi, approval: AgentApproval.Status? = null, card: AgentChoices.Card? = null, ask: String? = null,
            answered: AgentApproval.Answer? = null,
        ): MessageShape {
            val agent = byAgent(m)
            if (m.attachment || m.undecryptable) return MessageShape(agent, m.text, m.text)
            if (!agent) return ofPerson(m, card, ask, answered)
            val split = AgentSkills.split(m.text)
            if (approval != null) return MessageShape(agent = true, split.body, text = null, turn = Turn.Approval(approval))
            val layout = card?.let { AgentQuestionCard.layout(split.body) }
            val turn = card?.let { Turn.Choices(it) } ?: ask?.let { Turn.Ask(it) }
            // 질문은 카드에 따로 보이므로 나머지 글로만 정한다.
            val report = if (AgentMarkdown.isReport(layout?.around ?: split.body)) Report.AGENT else null
            // 상한을 넘는 글은 블록으로 나누지 않아 질문만 골라 담을 수 없다 — 글은 말풍선에 남긴다.
            val inCard = turn is Turn.Ask && report == null && split.body.length <= AgentMarkdown.MAX_SOURCE
            val text = if (layout != null) shown(layout, turn, report) else split.body.takeUnless { inCard }
            return MessageShape(agent = true, split.body, text, split.skills, turn, report, layout)
        }

        /** 사람과 알림 봇의 글. 카드가 될 수 있는 것은 알림 봇의 글뿐이다(`AgentChoices.isAgentText`). */
        private fun ofPerson(m: MessageUi, card: AgentChoices.Card?, ask: String?, answered: AgentApproval.Answer?): MessageShape {
            val alert = AlertRefs.isFleetDevice(m.sender) && (AlertRefs.isNodeAlert(m.text) || AgentMarkdown.isReport(m.text))
            val report = if (alert) Report.ALERT else null
            val layout = card?.let { AgentQuestionCard.layout(m.text) }
            val turn = card?.let { Turn.Choices(it) } ?: ask?.let { Turn.Ask(it) }
            // 알림 카드는 인용 상자로 나누지 않는다.
            val reply = if (alert) null else ReplyQuote.parse(m.text)
            // 알림 봇은 남의 질문에 답하지 않는다.
            val quoted = if (AgentActors.isServiceDevice(m.sender)) null else AgentQuestionCard.answer(m.text)
            val answer = answered?.let { Answer(it.seq, Strings.approvalAnswerLine(it.request), listOf(if (it.allowed) Strings.approvalAllow else Strings.approvalDeny)) }
                ?: quoted?.let { Answer(it.seq, Strings.questionNumber(it.seq), it.picks.orEmpty()) }
            val text = if (layout != null) shown(layout, turn, report) else quoted?.body ?: reply?.text ?: m.text
            return MessageShape(agent = false, m.text, text, turn = turn, report = report, layout = layout, reply = reply, answer = answer)
        }

        /** 보내는 중이거나 보내지 못한 내 글. */
        fun outgoing(text: String, answered: AgentApproval.Answer? = null): MessageShape =
            of(MessageUi(seq = 0, sender = "", text = text, mine = true), answered = answered)

        /** 선택지가 든 글에서 카드 밖에 보일 글: 답한 뒤에는 머리줄만 뺀 글, 기다리는 동안에는 보고서나 알림에 남는 글뿐이다. */
        private fun shown(layout: AgentQuestionCard.Layout, turn: Turn?, report: Report?): String? = when {
            !asks(turn) -> layout.plain
            report == Report.ALERT -> layout.rest
            report == Report.AGENT -> layout.around
            else -> null
        }

        private fun asks(turn: Turn?): Boolean = when (turn) {
            is Turn.Approval -> turn.status.state == AgentApproval.State.OPEN
            is Turn.Choices -> turn.card.state == AgentChoices.State.Open
            is Turn.Ask -> true
            null -> false
        }
    }
}
