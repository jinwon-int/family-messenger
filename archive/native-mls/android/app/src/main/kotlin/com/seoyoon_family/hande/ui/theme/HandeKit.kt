// 화면이 함께 쓰는 작은 부품(「A 둘레」, #1174): 점선 테두리 · 워드마크 · 카드 · 토스트. 색은 전부 역할 이름(`LocalHandeColors`)으로만 고른다.
// 단추와 고르는 표지는 HandeButtons.kt, 시트와 시작 화면의 줄 · 카드 · 입력칸은 ui/SheetKit.kt 에 있다. 새 의존성 없음: Compose 안정 API 만 쓴다.
package com.seoyoon_family.hande.ui.theme

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.inset
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.Strings

/** 점선 테두리(6 · 4) — 꺼진 것(단추 · 멈추거나 닫힌 방), 못 보낸 글, 못 읽는 글. M3 `BorderStroke` 는 점선을 못 그린다. 선은 안쪽으로 그린다(앞의 clip 에 반이 잘리지 않게). */
internal fun Modifier.dashedBorder(width: Dp, color: Color, shape: Shape): Modifier = drawBehind {
    val w = width.toPx()
    inset(w / 2f) {
        drawOutline(
            shape.createOutline(size, layoutDirection, this),
            color,
            style = Stroke(width = w, pathEffect = PathEffect.dashPathEffect(floatArrayOf(6.dp.toPx(), 4.dp.toPx()))),
        )
    }
}

/** 워드마크 `hande`: Questrial 은 번들하지 않으므로 시스템 산세리프 가는 굵기 + 자간 0.04em. */
@Composable
fun HandeWordmark(size: TextUnit = 30.sp, modifier: Modifier = Modifier) {
    Text(
        Strings.wordmark, modifier,
        color = LocalHandeColors.current.onHead, fontSize = size, fontFamily = FontFamily.SansSerif, fontWeight = FontWeight.Light, letterSpacing = 0.04.em,
    )
}

/** 카드: 반경 16 · 면(기본 `surface`, 시트 자리에서는 `group`을 넘긴다) · 테두리는 낮불만(`paneEdge`). 안은 세로 배치. */
@Composable
fun HandeCard(
    modifier: Modifier = Modifier,
    fill: Color? = null,
    stroke: Color? = null,
    lineWidth: Dp? = null,
    padding: Dp = 14.dp,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radius)
    Column(
        modifier
            .fillMaxWidth()
            .clip(shape)
            .background(fill ?: colors.surface)
            .border(lineWidth ?: colors.lineWidth, stroke ?: colors.paneEdge, shape)
            .padding(padding),
        content = content,
    )
}

/** 토스트 한 줄(「복사했습니다」 등): 토스트 면 + 진한 선 · 반경 20. 밝은 테마도 어두운 면이라 눈에 띈다. 사라짐은 호출처가(`NoticeHost`). */
@Composable
fun HandeToast(text: String, modifier: Modifier = Modifier) {
    val c = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radiusL)
    Box(
        modifier
            .padding(12.dp)
            .fillMaxWidth()
            .clip(shape)
            .background(c.toastBg)
            .border(c.lineWidth, c.lineStrong, shape)
            .padding(horizontal = 16.dp, vertical = 11.dp),
    ) {
        Text(text, color = c.toastFg, fontSize = 14.sp)
    }
}
