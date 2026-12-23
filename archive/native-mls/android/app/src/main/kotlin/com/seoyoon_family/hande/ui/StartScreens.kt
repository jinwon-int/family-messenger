// 시작 화면(「A 둘레」, #1174): 서버 → 이름 → 로그인 → 등록, 그리고 불을 피우는 중 · 열지 못함. 웹 `styles.css` 「시작 화면」의 폰 값이고 iOS `OnboardingKit.swift` 와 짝이다.
// 틀은 하나다: 단계 막대 → 제목과 한 줄 → 밀리는 본문 → 맨 아래에 붙은 단추. 긴 설명은 접힌 줄에 두고, 움직임은 없다. 줄 · 카드 · 입력칸은 시트의 것(SheetKit.kt)을 쓴다.
package com.seoyoon_family.hande.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.BuildConfig
import com.seoyoon_family.hande.core.FingerprintRows
import com.seoyoon_family.hande.core.HubUi
import com.seoyoon_family.hande.core.Phase
import com.seoyoon_family.hande.core.SelfService
import com.seoyoon_family.hande.core.ServerDiscovery
import com.seoyoon_family.hande.core.Settings
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.ButtonKind
import com.seoyoon_family.hande.ui.theme.Hande
import com.seoyoon_family.hande.ui.theme.HandeButton
import com.seoyoon_family.hande.ui.theme.HandeTextButton
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import com.seoyoon_family.hande.ui.theme.SeatDot
import kotlinx.coroutines.launch

/** 폭이 넓은 화면에서도 여기까지만 쓰고 가운데에 둔다(좌우 여백 22 포함). */
private val START_WIDTH = 564.dp

/**
 * 시작 화면 하나. [step] 이 없으면(열지 못한 화면) 단계 막대도 없다. 시스템 막대와 자판을 비켜 서서, 자판이 뜨면 단추가 그 위로 올라온다.
 * 눕힌 폰은 자판까지 뜨면 본문이 설 자리가 없어 단추도 본문과 같이 밀린다.
 */
@Composable
private fun StartScreen(
    step: Int?, title: String, line: String? = null, notice: String? = null, onNoticeShown: () -> Unit = {}, foot: @Composable ColumnScope.() -> Unit,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = LocalHandeColors.current
    val lying = LocalConfiguration.current.screenHeightDp <= SHEET_LYING
    Box(Modifier.fillMaxSize().safeDrawingPadding(), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = START_WIDTH).fillMaxSize()) {
            if (step != null) StepBar(step, Modifier.padding(start = 22.dp, top = 12.dp, end = 22.dp, bottom = 8.dp))
            val feet: @Composable () -> Unit = {
                Column(Modifier.fillMaxWidth().padding(horizontal = 22.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp), content = foot)
            }
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
                Column(
                    Modifier.fillMaxWidth().padding(start = 22.dp, top = if (step == null) 28.dp else 12.dp, end = 22.dp, bottom = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(20.dp),
                ) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(title, Modifier.semantics { heading() }, color = colors.text, fontSize = 22.sp, lineHeight = 29.sp, fontWeight = FontWeight.Bold)
                        if (line != null) Text(line, color = colors.text2, fontSize = 16.sp, lineHeight = 25.sp)
                    }
                    content()
                }
                if (lying) feet()
            }
            if (!lying) feet()
        }
        Box(Modifier.align(Alignment.BottomCenter)) { NoticeHost(notice, onNoticeShown) }
    }
}

/**
 * 단계 막대: 「1 서버」 「2 이름」 「3 로그인」 「4 등록」. 지난 칸과 지금 칸은 굵고(4) 남은 칸은 가늘다(2, 낮불 1.5) — 색이 아니어도 갈린다.
 * 네 칸이 폭을 나눠 쓰므로 글자는 140%까지만 커진다. 보조기기에는 「4단계 중 2단계」 한 마디로 읽힌다.
 */
