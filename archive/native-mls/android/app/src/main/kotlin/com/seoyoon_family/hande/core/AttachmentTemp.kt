// 복호화한 첨부가 잠깐 머무는 앱 cache 디렉터리 셋의 이름과 청소. 파일을 쓰고 여는 일은 화면 쪽(`ui/AttachmentIo` · `ui/PdfViewer`)이 하고,
// 허브는 시작할 때 지난 실행이 남긴 것을 지운다. android.* 없이 JVM 에서 돈다(`AttachmentTempTest`).
package com.seoyoon_family.hande.core

import java.io.File

object AttachmentTemp {
    /** #366 C: 다른 앱에 공유하거나 열어 줄 때 내보내는 파일(`res/xml` 의 FileProvider 경로와 같은 이름). */
    const val SHARED_DIR = "attachments"
    /** #698 C3: 앱 안 PDF 뷰어가 여는 파일. */
    const val PDF_DIR = "hande-open"
    /** #947 「사진 찍기」 임시 파일(FileProvider 경로). 시작 때 통째로 지우지 않는다 — 카메라 앱에 가 있는 사이 프로세스가 죽었다 살아나면 찍은 사진이 여기 있다. */
    const val CAMERA_DIR = "camera"
    private const val CAMERA_STALE_MS = 24L * 60 * 60 * 1000

    /** 허브가 시작할 때(프로세스 하나에 한 번): 지난 실행이 남긴 임시 파일을 지운다. 카메라 파일은 하루 넘은 것만(보내기 전에 앱이 끝난 경우의 찌꺼기). */
    fun clearLeftovers(cacheDir: File, now: Long = System.currentTimeMillis()) {
        File(cacheDir, SHARED_DIR).deleteRecursively()
        File(cacheDir, PDF_DIR).deleteRecursively()
        File(cacheDir, CAMERA_DIR).listFiles()?.forEach { if (it.lastModified() < now - CAMERA_STALE_MS) it.delete() }
    }
}
