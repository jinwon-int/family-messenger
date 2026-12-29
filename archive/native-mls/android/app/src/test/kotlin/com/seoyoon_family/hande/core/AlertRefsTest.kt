// alert-refs-v1 판정 고정 — 웹·iOS 와 같은 공유 벡터 `archive/native-mls/tests/fixtures/alert-refs-vectors.json`.
package com.seoyoon_family.hande.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.test.fail

class AlertRefsTest {
    private val fixture: Map<*, *> by lazy {
        var dir: File? = File(".").absoluteFile
        while (dir != null) {
            val f = File(dir, "archive/native-mls/tests/fixtures/alert-refs-vectors.json")
            if (f.isFile) return@lazy MiniJson(f.readText(Charsets.UTF_8)).parse() as Map<*, *>
            dir = dir.parentFile
        }
        fail("alert-refs-vectors.json not found above ${File(".").absolutePath}")
    }

    @Test fun parseVectors() {
        val cases = fixture["parse"] as List<*>
        assertTrue(cases.size >= 10)
        for (c in cases) {
            c as Map<*, *>
            val name = c["name"] as String
            val text = c["text"] as String
            val got = AlertRefs.parse(text)
            assertEquals(c["self"] as String?, got.self, name)
            assertEquals((c["refs"] as List<*>).map { it as String }, got.refs.map { it.id }, name)
            for (r in got.refs) assertEquals("#${r.id}", text.substring(r.start, r.end), name)
        }
    }

    // §3 보고서 카드(오너 2026-12-07): 노드 알림 판정 — 라벨 + 자기 번호가 있을 때만.
    @Test fun nodeAlertVectors() {
        val cases = fixture["nodeAlert"] as List<*>
        assertTrue(cases.size >= 8)
        for (c in cases) {
            c as Map<*, *>
            assertEquals(c["expected"] as Boolean, AlertRefs.isNodeAlert(c["text"] as String), c["name"] as String)
        }
    }

    // §3: 「복사」·「공유」 글 — 끝의 ok/hold 선택지 블록만 뗀다(번호 둘이 같고 글의 맨 끝일 때).
    @Test fun shareTextVectors() {
        val cases = fixture["shareText"] as List<*>
        assertTrue(cases.size >= 6)
        for (c in cases) {
            c as Map<*, *>
            assertEquals(c["expected"] as String, AlertRefs.shareText(c["text"] as String), c["name"] as String)
        }
    }

    // 카드(AGENT-CHOICES-V1 §11, #1269): 카드의 알림 번호 · 회신 글 · 알림을 닫는 글.
    @Test fun cardVectors() {
        fun cases(key: String, atLeast: Int) = (fixture[key] as List<*>).map { it as Map<*, *> }.also { assertTrue(it.size >= atLeast, key) }
        fun answer(raw: Any?) = (raw as Map<*, *>?)?.let { AlertRefs.Answer(it["id"] as String, (it["number"] as Long?)?.toInt()) }
        for (c in cases("cardId", 7)) assertEquals(c["expected"] as String?, AlertRefs.cardId(c["text"] as String), c["name"] as String)
        for (c in cases("reply", 15)) assertEquals(answer(c["expected"]), AlertRefs.reply(c["text"] as String), c["text"] as String)
        for (c in cases("closes", 9)) assertEquals((c["expected"] as List<*>).map(::answer), AlertRefs.closes(c["text"] as String), c["name"] as String)
    }

    @Test fun shareTextKeepsTheAlertIdAndEndsOnlyAtTheVeryEnd() {
        val alert = "[서서] #7pdo6k 테스트\n\n[답변 필요] 하나만 선택\n1. ok 7pdo6k\n2. hold 7pdo6k"
        assertEquals("7pdo6k", AlertRefs.parse(AlertRefs.shareText(alert)).self)
        assertTrue(AlertRefs.isNodeAlert(AlertRefs.shareText(alert)))
        // 웹 `$`(글의 맨 끝)와 같게: 블록 뒤가 스페이스·탭·`\n` 이 아니면(`\r`) 떼지 않는다.
        assertEquals(alert + "\r", AlertRefs.shareText(alert + "\r"))
        assertEquals("[서서] #7pdo6k 테스트", AlertRefs.shareText("$alert \t\n\n"))
    }

    @Test fun targetIsTheLatestFleetAlertWithThatSelfId() {
        fun fleet(seq: Long, text: String) = MessageUi(seq, "fleet-bot", text, mine = false)
        val messages = listOf(
            fleet(1, "[서서] #6c9kzj 첫 알림"),
            MessageUi(2, "owner-iphone-1", "#6c9kzj 사람이 쓴 글", mine = true),
            MessageUi(3, "card-bot", "#6c9kzj 카드 봇", mine = false),
            fleet(4, "#69pgri ⏰ 재통지 1/3 #6c9kzj"),
        )
        assertEquals(0, AlertRefs.targetIndex(messages, "6c9kzj", fromIndex = 3))
        assertEquals(3, AlertRefs.targetIndex(messages, "69pgri"))
        assertEquals(-1, AlertRefs.targetIndex(messages, "69pgri", fromIndex = 3))
        assertEquals(-1, AlertRefs.targetIndex(messages, "zzzzzz"))
        assertEquals(4, AlertRefs.targetIndex(messages + fleet(5, "#6c9kzj 나중 글"), "6c9kzj", fromIndex = 3))
    }
}
