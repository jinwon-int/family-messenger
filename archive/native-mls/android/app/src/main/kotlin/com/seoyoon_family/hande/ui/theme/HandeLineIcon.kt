// 선으로 그린 아이콘 한 벌(「A 둘레」, #1174): 24 격자, 굵기 `icon-w`, 둥근 끝. 색은 놓인 자리의 글자색이다.
// 모양은 웹 `icons.js` LINE_ICONS 의 path 그대로다 — 웹 시험 web/hande/tests/app-tokens.test.mjs 가 이름과 path 를 하나씩 대조한다.
// 웹에 없는 것은 「맨 위로 고정」의 핀 하나다(iOS 는 시스템 핀을 쓴다). 화면을 옮기는 묶음마다 그 화면이 쓰는 것만 더한다.
// 옛 한 벌(`HandeIcons`, 굵기 1.6)은 아직 옮기지 않은 화면이 쓴다.
package com.seoyoon_family.hande.ui.theme

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.material3.LocalContentColor
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** 아이콘 하나의 path(웹의 `circle(…)` 은 펼쳐 적는다). [strong] = 화살표처럼 작게 쓰는 것은 테마와 상관없이 굵기 2 다. */
enum class HandeLine(vararg val paths: String, val strong: Boolean = false) {
    ORDER("M4 7h9M4 12h6M4 17h9", "M18 5v14M15 8l3-3 3 3M15 16l3 3 3-3"),
    BELL("M6 16v-5a6 6 0 0 1 12 0v5l1.5 2h-15z", "M10 21h4"),
    MENU("M4 7h9M17 7h3M4 17h3M11 17h9", "M13 7a2 2 0 1 0 4 0a2 2 0 1 0 -4 0Z", "M7 17a2 2 0 1 0 4 0a2 2 0 1 0 -4 0Z"),
    NEXT("M9 5l7 7-7 7", strong = true),
    UP("M6 15l6-6 6 6", strong = true),
    DOWN("M6 9l6 6 6-6", strong = true),
    PIN("M9.5 4h5v6l2.5 4H7l2.5-4z", "M8 4h8", "M12 14v6"),
    ;

    /** 24 격자의 그림. 한 번만 읽어 둔다(목록 줄마다 다시 읽지 않는다). */
    val path: Path by lazy { linePath(paths.joinToString(" ")) }
}

/** SVG path 글 → 그림. */
internal fun linePath(d: String): Path = PathParser().parsePathString(d).toPath()

/** [line] 을 지금 좌표의 24 격자에 그린다. */
internal fun DrawScope.drawLineIcon(line: HandeLine, color: Color, width: Float) =
    drawPath(line.path, color, style = Stroke(if (line.strong) 2f else width, cap = StrokeCap.Round, join = StrokeJoin.Round))

/** 선 아이콘 하나. 곁에 글자가 있거나 단추에 이름이 있는 장식이라 보조기기에는 숨는다. [filled] = 닫힌 곳을 같은 색으로 채운다(고정된 핀). */
@Composable
fun HandeLineIcon(line: HandeLine, modifier: Modifier = Modifier, size: Dp = 20.dp, color: Color = LocalContentColor.current, filled: Boolean = false) {
    val width = LocalHandeColors.current.iconWidth
    Canvas(modifier.size(size)) {
        scale(this.size.width / 24f, pivot = Offset.Zero) {
            if (filled) drawPath(line.path, color)
            drawLineIcon(line, color, width)
        }
    }
}
