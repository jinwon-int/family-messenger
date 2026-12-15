// nickname v1(#1077) — 닉네임 규칙(릴레이 `nicknameProblem` · 웹 `nicknames.js` 와 같음), 받은 표 거르기·캐시 왕복, 사칭 겹침 검사, 계약 본문.
// 웹 `tests/nicknames.test.mjs` 와 같은 경우들. 보이지 않는 문자는 소스에 그대로 두지 않는다 — 코드포인트로 만든다. android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class NicknamesTest {
    private fun cp(n: Int) = String(Character.toChars(n))

    @Test fun allowsWhatTheRelayAllows() {
        val family = "👨" + cp(0x200d) + "👩" + cp(0x200d) + "👧"
        for (ok in listOf(
            "a", "엄마", "쩡이🍎", "진군✳" + cp(0xfe0f), family, "우리 엄마", "Mom-2!", "e" + cp(0x301),
            "가".repeat(Nicknames.MAX), "🍎".repeat(Nicknames.MAX),
        )) {
            assertNull(Nicknames.problem(ok), ok)
        }
    }

    @Test fun refusesWithTheWebReasonTokens() {
        val cases: List<Pair<String?, Nicknames.Problem>> = listOf(
            "" to Nicknames.Problem.EMPTY, null to Nicknames.Problem.EMPTY,
            " 엄마" to Nicknames.Problem.SPACE, "엄마 " to Nicknames.Problem.SPACE, "엄마" + cp(0x3000) to Nicknames.Problem.SPACE,
            "a" + cp(0xa0) to Nicknames.Problem.SPACE, "   " to Nicknames.Problem.SPACE, cp(0xfeff) + "엄마" to Nicknames.Problem.SPACE,
            "가".repeat(Nicknames.MAX + 1) to Nicknames.Problem.LONG, "🍎".repeat(Nicknames.MAX + 1) to Nicknames.Problem.LONG,
            "엄" + cp(0x0a) + "마" to Nicknames.Problem.CHAR, "엄" + cp(0x09) + "마" to Nicknames.Problem.CHAR,
            "엄" + cp(0x85) + "마" to Nicknames.Problem.CHAR, "a" + cp(0x7f) + "b" to Nicknames.Problem.CHAR,
            "엄마" + cp(0x202e) to Nicknames.Problem.CHAR, cp(0x2066) + "엄마" to Nicknames.Problem.CHAR,
            "엄" + cp(0x200f) + "마" to Nicknames.Problem.CHAR, "엄" + cp(0x61c) + "마" to Nicknames.Problem.CHAR,
            "엄" + cp(0x2028) + "마" to Nicknames.Problem.CHAR, "엄" + cp(0x200b) + "마" to Nicknames.Problem.CHAR,
            "엄" + cp(0x2060) + "마" to Nicknames.Problem.CHAR, "엄" + cp(0xfeff) + "마" to Nicknames.Problem.CHAR,
            cp(0xfe0f) to Nicknames.Problem.INVISIBLE, cp(0x301) to Nicknames.Problem.INVISIBLE, cp(0x200d) to Nicknames.Problem.INVISIBLE,
        )
        for ((input, want) in cases) assertEquals(want, Nicknames.problem(input), input?.codePoints()?.toArray()?.joinToString { "U+%04X".format(it) })
        // 금지 문자가 길이보다 먼저(릴레이·웹과 같은 순서).
        assertEquals(Nicknames.Problem.CHAR, Nicknames.problem("가".repeat(Nicknames.MAX) + cp(0x202e)))
        // 20자 셈은 UTF-16 단위가 아니라 코드포인트(이모지 하나 = 1자).
        assertEquals(Nicknames.MAX * 2, "🍎".repeat(Nicknames.MAX).length)
    }

    @Test fun loneSurrogateIsRefused() {
        // UTF-8 로 보내면 `?` 로 바뀌어 릴레이가 다른 이름을 저장한다 — 여기서 막는다.
        assertEquals(Nicknames.Problem.CHAR, Nicknames.problem("엄" + Char(0xd83c) + "마"))
        assertEquals(Nicknames.Problem.CHAR, Nicknames.problem("엄마" + Char(0xdf4e)))
    }

    @Test fun codePointsThisRuntimeDoesNotKnowAreLeftToTheRelay() {
        // 기기의 Unicode 표가 모르는 코드포인트는 보이는 글자로 본다(minSdk 26 기기에는 새 이모지가 없다) — 판정은 릴레이 400 bad_nickname.
        assertNull(Nicknames.problem(cp(0x378)))
    }

    @Test fun forbiddenRangeEdges() {
        for (n in listOf(0x00, 0x1f, 0x7f, 0x9f, 0x061c, 0x200b, 0x200e, 0x200f, 0x2028, 0x2029, 0x202a, 0x202e, 0x2060, 0x2066, 0x2069, 0xfeff)) {
            assertTrue(Nicknames.charForbidden(n), n.toString(16))
        }
        for (n in listOf(0x20, 0x7e, 0xa1, 0x200c, 0x200d, 0x2030, 0x2065, 0x206a, 0xfe0f, 0xac00)) {
            assertFalse(Nicknames.charForbidden(n), n.toString(16))
        }
    }

    @Test fun normalizeTrimsOnlyTheEnds() {
        assertEquals("우리 엄마", Nicknames.normalize("  우리 엄마 " + cp(0x0a)))
        assertEquals("엄마", Nicknames.normalize(cp(0x3000) + "엄마" + cp(0xa0)))
        assertEquals("", Nicknames.normalize(null))
    }

    // ---- 받은 표 · 캐시 ----

    @Test fun parseKeepsOnlyValidActorsAndNames() {
        assertNull(Nicknames.parse("null"))
        assertNull(Nicknames.parse("{}"))
        assertNull(Nicknames.parse("""{"nicknames":[]}"""))
        assertNull(Nicknames.parse("""{"nicknames":"x"}"""))
        assertNull(Nicknames.parse("{not json"))
        val body = """{"nicknames":{"mom":"엄마","bad actor":"아빠","dad":"아빠""" + cp(0x202e) +
            """","kid":3,"jiyu":"지유🌱"},"updated_at":42}"""
        assertEquals(Nicknames.Table(mapOf("mom" to "엄마", "jiyu" to "지유🌱"), 42L), Nicknames.parse(body))
        assertEquals(Nicknames.Table(emptyMap(), 0L), Nicknames.parse("""{"nicknames":{}}"""))
        // 릴레이(Go)는 < > & 를 \u 로 적는다 — 그대로 읽힌다.
        val backslash = "\\"
        assertEquals(mapOf("mom" to "<3"), Nicknames.parse("""{"nicknames":{"mom":"""" + backslash + """u003c3"},"updated_at":1}""")?.nicknames)
    }

    @Test fun cacheRoundTripAndBrokenValues() {
        assertEquals(emptyMap<String, String>(), Nicknames.decode(null))
        assertEquals(emptyMap<String, String>(), Nicknames.decode(""))
        val table = mapOf("mom" to "엄마", "dad" to "아\"빠")
        val raw = Nicknames.encode(table)
        assertEquals("""{"mom":"엄마","dad":"아\"빠"}""", raw)
        assertEquals(table, Nicknames.decode(raw))
        assertEquals(emptyMap<String, String>(), Nicknames.decode("{not json"))
        assertEquals(mapOf("dad" to "아빠"), Nicknames.decode("""{"mom":"엄마""" + cp(0x202e) + """","dad":"아빠"}"""))
        assertEquals("{}", Nicknames.encode(emptyMap()))
    }

    // ---- 사칭 겹침 검사 ----

    @Test fun takenByAgentsServicesAndOtherPeople() {
        val jingun = AgentActors.NAMES.getValue("jingun")
        assertEquals(jingun, Nicknames.takenBy(jingun, "mom", emptyMap()))
        assertEquals(jingun, Nicknames.takenBy("진군✳", "mom", emptyMap()), "변형 선택자 없이 써도 같은 이름")
        val card = AgentActors.SERVICE_NAMES.getValue("card")
        assertEquals(card, Nicknames.takenBy(card, "mom", emptyMap()))
        assertEquals("진원", Nicknames.takenBy("진원", "jungin", emptyMap()), "오너 기본 이름")
        assertNull(Nicknames.takenBy("진원", "owner", emptyMap()), "오너 자신")
        assertEquals("Mom", Nicknames.takenBy("MOM", "dad", mapOf("mom" to "Mom")), "다른 사람의 지금 닉네임(대소문자 무시)")
        assertNull(Nicknames.takenBy("Mom", "mom", mapOf("mom" to "Mom")), "내 지금 닉네임")
        assertNull(Nicknames.takenBy("엄마", "mom", mapOf("dad" to "아빠")))
        // NFC — 조합형(e + U+0301)과 완성형(U+00E9)은 같은 이름.
        assertEquals(cp(0xe9), Nicknames.takenBy("e" + cp(0x301), "dad", mapOf("mom" to cp(0xe9))))
    }

    // ---- 릴레이 계약 v1 ----

    @Test fun contractUrlsAndBodies() {
        assertEquals("$RELAY/v2/nicknames?device=$DEVICE", Nicknames.getUrl("$RELAY/", DEVICE))
        assertNull(Nicknames.getUrl("relay.example", DEVICE), "http(s) 가 아니면 묻지 않는다")
        assertEquals("$RELAY/v2/me/nickname", Nicknames.putUrl(RELAY))
        assertEquals("""{"device":"$DEVICE","nickname":"엄\"마"}""", Nicknames.putBody(DEVICE, "엄\"마"))
        assertEquals("""{"device":"$DEVICE","nickname":""}""", Nicknames.putBody(DEVICE, ""), "빈 값 = 기본 이름으로")
        assertEquals("mom", Nicknames.savedActor("""{"actor":"mom","nickname":"엄마","updated_at":7}"""))
        assertNull(Nicknames.savedActor("""{"nickname":"x"}"""))
        assertNull(Nicknames.savedActor("""{"actor":"bad actor","nickname":"x"}"""))
        assertEquals("bad_nickname" to "forbidden character U+202E", Nicknames.errorOf("""{"error":"bad_nickname","detail":"forbidden character U+202E"}"""))
        assertEquals("device_subject_mismatch" to null, Nicknames.errorOf("""{"error":"device_subject_mismatch"}"""))
        assertEquals(null to null, Nicknames.errorOf("404 page not found"))
    }

    // ---- v1.1: 봇 닉네임은 봇 주인이(릴레이 owners) — 웹 nicknames.test.mjs 의 parseOwners · ownedBots · nameTakenBy 경우들 ----

    @Test fun parseOwnersKeepsIdentifierPairsAndDropsSelfOwnership() {
        assertNull(Nicknames.parseOwners(null))
        assertNull(Nicknames.parseOwners(emptyList<Any>()))
        assertNull(Nicknames.parseOwners("x"))
        assertEquals(
            mapOf("dungae" to "owner", "sanghyang" to "jungin"),
            Nicknames.parseOwners(mapOf("dungae" to "owner", "bad id" to "owner", "sanghyang" to "jungin", "x" to "x", "y" to 3, "z" to "no owner")),
        )
        assertEquals(
            Nicknames.Table(mapOf("dungae" to "바다봇🎭"), 9L, mapOf("dungae" to "owner")),
            Nicknames.parse("""{"nicknames":{"dungae":"바다봇🎭"},"updated_at":9,"owners":{"dungae":"owner"}}"""),
        )
        assertNull(Nicknames.parse("""{"nicknames":{},"owners":"x"}""")?.owners, "객체가 아닌 owners 는 없는 것과 같다")
        assertNull(Nicknames.parse("""{"nicknames":{}}""")?.owners, "v1 릴레이")
        assertEquals(emptyMap<String, String>(), Nicknames.parse("""{"nicknames":{},"owners":{}}""")?.owners, "빈 owners 는 빈 표(null 아님)")
    }

    @Test fun ownersCacheRoundTripAndOwnedBots() {
        assertEquals(emptyMap<String, String>(), Nicknames.decodeOwners(null))
        assertEquals(emptyMap<String, String>(), Nicknames.decodeOwners(""))
        val owners = mapOf("sogyo" to "owner", "dungae" to "owner", "sanghyang" to "jungin")
        assertEquals(owners, Nicknames.decodeOwners(Nicknames.encode(owners)))
        assertEquals(emptyMap<String, String>(), Nicknames.decodeOwners("{nope"))
        assertEquals(emptyMap<String, String>(), Nicknames.decodeOwners("[]"))
        assertEquals(mapOf("dungae" to "owner"), Nicknames.decodeOwners("""{"dungae":"owner","x":"x"}"""), "캐시도 같은 규칙으로 거른다")
        assertEquals(listOf("dungae", "sogyo"), Nicknames.ownedBots(owners, "owner"), "주인별 정렬 목록")
        assertEquals(listOf("sanghyang"), Nicknames.ownedBots(owners, "jungin"))
        assertEquals(emptyList<String>(), Nicknames.ownedBots(owners, "mom"))
        assertEquals(emptyList<String>(), Nicknames.ownedBots(owners, null))
        assertEquals(emptyList<String>(), Nicknames.ownedBots(owners, ""))
    }

    @Test fun takenByIgnoresTheBotsOwnFixedNameWhenRenamingABot() {
        val dungae = AgentActors.NAMES.getValue("dungae")
        val jingun = AgentActors.NAMES.getValue("jingun")
        assertNull(Nicknames.takenBy(dungae, "dungae", emptyMap()), "그 봇의 고정 이름은 겹침이 아니다")
        assertEquals(jingun, Nicknames.takenBy(jingun, "dungae", emptyMap()), "다른 봇 이름은 겹침")
        assertEquals(dungae, Nicknames.takenBy(dungae, "mom", emptyMap()), "사람에게는 여전히 겹침")
        val card = AgentActors.SERVICE_NAMES.getValue("card")
        assertNull(Nicknames.takenBy(card, "card", emptyMap()))
        assertEquals(card, Nicknames.takenBy(card, "fleet", emptyMap()))
        assertEquals("엄마", Nicknames.takenBy("엄마", "dungae", mapOf("mom" to "엄마")), "사람 닉네임과도 겹치면 안 된다")
        assertNull(Nicknames.takenBy("바다봇", "dungae", mapOf("dungae" to "바다봇")), "그 봇의 지금 닉네임")
    }

    @Test fun ownerContractUrl() {
        assertEquals("$RELAY/v2/actors/dungae/nickname", Nicknames.actorPutUrl("$RELAY/", "dungae"))
        assertNull(Nicknames.actorPutUrl("relay.example", "dungae"), "http(s) 가 아니면 보내지 않는다")
    }

    private companion object {
        const val RELAY = "https://relay.example"
        const val DEVICE = "mom-android-a1b2c3"
    }
}
