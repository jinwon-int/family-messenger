// 가로 화면 2단(오너 요청 2026-12-04): 가로로 돌리면 왼쪽에 대화 목록, 오른쪽에 대화창. android.* 없이 JVM 에서 돈다.
// 화면(HandeRoot)은 방향·폭을 넘기고, 여기서는 「2단으로 그릴지」와 「목록 폭」만 정한다.
package com.seoyoon_family.hande.core

object TwoPane {
    /** 이보다 좁으면 가로여도 한 화면씩(작은 폰 가로에서 대화창이 너무 좁아지지 않게). */
    const val MIN_WIDTH_DP = 560

    /** 목록 폭 = 화면 폭의 이 비율, 아래 범위 안으로. */
    private const val LIST_FRACTION = 0.38
    const val LIST_MIN_DP = 280
    const val LIST_MAX_DP = 400

    /** 가로이고 충분히 넓을 때만 2단. 세로는 폭과 상관없이 지금처럼 한 화면씩. */
    fun enabled(landscape: Boolean, screenWidthDp: Int): Boolean = landscape && screenWidthDp >= MIN_WIDTH_DP

    /** 왼쪽 목록 폭(dp). 나머지는 대화창. */
    fun listWidthDp(screenWidthDp: Int): Int =
        (screenWidthDp * LIST_FRACTION).toInt().coerceIn(LIST_MIN_DP, LIST_MAX_DP)
}
