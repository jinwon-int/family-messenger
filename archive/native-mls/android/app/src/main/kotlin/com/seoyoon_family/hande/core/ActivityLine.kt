// 활동 줄(리디자인 4차 1a · #954 조각 ⑤⑥) — 웹 `status-v1.js` 의 `activityOf`·`activityLineOf` 와 `ui.js` `activityRows` 를 옮긴 순수 판정.
// status 한 줄 → 「생각하는 중」·「작업 중」·「대기 중」 + 내용, 타임라인 맨 아래 보낸이마다 한 줄. android.* 없이 JVM 에서 돈다(ActivityLineTest).
package com.seoyoon_family.hande.core

object ActivityLine {
    /** 사람 입력 중 · 에이전트 생각하는 중(도구 줄 없는 Working) · 작업 중(도구 줄) · 대기 중(결과 대기). */
    enum class Kind { TYPING, THINKING, WORKING, WAITING }

    data class Parsed(val kind: Kind, val detail: String)

    /**
     * 방 목록 상태 열(⑤, 웹 `activityOf`): status 한 줄 → WORKING·WAITING + 내용.
     *   `⏳ Working — 10s | Bash: ls` → WORKING `Bash: ls` · `⏳ Working — 10s`·`⏳ Waiting for progress — 30s` → WORKING ""
     *   `⏳ Waiting for results · PR #963 CI`·`⏳ 대기 중 · PR #870 CI` → WAITING `PR #963 CI`
     *   `⏳ Running detached · job-a …`·`⏳ Running in background · task …` → WAITING `job-a …`
     * 턴이 끝난 뒤의 대기 글은 대기 한 건당 한 줄이고 방금 끝난 대기의 결과 줄(`✅ …`)이 앞에 올 수 있어 줄 단위로 본다(#996):
     * 턴 줄(`Working`·`Waiting for progress`)이 하나라도 있으면 WORKING, 없고 대기 줄이 있으면 WAITING(내용은 그 첫 대기 줄).
     * null·빈 글(⏳·공백뿐) → null. 그 밖의 모르는 모양은 WORKING(내용 없음).
     */
    fun of(text: String?): Parsed? {
        if (text == null) return null
        val line = fold(text)
        if (line.isEmpty()) return null
        val lines = text.split('\n', '\r').map(::fold).filter { it.isNotEmpty() }
        if (lines.none { l -> TURN_PREFIXES.any { l.startsWith(it, ignoreCase = true) } }) {
            val wait = lines.firstOrNull { l -> WAIT_PREFIXES.any { l.startsWith(it, ignoreCase = true) } }
            if (wait != null) {
                val i = wait.indexOf(" · ")
                return Parsed(Kind.WAITING, if (i < 0) "" else wait.substring(i + 3).trim())
            }
        }
        val bar = line.lastIndexOf(" | ")
        return Parsed(Kind.WORKING, if (bar < 0) "" else line.substring(bar + 3).trim())
    }

    /** 활동 줄(⑥, 웹 `activityLineOf`): 도구 줄이 없는 Working(경과 시간뿐)·Waiting for progress 는 「생각하는 중」. */
    fun lineOf(text: String?): Parsed? {
        val a = of(text) ?: return null
        return if (a.kind == Kind.WORKING && a.detail.isEmpty()) Parsed(Kind.THINKING, "") else a
    }

    /** 입력 중인 사람(내 것이 아닌, 사람 단위 하나). 에이전트면 「생각하는 중」. */
    data class Typing(val sender: String, val name: String, val isAgent: Boolean)

    /**
     * 타임라인 맨 아래 한 줄. `kind` 가 null 이면 status 원문을 모르는 모양 — 상태 글자 없이 원문을 내용으로(웹과 같다).
     * `key` 는 보낸이 단위(`status:` · `typing:`) — 같은 자리에서 글만 바뀐다.
     */
    data class Line(val key: String, val sender: String, val name: String, val agent: Boolean, val kind: Kind?, val detail: String)

    /** 웹 `activityRows`: status 줄(받은 순서 — `AgentStatusBoard.visible` 은 seq 오름차순) 다음 입력 중, status 가 있는 보낸이의 입력 중은 뺀다. */
    fun lines(statuses: List<StatusUi>, typing: List<Typing> = emptyList()): List<Line> {
        val busy = statuses.mapTo(HashSet()) { it.sender }
        val status = statuses.map { st ->
            val parsed = lineOf(st.text)
            Line("status:${st.sender}", st.sender, AgentActors.displayName(st.sender), agent = true, kind = parsed?.kind, detail = parsed?.detail ?: st.text)
        }
        val typed = typing.filter { it.sender !in busy }.map { p ->
            Line("typing:${p.sender}", p.sender, p.name, agent = p.isAgent, kind = if (p.isAgent) Kind.THINKING else Kind.TYPING, detail = "")
        }
        return status + typed
    }

    /** 앞의 공백·⏳ 를 떼고 공백 묶음을 하나로 접는다(웹 `fold`). */
    private fun fold(s: String): String = s.trimStart { it.isWhitespace() || it == '⏳' }.replace(SPACES, " ").trim()

    /** 턴이 도는 중인 줄 · 턴이 끝나고 결과를 기다리는 줄(#996, 웹 `TURN_LINE`·`WAIT_LINE`). */
    private val TURN_PREFIXES = listOf("Working", "Waiting for progress")
    private val WAIT_PREFIXES = listOf("Waiting for results", "대기 중", "Running detached", "Running in background")

    private val SPACES = Regex("[ \\t\\r\\n]+")
}
