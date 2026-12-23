// 「내 차례」 카드(「A 둘레」, #1174): 에이전트의 질문 · 알림 봇의 확인 요청 · 허락 요청. 질문 글과 고를 것이 카드 한 장에 함께 있고, 답하면 보통 말풍선으로 돌아간다.
// 무엇을 담을지는 `core/MessageShape`(JVM 테스트)가, 카드의 면 · 폭 · 꾹 누르기는 줄(`MessageRow.kt`)이 정한다. 여기는 조각을 그린다 — 웹 `styles.css .turn-card` ·
// iOS `TurnCards.swift` 와 같은 모양이다.
// 불색은 누를 것에만 쓴다: 보내기와 답 쓰기는 `primary`(낮불에서 주황이 남는 자리), 알약 · 고른 칸 · 허락은 `accent`(낮불은 먹).
// 큰 글자(150% 이상)에서는 옆으로 놓던 것을 위아래로 놓는다: 알약과 종류, 「권장」과 선택지 글, 두 단추, 허락의 이름과 값.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.AgentApproval
import com.seoyoon_family.hande.core.AgentChoices
import com.seoyoon_family.hande.core.AgentMarkdown
import com.seoyoon_family.hande.core.AgentQuestion
import com.seoyoon_family.hande.core.MessageShape
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.ButtonKind
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeButton
import com.seoyoon_family.hande.ui.theme.HandeType
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.handeChoosable
import com.seoyoon_family.hande.ui.theme.handeClickable

/** 답을 기다리는 글 하나에 방 화면이 주는 것: 고른 것과 잠금, 누르면 할 일. */
internal class TurnDesk(
    /** 질문의 관리번호(규격 AGENT-CHOICES-V1.md §10.1). 번호로 답하지 않는 옛 질문이면 null. */
    val number: Long?,
    /** 고르고 답할 수 있는가. 참여 전 · 멈춘 방 · 답을 보내는 동안에는 잠긴다. */
    val enabled: Boolean,
    val sending: Boolean,
    val picked: List<Int>,
    /** 지금 보내고 있는 허락 답(허락 = true). 없으면 null. */
    val decided: Boolean?,
    val inView: TurnCardsInView,
    val onPick: (Int) -> Unit,
    val onSend: () -> Unit,
    val onDismiss: () -> Unit,
    val onWrite: () -> Unit,
    val onDecide: (Boolean) -> Unit,
)

/**
 * 답을 기다리는 카드 한 장. [modifier] = 카드의 폭과 면. [linked] = 알림 봇의 글에 누를 수 있는 링크를 입힌다(에이전트의 글은 서식을 푼다).
 * [alert] = 알림 카드의 안쪽 — 알림의 질문은 알림 글까지 한 장이다. [preview] = 글 아래의 링크 카드.
 */
@Composable
internal fun TurnCard(
    shape: MessageShape, desk: TurnDesk, service: Boolean, ink: BubbleInk, linked: (String) -> AnnotatedString, modifier: Modifier,
    alert: @Composable () -> Unit, preview: @Composable () -> Unit,
) {
    val number = desk.number?.let(Strings::questionNumber)
    when (val turn = shape.turn) {
        is MessageShape.Turn.Choices -> CardFrame(Strings.choiceKind(turn.card.choices.mode, service), number, service, modifier) {
            if (shape.alertAsks) {
                alert()
            } else {
                QuestionText(shape, ink, linked)
                if (shape.text == null) preview()
            }
            ChoiceList(shape, turn.card.choices, desk, service, ink, linked)
            remember(shape) { shape.belowText() }?.let { CardWords(it, ink, HandeType.bubble, linked) }
            AnswerActions(desk, service, Strings.choiceSendButton(desk.picked.size, desk.sending), ready = desk.picked.isNotEmpty(), onAnswer = desk.onSend)
            CardSkills(shape)
        }
        is MessageShape.Turn.Ask -> CardFrame(Strings.choiceAskKind, number, service, modifier) {
            QuestionText(shape, ink, linked)
            AnswerActions(desk, service, Strings.choiceAskWrite, ready = true, hint = Strings.choiceAskHint, onAnswer = desk.onWrite)
            CardSkills(shape)
        }
        is MessageShape.Turn.Approval -> {
            val request = turn.status.request
            CardFrame(Strings.approvalKind, Strings.approvalNumber(request.number), service, modifier) {
                ApprovalDetails(request)
                TurnActions(main = { DecisionButton(request, true, desk, it) }, other = { DecisionButton(request, false, desk, it) })
            }
        }
        null -> {}
    }
}

