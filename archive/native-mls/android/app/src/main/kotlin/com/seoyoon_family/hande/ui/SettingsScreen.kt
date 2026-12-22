// 설정 화면(#1047 B-2 1단계 — `Screens.kt` 에서 그대로 옮김, 동작 무변경). 앱바·알림 조각은 `ScreenChrome.kt`.
//   「이 기기 지우기」 확인(`WipeConfirmDialog`)·정책 링크 열기(`openPolicy`)는 등록 대기·처음 설정도 같이 써서 `Screens.kt` 에 남는다(`internal`).
// #1077 nickname v1: 맨 위 「이름」 칸 + 「이름 바꾸기」 대화상자(웹 설정 시트 「이름」 · `openNicknameSheet` 와 같은 말·같은 순서).
// #1077 v1.1: 그 아래 「내 에이전트」 칸(내가 주인인 에이전트만 — 릴레이 `owners`) → 같은 대화상자를 에이전트 문구로(웹 `botsSection` · `openBotNickname`).
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.RadioButtonDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.BuildConfig
import com.seoyoon_family.hande.core.HandeThemeMode
import com.seoyoon_family.hande.core.HardwareKeys
import com.seoyoon_family.hande.core.HubUi
import com.seoyoon_family.hande.core.SelfService
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.Chevron
import com.seoyoon_family.hande.ui.theme.DangerButton
import com.seoyoon_family.hande.ui.theme.DetailDisclosure
import com.seoyoon_family.hande.ui.theme.HandeColors
import com.seoyoon_family.hande.ui.theme.HandeIcons
import com.seoyoon_family.hande.ui.theme.HandeOutlinedField
import com.seoyoon_family.hande.ui.theme.HandeSegmented
import com.seoyoon_family.hande.ui.theme.LinkButton
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.SecondaryButton
import com.seoyoon_family.hande.ui.theme.SectionCard
import com.seoyoon_family.hande.ui.theme.SectionHeader
import com.seoyoon_family.hande.ui.theme.SectionRow
import com.seoyoon_family.hande.ui.theme.handeColorsFor
import kotlinx.coroutines.launch

// ---- 설정(2차-A §A5: 순서 = 자주 → 드물게 → 위험) ----

/**
 * 설정 「이름」(#1077): `name` = 지금 보이는 내 이름(`AgentActors.personName` — 릴레이 닉네임 → 기본 표 → actor) ·
 * `custom` = 릴레이에 내 닉네임이 있다(「기본 이름으로」를 보인다) · `supported` = 릴레이가 닉네임을 안다(404 전).
 */
data class MyNameUi(val name: String, val custom: Boolean, val supported: Boolean)

/**
 * 설정 「내 에이전트」(#1077 v1.1) 한 줄 — 내가 주인인 에이전트(릴레이 `owners`, `Nicknames.ownedBots`). `name` = 지금 보이는 이름(`AgentActors.botName`) ·
 * `defaultName` = 고정 이름(대화상자 제목) · `custom` = 주인이 정한 릴레이 닉네임이 있다(「기본 이름으로」를 보인다).
 */
data class BotNameUi(val actor: String, val name: String, val defaultName: String, val custom: Boolean)

