// 허락 카드(#1058): 에이전트 봇의 `⚠️ 승인 필요 #n` 요청을 말풍선 대신 카드로 그린다 — 웹 `agent-approval.js`·iOS FamilyMLSCore `AgentApproval`
// (AgentConversation.swift)과 같은 판정(공유 벡터 `tests/fixtures/agent-approval-vectors.json`). 요청·처리 글·사람 답장의 모양과 상태(open ·
// answered · allowed · denied · closed) 계산이 같아야 세 앱의 카드가 같은 상태를 보인다.
// 버튼은 손으로 치는 것과 똑같은 「승인 n」/「거절 n」 글을 평소 전송 경로로 보낼 뿐이다(봇·서버·와이어 변경 없음).
// 상태는 저장하지 않고 타임라인에서 다시 센다. android.* 없이 JVM 에서 돈다(AgentApprovalTest).
package com.seoyoon_family.hande.core

import java.util.Locale

object AgentApproval {
    private const val HEAD = "승인 필요 #"
    private const val RESOLVED = "승인 #"
    private val LABELS = listOf("대상", "내용", "영향")
    /** 사람 답장 머리말(봇 parse_approval_reply 와 같은 모양): 승인·approve = 허락, 거절·deny = 거절. */
    private val REPLY_WORDS = listOf("승인" to true, "거절" to false, "approve" to true, "deny" to false)
    /** JS `Number.isSafeInteger` 의 상한(2^53 - 1) — 웹과 같은 번호만 받는다. */
    private const val MAX_SAFE = 9_007_199_254_740_991L

    /**
     * 요청 `⚠️ 승인 필요 #n: <요약>\n[대상: …\n내용: …\n영향: …\n]답장: …`. 3줄(#619)은 첫 줄 다음부터 `답장:` 줄 전까지에서만 읽고,
     * 같은 머리말이 두 번 오면 처음 것, 빈 값은 없는 것(null).
     */
    data class Request(
        val number: Long,
        val summary: String,
        val target: String?,
        val detail: String?,
        val impact: String?,
        val structured: Boolean,
    ) {
        /** 방 목록 「답변 필요」·도크 한 줄의 내용(#954 4번, 웹 `approvalLabel`): 3줄이면 `내용:`, 아니면 머리줄 요약. */
        val label: String get() = detail ?: summary
    }

    /** 처리 글(`승인 #n: 허용했습니다.`)·사람 답장(`승인 n`)의 번호와 허락 여부. */
    data class Decision(val number: Long, val allowed: Boolean)

    enum class State { OPEN, ANSWERED, ALLOWED, DENIED, CLOSED }

    /** 요청 글 하나의 카드 상태. `allowed` = answered(내가 고른 답)·allowed/denied(처리 결과)일 때만, 그 밖은 null. */
    data class Status(val request: Request, val state: State, val allowed: Boolean?)

    /** 허락 요청에 답한 글 하나: 어느 요청([index] = 타임라인 위치 · [seq])에 어떻게 답했는가. */
    data class Answer(val index: Int, val seq: Long, val request: Request, val allowed: Boolean)

    /** 글 앞쪽의 ASCII 숫자 → 번호와 나머지 글. 숫자가 없거나 너무 크면 null. */
    private fun leadingNumber(text: String): Pair<Long, String>? {
        var end = 0
        while (end < text.length && text[end] in '0'..'9') end++
        if (end == 0) return null
        val n = text.substring(0, end).toLongOrNull()?.takeIf { it <= MAX_SAFE } ?: return null
        return n to text.substring(end)
    }

    /** iOS `.whitespaces` 와 같은 범위(스페이스·탭)만 양끝에서 지운다 — 줄바꿈은 줄 나누기가 이미 처리했다. */
    private fun trimSpaces(s: String): String = s.trim { it == ' ' || it == '\t' }

    /** 요청 글이면 [Request], 아니면 null(웹 `approvalRequest`). */
    fun request(body: String): Request? {
        val at = body.indexOf(HEAD)
        if (at < 0) return null
        val (number, rest) = leadingNumber(body.substring(at + HEAD.length)) ?: return null
        val after = if (rest.startsWith(":")) rest.substring(1) else rest
        val lines = after.split("\n")
        val fields = HashMap<String, String>()
        for (line in lines.drop(1)) {
            val t = trimSpaces(line)
            if (t.startsWith("답장:")) break
            for (label in LABELS) {
                if (t.startsWith("$label:") && label !in fields) {
                    val value = trimSpaces(t.substring(label.length + 1))
                    if (value.isNotEmpty()) fields[label] = value
                }
            }
        }
        return Request(
            number = number,
            summary = trimSpaces(lines.firstOrNull().orEmpty()),
            target = fields["대상"],
            detail = fields["내용"],
            impact = fields["영향"],
            structured = fields.isNotEmpty(),
        )
    }

    /** 봇의 처리 글 `승인 #n: 허용했습니다.` / `승인 #n: 거절했습니다.` → [Decision], 아니면 null(웹 `approvalResolution`). */
    fun resolution(body: String): Decision? {
        val t = body.trim()
        if (!t.startsWith(RESOLVED)) return null
        val (number, rest) = leadingNumber(t.substring(RESOLVED.length)) ?: return null
        return when {
            rest.contains("허용") -> Decision(number, true)
            rest.contains("거절") -> Decision(number, false)
            else -> null
        }
    }

