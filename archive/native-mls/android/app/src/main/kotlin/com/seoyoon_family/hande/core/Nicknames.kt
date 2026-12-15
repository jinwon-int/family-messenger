// 사람 닉네임(#1077 nickname v1) — 순수 규칙. 웹 `web/hande/nicknames.js`(nicknameProblem · normalizeNickname · parseNicknames · nameTakenBy)와
// 같은 뜻이고, 릴레이 계약(`GET /v2/nicknames?device=` · `PUT /v2/me/nickname`, server/nickname.go · DEVICES-V4.md 「사람 닉네임은 actor 단위」)의
// 본문 읽기·쓰기를 함께 둔다.
//   · 문자 규칙은 릴레이 `nicknameProblem` 과 같다(바뀌면 릴레이·웹·iOS 와 함께 고친다). 위반 이유 토큰은 웹과 같은 다섯 가지.
//   · 겹침 검사(사칭 방지)는 클라이언트만 한다 — 릴레이는 이름을 견주지 않는다.
//   · 사람에게만 쓴다 — 에이전트·알림 봇 이름은 `AgentActors` 고정 표(이름 우선순위는 `AgentActors.personName`).
//   · v1.1(봇 닉네임은 봇 주인이 — 릴레이 server/actor_owners.go · DEVICES-V4.md 「봇 닉네임은 봇 소유자가」): GET 에
//     `owners: {봇 actor: 주인 actor}` 가 붙으면 그 봇들의 이름은 주인이 정한 릴레이 값(`AgentActors.botName`), 주인은
//     `PUT /v2/actors/{actor}/nickname {device, nickname}` 으로 바꾼다(403 not_owner = 주인 아님, 404 = 주인 경로 없는 릴레이).
//     `owners` 가 없으면(v1 릴레이) 봇 이름은 고정 표 그대로(웹 `nicknames.js` parseOwners · ownedBots 와 같은 뜻).
// 보이지 않는 문자는 소스에 그대로 두지 않는다(편집기·리뷰에서 안 보인다) — 코드포인트 숫자로만 적는다.
// android.* 없음 — JVM 단위 테스트(`NicknamesTest`).
package com.seoyoon_family.hande.core

import java.text.Normalizer

object Nicknames {
    /** 닉네임 최대 길이(코드포인트) — 릴레이 `maxNicknameRunes`. UTF-16 단위가 아니다(이모지 하나 = 1자). */
    const val MAX = 20
    const val GET_PATH = "/v2/nicknames"
    const val PUT_PATH = "/v2/me/nickname"
    /** v1.1 봇 주인 저장 경로 `/v2/actors/{actor}/nickname` 의 앞·뒤. */
    const val ACTOR_PATH = "/v2/actors/"
    const val ACTOR_NICKNAME_SUFFIX = "/nickname"
    /** actor 형식(릴레이 `validIdentifier`) — 이 밖의 키는 받은 표에서 버린다. */
    private val IDENTIFIER = Regex("^[A-Za-z0-9_-]{1,64}$")

    /** 위반 이유(웹 `nicknameProblem` 토큰과 같은 순서로 판정): 빈 값 · 앞뒤 공백 · 금지 문자 · 20자 초과 · 보이는 글자 없음. */
    enum class Problem { EMPTY, SPACE, CHAR, LONG, INVISIBLE }

    /**
     * 금지 문자(코드포인트 구간, 양끝 포함): C0/C1 제어, bidi 제어(FILE-V2 저장 이름 규칙과 같은 집합), 줄·문단 구분자, 보이지 않는 문자
     * (zero width space · word joiner · BOM). ZWJ·ZWNJ·변형 선택자는 이모지에 필요해 허용한다.
     */
    private val FORBIDDEN: List<IntRange> = listOf(
        0x00..0x1f, 0x7f..0x9f, 0x061c..0x061c, 0x200b..0x200b, 0x200e..0x200f,
        0x2028..0x2029, 0x202a..0x202e, 0x2060..0x2060, 0x2066..0x2069, 0xfeff..0xfeff,
    )

