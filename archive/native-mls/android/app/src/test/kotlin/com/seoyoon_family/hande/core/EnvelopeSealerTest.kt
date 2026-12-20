// 봉투 봉인(#1135) 고정 — KEK 는 DEK 를 감쌀 때만 쓰이고, 큰 봉인본은 DEK 로 봉인된다. 옛 형식(v1, KEK 직접 봉인)은 읽히고 v2 로 바뀐다.
// android.* 없이 JVM 에서 돈다: KEK 자리에 소프트웨어 AES-GCM(같은 v1 형식)을 끼우고 호출 수를 센다.
package com.seoyoon_family.hande.core

import java.io.File
import java.nio.file.Files
import java.security.SecureRandom
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue

class EnvelopeSealerTest {
    /** `KeystoreSealer` 와 같은 v1 형식(`0x01 ‖ iv(12) ‖ ct‖tag`)의 소프트웨어 대역. */
    private class FakeKek : Kek {
        private var key: SecretKey? = null
        var seals = 0
        var opens = 0
        var failOpen = false

        private fun key(): SecretKey = key ?: KeyGenerator.getInstance("AES").apply { init(256) }.generateKey().also { key = it }

        override fun seal(plain: ByteArray): ByteArray {
            seals += 1
            val iv = ByteArray(12).also(SecureRandom()::nextBytes)
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.ENCRYPT_MODE, key(), GCMParameterSpec(128, iv))
            return byteArrayOf(0x01) + iv + c.doFinal(plain)
        }

        override fun open(sealed: ByteArray): ByteArray {
            opens += 1
            if (failOpen) throw IllegalStateException("keystore busy")
            require(sealed[0] == 0x01.toByte())
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, sealed, 1, 12))
            return c.doFinal(sealed, 13, sealed.size - 13)
        }

        override fun exists(): Boolean = key != null
        override fun forget() { key = null }
        override fun describe(): String = "fake"
    }

    private val dir: File = Files.createTempDirectory("envelope").toFile().apply { deleteOnExit() }
    private val dekFile = File(dir, "state.dek")
    private val big = ByteArray(45_000) { (it % 251).toByte() } // 방 상태 크기(40 KB 안팎)

    @Test fun roundTripUsesTheWrappingKeyOnlyForTheDataKey() {
        val kek = FakeKek()
        val sealer = EnvelopeSealer(dekFile, kek)
        val blobs = List(20) { sealer.seal(big) }
        for (b in blobs) {
            assertEquals(0x02, b[0].toInt(), "new blobs are v2")
            assertFalse(sealer.isLegacy(b))
            assertContentEquals(big, sealer.open(b))
        }
        assertEquals(1, kek.seals, "the wrapping key seals only the 32-byte data key, once")
        assertEquals(0, kek.opens, "the data key stays in memory — no unwrap in the same process")
        assertTrue(dekFile.isFile)
        assertNotEquals(blobs[0].toList(), blobs[1].toList(), "a fresh nonce each time")
    }

    @Test fun aNewProcessUnwrapsTheDataKeyOnce() {
        val kek = FakeKek()
        val blob = EnvelopeSealer(dekFile, kek).seal(big)
        val again = EnvelopeSealer(dekFile, kek) // 앱 다시 시작
        assertContentEquals(big, again.open(blob))
        assertContentEquals(big, again.open(again.seal(big)))
        assertEquals(1, kek.opens, "one unwrap per process")
    }

    @Test fun legacyBlobsOpenThroughTheWrappingKeyAndResealToV2() {
        val kek = FakeKek()
        val sealer = EnvelopeSealer(dekFile, kek)
        val state = File(dir, "family.state").apply { writeBytes(kek.seal(big)) }
        val slot = File(dir, "lobby.slot").apply { writeBytes(sealer.seal(byteArrayOf(7, 8, 9))) } // 이미 v2
        val missing = File(dir, "gone.state")
        assertTrue(sealer.isLegacy(state.readBytes()))
        assertContentEquals(big, sealer.open(state.readBytes()), "v1 still opens")

        assertEquals(1, sealer.resealLegacy(listOf(state, slot, missing)))
        assertFalse(sealer.isLegacy(state.readBytes()))
        assertContentEquals(big, sealer.open(state.readBytes()))
        assertContentEquals(byteArrayOf(7, 8, 9), sealer.open(slot.readBytes()))
        assertFalse(File(dir, "family.state.tmp").exists(), "no tmp left behind")
        assertEquals(0, sealer.resealLegacy(listOf(state, slot)), "second run only reads")
    }

    @Test fun aFileThatFailsToResealIsLeftAsItWas() {
        val kek = FakeKek()
        val sealer = EnvelopeSealer(dekFile, kek)
        sealer.seal(big) // DEK 를 미리 만들어 둔다
        val legacy = kek.seal(big)
        val state = File(dir, "dungae.state").apply { writeBytes(legacy) }
        kek.failOpen = true
        val errors = mutableListOf<String>()
        assertEquals(0, sealer.resealLegacy(listOf(state)) { f, _ -> errors += f.name })
        assertEquals(listOf("dungae.state"), errors)
        assertContentEquals(legacy, state.readBytes())
    }

    @Test fun tamperingIsRejected() {
        val sealer = EnvelopeSealer(dekFile, FakeKek())
        val blob = sealer.seal(big)
        blob[blob.size - 1] = (blob[blob.size - 1].toInt() xor 1).toByte()
        assertFailsWith<AEADBadTagException> { sealer.open(blob) }
        assertFailsWith<IllegalArgumentException> { sealer.open(byteArrayOf(0x09, 1, 2, 3)) }
        assertFailsWith<IllegalArgumentException> { sealer.open(ByteArray(0)) }
    }

    @Test fun forgetDropsTheDataKeyAndTheWrappingKey() {
        val kek = FakeKek()
        val sealer = EnvelopeSealer(dekFile, kek)
        val blob = sealer.seal(big)
        sealer.forget()
        assertFalse(dekFile.exists())
        assertFalse(kek.exists())
        assertFailsWith<IllegalStateException> { sealer.open(blob) } // 열 키가 없다
        assertContentEquals(big, sealer.open(sealer.seal(big)), "the next seal starts a fresh key")
    }

    @Test fun aLostWrappingKeyStartsAFreshDataKeyOnlyWhenSealing() {
        val kek = FakeKek()
        val blob = EnvelopeSealer(dekFile, kek).seal(big)
        kek.forget() // 기기 초기화 · 앱 데이터 삭제처럼 Keystore 키만 사라짐
        val sealer = EnvelopeSealer(dekFile, kek)
        assertFailsWith<IllegalStateException> { sealer.open(blob) }
        assertTrue(dekFile.isFile, "opening never replaces the data key file")
        assertContentEquals(big, sealer.open(sealer.seal(big)))
    }

    @Test fun aTransientUnwrapFailureNeverOverwritesTheDataKey() {
        val kek = FakeKek()
        val blob = EnvelopeSealer(dekFile, kek).seal(big)
        val wrapped = dekFile.readBytes()
        kek.failOpen = true
        val sealer = EnvelopeSealer(dekFile, kek)
        assertFailsWith<IllegalStateException> { sealer.seal(big) }
        assertContentEquals(wrapped, dekFile.readBytes())
        kek.failOpen = false
        assertContentEquals(big, sealer.open(blob), "the same data key opens once the keystore answers")
    }
}
