// 방 목록 줄의 미리보기 자리(#870, AGENT-CHOICES-V1 §7) — 웹 `roomPreviewSlot`·iOS `CampfireCard` 와 같은 우선순위.
// 꺼진 자리·참여 전 > 답변 필요 > status-v1 Working/대기 중 줄(#560) > 평소 미리보기. android.* 없이 JVM 에서 돈다.
// §7.1(#954): 답변 필요 = 열린 카드(`answer`) 또는 카드가 없을 때의 직접 답변(`ask`, `AgentChoices.roomAsk`).
// §9.4(#1009): 둘 다 방의 가장 최근 질문에서 온다(마지막 글이 아닐 수 있다) — 자리의 우선순위는 그대로, 사라지는 때만 바뀌었다.
// 4차 1a(#954 ⑤): status 줄은 상태 열(「작업 중」 WORKING ·「대기 중」 WAITING)과 미리보기 내용(`detail` — `Bash: ls` · `PR #963 CI`)으로 나눈다.
// #954 4번(#1058): 열린 허락 요청(`approval`)도 「답변 필요」 자리다 — 웹 `roomPreviewSlot` 의 `answer.kind === 'approval'`.
package com.seoyoon_family.hande.core

object RoomListSlot {
    enum class Kind { HALTED, NOT_JOINED, ANSWER, WORKING, WAITING, PREVIEW }

    fun kind(
        halted: Boolean,
        joined: Boolean,
        working: String?,
        answer: AgentChoices.RoomAnswer?,
        ask: String? = null,
        approval: AgentChoices.Turn.Approval? = null,
    ): Kind = when {
        halted -> Kind.HALTED
        !joined -> Kind.NOT_JOINED
        answer != null || ask != null || approval != null -> Kind.ANSWER
        else -> when (ActivityLine.of(working)?.kind) {
            null -> Kind.PREVIEW
            ActivityLine.Kind.WAITING -> Kind.WAITING
            else -> Kind.WORKING
        }
    }

    /** 운영자·오너가 닫은 방의 정지 사유(릴레이 410 `room_closed`). */
    const val CLOSED = "room_closed"

    /**
     * 대화 목록에 둘 방(2026-12-07 오너: 닫힌 방은 「불이 꺼진 자리」로 남기지 말고 목록에서 안 보이게). 목록에서만 뺀다 —
     * 열려 있는 방 화면(`ui.rooms` 원본에서 찾는다)과 저장된 순서(`RoomOrder.withHidden` 이 숨은 ID 를 보존)는 그대로.
     * 웹 `listedRoomIds`·iOS `AppModel.listedRooms` 와 같은 규칙.
     */
    fun <T> listed(rooms: List<T>, halted: (T) -> String?): List<T> = rooms.filter { halted(it) != CLOSED }

    /**
     * 미리보기 줄을 에이전트 색(파랑) · semibold 로 그리나(#1137, iOS `RoomListView.previewText` 와 같게): 작업 중 · 대기 중이면 내용
     * 유무와 상관없이 그린다 — 내용이 없으면 평소 미리보기를 그 색으로. 전에는 내용이 있을 때만이라 상태 열의 「작업 중」만 파랬다(웹 `.preview.working`).
     */
    fun agentTinted(kind: Kind): Boolean = kind == Kind.WORKING || kind == Kind.WAITING

    /** WORKING·WAITING 자리의 미리보기 내용(웹 `roomPreviewSlot` 의 `activity.detail`). 내용이 없으면 "" — 화면은 원래 미리보기를 둔다. */
    fun detail(working: String?): String = ActivityLine.of(working)?.detail.orEmpty()
}
