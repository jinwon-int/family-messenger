// 화면 3 + 1(#338 B1 골격): 처음 설정 · 등록 대기/세션 · 대화방 목록(`RoomListScreen.kt`) · 대화. 꾸밈 없이 코어 동작을 눌러 볼 수 있는 최소 UI — C 단계가 다듬는다.
// #574 PR 4: 등록 대기의 형제 승인 모드(큰 지문·만료) · 「내 기기」(registrar 부여/해제).
// #584 PR 3: 처음 설정의 서버 주소는 도메인만 — 「서버 찾기」(`.well-known/hande`) 가 서버 이름·주소를 보여 준 뒤 저장.
// #584 Play 출시: 「설정」(정보 · 개인정보처리방침 · 계정 및 데이터 삭제 링크 · 「이 기기 지우기」) — 등록 대기·로그인·목록·오류 화면 어디서나 연다(Play 정책: 앱 안 링크 + 앱 내 삭제 경로).
//   Android 16(targetSdk 36)은 edge-to-edge 강제(adjustResize 무효) → 입력 화면은 `imePadding`/`safeDrawingPadding`, 뒤로가기는 `BackHandler`(predictive back 기본 켜짐).
// 한데 디자인 1차(2026-10-31, docs/design/HANDE-DESIGN-SYSTEM.md): 토큰은 `ui/theme/HandeTheme.kt`(`LocalHandeColors`), 투명 Scaffold/앱바 ·
//   설정 「화면」(밤/낮불). 대화방은 뼈대와 동작만 여기에 있고 조각은 RoomHeader.kt · RoomBubbles.kt · MessageRow.kt · Composer.kt 에 있다(「A 둘레」, #1174).
// 한데 디자인 2차-A(§A1~A6, iOS 전 화면의 M3 판 — 조각은 `ui/theme/HandeKit.kt`): 온보딩 4단계(진행 막대 · ① 서버 찾기 → ② 이름 → ③ 가족 로그인 → ④ 이 기기 등록) ·
//   새 기기 승인 전체 화면(`ApproveScreen`: 8행을 모두 눌러 표시해야 「승인」) · 꺼진 자리 안내 상자 · 설정 재배치(자주 → 드물게 → 위험).
//   Android 에 데이터가 없는 것(알림함·오프닝·로그아웃·서버 바꾸기·전송 상태·입력 중·폐기)은 그리지 않는다. 허브 호출·단계 매핑은 그대로.
// 한데 디자인 3차-A(Android Material 3 관용구): 투명 TopAppBar(64dp, 제목 왼쪽, 아이콘 버튼) · M3 OutlinedTextField(떠 있는 라벨 · isError + supportingText) · M3 Button/OutlinedButton/TextButton(알약) ·
//   설정 「화면」 = SingleChoiceSegmentedButtonRow · 「이 기기 지우기」 확인 = AlertDialog(반경 28, surfaceContainerHigh) — 바텀시트 없음 · 「등록 정보 공유」 = OutlinedButton + share ·
//   정책 링크 행은 open_in_new. 아이콘은 `ui/theme/HandeIcons.kt`(2차-B 아이콘 세트 + Material Symbols 짝 글리프, 라이브러리 의존 없음).
// 2차-B 낮불 세부: 꺼진 자리 = 흐림 대신 점선 1.5 회색 테두리 + 회색 글자 · 승인 표시 = 먹 채움 + 종이 ✓ · 위험 구역 2px · 토스트 먹 면.
//   전송 상태 말풍선(#837): 보내는 즉시 「보내는 중…」, 실패하면 「보내지 못함 · 다시 보내기」(`RoomUi.outgoing` → `OutgoingRow`). 「연결되면」은 없다(대기열 글도 보내는 중).
// #833 하드웨어 키보드 단축키(iOS 규칙 전체, End = Esc): 대화방(작성창 · 대화 읽기 · 선택 모드 + 「선택해서 복사」 창) ·
//   선택지 Alt+숫자 — 판정은 `core/HardwareKeys`·`AgentChoiceKeys`, 키 읽기는 `ui/HardwareKeyInput.kt`. 방별 초안은 `SaveableStateHolder`.
package com.seoyoon_family.hande.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreInterceptKeyBeforeSoftKeyboard
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.seoyoon_family.hande.core.AttachmentFiles
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.seoyoon_family.hande.BuildConfig
import com.seoyoon_family.hande.core.ActivityLine
import com.seoyoon_family.hande.core.AgentActors
import com.seoyoon_family.hande.core.AgentApproval
import com.seoyoon_family.hande.core.AgentChoiceKeys
import com.seoyoon_family.hande.core.AgentChoices
import com.seoyoon_family.hande.core.AgentChoicesMulti
import com.seoyoon_family.hande.core.AlertRefs
import com.seoyoon_family.hande.core.RoomListSlot
import com.seoyoon_family.hande.core.RoomNotice
import com.seoyoon_family.hande.core.AppLogin
import com.seoyoon_family.hande.core.BottomFollow
import com.seoyoon_family.hande.core.CandidateUi
import com.seoyoon_family.hande.core.DeviceHub
import com.seoyoon_family.hande.core.FingerprintRows
import com.seoyoon_family.hande.core.HardwareKeys
import com.seoyoon_family.hande.core.HardwareKeys.RoomAction
import com.seoyoon_family.hande.core.HardwareKeys.RoomMode
import com.seoyoon_family.hande.core.HandeThemeMode
import com.seoyoon_family.hande.core.HubUi
import com.seoyoon_family.hande.core.LinkPreviews
import com.seoyoon_family.hande.core.PreviewSites
import com.seoyoon_family.hande.core.MessageCopy
import com.seoyoon_family.hande.core.MessagePresentation
import com.seoyoon_family.hande.core.MessageRuns
import com.seoyoon_family.hande.core.LoginLauncher
import com.seoyoon_family.hande.core.MessageUi
import com.seoyoon_family.hande.core.Nicknames
import com.seoyoon_family.hande.core.Phase
import com.seoyoon_family.hande.core.PhotoSwipePage
import com.seoyoon_family.hande.core.RoomUi
import com.seoyoon_family.hande.core.SelfService
import com.seoyoon_family.hande.core.ServerDiscovery
import com.seoyoon_family.hande.core.Settings
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.core.ThumbSource
import com.seoyoon_family.hande.core.ThumbnailSizing
import com.seoyoon_family.hande.core.TimelineStamps
import com.seoyoon_family.hande.core.TwoPane
import com.seoyoon_family.hande.ui.theme.Chevron
import com.seoyoon_family.hande.ui.theme.DangerButton
import com.seoyoon_family.hande.ui.theme.DetailDisclosure
import com.seoyoon_family.hande.ui.theme.DotsRow
import com.seoyoon_family.hande.ui.theme.FieldLabel
import com.seoyoon_family.hande.ui.theme.FingerprintList
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeCard
import com.seoyoon_family.hande.ui.theme.HandeColors
import com.seoyoon_family.hande.ui.theme.HandeIcons
import com.seoyoon_family.hande.ui.theme.HandeOutlinedField
import com.seoyoon_family.hande.ui.theme.HandeTextButton
import com.seoyoon_family.hande.ui.theme.HandeWordmark
import com.seoyoon_family.hande.ui.theme.LinkButton
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.OnboardingTitle
import com.seoyoon_family.hande.ui.theme.PrimaryButton
import com.seoyoon_family.hande.ui.theme.SeatDot
import com.seoyoon_family.hande.ui.theme.SecondaryButton
import com.seoyoon_family.hande.ui.theme.SectionRow
import com.seoyoon_family.hande.ui.theme.StepBar
import com.seoyoon_family.hande.ui.theme.WarnBox
import com.seoyoon_family.hande.ui.theme.disabledOutline
import com.seoyoon_family.hande.ui.theme.fixedSp
import kotlin.math.abs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import java.text.SimpleDateFormat
import java.time.LocalDate
import java.time.ZoneId
import java.util.Date
import java.util.Locale

/**
 * 닉네임 표(#1077 nickname v1, `HubUi.nicknames`) — 보낸 이 이름을 그리는 곳(`AgentActors.displayName(device, LocalNicknames.current, …)`)이
 * 표가 바뀌면(다른 기기에서 바꿈·내가 저장) 다시 그려지게 Compose 상태로 내려 준다. 화면 밖(알림 제목)은 같은 표를 `AgentActors.nicknames` 에서 읽는다.
 */
val LocalNicknames = compositionLocalOf<Map<String, String>> { AgentActors.nicknames }

/**
 * 봇 주인 표(#1077 v1.1, `HubUi.nicknameOwners` — 봇 actor → 주인 actor). 여기 있는 봇만 [LocalNicknames] 의 값으로 그린다(`AgentActors.botName`):
 * 에이전트 말풍선 이름·개인방 이름·알림 봇 이름. 주인 표만 바뀌어도 다시 그려지게 Compose 상태로 내려 준다.
 */
val LocalNicknameOwners = compositionLocalOf<Map<String, String>> { AgentActors.nicknameOwners }

/** 방 이름(`AgentActors.roomLabel`) — 노드 개인방은 봇 이름이라 닉네임·주인 표가 바뀌면 다시 그려지게 Compose 상태로 읽는다(#1077 v1.1). */
@Composable
internal fun roomTitle(room: String): String = AgentActors.roomLabel(room, LocalNicknames.current, LocalNicknameOwners.current)

/**
 * 뿌리: 바탕(`bg`) 위에 화면 하나 — 대화 목록은 제 배경(`campfireBackground`), 설정 · 승인 · 내 기기는 시트의 면(`surfaceRaised`)을 스스로 깐다. `themeMode`/`onThemeMode` 는 설정의 「화면」(밤/낮불) —
 * `MainActivity` 가 `HandeTheme` 모드를 바꾸고 `Settings.theme` 에 적는다(기본값은 다른 호출처가 그대로 컴파일되게 둔 것).
 * `approveId`(2차-A): 목록 카드의 「지문 맞춰 보기」가 고른 후보 — 전체 화면 `ApproveScreen` 으로 연다(Ready 단계에서만).
 */
@Composable
fun HandeRoot(hub: DeviceHub, themeMode: HandeThemeMode = HandeThemeMode.NIGHT, onThemeMode: (HandeThemeMode) -> Unit = {}) {
    val ui by hub.ui.collectAsStateWithLifecycle()
    var openRoom by rememberSaveable { mutableStateOf<String?>(null) }

    var showDevices by rememberSaveable { mutableStateOf(false) }
    var showSettings by rememberSaveable { mutableStateOf(false) }
    var approveId by rememberSaveable { mutableStateOf<String?>(null) }
    // #833 하드웨어 키보드: 방마다 화면 상태(작성 중인 글 등)를 따로 둔다 — PageUp/PageDown 으로 방을 넘겨도 초안이 방별로 남는다.
    // `lastRoom` = 방금 나온 방(목록 PageUp/PageDown 의 출발점). `arrowStep` = 설정 「↑/↓ 키 이동」.
    val roomStates = rememberSaveableStateHolder()
    var lastRoom by rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(openRoom) { openRoom?.let { lastRoom = it } }
    // 대화 목록의 스크롤 위치(오너 요청 2026-11-24): 방을 열면 목록 화면이 통째로 빠졌다가 돌아올 때 새로 그려져 늘 맨 위였다.
    // 목록 밖(여기)에 두고 저장해서, 방에서 나오면(앱의 뒤로·시스템 뒤로 모두) 들어가기 전 위치 그대로 돌아온다(프로세스 복원 포함).
    val roomListState = rememberSaveable(saver = LazyListState.Saver) { LazyListState() }
    var arrowStep by remember { mutableStateOf(HardwareKeys.ArrowScrollStep.from(hub.settings.arrowScrollStep)) }
    val settingsOpen = showSettings && ui.phase !is Phase.Setup
    val approveTarget = approveId
    val approveOpen = !settingsOpen && approveTarget != null && ui.phase is Phase.Ready
    // 가로 화면 2단(오너 요청 2026-12-04): 가로로 돌리면 왼쪽 대화 목록 + 오른쪽 대화창. 회전해도 열린 방·초안·목록 위치는 그대로다
    // (openRoom · roomStates · roomListState 가 모두 rememberSaveable). 판단은 core/TwoPane(가로 + 폭 560dp 이상).
    val configuration = LocalConfiguration.current
    val twoPane = TwoPane.enabled(configuration.orientation == Configuration.ORIENTATION_LANDSCAPE, configuration.screenWidthDp)

    // 시스템 뒤로가기(predictive back 포함): 설정 → 승인 → 대화 → 내 기기 순으로 한 단계씩. 아무것도 열려 있지 않으면 기본 동작(앱 나가기).
    BackHandler(enabled = settingsOpen) { showSettings = false }
    BackHandler(enabled = approveOpen) { approveId = null }
    BackHandler(enabled = !settingsOpen && !approveOpen && openRoom != null) { openRoom = null }
    BackHandler(enabled = !settingsOpen && !approveOpen && openRoom == null && showDevices) { showDevices = false }

    // 「이 기기 지우기」: 설정 화면과 등록 대기(409 `device_exists`, #574 후속)의 버튼이 같은 동작 — 열린 화면을 닫고 허브가 지운 뒤 처음 설정으로.
    val wipe: () -> Unit = { showSettings = false; openRoom = null; showDevices = false; approveId = null; hub.wipeDevice() }

    // #1077: 닉네임 표를 화면 전체에 — 보낸 이 이름이 표가 바뀌면 다시 그려진다(`LocalNicknames`). v1.1: 봇 주인 표도(`LocalNicknameOwners`).
    CompositionLocalProvider(LocalNicknames provides ui.nicknames, LocalNicknameOwners provides ui.nicknameOwners) {
    Box(Modifier.fillMaxSize().background(LocalHandeColors.current.bg)) {
        if (settingsOpen) {
            val onDevices: (() -> Unit)? = if (ui.phase is Phase.Ready) ({ showSettings = false; openRoom = null; showDevices = true }) else null
            // #1077 「내 이름」: 이름(actor)이 정해진 기기만. 저장·되돌리기는 세션이 확인된 뒤(Ready)에만 — 그 전에는 「바꾸기」 없음.
            val myActor = hub.settings.actor
            val myName = myActor?.let { MyNameUi(AgentActors.personName(it, ui.nicknames, ui.nicknameOwners), custom = it in ui.nicknames, supported = ui.nicknameSupported) }
            val onSaveNickname: (suspend (String) -> String?)? = if (ui.phase is Phase.Ready) hub::changeNickname else null
            val onResetNickname: (suspend () -> String?)? = if (ui.phase is Phase.Ready) hub::resetNickname else null
            // #1077 v1.1 「내 에이전트」: 내가 주인인 에이전트(릴레이 owners)만. 릴레이가 닉네임을 모르면(404) 칸 없음(웹과 같다). 저장은 Ready 에서만.
            val myBots: List<BotNameUi> = if (myActor != null && ui.nicknameSupported) {
                Nicknames.ownedBots(ui.nicknameOwners, myActor).map { actor ->
                    BotNameUi(
                        actor, name = AgentActors.botName(actor, ui.nicknames, ui.nicknameOwners), defaultName = AgentActors.botDefaultName(actor),
                        custom = actor in ui.nicknames,
                    )
                }
            } else {
                emptyList()
            }
            val onSaveBotNickname: (suspend (String, String) -> String?)? = if (ui.phase is Phase.Ready) hub::changeBotNickname else null
            val onResetBotNickname: (suspend (String) -> String?)? = if (ui.phase is Phase.Ready) hub::resetBotNickname else null
            SettingsScreen(
                ui, onBack = { showSettings = false }, onWipe = wipe, onNoticeShown = hub::clearNotice, themeMode = themeMode, onThemeMode = onThemeMode,
                relayHost = hub.settings.relayUrl?.substringAfter("://")?.substringBefore('/'), onDevices = onDevices,
                onSiblingRescan = if (ui.phase is Phase.Ready) hub::setSiblingRescan else null,
                arrowStep = arrowStep, onArrowStep = { arrowStep = it; hub.settings.arrowScrollStep = it.raw },
                myName = myName, onSaveNickname = onSaveNickname, onResetNickname = onResetNickname,
                myBots = myBots, onSaveBotNickname = onSaveBotNickname, onResetBotNickname = onResetBotNickname,
            )
            return@Box
        }
        if (approveOpen && approveTarget != null) {
            ApproveScreen(
                ui, deviceId = approveTarget, onApprove = { hub.approve(it) }, onIgnore = { hub.dismissCandidate(it) },
                onClose = { approveId = null }, onNoticeShown = hub::clearNotice,
            )
            return@Box
        }
        when (val phase = ui.phase) {
            Phase.Setup -> SetupScreen(hub.settings, hub::discover) { hub.start() }
            is Phase.WaitingEnrollment -> EnrollScreen(ui, phase, onSettings = { showSettings = true }, onWipe = wipe, onRechoose = { hub.rechooseActor() }) { hub.retryEnrollment() }
            Phase.NeedsLogin -> {
                val context = LocalContext.current
                LoginScreen(hub.settings, ui, onGoogle = { hub.beginLogin(context) }, onSaved = { hub.reconfigure() }, onSettings = { showSettings = true }, onNoticeShown = hub::clearNotice)
            }
            is Phase.Fatal -> MessageScreen(Strings.fatalTitle, phase.message, action = { LinkButton(Strings.settingsButton) { showSettings = true } })
            Phase.Starting -> MessageScreen(Strings.appName, Strings.starting)
            // #766 B: `Stored`(저장된 방·대화 먼저 — 세션 확인 전)와 `Ready` 는 같은 가지다 — `Ready` 로 넘어가도 열린 방·스크롤·작성 중인 글이 그대로다.
            // `Stored` 에서는 세션이 필요한 것(보내기·첨부·선택지 답·링크 미리보기·내 기기)을 꺼 둔다. 「연결 중입니다…」는 `ui.connecting` 이 보인다.
            Phase.Stored, Phase.Ready -> {
                val live = phase is Phase.Ready
                val room = openRoom?.let { name -> ui.rooms.firstOrNull { it.room == name } }
                // 목록에 보일 방 — 닫힌 방은 뺀다(2026-12-07 오너). 열려 있는 방은 위 `room` 이 원본에서 찾으므로 그대로 보인다.
                val listedUi = remember(ui) { ui.copy(rooms = RoomListSlot.listed(ui.rooms) { it.halted }) }
                if (room != null) {
                    // 보고 있는 방의 읽음 위치(#571 후속): 열 때 한 번, 그 뒤 마지막 seq 가 움직일 때마다(새 글·내 전송) · 세션이 확인될 때(#766 B).
                    LaunchedEffect(room.room, room.messages.lastOrNull()?.seq, live) { hub.markRead(room.room) }
                }
                val roomPane: @Composable (RoomUi) -> Unit = { r ->
                    roomStates.SaveableStateProvider(r.room) {
                    RoomScreen(
                        r, ui, onBack = { openRoom = null }, onSend = { text -> hub.send(r.room, text) }, onNoticeShown = hub::clearNotice,
                        onRetrySend = { id -> hub.retrySend(r.room, id) },
                        onLoadOlder = { hub.loadOlder(r.room) },
                        previews = if (live) hub.linkPreviews else null,
                        onOpenAttachment = { seq -> hub.openAttachment(r.room, seq) },
                        onAttachmentPreview = { seq -> hub.attachmentPreview(r.room, seq) },
                        onSendAttachment = { bytes, name -> hub.sendAttachment(r.room, bytes, name) },
                        live = live,
                        // #833 PageUp/PageDown: 목록 순서의 이전·다음 방(끝에서는 그대로).
                        onSwitchRoom = { step -> HardwareKeys.neighbor(r.room, listedUi.rooms.map { it.room }, step)?.let { openRoom = it } },
                        arrowStep = arrowStep,
                        // 2단에서는 목록이 옆에 있으니 뒤로 버튼을 두지 않는다(시스템 뒤로는 여전히 오른쪽 방을 닫는다).
                        showBack = !twoPane,
                    )
                    }
                }
                // 「내 기기」는 설정 → 기기 관리에서 연다.
                val listPane: @Composable () -> Unit = {
                    RoomListScreen(
                        listedUi, onOpen = { openRoom = it },
                        onCompare = { approveId = it }, onIgnore = { hub.dismissCandidate(it) },
                        onSettings = { showSettings = true }, onNoticeShown = hub::clearNotice,
                        onMoveRoom = hub::moveRoom, onMoveRoomToTop = hub::moveRoomToTop,
                        anchorRoom = lastRoom,
                        roomListState = roomListState,
                        selectedRoom = if (twoPane) room?.room else null,
                        paned = twoPane,
                    )
                }
                if (showDevices && live && room == null) {
                    LaunchedEffect(Unit) { hub.refreshDevices() }
                    DevicesScreen(ui, onBack = { showDevices = false }, onGrant = { hub.setRoles(it, true) }, onRelease = { hub.setRoles(it, false) }, onNoticeShown = hub::clearNotice)
                } else if (twoPane) {
                    TwoPaneLayout(list = listPane, detail = { if (room != null) roomPane(room) else PickRoomPlaceholder() })
                } else if (room != null) {
                    roomPane(room)
                } else {
                    listPane()
                }
            }
        }
    }
    }
}

