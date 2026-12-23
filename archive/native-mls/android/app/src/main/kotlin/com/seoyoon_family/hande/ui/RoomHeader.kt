// 방 머리와 그 아래 안내 띠(「A 둘레」, #1174). 치수는 웹 styles.css 「방 머리」의 폰 값이고, 가로 2단만 그 PC 값이다.
// 멤버 수 · 초대 · 알림 끄기는 두지 않는다 — Android 에 그 데이터와 기능이 없다.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ScaffoldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.RoomBoard
import com.seoyoon_family.hande.core.RoomRing
import com.seoyoon_family.hande.core.RoomUi
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.HandeLine
import com.seoyoon_family.hande.ui.theme.HandeLineIcon
import com.seoyoon_family.hande.ui.theme.HandeTool
import com.seoyoon_family.hande.ui.theme.LocalHandeColors

/**
 * 방 머리: 뒤로 · 둘레 표지 · 이름과 부제. [onBack] 이 null 이면 가로 2단이다(목록이 옆에 있어 뒤로 단추가 없고 조금 더 높다). [me] = 이 기기.
 * 부제는 연결 중 > 멈춤이나 닫힘 > 어떤 방인지의 차례로 하나만 보인다.
 */
@Composable
internal fun RoomHeader(room: RoomUi, connecting: Boolean, me: String, onBack: (() -> Unit)?) {
    val colors = LocalHandeColors.current
    val paned = onBack == null
    Column(Modifier.background(colors.bg)) {
        Row(
            Modifier
                .fillMaxWidth()
                .windowInsetsPadding(ScaffoldDefaults.contentWindowInsets.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Top))
                .heightIn(min = if (paned) 68.dp else 60.dp)
                .padding(start = if (paned) 28.dp else 4.dp, end = if (paned) 20.dp else 14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (onBack != null) HandeTool(HandeLine.BACK, Strings.back, Modifier.padding(end = 2.dp), color = colors.text, icon = 24.dp, onClick = onBack)
            // 목록의 이 방과 같은 상태(#1233). 열어 둔 방은 읽은 것이라 새 글이 없다.
            val status = rememberStanding(room, System::currentTimeMillis).status(unread = false)
            RoomMark(room, remember(room.senders, me) { RoomRing.seats(room.senders, me) }, if (paned) 40.dp else 38.dp, RoomBoard.mark(status))
            Column(Modifier.weight(1f).padding(start = 11.dp, top = 8.dp, bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                Text(
                    roomTitle(room.room), Modifier.semantics { heading() }, color = colors.text, fontSize = 16.sp, lineHeight = 21.sp, fontWeight = FontWeight.Bold,
                    maxLines = if (bigText()) 2 else 1, overflow = TextOverflow.Ellipsis,
                )
                val kind = remember(room.senders) { RoomBoard.roomKind(room.senders) }
                val note = if (connecting) Strings.connecting else room.halted?.let(Strings::roomOutState) ?: Strings.roomSubtitle(kind)
                if (note != null) Text(note, color = colors.text2, fontSize = 13.sp, lineHeight = 18.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        HorizontalDivider(thickness = colors.lineWidth, color = colors.line)
    }
}

/** 릴레이와 어긋난 방의 띠(#942 2번 · #813 2단계): 어긋난 동안 계속 보인다. 첫 문장이 일어난 일이라 굵게 쓴다. */
@Composable
internal fun RoomNoticeStrip(text: String, paned: Boolean) {
    val end = text.indexOf(". ").let { if (it < 0) text.length else it + 1 }
    RoomStrip(
        buildAnnotatedString {
            append(text)
            addStyle(SpanStyle(fontWeight = FontWeight.SemiBold), 0, end)
        },
        paned,
    )
}

/** 멈춘 방의 띠: 무슨 일인지 쉬운 말로 적고, 운영자에게 보낼 사유 코드는 「자세히」 안에 둔다. 닫힌 방은 입력줄 자리의 안내([RoomClosedNote])가 말한다. */
@Composable
internal fun RoomHaltStrip(reason: String, paned: Boolean) {
    var open by rememberSaveable(reason) { mutableStateOf(false) }
    val text = buildAnnotatedString {
        withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(Strings.haltedDeviceTitle) }
        append("\n${Strings.haltedReason(reason)} ${Strings.haltedReadable}")
    }
    RoomStrip(text, paned) {
        Disclosure(if (open) Strings.onboardingLess else Strings.onboardingMore, open) { open = !open }
        if (open) {
            val colors = LocalHandeColors.current
            Column(Modifier.padding(start = 22.dp, bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(Strings.haltedCode(reason), color = colors.text2, fontSize = 13.sp, lineHeight = 20.sp, fontFamily = FontFamily.Monospace)
                Text(Strings.haltedDeviceHint, color = colors.text2, fontSize = 15.sp, lineHeight = 23.sp)
            }
        }
    }
}

/** 대화 위의 띠: 느낌표와 글, 아래에만 위험 선. 글자가 커져도 대화가 밀려나지 않게 높이를 묶고, 넘치면 그 안에서 민다. */
@Composable
private fun RoomStrip(text: AnnotatedString, paned: Boolean, more: @Composable ColumnScope.() -> Unit = {}) {
    val colors = LocalHandeColors.current
    Column(Modifier.background(colors.warnSoft)) {
        Row(
            Modifier.padding(horizontal = roomSide(paned)).readingColumn().heightIn(max = 300.dp).verticalScroll(rememberScrollState())
                .padding(horizontal = if (paned) 4.dp else 2.dp, vertical = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(11.dp),
        ) {
            HandeLineIcon(HandeLine.ALERT, Modifier.padding(top = 1.dp), color = colors.warnText)
            Column(Modifier.weight(1f)) {
                Text(text, color = colors.text, fontSize = 15.sp, lineHeight = 23.sp)
                more()
            }
        }
        HorizontalDivider(thickness = colors.warnLineWidth, color = colors.warn)
    }
}