    /** 이 코드포인트를 닉네임에 쓸 수 없는가. */
    fun charForbidden(codePoint: Int): Boolean = FORBIDDEN.any { codePoint in it }

    /**
     * 앞뒤 공백으로 보는 문자 — 릴레이(Go `unicode.IsSpace`)와 웹(`String.prototype.trim`) 집합의 합집합. 둘이 다른 U+0085·U+FEFF 는
     * 어차피 금지 문자라 받는지·거부하는지는 셋 다 같다(이유 토큰만 웹을 따른다).
     */
    internal fun isSpace(c: Char): Boolean = when (c.code) {
        in 0x09..0x0d, 0x20, 0x85, 0xa0, 0x1680, in 0x2000..0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff -> true
        else -> false
    }

    /** 입력칸 값 → 보낼 닉네임(앞뒤 공백만 걷는다 — 웹 `normalizeNickname`). */
    fun normalize(input: String?): String = (input ?: "").trim(::isSpace)

    /** 글자·숫자·기호·문장부호(Unicode L·N·S·P — 릴레이 `unicode.In(r, L, N, S, P)` · 웹 `/[\p{L}\p{N}\p{S}\p{P}]/u`). */
    private val VISIBLE_TYPES: Set<Int> = setOf(
        Character.UPPERCASE_LETTER, Character.LOWERCASE_LETTER, Character.TITLECASE_LETTER, Character.MODIFIER_LETTER, Character.OTHER_LETTER,
        Character.DECIMAL_DIGIT_NUMBER, Character.LETTER_NUMBER, Character.OTHER_NUMBER,
        Character.MATH_SYMBOL, Character.CURRENCY_SYMBOL, Character.MODIFIER_SYMBOL, Character.OTHER_SYMBOL,
        Character.CONNECTOR_PUNCTUATION, Character.DASH_PUNCTUATION, Character.START_PUNCTUATION, Character.END_PUNCTUATION,
        Character.INITIAL_QUOTE_PUNCTUATION, Character.FINAL_QUOTE_PUNCTUATION, Character.OTHER_PUNCTUATION,
    ).mapTo(HashSet()) { it.toInt() }

    /**
     * 보이는 글자인가. 이 기기의 Unicode 표가 모르는 코드포인트(UNASSIGNED)도 보이는 글자로 본다 — minSdk 26 기기의 ICU 표는 릴레이(Go)보다
     * 오래돼 새 이모지(예 U+1FAE0)를 모른다. 그 이모지만으로 된 이름을 여기서 막지 않고 판정은 릴레이에 맡긴다(진짜 미할당이면 400 `bad_nickname`).
     */
    private fun visible(codePoint: Int): Boolean {
        val type = Character.getType(codePoint)
        return type in VISIBLE_TYPES || type == Character.UNASSIGNED.toInt()
    }

    /**
     * 닉네임 검사(릴레이 `nicknameProblem` 과 같은 규칙). 맞으면 null. 입력칸 값은 [normalize] 로 먼저 앞뒤 공백을 걷는다.
     * 짝 없는 서로게이트는 UTF-8 로 보낼 수 없어(`?` 로 바뀐다) 금지 문자로 본다.
     */
    fun problem(name: String?): Problem? {
        if (name.isNullOrEmpty()) return Problem.EMPTY
        if (normalize(name) != name) return Problem.SPACE
        var count = 0
        var anyVisible = false
        var i = 0
        while (i < name.length) {
            val c = name[i]
            val cp: Int
            if (Character.isHighSurrogate(c) && i + 1 < name.length && Character.isLowSurrogate(name[i + 1])) {
                cp = Character.toCodePoint(c, name[i + 1])
                i += 2
            } else {
                if (Character.isSurrogate(c)) return Problem.CHAR
                cp = c.code
                i += 1
            }
            if (charForbidden(cp)) return Problem.CHAR
            if (visible(cp)) anyVisible = true
            count++
        }
        return when {
            count > MAX -> Problem.LONG
            !anyVisible -> Problem.INVISIBLE
            else -> null
        }
    }

