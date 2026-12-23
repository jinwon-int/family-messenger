// 대화 목록(「A 둘레」, #1174): 머리 · 새 기기 카드 · 「내 차례」 줄 · 방 줄, 그리고 순서 바꾸기와 하드웨어 키보드. 줄의 모양은 RoomRows.kt 에 있다.
package com.seoyoon_family.hande.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Scaffold
import androidx.compose.material3.ScaffoldDefaults
import androidx.compose.material3.Snackbar
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.seoyoon_family.hande.core.CandidateUi
import com.seoyoon_family.hande.core.HardwareKeys
import com.seoyoon_family.hande.core.HubNotice
import com.seoyoon_family.hande.core.HubUi
import com.seoyoon_family.hande.core.RoomBoard
import com.seoyoon_family.hande.core.RoomListReturn
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeButton
import com.seoyoon_family.hande.ui.theme.HandeLine
import com.seoyoon_family.hande.ui.theme.HandeTool
import com.seoyoon_family.hande.ui.theme.HandeWordmark
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.campfireBackground
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow

/** 목록 맨 앞에 늘 있는 항목(새 기기 카드 · 「내 차례」 줄 · 순서 안내). 방 번호 = 항목 번호 − [HEAD_ITEMS]. 방 ID 에는 `/` 가 없다. */
private const val HEAD_KEY = "/head"
private const val HEAD_ITEMS = 1

/**
 * 대화 목록. 「내 기기」는 설정 → 기기에 있고, 받은 초대를 보이는 알림 단추는 두지 않는다(Android 에 그 데이터가 없다).
 * 순서 바꾸기(#549 · #715): 머리의 순서 단추로 켜고 「완료」나 뒤로 가기로 끝낸다. 줄이 [OrderRow] 로 바뀌어 눌러도 방이 열리지 않고, 옮기면 허브가
 * 로컬에 바로 저장하고 릴레이에 올린다(`DeviceHub.moveRoom`). 방이 하나 이하가 되면 조용히 꺼진다.
 * 등록 직후(`HubNotice.Enrolled`)는 토스트 대신 Snackbar 「등록됐어요. 불 곁으로 오세요」.
 */
