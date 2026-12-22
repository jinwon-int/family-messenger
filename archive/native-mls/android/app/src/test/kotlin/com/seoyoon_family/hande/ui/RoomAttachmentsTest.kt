// 방 화면 첨부의 여는 순서와 판정 고정(#1047 B-2, `RoomAttachments`). android.* 없이 JVM 에서 돈다(CI `:app:testDebugUnitTest`).
// 받기는 시험이 쥔 `CompletableDeferred` 로 끝내서 「받는 사이」에 생기는 일까지 본다. 카메라 · 파일 고르기 · 그리기는 여기서 보지 않는다(기기 확인).
package com.seoyoon_family.hande.ui

import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.ImageBitmapConfig
import androidx.compose.ui.graphics.colorspace.ColorSpace
import com.seoyoon_family.hande.core.AttachmentFiles.OpenFailed
import com.seoyoon_family.hande.core.AttachmentFiles.OpenResult
import com.seoyoon_family.hande.core.AttachmentFiles.Opened
import com.seoyoon_family.hande.core.ThumbnailSizing.Preview
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertSame

class RoomAttachmentsTest {
    /** 그리지 않는 비트맵 — 어느 사진을 디코드한 것인지만 구별한다. */
    private class FakeBitmap : ImageBitmap {
        override val width = 1
        override val height = 1
        override val hasAlpha = false
        override val colorSpace: ColorSpace get() = error("그리지 않는다")
        override val config: ImageBitmapConfig get() = ImageBitmapConfig.Argb8888
        override fun readPixels(buffer: IntArray, startX: Int, startY: Int, width: Int, height: Int, bufferOffset: Int, stride: Int) = Unit
        override fun prepareToDraw() = Unit
    }

    /** 받기 대역: 부른 순서를 [asked] 에 적는다. 값을 주지 않은 첨부는 시험이 [finish] 할 때까지 받는 중이다. */
    private class Loads(vararg ready: Pair<Long, OpenResult>) {
        val asked = mutableListOf<Long>()
        private val results = ready.associateTo(HashMap()) { (seq, result) -> seq to CompletableDeferred(result) }
        private fun slot(seq: Long) = results.getOrPut(seq) { CompletableDeferred() }
        val load: suspend (Long) -> OpenResult = { seq -> asked += seq; slot(seq).await() }
        fun finish(seq: Long, result: OpenResult) { slot(seq).complete(result) }
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
    private val toasts = mutableListOf<String>()
    private val elsewhere = mutableListOf<Opened>()
    private val decoded = FakeBitmap()
    /** 디코드할 수 없는 첨부. */
    private val broken = mutableListOf<Opened>()

    private val room = RoomAttachments(
        scope, toast = { toasts += it }, decode = { bytes -> decoded.takeIf { broken.none { it.bytes === bytes } } },
        openWith = { elsewhere += it }, pickFile = {}, takePhoto = null,
    )

    private fun photo(name: String = "p.jpg") = Opened(byteArrayOf(1), "image/jpeg", "image", name)
    private fun pdf(name: String = "a.pdf") = Opened(byteArrayOf(2), "application/pdf", "file", name)
    private fun file(name: String = "a.zip") = Opened(byteArrayOf(3), "application/octet-stream", "file", name)

    /** [seq] 의 사진을 열어 둔다. */
    private fun viewing(seq: Long): Opened = photo("$seq.jpg").also { room.open(seq, Loads(seq to it).load) }

    // ---- 말풍선을 눌러 열기 ----

    @Test fun aPhotoOpensInTheViewerAndTheRowStopsLoading() {
        val loads = Loads()
        room.open(7, loads.load)
        assertEquals(7L, room.opening)
        assertNull(room.viewing)
        val p = photo()
        loads.finish(7, p)
        assertNull(room.opening)
        assertSame(p, room.viewing)
        assertEquals(7L, room.viewingSeq)
        assertNull(room.viewingBitmap, "처음 연 사진은 뷰어가 디코드한다")
        assertNull(room.pdfViewing)
        assertEquals(emptyList(), elsewhere)
    }

    /** PDF 는 받은 바이트로 정한 MIME 만 본다 — 이름이 .pdf 여도 내용이 아니면 앱 안에서 열지 않는다(#698). */
    @Test fun aPdfIsKnownByItsContentNotItsName() {
        val real = pdf("이름없음.bin")
        room.open(1, Loads(1L to real).load)
        assertSame(real, room.pdfViewing)
        assertNull(room.viewing)
        assertEquals(emptyList(), elsewhere)
        room.closePdf()
        assertNull(room.pdfViewing)

        val fake = file("보고서.pdf")
        room.open(2, Loads(2L to fake).load)
        assertNull(room.pdfViewing)
        assertEquals(listOf(fake), elsewhere)
    }