@Composable
private fun CardFrame(kind: String, number: String?, service: Boolean, modifier: Modifier, content: @Composable ColumnScope.() -> Unit) {
    val top = if (service) 14.dp else 16.dp
    Column(
        modifier.padding(start = 18.dp, top = top, end = 18.dp, bottom = 18.dp),
        verticalArrangement = Arrangement.spacedBy(if (service) 10.dp else 12.dp),
    ) {
        CardHead(kind, number)
        content()
    }
}

/** 카드의 첫 줄: 「내 차례」 · 종류 · 번호. */
@Composable
private fun CardHead(kind: String, number: String?) {
    val colors = LocalHandeColors.current
    val words: @Composable () -> Unit = {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(kind, Modifier.weight(1f), color = colors.text2, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold)
            if (number != null) Text(number, color = colors.text2, fontSize = 13.sp, lineHeight = 18.sp, maxLines = 1, softWrap = false, style = Figures)
        }
    }
    val spoken = Modifier.semantics(mergeDescendants = true) { heading() }
    if (bigText()) {
        Column(spoken, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            TurnPill()
            words()
        }
    } else {
        Row(spoken, horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            TurnPill()
            words()
        }
    }
}

/** 자릿수가 달라도 폭이 같은 숫자. */
internal val Figures: TextStyle = HandeType.bubble.copy(fontFeatureSettings = "tnum")

/** 스킬 칩은 글이 있는 곳에 붙는다 — 보고서가 아닌 질문은 글이 카드 안에 있다. */
@Composable
private fun CardSkills(shape: MessageShape) {
    if (shape.report == null && shape.text == null && shape.skills.isNotEmpty()) AgentSkillChips(shape.skills)
}

// ---- 질문 글 ----

/** 묻는 문장만 굵고 둘레의 글은 한 단계 옅다 — 묻는 문장이 따로 없으면 모두 본문 그대로다. */
@Composable
private fun QuestionText(shape: MessageShape, ink: BubbleInk, linked: (String) -> AnnotatedString) {
    val texts = remember(shape) { shape.questionTexts() }
    if (texts.isEmpty()) return
    val around = if (texts.any { it.question }) ink.copy(text = ink.soft) else ink
    Column(Modifier.padding(vertical = 2.dp)) {
        texts.forEachIndexed { i, text ->
            if (i > 0) Spacer(Modifier.height(if (joined(texts[i - 1], text)) 6.dp else 12.dp))
            CardWords(text, if (text.question) ink else around, if (text.question) AskingStyle else HandeType.bubble, linked)
        }
    }
}

private val AskingStyle = HandeType.bubble.copy(fontWeight = FontWeight.Bold)

/** 질문과 바로 이어지는 문단은 한 문단처럼 붙는다. */
private fun joined(above: MessageShape.CardText, below: MessageShape.CardText): Boolean {
    fun paragraph(block: AgentMarkdown.Block?) = block is AgentMarkdown.Block.Paragraph
    return (above.question || below.question) &&
        above.blocks.let { it == null || paragraph(it.lastOrNull()) } && below.blocks.let { it == null || paragraph(it.firstOrNull()) }
}

@Composable
private fun CardWords(text: MessageShape.CardText, ink: BubbleInk, style: TextStyle, linked: (String) -> AnnotatedString) {
    val blocks = text.blocks
    if (blocks != null) {
        AgentMarkdownBody(blocks, ink, base = style)
    } else {
        Text(remember(text.plain, linked) { linked(text.plain) }, color = ink.text, style = style)
    }
}

// ---- 선택지 ----

