// 찍을 장면 목록(ShotRunner). 이름은 웹 `web/hande/tools/scenes.js` · iOS `ShotScenes.swift` 와 같다 — 세 앱의 같은 장면을 나란히 놓고 본다.
// 화면 함수를 직접 부른다: 허브(`DeviceHub`)는 릴레이와 신원이 있어야 떠서 `HandeRoot` 를 통째로 띄우지 않는다.
package com.seoyoon_family.hande.scenes

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import com.seoyoon_family.hande.core.AgentApproval
import com.seoyoon_family.hande.core.CandidateUi
import com.seoyoon_family.hande.core.FingerprintRows
import com.seoyoon_family.hande.core.HandeThemeMode
import com.seoyoon_family.hande.core.OutgoingUi
import com.seoyoon_family.hande.core.Phase
import com.seoyoon_family.hande.core.RoomListSlot
import com.seoyoon_family.hande.core.SelfService
import com.seoyoon_family.hande.core.ServerDiscovery
import com.seoyoon_family.hande.core.Settings
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.ApproveSheet
import com.seoyoon_family.hande.ui.BotNameUi
import com.seoyoon_family.hande.ui.DevicesSheet
import com.seoyoon_family.hande.ui.EnrollScreen
import com.seoyoon_family.hande.ui.FatalScreen
import com.seoyoon_family.hande.ui.LocalNicknameOwners
import com.seoyoon_family.hande.ui.LocalNicknames
import com.seoyoon_family.hande.ui.LoginScreen
import com.seoyoon_family.hande.ui.KindlingScreen
import com.seoyoon_family.hande.ui.MyNameUi
import com.seoyoon_family.hande.ui.PickRoomPlaceholder
import com.seoyoon_family.hande.ui.RoomListScreen
import com.seoyoon_family.hande.ui.RoomScreen
import com.seoyoon_family.hande.ui.SettingsSheet
import com.seoyoon_family.hande.ui.SetupScreen
import com.seoyoon_family.hande.ui.TurnDock
import com.seoyoon_family.hande.ui.TurnDockRow
import com.seoyoon_family.hande.ui.TwoPaneLayout
import com.seoyoon_family.hande.ui.theme.HandeTheme
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import kotlinx.coroutines.awaitCancellation

/** 찍는 조건 한 벌. 화면 크기와 글자 크기는 `scripts/shoot-scenes.sh` 가 에뮬레이터에 건다. */
enum class ShotSet {
    /** 폰. */
    PHONE,
    /** 폭은 폰과 같고 긴 화면 — 스크롤 화면을 한 장에 담는다. */
    TALL,
    /** 폰 + 가장 큰 글자(200%). */
    LARGE,
    /** 긴 화면 + 가장 큰 글자. */
    LARGETALL,
    /** 전자잉크 태블릿을 세운 것. */
    TABLET,
    /** 전자잉크 태블릿을 눕힌 것 — 대화 목록과 대화가 나란히. */
    WIDE,
}

/** 장면 하나. [after] = 화면이 뜬 뒤 사람이 하는 일(누르기 · 끌기). */
class Shot(val name: String, vararg val sets: ShotSet, val after: (ShotHands.() -> Unit)? = null, val content: @Composable (HandeThemeMode) -> Unit)

/** 모든 장면을 감싸는 것 — 앱(`HandeRoot`)과 같은 테마 · 이름표 · 바탕. */
@Composable
fun ShotFrame(mode: HandeThemeMode, content: @Composable () -> Unit) {
    HandeTheme(mode) {
        CompositionLocalProvider(LocalNicknames provides ShotCast.PEOPLE, LocalNicknameOwners provides ShotCast.OWNERS) {
            Box(Modifier.fillMaxSize().background(LocalHandeColors.current.bg)) { content() }
        }
    }
}

class ShotScenes(private val context: Context) {
    private val previews = ShotPictures.previews()

    val all: List<Shot> = lists() + rooms() + sheets() + start() + panes()

