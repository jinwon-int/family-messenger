// 방 목록 줄의 미리보기 자리(#870, AGENT-CHOICES-V1 §7) — 웹 `roomPreviewSlot`·iOS `CampfireCard` 와 같은 우선순위.
// 꺼진 자리·참여 전 > 답변 필요 > status-v1 Working/대기 중 줄(#560) > 평소 미리보기. android.* 없이 JVM 에서 돈다.
// §7.1(#954): 답변 필요 = 열린 카드(`answer`) 또는 카드가 없을 때의 직접 답변(`ask`, `AgentChoices.roomAsk`).
// 4차 1a(#954 ⑤): status 줄은 상태 열(「작업 중」 WORKING ·「대기 중」 WAITING)과 미리보기 내용(`detail` — `Bash: ls` · `PR #963 CI`)으로 나눈다.
package com.seoyoon_family.hande.core

object RoomListSlot {
    enum class Kind { HALTED, NOT_JOINED, ANSWER, WORKING, WAITING, PREVIEW }

    fun kind(halted: Boolean, joined: Boolean, working: String?, answer: AgentChoices.RoomAnswer?, ask: String? = null): Kind = when {
        halted -> Kind.HALTED
        !joined -> Kind.NOT_JOINED
        answer != null || ask != null -> Kind.ANSWER
        else -> when (ActivityLine.of(working)?.kind) {
            null -> Kind.PREVIEW
            ActivityLine.Kind.WAITING -> Kind.WAITING
            else -> Kind.WORKING
        }
    }

    /** WORKING·WAITING 자리의 미리보기 내용(웹 `roomPreviewSlot` 의 `activity.detail`). 내용이 없으면 "" — 화면은 원래 미리보기를 둔다. */
    fun detail(working: String?): String = ActivityLine.of(working)?.detail.orEmpty()
}
