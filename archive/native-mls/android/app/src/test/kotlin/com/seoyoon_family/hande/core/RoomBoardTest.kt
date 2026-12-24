// 리디자인 4차 1a 목록 관제판(#954 조각 ⑤) — 웹 `tests/room-board.test.mjs` 와 같은 경우들: status 줄 나누기 · 상태 열 · 왼쪽 표지 · 「내 차례」 모음.
// android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.fail

class RoomBoardTest {
    @Test fun activityOfSplitsWorkingAndWaiting() {
        assertEquals(ActivityLine.Parsed(ActivityLine.Kind.WORKING, "Bash: ls"), ActivityLine.of("⏳ Working — 10s | Bash: ls"))
        assertEquals(ActivityLine.Parsed(ActivityLine.Kind.WORKING, ""), ActivityLine.of("⏳ Working — 5s"))
        assertEquals(ActivityLine.Parsed(ActivityLine.Kind.WORKING, ""), ActivityLine.of("⏳ Waiting for progress — 30s"))
        assertEquals(ActivityLine.Parsed(ActivityLine.Kind.WAITING, "PR #963 CI checks"), ActivityLine.of("⏳ Waiting for results · PR #963 CI checks"))
        assertEquals(ActivityLine.Parsed(ActivityLine.Kind.WAITING, "PR #870 CI"), ActivityLine.of("⏳ 대기 중 · PR #870 CI"))
        assertNull(ActivityLine.of(""))
        assertNull(ActivityLine.of("⏳ "))
        assertNull(ActivityLine.of(null))
    }

    /** 웹 room-answer-slot: 카드가 없으면 status 줄이 미리보기를 덮는다 — 상태는 상태 열, 미리보기에는 내용만(내용이 없으면 원래 미리보기). */
    @Test fun previewSlotSplitsStatusLine() {
        assertEquals(RoomListSlot.Kind.WORKING, RoomListSlot.kind(halted = false, joined = true, working = "⏳ Working — 10s | Bash: ls", answer = null))
        assertEquals("Bash: ls", RoomListSlot.detail("⏳ Working — 10s | Bash: ls"))
        assertEquals(RoomListSlot.Kind.WAITING, RoomListSlot.kind(halted = false, joined = true, working = "⏳ 대기 중 · PR #870 CI", answer = null))
        assertEquals("PR #870 CI", RoomListSlot.detail("⏳ 대기 중 · PR #870 CI"))
        assertEquals(RoomListSlot.Kind.WORKING, RoomListSlot.kind(halted = false, joined = true, working = "⏳ Working — 10s", answer = null))
        assertEquals("", RoomListSlot.detail("⏳ Working — 10s"), "내용이 없으면 화면은 원래 미리보기")
        assertEquals(RoomListSlot.Kind.PREVIEW, RoomListSlot.kind(halted = false, joined = true, working = "⏳ ", answer = null), "빈 status 는 없는 것과 같다")
    }

    private val answer = AgentChoices.RoomAnswer(AgentChoices.Mode.ONE, 2, 1, "A")

    /** 웹 roomStatusKind: 하나만 — 상태 알약 > 답변 필요 > 작업 중 > 새 글 > 대기 중 > 시각. */
    @Test fun statusKindPicksOne() {
        fun kind(halted: Boolean = false, joined: Boolean = true, unread: Boolean = false, working: String? = null, answer: AgentChoices.RoomAnswer? = null) =
            RoomBoard.statusKind(RoomListSlot.kind(halted = halted, joined = joined, working = working, answer = answer), unread)
        assertEquals(RoomBoard.Status.STATE, kind(halted = true, unread = true, answer = answer))
        assertEquals(RoomBoard.Status.STATE, kind(joined = false))
        assertEquals(RoomBoard.Status.ANSWER, kind(unread = true, answer = answer, working = "⏳ Working"))
        assertEquals(RoomBoard.Status.WORKING, kind(unread = true, working = "⏳ Working"))
        assertEquals(RoomBoard.Status.UNREAD, kind(unread = true, working = "⏳ 대기 중 · PR #1 CI"))
        assertEquals(RoomBoard.Status.UNREAD, kind(unread = true))
        assertEquals(RoomBoard.Status.WORKING, kind(working = "⏳ Working | Bash: ls"))
        assertEquals(RoomBoard.Status.WAITING, kind(working = "⏳ 대기 중 · PR #1 CI"))
        assertEquals(RoomBoard.Status.TIME, kind())
    }

