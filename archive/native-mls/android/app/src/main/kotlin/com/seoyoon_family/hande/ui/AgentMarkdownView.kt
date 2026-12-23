// 에이전트 글의 마크다운 표시(#887 · 「A 둘레」 #1174) — 웹 `ui.js markdownBlock` · `styles.css .body.md`, iOS `MarkdownViews.swift` 와 같은 구성.
// 파서(`core/AgentMarkdown`)가 돌려준 문자열을 Text 로만 그린다: 받은 글을 HTML·그림으로 해석하지 않고, 링크는 파서가 걸러 준 http(s) 주소뿐이다.
// 제목 · 표 · 코드가 있는 글은 늘 보고서 카드(`AgentReportCard.kt`)라 말풍선에는 문단 · 목록 · 인용 · 구분선 · 「직접 답변」만 온다.
// 큰 글자 설정에서 잘리지 않게 높이를 고정하지 않는다(#886) — 글자 크기는 sp, 간격만 dp.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.AgentMarkdown
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.core.TableColumns
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeType
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import kotlin.math.roundToInt

/** 보고서의 제목 글자 — 카드 맨 위 제목과 본문의 1단계 제목. */
internal val ReportTitle: TextStyle = HandeType.bubble.copy(fontSize = 20.sp, lineHeight = 27.sp, fontWeight = FontWeight.Bold)

/**
 * 서식 글의 블록을 위에서 아래로. [ink] = 놓인 면의 색 한 벌.
 * [report] = 보고서 카드의 본문: 간격이 넓고, 코드 블록은 「코드 N줄」 뒤로 접힌다. [side] = 블록마다 두는 좌우 여백 — 옆으로 미는 표만 카드 끝까지 닿는다.
 * [base] = 문단과 목록의 글자(질문 카드는 질문을 굵게, 선택지에 딸린 글을 작게 쓴다).
 * 블록마다 그릴 글은 `remember` 로 붙잡는다(긴 대화에서 다시 그릴 때마다 줄 안 서식을 다시 나누지 않게).
 */
@Composable
internal fun AgentMarkdownBody(
    blocks: List<AgentMarkdown.Block>, ink: BubbleInk, modifier: Modifier = Modifier, report: Boolean = false, side: Dp = 0.dp, base: TextStyle = HandeType.bubble,
) {
    Column(modifier) {
        blocks.forEachIndexed { index, block ->
            if (index > 0) Spacer(Modifier.height(gapAbove(blocks[index - 1], block, report)))
            val place = Modifier.padding(horizontal = side)
            when (block) {
                is AgentMarkdown.Block.Heading -> Text(
                    remember(block, ink) { inlineText(block.text, ink) }, place.semantics { heading() }, color = ink.text,
                    style = if (block.level == 1) ReportTitle else base.copy(fontWeight = FontWeight.Bold),
                )
                is AgentMarkdown.Block.Paragraph -> Text(remember(block, ink) { inlineText(block.text, ink) }, place, color = ink.text, style = base)
                is AgentMarkdown.Block.Items -> Column(place, verticalArrangement = Arrangement.spacedBy(if (report) 4.dp else 0.dp)) {
                    for (item in block.items) ItemLine(item, ink, report, base)
                }
                is AgentMarkdown.Block.Quote -> Text(
                    remember(block, ink) { inlineText(block.text, ink) },
                    place.then(if (report) Modifier.fillMaxWidth() else Modifier).clip(InsetShape).background(ink.quote).padding(horizontal = 14.dp, vertical = 10.dp),
                    color = ink.text, style = base.copy(fontSize = 15.sp, lineHeight = 24.sp),
                )
                is AgentMarkdown.Block.Ask -> Text(remember(block, ink) { askLine(block.text, ink) }, place, color = ink.text, style = base)
                AgentMarkdown.Block.Rule -> Box(place.fillMaxWidth().height(LocalHandeColors.current.lineWidth).background(ink.rule))
                is AgentMarkdown.Block.Code -> Box(place) { if (report) FoldedCode(block.text, ink) else CodeBlock(block.text, ink) }
                is AgentMarkdown.Block.Table -> TableBlock(block, ink, side)
            }
        }
    }
}

/** 블록 위의 빈자리. 말풍선에서는 문단과 그 아래 목록이 한 덩어리라 띄우지 않는다. */
private fun gapAbove(previous: AgentMarkdown.Block, block: AgentMarkdown.Block, report: Boolean): Dp {
    val usual = if (report) 12.dp else 8.dp
    return when {
        block is AgentMarkdown.Block.Heading -> usual + 4.dp
        !report && previous is AgentMarkdown.Block.Paragraph && block is AgentMarkdown.Block.Items -> 0.dp
        else -> usual
    }
}

/** 본문 안의 네모(인용 · 코드). */
private val InsetShape = RoundedCornerShape(Hande.radiusS)

