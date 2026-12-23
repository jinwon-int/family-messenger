// 첨부 말풍선의 이름과 크기(#1174).
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class AttachmentLabelTest {
    @Test fun splitsWhatStringsPutsTogether() {
        assertEquals(AttachmentLabel.Parts("시험-12쪽.pdf", "3.3 MB"), AttachmentLabel.parse(Strings.attachmentNamed("시험-12쪽.pdf", 3_345_347)))
        assertEquals(AttachmentLabel.Parts("첨부", "120 B"), AttachmentLabel.parse(Strings.attachmentPlaceholder(120)))
        // 이름 속의 「 · 」는 이름이다.
        assertEquals(AttachmentLabel.Parts("여행 · 1일차.jpg", "10 B"), AttachmentLabel.parse(Strings.attachmentNamed("여행 · 1일차.jpg", 10)))
    }

    @Test fun anythingElseStaysPlainText() {
        for (text in listOf("", "📎", "📎 ", "📎 사진.jpg", "📎  · 10 B", "사진.jpg · 10 B", Strings.fileV2Invalid)) assertNull(AttachmentLabel.parse(text), text)
        // 자릿수가 터무니없는 자리 표시도 앱을 멈추지 않는다.
        assertNull(AttachmentLabel.parse("📎 첨부(99999999999999999999 B)"))
    }

    @Test fun longNamesLoseTheMiddle() {
        val name = "가족여행 사진 정리본 아주 긴 이름의 문서 최종 수정본 2차.pdf"
        assertEquals(name, AttachmentLabel.middle(name, name.length))
        val short = AttachmentLabel.middle(name, 30)
        assertEquals("가족여행 사진 정리본 아주 긴 이름…수정본 2차.pdf", short)
        assertEquals(30, short.length)
        // 한 번에 안 들어가면 더 줄인다 — 줄일수록 짧아지고, 끝은 늘 확장자다.
        var now = name
        while (true) {
            val next = AttachmentLabel.middle(name, now.length - 1)
            if (next == name) break
            assertTrue(next.length < now.length, next)
            assertTrue(name.endsWith(next.substringAfter('…')), next)
            now = next
        }
        assertTrue(now.length <= 4, now)
    }

    @Test fun emojiAreNotCutInHalf() {
        val name = "👨‍👩‍👧 가족 👍👍👍👍👍👍👍👍👍.png"
        for (visible in 3 until name.length) {
            val got = AttachmentLabel.middle(name, visible)
            got.forEachIndexed { i, c ->
                if (c.isHighSurrogate()) assertTrue(got.getOrNull(i + 1)?.isLowSurrogate() == true, "$visible $got")
                if (c.isLowSurrogate()) assertTrue(got.getOrNull(i - 1)?.isHighSurrogate() == true, "$visible $got")
            }
        }
    }
}
