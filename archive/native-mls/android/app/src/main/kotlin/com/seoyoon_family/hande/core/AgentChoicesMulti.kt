// 질문 관리번호 · 여러 질문 열림(규격 AGENT-CHOICES-V1 §10, family-messenger#1039) — android.* 없이 JVM 에서 도는 순수 로직(AgentChoicesMultiTest).
// 공유 벡터 `multiState` · `multiRoomList` · `quoteRef` · `quoteCompose` · `supersede` 가 웹(`agent-choices.js`)·iOS(`AgentChoicesMulti.swift`)와 같은 답을 고정한다.
//
// 시작 시점(`multiSince`, 2026-12-13 00:00 KST) 이후의 에이전트 질문은 새 질문이 와도 닫히지 않고 여럿 열린다. 질문의 관리번호는 그 글의 릴레이 seq(`Q<seq>`)이고,
// 답·「답변 안 함」은 답장 인용 v2(`> 이름 #seq: 요약` + 빈 줄, `ReplyQuote`)로 어느 질문의 것인지 싣는다. 번호 없는 답(손으로 친 `1`, 옛 앱)은 가장 최근에
// 열린 질문의 답이다. 알림 전용 서비스 봇 질문은 새 질문이 대신하되, 플릿 알림 카드는 알림 번호마다 따로 열린다(§11, #1269). 그 전의 에이전트 질문은 §9(`AgentChoices.cardAt` 의 기존 판정) 그대로다.
// 상태는 타임라인에서 계산하고 저장하지 않는다. 글 시각은 `MessageUi.receivedAtMs` — 동기화한 글은 릴레이 기록 시각이다(#1110, §9.6 · §10.7).
// 위치(`index`·`by`)는 Android 타임라인(`messages` — 저장된 글·첨부, seq 순) 의 위치다(§9 `Card.by` 와 같다).
package com.seoyoon_family.hande.core

object AgentChoicesMulti {
    // ---- 시작 시점 · 상수(§10.6 · §10.7) ----

    /** §10.7 시작 시점(공유 벡터 `multiSince`, epoch 밀리초) — 2026-12-13 00:00 KST. 에이전트 질문 글의 시각이 이 값 이상이면 §10, 그 전이면 §9. */
    const val MULTI_SINCE_MS = 1_797_087_600_000L

    /** §11 시작 시점(공유 벡터 `alertSince`, epoch 밀리초) — 2026-12-30 00:00 KST. 이 시각 이후의 플릿 알림 카드는 알림 번호마다 따로 열린다. */
    const val ALERT_SINCE_MS = 1_798_556_400_000L

    /** §10.6 「오래됨」 문턱 — 7일(공유 벡터 `multiStaleMs`). 자동으로 닫지 않는다. */
    const val STALE_MS = 7L * 24 * 60 * 60 * 1000

    /** §10.3 직접 답변 요약 상한 — 답장 인용(#728) 요약과 같다. 코드 포인트 단위(웹 `[...ask]` · iOS 유니코드 스칼라와 같다). */
    const val QUOTE_SNIPPET_LIMIT = 200

    /** 시각을 모르는 글(null)은 §10 으로 본다 — 시각이 있고 시작 시점보다 앞설 때만 §9 다(§10.7, `AgentChoices.isSticky` 와 같은 꼴). */
    internal fun isMultiEra(m: MessageUi): Boolean = m.receivedAtMs.let { it == null || it >= MULTI_SINCE_MS }

    private fun spaceOrTab(c: Char) = c == ' ' || c == '\t'

    // ---- 답이 가리키는 질문(§10.3, 공유 벡터 `quoteRef`) ----

    /**
     * 내 글이 가리키는 질문 번호와 답 본문. `seq` = 답장 인용 v2 머리의 `#seq`(없으면 null) — `ReplyQuote.parse`(봇 `reply_quote::parse` 와 같은 판정).
     * `body` = 글 앞의 인용 줄(왼쪽 스페이스·탭 뒤 `>`)과 공백뿐인 줄을 뗀 본문 — 답 판정·「답변 안 함」 판정은 이 글로 한다.
     */
    data class QuoteRef(val seq: Long?, val body: String)

