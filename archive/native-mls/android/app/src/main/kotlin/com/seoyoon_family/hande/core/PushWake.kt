// FCM 깨움(#904 D) — 릴레이가 보낸 data-only 메시지 `{room, seq}`(#904 G3 `server/fcm.go`)를 읽고, 동기화 뒤 무엇을 알릴지 정한다.
// 메시지에는 본문·보낸 사람이 없다: 앱이 깨어나 그 방을 받아 복호화한 다음, 저장된 대화에서 알림 내용을 고른다.
//   - 그 seq 까지 받았으면: 내가 아직 읽지 않은 남의 글 중 가장 새 것(보낸 기기 + 본문). 복호화하지 못한 글이면 일반 알림.
//     남은 것이 없으면(내 글이었거나 이미 읽음) 알리지 않는다.
//   - 시간 안에 받지 못했으면: 읽지 않은 남의 글이 있으면 그것, 없으면 일반 알림(「새 메시지」) — 알림을 빠뜨리지 않는다(#338 §4 D 대체 알림 100%).
// android.* 없음 — JVM 단위 테스트(`PushWakeTest`).
package com.seoyoon_family.hande.core

object PushWake {
    /** 깨울 방과 그 방의 새 이벤트 seq. */
    data class Target(val room: String, val seq: Long)

    sealed interface Notice {
        /** 보낸 기기 ID 와 본문(첨부는 자리 표시 문구). */
        data class Message(val room: String, val sender: String, val text: String, val seq: Long) : Notice
        /** 내용을 보일 수 없다 — 「새 메시지」. */
        data object Generic : Notice
        /** 알릴 것이 없다. */
        data object None : Notice
    }

    /** 방 ID: 릴레이 `validIdentifier` 와 같은 문자집합·길이. */
    private val ROOM = Regex("^[A-Za-z0-9_-]{1,64}$")
    private val SEQ = Regex("^[0-9]{1,18}$")
    /** 알림 본문 상한(잠금화면·알림창은 어차피 줄인다). */
    const val MAX_TEXT = 500

    /** data 맵 → 깨울 곳. 모양이 다르면 null(다른 발신자·옛 형식 — 무시한다). */
    fun parse(data: Map<String, String>): Target? {
        val room = data["room"] ?: return null
        val seq = data["seq"] ?: return null
        if (!ROOM.matches(room) || !SEQ.matches(seq)) return null
        val n = seq.toLongOrNull() ?: return null
        if (n < 1) return null
        return Target(room, n)
    }

    /**
     * 그 방의 저장된 대화가 [target] 의 seq 까지 왔으면 알릴 내용, 아직이면 null(더 기다린다).
     * [readSeq] = 내가 이 방에서 본 마지막 seq.
     */
    fun decide(messages: List<MessageUi>, readSeq: Long, target: Target): Notice? {
        val latest = messages.lastOrNull()?.seq ?: 0L
        if (latest < target.seq) return null
        return pick(messages, readSeq, target.room) ?: Notice.None
    }

    /** 기다리다 시간이 다 됐을 때: 읽지 않은 남의 글이 있으면 그것, 없으면 일반 알림. */
    fun onTimeout(messages: List<MessageUi>, readSeq: Long, target: Target): Notice =
        pick(messages, readSeq, target.room) ?: Notice.Generic

    /** 읽지 않은 남의 글 중 가장 새 것. 없으면 null. 복호화하지 못했거나 보일 글자가 없으면 일반 알림. */
    private fun pick(messages: List<MessageUi>, readSeq: Long, room: String): Notice? {
        val m = messages.lastOrNull { !it.mine && it.seq > readSeq } ?: return null
        val text = shown(m)
        if (m.undecryptable || text.isEmpty()) return Notice.Generic
        return Notice.Message(room, m.sender, text.take(MAX_TEXT), m.seq)
    }

    /** 알림에 보일 글(iOS `NotificationProcessor` 와 같다): 답장이면 인용을 뺀 본문, 에이전트 글이면 서식 기호와 앱이 읽는 줄도 뺀다(#1184). */
    private fun shown(m: MessageUi): String {
        val visible = ReplyQuote.visibleText(m.text)
        return (if (AgentActors.isAgentDevice(m.sender)) AgentNotice.text(visible) else visible).trim()
    }
}