/**
 * 가로 화면 2단(오너 요청 2026-12-04): 왼쪽 목록(폭 `TwoPane.listWidthDp`) · 세로 구분선 · 오른쪽 대화창.
 * 두 단이 각자 Scaffold 라서, 왼쪽 단은 오른쪽 가장자리 인셋을·오른쪽 단은 왼쪽 가장자리 인셋(노치·내비게이션 바)을 소비해 두 번 비켜 서지 않게 한다.
 */
@Composable
internal fun TwoPaneLayout(list: @Composable () -> Unit, detail: @Composable () -> Unit) {
    val colors = LocalHandeColors.current
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val listWidth = TwoPane.listWidthDp(maxWidth.value.toInt()).dp
        Row(Modifier.fillMaxSize()) {
            Box(Modifier.width(listWidth).fillMaxHeight().consumeWindowInsets(WindowInsets.safeDrawing.only(WindowInsetsSides.End))) { list() }
            VerticalDivider(thickness = colors.lineWidth, color = colors.line)
            Box(Modifier.weight(1f).fillMaxHeight().consumeWindowInsets(WindowInsets.safeDrawing.only(WindowInsetsSides.Start))) { detail() }
        }
    }
}

/** 2단에서 아직 고른 방이 없을 때 오른쪽 자리: 둘러앉은 큰 둘레 그림과 한 줄. */
@Composable
internal fun PickRoomPlaceholder() {
    val colors = LocalHandeColors.current
    Column(
        Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(32.dp, Alignment.CenterVertically), horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        BigRingArt(lit = true)
        Text(Strings.pickRoom, color = colors.text2, fontSize = 16.sp, lineHeight = 24.sp, textAlign = TextAlign.Center)
    }
}

/** 시각 한 줄(요청·만료 표시 — 시각만, 카운트다운 없음). */
internal fun clock(ms: Long): String = SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date(ms))

/** 릴레이 호스트(표시용): `https://relay.example/` → `relay.example`. */
private fun hostOf(url: String): String = url.substringAfter("://").substringBefore('/')

@Composable
internal fun MessageScreen(title: String, body: String, action: (@Composable () -> Unit)? = null) {
    Column(Modifier.fillMaxSize().safeDrawingPadding().padding(24.dp), verticalArrangement = Arrangement.Center) {
        Text(title, style = MaterialTheme.typography.titleLarge)
        Spacer(Modifier.height(12.dp))
        Text(body)
        if (action != null) {
            Spacer(Modifier.height(12.dp))
            action()
        }
    }
}

/** 정책 링크(#584 Play): 브라우저(Custom Tabs, 없으면 ACTION_VIEW)로 연다. 브라우저가 아예 없으면 `onFailed`. */
internal fun openPolicy(context: Context, url: String, onFailed: () -> Unit) {
    try {
        LoginLauncher.open(context, url)
    } catch (_: AppLogin.Failure) {
        onFailed()
    }
}

/** 「등록 정보 공유」: 시스템 공유 시트(ACTION_SEND, text/plain). 받을 앱이 없으면 `onFailed`(호출처가 클립보드로 대신한다). */
private fun shareText(context: Context, text: String, onFailed: () -> Unit) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
    try {
        context.startActivity(Intent.createChooser(send, null))
    } catch (_: ActivityNotFoundException) {
        onFailed()
    }
}

/**
 * 「이 기기 지우기」 확인 — 설정 화면과 등록 대기(ID 사용 불가)에서 같은 문구·같은 동작(#574 후속). 3차-A: 바텀시트 대신 M3 `AlertDialog`(안정 API) —
 * 시트의 면(`surfaceRaised`) · 제목 24/500 · 본문 15 · TextButton 「취소」/「지우기」(위험 글자색). 「지우기」가 기본 포커스를 받지 않는다.
 */
@Composable
internal fun WipeConfirmDialog(onConfirm: () -> Unit, onDismiss: () -> Unit) =
    DangerConfirmDialog(Strings.wipeDialogTitle, Strings.wipeDialogBody, Strings.wipeDialogConfirm, onConfirm, onDismiss)

/** #1031 B: 등록 대기 화면의 「이름 다시 입력」 확인 — 「이 기기 지우기」와 같은 모양(웹 `strings.rechoose` 와 같은 문장). */
@Composable
internal fun RechooseConfirmDialog(actor: String, onConfirm: () -> Unit, onDismiss: () -> Unit) =
    DangerConfirmDialog(Strings.rechooseDialogTitle, Strings.rechooseDialogBody(actor), Strings.rechooseDialogConfirm, onConfirm, onDismiss)

/** 되돌릴 수 없는 일의 확인(3차-A: M3 `AlertDialog` · TextButton 「취소」/위험 색 확인). */
@Composable
private fun DangerConfirmDialog(title: String, body: String, confirm: String, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    val colors = LocalHandeColors.current
    AlertDialog(
        onDismissRequest = onDismiss,
        shape = MaterialTheme.shapes.extraLarge,
        containerColor = colors.surfaceRaised,
        titleContentColor = colors.text,
        textContentColor = colors.text2,
        title = { Text(title, fontSize = 24.sp, lineHeight = 32.sp, fontWeight = FontWeight.Medium) },
        text = { Text(body, fontSize = 15.sp, lineHeight = 23.sp) },
        confirmButton = {
            TextButton(onClick = onConfirm, colors = ButtonDefaults.textButtonColors(contentColor = colors.warnText)) { Text(confirm) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss, colors = ButtonDefaults.textButtonColors(contentColor = colors.agentText)) { Text(Strings.cancel) }
        },
    )
}

// ---- 온보딩 4단계(2차-A §A2) ----

/**
 * 온보딩 화면 틀: 진행 막대(4칸) + (뒤로 / 오른쪽 위 링크) + (워드마크) + 제목 28/600 + 내용(스크롤) + 아래 버튼 칸(좌우 24·상하 12).
 * `safeDrawingPadding` 이 시스템 바·키보드를 모두 피한다(edge-to-edge). 알림은 맨 아래 토스트.
 */
@Composable
private fun OnboardingFrame(
    step: Int,
    title: String?,
    wordmark: Boolean = false,
    onBack: (() -> Unit)? = null,
    topEnd: (@Composable () -> Unit)? = null,
    notice: String? = null,
    onNoticeShown: () -> Unit = {},
    footer: @Composable ColumnScope.() -> Unit,
    content: @Composable ColumnScope.() -> Unit,
) {
    Box(Modifier.fillMaxSize().safeDrawingPadding()) {
        Column(Modifier.fillMaxSize()) {
            StepBar(step, modifier = Modifier.padding(horizontal = 24.dp, vertical = 10.dp))
            Column(
                Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(start = 24.dp, end = 24.dp, top = 18.dp, bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy(18.dp),
            ) {
                if (onBack != null || topEnd != null) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        if (onBack != null) LinkButton("‹ ${Strings.onboardingBack}", onClick = onBack)
                        Spacer(Modifier.weight(1f))
                        topEnd?.invoke()
                    }
                }
                if (wordmark) HandeWordmark()
                if (title != null) OnboardingTitle(title)
                content()
            }
            Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp), content = footer)
        }
        Box(Modifier.align(Alignment.BottomCenter)) { NoticeHost(notice, onNoticeShown) }
    }
}

/**
 * 처음 설정(#584 PR 3 → 2차-A ①②): ① 서버 찾기 — 「서버 찾기」가 `.well-known/hande` 로 릴레이를 찾아 이름·주소 카드를 보여 주고 버튼이 「이 서버로 계속」으로 바뀐다
 * (릴레이 주소를 그대로 적은 옛 길은 문서가 없을 때의 폴백으로 그대로). ② 이름 — 이미 정해진 기기(`settings.actor != null`)는 건너뛰고 바로 저장.
 * 운영자용 세션 값은 ③ 가족 로그인의 「직접 입력」으로 옮겼다(같은 `Settings.accessToken`). 정책 링크는 로그인 전에도 보인다(#584 Play).
 */
@Composable
fun SetupScreen(settings: Settings, onDiscover: suspend (String) -> ServerDiscovery.Result, onSaved: () -> Unit) {
    val colors = LocalHandeColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    // #1031 B: 「이름 다시 입력」 뒤에는 서버가 남고 이름만 없다(서버는 이름과 함께만 저장되므로 이 조합은 그때뿐) — ② 이름부터, 뒤로 가면 ① 서버.
    var step by rememberSaveable { mutableStateOf(if (settings.relayUrl != null && settings.actor == null) 2 else 1) }
    var server by rememberSaveable { mutableStateOf(settings.relayUrl ?: "") }
    var actor by rememberSaveable { mutableStateOf(settings.actor ?: "") }
    var error by remember { mutableStateOf<String?>(null) }
    var linkError by remember { mutableStateOf<String?>(null) }
    var actorInvalid by remember { mutableStateOf(false) }
    var searching by remember { mutableStateOf(false) }
    var found by remember { mutableStateOf<ServerDiscovery.Result.Found?>(null) }
    val needsActor = settings.actor == null

    fun save(f: ServerDiscovery.Result.Found) {
        settings.relayUrl = f.baseUrl
        settings.serverName = f.name
        if (settings.actor == null) settings.actor = actor.trim()
        onSaved()
    }

    fun discover(then: ((ServerDiscovery.Result.Found) -> Unit)? = null) {
        if (searching) return
        searching = true; error = null; found = null
        scope.launch {
            val r = onDiscover(server)
            searching = false
            when (r) {
                is ServerDiscovery.Result.Found -> { found = r; then?.invoke(r) }
                ServerDiscovery.Result.BadInput -> error = Strings.serverBadInput
                is ServerDiscovery.Result.TooOld -> error = Strings.serverTooOld(r.required, r.current)
                is ServerDiscovery.Result.Unreachable -> error = Strings.serverUnreachable(r.baseUrl, r.detail)
            }
        }
    }

    fun confirmActor() {
        if (!Settings.validActor(actor.trim())) { actorInvalid = true; return }
        actorInvalid = false
        val f = found
        if (f != null) save(f) else discover { save(it) } // 회전 등으로 찾은 서버를 잃었으면 다시 찾고 저장
    }

    BackHandler(enabled = step == 2) { step = 1 }

    if (step == 1) {
        val f = found
        OnboardingFrame(
            step = 1, title = Strings.serverStepTitle, wordmark = true,
            notice = linkError, onNoticeShown = { linkError = null },
            footer = {
                if (f != null && error == null) {
                    PrimaryButton(Strings.serverContinue, enabled = !searching) { if (needsActor) step = 2 else save(f) }
                } else {
                    PrimaryButton(if (searching) Strings.findingServer else Strings.findServer, enabled = !searching && server.isNotBlank()) { discover() }
                }
            },
        ) {
            // #584 PR 4(가이드라인 4.2 대비): 서버 주소가 없어도 앱이 무엇인지 알 수 있는 선언 — 첫 화면 맨 위 카드.
            HandeCard {
                Text(Strings.serverDeclaration, color = colors.text, fontSize = 16.sp, lineHeight = 24.sp, fontWeight = FontWeight.Medium)
            }
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                // 3차-A: M3 OutlinedTextField — 라벨이 선 위에 뜨고, 찾기 실패는 isError + supportingText(오류 카드 대신).
                HandeOutlinedField(
                    server, { server = it; found = null; error = null }, label = Strings.serverAddressLabel, placeholder = Strings.serverAddressPlaceholder, mono = true,
                    error = error, enabled = !searching, keyboardType = KeyboardType.Uri, onDone = { discover() },
                )
                DetailDisclosure(hint = Strings.serverAddressHint, detail = Strings.serverAddressDetail)
                // 로그인 전에도 보이는 정책 링크(#584 Play: 개인정보처리방침은 앱 안에서 열려야 한다). 삭제 안내는 설정 화면에도 있다.
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    LinkButton(Strings.privacyPolicy, size = 13.sp) { openPolicy(context, BuildConfig.PRIVACY_URL) { linkError = Strings.openLinkFailed } }
                    LinkButton(Strings.deleteAccount, size = 13.sp) { openPolicy(context, BuildConfig.DELETE_ACCOUNT_URL) { linkError = Strings.openLinkFailed } }
                }
            }
            if (f != null && error == null) {
                HandeCard {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                            SeatDot(agent = false); SeatDot(agent = false); SeatDot(agent = true)
                        }
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(f.name ?: Strings.serverUnnamed, color = colors.text, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                            Text(hostOf(f.baseUrl), color = colors.text2, fontSize = 13.sp, fontFamily = FontFamily.Monospace, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        Text(Strings.serverFound, color = colors.text2, fontSize = 13.sp)
                    }
                    if (f.wellKnown == null) Text(Strings.serverDirect, Modifier.padding(top = 8.dp), color = colors.text2, fontSize = 13.sp)
                    if (!f.healthOk) Text(Strings.serverGated, Modifier.padding(top = 4.dp), color = colors.text2, fontSize = 13.sp)
                }
            }
        }
    } else {
        OnboardingFrame(
            step = 2, title = Strings.actorStepTitle, onBack = { step = 1 },
            footer = { PrimaryButton(Strings.save, enabled = !searching && actor.isNotBlank()) { confirmActor() } },
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                // 형식 오류는 isError + supportingText 주의 글자색(판정은 `Settings.validActor` 그대로).
                HandeOutlinedField(
                    actor, { actor = it.lowercase(); actorInvalid = false }, label = Strings.actorStepLabel, placeholder = Strings.actorStepPlaceholder, mono = true,
                    error = if (actorInvalid) Strings.actorStepInvalid else null, enabled = !searching, keyboardType = KeyboardType.Ascii, onDone = { confirmActor() },
                )
                DetailDisclosure(hint = Strings.actorStepHint, detail = Strings.actorStepDetail)
            }
            error?.let { ErrorCard(it) }
        }
    }
}