    @Test fun aFailedOpenOnlyShowsItsMessageAndCanBeRetried() {
        room.open(3, Loads(3L to OpenFailed("첨부를 열 수 없음", retry = true)).load)
        assertEquals(listOf("첨부를 열 수 없음"), toasts)
        assertNull(room.opening)
        assertNull(room.viewing)
        assertNull(room.pdfViewing)
        assertEquals(emptyList(), elsewhere)
        assertSame(viewing(3), room.viewing)
    }

    @Test fun onlyOneAttachmentOpensAtATime() {
        val loads = Loads()
        room.open(1, loads.load)
        room.open(2, loads.load)
        assertEquals(listOf(1L), loads.asked)
        assertEquals(1L, room.opening)
        loads.finish(1, pdf())
        room.open(2, loads.load)
        assertEquals(listOf(1L, 2L), loads.asked)
    }

    // ---- 사진 좌우 넘기기(#960) ----

    @Test fun pagingShowsTheNearestPhotoOnThatSideAlreadyDecoded() {
        val seqs = listOf(9L, 2L, 5L, 7L, 3L)
        viewing(5)
        val newer = photo("7.jpg")
        val answers = mutableListOf<Boolean>()
        val loads = Loads(7L to newer, 3L to photo("3.jpg"))
        room.page(1, seqs, loads.load, preview = null) { answers += it }
        assertSame(newer, room.viewing)
        assertEquals(7L, room.viewingSeq)
        assertSame(decoded, room.viewingBitmap)

        viewing(5)
        room.page(-1, seqs, loads.load, preview = null) { answers += it }
        assertEquals(3L, room.viewingSeq)
        assertEquals(listOf(7L, 3L), loads.asked)
        assertEquals(listOf(true, true), answers)
    }

    /** 후보가 아닌 것(PDF 힌트 · 큰 파일 · 이력에 없음)은 받지도 않고, 받았는데 사진이 아니거나 그릴 수 없으면 다음 것으로 간다. */
    @Test fun pagingPassesOverWhatCannotBeShown() {
        val undrawable = photo("5.heic").also { broken += it }
        val last = photo("6.jpg")
        val loads = Loads(3L to OpenFailed("x", retry = false), 4L to pdf(), 5L to undrawable, 6L to last)
        viewing(1)
        val answers = mutableListOf<Boolean>()
        room.page(1, (1L..7L).toList(), loads.load, preview = { seq -> if (seq == 7L) null else Preview(candidate = seq != 2L) }) { answers += it }
        assertEquals(listOf(3L, 4L, 5L, 6L), loads.asked)
        assertSame(last, room.viewing)
        assertEquals(listOf(true), answers)
        assertEquals(emptyList(), toasts, "넘기다 만난 실패는 알리지 않는다")
        assertEquals(emptyList(), elsewhere, "넘기다 만난 파일은 다른 앱으로 열지 않는다")
        assertNull(room.pdfViewing)

        room.page(1, (1L..7L).toList(), loads.load, preview = { seq -> if (seq == 7L) null else Preview(candidate = true) }) { answers += it }
        assertEquals(6L, room.viewingSeq)
        assertEquals(listOf(true, false), answers)
        assertEquals(4, loads.asked.size, "이력에 없는 7 은 받지 않는다")
    }

    @Test fun oneSwipeLoadsAtMostFive() {
        val shown = viewing(1)
        val loads = Loads(*(2L..9L).map { it to OpenFailed("x", retry = true) }.toTypedArray())
        val answers = mutableListOf<Boolean>()
        // 2 · 3 은 후보가 아니라 세지 않는다.
        room.page(1, (1L..9L).toList(), loads.load, preview = { Preview(candidate = it > 3) }) { answers += it }
        assertEquals(listOf(4L, 5L, 6L, 7L, 8L), loads.asked)
        assertEquals(PHOTO_PAGE_OPENS, loads.asked.size)
        assertSame(shown, room.viewing)
        assertEquals(listOf(false), answers)
    }

