// 누가 에이전트(불지기)인가 — 웹 `hande/strings.js` 의 `AGENT_ACTORS`·`agentNames`·`actorOf`·`isAgentDevice` 를 그대로 옮긴 순수 판정(한데 디자인 1차).
// 명시 목록이 정본이고 ID 모양으로 추측하지 않는다(iOS `FC_AGENT_ACTORS`·웹 `participants.js` 와 같은 원칙). android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

object AgentActors {
    /**
     * 에이전트 노드 이름 → 보여 줄 이름 = Matrix 닉네임과 동일(결정 2026-10-19 ③, #422 — 한글 + 계정 마커).
     * 정본은 Matrix profile displayname. 바뀌면 웹 `agentNames`·iOS `Strings.agentNames` 와 함께 고친다.
     */
    val NAMES: Map<String, String> = mapOf(
        "bangtong" to "방통✳️", "daegyo" to "대교✴️", "dungae" to "등애🎭", "gongmyoung" to "공명✴️", "gongyung" to "공융✴️", "gwakga" to "곽가✳️",
        "jingun" to "진군✳️", "nosuk" to "노숙✳️", "seoseo" to "서서✴️", "sogyo" to "소교✴️", "soonwook" to "순욱✴️", "yukson" to "육손✳️",
        "sanghyang" to "상향✴️", // 정인 전용 에이전트(플릿 밖 가족 노드, 2026-12-05)
    )

    /** 에이전트(봇) actor — 기기 ID 첫 마디. 옛 `bot-<node>` 와 새 `<node>-<suffix>`(#422) 둘 다(웹 `AGENT_ACTORS` 와 같은 목록). */
    val ACTORS: Set<String> = setOf("bot") + NAMES.keys

    /**
     * 사람 actor → 기본 이름(웹 `peopleNames`). 오너는 「진원」(오너 결정 2026-10-21). 그 밖은 actor 그대로.
     * 릴레이 닉네임(#1077)이 있으면 그것이 먼저다 — 우선순위는 [personName].
     */
    val PEOPLE: Map<String, String> = mapOf("owner" to "진원", "jungin" to "쩡이🍎")

    /**
     * 릴레이 닉네임 표(#1077 nickname v1): 사람 actor → 그 사람이 앱에서 정한 이름. 허브(`DeviceHub`)가 `NicknameSync` 의 표를 넣는다 —
     * 시작 때 이 기기에 둔 마지막 표, 그 뒤 GET 채택·내 저장. 프로세스 전역이라 FCM 깨움의 알림 제목(`PushNotifier`)도 같은 표를 본다.
     * 사람에게만 쓴다 — 에이전트·알림 봇 actor 는 값이 있어도 고정 이름 그대로(웹 `strings.js` `nicknames` 와 같은 뜻).
     */
    @Volatile var nicknames: Map<String, String> = emptyMap()
        private set

    /** 표를 바꾼다(복사해 둔다). */
    fun useNicknames(table: Map<String, String>) { nicknames = table.toMap() }

    /** 기기 ID 의 첫 마디(첫 `-` 앞). `-` 가 없으면 전체. */
    fun actorOf(device: String): String = device.substringBefore('-')

    fun isAgentDevice(device: String): Boolean = actorOf(device) in ACTORS

    /**
     * 알림 전용 서비스 봇 actor(사람도 에이전트도 아님) — 웹 `serviceNames`·iOS `Strings.serviceNames` 의 키와 같은 목록.
     * 이 글의 `[답변 필요]` 명시 블록도 선택 카드다(AGENT-CHOICES §6.1 — 플릿 알림 ok/hold, ccc-node#2700).
     */
    val SERVICE_ACTORS: Set<String> = setOf("card", "fleet", "bunjang", "insta")

    fun isServiceDevice(device: String): Boolean = actorOf(device) in SERVICE_ACTORS

    /** 알림 전용 서비스 봇 actor → 보여 줄 이름(웹 `serviceNames`·iOS `Strings.serviceNames` 와 같은 표). 닉네임 겹침 검사도 이 표를 본다. */
    val SERVICE_NAMES: Map<String, String> = mapOf(
        "card" to "💳 카드 알림", "fleet" to "🔔 플릿 알림", "bunjang" to "⚡ 번개장터 알림", "insta" to "📷 인스타 알림",
    )

    /**
     * 대화방 ID → 보여 줄 방 이름 = Matrix 방 이름(결정 2026-10-19 ③, #422). 웹 `roomNames`·iOS `Strings.roomNames` 와 같은 표 —
     * 바뀌면 셋을 함께 고친다. 노드 개인방(ID = 노드 이름)은 그 노드 닉네임. `family-acc` = 오너 ↔ 공명 에이전트 방.
     */
    private val ROOM_NAMES: Map<String, String> = mapOf(
        "family" to "🏠 가족",
        "family-acc" to "공명✴️",
        "family-card" to "💳 가족 카드 알림",
        "fleet-alerts" to "🔔 플릿 알림",
        "bunjang-alerts" to "⚡ 번개장터 알림",
        "insta-news" to "📷 인스타 새 글",
    )

    /** 보여 줄 방 이름(iOS `Strings.roomLabel`·웹 `roomLabel` 과 같은 규칙). 모르는 방은 ID 그대로. */
    fun roomLabel(room: String): String = ROOM_NAMES[room] ?: NAMES[room] ?: room

    /** 봇 기기 → 노드 이름. 옛 `bot-<node>` 는 둘째 마디, 새 `<node>-<suffix>` 는 actor. 노드를 모르면 "". */
    fun agentNode(device: String): String {
        val actor = actorOf(device)
        if (actor != "bot") return actor
        return device.substringAfter('-', "").substringBefore('-')
    }

    /**
     * 사람(또는 알림 봇) actor → 보여 줄 이름(웹 `personName`) — 사람 이름은 모두 여기를 지난다: 알림 봇은 고정 이름,
     * 사람은 릴레이 닉네임 → 기본 표([PEOPLE]) → actor. [table] 은 화면이 Compose 상태로 넘길 때만 준다(기본 = 지금 [nicknames]).
     */
    fun personName(actor: String, table: Map<String, String> = nicknames): String =
        SERVICE_NAMES[actor] ?: table[actor] ?: PEOPLE[actor] ?: actor

    /**
     * 보낸 이 라벨(기기 종류 없이 — 웹 `participantName`): 에이전트는 노드 닉네임(모르면 노드 이름, 노드도 모르면 「봇」) — 릴레이 닉네임을
     * 쓰지 않는다. 그 밖은 [personName](알림 봇 고정 이름 · 사람 닉네임 → 기본 표 → actor). 빈 기기 ID 는 "".
     */
    fun displayName(device: String, table: Map<String, String> = nicknames): String {
        if (device.isEmpty()) return ""
        if (isAgentDevice(device)) {
            val node = agentNode(device)
            return if (node.isEmpty()) "봇" else NAMES[node] ?: node
        }
        return personName(actorOf(device), table)
    }
}
