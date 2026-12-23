// 화면 공용 조각(#1047 B-2 1단계 — `Screens.kt` 에서 그대로 옮김, 동작 무변경): 투명 앱바(`HandeTopBar`) · 앱바 뒤로/닫기 버튼 · 한 줄 알림(`NoticeHost`) ·
//   오류 카드(`ErrorCard`) · 작은 표지·목록 알약(`Pill` · `ListPill`). 여러 화면이 같이 쓰므로 `internal`.
package com.seoyoon_family.hande.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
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
import com.seoyoon_family.hande.ui.theme.HandeIcons
import com.seoyoon_family.hande.ui.theme.HandeToast
import com.seoyoon_family.hande.ui.theme.LocalHandeColors
import kotlinx.coroutines.delay

/** 투명 앱바 — 화면 바탕이 그대로 보인다. 제목 색은 테마(onSurface = 본문 글자색). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun HandeTopBar(title: @Composable () -> Unit, navigationIcon: @Composable () -> Unit = {}, actions: @Composable RowScope.() -> Unit = {}) {
    TopAppBar(
        title = title, navigationIcon = navigationIcon, actions = actions,
        colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent, scrolledContainerColor = Color.Transparent),
    )
}

/** 앱바 왼쪽 아이콘 버튼(뒤로 arrow_back / 닫기 close) 48dp — 글리프는 `HandeIcons`(아이콘 라이브러리 의존 없음). */
@Composable
internal fun BackButton(onClick: () -> Unit) {
    val colors = LocalHandeColors.current
    IconButton(onClick = onClick) { Icon(HandeIcons.back(colors.text), contentDescription = Strings.back, tint = Color.Unspecified) }
}

@Composable
internal fun CloseButton(onClick: () -> Unit) {
    val colors = LocalHandeColors.current
    IconButton(onClick = onClick) { Icon(HandeIcons.close(colors.text2), contentDescription = Strings.close, tint = Color.Unspecified) }
}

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

/** 작은 표지: 테두리만(이 기기 · 폐기됨) 또는 채움(승인 담당). */
@Composable
internal fun Pill(text: String, color: Color, fill: Color = Color.Transparent, stroke: Color = Color.Transparent) {
    val width = LocalHandeColors.current.lineWidth
    Text(
        text, Modifier.clip(CircleShape).background(fill).border(width, stroke, CircleShape).padding(horizontal = 8.dp, vertical = 3.dp),
        color = color, fontSize = 11.sp, fontWeight = FontWeight.SemiBold,
    )
}

/**
 * 대화 목록 행의 알약(「새 글」·「답변 필요」): 면 색 + 12 굵은 글자 한 줄.
 * 높이를 20dp 로 고정하면 시스템 글자 크기를 키운 기기(예: 1.3배)에서 글자가 20dp 를 넘어 아래가 잘린다 —
 * 20dp 는 **최소** 높이로만 두고 글자에 맞춰 자라게 한다. 모서리는 높이의 절반(`CircleShape`)이라 자라도 알약 모양이다.
 */
@Composable
internal fun ListPill(label: String, fill: Color, text: Color, line: Color? = null) {
    val width = LocalHandeColors.current.lineWidth
    Box(
        Modifier
            .heightIn(min = 20.dp)
            .clip(CircleShape)
            .background(fill)
            .then(if (line != null) Modifier.border(width, line, CircleShape) else Modifier)
            .padding(horizontal = 7.dp, vertical = 1.dp),
        contentAlignment = Alignment.Center,
    ) { Text(label, color = text, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false) }
}