    /** 비교용 모양: NFC · 소문자(Locale.ROOT) · 변형 선택자 U+FE0E/U+FE0F 제거(「진군✳️」와 「진군✳」을 같은 이름으로 본다). */
    internal fun shape(name: String): String =
        Normalizer.normalize(name, Normalizer.Form.NFC).lowercase().filterNot { it.code == 0xfe0e || it.code == 0xfe0f }

    /**
     * 다른 참여자와 겹치는 이름인가(웹 `nameTakenBy`) — 에이전트·알림 봇·다른 사람(기본 표 또는 지금 닉네임) 이름과 같으면 그 이름, 아니면 null.
     * 자기 자신([selfActor] — 사람이면 나, 봇 이름을 바꿀 때는 그 봇)의 기본 이름·닉네임은 겹침이 아니다. 클라이언트에서만 막는다
     * (사칭 방지 — 릴레이는 이름을 모른다).
     */
    fun takenBy(name: String, selfActor: String, nicknames: Map<String, String>): String? {
        val wanted = shape(name)
        val others = AgentActors.NAMES.asSequence().filter { it.key != selfActor }.map { it.value } +
            AgentActors.SERVICE_NAMES.asSequence().filter { it.key != selfActor }.map { it.value } +
            AgentActors.PEOPLE.asSequence().filter { it.key != selfActor }.map { it.value } +
            nicknames.asSequence().filter { it.key != selfActor }.map { it.value }
        return others.firstOrNull { shape(it) == wanted }
    }

    // ---- 받은 표 · 이 기기 캐시(Settings `nicknames` · v1.1 `nicknameOwners`) — 모두 JSON 객체 {actor: 닉네임} · {봇: 주인} ----

    /**
     * 받은 표. `updatedAt` = 릴레이의 가장 최근 변경(Unix 초, 모르면 0) — 표시·판정에는 쓰지 않는다.
     * `owners` = 봇 actor → 주인 actor(v1.1 릴레이만 준다 — 없으면 null, [parseOwners]).
     */
    data class Table(val nicknames: Map<String, String>, val updatedAt: Long, val owners: Map<String, String>? = null)

    /** 응답 본문 상한 — 가족 전체 표(actor 64자 + 닉네임 80바이트)가 넉넉히 들어간다. */
    private const val MAX_BODY_CHARS = 256 * 1024

    /**
     * `GET` 200 본문 → 표. `nicknames` 가 객체가 아니면 null. actor 형식이 아니거나 규칙에 맞지 않는 항목은 버린다
     * (릴레이가 이미 거른 값이지만 화면에 그릴 문자열이라 한 번 더 막는다 — 웹 `parseNicknames`). `owners` 는 v1.1 릴레이만 준다.
     */
    fun parse(json: String): Table? {
        val doc = document(json) as? Map<*, *> ?: return null
        val raw = doc["nicknames"] as? Map<*, *> ?: return null
        return Table(clean(raw), wholeNumber(doc["updated_at"]) ?: 0L, parseOwners(doc["owners"]))
    }

    /** `{봇 actor: 주인 actor}` 표 거르기(웹 `parseOwners`) — 양쪽이 actor 형식인 항목만, 자기 소유는 버린다. 객체가 아니면 null. */
    fun parseOwners(raw: Any?): Map<String, String>? {
        val map = raw as? Map<*, *> ?: return null
        val out = LinkedHashMap<String, String>()
        for ((actor, owner) in map) {
            if (actor is String && IDENTIFIER.matches(actor) && owner is String && IDENTIFIER.matches(owner) && owner != actor) out[actor] = owner
        }
        return out
    }

    /** 이 기기에 둔 마지막 봇 주인 표(`Settings.nicknameOwners`, [encode] 형식) 문자열 → 표. 없거나 깨졌으면 빈 표. */
    fun decodeOwners(raw: String?): Map<String, String> {
        if (raw.isNullOrBlank()) return emptyMap()
        return parseOwners(document(raw)) ?: emptyMap()
    }