    @Test fun aSwipeDuringAnotherIsRefusedAtOnceAndTheFirstStillLands() {
        viewing(1)
        val loads = Loads()
        val first = mutableListOf<Boolean>()
        val second = mutableListOf<Boolean>()
        room.page(1, listOf(1, 2, 3), loads.load, preview = null) { first += it }
        room.page(1, listOf(1, 2, 3), loads.load, preview = null) { second += it }
        assertEquals(listOf(false), second)
        assertEquals(emptyList(), first)
        loads.finish(2, photo())
        assertEquals(listOf(true), first)
        assertEquals(listOf(2L), loads.asked)
        // 끝난 뒤에는 다시 넘길 수 있다.
        loads.finish(3, photo())
        room.page(1, listOf(1, 2, 3), loads.load, preview = null) { second += it }
        assertEquals(3L, room.viewingSeq)
        assertEquals(listOf(false, true), second)
    }

    @Test fun aPhotoThatArrivesAfterClosingDoesNotReopenTheViewer() {
        viewing(1)
        val loads = Loads()
        val answers = mutableListOf<Boolean>()
        room.page(1, listOf(1, 2, 3), loads.load, preview = null) { answers += it }
        room.closePhoto()
        loads.finish(2, photo())
        assertNull(room.viewing)
        assertNull(room.viewingSeq)
        assertNull(room.viewingBitmap)
        assertEquals(listOf(2L), loads.asked, "닫은 뒤에는 더 받지 않는다")
        assertEquals(listOf(false), answers)
    }

    @Test fun aPhotoOpenedDuringASwipeIsNotReplacedByIt() {
        viewing(1)
        val loads = Loads()
        val answers = mutableListOf<Boolean>()
        room.page(1, listOf(1, 2), loads.load, preview = null) { answers += it }
        val other = viewing(9)
        loads.finish(2, photo())
        assertSame(other, room.viewing)
        assertEquals(9L, room.viewingSeq)
        assertEquals(listOf(false), answers)
    }

    @Test fun aSwipeWithNoPhotoOpenIsRefusedWithoutLoading() {
        val loads = Loads()
        val answers = mutableListOf<Boolean>()
        room.page(1, listOf(1, 2), loads.load, preview = null) { answers += it }
        assertEquals(listOf(false), answers)
        assertEquals(emptyList(), loads.asked)
    }

    /** 뷰어는 답을 꼭 한 번 받아야 끌던 사진을 되돌린다 — 받는 사이 방 화면이 사라져도. */
    @Test fun aSwipeCutShortByLeavingTheRoomStillAnswers() {
        viewing(1)
        val answers = mutableListOf<Boolean>()
        room.page(1, listOf(1, 2), Loads().load, preview = null) { answers += it }
        scope.cancel()
        assertEquals(listOf(false), answers)
    }

    @Test fun closingAPhotoForgetsAllOfItButNotAPdf() {
        viewing(1)
        room.page(1, listOf(1, 2), Loads(2L to photo()).load, preview = null) {}
        assertNotNull(room.viewingBitmap)
        val doc = pdf()
        room.open(3, Loads(3L to doc).load)
        room.closePhoto()
        assertNull(room.viewing)
        assertNull(room.viewingSeq)
        assertNull(room.viewingBitmap)
        assertSame(doc, room.pdfViewing)
    }

    /** 넘겨서 연 사진의 비트맵이 다음에 눌러 연 사진에 남으면 앞 사진이 보인다. */
    @Test fun openingFromTheRowDropsThePagedBitmap() {
        viewing(1)
        room.page(1, listOf(1, 2), Loads(2L to photo()).load, preview = null) {}
        assertNotNull(room.viewingBitmap)
        viewing(8)
        assertNull(room.viewingBitmap)
    }

    // ---- 끝(고무줄) 판정 ----

    @Test fun neighborsAreCountedByTheSameCandidateRuleOnEachSide() = runBlocking {
        val seqs = listOf(1L, 2L, 3L, 4L, 5L)
        assertEquals(true to true, photoNeighbors(seqs, 3, preview = null))
        assertEquals(false to true, photoNeighbors(seqs, 5, preview = null))
        assertEquals(true to false, photoNeighbors(seqs, 1, preview = null))
        assertEquals(false to false, photoNeighbors(listOf(3L), 3, preview = null))
        // 5 만 사진 후보 — 이전 쪽에는 첨부가 있어도 끝이다. 이력에 없는 것(null)도 후보가 아니다.
        assertEquals(true to false, photoNeighbors(seqs, 3) { if (it == 1L) null else Preview(candidate = it == 5L) })
    }
}