/** 위에 가로선만 그은 줄들. 줄 전체를 누르고, 글 속의 링크와 들여쓴 글은 누르는 줄 아래에 둔다. */
@Composable
private fun ChoiceList(shape: MessageShape, choices: AgentChoices, desk: TurnDesk, service: Boolean, ink: BubbleInk, linked: (String) -> AnnotatedString) {
    val colors = LocalHandeColors.current
    val one = choices.mode == AgentChoices.Mode.ONE
    // 딸린 글은 선택지 글의 왼쪽 끝에 맞춘다(칸 22 · 번호 10 은 글자를 따라 자란다). 큰 글자에서는 폭을 아낀다.
    val under = if (bigText()) 0.dp else with(LocalDensity.current) { 32.sp.toDp() } + 24.dp
    Column(if (one) Modifier.selectableGroup() else Modifier) {
        for (item in choices.items) {
            val label = remember(item, shape.agent, ink, linked) {
                AgentQuestion.shownLabel(item.label).let { if (shape.agent) inlineText(it, ink) else linked(it) }
            }
            HorizontalDivider(thickness = colors.lineWidth, color = if (service) colors.sheetLine else colors.agentInner)
            ChoiceRow(item.number, label.text, item.number in choices.recommendedNumbers, item.number in desk.picked, one, desk.enabled, ink) {
                desk.onPick(item.number)
            }
            val links = remember(label) { linksIn(label) }
            val note = remember(shape, item) { shape.noteUnder(item.number) }
            if (links != null || note != null) {
                Column(Modifier.padding(start = under, bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (links != null) Text(links, color = ink.soft, style = NoteStyle)
                    if (note != null) CardWords(note, ink.copy(text = ink.soft), NoteStyle, linked)
                }
            }
        }
    }
}

private val ChoiceStyle = HandeType.bubble.copy(lineHeight = 22.4.sp)
private val NoteStyle = HandeType.bubble.copy(fontSize = 15.sp, lineHeight = 23.sp)

/** 선택지 글에 든 링크들을 「 · 」로 이은 한 줄 — 줄 전체가 단추라서 그 안에서는 누를 수 없다. 링크가 없으면 null. */
private fun linksIn(label: AnnotatedString): AnnotatedString? {
    val links = label.getLinkAnnotations(0, label.length)
    if (links.isEmpty()) return null
    return buildAnnotatedString {
        links.forEachIndexed { i, link ->
            if (i > 0) append(" · ")
            val start = length
            append(label.text.substring(link.start, link.end))
            when (val target = link.item) {
                is LinkAnnotation.Url -> addLink(target, start, length)
                is LinkAnnotation.Clickable -> addLink(target, start, length)
            }
        }
    }
}

/** 선택지 한 줄: 고르는 칸 · 번호 · 글 · 「권장」. 잠기면 고르지 않은 줄만 꺼지고, 고른 줄은 그대로 남는다. */
@Composable
private fun ChoiceRow(number: Int, text: String, recommended: Boolean, picked: Boolean, one: Boolean, enabled: Boolean, ink: BubbleInk, onClick: () -> Unit) {
    val colors = LocalHandeColors.current
    val big = bigText()
    val off = !enabled && !picked
    val pill: @Composable () -> Unit = {
        // 낮불의 옅은 면은 투명이라 선으로 묶는다.
        TurnPill(Strings.choiceRecommended, colors.recText, colors.accentSoft, line = if (colors.isDay) colors.recText else Color.Transparent)
    }
    Row(
        Modifier
            .fillMaxWidth()
            .outset(10.dp)
            .handeChoosable(colors, RoundedCornerShape(Hande.radiusS), picked, one, enabled, onClick)
            .semantics { contentDescription = Strings.choiceRowLabel(number, text, recommended) }
            .heightIn(min = 48.dp)
            .padding(horizontal = 10.dp, vertical = 9.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        PickMark(round = one, picked, off)
        Text(
            "$number", Modifier.widthIn(min = 10.dp), color = if (off) colors.disabledFg else ink.soft, lineHeight = ChoiceStyle.lineHeight,
            fontWeight = FontWeight.SemiBold, style = Figures,
        )
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (big && recommended) pill()
            Text(text, color = if (off) colors.disabledFg else ink.text, style = ChoiceStyle)
        }
        if (!big && recommended) pill()
    }
}

/** 고르는 칸 22: 하나만이면 동그라미에 점, 여러 개면 네모에 체크. 글자를 따라 자라고, 잠기면 점선이다. */
@Composable
private fun PickMark(round: Boolean, picked: Boolean, off: Boolean) {
    val colors = LocalHandeColors.current
    // 칸 안은 밤에는 카드와 같은 면, 볕과 낮불에는 흰 면이다.
    val paper = if (colors.edgeGlow == null) colors.surface else colors.agentSoft
    Canvas(Modifier.size(with(LocalDensity.current) { 22.sp.toDp() })) {
        val unit = size.width / 22f
        val edge = Stroke(2f * unit, pathEffect = if (off) PathEffect.dashPathEffect(floatArrayOf(4f * unit, 3f * unit)) else null)
        val line = if (picked) colors.accent else colors.lineStrong
        if (round) {
            drawCircle(paper)
            drawCircle(line, radius = 10f * unit, style = edge)
            if (picked) drawCircle(colors.accent, radius = 5f * unit)
        } else if (picked) {
            drawRoundRect(colors.accent, cornerRadius = CornerRadius(5f * unit))
            drawPath(checkMark(inset = 2f * unit, side = 18f * unit), paper)
        } else {
            drawRoundRect(paper, cornerRadius = CornerRadius(5f * unit))
            drawRoundRect(line, Offset(unit, unit), Size(20f * unit, 20f * unit), CornerRadius(4f * unit), edge)
        }
    }
}

private fun checkMark(inset: Float, side: Float): Path = Path().apply {
    CHECK_CORNERS.forEachIndexed { i, (x, y) -> if (i == 0) moveTo(inset + side * x, inset + side * y) else lineTo(inset + side * x, inset + side * y) }
    close()
}

private val CHECK_CORNERS = listOf(0.12f to 0.50f, 0.24f to 0.38f, 0.42f to 0.56f, 0.76f to 0.18f, 0.88f to 0.30f, 0.42f to 0.80f)

/** 답한 질문의 말풍선 아래 한 줄: 「✓ 2번 선택 — 보류」 · 「— 답변 안 함」. [elsewhere] = 그 답을 내 다른 기기에서 보냈다. */
@Composable
internal fun ChoiceResult(card: AgentChoices.Card, elsewhere: Boolean) {
    val text = when (val state = card.state) {
        AgentChoices.State.Open -> return
        is AgentChoices.State.Answered ->
            Strings.choiceAnswered(state.numbers, state.numbers.map { n -> card.choices.labelOf(n)?.let { AgentQuestion.plain(AgentQuestion.shownLabel(it)) } })
        AgentChoices.State.Dismissed -> Strings.choiceDismissed
    }
    val color = LocalHandeColors.current.text2
    Column(Modifier.padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(text, color = color, fontSize = 13.sp, lineHeight = 18.sp, maxLines = if (bigText()) 3 else 1, overflow = TextOverflow.Ellipsis)
        if (elsewhere) Text(Strings.choiceElsewhere, color = color, fontSize = 13.sp, lineHeight = 18.sp)
    }
}

// ---- 단추 ----

/** 답하는 단추는 넓게, 답하지 않는 단추는 제 글자만큼. */
@Composable
private fun TurnActions(modifier: Modifier = Modifier, main: @Composable (Modifier) -> Unit, other: @Composable (Modifier) -> Unit) {
    if (bigText()) {
        Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            main(Modifier.fillMaxWidth())
            other(Modifier.fillMaxWidth())
        }
    } else {
        Row(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            main(Modifier.weight(1f))
            other(Modifier)
        }
    }
}

