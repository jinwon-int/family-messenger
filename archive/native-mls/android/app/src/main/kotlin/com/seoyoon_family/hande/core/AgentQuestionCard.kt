// 질문 카드에 담을 글(규격 AGENT-CHOICES-V1.md §3 · §10.6, 「A 둘레」) — 질문 글과 선택지를 카드 한 장에 합치고, 답한 글은 고른 답만 보인다.
// 화면에 보일 글만 정한다: 카드 판정과 답 판정, 보내는 글에는 쓰지 않는다. 웹 `agent-choices.js` choiceLayout · questionAnswer,
// iOS Core `AgentQuestionCard.swift` 와 같은 답(공유 벡터 `agent-question-card-vectors.json`). 질문 문장을 찾는 규칙은 [AgentQuestion]. android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

object AgentQuestionCard {
    /** 선택지가 든 글을 카드 한 장에 나눠 담을 조각. 카드 머리가 대신하는 머리줄 「[답변 필요] 하나만 선택 · 3개」 말고는 글을 버리지 않는다. */
    data class Layout(
        /** 질문 문장(서식 기호를 걷은 글): ① 머리줄에 같이 적은 문장 ② 머리줄 바로 위 문단의 문장. 없으면 null. */
        val question: String?,
        /** 질문 문단 위의 글 — 보고서면 화면이 카드 밖에 따로 그린다. */
        val above: String,
        /** 질문 문단과 머리줄에 덧붙은 글. */
        val parts: List<Part>,
        /** 번호 → 그 선택지 아래에 들여쓴 글(라벨에는 들지 않는다). */
        val more: Map<Int, String>,
        /** 선택지 아래의 글. */
        val below: String,
        /** 머리줄과 선택지를 뺀 글 — 알림 카드의 본문. */
        val rest: String,
        /** 머리줄만 뺀 글 — 답한 뒤의 보통 말풍선. */
        val plain: String,
    ) {
        /** [main] = 굵게 보일 질문인가. */
        data class Part(val text: String, val main: Boolean)

        /** 질문 문단과 선택지를 뺀 위아래의 글 — 보고서인지는 이것으로 정한다. */
        val around: String get() = listOf(above, below).filter { it.isNotEmpty() }.joinToString("\n\n")
    }

    /** 에이전트 글 → 카드에 담을 조각. 선택지(§5 명시 블록)가 없으면 null. */
    fun layout(body: String): Layout? {
        val lines = AgentChoices.splitLines(body)
        val block = AgentChoices.explicitBlock(lines) ?: return null
        val above = lines.subList(0, block.header)
        val below = lines.subList(block.end, lines.size)
        val header = AgentQuestion.headerRest(lines[block.header])
        val note = listOf(tidy(dropTail(header))).filter { it.isNotEmpty() && !countOnly(it) }

        var from = block.header // 여기부터 머리줄까지가 질문 문단이다
        var split = splitQuestion(header)
        val parts = if (split != null) {
            split.parts.map { it.copy(text = dropTail(it.text.trimStart { c -> c in AgentQuestion.HEADER_LEAD })) }
        } else {
            val paragraph = AgentMarkdown.parseBlocks(above.joinToString("\n")).lastOrNull() as? AgentMarkdown.Block.Paragraph
            split = paragraph?.let { splitQuestion(it.text) }
            if (paragraph != null && split != null) {
                val end = above.indexOfLast { !AgentChoices.blankLine(it) } + 1
                from = end - (paragraph.text.count { it == '\n' } + 1)
            }
            split?.parts.orEmpty() + note.map { Layout.Part(it, main = false) }
        }
        return Layout(
            question = split?.question,
            above = joined(lines.subList(0, from)),
            parts = parts.map { it.copy(text = tidy(it.text)) }.filter { it.text.isNotEmpty() },
            more = block.more.mapValues { joined(it.value) },
            below = joined(below),
            rest = joined(above + note + below),
            plain = joined(above + note + lines.drop(block.header + 1)),
        )
    }

    // ---- 질문 문단 나누기 ----

    private class Split(val question: String, val parts: List<Layout.Part>)