    // ---- 방 목록 ----

    private fun lists() = listOf(
        Shot("list", ShotSet.PHONE, ShotSet.LARGE, ShotSet.TABLET) { ListPane() },
        Shot("listalerts", ShotSet.PHONE) { ListPane(candidates = listOf(ShotStage.candidate())) },
        Shot("listorder", ShotSet.PHONE, ShotSet.LARGE, after = { tap(Strings.orderEditLabel) }) { ListPane() },
        // 작업 중 다섯과 답변 필요 하나 · 사람들이 있는 방의 다섯 상태(#1233).
        Shot("listbusy", ShotSet.PHONE) { ListPane(rooms = ShotTalks.busy()) },
        Shot("listgroups", ShotSet.PHONE) { ListPane(rooms = ShotTalks.groups()) },
        Shot("listempty", ShotSet.PHONE) { ListPane(rooms = emptyList()) },
        Shot("listoffline", ShotSet.PHONE) { ListPane(connecting = true) },
        // 들어가지 못했거나 멈춘 방은 맨 아래에 있어 끝까지 내려야 보인다.
        Shot("listhalted", ShotSet.PHONE, after = { toBottom() }) { ListPane() },
    )

    // ---- 방 ----

    private fun rooms() = listOf(
        Shot("work", ShotSet.PHONE, ShotSet.LARGE, ShotSet.TABLET) { RoomPane(ShotTalks.work()) },
        // 위로 올려 읽는 중 — 답할 질문이 화면 밖이라 입력창 위에 안내가 뜬다.
        // 보고서는 접힌 채로 오므로(`work`) 눌러서 펼친다. 화면 밖의 것은 누를 수 없어 먼저 맨 위로 올린다.
        Shot("report", ShotSet.PHONE, after = { toTop(); tap(ShotTalks.REPORT_TITLE) }) { RoomPane(ShotTalks.work()) },
        Shot("reportfull", ShotSet.TALL, ShotSet.LARGETALL, after = { tap(ShotTalks.REPORT_TITLE) }) { RoomPane(ShotTalks.work()) },
        Shot("questions", ShotSet.PHONE, ShotSet.LARGE) { RoomPane(ShotTalks.questions()) },
        Shot("questionsfull", ShotSet.TALL) { RoomPane(ShotTalks.questions()) },
        Shot("answering", ShotSet.PHONE, after = { tap("기차표 알림 켜기"); tap("숙소 근처 식당 세 곳 찾기") }) { RoomPane(ShotTalks.questions()) },
        // 답을 보내는 동안 잠긴 카드: 고른 답, 그리고 허락.
        Shot("sending", ShotSet.PHONE, after = { tap("기차표 알림 켜기"); tap(Strings.choiceSendLabel(listOf(1))) }) { RoomPane(ShotTalks.questions()) },
        Shot("approval", ShotSet.PHONE, ShotSet.LARGE) { RoomPane(ShotTalks.approval()) },
        Shot("approving", ShotSet.PHONE) { RoomPane(ShotTalks.approval().with { copy(outgoing = listOf(OutgoingUi(1, AgentApproval.compose(12, true)))) }) },
        // 입력줄 위의 도크만: 한 줄, 그리고 오래된 질문이 섞인 두 줄. 방 안에 뜬 모습은 `report` 에 있다.
        Shot("dock", ShotSet.PHONE, ShotSet.LARGE) { Docks() },
        Shot("stays", ShotSet.PHONE) { RoomPane(ShotTalks.stays()) },
        Shot("family", ShotSet.PHONE, ShotSet.LARGE) { RoomPane(ShotTalks.family()) },
        Shot("familyfull", ShotSet.TALL) { RoomPane(ShotTalks.family()) },
        Shot("group", ShotSet.PHONE) { RoomPane(ShotTalks.group()) },
        Shot("alerts", ShotSet.PHONE) { RoomPane(ShotTalks.alerts()) },
        Shot("news", ShotSet.PHONE) { RoomPane(ShotTalks.news()) },
        Shot("states", ShotSet.PHONE, ShotSet.LARGE) { RoomPane(ShotTalks.states()) },
        Shot("stress", ShotSet.PHONE) { RoomPane(ShotTalks.stress()) },
        Shot("diverged", ShotSet.PHONE) { RoomPane(ShotTalks.group().with { copy(diverged = "epoch_regressed") }) },
        Shot("halted", ShotSet.PHONE, ShotSet.LARGE) { RoomPane(ShotTalks.family().with { copy(halted = ShotTalks.REMOVED) }) },
        Shot("closed", ShotSet.PHONE) { RoomPane(ShotTalks.family().with { copy(halted = ShotTalks.CLOSED) }) },
        Shot("emptyroom", ShotSet.PHONE) { RoomPane(ShotTalks.empty()) },
        // 저장된 대화만 먼저 보이는 동안(릴레이 확인 전).
        Shot("offline", ShotSet.PHONE) { RoomPane(ShotTalks.work(), live = false) },
        Shot("older", ShotSet.PHONE, after = { toTop() }) { RoomPane(ShotTalks.work().with { copy(hasOlder = true) }) },
        // 대화방을 오른쪽으로 밀어 목록으로 나온다(`core/BackSwipe`). 나오지 말아야 할 밀기를 먼저 해 본다 — 하나라도 어긋나면 이 장면이 실패한다.
        Shot("wideback", ShotSet.PHONE, after = { swipeBack() }) { RoomThenList(ShotTalks.stress()) },
        Shot("menu", ShotSet.PHONE, after = { hold(LAST_WORDS) }) { RoomPane(ShotTalks.family()) },
        Shot("selecttext", ShotSet.PHONE, after = { hold(LAST_WORDS); tap(Strings.messageSelectCopy) }) { RoomPane(ShotTalks.family()) },
        Shot("photo", ShotSet.PHONE, after = { tap(Strings.attachmentPhoto) }) { RoomPane(ShotTalks.family()) },
    )

