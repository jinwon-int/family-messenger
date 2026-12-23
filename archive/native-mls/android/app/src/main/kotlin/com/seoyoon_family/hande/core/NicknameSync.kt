// 사람 닉네임 동기화(#1077 nickname v1) — 웹 `web/hande/nicknames.js` `createNicknameSync` 와 같은 상태 기계.
//   1. 목록을 불러올 때(허브 틱·전면 복귀, 최소 60초 간격) GET → 받은 표를 통째로 채택하고 이 기기(`Store`)에 둔다(오프라인 시작·알림 제목용).
//   2. 내가 바꾸면 PUT 응답의 actor 로 표를 바로 고친다(`""` = 그 actor 를 지움 → 기본 이름 표 → actor).
//   3. 404(옛 릴레이)면 이 세션 동안 기본 표만(GET·PUT 모두). 네트워크 오류·401/403/5xx·읽을 수 없는 본문은 표 그대로, 다음 주기에 다시.
//   4. GET 과 PUT 은 한 줄로 이어 실행한다 — 늦게 끝난 GET 이 방금 바꾼 내 닉네임을 덮지 않게.
//   5. v1.1(봇 닉네임은 봇 주인이): GET 의 `owners`(봇 → 주인)도 통째로 채택해 이 기기에 둔다 — `owners` 없는 응답(v1 릴레이)은 빈 표.
//      owners 만 바뀌어도 `onChange`(다시 그리기). 주인의 봇 이름 저장(`saveOwned`)은 `PUT /v2/actors/{actor}/nickname` —
//      200 이면 그 봇 actor 로 표를 고치고, 404 는 「지원 안 함」이지만 사람 닉네임 동기화는 끄지 않는다(웹 `saveOwned` 와 같다).
// 화면을 막지 않는다: `pull`/`save` 는 블로킹(네트워크)이라 허브가 IO 에서 부른다. 표 읽기(`table`)·`isDue` 는 네트워크 없음.
// android.* 없음 — 전송(`http`)·시계(`now`)·저장(`Store`)을 주입받아 JVM 단위 테스트(`NicknameSyncTest`)로 돈다.
package com.seoyoon_family.hande.core

