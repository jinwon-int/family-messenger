// FCM 깨움(#904 D) — data 메시지 해석과 「무엇을 알릴까」 판정을 고정한다. android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class PushWakeTest {
    private fun msg(seq: Long, sender: String, text: String, mine: Boolean = false, attachment: Boolean = false, undecryptable: Boolean = false) =
        MessageUi(seq, sender, text, mine, attachment, undecryptable)

    private val target = PushWake.Target("family", 7)

    @Test fun parsesOnlyTheRelayShape() {
        assertEquals(PushWake.Target("family", 42), PushWake.parse(mapOf("room" to "family", "seq" to "42")))
        // 다른 키가 더 있어도(FCM 이 붙이는 것 등) room·seq 만 본다.
        assertEquals(PushWake.Target("r-1_a", 1), PushWake.parse(mapOf("room" to "r-1_a", "seq" to "1", "google.x" to "y")))
        for (bad in listOf(
            emptyMap<String, String>(),
            mapOf("room" to "family"),
            mapOf("seq" to "3"),
            mapOf("room" to "", "seq" to "3"),
            mapOf("room" to "a/b", "seq" to "3"),
            mapOf("room" to "a b", "seq" to "3"),
            mapOf("room" to "a".repeat(65), "seq" to "3"),
            mapOf("room" to "family", "seq" to "0"),
            mapOf("room" to "family", "seq" to "-1"),
            mapOf("room" to "family", "seq" to "1.5"),
            mapOf("room" to "family", "seq" to "seven"),
            mapOf("room" to "family", "seq" to "9".repeat(19)),
            mapOf("room" to "family", "seq" to ""),
        )) {
            assertNull(PushWake.parse(bad), "accepted $bad")
        }
    }

    @Test fun waitsUntilTheRoomReachesTheSeq() {
        assertNull(PushWake.decide(emptyList(), 0, target))
        assertNull(PushWake.decide(listOf(msg(6, "bob-iphone-1", "앞 글")), 0, target), "seq 6 < 7 — keep waiting")
    }

    @Test fun showsTheNewestUnreadMessageFromSomeoneElse() {
        val messages = listOf(msg(5, "bob-iphone-1", "지난 글"), msg(6, "mina-android-a", "내 글", mine = true), msg(7, "bob-iphone-1", "  저녁 뭐 먹을까  "))
        assertEquals(PushWake.Notice.Message("family", "bob-iphone-1", "저녁 뭐 먹을까", 7), PushWake.decide(messages, 5, target))
        // 더 새 글까지 이미 받았으면 가장 새 것을 보인다.
        val more = messages + msg(8, "sora-web-2", "나는 김치찌개")
        assertEquals(PushWake.Notice.Message("family", "sora-web-2", "나는 김치찌개", 8), PushWake.decide(more, 5, target))
        // 첨부는 저장된 자리 표시 문구 그대로.
        val file = listOf(msg(7, "bob-iphone-1", "📎 첨부(120 B)", attachment = true))
        assertEquals(PushWake.Notice.Message("family", "bob-iphone-1", "📎 첨부(120 B)", 7), PushWake.decide(file, 0, target))
        // 긴 글은 자른다.
        val long = listOf(msg(7, "bob-iphone-1", "가".repeat(PushWake.MAX_TEXT + 50)))
        assertEquals(PushWake.MAX_TEXT, (PushWake.decide(long, 0, target) as PushWake.Notice.Message).text.length)
    }

    /** #1184: 에이전트 글에는 서식 기호와 「대체」 줄이 보이지 않고, 답장에는 인용이 겹쳐 보이지 않는다. 사람 글은 친 그대로다. */
    @Test fun showsAgentTextWithoutMarkupAndRepliesWithoutTheQuote() {
        fun shown(sender: String, text: String) = PushWake.decide(listOf(msg(7, sender, text)), 0, target)
        assertEquals(
            PushWake.Notice.Message("family", "bot-gongmyoung", "main 확인이 끝났습니다.\n[답변 필요] 하나만 선택\n1. 계속\n2. 보류", 7),
            shown("bot-gongmyoung", "`main` 확인이 끝났습니다.\n\n대체: Q12\n\n**[답변 필요]** 하나만 선택\n1. 계속\n2. 보류"),
        )
        assertEquals(PushWake.Notice.Generic, shown("bot-gongmyoung", "대체: 직전"), "nothing left to show")
        assertEquals(PushWake.Notice.Message("family", "bob-iphone-1", "**별표**와 `백틱`", 7), shown("bob-iphone-1", "**별표**와 `백틱`"))
        assertEquals(PushWake.Notice.Message("family", "bob-iphone-1", "좋아", 7), shown("bob-iphone-1", "> mina #5: 저녁 먹을까\n\n좋아"))
    }

    @Test fun staysSilentWhenThereIsNothingNewForMe() {
        // 그 seq 가 내 글(같은 사람의 다른 기기 포함)이었다.
        assertEquals(PushWake.Notice.None, PushWake.decide(listOf(msg(7, "mina-web-1", "내가 PC 에서 쓴 글", mine = true)), 0, target))
        // 이미 읽은 곳까지다.
        assertEquals(PushWake.Notice.None, PushWake.decide(listOf(msg(7, "bob-iphone-1", "읽은 글")), 7, target))
    }

    @Test fun fallsBackToTheGenericNoticeWhenTheBodyCannotBeShown() {
        assertEquals(PushWake.Notice.Generic, PushWake.decide(listOf(msg(7, "bob-iphone-1", "", undecryptable = true)), 0, target))
        assertEquals(PushWake.Notice.Generic, PushWake.decide(listOf(msg(7, "bob-iphone-1", "   ")), 0, target))
    }

    @Test fun onTimeoutNeverDropsTheNotification() {
        // 아무것도 받지 못했다(연결 실패·모르는 방·초대 Welcome) → 「새 메시지」.
        assertEquals(PushWake.Notice.Generic, PushWake.onTimeout(emptyList(), 0, target))
        // seq 7 은 못 받았지만 읽지 않은 앞 글이 있다 → 그 글을 보인다.
        assertEquals(
            PushWake.Notice.Message("family", "bob-iphone-1", "앞 글", 6),
            PushWake.onTimeout(listOf(msg(6, "bob-iphone-1", "앞 글")), 5, target),
        )
        // 받은 것이 모두 내 글·읽은 글이면 → 「새 메시지」(그 seq 가 무엇인지 모른다).
        assertEquals(PushWake.Notice.Generic, PushWake.onTimeout(listOf(msg(6, "mina-web-1", "내 글", mine = true)), 6, target))
    }
}