    private fun ShotHands.swipeBack() {
        swipe(from = 0.70f, to = 0.97f)
        check(inRoom()) { "왼쪽 3/5 밖에서 시작했는데 목록으로 나갔다" }
        tap(ShotTalks.STRESS_TITLE)
        toTop()
        check(inRoom()) { "세로로 끌었는데 목록으로 나갔다" }
        val table = wideBlock().first
        swipe(from = 0.55f, to = 0.25f, y = table)
        check(wideBlock().second > 0f) { "표가 옆으로 밀리지 않았다" }
        swipe(from = 0.25f, to = 0.75f, y = table)
        check(inRoom()) { "밀려 있던 표를 되돌렸는데 목록으로 나갔다" }
        check(wideBlock().second == 0f) { "표가 맨 왼쪽으로 돌아오지 않았다" }
        swipe(from = 0.25f, to = 0.75f, y = table)
        check(!inRoom()) { "오른쪽으로 밀었는데 목록으로 나가지 않았다" }
    }

    // ---- 시트: 설정 · 내 기기 · 승인 ----

    private fun sheets() = listOf(
        Shot("settings", ShotSet.PHONE, ShotSet.LARGE, ShotSet.TABLET) { mode -> SettingsPane(mode) },
        // 시트는 화면이 길어도 792 까지만 선다 — 나머지는 끝까지 내려서 찍는다.
        Shot("settingsfull", ShotSet.TALL, ShotSet.LARGETALL, after = { toBottom() }) { mode -> SettingsPane(mode) },
        Shot("nickname", ShotSet.PHONE, ShotSet.LARGE, after = { tap(Strings.nicknameTitle) }) { mode -> SettingsPane(mode) },
        Shot("wipe", ShotSet.PHONE, ShotSet.LARGE, after = { tap(Strings.wipeDevice) }) { mode -> SettingsPane(mode) },
        Shot("devices", ShotSet.PHONE, ShotSet.LARGE) { DevicesPane() },
        Shot("devicesnew", ShotSet.PHONE) { DevicesPane(listOf(ShotStage.candidate())) },
        Shot(
            "approve", ShotSet.PHONE, ShotSet.LARGE, ShotSet.WIDE,
            after = { FingerprintRows.make(ShotStage.FINGERPRINT).take(3).forEachIndexed { i, row -> tap(Strings.fingerprintRowLabel(i + 1, row, false)) } },
        ) { ApprovePane() },
        Shot("rejected", ShotSet.PHONE, after = { tap(Strings.approveMismatchButton) }) { ApprovePane() },
    )