@Composable
private fun StepBar(step: Int, modifier: Modifier = Modifier) {
    val colors = LocalHandeColors.current
    val names = Strings.onboardingSteps
    val words = Strings.onboardingStep(step, names.size)
    val real = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides Density(real.density, minOf(real.fontScale, 1.4f))) {
        Row(modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = words }, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            names.forEachIndexed { i, name ->
                val done = i < step
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Box(Modifier.fillMaxWidth().height(4.dp)) {
                        Box(
                            Modifier.fillMaxWidth().height(if (done) 4.dp else if (colors.isDay) 1.5.dp else 2.dp).background(if (done) colors.accent else colors.lineStrong),
                        )
                    }
                    Text(
                        "${i + 1} $name", color = if (done) colors.text else colors.text2, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold,
                        maxLines = 1, softWrap = false,
                    )
                }
            }
        }
    }
}

/** 주 단추 아래의 글자 단추 줄. 큰 글자에서는 위아래로 놓는다. */
@Composable
private fun StartMore(content: @Composable () -> Unit) {
    if (bigText()) {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) { content() }
    } else {
        Row(
            Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically,
        ) { content() }
    }
}

/**
 * 처음 설정(#584 PR 3): ① 서버 — 「서버 찾기」가 `.well-known/hande` 로 릴레이를 찾아 이름과 주소를 보이고, 단추가 「이 서버로 계속」으로 바뀐다(문서가 없으면
 * 적은 주소를 그대로 쓴다). ② 이름 — 이미 정해진 기기(`settings.actor != null`)는 건너뛰고 바로 저장한다.
 * 회원가입이 없다는 한 줄과 정책 링크는 로그인 전에도 늘 보인다(#584 Play).
 */
@Composable
fun SetupScreen(settings: Settings, onDiscover: suspend (String) -> ServerDiscovery.Result, onSaved: () -> Unit) {
    val scope = rememberCoroutineScope()
    // #1031 B: 「이름 다시 입력」 뒤에는 서버가 남고 이름만 없다(서버는 이름과 함께만 저장되므로 이 조합은 그때뿐) — ② 이름부터, 뒤로 가면 ① 서버.
    var step by rememberSaveable { mutableStateOf(if (settings.relayUrl != null && settings.actor == null) 2 else 1) }
    var server by rememberSaveable { mutableStateOf(settings.relayUrl ?: "") }
    var actor by rememberSaveable { mutableStateOf(settings.actor ?: "") }
    var error by remember { mutableStateOf<String?>(null) }
    var actorInvalid by remember { mutableStateOf(false) }
    var searching by remember { mutableStateOf(false) }
    var found by remember { mutableStateOf<ServerDiscovery.Result.Found?>(null) }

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
        ServerStep(
            server, found.takeIf { error == null }, error, searching, onServer = { server = it; found = null; error = null }, onFind = { discover() },
            onContinue = { if (settings.actor == null) step = 2 else save(it) },
        )
    } else {
        StartScreen(
            step = 2, title = Strings.actorStepTitle,
            foot = {
                error?.let { SheetFailure(it) }
                HandeButton(Strings.save, Modifier.fillMaxWidth(), enabled = !searching && actor.isNotBlank(), minHeight = 48.dp) { confirmActor() }
                StartMore {
                    val name = found?.let { it.name ?: hostOf(it.baseUrl) } ?: settings.serverName ?: hostOf(server)
                    Text(Strings.serverCurrentLine(name), color = LocalHandeColors.current.text2, fontSize = 15.sp, lineHeight = 20.sp, textAlign = TextAlign.Center)
                    HandeTextButton(Strings.serverOther) { step = 1 }
                }
            },
        ) {
            // 형식 오류는 칸 밑에 짧게(판정은 `Settings.validActor`).
            SheetField(
                Strings.actorStepLabel, actor, Strings.actorStepPlaceholder, hint = null, enabled = !searching, failed = if (actorInvalid) Strings.actorStepInvalid else null,
                explain = true, mono = true, keyboard = KeyboardType.Ascii, onDone = { confirmActor() },
            ) {
                actor = it.lowercase()
                actorInvalid = false
            }
            Tucked { SheetFold(Strings.actorStepHint) { SheetHint(Strings.actorStepDetail) } }
        }
    }
}