    fun quoteRef(text: String): QuoteRef {
        val lines = text.replace("\r\n", "\n").split("\n")
        var start = 0
        while (start < lines.size && (AgentChoices.quoteLine(lines[start]) || AgentChoices.blankLine(lines[start]))) start++
        return QuoteRef(ReplyQuote.parse(text)?.seq, lines.subList(start, lines.size).joinToString("\n"))
    }

    // ---- 카드가 보내는 글(§10.3, 공유 벡터 `quoteCompose`) ----

    /** 인용에 싣는 질문의 종류 — 선택지 라벨은 싣지 않는다(§9.2 — 승인 문구가 내 글에 실리지 않게). */
    sealed class QuotedQuestion {
        data class Choice(val mode: AgentChoices.Mode, val count: Int) : QuotedQuestion()
        data class Ask(val ask: String) : QuotedQuestion()
    }

    private val ASK_GAPS = Regex("[ \\t${String(ReplyQuote.LINE_BREAKS)}]+")

    /**
     * `> 이름 #seq: 요약` + 빈 줄 + 본문(§10.3). 요약 = 선택 카드 `[답변 필요] 하나만 선택 · 3개`(many 는 「여러 개 선택」) · 직접 답변 `[직접 답변] <질문 한 줄>`
     * (연속 공백·줄바꿈 한 칸, 200 코드 포인트를 넘으면 자르고 `…`). 이름은 양끝 스페이스·탭을 떼고, 비었거나 `: `·줄바꿈([ReplyQuote.LINE_BREAKS])이 들어 있으면 `#seq` 만.
     * seq 를 모르면(null·0 이하) 지금 글 그대로 — 답은 본문만, 「답변 안 함」은 §9.2 옛 꼴(`AgentChoices.composeDismiss`·`composeDismissAsk`).
     */
    fun composeQuoted(name: String, seq: Long?, question: QuotedQuestion, body: String): String {
        if (seq == null || seq <= 0) {
            if (body.trim() != AgentChoices.DISMISS_TEXT) return body
            return when (question) {
                is QuotedQuestion.Choice -> AgentChoices.composeDismiss(question.mode, question.count)
                is QuotedQuestion.Ask -> AgentChoices.composeDismissAsk(question.ask)
            }
        }
        val summary = when (question) {
            is QuotedQuestion.Choice ->
                "[답변 필요] ${if (question.mode == AgentChoices.Mode.MANY) "여러 개 선택" else "하나만 선택"} · ${question.count}개"
            is QuotedQuestion.Ask -> "[직접 답변] ${askSnippet(question.ask)}"
        }
        val trimmed = name.trim { spaceOrTab(it) }
        val usable = trimmed.isNotEmpty() && ": " !in trimmed && trimmed.indexOfAny(ReplyQuote.LINE_BREAKS) < 0
        val label = if (usable) "$trimmed #$seq" else "#$seq"
        return "> $label: $summary\n\n$body"
    }

    /** 직접 답변 질문 한 줄: 연속 공백(스페이스·탭·[ReplyQuote.LINE_BREAKS]) → 한 칸, 양끝 공백 제거, [QUOTE_SNIPPET_LIMIT] 코드 포인트를 넘으면 자르고(끝 공백 제거) `…`. */
    private fun askSnippet(ask: String): String {
        val line = ask.replace(ASK_GAPS, " ").trim { it == ' ' }
        if (line.codePointCount(0, line.length) <= QUOTE_SNIPPET_LIMIT) return line
        return line.substring(0, line.offsetByCodePoints(0, QUOTE_SNIPPET_LIMIT)).trim { spaceOrTab(it) } + "…"
    }

    // ---- 「대체」 줄(§10.5, 공유 벡터 `supersede`) ----

    /** `seqs` = `Q<n>` 의 번호들(오름차순·중복 없음), `previous` = `직전`(바로 앞 내 열린 질문)이 있었는가. */
    data class Supersede(val seqs: List<Long>, val previous: Boolean)

    private const val SUPERSEDE_WORD = "대체"
    private const val PREVIOUS_WORD = "직전"