/**
 * 가족 로그인(B2 → 2차-A ③, iOS LoginView 와 같은 구성): 1줄 + 「자세히」 + 주 단추 「Google 계정으로 로그인」(화면의 할 일이 하나).
 * 운영자용 세션 값 붙여넣기는 맨 아래 접힌 행 「직접 입력(운영자용)」 — 숨기지 않되 가족 눈에 덜 띄게. 저장은 그대로 `Settings.accessToken` → `onSaved`.
 */
@Composable
fun LoginScreen(settings: Settings, ui: HubUi, onGoogle: () -> Unit, onSaved: () -> Unit, onSettings: () -> Unit, onNoticeShown: () -> Unit) {
    val colors = LocalHandeColors.current
    var token by rememberSaveable { mutableStateOf("") }
    var manualExpanded by rememberSaveable { mutableStateOf(false) }
    fun connect() {
        if (token.isBlank()) return
        settings.accessToken = token
        token = ""
        onSaved()
    }
    OnboardingFrame(
        step = 3, title = Strings.loginTitle, topEnd = { LinkButton(Strings.settingsButton, onClick = onSettings) },
        notice = ui.notice?.text, onNoticeShown = onNoticeShown,
        footer = {
            HandeCard(padding = 0.dp) {
                SectionRow(divider = false, onClick = { manualExpanded = !manualExpanded }) {
                    Text(Strings.loginManualTitle, Modifier.weight(1f), color = colors.text2, fontSize = 15.sp)
                    Chevron(down = manualExpanded)
                }
                if (manualExpanded) {
                    Column(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        HandeOutlinedField(token, { token = it }, label = Strings.loginField, mono = true, secure = true, onDone = { connect() })
                        SecondaryButton(Strings.loginButton, enabled = token.isNotBlank()) { connect() }
                        Text(Strings.loginManualHint, color = colors.text2, fontSize = 13.sp, lineHeight = 18.sp)
                    }
                }
            }
        },
    ) {
        DetailDisclosure(hint = Strings.loginStepLine, detail = Strings.loginStepDetail, hintSize = 16.sp)
        PrimaryButton(Strings.loginGoogle, Modifier.padding(top = 8.dp), enabled = settings.relayUrl != null, height = 52.dp) { onGoogle() }
    }
}

/**
 * 이 기기 등록(#574 → 2차-A ④): 1줄 + 「자세히」(모드별 긴 안내) + 지문 1열 8행(승인 화면과 같은 행·번호) + 기기 이름 모노 +
 * 「운영자 승인을 기다리는 중」/「다른 기기의 승인을 기다리는 중 · HH:mm까지」(점 3개 고정, 만료는 시각만) + 「등록 정보 공유」(시스템 공유; 못 열면 클립보드) + 「등록 확인」.
 * 운영자 JSON 은 「운영자 등록 정보 보기」로 접어 둔다(복사 버튼 포함). 옛 문구의 기술값 「(403 device_subject_mismatch)」는 화면에서 뺐다.
 * ID_TAKEN(409 `device_exists`, #574 후속)에는 「지우고 새로 시작」 — 설정 화면의 「이 기기 지우기」와 같은 확인 대화상자·같은 동작(`onWipe`).
 */
@Composable
fun EnrollScreen(ui: HubUi, phase: Phase.WaitingEnrollment, onSettings: () -> Unit, onWipe: () -> Unit, onRechoose: () -> Unit, onRetry: () -> Unit) {
    val colors = LocalHandeColors.current
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    var toast by remember { mutableStateOf<String?>(null) }
    var operatorShown by rememberSaveable { mutableStateOf(false) }
    var confirmWipe by rememberSaveable { mutableStateOf(false) }
    var confirmRechoose by rememberSaveable { mutableStateOf(false) }
    val mode = phase.mode
    val json = phase.json
    val detail = when (mode) {
        SelfService.EnrollMode.SIBLING -> Strings.enrollSiblingBody
        SelfService.EnrollMode.ID_TAKEN -> Strings.enrollIdTaken
        SelfService.EnrollMode.OPERATOR -> "${Strings.enrollBody} ${Strings.enrollOperatorOnly}"
    }
    val status = when (mode) {
        SelfService.EnrollMode.SIBLING -> phase.expiresAt?.let { Strings.enrollWaitingSiblingUntil(clock(it)) } ?: Strings.enrollWaitingSibling
        SelfService.EnrollMode.ID_TAKEN, SelfService.EnrollMode.OPERATOR -> Strings.enrollWaitingOperator
    }
    val rows = remember(ui.fingerprint) { FingerprintRows.make(ui.fingerprint ?: "") }
    fun copyJson() { clipboard.setText(AnnotatedString(json)); toast = Strings.copiedToast }

    OnboardingFrame(
        step = 4, title = Strings.enrollTitle, topEnd = { LinkButton(Strings.settingsButton, onClick = onSettings) },
        notice = toast, onNoticeShown = { toast = null },
        footer = {
            if (mode != SelfService.EnrollMode.ID_TAKEN && json.isNotEmpty()) {
                // 3차-A: OutlinedButton + share 아이콘 → 시스템 공유 시트.
                SecondaryButton(
                    Strings.shareRegistration,
                    icon = { Icon(HandeIcons.share(colors.text), contentDescription = null, Modifier.size(20.dp), tint = Color.Unspecified) },
                ) { shareText(context, json) { copyJson() } }
            }
            LinkButton(Strings.enrolledButton, Modifier.align(Alignment.CenterHorizontally), onClick = onRetry)
            // #1031 B: 체인에 오른 적 없는 기기만(`HubUi.rechoose`, 허브가 누를 때 `/v2/me` 로 다시 판정) — 잘못 넣은 이름을 등록 전에 고친다.
            if (ui.rechoose && mode != SelfService.EnrollMode.ID_TAKEN) {
                LinkButton(Strings.rechooseButton, Modifier.align(Alignment.CenterHorizontally)) { confirmRechoose = true }
            }
        },
    ) {
        DetailDisclosure(hint = Strings.enrollStepLine, detail = detail, hintSize = 15.sp)
        if (mode == SelfService.EnrollMode.ID_TAKEN) {
            ErrorCard(Strings.enrollIdTaken)
            DangerButton(Strings.wipeAndRestart) { confirmWipe = true }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                FieldLabel(Strings.fingerprintLabel)
                FingerprintList(rows)
            }
            Row(Modifier.padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                DotsRow(colors.person)
                Text(status, color = colors.text, fontSize = 15.sp)
            }
        }
        Text("${Strings.deviceIdLabel} ${ui.deviceId ?: ""}", Modifier.padding(horizontal = 4.dp), color = colors.text2, fontSize = 13.sp, fontFamily = FontFamily.Monospace)
        // 운영자 CLI(`-add-device`)에 줄 등록 JSON — 접어 두되 숨기지 않는다.
        LinkButton(if (operatorShown) Strings.hideOperatorInfo else Strings.showOperatorInfo) { operatorShown = !operatorShown }
        if (operatorShown) {
            HandeCard(padding = 12.dp) { Text(json, color = colors.text, fontSize = 12.sp, lineHeight = 17.sp, fontFamily = FontFamily.Monospace) }
            SecondaryButton(Strings.copyRegistration, height = 44.dp) { copyJson() }
        }
    }
    if (confirmWipe) WipeConfirmDialog(onConfirm = { confirmWipe = false; onWipe() }, onDismiss = { confirmWipe = false })
    if (confirmRechoose) RechooseConfirmDialog(
        actor = ui.deviceId?.substringBefore('-') ?: "", onConfirm = { confirmRechoose = false; onRechoose() }, onDismiss = { confirmRechoose = false },
    )
}

// ---- 새 기기 승인(2차-A §A1) ----

/** 승인할 기기의 정보: 15 보조 + 기기 이름 모노 18 + 「HH:mm에 요청했고 HH:mm에 끝납니다.」 14(아는 시각만). */
@Composable
private fun CandidateInfo(c: CandidateUi) {
    val colors = LocalHandeColors.current
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(Strings.candidateIncoming, color = colors.text2, fontSize = 15.sp)
        Text(c.deviceId, color = colors.text, fontSize = 18.sp, fontFamily = FontFamily.Monospace, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Strings.candidateTimes(c.createdAt?.let(::clock), c.expiresAt?.let(::clock))?.let { Text(it, color = colors.text2, fontSize = 14.sp) }
    }
}

/**
 * 지문 맞춰 보기 → 승인, 전체 화면(iOS CandidateApprovalView · 웹 approve 시트 relay 모드). 「대충 승인」을 막는 세 겹(§A1):
 * 등록 화면과 같은 1열·같은 번호, 행마다 직접 눌러 표시(8행 전부 표시 전엔 「승인」 꺼짐 — 「8줄을 모두 맞춰 보세요」), 「한 줄이라도 다르면…」 경고 + 같은 높이의 「다릅니다」.
 * 승인은 기존 `DeviceHub.approve`(코어가 지문을 다시 계산해 다르면 거부). 결과 판정: 누른 뒤 후보가 목록에서 사라지면 승인됨(허브가 승인 뒤 제거),
 * 바쁨이 끝났는데 남아 있으면 실패(사유는 `message`). 「다릅니다」 = 후보를 무시(`dismissCandidate`) + 「승인하지 않았습니다」 + 진단 기록 복사.
 * 표시 상태는 회전하면 비워진다(`remember`) — 다시 맞춰 보게 하는 쪽이 안전하다.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ApproveScreen(ui: HubUi, deviceId: String, onApprove: (String) -> Unit, onIgnore: (String) -> Unit, onClose: () -> Unit, onNoticeShown: () -> Unit) {
    val colors = LocalHandeColors.current
    val clipboard = LocalClipboardManager.current
    val candidate = ui.candidates.firstOrNull { it.deviceId == deviceId }
    val first = remember { candidate }
    val info = candidate ?: first
    var ticked by remember { mutableStateOf(emptySet<Int>()) }
    var submitted by remember { mutableStateOf(false) }
    var sawBusy by remember { mutableStateOf(false) }
    var outcome by rememberSaveable { mutableStateOf<String?>(null) } // "approved" | "rejected"
    var toast by remember { mutableStateOf<String?>(null) }
    val rows = remember(info?.fingerprint) { FingerprintRows.make(info?.fingerprint ?: "") }
    val allTicked = rows.isNotEmpty() && ticked.size == rows.size
    val busy = candidate?.busy == true

    LaunchedEffect(candidate, submitted) {
        if (outcome != null) return@LaunchedEffect
        if (!submitted) {
            if (candidate == null) onClose() // 만료·다른 기기의 승인 등으로 사라졌다 — 비교할 것이 없다
            return@LaunchedEffect
        }
        when {
            candidate == null -> outcome = "approved"
            candidate.busy -> sawBusy = true
            sawBusy -> { submitted = false; sawBusy = false } // 바쁨이 끝났는데 남아 있다 = 실패(사유는 카드의 message)
        }
    }

    fun diagnostics(): String = buildString {
        appendLine("hande new-device candidate — rejected by user (fingerprint mismatch)")
        appendLine("candidate: ${info?.deviceId ?: deviceId}")
        appendLine("actor: ${info?.actor ?: "?"}")
        appendLine("fingerprint: ${info?.fingerprint ?: "?"}")
        appendLine("created_at: ${info?.createdAt?.let(::clock) ?: "?"} · expires_at: ${info?.expiresAt?.let(::clock) ?: "?"}")
        appendLine("last_message: ${info?.message ?: "-"}")
        appendLine("this_device: ${ui.deviceId ?: "?"} · server: ${ui.server ?: "?"}")
    }

    Scaffold(
        containerColor = colors.surfaceRaised, contentColor = colors.text,
        topBar = {
            HandeTopBar(title = { Text(Strings.candidatesTitle) }, navigationIcon = { CloseButton(onClose) })
        },
        snackbarHost = { NoticeHost(ui.notice?.text ?: toast) { toast = null; onNoticeShown() } },
    ) { pad ->
        when (outcome) {
            "approved" -> ResultColumn(pad, footer = { PrimaryButton(Strings.approveConfirmButton, onClick = onClose) }) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { SeatDot(agent = false, size = 12.dp); SeatDot(agent = false, size = 12.dp); SeatDot(agent = false, size = 12.dp) }
                Text(Strings.approvedTitle(deviceId), color = colors.text, fontSize = 22.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                Text(Strings.approvedBody, color = colors.text2, fontSize = 16.sp, lineHeight = 24.sp, textAlign = TextAlign.Center)
            }
            "rejected" -> ResultColumn(pad, footer = {
                SecondaryButton(Strings.copyDiagnosticsButton) { clipboard.setText(AnnotatedString(diagnostics())); toast = Strings.copiedToast }
                PrimaryButton(Strings.close, onClick = onClose)
            }) {
                Box(Modifier.size(12.dp).clip(CircleShape).background(colors.disabledFg))
                Text(Strings.rejectedTitle, color = colors.text, fontSize = 22.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                Text(Strings.rejectedBody(deviceId), color = colors.text2, fontSize = 16.sp, lineHeight = 24.sp, textAlign = TextAlign.Center)
            }
            else -> Column(Modifier.padding(pad).fillMaxSize()) {
                Column(
                    Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, top = 6.dp, bottom = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    if (info != null) HandeCard(fill = colors.group) { CandidateInfo(info) }
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(Strings.approveCompareTitle, Modifier.padding(horizontal = 4.dp), color = colors.text, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                        FingerprintList(rows, ticked = ticked, enabled = !busy) { i -> ticked = if (i in ticked) ticked - i else ticked + i }
                        Text(
                            if (allTicked) Strings.approveAllMatched else Strings.approveProgress(ticked.size, rows.size),
                            Modifier.padding(horizontal = 4.dp), color = colors.text2, fontSize = 14.sp,
                        )
                    }
                    WarnBox(Strings.approveWarning)
                    candidate?.message?.let { Text(it, Modifier.padding(horizontal = 4.dp), color = colors.warnText, fontSize = 14.sp) }
                }
                Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    val gateLabel = Strings.approveDisabledAccessibility(rows.size)
                    PrimaryButton(
                        Strings.approveConfirm,
                        if (allTicked) Modifier else Modifier.semantics { contentDescription = gateLabel },
                        enabled = allTicked && !busy && rows.isNotEmpty(),
                        disabledText = if (busy) Strings.approving else Strings.approveDisabled(rows.size),
                    ) { submitted = true; sawBusy = false; onApprove(deviceId) }
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        DangerButton(Strings.approveMismatchButton, Modifier.weight(1f), enabled = !busy) { outcome = "rejected"; onIgnore(deviceId) }
                        SecondaryButton(Strings.approveLaterButton, Modifier.weight(1f), enabled = !busy, height = 46.dp, onClick = onClose)
                    }
                }
            }
        }
    }
}

/** 결과 화면 틀(승인했습니다 / 승인하지 않았습니다): 가운데 글자(성공 표시는 글자로만, 체크 배지 없음) + 아래 버튼. */
@Composable
private fun ResultColumn(pad: PaddingValues, footer: @Composable ColumnScope.() -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.padding(pad).fillMaxSize()) {
        Column(
            Modifier.weight(1f).fillMaxWidth().padding(horizontal = 32.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically), horizontalAlignment = Alignment.CenterHorizontally,
            content = content,
        )
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp), content = footer)
    }
}

