// 방 화면의 첨부(#1047 B-2): `RoomScreen` 에 흩어져 있던 첨부 열기 · 사진 보기 · 파일 고르기 · 카메라 상태를 한 벌로 묶는다(동작은 그대로 옮겼다).
// 여는 순서와 판정 = [RoomAttachments] — Android 입출력을 밖에서 받아 JVM 에서 돈다(`RoomAttachmentsTest`) · 파일 고르기와 카메라 = [rememberRoomAttachments] ·
// 전체 화면 보기 = [RoomAttachmentViewers]. 파일 바이트를 다루는 일은 `AttachmentIo`, 규칙은 `core/AttachmentFiles`·`PdfPages`·`PhotoSwipePage`.
package com.seoyoon_family.hande.ui

import android.content.ActivityNotFoundException
import android.content.pm.PackageManager
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.platform.LocalContext
import com.seoyoon_family.hande.core.AttachmentFiles
import com.seoyoon_family.hande.core.MessageUi
import com.seoyoon_family.hande.core.PdfPages
import com.seoyoon_family.hande.core.PhotoSwipePage
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.core.ThumbnailSizing
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** #960: 사진 보기에서 한 번 밀 때 실제로 받아 볼 첨부 수 상한 — 열 수 없는 사진이 이어져도 받기를 끝없이 하지 않는다. */
internal const val PHOTO_PAGE_OPENS = 5

/**
 * 방 하나의 첨부 열기 · 사진 보기 상태. 연 바이트는 화면 상태인 여기에만 있고 이력에는 저장하지 않는다(FILE-V2 §4-2).
 * 일은 [scope](방 화면의 수명)에서 돈다. 받는 함수(`load`)와 미리보기 판정(`preview`)은 부를 때 받고, 그 일이 끝날 때까지 그것을 쓴다.
 */
@Stable
internal class RoomAttachments(
    private val scope: CoroutineScope,
    private val toast: (String) -> Unit,
    /** 받은 사진을 화면 스레드 밖에서 디코드한다 — 그릴 수 없으면 null. */
    private val decode: suspend (ByteArray) -> ImageBitmap?,
    /** 다른 앱으로 연다. */
    val openWith: (AttachmentFiles.Opened) -> Unit,
    /** 작성창 📎 — 파일을 골라 보낸다. */
    val pickFile: () -> Unit,
    /** #947 「사진 찍기」 — 카메라가 없는 기기면 null. */
    val takePhoto: (() -> Unit)?,
) {
    /** 여는 중인 첨부의 seq. 한 번에 하나만 연다. */
    var opening by mutableStateOf<Long?>(null)
        private set

    /** 보고 있는 사진. */
    var viewing by mutableStateOf<AttachmentFiles.Opened?>(null)
        private set

    /** #960: 보고 있는 사진의 seq(좌우 넘기기의 기준)와, 넘겨서 연 사진의 미리 디코드한 비트맵(처음 연 사진은 null — 뷰어가 디코드). */
    var viewingSeq by mutableStateOf<Long?>(null)
        private set
    var viewingBitmap by mutableStateOf<ImageBitmap?>(null)
        private set

    /** 보고 있는 PDF. */
    var pdfViewing by mutableStateOf<AttachmentFiles.Opened?>(null)
        private set

    /** 넘길 사진을 받는 중. */
    private var paging = false

    /** 말풍선의 첨부를 연다: 사진 · PDF 는 화면 안에서, 그 밖은 다른 앱으로. 여는 중이면 무시한다. */
    fun open(seq: Long, load: suspend (Long) -> AttachmentFiles.OpenResult) {
        if (opening != null) return
        opening = seq
        scope.launch {
            val result = load(seq)
            opening = null
            when (result) {
                is AttachmentFiles.Opened -> when {
                    result.kind == "image" -> { viewing = result; viewingSeq = seq; viewingBitmap = null }
                    // 받은 바이트로 PDF 라고 판별한 것만 앱 안에서(평문이 다른 앱으로 가지 않게). 다른 앱은 뷰어 메뉴로만.
                    PdfPages.opensInApp(result.mime) -> pdfViewing = result
                    else -> openWith(result)
                }
                is AttachmentFiles.OpenFailed -> toast(result.message)
            }
        }
    }

    /**
     * #960 사진 보기 좌우 넘기기(오너 2026-12-05): 같은 방 첨부([seqs]) 중 [step] 방향으로 가까운 것부터. 이력의 미리보기 판정([preview])이 사진 후보가
     * 아닌 것(PDF 힌트·큰 파일)은 받지 않고 건너뛰고, 받은 것도 사진으로 디코드될 때만 바꾼다 — 디코드 실패로 다른 앱이 열리지 않게(처음 열 때의 규칙).
     * 실제로 받는 것은 한 번 밀 때 최대 [PHOTO_PAGE_OPENS] 개. 끝이면 그대로. 넘기는 동안 더 민 것은 무시한다.
     * 결과는 `done(넘겼는지)` 로 뷰어에 알린다 — 못 넘겼으면 뷰어가 사진을 튕겨 제자리로(오너 2026-12-05 2차). 넘기지 않을 때도 꼭 한 번 부른다.
     */
    fun page(
        step: Int, seqs: List<Long>, load: suspend (Long) -> AttachmentFiles.OpenResult,
        preview: (suspend (Long) -> ThumbnailSizing.Preview?)?, done: (Boolean) -> Unit,
    ) {
        val from = viewingSeq
        if (paging || from == null) {
            done(false)
            return
        }
        paging = true
        scope.launch {
            var moved = false
            try {
                var opens = 0
                for (seq in PhotoSwipePage.candidates(seqs, from, step)) {
                    if (opens >= PHOTO_PAGE_OPENS) break
                    if (!isPhotoCandidate(seq, preview)) continue
                    opens++
                    val result = load(seq)
                    if (result !is AttachmentFiles.Opened || result.kind != "image") continue
                    val bitmap = decode(result.bytes) ?: continue
                    if (viewingSeq != from) break   // 그사이 닫았거나 다른 사진을 열었다
                    viewing = result
                    viewingBitmap = bitmap
                    viewingSeq = seq
                    moved = true
                    break
                }
            } finally {
                paging = false
                done(moved)
            }
        }
    }

    fun closePhoto() {
        viewing = null
        viewingSeq = null
        viewingBitmap = null
    }

    fun closePdf() {
        pdfViewing = null
    }
}

