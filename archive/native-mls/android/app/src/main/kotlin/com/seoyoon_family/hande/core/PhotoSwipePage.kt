// 전체 화면 사진 보기 「좌우로 밀어 이전·다음 사진」 판정(오너 2026-12-05, #960) — iOS `FamilyMLSCore/PhotoSwipePage` 와 같은 규칙.
// android.* 없이 JVM 에서 돈다(`PhotoSwipePageTest`). 넘길지는 손을 뗄 때 이 판정으로 정한다. 끄는 동안 사진은 손가락을 따라 옆으로
// 움직이고(오너 2026-12-05 2차), 그쪽에 사진이 없으면(끝) [PhotoSwipePage.edgeOffset] 만큼만 — 고무줄처럼 끌리다 손을 떼면 튕겨 돌아간다.
//
// 방향(iOS 사진 앱과 같다): **왼쪽으로 밀기 = 다음(더 최신) 사진**, 오른쪽으로 밀기 = 이전(더 오래된) 사진.
// 판정(모두 만족해야 넘김):
//   - 왼쪽 또는 오른쪽으로 `MIN_DISTANCE_DP` 이상 이동
//   - 가로 이동이 세로 이동의 `HORIZONTAL_DOMINANCE` 배보다 큼 — 비스듬한 끌기는 넘기지 않는다
package com.seoyoon_family.hande.core

import kotlin.math.abs

object PhotoSwipePage {
    /** 왼쪽이나 오른쪽으로 이만큼(dp) 이상 밀어야 한다. */
    const val MIN_DISTANCE_DP = 60f
    /** 가로 이동이 세로 이동의 이 배수보다 커야 한다. */
    const val HORIZONTAL_DOMINANCE = 1.5f
    /** 끝에서 끌 때의 저항 — iOS 스크롤 바운스와 같은 식의 계수. 작을수록 덜 따라온다. */
    const val EDGE_RESISTANCE = 0.55f

    /**
     * 끝(그쪽에 넘길 사진이 없음)에서 [dx] 만큼 끌었을 때 사진이 실제로 움직일 거리 — 고무줄(오너 2026-12-05 2차, iOS `edgeOffset` 과 같은 식).
     * 단위는 [dx]·[width] 와 같다(px 끼리 넣으면 px). 처음엔 손가락의 약 [EDGE_RESISTANCE] 배로 따라오다 멀리 끌수록 무거워진다.
     * 부호는 [dx] 와 같고, 크기는 늘 `|dx|` 보다 작으며 [width] 를 넘지 않는다. [width] 가 0 이하면 0.
     */
    fun edgeOffset(dx: Float, width: Float): Float {
        if (width <= 0f || dx == 0f) return 0f
        val pulled = abs(dx) * width * EDGE_RESISTANCE / (width + EDGE_RESISTANCE * abs(dx))
        return if (dx < 0f) -pulled else pulled
    }

    /**
     * 넘길 방향: `+1` = 다음(더 최신, 왼쪽으로 밀기) · `-1` = 이전(더 오래된, 오른쪽으로 밀기) · `0` = 넘기지 않음.
     * [dxDp] 오른쪽(+)·왼쪽(-), [dyDp] 아래(+)·위(-)로 움직인 거리(dp).
     */
    fun step(dxDp: Float, dyDp: Float): Int {
        val horizontal = abs(dxDp)
        if (horizontal < MIN_DISTANCE_DP || horizontal <= abs(dyDp) * HORIZONTAL_DOMINANCE) return 0
        return if (dxDp < 0) 1 else -1
    }

    /**
     * 지금 사진([from])에서 [step] 방향으로 열어 볼 첨부 후보 — 가까운 것부터. 화면은 앞에서부터 열어 보고 사진으로 열리는 첫 것을 보인다
     * (사진이 아니거나 열 수 없는 것은 건너뛴다). [seqs] 는 같은 방의 첨부 seq(순서 무관, 중복 허용) — [from] 이 없어도 seq 크기로 자리를 정한다.
     * `+1` 이면 [from] 보다 큰 seq 오름차순, `-1` 이면 작은 seq 내림차순, 그 밖은 빈 목록.
     */
    fun candidates(seqs: List<Long>, from: Long, step: Int): List<Long> = when (step) {
        1 -> seqs.filter { it > from }.distinct().sorted()
        -1 -> seqs.filter { it < from }.distinct().sortedDescending()
        else -> emptyList()
    }
}
