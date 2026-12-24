// 방 목록에 놓이는 줄들(「A 둘레」, #1174): 방 줄 · 「내 차례」 줄 · 순서 바꾸기 줄 · 새 기기 카드 · 빈 목록. 뼈대와 동작은 RoomListScreen.kt 에 있다.
// 치수는 웹 styles.css 「목록 칸」의 폰 값이고, 가로 2단만 그 PC 값이다. 방 줄에는 테두리 · 그림자가 없고, 멈춘 방도 흐리지 않고 보조 글자색으로 그린다.
// 글자는 시스템 크기를 따른다. 큰 글자(150% 이상)에서는 옆에 있던 것을 아래로 내리고 글을 두 줄까지 쓴다.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.AgentActors
import com.seoyoon_family.hande.core.AgentChoices
import com.seoyoon_family.hande.core.AgentChoicesMulti
import com.seoyoon_family.hande.core.AgentSkills
import com.seoyoon_family.hande.core.CandidateUi
import com.seoyoon_family.hande.core.ReplyQuote
import com.seoyoon_family.hande.core.RoomBoard
import com.seoyoon_family.hande.core.RoomListSlot
import com.seoyoon_family.hande.core.RoomRing
import com.seoyoon_family.hande.core.RoomUi
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.ButtonKind
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeButton
import com.seoyoon_family.hande.ui.theme.HandeCard
import com.seoyoon_family.hande.ui.theme.HandeLine
import com.seoyoon_family.hande.ui.theme.HandeLineIcon
import com.seoyoon_family.hande.ui.theme.HandeTool
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.SeatDot
import com.seoyoon_family.hande.ui.theme.handeButton
import com.seoyoon_family.hande.ui.theme.handeClickable
import kotlinx.coroutines.delay

/** 옆으로 놓으면 글이 몇 자밖에 남지 않는 글자 크기인가. */
@Composable
internal fun bigText(): Boolean = LocalDensity.current.fontScale >= 1.5f

/** 방 앞의 둘레 표지. 화면 모델에 명단이 없어 보관된 글의 보낸 이(`RoomUi.senders` — 최근 창이 아니라 전부, #1024)로 종류와 자리를 가늠한다. */
@Composable
internal fun RoomMark(r: RoomUi, seats: List<RoomRing.Seat>, size: Dp, mark: RoomBoard.Mark = RoomBoard.Mark.READ) {
    val kind = remember(r.room, r.senders) { RoomBoard.roomKind(r.room, r.senders) }
    val state = if (r.halted != null) RingState.OUT else if (!r.joined) RingState.PENDING else RingState.JOINED
    RoomRingMark(kind, seats, mark = mark, state = state, size = size)
}

/**
 * 방의 지금 형편 — 줄의 그림과 글자가 함께 쓴다(서로 어긋나지 않게).
 * [turns] = 열린 질문(오래된 것 먼저). 마지막 글이 아니어도 답할 때까지 남는다(#1009 §9.4). 여럿이면 미리보기는 가장 오래된 것, 알약은 「답변 필요 N」이다(#1039 §10.6).
 * [talking] = 에이전트가 아직 말하는 중(#1233).
 */
internal class RoomStanding(val turns: Int, val turn: AgentChoices.Turn?, val slot: RoomListSlot.Kind, val talking: Boolean) {
    fun status(unread: Boolean): RoomBoard.Status = RoomBoard.statusKind(slot, unread, talking)
}

/** [clock] = 지금(ms, 부를 때마다 읽는다). 에이전트가 말을 마치는 때에는 다른 일이 없어도 스스로 한 번 다시 잰다. */
@Composable
internal fun rememberStanding(r: RoomUi, clock: () -> Long): RoomStanding {
    // 글이 바뀔 때만 다시 센다 — 줄은 30초마다 다시 그려진다.
    val turns = remember(r.messages) { AgentChoicesMulti.openTurns(r.messages) }
    val turn = turns.firstOrNull()?.turn
    val slot = RoomListSlot.kind(
        halted = r.halted != null, joined = r.joined, working = r.working, answer = (turn as? AgentChoices.Turn.Choice)?.answer,
        ask = (turn as? AgentChoices.Turn.Ask)?.ask, approval = turn as? AgentChoices.Turn.Approval,
    )
    val last = r.messages.lastOrNull()
    var checks by remember { mutableIntStateOf(0) }
    val wait = remember(last, slot, checks) {
        // 알림 방의 글은 올라오면 끝난 말이다(#1244).
        val agent = last != null && !last.mine && r.room !in AgentActors.ALERT_ROOMS && AgentActors.isAgentDevice(last.sender)
        RoomBoard.speechWaitMs(agent, waiting = slot == RoomListSlot.Kind.WAITING, at = last?.receivedAtMs, now = clock())
    }
    LaunchedEffect(wait, checks) {
        if (wait > 0) {
            delay(wait + 50)
            checks++
        }
    }
    return RoomStanding(turns.size, turn, slot, talking = wait > 0)
}

