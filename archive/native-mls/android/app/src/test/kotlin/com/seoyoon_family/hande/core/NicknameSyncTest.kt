// 사람 닉네임 동기화(#1077 nickname v1) — 가짜 전송·시계·저장으로 채택·60초 간격·404·일시 실패·저장 결과·GET/PUT 한 줄 실행을 고정한다.
// 웹 `tests/nicknames.test.mjs` 의 createNicknameSync 경우들과 같다. android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.test.fail

class NicknameSyncTest {
    private class MemStore(
        override var nicknames: Map<String, String> = emptyMap(),
        override var nicknameOwners: Map<String, String> = emptyMap(),
    ) : NicknameSync.Store

    private data class Call(val method: String, val url: String, val body: String?)

    /** 응답 대기열을 차례로 돌려준다. `null` = 응답 없음(연결 실패). 대기열이 비면 실패로 알린다. */
    private class FakeRelay {
        val calls = ArrayList<Call>()
        val replies = ArrayDeque<RoomOrderSync.Reply?>()
        /** 요청을 받는 순간 할 일(예: GET 이 도는 사이 기기 지우기). */
        var onCall: ((Call) -> Unit)? = null

        fun reply(status: Int, body: String) { replies.addLast(RoomOrderSync.Reply(status, body.toByteArray(Charsets.UTF_8))) }
        fun noResponse() { replies.addLast(null) }

        fun send(method: String, url: String, body: ByteArray?): RoomOrderSync.Reply? {
            val call = Call(method, url, body?.toString(Charsets.UTF_8))
            calls += call
            onCall?.invoke(call)
            check(replies.isNotEmpty()) { "unexpected request $call" }
            return replies.removeFirst()
        }
    }

    private var clock = 1_000_000L
    private val relay = FakeRelay()
    private val changes = ArrayList<Map<String, String>>()

    private fun engine(store: MemStore): NicknameSync =
        NicknameSync(store, relayUrl = { RELAY }, device = { DEVICE }, http = relay::send, now = { clock })
            .also { it.onChange = { table -> changes += table } }

    // ---- 규칙 1: 불러올 때 GET, 표를 통째로 채택 ----

    @Test fun pullAdoptsTheWholeTableAtMostEverySixtySeconds() {
        val store = MemStore()
        val e = engine(store)
        assertTrue(e.isDue(), "시작하면 바로 묻는다")
        relay.reply(200, """{"nicknames":{"mom":"엄마"},"updated_at":5}""")
        assertEquals(NicknameSync.Pull.ADOPTED, e.pull())
        assertEquals(listOf(Call("GET", "$RELAY/v2/nicknames?device=$DEVICE", null)), relay.calls)
        assertEquals(mapOf("mom" to "엄마"), e.table)
        assertEquals(mapOf("mom" to "엄마"), store.nicknames, "이 기기에 둔다(오프라인 시작·알림 제목)")
        assertEquals(listOf(mapOf("mom" to "엄마")), changes)

        clock += NicknameSync.MIN_INTERVAL_MS - 1
        assertFalse(e.isDue())
        assertEquals(NicknameSync.Pull.SKIPPED, e.pull())
        assertEquals(1, relay.calls.size, "60초 안에는 다시 묻지 않는다")
        relay.reply(200, """{"nicknames":{"mom":"엄마"},"updated_at":5}""")
        assertEquals(NicknameSync.Pull.SAME, e.pull(force = true), "force 는 간격을 보지 않는다")
        assertEquals(1, changes.size, "같은 표면 다시 그리지 않는다")

        clock += NicknameSync.MIN_INTERVAL_MS
        assertTrue(e.isDue())
        relay.reply(200, """{"nicknames":{},"updated_at":6}""") // 다른 기기에서 지움 → 빈 표
        assertEquals(NicknameSync.Pull.ADOPTED, e.pull())
        assertEquals(emptyMap<String, String>(), e.table)
        assertEquals(emptyMap<String, String>(), store.nicknames)
        assertEquals(2, changes.size)
    }

    @Test fun startsFromTheCachedTable() {
        val e = engine(MemStore(mapOf("mom" to "엄마")))
        assertEquals(mapOf("mom" to "엄마"), e.table, "네트워크 전에도 지난 표로 그린다")
        assertTrue(relay.calls.isEmpty())
    }

