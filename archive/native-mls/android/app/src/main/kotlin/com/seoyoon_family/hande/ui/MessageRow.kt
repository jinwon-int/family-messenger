// 대화 칸의 줄들(「A 둘레」, #1174): 받은 글과 내 글([MessageRow]) · 아직 확정되지 않은 내 글([OutgoingRow]) · 맨 아래 활동 줄([ActivityRow]) · 밀어서 답장([SwipeToReply]).
// 무엇으로(말풍선 · 서식 글 · 보고서 · 알림 카드 · 질문 카드) 어떤 글을 보일지의 규칙은 `core/MessageShape`(JVM 테스트)이고, 여기서는 그 답을 그린다.
// 치수는 웹 styles.css 「대화 칸」의 폰 값이다. 큰 글자(150% 이상)에서는 옆에 있던 시각과 단추를 아래로 내린다.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.ActivityLine
import com.seoyoon_family.hande.core.AgentActors
import com.seoyoon_family.hande.core.AgentMarkdown
import com.seoyoon_family.hande.core.AgentQuestion
import com.seoyoon_family.hande.core.AlertRefs
import com.seoyoon_family.hande.core.AttachmentLabel
import com.seoyoon_family.hande.core.LinkPreviews
import com.seoyoon_family.hande.core.MessageCopy
import com.seoyoon_family.hande.core.MessageShape
import com.seoyoon_family.hande.core.MessageUi
import com.seoyoon_family.hande.core.OutgoingUi
import com.seoyoon_family.hande.core.PreviewSites
import com.seoyoon_family.hande.core.ReplyQuote
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.core.SwipeReply
import com.seoyoon_family.hande.core.TextLinks
import com.seoyoon_family.hande.core.ThumbSource
import com.seoyoon_family.hande.ui.theme.ButtonKind
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeButton
import com.seoyoon_family.hande.ui.theme.HandeLine
import com.seoyoon_family.hande.ui.theme.HandeLineIcon
import com.seoyoon_family.hande.ui.theme.HandeType
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.SeatDot
import com.seoyoon_family.hande.ui.theme.handeClickable

/**
 * 글 하나: 보낸 이 · 말풍선(또는 카드) · 시각. 시각은 말풍선 옆 아래(내 글은 왼쪽)에 두고, 카드와 큰 글자에서는 아래에 둔다.
 * [shape] = 무엇으로 어떤 글을 보일지. 답을 기다리는 질문은 글까지 카드 한 장이고, 나머지 글이 보고서면 그 아래에 카드가 따로 선다([desk] = 그 카드가 쓰는 것).
 * [follows] = 앞 글에 이어 쓴 글(`MessageRuns`)이라 이름을 되풀이하지 않는다. [time] = 이 글에 보일 시각(묶음의 마지막 글에만 — `TimelineStamps`).
 * [onUnfold] = 접힌 카드를 펼쳤다(바닥 따라가기를 멈춘다).
 * [elsewhere] = 이 질문의 답을 내 다른 기기에서 보냈다. [onReply] 가 null 이면 보낼 수 없는 방이다.
 */
