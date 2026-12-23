// 설정 시트(「A 둘레」, #1174). 순서는 자주 쓰는 것부터: 이름(#1077) → 화면 → 기기(#574 · #584) → 정보. 되돌릴 수 없는 「이 기기 지우기」는 기기 칸의 맨 끝에 있다.
// 계정(로그아웃) · 알림 · 서버 바꾸기는 Android 에 그 기능이 없어 두지 않는다. 웹 `ui.js` 설정 · iOS `SettingsView.swift` 와 같은 차례다.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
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
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.BuildConfig
import com.seoyoon_family.hande.core.HandeThemeMode
import com.seoyoon_family.hande.core.HardwareKeys
import com.seoyoon_family.hande.core.HubUi
import com.seoyoon_family.hande.core.SelfService
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.ButtonKind
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeButton
import com.seoyoon_family.hande.ui.theme.HandeColors
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.PickMark
import com.seoyoon_family.hande.ui.theme.handeChoosable
import com.seoyoon_family.hande.ui.theme.handeColorsFor
import kotlinx.coroutines.launch

/**
 * 설정 「이름」(#1077): `name` = 지금 보이는 내 이름(`AgentActors.personName` — 릴레이 닉네임 → 기본 표 → actor) ·
 * `custom` = 릴레이에 내 닉네임이 있다(「기본 이름으로」를 보인다) · `supported` = 릴레이가 닉네임을 안다(404 전).
 */
data class MyNameUi(val name: String, val custom: Boolean, val supported: Boolean)

/**
 * 설정 「이름」의 에이전트 한 줄(#1077 v1.1) — 내가 주인인 에이전트(릴레이 `owners`, `Nicknames.ownedBots`). `name` = 지금 보이는 이름(`AgentActors.botName`) ·
 * `defaultName` = 고정 이름(시트 제목) · `custom` = 주인이 정한 릴레이 닉네임이 있다(「기본 이름으로」를 보인다).
 */
data class BotNameUi(val actor: String, val name: String, val defaultName: String, val custom: Boolean)

/**
 * 설정. 부르는 쪽이 null 로 주는 것은 지금 쓸 수 없는 것이라 줄이나 단추가 없다: [onDevices] · [onSiblingRescan] 과 이름 저장은 세션이 확인된 뒤(Ready)에만.
 * 이름 저장 · 되돌리기는 안 되면 시트 안에 보일 까닭을, 됐으면 null 을 돌려준다(결과는 허브의 알림 줄이 말한다).
 */
@Composable
fun SettingsSheet(
    ui: HubUi, onClose: () -> Unit, onWipe: () -> Unit, onNoticeShown: () -> Unit,
    themeMode: HandeThemeMode = HandeThemeMode.NIGHT, onThemeMode: (HandeThemeMode) -> Unit = {},
    relayHost: String? = null, onDevices: (() -> Unit)? = null, onSiblingRescan: ((Boolean) -> Unit)? = null,
    /** #833 「↑/↓ 키 이동」(하드웨어 키보드 대화 읽기). */
    arrowStep: HardwareKeys.ArrowScrollStep = HardwareKeys.ArrowScrollStep.STANDARD, onArrowStep: (HardwareKeys.ArrowScrollStep) -> Unit = {},
    /** 이름(actor)이 없는 기기는 null. */
    myName: MyNameUi? = null, onSaveNickname: (suspend (String) -> String?)? = null, onResetNickname: (suspend () -> String?)? = null,
    myBots: List<BotNameUi> = emptyList(), onSaveBotNickname: (suspend (String, String) -> String?)? = null, onResetBotNickname: (suspend (String) -> String?)? = null,
) {
    var toast by remember { mutableStateOf<String?>(null) }
    var confirmWipe by rememberSaveable { mutableStateOf(false) }
    var editingName by rememberSaveable { mutableStateOf(false) }
    /** 「이름 바꾸기」를 누른 에이전트. */
    var editingBot by rememberSaveable { mutableStateOf<String?>(null) }
    HandeSheet(
        Strings.settingsTitle, onClose, wide = true, notice = ui.notice?.text ?: toast,
        onNoticeShown = {
            toast = null
            onNoticeShown()
        },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
            if (myName != null || myBots.isNotEmpty()) {
                Names(
                    myName, myBots, onEditName = if (myName?.supported == true && onSaveNickname != null) ({ editingName = true }) else null,
                    onEditBot = if (onSaveBotNickname != null) ({ editingBot = it }) else null,
                )
            }
            SheetSection(Strings.themeSection) {
                ThemePicker(themeMode, onThemeMode)
                SheetHint(Strings.themeModeHint(themeMode), small = true)
                ArrowSteps(arrowStep, onArrowStep)
            }
            Device(ui, relayHost, onDevices, onSiblingRescan, onToast = { toast = it }, onWipe = { confirmWipe = true })
            About(onFailed = { toast = Strings.openLinkFailed })
        }
    }
    if (confirmWipe) WipeSheet(onConfirm = { confirmWipe = false; onWipe() }, onClose = { confirmWipe = false })
    if (editingName && myName != null && onSaveNickname != null) {
        NicknameSheet(
            Strings.nicknameTitle, Strings.nicknameSheetHint, Strings.nicknamePlaceholder, myName.name, myName.custom, onSave = onSaveNickname,
            onReset = onResetNickname, onClose = { editingName = false },
        )
    }
    // 그 사이 주인 표에서 빠진 에이전트면 열지 않는다.
    val bot = editingBot?.let { actor -> myBots.firstOrNull { it.actor == actor } }
    if (bot != null && onSaveBotNickname != null) {
        NicknameSheet(
            Strings.botNicknameTitle(bot.defaultName), Strings.botNicknameHint, Strings.botNicknamePlaceholder, bot.name, bot.custom,
            onSave = { value -> onSaveBotNickname(bot.actor, value) },
            onReset = if (onResetBotNickname != null) ({ onResetBotNickname(bot.actor) }) else null, onClose = { editingBot = null },
        )
    }
}

