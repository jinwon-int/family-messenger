// `HubActions` 수명 고정(#1047 B-2): 되돌릴 수 없는 동작은 허브 scope 에서 끝까지 돈다 — 부른 화면의 scope 가 그 사이 취소돼도.
// android.* 없이 JVM 에서 돈다(CI `:app:testDebugUnitTest`). `HubLoopTest` 와 같이 가상 시간 없이 실제 디스패처 + 넉넉한 타임아웃으로 기다린다.
package com.seoyoon_family.hande.core

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeout
import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class HubActionsTest {
    private val waitMs = 5_000L

    private fun newScope() = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    private class Outcome(val loopStopped: Boolean, val wiped: Boolean)

    /**
     * `DeviceHub.wipeDevice` 의 순서 그대로 — 루프를 멈추고, 허브 mutex 를 기다려, 지운다. 틱이 mutex 를 쥔 사이 화면이 「지우기」를 누르고,
     * 기다리는 동안 화면이 회전해 그 scope 가 취소된 뒤 틱이 끝난다. [launchWipe] 는 지우기를 어느 scope 에서 띄울지(화면 · 허브)만 정한다.
     */
    private fun wipeAcrossRotation(launchWipe: (screen: CoroutineScope, block: suspend CoroutineScope.() -> Unit) -> Job): Outcome = runBlocking {
        val hubScope = newScope()
        val screen = newScope()
        try {
            val loop = HubLoop(hubScope)
            assertTrue(loop.start { awaitCancellation() })
            val mutex = Mutex()
            mutex.lock() // 틱이 허브 mutex 를 쥐고 있다
            val waiting = CompletableDeferred<Unit>()
            val wiped = CompletableDeferred<Unit>()
            val job = launchWipe(screen) {
                loop.stop()
                waiting.complete(Unit)
                mutex.withLock { wiped.complete(Unit) }
            }
            withTimeout(waitMs) { waiting.await() }
            screen.cancel() // 회전 · Activity 회수
            mutex.unlock() // 틱이 끝난다
            withTimeout(waitMs) { job.join() }
            Outcome(loopStopped = !loop.started, wiped = wiped.isCompleted)
        } finally {
            screen.cancel()
            hubScope.cancel()
        }
    }

    /** 회귀(#1047 B-2): 허브 scope 에서 띄우면 화면이 기다리는 사이 취소돼도 지우기가 끝난다 — 루프만 멈춘 채 남지 않는다. */
    @Test fun wipeFinishesEvenIfTheScreenScopeIsCancelledWhileItWaitsForTheLock() {
        val actionScope = newScope()
        try {
            val actions = HubActions(actionScope)
            val outcome = wipeAcrossRotation { _, block -> actions.launch(block) }
            assertTrue(outcome.loopStopped)
            assertTrue(outcome.wiped, "허브 scope 의 지우기는 화면 scope 취소와 무관하게 끝까지 돈다")
        } finally {
            actionScope.cancel()
        }
    }

    /** 고친 문제의 재현(옛 동작): 화면 scope 에서 띄우면 같은 순서에서 루프만 멈추고 지우기는 실행되지 않는다. 위 시험이 이 상황을 잡는다는 대조. */
    @Test fun screenScopeLeavesTheLoopStoppedWithoutWiping() {
        val outcome = wipeAcrossRotation { screen, block -> screen.launch(block = block) }
        assertTrue(outcome.loopStopped)
        assertFalse(outcome.wiped, "화면 scope 가 취소되면 mutex 를 기다리던 지우기도 취소된다")
    }
}