/** 목록 한 줄: 점이나 번호, 그 옆의 글. 단계(0~4)마다 19 들여 쓴다. 점은 글자 크기를 따라 자라고 첫 줄 가운데에 온다. */
@Composable
private fun ItemLine(item: AgentMarkdown.Item, ink: BubbleInk, report: Boolean, base: TextStyle) {
    val gap = if (report) 10.dp else if (item.marker == null) 8.dp else 5.dp
    Row(Modifier.padding(start = (19 * item.level).dp), horizontalArrangement = Arrangement.spacedBy(gap)) {
        val marker = item.marker
        if (marker == null) {
            val (line, dot) = with(LocalDensity.current) { base.lineHeight.toDp() to 5.sp.toDp() }
            Box(Modifier.height(line), contentAlignment = Alignment.Center) { Box(Modifier.size(dot).background(ink.soft, CircleShape)) }
        } else {
            Text(
                marker, if (report) Modifier.widthIn(min = 14.dp) else Modifier, color = if (report) ink.soft else ink.text,
                style = if (report) base.copy(fontWeight = FontWeight.SemiBold) else base,
            )
        }
        Text(remember(item, ink) { inlineText(item.text, ink) }, Modifier.weight(1f, fill = false), color = ink.text, style = base)
    }
}

// ---- 코드 ----

/** 보고서의 코드: 「코드 N줄」 뒤로 접혀 있다. 펼침은 그려진 동안만 기억한다(웹 `<details>` 와 같이 저장하지 않는다). */
@Composable
private fun FoldedCode(text: String, ink: BubbleInk) {
    var open by remember(text) { mutableStateOf(false) }
    val lines = if (text.isEmpty()) 0 else text.count { it == '\n' } + 1
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Disclosure(Strings.reportCode(lines), open) { open = !open }
        if (open) CodeBlock(text, ink)
    }
}

/**
 * 코드 블록: 고정폭 · 줄바꿈 없이 그대로 · 자리보다 넓으면 그 안에서 옆으로 민다.
 * 넘치지 않는 블록은 스크롤을 켜지 않는다 — 그래야 그 위에서 시작한 「밀어서 답장」(#880)이 그대로 동작한다.
 */
@Composable
private fun CodeBlock(text: String, ink: BubbleInk) {
    val scroll = rememberScrollState()
    Box(
        Modifier
            .clip(InsetShape)
            .background(ink.code)
            .border(LocalHandeColors.current.lineWidth, ink.edge, InsetShape)
            // maxValue 는 첫 배치 전에는 Int.MAX_VALUE — 재어 본 뒤 실제로 넘칠 때만 켠다.
            .horizontalScroll(scroll, enabled = scroll.maxValue in 1 until Int.MAX_VALUE)
            .padding(horizontal = 16.dp, vertical = 14.dp),
    ) { Text(text, color = ink.text, softWrap = false, fontFamily = FontFamily.Monospace, fontSize = 13.sp, lineHeight = 21.sp) }
}

// ---- 줄 안 서식 ----

/** 글 한 덩어리(문단·제목·목록 항목·인용·표 칸) → 서식과 링크를 입힌 글. 토막 나누기는 `AgentMarkdown.runs`(순수 로직, JVM 테스트). */
internal fun inlineText(text: String, ink: BubbleInk): AnnotatedString = buildAnnotatedString { appendRuns(text, ink) }

/** 「직접 답변」(#913): 라벨과 질문을 한 글로 이어 그린다. 질문은 굵게 밑줄이고, 줄 안 코드는 고정폭 그대로다. */
private fun askLine(text: String, ink: BubbleInk): AnnotatedString = buildAnnotatedString {
    withStyle(SpanStyle(fontWeight = FontWeight.Bold, color = ink.label)) { append(Strings.directAnswerLabel) }
    append(' ')
    appendRuns(text, ink, ask = true)
}

private fun AnnotatedString.Builder.appendRuns(text: String, ink: BubbleInk, ask: Boolean = false) {
    for (run in AgentMarkdown.runs(text)) {
        if (run.text.isEmpty()) continue
        val start = length
        if (run.code) {
            // 코드의 면이 글자에 붙지 않게 양옆에 줄이 갈라지지 않는 빈칸을 하나씩 둔다. 빈칸은 본문 글꼴이다(고정폭 빈칸은 너무 넓다).
            append(CODE_EDGE)
            withStyle(SpanStyle(fontFamily = FontFamily.Monospace)) { append(run.text) }
            append(CODE_EDGE)
        } else {
            append(run.text)
        }
        if (ask || run.strong || run.em || run.del || run.code) {
            addStyle(
                SpanStyle(
                    fontWeight = if (ask || run.strong) FontWeight.Bold else null,
                    fontStyle = if (run.em) FontStyle.Italic else null,
                    textDecoration = when {
                        ask && run.del -> TextDecoration.combine(listOf(TextDecoration.Underline, TextDecoration.LineThrough))
                        ask -> TextDecoration.Underline
                        run.del -> TextDecoration.LineThrough
                        else -> null
                    },
                    color = if (run.del) ink.soft else Color.Unspecified,
                    background = if (run.code) ink.code else Color.Unspecified,
                ),
                start, length,
            )
        }
        run.href?.let { href ->
            // 평문 말풍선의 링크와 같은 모양(밑줄). 취소선 안의 링크는 두 줄을 함께 긋는다.
            val line = if (run.del) TextDecoration.combine(listOf(TextDecoration.Underline, TextDecoration.LineThrough)) else TextDecoration.Underline
            addLink(LinkAnnotation.Url(href, TextLinkStyles(SpanStyle(textDecoration = line))), start, length)
        }
    }
}

