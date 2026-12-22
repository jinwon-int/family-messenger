// 봉인(#338 §2 키 보호 · HOST-CONTRACT §3 `persist`)의 봉투 암호화(#1135): 큰 봉인본(방 상태 · 로비 슬롯 · 세션 값)은 메모리에 둔
// 데이터 키(DEK, AES-256)로 소프트웨어 AES-GCM 봉인하고, Keystore 키(KEK — `KeystoreSealer`, StrongBox 가 있으면 거기, 없으면 TEE,
// 비수출)는 32 바이트 DEK 하나만 감싼다. Jetpack Security EncryptedFile(Tink keyset 을 Keystore 키로 감싸는 방식)과 같은 구조다.
// 전에는 상태 전체(방마다 40 KB 안팎)를 KEK 로 바로 봉인했다 — StrongBox 는 처리량이 매우 낮아 어떤 기기에서는 봉인 · 해제 한 번에
// 10 초가 넘었고, 그 일이 허브 잠금 안에서 돌아 보내기 · 받기가 함께 멈췄다(#1135). 이제 KEK 는 시작할 때 DEK 를 한 번 푼다.
//
// 형식: v2 `0x02 ‖ nonce(12) ‖ ciphertext‖tag`(AAD = 머리 바이트 0x02). v1 `0x01 ‖ iv(12) ‖ ciphertext‖tag`(KEK 직접 봉인)은 읽기만
// 한다 — [resealLegacy] 가 시작 때 v2 로 바꾼다. DEK 파일 = KEK 로 봉인한 v1 블롭(`Kek.seal(dek)`). 키를 잃으면(기기 초기화 · 앱 데이터
// 삭제) 상태는 복구 불가 — 전과 같다(기기 = 신원). android.* 없음 — JVM 단위 테스트(`EnvelopeSealerTest`)로 돈다.
package com.seoyoon_family.hande.core

import java.io.File
import java.io.FileOutputStream
import java.nio.channels.FileChannel
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.nio.file.StandardOpenOption
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** DEK 를 감싸는 키(Android 는 `KeystoreSealer`). [seal]/[open] 은 v1 형식(`0x01 ‖ iv ‖ …`) — 옛 봉인본도 이것으로 연다. */
interface Kek {
    fun seal(plain: ByteArray): ByteArray
    fun open(sealed: ByteArray): ByteArray
    /** KEK 가 키 저장소에 있는가. 없으면 감싼 DEK 는 다시 열 수 없다. */
    fun exists(): Boolean
    fun forget()
    /** 키 보관 위치 설명(화면 · 로그용, 비밀 아님). */
    fun describe(): String
}

