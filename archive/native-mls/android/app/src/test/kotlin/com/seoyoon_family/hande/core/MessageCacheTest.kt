// 방별 글 목록 캐시 고정(#1025) — 바뀌지 않은 방은 다시 읽지 않고, 뒤에 온 글만 붙이고, 그 밖에는 통째로 다시 읽는다. android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import java.util.TreeMap
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotSame
import kotlin.test.assertSame
import kotlin.test.assertTrue

class MessageCacheTest {
    /** `messages.db` 한 방을 흉내 낸다 — 읽은 횟수를 센다(전부 읽기 `all`, 뒤만 읽기 `after` = 물어본 seq 들). */
    private class Store {
        val rows = TreeMap<Long, MessageUi>()
        var all = 0
        val after = ArrayList<Long>()
        var failNext = false

        fun add(seq: Long, mine: Boolean = false) {
            rows[seq] = MessageUi(seq, if (mine) "dad-android-bbbbbb" else "mom-iphone-aaaaaa", "t$seq", mine = mine)
        }

        fun loadAll(): List<MessageUi> {
            if (failNext) {
                failNext = false
                throw IllegalStateException("read failed")
            }
            all += 1
            return rows.values.toList()
        }

        fun loadAfter(seq: Long): List<MessageUi> {
            after += seq
            return rows.tailMap(seq, false).values.toList()
        }
    }

    private val me = "dad-android-bbbbbb"

    private fun read(cache: MessageCache, store: Store, room: String = "family", device: String? = me): List<MessageUi> =
        cache.get(room, device, store::loadAll, store::loadAfter)

    private fun seqs(list: List<MessageUi>) = list.map { it.seq }

    @Test fun unchangedRoomIsReadOnceAndReturnsTheSameList() {
        val cache = MessageCache()
        val store = Store().apply { add(1); add(2); add(3) }
        val first = read(cache, store)
        assertEquals(listOf(1L, 2L, 3L), seqs(first))
        // 틱마다 방 목록을 다시 만들어도(#1025) 저장소를 다시 읽지 않는다 — 같은 객체라 힙에 두 벌이 올라가지 않는다.
        repeat(1000) { assertSame(first, read(cache, store)) }
        assertEquals(1, store.all)
        assertTrue(store.after.isEmpty())
    }

    @Test fun newerRowIsAppendedWithoutRereadingTheRoom() {
        val cache = MessageCache()
        val store = Store().apply { add(1); add(2) }
        val first = read(cache, store)
        store.add(3)
        cache.inserted("family", 3)
        val second = read(cache, store)
        assertEquals(listOf(1L, 2L, 3L), seqs(second))
        assertNotSame(first, second, "a changed room is a new list — the screen must see the change")
        assertEquals(listOf(1L, 2L), seqs(first), "the list handed out earlier is not modified")
        assertSame(first[0], second[0], "earlier rows are shared, not read again")
        assertSame(first[1], second[1])
        assertEquals(1, store.all)
        assertEquals(listOf(2L), store.after)
        assertSame(second, read(cache, store), "after the append the room is fresh again")
        assertEquals(listOf(2L), store.after)
    }

    @Test fun severalNewerRowsBeforeTheNextReadAreAppendedInOneRead() {
        val cache = MessageCache()
        val store = Store().apply { add(10) }
        read(cache, store)
        for (seq in listOf(11L, 12L, 15L)) {
            store.add(seq)
            cache.inserted("family", seq)
        }
        assertEquals(listOf(10L, 11L, 12L, 15L), seqs(read(cache, store)))
        assertEquals(1, store.all)
        assertEquals(listOf(10L), store.after)
    }

    @Test fun rowAtOrBeforeTheLastSeqReloadsTheRoom() {
        // 늦게 온 글 · 다시 나간 내 글이 마지막 seq 이하 자리에 들어오면 붙이기로는 순서가 맞지 않는다 — 통째로 다시 읽는다.
        val cache = MessageCache()
        val store = Store().apply { add(5); add(9) }
        read(cache, store)
        store.add(7)
        cache.inserted("family", 7)
        assertEquals(listOf(5L, 7L, 9L), seqs(read(cache, store)))
        assertEquals(2, store.all)
        assertTrue(store.after.isEmpty())
    }