@Composable
internal fun MessageRow(
    m: MessageUi, shape: MessageShape, follows: Boolean, time: String?, previews: LinkPreviews?, sites: PreviewSites.Registry,
    opening: Boolean, thumb: ThumbSource?, onAttachment: (() -> Unit)?, desk: TurnDesk?, elsewhere: Boolean,
    onReplyQuote: (Long) -> Unit, onReply: (() -> Unit)?, onSelectCopy: (String) -> Unit, onAlertRef: (String) -> Unit, onUnfold: () -> Unit,
) {
    val colors = LocalHandeColors.current
    val report = shape.report
    // 보고서 카드는 접힌 채로 오고(`MessageShape.startsFolded`), 한 번 누르면 그 뒤로는 읽는 이가 고른 값이다. 고른 값은 글마다 기억한다
    // (대화 목록 행의 저장 상태라 스크롤로 나갔다 와도 그대로. 설정과 messages.db 에는 저장하지 않는다).
    // 키는 글 seq — 저장 상태가 이미 방마다 따로다(`roomStates.SaveableStateProvider`).
    var foldChoice by rememberSaveable(m.seq) { mutableStateOf<Boolean?>(null) }
    val collapsed = foldChoice ?: shape.startsFolded

    val service = AgentActors.isServiceDevice(m.sender)
    val speaker = if (shape.agent) Speaker.AGENT else if (service) Speaker.SERVICE else Speaker.PERSON
    val name = if (m.mine) null else AgentActors.displayName(m.sender, LocalNicknames.current, LocalNicknameOwners.current)
    val face = colors.bubble(
        when {
            m.undecryptable -> BubbleLook.UNREADABLE
            m.mine -> BubbleLook.MINE
            shape.agent -> BubbleLook.AGENT
            else -> BubbleLook.OTHER
        },
        m.mine,
    )
    val ink = colors.ink(face.tone)
    val beside = report == null && !shape.asking && !bigText()

    // 글은 `remember` 로 붙잡히므로, 그 안을 누를 때는 늘 최신 콜백(최신 목록 · 번호)을 부르게 한다.
    val latestOnAlertRef by rememberUpdatedState(onAlertRef)
    val linked: (String) -> AnnotatedString = remember(m.sender, sites) { { text: String -> linkedText(text, m.sender, sites) { latestOnAlertRef(it) } } }
    val blocks = remember(shape) { shape.blocks() }
    val plain = remember(shape, linked) {
        val text = shape.text.orEmpty()
        if (blocks != null || m.attachment) AnnotatedString(text) else linked(text)
    }

    // 꾹 누르기 메뉴(iOS `MessageCopyMenu` 와 같은 항목): 복사할 글이 없으면(첨부 · 복호화 실패 · 빈 글) 붙이지 않는다. 허락 요청의 답은 단추로만 한다.
    val copyText = remember(m, shape) { if (shape.turn is MessageShape.Turn.Approval) null else MessageCopy.text(m) }
    // 링크 카드: 사람과 알림 봇의 글(내 글 포함)에만. 대상은 사이트 목록의 첫 링크이고, 목록 밖 호스트면 작은 이름은 응답의 `site` 를 쓴다(open #1162).
    val preview: @Composable (Modifier) -> Unit = { place ->
        if (!shape.agent && !m.attachment && previews != null) {
            val target = remember(m.text, sites) { sites.target(ReplyQuote.visibleText(m.text)) }
            if (target != null) LinkPreviewCard(target, previews, remember(target, sites) { sites.siteOf(target)?.name.orEmpty() }, ink, place)
        }
    }
    val file: @Composable (Modifier) -> Unit = { frame ->
        val open = if (onAttachment == null) frame else frame.handeClickable(
            colors, face.shape, press = ink.tile, enabled = !opening, hint = Strings.attachmentTapHint, onClick = onAttachment,
        )
        val inside = open.padding(horizontal = 17.dp, vertical = 11.dp)
        val parts = remember(m.text) { AttachmentLabel.parse(m.text) }
        if (parts != null) FileRow(parts, ink, opening, inside) else Text(plain, inside, color = face.text, style = HandeType.bubble)
    }
    val words: @Composable (Modifier) -> Unit = { frame ->
        // 화면 낭독기는 말풍선을 한 덩어리로 읽는다. 링크와 인용 상자는 그 안에서 따로 고를 수 있다.
        Column(frame.semantics(mergeDescendants = true) {}.padding(horizontal = 17.dp, vertical = 11.dp)) {
            val turn = shape.turn
            if (turn is MessageShape.Turn.Approval) {
                ApprovalRecord(turn.status)
            } else if (shape.agent) {
                if (blocks != null) AgentMarkdownBody(blocks, ink) else Text(plain, color = face.text, style = HandeType.bubble)
                if (shape.skills.isNotEmpty()) AgentSkillChips(shape.skills, Modifier.padding(top = 12.dp))
            } else {
                WrittenText(shape, plain, ink, face.text, onReplyQuote)
                preview(Modifier.padding(top = 9.dp))
            }
        }
    }
    // 보고서와 알림. 답을 기다리는 알림은 글까지 질문 카드 한 장에 든다([inCard]).
    val reportCard: @Composable (Modifier, Boolean) -> Unit = { place, inCard ->
        if (collapsed) {
            // 접힌 한 줄: 보고서는 첫 제목(없으면 첫 글줄), 알림은 글의 첫 줄(웹 `reportText.split('\n', 1)[0]`).
            val summary = remember(shape) { AgentMarkdown.reportSummary(if (report == MessageShape.Report.ALERT) shape.shared.substringBefore('\n') else shape.shared) }
            FoldedCard(
                summary, shape.shared, shape.agent, time, ink, if (inCard) RoundedCornerShape(Hande.radiusS) else face.shape,
                if (inCard) place.outset(start = 17.dp, end = 14.dp) else place,
            ) {
                foldChoice = false
                onUnfold()
            }
        } else if (report == MessageShape.Report.ALERT) {
            AlertCard(shape.shared, plain, ink, place, inCard, onCollapse = { foldChoice = true }) { preview(Modifier.padding(top = 10.dp, end = 10.dp)) }
        } else {
            AgentReportCard(shape.shared, blocks, plain, shape.skills, ink, place) { foldChoice = true }
        }
    }

    Column(
        Modifier.fillMaxWidth(), horizontalAlignment = if (m.mine) Alignment.End else Alignment.Start,
        verticalArrangement = Arrangement.spacedBy(if (m.mine) 4.dp else 5.dp),
    ) {
        if (name != null && !follows) SenderLine(speaker, name)
        if (shape.bubble && !shape.alertAsks) {
            // 사진은 틀이 260 까지라 폭을 줄이지 않는다 — 좁은 폰에서 시각과 나란히 놓을 자리가 모자란다.
            Row(
                if (m.mine && thumb == null) Modifier.mineWidth() else Modifier,
                horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.Bottom,
            ) {
                if (time != null && beside && m.mine) BubbleStamp(time, Modifier.padding(bottom = 3.dp))
                HeldBox(Modifier.weight(1f, fill = report != null), copyText, onReply, onSelectCopy) { hold ->
                    // 이름을 되풀이하지 않는 글도 화면 낭독기에는 누구의 글인지 먼저 읽어 준다.
                    if (name != null && follows) Box(Modifier.size(1.dp).semantics { contentDescription = spokenSender(speaker, name) })
                    val frame = Modifier.bubbleFace(face).then(hold)
                    if (report != null) {
                        reportCard(Modifier.fillMaxWidth().then(frame), false)
                    } else if (thumb != null) {
                        // 사진으로 판별된 첨부는 썸네일. 사진이 아니거나 받지 못하면 파일 줄이다(#698 C2).
                        AttachmentThumbnail(thumb, opening, onAttachment, fallback = { file(frame) })
                    } else if (m.attachment && !m.undecryptable) {
                        file(frame)
                    } else {
                        words(frame)
                    }
                }
                if (time != null && beside && !m.mine) BubbleStamp(time, Modifier.padding(bottom = 3.dp))
            }
        }
        if (desk != null && shape.asking) {
            HeldBox(Modifier.trackTurnCard(desk.inView, m.seq), copyText, onReply, onSelectCopy) { hold ->
                TurnCard(
                    shape, desk, service, ink, linked, Modifier.widthIn(max = 580.dp).fillMaxWidth().bubbleFace(colors.asking(service)).then(hold),
                    alert = { reportCard(Modifier, true) }, preview = { preview(Modifier) },
                )
            }
        }
        // 접힌 카드는 제 줄 안에 시각을 적는다.
        if (time != null && !beside && !(report != null && collapsed)) BubbleStamp(time, Modifier.padding(horizontal = 4.dp))
        (shape.turn as? MessageShape.Turn.Choices)?.let { ChoiceResult(it.card, elsewhere) }
    }
}

