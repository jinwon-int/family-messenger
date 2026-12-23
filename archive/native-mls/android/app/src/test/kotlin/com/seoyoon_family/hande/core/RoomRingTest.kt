// 방 앞의 둘레 표지 — 웹 `ringSeats` · `ringPoints`(`tests/room-board.test.mjs` · `list-round.test.mjs`), iOS `RoomRingTests` 와 같은 경우들.
// 웹과 다른 것 하나: 명단을 모르고 말한 사람으로 가늠하므로 「나 → 에이전트 → 나머지 사람」 순서다(iOS 와 같다).
package com.seoyoon_family.hande.core

import com.seoyoon_family.hande.core.RoomRing.Seat.AGENT
import com.seoyoon_family.hande.core.RoomRing.Seat.PERSON
import kotlin.math.PI
import kotlin.math.hypot
import kotlin.math.sin
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class RoomRingTest {
    private val me = "owner-android-27a879"
    private val agents = listOf("bot-gongmyoung", "seoseo-a1b2c3", "nosuk-a1b2c3", "yukson-a1b2c3", "daegyo-a1b2c3", "sogyo-a1b2c3")
    private val people = listOf("mom", "dad", "sis", "bro", "aunt").map { "$it-iphone-1a2b3c" }

    private fun seats(vararg senders: String) = RoomRing.seats(senders.toList(), me)

    @Test fun meComesFirstEvenWhenSilent() {
        assertEquals(listOf(PERSON), seats())
        assertEquals(listOf(PERSON), seats(me))
        assertEquals(listOf(PERSON, AGENT), seats(agents[0]), "내가 말하지 않았어도 내 자리는 있다")
        assertEquals(listOf(PERSON, PERSON), seats(people[0]))
    }

    @Test fun oneSeatPerPersonNotPerDevice() {
        assertEquals(listOf(PERSON, AGENT), seats(agents[0], me, "owner-pc"), "내 PC 와 폰은 한 자리")
        assertEquals(listOf(PERSON, PERSON), seats(people[0], "mom-android-7a8b9c", me), "가족의 기기 둘도 한 자리")
        assertEquals(listOf(PERSON, AGENT), seats("bot-gongmyoung", "gongmyoung-a1b2c3"), "옛 봇 기기와 새 봇 기기는 같은 에이전트")
    }

    @Test fun atMostFiveAndNeitherKindVanishes() {
        assertEquals(List(5) { PERSON }, seats(me, *people.toTypedArray()))
        assertEquals(listOf(PERSON, AGENT, AGENT, AGENT, AGENT), seats(me, *agents.toTypedArray()))
        assertEquals(
            listOf(PERSON, AGENT, AGENT, AGENT, PERSON), seats(me, *agents.toTypedArray(), people[0]),
            "다른 사람이 있는 방이 나와 에이전트만 있는 방으로 보이지 않는다",
        )
        assertEquals(listOf(PERSON, AGENT, PERSON, PERSON, PERSON), seats(me, *people.toTypedArray(), agents[0]))
    }

    @Test fun pointsSitAtEvenStepsFromTheBottom() {
        fun near(want: Double, got: Double, why: String) = assertEquals(want, got, 0.001, why)
        assertTrue(RoomRing.points(0).isEmpty())
        for (count in 1..RoomRing.MAX_SEATS) {
            val points = RoomRing.points(count)
            assertEquals(count, points.size)
            near(22.0, points[0].x, "첫 자리(나)는 맨 아래")
            near(36.0, points[0].y, "첫 자리(나)는 맨 아래")
            for ((i, point) in points.withIndex()) {
                near(14.0, hypot(point.x - 22, point.y - 22), "둘레 위")
                val next = points[(i + 1) % count]
                near(if (count == 1) 0.0 else 28 * sin(PI / count), hypot(point.x - next.x, point.y - next.y), "${count}명: 같은 간격")
            }
        }
        near(8.0, RoomRing.points(2)[1].y, "둘이면 마주 앉는다")
        val four = RoomRing.points(4)
        assertTrue(four[1].x < 22 && four[3].x > 22, "둘째 자리는 왼쪽, 넷째 자리는 오른쪽")
        near(178.0, RoomRing.points(1, center = 100.0, radius = 78.0)[0].y, "빈 목록의 큰 둘레")
    }
}
