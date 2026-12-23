// 「내 기기」와 「새 기기 승인」 시트(#574, 「A 둘레」 #1174). 웹 `ui.js` · iOS `DevicesView.swift` 와 짝이다. 기기 폐기는 Android 에 그 기능이 없어 없다.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.LastBaseline
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.AgentActors
import com.seoyoon_family.hande.core.CandidateUi
import com.seoyoon_family.hande.core.FingerprintRows
import com.seoyoon_family.hande.core.HubUi
import com.seoyoon_family.hande.core.SelfService
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.ButtonKind
import com.seoyoon_family.hande.ui.theme.HandeButton
import com.seoyoon_family.hande.ui.theme.LocalHandeColors

/**
 * 「내 기기」: 체인에 있는 내 기기 전부(이 기기 먼저)와 승인 담당 지정 · 해제(할 수 있을 때만). 승인을 기다리는 새 기기가 있으면 맨 위에 목록과 같은 카드가
 * 선다 — 설정의 「승인을 기다리는 새 기기가 있습니다」가 이리로 보낸다.
 */
@Composable
fun DevicesSheet(
    ui: HubUi, onClose: () -> Unit, onCompare: (String) -> Unit, onIgnore: (String) -> Unit, onGrant: (String) -> Unit, onRelease: (String) -> Unit,
    onNoticeShown: () -> Unit,
) {
    HandeSheet(Strings.devicesTitle, onClose, notice = ui.notice?.text, onNoticeShown = onNoticeShown) {
        for (c in ui.candidates) {
            key(c.deviceId) { CandidateCard(c, fill = LocalHandeColors.current.group, onCompare = { onCompare(c.deviceId) }, onIgnore = { onIgnore(c.deviceId) }) }
        }
        SheetHint(strong(Strings.devicesHint, Strings.registrarPill))
        val view = ui.devices
        if (view == null || view.devices.isEmpty()) {
            SheetHint(Strings.devicesEmpty)
        } else {
            SheetCard { for (d in view.devices) key(d.deviceId) { DeviceRow(d, onGrant, onRelease) } }
            if (view.devices.any { it.lastRegistrar }) SheetHint(Strings.lastRegistrarNote, small = true)
            if (!view.canSign) SheetHint(Strings.rolesCannotSign, small = true)
        }
    }
}

