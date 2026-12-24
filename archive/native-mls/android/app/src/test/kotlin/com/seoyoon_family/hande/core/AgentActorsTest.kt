// 에이전트 판정 고정(한데 디자인 1차) — 웹 `strings.test.mjs` 의 actorOf/isAgentDevice/participantName 과 같은 경우들. android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.test.fail

class AgentActorsTest {
    // #422 공유 벡터 — 웹 strings.test.mjs·봇 responder.rs·iOS AgentConversationTests 와 같은 답.
    private val vectors: Map<*, *> by lazy {
        var dir: File? = File(".").absoluteFile
        while (dir != null) {
            val f = File(dir, "archive/native-mls/tests/fixtures/agent-actors-vectors.json")
            if (f.isFile) return@lazy MiniJson(f.readText(Charsets.UTF_8)).parse() as Map<*, *>
            dir = dir.parentFile
        }
        fail("agent-actors-vectors.json not found above ${File(".").absolutePath}")
    }

    @Test fun sharedAgentActorVectors() {
        assertEquals((vectors["agent_actors"] as List<*>).map { it as String }.toSet(), AgentActors.ACTORS)
        val cases = vectors["cases"] as List<*>
        assertTrue(cases.size >= 20)
        for (c in cases) {
            c as Map<*, *>
            val device = c["device"] as String
            assertEquals(c["agent"] as Boolean, AgentActors.isAgentDevice(device), device)
        }
        // `bot*` 접두는 봇의 루프 방지 규칙일 뿐 — 클라이언트는 명시 목록만.
        for (d in (vectors["bot_prefix_only"] as Map<*, *>)["devices"] as List<*>) assertFalse(AgentActors.isAgentDevice(d as String), d)
    }

    /**
     * 고정 이름표 대조(#1047 B-6): 네 표가 공유 자료의 `names` 와 통째로 같은가 — 웹 names.test.mjs · iOS NameTablesTests 도 같은 자료를 본다.
     * 여기서 실패하면: 이름을 바꾼 것이면 자료와 세 앱의 표를 함께 고친다.
     */
    @Test fun sharedNameTables() {
        val names = vectors["names"] as Map<*, *>
        assertEquals(names["agents"], AgentActors.NAMES)
        assertEquals(names["people"], AgentActors.PEOPLE)
        assertEquals(names["rooms"], AgentActors.ROOM_NAMES)
        assertEquals(names["services"], AgentActors.SERVICE_NAMES)
        assertEquals((vectors["alert_rooms"] as List<*>).toSet(), AgentActors.ALERT_ROOMS, "알림만 오는 방(#1244)")
        assertEquals(AgentActors.SERVICE_NAMES.keys, AgentActors.SERVICE_ACTORS, "알림 봇 목록 = 이름표의 키")
    }

    @Test fun actorIsTheFirstDashSegment() {
        assertEquals("seoseo", AgentActors.actorOf("seoseo-iphone"))
        assertEquals("jinon", AgentActors.actorOf("jinon-ipad-1a2b3c"))
        assertEquals("bot", AgentActors.actorOf("bot-dungae"))
        assertEquals("plain", AgentActors.actorOf("plain"), "하이픈이 없으면 전체가 actor")
        assertEquals("", AgentActors.actorOf(""))
    }

    @Test fun agentDevicesAreTheExplicitListOnly() {
        assertTrue(AgentActors.isAgentDevice("seoseo-iphone"))
        assertTrue(AgentActors.isAgentDevice("gongmyoung-a1b2c3"))
        assertTrue(AgentActors.isAgentDevice("bot-dungae"), "옛 bot-<node> 도 에이전트")
        assertFalse(AgentActors.isAgentDevice("jinon-ipad"))
        assertFalse(AgentActors.isAgentDevice("mom-iphone-aaaaaa"))
        assertFalse(AgentActors.isAgentDevice("card-bot"), "알림 서비스 봇은 에이전트가 아니다(웹 serviceNames)")
        assertFalse(AgentActors.isAgentDevice(""))
        assertEquals(17, AgentActors.ACTORS.size, "bot + 노드 12 + 상향 + PC 3")
        assertEquals(16, AgentActors.NAMES.size)
    }

