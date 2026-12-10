// 방별 글 목록 캐시(#1025) — `MessageDb.messages` 가 쓴다. android.* 없이 JVM 에서 돈다(CI `:app:testDebugUnitTest`).
//
// 왜: `DeviceHub.roomList()` 는 틱·읽음 처리마다 **모든 방**의 `ui()` 를 만들고, `ui()` 는 그 방의 글 전부를 읽는다. 캐시가 없으면
// 화면이 들고 있는 지난 목록과 새로 읽은 목록이 함께 힙에 올라간다(글 전체 × 2). 오래 쓴 기기(고7: messages.db 47 MB · 방 24개,
// 힙 한도 256 MB)에서 이것이 `OutOfMemoryError` 반복 종료였다.
//
// 규칙:
//  - 바뀌지 않은 방은 **같은 목록 객체**를 돌려준다(다시 읽지 않는다 — 화면의 `remember(messages)` · `StateFlow` 비교도 싸진다).
//  - 새 행이 마지막 seq 보다 뒤에 들어온 방은 그 뒤 행만 읽어 붙인다(앞 글의 `MessageUi` 는 그대로 나눠 쓴다).
//  - 마지막 seq 이하 자리에 행이 들어왔거나(늦게 온 글 · 옛 저장분 이관), 빈 방이었거나, 내 기기 ID 가 달라졌으면(`mine` 이 달라진다) 통째로 다시 읽는다.
//
// 돌려준 목록은 여러 곳이 함께 본다 — 고치지 않는다(읽기 전용 `List`). 동기화는 부르는 쪽 몫이다(`MessageDb.lock` 안에서만 부른다).
// 남은 일(#1025): 기기에 쌓인 글 전체가 여전히 힙에 한 벌 올라간다 — 페이지 단위 읽기는 따로 한다.
package com.seoyoon_family.hande.core

class MessageCache {
    private enum class State { FRESH, APPEND, RELOAD }

    private class Entry(val me: String?, val list: List<MessageUi>, var state: State)

    private val entries = HashMap<String, Entry>()

    /** [room] 에 seq [seq] 행이 새로 들어갔다. 아직 읽은 적 없는 방이면 할 일이 없다(다음 읽기가 전부 읽는다). */
    fun inserted(room: String, seq: Long) {
        val e = entries[room] ?: return
        if (e.state == State.RELOAD) return
        val last = e.list.lastOrNull()
        e.state = if (last != null && seq > last.seq) State.APPEND else State.RELOAD
    }

    /**
     * [room] 의 글 전부(seq 순). [me] = 지금의 내 기기 ID(`MessageUi.mine` 의 기준).
     * [loadAll] = 방의 글 전부를 seq 순으로, [loadAfter] = 주어진 seq 보다 **뒤**의 글만 seq 순으로 읽는다.
     * 읽기가 던지면 캐시는 그대로 둔다 — 다음 호출이 다시 읽는다.
     */
    fun get(room: String, me: String?, loadAll: () -> List<MessageUi>, loadAfter: (Long) -> List<MessageUi>): List<MessageUi> {
        val e = entries[room]
        if (e == null || e.me != me || e.state == State.RELOAD) return put(room, me, loadAll())
        if (e.state == State.FRESH) return e.list
        val last = e.list.lastOrNull() ?: return put(room, me, loadAll())
        val more = loadAfter(last.seq)
        if (more.isEmpty()) {
            e.state = State.FRESH
            return e.list
        }
        val out = ArrayList<MessageUi>(e.list.size + more.size)
        out.addAll(e.list)
        out.addAll(more)
        return put(room, me, out)
    }

    /** 전부 잊는다(이 기기 지우기 · 옛 저장분 이관 뒤). */
    fun clear() {
        entries.clear()
    }

    private fun put(room: String, me: String?, list: List<MessageUi>): List<MessageUi> {
        entries[room] = Entry(me, list, State.FRESH)
        return list
    }
}
