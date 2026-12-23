// 시트의 틀(「A 둘레」, #1174): 머리(제목 · ✕) → 밀리는 본문 → 맨 아래 단추 줄. 웹 `styles.css` 「시트」 · iOS `SheetKit.swift` 와 같은 모양이고, 안에 놓는 조각은 SheetKit.kt 에 있다.
// 폭 600 미만은 화면 아래에 붙은 시트, 그 위는 가운데 카드다(Android 가 폰과 태블릿을 가르는 폭 — 웹은 720 이다).
// 닫는 일은 ✕ · 뒤로 · 바깥 누르기 · 쓸어내리기가 맡는다. 「닫기」 단추를 따로 두지 않는다.
// M3 `ModalBottomSheet` 를 쓰지 않는 까닭: 낮불(e-ink)에서도 미끄러지고, 넓은 화면의 가운데에 둘 수 없고, 아직 실험용이다.
package com.seoyoon_family.hande.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeColors
import com.seoyoon_family.hande.ui.theme.HandeLine
import com.seoyoon_family.hande.ui.theme.HandeTool
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/** 화면의 높이로 정하는 두 단계(웹 `max-height: 620px` · `480px`): 단추 줄의 틈을 줄이는 낮은 화면, 가로로 눕힌 폰. */
internal const val SHEET_LOW = 620
internal const val SHEET_LYING = 480

/**
 * 시트 하나. 높이는 내용만큼이고, 화면보다 길면 본문만 안에서 밀린다. 여는 쪽이 조건 안에 두고 [onClose] 에서 그 조건을 끈다.
 * 안의 단추로 닫을 때는 [content] · [foot] 이 받는 `close` 를 부른다 — 내려가는 움직임이 끝난 뒤 [onClose] 가 불린다(낮불은 바로).
 *
 * [wide] = 넓은 화면에서 520 대신 560(설정). [busy] = 하는 일이 끝날 때까지 어떤 방법으로도 닫히지 않는다. [scrolls] = false 면 본문을 밀지 않는다
 * (안의 조각이 스스로 민다). [tail] = 단추 줄이 있을 때 본문 아래의 틈. [notice] = 시트 위에 잠깐 뜨는 한 줄. [action] = ✕ 앞의 글자 단추 하나.
 */