    @Test fun oldRelayUsesBuiltInNamesForTheSession() {
        val store = MemStore(mapOf("mom" to "엄마"))
        val e = engine(store)
        relay.reply(404, "404 page not found")
        assertEquals(NicknameSync.Pull.DISABLED, e.pull())
        assertFalse(e.supported)
        clock += 10 * NicknameSync.MIN_INTERVAL_MS
        assertFalse(e.isDue(), "이 세션 동안 다시 묻지 않는다")
        assertEquals(NicknameSync.Pull.DISABLED, e.pull(force = true))
        assertEquals(1, relay.calls.size)
        assertEquals(mapOf("mom" to "엄마"), e.table, "지난 표는 그대로")
        e.resetSession() // 다시 로그인
        assertTrue(e.supported)
        assertTrue(e.isDue())
    }

    @Test fun transientFailuresKeepTheTableAndRetryNextCycle() {
        val store = MemStore(mapOf("mom" to "엄마"))
        val e = engine(store)
        relay.noResponse()
        assertEquals(NicknameSync.Pull.ERROR, e.pull())
        assertFalse(e.isDue(), "곧바로 다시 하지 않는다")
        clock += NicknameSync.MIN_INTERVAL_MS
        relay.reply(500, """{"error":"internal"}""")
        assertEquals(NicknameSync.Pull.ERROR, e.pull())
        clock += NicknameSync.MIN_INTERVAL_MS
        relay.reply(401, """{"error":"unauthorized"}""")
        assertEquals(NicknameSync.Pull.ERROR, e.pull())
        clock += NicknameSync.MIN_INTERVAL_MS
        relay.reply(200, """{"nope":1}""")
        assertEquals(NicknameSync.Pull.ERROR, e.pull())
        assertEquals(4, relay.calls.size)
        assertEquals(mapOf("mom" to "엄마"), e.table)
        assertEquals(mapOf("mom" to "엄마"), store.nicknames)
        assertTrue(e.supported)
        assertTrue(changes.isEmpty())
    }

    // ---- 규칙 2: 내 저장은 응답의 actor 로 바로 ----

    @Test fun saveAppliesTheResponseActorAndClearRemovesIt() {
        val store = MemStore(mapOf("dad" to "아빠"))
        val e = engine(store)
        relay.reply(200, """{"actor":"mom","nickname":"엄마","updated_at":7}""")
        assertEquals(NicknameSync.SaveResult.Saved("mom", "엄마"), e.save("엄마"))
        assertEquals(Call("PUT", "$RELAY/v2/me/nickname", """{"device":"$DEVICE","nickname":"엄마"}"""), relay.calls.last())
        assertEquals(mapOf("dad" to "아빠", "mom" to "엄마"), e.table, "다른 사람 닉네임은 그대로")
        assertEquals(e.table, store.nicknames)

        relay.reply(200, """{"actor":"mom","nickname":"","updated_at":8}""")
        assertEquals(NicknameSync.SaveResult.Saved("mom", ""), e.save(""))
        assertEquals("""{"device":"$DEVICE","nickname":""}""", relay.calls.last().body)
        assertEquals(mapOf("dad" to "아빠"), e.table, "지우면 기본 이름 표 → actor")
        assertEquals(mapOf("dad" to "아빠"), store.nicknames)
        assertEquals(2, changes.size)
    }

    @Test fun saveFailureReasons() {
        val store = MemStore()
        val e = engine(store)
        relay.noResponse()
        assertEquals(NicknameSync.SaveResult.Network, e.save("a"))
        relay.reply(400, """{"error":"bad_nickname","detail":"forbidden character U+202E"}""")
        assertEquals(NicknameSync.SaveResult.Invalid("forbidden character U+202E"), e.save("a"))
        relay.reply(400, """{"error":"nickname_required"}""")
        assertEquals(NicknameSync.SaveResult.Rejected("400 nickname_required"), e.save("a"))
        relay.reply(403, """{"error":"device_subject_mismatch"}""")
        assertEquals(NicknameSync.SaveResult.Rejected("403 device_subject_mismatch"), e.save("a"))
        relay.reply(200, """{"nickname":"x"}""") // actor 없음
        assertEquals(NicknameSync.SaveResult.Rejected("200"), e.save("a"))
        assertTrue(e.supported)
        relay.reply(404, "404 page not found")
        assertEquals(NicknameSync.SaveResult.Unsupported, e.save("a"))
        assertFalse(e.supported, "404 면 이 세션의 GET 도 멈춘다")
        assertEquals(NicknameSync.Pull.DISABLED, e.pull())
        assertEquals(6, relay.calls.size)
        assertEquals(emptyMap<String, String>(), e.table)
        assertTrue(changes.isEmpty())
    }

    @Test fun nothingIsSentBeforeTheDeviceIsKnown() {
        val e = NicknameSync(MemStore(), relayUrl = { RELAY }, device = { null }, http = relay::send, now = { clock })
        assertEquals(NicknameSync.SaveResult.Network, e.save("엄마"))
        assertEquals(NicknameSync.Pull.ERROR, e.pull())
        assertTrue(relay.calls.isEmpty())
    }

