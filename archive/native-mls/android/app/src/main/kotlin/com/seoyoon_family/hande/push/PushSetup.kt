// 알림(#904 D) 앱 계층 — Firebase 를 아는 곳은 이 패키지(`push/`)뿐이다. 허브(`DeviceHub`)·순수 로직(`core/Push*`)은 Firebase 를 모른다.
// Firebase 설정은 `google-services.json`·Gradle 플러그인 대신 `BuildConfig.FCM_*`(Gradle 속성/환경 변수 `HANDE_FCM_*`)로 받아 직접 초기화한다 —
// 값이 없는 빌드(CI 기본·로컬)는 푸시가 꺼진 채 전과 똑같이 돈다(토큰을 받지 않고, 릴레이에 등록하지 않는다).
// 자동 초기화는 끈다(매니페스트 `firebase_messaging_auto_init_enabled=false`): 기기가 릴레이에 등록돼 준비 단계가 된 뒤에만 토큰을 받는다.
package com.seoyoon_family.hande.push

import android.util.Log
import androidx.core.app.NotificationManagerCompat
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.installations.FirebaseInstallations
import com.google.firebase.messaging.FirebaseMessaging
import com.seoyoon_family.hande.BuildConfig
import com.seoyoon_family.hande.HandeApp

object PushSetup {
    private const val TAG = "hande.push"

    /** 이 빌드에 Firebase 설정 네 값이 모두 들어 있나. */
    fun configured(): Boolean =
        BuildConfig.FCM_PROJECT_ID.isNotEmpty() && BuildConfig.FCM_APP_ID.isNotEmpty() &&
            BuildConfig.FCM_API_KEY.isNotEmpty() && BuildConfig.FCM_SENDER_ID.isNotEmpty()

    /** `HandeApp.onCreate` 에서 한 번. 설정이 없으면 아무것도 하지 않는다. */
    fun init(app: HandeApp) {
        if (!configured()) {
            Log.i(TAG, "push off: no Firebase settings in this build")
            return
        }
        try {
            if (FirebaseApp.getApps(app).isEmpty()) {
                FirebaseApp.initializeApp(
                    app,
                    FirebaseOptions.Builder()
                        .setProjectId(BuildConfig.FCM_PROJECT_ID)
                        .setApplicationId(BuildConfig.FCM_APP_ID)
                        .setApiKey(BuildConfig.FCM_API_KEY)
                        .setGcmSenderId(BuildConfig.FCM_SENDER_ID)
                        .build(),
                )
            }
        } catch (e: RuntimeException) {
            Log.w(TAG, "push off: Firebase init failed: ${e.javaClass.simpleName}")
            return
        }
        // 방침 4-3 B안: 알림이 꺼진 기기는 FCM 에 등록하지 않는다(Android 13+ 권한·12 이하 앱 알림 설정 모두 이 한 줄로 본다).
        app.hub.pushAllowed = { NotificationManagerCompat.from(app).areNotificationsEnabled() }
        app.hub.onPushTokenWanted = { fetchToken(app) }
        app.hub.onPushTokenUnwanted = { deleteToken(); deleteInstallation() }
        app.hub.onDeviceWiped = { deleteToken(); deleteInstallation() }
    }

    /** 준비 단계의 허브가 청할 때: 지금 토큰을 받아 허브에 넘긴다(Google Play 서비스가 없으면 실패 — 푸시 없이 계속). */
    private fun fetchToken(app: HandeApp) {
        if (!NotificationManagerCompat.from(app).areNotificationsEnabled()) return // B안: 알림이 꺼져 있으면 토큰을 받지 않는다
        try {
            FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
                if (task.isSuccessful) app.hub.onPushToken(task.result)
                else Log.w(TAG, "token: ${task.exception?.javaClass?.simpleName ?: "failed"}")
            }
        } catch (e: RuntimeException) {
            Log.w(TAG, "token: ${e.javaClass.simpleName}")
        }
    }

    /** 이 기기 지우기 뒤: 기기의 FCM 토큰도 지운다(다음 설정은 새 토큰). */
    private fun deleteToken() {
        try {
            FirebaseMessaging.getInstance().deleteToken()
        } catch (e: RuntimeException) {
            Log.w(TAG, "delete token: ${e.javaClass.simpleName}")
        }
    }

    /** Firebase 설치 ID(FID)도 지운다 — Google 은 고객이 지우라고 할 때까지 FID 를 둔다(Privacy and Security in Firebase). */
    private fun deleteInstallation() {
        try {
            FirebaseInstallations.getInstance().delete()
        } catch (e: RuntimeException) {
            Log.w(TAG, "delete installation: ${e.javaClass.simpleName}")
        }
    }
}
