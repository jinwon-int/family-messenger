// 대화방 바닥 따라가기 — iOS RoomView `followLatest` 의 Android 판. android.* 없이 JVM 에서 돈다(BottomFollowTest).
package com.seoyoon_family.hande.core

/**
 * 바닥(최신 글)에 머물던 동안 뒤늦게 커지는 행(사진 썸네일 · 링크 미리보기 카드 · 선택지 카드)이나 작성창 키보드로 칸이 줄어
 * 최신 글이 칸 아래로 밀려나면 다시 바닥으로 내린다. 손가락·↑ 키·마우스 휠([wheel])로 올려서 멈추면 따라가기를 끄고, 스크롤이 바닥에서 멈추면 다시 켠다.
 *
 * 화면은 `LazyListState` 의 (스크롤 중인가, 아래로 더 갈 수 있나)가 바뀔 때마다 [observe] 를 부르고, true 면 바닥으로 내린다.
 * 스크롤 중이 아닌데 아래로 더 갈 수 있게 됐다 = 스크롤이 아니라 내용·칸 크기가 바뀌었다는 뜻이다.
 */
class BottomFollow {
    private var following = true
    private var scrolling = false

    /** 지금 따라가는 중인가(바닥에 있거나, 마지막 스크롤이 바닥에서 멈췄다). */
    val isFollowing: Boolean get() = following

    /**
     * 마우스 휠 한 칸(#1137). 휠 스크롤은 한 번의 `scrollBy` 로 곧바로 끝나 `isScrollInProgress` 가 화면이 볼 틈 없이 켜졌다 꺼지고(말풍선 안
     * 가로 스크롤 블록 위에서는 아예 켜지지 않는다), 그대로면 [observe] 가 「스크롤 없이 아래로 갈 수 있게 됨 = 내용이 커짐」으로 읽어 곧바로
     * 바닥으로 되돌린다 — 휠로 올려도 전혀 안 움직이는 것처럼 보였다. 실제로 움직일 수 있는 방향의 휠이면 사람의 스크롤로 쳐서 다음 [observe] 가
     * 끝난 자리로 따라가기를 정하게 한다. 움직일 수 없는 방향(바닥에서 아래로 · 맨 위에서 위로)은 무시한다 — 남은 표시가 뒤의 새 글 따라가기를 끄지 않게.
     * [up] = 위로(옛 글 쪽, Compose `scrollDelta.y < 0`).
     */
    fun wheel(up: Boolean, canScrollBackward: Boolean, canScrollForward: Boolean) {
        if (if (up) canScrollBackward else canScrollForward) scrolling = true
    }

    /**
     * 읽는 이가 접힌 보고서를 펼쳤다. 그대로 두면 [observe] 가 「내용이 커짐」으로 읽어 보고서 끝까지 내려가 제목이 화면 밖으로 나간다 —
     * 사람의 스크롤처럼 쳐서, 펼친 뒤 바닥이 아니면 그 자리에서 읽게 둔다.
     */
    fun unfolded() {
        scrolling = true
    }

    /** true = 지금 바닥으로 다시 내려야 한다. */
    fun observe(scrollInProgress: Boolean, canScrollForward: Boolean): Boolean {
        if (scrollInProgress) {
            scrolling = true
            return false
        }
        if (scrolling) {
            // 스크롤(손가락·키·코드)이 방금 끝났다 — 끝난 자리가 바닥이면 따라가고, 아니면 사람이 읽는 중이다.
            scrolling = false
            following = !canScrollForward
            return false
        }
        if (!canScrollForward) {
            // 바닥이다(어떻게 왔든 — 화면이 두 번에 나눠 내린 사이를 보았어도 여기서 바로잡힌다).
            following = true
            return false
        }
        return following
    }
}
