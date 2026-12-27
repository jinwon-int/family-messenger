// 대화방 → 대화 목록 「넓은 뒤로가기」 판정(#1259, 오너 2026-12-27) — iOS FamilyMLSCore `BackSwipe` 의 Android 판. android.* 없이 JVM 에서 돈다(BackSwipeTest).
package com.seoyoon_family.hande.core

import kotlin.math.abs

/**
 * 대화 칸 왼쪽 3/5 안에서 시작해 **오른쪽**으로 충분히 밀고 손을 떼면 목록으로(iOS 규칙 그대로, 단위만 pt → dp).
 * 손가락을 따라 화면이 밀리지는 않는다. 시스템 뒤로가기(가장자리 제스처 · 버튼)는 그대로다 — 이것은 가장자리가 아닌 곳에서도 되게 더한 것이다.
 * 왼쪽으로 밀기는 「밀어서 답장」([SwipeReply])이라 방향이 겹치지 않는다.
 *
 * 옆으로 넘치는 표·코드 위에서 시작한 끌기는 그 블록의 스크롤 몫이다. 다만 블록이 맨 왼쪽에 있으면 오른쪽으로 밀어도 움직일 것이 없으므로
 * 뒤로가기로 본다([awayFromLeadingEdge]).
 */
object BackSwipe {
    /** 시작점이 대화 칸 왼쪽부터 이 비율 안이어야 한다 — 3/5. */
    const val START_ZONE_FRACTION = 0.6
    /** 오른쪽으로 이만큼(dp) 이상 밀어야 한다. */
    const val MINIMUM_DISTANCE = 80.0
    /** 가로 이동이 세로 이동의 이 배수보다 커야 한다 — 세로 스크롤·비스듬한 끌기는 뒤로가지 않는다. */
    const val HORIZONTAL_DOMINANCE = 1.5
    /** 블록이 맨 왼쪽에서 이만큼(dp) 넘게 밀려 있어야 되돌릴 내용이 있다고 본다. */
    const val LEADING_EDGE_SLACK = 1.0

    /** 손을 뗄 때의 판정. [startX] = 끌기를 시작한 x(칸 왼쪽 = 0), [width] = 칸 너비, [startedOnSideScroll] = 오른쪽 밀기로 움직이는 블록 위에서 시작했다. */
    fun shouldGoBack(startX: Double, width: Double, dx: Double, dy: Double, startedOnSideScroll: Boolean = false): Boolean =
        width > 0 && startX >= 0 && startX <= width * START_ZONE_FRACTION &&
            dx >= MINIMUM_DISTANCE && dx > abs(dy) * HORIZONTAL_DOMINANCE && !startedOnSideScroll

    /** 블록이 맨 왼쪽에서 떨어져 있어 오른쪽 밀기가 블록을 움직이는가. [offset] = 블록의 스크롤 위치(dp, 맨 왼쪽 = 0). */
    fun awayFromLeadingEdge(offset: Double): Boolean = offset > LEADING_EDGE_SLACK
}