@Composable
fun RoomListScreen(
    ui: HubUi, onOpen: (String) -> Unit,
    onCompare: (String) -> Unit, onIgnore: (String) -> Unit, onSettings: () -> Unit, onNoticeShown: () -> Unit,
    onMoveRoom: (String, Int) -> Unit = { _, _ -> }, onMoveRoomToTop: (String) -> Unit = {},
    /** 방금 나온 방(#833) — 표시가 없을 때 PageUp/PageDown 의 출발점. 돌아왔을 때 이 방이 화면에 보이게 한다. */
    anchorRoom: String? = null,
    /** 목록 스크롤 위치 — 호출자(HandeRoot)가 들고 있어야 방에 들어갔다 나와도 남는다. */
    roomListState: LazyListState = rememberLazyListState(),
    /** 가로 2단에서 오른쪽에 열려 있는 방. 한 화면씩일 때는 null. */
    selectedRoom: String? = null,
    /** 가로 2단의 왼쪽 칸인가. */
    paned: Boolean = false,
    /** 지금 시각(ms) — 장면 촬영만 고정한다. */
    now: () -> Long = System::currentTimeMillis,
) {
    val colors = LocalHandeColors.current
    val snackbar = remember { SnackbarHostState() }
    // 줄의 「5분 전」이 목록을 열어 둔 동안에도 흘러가게 30초마다 다시 읽는다.
    val read by rememberUpdatedState(now)
    val time by remember { flow { while (true) { emit(read()); delay(30_000) } } }.collectAsStateWithLifecycle(now())
    val canReorder = ui.rooms.size > 1
    var editing by rememberSaveable { mutableStateOf(false) }
    val ordering = editing && canReorder
    // #833 하드웨어 키보드: PageUp/PageDown = 표시 행을 한 칸씩(열지 않음, 테두리) · Enter = 표시된 행 열기 · 순서 모드에서는 움직이지 않음.
    // 키를 받으려면 화면 안에 포커스가 있어야 해서 화면 뿌리를 포커스 대상으로 두고 화면이 뜰 때 포커스를 준다. Esc 는 판정하지 않는다(시스템 「뒤로」 그대로).
    var highlighted by remember { mutableStateOf<Int?>(null) }
    val listFocus = remember { FocusRequester() }
    val listKeys = remember { HeldKeys() }
    // 가로 2단에서 오른쪽 방을 닫으면(selectedRoom → null) 키보드 포커스를 목록으로 되돌린다. 한 화면씩일 때는 늘 null 이라 처음 한 번만.
    LaunchedEffect(selectedRoom) { if (selectedRoom == null) runCatching { listFocus.requestFocus() } }
    // 방에서 돌아왔을 때: 위치는 roomListState 가 그대로 들고 있다. 그 사이 순서가 바뀌어(맨 위로 올림 등) 방금 나온 방이
    // 화면 밖이면 그 방이 보이게 옮긴다 — 보이면 손대지 않는다. 첫 배치가 끝난 뒤에 판단한다(배치 전에는 보이는 항목이 비어 있다).
    LaunchedEffect(Unit) {
        if (anchorRoom == null || ui.rooms.isEmpty()) return@LaunchedEffect
        snapshotFlow { roomListState.layoutInfo.totalItemsCount }.first { it > 0 }
        val visible = roomListState.layoutInfo.visibleItemsInfo.map { it.index - HEAD_ITEMS }
        RoomListReturn.scrollTarget(ui.rooms.map { it.room }, anchorRoom, visible)?.let { roomListState.scrollToItem(it + HEAD_ITEMS) }
    }
    LaunchedEffect(highlighted) { highlighted?.let { if (it in ui.rooms.indices) roomListState.reveal(it + HEAD_ITEMS) } }
    val onListKey: (KeyEvent) -> Boolean = { event ->
        !event.fromSoftKeyboard() && listKeys.dispatch(event) {
            val press = event.hardwarePress()
            val anchor = anchorRoom?.let { a -> ui.rooms.indexOfFirst { it.room == a }.takeIf { it >= 0 } }
            when (val action = press?.let { HardwareKeys.listAction(it, ui.rooms.size, highlighted, anchor, ordering) }) {
                is HardwareKeys.ListAction.Highlight -> { highlighted = action.index; true }
                is HardwareKeys.ListAction.Open -> { onOpen(ui.rooms[action.index].room); true }
                null -> false
            }
        }
    }
    LaunchedEffect(canReorder) { if (!canReorder) editing = false }
    BackHandler(enabled = ordering) { editing = false }
    val enrolled = ui.notice == HubNotice.Enrolled
    LaunchedEffect(enrolled) {
        if (enrolled) {
            snackbar.showSnackbar(Strings.enrolledSnackbar, duration = SnackbarDuration.Short)
            onNoticeShown()
        }
    }
    val side = if (paned) 12.dp else 16.dp
    val turnRooms = remember(ui.rooms, ordering) { RoomBoard.turnRooms(ui.rooms, editing = ordering) }
    Scaffold(
        Modifier.campfireBackground(colors).onPreviewKeyEvent(onListKey).focusRequester(listFocus).focusable(),
        containerColor = Color.Transparent, contentColor = colors.text,
        topBar = {
            ListHead(
                ui.connecting, ordering, onOrder = if (canReorder) ({ editing = true }) else null, onDone = { editing = false }, onSettings = onSettings,
            )
        },
        snackbarHost = {
            Column {
                NoticeHost(if (enrolled) null else ui.notice?.text, onNoticeShown)
                SnackbarHost(snackbar) { data ->
                    Snackbar(data, shape = RoundedCornerShape(Hande.radiusL), containerColor = colors.toastBg, contentColor = colors.toastFg)
                }
            }
        },
    ) { pad ->
        val direction = LocalLayoutDirection.current
        val area = Modifier
            .fillMaxSize()
            .padding(start = pad.calculateStartPadding(direction), top = pad.calculateTopPadding(), end = pad.calculateEndPadding(direction))
        if (ui.rooms.isEmpty()) {
            BoxWithConstraints(area.padding(bottom = pad.calculateBottomPadding())) {
                val height = maxHeight
                Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                    CandidateCards(ui.candidates, side, onCompare, onIgnore)
                    EmptyRooms(Modifier.heightIn(min = height))
                }
            }
        } else {
            // 줄은 내비게이션 바 뒤까지 흐른다. 마지막 줄은 잉걸불 위로 올려 볼 수 있게 아래를 비워 둔다.
            LazyColumn(area, state = roomListState, contentPadding = PaddingValues(bottom = pad.calculateBottomPadding() + 72.dp)) {
                item(key = HEAD_KEY) {
                    // 비어 있어도 높이가 있어야 한다: 높이가 0 이면 목록이 첫 방을 맨 위로 여겨, 나중에 생긴 줄이 화면 위로 숨는다.
                    Column(Modifier.fillMaxWidth().heightIn(min = 1.dp)) {
                        if (ordering) {
                            Text(
                                Strings.orderHint(ui.roomOrderSynced), Modifier.padding(start = 18.dp, end = 18.dp, top = 8.dp, bottom = 10.dp),
                                color = colors.text2, fontSize = 15.sp, lineHeight = 23.sp,
                            )
                        } else {
                            CandidateCards(ui.candidates, side, onCompare, onIgnore)
                            if (turnRooms.isNotEmpty()) TurnRows(turnRooms, side, onOpen)
                        }
                    }
                }
                val me = ui.deviceId.orEmpty()
                itemsIndexed(ui.rooms, key = { _, r -> r.room }) { i, r ->
                    if (ordering) {
                        OrderRow(
                            r, me, first = i == 0, last = i == ui.rooms.lastIndex, onTop = { onMoveRoomToTop(r.room) }, onStep = { onMoveRoom(r.room, it) },
                        )
                    } else {
                        RoomRow(r, me, time, read, paned, open = r.room == selectedRoom, marked = i == highlighted) { onOpen(r.room) }
                    }
                }
            }
        }
    }
}

