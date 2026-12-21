// 앱 Activity 하나(`singleTask`): 가족 로그인 콜백 `hande://auth#…` 은 새 인스턴스가 아니라 `onNewIntent` 로 들어온다(브라우저에서 앱으로 복귀, #338 B2).
// 프로세스가 죽은 뒤 콜백이 오면 `onCreate` 의 intent 로 온다 — 두 경로 모두 `DeviceHub.completeLogin` 으로.
// 테마(한데 디자인 1차): `Settings.theme` 의 밤/낮불을 `HandeTheme` 로 제공하고, edge-to-edge 시스템 바 아이콘 색도 모드를 따른다(밤 = 밝은 아이콘, 낮불 = 어두운 아이콘).
package com.seoyoon_family.hande

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import com.seoyoon_family.hande.core.AppLogin
import com.seoyoon_family.hande.core.HandeThemeMode
import com.seoyoon_family.hande.push.PushNotifier
import com.seoyoon_family.hande.push.PushSetup
import com.seoyoon_family.hande.ui.HandeRoot
import com.seoyoon_family.hande.ui.theme.HandeTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val app = application as HandeApp
        val initialMode = HandeThemeMode.fromKey(app.settings.theme)
        applyEdgeToEdge(initialMode)
        app.hub.start()
        setContent {
            var mode by remember { mutableStateOf(initialMode) }
            // 설정에서 바꾸면 시스템 바 아이콘 색도 따라간다(enableEdgeToEdge 는 다시 불러도 된다). 시스템 따라가기는 기기 다크 설정으로 푼 모드로.
            val systemDark = isSystemInDarkTheme()
            LaunchedEffect(mode, systemDark) { applyEdgeToEdge(mode.resolved(systemDark)) }
            HandeTheme(mode) {
                HandeRoot(app.hub, themeMode = mode, onThemeMode = { mode = it; app.settings.theme = it.key })
            }
        }
        handleCallback(intent)
        maybeAskNotifications(app)
    }

    /**
     * 알림 권한을 한 번만 묻는다(#904 D): Android 13+ · Firebase 설정이 든 빌드 · 처음 설정을 마친 기기에서만.
     * 거절하면 다시 묻지 않는다 — 다시 켜기는 시스템 설정의 앱 알림에서. 결과는 `onRequestPermissionsResult` 가 허브에 알린다(방침 4-3 B안: 거절이면 FCM 에 등록하지 않는다 · 앱은 그대로 돈다).
     * ActivityResult API 대신 기본 `requestPermissions` 를 쓴다: FCM 이 끌어오는 옛 `androidx.fragment` 때문에 릴리스 lint 가 막고
     * (InvalidFragmentVersionForActivityResult), 결과를 쓰지 않는 요청 하나를 위해 의존성을 늘리지 않는다.
     */
    private fun maybeAskNotifications(app: HandeApp) {
        if (Build.VERSION.SDK_INT < 33 || !PushSetup.configured() || !app.settings.isConfigured || app.settings.notificationsAsked) return
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
        app.settings.notificationsAsked = true
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFICATIONS)
    }

    /** 투명 시스템 바 + 모드별 아이콘 색(낮불 · 볕 = 밝은 바탕의 어두운 아이콘). 배경은 Compose 의 `CampfireBackground` 가 화면 끝까지 그린다. */
    private fun applyEdgeToEdge(mode: HandeThemeMode) {
        val transparent = android.graphics.Color.TRANSPARENT
        val light = mode == HandeThemeMode.DAY || mode == HandeThemeMode.SUN
        val style = if (light) SystemBarStyle.light(transparent, transparent) else SystemBarStyle.dark(transparent)
        enableEdgeToEdge(statusBarStyle = style, navigationBarStyle = style)
    }

    /** 전면 복귀(#715 room-order 규칙 1): 방 순서를 다시 묻는다 — 60초 간격·준비 단계 여부는 허브가 본다(네트워크는 IO). */
    override fun onResume() {
        super.onResume()
        (application as HandeApp).hub.onForeground()
        (application as HandeApp).hub.recheckPush() // B안: 시스템 설정에서 알림을 껐다 켰을 수 있다
        PushNotifier.clearAll(this) // #904 D: 앞으로 나오면 떠 있던 메시지 알림을 걷는다
    }

    override fun onPause() {
        super.onPause()
        (application as HandeApp).hub.onBackground()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleCallback(intent)
    }

    /** 알림 권한 응답(B안): 허용이면 이제 FCM 에 등록하고, 거절이면 등록하지 않는다. */
    @Deprecated("기본 requestPermissions 의 결과 — ActivityResult API 를 쓰지 않는 이유는 maybeAskNotifications 주석")
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_NOTIFICATIONS) (application as HandeApp).hub.recheckPush()
    }

    private fun handleCallback(intent: Intent?) {
        val data = intent?.data ?: return
        if (intent.action != Intent.ACTION_VIEW || data.scheme?.lowercase() != AppLogin.CALLBACK_SCHEME) return
        (application as HandeApp).hub.completeLogin(data.toString())
        intent.data = null // 회전·재생성 때 같은 콜백을 두 번 처리하지 않는다
    }

    private companion object {
        /** `requestPermissions` 요청 번호 — `onRequestPermissionsResult` 에서 이 요청의 결과를 가린다. */
        const val REQUEST_NOTIFICATIONS = 904
    }
}
