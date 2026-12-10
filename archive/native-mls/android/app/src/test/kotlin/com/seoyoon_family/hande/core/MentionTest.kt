// 그룹방 호출어 지목 판정 고정(#940 · #790) — 봇 `mention.rs` · 웹 `mention.test.mjs` · iOS `MentionTests` 와 같은 공용 벡터. android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.test.fail

class MentionTest {
    private val vectors: Map<*, *> by lazy {
        var dir: File? = File(".").absoluteFile
        while (dir != null) {
            val f = File(dir, "archive/native-mls/tests/fixtures/mention-vectors.json")
            if (f.isFile) return@lazy MiniJson(f.readText(Charsets.UTF_8)).parse() as Map<*, *>
            dir = dir.parentFile
        }
        fail("mention-vectors.json not found above ${File(".").absolutePath}")
    }

    @Test fun sharedMentionVectors() {
        val words = (vectors["wake_words"] as List<*>).map { it as String }
        assertEquals(listOf("대교", "daegyo"), words)
        val cases = vectors["cases"] as List<*>
        assertEquals(16, cases.size)
        for (c in cases) {
            c as Map<*, *>
            val text = c["text"] as String
            assertEquals(c["mentioned"] as Boolean, Mention.isMentioned(text, words), "$text — ${c["why"]}")
        }
    }

    @Test fun noWakeWordNamesNobody() {
        assertFalse(Mention.isMentioned("대교야 이거 봐줘", emptyList()))
        assertFalse(Mention.isMentioned("대교야 이거 봐줘", listOf("")))
        assertFalse(Mention.isMentioned("", listOf("대교")))
    }

    // 웹 `mention.test.mjs` 의 경계 경우와 같은 표.
    @Test fun boundaries() {
        val words = listOf("대교")
        assertTrue(Mention.isMentioned("(대교)", words), "괄호")
        assertTrue(Mention.isMentioned("대교\n다음 줄", words), "줄바꿈")
        assertFalse(Mention.isMentioned("3대교", words), "앞에 숫자")
        assertFalse(Mention.isMentioned("대교2", words), "뒤에 숫자")
        assertTrue(Mention.isMentioned("대교한테도 물어봐", words), "조사 2개(한테 + 도)")
        assertFalse(Mention.isMentioned("대교한테도요 물어봐", words), "조사 3개")
        assertTrue(Mention.isMentioned("대교😀", words), "BMP 밖 이모지는 비문자")
        assertTrue(Mention.isMentioned("😀대교", words), "앞의 이모지도 비문자")
        assertTrue(Mention.isMentioned("인대교 말고 대교야", words), "뒤쪽의 다른 자리에서 지목")
        assertTrue(Mention.isMentioned("DAEGYO, check", listOf("daegyo")), "ASCII 대문자")
        assertTrue(Mention.isMentioned("daegyo", listOf("DAEGYO")), "호출어 쪽 대문자도 접는다")
    }
}