/**
 * 설정(#584 Play 출시 → 2차-A 재배치): (#1077 이름 — 가족에게 보이는 이름 + 「바꾸기」) → 서버(이름 · 모노 호스트; 「바꾸기」는 Android 에 서버 변경 동작이 없어 표시만) → 화면(밤/낮불 칩 + 힌트) →
 * 이 기기(기기 이름 + 「복사」 · 「운영자용 정보」 접힘: 지문·로비 키·키 보관·서버) → 기기 관리(「내 기기」, Ready 일 때만) → 위험 구역(「이 기기 지우기」 하나만, 확인 대화상자 →
 * `DeviceHub.wipeDevice`) → 정보(개인정보처리방침 · 데이터 삭제 안내 — `BuildConfig` 링크 · 버전 모노). 계정(로그아웃)·알림은 Android 에 없어 두지 않는다.
 * 계정 = CF Access 신원 + 릴레이 체인의 기기 기록이라 서버 쪽 폐기는 웹 안내로 요청한다(「자세히」에 정직하게 적는다).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    ui: HubUi, onBack: () -> Unit, onWipe: () -> Unit, onNoticeShown: () -> Unit,
    themeMode: HandeThemeMode = HandeThemeMode.NIGHT, onThemeMode: (HandeThemeMode) -> Unit = {},
    relayHost: String? = null, onDevices: (() -> Unit)? = null, onSiblingRescan: ((Boolean) -> Unit)? = null,
    /** #833 「↑/↓ 키 이동」(하드웨어 키보드 대화 읽기). */
    arrowStep: HardwareKeys.ArrowScrollStep = HardwareKeys.ArrowScrollStep.STANDARD, onArrowStep: (HardwareKeys.ArrowScrollStep) -> Unit = {},
    /** #1077 「내 이름」 — 이름(actor)이 없는 기기는 null(칸 없음). */
    myName: MyNameUi? = null,
    /** 「이름 바꾸기」 저장·되돌리기: 실패면 대화상자 안에 보일 문구, 됐으면 null. null 이면(세션 확인 전) 「바꾸기」 없음. */
    onSaveNickname: (suspend (String) -> String?)? = null,
    onResetNickname: (suspend () -> String?)? = null,
    /** #1077 v1.1 「내 에이전트」 — 내가 주인인 에이전트(비면 칸 없음). */
    myBots: List<BotNameUi> = emptyList(),
    /** 봇 이름 저장(봇 actor, 값)·되돌리기(봇 actor): 실패면 대화상자 안에 보일 문구, 됐으면 null. null 이면(세션 확인 전) 「바꾸기」 없음. */
    onSaveBotNickname: (suspend (String, String) -> String?)? = null,
    onResetBotNickname: (suspend (String) -> String?)? = null,
) {
    val colors = LocalHandeColors.current
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    var confirmWipe by rememberSaveable { mutableStateOf(false) }
    var opsOpen by rememberSaveable { mutableStateOf(false) }
    var linkError by remember { mutableStateOf<String?>(null) }
    var toast by remember { mutableStateOf<String?>(null) }
    var editingName by rememberSaveable { mutableStateOf(false) }
    // 「바꾸기」를 누른 봇 actor(#1077 v1.1) — 대화상자가 열려 있는 동안만.
    var editingBot by rememberSaveable { mutableStateOf<String?>(null) }
    Scaffold(
        containerColor = Color.Transparent, contentColor = MaterialTheme.colorScheme.onBackground,
        topBar = { HandeTopBar(title = { Text(Strings.settingsTitle) }, navigationIcon = { BackButton(onBack) }) },
        snackbarHost = { NoticeHost(ui.notice?.text ?: linkError ?: toast) { linkError = null; toast = null; onNoticeShown() } },
    ) { pad ->
        Column(
            Modifier.padding(pad).fillMaxSize().verticalScroll(rememberScrollState()).padding(top = 8.dp, bottom = 40.dp),
            verticalArrangement = Arrangement.spacedBy(22.dp),
        ) {
            // #1077 이름(웹 설정 시트 맨 위): 지금 보이는 내 이름 + 「바꾸기」. 릴레이가 닉네임을 모르면(404) 버튼 대신 안내 한 줄.
            if (myName != null) {
                val editable = myName.supported && onSaveNickname != null
                Column {
                    SectionHeader(Strings.settingsMyName)
                    SectionCard {
                        SectionRow(divider = false) {
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text(Strings.nicknameLabel, color = colors.inkDim, fontSize = 13.sp)
                                Text(myName.name, color = colors.ink, fontSize = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                            if (editable) LinkButton(Strings.nicknameEdit, onClick = { editingName = true })
                        }
                    }
                    Text(
                        if (myName.supported) Strings.nicknameRowHint else Strings.nicknameRowUnsupported,
                        Modifier.padding(start = 20.dp, end = 20.dp, top = 8.dp), color = colors.inkDim, fontSize = 13.sp, lineHeight = 19.sp,
                    )
                }
            }
            // #1077 v1.1 내 에이전트(웹 설정 시트 「내 에이전트」): 내가 주인인 에이전트마다 지금 이름 + 「바꾸기」. 없으면(v1 릴레이·주인 아님) 칸이 없다.
            if (myBots.isNotEmpty()) {
                Column {
                    SectionHeader(Strings.settingsMyBots)
                    SectionCard {
                        myBots.forEachIndexed { i, bot ->
                            SectionRow(divider = i > 0) {
                                Text(bot.name, Modifier.weight(1f), color = colors.ink, fontSize = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                if (onSaveBotNickname != null) LinkButton(Strings.nicknameEdit, onClick = { editingBot = bot.actor })
                            }
                        }
                    }
                    Text(
                        Strings.myBotsHint,
                        Modifier.padding(start = 20.dp, end = 20.dp, top = 8.dp), color = colors.inkDim, fontSize = 13.sp, lineHeight = 19.sp,
                    )
                }
            }
            // 서버
            Column {
                SectionHeader(Strings.settingsServer)
                SectionCard {
                    SectionRow(divider = false) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(ui.server ?: "-", color = colors.ink, fontSize = 17.sp)
                            if (relayHost != null && relayHost != ui.server) {
                                Text(relayHost, color = colors.inkDim, fontSize = 13.sp, fontFamily = FontFamily.Monospace, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                }
            }
            // 화면(한데 디자인 1차): 밤이 기본·고정(시스템 라이트 모드를 따르지 않는다), 낮불은 e-ink·밝은 곳용. 고르면 바로 바뀌고 `Settings.theme` 에 남는다.
            // 3차-A: SingleChoiceSegmentedButtonRow(40dp, 선택 = ✓ + 불 22% / 낮불 먹 면 + 종이 글자) — 카드 없이 칸 머리 아래 바로.
            Column {
                SectionHeader(Strings.themeSection)
                Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    // 테마 리디자인 5차: 밤 · 낮불 · 볕 · 시스템 — 칩 대신 미리보기 + 라디오 목록(M3). office 는 웹 전용이라 없다.
                    ThemeModeList(themeMode, onThemeMode)
                    Text(Strings.themeModeHint(themeMode), Modifier.padding(horizontal = 4.dp), color = colors.inkDim, fontSize = 13.sp, lineHeight = 19.sp)
                    // #833 · iOS #768: 하드웨어 키보드로 대화를 읽을 때 ↑/↓ 한 번의 이동(기본 보통 = 보이는 칸의 1/3, 말풍선 = 예전 방식).
                    Text(Strings.arrowStepLabel, Modifier.padding(start = 4.dp, top = 8.dp), color = colors.ink, fontSize = 17.sp)
                    val steps = HardwareKeys.ArrowScrollStep.entries
                    HandeSegmented(steps.map { Strings.arrowStepChip(it) }, selected = steps.indexOf(arrowStep)) { i -> onArrowStep(steps[i]) }
                    Text(Strings.arrowStepHint(arrowStep), Modifier.padding(horizontal = 4.dp), color = colors.inkDim, fontSize = 13.sp, lineHeight = 19.sp)
                }
            }
            // 이 기기
            Column {
                SectionHeader(Strings.settingsThisDevice)
                SectionCard {
                    SectionRow(divider = false) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(Strings.deviceIdLabel, color = colors.inkDim, fontSize = 13.sp)
                            Text(ui.deviceId ?: "-", color = colors.ink, fontSize = 15.sp, fontFamily = FontFamily.Monospace)
                        }
                        // content_copy 글리프(3차-A) — 접근성 이름은 「복사」.
                        IconButton(onClick = { ui.deviceId?.let { clipboard.setText(AnnotatedString(it)); toast = Strings.copiedToast } }, enabled = ui.deviceId != null) {
                            Icon(HandeIcons.copy(if (colors.isDay) colors.ink else colors.ember), contentDescription = Strings.copyAction, tint = Color.Unspecified)
                        }
                    }
                    SectionRow(onClick = { opsOpen = !opsOpen }) {
                        Text(Strings.operatorInfo, Modifier.weight(1f), color = colors.inkDim, fontSize = 15.sp)
                        Chevron(down = opsOpen)
                    }
                    if (opsOpen) {
                        val block = buildString {
                            appendLine(Strings.fingerprintLabel)
                            appendLine(SelfService.groupedFingerprint(ui.fingerprint ?: "-"))
                            appendLine("${Strings.lobbyKeys}  ${ui.lobbyLive ?: "-"}/${ui.lobbyMax ?: "-"}")
                            appendLine("${Strings.keyCustody}  ${ui.keyCustody ?: "-"}")
                            append("${Strings.relayLabel}  ${relayHost ?: ui.server ?: "-"}")
                        }
                        val shape = RoundedCornerShape(10.dp)
                        Column(Modifier.padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(
                                block,
                                Modifier.fillMaxWidth().clip(shape).background(if (colors.isLight) colors.surface else Color.Black.copy(alpha = 0.25f))
                                    .border(colors.lineWidth, colors.stroke, shape).padding(horizontal = 12.dp, vertical = 10.dp),
                                color = colors.ink, fontSize = 13.sp, lineHeight = 22.sp, fontFamily = FontFamily.Monospace,
                            )
                            Text(Strings.lobbyHintPlain, color = colors.inkDim, fontSize = 13.sp, lineHeight = 19.sp)
                        }
                    }
                }
            }
            // 기기 관리(#574 「내 기기」) — 허브가 Ready 일 때만 열 수 있다.
            if (onDevices != null) {
                Column {
                    SectionHeader(Strings.settingsDeviceManage)
                    SectionCard {
                        SectionRow(divider = false, onClick = onDevices) {
                            Text(Strings.devicesTitle, Modifier.weight(1f), color = colors.ink, fontSize = 17.sp)
                            if (ui.candidates.isNotEmpty()) Box(Modifier.size(8.dp).clip(CircleShape).background(colors.ember).semantics { contentDescription = Strings.candidatesTitle })
                            Chevron()
                        }
                        // #616 「빠진 방 다시 찾기」(기본 켜짐): 내 다른 기기가 빠진 방을 최소 6시간마다 다시 찾아 초대한다(일부러 내보낸 방은 건너뜀).
                        if (onSiblingRescan != null) {
                            SectionRow(onClick = { onSiblingRescan(!ui.siblingRescan) }) {
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Text(Strings.siblingRescanTitle, color = colors.ink, fontSize = 17.sp)
                                    Text(Strings.siblingRescanHint, color = colors.inkDim, fontSize = 13.sp, lineHeight = 19.sp)
                                }
                                Switch(
                                    checked = ui.siblingRescan, onCheckedChange = onSiblingRescan,
                                    colors = SwitchDefaults.colors(checkedTrackColor = colors.ember),
                                    modifier = Modifier.semantics { contentDescription = Strings.siblingRescanTitle },
                                )
                            }
                        }
                    }
                }
            }
            // 위험 구역 — 「이 기기의 키와 대화가 모두 지워집니다」 + 「이 기기 지우기」 하나만. 서버 기록·새 이름 이야기는 「자세히」. 낮불은 흰 면 + 2px #A8321C(2차-B).
            Column {
                SectionHeader(Strings.settingsDanger, color = colors.warnText)
                val shape = RoundedCornerShape(16.dp)
                Column(
                    Modifier
                        .padding(horizontal = 16.dp)
                        .fillMaxWidth()
                        .clip(shape)
                        .then(if (colors.isDay) Modifier.background(colors.surface).border(2.dp, colors.warn, shape) else Modifier.border(1.5.dp, colors.warn.copy(alpha = 0.5f), shape))
                        .padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    DetailDisclosure(hint = Strings.wipeDangerBody, detail = Strings.wipeDeviceHint)
                    DangerButton(Strings.wipeDevice) { confirmWipe = true }
                }
            }
            // 정보(#584 Play): 정책 링크 2개(open_in_new 글리프 — Custom Tabs, 없으면 ACTION_VIEW) + 버전.
            Column {
                SectionHeader(Strings.aboutSection)
                SectionCard {
                    SectionRow(divider = false, onClick = { openPolicy(context, BuildConfig.PRIVACY_URL) { linkError = Strings.openLinkFailed } }) {
                        Text(Strings.privacyPolicy, Modifier.weight(1f), color = colors.ink, fontSize = 17.sp)
                        OpenInNewGlyph()
                    }
                    SectionRow(onClick = { openPolicy(context, BuildConfig.DELETE_ACCOUNT_URL) { linkError = Strings.openLinkFailed } }) {
                        Text(Strings.deleteDataGuide, Modifier.weight(1f), color = colors.ink, fontSize = 17.sp)
                        OpenInNewGlyph()
                    }
                    SectionRow {
                        Text(Strings.versionShort, Modifier.weight(1f), color = colors.ink, fontSize = 17.sp)
                        Text(Strings.versionLine(BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE), color = colors.inkDim, fontSize = 14.sp, fontFamily = FontFamily.Monospace)
                    }
                }
            }
        }
    }
    if (confirmWipe) WipeConfirmDialog(onConfirm = { confirmWipe = false; onWipe() }, onDismiss = { confirmWipe = false })
    if (editingName && myName != null && onSaveNickname != null) {
        NicknameDialog(
            current = myName.name, custom = myName.custom, onSave = onSaveNickname,
            onReset = if (myName.custom) onResetNickname else null, onDismiss = { editingName = false },
        )
    }
    // #1077 v1.1: 봇 이름 — 같은 대화상자를 봇 문구로(제목 「<기본 이름>」 이름 바꾸기). 그 사이 주인 표에서 빠진 봇이면 열지 않는다.
    val botActor = editingBot
    val bot = botActor?.let { a -> myBots.firstOrNull { it.actor == a } }
    val saveBot = onSaveBotNickname
    if (bot != null && saveBot != null) {
        val resetBot = onResetBotNickname
        NicknameDialog(
            current = bot.name, custom = bot.custom, onSave = { value -> saveBot(bot.actor, value) },
            onReset = if (bot.custom && resetBot != null) suspend { resetBot(bot.actor) } else null, onDismiss = { editingBot = null },
            title = Strings.botNicknameTitle(bot.defaultName), hint = Strings.botNicknameHint, placeholder = Strings.botNicknamePlaceholder,
        )
    }
}

