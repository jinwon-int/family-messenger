// 앱 프로세스 1개 = 단일 작성자(HOST-CONTRACT §1). 허브는 프로세스 수명.
package com.seoyoon_family.hande

import android.app.Application
import com.seoyoon_family.hande.core.DeviceHub
import com.seoyoon_family.hande.core.KeystoreSealer
import com.seoyoon_family.hande.core.Settings
import com.seoyoon_family.hande.push.PushSetup

class HandeApp : Application() {
    val sealer by lazy { KeystoreSealer() }
    val settings by lazy { Settings(this, sealer) }
    val hub by lazy { DeviceHub(this, settings, sealer) }

    override fun onCreate() {
        super.onCreate()
        // 알림(#904 D): Firebase 설정이 든 빌드에서만 켜진다. FCM 이 앱을 깨울 때도 Activity 없이 여기부터 온다.
        PushSetup.init(this)
    }
}