/** 기기 하나: 종류와 표지 · 승인 담당 단추, 기기 이름, 접어 둔 지문. */
@Composable
private fun DeviceRow(d: SelfService.DeviceRow, onGrant: (String) -> Unit, onRelease: (String) -> Unit) {
    val colors = LocalHandeColors.current
    val active = d.status == SelfService.STATUS_ACTIVE
    val title = Strings.deviceKind(d.deviceId) ?: AgentActors.personName(d.actor, LocalNicknames.current, LocalNicknameOwners.current)
    Column(Modifier.fillMaxWidth().sheetRule(colors).padding(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        SideOrBelow(
            main = {
                WrapRow(gap = 8.dp) {
                    Text(title, color = if (active) colors.text else colors.text2, fontSize = 16.sp, lineHeight = 23.sp, fontWeight = FontWeight.Bold)
                    if (d.isSelf) SheetPill(Strings.thisDevice, PillLook.LINE)
                    if (!active) SheetPill(Strings.statusRevoked, PillLook.DASHED)
                    if (d.registrar) SheetPill(Strings.registrarPill, PillLook.FILLED)
                }
            },
            end = {
                if (d.grant) RoleButton(Strings.grantButton) { onGrant(d.deviceId) }
                if (d.release) RoleButton(Strings.releaseButton, danger = true) { onRelease(d.deviceId) }
            },
        )
        Text(d.deviceId, color = colors.text, fontSize = 13.sp, lineHeight = 18.sp, fontFamily = FontFamily.Monospace)
        if (d.fingerprint.isNotEmpty()) {
            SheetFold(Strings.showFingerprint) {
                Text(SelfService.groupedFingerprint(d.fingerprint), color = colors.text2, fontSize = 13.sp, lineHeight = 20.sp, fontFamily = FontFamily.Monospace)
            }
        }
    }
}

@Composable
private fun RoleButton(text: String, danger: Boolean = false, onClick: () -> Unit) {
    val colors = LocalHandeColors.current
    HandeButton(text, kind = ButtonKind.SECONDARY, insetX = 14.dp, ink = if (danger) colors.warnText else null, onClick = onClick)
}

/** [end] 를 [main] 의 오른쪽 끝에 두고, 한 줄에 다 안 들어가면 아래로 내린다(큰 글자에서는 왼쪽, 아니면 오른쪽 끝). */
@Composable
private fun SideOrBelow(main: @Composable () -> Unit, end: @Composable () -> Unit) {
    val big = bigText()
    Layout(content = { Box { main() }; Box { end() } }, Modifier.fillMaxWidth()) { (left, right), constraints ->
        val gap = 8.dp.roundToPx()
        val least = 30.dp.roundToPx()
        val loose = Constraints(maxWidth = constraints.maxWidth)
        val words = left.measure(loose)
        val button = right.measure(loose)
        val whole = constraints.maxWidth
        if (button.width == 0 || words.width + gap + button.width <= whole) {
            val high = maxOf(words.height, button.height, least)
            layout(whole, high) {
                words.place(0, (high - words.height) / 2)
                button.place(whole - button.width, (high - button.height) / 2)
            }
        } else {
            val below = words.height + gap
            layout(whole, below + button.height) {
                words.place(0, 0)
                button.place(if (big) 0 else whole - button.width, below)
            }
        }
    }
}

// ---- 새 기기 승인 ----

/**
 * 지문 맞춰 보기 → 승인. 「대충 승인」을 막는 세 겹: 등록 화면과 같은 여덟 줄을 줄마다 직접 눌러 표시하고(다 누르기 전에는 「승인」이 꺼져 있다),
 * 경고가 늘 보이고, 「다릅니다」가 같은 높이에 있다.
 * 승인은 `DeviceHub.approve`(코어가 지문을 다시 계산해 다르면 거부). 결과: 누른 뒤 후보가 목록에서 사라지면 승인됨(허브가 승인 뒤 제거), 바쁨이 끝났는데
 * 남아 있으면 실패(까닭은 `message`). 「다릅니다」 = 후보를 숨기고(`dismissCandidate`) 진단 기록을 복사하게 한다.
 * 누른 표시는 회전하면 비워진다(`remember`) — 다시 맞춰 보게 하는 쪽이 안전하다.
 */
@Composable
fun ApproveSheet(ui: HubUi, deviceId: String, onApprove: (String) -> Unit, onIgnore: (String) -> Unit, onClose: () -> Unit, onNoticeShown: () -> Unit) {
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
            sawBusy -> { submitted = false; sawBusy = false } // 바쁨이 끝났는데 남아 있다 = 실패(사유는 후보의 message)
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

    val comparing = outcome == null
    // 낮은 화면과 큰 글자에서는 지문 칸만 밀면 한두 줄밖에 안 보인다 — 본문 전체를 민다.
    val inner = comparing && LocalConfiguration.current.screenHeightDp > SHEET_LOW && !bigText()
    HandeSheet(
        Strings.candidatesTitle, onClose, scrolls = !inner, tail = if (comparing) 4.dp else 12.dp, notice = ui.notice?.text ?: toast,
        onNoticeShown = {
            toast = null
            onNoticeShown()
        },
        foot = { close ->
            when (outcome) {
                "approved" -> HandeButton(Strings.approveConfirmButton, Modifier.fillMaxWidth(), minHeight = 48.dp, onClick = close)
                "rejected" -> HandeButton(Strings.copyDiagnosticsButton, Modifier.fillMaxWidth(), ButtonKind.SECONDARY, minHeight = 48.dp) {
                    clipboard.setText(AnnotatedString(diagnostics()))
                    toast = Strings.copiedToast
                }
                else -> Decide(
                    candidate?.message, rows.size, allTicked, busy, onLater = close,
                    onApprove = {
                        submitted = true
                        sawBusy = false
                        onApprove(deviceId)
                    },
                    onDiffers = {
                        outcome = "rejected"
                        onIgnore(deviceId)
                    },
                )
            }
        },
    ) {
        when (outcome) {
            "approved" -> SheetState(Strings.approvedTitle(deviceId), Strings.approvedBody)
            "rejected" -> SheetState(Strings.rejectedTitle, Strings.rejectedBody(deviceId))
            else -> {
                if (info != null) Newcomer(info)
                Progress(if (allTicked) Strings.approveAllMatched else Strings.approveProgress(ticked.size, rows.size))
                FingerprintList(
                    rows, Strings.candidateFingerprintLabel,
                    if (inner) Modifier.weight(1f, fill = false).heightIn(min = 136.dp).verticalScroll(rememberScrollState()) else Modifier,
                    ticked = ticked, enabled = !busy,
                ) { i -> ticked = if (i in ticked) ticked - i else ticked + i }
            }
        }
    }
}

/** 누구의 어떤 기기가 언제 요청했고 언제까지인지(아는 시각만). */
@Composable
private fun Newcomer(c: CandidateUi) {
    val colors = LocalHandeColors.current
    val owner = Strings.deviceOwner(AgentActors.personName(c.actor, LocalNicknames.current, LocalNicknameOwners.current), c.deviceId)
    Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(withCode(strong(owner, owner), c.deviceId), color = colors.text, fontSize = 16.sp, lineHeight = 24.sp)
        Strings.candidateTimes(c.createdAt?.let(::clock), c.expiresAt?.let(::clock))?.let { Text(it, color = colors.text2, fontSize = 15.sp, lineHeight = 22.sp) }
    }
}