    /** 사람이 보낸 답장 `승인 n` / `거절 n`(`#` 허용, approve/deny 도) → [Decision], 아니면 null. 글 전체가 그 모양이어야 한다(웹 `approvalReply`). */
    fun reply(body: String): Decision? {
        val t = body.trim()
        val lower = t.lowercase(Locale.ROOT)
        for ((word, allowed) in REPLY_WORDS) {
            if (!lower.startsWith(word)) continue
            var rest = t.substring(word.length).trim()
            if (rest.startsWith("#")) rest = rest.substring(1)
            if (rest.isEmpty() || !rest.all { it in '0'..'9' }) continue
            val n = rest.toLongOrNull() ?: continue
            if (n in 1..MAX_SAFE) return Decision(n, allowed)
        }
        return null
    }

    /** 카드의 「허락」·「거절」 버튼이 보내는 글 — 손으로 친 답장과 같다(웹 `composeApprovalReply` · iOS `Strings.approvalReply`). */
    fun compose(number: Long, allow: Boolean): String = if (allow) "승인 $number" else "거절 $number"

    /** 에이전트가 보낸 글인가 — 사람·알림 봇이 같은 글을 써도 요청이 아니다(웹 entry `isAgent`). */
    private fun isAgent(m: MessageUi): Boolean = !m.mine && AgentActors.isAgentDevice(m.sender)

    /**
     * 타임라인(`messages` — 저장된 글, seq 순)의 요청 글 위치 → 상태. 웹 `approvalStatesOf` · iOS `AgentApproval.states` 와 같다:
     * - 에이전트 글: 요청이면 열고(같은 번호의 이전 요청은 closed), 처리 글이면 allowed/denied, 그 밖의 글(일반 답·불확실 안내)은 열린 요청을 모두 닫는다.
     * - 에이전트가 아닌 글: 열린 요청 번호의 「승인 n」/「거절 n」 이면 answered(처리 글을 기다림).
     * 첨부·복호화 실패 줄은 건너뛴다.
     */
    fun states(messages: List<MessageUi>): Map<Int, Status> {
        val out = LinkedHashMap<Int, Status>()
        val pending = LinkedHashMap<Long, Int>() // 번호 → 요청 글 위치
        messages.forEachIndexed { i, m ->
            if (m.attachment || m.undecryptable) return@forEachIndexed
            if (isAgent(m)) {
                val req = request(m.text)
                if (req != null) {
                    pending[req.number]?.let { old -> out[old] = out.getValue(old).copy(state = State.CLOSED, allowed = null) }
                    pending[req.number] = i
                    out[i] = Status(req, State.OPEN, null)
                    return@forEachIndexed
                }
                val res = resolution(m.text)
                if (res != null) {
                    pending.remove(res.number)?.let { at ->
                        out[at] = out.getValue(at).copy(state = if (res.allowed) State.ALLOWED else State.DENIED, allowed = res.allowed)
                    }
                    return@forEachIndexed
                }
                // 일반 답장·불확실 안내 = 그 turn 이 끝났다. 열린 요청은 더는 답을 받지 않는다.
                for (at in pending.values) out[at] = out.getValue(at).copy(state = State.CLOSED, allowed = null)
                pending.clear()
                return@forEachIndexed
            }
            val reply = reply(m.text) ?: return@forEachIndexed
            val at = pending[reply.number] ?: return@forEachIndexed
            if (out[at]?.state == State.OPEN) out[at] = out.getValue(at).copy(state = State.ANSWERED, allowed = reply.allowed)
        }
        return out
    }

    /**
     * 「승인 n」/「거절 n」 글의 위치 → 그 글이 답한 요청(웹 `timelineRows` · iOS `AgentApproval.answers`): 같은 번호면 그 글 앞의 가장 새 요청이고,
     * 앞에 요청이 없으면 보통 글이다. [outgoing] = 저장된 글 뒤에 오는 아직 확정되지 않은 내 글 — 위치는 `messages.size` 부터 잇는다.
     */
    fun answers(messages: List<MessageUi>, outgoing: List<String> = emptyList()): Map<Int, Answer> {
        val asked = HashMap<Long, Pair<Int, Request>>() // 번호 → 가장 새 요청의 위치와 내용
        val out = LinkedHashMap<Int, Answer>()
        fun record(at: Int, body: String) {
            val reply = reply(body) ?: return
            val (index, request) = asked[reply.number] ?: return
            out[at] = Answer(index, messages[index].seq, request, reply.allowed)
        }
        messages.forEachIndexed { i, m ->
            if (m.attachment || m.undecryptable) return@forEachIndexed
            if (isAgent(m)) request(m.text)?.let { asked[it.number] = i to it } else record(i, m.text)
        }
        outgoing.forEachIndexed { i, body -> record(messages.size + i, body) }
        return out
    }

    /**
     * 열린 허락 요청들(#954 4번 — 「내 차례」, 웹 `openTurns` 의 `kind: 'approval'`): 오래된 것 먼저. 방 목록 「답변 필요」·도크·「내 차례」 모음이
     * [AgentChoices.openTurn] 을 거쳐 본다. 공유 벡터 `turns`.
     */
    fun openTurns(messages: List<MessageUi>): List<AgentChoices.Turn.Approval> =
        states(messages).entries
            .filter { it.value.state == State.OPEN }
            .sortedBy { it.key }
            .map { (i, st) -> AgentChoices.Turn.Approval(i, messages[i].seq, st.request.number, st.request.label) }
}