    // ---- 규칙 4: GET 과 PUT 은 한 줄로 ----

    @Test fun aLateGetDoesNotOverwriteAFreshSave() {
        val getStarted = CountDownLatch(1)
        val releaseGet = CountDownLatch(1)
        val order = Collections.synchronizedList(ArrayList<String>())
        val e = NicknameSync(MemStore(), relayUrl = { RELAY }, device = { DEVICE }, now = { clock }, http = { method, _, _ ->
            if (method == "GET") {
                getStarted.countDown()
                releaseGet.await(5, TimeUnit.SECONDS)
                order += "get-done"
                RoomOrderSync.Reply(200, """{"nicknames":{},"updated_at":1}""".toByteArray(Charsets.UTF_8))
            } else {
                order += "put"
                RoomOrderSync.Reply(200, """{"actor":"mom","nickname":"엄마","updated_at":2}""".toByteArray(Charsets.UTF_8))
            }
        })
        val puller = thread { e.pull() }
        assertTrue(getStarted.await(5, TimeUnit.SECONDS))
        var saved: NicknameSync.SaveResult? = null
        val saver = thread { saved = e.save("엄마") }
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while (saver.state != Thread.State.BLOCKED) {
            if (System.nanoTime() > deadline) fail("save did not wait for the running GET (state ${saver.state})")
            Thread.sleep(5)
        }
        assertTrue(order.isEmpty(), "PUT 은 GET 이 끝날 때까지 기다린다")
        releaseGet.countDown()
        puller.join(5_000)
        saver.join(5_000)
        assertEquals(listOf("get-done", "put"), order.toList())
        assertEquals(mapOf("mom" to "엄마"), e.table, "늦게 끝난 GET 의 빈 표가 방금 저장한 닉네임을 덮지 않는다")
        assertEquals(NicknameSync.SaveResult.Saved("mom", "엄마"), saved)
    }

    // ---- 기기 지우기 ----

    @Test fun wipeClearsTheTableAndDropsAnAnswerInFlight() {
        val store = MemStore(mapOf("mom" to "엄마"))
        val e = engine(store)
        relay.onCall = { e.clear() } // GET 이 도는 사이 「이 기기 지우기」
        relay.reply(200, """{"nicknames":{"dad":"아빠"},"updated_at":3}""")
        e.pull()
        assertEquals(emptyMap<String, String>(), e.table)
        assertEquals(listOf(emptyMap<String, String>()), changes, "이름 표시도 기본 표로")
        assertEquals(mapOf("mom" to "엄마"), store.nicknames, "지운 뒤에 옛 응답을 저장하지 않는다(prefs 는 Settings.wipe 가 지운다)")
        relay.onCall = null
        assertTrue(e.isDue(), "지운 뒤 새 기기는 바로 묻는다")
    }

    // ---- v1.1: 봇 닉네임은 봇 주인이(릴레이 owners) — 웹 nicknames.test.mjs 의 sync.pull owners · sync.saveOwned 와 같은 경우 ----

    @Test fun pullAdoptsOwnersAndRedrawsWhenOnlyOwnersChange() {
        val store = MemStore()
        val e = engine(store)
        relay.reply(200, """{"nicknames":{},"updated_at":0,"owners":{"dungae":"owner"}}""")
        assertEquals(NicknameSync.Pull.ADOPTED, e.pull(force = true), "닉네임 표는 같아도 주인 표가 바뀌면 채택")
        assertEquals(mapOf("dungae" to "owner"), e.owners)
        assertEquals(mapOf("dungae" to "owner"), store.nicknameOwners, "이 기기에 둔다(오프라인 시작·알림 제목)")
        assertEquals(1, changes.size, "주인 표만 바뀌어도 다시 그린다")
        relay.reply(200, """{"nicknames":{},"updated_at":0,"owners":{"dungae":"owner"}}""")
        assertEquals(NicknameSync.Pull.SAME, e.pull(force = true))
        assertEquals(1, changes.size)
        relay.reply(200, """{"nicknames":{},"updated_at":0}""") // v1 릴레이(owners 없음) → 빈 주인 표
        assertEquals(NicknameSync.Pull.ADOPTED, e.pull(force = true))
        assertEquals(emptyMap<String, String>(), e.owners)
        assertEquals(emptyMap<String, String>(), store.nicknameOwners)
        assertEquals(2, changes.size)
        assertEquals(emptyMap<String, String>(), e.table, "닉네임 표는 그대로")
    }

