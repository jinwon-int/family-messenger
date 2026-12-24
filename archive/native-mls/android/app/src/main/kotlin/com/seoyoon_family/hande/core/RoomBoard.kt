// 목록 관제판(리디자인 4차 1a · #954 조각 ⑤) — 웹 `ui.js` 의 `roomStatusKind`·「내 차례」 모음과 `app.js` 의 방 종류(kind).
// 방 행 왼쪽은 누구 방인지(표지), 오른쪽은 상태 열 한 칸, 목록 맨 위는 답을 기다리는 방 이름. android.* 없이 JVM 에서 돈다(RoomBoardTest).
package com.seoyoon_family.hande.core

object RoomBoard {
    /** 상태 열 한 칸 — 하나만: 상태 알약(정지·참여 대기) > 답변 필요 > 작업 중 > 새 글 > 대기 중 > 시각(작업 중의 중간 말풍선이 「작업 중」을 가리지 않게). */
    enum class Status { STATE, ANSWER, UNREAD, WORKING, WAITING, TIME }

    /** 웹 `roomStatusKind(room, slot)` — 꺼진 자리·참여 전은 미리보기 자리(`RoomListSlot`)가 이미 앞선다. [talking] = 에이전트가 아직 말하는 중([speechWaitMs] > 0). */
    fun statusKind(slot: RoomListSlot.Kind, unread: Boolean, talking: Boolean = false): Status = when (slot) {
        RoomListSlot.Kind.HALTED, RoomListSlot.Kind.NOT_JOINED -> Status.STATE
        RoomListSlot.Kind.ANSWER -> Status.ANSWER
        else -> when {
            talking || slot == RoomListSlot.Kind.WORKING -> Status.WORKING
            unread -> Status.UNREAD
            slot == RoomListSlot.Kind.WAITING -> Status.WAITING
            else -> Status.TIME
        }
    }

    /**
     * 에이전트의 글 뒤 이만큼 「작업 중」이 다시 오지 않으면 말을 다 한 것으로 본다(#1233). 일하는 중간에 보낸 글은 status 줄을 지우고,
     * 봇은 곧바로(잰 값: 95% 2.2초, 99% 10초) 다시 보낸다. 마지막 글 뒤에는 오지 않는다.
     */
    const val SPEECH_SETTLE_MS = 10_000L

    /**
     * 에이전트가 말을 마칠 때까지 남은 시간(ms). 0 = 마쳤다. 웹 `speechWait` 와 같은 판정(공유 벡터 `speech-wait`).
     * 사람의 글은 보내면 끝난 말이고, 「대기 중」이면 턴이 끝났다. 이 기기 시계가 글 시각보다 10초 넘게 늦으면 잴 수 없으므로 기다리지 않는다.
     */
    fun speechWaitMs(agent: Boolean, waiting: Boolean, at: Long?, now: Long): Long {
        if (!agent || waiting || at == null) return 0
        val wait = at + SPEECH_SETTLE_MS - now
        return if (wait > 2 * SPEECH_SETTLE_MS) 0 else maxOf(0, wait)
    }

    /**
     * 둘레 표지의 그림 「불씨」(#1233) — 앞서는 순서대로 답변 필요 · 작업 중 · 다 말함(안 읽음) · 대기 중 · 다 말함(읽음). 그림과 상태 글자는 늘 같은 값에서 나온다.
     * [burns] = 타는 불인가. 불에서 불로 바뀔 때는 새 불만 선다.
     */
    enum class Mark(val burns: Boolean = false) { ANSWER, WORK(burns = true), UNREAD, WAIT(burns = true), READ }

    /** 상태 한 칸 → 표지의 그림(웹 `STATUS_MARK`). 멈춘 방과 참여 전인 방은 표지가 스스로 다른 모습을 그리므로 읽은 모습으로 둔다. */
    fun mark(status: Status): Mark = when (status) {
        Status.ANSWER -> Mark.ANSWER
        Status.WORKING -> Mark.WORK
        Status.UNREAD -> Mark.UNREAD
        Status.WAITING -> Mark.WAIT
        Status.TIME, Status.STATE -> Mark.READ
    }

    /** 방 표지의 종류: 나와 에이전트 하나뿐인 방 · 그 밖의 방 · 알림만 오는 방(둥근 네모에 종). */
    enum class RoomKind { AGENT, PERSON, SERVICE }

    /** 사람·봇 단위(웹 `participantOf`): 에이전트는 노드, 사람은 actor — 같은 사람의 PC·폰은 하나. */
    fun participantOf(device: String): String =
        if (AgentActors.isAgentDevice(device)) "agent:${AgentActors.agentNode(device)}" else AgentActors.actorOf(device)

    /**
     * 웹 app.js `kind`: 알림 방 목록에 있거나 서비스 봇이 있으면 SERVICE, 에이전트가 있고 1:1(사람·봇 단위 1~2)이면 AGENT, 그 밖 PERSON.
     * `members` = 명단(기기 ID). Android 화면 모델에는 명단이 없어 화면은 보관된 글의 보낸 이를 넘긴다(둘레 표지의 자리 `RoomRing` 과 같은 가늠).
     */
    fun roomKind(room: String, members: List<String>): RoomKind {
        if (room in AgentActors.ALERT_ROOMS) return RoomKind.SERVICE
        val devices = members.filter { it.isNotEmpty() }
        if (devices.any { AgentActors.isServiceDevice(it) }) return RoomKind.SERVICE
        val count = devices.mapTo(HashSet()) { participantOf(it) }.size
        return if (devices.any { AgentActors.isAgentDevice(it) } && count in 1..2) RoomKind.AGENT else RoomKind.PERSON
    }

    /**
     * 미리보기 자리가 「답변 필요」인가(`RoomListSlot.Kind.ANSWER` — 꺼진 자리·참여 전은 아니다, 열린 카드 또는 직접 답변).
     * #1009(§9.4): 마지막 글이 아니라 방의 가장 최근 질문을 본다 — 답하거나 「답변 안 함」을 보내거나 새 질문이 올 때까지 남는다.
     */
    fun needsAnswer(room: RoomUi): Boolean {
        if (room.halted != null || !room.joined) return false
        return AgentChoices.openTurn(room.messages) != null
    }

    /** 맨 위 「내 차례」 모음(웹 `turnRooms`): 답을 기다리는 방만, 목록 순서 그대로. 순서 편집 중에는 없다. */
    fun turnRooms(rooms: List<RoomUi>, editing: Boolean = false): List<RoomUi> =
        if (editing) emptyList() else rooms.filter { needsAnswer(it) }
}
