// alert-refs-v1(archive/native-mls/ALERT-REFS-V1.md, 오너 요청 2026-11-07) — 플릿 알림의 `#번호` 를 눌러 원래 알림으로 이동.
// 판정은 세 앱 공통(공유 벡터 tests/fixtures/alert-refs-vectors.json). 위치는 Kotlin String(UTF-16) index, 라벨 길이는 코드 포인트.
package com.seoyoon_family.hande.core

object AlertRefs {
    /** 플릿 알림 봇 actor(기기 `fleet-bot`). 링크는 이 봇의 글에만. */
    const val FLEET_ACTOR = "fleet"

    /** 참조 하나: 번호 + 글 안 위치 [start, end)(UTF-16, `#` 포함). */
    data class Ref(val id: String, val start: Int, val end: Int)
    data class Parsed(val self: String?, val refs: List<Ref>)

    private fun idChar(c: Char) = c in '0'..'9' || c in 'a'..'z'
    private fun word(c: Char) = c in '0'..'9' || c in 'a'..'z' || c in 'A'..'Z' || c == '_'

    fun isFleetDevice(device: String): Boolean = device.substringBefore('-') == FLEET_ACTOR

    /** s[i] 에서 시작하는 번호(§1 경계 규칙)면 6자, 아니면 null. */
    private fun idAt(s: String, i: Int): String? {
        if (i >= s.length || s[i] != '#') return null
        if (i > 0 && (word(s[i - 1]) || s[i - 1] == '#')) return null
        if (i + 7 > s.length) return null
        val id = s.substring(i + 1, i + 7)
        if (!id.all(::idChar)) return null
        if (i + 7 < s.length && word(s[i + 7])) return null
        return id
    }

    /** `[라벨] ` 접두(라벨 1~40 코드 포인트, `]`·줄바꿈 없음)의 길이(UTF-16), 없으면 0. */
    private fun labelLength(s: String): Int {
        if (!s.startsWith("[")) return 0
        val close = s.indexOfAny(charArrayOf(']', '\n'), 1)
        if (close < 0 || s[close] != ']' || close + 1 >= s.length || s[close + 1] != ' ') return 0
        val points = s.codePointCount(1, close)
        return if (points in 1..40) close + 2 else 0
    }

    fun parse(text: String): Parsed {
        if (text.isEmpty()) return Parsed(null, emptyList())
        val at = labelLength(text)
        val own = idAt(text, at)
        val self = if (own != null && (at + 7 == text.length || text[at + 7] == ' ' || text[at + 7] == '\n')) own else null
        val refs = mutableListOf<Ref>()
        var i = 0
        while (i < text.length) {
            if (self != null && i == at) { i += 7; continue }
            val id = idAt(text, i)
            if (id != null && id != self) { refs += Ref(id, i, i + 7); i += 7; continue }
            i += 1
        }
        return Parsed(self, refs)
    }

    /**
     * 노드가 보낸 알림인가(§3 보고서 카드, 웹 `isNodeAlert`) — `[노드 이름] #번호` 머리로 시작하는 글(ccc-node 수신기가 붙인다).
     * 릴레이가 만든 글(회신 확인 · 재통지 · 다이제스트)은 라벨 없이 번호로 시작하므로 여기에 들지 않는다.
     */
    fun isNodeAlert(text: String): Boolean = labelLength(text) > 0 && parse(text).self != null

    /**
     * 릴레이가 action/critical 알림 끝에 붙이는 ok/hold 선택지 블록(ccc-node `fleet_alerts_outbox.reply_choices`) — 번호 둘이 같아야 한다.
     * 웹 `REPLY_BLOCK` 과 같은 식. 끝은 `\z`(글의 맨 끝)로 쓴다 — JVM 의 `$` 는 마지막 줄바꿈(`\r` 등) 앞에서도 맞아 웹과 달라진다.
     */
    private val REPLY_BLOCK = Regex("\\n+\\[답변 필요\\][^\\n]*\\n1\\. ok ([0-9a-z]{6})\\n2\\. hold \\1[ \\t\\n]*\\z")

    /**
     * 플릿 알림을 「복사」·「공유」할 때 쓰는 글(§3, 웹 `alertShareText`): 끝의 ok/hold 선택지 블록만 뗀다 — 그 답은 플릿 알림 방에서만 뜻이 있다.
     * 블록이 없으면 글 그대로, 블록을 떼고 남는 글이 없으면(블록뿐) 글 그대로.
     */
    fun shareText(text: String): String {
        val cut = REPLY_BLOCK.replaceFirst(text, "")
        return if (cut.isBlank()) text else cut
    }

    // ---- 카드(AGENT-CHOICES-V1 §11, #1269 — 웹 alert-refs.js `alertCardId` · `alertReply` · `alertCloses`, 공유 벡터 `cardId` · `reply` · `closes`) ----

    /** 글 끝의 ok/hold 선택지 블록이 가리키는 알림 번호, 블록이 없으면 null. 재통지는 원래 알림의 번호를 싣는다. */
    fun cardId(text: String): String? = REPLY_BLOCK.find(text)?.groupValues?.get(1)

    /** 알림 번호와 카드의 선택지 번호(1 ok · 2 hold). 「해결된 알림」은 번호 없이 닫는다(null). */
    data class Answer(val id: String, val number: Int?)

    /** 릴레이 회신 판정(ccc-node `fleet_alerts_reply.REPLY_RE`)과 같은 꼴 — 카드 답 `1. ok <번호>` 와 손으로 친 `ok <번호>`. */
    private val REPLY = Regex(
        "\\A[ \\t\\r\\n]*(?:[0-9]{1,2}[.)][ \\t]+)?(?:\\((?:권장|recommended)\\)[ \\t]+)?(ok|hold)[ \\t\\r\\n]+#?([0-9a-z]{6})[ \\t\\r\\n]*\\z",
        RegexOption.IGNORE_CASE,
    )

    fun reply(text: String): Answer? = REPLY.find(text)?.let { Answer(it.groupValues[2].lowercase(), if (it.groupValues[1].lowercase() == "ok") 1 else 2) }

    private val RECEIPT = Regex("\\A#[0-9a-z]{6} (?:✅|⏸) #([0-9a-z]{6}) (ok|hold) 접수 ")
    private val RESOLVED = Regex("\\A해결된 알림: (#[0-9a-z]{6}(?:, #[0-9a-z]{6})*)\\z")

    /** 알림 봇의 글이 닫는 알림들: 회신 접수 글(다른 곳에서 답한 것)과 「해결된 알림: #번호, #번호」 줄. 없으면 빈 목록. */
    fun closes(text: String): List<Answer> {
        RECEIPT.find(text)?.let { return listOf(Answer(it.groupValues[1], if (it.groupValues[2] == "ok") 1 else 2)) }
        if ("해결된 알림: " !in text) return emptyList()
        return text.split("\n").flatMap { line -> RESOLVED.find(line)?.groupValues?.get(1)?.split(", ").orEmpty() }.map { Answer(it.drop(1), null) }
    }

    /** 이동 대상: messages(타임라인 순) 중 플릿 알림 봇 글로 자기 번호가 id 인 가장 최근 것의 index. 누른 글(fromIndex)은 뺀다. 없으면 -1. */
    fun targetIndex(messages: List<MessageUi>, id: String, fromIndex: Int = -1): Int {
        for (i in messages.indices.reversed()) {
            val m = messages[i]
            if (i == fromIndex || m.attachment || !isFleetDevice(m.sender)) continue
            if (parse(m.text).self == id) return i
        }
        return -1
    }
}