// ---- 방 줄 ----

/**
 * 방 한 줄: 둘레 표지 42 · 이름과 상태 · 미리보기. 한 화면씩일 때는 화면 끝까지 닿고, 가로 2단([paned])에서는 양옆을 8 띄운 둥근 줄이다.
 * [open] = 2단에서 옆에 열려 있는 방 · [marked] = 하드웨어 키보드로 표시해 둔 방(#833, 열지 않는다) · [me] = 이 기기.
 * [now] = 「5분 전」에 쓰는 지금(ms, 30초마다 바뀐다) · [clock] = 말을 마치는 때를 재는 지금(ms, 부를 때마다 읽는다).
 */
@Composable
internal fun RoomRow(r: RoomUi, me: String, now: Long, clock: () -> Long, paned: Boolean, open: Boolean, marked: Boolean, onOpen: () -> Unit) {
    val colors = LocalHandeColors.current
    val standing = rememberStanding(r, clock)
    val status = standing.status(r.unread)
    val out = status == RoomBoard.Status.STATE
    val fresh = r.unread && !out
    val strong = fresh || status == RoomBoard.Status.ANSWER
    val seats = remember(r.senders, me) { RoomRing.seats(r.senders, me) }
    val lines = if (bigText()) 2 else 1
    val shape = if (paned) RoundedCornerShape(Hande.radiusM) else RectangleShape
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = if (paned) 8.dp else 0.dp)
            .handeClickable(colors, shape, fill = if (open) colors.sel else Color.Transparent, onClick = onOpen)
            .then(if (open) Modifier.border(2.dp, colors.selLine, shape) else Modifier)
            .then(if (marked) Modifier.border(colors.focusWidth, colors.focus, shape) else Modifier)
            .semantics {
                if (open) selected = true
                // 새 글이 상태 칸에 안 보일 때(답변 필요 · 작업 중이 앞섬)도 보조기기에는 알린다.
                if (fresh && status != RoomBoard.Status.UNREAD) stateDescription = Strings.unread
            }
            .heightIn(min = 68.dp)
            .padding(horizontal = if (paned) 12.dp else 16.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        RoomMark(r, seats, 42.dp, RoomBoard.mark(status))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            val name: @Composable (Modifier) -> Unit = { place ->
                Text(
                    roomTitle(r.room), place, color = if (out) colors.text2 else colors.text, fontSize = 16.sp, lineHeight = 22.sp,
                    fontWeight = if (strong) FontWeight.Bold else FontWeight.SemiBold, maxLines = lines, overflow = TextOverflow.Ellipsis,
                )
            }
            if (lines > 1) {
                name(Modifier)
                RoomState(r, status, standing.turns, now)
            } else {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    name(Modifier.weight(1f))
                    RoomState(r, status, standing.turns, now)
                }
            }
            // 아래 한 줄은 상태 글자와 같은 색이다: 「작업 중」 「대기 중」이면 마지막 글이 나와도, 새 글이 앞서도 하는 일이면 파랗다(#1242, #1248).
            val doing = if (standing.slot == RoomListSlot.Kind.WORKING || standing.slot == RoomListSlot.Kind.WAITING) RoomListSlot.detail(r.working) else ""
            val busy = status == RoomBoard.Status.WORKING || status == RoomBoard.Status.WAITING || doing.isNotEmpty()
            Text(
                doing.ifEmpty { roomPreview(r, standing.slot, standing.turn, named = seats.size > 2) },
                color = if (busy) colors.agentText else if (strong) colors.text else colors.text2, fontSize = 15.sp, lineHeight = 20.sp,
                maxLines = lines, overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

/**
 * 미리보기 자리: 멈춘 까닭 · 초대 대기 > 열린 질문 > 하고 있는 일(부르는 쪽이 먼저 쓴다) > 마지막 글(웹 `roomPreviewSlot`). 여럿이 앉은 방만([named]) 누가 했는지
 * 앞에 붙인다 — 1:1 방은 방 이름이 곧 상대다. 답장의 인용 머리와 에이전트 답 끝의 스킬 줄은 뺀다(말풍선에서도 따로 그린다).
 */
@Composable
private fun roomPreview(r: RoomUi, slot: RoomListSlot.Kind, turn: AgentChoices.Turn?, named: Boolean): String {
    val last = r.messages.lastOrNull()
    val name = if (named && last != null) AgentActors.displayName(last.sender, LocalNicknames.current, LocalNicknameOwners.current) else ""
    val lastLine = remember(last, name) {
        if (last == null) Strings.roomNoMessages else Strings.previewLine(name, AgentSkills.split(ReplyQuote.visibleText(last.text)).body)
    }
    val question = remember(r.messages) { turn?.let { Strings.turnPreview(it, r.messages) }.orEmpty() }
    return when (slot) {
        RoomListSlot.Kind.HALTED -> Strings.roomOutNote(r.halted)
        RoomListSlot.Kind.NOT_JOINED -> Strings.notJoined
        RoomListSlot.Kind.ANSWER -> question.ifEmpty { lastLine }
        RoomListSlot.Kind.WORKING, RoomListSlot.Kind.WAITING, RoomListSlot.Kind.PREVIEW -> lastLine
    }
}

/** 첫 줄 끝의 상태 한 칸 — 하나만 보인다(차례는 `RoomBoard.statusKind`). 알약은 「답변 필요」 하나뿐이고 나머지는 글자다. */
@Composable
private fun RoomState(r: RoomUi, status: RoomBoard.Status, turnCount: Int, now: Long) {
    val colors = LocalHandeColors.current
    val time = r.messages.lastOrNull()?.receivedAtMs?.let { Strings.relativeTime(it, now) }.orEmpty()
    if (status == RoomBoard.Status.TIME && time.isEmpty()) return
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        when (status) {
            RoomBoard.Status.STATE -> StateText(
                when (r.halted) {
                    null -> Strings.roomStatePending
                    RoomListSlot.CLOSED -> Strings.roomStateClosed
                    else -> Strings.roomStateHalted
                },
                colors.text2, FontWeight.SemiBold,
            )
            RoomBoard.Status.ANSWER -> TurnPill(Strings.answerNeededCount(turnCount))
            RoomBoard.Status.UNREAD -> {
                StateText(Strings.unread, colors.accentText, FontWeight.Bold)
                StateText(time, colors.text2)
            }
            RoomBoard.Status.WORKING, RoomBoard.Status.WAITING -> {
                val waiting = status == RoomBoard.Status.WAITING
                SeatDot(agent = true, hollow = waiting)
                StateText(if (waiting) Strings.roomWaiting else Strings.roomWorking, colors.agentText, FontWeight.SemiBold)
            }
            RoomBoard.Status.TIME -> StateText(time, colors.text2)
        }
    }
}

