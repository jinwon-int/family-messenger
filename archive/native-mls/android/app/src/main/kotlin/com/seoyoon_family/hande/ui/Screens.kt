// 화면 3 + 1(#338 B1 골격): 처음 설정 · 등록 대기/세션 · 대화방 목록 · 대화. 꾸밈 없이 코어 동작을 눌러 볼 수 있는 최소 UI — C 단계가 다듬는다.
// #574 PR 4: 등록 대기의 형제 승인 모드(큰 지문·만료) · 목록 위의 「새 기기 승인」 카드 · 「내 기기」(registrar 부여/해제).
// #584 PR 3: 처음 설정의 서버 주소는 도메인만 — 「서버 찾기」(`.well-known/hande`) 가 서버 이름·주소를 보여 준 뒤 저장, 목록 제목 아래 서버 이름.
// #584 Play 출시: 「설정」(정보 · 개인정보처리방침 · 계정 및 데이터 삭제 링크 · 「이 기기 지우기」) — 등록 대기·로그인·목록·오류 화면 어디서나 연다(Play 정책: 앱 안 링크 + 앱 내 삭제 경로).
//   Android 16(targetSdk 36)은 edge-to-edge 강제(adjustResize 무효) → 입력 화면은 `imePadding`/`safeDrawingPadding`, 뒤로가기는 `BackHandler`(predictive back 기본 켜짐).
// 한데 디자인 1차(2026-10-31, docs/design/HANDE-DESIGN-SYSTEM.md): 토큰은 `ui/theme/HandeTheme.kt`(`LocalHandeColors`), 모닥불 배경 위에 투명 Scaffold/앱바 ·
//   목록 = 「자리」(불 세기 불꽃 · 좌석 점 · 안 읽음 주황 점; 「불지기」 배지는 오너 결정 #613/#540 으로 없음) · 대화 = 말풍선(면/불/파랑) + 알약 입력창 · 설정 「화면」(밤/낮불).
// 한데 디자인 2차-A(§A1~A6, iOS 전 화면의 M3 판 — 조각은 `ui/theme/HandeKit.kt`): 온보딩 4단계(진행 막대 · ① 서버 찾기 → ② 이름 → ③ 가족 로그인 → ④ 이 기기 등록) ·
//   새 기기 승인 전체 화면(`ApproveScreen`: 8행을 모두 눌러 표시해야 「승인」) · 목록 빈 상태 그림 · 꺼진 자리 안내 상자 · 설정 재배치(자주 → 드물게 → 위험).
//   Android 에 데이터가 없는 것(알림함·오프닝·로그아웃·서버 바꾸기·전송 상태·타닥타닥·폐기)은 그리지 않는다. 허브 호출·단계 매핑은 그대로.
// #715 · #549: 대화 목록 순서 편집(머리의 순서 아이콘 → 「자리 순서」 모드: 행마다 「맨 위로 고정」·▲▼, 방은 열리지 않음) — 순서는 릴레이에 actor 단위로 동기화(`RoomOrderSync`).
// 한데 디자인 3차-A(Android Material 3 관용구): 투명 TopAppBar(64dp, 제목 왼쪽, 아이콘 버튼) · M3 OutlinedTextField(떠 있는 라벨 · isError + supportingText) · M3 Button/OutlinedButton/TextButton(알약) ·
//   목록 머리 = 큰 워드마크 + 설정 아이콘, ExtendedFloatingActionButton(56 · 반경 16) = 「참여 요청」(방 만들기가 없어 iOS 「불 피우기」의 Android 짝) · 설정 「화면」 = SingleChoiceSegmentedButtonRow ·
//   「이 기기 지우기」 확인 = AlertDialog(반경 28, surfaceContainerHigh) — 바텀시트 없음 · 등록되면 목록 + Snackbar 「등록됐어요 — 불 곁으로 오세요」 · 「등록 정보 공유」 = OutlinedButton + share ·
//   정책 링크 행은 open_in_new. 아이콘은 `ui/theme/HandeIcons.kt`(2차-B 아이콘 세트 + Material Symbols 짝 글리프, 라이브러리 의존 없음).
// 2차-B 낮불 세부: 꺼진 자리 = 흐림 대신 점선 1.5 회색 테두리 + 회색 글자 · 안 읽음 = 먹 알약 「새 글」 + 이름 800 · 승인 표시 = 먹 채움 + 종이 ✓ · 위험 구역 2px · 토스트 먹 면 · 떠 있는 「참여 요청」 = 먹 선(주황은 보내기 · 답 쓰기만, #1072).
//   전송 상태 말풍선(#837): 보내는 즉시 「보내는 중…」, 실패하면 「전송 안 됨 · 다시 보내기」(`RoomUi.outgoing` → `OutgoingRow`). 「연결되면」은 없다(대기열 글도 보내는 중).
// #833 하드웨어 키보드 단축키(iOS 규칙 전체, End = Esc): 대화방(작성창 · 대화 읽기 · 선택 모드 + 「선택해서 복사」 창) · 목록(PageUp/Down 표시 · Enter 열기) ·
//   선택지 Alt+숫자 — 판정은 `core/HardwareKeys`·`AgentChoiceKeys`, 키 읽기는 `ui/HardwareKeyInput.kt`. 방별 초안은 `SaveableStateHolder`.
package com.seoyoon_family.hande.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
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
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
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
import androidx.compose.foundation.layout.wrapContentWidth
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
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.FloatingActionButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Snackbar
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.asImageBitmap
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
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.seoyoon_family.hande.core.AttachmentFiles
import com.seoyoon_family.hande.core.PdfPages
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextLinkStyles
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
import com.seoyoon_family.hande.core.AgentMarkdown
import com.seoyoon_family.hande.core.AgentSkills
import com.seoyoon_family.hande.core.AlertRefs
import com.seoyoon_family.hande.core.RoomListReturn
import com.seoyoon_family.hande.core.RoomBoard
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
import com.seoyoon_family.hande.core.ReplyQuote
import com.seoyoon_family.hande.core.SwipeReply
import com.seoyoon_family.hande.core.LoginLauncher
import com.seoyoon_family.hande.core.MessageUi
import com.seoyoon_family.hande.core.Nicknames
import com.seoyoon_family.hande.core.OutgoingUi
import com.seoyoon_family.hande.core.Phase
import com.seoyoon_family.hande.core.PhotoSwipePage
import com.seoyoon_family.hande.core.RoomUi
import com.seoyoon_family.hande.core.SelfService
import com.seoyoon_family.hande.core.ServerDiscovery
import com.seoyoon_family.hande.core.Settings
import com.seoyoon_family.hande.core.TextLinks
import com.seoyoon_family.hande.core.ThumbnailSizing
import com.seoyoon_family.hande.core.TimelineStamps
import com.seoyoon_family.hande.core.TwoPane
import com.seoyoon_family.hande.ui.theme.CampfireBackground
import com.seoyoon_family.hande.ui.theme.Chevron
import com.seoyoon_family.hande.ui.theme.CreamButton
import com.seoyoon_family.hande.ui.theme.DangerButton
import com.seoyoon_family.hande.ui.theme.DayTickedRow
import com.seoyoon_family.hande.ui.theme.DetailDisclosure
import com.seoyoon_family.hande.ui.theme.DotsRow
import com.seoyoon_family.hande.ui.theme.EmptyCampfireArt
import com.seoyoon_family.hande.ui.theme.FieldLabel
import com.seoyoon_family.hande.ui.theme.FingerprintList
import com.seoyoon_family.hande.ui.theme.HandeBanner
import com.seoyoon_family.hande.ui.theme.HandeCard
import com.seoyoon_family.hande.ui.theme.HandeColors
import com.seoyoon_family.hande.ui.theme.HandeIcons
import com.seoyoon_family.hande.ui.theme.HandeOutlinedField
import com.seoyoon_family.hande.ui.theme.HandeWordmark
import com.seoyoon_family.hande.ui.theme.LinkButton
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.LogIcon
import com.seoyoon_family.hande.ui.theme.OnboardingTitle
import com.seoyoon_family.hande.ui.theme.PrimaryButton
import com.seoyoon_family.hande.ui.theme.SeatDot
import com.seoyoon_family.hande.ui.theme.SecondaryButton
import com.seoyoon_family.hande.ui.theme.SectionRow
import com.seoyoon_family.hande.ui.theme.StepBar
import com.seoyoon_family.hande.ui.theme.WarnBox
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
private fun roomTitle(room: String): String = AgentActors.roomLabel(room, LocalNicknames.current, LocalNicknameOwners.current)

/**
 * 뿌리: 모닥불 배경(`CampfireBackground`) 위에 화면 하나. `themeMode`/`onThemeMode` 는 설정의 「화면」(밤/낮불) —
 * `MainActivity` 가 `HandeTheme` 모드를 바꾸고 `Settings.theme` 에 적는다(기본값은 다른 호출처가 그대로 컴파일되게 둔 것).
 * `approveId`(2차-A): 목록 카드의 「지문 비교」가 고른 후보 — 전체 화면 `ApproveScreen` 으로 연다(Ready 단계에서만).
 */