/** 꾹 누르면 그 자리에 메뉴가 열리는 칸. 안쪽이 누를 면에 `hold` 를 붙인다. [copyText] 가 null 이면 메뉴가 없다. */
@Composable
private fun HeldBox(
    modifier: Modifier, copyText: String?, onReply: (() -> Unit)?, onSelectCopy: (String) -> Unit, content: @Composable (hold: Modifier) -> Unit,
) {
    val haptic = LocalHapticFeedback.current
    var open by remember { mutableStateOf(false) }
    Box(modifier) {
        content(
            if (copyText == null) Modifier else Modifier.messageLongPress(Strings.messageMenuHint) {
                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                open = true
            },
        )
        if (copyText != null) MessageMenu(open, onDismiss = { open = false }, text = copyText, onReply = onReply, onSelectCopy = onSelectCopy)
    }
}

/**
 * 서식을 풀지 않는 글에 링크를 입힌다: http·https 주소면 어떤 호스트든 링크다(`TextLinks.agentLinks` — 에이전트 오너 2026-11-16, 사람 #1033 오너 2026-12-11).
 * 서비스 봇(카드 · 번개장터 알림은 문자와 모르는 판매자 글을 옮긴다)만 사이트 목록이 허용하는 주소로 좁힌다(`sites.links` — #683 · #690 v2, open #1162).
 * 웹 · iOS 와 같은 규칙이다. alert-refs-v1: 플릿 알림 봇 글의 `#번호` 는 원래 알림으로 이동한다(허용 링크와 겹치면 링크가 이긴다).
 */