/** 「내 기기」(#574 E5): 체인의 내 기기 전부(이 기기 먼저) — 「승인 담당」 · 「폐기됨」 알약·지문, 허용될 때만 지정/해제 링크. 폐기(revoke)는 Android 에 API 가 없어 없다. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DevicesScreen(ui: HubUi, onBack: () -> Unit, onGrant: (String) -> Unit, onRelease: (String) -> Unit, onNoticeShown: () -> Unit) {
    val colors = LocalHandeColors.current
    Scaffold(
        containerColor = colors.surfaceRaised, contentColor = colors.text,
        topBar = { HandeTopBar(title = { Text(Strings.devicesTitle) }, navigationIcon = { BackButton(onBack) }) },
        snackbarHost = { NoticeHost(ui.notice?.text, onNoticeShown) },
    ) { pad ->
        val view = ui.devices
        Column(Modifier.padding(pad).fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (view == null || view.devices.isEmpty()) {
                HandeCard(fill = colors.group) { Text(Strings.devicesEmpty, color = colors.text2, fontSize = 14.sp) }
            } else {
                for (d in view.devices) {
                    val active = d.status == SelfService.STATUS_ACTIVE
                    HandeCard(fill = colors.group) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(d.deviceId, Modifier.weight(1f, fill = false), color = if (active) colors.text else colors.text2, fontSize = 15.sp, fontFamily = FontFamily.Monospace, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (d.isSelf) Pill(Strings.thisDevice, colors.text2, stroke = colors.lineStrong)
                            if (d.registrar) Pill(Strings.registrarPill, colors.surfaceRaised, fill = colors.text)
                            if (!active) Pill(Strings.statusRevoked, colors.text2, stroke = colors.lineStrong)
                        }
                        Text(SelfService.groupedFingerprint(d.fingerprint), Modifier.padding(top = 4.dp), color = colors.text2, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
                        when {
                            d.grant -> LinkButton(Strings.grantButton) { onGrant(d.deviceId) }
                            d.release -> LinkButton(Strings.releaseButton) { onRelease(d.deviceId) }
                            d.lastRegistrar -> Text(Strings.lastRegistrarNote, Modifier.padding(top = 6.dp), color = colors.text2, fontSize = 13.sp)
                        }
                    }
                }
            }
            Text(Strings.devicesHint, Modifier.padding(horizontal = 4.dp), color = colors.text2, fontSize = 13.sp, lineHeight = 18.sp)
        }
    }
}

// ---- 대화방 ----

/** 글 사이의 빈자리와, 앞 글에 이어 쓴 글이 바싹 붙는 자리. */
private val RowGap = 14.dp
private val FollowGap = 5.dp

