// 첨부 말풍선의 이름과 크기(「A 둘레」, #1174). 보관된 글은 한 줄(「📎 이름 · 크기」 · 「📎 첨부(120 B)」)뿐이라 여기서 둘로 나눈다. android.* 없이 JVM 에서 돈다(AttachmentLabelTest).
package com.seoyoon_family.hande.core

object AttachmentLabel {
    data class Parts(val name: String, val size: String)

    private const val CLIP = "📎 "
    private val PLACEHOLDER = Regex("첨부\\((\\d{1,18}) B\\)")

    /** `Strings.attachmentNamed` · `Strings.attachmentPlaceholder` 가 만든 글을 이름과 크기로. 그 밖의 글은 null 이라 글 그대로 말풍선에 둔다. */
    fun parse(text: String): Parts? {
        if (!text.startsWith(CLIP)) return null
        val body = text.substring(CLIP.length)
        PLACEHOLDER.matchEntire(body)?.let { return Parts(Strings.attachmentName, Strings.byteSize(it.groupValues[1].toLong())) }
        // 이름에도 「 · 」가 있을 수 있어 마지막 것에서 나눈다.
        val at = body.lastIndexOf(SEPARATOR)
        if (at <= 0 || at + SEPARATOR.length >= body.length) return null
        return Parts(body.substring(0, at), body.substring(at + SEPARATOR.length))
    }

    /**
     * 자리를 넘는 이름은 가운데를 줄인다 — 끝(확장자)이 남아야 무슨 파일인지 안다. [visible] = 그 자리에 보이는 글자 수.
     * 더 줄일 수 없으면 그대로 돌려준다(끝이 말줄임표로 잘린다).
     */
    fun middle(name: String, visible: Int): String {
        if (name.length <= visible) return name
        val tail = minOf(TAIL, visible / 3)
        val head = visible - tail - 1
        if (tail < 1 || head < 1) return name
        // 이모지 한 글자(두 자리)를 반으로 가르지 않는다.
        val end = if (name[head - 1].isHighSurrogate()) head - 1 else head
        val start = (name.length - tail).let { if (name[it].isLowSurrogate()) it + 1 else it }
        return name.substring(0, end) + "…" + name.substring(start)
    }

    private const val SEPARATOR = " · "
    private const val TAIL = 10
}
