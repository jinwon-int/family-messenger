// 대화 창 고정(#1024) — 방마다 최근 글 일부만 읽는다. android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class MessageWindowTest {
    /** `MessageDb.tail` 이 읽는 모양: 최신 글부터 `limit + 1` 줄까지. */
    private fun newestFirst(stored: Int, limit: Int): List<Long> = (stored downTo 1).map { it.toLong() }.take(limit + 1)

    @Test fun emptyRoomIsEmptyWindow() {
        val s = MessageWindow.slice(emptyList<Long>(), MessageWindow.PAGE)
        assertEquals(emptyList(), s.rows)
        assertFalse(s.hasOlder)
    }

    @Test fun roomSmallerThanWindowIsWhole() {
        val s = MessageWindow.slice(newestFirst(stored = 3, limit = 5), 5)
        assertEquals(listOf(1L, 2L, 3L), s.rows)
        assertFalse(s.hasOlder)
    }

    @Test fun roomExactlyWindowHasNothingOlder() {
        val s = MessageWindow.slice(newestFirst(stored = 5, limit = 5), 5)
        assertEquals(listOf(1L, 2L, 3L, 4L, 5L), s.rows)
        assertFalse(s.hasOlder)
    }

    @Test fun largerRoomKeepsNewestInScreenOrder() {
        val s = MessageWindow.slice(newestFirst(stored = 9, limit = 5), 5)
        assertEquals(listOf(5L, 6L, 7L, 8L, 9L), s.rows)
        assertTrue(s.hasOlder)
    }

    @Test fun nonPositiveLimitIsEmptyButKnowsOlder() {
        assertEquals(MessageWindow.Slice(emptyList<Long>(), hasOlder = true), MessageWindow.slice(listOf(9L), 0))
        assertEquals(MessageWindow.Slice(emptyList<Long>(), hasOlder = true), MessageWindow.slice(listOf(9L), -3))
        assertEquals(MessageWindow.Slice(emptyList<Long>(), hasOlder = false), MessageWindow.slice(emptyList<Long>(), 0))
    }

    @Test fun moreWidensByOnePage() {
        assertEquals(2 * MessageWindow.PAGE, MessageWindow.more(MessageWindow.PAGE))
        assertEquals(3 * MessageWindow.PAGE, MessageWindow.more(2 * MessageWindow.PAGE))
        // 잘못 작아진 값에서도 한 쪽은 넘는다.
        assertEquals(2 * MessageWindow.PAGE, MessageWindow.more(0))
    }

    // ---- 창으로 봐도 목록 판정이 같다(끝에서부터 거슬러 보는 판정들) ----

    private val agent = "bot-gongmyoung"
    private val me = "dad-android-bbbbbb"
    private fun theirs(seq: Long, text: String = "t$seq") = MessageUi(seq, agent, text, mine = false)
    private fun mine(seq: Long, text: String = "m$seq") = MessageUi(seq, me, text, mine = true)
    private fun window(all: List<MessageUi>, limit: Int) = MessageWindow.slice(all.asReversed().take(limit + 1), limit).rows
    private val question = "어느 쪽으로 할까요?\n\n**[답변 필요]** 하나만 선택\n1. (권장) 진행\n2. 보류"

    @Test fun unreadIsSameThroughWindow() {
        val all = (1L..40L).map { theirs(it) }
        val w = window(all, 10)
        assertEquals(Unread.isUnread(all, 39), Unread.isUnread(w, 39))
        assertEquals(Unread.isUnread(all, 40), Unread.isUnread(w, 40))
        assertEquals(Unread.latestSeq(all), Unread.latestSeq(w))
    }

    @Test fun openTurnIsSameWhenQuestionIsInsideWindow() {
        val all = (1L..30L).map { theirs(it) } + theirs(31, question) + (32L..35L).map { theirs(it) }
        val whole = AgentChoices.openTurn(all)
        val windowed = AgentChoices.openTurn(window(all, 10))
        assertNotNull(whole)
        assertNotNull(windowed)
        // 위치(index)는 창 안에서 다시 세지만 가리키는 글(seq)은 같다.
        assertEquals(whole.seq, windowed.seq)
        assertEquals(31L, windowed.seq)
    }

    @Test fun answeredQuestionStaysClosedThroughWindow() {
        val all = (1L..30L).map { theirs(it) } + theirs(31, question) + mine(32, "1") + (33L..35L).map { theirs(it) }
        assertNull(AgentChoices.openTurn(all))
        assertNull(AgentChoices.openTurn(window(all, 10)))
    }

    /** 알려진 한계(#1024): 가장 최근 질문이 창 밖이면 목록의 「내 차례」에서 빠진다 — 대화에서 앞의 글을 불러오면 다시 보인다. */
    @Test fun questionOlderThanWindowIsNotSeenUntilWidened() {
        val all = listOf(theirs(1, question)) + (2L..40L).map { theirs(it) }
        assertNotNull(AgentChoices.openTurn(all))
        assertNull(AgentChoices.openTurn(window(all, 10)))
        assertNotNull(AgentChoices.openTurn(window(all, 40)))
    }

    @Test fun pushNoticeIsSameThroughWindow() {
        val all = (1L..40L).map { theirs(it) }
        val target = PushWake.Target("room", 40)
        assertEquals(PushWake.decide(all, 38, target), PushWake.decide(window(all, 10), 38, target))
        assertEquals(PushWake.onTimeout(all, 38, PushWake.Target("room", 41)), PushWake.onTimeout(window(all, 10), 38, PushWake.Target("room", 41)))
    }
}