private fun linkedText(text: String, sender: String, sites: PreviewSites.Registry, onAlertRef: (String) -> Unit): AnnotatedString = buildAnnotatedString {
    append(text)
    val underline = TextLinkStyles(SpanStyle(textDecoration = TextDecoration.Underline))
    val found = if (AgentActors.isServiceDevice(sender)) sites.links(text) else TextLinks.agentLinks(text)
    for (link in found) addLink(LinkAnnotation.Url(link.url, underline), link.start, link.end)
    if (!AlertRefs.isFleetDevice(sender)) return@buildAnnotatedString
    for (ref in AlertRefs.parse(text).refs) {
        if (found.any { it.start < ref.end && ref.start < it.end }) continue
        addLink(LinkAnnotation.Clickable("alert:${ref.id}", underline) { onAlertRef(ref.id) }, ref.start, ref.end)
    }
}

/** 사람과 알림 봇이 쓴 글. 질문에 답한 글이면 인용 줄 대신 어느 질문인지와 그 답을, 답장이면 인용 상자와 내 글을 보인다. */
@Composable
private fun WrittenText(shape: MessageShape, plain: AnnotatedString, ink: BubbleInk, color: Color, onOpen: (Long) -> Unit) {
    val answer = shape.answer
    val reply = shape.reply
    Column {
        if (answer != null) {
            AnswerSource(answer.source, color, press = ink.tile) { onOpen(answer.seq) }
            Spacer(Modifier.height(6.dp))
        } else if (reply != null) {
            ReplyQuoteBox(reply, ink, onOpen = reply.seq?.let { seq -> { onOpen(seq) } }, Modifier.padding(bottom = 8.dp))
        }
        val picks = answer?.picks.orEmpty()
        for (pick in picks) Text(AgentQuestion.plain(pick), color = color, fontWeight = FontWeight.SemiBold, style = HandeType.bubble)
        if (picks.isEmpty()) Text(plain, color = color, style = HandeType.bubble)
    }
}

