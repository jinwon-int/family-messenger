// 리디자인 4차 1a 활동 줄(#954 조각 ⑥) — 웹 `tests/activity-line.test.mjs` 와 같은 경우들: 사람 「입력 중」, 에이전트 「생각하는 중 → 작업 중 → 대기 중」.
// android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class ActivityLineTest {
    @Test fun lineOfThinkingWorkingWaiting() {
        assertEquals(ActivityLine.Parsed(ActivityLine.Kind.THINKING, ""), ActivityLine.lineOf("⏳ Working — 5s"))
        assertEquals(ActivityLine.Parsed(ActivityLine.Kind.THINKING, ""), ActivityLine.lineOf("⏳ Waiting for progress — 30s"))
        assertEquals(ActivityLine.Parsed(ActivityLine.Kind.WORKING, "Bash: xcodebuild test"), ActivityLine.lineOf("⏳ Working — 9s | Bash: xcodebuild test"))
        assertEquals(ActivityLine.Parsed(ActivityLine.Kind.WAITING, "PR #947 CI"), ActivityLine.lineOf("⏳ Waiting for results · PR #947 CI"))
        assertNull(ActivityLine.lineOf(""))
    }

    /** #996: 턴이 끝난 뒤의 대기 글 — 분리 실행·백그라운드도 「대기 중」, 결과 줄이 앞에 와도 대기 줄을 찾는다(웹 room-board.test.mjs 와 같은 벡터). */
    @Test fun postTurnWaitLinesAreWaiting() {
        val waiting = ActivityLine.Kind.WAITING
        val working = ActivityLine.Kind.WORKING
        assertEquals(ActivityLine.Parsed(waiting, "fm-verify — 확인 (registered 20:42, up to 6h)"),
            ActivityLine.of("⏳ Running detached · fm-verify — 확인 (registered 20:42, up to 6h)"))
        assertEquals(ActivityLine.Parsed(waiting, "task-1 (since 20:42; resumes automatically when done)"),
            ActivityLine.of("⏳ Running in background · task-1 (since 20:42; resumes automatically when done)"))
        assertEquals(ActivityLine.Parsed(waiting, "PR #1351 merge queue"),
            ActivityLine.of("✅ CI green → continuing · PR #1351 CI (21:31)\n⏳ Waiting for results · PR #1351 merge queue"))
        assertEquals(ActivityLine.Parsed(waiting, "b"), ActivityLine.of("✅ detached job finished → continuing · a (20:37)\r\n⏳ Running detached · b"))
        assertEquals(ActivityLine.Parsed(working, "Bash: echo Waiting for results · x"), ActivityLine.of("⏳ Working — 3s | Bash: echo Waiting for results · x"))
        assertEquals(ActivityLine.Parsed(working, "Read"), ActivityLine.of("⏳ Waiting for results · PR #1 CI\n⏳ Working — 3s | Read"))
        assertEquals(ActivityLine.Parsed(working, ""), ActivityLine.of("✅ CI green → continuing · X"))
        assertEquals(ActivityLine.Parsed(waiting, "CI"), ActivityLine.of("⏳ waiting FOR RESULTS · CI"))
    }

    /** 웹 activityRows: status 줄(받은 순서) 다음 입력 중 — status 가 있는 보낸이의 입력 중은 겹치지 않게 뺀다. */
    @Test fun statusRowsFirstThenTypingWithoutDuplicates() {
        val statuses = listOf(
            StatusUi("dungae-bot", "⏳ Working — 10s | Bash: ls"),
            StatusUi("seoseo-bot", "⏳ Waiting for results · PR #947 CI"),
        )
        val typing = listOf(
            ActivityLine.Typing("seoseo-bot", "서서✴️", isAgent = true),
            ActivityLine.Typing("jungin-iphone-1b89e3", "쩡이🍎", isAgent = false),
            ActivityLine.Typing("gongmyoung-a1b2c3", "공명✴️", isAgent = true),
        )
        val lines = ActivityLine.lines(statuses, typing)
        assertEquals(listOf("status:dungae-bot", "status:seoseo-bot", "typing:jungin-iphone-1b89e3", "typing:gongmyoung-a1b2c3"), lines.map { it.key })
        assertEquals(
            listOf(ActivityLine.Kind.WORKING, ActivityLine.Kind.WAITING, ActivityLine.Kind.TYPING, ActivityLine.Kind.THINKING),
            lines.map { it.kind },
        )
        assertEquals(listOf("Bash: ls", "PR #947 CI", "", ""), lines.map { it.detail })
        assertEquals(listOf(true, true, false, true), lines.map { it.agent })
        assertEquals("등애✳️", lines[0].name, "status 줄 이름은 보낸 이 라벨")
        assertEquals("쩡이🍎", lines[2].name, "입력 중은 1:1 방에서도 이름을 쓴다")
    }

    @Test fun statusWithoutToolIsThinkingAndUnknownShapeKeepsRawText() {
        val lines = ActivityLine.lines(listOf(StatusUi("seoseo-bot", "⏳ Working — 5s"), StatusUi("dungae-bot", "⏳")))
        assertEquals(ActivityLine.Kind.THINKING, lines[0].kind)
        assertEquals("", lines[0].detail)
        assertNull(lines[1].kind, "모양을 모르면 상태 글자 없이 원문")
        assertEquals("⏳", lines[1].detail)
        assertEquals(emptyList<ActivityLine.Line>(), ActivityLine.lines(emptyList()))
    }
}
