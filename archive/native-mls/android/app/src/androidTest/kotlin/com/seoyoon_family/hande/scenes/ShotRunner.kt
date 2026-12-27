// 화면을 장면마다 찍는다 — 지어낸 대화를 앱의 진짜 화면 함수에 넣고 에뮬레이터 화면을 PNG 로 저장한다. 새 라이브러리 없이 기본 `Instrumentation` 만 쓴다.
// 부르는 곳은 `scripts/shoot-scenes.sh`(CI 작업 `android-scenes`). 장면 목록은 `ShotScenes`, 대화는 `ShotTalks`.
//   am instrument -w -e set phone -e themes night,day,sun <시험 패키지>/<이 클래스>
//   set = ShotSet(소문자) · themes = 테마 키 · prefix = 파일 앞이름(없으면 테마 키) · only = 이 이름의 장면만
// 그림은 앱의 `files/scenes/<앞이름>-<장면>.png`. 못 찍은 장면이 있어도 나머지는 찍고, 끝에 실패(코드 0)로 알린다(성공은 -1).
package com.seoyoon_family.hande.scenes

import android.app.Activity
import android.app.Instrumentation
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.os.Bundle
import android.os.SystemClock
import android.util.Log
import android.view.Choreographer
import android.view.InputDevice
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.inspector.WindowInspector
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.semantics.AccessibilityAction
import androidx.compose.ui.semantics.ScrollAxisRange
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.SemanticsPropertyKey
import androidx.compose.ui.semantics.getAllSemanticsNodes
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.text.AnnotatedString
import com.seoyoon_family.hande.MainActivity
import com.seoyoon_family.hande.core.AttachmentThumbs
import com.seoyoon_family.hande.core.HandeThemeMode
import com.seoyoon_family.hande.core.MessageDb
import com.seoyoon_family.hande.core.RoomListSlot
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class ShotRunner : Instrumentation() {
    private var options = Bundle()

    override fun onCreate(arguments: Bundle?) {
        super.onCreate(arguments)
        options = arguments ?: Bundle()
        start()
    }

    override fun onStart() {
        super.onStart()
        val failed = ArrayList<String>()
        var taken = 0
        try {
            val set = ShotSet.valueOf(option("set", "phone").uppercase())
            val only = option("only", "").split(',').filter { it.isNotBlank() }
            val folder = File(targetContext.filesDir, "scenes").apply { mkdirs() }
            runCatching(::remembersClosedRoom).onFailure { failed += "닫힌 방 기억(${it.message})" }
            val activity = startActivitySync(Intent(targetContext, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) as MainActivity
            val shots = ShotScenes(targetContext).all.filter { set in it.sets && (only.isEmpty() || it.name in only) }
            for (mode in option("themes", "night").split(',').map { HandeThemeMode.fromKey(it) }) {
                for (shot in shots) {
                    val file = "${option("prefix", mode.key)}-${shot.name}"
                    val began = SystemClock.uptimeMillis()
                    val picture = runCatching { shoot(activity, shot, mode, file) }.onFailure {
                        Log.e(TAG, "$file failed", it)
                        failed += "$file(${it.message ?: it.javaClass.simpleName})"
                    }.getOrNull()
                    if (picture != null) {
                        File(folder, "$file.png").outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }
                        Log.i(TAG, "$file ${picture.width}x${picture.height} ${SystemClock.uptimeMillis() - began}ms")
                        picture.recycle()
                        taken++
                    }
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "stopped", e)
            failed += "stopped: $e"
        }
        val result = Bundle()
        result.putString("shots", taken.toString())
        result.putString("failed", failed.joinToString(" · ").ifEmpty { "없음" })
        finish(if (failed.isEmpty() && taken > 0) Activity.RESULT_OK else Activity.RESULT_CANCELED, result)
    }

    /** 닫힌 방 표시(`MessageDb.setHalted`)가 앱을 껐다 켜도 남는가 — SQLite 는 JVM 시험에서 돌지 않아 여기서 본다. */
    private fun remembersClosedRoom() {
        val room = "shot-closed"
        fun <T> opened(use: MessageDb.() -> T): T = MessageDb(targetContext) { null }.let { db -> try { db.use() } finally { db.close() } }
        opened { upsertRoom(room); setHalted(room, RoomListSlot.CLOSED) }
        opened { upsertRoom(room); check(haltedReason(room) == RoomListSlot.CLOSED) { "다시 여니 잊었다" }; setHalted(room, null) }
        opened { check(haltedReason(room) == null) { "거둔 표시가 남았다" } }
    }

    private fun option(name: String, default: String): String = options.getString(name) ?: default

    /**
     * 장면 하나: 막을 내렸다가 내용을 걸고, 화면이 멈추면 찍는다. 할 일([Shot.after])이 있으면 하고 나서 찍는다.
     * 막이 있어야 앞 장면과 똑같이 시작하는 장면(설정 → 설정에서 이름 바꾸기)에서도 새로 그린 화면인지 안다.
     */
    private fun shoot(activity: MainActivity, shot: Shot, mode: HandeThemeMode, file: String): Bitmap {
        onMain { activity.setContent { Box(Modifier.fillMaxSize().background(androidx.compose.ui.graphics.Color(CURTAIN))) } }
        (await(::curtained) ?: error("앞 장면이 걷히지 않음")).recycle()
        onMain {
            ShotCast.introduce()
            AttachmentThumbs.clear() // 다른 장면의 사진이 같은 방 · 같은 번호로 남지 않게
            val clear = Color.TRANSPARENT
            val bars = if (mode == HandeThemeMode.NIGHT) SystemBarStyle.dark(clear) else SystemBarStyle.light(clear, clear)
            activity.enableEdgeToEdge(statusBarStyle = bars, navigationBarStyle = bars)
            activity.setContent { key(file) { ShotFrame(mode) { shot.content(mode) } } }
        }
        val opened = settle(await { !curtained(it) } ?: error("장면이 그려지지 않음"))
        val steps = shot.after ?: return opened.also(::notBlank)
        ShotHands(this).steps()
        val picture = settle(await { !it.sameAs(opened) } ?: error("누른 뒤에도 화면이 그대로임"))
        opened.recycle()
        return picture.also(::notBlank)
    }

    /** [ready] 인 화면이 뜨면 그 그림. 4초 안에 뜨지 않으면 null. */
    private fun await(ready: (Bitmap) -> Boolean): Bitmap? {
        frames(2)
        val until = SystemClock.uptimeMillis() + 4_000
        while (true) {
            val now = screen()
            if (ready(now)) return now
            now.recycle()
            if (SystemClock.uptimeMillis() > until) return null
            SystemClock.sleep(50)
        }
    }

    /** 같은 그림이 세 번 이어질 때까지 기다린 그림. 깜박이는 커서처럼 멈추지 않는 화면은 4초에서 자른다. */
    private fun settle(first: Bitmap): Bitmap {
        val until = SystemClock.uptimeMillis() + 4_000
        var last = first
        var same = 0
        while (same < 2 && SystemClock.uptimeMillis() < until) {
            SystemClock.sleep(80)
            val next = screen()
            if (next.sameAs(last)) same++ else same = 0
            last.recycle()
            last = next
        }
        return last
    }

    /** 막만 보이는 화면인가(대화상자 · 메뉴도 걷혔는가). */
    private fun curtained(picture: Bitmap): Boolean =
        listOf(0.2f, 0.5f, 0.8f).all { picture.getPixel(picture.width / 2, (picture.height * it).toInt()) == CURTAIN }

    private fun screen(): Bitmap = uiAutomation.takeScreenshot() ?: error("화면을 받지 못함")

    /** 색이 셋도 안 되면 아무것도 그리지 않은 화면이다. */
    private fun notBlank(picture: Bitmap) {
        val row = IntArray(picture.width)
        val colors = HashSet<Int>()
        for (y in picture.height / 12 until picture.height * 11 / 12 step 3) {
            picture.getPixels(row, 0, picture.width, 0, y, picture.width, 1)
            for (x in row.indices step 3) if (colors.add(row[x]) && colors.size > 3) return
        }
        error("빈 화면(색 ${colors.size}개)")
    }

    private fun frames(count: Int) {
        val done = CountDownLatch(count)
        onMain {
            Choreographer.getInstance().postFrameCallback(object : Choreographer.FrameCallback {
                override fun doFrame(at: Long) {
                    done.countDown()
                    if (done.count > 0) Choreographer.getInstance().postFrameCallback(this)
                }
            })
        }
        done.await(2, TimeUnit.SECONDS)
    }

    /** 화면 스레드에서 하고 결과를 받는다. 그 안의 예외는 여기서 다시 던진다(앱이 죽지 않고 그 장면만 실패한다). */
    fun <T> onMain(work: () -> T): T {
        var result: Result<T>? = null
        runOnMainSync { result = runCatching(work) }
        return checkNotNull(result).getOrThrow()
    }

    fun send(event: MotionEvent) {
        uiAutomation.injectInputEvent(event, true)
        event.recycle()
    }

    private companion object {
        const val TAG = "hande.shots"
        /** 막의 색 — 앱이 쓰지 않는 자홍. */
        const val CURTAIN = Color.MAGENTA
    }
}

/** 찍기 전에 화면을 만지는 손. 화면이 읽어 주는 이름(접근성)으로 찾아 누른다 — 자리가 바뀌어도 같은 것을 누른다. */
class ShotHands(private val runner: ShotRunner) {
    fun tap(label: String) = press(label, SemanticsActions.OnClick)

    fun hold(label: String) = press(label, SemanticsActions.OnLongClick)

    /** 화면의 첫 입력칸에 쓴다. */
    fun type(text: String) = repeatedly("입력칸") {
        nodes().firstNotNullOfOrNull { it.config.getOrNull(SemanticsActions.SetText)?.action }?.invoke(AnnotatedString(text)) == true
    }

    /** 대화의 맨 위까지 손가락으로 끈다. 코드로 옮기면 앱의 「바닥 지키기」(`BottomFollow`)가 되돌린다. */
    fun toTop() = scroll("맨 위", from = 0.32f, to = 0.78f) { it.value() <= 0f }

    /** 목록의 맨 아래까지 손가락으로 끈다. */
    fun toBottom() = scroll("맨 아래", from = 0.78f, to = 0.32f) { it.value() >= it.maxValue() }

    private fun scroll(end: String, from: Float, to: Float, reached: (ScrollAxisRange) -> Boolean) {
        repeat(30) {
            if (reached(tallest())) return
            drag(from, to)
        }
        check(reached(tallest())) { "${end}까지 가지 못함" }
    }

    /** 맨 위에 뜬 창(시트가 있으면 시트)에서 가장 높은 스크롤 칸의 자리. */
    private fun tallest(): ScrollAxisRange = runner.onMain {
        windows().asReversed().firstNotNullOfOrNull { window ->
            nodes(window).mapNotNull { node -> node.config.getOrNull(SemanticsProperties.VerticalScrollAxisRange)?.let { node.size.height to it } }.maxByOrNull { it.first }
        }?.second ?: error("스크롤되는 칸이 없음")
    }

    private fun drag(from: Float, to: Float) {
        val view = runner.onMain { windows().first() }
        finger(view.width / 2f, from * view.height, view.width / 2f, to * view.height)
    }

    /** 화면을 가로로 민다. [from] · [to] 는 화면 너비의 비율, [y] 는 화면 위에서부터의 픽셀(없으면 가운데). */
    fun swipe(from: Float, to: Float, y: Float? = null) {
        val view = runner.onMain { windows().first() }
        val at = y ?: (view.height / 2f)
        finger(from * view.width, at, to * view.width, at)
    }

    private fun finger(fromX: Float, fromY: Float, toX: Float, toY: Float) {
        val began = SystemClock.uptimeMillis()
        fun touch(action: Int, part: Float) = runner.send(
            MotionEvent.obtain(began, SystemClock.uptimeMillis(), action, fromX + (toX - fromX) * part, fromY + (toY - fromY) * part, 0)
                .apply { source = InputDevice.SOURCE_TOUCHSCREEN },
        )
        touch(MotionEvent.ACTION_DOWN, 0f)
        for (i in 1..STEPS) {
            SystemClock.sleep(12)
            touch(MotionEvent.ACTION_MOVE, i.toFloat() / STEPS)
        }
        // 멈췄다가 떼어 미끄러지지 않게.
        SystemClock.sleep(120)
        touch(MotionEvent.ACTION_MOVE, 1f)
        touch(MotionEvent.ACTION_UP, 1f)
        SystemClock.sleep(60)
    }

    /** 대화방이 떠 있는가 — 입력칸이 있으면 방, 없으면 목록이다. */
    fun inRoom(): Boolean = runner.onMain { nodes().any { it.config.getOrNull(SemanticsActions.SetText) != null } }

    /** 화면에 보이는, 옆으로 넘치는 첫 블록(표 · 코드): 가운데 높이(px)와 지금 밀린 거리. */
    fun wideBlock(): Pair<Float, Float> = runner.onMain {
        windows().flatMap(::roots).flatMap { it.semanticsOwner.getAllSemanticsNodes(mergingEnabled = false) }.firstNotNullOfOrNull { node ->
            val range = node.config.getOrNull(SemanticsProperties.HorizontalScrollAxisRange) ?: return@firstNotNullOfOrNull null
            val bounds = node.boundsInWindow
            if (range.maxValue() > 0f && bounds.height > 40f) bounds.center.y to range.value() else null
        } ?: error("옆으로 넘치는 블록이 화면에 없음")
    }

    private fun press(label: String, action: SemanticsPropertyKey<AccessibilityAction<() -> Boolean>>) = repeatedly(label) {
        val able = nodes().filter { it.config.getOrNull(action)?.action != null }
        val target = able.firstOrNull { label in it.words() } ?: able.firstOrNull { node -> node.words().any { label in it } }
        target?.config?.getOrNull(action)?.action?.invoke() == true
    }

    /** 늦게 그려지는 것(사진 · 메뉴)을 위해 3초까지 다시 해 본다. */
    private fun repeatedly(what: String, act: () -> Boolean) {
        val until = SystemClock.uptimeMillis() + 3_000
        while (!runner.onMain(act)) {
            check(SystemClock.uptimeMillis() < until) { "「$what」을 찾지 못함" }
            SystemClock.sleep(100)
        }
        SystemClock.sleep(100)
    }

    /** 떠 있는 창 전부의 이름표 — 나중에 뜬 창(메뉴 · 대화상자)이 먼저. */
    private fun nodes(): List<SemanticsNode> = windows().asReversed().flatMap(::nodes)

    private fun nodes(window: View): List<SemanticsNode> = roots(window).flatMap { it.semanticsOwner.getAllSemanticsNodes(mergingEnabled = true) }

    private fun windows(): List<View> = WindowInspector.getGlobalWindowViews()

    private fun roots(view: View): List<RootForTest> = when (view) {
        is RootForTest -> listOf(view)
        is ViewGroup -> (0 until view.childCount).flatMap { roots(view.getChildAt(it)) }
        else -> emptyList()
    }

    private fun SemanticsNode.words(): List<String> =
        config.getOrNull(SemanticsProperties.ContentDescription).orEmpty() + config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text }

    private companion object {
        const val STEPS = 14
    }
}
