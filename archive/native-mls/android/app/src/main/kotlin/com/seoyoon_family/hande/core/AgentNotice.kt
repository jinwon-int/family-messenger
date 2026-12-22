// 에이전트 글 → 알림 본문(#1184). 대화 화면이 그려 주는 서식 기호(`**` · 백틱 · `#` · 링크 주소)와 앱이 읽는 줄(「대체」 · 스킬 · `[음성]`
// 머리글)은 알림에서 글자로 보이므로 뺀다. 줄바꿈 · 목록 기호 · 번호는 남긴다. 알림에 보이는 글만 바꾼다 — 저장한 글은 원문 그대로다.
// 공유 벡터 tests/fixtures/agent-notice-vectors.json 이 iOS `AgentNotice.swift` 와 같은 답을 고정한다. android.* 없음 — JVM 단위 테스트.
package com.seoyoon_family.hande.core

object AgentNotice {
    /** Siri 가 소리로 읽을 줄의 머리글(ccc-node #3253). */
    private const val VOICE_HEADER = "[음성]"

    /** 떼어 둔 코드 조각의 자리(사용자 정의 영역 글자 — 원문에 있으면 먼저 지운다). */
    private const val SLOT = "\uE000"

    private val HEAD = Regex("^(?:#{1,6}[ \\t]+|(?:>[ \\t]?)+)")
    private val CODE_SPAN = Regex("(`+)(?!`)[\\s\\S]*?[^`]\\1(?!`)")

    /** 남길 글이 1번 묶음인 서식: 링크 · 그림, 굵게 둘, 취소선, 기울임(`AgentMarkdown` 의 줄 안 서식과 같은 규칙). */
    private val EMPHASIS = listOf(
        Regex("!?\\[([^\\[\\]\\n]+)\\]\\([^\\s()<>]+(?:\\([^\\s()<>]*\\)[^\\s()<>]*)*\\)"),
        Regex("\\*\\*(?![\\s*])([\\s\\S]*?[^\\s*])\\*\\*"),
        Regex("__(?![\\s_])([\\s\\S]*?[^\\s_])__"),
        Regex("~~(?![\\s~])([\\s\\S]*?[^\\s~])~~"),
        Regex("(?<!\\*)\\*(?![\\s*])([^*\\n]*?[^\\s*])\\*(?!\\*)"),
    )

    /** 알림 본문. 남는 글자가 없으면 빈 글 — 호출 쪽이 기본 문구를 쓴다. [AgentMarkdown.MAX_SOURCE] 를 넘는 글은 그대로 둔다. */
    fun text(source: String): String {
        if (source.length > AgentMarkdown.MAX_SOURCE) return source
        val lines = ArrayList<String>()
        var fenced = false
        for (raw in AgentSkills.split(source).body.replace("\r\n", "\n").split('\n')) {
            val line = raw.trim()
            if (line.startsWith("```")) {
                fenced = !fenced
                continue
            }
            if (line.isEmpty()) continue
            if (fenced) {
                lines += line
                continue
            }
            if (AgentMarkdown.isRule(line) || AgentChoicesMulti.supersede(line) != null) continue
            val shown = if (line.startsWith("|")) row(line) else plain(line)
            if (shown.isNotEmpty()) lines += shown
        }
        return lines.joinToString("\n")
    }

    /** 표 한 줄 → 칸을 ` · ` 로 이은 글. 구분줄은 빈 글. */
    private fun row(line: String): String =
        if (AgentMarkdown.isTableSeparator(line)) "" else AgentMarkdown.cells(line).map(::unmarked).filter { it.isNotEmpty() }.joinToString(" · ")

    /** 줄머리의 제목 · 인용 기호와 `[음성]` 머리글, 줄 안 서식을 뺀 글. */
    private fun plain(line: String): String = unmarked(line.replaceFirst(HEAD, "")).removePrefix(VOICE_HEADER).trim()

    /** 줄 안 서식 — 짝이 맞는 기호만 뺀다. 코드 조각은 먼저 떼어 두었다가 되돌린다: 그 안의 `*` · `__` 는 서식이 아니라 글자다. */
    private fun unmarked(text: String): String {
        val codes = ArrayList<String>()
        var rest = CODE_SPAN.replace(text.replace(SLOT, "")) { span ->
            val ticks = span.groupValues[1].length
            codes += span.value.substring(ticks, span.value.length - ticks)
            SLOT
        }
        for (rule in EMPHASIS) rest = rule.replace(rest, "$1")
        return rest.split(SLOT).zip(codes + "").joinToString("") { (outside, code) -> outside + code }
    }
}
