// agent-choices(#620 · v2 #671): 에이전트가 명시한 번호 선택지 판정 — 규격 `archive/native-mls/AGENT-CHOICES-V1.md` 그대로(웹·iOS 와 같은 공유 벡터
// `tests/fixtures/agent-choices-vectors.json`). 숫자는 ASCII 0-9 만, 공백(\s)은 스페이스·탭·줄바꿈만 — 플랫폼 정규식 차이를 없애려고 문자 묶음을 직접 쓴다.
// android.* 없이 JVM 에서 돈다. 상태(open/answered/dismissed/closed)는 타임라인에서 계산하고 저장하지 않는다.
// v2(#671, 같은 규격 §5): 에이전트가 `[답변 필요]` 머리줄로 명시한 블록을 카드로 만든다.
// §6(#671 PR D): 명시 블록만 카드가 된다 — 머리줄 없는 끝 목록을 단서어로 추측하던 v1 판정은 없앴다.
// §9(#1009): 질문은 답할 때까지 열려 있다 — 뒤에 에이전트의 일반 글·내 다른 말이 와도 닫히지 않고, 「답변 안 함」으로 닫는다.
// 시작 시점(2026-12-10 00:00 KST) 전에 받은 글은 옛 §2(뒤에 글이 없을 때만 open)를 그대로 쓴다.
// §10(#1039): §10 시작 시점(2026-12-13 00:00 KST) 이후의 에이전트 질문·알림 봇 질문은 방 전체를 한 번 훑어 정한다(`AgentChoicesMulti` — 여러 질문 열림 ·
// 번호로 답 묶기). 이 파일의 §9 판정은 그 전의 에이전트 질문에만 쓴다. `cards`·`roomAnswer`·`roomAsk`·`openTurn` 은 둘을 합친 답이다.
package com.seoyoon_family.hande.core

import java.util.Locale

/** 선택지 하나: 번호(1..k) + 라벨(`**`·`__`·`` ` `` 지움, 연속 공백 한 칸, 양끝 공백 제거). */
data class AgentChoiceItem(val number: Int, val label: String)

/**
 * 판정 결과: 항목(번호 1..k 연속 — 명시 블록 1~9개) + 권장 번호(없으면 null).
 * §5: `mode`(머리줄의 `하나만`·`one` → ONE, 아니면 MANY)·`explicit`(명시 블록이면 true — `parse` 결과는 언제나 true, §6).
 * §1.7 `recommendedNumbers`: 권장 번호 모두(오름차순·중복 없음, 없으면 빈 목록) — 라벨이 `(권장)` 으로 **시작**하는
 * 모든 항목(접두 `N. (권장) …` 여럿 가능, #876). 주지 않으면 `recommended` 하나(또는 빈 목록) — 옛 생성자 호출 그대로.
 */