private enum class NicknameBusy { SAVE, RESET }

/**
 * 「이름 바꾸기」(#1077, 웹 `openNicknameSheet`): 안내 + 입력 칸(지금 릴레이 닉네임이 있으면 그 값, 없으면 빈 칸) + 「기본 이름으로」(`custom` 일 때만)
 * + 「저장」/「취소」. 3차-A 관용구대로 바텀시트 대신 M3 `AlertDialog`(반경 28). 검사·저장은 허브(`DeviceHub.changeNickname`) — 실패하면 그 문구를
 * 입력 칸 아래 오류로 보이고 대화상자는 남는다. 성공하면 닫고 결과 문구는 허브 알림 줄(Snackbar)이 띄운다. 도는 동안은 닫지 않는다.
 * [title]·[hint]·[placeholder] 를 주면 그 문구로(v1.1 에이전트 이름 바꾸기 — 같은 대화상자, 저장은 `DeviceHub.changeBotNickname`), 안 주면 사람 닉네임 문구.
 */
@Composable
private fun NicknameDialog(
    current: String, custom: Boolean, onSave: suspend (String) -> String?, onReset: (suspend () -> String?)?, onDismiss: () -> Unit,
    title: String = Strings.nicknameTitle, hint: String = Strings.nicknameSheetHint, placeholder: String = Strings.nicknamePlaceholder,
) {
    val colors = LocalHandeColors.current
    val scope = rememberCoroutineScope()
    var value by rememberSaveable { mutableStateOf(if (custom) current else "") }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf<NicknameBusy?>(null) }
    fun perform(kind: NicknameBusy, action: suspend () -> String?) {
        if (busy != null) return
        busy = kind
        error = null
        scope.launch {
            val failure = action()
            busy = null
            error = failure
            if (failure == null) onDismiss()
        }
    }
    val submit: () -> Unit = { perform(NicknameBusy.SAVE) { onSave(value) } }
    val accent = ButtonDefaults.textButtonColors(contentColor = if (colors.isDay) colors.ink else colors.ember)
    AlertDialog(
        onDismissRequest = { if (busy == null) onDismiss() },
        shape = MaterialTheme.shapes.extraLarge,
        containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
        titleContentColor = colors.ink,
        textContentColor = colors.inkDim,
        title = { Text(title, fontSize = 24.sp, lineHeight = 32.sp, fontWeight = FontWeight.Medium) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Text(hint, fontSize = 15.sp, lineHeight = 23.sp)
                HandeOutlinedField(
                    value, { value = it; error = null }, label = Strings.nicknameField, placeholder = placeholder,
                    error = error, enabled = busy == null, onDone = submit,
                )
                if (onReset != null) {
                    SecondaryButton(if (busy == NicknameBusy.RESET) Strings.nicknameResetBusy else Strings.nicknameReset, enabled = busy == null) {
                        perform(NicknameBusy.RESET) { onReset() }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = submit, enabled = busy == null, colors = accent) { Text(if (busy == NicknameBusy.SAVE) Strings.nicknameBusy else Strings.nicknameSave) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss, enabled = busy == null, colors = accent) { Text(Strings.cancel) }
        },
    )
}