    // ---- 처음 설정 ----

    private fun start() = listOf(
        Shot("server", ShotSet.PHONE, ShotSet.LARGE) { Setup(fresh) },
        Shot("serverfound", ShotSet.PHONE, after = { type("https://example.com"); tap(Strings.findServer) }) {
            Setup(fresh) { ServerDiscovery.Result.Found("https://${ShotStage.SERVER}", "우리 집", ServerDiscovery.WellKnown("https://${ShotStage.SERVER}", "", null, "우리 집", null, null), healthOk = true) }
        },
        Shot("servererror", ShotSet.PHONE, after = { type("https://example.com"); tap(Strings.findServer) }) {
            Setup(fresh) { ServerDiscovery.Result.Unreachable("https://example.com", "status 404") }
        },
        Shot("name", ShotSet.PHONE, ShotSet.LARGE) { Setup(nameless) },
        Shot("nameerror", ShotSet.PHONE, after = { type("엄마"); tap(Strings.save) }) { Setup(nameless) },
        Shot("login", ShotSet.PHONE, ShotSet.LARGE) {
            LoginScreen(named, ShotStage.hub(phase = Phase.NeedsLogin), onGoogle = {}, onSaved = {}, onSettings = {}, onNoticeShown = {})
        },
        Shot("enroll", ShotSet.PHONE, ShotSet.LARGE) { Enroll(SelfService.EnrollMode.SIBLING, expiresAt = ShotClock.at(17, 15)) },
        Shot("enrollfirst", ShotSet.PHONE) { Enroll(SelfService.EnrollMode.OPERATOR) },
        Shot("enrolltaken", ShotSet.PHONE) { Enroll(SelfService.EnrollMode.ID_TAKEN) },
        Shot("kindling", ShotSet.PHONE) { KindlingScreen() },
        Shot("fatal", ShotSet.PHONE) { FatalScreen("방 저장소 응답 없음") {} },
    )

    // ---- 가로 2단 ----

    private fun panes() = listOf(
        Shot("pair", ShotSet.WIDE) { TwoPaneLayout(list = { ListPane(selected = "haram", paned = true) }, detail = { RoomPane(ShotTalks.work(), showBack = false) }) },
        Shot("pairempty", ShotSet.WIDE) { TwoPaneLayout(list = { ListPane(paned = true) }, detail = { PickRoomPlaceholder() }) },
    )

    // ---- 화면 하나씩 ----

    @Composable
    private fun ListPane(
        rooms: List<ShotRoom> = ShotTalks.list(), candidates: List<CandidateUi> = emptyList(), connecting: Boolean = false, selected: String? = null,
        paned: Boolean = false,
    ) {
        val hub = ShotStage.hub(rooms, phase = if (connecting) Phase.Stored else Phase.Ready, candidates = candidates, connecting = connecting)
        RoomListScreen(
            hub.copy(rooms = RoomListSlot.listed(hub.rooms) { it.halted }), onOpen = {}, onCompare = {}, onIgnore = {}, onSettings = {}, onNoticeShown = {},
            selectedRoom = selected, paned = paned, now = { ShotClock.at(17, 5) },
        )
    }

    @Composable
    private fun RoomThenList(room: ShotRoom) {
        var open by remember { mutableStateOf(true) }
        if (open) RoomPane(room, onBack = { open = false }) else ListPane()
    }

