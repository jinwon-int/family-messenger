// 대화 창(#1024) — 방마다 최근 글 일부만 메모리에 둔다. 전에는 방 목록을 만들 때마다 모든 방의 모든 글을 읽어(`MessageDb.messages`)
// 글이 쌓인 기기에서 자바 힙 한도를 넘겨 앱이 죽었다(OutOfMemoryError). 안 읽음 · 「내 차례」 · 알림 판정은 모두 끝에서부터 거슬러 보므로
// 창으로도 뜻이 같다. 대화 화면은 맨 위에서 「이전 글 더 보기」로 창을 한 쪽씩 넓힌다(`DeviceHub.loadOlder`).
// android.* 없이 JVM 에서 돈다(MessageWindowTest).
package com.seoyoon_family.hande.core

object MessageWindow {
    /** 방마다 처음 읽는 글 수이자, 「이전 글 더 보기」 한 번에 넓히는 수. */
    const val PAGE = 100

    /** 창을 한 쪽 넓힌 크기. */
    fun more(limit: Int): Int = maxOf(limit, PAGE) + PAGE

    /** [rows] = 창 안의 글(오래된 것부터), [hasOlder] = 그 앞에 저장된 글이 더 있다. */
    data class Slice<T>(val rows: List<T>, val hasOlder: Boolean)

    /**
     * 최신 글부터 `limit + 1` 줄까지 읽은 [newestFirst] → 화면 순서(오래된 것부터)의 [limit] 줄과 「앞에 더 있음」.
     * 한 줄을 더 읽어 보는 것으로 개수를 따로 세지 않는다. [limit] 이 0 이하면 빈 창이다.
     */
    fun <T> slice(newestFirst: List<T>, limit: Int): Slice<T> {
        val n = maxOf(limit, 0)
        return Slice(newestFirst.take(n).reversed(), hasOlder = newestFirst.size > n)
    }
}