/** 행 끝 open_in_new 18dp(밖에서 열리는 링크 — 정책 페이지). 장식이라 접근성 이름 없음(행 글자가 이름). */
@Composable
private fun OpenInNewGlyph() {
    val colors = LocalHandeColors.current
    Icon(HandeIcons.openInNew(colors.inkDim), contentDescription = null, Modifier.size(18.dp), tint = Color.Unspecified)
}

/**
 * 테마 고르기(테마 리디자인 5차): 목록 줄 + 라디오(M3). 줄마다 그 테마의 실제 색으로 그린 축소판 · 이름 · 한 줄 설명.
 * 고른 줄은 옅은 강조 면 + 라디오 + 굵은 이름(색만 쓰지 않는다). 「시스템」 그림은 반은 밤, 반은 볕.
 */
@Composable
private fun ThemeModeList(selected: HandeThemeMode, onSelect: (HandeThemeMode) -> Unit) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(16.dp)
    Column(
        Modifier.fillMaxWidth().clip(shape).border(colors.lineWidth, colors.stroke, shape).background(colors.surface).selectableGroup(),
    ) {
        HandeThemeMode.entries.forEachIndexed { i, mode ->
            if (i > 0) HorizontalDivider(thickness = colors.lineWidth, color = colors.stroke)
            val on = mode == selected
            Row(
                Modifier.fillMaxWidth()
                    .background(if (on) colors.accentSoft else Color.Transparent)
                    .selectable(selected = on, onClick = { onSelect(mode) }, role = Role.RadioButton)
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                ThemeModePreview(mode, Modifier.size(width = 64.dp, height = 64.dp))
                Column(Modifier.weight(1f)) {
                    Text(Strings.themeModeName(mode), color = colors.ink, fontSize = 17.sp, fontWeight = if (on) FontWeight.Bold else FontWeight.Medium)
                    Text(Strings.themeModeDesc(mode), color = colors.inkDim, fontSize = 13.sp, lineHeight = 18.sp)
                }
                RadioButton(
                    selected = on, onClick = null,
                    colors = RadioButtonDefaults.colors(selectedColor = if (colors.isDay) colors.ink else colors.ember, unselectedColor = colors.inkDim),
                )
            }
        }
    }
}