    @Composable
    private fun RoomPane(room: ShotRoom, live: Boolean = true, showBack: Boolean = true, onBack: () -> Unit = {}) {
        RoomScreen(
            room.ui, ShotStage.hub(listOf(room), phase = if (live) Phase.Ready else Phase.Stored, connecting = !live), onBack = onBack, onSend = {}, onNoticeShown = {},
            previews = if (live) previews else null, onOpenAttachment = { room.open(it) }, onSendAttachment = { _, _ -> },
            onAttachmentPreview = { room.preview(it) }, live = live, onRetrySend = {}, onLoadOlder = {}, onSwitchRoom = {}, showBack = showBack,
        )
    }

    @Composable
    private fun Docks() = Column(Modifier.statusBarsPadding()) {
        TurnDock(listOf(TurnDockRow(0, "로그인 화면 문구를 골라 주세요.", number = null, stale = false)), onJump = {})
        TurnDock(
            listOf(
                TurnDockRow(0, "숙소 예약 번호를 알려 주세요.", number = 298, stale = true),
                TurnDockRow(1, "여행 준비에서 이어서 할 일을 골라 주세요.", number = 306, stale = false),
            ),
            onJump = {},
        )
    }

    @Composable
    private fun SettingsPane(mode: HandeThemeMode) {
        val bots = listOf("haram" to "하람✴️", "nuri" to "누리✳️").map { (actor, name) -> BotNameUi(actor, name, name, custom = false) }
        ListPane()
        SettingsSheet(
            ShotStage.hub(), onClose = {}, onWipe = {}, onNoticeShown = {}, themeMode = mode, relayHost = ShotStage.SERVER, onDevices = {}, onSiblingRescan = {},
            myName = MyNameUi("오너", custom = true, supported = true), onSaveNickname = { null }, onResetNickname = { null },
            myBots = bots, onSaveBotNickname = { _, _ -> null }, onResetBotNickname = { null },
        )
    }

    @Composable
    private fun DevicesPane(candidates: List<CandidateUi> = emptyList()) {
        ListPane(candidates = candidates)
        DevicesSheet(ShotStage.hub(candidates = candidates), onClose = {}, onCompare = {}, onIgnore = {}, onGrant = {}, onRelease = {}, onNoticeShown = {})
    }

    @Composable
    private fun ApprovePane() {
        val candidates = listOf(ShotStage.candidate())
        ListPane(candidates = candidates)
        ApproveSheet(ShotStage.hub(candidates = candidates), ShotCast.NEW_PHONE, onApprove = {}, onIgnore = {}, onClose = {}, onNoticeShown = {})
    }

    /** [found] 를 주지 않으면 서버 찾기가 끝나지 않는다(누르지 않는 장면). */
    @Composable
    private fun Setup(settings: Settings, found: suspend (String) -> ServerDiscovery.Result = { awaitCancellation() }) = SetupScreen(settings, found, onSaved = {})

    @Composable
    private fun Enroll(mode: SelfService.EnrollMode, expiresAt: Long? = null) {
        val phase = Phase.WaitingEnrollment("""{"device_id":"${ShotCast.ME}","actor":"owner"}""", mode, expiresAt)
        EnrollScreen(ShotStage.hub(phase = phase).copy(rechoose = true), phase, onSettings = {}, onWipe = {}, onRechoose = {}, onRetry = {})
    }

    /** 아무것도 정하지 않은 설정 · 서버만 있는 설정(이름 화면부터) · 다 정한 설정. */
    private val fresh by lazy { ShotStage.settings(context, "fresh") }
    private val nameless by lazy { ShotStage.settings(context, "nameless", relay = "https://${ShotStage.SERVER}") }
    private val named by lazy { ShotStage.settings(context, "named", relay = "https://${ShotStage.SERVER}", actor = "owner") }

    private companion object {
        /** 가족 방의 마지막 글. */
        const val LAST_WORDS = "고마워 👍 그럼 7시에 보자"
    }
}
