// #942 2번 · #813 2단계: 릴레이와 어긋난 방의 대화 위 안내 — 웹 app.js `notice`(S.diverged → strings.room.relayDiverged, warn) 와 같은 글·규칙.
package com.seoyoon_family.hande.core

import com.seoyoon_family.hande.ui.Strings
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class RoomNoticeTest {
    /** 웹 `archive/native-mls/web/hande/strings.js` `relayDiverged` 와 글자 하나까지 같다. */
    private val web = "이 방은 릴레이와 어긋났습니다. 운영자에게 알려 주세요"

    @Test fun divergedReasonsShowTheWebNotice() {
        for (reason in listOf("epoch_regressed", "not_a_member", "undecryptable_run")) {
            assertEquals(web, RoomNotice.of(reason), reason)
        }
        assertEquals(web, RoomNotice.of("some_future_reason"), "모르는 사유도 어긋남이다")
        assertEquals(web, Strings.relayDiverged)
    }

    @Test fun clearedShowsNothing() {
        assertNull(RoomNotice.of(null))
    }

    /** 영속하지 않음: 코어가 다음 poll 에 판정을 거두면 RoomUi.diverged 가 null 로 돌아오고 안내도 사라진다. */
    @Test fun noticeFollowsTheRoomStateBothWays() {
        val base = RoomUi("r", joined = true, halted = null, messages = emptyList(), unread = false)
        assertNull(base.diverged, "기본은 맞음")
        val diverged = base.copy(diverged = "epoch_regressed")
        assertEquals(web, RoomNotice.of(diverged.diverged))
        val cleared = diverged.copy(diverged = null)
        assertNull(RoomNotice.of(cleared.diverged))
        assertEquals(base, cleared, "거두면 처음 상태와 같다(화면 갱신은 값이 바뀔 때만)")
    }
}