/** 테마 축소판 — 「시스템」은 반은 밤, 반은 볕. */
@Composable
private fun ThemeModePreview(mode: HandeThemeMode, modifier: Modifier = Modifier) {
    val shape = RoundedCornerShape(10.dp)
    Row(modifier.clip(shape).border(1.dp, LocalHandeColors.current.stroke, shape)) {
        if (mode == HandeThemeMode.AUTO) {
            ThemePreviewPane(HandeColors.Night, Modifier.weight(1f).fillMaxSize())
            ThemePreviewPane(HandeColors.Sun, Modifier.weight(1f).fillMaxSize())
        } else {
            ThemePreviewPane(handeColorsFor(mode), Modifier.weight(1f).fillMaxSize())
        }
    }
}

/** 축소판 한 칸: 머리(에이전트 표지 + 제목 막대) · 남의 말풍선 · 에이전트 말풍선 · 내 말풍선(낮불 먹 · 밤 · 볕 불). */
@Composable
private fun ThemePreviewPane(c: HandeColors, modifier: Modifier) {
    val bubble = RoundedCornerShape(4.dp)
    Column(modifier.background(c.bgTop).padding(5.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
            PreviewAgentMark(c, 5.dp)
            Box(Modifier.width(18.dp).height(3.dp).clip(bubble).background(c.inkDim.copy(alpha = 0.6f)))
        }
        Box(Modifier.fillMaxWidth().height(7.dp).clip(bubble).background(c.surface).border(1.dp, c.stroke, bubble))
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
            PreviewAgentMark(c, 4.dp)
            Box(Modifier.weight(1f).height(7.dp).clip(bubble).background(c.agentSoft).border(1.dp, c.agentLine, bubble))
        }
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.CenterEnd) {
            Box(Modifier.width(22.dp).height(7.dp).clip(bubble).background(if (c.isDay) c.ink else c.ember))
        }
    }
}

/** 에이전트 표지: 밤 · 볕 ●, 낮불 ◆(모양으로 구별). */
@Composable
private fun PreviewAgentMark(c: HandeColors, size: Dp) {
    if (c.isDay) Box(Modifier.size(size).rotate(45f).background(c.agent))
    else Box(Modifier.size(size).clip(CircleShape).background(c.agent))
}
