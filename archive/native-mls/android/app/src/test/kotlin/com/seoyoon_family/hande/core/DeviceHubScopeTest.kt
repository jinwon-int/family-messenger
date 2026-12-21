// 허브 API 고정(#1047 B-2): 화면이 부르는 허브 동작은 허브 수명 scope(`HubActions`)에서 돈다 — 그래서 공개 메서드가 화면 scope 를 받지 않는다.
// 다시 화면 scope 를 받게 하면(회전 · Activity 회수로 취소된다) 이 시험이 실패한다. 취소돼도 끝까지 도는 동작 자체는 `HubActionsTest` 가 본다.
// 리플렉션으로 시그니처만 읽는다 — `DeviceHub` 를 만들거나 초기화하지 않는다(Context · Keystore · 코어 네이티브 라이브러리 불필요).
package com.seoyoon_family.hande.core

import kotlinx.coroutines.CoroutineScope
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class DeviceHubScopeTest {
    @Test fun publicHubMethodsTakeNoCoroutineScope() {
        val hub = DeviceHub::class.java
        val methods = hub.methods.filter { it.declaringClass == hub }
        assertTrue(methods.any { it.name == "wipeDevice" }, "DeviceHub 의 공개 메서드를 읽지 못했다")
        val takesScope = methods
            .filter { m -> m.parameterTypes.any { CoroutineScope::class.java.isAssignableFrom(it) } }
            .map { it.name }
            .distinct()
            .sorted()
        assertEquals(emptyList(), takesScope, "화면 scope 를 받는 허브 메서드가 있다 — 허브 수명 scope(`HubActions`)에서 돌게 한다")
    }
}