/** 이력의 미리보기 판정으로 사진일 수 있는 첨부인가 — 판정이 없는 화면([preview] null)이면 모두 후보다. */
private suspend fun isPhotoCandidate(seq: Long, preview: (suspend (Long) -> ThumbnailSizing.Preview?)?): Boolean =
    preview == null || preview(seq)?.candidate == true

/**
 * 보고 있는 사진([from])의 다음(first)·이전(second) 쪽에 넘길 사진 후보가 있는지 — 없는 쪽은 끝(뷰어가 고무줄로 끌리다 튕겨 돌려놓는다).
 * 사진 후보만 센다(넘기기와 같은 미리보기 판정). 가까운 것부터 보므로 보통 첫 것에서 끝난다.
 */
internal suspend fun photoNeighbors(
    seqs: List<Long>, from: Long, preview: (suspend (Long) -> ThumbnailSizing.Preview?)?,
): Pair<Boolean, Boolean> {
    suspend fun has(step: Int) = PhotoSwipePage.candidates(seqs, from, step).any { isPhotoCandidate(it, preview) }
    return has(1) to has(-1)
}

/**
 * 방([room]) 화면의 첨부 상태 — 방이 바뀌면 새로 만든다(앞 방에서 열던 것이 새 방에 뜨지 않는다).
 * 고른 파일과 찍은 사진은 [onSendAttachment] 로 보낸다(null 이면 보내지 않는다).
 */
