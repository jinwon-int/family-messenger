// 글 하나를 방 화면에 어떻게 그릴지의 판정(#1047 B-2) — 말풍선 · 서식 글 · 보고서 카드 · 플릿 알림 카드 중 무엇으로, 어떤 글을 보일지.
// `ui/MessageRow.kt` 의 파생값을 만드는 규칙이다. 기억하기(`remember`)는 화면에 남는다.
// **기억하는 값은 함수의 인자가 곧 `remember` 키다**: 규칙은 인자로 받은 것만 볼 수 있으므로, 키에서 빠진 값 때문에 옛 결과가 남지 않는다.
// 규칙이 새 값을 봐야 하면 인자를 늘리고 화면의 키에도 넣는다.
// android.* · Compose · `ui` 를 쓰지 않는다 → JVM 테스트(`MessagePresentationTest`).
package com.seoyoon_family.hande.core

object MessagePresentation {
    /** 에이전트의 글인가 — 내 글 · 사람 · 알림 전용 서비스 봇은 아니다. */
    fun isAgent(m: MessageUi): Boolean = !m.mine && AgentActors.isAgentDevice(m.sender)

    /**
     * 플릿 알림도 보고서 카드(오너 2026-12-07, ALERT-REFS-V1 §3 · 웹 `ui.js fleetReport` — 머리의 「복사」·「공유」로 노드 방에 넘긴다):
     * 노드 알림(`[노드] #번호` 머리)은 길이와 상관없이, 릴레이 글은 긴 것(다이제스트)만. 회신 확인 · 재통지와 다른 서비스 봇(카드 · 번개장터 · 인스타)은 말풍선 그대로.
     * 판정은 원문(`m.text`)으로 — 본문은 서비스 봇 평문 그대로(허용 링크 · `#번호` 이동)라 마크다운으로 풀지 않고, 인용 상자(#880)로도 나누지 않는다.
     */
    fun isFleetReport(m: MessageUi): Boolean =
        !m.attachment && !m.undecryptable && AlertRefs.isFleetDevice(m.sender) && (AlertRefs.isNodeAlert(m.text) || AgentMarkdown.isReport(m.text))

    /**
     * #880 답장 글: 인용 상자 + 내 글. iOS 와 같이 말풍선으로 그리는 글만(내 글 포함) — 에이전트 글과 플릿 알림 카드는 나누지 않는다.
     * 링크·참조·미리보기는 내 글에서만 찾는다.
     */
    fun reply(text: String, agent: Boolean, attachment: Boolean, fleetReport: Boolean): ReplyQuote.Parsed? =
        if (!agent && !attachment && !fleetReport) ReplyQuote.parse(text) else null

    /**
     * #887 3단계: 에이전트 답 끝의 스킬 줄(`📘 a · b`)은 본문에서 떼어 말풍선 아래 칩으로 그린다(웹·iOS 와 같은 규칙 — `AgentSkills.split`).
     * 규칙에 안 맞으면 글 그대로(칩 없음). 선택지 카드·답장 인용·복사는 원문 기준 그대로다.
     */
    fun skillSplit(text: String, agent: Boolean, attachment: Boolean): AgentSkills.Split? =
        if (agent && !attachment) AgentSkills.split(text) else null

    /** 본문으로 보일 글: 답장이면 내 글, 에이전트 답이면 스킬 줄을 뗀 글, 그 밖은 원문. */
    fun shown(text: String, reply: ReplyQuote.Parsed?, skillSplit: AgentSkills.Split?): String =
        reply?.text ?: skillSplit?.body ?: text

    /**
     * #887 1단계: 에이전트 글이 서식 글(제목·목록·코드·굵게 …)이면 블록으로 그린다. 서식이 없거나 상한(`AgentMarkdown.MAX_SOURCE`)을 넘는 글,
     * 사람 글, 첨부 자리 글은 null 이라 평문 그대로다. 선택지 카드·복사는 원문 기준 그대로.
     */
    fun markdown(shown: String, agent: Boolean, attachment: Boolean): List<AgentMarkdown.Block>? =
        if (agent && !attachment) AgentMarkdown.blocksIfMarkdown(shown) else null

    /**
     * 4차-3 결정 1(#954, 방향안 1c): 에이전트의 긴 답(제목·표·코드 또는 12줄 초과)은 말풍선 대신 보고서 카드. 사람·서비스 봇 글은 말풍선 그대로
     * ([agent] 는 에이전트 기기만 — 서비스 봇은 아니다). 판정은 스킬 줄을 뗀 글([shown])로.
     */
    fun isReport(shown: String, agent: Boolean, attachment: Boolean): Boolean = agent && !attachment && AgentMarkdown.isReport(shown)

    /** 말풍선이 아니라 카드로 그리는 글인가(에이전트 보고서 · 플릿 알림) — 이어 쓴 글(`MessageRuns`)은 여기에 붙지 않는다. */
    fun isCard(m: MessageUi): Boolean {
        if (isFleetReport(m)) return true
        val agent = isAgent(m)
        return isReport(shown(m.text, null, skillSplit(m.text, agent, m.attachment)), agent, m.attachment)
    }

    /** 보고서 카드에 그릴 블록. 서식 없이 길기만 한 글도 나눈다. 상한(`AgentMarkdown.MAX_SOURCE`)을 넘는 글은 null — 블록 없이 평문(링크만) 카드. */
    fun reportBlocks(shown: String, report: Boolean, markdown: List<AgentMarkdown.Block>?): List<AgentMarkdown.Block>? =
        if (!report || shown.length > AgentMarkdown.MAX_SOURCE) null else markdown ?: AgentMarkdown.parseBlocks(shown)

    /**
     * 4차 1b(#954 ④, 웹 `.bubble.turn-ask-open .md-ask`): 직접 답변 카드가 열린 동안([hideAsk]) 본문의 「직접 답변」 블록은 빼고 그린다
     * (복사·답장 인용은 원문 그대로). 블록으로 그리지 않는 글은 뺄 것이 없다.
     */
    fun askHidden(hideAsk: Boolean, agent: Boolean, markdown: List<AgentMarkdown.Block>?): Boolean = hideAsk && agent && markdown != null

    /** 실제로 그릴 블록 — [askHidden] 이면 「직접 답변」 블록을 뺀다. 말풍선 본문과 보고서 카드가 같은 규칙을 쓴다. */
    fun visibleBlocks(blocks: List<AgentMarkdown.Block>?, askHidden: Boolean): List<AgentMarkdown.Block>? =
        if (askHidden) blocks?.filterNot { it is AgentMarkdown.Block.Ask } else blocks

    /**
     * 카드 머리의 「복사」·「공유」 글: 플릿 알림은 끝의 ok/hold 선택지 블록을 뗀다(`AlertRefs.shareText` — 그 답은 플릿 알림 방에서만 뜻이 있다).
     * 선택 카드는 지금처럼 카드 아래에 그대로 보인다. 에이전트 보고서는 종전대로 스킬 줄을 뗀 본문.
     */
    fun reportText(shown: String, text: String, fleetReport: Boolean): String = if (fleetReport) AlertRefs.shareText(text) else shown

    /** 본문이 「직접 답변」 줄뿐인가(웹 `askOnly`) — 그러면 말풍선을 그리지 않고 보낸 이 줄과 카드만 남는다. [bodyBlocks] 는 [visibleBlocks] 를 지난 것. */
    fun askOnly(askHidden: Boolean, bodyBlocks: List<AgentMarkdown.Block>?): Boolean = askHidden && bodyBlocks.isNullOrEmpty()
}