/**
 * 머리: 왼쪽에 hande(연결 중이면 그 아래 한 줄), 오른쪽에 도구 단추(순서 바꾸기 · 설정). 순서를 바꾸는 동안에는 순서 단추 자리에 글자 「완료」가 온다.
 * [onOrder] 가 null 이면(방이 하나 이하) 순서 단추를 두지 않는다. 낮불만 아래에 선을 긋는다.
 */
@Composable
private fun ListHead(connecting: Boolean, ordering: Boolean, onOrder: (() -> Unit)?, onDone: () -> Unit, onSettings: () -> Unit) {
    val colors = LocalHandeColors.current
    Column(Modifier.background(colors.headBg)) {
        Row(
            Modifier
                .fillMaxWidth()
                .windowInsetsPadding(ScaffoldDefaults.contentWindowInsets.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Top))
                .heightIn(min = 68.dp)
                .padding(start = 18.dp, end = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                HandeWordmark(size = 24.sp, modifier = Modifier.semantics { heading() })
                if (connecting) Text(Strings.connecting, color = colors.text2, fontSize = 13.sp, lineHeight = 18.sp)
            }
            if (ordering) {
                HandeButton(
                    Strings.orderDone, Modifier.padding(end = 4.dp), radius = Hande.radiusS, insetX = 16.dp, label = Strings.orderDoneLabel, onClick = onDone,
                )
            } else if (onOrder != null) {
                HandeTool(HandeLine.ORDER, Strings.orderEditLabel, onClick = onOrder)
            }
            HandeTool(HandeLine.MENU, Strings.settingsButton, onClick = onSettings)
        }
        if (colors.isDay) HorizontalDivider(thickness = colors.lineWidth, color = colors.line)
    }
}

/** 새 기기 승인 요청(#574): 승인 담당 기기(없으면 그 사람의 활성 기기)에게만 온다. */
@Composable
private fun CandidateCards(candidates: List<CandidateUi>, side: Dp, onCompare: (String) -> Unit, onIgnore: (String) -> Unit) {
    for (c in candidates) {
        CandidateCard(
            c, Modifier.padding(start = side, end = side, top = 8.dp, bottom = 4.dp), onCompare = { onCompare(c.deviceId) }, onIgnore = { onIgnore(c.deviceId) },
        )
    }
}