    /**
     * 펜스 밖 줄에서 `**`·`__` 를 모두 지우고 양끝 스페이스·탭을 뺀 글이 `대체` + (스페이스·탭) + `:` 로 시작하고, 나머지를 `,` 로 나눈 토큰(양끝 스페이스·탭 제거)이
     * **모두** `Q` + ASCII 숫자 1~18자(0보다 큼) 또는 `직전` 이면 대체 줄. 토큰 하나라도 다르면(빈 토큰 포함) 그 줄은 보통 글. 여러 줄은 합친다. 없으면 null.
     */
    fun supersede(text: String): Supersede? {
        if (!text.contains(SUPERSEDE_WORD)) return null
        val seqs = sortedSetOf<Long>()
        var previous = false
        var hit = false
        var fence = false
        for (raw in text.replace("\r\n", "\n").split("\n")) {
            if (AgentChoices.isFenceLine(raw)) {
                fence = !fence
                continue
            }
            if (fence) continue
            // 웹 `replaceAll('**', '')` 다음 `replaceAll('__', '')` 와 같은 순서(왼쪽부터 겹치지 않게).
            val line = raw.replace("**", "").replace("__", "").trim { spaceOrTab(it) }
            if (!line.startsWith(SUPERSEDE_WORD)) continue
            val rest = line.substring(SUPERSEDE_WORD.length).trimStart { spaceOrTab(it) }
            if (!rest.startsWith(":")) continue
            val found = ArrayList<Long>()
            var prev = false
            var ok = true
            for (part in rest.substring(1).split(",")) {
                val token = part.trim { spaceOrTab(it) }
                val n = questionNumber(token)
                when {
                    n != null -> found += n
                    token == PREVIOUS_WORD -> prev = true
                    else -> {
                        ok = false
                        break
                    }
                }
            }
            if (!ok) continue
            hit = true
            seqs += found
            previous = previous || prev
        }
        return if (hit) Supersede(seqs.toList(), previous) else null
    }

    /** `Q` + ASCII 숫자 1~18자이고 0보다 크면 그 수(대문자 `Q` 만), 아니면 null. */
    private fun questionNumber(token: String): Long? {
        if (token.length !in 2..19 || token[0] != 'Q') return null
        val digits = token.substring(1)
        if (!digits.all { it in '0'..'9' }) return null
        return digits.toLong().takeIf { it > 0 }
    }

    // ---- 상태(§10.4, 공유 벡터 `multiState`) ----

    /** §10 질문의 상태. */
    sealed class MultiState {
        data object Open : MultiState()
        /** 선택 카드는 고른 번호, 직접 답변은 null. */
        data class Answered(val numbers: List<Int>?) : MultiState()
        data object Dismissed : MultiState()
        /** 같은 보낸 사람의 「대체」 줄이 닫았다. */
        data object Superseded : MultiState()
        /** 알림 봇 질문 뒤에 새 질문이 왔다(하나 열림 질문). */
        data object Closed : MultiState()
    }

    /** `by` = 상태를 정한 글의 타임라인 위치(open 은 null). */
    data class MultiResult(val state: MultiState, val by: Int?)

    /** 훑는 동안 열려 있는 질문 하나. `choices` 가 null 이면 직접 답변 질문, `alert` = §11 카드의 알림 번호(알림 카드가 아니면 null). */
    private class OpenRow(val index: Int, val seq: Long, val sender: String, val single: Boolean, val alert: String?, val choices: AgentChoices?)

    /** §11 카드의 알림 번호: 시작 시점 이후 알림 봇 글의 ok/hold 블록. 아니면 null(하나 열림 질문). */
    private fun alertId(m: MessageUi, service: Boolean, choices: AgentChoices?): String? {
        if (!service || choices == null || m.receivedAtMs.let { it != null && it < ALERT_SINCE_MS }) return null
        return AlertRefs.cardId(m.text)
    }

    /**
     * §10 훑기에 드는 질문 글인가(§10.2): 시작 시점 이후 에이전트 질문 + 알림 봇 질문(§9.5 시작 시점 전 알림은 옛 §2 그대로).
     * 에이전트·알림 봇의 텍스트 글이면 참일 수 있다 — 질문인지는 따로 본다(`AgentChoices.isQuestion`).
     */
    internal fun inMulti(m: MessageUi): Boolean {
        if (!AgentChoices.isAgentText(m) || m.undecryptable) return false
        return if (AgentActors.isServiceDevice(m.sender)) AgentChoices.isSticky(m) else isMultiEra(m)
    }

