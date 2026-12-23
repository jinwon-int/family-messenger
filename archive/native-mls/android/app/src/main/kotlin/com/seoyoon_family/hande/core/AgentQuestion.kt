// 「내 차례」 하나를 화면에서 한 줄로 부르는 글(규격 AGENT-CHOICES-V1.md §7.3, 「A 둘레」) — 「하나만 선택 · 3개」 같은 설명이 아니라 질문 문장이다.
// 화면에 보일 글만 정한다: 카드 판정과 보내는 글에는 쓰지 않는다. 웹 `agent-choices.js` turnQuestion · shownLabel, iOS Core `AgentQuestion.swift` 와 같은 답
// (공유 벡터 `agent-choices-vectors.json` `turnQuestion`). 정규식 대신 글자를 직접 훑는다(까닭은 AgentChoices.kt 머리말). android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

object AgentQuestion {
    /**
     * 직접 답변 → 질문 · 허락 요청 → 요청 글(없으면 빈 글 — 화면이 번호로 부른다) · 선택 카드 → 그 글의 질문 문장, 없으면 대표 선택지
     * (권장이 먼저, 「(권장)」은 뗀다). [messages] = 그 방의 글.
     */
    fun turnQuestion(turn: AgentChoices.Turn, messages: List<MessageUi>): String = when (turn) {
        is AgentChoices.Turn.Ask -> turn.ask
        is AgentChoices.Turn.Approval -> turn.label
        is AgentChoices.Turn.Choice -> messages.getOrNull(turn.index)?.let { choiceQuestion(it.text) } ?: shownLabel(turn.answer.label)
    }

    /** 화면에 보일 선택지 글: 앞의 「(권장)」은 알약이 대신한다. 보내는 글은 라벨 그대로다. */
    fun shownLabel(label: String): String =
        if (!label.startsWith(AgentChoices.RECOMMENDED_PREFIX)) label
        else label.removePrefix(AgentChoices.RECOMMENDED_PREFIX).trim(::anySpace).ifEmpty { AgentChoices.EMPTY_LABEL }

    /** 선택지가 든 글의 질문 문장: ① 머리줄에 같이 적은 문장 ② 머리줄 바로 위 문단의 문장. 없으면 null. */
    private fun choiceQuestion(text: String): String? {
        val lines = AgentChoices.splitLines(text)
        val header = AgentChoices.headerLine(lines) ?: return null
        askingSentence(headerRest(lines[header]))?.let { return it }
        val above = AgentMarkdown.parseBlocks(lines.take(header).joinToString("\n")).lastOrNull()
        return (above as? AgentMarkdown.Block.Paragraph)?.let { askingSentence(it.text) }
    }

    // ---- 머리줄 ----

    /** 머리줄이 카드의 종류를 말하는 낱말. 긴 것이 먼저다(왼쪽부터 처음 맞는 것을 뺀다). */
    private val HEADER_WORDS = listOf(
        "[답변 필요]", "[answer needed]", "여러 개 선택 가능", "여러 개 선택", "하나만 선택", "하나만", "여러 개", "choose one", "pick one", "one only",
    )

    /** 머리 낱말을 뺀 자리에 남는 구분 기호. */
    private const val HEADER_LEAD = " \t#>*_·:,—–-"

    /** 머리줄에서 머리 낱말과 빈 괄호, 앞의 구분 기호를 뺀 나머지. */
    private fun headerRest(line: String): String {
        val plain = StringBuilder()
        var i = 0
        while (i < line.length) {
            val word = HEADER_WORDS.firstOrNull { line.startsWith(it, i, ignoreCase = true) }
            plain.append(if (word == null) line[i] else ' ')
            i += word?.length ?: 1
        }
        val rest = StringBuilder()
        i = 0
        while (i < plain.length) {
            var close = i + 1
            while (close < plain.length && spaceOrTab(plain[close])) close++
            val empty = plain[i] == '(' && close < plain.length && plain[close] == ')'
            rest.append(if (empty) ' ' else plain[i])
            i = if (empty) close + 1 else i + 1
        }
        return rest.trimStart { it in HEADER_LEAD }.toString()
    }

