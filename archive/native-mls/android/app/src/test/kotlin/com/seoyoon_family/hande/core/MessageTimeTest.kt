// #1110: 글 시각 — 세 앱 공유 벡터 `messageTime`(웹 `status-v1.js` `messageTimeMs` · iOS `RoomSyncEngine.messageTime` 과 같은 답).
// `DeviceHub` 가 동기화한 글을 저장할 때 이 값을 `messages.received_at` 에 넣고, §9.5 · §10 시작 시점 판정이 그것을 본다.
// JSON 읽개는 AgentChoicesTest 의 [MiniJson](org.json 은 JVM 단위 테스트에서 Android 스텁이다).
package com.seoyoon_family.hande.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.test.fail

class MessageTimeTest {
    private val fixture: Map<*, *> by lazy {
        var dir: File? = File(".").absoluteFile
        while (dir != null) {
            val f = File(dir, "archive/native-mls/tests/fixtures/agent-choices-vectors.json")
            if (f.isFile) return@lazy MiniJson(f.readText(Charsets.UTF_8)).parse() as Map<*, *>
            dir = dir.parentFile
        }
        fail("agent-choices-vectors.json not found above ${File(".").absolutePath}")
    }

    @Test fun messageTimeVectors() {
        val cases = (fixture["messageTime"] as List<*>).map { it as Map<*, *> }
        assertTrue(cases.size >= 5, "messageTime 벡터가 5개 이상")
        assertTrue(cases.any { !it.containsKey("createdAt") }, "created_at 없는 사례")
        for (c in cases) {
            val name = c["name"] as String
            val createdAt = (c["createdAt"] as Long?) ?: 0L
            val got = MessageSchema.messageTimeMs(createdAt, c["receivedAtMs"] as Long)
            assertEquals(c["expectedMs"] as Long, got, "[$name]")
        }
    }

    // 저장 값(초, REAL) → 판정 값(ms) 왕복: 릴레이 기록 시각이 §9.5 시작 시점 바로 앞이면 판정도 바로 앞이다.
    @Test fun storedSecondsRoundTripToTheSameJudgedMillis() {
        val sentJustBefore = AgentChoices.STICKY_SINCE_MS / 1000 - 1
        val receivedAfter = AgentChoices.STICKY_SINCE_MS + 3_600_000
        val stored = MessageSchema.messageTimeMs(sentJustBefore, receivedAfter) / 1000.0
        assertEquals(AgentChoices.STICKY_SINCE_MS - 1000, MessageSchema.receivedAtMs(stored))
    }
}