@Composable
private fun ServerStep(
    server: String, found: ServerDiscovery.Result.Found?, error: String?, searching: Boolean, onServer: (String) -> Unit, onFind: () -> Unit,
    onContinue: (ServerDiscovery.Result.Found) -> Unit,
) {
    val context = LocalContext.current
    var linkError by remember { mutableStateOf<String?>(null) }
    fun open(url: String) = openPolicy(context, url) { linkError = Strings.openLinkFailed }
    StartScreen(
        step = 1, title = Strings.serverStepTitle, line = Strings.serverDeclaration, notice = linkError, onNoticeShown = { linkError = null },
        foot = {
            if (found != null) {
                HandeButton(Strings.serverContinue, Modifier.fillMaxWidth(), minHeight = 48.dp) { onContinue(found) }
            } else {
                HandeButton(
                    if (searching) Strings.findingServer else Strings.findServer, Modifier.fillMaxWidth(), enabled = !searching && server.isNotBlank(), minHeight = 48.dp,
                    onClick = onFind,
                )
            }
            StartMore {
                HandeTextButton(Strings.privacyPolicy) { open(BuildConfig.PRIVACY_URL) }
                HandeTextButton(Strings.deleteAccount) { open(BuildConfig.DELETE_ACCOUNT_URL) }
            }
        },
    ) {
        SheetField(
            Strings.serverAddressLabel, server, Strings.serverAddressPlaceholder, hint = null, enabled = !searching, failed = error, explain = true, mono = true,
            keyboard = KeyboardType.Uri, onDone = onFind, onValue = onServer,
        )
        Tucked { SheetFold(Strings.serverAddressHint) { SheetHint(Strings.serverAddressDetail) } }
        if (found != null) FoundServer(found)
    }
}

/** 찾은 서버. 이름과 주소를 눈으로 확인한 뒤 「이 서버로 계속」을 누른다. */
@Composable
private fun FoundServer(found: ServerDiscovery.Result.Found) {
    val colors = LocalHandeColors.current
    SheetCard(Modifier.semantics(mergeDescendants = true) {}) {
        Column(Modifier.fillMaxWidth().sheetRule(colors).padding(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(found.name ?: Strings.serverUnnamed, color = colors.text, fontSize = 16.sp, lineHeight = 23.sp, fontWeight = FontWeight.SemiBold)
                    Text(hostOf(found.baseUrl), color = colors.text2, fontSize = 13.sp, lineHeight = 18.sp, fontFamily = FontFamily.Monospace)
                }
                Text(Strings.serverFound, color = colors.text2, fontSize = 15.sp, lineHeight = 20.sp)
            }
            if (found.wellKnown == null) SheetHint(Strings.serverDirect, small = true)
            if (!found.healthOk) SheetHint(Strings.serverGated, small = true)
        }
    }
}

/**
 * 가족 로그인. 이 화면의 할 일은 「Google 계정으로 로그인」 하나다. 설명과, 세션 값을 붙여넣는 운영자용 길은 접힌 줄에 둔다 — 숨기지 않되 가족 눈에는 덜 띄게.
 * 붙여넣은 값은 `Settings.accessToken` 에 적고 [onSaved].
 */
@Composable
fun LoginScreen(settings: Settings, ui: HubUi, onGoogle: () -> Unit, onSaved: () -> Unit, onSettings: () -> Unit, onNoticeShown: () -> Unit) {
    var token by rememberSaveable { mutableStateOf("") }
    fun connect() {
        if (token.isBlank()) return
        settings.accessToken = token
        token = ""
        onSaved()
    }
    StartScreen(
        step = 3, title = Strings.loginTitle, line = Strings.loginStepLine, notice = ui.notice?.text, onNoticeShown = onNoticeShown,
        foot = {
            HandeButton(Strings.loginGoogle, Modifier.fillMaxWidth(), enabled = settings.relayUrl != null, minHeight = 48.dp, onClick = onGoogle)
            StartMore { HandeTextButton(Strings.settingsButton, onClick = onSettings) }
        },
    ) {
        Tucked {
            SheetFold(Strings.onboardingMore) { SheetHint(Strings.loginStepDetail) }
            SheetFold(Strings.loginManualTitle) {
                SheetHint(Strings.loginManualHint)
                SheetField(Strings.loginField, token, "", hint = null, enabled = true, failed = null, mono = true, secure = true, onDone = { connect() }) { token = it }
                HandeButton(Strings.loginButton, kind = ButtonKind.SECONDARY, enabled = token.isNotBlank()) { connect() }
            }
        }
    }
}