@Composable
fun HandeRoot(hub: DeviceHub, themeMode: HandeThemeMode = HandeThemeMode.NIGHT, onThemeMode: (HandeThemeMode) -> Unit = {}) {
    val ui by hub.ui.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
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
    val wipe: () -> Unit = { showSettings = false; openRoom = null; showDevices = false; approveId = null; hub.wipeDevice(scope) }

    // #1077: 닉네임 표를 화면 전체에 — 보낸 이 이름이 표가 바뀌면 다시 그려진다(`LocalNicknames`). v1.1: 봇 주인 표도(`LocalNicknameOwners`).
    CompositionLocalProvider(LocalNicknames provides ui.nicknames, LocalNicknameOwners provides ui.nicknameOwners) {
    CampfireBackground {
        if (settingsOpen) {
            val onDevices: (() -> Unit)? = if (ui.phase is Phase.Ready) ({ showSettings = false; openRoom = null; showDevices = true }) else null
            // #1077 「내 이름」: 이름(actor)이 정해진 기기만. 저장·되돌리기는 세션이 확인된 뒤(Ready)에만 — 그 전에는 「바꾸기」 없음.
            val myActor = hub.settings.actor
            val myName = myActor?.let { MyNameUi(AgentActors.personName(it, ui.nicknames, ui.nicknameOwners), custom = it in ui.nicknames, supported = ui.nicknameSupported) }
            val onSaveNickname: (suspend (String) -> String?)? = if (ui.phase is Phase.Ready) hub::changeNickname else null
            val onResetNickname: (suspend () -> String?)? = if (ui.phase is Phase.Ready) hub::resetNickname else null
            // #1077 v1.1 「내 봇」: 내가 주인인 봇(릴레이 owners)만. 릴레이가 닉네임을 모르면(404) 칸 없음(웹과 같다). 저장은 Ready 에서만.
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
            return@CampfireBackground
        }
        if (approveOpen && approveTarget != null) {
            ApproveScreen(
                ui, deviceId = approveTarget, onApprove = { hub.approve(scope, it) }, onIgnore = { hub.dismissCandidate(scope, it) },
                onClose = { approveId = null }, onNoticeShown = hub::clearNotice,
            )
            return@CampfireBackground
        }
        when (val phase = ui.phase) {
            Phase.Setup -> SetupScreen(hub.settings, hub::discover) { hub.start() }
            is Phase.WaitingEnrollment -> EnrollScreen(ui, phase, onSettings = { showSettings = true }, onWipe = wipe, onRechoose = { hub.rechooseActor(scope) }) { hub.retryEnrollment(scope) }
            Phase.NeedsLogin -> {
                val context = LocalContext.current
                LoginScreen(hub.settings, ui, onGoogle = { hub.beginLogin(context) }, onSaved = { hub.reconfigure(scope) }, onSettings = { showSettings = true }, onNoticeShown = hub::clearNotice)
            }
            is Phase.Fatal -> MessageScreen("앱을 시작할 수 없습니다", phase.message, action = { TextButton(onClick = { showSettings = true }) { Text(Strings.settingsButton) } })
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
                    LaunchedEffect(room.room, room.messages.lastOrNull()?.seq, live) { hub.markRead(scope, room.room) }
                }
                val roomPane: @Composable (RoomUi) -> Unit = { r ->
                    roomStates.SaveableStateProvider(r.room) {
                    RoomScreen(
                        r, ui, onBack = { openRoom = null }, onSend = { text -> hub.send(r.room, text) }, onNoticeShown = hub::clearNotice,
                        onRetrySend = { id -> hub.retrySend(r.room, id) },
                        onLoadOlder = { hub.loadOlder(scope, r.room) },
                        previews = if (live) hub.linkPreviews else null,
                        onOpenAttachment = { seq -> hub.openAttachment(r.room, seq) },
                        onAttachmentPreview = { seq -> hub.attachmentPreview(r.room, seq) },
                        onSendAttachment = { bytes, name -> hub.sendAttachment(scope, r.room, bytes, name) },
                        live = live,
                        // #833 PageUp/PageDown: 목록 순서의 이전·다음 방(끝에서는 그대로).
                        onSwitchRoom = { step -> HardwareKeys.neighbor(r.room, listedUi.rooms.map { it.room }, step)?.let { openRoom = it } },
                        arrowStep = arrowStep,
                        // 2단에서는 목록이 옆에 있으니 뒤로 버튼을 두지 않는다(시스템 뒤로는 여전히 오른쪽 방을 닫는다).
                        showBack = !twoPane,
                    )
                    }
                }
                // 「내 기기」는 설정 → 기기 관리에서 연다(3차-A: 목록 오른쪽 위는 설정 아이콘 하나).
                val listPane: @Composable () -> Unit = {
                    RoomListScreen(
                        listedUi, onOpen = { openRoom = it }, onRequestJoin = { hub.requestJoin(scope) },
                        onCompare = { approveId = it }, onIgnore = { hub.dismissCandidate(scope, it) },
                        onSettings = { showSettings = true }, onNoticeShown = hub::clearNotice,
                        onMoveRoom = hub::moveRoom, onMoveRoomToTop = hub::moveRoomToTop,
                        anchorRoom = lastRoom,
                        roomListState = roomListState,
                        selectedRoom = if (twoPane) room?.room else null,
                    )
                }
                if (showDevices && live && room == null) {
                    LaunchedEffect(Unit) { hub.refreshDevices(scope) }
                    DevicesScreen(ui, onBack = { showDevices = false }, onGrant = { hub.setRoles(scope, it, true) }, onRelease = { hub.setRoles(scope, it, false) }, onNoticeShown = hub::clearNotice)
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
private fun TwoPaneLayout(list: @Composable () -> Unit, detail: @Composable () -> Unit) {
    val colors = LocalHandeColors.current
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val listWidth = TwoPane.listWidthDp(maxWidth.value.toInt()).dp
        Row(Modifier.fillMaxSize()) {
            Box(Modifier.width(listWidth).fillMaxHeight().consumeWindowInsets(WindowInsets.safeDrawing.only(WindowInsetsSides.End))) { list() }
            VerticalDivider(color = colors.stroke)
            Box(Modifier.weight(1f).fillMaxHeight().consumeWindowInsets(WindowInsets.safeDrawing.only(WindowInsetsSides.Start))) { detail() }
        }
    }
}

/** 2단에서 아직 고른 방이 없을 때 오른쪽 자리. */
@Composable
private fun PickRoomPlaceholder() {
    val colors = LocalHandeColors.current
    Box(Modifier.fillMaxSize().safeDrawingPadding().padding(24.dp), contentAlignment = Alignment.Center) {
        Text(Strings.pickRoom, color = colors.inkDim, fontSize = 16.sp, textAlign = TextAlign.Center)
    }
}

/** 시각 한 줄(요청·만료 표시 — 시각만, 카운트다운 없음). */
private fun clock(ms: Long): String = SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date(ms))

/** 릴레이 호스트(표시용): `https://relay.example/` → `relay.example`. */
private fun hostOf(url: String): String = url.substringAfter("://").substringBefore('/')

@Composable
private fun MessageScreen(title: String, body: String, action: (@Composable () -> Unit)? = null) {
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
 * 반경 28(`shapes.extraLarge`) · 면 surfaceContainerHigh #1C2136(낮불 흰 면) · 제목 24/500 · 본문 15 · TextButton 「취소」/「지우기」(위험 쪽은 주의 글자색). 「지우기」가 기본 포커스를 받지 않는다.
 */
@Composable
internal fun WipeConfirmDialog(onConfirm: () -> Unit, onDismiss: () -> Unit) =
    DangerConfirmDialog(Strings.wipeDialogTitle, Strings.wipeDialogBody, Strings.wipeDialogConfirm, onConfirm, onDismiss)

/** #1031 B: 등록 대기 화면의 「이름 다시 입력」 확인 — 「이 기기 지우기」와 같은 모양(웹 `strings.rechoose` 와 같은 문장). */
@Composable
internal fun RechooseConfirmDialog(actor: String, onConfirm: () -> Unit, onDismiss: () -> Unit) =
    DangerConfirmDialog(Strings.rechooseDialogTitle, Strings.rechooseDialogBody(actor), Strings.rechooseDialogConfirm, onConfirm, onDismiss)

/** 되돌릴 수 없는 일의 확인(3차-A: M3 `AlertDialog` 반경 28 · `surfaceContainerHigh` · TextButton 「취소」/위험 색 확인). */
@Composable
private fun DangerConfirmDialog(title: String, body: String, confirm: String, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    val colors = LocalHandeColors.current
    AlertDialog(
        onDismissRequest = onDismiss,
        shape = MaterialTheme.shapes.extraLarge,
        containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
        titleContentColor = colors.ink,
        textContentColor = colors.inkDim,
        title = { Text(title, fontSize = 24.sp, lineHeight = 32.sp, fontWeight = FontWeight.Medium) },
        text = { Text(body, fontSize = 15.sp, lineHeight = 23.sp) },
        confirmButton = {
            TextButton(onClick = onConfirm, colors = ButtonDefaults.textButtonColors(contentColor = colors.warnText)) { Text(confirm) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss, colors = ButtonDefaults.textButtonColors(contentColor = if (colors.isDay) colors.ink else colors.ember)) { Text(Strings.cancel) }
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
            HandeCard(fill = colors.ember.copy(alpha = 0.08f), stroke = colors.ember.copy(alpha = 0.35f)) {
                Text(Strings.serverDeclaration, color = colors.ink, fontSize = 16.sp, lineHeight = 24.sp, fontWeight = FontWeight.Medium)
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
                            Text(f.name ?: Strings.serverUnnamed, color = colors.ink, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                            Text(hostOf(f.baseUrl), color = colors.inkDim, fontSize = 13.sp, fontFamily = FontFamily.Monospace, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        Text(Strings.serverFound, color = colors.inkDim, fontSize = 13.sp)
                    }
                    if (f.wellKnown == null) Text(Strings.serverDirect, Modifier.padding(top = 8.dp), color = colors.inkDim, fontSize = 13.sp)
                    if (!f.healthOk) Text(Strings.serverGated, Modifier.padding(top = 4.dp), color = colors.inkDim, fontSize = 13.sp)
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
 * 가족 로그인(B2 → 2차-A ③, iOS LoginView 와 같은 구성): 1줄 + 「자세히」 + 크림 면 「Google 계정으로 로그인」(화면의 할 일이 하나).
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
        notice = ui.notice, onNoticeShown = onNoticeShown,
        footer = {
            HandeCard(padding = 0.dp) {
                SectionRow(divider = false, onClick = { manualExpanded = !manualExpanded }) {
                    Text(Strings.loginManualTitle, Modifier.weight(1f), color = colors.inkDim, fontSize = 15.sp)
                    Chevron(down = manualExpanded)
                }
                if (manualExpanded) {
                    Column(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        HandeOutlinedField(token, { token = it }, label = Strings.loginField, mono = true, secure = true, onDone = { connect() })
                        SecondaryButton(Strings.loginButton, enabled = token.isNotBlank()) { connect() }
                        Text(Strings.loginManualHint, color = colors.inkDim, fontSize = 13.sp, lineHeight = 18.sp)
                    }
                }
            }
        },
    ) {
        DetailDisclosure(hint = Strings.loginStepLine, detail = Strings.loginStepDetail, hintSize = 16.sp)
        CreamButton(Strings.loginGoogle, Modifier.padding(top = 8.dp), enabled = settings.relayUrl != null) { onGoogle() }
    }
}

/**
 * 이 기기 등록(#574 → 2차-A ④): 1줄 + 「자세히」(모드별 긴 안내) + 지문 1열 8행(승인 화면과 같은 행·번호) + 기기 ID 모노 +
 * 「운영자 승인을 기다리는 중」/「다른 기기의 승인을 기다리는 중 · HH:mm까지」(점 3개 고정, 만료는 시각만) + 「등록 정보 공유」(시스템 공유; 못 열면 클립보드) + 「등록 확인」.
 * 운영자 JSON 은 「운영자 등록 정보 보기」로 접어 둔다(복사 버튼 포함). 옛 문구의 기술값 「(403 device_subject_mismatch)」는 화면에서 뺐다.
 * ID_TAKEN(409 `device_exists`, #574 후속)에는 「이 기기 지우기 / 새 ID로 다시 시작」 — 설정 화면의 「이 기기 지우기」와 같은 확인 대화상자·같은 동작(`onWipe`).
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
                    icon = { Icon(HandeIcons.share(colors.ink), contentDescription = null, Modifier.size(20.dp), tint = Color.Unspecified) },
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
                Text(status, color = colors.ink, fontSize = 15.sp)
            }
        }
        Text("${Strings.deviceIdLabel} ${ui.deviceId ?: ""}", Modifier.padding(horizontal = 4.dp), color = colors.inkDim, fontSize = 13.sp, fontFamily = FontFamily.Monospace)
        // 운영자 CLI(`-add-device`)에 줄 등록 JSON — 접어 두되 숨기지 않는다.
        LinkButton(if (operatorShown) Strings.hideOperatorInfo else Strings.showOperatorInfo) { operatorShown = !operatorShown }
        if (operatorShown) {
            HandeCard(padding = 12.dp) { Text(json, color = colors.ink, fontSize = 12.sp, lineHeight = 17.sp, fontFamily = FontFamily.Monospace) }
            SecondaryButton(Strings.copyRegistration, height = 44.dp) { copyJson() }
        }
    }
    if (confirmWipe) WipeConfirmDialog(onConfirm = { confirmWipe = false; onWipe() }, onDismiss = { confirmWipe = false })
    if (confirmRechoose) RechooseConfirmDialog(
        actor = ui.deviceId?.substringBefore('-') ?: "", onConfirm = { confirmRechoose = false; onRechoose() }, onDismiss = { confirmRechoose = false },
    )
}

// ---- 새 기기 승인(2차-A §A1) ----

/** 후보 기기 정보(목록 카드·승인 화면 공용): 15 보조 + ID 모노 18 + 「요청 HH:mm · HH:mm에 만료」 14(아는 시각만). */
@Composable
private fun CandidateInfo(c: CandidateUi) {
    val colors = LocalHandeColors.current
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(Strings.candidateIncoming, color = colors.inkDim, fontSize = 15.sp)
        Text(c.deviceId, color = colors.ink, fontSize = 18.sp, fontFamily = FontFamily.Monospace, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Strings.candidateTimes(c.createdAt?.let(::clock), c.expiresAt?.let(::clock))?.let { Text(it, color = colors.inkDim, fontSize = 14.sp) }
    }
}

/** 목록 위의 새 기기 승인 카드(#574 → 2차-A): 정보 + 「지문 비교」(주, 전체 화면으로) / 「무시」(보조 — 프로세스가 다시 떠도 숨김, 후보 TTL 뒤 만료). 실패 사유는 카드 안에. */
@Composable
private fun CandidateCard(c: CandidateUi, onCompare: () -> Unit, onIgnore: () -> Unit) {
    val colors = LocalHandeColors.current
    HandeCard {
        CandidateInfo(c)
        c.message?.let { Text(it, Modifier.padding(top = 6.dp), color = colors.warn, fontSize = 14.sp) }
        Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            PrimaryButton(Strings.candidateCompareButton, Modifier.weight(1f), enabled = !c.busy, height = 44.dp, disabledText = Strings.approving, onClick = onCompare)
            SecondaryButton(Strings.ignoreButton, Modifier.weight(1f), enabled = !c.busy, height = 44.dp, onClick = onIgnore)
        }
    }
}

/**
 * 지문 비교 → 승인, 전체 화면(iOS CandidateApprovalView · 웹 approve 시트 relay 모드). 「대충 승인」을 막는 세 겹(§A1):
 * 등록 화면과 같은 1열·같은 번호, 행마다 직접 눌러 표시(8행 전부 표시 전엔 「승인」 꺼짐 — 「8줄을 모두 맞춰 보세요」), 「지문이 다르면…」 경고 + 같은 높이의 「다릅니다」.
 * 승인은 기존 `DeviceHub.approve`(코어가 지문을 다시 계산해 다르면 거부). 결과 판정: 누른 뒤 후보가 목록에서 사라지면 승인됨(허브가 승인 뒤 제거),
 * 바쁨이 끝났는데 남아 있으면 실패(사유는 `message`). 「다릅니다」 = 후보를 무시(`dismissCandidate`) + 「승인하지 않았어요」 + 진단 기록 복사.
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
        containerColor = Color.Transparent, contentColor = MaterialTheme.colorScheme.onBackground,
        topBar = {
            HandeTopBar(title = { Text(Strings.candidatesTitle) }, navigationIcon = { CloseButton(onClose) })
        },
        snackbarHost = { NoticeHost(ui.notice ?: toast) { toast = null; onNoticeShown() } },
    ) { pad ->
        when (outcome) {
            "approved" -> ResultColumn(pad, footer = { PrimaryButton(Strings.approveConfirmButton, onClick = onClose) }) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { SeatDot(agent = false, size = 12.dp); SeatDot(agent = false, size = 12.dp); SeatDot(agent = false, size = 12.dp) }
                Text(Strings.approvedTitle(deviceId), color = colors.ink, fontSize = 22.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                Text(Strings.approvedBody, color = colors.inkDim, fontSize = 16.sp, lineHeight = 24.sp, textAlign = TextAlign.Center)
            }
            "rejected" -> ResultColumn(pad, footer = {
                SecondaryButton(Strings.copyDiagnosticsButton) { clipboard.setText(AnnotatedString(diagnostics())); toast = Strings.copiedToast }
                PrimaryButton(Strings.close, onClick = onClose)
            }) {
                Box(Modifier.size(12.dp).clip(CircleShape).background(colors.ash))
                Text(Strings.rejectedTitle, color = colors.ink, fontSize = 22.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                Text(Strings.rejectedBody(deviceId), color = colors.inkDim, fontSize = 16.sp, lineHeight = 24.sp, textAlign = TextAlign.Center)
            }
            else -> Column(Modifier.padding(pad).fillMaxSize()) {
                Column(
                    Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, top = 6.dp, bottom = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    if (info != null) HandeCard { CandidateInfo(info) }
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(Strings.approveCompareTitle, Modifier.padding(horizontal = 4.dp), color = colors.ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                        FingerprintList(rows, ticked = ticked, enabled = !busy) { i -> ticked = if (i in ticked) ticked - i else ticked + i }
                        Text(
                            if (allTicked) Strings.approveAllMatched else Strings.approveProgress(ticked.size, rows.size),
                            Modifier.padding(horizontal = 4.dp), color = colors.inkDim, fontSize = 14.sp,
                        )
                    }
                    WarnBox(Strings.approveWarning)
                    candidate?.message?.let { Text(it, Modifier.padding(horizontal = 4.dp), color = colors.warn, fontSize = 14.sp) }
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

/** 결과 화면 틀(승인했어요 / 승인하지 않았어요): 가운데 글자(성공 표시는 글자로만, 체크 배지 없음) + 아래 버튼. */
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

/** 「내 기기」(#574 E5): 체인의 내 기기 전부(이 기기 먼저) — 상태·등록 기기 표시·지문, 허용될 때만 부여/해제 링크. 폐기(revoke)는 Android 에 API 가 없어 없다. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DevicesScreen(ui: HubUi, onBack: () -> Unit, onGrant: (String) -> Unit, onRelease: (String) -> Unit, onNoticeShown: () -> Unit) {
    val colors = LocalHandeColors.current
    Scaffold(
        containerColor = Color.Transparent, contentColor = MaterialTheme.colorScheme.onBackground,
        topBar = { HandeTopBar(title = { Text(Strings.devicesTitle) }, navigationIcon = { BackButton(onBack) }) },
        snackbarHost = { NoticeHost(ui.notice, onNoticeShown) },
    ) { pad ->
        val view = ui.devices
        Column(Modifier.padding(pad).fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (view == null || view.devices.isEmpty()) {
                HandeCard { Text(Strings.devicesEmpty, color = colors.inkDim, fontSize = 14.sp) }
            } else {
                for (d in view.devices) {
                    val active = d.status == SelfService.STATUS_ACTIVE
                    HandeCard(Modifier.alpha(if (active) 1f else 0.55f)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(d.deviceId, Modifier.weight(1f, fill = false), color = colors.ink, fontSize = 15.sp, fontFamily = FontFamily.Monospace, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (d.isSelf) Pill(Strings.thisDevice, colors.inkDim, colors.surface)
                            if (d.registrar) Pill(Strings.registrarPill, colors.ember, colors.ember.copy(alpha = 0.16f))
                            if (!active) Pill(Strings.statusRevoked, colors.inkDim, colors.ash.copy(alpha = 0.35f))
                        }
                        Text(
                            if (active) Strings.statusActive else "${Strings.statusRevoked} · ${d.status}",
                            Modifier.padding(top = 4.dp), color = if (active) colors.inkDim else colors.warn, fontSize = 13.sp,
                        )
                        Text(SelfService.groupedFingerprint(d.fingerprint), Modifier.padding(top = 4.dp), color = colors.inkDim, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
                        when {
                            d.grant -> LinkButton(Strings.grantButton) { onGrant(d.deviceId) }
                            d.release -> LinkButton(Strings.releaseButton) { onRelease(d.deviceId) }
                            d.lastRegistrar -> Text(Strings.lastRegistrarNote, Modifier.padding(top = 6.dp), color = colors.inkDim, fontSize = 13.sp)
                        }
                    }
                }
            }
            Text(Strings.devicesHint, Modifier.padding(horizontal = 4.dp), color = colors.inkDim, fontSize = 13.sp, lineHeight = 18.sp)
        }
    }
}

// ---- 대화 목록 · 대화방 ----

/**
 * 대화 목록 = 「자리」(3차-A A2): 머리는 TopAppBar 대신 큰 워드마크(34) + 「오늘 밤, 모닥불에 한데 모여」 + 서버 이름(#584), 오른쪽 위는 순서 편집(자리 2개 이상) + 설정 아이콘
 * (초대 벨은 Android 에 그 데이터가 없다; 「내 기기」는 설정 → 기기 관리). 낮불은 머리 아래 먹 선 1.5(2차-B). 방 행 카드(`RoomRow`).
 * 순서 편집(#549 · #715, iOS 「↕ 순서」 모드와 같은 결): 머리가 「자리 순서」 + 주황 「완료」 + 안내 한 줄로 바뀌고, 행은 `OrderRow`(이름 + 「맨 위로 고정」 + ▲▼, 끝에서는 비활성).
 * 행을 눌러도 방이 열리지 않는다. 뒤로 가기 = 편집 끝. 자리가 1개 이하가 되면 조용히 끈다. 옮기면 허브가 로컬에 바로 저장하고 릴레이에 올린다(`DeviceHub.moveRoom`).
 * `ExtendedFloatingActionButton`(56 · 반경 16 · 오른쪽 아래 16dp · 밤은 불 면, 낮불은 먹 선 #1072) — iOS 「불 피우기」의 Android 짝이지만 Android 에는 방 만들기가 없어 기존 동작 「참여 요청」(로비 키 게시)을 단다(의도된 차이).
 * 빈 상태(2차-A §A3): 꺼진 장작 그림(불 그림은 여기만) + 「아직 피운 모닥불이 없습니다」 + 1줄.
 * 등록 직후(허브가 WaitingEnrollment → Ready 전환에 `enrolledNow` 알림을 싣는다)는 토스트 대신 M3 Snackbar 「등록됐어요 — 불 곁으로 오세요」.
 * 기기 ID·로비 키·키 보관은 설정 → 이 기기 → 운영자용 정보로 옮겼다(목록 아래 줄 없음).
 */
@Composable
fun RoomListScreen(
    ui: HubUi, onOpen: (String) -> Unit, onRequestJoin: () -> Unit,
    onCompare: (String) -> Unit, onIgnore: (String) -> Unit, onSettings: () -> Unit, onNoticeShown: () -> Unit,
    onMoveRoom: (String, Int) -> Unit = { _, _ -> }, onMoveRoomToTop: (String) -> Unit = {},
    /** 방금 나온 방(#833) — 표시가 없을 때 PageUp/PageDown 의 출발점. 돌아왔을 때 이 방이 화면에 보이게 한다. */
    anchorRoom: String? = null,
    /** 목록 스크롤 위치 — 호출자(HandeRoot)가 들고 있어야 방에 들어갔다 나와도 남는다. */
    roomListState: LazyListState = rememberLazyListState(),
    /** 가로 2단에서 오른쪽에 열려 있는 방 — 그 행을 키보드 표시와 같은 테두리로 보인다. 한 화면씩일 때는 null. */
    selectedRoom: String? = null,
) {
    val colors = LocalHandeColors.current
    val snackbar = remember { SnackbarHostState() }
    val canReorder = ui.rooms.size > 1
    var editing by rememberSaveable { mutableStateOf(false) }
    val ordering = editing && canReorder
    // #833 하드웨어 키보드: PageUp/PageDown = 표시 행을 한 칸씩(열지 않음, 테두리) · Enter = 표시된 행 열기 · 순서 모드에서는 움직이지 않음.
    // 키를 받으려면 화면 안에 포커스가 있어야 해서 목록 뿌리를 포커스 대상으로 두고 화면이 뜰 때 포커스를 준다. Esc 는 판정하지 않는다(시스템 「뒤로」 그대로).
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
        val visible = roomListState.layoutInfo.visibleItemsInfo.map { it.index }
        RoomListReturn.scrollTarget(ui.rooms.map { it.room }, anchorRoom, visible)?.let { roomListState.scrollToItem(it) }
    }
    LaunchedEffect(highlighted) { highlighted?.let { if (it in ui.rooms.indices) roomListState.reveal(it) } }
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
    val enrolled = ui.notice == Strings.enrolledNow
    LaunchedEffect(enrolled) {
        if (enrolled) {
            snackbar.showSnackbar(Strings.enrolledSnackbar, duration = SnackbarDuration.Short)
            onNoticeShown()
        }
    }
    Scaffold(
        containerColor = Color.Transparent, contentColor = MaterialTheme.colorScheme.onBackground,
        snackbarHost = {
            Column {
                NoticeHost(if (enrolled) null else ui.notice, onNoticeShown)
                SnackbarHost(snackbar) { data ->
                    Snackbar(
                        data, shape = RoundedCornerShape(20.dp),
                        containerColor = if (colors.isLight) colors.ink else MaterialTheme.colorScheme.surfaceContainerHigh,
                        contentColor = if (colors.isLight) colors.bgTop else colors.ink,
                    )
                }
            }
        },
        floatingActionButton = {
            // 순서 편집 중에는 숨긴다 — 마지막 행의 ▼ 를 가리지 않고, 편집 모드가 바뀐 것이 분명하게.
            if (!ordering) {
                // #1072: 낮불 ⑦ 기준은 「주황은 보내기 · 답 쓰기 버튼만」 — 늘 떠 있는 「참여 요청」은 낮불에서 먹 선(흰 면 · 먹 테두리 ·
                // 먹 글자, 그림자 없음)으로 둔다. 밤은 지금처럼 불 면.
                val fabShape = RoundedCornerShape(16.dp)
                val fabContent = if (colors.isDay) colors.ink else colors.onEmber
                ExtendedFloatingActionButton(
                    text = { Text(Strings.requestJoin, fontSize = 16.sp, fontWeight = FontWeight.SemiBold) },
                    icon = { Icon(HandeIcons.add(fabContent), contentDescription = null, tint = Color.Unspecified) },
                    onClick = onRequestJoin,
                    modifier = if (colors.isDay) Modifier.border(colors.lineWidth, colors.stroke, fabShape) else Modifier,
                    shape = fabShape,
                    containerColor = if (colors.isDay) colors.surface else colors.ember,
                    contentColor = fabContent,
                    elevation = if (colors.isDay) {
                        FloatingActionButtonDefaults.elevation(defaultElevation = 0.dp, pressedElevation = 0.dp, focusedElevation = 0.dp, hoveredElevation = 0.dp)
                    } else {
                        FloatingActionButtonDefaults.elevation()
                    },
                )
            }
        },
    ) { pad ->
        Column(Modifier.padding(pad).fillMaxSize().onPreviewKeyEvent(onListKey).focusRequester(listFocus).focusable()) {
            if (ordering) {
                OrderHeader(hint = Strings.orderHint(ui.roomOrderSynced), onDone = { editing = false })
            } else {
                Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp, top = 16.dp, bottom = 10.dp), verticalAlignment = Alignment.Bottom) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        HandeWordmark(size = 34.sp)
                        // 연결 중이면 부제 자리에 그 사실을.
                        Text(if (ui.connecting) Strings.connecting else Strings.campfireSubtitle, color = colors.inkDim, fontSize = 15.sp)
                        // 서버 이름(#584)은 여기 두지 않는다 — 웹·iOS 목록 머리와 같게 워드마크 + 부제만. 어느 서버인지는 설정 화면 「서버」 줄에 있다.
                    }
                    // #549 · #715: 순서 편집 진입(iOS 「↕ 순서」·웹 reorder 아이콘). 자리가 0~1개면 숨김. 「완료」는 편집 머리에만.
                    if (canReorder) {
                        IconButton(onClick = { editing = true }) { Icon(HandeIcons.reorder(colors), contentDescription = Strings.orderEditLabel, tint = Color.Unspecified) }
                    }
                    IconButton(onClick = onSettings) { Icon(HandeIcons.settings(colors.ink), contentDescription = Strings.settingsButton, tint = Color.Unspecified) }
                }
            }
            if (colors.isDay) HorizontalDivider(thickness = 1.5.dp, color = colors.ink)
            // 새 기기 승인 요청(#574): 등록 기기(또는 registrar 없는 actor 의 활성 기기)에게만 보인다. 「지문 비교」→ 전체 화면 `ApproveScreen`.
            if (ui.candidates.isNotEmpty() && !ordering) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(Strings.candidatesTitle, style = MaterialTheme.typography.titleMedium)
                    for (c in ui.candidates) CandidateCard(c, onCompare = { onCompare(c.deviceId) }, onIgnore = { onIgnore(c.deviceId) })
                }
                HorizontalDivider(color = colors.stroke)
            }
            // 4차 1a(#954 ⑤): 맨 위 「내 차례」 모음 — 답을 기다리는 방 이름만(목록 순서 그대로), 순서 편집 중에는 없다.
            // LazyColumn 밖에 둔다 — 행 번호(키보드 표시 · 돌아올 때 보이기)가 ui.rooms 번호와 같게.
            val turnRooms = remember(ui.rooms, ordering) { RoomBoard.turnRooms(ui.rooms, editing = ordering) }
            if (turnRooms.isNotEmpty()) TurnRooms(turnRooms, current = selectedRoom, onOpen = onOpen)
            if (ui.rooms.isEmpty()) {
                Column(
                    Modifier.weight(1f).fillMaxWidth().padding(horizontal = 40.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically), horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    EmptyCampfireArt()
                    Text(Strings.campfireEmpty, color = colors.ink, fontSize = 20.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                    Text(Strings.emptyRoomsHint, color = colors.inkDim, fontSize = 15.sp, lineHeight = 22.sp, textAlign = TextAlign.Center)
                }
            } else {
                // 아래 여백 88 = FAB 56 + 16 + 16 — 마지막 행이 FAB 에 가리지 않게.
                LazyColumn(Modifier.weight(1f), state = roomListState, contentPadding = PaddingValues(top = 6.dp, bottom = 88.dp)) {
                    if (ordering) {
                        val last = ui.rooms.lastIndex
                        itemsIndexed(ui.rooms, key = { _, r -> r.room }) { i, r ->
                            OrderRow(
                                r, isFirst = i == 0, canUp = i > 0, canDown = i < last,
                                onUp = { onMoveRoom(r.room, -1) }, onDown = { onMoveRoom(r.room, 1) }, onTop = { onMoveRoomToTop(r.room) },
                            )
                        }
                    } else {
                        itemsIndexed(ui.rooms, key = { _, r -> r.room }) { i, r -> RoomRow(r, highlighted = highlighted == i || r.room == selectedRoom) { onOpen(r.room) } }
                    }
                }
            }
        }
    }
}