@Composable
private fun StateText(text: String, color: Color, weight: FontWeight = FontWeight.Normal) =
    Text(text, color = color, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = weight, maxLines = 1, softWrap = false)

// ---- 내 차례 줄 ----

/** 맨 위 「내 차례」: 답을 기다리는 방마다 바로 가는 한 줄(#954 ⑤). 목록 순서 그대로이고 방 순서는 건드리지 않는다. */
@Composable
internal fun TurnRows(rooms: List<RoomUi>, side: Dp, onOpen: (String) -> Unit) {
    Column(
        Modifier.fillMaxWidth().padding(start = side, end = side, top = 8.dp, bottom = 10.dp).semantics { contentDescription = Strings.turnTitle },
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        for (room in rooms) TurnRow(roomTitle(room.room)) { onOpen(room.room) }
    }
}

/** 「내 차례」 알약 · 「하람✴️이 답을 기다립니다」 · 화살표. */
@Composable
private fun TurnRow(name: String, onOpen: () -> Unit) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radiusM)
    Row(
        Modifier
            .fillMaxWidth()
            .handeClickable(colors, shape, fill = colors.surface, onClick = onOpen)
            // 낮불은 면이 모두 흰색이라 먹 선으로 묶는다. 밤 · 볕은 면의 색으로 갈라진다(`selLine` 이 투명).
            .border(2.dp, colors.selLine, shape)
            .heightIn(min = 48.dp)
            .padding(start = 12.dp, end = 10.dp, top = 8.dp, bottom = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        TurnPill()
        Text(
            buildAnnotatedString {
                withStyle(SpanStyle(color = colors.text, fontWeight = FontWeight.SemiBold)) { append(name) }
                append(Strings.roomTurnWait(name))
            },
            Modifier.weight(1f), color = colors.text2, fontSize = 15.sp, lineHeight = 20.sp, maxLines = if (bigText()) 3 else 1, overflow = TextOverflow.Ellipsis,
        )
        HandeLineIcon(HandeLine.NEXT, size = 18.dp, color = colors.text2)
    }
}

// ---- 순서 바꾸기 줄 ----

/**
 * 순서를 바꾸는 동안의 줄: 표지 36 · 이름 · 「맨 위로 고정」 · 위 · 아래 단추 44(끌기가 어려운 사람도 쓰게 단추로 옮긴다). 미리보기와 상태는 숨기고,
 * 눌러도 방이 열리지 않는다. 끝에 닿은 단추는 꺼지고, 이미 맨 앞인 방의 핀은 채운 그림이다. 멈춘 방은 맨 위로 고정할 수 없다.
 */
