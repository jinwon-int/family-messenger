// 말풍선 시각 · 날짜 구분선 규칙(#1128) — iOS `FamilyMLSCore/Agent/TimelineStamps.swift`(#405) 이식. 기준 시각은 `MessageUi.receivedAtMs`
// (동기화한 글 = 릴레이 기록 시각(#1110), 내 글 = 보낸 순간).
//   · 시각: 같은 기기가 같은 분 안에 연달아 보낸 묶음의 **마지막** 글에만(메신저 관례 — 줄마다 찍으면 시끄럽다).
//   · 날짜 구분선: 첫 글, 그리고 앞 글과 달력 날짜가 바뀌는 글 위에.
//   · Android 만의 경우(iOS 는 시각이 늘 있다): 시각을 모르는 글(null)은 시각도 구분선도 없고, 어느 묶음에도 들지 않는다.
//     구분선은 시각을 아는 마지막 글의 날짜와 비교한다 — 모르는 글을 사이에 두고 같은 날짜 구분선이 두 번 나오지 않게.
// android.* 없이 JVM 에서 돈다(TimelineStampsTest).
package com.seoyoon_family.hande.core

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit

object TimelineStamps {
    /** [showTime] = 이 글 옆에 시각을 보인다. [day] = 이 글 위에 날짜 구분선을 둔다(그 날짜), null = 같은 날 이어짐. */
    data class Stamp(val showTime: Boolean, val day: LocalDate?)

    private val NONE = Stamp(showTime = false, day = null)

    /** [rows] = 화면 순서(오래된 것부터)의 글. 결과는 [rows] 와 같은 순서 · 같은 개수. 날짜와 분은 [zone] 의 달력으로 가른다. */
    fun compute(rows: List<MessageUi>, zone: ZoneId): List<Stamp> {
        val out = ArrayList<Stamp>(rows.size)
        var lastDay: LocalDate? = null
        for ((i, m) in rows.withIndex()) {
            val t = m.receivedAtMs
            if (t == null) {
                out += NONE
                continue
            }
            val day = localDay(t, zone)
            val next = rows.getOrNull(i + 1)
            out += Stamp(showTime = next == null || !sameGroup(m, next, zone), day = day.takeIf { it != lastDay })
            lastDay = day
        }
        return out
    }

    /** 같은 기기 · 같은 분(달력 기준) — 한 묶음. 어느 쪽이든 시각을 모르면 묶지 않는다. */
    fun sameGroup(a: MessageUi, b: MessageUi, zone: ZoneId): Boolean {
        val ta = a.receivedAtMs ?: return false
        val tb = b.receivedAtMs ?: return false
        return a.sender == b.sender && minuteOf(ta, zone) == minuteOf(tb, zone)
    }

    /** epoch 밀리초의 [zone] 달력 날짜. */
    fun localDay(ms: Long, zone: ZoneId): LocalDate = Instant.ofEpochMilli(ms).atZone(zone).toLocalDate()

    private fun minuteOf(ms: Long, zone: ZoneId) = Instant.ofEpochMilli(ms).atZone(zone).toLocalDateTime().truncatedTo(ChronoUnit.MINUTES)
}
