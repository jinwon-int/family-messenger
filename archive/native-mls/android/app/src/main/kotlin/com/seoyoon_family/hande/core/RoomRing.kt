// 방 앞의 둘레 표지(「A 둘레」): 불을 둘러앉은 모양으로 「누가 있는 방인가」를 보인다. 여기는 자리만 정하고 그리기는 화면(`ui/RoomRingMark.kt`)이 한다.
// 웹 `strings.js` ringSeats · `icons.js` ringPoints, iOS Core `RoomRing.swift` 와 같은 규칙. 웹은 MLS 명단을 보지만 Android 화면 모델에는 명단이 없어
// 말한 사람으로 가늠한다(iOS 목록과 같다). android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

object RoomRing {
    enum class Seat { PERSON, AGENT }

    data class Point(val x: Double, val y: Double)

    /** 둘레에 찍는 점의 최대 수. */
    const val MAX_SEATS = 5

    /** 나 → 에이전트 → 나머지 사람. 나는 말하지 않았어도 늘 있다. [senders] = 이 방에서 글을 쓴 기기, [myDevice] = 이 기기. */
    fun seats(senders: List<String>, myDevice: String): List<Seat> {
        val me = AgentActors.actorOf(myDevice)
        val (agents, people) = senders.filter { it.isNotEmpty() && AgentActors.actorOf(it) != me }
            .distinctBy(RoomBoard::participantOf).partition(AgentActors::isAgentDevice)
        return seats(agents.size, people.size)
    }

    /**
     * 나를 뺀 에이전트 · 사람 수 → 자리. 다섯에서 잘릴 때 사람이나 에이전트가 통째로 빠지면 마지막 자리를 그쪽에 준다(다른 사람이 있는 방이
     * 나와 에이전트만 있는 방으로 보이지 않게).
     */
    private fun seats(agents: Int, people: Int): List<Seat> {
        val others = List(agents) { Seat.AGENT } + List(people) { Seat.PERSON }
        val shown = others.take(MAX_SEATS - 1)
        val missing = others.firstOrNull { it !in shown }
        return listOf(Seat.PERSON) + if (missing == null) shown else shown.dropLast(1) + missing
    }

    /** 둘레에 [count] 명이 같은 간격으로 앉는 자리(기본은 44 격자). 첫 자리(나)는 늘 맨 아래고, 거기서 왼쪽 · 위 · 오른쪽으로 돈다. */
    fun points(count: Int, center: Double = 22.0, radius: Double = 14.0): List<Point> = List(count) { i ->
        val angle = PI / 2 + i * 2 * PI / count
        Point(center + radius * cos(angle), center + radius * sin(angle))
    }
}