class EnvelopeSealer(
    private val dekFile: File,
    private val kek: Kek,
    private val random: SecureRandom = SecureRandom(),
) {
    @Volatile private var cached: SecretKey? = null

    fun seal(plain: ByteArray): ByteArray {
        val nonce = ByteArray(NONCE_BYTES).also(random::nextBytes)
        val cipher = Cipher.getInstance(ALGORITHM)
        cipher.init(Cipher.ENCRYPT_MODE, dek(create = true), GCMParameterSpec(TAG_BITS, nonce))
        cipher.updateAAD(HEADER_V2)
        return HEADER_V2 + nonce + cipher.doFinal(plain)
    }

    fun open(sealed: ByteArray): ByteArray {
        require(sealed.isNotEmpty()) { "sealed blob: empty" }
        return when (sealed[0]) {
            V2 -> {
                require(sealed.size > 1 + NONCE_BYTES) { "sealed blob: short" }
                val cipher = Cipher.getInstance(ALGORITHM)
                cipher.init(Cipher.DECRYPT_MODE, dek(create = false), GCMParameterSpec(TAG_BITS, sealed, 1, NONCE_BYTES))
                cipher.updateAAD(HEADER_V2)
                cipher.doFinal(sealed, 1 + NONCE_BYTES, sealed.size - 1 - NONCE_BYTES)
            }
            V1 -> kek.open(sealed)
            else -> throw IllegalArgumentException("sealed blob: bad header")
        }
    }

    /** KEK 로 바로 봉인한 옛 형식(v1)인가. */
    fun isLegacy(sealed: ByteArray): Boolean = sealed.isNotEmpty() && sealed[0] == V1

    /**
     * 옛 형식(v1) 파일을 v2 로 다시 봉인한다(원자 교체 — tmp → fsync → rename). 없는 파일 · 이미 v2 인 파일은 건너뛴다. 한 파일이 실패해도
     * 나머지는 계속하고 그 파일은 그대로 둔다(다음 시작 때 다시, 그동안은 v1 으로 열린다). 돌려준 수 = 바꾼 파일 수.
     */
    fun resealLegacy(files: List<File>, onError: (File, Exception) -> Unit = { _, _ -> }): Int {
        var done = 0
        for (f in files) {
            try {
                if (!f.isFile) continue
                val bytes = f.readBytes()
                if (!isLegacy(bytes)) continue
                writeAtomic(f, seal(kek.open(bytes)))
                done += 1
            } catch (e: Exception) {
                onError(f, e)
            }
        }
        return done
    }

    fun describe(): String = Strings.keyCustodyEnvelope(kek.describe())

    /** 이 기기 지우기(#584): DEK 파일 · 메모리의 DEK · KEK 를 모두 지운다. 다음 [seal] 이 새 키를 만든다. */
    @Synchronized
    fun forget() {
        cached = null
        dekFile.delete()
        kek.forget()
    }

    /**
     * DEK(한 번 풀면 프로세스 동안 메모리에). DEK 파일이 있는데 KEK 가 없으면 그 DEK 는 영영 열 수 없다 — [create] 면 새로 만든다(전에
     * KEK 를 잃었을 때 상태를 잃던 것과 같다). KEK 가 있는데 풀기가 실패하면 그대로 던진다 — 일시 오류일 수 있으니 DEK 파일을 덮어쓰지 않는다.
     */
    @Synchronized
    private fun dek(create: Boolean): SecretKey {
        cached?.let { return it }
        if (dekFile.isFile) {
            if (kek.exists()) {
                val raw = kek.open(dekFile.readBytes())
                try {
                    check(raw.size == DEK_BYTES) { "state key: bad length" }
                    return SecretKeySpec(raw, "AES").also { cached = it }
                } finally {
                    raw.fill(0)
                }
            }
            check(create) { "state key: wrapping key missing" }
            dekFile.delete()
        } else {
            check(create) { "state key: none" }
        }
        val raw = ByteArray(DEK_BYTES).also(random::nextBytes)
        try {
            dekFile.parentFile?.mkdirs()
            writeAtomic(dekFile, kek.seal(raw))
            return SecretKeySpec(raw, "AES").also { cached = it }
        } finally {
            raw.fill(0)
        }
    }

    private fun writeAtomic(target: File, bytes: ByteArray) {
        val dir = target.absoluteFile.parentFile
        val tmp = File(dir, target.name + ".tmp")
        FileOutputStream(tmp).use { out ->
            out.write(bytes)
            out.fd.sync()
        }
        Files.move(tmp.toPath(), target.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        try {
            FileChannel.open(dir.toPath(), StandardOpenOption.READ).use { it.force(true) }
        } catch (_: Exception) {
            // 일부 파일 시스템은 디렉터리 fsync 를 지원하지 않는다 — rename 자체는 원자적.
        }
    }

    companion object {
        const val V1: Byte = 0x01
        const val V2: Byte = 0x02
        private val HEADER_V2 = byteArrayOf(V2)
        private const val ALGORITHM = "AES/GCM/NoPadding"
        private const val NONCE_BYTES = 12
        private const val TAG_BITS = 128
        private const val DEK_BYTES = 32
    }
}