    /** 글 한 덩이 → 앞 글 · 질문 · 뒤 글. 질문 문장이 없으면 null, 원문에서 그 자리를 못 찾으면(링크 글자 안에서 문장이 나뉘는 글) 나누지 않는다. */
    private fun splitQuestion(text: String): Split? {
        val question = AgentQuestion.askingSentence(text) ?: return null
        var from = 0
        for (end in rawSentenceEnds(text) + text.length) {
            if (AgentQuestion.plain(text.substring(from, end)).trim(AgentQuestion::anySpace) == question) {
                return Split(
                    question,
                    listOf(
                        Layout.Part(text.substring(0, from), main = false),
                        Layout.Part(text.substring(from, end), main = true),
                        Layout.Part(text.substring(end), main = false),
                    ),
                )
            }
            from = end
        }
        return Split(question, listOf(Layout.Part(text, main = false)))
    }

    private const val MARKS = "*_`"

    /** 문장이 끝나는 자리를 서식 기호가 남은 원문에서 찾는다: 마침표 · 닫는 기호와 서식 기호 · 공백. */
    private fun rawSentenceEnds(text: String): List<Int> {
        val ends = mutableListOf<Int>()
        var i = 0
        while (i < text.length) {
            if (text[i++] !in AgentQuestion.SENTENCE_ENDS) continue
            while (i < text.length && (text[i] in AgentQuestion.SENTENCE_CLOSERS || text[i] in MARKS)) i++
            if (i < text.length && gap(text[i])) ends += i
        }
        return ends
    }

    /** 문장을 나누면 굵게 · 코드 · 링크 기호의 짝이 갈라질 수 있다 — 그런 조각은 기호를 걷은 글로 보인다. */
    private fun tidy(text: String): String {
        val paired = listOf("**", "__", "`").all { mark -> text.split(mark).size % 2 == 1 } && text.count { it == '[' } == text.count { it == ']' }
        return if (paired) text.trim(AgentQuestion::anySpace) else AgentQuestion.plain(text)
    }

    /** 끝에 남은 구분 기호를 뗀다(`#` 과 `>` 는 글의 일부다). */
    private fun dropTail(text: String): String = text.trimEnd { it in AgentQuestion.HEADER_LEAD && it != '#' && it != '>' }

    /** 「하나만 선택 · 3개」의 개수. */
    private fun countOnly(text: String): Boolean = text.length > 1 && text.endsWith('개') && text.dropLast(1).all { it in '0'..'9' }

    /** 줄들을 한 글로. 앞의 빈 줄과 끝의 공백 · 빈 줄은 뗀다(첫 줄의 들여쓰기는 남는다). */
    private fun joined(lines: List<String>): String = lines.dropWhile { AgentChoices.blankLine(it) }.joinToString("\n").trimEnd(::gap)

    private fun gap(c: Char) = c == ' ' || c == '\t' || c == '\n'

    // ---- 질문에 답한 내 글(규격 §10.6) ----

    /**
     * 질문 카드가 보낸 답을 화면에 보일 꼴. [seq] = 답한 질문의 번호, [body] = 인용을 뗀 답 본문,
     * [picks] = 고른 선택지 글(`N. (권장) 라벨` → 라벨)이나 「답변 안 함」 — 손으로 쓴 답이면 null 이고 [body] 를 보인다.
     */
    data class Answer(val seq: Long, val body: String, val picks: List<String>?)

    /**
     * 질문에 답한 글이면 그 번호와 답, 아니면 null. 다른 글에 단 답장의 번호는 질문 번호가 아니다.
     * 번호가 없는 옛 인용(§9.2)은 질문 글이 거기에만 있으므로 null 이다(글 그대로 보인다).
     */
    fun answer(text: String): Answer? {
        if (!quotesQuestion(text)) return null
        val ref = AgentChoicesMulti.quoteRef(text)
        val seq = ref.seq ?: return null
        if (ref.body.all(AgentQuestion::anySpace)) return null
        if (AgentChoices.isDismiss(ref.body)) return Answer(seq, ref.body, listOf(AgentChoices.DISMISS_TEXT))
        val labels = AgentChoices.splitLines(ref.body).filterNot { AgentChoices.blankLine(it) }.map { AgentChoices.itemLabel(it) }
        return Answer(seq, ref.body, if (null in labels) null else labels.filterNotNull().map { AgentQuestion.shownLabel(it) })
    }

    private val QUESTION_QUOTES = listOf(": [답변 필요]", ": [직접 답변]")

    /** 질문 카드가 붙인 인용 머리(§9.2 · §10.3)로 시작하는가: `> 이름 #번호: [답변 필요] …`. */
    private fun quotesQuestion(text: String): Boolean {
        val head = text.takeWhile { it != '\r' && it != '\n' }
        return head.startsWith("> ") && QUESTION_QUOTES.any { head.indexOf(it, startIndex = 2) >= 0 }
    }
}