/** 답장 글 위의 인용 상자(#880): 이름과 원문 요약 세 줄. 번호가 있으면 눌러서 원래 글로 간다. 색은 놓인 말풍선을 따른다. */
@Composable
private fun ReplyQuoteBox(parsed: ReplyQuote.Parsed, ink: BubbleInk, onOpen: (() -> Unit)?, modifier: Modifier) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radiusS)
    Column(
        modifier
            .clip(shape)
            .background(ink.quote)
            .border(colors.lineWidth, ink.edge, shape)
            .then(if (onOpen == null) Modifier else Modifier.handeClickable(colors, shape, press = ink.tile, hint = Strings.replyQuoteOpenHint, onClick = onOpen))
            .clearAndSetSemantics { contentDescription = Strings.replyQuoteLabel(listOfNotNull(parsed.name, parsed.snippet).joinToString(": ")) }
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(1.dp),
    ) {
        parsed.name?.let {
            Text(it, color = ink.soft, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Text(parsed.snippet, color = ink.soft, fontSize = 13.sp, lineHeight = 18.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
    }
}

/**
 * 보내는 글(#837). 답은 받은 뒤와 같은 꼴([shape])로 보인다. 면을 비우고 선으로 말한다(흐리게 하지 않는다). 보내는 중 = 실선 + 시각 자리의 「보내는 중…」,
 * 못 보냄 = 위험 점선 + 「보내지 못함」과 「다시 보내기」([onRetrySend] 가 null 이면 세션 확인 전이라 단추가 없다).
 */
@Composable
internal fun OutgoingRow(o: OutgoingUi, shape: MessageShape, onReplyQuote: (Long) -> Unit, onRetrySend: ((Long) -> Unit)?) {
    val colors = LocalHandeColors.current
    val face = colors.bubble(if (o.failed) BubbleLook.FAILED else BubbleLook.WAITING)
    val big = bigText()
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(Modifier.mineWidth(), horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.Bottom) {
            if (!o.failed && !big) BubbleStamp(Strings.outgoingSending, Modifier.padding(bottom = 3.dp))
            Box(Modifier.weight(1f, fill = false).bubbleFace(face).padding(horizontal = 17.dp, vertical = 11.dp)) {
                WrittenText(shape, remember(shape) { AnnotatedString(shape.text.orEmpty()) }, colors.ink(face.tone), face.text, onReplyQuote)
            }
        }
        if (o.failed) {
            val note: @Composable () -> Unit = {
                Text(Strings.outgoingFailed, color = colors.warnText, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.Bold)
            }
            val retry: @Composable () -> Unit = {
                if (onRetrySend != null) HandeButton(Strings.outgoingRetry, kind = ButtonKind.SECONDARY, radius = Hande.radiusS, insetX = 12.dp) { onRetrySend(o.id) }
            }
            if (big) {
                note()
                retry()
            } else {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    note()
                    retry()
                }
            }
        } else if (big) {
            BubbleStamp(Strings.outgoingSending, Modifier.padding(horizontal = 4.dp))
        }
    }
}

/**
 * 활동 줄(#954 ⑥, 웹 `activityRow`): 대화 맨 아래, 보낸 이마다 하나 — 표지(대기 중은 속이 빈다) · 이름 · 상태 · 하고 있는 일(고정폭, 한 줄).
 * 키가 보낸 이라 제자리에서 글만 바뀌고 답이 오면 사라진다(저장 · 안 읽음 · 새 글 따라가기와 상관없다).
 */