/** [보내기]나 「답 쓰기」([text], [ready] = 보낼 것이 있다)와 그 옆의 「답변 안 함」(#1009). 둘은 함께 잠긴다. */
@Composable
private fun AnswerActions(desk: TurnDesk, service: Boolean, text: String, ready: Boolean, hint: String? = null, onAnswer: () -> Unit) = TurnActions(
    if (service) Modifier.padding(top = 2.dp) else Modifier,
    main = {
        // 보이는 글은 몇 개를 보내는지만 말한다. 어느 번호인지는 화면 낭독기에 읽어 준다.
        val spoken = if (desk.picked.isEmpty() || desk.sending) null else Strings.choiceSendLabel(desk.picked)
        HandeButton(text, it, ButtonKind.SEND, desk.enabled && ready, radius = Hande.radiusS, insetX = 20.dp, label = spoken, hint = hint, onClick = onAnswer)
    },
    other = {
        HandeButton(
            Strings.choiceDismiss, it, ButtonKind.SECONDARY, desk.enabled, radius = Hande.radiusS, insetX = 16.dp, label = Strings.choiceDismissLabel,
            onClick = desk.onDismiss,
        )
    },
)

/** 허락 · 거절. 다른 카드의 단추보다 한 단계 크고, 누른 단추의 글이 「보내는 중…」으로 바뀐다. */
@Composable
private fun DecisionButton(request: AgentApproval.Request, allow: Boolean, desk: TurnDesk, modifier: Modifier) {
    val text = if (allow) Strings.approvalAllow else Strings.approvalDeny
    HandeButton(
        if (desk.decided == allow) Strings.outgoingSending else text, modifier, if (allow) ButtonKind.PRIMARY else ButtonKind.SECONDARY, desk.enabled,
        minHeight = 46.dp, insetX = 28.dp, fontSize = 16.sp,
        label = if (allow) Strings.approvalAllowLabel(request.number) else Strings.approvalDenyLabel(request.number),
    ) { desk.onDecide(allow) }
}