/** 무엇을 하면 되는지와, 오른쪽 아래에 몇 줄을 맞췄는지. */
@Composable
private fun Progress(done: String) {
    val colors = LocalHandeColors.current
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(
            Strings.approveCompareTitle, Modifier.weight(1f).alignBy(LastBaseline), color = colors.text, fontSize = 16.sp, lineHeight = 23.sp,
            fontWeight = FontWeight.SemiBold,
        )
        Text(done, Modifier.alignBy(LastBaseline), color = colors.text2, fontSize = 15.sp, lineHeight = 22.sp)
    }
}

/** 단추 줄: 늘 보이는 경고 · 실패한 까닭 · 「승인」 · 「다릅니다」와 「나중에」. 눕힌 폰에서는 단추 셋이 한 줄에 선다. */
@Composable
private fun Decide(
    failed: String?, total: Int, matched: Boolean, busy: Boolean, onLater: () -> Unit, onApprove: () -> Unit, onDiffers: () -> Unit,
) {
    val height = LocalConfiguration.current.screenHeightDp
    val under = when {
        height <= SHEET_LOW -> 0.dp
        LocalHandeColors.current.isDay -> 10.dp // 굵은 선만큼 줄여 390×844 에서 여덟 줄이 다 보인다
        else -> 16.dp
    }
    WarnBox(AnnotatedString(Strings.approveWarning), Modifier.padding(bottom = under))
    failed?.let { SheetFailure(it) }
    val short = total > 0 && !matched
    val approve: @Composable (Modifier) -> Unit = { place ->
        HandeButton(
            if (busy) Strings.approving else if (short) Strings.approveDisabled(total) else Strings.approveConfirm, place, enabled = matched && !busy, minHeight = 48.dp,
            label = if (short && !busy) Strings.approveDisabledAccessibility(total) else null, onClick = onApprove,
        )
    }
    val differs: @Composable (Modifier) -> Unit = { place ->
        HandeButton(Strings.approveMismatchButton, place, ButtonKind.DANGER, enabled = !busy, minHeight = 48.dp, onClick = onDiffers)
    }
    val later: @Composable (Modifier) -> Unit = { place ->
        HandeButton(Strings.approveLaterButton, place, ButtonKind.SECONDARY, enabled = !busy, minHeight = 48.dp, onClick = onLater)
    }
    if (height <= SHEET_LYING && !bigText()) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            approve(Modifier.weight(1.6f))
            differs(Modifier.weight(1f))
            later(Modifier.weight(1f))
        }
    } else {
        approve(Modifier.fillMaxWidth())
        ButtonPair(first = differs, second = later)
    }
}