    /** 에이전트의 글 바로 뒤에는 아직 작업 중이다(#1233) — 답변 필요와 멈춘 방만 앞선다. 읽은 방도 같다. */
    @Test fun staysWorkingWhileTheAgentIsStillTalking() {
        assertEquals(RoomBoard.Status.WORKING, RoomBoard.statusKind(RoomListSlot.Kind.PREVIEW, unread = true, talking = true))
        assertEquals(RoomBoard.Status.WORKING, RoomBoard.statusKind(RoomListSlot.Kind.PREVIEW, unread = false, talking = true))
        assertEquals(RoomBoard.Status.ANSWER, RoomBoard.statusKind(RoomListSlot.Kind.ANSWER, unread = true, talking = true))
        assertEquals(RoomBoard.Status.STATE, RoomBoard.statusKind(RoomListSlot.Kind.HALTED, unread = true, talking = true))
    }

    /** 말을 마쳤는가: 웹 · iOS 와 같은 공유 벡터 tests/fixtures/speech-wait-vectors.json. */
    @Test fun sharedSpeechWaitVectors() {
        val file = generateSequence(File(".").absoluteFile) { it.parentFile }
            .map { File(it, "archive/native-mls/tests/fixtures/speech-wait-vectors.json") }.firstOrNull { it.isFile }
            ?: fail("speech-wait-vectors.json not found above ${File(".").absolutePath}")
        val vectors = MiniJson(file.readText(Charsets.UTF_8)).parse() as Map<*, *>
        assertEquals(vectors["settle_ms"], RoomBoard.SPEECH_SETTLE_MS)
        val cases = vectors["cases"] as List<*>
        assertEquals(11, cases.size)
        val now = 1_800_000_000_000L
        for (c in cases) {
            c as Map<*, *>
            val at = (c["age_ms"] as Long?)?.let { now - it }
            assertEquals(c["wait_ms"] as Long, RoomBoard.speechWaitMs(c["agent"] as Boolean, c["waiting"] as Boolean, at, now), c["name"] as String)
        }
    }

    /** 표지의 그림은 상태 글자와 같은 값에서 나온다(#1233). */
    @Test fun markFollowsStatus() {
        assertEquals(
            listOf(RoomBoard.Mark.READ, RoomBoard.Mark.ANSWER, RoomBoard.Mark.UNREAD, RoomBoard.Mark.WORK, RoomBoard.Mark.WAIT, RoomBoard.Mark.READ),
            RoomBoard.Status.entries.map(RoomBoard::mark),
        )
        assertEquals(listOf(RoomBoard.Mark.WORK, RoomBoard.Mark.WAIT), RoomBoard.Mark.entries.filter { it.burns })
    }

    /** 움직임은 0 에서 시작해 0.4초 안에 모두 1 로 끝난다 — 끝난 뒤에는 멈춘 그림과 같다. */
    @Test fun emberMotionStartsAtZeroAndSettles() {
        val parts = listOf(
            EmberMotion::rise, EmberMotion::fall, EmberMotion::fill, EmberMotion::drain, EmberMotion::ask, EmberMotion::embers, EmberMotion::smoke, EmberMotion::cool,
        )
        for (part in parts) {
            assertEquals(0f, part(EmberMotion(-1f)), part.name)
            assertEquals(1f, part(EmberMotion(EmberMotion.DURATION_MS.toFloat())), part.name)
            val values = (0..EmberMotion.DURATION_MS step 10).map { part(EmberMotion(it.toFloat())) }
            assertEquals(values.sorted(), values, "${part.name}: 뒤로 가지 않는다")
        }
        assertEquals(0f, EmberMotion(120f).ask)
        assertEquals(0.5f, EmberMotion(180f).ask, 0.001f)
        assertEquals(0.6846f, EmberMotion.EASE_OUT.at(0.5f), 0.001f, "CSS ease-out")
    }