data class AgentChoices(
    val items: List<AgentChoiceItem>,
    val recommended: Int?,
    val mode: Mode = Mode.MANY,
    val explicit: Boolean = false,
    val recommendedNumbers: List<Int> = listOfNotNull(recommended),
) {
    /** 선택 모드(규격 §5.2). ONE 은 라디오 카드·한 개만 답(§5.1, #671 PR B), MANY 는 복수 선택(#624). */
    enum class Mode { ONE, MANY }

    /** 번호의 라벨(없으면 null). */
    fun labelOf(number: Int): String? = items.firstOrNull { it.number == number }?.label

    /**
     * 선택지 카드의 상태(규격 §9.1 — 시작 시점 전의 글은 옛 §2). `closed`(새 질문이 대신함 · 옛 규칙의 「그 밖」)는 상태가 아니라
     * 카드 없음(null)이다 — [cardAt].
     */
    sealed class State {
        /** 아직 답하지 않았다 — 뒤에 에이전트의 일반 글·내 다른 글·남의 글·첨부가 와도 열려 있다. */
        object Open : State()
        /** 뒤의 내 글 가운데 처음 답 판정에 맞은 글이 고른 번호들(오름차순·중복 없음·비어 있지 않음, #624 복수 선택). */
        data class Answered(val numbers: List<Int>) : State()
        /** 뒤의 내 글이 「답변 안 함」(§9.2, [isDismiss]) — 답보다 먼저 왔다. */
        object Dismissed : State()
    }

    /**
     * 말풍선 아래 그릴 카드: 선택지 + 상태. `closed` 는 만들지 않는다(카드 없음).
     * `by` = 답 또는 「답변 안 함」으로 판정한 내 글의 타임라인 위치(웹 `choiceState` 의 `by`) — open 이면 null. 바로 다음 글이 아닐 수 있어
     * 「다른 기기에서 보냄」 꼬리말은 이 글의 보낸 기기로 정한다([sentElsewhere]).
     */
    data class Card(val choices: AgentChoices, val state: State, val by: Int? = null)

    /**
     * 방 목록 「답변 필요」(#870, 규격 §7 · §9.4 — 공유 벡터 `stickyRoomList`, 웹 `roomAnswerNeeded` 와 같은 답).
     * 대표 항목 = 첫 권장 번호(`recommendedNumbers`), 없으면 1번. 라벨은 §1.6 정리본 그대로(「(권장)」 접두 포함).
     */
    data class RoomAnswer(val mode: Mode, val count: Int, val number: Int, val label: String)

    /**
     * 방의 열린 「내 차례」 하나(리디자인 4차 1b · #954 조각 ④, 웹 `openTurn`) — 카드·도크가 함께 쓴다. `index` 는 그 **질문 글**의 타임라인 위치
     * (= 대화방 LazyColumn 의 항목 번호 — §9 부터 마지막 글이 아닐 수 있다), `seq` 는 그 글의 seq.
     */
    sealed class Turn {
        abstract val index: Int
        abstract val seq: Long

        /** 열린 선택 카드 — 요약은 방 목록 「답변 필요」(§7 `roomAnswer`)와 같다(대표 항목 = 첫 권장, 없으면 1번). */
        data class Choice(override val index: Int, override val seq: Long, val answer: RoomAnswer) : Turn()

        /** 직접 답변 줄(§7.1 · §9.3 `roomAsk`) — 첫 질문 한 줄. */
        data class Ask(override val index: Int, override val seq: Long, val ask: String) : Turn()

        /**
         * 열린 허락 요청(#1058 · #954 4번, 웹 `openTurns` 의 `kind: 'approval'`) — 질문이 아니라 [AgentApproval.states] 의 open 이다.
         * `label` = 3줄 요청이면 `내용:` 줄, 아니면 머리줄 요약([AgentApproval.Request.label]). §10 질문이 아니다(`multi` = false).
         */
        data class Approval(override val index: Int, override val seq: Long, val number: Long, val label: String) : Turn()
    }

    companion object {
        // `.` 대신 줄 끝 문자를 뺀 묶음 — JVM `.`/`$` 의 줄 끝 규칙(마지막 \r 앞에서 `$` 일치 등)이 웹·iOS 와 달라지지 않게 matchEntire 로 쓴다.
        private val ITEM = Regex("^ {0,3}([0-9]{1,2})[.)][ \\t]+([^ \\t\\n\\r\\u2028\\u2029][^\\n\\r\\u2028\\u2029]*)$")
        /** 권장 접두(§1.7, #876): §1.6 으로 정리한 라벨이 이 글자로 **시작**할 때만 권장이다. */
        internal const val RECOMMENDED_PREFIX = "(권장)"
        private val SPACES = Regex("[ \\t]+")

        private fun spaceChar(c: Char) = c == ' ' || c == '\t'
        internal fun blankLine(line: String) = line.all { spaceChar(it) }
        private fun indentedLine(line: String) = line.startsWith("\t") || line.startsWith("  ")

        internal fun cleanLabel(raw: String): String =
            raw.replace("**", "").replace("__", "").replace("`", "").replace(SPACES, " ").trim { it == ' ' || it == '\t' }

        private const val MAX_ITEMS = 9
        private val HEADERS = listOf("[답변 필요]", "[answer needed]") // 영문은 소문자로 비교

        internal fun isFenceLine(line: String) = line.trimStart { it == ' ' || it == '\t' }.startsWith("```")
        private fun asciiAlnum(c: Char) = c in 'a'..'z' || c in '0'..'9'

        /** 단어 `one`: 앞뒤가 ASCII 소문자·숫자가 아니다(이미 소문자로 바꾼 줄에서 본다 — JS `(^|[^a-z0-9])one([^a-z0-9]|$)`). */
        private fun hasWordOne(lower: String): Boolean {
            var at = lower.indexOf("one")
            while (at >= 0) {
                val before = at == 0 || !asciiAlnum(lower[at - 1])
                val after = at + 3 >= lower.length || !asciiAlnum(lower[at + 3])
                if (before && after) return true
                at = lower.indexOf("one", at + 1)
            }
            return false
        }

        /** 규격 §5.1·§5.2: v2 머리줄이면 모드, 아니면 null. */
        private fun headerMode(line: String): Mode? {
            val clean = line.replace("**", "").replace("__", "").replace("`", "")
            val lower = clean.lowercase(Locale.ROOT)
            if (HEADERS.none { it in lower }) return null
            return if ("하나만" in clean || hasWordOne(lower)) Mode.ONE else Mode.MANY
        }

        /**
         * 권장 번호 모두(규격 §1.7, #876): 라벨이 `(권장)` 으로 **시작**하는 항목 — 오름차순·중복 없음, 없으면 빈 목록.
         * 접두 `N. (권장) …` 만 권장이다. 라벨 중간·끝의 `권장`(「권장하지 않음」·「비권장」·옛 접미 `… (권장)`)과 본문의 `권장 N번` 은
         * 보지 않는다 — 알약은 언제나 라벨 앞의 `(권장)` 과 같이 다닌다.
         */
        private fun recommendedNumbersOf(items: List<AgentChoiceItem>): List<Int> =
            // items 는 1..k 오름차순이라 거르기만 하면 오름차순·중복 없음이다.
            items.filter { it.label.startsWith(RECOMMENDED_PREFIX) }.map { it.number }

        /** 권장 번호(규격 §1.7): 권장 번호 모두의 첫 번호, 없으면 null(옛 필드 — 하위 호환). */
        private fun recommendedOf(items: List<AgentChoiceItem>): Int? = recommendedNumbersOf(items).firstOrNull()

        /**
         * v2 명시 블록 하나(판정 중). `mode` 가 null 이면 머리줄이 없는 블록. 줄의 자리는 화면이 쓴다([AgentQuestionCard]):
         * `header` = 머리줄의 줄 번호, `end` = 블록 다음 줄의 번호, `more` = 번호 → 그 항목 아래에 들여쓴 줄(라벨에는 들지 않는다).
         */
        internal class ExplicitBlock(val items: MutableList<AgentChoiceItem>, val mode: Mode?, val header: Int) {
            var invalid = false
            var end = 0
            val more = mutableMapOf<Int, MutableList<String>>()
        }

        /**
         * 규격 §5: `[답변 필요]` 머리줄이 붙은 블록 — 위치·뒤 줄 수·단서어는 보지 않는다.
         * 머리줄 = 펜스 밖, 블록 첫 항목 바로 위의 비어 있지 않은 줄. 마지막 유효 명시 블록(항목 1~9)이 결과.
         * 닫힌 블록은 뒤의 번호 줄로 무효가 되지 않는다(무효는 열린 블록만).
         */
        internal fun explicitBlock(lines: List<String>): ExplicitBlock? {
            var found: ExplicitBlock? = null
            var block: ExplicitBlock? = null // 열린 블록(닫히면 null)
            var prev = -1 // 바로 앞의 비어 있지 않은 줄의 번호
            var prevFenced = false // 그 줄이 펜스 줄·펜스 안 줄인가
            var fenced = false
            fun finish() {
                val b = block
                if (b != null && !b.invalid && b.mode != null && b.items.size <= MAX_ITEMS) found = b
                block = null
            }
            for ((at, line) in lines.withIndex()) {
                if (isFenceLine(line)) {
                    fenced = !fenced
                    finish(); prev = at; prevFenced = true
                    continue
                }
                if (fenced) {
                    finish()
                    if (!blankLine(line)) { prev = at; prevFenced = true }
                    continue
                }
                val item = ITEM.matchEntire(line)
                if (item != null) {
                    val number = item.groupValues[1].toInt()
                    val label = cleanLabel(item.groupValues[2])
                    val current = block
                    when {
                        number == 1 -> {
                            finish()
                            block = ExplicitBlock(
                                mutableListOf(AgentChoiceItem(1, label)),
                                mode = if (prev >= 0 && !prevFenced) headerMode(lines[prev]) else null,
                                header = prev,
                            )
                        }
                        current != null && number == current.items.last().number + 1 -> { current.items += AgentChoiceItem(number, label) }
                        current != null -> { current.invalid = true; finish() }
                    }
                    block?.end = at + 1
                    prev = at; prevFenced = false
                    continue
                }
                if (blankLine(line)) continue
                val open = block
                if (open != null && indentedLine(line)) { // 이어지는 줄(라벨엔 넣지 않는다)
                    open.more.getOrPut(open.items.last().number) { mutableListOf() } += line
                    open.end = at + 1
                    continue
                }
                finish(); prev = at; prevFenced = false
            }
            finish()
            return found
        }

        /**
         * 규격 §5·§6: 에이전트 텍스트 본문 → 선택지(아니면 null). `[답변 필요]` 머리줄로 명시한 블록만 카드가 된다 —
         * 머리줄 없는 번호 목록은 끝에 있어도 null(§6, #671 PR D — v1 단서어 추측은 쓰지 않는다).
         */
        fun parse(text: String): AgentChoices? {
            val block = explicitBlock(splitLines(text)) ?: return null
            val items = block.items.toList()
            return AgentChoices(
                items, recommendedOf(items), block.mode ?: Mode.MANY, explicit = true,
                recommendedNumbers = recommendedNumbersOf(items),
            )
        }

        internal fun splitLines(text: String): List<String> = text.replace("\r\n", "\n").split("\n")

        /** §1 항목 줄(`N. …`)이면 정리한 라벨(§1.6), 아니면 null. */
        internal fun itemLabel(line: String): String? = ITEM.matchEntire(line)?.let { cleanLabel(it.groupValues[2]) }

        private fun trimChar(c: Char) = c == ' ' || c == '\t' || c == '\n' || c == '\r'
        private fun digit(c: Char) = c in '0'..'9'
        private const val SEPARATORS = ",，、/+→" // 한 글자 구분자(`->` 는 따로 본다)

        /**
         * 규격 §2 「답 판정」(#624): 먼저 A. 번호 나열(`1` · `1, 3` …), 아니면 B. 줄 형식(`1. 라벨` 줄들 — compose 결과).
         * 번호가 모두 1..count 이면 오름차순·중복 없는 목록, 아니면 null.
         */
        fun reply(text: String, count: Int): List<Int>? = replyNumbers(text, count) ?: replyLines(text, count)

        /**
         * 답 판정 A: 정규식 대신 차례로 읽는다. 번호(ASCII 1~2자, 뒤에 [공백+]`번` 이 있으면 소비) 와
         * 구분자(공백 + `,` `，` `、` `/` `+` `→` `->` 중 하나(선택) + 공백 — 한 글자 이상, 글 끝이 아니어야 함)가 번갈아 온다.
         */
        private fun replyNumbers(text: String, count: Int): List<Int>? {
            var t = text.trim { trimChar(it) }
            if (t.endsWith('.')) t = t.dropLast(1).trimEnd { trimChar(it) }
            if (t.isEmpty()) return null
            val n = t.length
            val picked = sortedSetOf<Int>()
            var i = 0
            while (true) {
                // 번호: ASCII 숫자 1~2자(3자 이상이면 null).
                val start = i
                while (i < n && digit(t[i])) i++
                if (i - start !in 1..2) return null
                val number = t.substring(start, i).toInt()
                if (number !in 1..count) return null
                picked += number
                // 뒤에 (스페이스·탭 +) `번` 이 있을 때만 거기까지 소비 — 없으면 공백은 구분자 몫.
                var j = i
                while (j < n && spaceChar(t[j])) j++
                if (j < n && t[j] == '번') i = j + 1
                if (i == n) break
                // 구분자: 공백 → (한 글자 구분자 또는 `->`) → 공백. 한 글자도 못 먹었거나 뒤가 글 끝이면 null.
                val sepStart = i
                while (i < n && spaceChar(t[i])) i++
                if (i < n && t[i] in SEPARATORS) i++
                else if (t.startsWith("->", i)) i += 2
                while (i < n && spaceChar(t[i])) i++
                if (i == sepStart || i == n) return null
            }
            return picked.toList()
        }

        /**
         * 답 판정 B: 공백뿐인 줄(스페이스·탭·\r)을 버린 뒤 남은 **모든** 줄이 §1 항목 줄(`ITEM`)이어야 한다. 라벨 글은 비교하지 않는다.
         */
        private fun replyLines(text: String, count: Int): List<Int>? {
            val lines = text.replace("\r\n", "\n").split("\n").filterNot { line -> line.all { spaceChar(it) || it == '\r' } }
            if (lines.isEmpty()) return null
            val picked = sortedSetOf<Int>()
            for (line in lines) {
                val number = ITEM.matchEntire(line)?.groupValues?.get(1)?.toInt() ?: return null
                if (number !in 1..count) return null
                picked += number
            }
            return picked.toList()
        }

        /**
         * 규격 §5.1 「고르기」(#671 PR B): 고른 번호 + 행 하나 탭 → 새 선택(오름차순·중복 없음).
         * MANY: 그 번호를 켜고 끈다(#624). ONE: 그 번호 하나로 바꾼다 — 이미 그것만 골랐으면 비운다(남은 복수 선택 기억도 버린다).
         */
        fun toggle(selected: List<Int>, number: Int, mode: Mode): List<Int> {
            val current = selected.toSortedSet()
            if (mode == Mode.ONE) return if (current.size == 1 && current.first() == number) emptyList() else listOf(number)
            if (!current.remove(number)) current += number
            return current.toList()
        }

        /**
         * 규격 §2 「답 판정」 + §5.1: 내 답 → 고른 번호. ONE 선택지에 번호가 둘 이상이면 답이 아니다(null — §9 에서는 카드가 열린 채 남고,
         * 시작 시점 전의 글은 closed).
         */
        fun answer(choices: AgentChoices, text: String): List<Int>? {
            val numbers = reply(text, choices.items.size) ?: return null
            return if (choices.mode == Mode.ONE && numbers.size > 1) null else numbers
        }

        /** 라벨이 비었을 때 보낼 글에 쓰는 자리 글. */
        const val EMPTY_LABEL = "(내용 없음)"

        /**
         * 규격 §2 「보낼 글」: 고른 번호 → 오름차순·중복 제거 후 줄마다 `N. 라벨`(§1.6 정리된 라벨, 비었으면 `(내용 없음)`)을 `\n` 으로 잇는다.
         * `labels[i]` 는 번호 `i + 1` 의 라벨(보통 `choices.items.map { it.label }`). 결과는 답 판정 B 로 같은 집합이 된다(왕복).
         */
        fun compose(numbers: Collection<Int>, labels: List<String>): String =
            numbers.toSortedSet().joinToString("\n") { n ->
                val label = labels.getOrNull(n - 1)?.let { cleanLabel(it) }.orEmpty()
                "$n. " + label.ifEmpty { EMPTY_LABEL }
            }

        /**
         * 에이전트 또는 알림 전용 서비스 봇(§6.1 — 플릿 알림 ok/hold)이 보낸 텍스트 글인가(내 글·첨부·사람 글은 선택지를 판정하지 않는다).
         * 카드는 명시 블록만이라(§6) 블록을 쓰지 않는 다른 서비스 봇에는 영향이 없다.
         */
        fun isAgentText(m: MessageUi): Boolean =
            !m.mine && !m.attachment && (AgentActors.isAgentDevice(m.sender) || AgentActors.isServiceDevice(m.sender))

        // ---- §9 답할 때까지 열림 · 「답변 안 함」(#1009) — 공유 벡터 `dismiss`·`stickyState`·`stickyRoomList`·`stickyRoomListAsk` ----

        /**
         * §9.5 시작 시점(공유 벡터 `stickySince`): 질문 글의 시각이 이 값 이상이면 §9, 그 전이면 옛 §2(바로 다음 글만 본다).
         * 2026-12-10 00:00 KST, epoch 밀리초 — [MessageUi.receivedAtMs](글 시각 — 동기화한 글은 릴레이 기록 시각, #1110) 와 같은 단위.
         */
        const val STICKY_SINCE_MS = 1_796_828_400_000L

        /** 「답변 안 함」 한 줄(§9.2). 손으로 친 이 글도 같은 판정이다. 버튼은 앞에 질문 인용 줄을 붙여 보낸다([composeDismiss]). */
        const val DISMISS_TEXT = "답변 안 함"

        /**
         * [답변 안 함] 버튼이 보내는 글 — 선택 카드(§9.2 「보낼 글」, 공유 벡터 `dismissCompose` — 웹 `composeDismiss` 와 같은 글):
         * `> [답변 필요] 하나만 선택 · 3개` + 줄바꿈 + `답변 안 함`(MANY 는 「여러 개 선택」). 어느 질문을 닫는지 글만으로 알게 한다 —
         * 인용 없이 나가면 에이전트가 지금 하던 일에 대한 말로 읽었다. 선택지 **라벨은 싣지 않는다**: 승인 문구가 든 항목이 내 글에 실리면
         * 그 항목을 고른 것으로 읽힐 수 있다. 방에 열린 질문은 가장 최근 하나뿐이라(§9.1) 종류·개수만으로 그 질문을 가리킨다.
         */
        fun composeDismiss(mode: Mode, count: Int): String =
            "> [답변 필요] ${if (mode == Mode.MANY) "여러 개 선택" else "하나만 선택"} · ${count}개\n$DISMISS_TEXT"

        private val DISMISS_ASK_SPACES = Regex("[ \\t\\r\\n]+")

        /**
         * [답변 안 함] 버튼이 보내는 글 — 직접 답변(§9.2): `> [직접 답변] <질문 한 줄>` + 줄바꿈 + `답변 안 함`.
         * 질문은 연속 공백(스페이스·탭·`\r`·`\n`)을 한 칸으로 줄이고 양끝 공백을 뗀 한 줄. 비면 `답변 안 함` 한 줄만.
         */
        fun composeDismissAsk(ask: String): String {
            val line = ask.replace(DISMISS_ASK_SPACES, " ").trim { it == ' ' }
            return if (line.isEmpty()) DISMISS_TEXT else "> [직접 답변] $line\n$DISMISS_TEXT"
        }

        /** 인용 줄(§9.2): 왼쪽 스페이스·탭 뒤 `>` 로 시작하는 줄. */
        internal fun quoteLine(line: String) = line.trimStart { spaceChar(it) }.startsWith(">")

        /**
         * 내 글이 「답변 안 함」인가(§9.2 — 공유 벡터 `dismiss`, 웹 `isDismissReply`): 먼저 글 **앞**의 인용 줄(`>` 로 시작)과 공백뿐인 줄을
         * 뗀다(버튼이 붙인 질문 인용). 남은 글의 양끝 스페이스·탭·`\r`·`\n` 을 지우고, 끝의 `.` 하나를 떼고, 스페이스·탭을 모두 지운 글이
         * `답변안함` 이거나 영문 소문자로 `noanswer` 일 때만. 인용 줄만 있는 글·줄바꿈이 든 글·말이 더 붙은 글·뒤에 인용이 붙은 글은 아니다.
         */
        fun isDismiss(text: String): Boolean {
            val lines = text.replace("\r\n", "\n").split("\n")
            var start = 0
            while (start < lines.size && (quoteLine(lines[start]) || blankLine(lines[start]))) start++
            var t = lines.subList(start, lines.size).joinToString("\n").trim { trimChar(it) }
            if (t.endsWith('.')) t = t.dropLast(1)
            t = t.filterNot { spaceChar(it) }
            return t == "답변안함" || t.lowercase(Locale.ROOT) == "noanswer"
        }

        /** 시각을 모르는 글(null)은 §9 로 본다 — 시각이 있고 시작 시점보다 앞설 때만 옛 규칙이다(§9.5). */
        internal fun isSticky(m: MessageUi): Boolean = m.receivedAtMs.let { it == null || it >= STICKY_SINCE_MS }

        /** 내 텍스트 글(첨부·복호화 실패 줄 제외) — 답·「답변 안 함」 판정 대상. */
        private fun isMyText(m: MessageUi): Boolean = m.mine && !m.attachment && !m.undecryptable

        private val ASK_SPACES = Regex("[ \\t\\n]+")

        /**
         * 본문의 첫 「직접 답변」 줄(§8) 한 줄, 없으면 null: 스킬 줄(#834)을 뗀 본문의 마크다운 블록 중 첫 `Ask` 의 글을 연속 공백(스페이스·탭·줄바꿈)
         * 한 칸으로 줄인다(웹 `askOf`).
         */
        internal fun askOf(text: String): String? {
            val ask = AgentMarkdown.parseBlocks(AgentSkills.split(text).body)
                .firstNotNullOfOrNull { it as? AgentMarkdown.Block.Ask } ?: return null
            return ask.text.replace(ASK_SPACES, " ").trim { it == ' ' }.ifEmpty { null }
        }

        /**
         * 훑기 전 값싼 거름(웹 `MAYBE_QUESTION` = `/답변|answer/i`): 머리줄 `[답변 필요]`·표시 `[직접 답변]`(영문 포함)에 반드시 드는 글자가
         * 본문에 없으면 줄 단위로 훑지 않는다 — 방 목록이 방마다 타임라인을 거슬러 훑으므로 보통 글은 여기서 끝난다.
         */
        private fun maybeQuestion(text: String): Boolean = text.contains("답변") || text.contains("answer", ignoreCase = true)

        /**
         * 「질문」(§9.1) = 에이전트·알림 전용 서비스 봇의 텍스트 글 가운데 선택 카드(§5) 또는 「직접 답변」 줄(§8)이 든 글. 새 질문은 앞 질문을 대신한다.
         * 내 글·사람 글·첨부·복호화 실패 줄은 `[답변 필요]` 블록이나 `[직접 답변]` 줄이 있어도 질문이 아니다.
         */
        internal fun isQuestion(m: MessageUi): Boolean =
            isAgentText(m) && !m.undecryptable && maybeQuestion(m.text) && (parse(m.text) != null || askOf(m.text) != null)

        /**
         * 옛 §2(시작 시점 전의 글, §9.5): 뒤에 글이 없으면 open, 바로 다음 글이 내 텍스트이고 답 판정(`answer` — ONE 에 번호 여럿이면 아님)이
         * 맞으면 answered, 그 밖은 closed(null). 2026-12-10 전의 Android 판정 그대로다.
         */
        private fun legacyCardAt(messages: List<MessageUi>, index: Int): Card? {
            val next = messages.getOrNull(index + 1)
            // 뒤에 남의 글·첨부가 있으면 무조건 closed — 선택지를 훑을 필요도 없다.
            if (next != null && !(next.mine && !next.attachment)) return null
            val choices = parse(messages[index].text) ?: return null
            if (next == null) return Card(choices, State.Open)
            val numbers = answer(choices, next.text) ?: return null
            return Card(choices, State.Answered(numbers), by = index + 1)
        }

        /**
         * 규격 §9.1(웹 `choiceState` — 공유 벡터 `stickyState`): `messages`(저장된 글, seq 순 — status 임시 줄·시스템 줄 없음)의 `index` 번째 글의 카드.
         * 에이전트·알림 봇의 텍스트가 아니거나 선택지가 없거나 `closed` 면 null(카드 없음).
         * 뒤의 글을 앞에서부터 차례로 보고 처음 맞는 줄에서 멈춘다: 새 질문 → closed(null) · 내 텍스트가 「답변 안 함」 → dismissed ·
         * 내 텍스트가 답 판정에 맞음 → answered · 그 밖(답이 아닌 내 글, 내 첨부, 에이전트·봇의 일반 글·첨부, 남의 글, 복호화 실패 줄)은 건너뛴다 ·
         * 끝까지 없으면 open. 답과 「답변 안 함」 가운데 먼저 온 것이 이긴다. 시작 시점 전의 글(§9.5)은 옛 §2([legacyCardAt]).
         * §10(#1039): §10 질문(`AgentChoicesMulti.inMulti` — 시작 시점 이후 에이전트 질문 · 알림 봇 질문)은 방 전체를 한 번 훑은 결과(공유 벡터
         * `multiState`)다 — superseded·closed 는 카드 없음(null). 여러 글이면 [cards] 가 훑기를 한 번만 한다.
         */
        fun cardAt(messages: List<MessageUi>, index: Int): Card? = cardAt(messages, index) { AgentChoicesMulti.simulate(messages) }

        /** [cardAt] 본체 — `multi` 는 §10 질문일 때만 부른다(방 전체 훑기 결과, [cards] 는 한 번 계산해 나눠 쓴다). */
        private fun cardAt(messages: List<MessageUi>, index: Int, multi: () -> Map<Int, AgentChoicesMulti.MultiResult>): Card? {
            val m = messages.getOrNull(index) ?: return null
            if (!isAgentText(m)) return null
            if (AgentChoicesMulti.inMulti(m)) {
                val choices = parse(m.text) ?: return null
                return AgentChoicesMulti.multiCard(choices, multi()[index])
            }
            if (!isSticky(m)) return legacyCardAt(messages, index)
            val choices = parse(m.text) ?: return null
            for (j in index + 1 until messages.size) {
                val e = messages[j]
                if (isQuestion(e)) return null // 새 질문이 대신한다
                if (!isMyText(e)) continue // 에이전트의 일반 글·남의 글·첨부는 닫지 않는다
                if (isDismiss(e.text)) return Card(choices, State.Dismissed, by = j)
                // 내 다른 글(답이 아닌 글 — ONE 에 번호 여럿·범위 밖·서술)도 닫지 않는다.
                answer(choices, e.text)?.let { return Card(choices, State.Answered(it), by = j) }
            }
            return Card(choices, State.Open)
        }

        /**
         * 「직접 답변」 질문 `messages[index]` 가 아직 열려 있는가(§9.3): 새 질문이 오거나 내 글(텍스트·첨부 — 「답변 안 함」 포함)이 오면 닫힌다.
         * 에이전트의 일반 글·첨부, 남의 글, 복호화 실패 줄은 닫지 않는다. 시작 시점 전의 글은 옛 §7.1 — 뒤에 저장 글이 하나라도 있으면 닫힘.
         */
        private fun askOpen(messages: List<MessageUi>, index: Int): Boolean {
            if (!isSticky(messages[index])) return index == messages.lastIndex
            for (j in index + 1 until messages.size) {
                val e = messages[j]
                if (e.undecryptable) continue
                if (isQuestion(e) || e.mine) return false
            }
            return true
        }

        /**
         * 방의 가장 최근 질문 글의 위치(없으면 -1, 웹 `latestQuestion`). 열린 질문은 여기에만 생기므로 방당 많아야 하나다(§9.1).
         * 시작 시점 전의 글(§9.5)은 마지막 글일 때만 열릴 수 있다 — 질문이 아닌 옛 글을 만나면 그 앞은 더 훑지 않는다(옛 이력을 끝까지 거슬러 가지 않게).
         */
        internal fun latestQuestion(messages: List<MessageUi>): Int {
            for (i in messages.indices.reversed()) {
                val m = messages[i]
                if (isQuestion(m)) return i
                if (!isSticky(m)) return -1
            }
            return -1
        }

        /** 가장 최근 질문 `messages[at]` 의 카드가 `open` 이면 그 요약(§7 — [summary]). */
        internal fun answerAt(messages: List<MessageUi>, at: Int): RoomAnswer? {
            val card = cardAt(messages, at) ?: return null
            if (card.state != State.Open) return null
            return summary(card.choices)
        }

        /** §7 요약: 대표 항목 = 첫 권장 번호, 없으면 1번. 항목이 없으면 null. §10 열린 질문 목록(`AgentChoicesMulti.openTurns`)도 이 요약을 쓴다. */
        internal fun summary(choices: AgentChoices): RoomAnswer? {
            val first = choices.items.firstOrNull() ?: return null
            val number = choices.recommendedNumbers.firstOrNull() ?: first.number
            val item = choices.items.firstOrNull { it.number == number } ?: first
            return RoomAnswer(choices.mode, choices.items.size, item.number, item.label)
        }

        /** 가장 최근 질문 `messages[at]` 에 「직접 답변」 줄이 있고 열려 있으면(§9.3) 첫 질문 한 줄. */
        internal fun askAt(messages: List<MessageUi>, at: Int): String? {
            val ask = askOf(messages[at].text) ?: return null
            return if (askOpen(messages, at)) ask else null
        }

        /**
         * #870(규격 §7 · §9.4 — 공유 벡터 `stickyRoomList`, 웹 `roomAnswerNeeded` 와 같은 답): 방의 **가장 최근 질문** 글의 카드가 `open` 이면
         * 그 요약, 아니면 null. 열린 카드는 방당 최대 1개다. 오너가 답하거나(카드·손으로 친 번호) 「답변 안 함」을 보내거나 새 질문이 오면 null 이 된다 —
         * 에이전트의 일반 글·내 다른 말로는 사라지지 않는다.
         * §10(#1039 §10.6): 열린 질문이 여럿이면 **가장 오래된** 것(`AgentChoicesMulti.openTurns` 의 첫째)이 선택 카드일 때의 요약.
         */
        fun roomAnswer(messages: List<MessageUi>): RoomAnswer? =
            (AgentChoicesMulti.openTurns(messages).firstOrNull()?.turn as? Turn.Choice)?.answer

        /**
         * §7.1 · §9.3(#954 — 공유 벡터 `stickyRoomListAsk`, 웹 `roomAskNeeded` 와 같은 답): 방의 가장 최근 질문 글(에이전트 또는 알림 전용 서비스 봇의
         * 텍스트 — 내 글 아님)에 「직접 답변」 줄(§8)이 있고 아직 열려 있으면 첫 질문 한 줄, 아니면 null. 내 글(텍스트·첨부 — 「답변 안 함」 포함)이
         * 오거나 새 질문이 오면 null 이 된다. 열린 카드(`roomAnswer`)가 먼저다 — 호출 쪽이 카드가 없을 때만 본다.
         * §10(#1039): 가장 오래된 열린 차례가 직접 답변이면 그 질문. §9 질문은 같은 글의 카드와 따로 본다(카드가 먼저인 것은 호출 쪽 순서) —
         * §10 질문은 카드가 있는 글이면 카드 질문 하나다(웹 `roomAskNeeded` · iOS `roomAsk` 와 같다).
         */
        fun roomAsk(messages: List<MessageUi>): String? {
            val first = AgentChoicesMulti.openTurns(messages).firstOrNull() ?: return null
            (first.turn as? Turn.Ask)?.let { return it.ask }
            // §7.2(#1058): 가장 오래된 차례가 허락 요청이면 직접 답변이 아니다(웹 `roomAskNeeded` — 그 글에 `ask` 가 없다).
            if (first.multi || first.turn is Turn.Approval) return null
            val at = latestQuestion(messages)
            return if (at < 0) null else askAt(messages, at)
        }

        /**
         * 4차 1b(#954 ④, 웹 `openTurn` 과 같은 답): 방의 열린 「내 차례」 하나 — 새 판정은 없다. 열린 카드(§7 [roomAnswer])가 먼저,
         * 없으면 직접 답변(§7.1 [roomAsk]). 둘 다 가장 최근 질문 글에만 생기므로 방당 많아야 하나다(§9.1). 없으면 null.
         * `index`·`seq` 는 그 질문 글의 것이다 — 마지막 글이 아닐 수 있다(§9.4, 도크의 「질문으로 가기」가 그 말풍선으로 간다).
         * §10(#1039 §10.6): 열린 차례가 여럿이면 가장 오래된 것. 목록 전체는 `AgentChoicesMulti.openTurns`.
         */
        fun openTurn(messages: List<MessageUi>): Turn? = AgentChoicesMulti.openTurns(messages).firstOrNull()?.turn

        /** §9 판정(시작 시점 전 질문): 방의 가장 최근 질문 하나의 열린 차례 — 카드가 먼저, 없으면 직접 답변. `AgentChoicesMulti.openTurns` 가 쓴다. */
        internal fun legacyTurn(messages: List<MessageUi>, at: Int): Turn? {
            val seq = messages[at].seq
            answerAt(messages, at)?.let { return Turn.Choice(at, seq, it) }
            val ask = askAt(messages, at) ?: return null
            return Turn.Ask(at, seq, ask)
        }

        /**
         * 4차 1b(#954 ④, 웹 `sentElsewhere`): 답 또는 「답변 안 함」으로 판정한 글(`messages[by]` — [Card.by])을 이 기기(`myDevice`)가 아닌 곳에서
         * 보냈는가 — 접힌 줄의 「다른 기기에서 보냄」 꼬리말. #1009: 답은 바로 다음 글이 아닐 수 있어 질문 다음 글이 아니라 그 글을 본다.
         * `by` 가 없거나 이 기기 ID 를 모르면 false.
         */
        fun sentElsewhere(messages: List<MessageUi>, by: Int?, myDevice: String?): Boolean {
            val sent = by?.let { messages.getOrNull(it) } ?: return false
            return sent.sender.isNotEmpty() && !myDevice.isNullOrEmpty() && sent.sender != myDevice
        }

        /** 타임라인 전체 → 글마다 카드(없거나 closed·superseded 면 null). 결과 크기 = `messages.size`. §10 훑기는 한 번만 한다. */
        fun cards(messages: List<MessageUi>): List<Card?> {
            val multi by lazy { AgentChoicesMulti.simulate(messages) }
            return messages.indices.map { index -> cardAt(messages, index) { multi } }
        }
    }
}