/** 내 이름과 내가 주인인 에이전트를 한 카드에. 서버가 이름 바꾸기를 모르면(404) 단추 대신 그렇다는 안내가 선다. */
@Composable
private fun Names(me: MyNameUi?, bots: List<BotNameUi>, onEditName: (() -> Unit)?, onEditBot: ((String) -> Unit)?) {
    SheetSection(if (me == null) Strings.settingsMyBots else Strings.settingsMyName) {
        SheetCard {
            if (me != null) {
                val edit: (@Composable () -> Unit)? = if (onEditName != null) ({ RowButton(Strings.nicknameEdit, Strings.nicknameTitle, onClick = onEditName) }) else null
                SheetRow(end = edit) { SheetWho(agent = false, me.name) }
            }
            for (bot in bots) {
                val edit: (@Composable () -> Unit)? =
                    if (onEditBot != null) ({ RowButton(Strings.nicknameEdit, Strings.botNicknameTitle(bot.defaultName)) { onEditBot(bot.actor) } }) else null
                SheetRow(end = edit) { SheetWho(agent = true, bot.name) }
            }
        }
        SheetHint(
            when {
                me != null && !me.supported -> Strings.nicknameRowUnsupported
                bots.isEmpty() -> Strings.nicknameRowHint
                else -> Strings.myBotsHint
            },
            small = true,
        )
    }
}

/** 하드웨어 키보드로 대화를 읽을 때 ↑/↓ 한 번의 이동(#833). */
@Composable
private fun ArrowSteps(current: HardwareKeys.ArrowScrollStep, onPick: (HardwareKeys.ArrowScrollStep) -> Unit) {
    val colors = LocalHandeColors.current
    val steps = HardwareKeys.ArrowScrollStep.entries
    SheetCard {
        Column(Modifier.fillMaxWidth().sheetRule(colors).padding(vertical = 12.dp)) {
            SheetWords(Strings.arrowStepLabel)
            RadioGrid(steps.size, Strings.arrowStepLabel) { i, place ->
                val on = steps[i] == current
                Box(
                    place.handeChoosable(colors, RoundedCornerShape(Hande.radiusS), on, one = true, enabled = true) { onPick(steps[i]) }.heightIn(min = 44.dp),
                    contentAlignment = Alignment.Center,
                ) { RadioLabel(Strings.arrowStepChip(steps[i]), on) }
            }
            SheetHint(Strings.arrowStepHint(current), small = true)
        }
    }
}