    @Test fun startsFromTheCachedOwners() {
        val e = engine(MemStore(nicknameOwners = mapOf("dungae" to "owner")))
        assertEquals(mapOf("dungae" to "owner"), e.owners, "네트워크 전에도 지난 주인 표로 그린다")
        assertTrue(relay.calls.isEmpty())
    }

    @Test fun saveOwnedAppliesTheBotActorAndClearRemovesIt() {
        val store = MemStore(mapOf("mom" to "엄마"), mapOf("dungae" to "mom"))
        val e = engine(store)
        relay.reply(200, """{"actor":"dungae","nickname":"바다봇🎭","updated_at":7}""")
        assertEquals(NicknameSync.SaveResult.Saved("dungae", "바다봇🎭"), e.saveOwned("dungae", "바다봇🎭"))
        assertEquals(Call("PUT", "$RELAY/v2/actors/dungae/nickname", """{"device":"$DEVICE","nickname":"바다봇🎭"}"""), relay.calls.last())
        assertEquals(mapOf("mom" to "엄마", "dungae" to "바다봇🎭"), e.table, "다른 actor 닉네임은 그대로")
        assertEquals(e.table, store.nicknames)
        assertEquals(mapOf("dungae" to "mom"), e.owners, "PUT 은 주인 표를 건드리지 않는다")

        relay.reply(200, """{"actor":"dungae","nickname":"","updated_at":8}""")
        assertEquals(NicknameSync.SaveResult.Saved("dungae", ""), e.saveOwned("dungae", ""))
        assertEquals("""{"device":"$DEVICE","nickname":""}""", relay.calls.last().body)
        assertEquals(mapOf("mom" to "엄마"), e.table, "지우면 그 봇은 고정 이름")
        assertEquals(mapOf("mom" to "엄마"), store.nicknames)
        assertEquals(2, changes.size)
    }

    @Test fun saveOwnedFailureReasons() {
        val e = engine(MemStore())
        relay.reply(403, """{"error":"not_owner","detail":"actor mom is not the owner of dungae"}""")
        assertEquals(NicknameSync.SaveResult.NotOwner("actor mom is not the owner of dungae"), e.saveOwned("dungae", "a"))
        relay.reply(404, "404 page not found")
        assertEquals(NicknameSync.SaveResult.Unsupported, e.saveOwned("dungae", "a"))
        assertTrue(e.supported, "주인 경로 404 는 사람 닉네임 동기화를 끄지 않는다")
        assertTrue(e.isDue())
        relay.reply(400, """{"error":"bad_nickname","detail":"leading or trailing space"}""")
        assertEquals(NicknameSync.SaveResult.Invalid("leading or trailing space"), e.saveOwned("dungae", "a"))
        relay.reply(500, """{"error":"actor_owners_unavailable"}""")
        assertEquals(NicknameSync.SaveResult.Rejected("500 actor_owners_unavailable"), e.saveOwned("dungae", "a"))
        relay.reply(403, """{"error":"device_subject_mismatch"}""")
        assertEquals(NicknameSync.SaveResult.Rejected("403 device_subject_mismatch"), e.saveOwned("dungae", "a"), "not_owner 가 아닌 403 은 거절")
        relay.reply(200, """{"actor":"sogyo","nickname":"x","updated_at":9}""")
        assertEquals(NicknameSync.SaveResult.Rejected("200"), e.saveOwned("dungae", "a"), "응답 actor 가 그 봇이 아니면 거절")
        relay.noResponse()
        assertEquals(NicknameSync.SaveResult.Network, e.saveOwned("dungae", "a"))
        assertEquals(7, relay.calls.size)
        assertEquals(emptyMap<String, String>(), e.table)
        assertTrue(changes.isEmpty())
    }

    @Test fun saveOwnedSendsNothingBeforeTheDeviceIsKnown() {
        val e = NicknameSync(MemStore(), relayUrl = { RELAY }, device = { null }, http = relay::send, now = { clock })
        assertEquals(NicknameSync.SaveResult.Network, e.saveOwned("dungae", "x"))
        assertTrue(relay.calls.isEmpty())
    }

    @Test fun wipeClearsTheOwnersToo() {
        val store = MemStore(nicknameOwners = mapOf("dungae" to "mom"))
        val e = engine(store)
        e.clear()
        assertEquals(emptyMap<String, String>(), e.owners)
        assertEquals(listOf(emptyMap<String, String>()), changes, "봇 이름도 고정 표로 다시 그린다")
    }

    private companion object {
        const val RELAY = "https://relay.example"
        const val DEVICE = "mom-android-a1b2c3"
    }
}
