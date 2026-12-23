// 둘레 표지 「불씨」(#1233)가 바뀌는 순간의 움직임. 상태가 바뀐 그때 한 번뿐이고 0.4초 안에 끝난다. 되풀이하지 않는다.
// 웹 `styles.css` 의 `mark-*` keyframes, iOS `EmberMotion.swift` 와 같은 시간과 곡선. android.* 없이 JVM 에서 돈다 — 그리기는 `ui/RoomRingMark.kt`.
package com.seoyoon_family.hande.core

/** 바뀐 뒤 [ms] 밀리초의 모습. 값은 모두 0…1 이다. */
class EmberMotion(ms: Float) {
    private val at = ms.coerceIn(0f, DURATION_MS.toFloat())

    /** 불이 바닥에서 선다: 0 = 가로 0.7 · 세로 0.15, 1 = 제 크기. */
    val rise get() = part(320, curve = SETTLE)
    /** 불이 주저앉으며 사라진다: 1 = 다 사라졌다. */
    val fall get() = part(200, curve = SINK)
    /** 답변 필요의 원이 가운데에서 찬다. */
    val fill get() = part(200, curve = SETTLE)
    /** 원이 가운데로 줄어든다: 1 = 다 줄었다. */
    val drain get() = part(200, curve = SHRINK)
    /** 물음표가 나타난다. */
    val ask get() = part(120, after = 120)
    /** 달아오른 숯이 나타난다. */
    val embers get() = part(100, after = 120)
    /** 연기가 그려진다. */
    val smoke get() = part(240, after = 160, curve = EASE_OUT)
    /** 읽은 숯이 나타나고, 숯과 연기가 걷힌다. */
    val cool get() = part(160)

    private fun part(length: Int, after: Int = 0, curve: Curve? = null): Float {
        val x = ((at - after) / length).coerceIn(0f, 1f)
        return if (curve == null || x <= 0f || x >= 1f) x else curve.at(x)
    }

    /** CSS `cubic-bezier(x1, y1, x2, y2)`. */
    class Curve(private val x1: Float, private val y1: Float, private val x2: Float, private val y2: Float) {
        /** 가로가 [x] 인 곳의 세로. */
        fun at(x: Float): Float {
            var low = 0f
            var high = 1f
            repeat(20) {
                val middle = (low + high) / 2
                if (bezier(middle, x1, x2) < x) low = middle else high = middle
            }
            return bezier((low + high) / 2, y1, y2)
        }

        private fun bezier(s: Float, a: Float, b: Float): Float {
            val r = 1 - s
            return 3 * r * r * s * a + 3 * r * s * s * b + s * s * s
        }
    }

    companion object {
        /** 가장 긴 움직임(연기가 다 그려질 때)까지. */
        const val DURATION_MS = 400
        private val SETTLE = Curve(0.2f, 0.8f, 0.3f, 1f)
        private val SINK = Curve(0.5f, 0f, 0.8f, 0.4f)
        private val SHRINK = Curve(0.4f, 0f, 0.7f, 0.5f)
        val EASE_OUT = Curve(0f, 0f, 0.58f, 1f)
    }
}
