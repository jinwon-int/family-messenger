// FCM 수신(#904 D). 릴레이가 보내는 것은 data-only `{room, seq}` 뿐이다(#904 G3) — 본문·보낸 사람은 싣지 않는다.
// 깨어나면 허브가 그 방을 받아 복호화하기를 기다렸다가(`DeviceHub.awaitPush`), 저장된 대화에서 고른 내용으로 로컬 알림을 띄운다.
// 받지 못하거나 복호화하지 못하면 「새 메시지」 일반 알림(#338 §4 D — 알림은 빠뜨리지 않는다). 화면이 앞에 있으면 띄우지 않는다.
// `onMessageReceived` 는 작업 스레드에서 불리고 20초 안에 끝나야 한다 — 기다림은 `DeviceHub.PUSH_WAIT_MS`(15초)까지.
package com.seoyoon_family.hande.push

import android.util.Log
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import com.seoyoon_family.hande.HandeApp
import com.seoyoon_family.hande.core.PushWake
import kotlinx.coroutines.runBlocking

class HandeMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        (application as HandeApp).hub.onPushToken(token)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        val app = application as HandeApp
        val target = PushWake.parse(message.data)
        if (target == null) {
            Log.w(TAG, "ignored: not a {room, seq} wake-up")
            return
        }
        if (app.hub.foreground) {
            app.hub.start() // 화면이 앞에 있다 — 루프가 받아 화면에 바로 보인다
            return
        }
        val notice = try {
            runBlocking { app.hub.awaitPush(target) }
        } catch (e: RuntimeException) {
            Log.w(TAG, "wake: ${e.javaClass.simpleName}")
            PushWake.Notice.Generic
        }
        PushNotifier.show(this, target, notice)
    }

    private companion object {
        const val TAG = "hande.push"
    }
}
