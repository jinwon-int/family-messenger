// Dialog 의 창 설정: 전체 화면 보기(사진 · PDF, #698)와 시트([SheetWindow], #1174)를 화면 끝까지 편다.
package com.seoyoon_family.hande.ui

import android.graphics.Color
import android.os.Build
import android.view.KeyEvent
import android.view.WindowManager
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat

/**
 * Dialog 내용의 맨 앞에서 부른다. 고7(Android 13) 실측: `DialogProperties(decorFitsSystemWindows = false)` 만으로는
 * 창 **자리**가 바뀌지 않았다 — 창 크기는 화면 전체(1264×1680)인데 시스템이 창을 상태 표시줄 아래(`fitTypes =
 * STATUS_BARS NAVIGATION_BARS`, 영역 y 83~1680)에 놓아 아래 83 px(버튼 줄)가 잘렸다. Android 15+ 는 앱 창이 원래
 * 화면 끝까지라 탭(Android 17)에서는 드러나지 않았다. 그래서 창이 시스템 막대에 맞추지 않게(`fitInsetsTypes = 0`,
 * Android 11 미만은 `FLAG_LAYOUT_NO_LIMITS`) 하고, 막대는 내용 쪽 `safeDrawingPadding()` 이 피한다.
 */
@Composable
internal fun EdgeToEdgeDialogWindow() {
    val view = LocalView.current
    SideEffect {
        val window = (view.parent as? DialogWindowProvider)?.window ?: return@SideEffect
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val attrs = window.attributes
            if (attrs.fitInsetsTypes != 0) {
                attrs.fitInsetsTypes = 0
                window.attributes = attrs
            }
        } else {
            window.addFlags(WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS)
        }
    }
}

/**
 * 시트의 창(`HandeSheet`). `DialogProperties(usePlatformDefaultWidth = true, decorFitsSystemWindows = false)` 와 함께 쓴다 — 거짓이면 Compose 가 창을 내용의
 * 크기로 줄이는데, 그 크기의 끝인 `screenHeightDp` 는 Android 14 까지 시스템 막대를 뺀 값이라 시트가 화면 아래에 닿지 못한다.
 * 시스템이 까는 그늘과 여닫는 움직임은 끈다(시트가 스스로 그린다 — 낮불에는 둘 다 없다). 자판은 창을 밀지 않고 인셋으로만 알린다.
 * [lightBars] = 막대의 글자를 어둡게. 창이 화면을 다 덮으면 막대의 글자색도 이 창이 정하므로 뒤의 화면과 같은 규칙으로 맞춘다. Compose 의 Dialog 창에는
 * `FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS` 가 없어, 그대로 두면 시스템이 막대를 불투명한 것으로 보고 글자를 늘 희게 그린다(낮불에서 시계가 안 보였다).
 * 그래서 막대의 바탕을 이 창이 맡고 투명하게 둔다. [onEscape] = 하드웨어 Esc.
 */
@Composable
internal fun SheetWindow(lightBars: Boolean, onEscape: () -> Unit) {
    val view = LocalView.current
    val escape by rememberUpdatedState(onEscape)
    SideEffect {
        val window = (view.parent as? DialogWindowProvider)?.window ?: return@SideEffect
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.setLayout(WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT)
        window.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
        window.setWindowAnimations(0)
        // Android 11 미만은 Compose 가 `SOFT_INPUT_ADJUST_RESIZE` 를 걸어 둔다(그래야 자판의 높이가 인셋으로 온다).
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val attrs = window.attributes
            if (attrs.fitInsetsTypes != 0) {
                attrs.fitInsetsTypes = 0
                window.attributes = attrs
            }
            window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING)
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS)
        @Suppress("DEPRECATION") // Android 15 부터는 늘 투명하고, 그 앞에서만 듣는다.
        window.run {
            statusBarColor = Color.TRANSPARENT
            navigationBarColor = Color.TRANSPARENT
        }
        WindowCompat.getInsetsController(window, window.decorView).run {
            isAppearanceLightStatusBars = lightBars
            isAppearanceLightNavigationBars = lightBars
        }
        // Android 9 부터 Esc 는 대화상자의 「취소」인데 Compose 1.7 의 Dialog 는 취소를 무시한다. 뒤로와 같은 일을 하게 한다.
        (window.callback as? android.app.Dialog)?.setOnKeyListener { _, code, event ->
            if (code == KeyEvent.KEYCODE_ESCAPE && event.action == KeyEvent.ACTION_UP && !event.isCanceled) escape()
            code == KeyEvent.KEYCODE_ESCAPE
        }
    }
}