    @Test fun olderRowAfterANewerOneStillReloads() {
        val cache = MessageCache()
        val store = Store().apply { add(5) }
        read(cache, store)
        store.add(6)
        cache.inserted("family", 6)
        store.add(2)
        cache.inserted("family", 2)
        store.add(8)
        cache.inserted("family", 8) // 다시 읽기로 정해진 뒤에는 뒤에 온 글이 있어도 그대로다
        assertEquals(listOf(2L, 5L, 6L, 8L), seqs(read(cache, store)))
        assertEquals(2, store.all)
        assertTrue(store.after.isEmpty())
    }

    @Test fun firstRowOfAnEmptyRoomReloads() {
        val cache = MessageCache()
        val store = Store()
        assertTrue(read(cache, store).isEmpty())
        store.add(1)
        cache.inserted("family", 1)
        assertEquals(listOf(1L), seqs(read(cache, store)))
        assertEquals(2, store.all)
        assertTrue(store.after.isEmpty())
    }

    @Test fun insertIntoARoomNeverReadIsNotAnError() {
        val cache = MessageCache()
        val store = Store().apply { add(1) }
        cache.inserted("family", 1)
        assertEquals(listOf(1L), seqs(read(cache, store)))
        assertEquals(1, store.all)
    }

    @Test fun appendThatFindsNothingKeepsTheSameList() {
        // 기기에 따라 이미 있는 (room, seq) 의 삽입이 -1 이 아닐 수 있다 — 그때도 목록은 그대로여야 한다.
        val cache = MessageCache()
        val store = Store().apply { add(1); add(2) }
        val first = read(cache, store)
        cache.inserted("family", 3) // 저장소에는 들어가지 않았다
        assertSame(first, read(cache, store))
        assertSame(first, read(cache, store))
        assertEquals(1, store.all)
        assertEquals(listOf(2L), store.after, "asked once, then fresh again")
    }

    @Test fun changedDeviceIdReloadsBecauseMineDependsOnIt() {
        val cache = MessageCache()
        val store = Store().apply { add(1) }
        val first = read(cache, store, device = null)
        val second = read(cache, store, device = me)
        assertNotSame(first, second)
        assertSame(second, read(cache, store, device = me))
        assertEquals(2, store.all)
    }

    @Test fun roomsAreIndependent() {
        val cache = MessageCache()
        val family = Store().apply { add(1) }
        val sogyo = Store().apply { add(1); add(2) }
        val a = read(cache, family, room = "family")
        val b = read(cache, sogyo, room = "sogyo")
        sogyo.add(3)
        cache.inserted("sogyo", 3)
        assertSame(a, read(cache, family, room = "family"), "a new row in one room does not touch another room")
        assertEquals(listOf(1L, 2L, 3L), seqs(read(cache, sogyo, room = "sogyo")))
        assertEquals(listOf(1L, 2L), seqs(b))
        assertEquals(1, family.all)
        assertEquals(1, sogyo.all)
        assertEquals(listOf(2L), sogyo.after)
    }

    @Test fun clearForgetsEveryRoom() {
        val cache = MessageCache()
        val store = Store().apply { add(1) }
        val first = read(cache, store)
        cache.clear()
        val second = read(cache, store)
        assertNotSame(first, second)
        assertEquals(2, store.all)
    }

    @Test fun failedReadLeavesTheCacheUntouched() {
        val cache = MessageCache()
        val store = Store().apply { add(1) }
        store.failNext = true
        assertFailsWith<IllegalStateException> { read(cache, store) }
        assertEquals(listOf(1L), seqs(read(cache, store)), "the next read tries again")
        assertEquals(1, store.all)
    }
}
