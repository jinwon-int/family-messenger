// 설정 화면(#1047 B-2 1단계 — `Screens.kt` 에서 그대로 옮김, 동작 무변경). 앱바·알림 조각은 `ScreenChrome.kt`.
//   「이 기기 지우기」 확인(`WipeConfirmDialog`)·정책 링크 열기(`openPolicy`)는 등록 대기·처음 설정도 같이 써서 `Screens.kt` 에 남는다(`internal`).
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.BuildConfig
import com.seoyoon_family.hande.core.HandeThemeMode
import com.seoyoon_family.hande.core.HardwareKeys
import com.seoyoon_family.hande.core.HubUi
import com.seoyoon_family.hande.core.SelfService
import com.seoyoon_family.hande.ui.theme.Chevron
import com.seoyoon_family.hande.ui.theme.DangerButton
import com.seoyoon_family.hande.ui.theme.DetailDisclosure
import com.seoyoon_family.hande.ui.theme.HandeIcons
import com.seoyoon_family.hande.ui.theme.HandeSegmented
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.SectionCard
import com.seoyoon_family.hande.ui.theme.SectionHeader
import com.seoyoon_family.hande.ui.theme.SectionRow

// ---- 설정(2차-A §A5: 순서 = 자주 → 드물게 → 위험) ----

/**
 * 설정(#584 Play 출시 → 2차-A 재배치): 서버(이름 · 모노 호스트; 「바꾸기」는 Android 에 서버 변경 동작이 없어 표시만) → 화면(밤/낮불 칩 + 힌트) →
 * 이 기기(기기 ID + 「복사」 · 「운영자용 정보」 접힘: 지문·로비 키·키 보관·릴레이) → 기기 관리(「내 기기」, Ready 일 때만) → 위험 구역(「이 기기 지우기」 하나만, 확인 대화상자 →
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
) {
    val colors = LocalHandeColors.current
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    var confirmWipe by rememberSaveable { mutableStateOf(false) }
    var opsOpen by rememberSaveable { mutableStateOf(false) }
    var linkError by remember { mutableStateOf<String?>(null) }
    var toast by remember { mutableStateOf<String?>(null) }
    val isDay = themeMode == HandeThemeMode.DAY
    Scaffold(
        containerColor = Color.Transparent, contentColor = MaterialTheme.colorScheme.onBackground,
        topBar = { HandeTopBar(title = { Text(Strings.settingsTitle) }, navigationIcon = { BackButton(onBack) }) },
        snackbarHost = { NoticeHost(ui.notice ?: linkError ?: toast) { linkError = null; toast = null; onNoticeShown() } },
    ) { pad ->
        Column(
            Modifier.padding(pad).fillMaxSize().verticalScroll(rememberScrollState()).padding(top = 8.dp, bottom = 40.dp),
            verticalArrangement = Arrangement.spacedBy(22.dp),
        ) {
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
                    HandeSegmented(listOf(Strings.themeChipNight, Strings.themeChipDay), selected = if (isDay) 1 else 0) { i ->
                        onThemeMode(if (i == 1) HandeThemeMode.DAY else HandeThemeMode.NIGHT)
                    }
                    Text(if (isDay) Strings.themeDayHint else Strings.themeNightHint, Modifier.padding(horizontal = 4.dp), color = colors.inkDim, fontSize = 13.sp, lineHeight = 19.sp)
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
                                Modifier.fillMaxWidth().clip(shape).background(if (colors.isDay) colors.surface else Color.Black.copy(alpha = 0.25f))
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
            // 위험 구역 — 「이 기기의 키와 대화가 모두 지워집니다」 + 「이 기기 지우기」 하나만. 서버 기록·새 ID 이야기는 「자세히」. 낮불은 흰 면 + 2px #A8321C(2차-B).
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
}

/** 행 끝 open_in_new 18dp(밖에서 열리는 링크 — 정책 페이지). 장식이라 접근성 이름 없음(행 글자가 이름). */
@Composable
private fun OpenInNewGlyph() {
    val colors = LocalHandeColors.current
    Icon(HandeIcons.openInNew(colors.inkDim), contentDescription = null, Modifier.size(18.dp), tint = Color.Unspecified)
}