@Composable
internal fun HandeSheet(
    title: String, onClose: () -> Unit, wide: Boolean = false, busy: Boolean = false, scrolls: Boolean = true, tail: Dp = 12.dp, notice: String? = null, onNoticeShown: () -> Unit = {},
    action: (@Composable (close: () -> Unit) -> Unit)? = null, foot: (@Composable ColumnScope.(close: () -> Unit) -> Unit)? = null,
    content: @Composable ColumnScope.(close: () -> Unit) -> Unit,
) {
    val colors = LocalHandeColors.current
    val scope = rememberCoroutineScope()
    val fling = with(LocalDensity.current) { 600.dp.toPx() }
    // 화면을 돌려 다시 그릴 때는 처음부터 올라와 있다.
    var up by rememberSaveable { mutableStateOf(false) }
    val move = remember { SheetMove(scope, risen = if (up || colors.isDay) 1f else 0f) }
    SideEffect {
        move.still = colors.isDay
        move.busy = busy
        move.onClose = onClose
        move.fling = fling
    }
    LaunchedEffect(move) {
        up = true
        move.risen.animateTo(1f, tween(220))
    }
    val screen = LocalConfiguration.current
    val card = screen.screenWidthDp >= 600
    val height = screen.screenHeightDp
    Dialog(onDismissRequest = move::close, DialogProperties(dismissOnClickOutside = false, usePlatformDefaultWidth = true, decorFitsSystemWindows = false)) {
        SheetWindow(lightBars = colors.bg.luminance() > 0.5f, onEscape = move::close)
        BoxWithConstraints(Modifier.fillMaxSize()) {
            // 뒤의 가림막. 누르면 닫히지만 보조기기에는 내보내지 않는다(✕ 가 그 일을 한다).
            Box(Modifier.fillMaxSize().drawBehind { drawRect(colors.backdrop, alpha = move.shown) }.pointerInput(move) { detectTapGestures { move.close() } })
            val top = maxOf(52.dp, WindowInsets.safeDrawing.asPaddingValues().calculateTopPadding() + 8.dp)
            val place = if (card) {
                val gap = if (height <= SHEET_LYING) 8.dp else 28.dp
                Modifier
                    .align(Alignment.Center)
                    .windowInsetsPadding(WindowInsets.safeDrawing.union(WindowInsets(left = 16.dp, top = gap, right = 16.dp, bottom = gap)))
                    .widthIn(max = if (wide) 560.dp else 520.dp)
                    .heightIn(max = 844.dp)
            } else {
                Modifier.align(Alignment.BottomCenter).heightIn(max = minOf(792.dp, maxHeight - top))
            }
            val pull = rememberDraggableState { move.pull(it) }
            // 면은 시스템 막대와 자판의 뒤까지 이어지고, 맨 아래 조각만 그 위에 선다. 가운데 카드는 이미 막대와 자판을 비켜 서 있다.
            val under = WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom)
            val floor: (Dp) -> Modifier = { least -> if (card) Modifier.padding(bottom = least) else Modifier.windowInsetsPadding(under.union(WindowInsets(bottom = least))) }
            Column(
                place
                    .fillMaxWidth()
                    .onSizeChanged { move.height = it.height }
                    .graphicsLayer {
                        if (card) {
                            alpha = move.risen.value
                            translationY = (1f - move.risen.value) * 24.dp.toPx()
                        } else {
                            translationY = (1f - move.risen.value) * size.height + move.pulled
                        }
                    }
                    .sheetFace(colors, card)
                    .pointerInput(Unit) {} // 시트의 빈 곳을 누른 것이 뒤의 가림막에 닿지 않게.
                    .then(
                        if (card || colors.isDay) Modifier
                        else Modifier.nestedScroll(move).draggable(pull, Orientation.Vertical, onDragStopped = { move.release(it) }),
                    )
                    .semantics { paneTitle = title }
                    .then(if (card) Modifier else Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))),
            ) {
                SheetHead(title, card, action, move::close)
                val side = if (card) 28.dp else 20.dp
                Column(
                    Modifier
                        .weight(1f, fill = false)
                        .fillMaxWidth()
                        .then(if (scrolls) Modifier.verticalScroll(rememberScrollState()) else Modifier)
                        .then(if (foot == null) floor(28.dp) else Modifier.padding(bottom = tail))
                        .padding(start = side, top = 4.dp, end = side),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                ) { content(move::close) }
                if (foot != null) {
                    Column(
                        Modifier
                            .fillMaxWidth()
                            .then(floor(if (height <= SHEET_LOW) 12.dp else if (card) 26.dp else 24.dp))
                            .padding(start = side, top = if (height <= SHEET_LYING) 8.dp else 12.dp, end = side),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) { foot(move::close) }
                }
            }
            Box(Modifier.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.safeDrawing).widthIn(max = 560.dp)) { NoticeHost(notice, onNoticeShown) }
        }
    }
}

/** 머리: 제목 · (글자 단추 하나) · ✕. */
@Composable
private fun SheetHead(title: String, card: Boolean, action: (@Composable (close: () -> Unit) -> Unit)?, close: () -> Unit) {
    val colors = LocalHandeColors.current
    Row(
        Modifier.fillMaxWidth().then(if (card) Modifier.padding(start = 28.dp, top = 16.dp, end = 14.dp, bottom = 6.dp) else Modifier.padding(start = 20.dp, top = 12.dp, end = 8.dp, bottom = 4.dp)),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, Modifier.weight(1f).semantics { heading() }, color = colors.text, fontSize = 20.sp, lineHeight = 27.sp, fontWeight = FontWeight.Bold)
        action?.invoke(close)
        HandeTool(HandeLine.CLOSE, Strings.close, color = colors.text2, icon = 22.dp, onClick = close)
    }
}

