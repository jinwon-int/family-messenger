// 에이전트 글 → 알림 본문(#1184) — 공유 벡터 `archive/native-mls/tests/fixtures/agent-notice-vectors.json` 을 그대로 돌린다(iOS `AgentNoticeTests` 와 같은 답).
package com.seoyoon_family.hande.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.test.fail

class AgentNoticeTest {
    private val cases: List<*> by lazy {
        var dir: File? = File(".").absoluteFile
        while (dir != null) {
            val f = File(dir, "archive/native-mls/tests/fixtures/agent-notice-vectors.json")
            if (f.isFile) return@lazy (MiniJson(f.readText(Charsets.UTF_8)).parse() as Map<*, *>)["cases"] as List<*>
            dir = dir.parentFile
        }
        fail("agent-notice-vectors.json not found above ${File(".").absolutePath}")
    }

    @Test fun sharedVectors() {
        assertTrue(cases.size >= 19, "vectors loaded")
        for (c in cases) {
            c as Map<*, *>
            assertEquals(c["notice"] as String, AgentNotice.text(c["text"] as String), c["name"] as String)
        }
    }

    @Test fun veryLongTextIsLeftAlone() {
        val long = "**가**" + "나".repeat(AgentMarkdown.MAX_SOURCE)
        assertEquals(long, AgentNotice.text(long))
    }
}