/** 순서 편집 머리(iOS 디자인 2차 2c): 「자리 순서」 22/600 + 오른쪽 주황 알약 「완료」 + 안내 한 줄. */
@Composable
private fun OrderHeader(hint: String, onDone: () -> Unit) {
    val colors = LocalHandeColors.current
    Column(Modifier.fillMaxWidth().padding(start = 20.dp, end = 16.dp, top = 20.dp, bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(
                Strings.orderModeTitle, color = colors.ink, fontSize = 22.sp, fontWeight = FontWeight.SemiBold,
                modifier = Modifier.weight(1f).semantics { heading() },
            )
            val pill = RoundedCornerShape(18.dp)
            Box(
                Modifier
                    .heightIn(min = 48.dp)
                    .clip(pill)
                    .clickable(role = Role.Button, onClick = onDone)
                    .semantics { contentDescription = Strings.orderDoneLabel },
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    Modifier
                        .height(36.dp)
                        .clip(pill)
                        .background(colors.ember)
                        .then(if (colors.isDay) Modifier.border(colors.lineWidth, colors.stroke, pill) else Modifier)
                        .padding(horizontal = 16.dp),
                    contentAlignment = Alignment.Center,
                ) { Text(Strings.orderDone, color = colors.onEmber, fontSize = 16.sp, fontWeight = FontWeight.SemiBold) }
            }
        }
        Text(hint, color = colors.inkDim, fontSize = 14.sp, lineHeight = 20.sp)
    }
}

/**
 * 순서 편집 행(iOS `OrderRow` 와 같은 결): 카드 안에 이름 17/600 + 보조 13(맨 앞 = 「맨 위 고정」 · 꺼진 자리 = 「불이 꺼진 자리 · 운영자가 닫음」) +
 * 「맨 위로 고정」(맨 앞·꺼진 자리는 비활성) + ▲▼(끝에서는 비활성, 웹 한데 ▲▼). 불 세기·미리보기·안 읽음은 숨긴다. 눌러도 방은 열리지 않는다.
 */
@Composable
private fun OrderRow(r: RoomUi, isFirst: Boolean, canUp: Boolean, canDown: Boolean, onUp: () -> Unit, onDown: () -> Unit, onTop: () -> Unit) {
    val colors = LocalHandeColors.current
    val day = colors.isDay
    val halted = r.halted != null
    val closedDay = halted && day
    val shape = RoundedCornerShape(16.dp)
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 5.dp)
            .alpha(if (halted && !day) 0.6f else 1f)
            .clip(shape)
            .background(colors.surface)
            .then(if (closedDay) Modifier.dashedBorder(1.5.dp, colors.ash, shape) else Modifier.border(colors.lineWidth, colors.stroke, shape))
            .padding(start = 14.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                roomTitle(r.room), color = if (closedDay) colors.ash else colors.ink, fontSize = 17.sp, lineHeight = 22.sp,
                fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            val note = when {
                halted -> if (r.halted == "room_closed") Strings.roomClosedPreview else "${Strings.halted} · ${r.halted}"
                isFirst -> Strings.orderPinnedNote
                else -> null
            }
            if (note != null) {
                Spacer(Modifier.height(2.dp))
                Text(note, color = colors.inkDim, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        TextButton(onClick = onTop, enabled = !isFirst && !halted) {
            Text(Strings.orderPinTop, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = if (!isFirst && !halted) colors.ember else colors.inkDim.copy(alpha = 0.5f))
        }
        Column {
            OrderStepButton("▲", Strings.orderUp(r.room), canUp, onUp)
            OrderStepButton("▼", Strings.orderDown(r.room), canDown, onDown)
        }
    }
}

/** ▲/▼ 한 칸(48×32 — 두 개 겹쳐 64, 끌기가 어려운 조부모용). 끝에서는 비활성(흐린 글자). */
@Composable
private fun OrderStepButton(symbol: String, label: String, enabled: Boolean, onClick: () -> Unit) {
    val colors = LocalHandeColors.current
    Box(
        Modifier
            .size(width = 48.dp, height = 32.dp)
            .clip(RoundedCornerShape(8.dp))
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Text(symbol, color = if (enabled) colors.ember else colors.inkDim.copy(alpha = 0.35f), fontSize = 15.sp, fontWeight = FontWeight.Bold)
    }
}

/**
 * 방 행 카드(리디자인 4차 1a · #954 ⑤ 목록 관제판): 왼쪽 표지(누구 방인지만 — `RoomMark`) · 이름 · 좌석 점 · 미리보기 · 오른쪽 상태 열 한 칸(`RoomStatusCell`).
 * 「오늘의 불 세기」는 목록 행에서 뺐다(1e). 「불지기」 배지는 목록에 넣지 않는다(오너 2026-10-31 iOS #613 · 웹 #540). 에이전트는 좌석 점의 파란 점으로 보인다.
 * 꺼진 자리 = 60% 흐림 + 점선 표지 + 「불이 꺼진 자리 · 운영자가 닫음」(`room_closed` 일 때만 — 다른 정지 사유는 토큰을 그대로 적는다).
 * 낮불(2차-B): 흐림(투명도) 금지 → 점선 1.5 회색 #8A8178 테두리 + 회색 글자 · 안 읽음은 주황 점 대신 먹 알약 「새 글」 + 이름 800(작은 점은 e-ink 잔상에 묻힌다).
 * 테마 리디자인 2단계: 밤 · 볕은 카드가 아니라 평평한 줄(면 · 선 없음), 낮불만 흰 카드 + 선.
 */
@Composable
private fun RoomRow(r: RoomUi, highlighted: Boolean = false, onOpen: () -> Unit) {
    val colors = LocalHandeColors.current
    val day = colors.isDay
    val halted = r.halted != null
    val closedDay = halted && day
    val shape = RoundedCornerShape(16.dp)
    // 낮불 꺼진 자리 글자 = 보조 먹 #3A322B(1d #954 ⑦ — 재 #8A8178 은 종이 위 대비 부족). 구별은 점선 테두리 · 점선 표지 · 상태 알약이 한다.
    val textColor = if (closedDay) colors.inkDim else colors.ink
    // #870 · #1009(§9.4): 방의 가장 최근 질문이 아직 열려 있는가 — 마지막 글이 아니어도 답할 때까지 남는다(웹과 같은 판정).
    // 저장된 글에서 계산하고 저장하지 않는다. 글 목록이 바뀔 때만 다시 센다(재구성마다 이력을 훑지 않게) — 한 번 훑어 둘 다 얻는다.
    // #1039(§10.6): 열린 질문이 여럿일 수 있다 — 미리보기는 **가장 오래된** 것(묻힌 것이 먼저 보이게), 알약은 「답변 필요 N」(N ≥ 2).
    val turns = remember(r.messages) { AgentChoicesMulti.openTurns(r.messages) }
    val turn = turns.firstOrNull()?.turn
    val answer = (turn as? AgentChoices.Turn.Choice)?.answer
    // §7.1(#954): 열린 카드가 없을 때만 「직접 답변」을 본다(웹 `roomAnswerNeeded ?? roomAskNeeded` 와 같은 순서). §10.6: 그 순서는 글 순서(가장 오래된 것)로 바뀐다.
    val ask = (turn as? AgentChoices.Turn.Ask)?.ask
    // #954 4번(#1058, 규격 §7.2): 열린 허락 요청도 「답변 필요」 — 가장 오래된 차례가 허락 요청이면 「허락 요청 #n · 내용」.
    val approval = turn as? AgentChoices.Turn.Approval
    val slot = RoomListSlot.kind(halted = halted, joined = r.joined, working = r.working, answer = answer, ask = ask, approval = approval)
    // 4차 1a(#954 ⑤): 오른쪽 상태 열 한 칸 — 상태 알약 > 답변 필요 > 작업 중 > 새 글 > 대기 중(> 시각: Android 화면 모델에는 시각이 없다).
    val status = RoomBoard.statusKind(slot, r.unread)
    // 왼쪽 표지 종류(웹 app.js `kind`): 명단이 화면 모델에 없어 좌석 점처럼 보관된 글의 보낸 이로 가늠한다.
    // #1024: 글 목록(`r.messages`)은 최근 창뿐이라, 보관된 글 전체의 보낸 이(`r.senders`)를 쓴다.
    val kind = remember(r.senders) { RoomBoard.roomKind(r.senders) }
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 5.dp)
            .alpha(if (halted && !day) 0.6f else 1f)
            .clip(shape)
            // 테마 리디자인 2단계(웹 HANDE-DESIGN-SYSTEM 5차-5 목록 행): 밤 · 볕은 평평한 줄(면 · 선 없음), 낮불은 흰 카드 + 선(e-ink) 그대로.
            // 열린 방(두 칸 화면) · 키보드 표시 행은 아래 포커스 색 표시를 그대로 쓴다.
            .then(if (day) Modifier.background(colors.surface) else Modifier)
            // #833 키보드 PageUp/PageDown 으로 표시한 행(열지 않음). 2dp 포커스 테두리만으로는 안 보였다 — 낮불은 포커스 색(#1A1510)이
            // 평소 테두리(stroke #1A1510 · 1.5dp)와 같아 0.5dp 차이뿐, 밤은 크림 실선 하나. 그래서 면 + 3dp 테두리 + 왼쪽 6dp 띠로 표시한다.
            // 낮불은 투명도 금지(2차-B) → 불투명 표시 행 면 #EFE9DC(HandeKit DayTickedRow) · 밤은 크림 14% 면.
            .then(
                if (highlighted) {
                    Modifier
                        .background(if (day) DayTickedRow else colors.focus.copy(alpha = 0.14f))
                        .drawBehind { drawRect(colors.focus, size = size.copy(width = 6.dp.toPx())) }
                        .border(3.dp, colors.focus, shape)
                } else if (closedDay) {
                    Modifier.dashedBorder(1.5.dp, colors.ash, shape)
                } else if (day) {
                    Modifier.border(colors.lineWidth, colors.stroke, shape)
                } else {
                    Modifier
                },
            )
            .clickable(onClick = onOpen)
            .padding(horizontal = 14.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        RoomMark(kind, roomTitle(r.room), out = halted)
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            // 자리 점은 이름 옆에(오너 2026-10-31, iOS `CampfireCard` 와 같다): 맨 아래 줄을 점만 차지하지 않게. 이름이 길면 이름이 줄고 점은 그대로.
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    roomTitle(r.room), color = textColor, fontSize = 17.sp, lineHeight = 22.sp,
                    fontWeight = if (day && r.unread) FontWeight.ExtraBold else FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                SeatDots(r.senders)
            }
            Spacer(Modifier.height(3.dp))
            // 미리보기 자리: 꺼진 자리·참여 전 > 답변 필요(#870) > status 줄의 내용(4차 1a: `Bash: ls` · `PR #963 CI` — 상태는 상태 열이 말한다) > 마지막 글.
            val lastText = r.messages.lastOrNull()?.text?.let { ReplyQuote.visibleText(it) } ?: ""
            val preview = when (slot) {
                RoomListSlot.Kind.HALTED -> if (r.halted == "room_closed") Strings.roomClosedPreview else "${Strings.halted} · ${r.halted}"
                RoomListSlot.Kind.NOT_JOINED -> Strings.notJoined
                RoomListSlot.Kind.ANSWER -> when {
                    approval != null -> Strings.approvalNeededPreview(approval.number, approval.label)
                    answer != null -> Strings.answerNeededPreview(answer)
                    else -> Strings.askNeededPreview(ask.orEmpty())
                }
                RoomListSlot.Kind.WORKING, RoomListSlot.Kind.WAITING -> RoomListSlot.detail(r.working).ifEmpty { lastText }
                RoomListSlot.Kind.PREVIEW -> lastText
            }
            // 내용이 있는 status 줄만 에이전트 색으로(내용이 없으면 원래 미리보기 그대로 — 웹 `.preview.working`).
            val workingShown = (slot == RoomListSlot.Kind.WORKING || slot == RoomListSlot.Kind.WAITING) && RoomListSlot.detail(r.working).isNotEmpty()
            val answerShown = slot == RoomListSlot.Kind.ANSWER
            Text(
                preview, fontSize = 15.sp, lineHeight = 20.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                color = when {
                    answerShown -> colors.ink
                    workingShown -> colors.agentText
                    else -> colors.inkDim // 낮불 꺼진 자리도 보조 먹(1d #954 ⑦)
                },
                fontWeight = if (workingShown || answerShown) FontWeight.SemiBold else FontWeight.Normal,
                modifier = if (answerShown) {
                    Modifier.semantics {
                        contentDescription = when {
                            approval != null -> Strings.approvalNeededA11y(approval.number, approval.label)
                            answer != null -> Strings.answerNeededA11y(answer)
                            else -> Strings.askNeededA11y(ask.orEmpty())
                        }
                    }
                } else Modifier,
            )
        }
        RoomStatusCell(status, halted = r.halted, unread = r.unread, answerCount = turns.size)
    }
}

