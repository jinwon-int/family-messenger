// #698: 전체 화면 보기 Dialog(사진 · PDF)를 화면 끝까지 펴는 창 설정.
package com.seoyoon_family.hande.ui

import android.os.Build
import android.view.WindowManager
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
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