    /** 주인 표에서 [owner] 가 주인인 봇 actor 목록(정렬 — 웹 `ownedBots`). 주인을 모르면 빈 목록. */
    fun ownedBots(owners: Map<String, String>, owner: String?): List<String> {
        if (owner.isNullOrEmpty()) return emptyList()
        return owners.filterValues { it == owner }.keys.sorted()
    }

    /** 이 기기에 둔 마지막 표(`Settings.nicknames`) 문자열 → 표. 없거나 깨졌으면 빈 표. */
    fun decode(raw: String?): Map<String, String> {
        if (raw.isNullOrBlank()) return emptyMap()
        val doc = document(raw) as? Map<*, *> ?: return emptyMap()
        return clean(doc)
    }

    /** 표 → 저장 문자열(JSON 객체). */
    fun encode(nicknames: Map<String, String>): String =
        nicknames.entries.joinToString(",", "{", "}") { (actor, name) -> RoomOrder.jsonString(actor) + ":" + RoomOrder.jsonString(name) }

    private fun clean(raw: Map<*, *>): Map<String, String> {
        val out = LinkedHashMap<String, String>()
        for ((actor, name) in raw) {
            if (actor is String && IDENTIFIER.matches(actor) && name is String && problem(name) == null) out[actor] = name
        }
        return out
    }

    private fun document(json: String): Any? {
        if (json.length > MAX_BODY_CHARS) return null
        return try { StrictJson(json).parseDocument() } catch (_: StrictJson.Malformed) { null }
    }

    private fun wholeNumber(v: Any?): Long? {
        val d = (v as? StrictJson.Num)?.value ?: return null
        if (d < 0 || d != Math.floor(d) || d > 9.0e15) return null
        return d.toLong()
    }

    // ---- 릴레이 계약 v1 · v1.1(봇 주인) ----

    /** `<relay>/v2/nicknames?device=<id>` — http(s) 릴레이가 아니면 null. */
    fun getUrl(relayUrl: String, device: String): String? =
        base(relayUrl)?.let { "$it$GET_PATH?device=" + java.net.URLEncoder.encode(device, "UTF-8") }

    fun putUrl(relayUrl: String): String? = base(relayUrl)?.let { it + PUT_PATH }

    /** v1.1 봇 주인 저장 `<relay>/v2/actors/<actor>/nickname`(본문은 [putBody] 와 같다) — http(s) 릴레이가 아니면 null. */
    fun actorPutUrl(relayUrl: String, actor: String): String? =
        base(relayUrl)?.let { it + ACTOR_PATH + java.net.URLEncoder.encode(actor, "UTF-8") + ACTOR_NICKNAME_SUFFIX }

    private fun base(relayUrl: String): String? {
        val b = relayUrl.trim().trimEnd('/')
        return if (b.startsWith("https://") || b.startsWith("http://")) b else null
    }

    /** `PUT` 본문 `{"device","nickname"}` — `""` = 지우기(기본 이름으로). */
    fun putBody(device: String, nickname: String): String =
        "{\"device\":${RoomOrder.jsonString(device)},\"nickname\":${RoomOrder.jsonString(nickname)}}"

    /** `PUT` 200 본문 `{"actor","nickname","updated_at"}` 의 actor. 없거나 형식이 아니면 null. */
    fun savedActor(json: String): String? =
        ((document(json) as? Map<*, *>)?.get("actor") as? String)?.takeIf { IDENTIFIER.matches(it) }

    /** 오류 본문 `{"error","detail"}`(릴레이 `apiError`). 읽을 수 없으면 둘 다 null. */
    fun errorOf(json: String): Pair<String?, String?> {
        val doc = document(json) as? Map<*, *> ?: return null to null
        return (doc["error"] as? String) to (doc["detail"] as? String)
    }
}
