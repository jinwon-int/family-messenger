// 이어 쓴 글(「A 둘레」, #1174): 같은 사람이 10분 안에 이어 쓴 글은 붙여 놓고 이름을 되풀이하지 않는다. 웹 `ui.js followsUp` · iOS `MessageRuns` 와 같은 답이다.
// 어느 글을 잇는지만 정한다 — 줄은 그대로 글마다 하나라, 화면이 글 번호로 찾아가는 것(답장 인용 · 알림 번호 이동)과 어긋나지 않는다.
// android.* 없이 JVM 에서 돈다(MessageRunsTest).
package com.seoyoon_family.hande.core

import java.time.ZoneId

object MessageRuns {
    const val MAX_GAP_MS = 10 * 60 * 1000L

    /**
     * 화면에 놓이는 글 하나. [sender] = 화면에 보이는 이름(같은 사람의 폰과 노트북도 한 묶음이다). [at] = 보낸 시각, 모르면 null.
     * [card] = 보고서 · 알림 · 답을 기다리는 질문처럼 제 머리를 가진 것 — 앞뒤와 잇지 않는다.
     * [ends] = 앞 글에는 이어지지만 다음 글은 이어지지 않는 글: 아래에 줄이 하나 더 붙는다(보내지 못한 글의 단추, 답한 질문의 고른 답).
     */
    data class Row(val at: Long?, val mine: Boolean, val sender: String, val card: Boolean = false, val ends: Boolean = false)

    /** 앞 글에 이어 쓴 글의 번호([rows] 의 자리). [rows] = 화면 순서(오래된 것부터). 날짜는 [zone] 의 달력으로 가른다. */
    fun followUps(rows: List<Row>, zone: ZoneId): Set<Int> {
        val out = HashSet<Int>()
        var previous: Row? = null
        rows.forEachIndexed { i, row ->
            val before = previous
            if (before != null && !row.card && continues(before, row, zone)) out += i
            previous = row.takeUnless { it.card || it.ends }
        }
        return out
    }

    /** 시각을 모르는 글은 잇지 않는다. 날짜가 바뀌면 사이에 날짜 줄이 들어가므로 역시 잇지 않는다. */
    private fun continues(before: Row, row: Row, zone: ZoneId): Boolean {
        val a = before.at ?: return false
        val b = row.at ?: return false
        if (b - a !in 0..MAX_GAP_MS || TimelineStamps.localDay(a, zone) != TimelineStamps.localDay(b, zone)) return false
        return row.mine == before.mine && (row.mine || row.sender == before.sender)
    }
}
