// 서식 표의 칸 폭(「A 둘레」, #1174) — iOS `TableColumns` 와 같은 답. 단위는 호출하는 쪽이 정한다(px). android.* 없이 JVM 에서 돈다(TableColumnsTest).
// 네 칸까지는 말풍선 폭 안에서 칸이 줄바꿈한다(표가 옆으로 밀리지 않는다). 다섯 칸부터는 좁히면 읽을 수 없어 표를 칸 하나에 [WIDE] 씩 잡은 폭에 놓고 옆으로 민다.
package com.seoyoon_family.hande.core

object TableColumns {
    /** 말풍선 폭 안에 맞추는 가장 많은 칸 수. */
    const val FIT_LIMIT = 4

    /** 옆으로 미는 표의 폭을 잡을 때 칸 하나의 몫(dp). 칸마다의 폭은 그 안에서 내용대로 갈린다. */
    const val WIDE = 116.0

    fun scrolls(count: Int): Boolean = count > FIT_LIMIT

    /**
     * 칸 폭. 내용대로([ideal]) 놓아 [available] 이 남으면 그 비율대로 넓혀 꼭 채우고, 넘치면 좁은 칸은 그대로 둔 채 넓은 칸들이 남은 자리를 똑같이 나눈다.
     * 결과의 합은 늘 [available] 이다(칸이 있고 자리가 있을 때).
     */
    fun widths(ideal: List<Double>, available: Double): List<Double> {
        if (ideal.isEmpty()) return emptyList()
        if (available <= 0) return List(ideal.size) { 0.0 }
        val want = ideal.map { maxOf(it, 1.0) }
        val sum = want.sum()
        if (sum <= available) return want.map { it * available / sum }
        val out = DoubleArray(want.size)
        var left = available
        var open = want.indices.toList()
        while (true) {
            // 똑같이 나눈 몫보다 좁은 칸은 제 폭으로 정하고, 남은 자리를 나머지가 다시 나눈다. 합이 넘치므로 늘 한 칸 이상이 남는다.
            val share = left / open.size
            val fit = open.filter { want[it] <= share }
            if (fit.isEmpty()) {
                open.forEach { out[it] = share }
                return out.toList()
            }
            fit.forEach {
                out[it] = want[it]
                left -= want[it]
            }
            open = open - fit.toSet()
        }
    }
}
