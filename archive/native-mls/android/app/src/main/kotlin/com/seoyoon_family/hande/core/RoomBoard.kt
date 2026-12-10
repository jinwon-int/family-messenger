// 목록 관제판(리디자인 4차 1a · #954 조각 ⑤) — 웹 `ui.js` 의 `roomStatusKind`·`roomInitial`·「내 차례」 모음과 `app.js` 의 방 종류(kind).
// 방 행 왼쪽은 누구 방인지(표지), 오른쪽은 상태 열 한 칸, 목록 맨 위는 답을 기다리는 방 이름. android.* 없이 JVM 에서 돈다(RoomBoardTest).
package com.seoyoon_family.hande.core

object RoomBoard {
    /** 상태 열 한 칸 — 하나만: 상태 알약(정지·참여 대기) > 답변 필요 > 작업 중 > 새 글 > 대기 중 > 시각(작업 중의 중간 말풍선이 「작업 중」을 가리지 않게). */
    enum class Status { STATE, ANSWER, UNREAD, WORKING, WAITING, TIME }

    /** 웹 `roomStatusKind(room, slot)` — 꺼진 자리·참여 전은 미리보기 자리(`RoomListSlot`)가 이미 앞선다. */
    fun statusKind(slot: RoomListSlot.Kind, unread: Boolean): Status = when (slot) {
        RoomListSlot.Kind.HALTED, RoomListSlot.Kind.NOT_JOINED -> Status.STATE
        RoomListSlot.Kind.ANSWER -> Status.ANSWER
        else -> when {
            slot == RoomListSlot.Kind.WORKING -> Status.WORKING
            unread -> Status.UNREAD
            slot == RoomListSlot.Kind.WAITING -> Status.WAITING
            else -> Status.TIME
        }
    }

    /** 행 왼쪽 표지 종류: 에이전트 1:1 방 = 파랑 ● · 사람 방 = 크림 ● · 서비스 봇 방 = 네모. */
    enum class RoomKind { AGENT, PERSON, SERVICE }

    /** 사람·봇 단위(웹 `participantOf`): 에이전트는 노드, 사람은 actor — 같은 사람의 PC·폰은 하나. */
    fun participantOf(device: String): String =
        if (AgentActors.isAgentDevice(device)) "agent:${AgentActors.agentNode(device)}" else AgentActors.actorOf(device)

    /**
     * 웹 app.js `kind`: 서비스 봇이 있으면 SERVICE, 에이전트가 있고 1:1(사람·봇 단위 1~2)이면 AGENT, 그 밖 PERSON.
     * `members` = 명단(기기 ID). Android 화면 모델에는 명단이 없어 화면은 보관된 글의 보낸 이를 넘긴다(좌석 점과 같은 가늠).
     */
    fun roomKind(members: List<String>): RoomKind {
        val devices = members.filter { it.isNotEmpty() }
        if (devices.any { AgentActors.isServiceDevice(it) }) return RoomKind.SERVICE
        val count = devices.mapTo(HashSet()) { participantOf(it) }.size
        return if (devices.any { AgentActors.isAgentDevice(it) } && count in 1..2) RoomKind.AGENT else RoomKind.PERSON
    }

    /** 웹 `roomInitial`: 이름의 첫 글자(문자·숫자) — 앞의 공백·이모지·계정 마커(✳️·🍎 등)는 건너뛴다. 대문자로, 없으면 「?」. */
    fun roomInitial(name: String?): String {
        val s = name ?: return "?"
        var i = 0
        while (i < s.length) {
            val cp = s.codePointAt(i)
            if (isLetterOrNumber(cp)) return String(Character.toChars(cp)).uppercase()
            i += Character.charCount(cp)
        }
        return "?"
    }

    /** JS `/[\p{L}\p{N}]/u` 와 같은 범위(숫자는 Nd·Nl·No 모두). */
    private fun isLetterOrNumber(cp: Int): Boolean {
        if (Character.isLetter(cp)) return true
        val type = Character.getType(cp)
        return type == Character.DECIMAL_DIGIT_NUMBER.toInt() || type == Character.LETTER_NUMBER.toInt() || type == Character.OTHER_NUMBER.toInt()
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