class NicknameSync(
    private val store: Store,
    private val relayUrl: () -> String?,
    private val device: () -> String?,
    /** 응답이 있으면 상태·본문, 응답이 없으면(연결 실패·타임아웃) null — `RoomOrderSync` 와 같은 전송. */
    private val http: (method: String, url: String, body: ByteArray?) -> RoomOrderSync.Reply?,
    /** 단조 시계(ms) — 60초 간격 판정용. */
    private val now: () -> Long,
    private val log: (String) -> Unit = {},
) {
    /** 로컬 영속(`Settings` 가 구현) — 릴레이 전체 공통 표라 기기별 키가 아니다(웹 localStorage `hande:nicknames`). */
    interface Store {
        var nicknames: Map<String, String>
        /** v1.1 봇 주인 표(봇 actor → 주인 actor, 웹 localStorage `hande:nickname-owners`) — 오프라인 시작·알림 제목도 주인이 정한 봇 이름으로. */
        var nicknameOwners: Map<String, String>
    }

    /** `pull` 결과(웹 `pull()` 의 문자열과 같은 다섯 가지). */
    enum class Pull { SKIPPED, DISABLED, ADOPTED, SAME, ERROR }

    /** `save`·`saveOwned` 결과(웹 `save()`·`saveOwned()` 의 `{ok}`/`{reason}` 과 같은 갈래). */
    sealed interface SaveResult {
        data class Saved(val actor: String, val nickname: String) : SaveResult
        /** 응답 없음(연결 실패·타임아웃) 또는 아직 보낼 수 없음(릴레이·기기 ID 없음). */
        data object Network : SaveResult
        /** 404 — 옛 릴레이. `save` 는 이 세션의 GET 도 멈추고, `saveOwned`(주인 경로 없음)는 사람 닉네임 동기화를 그대로 둔다. */
        data object Unsupported : SaveResult
        /** 400 `bad_nickname` — `detail` 은 릴레이가 준 이유(영문). */
        data class Invalid(val detail: String) : SaveResult
        /** v1.1 `saveOwned` 의 403 `not_owner` — 이 기기의 actor 가 그 봇의 주인이 아니다(`detail` 은 릴레이가 준 이유, 영문). */
        data class NotOwner(val detail: String) : SaveResult
        /** 그 밖(401/403/5xx · actor 없는(또는 다른) 200) — `detail` = 「상태 오류코드」. */
        data class Rejected(val detail: String) : SaveResult
    }

    /** 상태(표·시각·404 판정) 잠금 — 짧게만 잡는다. */
    private val lock = Any()
    /** GET·PUT 을 한 줄로(규칙 4) — 네트워크 동안 잡는다. */
    private val net = Any()
    @Volatile private var cached: Map<String, String> = store.nicknames
    @Volatile private var cachedOwners: Map<String, String> = store.nicknameOwners
    private var lastPullAt: Long? = null
    @Volatile private var disabled = false
    /** 「이 기기 지우기」 세대 — 도는 사이 지웠으면 그 응답을 버린다(지운 설정에 옛 가족 표를 다시 쓰지 않게). */
    private var epoch = 0L

    /**
     * 표가 바뀌었다(채택·내 저장·봇 이름 저장·지우기) — 허브가 이름 표시에 반영하고 다시 그린다. 잠금 밖에서 부른다.
     * 인자는 닉네임 표. 봇 주인 표만 바뀌어도 부른다(v1.1) — 주인 표는 [owners] 로 읽는다.
     */
    var onChange: ((Map<String, String>) -> Unit)? = null

    /** 지금 표(actor → 닉네임). 시작할 때는 이 기기에 둔 마지막 표. */
    val table: Map<String, String> get() = cached

    /** 지금 봇 주인 표(v1.1, 봇 actor → 주인 actor). 시작할 때는 이 기기에 둔 마지막 표, v1 릴레이면 빈 표. */
    val owners: Map<String, String> get() = cachedOwners

    /** 릴레이가 닉네임을 아는가(404 를 보기 전까지 true) — 설정의 「이름 바꾸기」·안내 문구가 고른다. */
    val supported: Boolean get() = !disabled

    /** 허브 틱이 본다: 404 전이고 60초가 지났는가(처음이면 바로). 네트워크 없음. */
    fun isDue(): Boolean = synchronized(lock) {
        val last = lastPullAt
        !disabled && (last == null || now() - last >= MIN_INTERVAL_MS)
    }

    /**
     * 규칙 1: 때가 됐으면 GET 하고 받은 표를 채택한다. 최소 [MIN_INTERVAL_MS] 간격 — 그 안이면 SKIPPED(`force` 는 간격을 보지 않는다).
     * 블로킹 — 허브가 IO 에서 부른다. 도는 PUT 이 있으면 끝날 때까지 기다린다.
     */
    fun pull(force: Boolean = false): Pull {
        synchronized(lock) {
            if (disabled) return Pull.DISABLED
            val t = now()
            val last = lastPullAt
            if (!force && last != null && t - last < MIN_INTERVAL_MS) return Pull.SKIPPED
            lastPullAt = t
        }
        return synchronized(net) { pullNow() }
    }

    private fun pullNow(): Pull {
        val start = synchronized(lock) { if (disabled) return Pull.DISABLED; epoch }
        val url = relayUrl()?.let { r -> device()?.let { d -> Nicknames.getUrl(r, d) } } ?: return Pull.ERROR
        val r = http("GET", url, null)
        return when {
            r == null -> { log("nickname: GET no response — retry later"); Pull.ERROR }
            r.status == 404 -> disable("GET")
            r.status != 200 -> { log("nickname: GET ${r.status} — retry later"); Pull.ERROR }
            else -> {
                val parsed = Nicknames.parse(String(r.body, Charsets.UTF_8))
                // 규칙 5: owners 없는 응답(v1 릴레이)은 빈 주인 표 — 봇 이름은 고정 표로 돌아간다.
                if (parsed == null) { log("nickname: GET 200 unreadable — ignored"); Pull.ERROR }
                else if (adopt(start, parsed.owners ?: emptyMap()) { parsed.nicknames }) Pull.ADOPTED else Pull.SAME
            }
        }
    }

    /**
     * 규칙 2: 내 닉네임 저장(`""` = 기본 이름으로). 규칙·겹침 검사는 부르는 쪽이 먼저 한다(`Nicknames.problem` · `Nicknames.takenBy`).
     * 블로킹 — 허브가 IO 에서 부른다. 도는 GET 이 있으면 끝날 때까지 기다린다(그 GET 이 이 저장을 덮지 않는다).
     */
    fun save(nickname: String): SaveResult = synchronized(net) { saveNow(nickname) }

    private fun saveNow(nickname: String): SaveResult {
        val start = synchronized(lock) { epoch }
        val dev = device() ?: return SaveResult.Network
        val url = relayUrl()?.let { Nicknames.putUrl(it) } ?: return SaveResult.Network
        val r = http("PUT", url, Nicknames.putBody(dev, nickname).toByteArray(Charsets.UTF_8)) ?: return SaveResult.Network
        if (r.status == 404) { disable("PUT"); return SaveResult.Unsupported }
        val body = String(r.body, Charsets.UTF_8)
        val (error, detail) = Nicknames.errorOf(body)
        if (r.status == 400 && error == "bad_nickname") return SaveResult.Invalid(detail ?: "")
        val actor = if (r.status == 200) Nicknames.savedActor(body) else null
        if (actor == null) return SaveResult.Rejected("${r.status} ${error ?: ""}".trim())
        adopt(start) { current -> LinkedHashMap(current).apply { if (nickname.isEmpty()) remove(actor) else put(actor, nickname) } }
        log(if (nickname.isEmpty()) "nickname: cleared (back to the built-in name)" else "nickname: saved")
        return SaveResult.Saved(actor, nickname)
    }

    /**
     * 규칙 5(v1.1): 내가 주인인 봇([actor])의 이름 저장(`""` = 기본 이름으로) — `PUT /v2/actors/{actor}/nickname`. 규칙·겹침 검사는 부르는
     * 쪽이 먼저 한다(`Nicknames.takenBy` 의 selfActor = 그 봇). 결과 갈래는 웹 `saveOwned` 와 같다: 403 `not_owner` → [SaveResult.NotOwner],
     * 404 → [SaveResult.Unsupported](사람 닉네임 동기화는 끄지 않는다), 400 `bad_nickname` → [SaveResult.Invalid], 응답 actor 가 그 봇이
     * 아닌 200 과 그 밖 → [SaveResult.Rejected]. 블로킹 — 허브가 IO 에서 부른다. GET·PUT 과 한 줄로 돈다(규칙 4).
     */
    fun saveOwned(actor: String, nickname: String): SaveResult = synchronized(net) { saveOwnedNow(actor, nickname) }

    private fun saveOwnedNow(target: String, nickname: String): SaveResult {
        val start = synchronized(lock) { epoch }
        val dev = device() ?: return SaveResult.Network
        val url = relayUrl()?.let { Nicknames.actorPutUrl(it, target) } ?: return SaveResult.Network
        val r = http("PUT", url, Nicknames.putBody(dev, nickname).toByteArray(Charsets.UTF_8)) ?: return SaveResult.Network
        // 404 = 주인 경로가 없는 릴레이(v1 또는 -actor-owners 없음) — 사람 닉네임 동기화는 그대로 둔다(disable 하지 않는다).
        if (r.status == 404) { log("nickname: relay has no bot-owner route (PUT 404)"); return SaveResult.Unsupported }
        val body = String(r.body, Charsets.UTF_8)
        val (error, detail) = Nicknames.errorOf(body)
        if (r.status == 403 && error == "not_owner") return SaveResult.NotOwner(detail ?: "")
        if (r.status == 400 && error == "bad_nickname") return SaveResult.Invalid(detail ?: "")
        if (r.status != 200 || Nicknames.savedActor(body) != target) return SaveResult.Rejected("${r.status} ${error ?: ""}".trim())
        adopt(start) { current -> LinkedHashMap(current).apply { if (nickname.isEmpty()) remove(target) else put(target, nickname) } }
        log(if (nickname.isEmpty()) "nickname: bot $target cleared (back to the built-in name)" else "nickname: bot $target saved")
        return SaveResult.Saved(target, nickname)
    }

    /** 새 세션(다시 설정·로그인): 404 판정을 지우고 다음 틱에 바로 묻는다. 표는 그대로(같은 가족). */
    fun resetSession() = synchronized(lock) { disabled = false; lastPullAt = null }

    /** 기기 지우기: 메모리 표(닉네임·봇 주인)도 비운다(prefs 는 `Settings.wipe` 가 지운다). 도는 GET·PUT 의 응답은 버린다. */
    fun clear() {
        val changed = synchronized(lock) {
            epoch++
            disabled = false
            lastPullAt = null
            val had = cached.isNotEmpty() || cachedOwners.isNotEmpty()
            cached = emptyMap()
            cachedOwners = emptyMap()
            had
        }
        if (changed) onChange?.invoke(emptyMap())
    }

    private fun disable(where: String): Pull {
        synchronized(lock) {
            if (!disabled) log("nickname: relay has no nickname v1 ($where 404) — built-in names only this session")
            disabled = true
        }
        return Pull.DISABLED
    }

    /**
     * 새 표를 채택(같으면 그대로). [owners] 를 주면(GET) 봇 주인 표도 — null 이면(PUT) 주인 표는 그대로. 지우기 세대가 바뀌었으면 버린다.
     * 둘 중 하나라도 바뀌었으면 true — `onChange` 는 잠금 밖에서.
     */
    private fun adopt(start: Long, owners: Map<String, String>? = null, next: (Map<String, String>) -> Map<String, String>): Boolean {
        val adopted = synchronized(lock) {
            if (epoch != start) return false
            val fresh = next(cached)
            val freshOwners = owners?.takeIf { it != cachedOwners }
            if (fresh == cached && freshOwners == null) null else {
                if (fresh != cached) {
                    cached = fresh
                    store.nicknames = fresh
                }
                if (freshOwners != null) {
                    cachedOwners = freshOwners
                    store.nicknameOwners = freshOwners
                }
                cached
            }
        } ?: return false
        onChange?.invoke(adopted)
        return true
    }

    companion object {
        /** GET 최소 간격 — 틱·전면 복귀마다 묻지 않는다(room-order·웹과 같은 60초). */
        const val MIN_INTERVAL_MS = 60_000L
    }
}
