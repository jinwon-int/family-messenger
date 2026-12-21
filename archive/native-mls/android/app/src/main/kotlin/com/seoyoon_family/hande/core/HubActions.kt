// 허브 동작의 수명(#1047 B-2). 화면이 부르는 허브 동작(「이 기기 지우기」 · 「이름 다시 입력」 · 승인 · 역할 · 첨부 보내기 · 읽음 · 다시 접촉 등)은
// **허브(프로세스) 수명 scope** 에서 끝까지 돈다 — 부른 쪽(화면)의 scope 와 무관하다. 전에는 `HandeRoot` 의 `rememberCoroutineScope`(로그인 콜백은
// `MainActivity.lifecycleScope`)를 받아 그 안에서 돌았다. 매니페스트에 `configChanges` 가 없어 회전·다크모드 전환·시스템의 Activity 회수 때 그 scope 가
// 취소된다. `wipeDevice` 는 루프를 먼저 멈추고 허브 mutex 를 기다리므로, 기다리는 사이 취소되면 루프만 멈추고 지우기는 실행되지 않았다(새 글도
// 오지 않고 지웠다고 생각한 데이터가 남는다). 첨부 보내기도 mutex 를 기다리다 취소되면 안내 없이 보내지지 않았다.
// 루프(#766 A `HubLoop`) · 보내기(#837 `sendScope`)를 허브 수명으로 옮긴 것과 같은 이유다.
// android.* 없음 — JVM 단위 테스트(`HubActionsTest`)로 돈다.
package com.seoyoon_family.hande.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

class HubActions(private val scope: CoroutineScope) {
    /** [block] 을 허브 scope 에서 띄운다 — 부른 화면의 scope 가 취소돼도 끝까지 돈다. */
    fun launch(block: suspend CoroutineScope.() -> Unit): Job = scope.launch(block = block)
}
