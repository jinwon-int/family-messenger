// FCM 등록(#904 D) — 이 기기의 FCM 등록 토큰을 릴레이 `POST /v2/push/devices {"device","fcm_token","topic"}` 로 알린다(#904 G3 와이어).
// 코어의 `registerPush` 는 `apns_token`(base64 바이트)만 보내므로 Android 는 여기서 직접 보낸다 — 인증은 코어 요청과 같은 헤더(허브가 주입한 `http`).
//   - 같은 (릴레이·기기·토큰)은 한 번만 올리고, [REFRESH_MS] 가 지나면 다시 올린다(릴레이가 UNREGISTERED 로 지운 행을 스스로 되살린다).
//   - 400(형식·허용 목록·G3 이전 릴레이의 `bad_request`)은 같은 값으로 다시 보내도 같으므로 [REFUSED_RETRY_MS] 동안 쉰다.
//   - 응답 없음·401/403(등록 전·세션 만료)·5xx 는 [RETRY_MS] 뒤 다시.
//   - 「이 기기 지우기」 전에 `DELETE /v2/push/devices?device=` 로 지운다(실패해도 지우기는 계속 — 릴레이는 토큰이 죽으면 행을 지운다).
// android.* 없음 — 전송(`http`)·시계(`nowMs`)·저장(`Store`)을 주입받아 JVM 단위 테스트(`PushRegistrationTest`)로 돈다.
package com.seoyoon_family.hande.core

import java.security.MessageDigest