    @Test fun displayNameUsesNicknames() {
        assertEquals("공명✴️", AgentActors.displayName("gongmyoung-a1b2c3"))
        assertEquals("서서✴️", AgentActors.displayName("seoseo-iphone"))
        assertEquals("등애🎭", AgentActors.displayName("bot-dungae"), "옛 bot-<node> 는 둘째 마디가 노드")
        assertEquals("에이전트", AgentActors.displayName("bot"), "노드를 모르는 에이전트")
        assertEquals("PC🖥️", AgentActors.displayName("botpc-study"), "PC 프로그램은 actor 가 이름")
        assertEquals("진원", AgentActors.displayName("owner-android-bbbbbb"))
        assertEquals("mom", AgentActors.displayName("mom-iphone-aaaaaa"), "모르는 사람은 actor 그대로")
        assertEquals("", AgentActors.displayName(""))
    }

    /** #1077 nickname v1: 사람은 릴레이 닉네임 → 기본 표 → actor, 에이전트·알림 봇은 릴레이 값이 있어도 고정 이름(웹 `personName`·`participantName`). */
    @Test fun personNamePrecedence() {
        val table = mapOf("owner" to "아빠곰", "mom" to "엄마🍎", "card" to "가짜 카드", "jingun" to "가짜 진군")
        assertEquals("아빠곰", AgentActors.personName("owner", table), "기본 표 「진원」보다 닉네임")
        assertEquals("엄마🍎", AgentActors.personName("mom", table))
        assertEquals(AgentActors.PEOPLE.getValue("jungin"), AgentActors.personName("jungin", table), "닉네임이 없으면 기본 표")
        assertEquals("dad", AgentActors.personName("dad", table), "둘 다 없으면 actor")
        assertEquals(AgentActors.SERVICE_NAMES.getValue("card"), AgentActors.personName("card", table), "알림 봇은 릴레이 값을 쓰지 않는다")
        assertEquals("엄마🍎", AgentActors.displayName("mom-iphone-1a2b3c", table))
        assertEquals("아빠곰", AgentActors.displayName("owner-android-55f1ba", table))
        assertEquals(AgentActors.NAMES.getValue("jingun"), AgentActors.displayName("jingun-x1", table), "에이전트 기기는 고정 이름")
        assertEquals(AgentActors.SERVICE_NAMES.getValue("card"), AgentActors.displayName("card-bot", table))
        assertEquals("mom", AgentActors.displayName("mom-iphone-1a2b3c", emptyMap()))
    }

    /** 표를 넘기지 않는 곳(알림 제목 `PushNotifier` · 답장 대상)은 허브가 넣은 프로세스 표를 쓴다. */
    @Test fun displayNameDefaultsToTheProcessTable() {
        try {
            AgentActors.useNicknames(mapOf("mom" to "엄마"))
            assertEquals("엄마", AgentActors.displayName("mom-android-aaaaaa"))
            assertEquals("엄마", AgentActors.personName("mom"))
            assertEquals("진원", AgentActors.displayName("owner-android-bbbbbb"))
        } finally {
            AgentActors.useNicknames(emptyMap())
        }
        assertEquals("mom", AgentActors.displayName("mom-android-aaaaaa"))
    }

    /**
     * #1077 v1.1: 봇(에이전트·알림 봇)은 주인 표(릴레이 `owners`)에 있을 때만 릴레이 닉네임, 없으면 고정 이름 — 웹 `botName`·`personName`·
     * `participantName`·`roomLabel` 과 같은 경우들. 사람은 그대로(v1).
     */
    @Test fun botNamesUseTheRelayNicknameOnlyWhenOwned() {
        val table = mapOf("dungae" to "바다봇🌊", "jingun" to "가짜 이름", "card" to "카드봇", "mom" to "엄마")
        val dungae = AgentActors.NAMES.getValue("dungae")
        // 주인 표 없음(v1 릴레이): 봇은 모두 고정 이름
        assertEquals(dungae, AgentActors.botName("dungae", table, emptyMap()))
        assertEquals(dungae, AgentActors.displayName("dungae-a1b2c3", table, emptyMap()))
        assertEquals(dungae, AgentActors.roomLabel("dungae", table, emptyMap()))
        assertEquals(AgentActors.SERVICE_NAMES.getValue("card"), AgentActors.personName("card", table, emptyMap()))
        // 주인 표에 dungae·card·sogyo
        val owners = mapOf("dungae" to "owner", "card" to "owner", "sogyo" to "owner")
        assertEquals("바다봇🌊", AgentActors.botName("dungae", table, owners))
        assertEquals("바다봇🌊", AgentActors.displayName("dungae-a1b2c3", table, owners))
        assertEquals("바다봇🌊", AgentActors.displayName("bot-dungae", table, owners), "옛 bot-<node> 도 같은 봇")
        assertEquals("바다봇🌊", AgentActors.roomLabel("dungae", table, owners), "노드 개인방 이름")
        assertEquals("카드봇", AgentActors.personName("card", table, owners))
        assertEquals("카드봇", AgentActors.displayName("card-bot", table, owners))
        assertEquals(AgentActors.NAMES.getValue("jingun"), AgentActors.botName("jingun", table, owners), "주인 없는 봇의 값은 무시")
        assertEquals(AgentActors.NAMES.getValue("sogyo"), AgentActors.botName("sogyo", table, owners), "주인은 있지만 아직 안 바꿈")
        assertEquals(dungae, AgentActors.botDefaultName("dungae"))
        assertEquals(AgentActors.SERVICE_NAMES.getValue("card"), AgentActors.botDefaultName("card"))
        assertEquals("zz", AgentActors.botDefaultName("zz"))
        assertEquals("엄마", AgentActors.personName("mom", table, owners), "사람은 그대로")
        assertEquals("🏠 가족", AgentActors.roomLabel("family", table, owners))
        assertEquals(
            AgentActors.roomLabel("family-acc", emptyMap(), emptyMap()),
            AgentActors.roomLabel("family-acc", mapOf("gongmyoung" to "x"), mapOf("gongmyoung" to "owner")), "고정 방 이름표가 먼저",
        )
        assertEquals("constructor", AgentActors.roomLabel("constructor", table, owners))
    }