@Composable
internal fun OrderRow(r: RoomUi, me: String, first: Boolean, last: Boolean, onTop: () -> Unit, onStep: (Int) -> Unit) {
    val colors = LocalHandeColors.current
    val label: @Composable (Modifier) -> Unit = { place ->
        Row(place, horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            RoomMark(r, remember(r.senders, me) { RoomRing.seats(r.senders, me) }, 36.dp)
            Text(
                roomTitle(r.room), Modifier.weight(1f), color = colors.text, fontSize = 16.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold,
                maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
        }
    }
    val tools: @Composable () -> Unit = {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            HandeTool(
                HandeLine.PIN, Strings.orderPinTop, color = if (first) colors.accentText else colors.text2, enabled = !first && r.halted == null, held = first,
                onClick = onTop,
            )
            StepButton(HandeLine.UP, Strings.orderUp(r.room), enabled = !first) { onStep(-1) }
            StepButton(HandeLine.DOWN, Strings.orderDown(r.room), enabled = !last) { onStep(1) }
        }
    }
    val frame = Modifier.fillMaxWidth().heightIn(min = 62.dp).padding(horizontal = 16.dp, vertical = 6.dp)
    if (bigText()) {
        Column(frame, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            label(Modifier)
            tools()
        }
    } else {
        Row(frame, horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            label(Modifier.weight(1f))
            tools()
        }
    }
}

/** 위 · 아래 단추: 둘째 단추와 같은 테두리의 네모 44. */
@Composable
private fun StepButton(line: HandeLine, label: String, enabled: Boolean, onClick: () -> Unit) {
    val colors = LocalHandeColors.current
    Box(
        Modifier
            .size(44.dp)
            .handeButton(colors, RoundedCornerShape(Hande.radiusS), ButtonKind.SECONDARY, enabled, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) { HandeLineIcon(line, color = if (enabled) colors.text else colors.disabledFg) }
}

// ---- 새 기기 카드 · 빈 목록 ----

/**
 * 목록과 「내 기기」 위의 새 기기 승인 카드(#574): 누구의 어떤 기기이고 언제까지인지 + 「지문 맞춰 보기」(승인 시트) · 「무시」(프로세스가 다시 떠도
 * 숨기고, 후보는 제 시간에 끝난다). 실패한 까닭은 카드 안에 보인다.
 */
@Composable
internal fun CandidateCard(c: CandidateUi, modifier: Modifier = Modifier, fill: Color? = null, onCompare: () -> Unit, onIgnore: () -> Unit) {
    val colors = LocalHandeColors.current
    val owner = AgentActors.personName(c.actor, LocalNicknames.current, LocalNicknameOwners.current)
    val compare: @Composable (Modifier) -> Unit = { place ->
        HandeButton(if (c.busy) Strings.approving else Strings.candidateCompareButton, place, enabled = !c.busy, onClick = onCompare)
    }
    val ignore: @Composable (Modifier) -> Unit = { place -> HandeButton(Strings.ignoreButton, place, ButtonKind.SECONDARY, enabled = !c.busy, onClick = onIgnore) }
    HandeCard(modifier, padding = 0.dp, fill = fill) {
        Column(Modifier.padding(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(Strings.candidateIncoming, color = colors.text, fontSize = 16.sp, lineHeight = 22.sp, fontWeight = FontWeight.Bold)
                Text(Strings.candidateBody(owner, c.deviceId, c.expiresAt?.let(::clock)), color = colors.text2, fontSize = 15.sp, lineHeight = 22.sp)
                c.message?.let { Text(it, color = colors.warnText, fontSize = 15.sp, lineHeight = 22.sp) }
            }
            if (bigText()) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    compare(Modifier.fillMaxWidth())
                    ignore(Modifier.fillMaxWidth())
                }
            } else {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    compare(Modifier.weight(1f))
                    ignore(Modifier)
                }
            }
        }
    }
}

/** 방이 하나도 없을 때: 점선 고리에 내 자리 하나 · 제목 · 한 줄. */
@Composable
internal fun EmptyRooms(modifier: Modifier = Modifier) {
    val colors = LocalHandeColors.current
    Column(
        modifier.fillMaxWidth().padding(start = 28.dp, end = 28.dp, bottom = 40.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically), horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        BigRingArt(lit = false, size = 132.dp)
        Text(
            Strings.campfireEmpty, Modifier.padding(top = 12.dp), color = colors.text, fontSize = 20.sp, lineHeight = 28.sp, fontWeight = FontWeight.Bold,
            textAlign = TextAlign.Center,
        )
        Text(Strings.emptyRoomsHint, color = colors.text2, fontSize = 15.sp, lineHeight = 22.sp, textAlign = TextAlign.Center)
    }
}
