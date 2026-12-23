// 첨부 말풍선(#366 C · #698 C2 · 「A 둘레」 #1174): 사진은 썸네일, 그 밖의 파일은 이름과 크기 줄. 여는 일은 방 화면이 한다(`RoomAttachments`).
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.AttachmentLabel
import com.seoyoon_family.hande.core.AttachmentThumbs
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.core.ThumbSource
import com.seoyoon_family.hande.core.ThumbnailSizing
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeLine
import com.seoyoon_family.hande.ui.theme.HandeLineIcon
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.handeClickable

/** 파일 줄: 그림 상자 · 이름(두 줄까지) · 크기. 여는 동안에는 크기 자리에 「여는 중…」. [modifier] = 말풍선의 면과 안쪽 여백. */
@Composable
internal fun FileRow(file: AttachmentLabel.Parts, ink: BubbleInk, opening: Boolean, modifier: Modifier) {
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(40.dp).background(ink.tile, RoundedCornerShape(Hande.radiusS)), contentAlignment = Alignment.Center) {
            HandeLineIcon(HandeLine.DOC, color = ink.text)
        }
        Column(Modifier.weight(1f, fill = false)) {
            FileName(file.name, ink.text)
            Text(if (opening) Strings.attachmentOpening else file.size, color = ink.soft, fontSize = 13.sp, lineHeight = 18.sp)
        }
    }
}

/** 두 줄에 안 들어가는 이름은 가운데를 줄인다(`AttachmentLabel.middle`) — 재어 보고 넘치면 보인 만큼으로 줄여 다시 잰다. 폭이나 글자 크기가 바뀌면 처음부터. */
@Composable
private fun FileName(name: String, color: Color) {
    var shown by remember(name, LocalConfiguration.current.screenWidthDp, LocalDensity.current.fontScale) { mutableStateOf(name) }
    Text(
        shown, color = color, fontSize = 15.sp, lineHeight = 21.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis,
        onTextLayout = { layout ->
            if (layout.hasVisualOverflow) {
                val next = AttachmentLabel.middle(name, layout.getLineEnd(layout.lineCount - 1, visibleEnd = true))
                // 줄어들 때만 바꾼다 — 더 줄일 수 없으면 `middle` 이 온 이름을 돌려주는데, 그것으로 되돌리면 끝없이 다시 잰다.
                if (next.length < shown.length) shown = next
            }
        },
    )
}

/**
 * 말풍선 사진 썸네일(#698 C2): 이 행이 그려질 때만(LazyColumn 의 보이는 항목) 이력에서 시도 여부·w/h 힌트를 읽고, 사진일 만하면 바이트를
 * 얻어 긴 변 360dp × density 로 디코드한다(`AttachmentThumbs` — 메모리 LRU 만, 디스크 없음). 힌트가 있으면 받기 전에 자리를 최종 크기로
 * 잡는다(#647). 사진이 아니거나 그릴 수 없거나 받지 못하면 [fallback](파일 줄). 누르면 [onClick] — 전체 화면 뷰어.
 */
@Composable
internal fun AttachmentThumbnail(thumb: ThumbSource, opening: Boolean, onClick: (() -> Unit)?, fallback: @Composable () -> Unit) {
    val colors = LocalHandeColors.current
    val density = LocalDensity.current.density
    var preview by remember(thumb.key) { mutableStateOf(AttachmentThumbs.cachedPreview(thumb.key)) }
    var bitmap by remember(thumb.key) { mutableStateOf(AttachmentThumbs.cached(thumb.key)) }
    var failed by remember(thumb.key) { mutableStateOf(AttachmentThumbs.knownNotImage(thumb.key)) }
    LaunchedEffect(thumb.key) {
        if (bitmap != null || failed) return@LaunchedEffect
        val p = AttachmentThumbs.preview(thumb)
        preview = p
        if (p == null || !p.candidate) {
            failed = true
            return@LaunchedEffect
        }
        val loaded = AttachmentThumbs.load(thumb, ThumbnailSizing.targetLongSidePx(density))
        if (loaded == null) failed = true else bitmap = loaded
    }
    val b = bitmap
    val p = preview
    val dims = when {
        failed -> null
        b != null -> ThumbnailSizing.box(b.width, b.height)
        p != null && p.candidate && p.w != null && p.h != null -> ThumbnailSizing.box(p.w, p.h)
        else -> null
    }
    if (dims == null) {
        fallback()
        return
    }
    val image = remember(b) { b?.asImageBitmap() }
    val shape = RoundedCornerShape(Hande.radiusL)
    Box(
        Modifier
            .size(dims.first.dp, dims.second.dp)
            .clip(shape)
            .background(colors.surface2)
            .then(if (onClick != null) Modifier.handeClickable(colors, shape, enabled = !opening, onClick = onClick) else Modifier)
            .semantics { contentDescription = Strings.attachmentPhoto },
        contentAlignment = Alignment.Center,
    ) {
        if (image != null) Image(image, contentDescription = null, Modifier.fillMaxSize().alpha(if (opening) 0.6f else 1f), contentScale = ContentScale.Fit)
    }
}