@Composable
private fun Device(
    ui: HubUi, relayHost: String?, onDevices: (() -> Unit)?, onSiblingRescan: ((Boolean) -> Unit)?, onToast: (String) -> Unit, onWipe: () -> Unit,
) {
    val colors = LocalHandeColors.current
    val clipboard = LocalClipboardManager.current
    SheetSection(Strings.settingsDevice) {
        SheetCard {
            if (onDevices != null) {
                SheetRow(end = { RowButton(Strings.openButton, Strings.openLabel(Strings.devicesTitle), onClick = onDevices) }) {
                    SheetWords(Strings.devicesTitle, sub = if (ui.candidates.isEmpty()) null else Strings.devicesWaiting)
                }
            }
            // #616: 내 다른 기기가 빠진 방을 주기로 다시 찾아 초대한다(기본 켜짐). 줄 전체가 체크 칸이다.
            if (onSiblingRescan != null) {
                val on = ui.siblingRescan
                SheetRow(
                    Modifier
                        .outset(8.dp)
                        .handeChoosable(colors, RoundedCornerShape(6.dp), on, one = false, enabled = true) { onSiblingRescan(!on) }
                        .padding(horizontal = 8.dp),
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.weight(1f)) { SheetWords(Strings.siblingRescanTitle, sub = Strings.siblingRescanHint) }
                        PickMark(round = false, on, side = 24.sp)
                    }
                }
            }
            val id = ui.deviceId
            SheetRow(
                end = {
                    RowButton(Strings.copyAction, "${Strings.deviceIdLabel} ${Strings.copyAction}", enabled = id != null) {
                        if (id != null) {
                            clipboard.setText(AnnotatedString(id))
                            onToast(Strings.copiedToast)
                        }
                    }
                },
            ) { SheetWords(Strings.deviceIdLabel, code = id ?: "-") }
            val host = relayHost ?: ui.server
            SheetRow { SheetWords(Strings.relayLabel, sub = ui.server?.takeIf { it != host }, code = host ?: "-") }
            SheetRow(end = { RowButton(Strings.wipeShort, Strings.wipeDevice, danger = true, onClick = onWipe) }) {
                SheetWords(Strings.wipeDevice, sub = Strings.wipeDangerBody)
            }
        }
        SheetFold(Strings.operatorInfo) {
            Fact(Strings.fingerprintLabel, SelfService.groupedFingerprint(ui.fingerprint ?: "-"), mono = true)
            Fact(Strings.lobbyKeys, "${ui.lobbyLive ?: "-"}/${ui.lobbyMax ?: "-"}")
            Fact(Strings.keyCustody, ui.keyCustody ?: "-")
            SheetHint(Strings.lobbyHintPlain, small = true)
        }
    }
}

@Composable
private fun Fact(title: String, value: String, mono: Boolean = false) {
    val colors = LocalHandeColors.current
    Column(Modifier.semantics(mergeDescendants = true) {}) {
        Text(title, color = colors.text2, fontSize = 14.sp, lineHeight = 22.sp)
        Text(
            value, color = colors.text, fontSize = if (mono) 13.sp else 14.sp, lineHeight = 22.sp, fontFamily = if (mono) FontFamily.Monospace else FontFamily.Default,
        )
    }
}

/** 정책 링크는 심사 요건이다(#584, Play 정책). 브라우저로 연다. */
@Composable
private fun About(onFailed: () -> Unit) {
    val context = LocalContext.current
    SheetSection(Strings.aboutSection) {
        SheetCard {
            for ((title, url) in listOf(Strings.privacyPolicy to BuildConfig.PRIVACY_URL, Strings.deleteDataGuide to BuildConfig.DELETE_ACCOUNT_URL)) {
                SheetRow(end = { RowButton(Strings.openButton, Strings.openLabel(title)) { openPolicy(context, url, onFailed) } }) { SheetWords(title) }
            }
            SheetRow(
                Modifier.semantics(mergeDescendants = true) {},
                end = {
                    Text(
                        Strings.versionLine(BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE), Modifier.padding(bottom = if (bigText()) 8.dp else 0.dp),
                        color = LocalHandeColors.current.text2, fontSize = 13.sp, lineHeight = 18.sp, fontFamily = FontFamily.Monospace,
                    )
                },
            ) { SheetWords(Strings.versionShort) }
        }
    }
}

// ---- 테마 ----

/** 테마 고르기: 그 테마로 그린 작은 그림, 라디오와 이름. 고르면 바로 바뀐다. 고른 것은 테두리 · 라디오 · 굵은 이름으로 함께 알린다(색만 쓰지 않는다). office 는 웹에만 있다. */
@Composable
private fun ThemePicker(picked: HandeThemeMode, onPick: (HandeThemeMode) -> Unit) {
    val colors = LocalHandeColors.current
    val modes = THEME_ORDER
    RadioGrid(modes.size, Strings.themeLabel, rowGap = 12.dp) { i, place ->
        val on = modes[i] == picked
        Column(
            place.handeChoosable(colors, RoundedCornerShape(Hande.radiusS), on, one = true, enabled = true) { onPick(modes[i]) },
            verticalArrangement = Arrangement.spacedBy(6.dp), horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            ThemeThumb(modes[i], on)
            RadioLabel(Strings.themeModeName(modes[i]), on)
        }
    }
}

