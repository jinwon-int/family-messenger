// 복호화한 첨부의 임시 파일 청소(`AttachmentTemp`, 허브가 시작할 때 한 번) — 디렉터리 이름은 `res/xml` 의 FileProvider 경로와 같아야 한다. JVM 에서 돈다.
package com.seoyoon_family.hande.core

import java.io.File
import java.nio.file.Files
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class AttachmentTempTest {
    private val cache: File = Files.createTempDirectory("hande-cache").toFile()
    private val now = 1_800_000_000_000L
    private val day = 24L * 60 * 60 * 1000

    @AfterTest fun cleanUp() {
        cache.deleteRecursively()
    }

    private fun put(path: String, ageMs: Long = 0): File = File(cache, path).apply {
        parentFile?.mkdirs()
        writeBytes(byteArrayOf(1))
        assertTrue(setLastModified(now - ageMs))
    }

    @Test fun removesWhatTheLastRunLeft() {
        put("attachments/1/사진.jpg")
        put("hande-open/2/attachment.pdf")
        val other = put("http/entry", ageMs = 9 * day)
        AttachmentTemp.clearLeftovers(cache, now)
        assertFalse(File(cache, "attachments").exists())
        assertFalse(File(cache, "hande-open").exists())
        assertTrue(other.exists(), "다른 cache 는 건드리지 않는다")
    }

    /** #947: 카메라 앱에 가 있는 사이 프로세스가 죽었다 살아나도 방금 찍은 사진은 남는다. */
    @Test fun keepsPhotosTakenWithinADay() {
        val fresh = put("camera/photo-1.jpg", ageMs = day - 1_000)
        val stale = put("camera/photo-2.jpg", ageMs = day + 1_000)
        AttachmentTemp.clearLeftovers(cache, now)
        assertTrue(fresh.exists())
        assertFalse(stale.exists())
    }

    @Test fun firstRunHasNothingToClear() {
        AttachmentTemp.clearLeftovers(cache)
        assertEquals(emptyList(), cache.list()!!.toList())
    }
}