/**
 * 대화방: 머리(`RoomHeader`) · 어긋남이나 멈춤의 띠 · 글(`MessageRow`)과 맨 아래 활동 줄(`ActivityRow`) · 「내 차례」 도크 · 입력줄(`Composer`).
 * 멈춘 방은 띠가 까닭을 말하고 입력칸이 점선이 되며, 닫힌 방은 입력줄 자리에 안내가 온다. 「덮어 두기」(보관)는 Android 에 없어 두지 않는다.
 * 하드웨어 키보드(#833): 판정은 `core/HardwareKeys`·`AgentChoiceKeys`, 모드 = 작성창 포커스(작성창) · 타임라인 포커스(대화 읽기) · 키로 고른 말풍선(선택 모드).
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun RoomScreen(
    room: RoomUi, ui: HubUi, onBack: () -> Unit, onSend: (String) -> Unit, onNoticeShown: () -> Unit, previews: LinkPreviews? = null,
    onOpenAttachment: (suspend (Long) -> AttachmentFiles.OpenResult)? = null,
    onSendAttachment: ((ByteArray, String?) -> Unit)? = null,
    onAttachmentPreview: (suspend (Long) -> ThumbnailSizing.Preview?)? = null,
    /** 세션이 확인됐나(#766 B, `Phase.Ready`). 아니면 저장된 대화만 보이는 중 — 보내기·첨부·선택지 답을 꺼 둔다. */
    live: Boolean = true,
    /** #837: 「보내지 못함」 말풍선의 「다시 보내기」(보내는 글 id). */
    onRetrySend: ((Long) -> Unit)? = null,
    /** #1024: 대화 맨 위의 「이전 글 더 보기」 — 보관된 앞의 글을 한 쪽 더 읽어 온다(`room.hasOlder` 일 때만 보인다). */
    onLoadOlder: (() -> Unit)? = null,
    /** #833 PageUp(-1)/PageDown(+1) — 목록 순서의 이전·다음 방으로. null 이면 키를 먹기만 한다. */
    onSwitchRoom: ((Int) -> Unit)? = null,
    /** #833 설정 「↑/↓ 키 이동」. */
    arrowStep: HardwareKeys.ArrowScrollStep = HardwareKeys.ArrowScrollStep.STANDARD,
    /** 가로 2단(목록이 옆에 있음)에서는 false — 머리의 뒤로 버튼을 숨긴다. */
    showBack: Boolean = true,
) {
    val colors = LocalHandeColors.current
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val toast: (String) -> Unit = { text -> android.widget.Toast.makeText(context, text, android.widget.Toast.LENGTH_SHORT).show() }
    // #366 C · #338 C 단계 — 첨부: 말풍선을 누르면 열고(이미지·PDF 는 화면 안 뷰어 — PDF 는 #698 C3, 그 밖은 다른 앱으로), 작성창 📎 로 파일을 골라 보낸다.
    val attachments = rememberRoomAttachments(room.room, onSendAttachment, toast)
    RoomAttachmentViewers(attachments, room.messages, toast, onOpenAttachment, onAttachmentPreview)
    var draft by rememberSaveable(room.room) { mutableStateOf("") }
    val listState = rememberLazyListState()
    val halted = room.halted
    // alert-refs-v1(ALERT-REFS-V1 §2): 플릿 알림 `#번호` → 같은 방에서 그 번호로 시작하는 가장 최근 알림으로. 없으면 토스트만.
    val alertScope = rememberCoroutineScope()
    val alertContext = LocalContext.current
    val onAlertRef: (Int, String) -> Unit = { from, id ->
        val target = AlertRefs.targetIndex(room.messages, id, from)
        if (target >= 0) alertScope.launch { listState.animateScrollToItem(target) }
        else android.widget.Toast.makeText(alertContext, Strings.alertRefMissing, android.widget.Toast.LENGTH_SHORT).show()
    }
    // 맨 아래 따라가기: 방에 들어올 때와 새 글이나 작업 상태 말풍선이 생길 때(사라질 때는 아님) 마지막 항목의 아래까지.
    // 들어올 때는 애니메이션 없이 바로(전자잉크에서 맨 위부터 훑어 내려가지 않게).
    val total = room.messages.size + room.outgoing.size + room.statuses.size
    // 셋을 따로 본다: 에이전트 답이 작업 상태 말풍선을 대신하면(글 +1 · 상태 -1) 합계는 같아도 새 글이다.
    // #1024: 글은 개수가 아니라 마지막 seq 로 본다 — `room.messages` 는 최근 글 창이라, 새 글이 와도 개수가 그대로일 수 있고(창이 밀린다)
    // 「이전 글 더 보기」로 앞쪽이 늘 때는 개수만 는다(새 글이 아니다 — 바닥으로 내리면 보던 자리를 잃는다).
    val lastSeq = room.messages.lastOrNull()?.seq ?: 0L
    var shownSizes by remember(room.room) { mutableStateOf<List<Long>?>(null) }
    // 들어와서 바닥으로 내린 뒤에야 참 — 그 전(목록이 잠깐 맨 위에 있는 동안)에는 「이전 글 더 보기」를 그리지 않는다.
    var settled by remember(room.room) { mutableStateOf(false) }
    LaunchedEffect(room.room, lastSeq, room.outgoing.size, room.statuses.size) {
        val now = listOf(lastSeq, room.outgoing.size.toLong(), room.statuses.size.toLong())
        val before = shownSizes
        shownSizes = now
        val grew = before == null || now.indices.any { now[it] > before[it] }
        if (total > 0 && grew) listState.scrollToBottom(animated = before != null, itemCount = total)
        settled = true
    }
    // 바닥 지키기(iOS `followLatest`): 바닥에 있던 동안 사진 썸네일·링크 카드·선택지 카드가 늦게 그려지거나 키보드로 칸이 줄어
    // 최신 글이 밀려나면 다시 바닥으로. 손가락·↑ 키·마우스 휠로 올려서 멈추면 끈다(휠은 아래 목록의 `wheel` 신호, #1137).
    val follow = remember(room.room, listState) { BottomFollow() }
    LaunchedEffect(room.room, listState) {
        snapshotFlow { listState.isScrollInProgress to listState.canScrollForward }.collect { (moving, canForward) ->
            if (follow.observe(moving, canForward)) listState.scrollToBottom(animated = false)
        }
    }
    // agent-choices(#620 · §6 #671 PR D): 에이전트가 `[답변 필요]` 로 명시한 번호 선택지 → 말풍선 아래 카드(open/answered/dismissed). 상태는 타임라인에서 계산(저장 안 함).
    // #1009(§9): 카드는 답하거나 「답변 안 함」을 보내거나 새 질문이 올 때까지 열려 있다 — 열린 카드가 마지막 글이 아닐 수 있다.
    val choiceCards = remember(room.messages) { AgentChoices.cards(room.messages) }
    // 4차 1a(#954 ⑥) 활동 줄: status 줄(오래된 것부터) — 개수는 room.statuses 와 같다(맨 아래 따라가기 계산 그대로).
    // #1077 v1.1: status 줄 이름은 봇 이름(주인이 바꿀 수 있다) — 표가 바뀌면 다시 만든다(`ActivityLine` 은 허브가 먼저 바꾼 프로세스 표를 읽는다).
    val nameTable = LocalNicknames.current
    val ownerTable = LocalNicknameOwners.current
    val activityLines = remember(room.statuses, nameTable, ownerTable) { ActivityLine.lines(room.statuses) }
    val canChoose = halted == null && room.joined && live
    // 4차 1b(#954 ④, 웹 `openTurn`) · #1039(§10.6, 웹·iOS `openTurns`): 방의 열린 「내 차례」 목록(오래된 것 먼저) — §10 질문은 여럿일 수 있고
    // (카드 머리 `Q<seq>` · 답에 번호 인용), 시작 시점 전의 §9 질문은 하나뿐이다. 직접 답변 카드와 입력창 위 도크는 [dockTurns] 를 쓴다.
    val openTurns = remember(room.messages) { AgentChoicesMulti.openTurns(room.messages) }
    // 허락 카드(#1058, 웹 `approvalStatesOf`): 에이전트의 `⚠️ 승인 필요 #n` 글 자리에 말풍선 대신 카드(open/answered/allowed/denied/closed).
    // 열린 요청은 위 `openTurns` 에도 든다(§7.2 — 방 목록 「답변 필요」·도크).
    val approvalStates = remember(room.messages) { AgentApproval.states(room.messages) }
    // #1128(iOS `TimelineStamps` #405): 말풍선 시각(같은 기기 · 같은 분 묶음의 마지막 글에만) · 날짜 구분선(날짜가 바뀌는 글 위). 글 번호와 같은 순서.
    val zone = remember { ZoneId.systemDefault() }
    val stamps = remember(room.messages, zone) { TimelineStamps.compute(room.messages, zone) }
    // 이어 쓴 글(`MessageRuns`): 같은 사람이 잇달아 쓴 글은 붙여 놓고 이름을 되풀이하지 않는다. 보내는 글은 받은 글 뒤에 이어 센다(목록의 항목 번호와 같다).
    val followUps = remember(room.messages, room.outgoing, choiceCards, approvalStates, openTurns, nameTable, ownerTable, zone) {
        val turns = openTurns.mapTo(HashSet()) { it.turn.index }
        val rows = room.messages.mapIndexed { i, m ->
            val open = i in turns || approvalStates[i] != null || choiceCards.getOrNull(i)?.state == AgentChoices.State.Open
            MessageRuns.Row(m.receivedAtMs, m.mine, AgentActors.displayName(m.sender, nameTable, ownerTable), card = open || MessagePresentation.isCard(m))
        }
        val now = System.currentTimeMillis()
        MessageRuns.followUps(rows + room.outgoing.map { MessageRuns.Row(now, mine = true, sender = "", failed = it.failed) }, zone)
    }
    // 꺼진 자리에는 「내 차례」가 없다(목록 「답변 필요」와 같다) — 도크·직접 답변 카드가 쓴다.
    val dockTurns = if (halted != null) emptyList<AgentChoicesMulti.OpenTurn>() else openTurns
    // 도크: 차례 글(항목)이 타임라인 보이는 칸 밖인 차례만 줄로 쌓는다. 아직 배치 전(보이는 항목 없음)이면 숨긴다.
    // #1009(§9.4): `turn.index` 는 마지막 글이 아니라 그 질문 글의 위치다 — 뒤에 글이 쌓여 질문이 위로 밀려도 도크가 그 말풍선으로 데려간다.
    val turnIndices = dockTurns.map { it.turn.index }
    val offscreenTurns by remember(turnIndices, listState) {
        derivedStateOf {
            val visible = listState.layoutInfo.visibleItemsInfo
            if (visible.isEmpty()) emptySet<Int>() else turnIndices.filterTo(HashSet()) { index -> visible.none { it.index == index } }
        }
    }
    // #1039(§10.6): 도크 줄 — 화면 밖 차례마다(오래된 것 먼저) 요약 · `Q<seq>`(§10 질문만) · 7일 넘으면 「오래됨」.
    val dockRows = dockTurns.filter { it.turn.index in offscreenTurns }.map { open ->
        TurnDockRow(
            index = open.turn.index,
            summary = when (val t = open.turn) {
                is AgentChoices.Turn.Choice -> Strings.choiceDockChoice(t.answer)
                is AgentChoices.Turn.Ask -> Strings.choiceDockAsk(t.ask)
                is AgentChoices.Turn.Approval -> Strings.approvalNeededPreview(t.number, t.label)
            },
            number = open.turn.seq.takeIf { open.multi && it > 0 },
            stale = open.stale,
        )
    }
    /** 이 글(타임라인 위치 · seq)이 §10 질문의 열린 차례인가 — 카드 머리 `Q<seq>`, [보내기]·[답변 안 함]·「답 쓰기」가 번호 인용으로 보낸다(§10.3). */
    fun multiTurn(index: Int, m: MessageUi): Boolean =
        m.seq > 0 && openTurns.any { it.multi && it.turn.index == index && it.turn.seq == m.seq }
    /**
     * #1039(§10.3): §10 질문에 보내는 글 — `> 이름 #seq: 요약` + 빈 줄 + 본문(이름은 앱 답장과 같은 이름). §9 질문이면 null(호출 쪽이 지금 글을 보낸다).
     */
    fun numberedReply(index: Int, m: MessageUi, question: AgentChoicesMulti.QuotedQuestion, body: String): String? =
        if (multiTurn(index, m)) AgentChoicesMulti.composeQuoted(AgentActors.displayName(m.sender), m.seq, question, body) else null
    // 「질문으로 가기」: 그 글로 스크롤하고, 카드가 있는 항목 아래끝이 칸 아래에 닿게 더 내린다(카드는 말풍선 아래에 붙는다).
    val jumpToTurn: (Int) -> Unit = { index ->
        alertScope.launch {
            listState.animateScrollToItem(index)
            val info = listState.layoutInfo
            val item = info.visibleItemsInfo.firstOrNull { it.index == index }
            if (item != null) {
                val over = item.offset + item.size - (info.viewportEndOffset - info.afterContentPadding)
                if (over > 0) listState.animateScrollBy(over.toFloat())
            }
        }
    }
    // #690 v2: 이 세션의 미리보기 사이트 목록(받기 전·실패 = v1 폴백). 목록이 도착하면 보이는 말풍선이 링크·카드를 다시 정한다.
    val sitesFlow = remember(previews) { previews?.sites ?: MutableStateFlow(PreviewSites.FALLBACK) }
    val sites by sitesFlow.collectAsStateWithLifecycle()
    // #880 말풍선 답장(iOS `ReplyQuote`): 고른 글을 보낼 때 본문 맨 앞 인용 한 줄로 붙인다(형식 무변경). ✕ 는 답장만 취소(쓰던 글은 그대로).
    var replying by remember(room.room) { mutableStateOf<ReplyTarget?>(null) }
    val sendDraft: () -> Unit = {
        // #1047: iOS 와 같은 규칙 — 끝 공백·줄바꿈만 걷고 앞 들여쓰기는 남긴다(예전에는 trim() 으로 앞까지 지웠다). 비면 보내지 않는다.
        HardwareKeys.outgoingText(draft)?.let { text ->
            // #1039(§10.3): §10 직접 답변 「답 쓰기」의 답장이면 요약을 `[직접 답변] 질문` 으로(`composeQuoted`, 공유 벡터 `quoteCompose`) — 그 질문의 번호가 따라간다.
            onSend(replying?.let { target -> target.body(text) } ?: text)
            replying = null
            draft = ""
        }
    }
    // 선택지 카드의 체크·보내는 중(글 seq 별) — 카드가 화면 밖(LazyColumn 이 내림)이어도 Alt+숫자·Alt+Enter 가 같은 값을 쓰게 방에 둔다.
    val choicePicks = remember(room.room) { mutableStateMapOf<Long, List<Int>>() }
    val choiceSending = remember(room.room) { mutableStateMapOf<Long, Boolean>() }
    val sendChoice: (Long, String) -> Unit = { seq, text ->
        // 보낸 글이 타임라인에 오면 카드가 answered(「답변 안 함」이면 dismissed · 직접 답변 카드는 닫힘)로 바뀐다. 전송이 실패해 글이 안 오면 10초 뒤 다시 켠다.
        choiceSending[seq] = true
        onSend(text)
        scope.launch {
            delay(10_000)
            choiceSending.remove(seq)
        }
    }

    // ---- #833 하드웨어 키보드(iOS RoomView `perform` 과 같은 동작) ----
    // 작성창 커서·IME 조합은 `composerField`(TextFieldValue), 글의 정본은 `draft`(방별 저장) — 보내고 비우거나 저장값이 돌아와 글이 다르면 끝 커서로 맞춘다.
    var composerField by remember(room.room) { mutableStateOf(TextFieldValue(draft, TextRange(draft.length))) }
    fun currentComposer(): TextFieldValue = composerField.let { if (it.text == draft) it else TextFieldValue(draft, TextRange(draft.length)) }
    val setComposer: (TextFieldValue) -> Unit = { v -> composerField = v; draft = v.text }
    val clipboard = LocalClipboardManager.current
    val timelineFocus = remember { FocusRequester() }
    val composerFocus = remember { FocusRequester() }
    var composerFocused by remember { mutableStateOf(false) }
    /** 키로 옮겨 간 말풍선(대화 읽기 말풍선 단위 커서 · 선택 모드 테두리). */
    var keyCursor by remember(room.room) { mutableStateOf<Long?>(null) }
    var selectingByKey by remember(room.room) { mutableStateOf(false) }
    /** 「선택해서 복사」 창에 띄운 글. */
    var selectCopyText by remember(room.room) { mutableStateOf<String?>(null) }
    /** Enter 로 작성창에 들어온 시각(uptime ms) — 그 Enter 의 반복으로 초안을 보내지 않게(`HardwareKeys.suppressSend`). */
    var keyFocusAt by remember { mutableStateOf<Long?>(null) }
    val roomKeys = remember { HeldKeys() }
    val hasComposer = halted == null && room.joined
    // 방을 열면 타임라인에 포커스(= 대화 읽기) — 포커스가 화면 안에 있어야 키가 온다. 손가락으로는 보이는 차이가 없다.
    LaunchedEffect(Unit) { runCatching { timelineFocus.requestFocus() } }

    fun commitComposition() {
        // 한글 등 IME 조합 중인 글자를 확정한 뒤 작성창을 떠난다(#722 교훈 — 조합 글자가 버려지지 않게). 글은 이미 `draft` 에 들어 있다.
        val v = currentComposer()
        if (v.composition != null) setComposer(v.copy(composition = null))
    }
    fun selectedText(): String? =
        if (!selectingByKey) null
        else room.messages.firstOrNull { it.seq == keyCursor }?.let { MessageCopy.text(it) }
    /** #880 왼쪽으로 민 말풍선에 답장: 답할 글을 정하고 작성창에 커서를 넣는다. 저장된 글이면 릴레이 seq 를 함께(v2 `#번호`). */
    fun startReply(m: MessageUi) {
        if (!hasComposer) return
        replying = ReplyTarget(name = AgentActors.displayName(m.sender), seq = m.seq.takeIf { it > 0 }, original = m.text)
        keyCursor = null
        selectingByKey = false
        runCatching { composerFocus.requestFocus() }
    }
    /**
     * 4차 1b(#954 ④, 웹 `quoteIntoDraft`) 직접 답변 카드 「답 쓰기」(§9 질문): 질문을 `> 질문` 한 줄로 작성창 맨 앞에 인용한다 — 이미 있으면 두 번 넣지 않는다.
     * 커서는 글 끝, 작성창에 포커스. 답은 평소처럼 쓰고 보낸다.
     */
    fun quoteIntoDraft(question: String) {
        if (!hasComposer) return
        val quote = "> ${question.replace(TURN_QUOTE_SPACES, " ").trim()}\n"
        val next = if (draft.startsWith(quote)) draft else quote + draft
        setComposer(TextFieldValue(next, TextRange(next.length)))
        keyCursor = null
        selectingByKey = false
        runCatching { composerFocus.requestFocus() }
    }
    /**
     * #1039(§10.3 · §10.6, iOS `writeAnswer`) 직접 답변 카드 「답 쓰기」: §10 질문이면 답장 띠(「OO에게 답장」 — 앱 답장과 같은 미리보기 · 취소)를 띄워
     * 보낼 때 `> 이름 #seq: [직접 답변] 질문` + 빈 줄을 붙인다(어느 질문의 답인지 번호가 따라간다). §9 질문은 지금처럼 `> 질문` 한 줄([quoteIntoDraft]).
     */
    fun writeAnswer(index: Int, m: MessageUi, question: String) {
        if (!hasComposer) return
        if (!multiTurn(index, m)) {
            quoteIntoDraft(question)
            return
        }
        replying = ReplyTarget(
            name = AgentActors.displayName(m.sender), seq = m.seq, original = "[${Strings.choiceAskKind}] $question", askQuestion = question,
        )
        keyCursor = null
        selectingByKey = false
        runCatching { composerFocus.requestFocus() }
    }
    /** #880 인용 상자를 눌렀다: 같은 방의 그 seq 글로. 지금 불러온 대화에 없으면 안내만(iOS 와 같은 문구). */
    val onReplyQuote: (Long) -> Unit = { seq ->
        val index = room.messages.indexOfFirst { it.seq == seq }
        if (index >= 0) alertScope.launch { listState.animateScrollToItem(index) } else toast(Strings.replyTargetMissing)
    }
    fun select(step: Int) {
        // 복사할 글이 있는 말풍선만 오간다(첨부·복호화 실패 제외 — 꾹 누르기 메뉴와 같은 `MessageCopy` 규칙).
        val rows = room.messages.filter { MessageCopy.text(it) != null }.map { it.seq }
        val target = HardwareKeys.selectTarget(rows, keyCursor, step) ?: return
        keyCursor = target
        selectingByKey = true
        val index = room.messages.indexOfFirst { it.seq == target }
        if (index >= 0) scope.launch { listState.reveal(index) }
    }
    fun scrollByKey(up: Boolean) {
        selectingByKey = false
        val info = listState.layoutInfo
        val viewport = (info.viewportSize.height - info.beforeContentPadding - info.afterContentPadding).toFloat()
        val fraction = arrowStep.viewportFraction
        if (fraction != null && viewport > 0f) {
            // 작게·보통·크게: 보이는 칸의 비율만큼 픽셀로. 말풍선 커서는 비운다(손가락 스크롤과 같은 취급).
            keyCursor = null
            when (val t = HardwareKeys.pixelScroll(viewport, fraction, up, listState.canScrollBackward, listState.canScrollForward)) {
                is HardwareKeys.PixelScroll.By -> scope.launch { listState.animateScrollBy(t.pixels) }
                // 이미 바닥이면 제자리(예전에는 마지막 말풍선의 위로 올라가 ↓ 를 누를수록 바닥과 위를 오갔다).
                HardwareKeys.PixelScroll.Latest -> scope.launch { listState.scrollToBottom(animated = true) }
                null -> {}
            }
            return
        }
        // 말풍선(또는 칸 크기를 아직 모름): 한 번에 말풍선 하나 — 고른 말풍선을 칸 맨 위에 맞춘다.
        when (val t = HardwareKeys.scrollTarget(room.messages.map { it.seq }, keyCursor, up)) {
            is HardwareKeys.ScrollTarget.Row -> {
                keyCursor = t.seq
                val index = room.messages.indexOfFirst { it.seq == t.seq }
                if (index >= 0) scope.launch { listState.animateScrollToItem(index) }
            }
            HardwareKeys.ScrollTarget.Latest -> {
                keyCursor = null
                scope.launch { listState.scrollToBottom(animated = true) }
            }
            null -> {}
        }
    }
    fun pasteToComposer(): Boolean {
        if (!hasComposer) return false
        val clip = clipboard.getText()?.text
        if (clip.isNullOrBlank()) return true
        val v = currentComposer()
        val inserted = HardwareKeys.insertAt(v.text, v.selection.start, v.selection.end, clip)
        setComposer(TextFieldValue(inserted.text, TextRange(inserted.cursor)))
        keyCursor = null
        selectingByKey = false
        runCatching { composerFocus.requestFocus() }
        return true
    }
    fun performKey(action: RoomAction, event: KeyEvent): Boolean {
        when (action) {
            RoomAction.PREVIOUS_ROOM, RoomAction.NEXT_ROOM -> {
                if (composerFocused) commitComposition()
                onSwitchRoom?.invoke(if (action == RoomAction.PREVIOUS_ROOM) -1 else 1)
            }
            RoomAction.BACK_TO_LIST -> {
                if (composerFocused) commitComposition()
                onBack()
            }
            RoomAction.READ_TIMELINE -> {
                // 작성창 → 대화 읽기는 마지막 말풍선부터, 선택 모드 → 대화 읽기는 고르던 자리에서 이어 읽는다.
                if (composerFocused) commitComposition()
                if (!selectingByKey) keyCursor = null
                selectingByKey = false
                runCatching { timelineFocus.requestFocus() }
            }
            RoomAction.FOCUS_COMPOSER -> {
                if (!hasComposer) return false
                keyCursor = null
                selectingByKey = false
                keyFocusAt = event.nativeKeyEvent.eventTime
                runCatching { composerFocus.requestFocus() }
                scope.launch { listState.scrollToBottom(animated = true) }
            }
            RoomAction.SCROLL_UP -> scrollByKey(up = true)
            RoomAction.SCROLL_DOWN -> scrollByKey(up = false)
            RoomAction.SEND -> {
                // 빈 글·세션 확인 전에는 보내지 않지만 키는 먹는다(작성창에 줄바꿈이 들어가지 않게). 한글 조합 중이면 조합 글자까지 보낸다.
                val since = keyFocusAt?.let { (event.nativeKeyEvent.eventTime - it) / 1000.0 }
                if (!HardwareKeys.suppressSend(since) && live && draft.isNotBlank()) {
                    commitComposition()
                    sendDraft()
                }
            }
            RoomAction.NEWLINE -> {
                val v = currentComposer()
                val inserted = HardwareKeys.insertAt(v.text, v.selection.start, v.selection.end, "\n")
                setComposer(TextFieldValue(inserted.text, TextRange(inserted.cursor)))
            }
            RoomAction.START_SELECTING -> select(0)
            RoomAction.SELECT_UP -> select(-1)
            RoomAction.SELECT_DOWN -> select(1)
            RoomAction.OPEN_SELECTION -> selectedText()?.let { selectCopyText = it }
            RoomAction.COPY_SELECTION -> selectedText()?.let {
                clipboard.setText(AnnotatedString(it))
                toast(Strings.copiedToast)
            }
            RoomAction.PASTE_TO_COMPOSER -> return pasteToComposer()
        }
        return true
    }
    /**
     * 선택지 카드 Alt+1~9 · Alt+Enter(agent-choices-v1 §3.1). 처리했으면 true. 대상은 열린 선택 카드 가운데 **가장 최근** 것 하나(§10.6 — §10 에서는
     * 열린 카드가 여럿일 수 있다). §10 질문이면 Alt+Enter 도 [보내기]처럼 번호 인용으로 보낸다(§10.3).
     */
    fun choiceKey(event: KeyEvent): Boolean {
        val index = choiceCards.indexOfLast { it?.state == AgentChoices.State.Open }
        val card = choiceCards.getOrNull(index) ?: return false
        val m = room.messages.getOrNull(index) ?: return false
        val picked = choicePicked(card, choicePicks[m.seq].orEmpty())
        val composing = composerFocused && currentComposer().composition != null
        val keyCard = AgentChoiceKeys.Card(card.choices.items.size, picked.toSet(), enabled = canChoose && choiceSending[m.seq] != true)
        val decided = AgentChoiceKeys.decide(event.choiceInput(composing), keyCard) ?: return false
        if (event.isRepeat()) return true
        when (decided) {
            is AgentChoiceKeys.Action.Toggle -> choicePicks[m.seq] = AgentChoices.toggle(picked, decided.number, card.choices.mode)
            AgentChoiceKeys.Action.Send -> {
                val text = AgentChoices.compose(picked, card.choices.items.map { it.label })
                val question = AgentChoicesMulti.QuotedQuestion.Choice(card.choices.mode, card.choices.items.size)
                sendChoice(m.seq, numberedReply(index, m, question, text) ?: text)
            }
        }
        return true
    }
    fun roomKey(event: KeyEvent): Boolean {
        if (event.fromSoftKeyboard()) return false
        return roomKeys.dispatch(event) {
            if (choiceKey(event)) return@dispatch true
            val press = event.hardwarePress() ?: return@dispatch false
            val mode = when {
                composerFocused -> RoomMode.COMPOSER
                selectingByKey -> RoomMode.SELECTING
                else -> RoomMode.READING
            }
            val action = HardwareKeys.roomAction(press, mode) ?: return@dispatch false
            if (event.isRepeat() && !HardwareKeys.repeats(action)) return@dispatch true
            performKey(action, event)
        }
    }
    // IME 앞(`onPreInterceptKeyBeforeSoftKeyboard`): 하드웨어 키만 온다 — 작성창 모드는 여기서만 판정한다(한글 조합 중 키가 IME 에 먹히지 않게).
    // IME 뒤(`onPreviewKeyEvent`): 작성창 밖(대화 읽기·선택 모드)만 — 작성창에 IME 가 보낸 키(화면 키보드 Enter 등)는 판정하지 않고 입력칸 기본 동작 그대로.
    // 앞에서 처리한 키(Down·Up 모두)는 뒤로 오지 않는다.
    val onRoomKeyBeforeIme: (KeyEvent) -> Boolean = { event -> roomKey(event) }
    val onRoomKeyAfterIme: (KeyEvent) -> Boolean = { event -> !composerFocused && roomKey(event) }
    selectCopyText?.let { text -> SelectCopyDialog(text, onClose = { selectCopyText = null }) }

    val paned = !showBack
    Scaffold(
        containerColor = colors.bg, contentColor = colors.text,
        topBar = { RoomHeader(room, ui.connecting, me = ui.deviceId.orEmpty(), onBack = if (showBack) onBack else null) },
        snackbarHost = { NoticeHost(ui.notice?.text, onNoticeShown) },
    ) { pad ->
        Column(Modifier.padding(pad).fillMaxSize().imePadding().onPreInterceptKeyBeforeSoftKeyboard(onRoomKeyBeforeIme).onPreviewKeyEvent(onRoomKeyAfterIme)) {
            // 띠는 하나만: 멈춘 방에서는 멈춘 까닭이 먼저다. 닫힌 방은 입력줄 자리의 안내가 말한다.
            if (halted == null) RoomNotice.of(room.diverged)?.let { RoomNoticeStrip(it, paned) } else if (halted != RoomListSlot.CLOSED) RoomHaltStrip(halted, paned)
            // #1024: 방의 글은 최근 것부터 창으로만 읽는다. 맨 위까지 올라갔고 앞에 보관된 글이 더 있으면 한 쪽 더 읽어 온다.
            // 목록 밖에 둔다(목록 항목 번호 = 글 번호 그대로). 읽어 온 뒤 보던 글은 항목 key 로 제자리에 남고, 더는 맨 위가 아니라 이 줄은 사라진다.
            if (onLoadOlder != null && room.hasOlder && settled && !listState.canScrollBackward) {
                HandeTextButton(Strings.loadOlder, Modifier.align(Alignment.CenterHorizontally), onClick = onLoadOlder)
            }
            LazyColumn(
                Modifier.weight(1f).fillMaxWidth().focusRequester(timelineFocus).focusable()
                    // #1137: 마우스 휠은 `isScrollInProgress` 를 보이지 않고 끝나 바닥 따라가기가 곧바로 되돌렸다 — 휠을 먼저(Initial) 보고 알린다.
                    // 소비하지 않는다(스크롤 자체는 목록 · 말풍선 안 가로 블록의 기본 처리 그대로).
                    .pointerInput(follow) {
                        awaitPointerEventScope {
                            while (true) {
                                val event = awaitPointerEvent(PointerEventPass.Initial)
                                if (event.type != PointerEventType.Scroll) continue
                                val dy = event.changes.fold(0f) { acc, c -> acc + c.scrollDelta.y }
                                if (dy != 0f) follow.wheel(up = dy < 0f, canScrollBackward = listState.canScrollBackward, canScrollForward = listState.canScrollForward)
                            }
                        }
                    },
                state = listState, contentPadding = PaddingValues(start = roomSide(paned), top = 2.dp, end = roomSide(paned), bottom = 16.dp),
            ) {
                itemsIndexed(room.messages, key = { _, m -> "${m.sender}-${m.seq}" }) { i, m ->
                    val card = choiceCards.getOrNull(i)
                    // 4차 1b(#954 ④): 선택 카드가 없는 열린 질문 글(에이전트·알림 봇)의 「직접 답변」 → 「내 차례」 카드(답 쓰기). §10 에서는 여럿일 수 있다.
                    val ask = if (card == null) dockTurns.firstNotNullOfOrNull { (it.turn as? AgentChoices.Turn.Ask)?.takeIf { t -> t.index == i && t.seq == m.seq } } else null
                    // #1039(§10.1 · §10.6): §10 질문의 열린 차례면 카드 머리에 관리번호 `Q<seq>`, 답·「답변 안 함」은 번호 인용(§10.3).
                    val number = m.seq.takeIf { multiTurn(i, m) }
                    val approval = if (card == null && ask == null) approvalStates[i] else null
                    val onAttachment = if (m.attachment) onOpenAttachment?.let { load -> { attachments.open(m.seq, load) } } else null
                    // #698 C2: 사진 첨부는 말풍선에 썸네일(보이는 행만 받아 디코드, 메모리 LRU 만).
                    val thumb = if (m.attachment && onAttachmentPreview != null && onOpenAttachment != null) {
                        ThumbSource("${room.room}/${m.seq}", preview = { onAttachmentPreview(m.seq) }, open = { onOpenAttachment(m.seq) })
                    } else null
                    val stamp = stamps.getOrNull(i)
                    val time = if (stamp?.showTime == true) m.receivedAtMs?.let { Strings.messageTime(it, zone) } else null
                    // #1128: 날짜 줄과 위 여백은 그 글 항목 안 위쪽에 — 따로 항목을 두면 항목 번호가 글 번호와 어긋난다(도크 · 알림 이동).
                    Column(Modifier.readingColumn()) {
                    stamp?.day?.let { day -> DayDivider(Strings.dayLabel(day, LocalDate.now(zone)), Modifier.padding(top = RowGap)) }
                    val follows = i in followUps
                    // #833 선택 모드: 키로 고른 말풍선 행에 점선 테두리(자리를 차지하지 않게 바깥에 그린다).
                    Box(Modifier.padding(top = if (follows) FollowGap else RowGap).keySelectionOutline(selectingByKey && keyCursor == m.seq, colors.focus)) {
                    // #880: 말풍선을 왼쪽으로 밀면 답장(선택지 카드는 밀리지 않는다).
                    val row: @Composable () -> Unit = {
                        SwipeToReply(enabled = hasComposer, onReply = { startReply(m) }) {
                            MessageRow(
                                m, room.room, follows, time, previews, sites, opening = attachments.opening == m.seq, thumb = thumb, onAttachment = onAttachment,
                                hideAsk = ask != null, onReplyQuote = onReplyQuote, onReply = if (hasComposer) ({ startReply(m) }) else null,
                                onSelectCopy = { text -> selectCopyText = text }, onAlertRef = { id -> onAlertRef(i, id) },
                            )
                        }
                    }
                    if (card != null) {
                        Column(Modifier.fillMaxWidth()) {
                            row()
                            val question = AgentChoicesMulti.QuotedQuestion.Choice(card.choices.mode, card.choices.items.size)
                            AgentChoicesCard(
                                m, card, enabled = canChoose && choiceSending[m.seq] != true,
                                picked = choicePicked(card, choicePicks[m.seq].orEmpty()), onPicked = { choicePicks[m.seq] = it },
                                // #1039(§10.3): §10 질문이면 `> 이름 #seq: [답변 필요] 하나만 선택 · N개` + 빈 줄을 앞에 — 어느 질문의 답인지 번호가 따라간다.
                                onSend = { text -> sendChoice(m.seq, numberedReply(i, m, question, text) ?: text) },
                                // #1009(§9.2): [답변 안 함] — 질문 인용 줄(종류·개수, 라벨 없음) + `답변 안 함` 을 [보내기]와 같은 길로 보낸다
                                // (보내는 동안 카드 잠금). 인용 없이 나가면 에이전트가 지금 하던 일에 대한 말로 읽었다.
                                // #1039(§10.3): §10 질문이면 번호 붙은 인용(`> 이름 #seq: …` + 빈 줄 + `답변 안 함`) — 그 질문 하나만 닫는다.
                                onDismiss = {
                                    sendChoice(
                                        m.seq,
                                        numberedReply(i, m, question, AgentChoices.DISMISS_TEXT)
                                            ?: AgentChoices.composeDismiss(card.choices.mode, card.choices.items.size),
                                    )
                                },
                                sending = choiceSending[m.seq] == true,
                                // 4차 1b: 답(또는 「답변 안 함」)이 이 기기가 아닌 내 다른 기기에서 왔으면 접힌 줄에 「다른 기기에서 보냄」.
                                // #1009: 답은 바로 다음 글이 아닐 수 있다 — 카드가 준 그 글의 위치(`card.by`)를 본다(open 이면 null → false).
                                elsewhere = AgentChoices.sentElsewhere(room.messages, card.by, ui.deviceId),
                                number = number,
                            )
                        }
                    } else if (approval != null) {
                        // 웹 bubble(`body = null`)과 같이 요청 글은 카드로만 보인다. 버튼은 `승인 n`/`거절 n` 을 선택 카드와 같은 전송·잠금 길로 보낸다
                        // (번호 인용 없이 — 봇 parse_approval_reply 는 `> ` 로 시작하는 글을 승인 명령으로 보지 않는다, 규격 §10.3).
                        ApprovalCard(
                            m, approval, enabled = canChoose && choiceSending[m.seq] != true,
                            onDecide = { allow -> sendChoice(m.seq, AgentApproval.compose(approval.request.number, allow)) },
                        )
                    } else if (ask != null) {
                        Column(Modifier.fillMaxWidth()) {
                            row()
                            AskTurnCard(
                                m, ask.ask, enabled = canChoose && choiceSending[m.seq] != true,
                                // #1039(§10.3): §10 질문은 답장 띠(번호 인용), §9 질문은 `> 질문` 한 줄 — `writeAnswer` 가 가른다.
                                onWrite = { writeAnswer(i, m, ask.ask) },
                                // #1009(§9.2 · §9.3): 직접 답변도 [답변 안 함] — 질문 인용 줄 + `답변 안 함`. 내 글이 오면 닫힌다. 선택 카드와 같은 전송·잠금 길.
                                // #1039(§10.3): §10 질문이면 번호 붙은 인용 + 빈 줄 + `답변 안 함`.
                                onDismiss = {
                                    sendChoice(
                                        m.seq,
                                        numberedReply(i, m, AgentChoicesMulti.QuotedQuestion.Ask(ask.ask), AgentChoices.DISMISS_TEXT)
                                            ?: AgentChoices.composeDismissAsk(ask.ask),
                                    )
                                },
                                number = number,
                            )
                        }
                    } else {
                        row()
                    }
                    }
                    }
                }
                // #837: 아직 확정되지 않은 내 글(누른 순서) — 받으면 위의 이력 행이 되고 여기서 빠진다.
                itemsIndexed(room.outgoing, key = { _, o -> "out:${o.id}" }) { i, o ->
                    Box(Modifier.readingColumn().padding(top = if (room.messages.size + i in followUps) FollowGap else RowGap)) {
                        OutgoingRow(o, onRetrySend = if (live) onRetrySend else null)
                    }
                }
                // 활동 줄(#954 ⑥): 보낸이마다 한 줄, 키가 보낸이라 제자리에서 글만 바뀐다. 입력 중(typing)은 Android 에 데이터가 없어 status 줄만 온다.
                // 대화 글(itemsIndexed(room.messages))이 늘 맨 앞 — 도크·알림 이동의 항목 번호.
                itemsIndexed(activityLines, key = { _, l -> l.key }) { i, l -> ActivityRow(l, Modifier.readingColumn().padding(top = if (i == 0) RowGap else 0.dp)) }
                if (total == 0) item(key = "empty") { EmptyTimeline(canWrite = hasComposer, Modifier.fillParentMaxHeight()) }
            }
            HorizontalDivider(thickness = colors.lineWidth, color = colors.line)
            // 입력 자리의 조각(도크 · 입력줄)은 제 안에 좌우 10 을 갖는다 — 그만큼 넓게 잡아 대화와 왼쪽 끝을 맞춘다.
            Column(Modifier.padding(horizontal = if (paned) 14.dp else 0.dp).readingColumn(margin = 10.dp)) {
                // 「내 차례」 도크(#954 ④): 열린 카드나 직접 답변 글이 화면 밖일 때만. 꺼진 자리에는 차례가 없다(`dockTurns` 가 빈다).
                // #1039(§10.6): 화면 밖 차례가 여럿이면 줄을 쌓는다(오래된 것 먼저) — 줄마다 「질문으로 가기」.
                if (dockRows.isNotEmpty()) TurnDock(dockRows, onJump = jumpToTurn)
                if (halted == RoomListSlot.CLOSED) {
                    RoomClosedNote()
                } else if (!hasComposer) {
                    ComposerOff(if (halted != null) Strings.composerHalted else Strings.notJoined)
                } else {
                    replying?.let { target -> ReplyBanner(target, onCancel = { replying = null }) }
                    Composer(
                        currentComposer(), onValue = setComposer, onSend = sendDraft,
                        onAttach = if (onSendAttachment != null) attachments.pickFile else null,
                        onTakePhoto = if (onSendAttachment != null) attachments.takePhoto else null,
                        enabled = live,
                        fieldModifier = Modifier.focusRequester(composerFocus).onFocusChanged { state ->
                            composerFocused = state.hasFocus
                            if (state.hasFocus) selectingByKey = false
                        },
                    )
                }
            }
        }
    }
}