    // ---- 질문 문장 ----

    private const val SENTENCE_ENDS = ".!?。？！"
    private const val SENTENCE_CLOSERS = ")]」』”\"'"
    /** 문장 끝에서 떼고 보는 글자 — 물음표는 남긴다(묻는 문장의 표시다). */
    private const val SENTENCE_TAIL = ".!。！)]」』”\"' \t"
    /** 묻는 문장의 끝 · 해 달라는 문장의 끝. */
    private val ASKING = listOf("?", "？", "까요", "나요", "가요")
    private val REQUESTING = listOf("세요", "십시오", "바랍니다", "부탁드립니다", "부탁합니다", "부탁드려요")

    /** 글에서 질문 문장 하나: 묻는 문장이 먼저, 없으면 해 달라는 문장. 없으면 null. */
    private fun askingSentence(text: String): String? {
        val all = sentences(AgentChoices.cleanLabel(withoutLinks(text).replace('\n', ' ')))
        fun ends(sentence: String, endings: List<String>) = sentence.trimEnd { it in SENTENCE_TAIL }.let { bare -> endings.any { bare.endsWith(it) } }
        return all.firstOrNull { ends(it, ASKING) } ?: all.firstOrNull { ends(it, REQUESTING) }
    }

    /** 마침표 뒤의 공백에서만 나눈다(판 번호 `0.1.0` 을 자르지 않게). 양끝 공백을 떼고 빈 것은 버린다. */
    private fun sentences(text: String): List<String> {
        val out = mutableListOf<String>()
        var from = 0
        var i = 0
        while (i < text.length) {
            if (text[i++] !in SENTENCE_ENDS) continue
            while (i < text.length && text[i] in SENTENCE_CLOSERS) i++
            if (i < text.length && spaceOrTab(text[i])) { out += text.substring(from, i); from = i }
        }
        out += text.substring(from)
        return out.map { it.trim(::anySpace) }.filter { it.isNotEmpty() }
    }

    /** `[글](주소)` · `![글](주소)` → 글만. 주소에는 괄호와 공백이 없다. */
    private fun withoutLinks(text: String): String {
        val out = StringBuilder()
        var i = 0
        while (i < text.length) {
            val open = if (text[i] == '!') i + 1 else i
            val close = linkTextEnd(text, open)
            val end = if (close < 0) -1 else linkEnd(text, close)
            if (end < 0) { out.append(text[i]); i++ } else { out.append(text, open + 1, close); i = end }
        }
        return out.toString()
    }

    /** `[` 로 시작하는 링크 글자가 끝나는 `]` 의 자리. 링크가 아니면 −1. */
    private fun linkTextEnd(text: String, open: Int): Int {
        if (text.getOrNull(open) != '[') return -1
        var close = open + 1
        while (close < text.length && text[close] != ']' && text[close] != '\n') close++
        return if (text.startsWith("](", close)) close else -1
    }

    /** `](주소)` 의 다음 자리. 닫히지 않으면 −1. */
    private fun linkEnd(text: String, close: Int): Int {
        var end = close + 2
        while (end < text.length && text[end] != '(' && text[end] != ')' && !anySpace(text[end])) end++
        return if (text.getOrNull(end) == ')') end + 1 else -1
    }

    private fun spaceOrTab(c: Char) = c == ' ' || c == '\t'

    /** JS `\s` · `trim()` 의 공백(전각 공백 · 줄 나눔 기호 포함). */
    private fun anySpace(c: Char) = c in "\t\n\u000B\u000C\r \u00A0\u1680\u2028\u2029\u202F\u205F\u3000\uFEFF" || c in '\u2000'..'\u200A'
}