private const val CODE_EDGE = "\u00A0"

// ---- 표 ----

/** 표 한 칸의 오른쪽 빈자리 — 다음 칸과의 사이다. */
private val CellGap = 12.dp

/**
 * 표(#887 2단계): 테두리와 세로줄 없이 줄 사이의 선만. 칸 폭은 `TableColumns` 가 정하고, 줄 높이는 그 줄에서 가장 큰 칸이다(#886 — 높이를 고정하지 않는다).
 * 네 칸까지는 자리 안에 맞추고, 다섯 칸부터는 넓게 놓고 옆으로 민다 — 이때는 카드 오른쪽 끝까지 이어져 더 있음을 보인다.
 */
@Composable
private fun TableBlock(table: AgentMarkdown.Block.Table, ink: BubbleInk, side: Dp) {
    val columns = table.header.size
    // 머리 줄 + 본문 줄. 파서가 모든 줄을 머리 폭에 맞춰 주므로(`normalize`) 칸 수는 줄마다 같다.
    val cells = remember(table, ink) { (listOf(table.header) + table.rows).map { row -> row.map { inlineText(it, ink) } } }
    val wide = TableColumns.scrolls(columns)
    val scroll = rememberScrollState()
    // 쓸 수 있는 폭. 옆으로 미는 안쪽은 폭 제한이 없어 알 수 없으므로 바깥에서 받은 제한을 적어 두고 안쪽 배치가 읽는다
    // (같은 배치 단계에서 바깥이 먼저 재어지므로 값은 늘 최신이고, 제한이 바뀌면 안쪽도 다시 잰다).
    var available by remember { mutableIntStateOf(0) }
    Layout(
        content = { cells.forEachIndexed { r, row -> row.forEachIndexed { c, text -> TableCell(text, header = r == 0, first = c == 0, ink) } } },
        modifier = Modifier
            .padding(start = side, end = if (wide) 0.dp else side)
            .fillMaxWidth()
            .layout { measurable, constraints ->
                available = constraints.maxWidth
                val placeable = measurable.measure(constraints)
                layout(placeable.width, placeable.height) { placeable.place(0, 0) }
            }
            .then(if (wide) Modifier.horizontalScroll(scroll, enabled = scroll.maxValue in 1 until Int.MAX_VALUE).padding(end = side) else Modifier),
    ) { measurables, _ ->
        val rows = measurables.size / columns
        val total = if (wide) {
            maxOf(available - side.roundToPx(), (TableColumns.WIDE.dp * columns).roundToPx())
        } else {
            maxOf(available, ((CellGap * 2) * columns).roundToPx())
        }
        val ideal = List(columns) { c -> (0 until rows).maxOf { r -> measurables[r * columns + c].maxIntrinsicWidth(Constraints.Infinity) }.toDouble() }
        // 칸의 끝을 더해 가며 반올림한다 — 칸마다 반올림하면 합이 어긋난다.
        val edges = TableColumns.widths(ideal, total.toDouble()).runningFold(0.0) { sum, width -> sum + width }.map { it.roundToInt() }
        val widths = IntArray(columns) { edges[it + 1] - edges[it] }
        val heights = IntArray(rows) { r -> (0 until columns).maxOf { c -> measurables[r * columns + c].minIntrinsicHeight(widths[c]) } }
        val placeables = measurables.mapIndexed { i, m -> m.measure(Constraints.fixed(widths[i % columns], heights[i / columns])) }
        layout(edges.last(), heights.sum()) {
            var y = 0
            for (r in 0 until rows) {
                for (c in 0 until columns) placeables[r * columns + c].place(edges[c], y)
                y += heights[r]
            }
        }
    }
}

/** 표의 한 칸: 글과 그 아래 선. 머리는 작은 보조 글자에 진한 선, 본문의 첫 칸은 굵게. */
@Composable
private fun TableCell(text: AnnotatedString, header: Boolean, first: Boolean, ink: BubbleInk) {
    val width = LocalHandeColors.current.lineWidth
    Box(
        Modifier
            .drawBehind {
                val line = width.toPx()
                drawRect(if (header) ink.ruleStrong else ink.rule, topLeft = Offset(0f, size.height - line), size = Size(size.width, line))
            }
            .padding(top = if (header) 0.dp else 10.dp, bottom = if (header) 8.dp else 10.dp, end = CellGap),
    ) {
        Text(
            text, color = if (header) ink.soft else ink.text,
            style = HandeType.bubble.copy(
                fontSize = if (header) 13.sp else 15.sp, lineHeight = if (header) 18.sp else 22.5.sp,
                fontWeight = if (header || first) FontWeight.SemiBold else FontWeight.Normal,
            ),
        )
    }
}