/** 「내 차례」 주 버튼의 면: 입력줄의 보내기와 같은 불색 + 선(낮불만). 꺼지면 면 없이 점선. */
private fun Modifier.sendFace(enabled: Boolean, colors: HandeColors): Modifier =
    if (enabled) background(colors.primary).border(colors.lineWidth, colors.primaryLine, CircleShape) else disabledOutline(false, colors)

/**
 * 첨부 이미지 뷰어(#366 C): 검은 바탕 전체 화면 Dialog — 이미지(긴 변 ≤ 2048px 로 줄여 디코딩, 비율 유지) + 아래 「공유」·「다른 앱으로 열기」·「닫기」.
 * 디코딩은 화면 스레드 밖에서. 디코딩할 수 없으면(형식·손상) 다른 앱으로 넘기고 닫는다. 바이트는 이 화면 상태에만 있다(이력 저장 안 함).
 * #960: [onPage] 가 있으면 사진을 왼쪽으로 밀어 다음(+1)·오른쪽으로 밀어 이전(-1) 사진(판정 `PhotoSwipePage`, 손을 뗄 때) · TalkBack 「다음 사진」·「이전 사진」.
 * 넘겨서 연 사진은 방 화면이 미리 디코드해 [preDecoded] 로 준다(다시 디코드하지 않는다).
 * 모션(오너 2026-12-05 2차): 가로로 끄는 동안 사진이 손가락을 따라 옆으로 움직이고, 넘기면 지금 사진이 옆으로 빠지며 새 사진이 반대쪽에서 밀려 들어온다.
 * [hasNeighbor] 가 false 인 쪽(끝)은 고무줄처럼 덜 따라오다(`PhotoSwipePage.edgeOffset`) 손을 떼면 튕겨 제자리로 — 「여기가 끝」.
 * [onPage] 는 결과를 `done(넘겼는지)` 로 꼭 한 번 알려야 한다 — 못 넘겼으면 끝처럼 튕겨 돌려놓는다.
 */