    /**
     * 방 타임라인을 앞에서부터 한 번 훑어 §10 질문마다 상태를 정한다(§10.4). 키 = 타임라인 위치(오름차순).
     * 복호화 실패 줄은 저장된 메시지로 세지 않는다(§2 — 시스템 줄·status 임시 줄·보내는 중인 내 글은 Android 타임라인에 애초에 없다).
     */
    internal fun simulate(messages: List<MessageUi>): Map<Int, MultiResult> {
        val out = HashMap<Int, MultiResult>()
        val open = ArrayList<OpenRow>()
        fun finish(row: OpenRow, state: MultiState, by: Int) {
            out[row.index] = MultiResult(state, by)
            open.remove(row)
        }
        for ((j, m) in messages.withIndex()) {
            if (m.undecryptable) continue
            val text = !m.attachment
            val service = AgentActors.isServiceDevice(m.sender)
            // 1. 「대체」 — 에이전트의 텍스트 글(내 글·서비스 봇 글 아님), 같은 보낸 사람(기기)의 열린 질문만. 이 글이 질문이 아니어도 된다.
            if (!m.mine && text && AgentActors.isAgentDevice(m.sender) && !service && open.isNotEmpty()) {
                supersede(m.text)?.let { sup ->
                    val own = open.filter { !it.single && it.sender == m.sender }
                    val targets = LinkedHashSet(own.filter { it.seq > 0 && it.seq in sup.seqs })
                    if (sup.previous && own.isNotEmpty()) targets += own.last()
                    for (row in targets) finish(row, MultiState.Superseded, j)
                }
            }
            // §11: 알림 봇의 회신 접수 글 · 「해결된 알림」 줄 — 같은 봇의 그 알림 카드만
            if (!m.mine && text && service && open.any { it.alert != null }) {
                for (close in AlertRefs.closes(m.text)) {
                    val row = open.firstOrNull { it.alert == close.id && it.sender == m.sender } ?: continue
                    finish(row, close.number?.let { MultiState.Answered(listOf(it)) } ?: MultiState.Closed, j)
                }
            }
            // 2. 새 질문 — 하나 열림 질문과 같은 알림의 앞 카드(§11)는 닫히고, §10 질문이면 목록 끝에(대체를 먼저 했으므로 `직전` 은 이 글 자신이 아니다).
            if (!m.mine && AgentChoices.isQuestion(m)) {
                val choices = AgentChoices.parse(m.text)
                val alert = alertId(m, service, choices)
                for (row in open.filter { it.single || (alert != null && it.alert == alert && it.sender == m.sender) }) finish(row, MultiState.Closed, j)
                if (inMulti(m)) open += OpenRow(j, m.seq, m.sender, single = service && alert == null, alert = alert, choices = choices)
                continue
            }
            // 3. 내 글 — 가리킨 번호의 질문(목록에 없으면 대상 없음), 번호가 없으면(첨부 포함) 가장 최근에 열린 질문.
            if (!m.mine || open.isEmpty()) continue
            var body = ""
            // 알림 카드는 번호가 든 답(아래)이나 「답변 안 함」만 받는다 — 릴레이가 `1` 을 회신으로 읽지 않는다(§11).
            val plain = open.lastOrNull { it.alert == null }
            val dismiss = text && AgentChoices.isDismiss(m.text)
            val target = if (text) {
                val ref = quoteRef(m.text)
                body = ref.body
                val reply = AlertRefs.reply(body)
                val alert = reply?.let { r -> open.firstOrNull { it.alert == r.id } }
                if (alert != null) {
                    finish(alert, MultiState.Answered(listOfNotNull(reply.number)), j)
                    continue
                }
                if (ref.seq != null) open.firstOrNull { it.seq == ref.seq } else if (dismiss) open.last() else plain
            } else {
                plain
            }
            if (target == null) continue
            if (dismiss) {
                finish(target, MultiState.Dismissed, j)
                continue
            }
            if (target.alert != null) continue
            val choices = target.choices
            if (choices == null) {
                finish(target, MultiState.Answered(null), j) // 직접 답변 — 내 글은 무엇이든 답(§9.3, 첨부 포함)
                continue
            }
            if (!text) continue
            // 선택 카드: 본문이 답 판정에 맞지 않으면 아무것도 바뀌지 않는다 — 다른 질문으로 넘기지 않는다.
            AgentChoices.answer(choices, body)?.let { finish(target, MultiState.Answered(it), j) }
        }
        for (row in open) out[row.index] = MultiResult(MultiState.Open, null)
        return out.toSortedMap()
    }