@Composable
internal fun rememberRoomAttachments(room: String, onSendAttachment: ((ByteArray, String?) -> Unit)?, toast: (String) -> Unit): RoomAttachments {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    // #947 「사진 찍기」: 시스템 카메라 앱(TakePicture) → cache `camera/` 임시 파일 → 고른 파일과 같은 읽기·크기 검사 → 보내고 지운다.
    // 카메라 앱에 가 있는 사이 프로세스가 죽을 수 있어 임시 파일 URI 는 저장 상태에 둔다. CAMERA 권한은 선언하지 않는다(시스템 카메라 앱이 찍는다).
    var cameraUri by rememberSaveable { mutableStateOf<String?>(null) }
    val takePhoto = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { taken ->
        val target = cameraUri?.let(Uri::parse)
        cameraUri = null
        val send = onSendAttachment
        if (target != null) {
            scope.launch {
                if (taken && send != null) {
                    when (val picked = withContext(Dispatchers.IO) { AttachmentIo.readPicked(context, target) }) {
                        is AttachmentIo.Picked.Ok -> send(picked.bytes, picked.name)
                        AttachmentIo.Picked.Empty, AttachmentIo.Picked.Unreadable -> toast(Strings.cameraUnreadable)
                        AttachmentIo.Picked.TooLarge -> toast(Strings.attachmentTooLarge)
                    }
                }
                withContext(Dispatchers.IO) { AttachmentIo.deleteCameraFile(context, target) }
            }
        }
    }
    val hasCamera = remember { context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY) }
    val openCamera: () -> Unit = {
        val target = AttachmentIo.newCameraUri(context)
        cameraUri = target.toString()
        try {
            takePhoto.launch(target)
        } catch (e: ActivityNotFoundException) {
            cameraUri = null
            AttachmentIo.deleteCameraFile(context, target)
            toast(Strings.cameraNoApp)
        }
    }
    val pickFile = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val send = onSendAttachment
        if (uri != null && send != null) {
            scope.launch {
                when (val picked = withContext(Dispatchers.IO) { AttachmentIo.readPicked(context, uri) }) {
                    is AttachmentIo.Picked.Ok -> send(picked.bytes, picked.name)
                    AttachmentIo.Picked.Empty -> toast(Strings.attachmentEmpty)
                    AttachmentIo.Picked.TooLarge -> toast(Strings.attachmentTooLarge)
                    AttachmentIo.Picked.Unreadable -> toast(Strings.attachmentUnreadable)
                }
            }
        }
    }
    return remember(room) {
        RoomAttachments(
            scope, toast,
            decode = { bytes -> withContext(Dispatchers.Default) { AttachmentIo.decodeImage(bytes) } },
            openWith = { opened -> AttachmentIo.openWith(context, opened, Strings.attachmentOpenWith) },
            pickFile = { pickFile.launch(arrayOf("*/*")) },
            takePhoto = if (hasCamera) openCamera else null,
        )
    }
}

/**
 * 열어 둔 첨부의 전체 화면 보기 — 사진([AttachmentViewer], 좌우 넘기기)과 PDF([PdfViewer]). 열어 둔 것이 없으면 그리지 않는다.
 * 방 화면 본문과 따로 다시 그린다: 여닫거나 넘겨도 본문은 그대로다.
 */
@Composable
internal fun RoomAttachmentViewers(
    attachments: RoomAttachments, messages: List<MessageUi>, toast: (String) -> Unit,
    onOpenAttachment: (suspend (Long) -> AttachmentFiles.OpenResult)?,
    onAttachmentPreview: (suspend (Long) -> ThumbnailSizing.Preview?)?,
) {
    val context = LocalContext.current
    val share: (AttachmentFiles.Opened) -> Unit = { opened ->
        if (!AttachmentIo.share(context, opened, Strings.attachmentShare)) toast(Strings.attachmentNoApp)
    }
    val photoSeqs = remember(messages) { messages.filter { it.attachment && !it.undecryptable }.map { it.seq } }
    // 계산 전엔 양쪽 다 있다고 본다.
    var neighbors by remember(attachments, attachments.viewingSeq) { mutableStateOf(true to true) }
    LaunchedEffect(attachments.viewingSeq, photoSeqs) {
        // 그릴 때의 값이 아니라 지금 값을 읽는다 — 새 글이 온 것과 겹쳐 사진이 넘어갔을 때 지나간 사진을 판정하지 않는다.
        val from = attachments.viewingSeq ?: return@LaunchedEffect
        neighbors = photoNeighbors(photoSeqs, from, onAttachmentPreview)
    }
    attachments.viewing?.let { v ->
        AttachmentViewer(
            v,
            preDecoded = attachments.viewingBitmap,
            onShare = { share(v) },
            onOpenWith = { attachments.openWith(v) },
            onClose = attachments::closePhoto,
            onPage = onOpenAttachment?.let { load -> { step, done -> attachments.page(step, photoSeqs, load, onAttachmentPreview, done) } },
            hasNeighbor = { step -> if (step > 0) neighbors.first else neighbors.second },
        )
    }
    attachments.pdfViewing?.let { v ->
        PdfViewer(v, onShare = { share(v) }, onOpenWith = { attachments.openWith(v) }, onClose = attachments::closePdf)
    }
}
