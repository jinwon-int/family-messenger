// 로컬 알림(#904 D): 채널 하나(「새 메시지 알림」), 방마다 알림 하나(같은 방의 새 글은 앞 알림을 갈아 끼운다). 누르면 앱이 열린다.
// 잠금화면 표시는 시스템 설정을 따른다(기본 `VISIBILITY_PRIVATE` — 사용자가 「민감한 내용 숨기기」를 켜면 시스템이 가린다).
// Android 13+ 에서 알림 권한이 없으면 조용히 건너뛴다(권한은 `MainActivity` 가 한 번 묻는다).
package com.seoyoon_family.hande.push

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.seoyoon_family.hande.MainActivity
import com.seoyoon_family.hande.R
import com.seoyoon_family.hande.core.AgentActors
import com.seoyoon_family.hande.core.PushWake
import com.seoyoon_family.hande.core.Strings

object PushNotifier {
    private const val TAG = "hande.push"
    private const val CHANNEL = "messages"

    fun show(context: Context, target: PushWake.Target, notice: PushWake.Notice) {
        if (notice is PushWake.Notice.None) return
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            Log.i(TAG, "notification skipped: permission not granted")
            return
        }
        val manager = NotificationManagerCompat.from(context)
        ensureChannel(context)
        val (title, text) = when (notice) {
            // #1077: 사람은 릴레이 닉네임 → 기본 표 → actor. 표는 허브가 만들어질 때 `Settings.nicknames` 캐시에서 채운 `AgentActors.nicknames`
            // (FCM 깨움도 같은 프로세스 — `awaitPush` 가 허브를 먼저 만든다). v1.1: 봇(에이전트·알림 봇)은 주인이 정한 이름(주인 표
            // `AgentActors.nicknameOwners` — `Settings.nicknameOwners` 캐시에 있을 때만) → 고정 이름. 방 이름(아래 subText)도 같은 규칙.
            is PushWake.Notice.Message -> AgentActors.displayName(notice.sender) to notice.text
            else -> Strings.pushGenericTitle to Strings.pushGenericBody
        }
        val open = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_hande)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setSubText(AgentActors.roomLabel(target.room))
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(open)
        try {
            manager.notify(target.room.hashCode(), builder.build())
        } catch (e: SecurityException) {
            Log.w(TAG, "notify refused: ${e.javaClass.simpleName}")
        }
    }

    /** 앱이 앞으로 나오면 떠 있던 메시지 알림을 걷는다(목록·대화에서 바로 본다). */
    fun clearAll(context: Context) {
        runCatching { NotificationManagerCompat.from(context).cancelAll() }
    }

    private fun ensureChannel(context: Context) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL) != null) return
        nm.createNotificationChannel(NotificationChannel(CHANNEL, Strings.pushChannelName, NotificationManager.IMPORTANCE_HIGH))
    }
}