@Composable
internal fun AttachmentViewer(
    opened: AttachmentFiles.Opened,
    preDecoded: androidx.compose.ui.graphics.ImageBitmap? = null,
    onShare: () -> Unit,
    onOpenWith: () -> Unit,
    onClose: () -> Unit,
    onPage: ((Int, (Boolean) -> Unit) -> Unit)? = null,
    hasNeighbor: (Int) -> Boolean = { true },
) {
    // produceState 의 값은 key 가 바뀌어도 처음 값으로 돌아가지 않는다 — 넘기는 동안 앞 사진이 보이다가 새 비트맵으로 바뀐다.
    val decoded by produceState<Any?>(initialValue = preDecoded ?: Unit, opened) {
        value = preDecoded ?: withContext(Dispatchers.Default) { AttachmentIo.decodeImage(opened.bytes) }
    }
    LaunchedEffect(decoded) { if (decoded == null) { onOpenWith(); onClose() } }
    val page by rememberUpdatedState(onPage)
    val neighbor by rememberUpdatedState(hasNeighbor)
    val motion = rememberCoroutineScope()
    /** 사진(과 넘겨 들어오는 사진)을 옆으로 옮긴 거리(px). */
    val offsetX = remember { Animatable(0f) }
    /** 넘기는 방향(+1 다음 · -1 이전) — 새 사진이 들어올 쪽. 0 = 처음 연 사진(밀어 넣지 않는다). */
    var direction by remember { mutableIntStateOf(0) }
    /** 이웃 사진을 받는 중 — 사진은 손을 뗀 자리에 머물고, 그동안 끄는 것은 무시한다. */
    var waiting by remember { mutableStateOf(false) }
    val bitmap = decoded as? androidx.compose.ui.graphics.ImageBitmap
    // 새 사진이 오면(넘김) 밀려 들어오는 것과 같은 움직임으로 손을 뗀 자리에서 0 까지 — 두 사진이 붙은 채로 함께 간다.
    LaunchedEffect(bitmap) { if (offsetX.value != 0f && !waiting) offsetX.animateTo(0f, tween(PHOTO_SLIDE_MS, easing = FastOutSlowInEasing)) }
    val requestPage: (Int) -> Unit = { step ->
        val p = page
        if (p == null) {
            motion.launch { offsetX.animateTo(0f, PhotoEdgeBounce) }
        } else {
            waiting = true
            direction = step
            p(step) { moved ->
                waiting = false
                motion.launch { offsetX.animateTo(0f, if (moved) tween(PHOTO_SLIDE_MS, easing = FastOutSlowInEasing) else PhotoEdgeBounce) }
            }
        }
    }
    val release: (Int) -> Unit = { step ->
        if (!waiting) {
            val open = step != 0 && neighbor(step)
            when {
                open && page != null -> requestPage(step)
                // 끝에서 밀었으면 튕기며, 짧게·비스듬히 밀었으면 조용히 제자리로.
                else -> motion.launch { offsetX.animateTo(0f, if (step != 0) PhotoEdgeBounce else PhotoSettle) }
            }
        }
    }
    val swipe = if (onPage == null) Modifier else Modifier
        .pointerInput(Unit) {
            var dx = 0f
            var dy = 0f
            var horizontal: Boolean? = null
            detectDragGestures(
                onDragStart = { dx = 0f; dy = 0f; horizontal = null },
                onDragEnd = {
                    // PointerInputScope 는 Density — px 를 dp 로 바꿔 판정한다.
                    release(PhotoSwipePage.step(dx / density, dy / density))
                },
                onDragCancel = { release(0) },
            ) { change, amount ->
                change.consume()
                dx += amount.x
                dy += amount.y
                // 처음 움직인 방향으로 정한다 — 세로로 시작한 끌기는 사진을 옆으로 움직이지 않는다.
                val axis = horizontal ?: (abs(dx) >= abs(dy)).also { horizontal = it }
                if (axis && !waiting && dx != 0f) {
                    val step = if (dx < 0f) 1 else -1
                    val target = if (neighbor(step)) dx else PhotoSwipePage.edgeOffset(dx, size.width.toFloat())
                    motion.launch { offsetX.snapTo(target) }
                }
            }
        }
        .semantics {
            customActions = listOf(
                CustomAccessibilityAction(Strings.photoNext) { requestPage(1); true },
                CustomAccessibilityAction(Strings.photoPrevious) { requestPage(-1); true },
            )
        }
    // #698(고7 실측 2026-12-20): 기본 Dialog 창은 화면 전체 높이로 그리는데 실제 창 영역은 상태 표시줄 아래부터라
    // 아래 버튼 줄이 화면 밖으로 잘렸다. 창을 화면 끝까지 펴고(decorFitsSystemWindows = false) 안쪽에서 시스템 막대를 피한다.
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        EdgeToEdgeDialogWindow()
        Column(Modifier.fillMaxSize().background(Color.Black).safeDrawingPadding()) {
            // 끄는 자리(바깥 상자)는 움직이지 않고, 안쪽만 옆으로 옮긴다 — 손가락 거리가 되먹임되지 않는다.
            Box(Modifier.weight(1f).fillMaxWidth().clipToBounds().then(swipe), contentAlignment = Alignment.Center) {
                AnimatedContent(
                    targetState = bitmap,
                    modifier = Modifier.fillMaxSize().graphicsLayer { translationX = offsetX.value },
                    transitionSpec = {
                        val dir = direction
                        if (dir == 0) {
                            EnterTransition.None togetherWith ExitTransition.None
                        } else {
                            val slide = tween<IntOffset>(PHOTO_SLIDE_MS, easing = FastOutSlowInEasing)
                            slideInHorizontally(slide) { w -> dir * w } togetherWith slideOutHorizontally(slide) { w -> -dir * w }
                        }
                    },
                    label = "photo-page",
                ) { shown ->
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        if (shown != null) {
                            Image(shown, contentDescription = opened.name, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
                        } else {
                            Text(Strings.attachmentOpening, color = Color.White)
                        }
                    }
                }
            }
            Row(Modifier.fillMaxWidth().padding(12.dp), horizontalArrangement = Arrangement.SpaceEvenly) {
                TextButton(onClick = onShare) { Text(Strings.attachmentShare, color = Color.White) }
                TextButton(onClick = onOpenWith) { Text(Strings.attachmentOpenWith, color = Color.White) }
                TextButton(onClick = onClose) { Text(Strings.close, color = Color.White) }
            }
        }
    }
}

/** #960 2차: 넘길 때 두 사진이 함께 밀려 가는 시간(ms) — 들어오는 사진과 손을 뗀 자리의 되돌림이 같은 곡선이라 두 사진이 붙어 간다. */
private const val PHOTO_SLIDE_MS = 280
/** 끝에서 놓았을 때 — 살짝 지나쳤다 돌아오는 튕김. */
private val PhotoEdgeBounce = spring<Float>(dampingRatio = 0.5f, stiffness = Spring.StiffnessMediumLow)
/** 넘기지 않고 놓았을 때 — 조용히 제자리로. */
private val PhotoSettle = spring<Float>(dampingRatio = 0.85f, stiffness = Spring.StiffnessMedium)

/**
 * 「선택해서 복사」 창(#833, iOS `SelectableTextSheet` 의 Android 판): 선택 모드 Enter 로 연다. 글 칸은 읽기 전용 입력칸이라 하드웨어 키보드로
 * 커서를 옮기고 Shift+방향키로 블록을 잡을 수 있다(글은 바뀌지 않는다) — Ctrl+C = 잡은 블록 복사(「복사했습니다」) · 「전체 복사」 = 글 전체 복사 후 닫기 ·
 * Esc(시스템 「뒤로」)·「닫기」 = 닫기(대화방 선택 모드는 그대로). 받은 글은 링크로 만들지 않는다.
 */
@Composable
private fun SelectCopyDialog(text: String, onClose: () -> Unit) {
    val colors = LocalHandeColors.current
    val clipboard = LocalClipboardManager.current
    val context = LocalContext.current
    val focus = remember { FocusRequester() }
    var field by remember(text) { mutableStateOf(TextFieldValue(text, TextRange(0))) }
    val copied: () -> Unit = { android.widget.Toast.makeText(context, Strings.copiedToast, android.widget.Toast.LENGTH_SHORT).show() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    Dialog(onDismissRequest = onClose) {
        val shape = RoundedCornerShape(Hande.radiusL)
        Column(
            Modifier.fillMaxWidth().clip(shape).background(colors.surfaceRaised).border(colors.lineWidth, colors.paneEdge, shape).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(Strings.messageSelectCopy, color = colors.text, fontSize = 20.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.semantics { heading() })
            OutlinedTextField(
                field,
                onValueChange = { if (it.text == text) field = it }, // 읽기 전용 — 커서·선택만 바뀐다
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 360.dp)
                    .focusRequester(focus)
                    .onPreviewKeyEvent { event ->
                        // Ctrl+C: 잡은 블록을 복사하고 알린다(입력칸 기본 복사도 같은 글이지만 알림이 없다). 잡은 것이 없으면 그대로 둔다.
                        val sel = field.selection
                        val ctrlC = event.type == KeyEventType.KeyDown && event.key == Key.C && event.isCtrlPressed &&
                            !event.isAltPressed && !event.isMetaPressed && !event.isShiftPressed
                        if (ctrlC && !sel.collapsed) {
                            clipboard.setText(AnnotatedString(text.substring(sel.min.coerceIn(0, text.length), sel.max.coerceIn(0, text.length))))
                            copied()
                            true
                        } else {
                            false
                        }
                    },
                readOnly = true,
                textStyle = MaterialTheme.typography.bodyLarge,
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = colors.focus, unfocusedBorderColor = colors.lineStrong,
                    focusedContainerColor = colors.fieldBg, unfocusedContainerColor = colors.fieldBg,
                    cursorColor = colors.accentText, focusedTextColor = colors.text, unfocusedTextColor = colors.text,
                ),
            )
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                val link = ButtonDefaults.textButtonColors(contentColor = colors.agentText)
                TextButton(onClick = onClose, colors = link) { Text(Strings.close) }
                TextButton(onClick = { clipboard.setText(AnnotatedString(text)); copied(); onClose() }, colors = link) { Text(Strings.messageCopyAll) }
            }
        }
    }
}

/** 카드에 보일 체크: ONE 카드(「하나만」)는 옛 복수 선택 기억을 버린다 — 카드 탭과 Alt+숫자(#833)가 같은 값을 쓴다. */
private fun choicePicked(card: AgentChoices.Card, remembered: List<Int>): List<Int> =
    if (card.choices.mode == AgentChoices.Mode.ONE && remembered.size > 1) emptyList() else remembered

/** 선택지 카드 행의 라벨 줄 수 상한(규격 §3). 웹·iOS 는 3줄, Android 는 6줄. */
private const val CHOICE_LABEL_MAX_LINES = 6

/** 「답 쓰기」 인용 한 줄(웹 `quoteIntoDraft` 의 `/[ \t\n]+/g`): 질문의 연속 공백·줄바꿈을 한 칸으로. */
private val TURN_QUOTE_SPACES = Regex("[ \\t\\n]+")

/**
 * 에이전트 선택지 카드(agent-choices-v1 #620 §3 · 복수 선택 #624): 행 = 체크 상자(둥근 사각) + 번호 + 라벨(최대 3줄) + 「권장」 알약.
 * 행을 누르면 그 행 체크를 토글하고(여러 개 가능), 하나라도 체크돼 있을 때만 [보내기] → 평소 전송 경로(`onSend`)로
 * `AgentChoices.compose` 결과(줄마다 `N. 라벨` — 번호보다 내용이 중요해서, 답 판정 B 로 같은 번호가 된다)를 보낸다. 보내는 동안 카드는 꺼지고,
 * 보낸 글이 타임라인에 오면 상태가 answered 로 바뀌어 한 줄 「✓ 1, 3번 선택 — 라벨1 · 라벨3」 이 된다. 전송이 실패해 글이 안 오면 10초 뒤 다시 켠다.
 * `enabled = false`(꺼진 자리·참여 전)면 고를 수도 보낼 수도 없다.
 * 「하나만」 명시 블록(mode ONE, 규격 §5.1 · #671 PR B)은 라디오: 둥근 테두리 + 가운데 점, 역할 RadioButton(묶음 selectableGroup),
 * 행 탭은 `AgentChoices.toggle` 로 바꿔 고르기라 [보내기] 는 `N. 라벨` 한 줄이다. MANY·v1 은 그대로.
 * 4차 1b(#954 ④, 웹 `choiceCard`): 「내 차례」 가족 — 머리(차례 표지 · 종류 · 누가 기다리는지) → 한 묶음(반경 14) 안의 행(줄 선으로 나눔, 최소 50,
 * 고른 줄은 면을 칠하지 않고 고른 칸의 강조색으로 말한다) → 불색 버튼 하나(48 · 알약): 「고른 뒤 보내기」(비활성) → 「N번 보내기」 → 「보내는 중…」.
 * 카드 반경 20 · 강조색 선. 답하면 차례 표지 없이 한 줄로 접히고, 내 다른 기기에서 답했으면 「다른 기기에서 보냄」.
 * 고르기·보내는 글·잠금 규칙은 그대로다.
 * #1009(규격 §9, 웹 `choiceCard`): 열린 카드는 답할 때까지 남고, [보내기] 옆 조용한 둘째 버튼 [답변 안 함] 이 `답변 안 함` 한 줄을 같은 전송 경로
 * (`onDismiss`)로 보낸다 — 카드가 잠기면(보내는 중·참여 전·꺼진 자리) [보내기]와 같이 꺼진다. 그 글이 타임라인에 오면 dismissed 로 바뀌어
 * 한 줄 「— 답변 안 함」 으로 접힌다(답한 줄과 같은 자리 · 꼬리말 규칙).
 */
