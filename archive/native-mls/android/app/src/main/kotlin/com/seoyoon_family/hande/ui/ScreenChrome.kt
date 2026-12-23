// 화면 공용 조각: 한 줄 알림(`NoticeHost`) · 오류 카드(`ErrorCard`) · 「내 차례」 알약(`TurnPill`). 여러 화면이 같이 쓰므로 `internal`.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.ui.theme.HandeCard
import com.seoyoon_family.hande.ui.theme.HandeToast
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import kotlinx.coroutines.delay

/** 허브의 한 줄 알림(3초 뒤 지움). `SnackbarHostState` 큐 대신 상태 하나 — 알림은 최신 것 하나면 된다. 모양은 2차-A 토스트(`HandeToast`). */
@Composable
internal fun NoticeHost(notice: String?, onShown: () -> Unit) {
    if (notice != null) {
        LaunchedEffect(notice) { delay(3_000); onShown() }
        HandeToast(notice)
    }
}

/** 오류 카드(2차-A): 카드 자리에 위험 면 + 위험 선 + 1줄. */
@Composable
internal fun ErrorCard(text: String) {
    val colors = LocalHandeColors.current
    HandeCard(fill = colors.warnSoft, stroke = colors.warn, lineWidth = colors.warnLineWidth) { Text(text, color = colors.text, fontSize = 14.sp, lineHeight = 20.sp) }
}

/**
 * 「내 차례」 · 「답변 필요」 알약: 강조색 면에 굵은 글자 한 줄. 목록 · 카드 머리 · 도크가 같은 모양을 쓰고, 선택지의 「권장」은 색만 옅다([fill] · [line]).
 * 높이는 최소값이라 글자가 커지면 함께 자란다(고정하면 시스템 글자를 키운 기기에서 글자 아래가 잘린다).
 */
@Composable
internal fun TurnPill(
    text: String = Strings.choiceTurn, color: Color = LocalHandeColors.current.onAccent, fill: Color = LocalHandeColors.current.accent,
    line: Color = Color.Transparent,
) {
    Box(
        Modifier.heightIn(min = 24.dp).clip(CircleShape).background(fill).border(LocalHandeColors.current.lineWidth, line, CircleShape)
            .padding(horizontal = 9.dp, vertical = 3.dp),
        contentAlignment = Alignment.Center,
    ) { Text(text, color = color, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false) }
}