class PushRegistration(
    private val store: Store,
    private val relayUrl: () -> String?,
    private val device: () -> String?,
    /** 등록 topic = 애플리케이션 id(`com.seoyoon_family.hande`). 릴레이 `-apns-topics` 허용 목록과 견준다. */
    private val topic: String,
    /** 응답이 있으면 상태·본문, 응답이 없으면(연결 실패·타임아웃) null. */
    private val http: (method: String, url: String, body: ByteArray?) -> RoomOrderSync.Reply?,
    /** 벽시계(ms) — 다시 올릴 때를 프로세스가 바뀌어도 기억해야 해서 단조 시계가 아니다. */
    private val nowMs: () -> Long,
    private val log: (String) -> Unit = {},
) {
    /** 로컬 영속(`Settings` 가 구현). 토큰 원문은 두지 않는다 — 지문(sha256)과 시각만. */
    interface Store {
        /** `ok|<지문>|<ms>` 또는 `refused|<지문>|<ms>`. 없으면 null. */
        var pushRegistered: String?
    }

    enum class Outcome {
        /** 릴레이·기기·토큰 중 없는 것이 있다(설정 전 · 토큰을 아직 못 받음). */
        NOT_READY,
        /** 이미 올린 값 그대로다(요청 없음). */
        UP_TO_DATE,
        REGISTERED,
        /** 400 — 같은 값으로는 다시 보내지 않는다(한동안). */
        REFUSED,
        /** 응답 없음·401/403·5xx — 조금 뒤 다시. */
        RETRY,
    }

    private val lock = Any()
    /** 일시 실패 뒤 다음 시도 시각(메모리 — 프로세스가 다시 뜨면 바로 다시 해 본다). */
    private var retryAt = 0L

    /** 지금 요청을 보낼 일이 있나(네트워크 없음) — 허브가 틱마다 싸게 묻는다. */
    fun due(token: String?): Boolean = synchronized(lock) { plan(token) != null }

    /** 필요하면 올린다. 네트워크 — IO 에서, 한 번에 하나씩 부른다. */
    fun sync(token: String?): Outcome {
        val target = synchronized(lock) {
            if (clean(token) == null || base(relayUrl()) == null || device() == null) return Outcome.NOT_READY
            plan(token) ?: return Outcome.UP_TO_DATE
        }
        val reply = http("POST", target.url, target.body.toByteArray(Charsets.UTF_8))
        val now = nowMs()
        return synchronized(lock) {
            when {
                reply == null -> { retryAt = now + RETRY_MS; log("push register: no response"); Outcome.RETRY }
                reply.status == 204 || reply.status == 200 -> {
                    store.pushRegistered = "ok|${target.print}|$now"
                    retryAt = 0L
                    log("push register: ok")
                    Outcome.REGISTERED
                }
                reply.status == 400 -> {
                    store.pushRegistered = "refused|${target.print}|$now"
                    log("push register: refused 400 ${errorCode(reply.body)}")
                    Outcome.REFUSED
                }
                else -> { retryAt = now + RETRY_MS; log("push register: status ${reply.status}"); Outcome.RETRY }
            }
        }
    }

    /** 릴레이의 등록을 지운다(이 기기 지우기). 지웠거나 원래 없으면 참. 로컬 기록은 결과와 무관하게 지운다. */
    fun unregister(): Boolean {
        val base = base(relayUrl())
        val dev = device()
        synchronized(lock) { store.pushRegistered = null; retryAt = 0L }
        if (base == null || dev == null) return false
        val reply = http("DELETE", "$base$PATH?device=" + java.net.URLEncoder.encode(dev, "UTF-8"), null)
        log("push unregister: ${reply?.status ?: "no response"}")
        return reply != null && (reply.status == 204 || reply.status == 200)
    }

    /** 로컬 기록만 지운다(다시 설정·로그인으로 릴레이나 신원이 바뀌었을 때 다음 `sync` 가 새로 올리게). */
    fun forget() = synchronized(lock) { store.pushRegistered = null; retryAt = 0L }

    private class Target(val url: String, val body: String, val print: String)

    /** 보낼 요청, 보낼 것이 없으면 null. `lock` 안에서. */
    private fun plan(token: String?): Target? {
        val t = clean(token) ?: return null
        val base = base(relayUrl()) ?: return null
        val dev = device() ?: return null
        val now = nowMs()
        val print = fingerprint(base, dev, t)
        val saved = store.pushRegistered?.split('|')
        if (saved != null && saved.size == 3 && saved[1] == print) {
            val at = saved[2].toLongOrNull() ?: 0L
            val age = now - at
            // 시계가 뒤로 갔으면(age < 0) 낡은 것으로 본다.
            if (saved[0] == "ok" && age in 0 until REFRESH_MS) return null
            if (saved[0] == "refused" && age in 0 until REFUSED_RETRY_MS) return null
        }
        if (now < retryAt) return null
        return Target("$base$PATH", body(dev, t, topic), print)
    }

    companion object {
        const val PATH = "/v2/push/devices"
        /** 같은 값이라도 이만큼 지나면 다시 올린다(7일). */
        const val REFRESH_MS = 7L * 24 * 60 * 60 * 1000
        /** 400 뒤 같은 값으로 다시 해 보기까지(6시간 — 릴레이가 G3 로 바뀌거나 허용 목록이 고쳐졌을 수 있다). */
        const val REFUSED_RETRY_MS = 6L * 60 * 60 * 1000
        /** 일시 실패 뒤 다시 해 보기까지(1분). */
        const val RETRY_MS = 60_000L
        /** 릴레이 `maxFCMTokenLen` 과 같다. */
        const val MAX_TOKEN_LEN = 4096

        /** `{"device","fcm_token","topic"}` — 릴레이는 엄격 JSON 이라 다른 키를 넣지 않는다. */
        fun body(device: String, token: String, topic: String): String =
            "{\"device\":${RoomOrder.jsonString(device)},\"fcm_token\":${RoomOrder.jsonString(token)},\"topic\":${RoomOrder.jsonString(topic)}}"

        /** 릴레이 `validFCMToken` 과 같은 규칙: 1~4096자, 보이는 ASCII 만. 아니면 null(보내지 않는다). */
        fun clean(token: String?): String? {
            if (token == null || token.isEmpty() || token.length > MAX_TOKEN_LEN) return null
            for (c in token) if (c.code < 0x21 || c.code > 0x7e) return null
            return token
        }

        private fun base(relayUrl: String?): String? {
            val b = relayUrl?.trim()?.trimEnd('/') ?: return null
            return if (b.startsWith("https://") || b.startsWith("http://")) b else null
        }

        private fun fingerprint(base: String, device: String, token: String): String {
            val d = MessageDigest.getInstance("SHA-256").digest("$base\n$device\n$token".toByteArray(Charsets.UTF_8))
            return d.joinToString("") { "%02x".format(it) }
        }

        /** 로그용: 릴레이 오류 봉투의 `error` 코드만(짧은 영문·숫자·`_`), 못 읽으면 `-`. 본문 전체는 남기지 않는다. */
        private fun errorCode(body: ByteArray): String {
            val m = Regex("\"error\"\\s*:\\s*\"([A-Za-z0-9_]{1,40})\"").find(String(body, Charsets.UTF_8).take(512))
            return m?.groupValues?.get(1) ?: "-"
        }
    }
}