/**
 * 시트의 면과 테두리. 뒤를 가리지 않는 낮불은 굵은 먹 선(2)으로 가르고, 볕은 뒤가 어두워지므로 선이 없다. 화면 아래에 붙은 시트는 아랫변을 화면 밖으로
 * 내보내 세 변만 보인다.
 */
private fun Modifier.sheetFace(colors: HandeColors, card: Boolean): Modifier {
    val radius = Hande.radiusL
    val shape = if (card) RoundedCornerShape(radius) else RoundedCornerShape(topStart = radius, topEnd = radius)
    val width = if (colors.isDay) 2.dp else if (colors.edgeGlow != null) 1.dp else 0.dp
    val face = clip(shape).background(colors.surfaceRaised)
    if (width == 0.dp) return face
    return face.drawWithContent {
        drawContent()
        val w = width.toPx()
        val below = if (card) 0f else 2 * radius.toPx()
        drawRoundRect(colors.line, Offset(w / 2f, w / 2f), Size(size.width - w, size.height - w + below), CornerRadius(radius.toPx() - w / 2f), Stroke(w))
    }
}

/**
 * 시트의 움직임: 얼마나 올라왔는가([risen], 0~1)와 손가락을 따라 얼마나 내려왔는가([pulled], px). 낮불([still])은 늘 제자리에 있다.
 * 본문이 맨 위에 닿은 뒤에도 아래로 끌면 그 나머지로 시트가 내려오고, 다시 위로 밀면 시트부터 제자리로 돌아간다.
 */
private class SheetMove(private val scope: CoroutineScope, risen: Float) : NestedScrollConnection {
    val risen = Animatable(risen)
    var pulled by mutableFloatStateOf(0f)
        private set
    var still = false
    var busy = false
    var onClose: () -> Unit = {}
    /** 이보다 빠르게(px/초) 쓸어내리면 닫는다. */
    var fling = 0f
    var height = 0
    private var leaving = false
    private var settling: Job? = null

    /** 뒤의 가림막이 얼마나 짙은가(0~1). */
    val shown: Float get() = risen.value * (1f - if (height > 0) (pulled / height).coerceIn(0f, 1f) else 0f)

    fun close() {
        if (busy || leaving) return
        if (still) return onClose()
        leaving = true
        settling?.cancel()
        scope.launch {
            risen.animateTo(0f, tween(180))
            onClose()
        }
    }

    /** 손가락을 따라 [by] 만큼 옮기고, 실제로 옮긴 만큼을 돌려준다. */
    fun pull(by: Float): Float {
        if (busy || leaving) return 0f
        settling?.cancel()
        val to = (pulled + by).coerceAtLeast(0f)
        return (to - pulled).also { pulled = to }
    }

    /** 손을 뗐다: 세게 쓸었거나 셋 중 하나 넘게 내려왔으면 닫고, 아니면 제자리로. */
    fun release(speed: Float) {
        if (pulled == 0f || leaving) return
        if (speed > fling || pulled > height / 3f) return close()
        settling = scope.launch { animate(pulled, 0f, animationSpec = tween(160)) { value, _ -> pulled = value } }
    }

    override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset =
        if (source == NestedScrollSource.UserInput && available.y < 0f && pulled > 0f) Offset(0f, pull(available.y)) else Offset.Zero

    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset =
        if (source == NestedScrollSource.UserInput && available.y > 0f) Offset(0f, pull(available.y)) else Offset.Zero

    override suspend fun onPreFling(available: Velocity): Velocity {
        if (pulled == 0f) return Velocity.Zero
        release(available.y)
        return available
    }
}