    /**
     * §10 질문의 타임라인 위치 → 상태(공유 벡터 `multiState` — 웹 `questionStates` · iOS `multiStates`). §10 밖의 질문(시작 시점 전 에이전트 질문)은
     * 넣지 않는다 — 그 판정은 `AgentChoices.cardAt`(§9).
     */
    fun multiStates(messages: List<MessageUi>): Map<Int, MultiResult> = simulate(messages)

    /** §10 결과 → 선택 카드(§9 `Card` 꼴). superseded·closed·결과 없음은 카드 없음(null — §9.1 의 closed 와 같다). */
    internal fun multiCard(choices: AgentChoices, result: MultiResult?): AgentChoices.Card? = when (val state = result?.state) {
        MultiState.Open -> AgentChoices.Card(choices, AgentChoices.State.Open)
        is MultiState.Answered -> AgentChoices.Card(choices, AgentChoices.State.Answered(state.numbers.orEmpty()), by = result.by)
        MultiState.Dismissed -> AgentChoices.Card(choices, AgentChoices.State.Dismissed, by = result.by)
        else -> null
    }

    // ---- 열린 차례 목록(§10.6, 공유 벡터 `multiRoomList`) ----

    /**
     * 방의 열린 「내 차례」 하나와 그 표시 정보. `multi` = §10 질문(카드·도크에 `Q<seq>`, 답에 번호 인용 — §10.3). §9 질문은 false.
     * `stale` = 질문 글 시각과 `now` 의 차가 7일 이상(시각을 모르면 false) — 자동으로 닫지 않는다, 도크에 「오래됨」만.
     */
    data class OpenTurn(val turn: AgentChoices.Turn, val multi: Boolean, val stale: Boolean)

    /**
     * 방의 열린 차례 목록 — 오래된 것 먼저(웹 `openTurns` · iOS `openTurns`). 열린 허락 요청(`Turn.Approval`, §7.2)도 든다. 방 목록 「답변 필요 N」·미리보기(가장 오래된 것)·도크·직접 답변 카드가 함께 쓴다.
     * §10 질문은 여럿일 수 있고, 시작 시점 전의 질문(§9)이 열려 있으면 그것 하나뿐이다(그 뒤에 질문이 없으므로 §10 질문과 함께 열리지 않는다).
     * 요약은 §7·§7.1 그대로(대표 항목 = 첫 권장, 없으면 1번 · 직접 답변 첫 질문 한 줄). `now` 는 epoch 밀리초.
     */
    fun openTurns(messages: List<MessageUi>, now: Long = System.currentTimeMillis()): List<OpenTurn> {
        fun stale(m: MessageUi): Boolean = m.receivedAtMs.let { it != null && it > 0 && now - it >= STALE_MS }
        val turns = ArrayList<OpenTurn>()
        for ((index, result) in simulate(messages)) {
            if (result.state != MultiState.Open) continue
            val m = messages[index]
            val choices = AgentChoices.parse(m.text)
            val turn = if (choices != null) {
                AgentChoices.summary(choices)?.let { AgentChoices.Turn.Choice(index, m.seq, it) }
            } else {
                AgentChoices.askOf(m.text)?.let { AgentChoices.Turn.Ask(index, m.seq, it) }
            }
            if (turn != null) turns += OpenTurn(turn, multi = true, stale = stale(m))
        }
        // §9 질문: 가장 최근 질문이 §10 밖이고 열려 있으면 — 그 뒤에 질문이 없으므로 §10 의 열린 질문과 함께 있을 수 없다.
        val at = AgentChoices.latestQuestion(messages)
        if (at >= 0 && !inMulti(messages[at])) {
            AgentChoices.legacyTurn(messages, at)?.let { turns += OpenTurn(it, multi = false, stale = stale(messages[at])) }
        }
        // #1058 · #954 4번(규격 §7.2): 열린 허락 요청도 「내 차례」 — 질문 규칙과 따로 [AgentApproval.openTurns] 의 open 만 더한다(웹 `openTurns` 와 같다).
        for (approval in AgentApproval.openTurns(messages)) turns += OpenTurn(approval, multi = false, stale = stale(messages[approval.index]))
        return turns.sortedBy { it.turn.index }
    }
}
