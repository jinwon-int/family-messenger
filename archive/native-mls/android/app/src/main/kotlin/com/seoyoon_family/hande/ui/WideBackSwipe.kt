// 대화 칸의 「넓은 뒤로가기」(#1259, 오너 2026-12-27, 판정 `core/BackSwipe`) — 끌기를 지켜보는 쪽([wideBackSwipe])과 옆으로 밀리는 블록 쪽([sideScroll]).
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.horizontalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerType
import androidx.compose.ui.input.pointer.pointerInput
import com.seoyoon_family.hande.core.BackSwipe

/** 지금 끌기가 오른쪽 밀기로 움직이는 블록 위에서 시작했는가. 블록이 적고 대화 칸이 읽는다(그리기와 무관해 상태로 두지 않는다). */
internal class BackSwipeStart {
    var onSideScroll = false
}

/** 대화 칸이 내려 주는 [BackSwipeStart]. 대화 칸 밖(시트 등)에는 없다. */
internal val LocalBackSwipeStart = staticCompositionLocalOf<BackSwipeStart?> { null }

/**
 * 왼쪽 3/5 안에서 오른쪽으로 밀고 손을 떼면 [onBack]. null 이면(가로 2단 — 목록이 옆에 있다) 아무것도 하지 않는다.
 * 안쪽보다 먼저(Initial) 보기만 하고 먹지 않으므로 스크롤·누르기·답장은 그대로다. 뒤로갈 때만 떼는 순간을 먹어 손가락 밑의 단추가 함께 눌리지 않게 한다.
 * 두 손가락, 마우스, 움직이기 전에 꾹 누른 것(말풍선 메뉴), 시스템이 가져간 끌기(가장자리 뒤로가기)는 뺀다.
 */
@Composable
internal fun Modifier.wideBackSwipe(start: BackSwipeStart, onBack: (() -> Unit)?): Modifier {
    val latest by rememberUpdatedState(onBack)
    if (onBack == null) return this
    return pointerInput(start) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            start.onSideScroll = false // 블록은 이 뒤(Main)에 적는다.
            if (down.type == PointerType.Mouse) return@awaitEachGesture
            var moving = false
            while (true) {
                val event = awaitPointerEvent(PointerEventPass.Initial)
                val change = event.changes.singleOrNull()?.takeIf { it.id == down.id } ?: return@awaitEachGesture
                val moved = change.position - down.position
                if (!moving && moved.getDistance() > viewConfiguration.touchSlop) {
                    if (change.uptimeMillis - down.uptimeMillis >= viewConfiguration.longPressTimeoutMillis) return@awaitEachGesture
                    moving = true
                }
                if (change.pressed) continue
                // 취소된 끌기는 Compose 가 「이미 먹은 떼기」로 알린다.
                if (change.isConsumed) return@awaitEachGesture
                val back = BackSwipe.shouldGoBack(
                    startX = down.position.x.toDp().value.toDouble(), width = size.width.toDp().value.toDouble(),
                    dx = moved.x.toDp().value.toDouble(), dy = moved.y.toDp().value.toDouble(), startedOnSideScroll = start.onSideScroll,
                )
                if (back) {
                    change.consume()
                    latest?.invoke()
                }
                return@awaitEachGesture
            }
        }
    }
}

/**
 * 자리보다 넓을 때만 옆으로 미는 스크롤(표 · 코드). 넘치지 않으면 켜지 않는다 — 그 위에서 시작한 「밀어서 답장」(#880)이 그대로 동작하게.
 * 손가락이 닿을 때 이미 밀려 있으면 [BackSwipeStart] 에 적어 그 끌기가 뒤로가기가 되지 않게 한다.
 */
@Composable
internal fun Modifier.sideScroll(scroll: ScrollState): Modifier {
    val start = LocalBackSwipeStart.current
    val marked = if (start == null) this else pointerInput(start, scroll) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false)
            if (BackSwipe.awayFromLeadingEdge(scroll.value.toDp().value.toDouble())) start.onSideScroll = true
        }
    }
    // maxValue 는 첫 배치 전에는 Int.MAX_VALUE — 재어 본 뒤 실제로 넘칠 때만 켠다.
    return marked.horizontalScroll(scroll, enabled = scroll.maxValue in 1 until Int.MAX_VALUE)
}