/**
 * 행 왼쪽 표지(4차 1a · #954 ⑤, 웹 `roomMark`): 40 원 안 이름 첫 글자 — 에이전트 1:1 방 파랑 ● · 사람 방 크림 ● · 서비스 봇 방 둥근 네모.
 * 꺼진 자리는 점선 + 빈 면 + 흐린 글자. 글자는 장식이라 보조기기에는 종류(「에이전트 방」·「대화방」·「알림 봇 방」)만 읽힌다.
 */
@Composable
private fun RoomMark(kind: RoomBoard.RoomKind, name: String, out: Boolean) {
    val colors = LocalHandeColors.current
    val shape: Shape = if (kind == RoomBoard.RoomKind.SERVICE) RoundedCornerShape(10.dp) else CircleShape
    val fill = when {
        out -> Color.Transparent
        colors.isDay -> colors.surface
        kind == RoomBoard.RoomKind.AGENT -> colors.agent.copy(alpha = 0.18f)
        kind == RoomBoard.RoomKind.SERVICE -> colors.surface
        else -> colors.person.copy(alpha = 0.16f)
    }
    val line = when {
        out -> colors.ash
        kind == RoomBoard.RoomKind.AGENT -> colors.agent
        kind == RoomBoard.RoomKind.SERVICE -> colors.stroke
        else -> colors.person
    }
    val glyph = when {
        out -> colors.inkDim
        kind == RoomBoard.RoomKind.AGENT -> colors.agentText
        kind == RoomBoard.RoomKind.SERVICE -> colors.inkDim
        else -> colors.ink
    }
    val label = Strings.roomKindLabel(kind)
    Box(
        Modifier
            .size(40.dp)
            .clip(shape)
            .background(fill)
            .then(if (out) Modifier.dashedBorder(1.5.dp, line, shape) else Modifier.border(1.5.dp, line, shape))
            .clearAndSetSemantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Text(RoomBoard.roomInitial(name), color = glyph, fontSize = 16.sp, lineHeight = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false)
    }
}

/**
 * 행 오른쪽 상태 열 한 칸(4차 1a · #954 ⑤, 웹 `roomStatusCell`): 상태 알약(정지·닫힘·초대 대기) · 「답변 필요」 불 채움 알약(「내 차례」 표지와 같은 모양) ·
 * 새 글(밤 주황 점 / 낮불 먹 알약 「새 글」) · 작업 중(파랑 ● + 글자) · 대기 중(파랑 ○ + 글자). 시각은 Android 화면 모델에 없어 그 밖에는 비운다.
 */
@Composable
private fun RoomStatusCell(
    status: RoomBoard.Status, halted: String?, unread: Boolean,
    /** #1039(§10.6): 열린 질문 수 — 2 이상이면 알약이 「답변 필요 N」. */
    answerCount: Int = 1,
) {
    val colors = LocalHandeColors.current
    when (status) {
        RoomBoard.Status.STATE -> {
            Spacer(Modifier.width(8.dp))
            if (halted != null) {
                StatePill(if (halted == "room_closed") Strings.roomStateClosed else Strings.roomStateHalted, line = colors.ash, text = colors.inkDim)
            } else {
                StatePill(Strings.roomStatePending, line = colors.warn, text = colors.ink)
            }
        }
        RoomBoard.Status.ANSWER -> {
            Spacer(Modifier.width(8.dp))
            // 안 읽음이 상태 열에 안 보일 때(답변 필요가 앞섬)도 보조기기에는 알린다(웹 visually-hidden unreadLabel).
            val pill = Strings.answerNeededCount(answerCount)
            val label = if (unread) "$pill, ${Strings.unread}" else pill
            Box(Modifier.clearAndSetSemantics { contentDescription = label }) {
                // 낮불 1d(#954 ⑦): 먹 채움 알약(주황은 보내기·답 쓰기 버튼에만) · 밤 · 볕은 불 채움(볕은 진한 선 1dp — 웹 `--turn-line`).
                if (colors.isDay) ListPill(pill, fill = colors.ink, text = colors.bgTop)
                else ListPill(pill, fill = colors.ember, text = colors.onEmber, line = if (colors.isLight) colors.primaryLine else null, lineWidth = 1.dp)
            }
        }
        RoomBoard.Status.UNREAD -> {
            // 안 읽음(#571 후속): 밤 = 주황 점 하나 + 빛남(개수 없음 — 글자는 접근성 문구로만) · 낮불 = 먹 **선** 알약 「새 글」
            // (1d #954 ⑦: 먹 채움은 「답변 필요」가 쓰므로 새 글은 선으로 바꿨다). 같은 사람의 다른 기기(PC 웹·iPhone)에서 읽으면 다음 poll 에 꺼진다.
            Spacer(Modifier.width(8.dp))
            if (colors.isDay) {
                ListPill(Strings.newPostPill, fill = colors.surface, text = colors.ink, line = colors.stroke)
            } else {
                Box(
                    Modifier
                        .size(10.dp)
                        .drawBehind { drawCircle(colors.ember.copy(alpha = 0.35f), radius = size.minDimension * 0.9f) }
                        .clip(CircleShape)
                        .background(colors.ember)
                        .semantics { contentDescription = Strings.unread },
                )
            }
        }
        RoomBoard.Status.WORKING, RoomBoard.Status.WAITING -> {
            Spacer(Modifier.width(8.dp))
            val waiting = status == RoomBoard.Status.WAITING
            // 낮불 1d(#954 ⑦): 파랑 **점선** 알약 안에 ●/○ + 글자(색 대신 모양 — 먹 채움 「답변 필요」·먹 선 「새 글」과 구별) · 밤은 알약 없이 점 + 글자.
            val pill = RoundedCornerShape(10.dp)
            Row(
                if (colors.isDay) {
                    Modifier.heightIn(min = 20.dp).clip(pill).background(colors.surface).dashedBorder(1.5.dp, colors.agent, pill).padding(horizontal = 7.dp, vertical = 1.dp)
                } else Modifier,
                horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    Modifier
                        .size(8.dp)
                        .clip(CircleShape)
                        .then(if (waiting) Modifier.border(1.5.dp, colors.agent, CircleShape) else Modifier.background(colors.agent)),
                )
                Text(
                    if (waiting) Strings.roomWaiting else Strings.roomWorking, color = colors.agentText, fontSize = 12.sp, lineHeight = 16.sp,
                    fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false,
                )
            }
        }
        RoomBoard.Status.TIME -> Unit
    }
}

/** 상태 열의 상태 알약(웹 `.pill.state-*`): 정지·닫힘 = 재 선, 초대 대기 = 주의 선. 면은 불투명(낮불 투명도 금지와 같이). */
@Composable
private fun StatePill(label: String, line: Color, text: Color) {
    val colors = LocalHandeColors.current
    Box(
        Modifier.heightIn(min = 20.dp).clip(CircleShape).background(colors.surface).border(1.dp, line, CircleShape).padding(horizontal = 7.dp, vertical = 1.dp),
        contentAlignment = Alignment.Center,
    ) { Text(label, color = text, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false) }
}

/**
 * 맨 위 「내 차례」 모음(4차 1a · #954 ⑤, 웹 `.turn-rooms`): 차례 표지 + 「답을 기다리는 방」 + 방 이름 칩(개수 없음, 목록 순서 그대로).
 * 칩을 누르면 그 방을 연다. 순서 편집 중에는 그리지 않는다(호출자가 `RoomBoard.turnRooms(…, editing)` 로 비운다).
 */
@Composable
private fun TurnRooms(rooms: List<RoomUi>, current: String?, onOpen: (String) -> Unit) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(14.dp)
    Column(
        Modifier
            .fillMaxWidth()
            .padding(start = 16.dp, end = 16.dp, top = 6.dp, bottom = 2.dp)
            .clip(shape)
            .then(
                // 낮불 1d(#954 ⑦): 에이전트 카드 = 파랑 실선 2(말풍선만 점선).
                if (colors.isDay) Modifier.background(colors.surface).border(2.dp, colors.agent, shape)
                else Modifier.background(colors.agent.copy(alpha = 0.08f)).border(1.5.dp, colors.agent.copy(alpha = 0.45f), shape),
            )
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            Modifier.semantics { contentDescription = Strings.turnTitle },
            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
        ) {
            TurnPill()
            Text(Strings.turnHint, color = colors.inkDim, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (room in rooms) {
                val chip = RoundedCornerShape(16.dp)
                val active = room.room == current
                Box(
                    Modifier
                        .heightIn(min = 36.dp)
                        .clip(chip)
                        .background(if (active && !colors.isDay) colors.ember.copy(alpha = 0.16f) else colors.surface)
                        // 낮불 1d(#954 ⑦): 지금 방 칩 = 먹 선 2.5(주황 없이 굵기로), 그 밖 먹 선 1.5.
                        .border(
                            if (colors.isDay) (if (active) 2.5.dp else colors.lineWidth) else (if (active) 1.5.dp else 1.dp),
                            if (active && !colors.isDay) colors.ember else colors.stroke, chip,
                        )
                        .clickable(role = Role.Button) { onOpen(room.room) }
                        .padding(horizontal = 12.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(roomTitle(room.room), color = colors.ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false)
                }
            }
        }
    }
}

/**
 * 좌석 점(이름 옆): 글을 쓴 사람(actor 단위 — 같은 사람의 여러 기기는 한 점, 최대 5) 크림 ● 뒤에 에이전트(노드 단위) 파랑 ● — 합쳐 최대 6.
 * Android 는 명단(roster)을 받지 않으므로 보관된 글의 보낸 이로 가늠한다. 아무도 없으면 그리지 않는다.
 */
@Composable
private fun SeatDots(senders: List<String>) {
    val people = LinkedHashSet<String>()
    val agents = LinkedHashSet<String>()
    for (sender in senders) {
        if (AgentActors.isAgentDevice(sender)) agents += AgentActors.agentNode(sender) else people += AgentActors.actorOf(sender)
    }
    val personCount = minOf(people.size, 5)
    val agentCount = minOf(agents.size, 6 - personCount)
    if (personCount + agentCount == 0) return
    Row(Modifier.padding(start = 8.dp), horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
        repeat(personCount) { SeatDot(agent = false) }
        repeat(agentCount) { SeatDot(agent = true) }
    }
}