/**
 * 이 기기 등록(#574): 지문 여덟 줄(승인 시트와 같은 줄 · 같은 번호)을 보이고 승인을 기다린다. 무엇을 기다리는지는 `phase.mode` 가 정한다.
 * 지금 문제를 푸는 일이 주 단추다: 기다릴 때는 「지금 확인」, 이미 쓴 기기 이름(409 `device_exists`)이면 「지우고 새로 시작」 — 설정의 「이 기기 지우기」와 같은 확인
 * 시트 · 같은 일([onWipe])이다. 「이름 다시 입력」(#1031 B)은 체인에 오른 적 없는 기기에만 있고(`HubUi.rechoose`), 누르면 허브가 `/v2/me` 로 다시 판정한다.
 * 「등록 정보 공유」는 시스템 공유이고, 받을 앱이 없으면 클립보드에 담는다. 운영자 CLI(`-add-device`)에 줄 JSON 은 접힌 줄에 그대로 있다.
 */
@Composable
fun EnrollScreen(ui: HubUi, phase: Phase.WaitingEnrollment, onSettings: () -> Unit, onWipe: () -> Unit, onRechoose: () -> Unit, onRetry: () -> Unit) {
    val colors = LocalHandeColors.current
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    var toast by remember { mutableStateOf<String?>(null) }
    var confirmWipe by rememberSaveable { mutableStateOf(false) }
    var confirmRechoose by rememberSaveable { mutableStateOf(false) }
    val taken = phase.mode == SelfService.EnrollMode.ID_TAKEN
    val sibling = phase.mode == SelfService.EnrollMode.SIBLING
    val json = phase.json
    val rows = remember(ui.fingerprint) { FingerprintRows.make(ui.fingerprint ?: "") }
    fun copyJson() {
        clipboard.setText(AnnotatedString(json))
        toast = Strings.copiedToast
    }

    StartScreen(
        step = 4, title = Strings.enrollTitle, line = if (taken) null else Strings.enrollStepLine, notice = toast, onNoticeShown = { toast = null },
        foot = {
            if (taken) {
                HandeButton(Strings.wipeAndRestart, Modifier.fillMaxWidth(), minHeight = 48.dp) { confirmWipe = true }
            } else {
                MainAndAside(
                    main = { place -> HandeButton(Strings.enrolledButton, place, minHeight = 48.dp, onClick = onRetry) },
                    aside = if (json.isEmpty()) null else ({ place ->
                        HandeButton(Strings.shareRegistration, place, ButtonKind.SECONDARY, minHeight = 48.dp, insetX = 14.dp) { shareText(context, json) { copyJson() } }
                    }),
                )
            }
            StartMore {
                if (taken) HandeTextButton(Strings.enrolledButton, onClick = onRetry)
                if (ui.rechoose && !taken) HandeTextButton(Strings.rechooseButton) { confirmRechoose = true }
                HandeTextButton(Strings.settingsButton, onClick = onSettings)
            }
        },
    ) {
        val device = withCode(AnnotatedString(Strings.deviceIdLabel), ui.deviceId ?: "-")
        if (taken) {
            WarnBox(AnnotatedString(Strings.enrollIdTaken))
            SheetHint(device)
        } else {
            SheetSection(Strings.fingerprintLabel) {
                FingerprintList(rows, Strings.fingerprintLabel)
                SheetHint(device)
            }
            Waiting(if (sibling) Strings.enrollWaitingSibling else Strings.enrollWaitingOperator, until = if (sibling) phase.expiresAt?.let(::clock) else null)
        }
        Tucked {
            if (!taken) SheetFold(Strings.onboardingMore) { SheetHint(if (sibling) Strings.enrollSiblingBody else "${Strings.enrollBody} ${Strings.enrollOperatorOnly}") }
            if (json.isNotEmpty()) {
                SheetFold(Strings.operatorInfo) {
                    Text(json, color = colors.text, fontSize = 13.sp, lineHeight = 20.sp, fontFamily = FontFamily.Monospace)
                    HandeButton(Strings.copyRegistration, kind = ButtonKind.SECONDARY) { copyJson() }
                }
            }
        }
    }
    if (confirmWipe) WipeSheet(onConfirm = { confirmWipe = false; onWipe() }, onClose = { confirmWipe = false })
    if (confirmRechoose) {
        RechooseSheet(ui.deviceId?.substringBefore('-') ?: "", onConfirm = { confirmRechoose = false; onRechoose() }, onClose = { confirmRechoose = false })
    }
}

