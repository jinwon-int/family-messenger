// FCM 등록(#904 D) — 가짜 전송·시계·저장으로 본문 모양·한 번만 올리기·다시 올리는 때·거절·일시 실패·지우기를 고정한다.
// android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class PushRegistrationTest {
    private class MemStore(override var pushRegistered: String? = null) : PushRegistration.Store

    private data class Call(val method: String, val url: String, val body: String?)

    /** 응답 대기열을 차례로 돌려준다. `null` = 응답 없음(연결 실패). 대기열이 비면 실패로 알린다. */
    private class FakeRelay {
        val calls = ArrayList<Call>()
        val replies = ArrayDeque<RoomOrderSync.Reply?>()

        fun reply(status: Int, body: String = "") { replies.addLast(RoomOrderSync.Reply(status, body.toByteArray(Charsets.UTF_8))) }
        fun noResponse() { replies.addLast(null) }

        fun send(method: String, url: String, body: ByteArray?): RoomOrderSync.Reply? {
            val call = Call(method, url, body?.toString(Charsets.UTF_8))
            calls += call
            check(replies.isNotEmpty()) { "unexpected request $call" }
            return replies.removeFirst()
        }
    }

    private var clock = 1_800_000_000_000L
    private var relayUrl: String? = RELAY
    private var device: String? = DEVICE
    private val relay = FakeRelay()
    private val logs = ArrayList<String>()

    private fun engine(store: MemStore): PushRegistration =
        PushRegistration(store, relayUrl = { relayUrl }, device = { device }, topic = TOPIC, http = relay::send, nowMs = { clock }, log = { logs += it })

    @Test fun postsTheExactWireBodyOnce() {
        val store = MemStore()
        val push = engine(store)
        assertTrue(push.due(TOKEN))
        relay.reply(204)
        assertEquals(PushRegistration.Outcome.REGISTERED, push.sync(TOKEN))
        assertEquals(1, relay.calls.size)
        val call = relay.calls[0]
        assertEquals("POST", call.method)
        assertEquals("https://relay.example/v2/push/devices", call.url)
        assertEquals("""{"device":"mina-android-a1b2c3","fcm_token":"fID-1:APA91b_abc-DEF","topic":"com.seoyoon_family.hande"}""", call.body)
        // 같은 값은 다시 올리지 않는다(요청 없음).
        assertFalse(push.due(TOKEN))
        assertEquals(PushRegistration.Outcome.UP_TO_DATE, push.sync(TOKEN))
        assertEquals(1, relay.calls.size)
        // 저장에는 토큰 원문이 없다 — 지문과 시각만.
        val saved = store.pushRegistered!!
        assertTrue(saved.startsWith("ok|"), saved)
        assertFalse(saved.contains(TOKEN), "token stored in the clear")
        assertFalse(logs.any { it.contains(TOKEN) }, "token logged")
    }

    @Test fun reRegistersWhenTokenDeviceOrRelayChangesAndAfterAWeek() {
        val store = MemStore()
        val push = engine(store)
        relay.reply(204); push.sync(TOKEN)
        // 토큰 회전
        relay.reply(204)
        assertEquals(PushRegistration.Outcome.REGISTERED, push.sync("fID-2:APA91b_new"))
        assertTrue(relay.calls.last().body!!.contains("\"fcm_token\":\"fID-2:APA91b_new\""))
        // 다른 기기 ID(이 기기 지우기 뒤 다시 설정)
        device = "mina-android-ffffff"
        relay.reply(204)
        assertEquals(PushRegistration.Outcome.REGISTERED, push.sync("fID-2:APA91b_new"))
        // 다른 릴레이
        relayUrl = "https://other.example/"
        relay.reply(204)
        assertEquals(PushRegistration.Outcome.REGISTERED, push.sync("fID-2:APA91b_new"))
        assertEquals("https://other.example/v2/push/devices", relay.calls.last().url)
        assertEquals(4, relay.calls.size)
        // 7일이 지나기 직전까지는 그대로, 지나면 한 번 더(릴레이가 지운 행을 되살린다).
        clock += PushRegistration.REFRESH_MS - 1
        assertFalse(push.due("fID-2:APA91b_new"))
        clock += 1
        relay.reply(204)
        assertEquals(PushRegistration.Outcome.REGISTERED, push.sync("fID-2:APA91b_new"))
        assertEquals(5, relay.calls.size)
        // 시계가 뒤로 가면 낡은 것으로 보고 다시 올린다.
        clock -= 10 * PushRegistration.REFRESH_MS
        assertTrue(push.due("fID-2:APA91b_new"))
    }

    @Test fun aRefusalIsNotRepeatedForSixHours() {
        val store = MemStore()
        val push = engine(store)
        // G3 이전 릴레이는 모르는 필드를 400 bad_request 로 거절한다.
        relay.reply(400, """{"error":"bad_request","detail":"secret-looking detail"}""")
        assertEquals(PushRegistration.Outcome.REFUSED, push.sync(TOKEN))
        assertTrue(logs.last().contains("bad_request"))
        assertFalse(logs.last().contains("secret-looking"), "relay reply body logged")
        assertFalse(push.due(TOKEN))
        assertEquals(PushRegistration.Outcome.UP_TO_DATE, push.sync(TOKEN))
        assertEquals(1, relay.calls.size)
        clock += PushRegistration.REFUSED_RETRY_MS
        relay.reply(204)
        assertEquals(PushRegistration.Outcome.REGISTERED, push.sync(TOKEN))
        // 거절 뒤라도 토큰이 바뀌면 바로 다시 해 본다.
        val push2 = engine(MemStore("refused|0000|$clock"))
        relay.reply(204)
        assertEquals(PushRegistration.Outcome.REGISTERED, push2.sync(TOKEN))
    }

    @Test fun transientFailuresRetryAfterAMinute() {
        val push = engine(MemStore())
        relay.noResponse()
        assertEquals(PushRegistration.Outcome.RETRY, push.sync(TOKEN))
        assertFalse(push.due(TOKEN), "retried at once after a failed attempt")
        clock += PushRegistration.RETRY_MS - 1
        assertFalse(push.due(TOKEN))
        clock += 1
        // 등록 전(403 device_subject_mismatch)·세션 만료(401)·5xx 도 같은 규칙.
        for (status in listOf(403, 401, 502)) {
            relay.reply(status, """{"error":"device_subject_mismatch"}""")
            assertEquals(PushRegistration.Outcome.RETRY, push.sync(TOKEN), "status $status")
            assertFalse(push.due(TOKEN))
            clock += PushRegistration.RETRY_MS
        }
        relay.reply(204)
        assertEquals(PushRegistration.Outcome.REGISTERED, push.sync(TOKEN))
        assertEquals(5, relay.calls.size)
    }

    @Test fun nothingIsSentBeforeEverythingIsKnown() {
        val push = engine(MemStore())
        assertEquals(PushRegistration.Outcome.NOT_READY, push.sync(null))
        assertEquals(PushRegistration.Outcome.NOT_READY, push.sync(""))
        assertEquals(PushRegistration.Outcome.NOT_READY, push.sync("has space"))
        assertEquals(PushRegistration.Outcome.NOT_READY, push.sync("한글토큰"))
        assertEquals(PushRegistration.Outcome.NOT_READY, push.sync("a".repeat(PushRegistration.MAX_TOKEN_LEN + 1)))
        device = null
        assertEquals(PushRegistration.Outcome.NOT_READY, push.sync(TOKEN))
        device = DEVICE
        relayUrl = null
        assertEquals(PushRegistration.Outcome.NOT_READY, push.sync(TOKEN))
        relayUrl = "ftp://relay.example"
        assertEquals(PushRegistration.Outcome.NOT_READY, push.sync(TOKEN))
        assertFalse(push.due(TOKEN))
        assertEquals(0, relay.calls.size)
        assertNull(PushRegistration.clean("line\nbreak"))
        assertEquals("a".repeat(PushRegistration.MAX_TOKEN_LEN), PushRegistration.clean("a".repeat(PushRegistration.MAX_TOKEN_LEN)))
    }

    @Test fun unregisterDeletesTheRowAndForgetsLocally() {
        val store = MemStore()
        val push = engine(store)
        relay.reply(204); push.sync(TOKEN)
        relay.reply(204)
        assertTrue(push.unregister())
        assertEquals(Call("DELETE", "https://relay.example/v2/push/devices?device=mina-android-a1b2c3", null), relay.calls.last())
        assertNull(store.pushRegistered)
        // 지운 뒤 같은 토큰은 다시 올릴 수 있다.
        assertTrue(push.due(TOKEN))
        // 응답이 없어도 로컬 기록은 지운다(지우기는 계속된다).
        relay.reply(204); push.sync(TOKEN)
        relay.noResponse()
        assertFalse(push.unregister())
        assertNull(store.pushRegistered)
        // 설정이 없으면 요청 없이 끝난다.
        relayUrl = null
        val before = relay.calls.size
        assertFalse(push.unregister())
        assertEquals(before, relay.calls.size)
    }

    @Test fun forgetMakesTheNextSyncRegisterAgain() {
        val store = MemStore()
        val push = engine(store)
        relay.reply(204); push.sync(TOKEN)
        push.forget()
        assertNull(store.pushRegistered)
        relay.reply(204)
        assertEquals(PushRegistration.Outcome.REGISTERED, push.sync(TOKEN))
    }

    @Test fun bodyEscapesJsonAndCarriesOnlyThreeKeys() {
        assertEquals(
            """{"device":"d\"1","fcm_token":"t\\2","topic":"com.seoyoon_family.hande"}""",
            PushRegistration.body("d\"1", "t\\2", TOPIC),
        )
    }

    private companion object {
        const val RELAY = "https://relay.example"
        const val DEVICE = "mina-android-a1b2c3"
        const val TOPIC = "com.seoyoon_family.hande"
        const val TOKEN = "fID-1:APA91b_abc-DEF"
    }
}