@Composable
internal fun ActivityRow(line: ActivityLine.Line, modifier: Modifier = Modifier) {
    val colors = LocalHandeColors.current
    Row(
        modifier.fillMaxWidth().heightIn(min = 28.dp).padding(start = 3.dp).semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        SeatDot(line.agent, 9.dp, hollow = line.kind == ActivityLine.Kind.WAITING)
        val state = line.kind
        Text(
            line.name, Modifier.widthIn(max = 180.dp), color = colors.text, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold, maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (state != null) {
            Text(
                Strings.activityLabel(state), color = if (line.agent) colors.agentText else colors.text2, fontSize = 15.sp, lineHeight = 20.sp,
                fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false,
            )
        }
        if (line.detail.isNotEmpty()) {
            Text(
                line.detail, Modifier.weight(1f, fill = false), color = colors.text2, fontSize = 13.sp, lineHeight = 18.sp, fontFamily = FontFamily.Monospace,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

/**
 * 말풍선 「밀어서 답장」(#880, 판정 `SwipeReply` — iOS 와 같은 수치): 왼쪽으로 밀면 말풍선이 손가락을 따라가고 오른쪽 끝에 답장 표시가 드러난다.
 * 문턱을 넘으면 진동 한 번, 그 상태로 손을 떼면 [onReply]. 세로·오른쪽·비스듬한 끌기는 건드리지 않아 타임라인 스크롤이 그대로 받는다.
 * 답장 끌기로 정해진 뒤에만 포인터를 먹는다(그 전의 누르기·링크는 종전 그대로). 놓으면 애니메이션 없이 제자리(전자잉크).
 * 말풍선 안에서 옆으로 스크롤되는 블록(#887 넘치는 코드 블록·표) 위에서 시작한 가로 끌기는 그 블록의 스크롤이다 — 답장은 말풍선의 다른 자리를 밀면 된다.
 */
@Composable
internal fun SwipeToReply(enabled: Boolean, onReply: () -> Unit, content: @Composable () -> Unit) {
    if (!enabled) {
        content()
        return
    }
    val colors = LocalHandeColors.current
    val haptic = LocalHapticFeedback.current
    val latestOnReply by rememberUpdatedState(onReply)
    var offsetDp by remember { mutableStateOf(0f) }
    var armed by remember { mutableStateOf(false) }
    Box(
        Modifier.fillMaxWidth().pointerInput(Unit) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                var axis: SwipeReply.Axis? = null
                var dx = 0.0
                var dy = 0.0
                try {
                    while (true) {
                        val event = awaitPointerEvent()
                        val change = event.changes.firstOrNull { it.id == down.id } ?: break
                        val moved = change.position - down.position
                        dx = moved.x.toDp().value.toDouble()
                        dy = moved.y.toDp().value.toDouble()
                        if (!change.pressed) break
                        // #887: 말풍선 안의 옆으로 스크롤되는 블록(넘치는 코드 블록·표)이 이 끌기를 먼저 받았으면 답장 끌기로 삼지 않는다 — 놓아준다.
                        if (axis == null && change.isConsumed) break
                        if (axis == null) {
                            axis = SwipeReply.axis(dx, dy)
                            // 세로 스크롤·오른쪽 끌기: 이 끌기는 놓아준다(먹지 않으니 타임라인이 받는다).
                            if (axis == SwipeReply.Axis.IGNORE) break
                        }
                        if (axis == SwipeReply.Axis.REPLY) {
                            change.consume()
                            offsetDp = SwipeReply.offset(dx).toFloat()
                            val now = SwipeReply.shouldReply(dx, dy)
                            if (now && !armed) haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                            armed = now
                        }
                    }
                    if (axis == SwipeReply.Axis.REPLY && SwipeReply.shouldReply(dx, dy)) latestOnReply()
                } finally {
                    offsetDp = 0f
                    armed = false
                }
            }
        },
    ) {
        Box(Modifier.fillMaxWidth().offset { IntOffset(offsetDp.dp.roundToPx(), 0) }) { content() }
        if (offsetDp < 0f) {
            Box(
                Modifier.align(Alignment.CenterEnd).padding(end = 10.dp).size(30.dp).background(colors.surface2, CircleShape), contentAlignment = Alignment.Center,
            ) { HandeLineIcon(HandeLine.REPLY, size = 18.dp, color = if (armed) colors.accentText else colors.text2) }
        }
    }
}