/** 기다리는 줄: 움직임 없는 점 셋(#601 — 움직이는 점은 일하는 중으로 읽힌다)과 무엇을 기다리는지. 끝나는 시각만 적고 남은 시간은 세지 않는다. */
@Composable
private fun Waiting(text: String, until: String?) {
    val colors = LocalHandeColors.current
    Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) { for (agent in listOf(false, false, true)) SeatDot(agent, size = 8.dp) }
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(text, color = colors.text, fontSize = 16.sp, lineHeight = 23.sp, fontWeight = FontWeight.SemiBold)
            if (until != null) Text(Strings.enrollUntil(until), color = colors.text2, fontSize = 15.sp, lineHeight = 20.sp)
        }
    }
}

/** 접힌 줄은 누르는 자리(44)가 글보다 높다. 위아래로 10 씩 겹쳐 다른 조각과의 틈을 글자 기준으로 맞춘다. */
@Composable
private fun Tucked(content: @Composable ColumnScope.() -> Unit) = Column(
    Modifier.layout { measurable, constraints ->
        val lap = 10.dp.roundToPx()
        val placeable = measurable.measure(constraints)
        layout(placeable.width, (placeable.height - lap * 2).coerceAtLeast(0)) { placeable.place(0, -lap) }
    },
    content = content,
)

/** 주 단추가 남은 폭을 다 쓰고 옆 단추는 제 글만큼만. 큰 글자에서는 위아래로. */
@Composable
private fun MainAndAside(main: @Composable (Modifier) -> Unit, aside: (@Composable (Modifier) -> Unit)?) {
    if (aside == null || bigText()) {
        main(Modifier.fillMaxWidth())
        aside?.invoke(Modifier.fillMaxWidth())
    } else {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            main(Modifier.weight(1f))
            aside(Modifier)
        }
    }
}

// ---- 여는 중 · 열지 못함 ----

/** 「불을 피우는 중…」: 신원과 방을 읽고 처음 연결하는 동안. 둘러앉은 큰 둘레와 글뿐이고 움직임은 없다. */
@Composable
internal fun KindlingScreen() {
    Column(
        Modifier.fillMaxSize().safeDrawingPadding().padding(24.dp), verticalArrangement = Arrangement.spacedBy(26.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        BigRingArt(lit = true)
        Text(
            Strings.starting, color = LocalHandeColors.current.text, fontSize = 22.sp, lineHeight = 29.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
        )
    }
}

/** 열지 못함. 까닭은 운영자에게 보낼 기록이라 고정폭 칸에 담는다(길게 누르면 고를 수 있다). */
@Composable
internal fun FatalScreen(reason: String, onSettings: () -> Unit) {
    val colors = LocalHandeColors.current
    val shape = RoundedCornerShape(Hande.radiusM)
    StartScreen(
        step = null, title = Strings.fatalTitle, line = Strings.fatalLine,
        foot = { HandeButton(Strings.settingsButton, Modifier.fillMaxWidth(), ButtonKind.SECONDARY, minHeight = 48.dp, onClick = onSettings) },
    ) {
        SelectionContainer {
            Text(
                reason,
                Modifier.fillMaxWidth().background(colors.surface, shape).border(colors.lineWidth, colors.paneEdge, shape).padding(horizontal = 16.dp, vertical = 14.dp),
                color = colors.text, fontSize = 13.sp, lineHeight = 20.sp, fontFamily = FontFamily.Monospace,
            )
        }
    }
}