/**
 * 대화방(한데 디자인 1차): 말풍선(`MessageRow`) · 맨 아래 활동 줄(`ActivityRow`, 4차 1a) · 알약 입력창 + 주황 보내기 원(`Composer`).
 * 꺼진 자리(2차-A §A6): 제목 아래 「불이 꺼진 자리」, 지난 말풍선 60%, 입력창 자리를 안내 상자(`HaltedBox`)로 교체 — 「덮어 두기」(보관)는 Android 에 없어 두지 않는다.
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
    /** #837: 「전송 안 됨」 말풍선의 「다시 보내기」(보내는 글 id). */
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
    // #366 C · #338 C 단계 — 첨부: 말풍선을 누르면 열고(이미지·PDF 는 화면 안 뷰어 — PDF 는 #698 C3, 그 밖은 다른 앱으로), 작성창 📎 로 파일을 골라 보낸다.
    // 연 바이트는 화면 상태에만 있고 이력에는 저장하지 않는다(FILE-V2 §4-2). 한 번에 하나만 연다.
    val attachScope = rememberCoroutineScope()
    val attachContext = LocalContext.current
    var opening by remember(room.room) { mutableStateOf<Long?>(null) }
    var viewing by remember(room.room) { mutableStateOf<AttachmentFiles.Opened?>(null) }
    /** #960: 보고 있는 사진의 seq(좌우 넘기기의 기준)와, 넘겨서 연 사진의 미리 디코드한 비트맵(처음 연 사진은 null — 뷰어가 디코드한다). */
    var viewingSeq by remember(room.room) { mutableStateOf<Long?>(null) }
    var viewingBitmap by remember(room.room) { mutableStateOf<androidx.compose.ui.graphics.ImageBitmap?>(null) }
    var paging by remember(room.room) { mutableStateOf(false) }
    /** 보고 있는 사진의 다음(first)·이전(second) 쪽에 넘길 사진 후보가 있는지 — 없는 쪽은 끝(뷰어가 고무줄로 끌리다 튕겨 돌려놓는다). 계산 전엔 있다고 본다. */
    var photoNeighbors by remember(room.room, viewingSeq) { mutableStateOf(true to true) }
    var pdfViewing by remember(room.room) { mutableStateOf<AttachmentFiles.Opened?>(null) }
    val toast: (String) -> Unit = { text -> android.widget.Toast.makeText(attachContext, text, android.widget.Toast.LENGTH_SHORT).show() }
    val openAttachment: ((MessageUi) -> Unit)? = onOpenAttachment?.let { open ->
        { m: MessageUi ->
            if (opening == null) {
                opening = m.seq
                attachScope.launch {
                    val result = open(m.seq)
                    opening = null
                    when (result) {
                        is AttachmentFiles.Opened -> when {
                            result.kind == "image" -> { viewing = result; viewingSeq = m.seq; viewingBitmap = null }
                            // 받은 바이트로 PDF 라고 판별한 것만 앱 안에서(평문이 다른 앱으로 가지 않게). 다른 앱은 뷰어 메뉴로만.
                            PdfPages.opensInApp(result.mime) -> pdfViewing = result
                            else -> AttachmentIo.openWith(attachContext, result, Strings.attachmentOpenWith)
                        }
                        is AttachmentFiles.OpenFailed -> toast(result.message)
                    }
                }
            }
        }
    }
    // #960 사진 보기 좌우 넘기기(오너 2026-12-05): 같은 방 첨부 중 `step` 방향으로 가까운 것부터. 이력의 미리보기 판정이 사진 후보가 아닌 것
    // (PDF 힌트·큰 파일)은 받지 않고 건너뛰고, 받은 것도 사진으로 디코드될 때만 바꾼다 — 디코드 실패로 다른 앱이 열리지 않게(처음 열 때의 규칙).
    // 실제로 받는 것은 한 번 밀 때 최대 `PHOTO_PAGE_OPENS` 개. 끝이면 그대로. 넘기는 동안 더 민 것은 무시한다.
    // 결과는 `done(넘겼는지)` 로 뷰어에 알린다 — 못 넘겼으면 뷰어가 사진을 튕겨 제자리로(오너 2026-12-05 2차). 넘기지 않을 때도 꼭 한 번 부른다.
    val photoSeqs = remember(room.messages) { room.messages.filter { it.attachment && !it.undecryptable }.map { it.seq } }
    LaunchedEffect(viewingSeq, photoSeqs) {
        val from = viewingSeq ?: return@LaunchedEffect
        // 사진 후보만 센다(넘기기와 같은 미리보기 판정). 가까운 것부터 보므로 보통 첫 것에서 끝난다.
        suspend fun has(step: Int) = PhotoSwipePage.candidates(photoSeqs, from, step)
            .any { seq -> onAttachmentPreview == null || onAttachmentPreview(seq)?.candidate == true }
        photoNeighbors = has(1) to has(-1)
    }
    val pagePhoto: ((Int, (Boolean) -> Unit) -> Unit)? = onOpenAttachment?.let { open ->
        { step: Int, done: (Boolean) -> Unit ->
            val from = viewingSeq
            if (paging || from == null) {
                done(false)
            } else {
                paging = true
                val seqs = photoSeqs
                attachScope.launch {
                    var moved = false
                    try {
                        var opens = 0
                        for (seq in PhotoSwipePage.candidates(seqs, from, step)) {
                            if (opens >= PHOTO_PAGE_OPENS) break
                            if (onAttachmentPreview != null && onAttachmentPreview(seq)?.candidate != true) continue
                            opens++
                            val result = open(seq)
                            if (result !is AttachmentFiles.Opened || result.kind != "image") continue
                            val bitmap = withContext(Dispatchers.Default) { AttachmentIo.decodeImage(result.bytes) } ?: continue
                            if (viewingSeq != from) break   // 그사이 닫았거나 다른 사진을 열었다
                            viewing = result
                            viewingBitmap = bitmap
                            viewingSeq = seq
                            moved = true
                            break
                        }
                    } finally {
                        paging = false
                        done(moved)
                    }
                }
            }
        }
    }
    // #947 「사진 찍기」: 시스템 카메라 앱(TakePicture) → cache `camera/` 임시 파일 → 고른 파일과 같은 읽기·크기 검사 → 보내고 지운다.
    // 카메라 앱에 가 있는 사이 프로세스가 죽을 수 있어 임시 파일 URI 는 저장 상태에 둔다. CAMERA 권한은 선언하지 않는다(시스템 카메라 앱이 찍는다).
    var cameraUri by rememberSaveable { mutableStateOf<String?>(null) }
    val takePhoto = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { taken ->
        val target = cameraUri?.let(Uri::parse)
        cameraUri = null
        val send = onSendAttachment
        if (target != null) {
            attachScope.launch {
                if (taken && send != null) {
                    when (val picked = withContext(Dispatchers.IO) { AttachmentIo.readPicked(attachContext, target) }) {
                        is AttachmentIo.Picked.Ok -> send(picked.bytes, picked.name)
                        AttachmentIo.Picked.Empty, AttachmentIo.Picked.Unreadable -> toast(Strings.cameraUnreadable)
                        AttachmentIo.Picked.TooLarge -> toast(Strings.attachmentTooLarge)
                    }
                }
                withContext(Dispatchers.IO) { AttachmentIo.deleteCameraFile(attachContext, target) }
            }
        }
    }
    val hasCamera = remember { attachContext.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY) }
    val openCamera: () -> Unit = {
        val target = AttachmentIo.newCameraUri(attachContext)
        cameraUri = target.toString()
        try {
            takePhoto.launch(target)
        } catch (e: ActivityNotFoundException) {
            cameraUri = null
            AttachmentIo.deleteCameraFile(attachContext, target)
            toast(Strings.cameraNoApp)
        }
    }
    val pickFile = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val send = onSendAttachment
        if (uri != null && send != null) {
            attachScope.launch {
                when (val picked = withContext(Dispatchers.IO) { AttachmentIo.readPicked(attachContext, uri) }) {
                    is AttachmentIo.Picked.Ok -> send(picked.bytes, picked.name)
                    AttachmentIo.Picked.Empty -> toast(Strings.attachmentEmpty)
                    AttachmentIo.Picked.TooLarge -> toast(Strings.attachmentTooLarge)
                    AttachmentIo.Picked.Unreadable -> toast(Strings.attachmentUnreadable)
                }
            }
        }
    }
    viewing?.let { v ->
        AttachmentViewer(
            v,
            preDecoded = viewingBitmap,
            onShare = { if (!AttachmentIo.share(attachContext, v, Strings.attachmentShare)) toast(Strings.attachmentNoApp) },
            onOpenWith = { AttachmentIo.openWith(attachContext, v, Strings.attachmentOpenWith) },
            onClose = { viewing = null; viewingSeq = null; viewingBitmap = null },
            onPage = pagePhoto,
            hasNeighbor = { step -> if (step > 0) photoNeighbors.first else photoNeighbors.second },
        )
    }
    pdfViewing?.let { v ->
        PdfViewer(
            v,
            onShare = { if (!AttachmentIo.share(attachContext, v, Strings.attachmentShare)) toast(Strings.attachmentNoApp) },
            onOpenWith = { AttachmentIo.openWith(attachContext, v, Strings.attachmentOpenWith) },
            onClose = { pdfViewing = null },
        )
    }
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
    // 최신 글이 밀려나면 다시 바닥으로. 손가락·↑ 키로 올려서 멈추면 끈다.
    LaunchedEffect(room.room, listState) {
        val follow = BottomFollow()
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
        attachScope.launch {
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
        if (index >= 0) attachScope.launch { listState.reveal(index) }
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
                is HardwareKeys.PixelScroll.By -> attachScope.launch { listState.animateScrollBy(t.pixels) }
                // 이미 바닥이면 제자리(예전에는 마지막 말풍선의 위로 올라가 ↓ 를 누를수록 바닥과 위를 오갔다).
                HardwareKeys.PixelScroll.Latest -> attachScope.launch { listState.scrollToBottom(animated = true) }
                null -> {}
            }
            return
        }
        // 말풍선(또는 칸 크기를 아직 모름): 한 번에 말풍선 하나 — 고른 말풍선을 칸 맨 위에 맞춘다.
        when (val t = HardwareKeys.scrollTarget(room.messages.map { it.seq }, keyCursor, up)) {
            is HardwareKeys.ScrollTarget.Row -> {
                keyCursor = t.seq
                val index = room.messages.indexOfFirst { it.seq == t.seq }
                if (index >= 0) attachScope.launch { listState.animateScrollToItem(index) }
            }
            HardwareKeys.ScrollTarget.Latest -> {
                keyCursor = null
                attachScope.launch { listState.scrollToBottom(animated = true) }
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
                attachScope.launch { listState.scrollToBottom(animated = true) }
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

    Scaffold(
        containerColor = Color.Transparent, contentColor = MaterialTheme.colorScheme.onBackground,
        topBar = {
            HandeTopBar(
                title = {
                    Column {
                        Text(if (ui.connecting) Strings.connecting else roomTitle(room.room), maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (halted != null) Text(Strings.halted, color = colors.inkDim, fontSize = 12.sp)
                    }
                },
                navigationIcon = { if (showBack) BackButton(onBack) },
            )
        },
        snackbarHost = { NoticeHost(ui.notice, onNoticeShown) },
    ) { pad ->
        Column(Modifier.padding(pad).fillMaxSize().imePadding().onPreInterceptKeyBeforeSoftKeyboard(onRoomKeyBeforeIme).onPreviewKeyEvent(onRoomKeyAfterIme)) {
            // #942 2번 · #813 2단계: 릴레이와 어긋난 방 — 대화 위 주의 띠(웹 방 위 warn 안내와 같은 글). 토스트(`NoticeHost`)가 아니라 어긋난 동안 계속 보인다.
            RoomNotice.of(room.diverged)?.let { text -> HandeBanner(text, warn = true, modifier = Modifier.padding(start = 12.dp, end = 12.dp, top = 8.dp)) }
            // #1024: 방의 글은 최근 것부터 창으로만 읽는다. 맨 위까지 올라갔고 앞에 보관된 글이 더 있으면 한 쪽 더 읽어 온다.
            // 목록 밖에 둔다(목록 항목 번호 = 글 번호 그대로). 읽어 온 뒤 보던 글은 항목 key 로 제자리에 남고, 더는 맨 위가 아니라 이 줄은 사라진다.
            if (onLoadOlder != null && room.hasOlder && settled && !listState.canScrollBackward) {
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    TextButton(onClick = onLoadOlder) { Text(Strings.loadOlder) }
                }
            }
            LazyColumn(
                Modifier.weight(1f).fillMaxWidth().alpha(if (halted != null) 0.6f else 1f).focusRequester(timelineFocus).focusable(),
                state = listState, contentPadding = PaddingValues(12.dp),
            ) {
                itemsIndexed(room.messages, key = { _, m -> "${m.sender}-${m.seq}" }) { i, m ->
                    val card = choiceCards.getOrNull(i)
                    // 4차 1b(#954 ④): 선택 카드가 없는 열린 질문 글(에이전트·알림 봇)의 「직접 답변」 → 「내 차례」 카드(답 쓰기). §10 에서는 여럿일 수 있다.
                    val ask = if (card == null) dockTurns.firstNotNullOfOrNull { (it.turn as? AgentChoices.Turn.Ask)?.takeIf { t -> t.index == i && t.seq == m.seq } } else null
                    // #1039(§10.1 · §10.6): §10 질문의 열린 차례면 카드 머리에 관리번호 `Q<seq>`, 답·「답변 안 함」은 번호 인용(§10.3).
                    val number = m.seq.takeIf { multiTurn(i, m) }
                    val approval = if (card == null && ask == null) approvalStates[i] else null
                    val onAttachment = if (m.attachment) openAttachment?.let { open -> { open(m) } } else null
                    // #698 C2: 사진 첨부는 말풍선에 썸네일(보이는 행만 받아 디코드, 메모리 LRU 만).
                    val thumb = if (m.attachment && onAttachmentPreview != null && onOpenAttachment != null) {
                        ThumbSource("${room.room}/${m.seq}", preview = { onAttachmentPreview(m.seq) }, open = { onOpenAttachment(m.seq) })
                    } else null
                    val stamp = stamps.getOrNull(i)
                    val time = if (stamp?.showTime == true) m.receivedAtMs?.let { Strings.messageTime(it, zone) } else null
                    // #1128: 날짜 구분선은 그날 첫 글 항목 안 위쪽에 — 따로 항목을 두면 항목 번호가 글 번호와 어긋난다(도크 · 알림 이동).
                    Column(Modifier.fillMaxWidth()) {
                    stamp?.day?.let { day -> DayDivider(Strings.dayLabel(day, LocalDate.now(zone))) }
                    // #833 선택 모드: 키로 고른 말풍선 행에 점선 테두리(자리를 차지하지 않게 바깥에 그린다).
                    Box(Modifier.keySelectionOutline(selectingByKey && keyCursor == m.seq, colors.focus)) {
                    // #880: 말풍선을 왼쪽으로 밀면 답장(선택지 카드는 밀리지 않는다).
                    val row: @Composable () -> Unit = {
                        SwipeToReply(enabled = hasComposer, onReply = { startReply(m) }) {
                            MessageRow(
                                m, previews, sites, opening = opening == m.seq, onAttachment = onAttachment, thumb = thumb,
                                onReplyQuote = onReplyQuote,
                                onReply = if (hasComposer) ({ startReply(m) }) else null,
                                onSelectCopy = { text -> selectCopyText = text },
                                hideAsk = ask != null,
                                time = time,
                            ) { id -> onAlertRef(i, id) }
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
                items(room.outgoing, key = { "out:${it.id}" }) { o -> OutgoingRow(o, onRetrySend = if (live) onRetrySend else null) }
                // 4차 1a(#954 ⑥): status-v1(#560) 말풍선 대신 맨 아래 활동 줄 — 보낸이마다 한 줄, 키가 보낸이라 제자리에서 글만 바뀐다.
                // 입력 중(typing)은 Android 에 데이터가 없어 status 줄만 온다. 대화 글(itemsIndexed(room.messages))이 늘 맨 앞 — 도크·알림 이동의 항목 번호.
                itemsIndexed(activityLines, key = { _, l -> l.key }) { i, l -> ActivityRow(l, first = i == 0) }
            }
            // 4차 1b(#954 ④): 입력창 위 「내 차례」 도크 — 열린 카드·직접 답변 글이 화면 밖일 때만. 꺼진 자리에는 차례가 없다(`dockTurns` 가 빈다).
            // #1039(§10.6): 화면 밖 차례가 여럿이면 줄을 쌓는다(오래된 것 먼저) — 줄마다 「질문으로 가기」.
            if (dockRows.isNotEmpty()) TurnDock(dockRows, onJump = jumpToTurn)
            if (halted != null) {
                HaltedBox(halted)
            } else if (!room.joined) {
                Text(Strings.notJoined, Modifier.padding(12.dp), color = colors.inkDim)
            } else {
                replying?.let { target -> ReplyBanner(target, onCancel = { replying = null }) }
                Composer(
                    currentComposer(), onValue = setComposer, onSend = sendDraft,
                    onAttach = if (onSendAttachment != null && live) ({ pickFile.launch(arrayOf("*/*")) }) else null,
                    onTakePhoto = if (onSendAttachment != null && live && hasCamera) openCamera else null,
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

/**
 * 꺼진 자리 안내 상자(입력창 자리): 장작 28 + 「운영자가 이 자리를 닫았어요」 16/600 + 1줄(`room_closed`).
 * 다른 정지 사유는 「이 기기의 대화가 멈췄어요」 + 사유 토큰 모노(정직하게 적는다) + 운영자 안내 1줄.
 */
@Composable
private fun HaltedBox(reason: String) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(16.dp)
    val closed = reason == "room_closed"
    Row(
        Modifier
            .fillMaxWidth()
            .padding(start = 16.dp, end = 16.dp, bottom = 16.dp, top = 4.dp)
            .clip(shape)
            .background(if (colors.isLight) colors.surface else Color.White.copy(alpha = 0.05f))
            .border(colors.lineWidth, colors.stroke, shape)
            .padding(16.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.Top,
    ) {
        LogIcon(size = 28.dp)
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(if (closed) Strings.roomClosedTitle else Strings.haltedDeviceTitle, color = colors.ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            if (closed) {
                Text(Strings.roomClosedBody, color = colors.inkDim, fontSize = 14.sp, lineHeight = 21.sp)
            } else {
                Text(reason, color = colors.inkDim, fontSize = 13.sp, fontFamily = FontFamily.Monospace)
                Text(Strings.haltedDeviceHint, color = colors.inkDim, fontSize = 14.sp, lineHeight = 21.sp)
            }
        }
    }
}

/**
 * 입력창(M3 `OutlinedTextField` 56dp · 반경 14 — 테마 리디자인 2차 Android 화면, 면+선) + 보내기(44dp 주황 원 「↑」, 비면 35%).
 * 화면에서 큰 주황 면은 내 말풍선과 이 버튼뿐. `enabled` 가 거짓이면(#766 B 세션 확인 전) 글은 쓸 수 있고 보내기만 꺼진다.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Composer(
    value: TextFieldValue, onValue: (TextFieldValue) -> Unit, onSend: () -> Unit, onAttach: (() -> Unit)? = null, enabled: Boolean = true,
    /** #947: 있으면 첨부 버튼이 메뉴(「사진 찍기」 · 「사진·파일 보내기」)를 연다. 없으면(카메라 없음) 지금처럼 바로 선택기. */
    onTakePhoto: (() -> Unit)? = null,
    /** #833: 포커스(작성창 모드)·포커스 요청을 대화방이 쥔다. */
    fieldModifier: Modifier = Modifier,
) {
    val colors = LocalHandeColors.current
    val canSend = enabled && value.text.isNotBlank()
    Row(Modifier.padding(horizontal = 12.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Bottom) {
        // #366 C: 첨부 보내기(시스템 파일 선택) — 면+선 44dp 원(주황 면은 보내기 버튼만).
        // #947: 카메라가 있으면 누를 때 메뉴(「사진 찍기」 · 「사진·파일 보내기」) — iOS 「+」 메뉴와 같은 결.
        if (onAttach != null) {
            var attachMenu by remember { mutableStateOf(false) }
            Box(Modifier.padding(bottom = 6.dp)) {
                Box(
                    Modifier
                        .size(44.dp)
                        .clip(CircleShape)
                        .background(colors.surface)
                        .border(colors.lineWidth, colors.stroke, CircleShape)
                        .clickable(role = Role.Button, onClick = { if (onTakePhoto != null) attachMenu = true else onAttach() })
                        .semantics { contentDescription = Strings.attachButton },
                    contentAlignment = Alignment.Center,
                ) { Icon(HandeIcons.add(colors.ink), contentDescription = null, Modifier.size(20.dp), tint = Color.Unspecified) }
                if (onTakePhoto != null) {
                    DropdownMenu(expanded = attachMenu, onDismissRequest = { attachMenu = false }) {
                        DropdownMenuItem(text = { Text(Strings.takePhoto) }, onClick = { attachMenu = false; onTakePhoto() })
                        DropdownMenuItem(text = { Text(Strings.attachPickFile) }, onClick = { attachMenu = false; onAttach() })
                    }
                }
            }
        }
        OutlinedTextField(
            value, onValue, Modifier.weight(1f).then(fieldModifier),
            placeholder = { Text(Strings.composerPlaceholder) }, maxLines = 4,
            shape = RoundedCornerShape(14.dp),
            colors = OutlinedTextFieldDefaults.colors(
                focusedBorderColor = colors.focus, unfocusedBorderColor = colors.stroke,
                focusedContainerColor = colors.surface, unfocusedContainerColor = colors.surface,
                cursorColor = colors.ember, focusedTextColor = colors.ink, unfocusedTextColor = colors.ink,
                focusedPlaceholderColor = colors.inkDim, unfocusedPlaceholderColor = colors.inkDim,
            ),
        )
        Box(
            Modifier
                .padding(bottom = 6.dp)
                .size(44.dp)
                .clip(CircleShape)
                .background(if (canSend) colors.ember else colors.ember.copy(alpha = 0.35f))
                .clickable(enabled = canSend, role = Role.Button, onClick = onSend)
                .semantics { contentDescription = Strings.sendButton },
            contentAlignment = Alignment.Center,
        ) { Icon(HandeIcons.send(colors.onEmber), contentDescription = null, Modifier.size(20.dp), tint = Color.Unspecified) }
    }
}

/**
 * #880 답할 글: 보낸 이 이름 · 릴레이 seq(없으면 null) · 원문(인용 요약은 보낼 때 `ReplyQuote.compose` 가 만든다).
 * #1039(§10.3): [askQuestion] = §10 직접 답변 질문의 「답 쓰기」 — 보낼 때 요약을 `[직접 답변] <질문>` 으로 싣는다(`AgentChoicesMulti.composeQuoted`). null = 보통 답장.
 */
private data class ReplyTarget(val name: String, val seq: Long?, val original: String, val askQuestion: String? = null) {
    /** 보낼 본문: 앞에 `> 이름 #seq: 요약` + 빈 줄. 직접 답변 「답 쓰기」면 요약이 `[직접 답변] 질문`(공유 벡터 `quoteCompose`). */
    fun body(reply: String): String {
        val ask = askQuestion
        return if (ask != null && seq != null) {
            AgentChoicesMulti.composeQuoted(name, seq, AgentChoicesMulti.QuotedQuestion.Ask(ask), reply)
        } else {
            ReplyQuote.compose(name, seq, original, reply)
        }
    }
}

/**
 * #880 말풍선 「밀어서 답장」(판정 `SwipeReply` — iOS 와 같은 수치): 왼쪽으로 밀면 말풍선이 손가락을 따라가고 오른쪽 끝에 답장 표시가 드러난다.
 * 문턱을 넘으면 진동 한 번, 그 상태로 손을 떼면 [onReply]. 세로·오른쪽·비스듬한 끌기는 건드리지 않아 타임라인 스크롤이 그대로 받는다.
 * 답장 끌기로 정해진 뒤에만 포인터를 먹는다(그 전의 누르기·링크는 종전 그대로). 놓으면 애니메이션 없이 제자리(전자잉크).
 * 말풍선 안에서 옆으로 스크롤되는 블록(#887 넘치는 코드 블록·표) 위에서 시작한 가로 끌기는 그 블록의 스크롤이다 — 답장은 말풍선의 다른 자리를 밀면 된다.
 */
@Composable
private fun SwipeToReply(enabled: Boolean, onReply: () -> Unit, content: @Composable () -> Unit) {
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
            Text(
                "↩", Modifier.align(Alignment.CenterEnd).padding(end = 12.dp),
                color = if (armed) colors.ember else colors.inkDim, fontSize = 20.sp, fontWeight = if (armed) FontWeight.Bold else FontWeight.Normal,
            )
        }
    }
}

/** #880 작성창 위 「OO에게 답장 · 원문 요약 ✕」 띠(iOS `replyBanner`). ✕ 는 답장만 취소한다(쓰던 글은 그대로). */
@Composable
private fun ReplyBanner(target: ReplyTarget, onCancel: () -> Unit) {
    val colors = LocalHandeColors.current
    val snippet = remember(target.original) { ReplyQuote.snippet(target.original) }
    Row(
        Modifier.fillMaxWidth().padding(start = 18.dp, end = 10.dp, top = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Text("↩", color = colors.ember, fontSize = 15.sp)
        Column(Modifier.weight(1f)) {
            Text(Strings.replyingTo(target.name), color = colors.ink, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(snippet, color = colors.inkDim, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Box(
            Modifier
                .size(40.dp)
                .clip(CircleShape)
                .clickable(role = Role.Button, onClick = onCancel)
                .semantics { contentDescription = Strings.replyCancel },
            contentAlignment = Alignment.Center,
        ) { Text("✕", color = colors.inkDim, fontSize = 16.sp) }
    }
}

/** #880 답장 글의 인용 상자(iOS `ReplyQuoteBox`): 왼쪽 세로줄 + 이름 + 원문 요약(3줄). 번호(seq)가 있으면 눌러서 원래 글로. */
@Composable
private fun ReplyQuoteBox(parsed: ReplyQuote.Parsed, tint: Color, onOpen: (() -> Unit)?) {
    Row(
        Modifier
            .height(IntrinsicSize.Min)
            .then(if (onOpen != null) Modifier.clickable(role = Role.Button, onClickLabel = Strings.replyQuoteOpenHint, onClick = onOpen) else Modifier),
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Box(Modifier.width(3.dp).fillMaxHeight().clip(RoundedCornerShape(1.5.dp)).background(tint))
        Column {
            parsed.name?.let { Text(it, color = tint, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis) }
            Text(parsed.snippet, color = tint, fontSize = 13.sp, lineHeight = 18.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
        }
    }
}

/**
 * 말풍선: 남 = 면+선(꼬리 왼쪽 아래 6) · 나 = 불(꼬리 오른쪽 아래 6) · 에이전트 = 파랑 fill 10% + stroke 35%(낮불: 흰 면 + 파랑 점선 1.5).
 * 보낸 이 라벨 = 좌석 점 + 이름(에이전트는 「공명 · 불지기」 파랑). 너비는 82% 까지(에이전트의 서식 글은 88%). 첨부는 본문의 자리 표시 글 그대로(C 단계).
 */
@Composable
private fun MessageRow(
    m: MessageUi,
    previews: LinkPreviews? = null,
    sites: PreviewSites.Registry = PreviewSites.FALLBACK,
    opening: Boolean = false,
    onAttachment: (() -> Unit)? = null,
    thumb: ThumbSource? = null,
    /** #880 인용 상자를 누르면 그 seq 글로. */
    onReplyQuote: ((Long) -> Unit)? = null,
    /** 꾹 누르기 메뉴 「답장」(보낼 수 있는 방에서만 — null 이면 항목 없음). */
    onReply: (() -> Unit)? = null,
    /** 꾹 누르기 메뉴 「선택해서 복사」 — 그 글을 「선택해서 복사」 창으로. */
    onSelectCopy: ((String) -> Unit)? = null,
    /** 4차 1b(#954 ④): 이 글의 직접 답변 카드가 열려 있다 — 서식 본문의 「직접 답변」 줄은 카드로 옮긴다(복사 글은 그대로). */
    hideAsk: Boolean = false,
    /** #1128: 이 글에 보일 시각(「오후 3:05」, 묶음의 마지막 글에만 — `TimelineStamps`). null 이면 없다. 말풍선 옆 아래, 보고서 카드는 머리. */
    time: String? = null,
    // 마지막 자리 유지: 호출부가 끝 람다 `{ id -> … }` 로 넘긴다.
    onAlertRef: ((String) -> Unit)? = null,
) {
    val colors = LocalHandeColors.current
    val haptic = LocalHapticFeedback.current
    // 꾹 누르기 메뉴(iOS `MessageCopyMenu` 와 같은 항목): 복사할 글이 없으면(첨부·복호화 실패·빈 글) 메뉴를 붙이지 않는다.
    val copyText = remember(m) { MessageCopy.text(m) }
    var menuOpen by remember(m.seq) { mutableStateOf(false) }
    val agent = !m.mine && AgentActors.isAgentDevice(m.sender)
    // 플릿 알림도 보고서 카드(오너 2026-12-07, ALERT-REFS-V1 §3 · 웹 `ui.js fleetReport` — 머리의 「복사」·「공유」로 노드 방에 넘긴다):
    // 노드 알림(`[노드] #번호` 머리)은 길이와 상관없이, 릴레이 글은 긴 것(다이제스트)만. 회신 확인 · 재통지와 다른 서비스 봇(카드 · 번개장터 · 인스타)은 말풍선 그대로.
    // 판정은 원문(m.text)으로 — 본문은 서비스 봇 평문 그대로(허용 링크 · `#번호` 이동)라 마크다운으로 풀지 않고, 인용 상자(#880)로도 나누지 않는다.
    val fleetReport = remember(m) {
        !m.attachment && !m.undecryptable && AlertRefs.isFleetDevice(m.sender) && (AlertRefs.isNodeAlert(m.text) || AgentMarkdown.isReport(m.text))
    }
    // #880 답장 글(iOS 와 같이 사람 말풍선만 — 내 글 포함): 인용 상자 + 내 글. 링크·참조·미리보기는 내 글에서만 찾는다.
    val reply = remember(m.text, agent, m.attachment, fleetReport) { if (!agent && !m.attachment && !fleetReport) ReplyQuote.parse(m.text) else null }
    // #887 3단계: 에이전트 답 끝의 스킬 줄(`📘 a · b`)은 본문에서 떼어 말풍선 아래 칩으로 그린다(웹·iOS 와 같은 규칙 — `AgentSkills.split`).
    // 규칙에 안 맞으면 글 그대로(칩 없음). 선택지 카드·답장 인용·복사는 원문(m.text) 기준 그대로다.
    val skillSplit = remember(m.text, agent, m.attachment) { if (agent && !m.attachment) AgentSkills.split(m.text) else null }
    val shown = reply?.text ?: skillSplit?.body ?: m.text
    // #887 1단계: 에이전트 글이 서식 글(제목·목록·코드·굵게 …)이면 블록으로 그린다. 판정·나누기는 글마다 한 번(`remember`) — 서식이 없거나
    // 상한(`AgentMarkdown.MAX_SOURCE`)을 넘는 글, 사람 글, 첨부 자리 글은 null 이라 아래 평문 경로 그대로다. 선택지 카드·복사는 원문(m.text) 기준 그대로.
    val markdown = remember(shown, agent, m.attachment) { if (agent && !m.attachment) AgentMarkdown.blocksIfMarkdown(shown) else null }
    // 4차-3 결정 1(#954, 방향안 1c): 에이전트의 긴 답(제목·표·코드 또는 12줄 초과)은 말풍선 대신 보고서 카드. 사람·서비스 봇 글은 말풍선 그대로
    // (`agent` 는 에이전트 기기만 — 서비스 봇은 아니다). 판정은 스킬 줄을 뗀 글(`shown`)로. 상한을 넘는 글은 블록 없이 평문(링크만) 카드.
    val report = remember(shown, agent, m.attachment) { agent && !m.attachment && AgentMarkdown.isReport(shown) }
    val reportBlocks = remember(shown, report, markdown) {
        if (!report || shown.length > AgentMarkdown.MAX_SOURCE) null else markdown ?: AgentMarkdown.parseBlocks(shown)
    }
    // 4차 1b(#954 ④, 웹 `.bubble.turn-ask-open .md-ask`): 직접 답변 카드가 열린 동안 본문의 「직접 답변」 블록은 빼고 그린다(복사·답장 인용은 원문 그대로).
    // 본문이 그 줄뿐이면(웹 `askOnly`) 말풍선을 그리지 않는다 — 보낸 이 줄과 카드만 남는다.
    val askHidden = hideAsk && agent && markdown != null
    val bodyBlocks = remember(markdown, askHidden) { if (askHidden) markdown?.filterNot { it is AgentMarkdown.Block.Ask } else markdown }
    val shownReportBlocks = remember(reportBlocks, askHidden) { if (askHidden) reportBlocks?.filterNot { it is AgentMarkdown.Block.Ask } else reportBlocks }
    // 카드 머리의 「복사」·「공유」 글: 플릿 알림은 끝의 ok/hold 선택지 블록을 뗀다(`AlertRefs.shareText` — 그 답은 플릿 알림 방에서만 뜻이 있다).
    // 선택 카드는 지금처럼 카드 아래에 그대로 보인다. 에이전트 보고서는 종전대로 스킬 줄을 뗀 본문.
    val reportText = remember(shown, m.text, fleetReport) { if (fleetReport) AlertRefs.shareText(m.text) else shown }
    val askOnly = askHidden && bodyBlocks.isNullOrEmpty()
    // 접은 보고서는 글마다 기억한다(웹 `collapsedReports` 와 같은 뜻 — 대화 목록 행(글 키)의 저장 상태라 스크롤로 나갔다 와도 접힌 채로.
    // 설정·messages.db 에는 저장하지 않는다).
    var reportCollapsed by rememberSaveable(m.seq) { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().padding(vertical = 3.dp), horizontalAlignment = if (m.mine) Alignment.End else Alignment.Start) {
        if (!m.mine) {
            // #1077: 사람은 릴레이 닉네임 → 기본 표 → actor. v1.1: 봇은 주인이 정한 이름(주인 표에 있을 때만) → 고정 이름.
            val name = AgentActors.displayName(m.sender, LocalNicknames.current, LocalNicknameOwners.current)
            Row(Modifier.padding(start = 4.dp, bottom = 3.dp), verticalAlignment = Alignment.CenterVertically) {
                SeatDot(agent, 7.dp)
                Spacer(Modifier.width(4.dp))
                Text(if (agent) "$name · ${Strings.agentBadge}" else name, style = MaterialTheme.typography.bodySmall, color = if (agent) colors.agentText else colors.inkDim)
            }
        }
        val shape = if (m.mine) RoundedCornerShape(18.dp, 18.dp, 6.dp, 18.dp) else RoundedCornerShape(18.dp, 18.dp, 18.dp, 6.dp)
        val fill = when {
            m.mine -> Modifier.background(colors.ember)
            // 낮불 1d(#954 ⑦): 에이전트 말풍선 = 파랑 점선 1.5 · 보고서 카드 = 파랑 실선 2.
            agent && colors.isDay && report -> Modifier.background(colors.surface).border(2.dp, colors.agent, shape)
            agent && colors.isDay -> Modifier.background(colors.surface).dashedBorder(1.5.dp, colors.agent, shape)
            agent -> Modifier.background(colors.agent.copy(alpha = 0.10f)).border(1.dp, colors.agent.copy(alpha = 0.35f), shape)
            else -> Modifier.background(colors.surface).border(colors.lineWidth, colors.stroke, shape)
        }
        // 에이전트 · 사람(내 글 포함) 말풍선은 http·https 주소면 어떤 호스트든 링크(`TextLinks.agentLinks` — 에이전트 오너 2026-11-16,
        // 사람 #1033 오너 2026-12-11 「가족끼리 쓰는 채팅」). 서비스 봇(카드 · 번개장터 알림은 문자 · 모르는 판매자 글을 옮긴다)만
        // 허용 호스트(사이트 목록 hosts 합집합, 폴백 = x.com 계열 — #683 · #690 v2)의 https 주소. 웹·iOS 와 같은 규칙.
        // 미리보기 카드는 이와 상관없이 사이트 목록 안에서만 고른다.
        // 말풍선 글은 remember 로 캐시된다 — 그 안 클릭은 늘 최신 콜백(최신 목록·index)을 부르게.
        val latestOnAlertRef by rememberUpdatedState(onAlertRef)
        val body = remember(shown, m.text, agent, sites, opening, onAttachment != null, markdown != null) {
            // 서식 글은 `AgentMarkdownBody` 가 블록마다 따로 그린다 — 평문용 글은 만들지 않는다.
            if (markdown != null) AnnotatedString("")
            // #366 C: 첨부 말풍선 = 자리 표시 + 「눌러서 열기」/「여는 중…」 한 줄(링크·참조는 찾지 않는다).
            else if (m.attachment) AnnotatedString(if (onAttachment == null) m.text else m.text + "\n" + (if (opening) Strings.attachmentOpening else Strings.attachmentTapHint))
            else buildAnnotatedString {
                append(shown)
                val found = if (AgentActors.isServiceDevice(m.sender)) sites.links(shown) else TextLinks.agentLinks(shown)
                for (link in found) {
                    addLink(LinkAnnotation.Url(link.url, TextLinkStyles(SpanStyle(textDecoration = TextDecoration.Underline))), link.start, link.end)
                }
                // alert-refs-v1: 플릿 알림 봇 글의 참조 `#번호` → 원래 알림으로 이동(허용 링크와 겹치면 링크가 이긴다).
                if (onAlertRef != null && AlertRefs.isFleetDevice(m.sender)) {
                    for (ref in AlertRefs.parse(shown).refs) {
                        if (found.any { it.start < ref.end && ref.start < it.end }) continue
                        addLink(
                            LinkAnnotation.Clickable("alert:${ref.id}", TextLinkStyles(SpanStyle(textDecoration = TextDecoration.Underline))) { latestOnAlertRef?.invoke(ref.id) },
                            ref.start, ref.end,
                        )
                    }
                }
            }
        }
        // 서식 글 말풍선은 조금 더 넓게(웹 `.bubble:has(.body.md)` 의 88% 와 같은 값) — 표·코드 블록이 한 열이라도 더 보이게.
        // 너비 상한·정렬은 바깥 줄(`bubbleSlot`)이 쥔다 — 메뉴가 말풍선 자리(빈 여백 말고)에 붙고, 꾹 누르기도 말풍선 위에서만 받게.
        // 보고서 카드는 대화 칸 전체 폭(웹 `.bubble.report { width: 100% }`).
        // #1128: 사진 썸네일 행도 전체 폭(iOS 사진 행 `Spacer(minLength: 0)`) — 썸네일 자리(최대 260dp)가 옆 시각 때문에 줄지 않게.
        val bubbleSlot = Modifier
            .fillMaxWidth(if (report || fleetReport || thumb != null) 1f else if (markdown != null) 0.88f else 0.82f)
            .wrapContentWidth(if (m.mine) Alignment.End else Alignment.Start)
        // #1128: 말풍선 옆 아래 시각(iOS `bubbleRow` — 내 글은 왼쪽, 남의 글은 오른쪽). 보고서 · 플릿 알림 카드는 전체 폭이라 머리에 둔다.
        val sideTime = time.takeUnless { report || fleetReport }
        val longPress = if (copyText != null) {
            Modifier.messageLongPress(Strings.messageMenuHint) {
                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                menuOpen = true
            }
        } else Modifier
        val bubbleModifier = Modifier
            .clip(shape)
            .then(fill)
            .then(longPress)
            .then(if (onAttachment != null) Modifier.clickable(enabled = !opening, role = Role.Button, onClick = onAttachment) else Modifier)
            .padding(horizontal = 14.dp, vertical = 11.dp)
        val textColor = if (m.mine) colors.onEmber else colors.ink
        val bubble: @Composable () -> Unit = {
            Box {
                if (report || fleetReport) {
                    // 플릿 알림 카드: 블록이 없어(`shownReportBlocks` = null) 본문은 평문 `body`(허용 링크 · `#번호` 이동) 그대로, 면·선도 서비스 봇 말풍선의 것.
                    // 접힌 한 줄은 글의 첫 줄(웹 `reportText.split('\n', 1)[0]`).
                    AgentReportCard(
                        text = reportText, blocks = shownReportBlocks, plain = body,
                        collapsed = reportCollapsed, onToggle = { reportCollapsed = !reportCollapsed },
                        modifier = Modifier.fillMaxWidth().then(bubbleModifier), textColor = textColor,
                        summarySource = if (fleetReport) reportText.substringBefore('\n') else reportText,
                        time = time,
                    )
                } else if (markdown != null) {
                    AgentMarkdownBody(bodyBlocks ?: markdown, bubbleModifier, textColor)
                } else if (reply == null) {
                    Text(body, bubbleModifier, color = textColor, style = MaterialTheme.typography.bodyLarge)
                } else {
                    Column(bubbleModifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        val openQuote: (() -> Unit)? = reply.seq?.let { seq -> onReplyQuote?.let { jump -> { jump(seq) } } }
                        ReplyQuoteBox(reply, tint = if (m.mine) colors.onEmber.copy(alpha = 0.8f) else colors.inkDim, onOpen = openQuote)
                        Text(body, color = textColor, style = MaterialTheme.typography.bodyLarge)
                    }
                }
                if (copyText != null) {
                    MessageMenu(
                        menuOpen, onDismiss = { menuOpen = false }, text = copyText, onReply = onReply,
                        onSelectCopy = { text -> onSelectCopy?.invoke(text) },
                    )
                }
            }
        }
        // #698 C2: 사진으로 판별된 첨부는 자리 표시 글 대신 썸네일(누르면 같은 뷰어). 사진이 아니거나 받지 못하면 글 그대로.
        // #1128: 시각은 말풍선 바로 옆(아래 맞춤) — 말풍선은 남은 너비 안에서만 넓어져 긴 글에서도 시각이 밀려나지 않는다.
        if (!askOnly) {
            Row(bubbleSlot, verticalAlignment = Alignment.Bottom) {
                if (sideTime != null && m.mine) BubbleTime(sideTime, Modifier.padding(end = 6.dp))
                Box(Modifier.weight(1f, fill = false)) {
                    if (thumb != null) AttachmentThumbnail(thumb, shape, opening, onAttachment, fallback = bubble) else bubble()
                }
                if (sideTime != null && !m.mine) BubbleTime(sideTime, Modifier.padding(start = 6.dp))
            }
        }
        // #887 3단계: 답이 쓴 스킬 — 말풍선 아래 칩 줄(서식 글 말풍선과 같은 최대 너비 안에서 여러 줄로 넘어간다).
        // 접은 보고서는 스킬 칩도 숨긴다(웹 `.bubble.report.collapsed .skill-chips`).
        val skills = skillSplit?.skills.orEmpty()
        if (skills.isNotEmpty() && !(report && reportCollapsed)) AgentSkillChips(skills, Modifier.padding(start = 4.dp, top = 6.dp).fillMaxWidth(0.88f))
        // #683 2단계 · #690 v2: 사람 말풍선(내 글 포함, 첨부 자리 글 제외)의 카드 대상(v2 = preview 사이트의 첫 링크, 폴백 = 첫 x.com 글 링크)
        // → 릴레이 미리보기 카드. 없거나 실패면 아무것도 그리지 않는다. 접은 플릿 알림 카드는 미리보기도 숨긴다(웹 `.bubble.fleet-report.collapsed .link-preview`).
        if (!agent && !m.attachment && previews != null && !(fleetReport && reportCollapsed)) {
            val target = remember(shown, sites) { sites.target(shown) }
            if (target != null) LinkPreviewCard(target, previews, siteName = remember(target, sites) { sites.siteOf(target)?.name.orEmpty() })
        }
    }
}

/** #1128 말풍선 옆 시각(iOS `timeLabel` — caption2 · 보조 글자색 · 줄바꿈 없음). */
@Composable
private fun BubbleTime(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier, color = LocalHandeColors.current.inkDim, style = MaterialTheme.typography.labelSmall, maxLines = 1, softWrap = false)
}

/** #1128 날짜 구분선(iOS `DayDivider`): 양쪽 선 + 가운데 날짜(작은 굵은 보조 글자). 접근성에서는 머리글로 읽는다. */
@Composable
private fun DayDivider(text: String) {
    val colors = LocalHandeColors.current
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp).semantics(mergeDescendants = true) { heading() }, verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f).height(colors.lineWidth).background(colors.stroke))
        Text(
            text, Modifier.padding(horizontal = 10.dp), color = colors.inkDim,
            style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.SemiBold, maxLines = 1,
        )
        Box(Modifier.weight(1f).height(colors.lineWidth).background(colors.stroke))
    }
}

/**
 * 보내는 글 말풍선(#837, iOS 보내는 글 줄과 같은 말): 내 말풍선 모양 그대로 「보내는 중…」(밤 75% — 낮불은 불투명), 실패하면 면+주의 선 +
 * 「전송 안 됨」과 「다시 보내기」. 첨부의 진행 표시는 이 이슈 밖이다.
 */
@Composable
private fun OutgoingRow(o: OutgoingUi, onRetrySend: ((Long) -> Unit)?) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(18.dp, 18.dp, 6.dp, 18.dp)
    Column(Modifier.fillMaxWidth().padding(vertical = 3.dp), horizontalAlignment = Alignment.End) {
        val fill = if (o.failed) Modifier.background(colors.surface).border(1.5.dp, colors.warn, shape)
        else Modifier.background(colors.ember.copy(alpha = if (colors.isDay) 1f else 0.75f))
        Text(
            o.text,
            Modifier
                .fillMaxWidth(0.82f)
                .wrapContentWidth(Alignment.End)
                .clip(shape)
                .then(fill)
                .padding(horizontal = 14.dp, vertical = 11.dp),
            color = if (o.failed) colors.ink else colors.onEmber,
            style = MaterialTheme.typography.bodyLarge,
        )
        Row(Modifier.padding(end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(
                if (o.failed) Strings.outgoingFailed else Strings.outgoingSending,
                style = MaterialTheme.typography.bodySmall,
                color = if (o.failed) colors.warnText else colors.inkDim,
            )
            if (o.failed && onRetrySend != null) {
                TextButton(onClick = { onRetrySend(o.id) }) { Text(Strings.outgoingRetry, color = colors.warnText) }
            }
        }
    }
}

/**
 * 말풍선 사진 썸네일(#698 C2): 이 행이 그려질 때만(LazyColumn 의 보이는 항목) 이력에서 시도 여부·w/h 힌트를 읽고, 사진일 만하면 바이트를
 * 얻어 긴 변 360dp × density 로 디코드한다(`AttachmentThumbs` — 메모리 LRU 만, 디스크 없음). 힌트가 있으면 받기 전에 자리를 최종 크기로
 * 잡는다(#647). 사진이 아니거나 그릴 수 없거나 받지 못하면 [fallback](자리 표시 말풍선). 누르면 [onClick] — 기존 전체 화면 뷰어.
 */
@Composable
private fun AttachmentThumbnail(thumb: ThumbSource, shape: Shape, opening: Boolean, onClick: (() -> Unit)?, fallback: @Composable () -> Unit) {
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
    Box(
        Modifier
            .size(dims.first.dp, dims.second.dp)
            .clip(shape)
            .background(colors.surface)
            .border(colors.lineWidth, colors.stroke, shape)
            .then(if (onClick != null) Modifier.clickable(enabled = !opening, role = Role.Button, onClick = onClick) else Modifier)
            .semantics { contentDescription = Strings.attachmentPhoto },
        contentAlignment = Alignment.Center,
    ) {
        if (image != null) Image(image, contentDescription = null, Modifier.fillMaxSize().alpha(if (opening) 0.6f else 1f), contentScale = ContentScale.Fit)
    }
}

/** #960: 사진 보기에서 한 번 밀 때 실제로 받아 볼 첨부 수 상한 — 열 수 없는 사진이 이어져도 받기를 끝없이 하지 않는다. */
private const val PHOTO_PAGE_OPENS = 5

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
private fun AttachmentViewer(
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
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxSize().background(Color.Black)) {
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
 * 커서를 옮기고 Shift+방향키로 블록을 잡을 수 있다(글은 바뀌지 않는다) — Ctrl+C = 잡은 블록 복사(「복사했어요」) · 「전체 복사」 = 글 전체 복사 후 닫기 ·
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
        val shape = RoundedCornerShape(28.dp)
        Column(
            Modifier.fillMaxWidth().clip(shape).background(MaterialTheme.colorScheme.surfaceContainerHigh).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(Strings.messageSelectCopy, color = colors.ink, fontSize = 20.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.semantics { heading() })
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
                    focusedBorderColor = colors.focus, unfocusedBorderColor = colors.stroke,
                    focusedContainerColor = colors.surface, unfocusedContainerColor = colors.surface,
                    cursorColor = colors.ember, focusedTextColor = colors.ink, unfocusedTextColor = colors.ink,
                ),
            )
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                TextButton(onClick = onClose) { Text(Strings.close) }
                TextButton(onClick = { clipboard.setText(AnnotatedString(text)); copied(); onClose() }) { Text(Strings.messageCopyAll) }
            }
        }
    }
}

/**
 * 링크 미리보기 카드(#683 2단계 · #690 v2): 작은 사이트 이름(응답 `site`, 비면 사이트 목록의 이름) · 제목 1줄 · 본문 최대 4줄 · 이미지(있으면, 최대 높이 200dp, 비율 유지).
 * 화면에 보일 때(`LaunchedEffect` — LazyColumn 은 보이는 항목만 그린다) 한 번 묻고, 결과는 `LinkPreviews` 메모리 캐시. 카드 탭 = 말풍선의 원래 링크 열기.
 * 면+선 카드(남 말풍선과 같은 면) — 내 말풍선 아래에서도 같은 모양(주황 면은 말풍선·보내기 버튼만).
 */
@Composable
private fun LinkPreviewCard(link: String, previews: LinkPreviews, siteName: String = "") {
    val colors = LocalHandeColors.current
    val uriHandler = LocalUriHandler.current
    var card by remember(link) { mutableStateOf(previews.cachedCard(link)) }
    LaunchedEffect(link) { if (card == null) card = previews.card(link) }
    val c = card ?: return
    val imagePath = c.image
    var image by remember(imagePath) { mutableStateOf(imagePath?.let { previews.cachedImage(it) }) }
    LaunchedEffect(imagePath) { if (imagePath != null && image == null) image = previews.image(imagePath) }
    val shape = RoundedCornerShape(14.dp)
    Column(
        Modifier
            .fillMaxWidth(0.82f)
            .padding(top = 6.dp)
            .clip(shape)
            .background(colors.surface)
            .border(colors.lineWidth, colors.stroke, shape)
            .clickable(role = Role.Button, onClickLabel = Strings.linkPreviewOpen) { runCatching { uriHandler.openUri(link) } },
    ) {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            val site = c.site.ifEmpty { siteName }
            if (site.isNotEmpty()) {
                Text(site, color = colors.inkDim, style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (c.title.isNotEmpty()) {
                Text(c.title, color = colors.ink, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (c.description.isNotEmpty()) {
                Text(c.description, color = colors.inkDim, style = MaterialTheme.typography.bodySmall, maxLines = 4, overflow = TextOverflow.Ellipsis)
            }
        }
        image?.let { bitmap ->
            Image(
                bitmap = bitmap,
                contentDescription = null,
                modifier = Modifier.fillMaxWidth().heightIn(max = 200.dp),
                contentScale = ContentScale.Fit,
            )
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
 * 고름 = 에이전트 파랑 20%) → 불 버튼 하나(48 · 반경 16): 「고른 뒤 보내기」(비활성) → 「N번 보내기」 → 「보내는 중…」. 카드 반경 20 · 선 1.5
 * (에이전트 파랑 45% + 면 8%, 알림 봇은 중립 선). 답하면 차례 표지 없이 한 줄로 접히고, 내 다른 기기에서 답했으면 「다른 기기에서 보냄」.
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
    // 접힌 한 줄: 답했으면 「✓ N번 선택 — 라벨」(에이전트 글자색), 「답변 안 함」으로 닫았으면 「— 답변 안 함」(보조 글자색 — 웹 `.choices-dismissed`).
    val folded: Pair<String, Color>? = when (val state = card.state) {
        AgentChoices.State.Open -> null
        is AgentChoices.State.Answered -> Strings.choiceAnswered(state.numbers, state.numbers.map { choices.labelOf(it) }) to colors.agentText
        AgentChoices.State.Dismissed -> Strings.choiceDismissed to colors.inkDim
    }
    if (folded != null) {
        Column(Modifier.fillMaxWidth(0.82f).padding(start = 4.dp, top = 4.dp, bottom = 2.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(folded.first, color = folded.second, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (elsewhere) Text(Strings.choiceElsewhere, color = colors.inkDim, style = MaterialTheme.typography.bodySmall)
        }
        return
    }
    val mode = choices.mode
    val one = mode == AgentChoices.Mode.ONE
    val active = enabled
    val service = AgentActors.isServiceDevice(m.sender)
    val name = AgentActors.displayName(m.sender, LocalNicknames.current, LocalNicknameOwners.current)
    val group = RoundedCornerShape(14.dp)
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
                .border(colors.lineWidth, colors.stroke, group)
                .alpha(if (active) 1f else 0.6f)
                .then(if (one) Modifier.selectableGroup() else Modifier),
        ) {
            choices.items.forEachIndexed { rowIndex, item ->
                val on = item.number in picked
                val recommended = item.number in choices.recommendedNumbers // 권장 번호 모두(§1.7 — 접두 `(권장)` 여럿)
                if (rowIndex > 0) HorizontalDivider(thickness = colors.lineWidth, color = colors.stroke)
                Row(
                    Modifier
                        .fillMaxWidth()
                        .heightIn(min = 50.dp)
                        // 고른 줄 = 불투명 `agentPick`(v2 `--agent-pick`: 밤 #233657 · 낮불 #EFE8DB · 볕 #D9E7F8 — 낮불 반투명 금지, 1d #954 ⑦) + 체크.
                        .background(if (on) colors.agentPick else Color.Transparent)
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
                    // 체크 20: 하나만 = 원, 여러 개 = 둥근 네모 6(방향안 1b). 낮불은 먹(1d #954 ⑦ — 주황은 보내기 버튼에만).
                    val mark = if (colors.isDay) colors.ink else colors.ember
                    val onMark = if (colors.isDay) colors.bgTop else colors.onEmber
                    if (one) {
                        Box(
                            Modifier
                                .size(20.dp)
                                .clip(CircleShape)
                                .border(1.5.dp, if (on) mark else colors.inkDim, CircleShape),
                            contentAlignment = Alignment.Center,
                        ) { if (on) Box(Modifier.size(10.dp).clip(CircleShape).background(mark)) }
                    } else {
                        Box(
                            Modifier
                                .size(20.dp)
                                .clip(RoundedCornerShape(6.dp))
                                .then(if (on) Modifier.background(mark) else Modifier.border(1.5.dp, colors.inkDim, RoundedCornerShape(6.dp))),
                            contentAlignment = Alignment.Center,
                        ) { if (on) Text("✓", color = onMark, fontSize = fixedSp(12.dp), fontWeight = FontWeight.Bold) } // 고정 20dp 상자 안의 표시 — 글자 크기 설정을 따라 커지지 않게
                    }
                    Text("${item.number}", color = colors.agentText, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyLarge)
                    // 라벨은 최대 6줄(규격 §3 — Android 만 6줄, 오너 2026-11-25): 폭이 좁고 글자를 키운 기기(674dp · 배율 1.3)에서는 한 줄이 20자 안팎이라
                    // 3줄이면 승인 대상(PR 번호·head)이 든 긴 선택지의 뒤가 잘린다. 보내는 글은 라벨 전체 그대로다.
                    Text(item.label, Modifier.weight(1f), color = colors.ink, style = MaterialTheme.typography.bodyLarge, maxLines = CHOICE_LABEL_MAX_LINES, overflow = TextOverflow.Ellipsis)
                    if (recommended) {
                        // 낮불: 반투명 불 면 대신 먹 선 알약(1d #954 ⑦).
                        if (colors.isDay) ListPill(Strings.choiceRecommended, fill = colors.surface, text = colors.ink, line = colors.stroke)
                        else Pill(Strings.choiceRecommended, colors.ink, colors.ember.copy(alpha = 0.22f))
                    }
                }
            }
        }
        // 주 버튼(불 하나): 고르기 전 「고른 뒤 보내기」(비활성) → 「1, 3번 보내기」 → 보내는 동안 「보내는 중…」(카드 전체 잠김).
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
 * 「내 차례」 카드 틀(4차 1b): 반경 20. 에이전트 = 테마 리디자인 2단계(웹 `.turn-card`) — 면 `agentSoft` + 실선 `agentLine`,
 * 굵기 `cardLineWidth`(밤 · 볕 1.5 / 낮불 2 — 점선은 말풍선만, 1d #954 ⑦). 알림 전용 서비스 봇은 따뜻한 중립 선(#FFBF78 40%, 낮불 먹) + 면.
 */
private fun Modifier.turnCardFrame(colors: HandeColors, service: Boolean): Modifier {
    val shape = RoundedCornerShape(20.dp)
    val clipped = this.clip(shape)
    return if (service) {
        clipped.background(colors.surface).border(1.5.dp, if (colors.isDay) colors.stroke else colors.stroke.copy(alpha = 0.40f), shape)
    } else {
        clipped.background(colors.agentSoft).border(colors.cardLineWidth, colors.agentLine, shape)
    }
}

/**
 * 「내 차례」 표지(불 알약 — 높이 20 · 반경 10 · 12 굵게, 면 불 · 글자 불 위 글자). 카드 머리와 도크·목록 모음이 같은 모양을 쓴다.
 * 낮불은 먹 채움 + 종이 글자(1d #954 ⑦ — 목록 「답변 필요」와 같은 모양, 주황은 보내기·답 쓰기 버튼에만).
 * 볕은 불 채움에 진한 선(`primaryLine` #C26A12) 1dp — 불 색이 밝은 바탕에서 2:1 이라(웹 `--turn-line`).
 */
@Composable
private fun TurnPill() {
    val colors = LocalHandeColors.current
    if (colors.isDay) ListPill(Strings.choiceTurn, fill = colors.ink, text = colors.bgTop)
    else ListPill(Strings.choiceTurn, fill = colors.ember, text = colors.onEmber, line = if (colors.isLight) colors.primaryLine else null, lineWidth = 1.dp)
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
                kind, Modifier.weight(1f, fill = false), color = colors.ink, fontWeight = FontWeight.SemiBold,
                style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            if (number != null) QuestionNumber(number)
        }
        if (who != null) Text(who, color = colors.inkDim, style = MaterialTheme.typography.bodySmall)
    }
}

/** 「내 차례」 버튼 줄(웹 `.turn-actions`): 주 버튼(남는 폭 — `Modifier.weight(1f)`) + 조용한 둘째 버튼 [답변 안 함](글자 폭). */
@Composable
private fun TurnActions(content: @Composable RowScope.() -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically, content = content)
}

/**
 * 「내 차례」 주 버튼(불 하나): 전체 폭(버튼 줄에서는 남는 폭) · 높이 48 · 알약(테마 리디자인 2차 Android 화면 — M3 버튼 48 알약),
 * 비활성은 불 18% 면 + 비활성 글자. 테두리 = v2 `--primary-line`(낮불 먹 · 볕 진한 불 #C26A12, 밤 없음), 비활성은 비활성 선.
 */
@Composable
private fun TurnAction(text: String, enabled: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val colors = LocalHandeColors.current
    val shape = CircleShape
    Box(
        modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(shape)
            .background(if (enabled) colors.ember else colors.disabledFill)
            .then(if (colors.isLight) Modifier.border(colors.lineWidth, if (enabled) colors.primaryLine else colors.disabledStroke, shape) else Modifier)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(text, color = if (enabled) colors.onEmber else colors.disabledText, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
    }
}

/**
 * 「내 차례」 둘째 버튼 [답변 안 함](#1009, 규격 §9.2 — 웹 `dismissButton` · `.turn-skip`): 주 버튼 옆의 조용한 선 버튼 — 면 없이 선 + 보조 글자,
 * 높이 48 · 알약(불 주황은 주 버튼에만 쓴다). 누르면 `답변 안 함` 한 줄을 내 글로 보내 질문을 닫는다. 카드가 잠기면(보내는 중·참여 전·
 * 꺼진 자리) 주 버튼과 같이 꺼진다. 접근성 라벨은 「답하지 않고 이 질문 닫기」.
 */
@Composable
private fun TurnDismiss(enabled: Boolean, onClick: () -> Unit) = TurnQuiet(Strings.choiceDismiss, Strings.choiceDismissLabel, enabled, onClick)

/** 「내 차례」의 조용한 선 버튼(면 없이 선 + 보조 글자, 높이 48 · 알약 — Android M3 버튼 모양) — [TurnDismiss] 와 허락 카드의 [거절]이 같은 모양을 쓴다. */
@Composable
private fun TurnQuiet(text: String, description: String, enabled: Boolean, onClick: () -> Unit) {
    val colors = LocalHandeColors.current
    val shape = CircleShape
    Box(
        Modifier
            .heightIn(min = 48.dp)
            .clip(shape)
            .border(colors.lineWidth, if (enabled) colors.stroke else colors.disabledStroke, shape)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = description }
            .padding(horizontal = 14.dp, vertical = 10.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text, color = if (enabled) colors.inkDim else colors.disabledText, fontWeight = FontWeight.SemiBold,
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
            question, color = colors.ink, fontWeight = FontWeight.Bold, textDecoration = TextDecoration.Underline,
            style = MaterialTheme.typography.bodyLarge,
        )
        Text(Strings.choiceAskHint, color = colors.inkDim, style = MaterialTheme.typography.bodySmall)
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
    Text(Strings.questionNumber(seq), color = colors.inkDim, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false)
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
            .turnCardFrame(colors, false)
            .padding(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (open) TurnPill()
            Text(
                Strings.approvalTitle(name), Modifier.weight(1f, fill = false).semantics { heading() }, color = colors.ink,
                fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
            Text(Strings.approvalNumber(req.number), color = colors.inkDim, style = MaterialTheme.typography.bodySmall)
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
                    Strings.approvalAllow, enabled = enabled,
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
                color = colors.inkDim, style = MaterialTheme.typography.bodySmall,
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
            withStyle(SpanStyle(color = colors.inkDim, fontWeight = FontWeight.SemiBold)) { append(label) }
            append(" ")
            append(value)
        },
        color = colors.ink, style = MaterialTheme.typography.bodyMedium,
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
            .then(
                // 낮불 1d(#954 ⑦): 카드와 같이 파랑 실선 2.
                if (colors.isDay) Modifier.background(colors.surface).border(2.dp, colors.agent, shape)
                else Modifier.background(colors.agent.copy(alpha = 0.08f)).border(1.5.dp, colors.agent.copy(alpha = 0.45f), shape),
            )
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
                    Text(row.summary, Modifier.weight(1f), color = colors.ink, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (row.stale) StatePill(Strings.turnStale, line = colors.inkDim, text = colors.inkDim)
                    TextButton(onClick = { onJump(row.index) }, colors = ButtonDefaults.textButtonColors(contentColor = colors.agentText)) { Text(Strings.choiceDockJump) }
                }
            }
        }
    }
}

/**
 * 활동 줄 한 줄(리디자인 4차 1a · #954 ⑥, 웹 `activityRow`): 타임라인 맨 아래, 보낸이마다 하나 — 점(에이전트 파랑 · 사람 크림, 대기 중은 빈 점) ·
 * 이름 · 상태(「입력 중」·「생각하는 중」·「작업 중」·「대기 중」) · 내용(고정폭, 한 줄 말줄임). 말풍선 상자 없이 첫 줄 위에만 점선.
 * status-v1(#560) 말풍선을 대신한다 — 키가 보낸이라 제자리에서 글만 바뀌고, 답이 오면 사라진다(저장·안 읽음·새 글 따라가기 밖은 그대로).
 */
@Composable
private fun ActivityRow(line: ActivityLine.Line, first: Boolean) {
    val colors = LocalHandeColors.current
    val waiting = line.kind == ActivityLine.Kind.WAITING
    val rule = if (colors.isDay) colors.agent else colors.agent.copy(alpha = 0.35f)
    Row(
        Modifier
            .fillMaxWidth()
            .then(
                if (first) Modifier.drawBehind {
                    drawLine(
                        rule, start = Offset(0f, 0f), end = Offset(size.width, 0f), strokeWidth = 1.dp.toPx(),
                        pathEffect = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx())),
                    )
                } else Modifier,
            )
            .padding(start = 4.dp, end = 4.dp, top = if (first) 6.dp else 2.dp, bottom = 6.dp)
            .semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(8.dp)
                .clip(CircleShape)
                .then(
                    if (waiting) Modifier.border(1.5.dp, colors.agent, CircleShape)
                    else Modifier.background(if (line.agent) colors.agent else colors.person),
                ),
        )
        Text(line.name, color = colors.ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false)
        val kind = line.kind
        if (kind != null) {
            Text(
                Strings.activityLabel(kind), color = if (line.agent) colors.agentText else colors.inkDim, fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false,
            )
        }
        if (line.detail.isNotEmpty()) {
            Text(
                line.detail, Modifier.weight(1f, fill = false), color = colors.inkDim, fontSize = 12.sp, fontFamily = FontFamily.Monospace,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