    /** 웹 app.js `kind`: 서비스 봇 방 · 에이전트 1:1 · 그 밖(같은 사람의 PC·폰은 한 명). */
    @Test fun roomKindFromMembers() {
        assertEquals(RoomBoard.RoomKind.SERVICE, RoomBoard.roomKind("trip", listOf("owner-iphone-27a879", "fleet-bot")))
        assertEquals(RoomBoard.RoomKind.AGENT, RoomBoard.roomKind("trip", listOf("owner-iphone-27a879", "owner-pc-1", "gongmyoung-a1b2c3")))
        assertEquals(RoomBoard.RoomKind.AGENT, RoomBoard.roomKind("trip", listOf("bot-gongmyoung")), "에이전트 글만 보관된 방")
        assertEquals(RoomBoard.RoomKind.PERSON, RoomBoard.roomKind("trip", listOf("owner-iphone-27a879", "jungin-iphone-1b89e3", "gongmyoung-a1b2c3")), "셋이면 사람 방")
        assertEquals(RoomBoard.RoomKind.PERSON, RoomBoard.roomKind("trip", listOf("owner-iphone-27a879", "jungin-iphone-1b89e3")))
        assertEquals(RoomBoard.RoomKind.PERSON, RoomBoard.roomKind("trip", emptyList()))
        assertEquals(RoomBoard.RoomKind.SERVICE, RoomBoard.roomKind("community-news", listOf("owner-iphone-27a879", "daegyo-bot")), "에이전트가 올려도 알림 방(#1244)")
    }

    private fun room(name: String, last: String, halted: String? = null, joined: Boolean = true) =
        RoomUi(name, joined, halted, listOf(MessageUi(seq = 1L, sender = "bot-gongmyoung", text = last, mine = false)), unread = false)

    /** 질문 글 뒤에 글이 더 온 방(#1009 §9.4) — `after` = (기기 ID, 글, 내 글인가) 차례대로. */
    private fun roomWith(name: String, question: String, vararg after: Triple<String, String, Boolean>) = RoomUi(
        name, joined = true, halted = null,
        messages = listOf(MessageUi(seq = 1L, sender = "bot-gongmyoung", text = question, mine = false)) +
            after.mapIndexed { i, (sender, text, mine) -> MessageUi(seq = i + 2L, sender = sender, text = text, mine = mine) },
        unread = false,
    )

    /** 웹 turnRooms: 답변 필요 방만(열린 카드 또는 직접 답변), 목록 순서 그대로, 순서 편집 중에는 없음, 꺼진 자리·참여 전은 빼고. */
    @Test fun turnRoomsOnlyAnswerNeeded() {
        val card = "고르세요\n\n**[답변 필요]** 하나만 선택\n1. 앱 먼저\n2. (권장) 웹부터 구현"
        val ask = "정리했습니다.\n\n**[직접 답변]** 정부24 신청내역의 처리 상태를 알려 주세요."
        val agentLine = Triple("bot-gongmyoung", "한 줄 더 보고합니다.", false)
        val rooms = listOf(
            room("a", "그냥 글"),
            room("b", card),
            room("c", ask),
            room("d", card, halted = "room_closed"),
            room("e", card, joined = false),
            // #1009(§9.4): 질문 뒤에 에이전트의 일반 글·내 다른 말이 와도 답할 때까지 남는다.
            roomWith("f", card, agentLine, Triple("owner-iphone-27a879", "잠깐, 로그부터 봐 줘", true)),
            roomWith("g", ask, agentLine),
            // 답했거나 「답변 안 함」을 보낸 방, 직접 답변에 내 글이 온 방은 빠진다.
            roomWith("h", card, agentLine, Triple("owner-iphone-27a879", "2", true)),
            roomWith("i", card, agentLine, Triple("owner-iphone-27a879", "답변 안 함", true)),
            roomWith("j", ask, agentLine, Triple("owner-iphone-27a879", "처리 중이에요", true)),
        )
        assertEquals(listOf("b", "c", "f", "g"), RoomBoard.turnRooms(rooms).map { it.room })
        assertEquals(emptyList<RoomUi>(), RoomBoard.turnRooms(rooms, editing = true))
    }
}