    /** 표를 넘기지 않는 곳(알림 제목 `PushNotifier` · 방 이름 subText)은 허브가 넣은 프로세스 표·주인 표를 쓴다. */
    @Test fun botNameDefaultsToTheProcessTables() {
        try {
            AgentActors.useNicknames(mapOf("dungae" to "바다봇🌊", "card" to "카드봇"))
            assertEquals(AgentActors.NAMES.getValue("dungae"), AgentActors.displayName("dungae-a1b2c3"), "주인 표가 비면 고정 이름")
            AgentActors.useNicknameOwners(mapOf("dungae" to "owner", "card" to "owner"))
            assertEquals("바다봇🌊", AgentActors.displayName("dungae-a1b2c3"))
            assertEquals("바다봇🌊", AgentActors.roomLabel("dungae"))
            assertEquals("카드봇", AgentActors.displayName("card-bot"))
            assertEquals("카드봇", AgentActors.personName("card"))
        } finally {
            AgentActors.useNicknames(emptyMap())
            AgentActors.useNicknameOwners(emptyMap())
        }
        assertEquals(AgentActors.NAMES.getValue("dungae"), AgentActors.displayName("dungae-a1b2c3"))
    }

    // 방 이름 = iOS `Strings.roomNames`·웹 `roomNames` 와 같은 표(오너 2026-11-06: 「대화방명 닉네임도 아이폰이랑 맞춰줘」).
    @Test fun roomLabelMatchesIosAndWeb() {
        assertEquals("🏠 가족", AgentActors.roomLabel("family"))
        assertEquals("공명✴️", AgentActors.roomLabel("family-acc"))
        assertEquals("💳 가족 카드 알림", AgentActors.roomLabel("family-card"))
        assertEquals("🔔 플릿 알림", AgentActors.roomLabel("fleet-alerts"))
        assertEquals("⚡ 번개장터 알림", AgentActors.roomLabel("bunjang-alerts"))
        assertEquals("📷 인스타 새 글", AgentActors.roomLabel("insta-news"))
        // 노드 개인방(ID = 노드 이름)은 그 노드 닉네임
        assertEquals("순욱✴️", AgentActors.roomLabel("soonwook"))
        assertEquals("등애🎭", AgentActors.roomLabel("dungae"))
        assertEquals("소교✴️", AgentActors.roomLabel("sogyo"))
        // 모르는 방은 ID 그대로
        assertEquals("lobby-test", AgentActors.roomLabel("lobby-test"))
    }

    @Test fun serviceBotsShowTheirAlertName() {
        assertEquals("💳 카드 알림", AgentActors.displayName("card-bot"))
        assertEquals("🔔 플릿 알림", AgentActors.displayName("fleet-bot"))
        assertEquals("⚡ 번개장터 알림", AgentActors.displayName("bunjang-bot"))
        assertEquals("📷 인스타 알림", AgentActors.displayName("insta-bot"))
        // 사람·에이전트는 그대로
        assertEquals("진원", AgentActors.displayName("owner-android-55f1ba"))
        assertEquals("순욱✴️", AgentActors.displayName("soonwook-bot"))
    }
}