/** 고르는 차례(웹 · iOS 와 같다). 낮불은 e-ink 용이라 볕 다음이다. */
private val THEME_ORDER = listOf(HandeThemeMode.NIGHT, HandeThemeMode.SUN, HandeThemeMode.DAY, HandeThemeMode.AUTO)

/** 테마의 축소 그림: 목록 칸과 말풍선 둘(에이전트 · 나). 「시스템」은 반은 볕, 반은 밤이다. 색은 지금 테마와 상관없이 그 테마의 것이다. */
@Composable
private fun ThemeThumb(mode: HandeThemeMode, picked: Boolean) {
    val colors = LocalHandeColors.current
    val frame = Modifier.border(if (picked) 2.dp else colors.lineWidth, if (picked) colors.accent else colors.lineStrong, RoundedCornerShape(Hande.radiusS))
    Canvas(Modifier.fillMaxWidth().height(60.dp).then(frame).padding(3.dp).clip(RoundedCornerShape(6.dp)).fillMaxSize()) {
        if (mode == HandeThemeMode.AUTO) {
            drawRect(HandeColors.Sun.bg)
            drawRect(HandeColors.Night.bg, Offset(size.width / 2f, 0f), Size(size.width / 2f, size.height))
        } else {
            drawTheme(handeColorsFor(mode))
        }
    }
}

private fun DrawScope.drawTheme(paint: HandeColors) {
    val pane = size.width * 0.34f
    val side = 5.dp.toPx()
    val edge = 7.dp.toPx()
    val chat = size.width - pane - side * 2
    val round = CornerRadius(4.dp.toPx())
    val high = 9.dp.toPx()
    drawRect(paint.bg)
    // 낮불의 목록 칸은 대화 칸과 같은 흰색이라 그대로 그리면 나뉘어 보이지 않는다.
    drawRect(if (paint.isDay) paint.surface2 else paint.bgPane, size = Size(pane, size.height))
    val line = 1.5.dp.toPx()
    drawRoundRect(paint.agentSoft, Offset(pane + side, edge), Size(chat * 0.7f, high), round)
    drawRoundRect(paint.agentLine, Offset(pane + side + line / 2f, edge + line / 2f), Size(chat * 0.7f - line, high - line), round, Stroke(line))
    drawRoundRect(paint.me, Offset(size.width - side - chat * 0.55f, size.height - edge - high), Size(chat * 0.55f, high), round)
}

// ---- 이름 바꾸기 ----

private enum class NicknameBusy { SAVE, RESET }

/**
 * 「이름 바꾸기」(#1077): 입력칸 하나 · 「저장」 · 바꾼 이름이 있으면([custom]) 「기본 이름으로」. 검사와 저장은 허브가 하고(`DeviceHub.changeNickname` ·
 * `changeBotNickname`), 안 되면 까닭이 단추 위에 서고 시트는 남는다. 도는 동안은 닫히지 않는다.
 * 바꾼 이름이 있으면 그 값에서, 없으면 빈칸에서 시작한다.
 */
@Composable
private fun NicknameSheet(
    title: String, hint: String, placeholder: String, current: String, custom: Boolean, onSave: suspend (String) -> String?, onReset: (suspend () -> String?)?,
    onClose: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var value by rememberSaveable { mutableStateOf(if (custom) current else "") }
    var failed by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf<NicknameBusy?>(null) }
    fun run(kind: NicknameBusy, act: suspend () -> String?) {
        if (busy != null) return
        busy = kind
        failed = null
        scope.launch {
            val reason = act()
            busy = null
            failed = reason
            if (reason == null) onClose()
        }
    }
    val save = { run(NicknameBusy.SAVE) { onSave(value) } }
    HandeSheet(
        title, onClose, busy = busy != null,
        foot = {
            failed?.let { SheetFailure(it) }
            val saveButton: @Composable (Modifier) -> Unit = { place ->
                HandeButton(if (busy == NicknameBusy.SAVE) Strings.nicknameBusy else Strings.nicknameSave, place, enabled = busy == null, minHeight = 48.dp, onClick = save)
            }
            if (custom && onReset != null) {
                ButtonPair(first = saveButton, second = { place ->
                    HandeButton(
                        if (busy == NicknameBusy.RESET) Strings.nicknameResetBusy else Strings.nicknameReset, place, ButtonKind.SECONDARY, enabled = busy == null,
                        minHeight = 48.dp,
                    ) { run(NicknameBusy.RESET, onReset) }
                })
            } else {
                saveButton(Modifier.fillMaxWidth())
            }
        },
    ) {
        SheetField(Strings.nicknameField, value, placeholder, hint, enabled = busy == null, failed, onDone = save) {
            value = it
            failed = null
        }
    }
}