// ---- 허락 요청 ----

/** 요청의 제목과 대상 · 내용 · 영향. [settled] = 답한 뒤의 기록: 선과 여백을 걷고 한 단계 옅게 쓴다. */
@Composable
private fun ApprovalDetails(request: AgentApproval.Request, settled: Boolean = false) {
    val colors = LocalHandeColors.current
    val rule: @Composable () -> Unit = { HorizontalDivider(thickness = colors.lineWidth, color = colors.agentInner) }
    val lines: List<Pair<String, String>> = if (!request.structured) emptyList() else listOf(
        Strings.approvalTarget to request.target, Strings.approvalSummary to (request.detail ?: request.summary), Strings.approvalImpact to request.impact,
    ).mapNotNull { (name, value) -> if (value.isNullOrEmpty()) null else name to value }
    Column(verticalArrangement = Arrangement.spacedBy(if (settled) 5.dp else 12.dp)) {
        if (request.summary.isNotEmpty()) {
            Text(request.summary, color = colors.text, fontWeight = if (settled) FontWeight.SemiBold else FontWeight.Bold, style = ApprovalStyle)
        }
        if (lines.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(if (settled) 5.dp else 0.dp)) {
                for ((name, value) in lines) {
                    if (!settled) rule()
                    ApprovalLine(name, value, settled)
                }
                if (!settled) rule()
            }
        }
    }
}

private val ApprovalStyle = HandeType.bubble.copy(lineHeight = 24.sp)

@Composable
private fun ApprovalLine(name: String, value: String, settled: Boolean) {
    val colors = LocalHandeColors.current
    val spoken = Modifier.semantics(mergeDescendants = true) {}.then(if (settled) Modifier else Modifier.padding(vertical = 12.dp))
    val style = if (settled) ApprovalStyle.copy(fontSize = 15.sp, lineHeight = 22.5.sp) else ApprovalStyle
    val words: @Composable (Modifier, Modifier) -> Unit = { left, right ->
        Text(name, left, color = colors.text2, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, style = style)
        Text(value, right, color = if (settled) colors.text2 else colors.text, style = style)
    }
    if (bigText()) {
        Column(spoken, verticalArrangement = Arrangement.spacedBy(2.dp)) { words(Modifier, Modifier) }
    } else {
        Row(spoken, horizontalArrangement = Arrangement.spacedBy(14.dp)) { words(Modifier.widthIn(min = 36.dp).alignByBaseline(), Modifier.alignByBaseline()) }
    }
}

/** 답했거나 더는 답할 수 없는 요청: 카드가 아니라 보통 말풍선에 결과를 적는다. 봇의 처리 글이 오기 전에는 성공처럼 쓰지 않는다. */
@Composable
internal fun ApprovalRecord(status: AgentApproval.Status) {
    val color = LocalHandeColors.current.text2
    val state = when (status.state) {
        AgentApproval.State.ALLOWED -> Strings.approvalAllowed
        AgentApproval.State.DENIED -> Strings.approvalDenied
        AgentApproval.State.ANSWERED -> Strings.approvalSending
        AgentApproval.State.OPEN, AgentApproval.State.CLOSED -> Strings.approvalClosed
    }
    // 번호는 말풍선의 오른쪽 끝에 선다. 폭은 가장 긴 줄만큼이다 — 짧은 기록이 칸을 다 쓰지 않게.
    Column(Modifier.width(IntrinsicSize.Max), verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(24.dp)) {
            Text(state, Modifier.weight(1f), color = color, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold)
            Text(Strings.approvalNumber(status.request.number), color = color, fontSize = 13.sp, lineHeight = 18.sp, maxLines = 1, softWrap = false, style = Figures)
        }
        ApprovalDetails(status.request, settled = true)
    }
}

// ---- 내 답 ----

/** 질문이나 허락 요청에 답한 글의 첫 줄: 「Q301」 · 「#11 새 기기를 가족 방에 초대」. 누르면 그 글로 간다. */
@Composable
internal fun AnswerSource(text: String, color: Color, press: Color, onOpen: () -> Unit) = Text(
    text,
    Modifier
        .outset(6.dp)
        .handeClickable(LocalHandeColors.current, RoundedCornerShape(6.dp), press = press, hint = Strings.replyQuoteOpenHint, onClick = onOpen)
        .padding(horizontal = 6.dp, vertical = 2.dp),
    color = color, fontSize = 13.sp, lineHeight = 18.sp,
)
