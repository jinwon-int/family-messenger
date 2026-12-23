// 말풍선 안의 링크 미리보기 카드(#683 2단계 · #690 v2 · 「A 둘레」 #1174). 어떤 글에 어떤 링크의 카드를 붙일지는 `MessageRow` 가 정한다.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.LinkPreviews
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeLine
import com.seoyoon_family.hande.ui.theme.HandeLineIcon
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.handeClickable

/**
 * 링크 카드: 제목 · 사이트 이름(응답 `site`, 비면 사이트 목록의 이름) · 본문 네 줄까지 · 그림(있으면, 높이 200 까지, 비율 유지). 누르면 말풍선의 원래 링크를 연다.
 * 화면에 보일 때(`LaunchedEffect` — LazyColumn 은 보이는 항목만 그린다) 한 번 묻고, 결과는 `LinkPreviews` 메모리 캐시. 없거나 실패면 아무것도 그리지 않는다.
 */
@Composable
internal fun LinkPreviewCard(link: String, previews: LinkPreviews, siteName: String, ink: BubbleInk, modifier: Modifier = Modifier) {
    val colors = LocalHandeColors.current
    val uriHandler = LocalUriHandler.current
    var card by remember(link) { mutableStateOf(previews.cachedCard(link)) }
    LaunchedEffect(link) { if (card == null) card = previews.card(link) }
    val c = card ?: return
    val imagePath = c.image
    var image by remember(imagePath) { mutableStateOf(imagePath?.let { previews.cachedImage(it) }) }
    LaunchedEffect(imagePath) { if (imagePath != null && image == null) image = previews.image(imagePath) }
    val shape = RoundedCornerShape(Hande.radiusM)
    Column(
        modifier
            .widthIn(max = 280.dp)
            .fillMaxWidth()
            .handeClickable(colors, shape, fill = ink.card, press = ink.tile, hint = Strings.linkPreviewOpen) { runCatching { uriHandler.openUri(link) } }
            .border(colors.lineWidth, ink.edge, shape)
            .padding(horizontal = 13.dp, vertical = 11.dp),
        verticalArrangement = Arrangement.spacedBy(11.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(11.dp)) {
            Box(Modifier.size(36.dp).background(ink.tile, RoundedCornerShape(Hande.radiusS)), contentAlignment = Alignment.Center) {
                HandeLineIcon(HandeLine.LINK, size = 18.dp, color = ink.soft)
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                val small: @Composable (String, Int, Modifier) -> Unit = { text, lines, place ->
                    if (text.isNotEmpty()) {
                        Text(text, place, color = ink.soft, fontSize = 13.sp, lineHeight = 18.sp, maxLines = lines, overflow = TextOverflow.Ellipsis)
                    }
                }
                if (c.title.isNotEmpty()) {
                    Text(
                        c.title, color = ink.text, fontSize = 15.sp, lineHeight = 21.sp, fontWeight = FontWeight.SemiBold, maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                small(c.site.ifEmpty { siteName }, 1, Modifier)
                small(c.description, 4, Modifier.padding(top = 2.dp))
            }
        }
        image?.let { bitmap ->
            val ratio = bitmap.width.toFloat() / bitmap.height
            Image(bitmap, contentDescription = null, Modifier.width(200.dp * ratio).aspectRatio(ratio).clip(RoundedCornerShape(Hande.radiusS)))
        }
    }
}