@Composable
private fun AgentChoicesCard(
    m: MessageUi, card: AgentChoices.Card, enabled: Boolean,
    /** 체크(대화방이 글 seq 별로 들고 있다 — §3.1 단축키 Alt+숫자와 공유, #833). 보내는 중이면 대화방이 `enabled` 를 끈다. */
    picked: List<Int>, onPicked: (List<Int>) -> Unit,
    onSend: (String) -> Unit,
    /** [답변 안 함](#1009 §9.2): `답변 안 함` 한 줄을 [보내기]와 같은 길로 보낸다. */
    onDismiss: () -> Unit,
    /** 보내는 중(버튼 글 「보내는 중…」 — 잠금은 `enabled` 가 쥔다). */
    sending: Boolean = false,
    /** 답 또는 「답변 안 함」(`card.by` 의 글)을 이 기기가 아닌 내 다른 기기에서 보냈다 — 접힌 줄 아래 꼬리말. */
    elsewhere: Boolean = false,
    /** #1039(§10.6): §10 질문의 관리번호(질문 글 seq) — 머리에 `Q<seq>`. null = 표시 없음(§9 질문). */
    number: Long? = null,
) {
    val colors = LocalHandeColors.current
    val choices = card.choices
    // 접힌 한 줄(보조 글자색): 답했으면 「✓ N번 선택 — 라벨」, 「답변 안 함」으로 닫았으면 「— 답변 안 함」.
    val folded: String? = when (val state = card.state) {
        AgentChoices.State.Open -> null
        is AgentChoices.State.Answered -> Strings.choiceAnswered(state.numbers, state.numbers.map { choices.labelOf(it) })
        AgentChoices.State.Dismissed -> Strings.choiceDismissed
    }
    if (folded != null) {
        Column(Modifier.fillMaxWidth(0.82f).padding(start = 4.dp, top = 4.dp, bottom = 2.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(folded, color = colors.text2, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (elsewhere) Text(Strings.choiceElsewhere, color = colors.text2, style = MaterialTheme.typography.bodySmall)
        }
        return
    }
    val mode = choices.mode
    val one = mode == AgentChoices.Mode.ONE
    val active = enabled
    val service = AgentActors.isServiceDevice(m.sender)
    val name = AgentActors.displayName(m.sender, LocalNicknames.current, LocalNicknameOwners.current)
    val group = RoundedCornerShape(14.dp)
    // 카드 안의 줄 선: 에이전트 면 위와 서비스 봇(남의 말풍선 면) 위가 다르다. 잠긴 카드(참여 전 · 꺼진 자리)의 글자는 꺼진 색 — 보내는 동안은 그대로 둔다.
    val inner = if (service) colors.sheetLine else colors.agentInner
    val label = if (active || sending) colors.text else colors.disabledFg
    Column(
        Modifier
            .fillMaxWidth(0.82f)
            .padding(top = 6.dp)
            .turnCardFrame(colors, service)
            .padding(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        TurnHead(Strings.choiceKind(mode, service), if (service) Strings.choiceConfirmWho(name) else Strings.choiceChooseWho(name), number)
        Column(
            Modifier
                .fillMaxWidth()
                .clip(group)
                .border(colors.lineWidth, inner, group)
                .then(if (one) Modifier.selectableGroup() else Modifier),
        ) {
            choices.items.forEachIndexed { rowIndex, item ->
                val on = item.number in picked
                val recommended = item.number in choices.recommendedNumbers // 권장 번호 모두(§1.7 — 접두 `(권장)` 여럿)
                if (rowIndex > 0) HorizontalDivider(thickness = colors.lineWidth, color = inner)
                Row(
                    Modifier
                        .fillMaxWidth()
                        .heightIn(min = 50.dp)
                        .clickable(enabled = active, role = if (one) Role.RadioButton else Role.Checkbox) {
                            onPicked(AgentChoices.toggle(picked, item.number, mode))
                        }
                        .semantics {
                            contentDescription = Strings.choiceRowLabel(item.number, item.label, recommended)
                            if (one) {
                                selected = on
                            } else {
                                toggleableState = if (on) ToggleableState.On else ToggleableState.Off
                            }
                        }
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    // 체크 20: 하나만 = 원, 여러 개 = 둥근 네모 6(방향안 1b).
                    if (one) {
                        Box(
                            Modifier
                                .size(20.dp)
                                .clip(CircleShape)
                                .border(1.5.dp, if (on) colors.accent else colors.lineStrong, CircleShape),
                            contentAlignment = Alignment.Center,
                        ) { if (on) Box(Modifier.size(10.dp).clip(CircleShape).background(colors.accent)) }
                    } else {
                        Box(
                            Modifier
                                .size(20.dp)
                                .clip(RoundedCornerShape(6.dp))
                                .then(if (on) Modifier.background(colors.accent) else Modifier.border(1.5.dp, colors.lineStrong, RoundedCornerShape(6.dp))),
                            contentAlignment = Alignment.Center,
                        ) { if (on) Text("✓", color = colors.onAccent, fontSize = fixedSp(12.dp), fontWeight = FontWeight.Bold) } // 고정 20dp 상자 안의 표시 — 글자 크기 설정을 따라 커지지 않게
                    }
                    Text("${item.number}", color = label, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyLarge)
                    // 라벨은 최대 6줄(규격 §3 — Android 만 6줄, 오너 2026-11-25): 폭이 좁고 글자를 키운 기기(674dp · 배율 1.3)에서는 한 줄이 20자 안팎이라
                    // 3줄이면 승인 대상(PR 번호·head)이 든 긴 선택지의 뒤가 잘린다. 보내는 글은 라벨 전체 그대로다.
                    Text(item.label, Modifier.weight(1f), color = label, style = MaterialTheme.typography.bodyLarge, maxLines = CHOICE_LABEL_MAX_LINES, overflow = TextOverflow.Ellipsis)
                    if (recommended) {
                        // 낮불은 `accentSoft` 가 투명이라 선으로 묶는다.
                        Pill(Strings.choiceRecommended, colors.recText, fill = colors.accentSoft, stroke = if (colors.isDay) colors.recText else Color.Transparent)
                    }
                }
            }
        }
        // 주 버튼(불색 하나): 고르기 전 「고른 뒤 보내기」(비활성) → 「1, 3번 보내기」 → 보내는 동안 「보내는 중…」(카드 전체 잠김).
        // #1009: 그 옆에 고르지 않고 닫는 [답변 안 함] — 잠금(`active`)만 따른다(고른 것이 없어도 누를 수 있다).
        TurnActions {
            TurnAction(Strings.choiceSendButton(picked, sending), enabled = active && picked.isNotEmpty(), modifier = Modifier.weight(1f)) {
                if (picked.isNotEmpty()) onSend(AgentChoices.compose(picked, choices.items.map { it.label }))
            }
            TurnDismiss(enabled = active, onClick = onDismiss)
        }
    }
}

/**
 * 「내 차례」 카드 틀(4차 1b): 반경 20 · 강조색 선(`cardLineWidth`). 면은 묻는 쪽을 따른다 — 에이전트면 `agentSoft`,
 * 알림 전용 서비스 봇이면 남의 말풍선 면 `you`. 끝난 허락 카드([open] = false)는 차례가 아니라 강조색을 쓰지 않는다.
 */
private fun Modifier.turnCardFrame(colors: HandeColors, service: Boolean, open: Boolean = true): Modifier {
    val shape = RoundedCornerShape(20.dp)
    return clip(shape)
        .background(if (service) colors.you else colors.agentSoft)
        .border(if (open) colors.cardLineWidth else colors.lineWidth, if (open) colors.accent else colors.agentLine, shape)
}

/**
 * 「내 차례」 머리: 차례 표지 · 종류 (· 관리번호) → 아래 줄 「누가 무엇을 기다립니다」(보조 글자).
 * #1039(§10.6): [number] = §10 질문의 관리번호(질문 글의 릴레이 seq) — 종류 옆에 `Q<seq>`(보조 글자). null = 표시 없음(§9 질문).
 */
@Composable
private fun TurnHead(kind: String, who: String?, number: Long? = null) {
    val colors = LocalHandeColors.current
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            TurnPill()
            Text(
                kind, Modifier.weight(1f, fill = false), color = colors.text, fontWeight = FontWeight.SemiBold,
                style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            if (number != null) QuestionNumber(number)
        }
        if (who != null) Text(who, color = colors.text2, style = MaterialTheme.typography.bodySmall)
    }
}

/** 「내 차례」 버튼 줄(웹 `.turn-actions`): 주 버튼(남는 폭 — `Modifier.weight(1f)`) + 조용한 둘째 버튼 [답변 안 함](글자 폭). */
@Composable
private fun TurnActions(content: @Composable RowScope.() -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically, content = content)
}

/**
 * 「내 차례」 주 버튼(불색 하나): 전체 폭(버튼 줄에서는 남는 폭) · 높이 48 · 알약(M3 버튼 모양). 보내기 · 답 쓰기는 입력창의 보내기와
 * 같은 색이고([sendFace]), [허락]은 주 단추 색이다(`send = false` — 낮불에서만 다르다: 보내기는 주황, 허락은 먹. 웹 `.approval-card .turn-action`).
 */
@Composable
private fun TurnAction(text: String, enabled: Boolean, modifier: Modifier = Modifier, send: Boolean = true, onClick: () -> Unit) {
    val colors = LocalHandeColors.current
    val label = if (!enabled) colors.disabledFg else if (send) colors.onPrimary else colors.onAccent
    Box(
        modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(CircleShape)
            .then(if (enabled && !send) Modifier.background(colors.accent) else Modifier.sendFace(enabled, colors))
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(text, color = label, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
    }
}

/**
 * 「내 차례」 둘째 버튼 [답변 안 함](#1009, 규격 §9.2 — 웹 `dismissButton` · `.turn-skip`): 주 버튼 옆의 조용한 선 버튼 — 면 없이 선 + 글자,
 * 높이 48 · 알약(불색은 주 버튼에만 쓴다). 누르면 `답변 안 함` 한 줄을 내 글로 보내 질문을 닫는다. 카드가 잠기면(보내는 중·참여 전·
 * 꺼진 자리) 주 버튼과 같이 꺼진다. 접근성 라벨은 「답하지 않고 이 질문 닫기」.
 */
@Composable
private fun TurnDismiss(enabled: Boolean, onClick: () -> Unit) = TurnQuiet(Strings.choiceDismiss, Strings.choiceDismissLabel, enabled, onClick)

/** 「내 차례」의 조용한 선 버튼(면 없이 선 + 글자, 꺼지면 점선. 높이 48 · 알약 — Android M3 버튼 모양) — [TurnDismiss] 와 허락 카드의 [거절]이 같은 모양을 쓴다. */
@Composable
private fun TurnQuiet(text: String, description: String, enabled: Boolean, onClick: () -> Unit) {
    val colors = LocalHandeColors.current
    val shape = CircleShape
    Box(
        Modifier
            .heightIn(min = 48.dp)
            .clip(shape)
            .then(if (enabled) Modifier.border(colors.lineWidth, colors.lineStrong, shape) else Modifier.disabledOutline(false, colors))
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = description }
            .padding(horizontal = 14.dp, vertical = 10.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text, color = if (enabled) colors.text else colors.disabledFg, fontWeight = FontWeight.SemiBold,
            maxLines = 1, softWrap = false,
        )
    }
}

/**
 * 직접 답변 카드(4차 1b · #954 ④, 웹 `askCard`): 선택 카드가 없는 가장 최근 질문 글(에이전트·알림 봇)의 「직접 답변」 줄 → 머리(「직접 답변」 · 누가 답을
 * 기다리는지) + 질문(굵게 + 밑줄) + 안내 + 「답 쓰기」. 「답 쓰기」는 작성창 맨 앞에 `> 질문` 을 인용하고 커서를 둔다 — 답은 평소처럼 쓴다.
 * #1009(§9.2 · §9.3): 「답 쓰기」 옆 [답변 안 함] — `답변 안 함` 한 줄을 내 글로 보낸다(내 글이 오면 직접 답변은 닫힌다). 보내는 동안 대화방이 `enabled` 를 끈다.
 */
@Composable
private fun AskTurnCard(
    m: MessageUi, question: String, enabled: Boolean, onWrite: () -> Unit, onDismiss: () -> Unit,
    /** #1039(§10.6): §10 질문의 관리번호 — 머리에 `Q<seq>`. null = §9 질문. */
    number: Long? = null,
) {
    val colors = LocalHandeColors.current
    Column(
        Modifier
            .fillMaxWidth(0.82f)
            .padding(top = 6.dp)
            .turnCardFrame(colors, AgentActors.isServiceDevice(m.sender))
            .padding(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        TurnHead(Strings.choiceAskKind, Strings.choiceAskWho(AgentActors.displayName(m.sender, LocalNicknames.current, LocalNicknameOwners.current)), number)
        Text(
            question, color = colors.text, fontWeight = FontWeight.Bold, textDecoration = TextDecoration.Underline,
            style = MaterialTheme.typography.bodyLarge,
        )
        Text(Strings.choiceAskHint, color = colors.text2, style = MaterialTheme.typography.bodySmall)
        TurnActions {
            TurnAction(Strings.choiceAskWrite, enabled = enabled, modifier = Modifier.weight(1f), onClick = onWrite)
            TurnDismiss(enabled = enabled, onClick = onDismiss)
        }
    }
}

/** #1039(§10.1 · §10.6): 질문 관리번호 `Q<seq>` — 카드 머리·도크 줄의 보조 글자(웹 `.turn-q` · iOS `turn-q`, 12 굵게). */
@Composable
private fun QuestionNumber(seq: Long) {
    val colors = LocalHandeColors.current
    Text(Strings.questionNumber(seq), color = colors.text2, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false)
}

/** 도크 한 줄(#1039 §10.6): 그 질문 글의 타임라인 위치(「질문으로 가기」) · 요약 · 관리번호(§10 질문만) · 7일 넘음(「오래됨」). */
private data class TurnDockRow(val index: Int, val summary: String, val number: Long? = null, val stale: Boolean = false)

/**
 * 허락 카드(#1058, 웹 `approvalCard` · iOS `ApprovalCard`): 에이전트의 `⚠️ 승인 필요 #n` 요청 글 자리에 말풍선 대신 그린다.
 * 머리(open 이면 「내 차례」 표지) 「<이름>이 허락을 구합니다 · #n」 → 대상·내용·영향(3줄 요청일 때, 아니면 「내용」 한 줄 = 요약) →
 * open 이면 [허락] [거절], 아니면 상태 한 줄(answered = 처리 기다리는 중 · allowed · denied · closed).
 * 버튼은 손으로 친 답장과 같은 `승인 n`/`거절 n` 글을 보낸다 — 보낸 글이 타임라인에 오면 answered, 봇의 처리 글이 오면 allowed/denied.
 * 보내는 동안 대화방이 `enabled` 를 끈다(선택 카드와 같은 10초 잠금).
 */
@Composable
private fun ApprovalCard(m: MessageUi, status: AgentApproval.Status, enabled: Boolean, onDecide: (Boolean) -> Unit) {
    val colors = LocalHandeColors.current
    val req = status.request
    val open = status.state == AgentApproval.State.OPEN
    val name = AgentActors.displayName(m.sender, LocalNicknames.current, LocalNicknameOwners.current)
    Column(
        Modifier
            .fillMaxWidth(0.82f)
            .padding(top = 6.dp)
            .turnCardFrame(colors, service = false, open = open)
            .padding(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (open) TurnPill()
            Text(
                Strings.approvalTitle(name), Modifier.weight(1f, fill = false).semantics { heading() }, color = colors.agentText,
                fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
            Text(Strings.approvalNumber(req.number), color = colors.text2, style = MaterialTheme.typography.bodySmall)
        }
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (req.structured) {
                req.target?.let { ApprovalLine(Strings.approvalTarget, it) }
                ApprovalLine(Strings.approvalSummary, req.detail ?: req.summary)
                req.impact?.let { ApprovalLine(Strings.approvalImpact, it) }
            } else if (req.summary.isNotEmpty()) {
                ApprovalLine(Strings.approvalSummary, req.summary)
            }
        }
        if (open) {
            TurnActions {
                TurnAction(
                    Strings.approvalAllow, enabled = enabled, send = false,
                    modifier = Modifier.weight(1f).semantics { contentDescription = Strings.approvalAllowLabel(req.number) },
                    onClick = { onDecide(true) },
                )
                TurnQuiet(Strings.approvalDeny, Strings.approvalDenyLabel(req.number), enabled = enabled, onClick = { onDecide(false) })
            }
        } else {
            Text(
                when (status.state) {
                    AgentApproval.State.ANSWERED -> Strings.approvalSending
                    AgentApproval.State.ALLOWED -> Strings.approvalAllowed
                    AgentApproval.State.DENIED -> Strings.approvalDenied
                    else -> Strings.approvalClosed
                },
                color = if (status.state == AgentApproval.State.ALLOWED || status.state == AgentApproval.State.DENIED) colors.text else colors.text2,
                style = MaterialTheme.typography.bodySmall,
            )
        }
    }
}

/** 허락 카드 한 줄: 머리말(보조 글자·굵게) + 실제 공백 한 칸 + 값 — 복사·화면 낭독기에서 「대상방 …」처럼 붙지 않게(웹 `.approval-row`). */
@Composable
private fun ApprovalLine(label: String, value: String) {
    val colors = LocalHandeColors.current
    Text(
        buildAnnotatedString {
            withStyle(SpanStyle(color = colors.text2, fontWeight = FontWeight.SemiBold)) { append(label) }
            append(" ")
            append(value)
        },
        color = colors.text, style = MaterialTheme.typography.bodyMedium,
    )
}

/**
 * 입력창 위 「내 차례」 도크(4차 1b · #954 ④, 웹 `turnDock`): 열린 카드·직접 답변 글이 타임라인 화면 밖일 때만 대화방이 그린다.
 * 차례 표지 + 줄마다 요약(말줄임) + 「질문으로 가기」(그 글로 스크롤). #1039(§10.6): 화면 밖 차례가 여럿이면 줄을 쌓는다(오래된 것 먼저) —
 * 줄 앞에 `Q<seq>`(§10 질문만), 7일이 지난 질문은 「오래됨」(표시만 — 자동으로 닫지 않는다).
 */
@Composable
private fun TurnDock(rows: List<TurnDockRow>, onJump: (Int) -> Unit) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(14.dp)
    Row(
        Modifier
            .fillMaxWidth()
            .padding(start = 12.dp, end = 12.dp, top = 8.dp)
            .clip(shape)
            .background(colors.surface)
            .border(if (colors.isDay) colors.cardLineWidth else colors.lineWidth, colors.accent, shape)
            .padding(start = 10.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.Top,
    ) {
        // 표지는 첫 줄 가운데에 맞춘다(줄 높이 = 「질문으로 가기」 버튼 최소 높이 40) — 한 줄이면 예전과 같은 자리.
        Box(Modifier.heightIn(min = 40.dp), contentAlignment = Alignment.Center) { TurnPill() }
        Column(Modifier.weight(1f)) {
            for (row in rows) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    row.number?.let { QuestionNumber(it) }
                    Text(row.summary, Modifier.weight(1f), color = colors.text, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (row.stale) StalePill()
                    TextButton(onClick = { onJump(row.index) }, colors = ButtonDefaults.textButtonColors(contentColor = colors.agentText)) { Text(Strings.choiceDockJump) }
                }
            }
        }
    }
}

/** 도크의 「오래됨」: 면 없이 선 + 보조 글자색. */
@Composable
private fun StalePill() {
    val colors = LocalHandeColors.current
    Box(
        Modifier.heightIn(min = 20.dp).clip(CircleShape).border(colors.lineWidth, colors.lineStrong, CircleShape).padding(horizontal = 7.dp, vertical = 1.dp),
        contentAlignment = Alignment.Center,
    ) { Text(Strings.turnStale, color = colors.text2, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false) }
}
