// 앱 설정(SharedPreferences). 비밀은 세션 값(CF Access 토큰) 하나 — Keystore 로 봉인해 base64 로 둔다. 나머지는 공개 값.
// 서버(#584): `relayUrl`(정규형 base URL) + `serverName`(`.well-known/hande` 의 표시 이름) — 설정 화면의 「서버 찾기」(`ServerDiscovery`)가 함께 채운다.
// 기기 ID = `<actor>-android-<6 hex>`(iOS 의 `<actor>-iphone-<6 hex>` 와 같은 모양). 접미는 한 번 만들고 고정 — 바꾸면 다른 기기다.
package com.seoyoon_family.hande.core

import android.content.Context
import android.util.Base64
import java.security.SecureRandom

class Settings(context: Context, private val sealer: EnvelopeSealer) : RoomOrderSync.Store, PushRegistration.Store, NicknameSync.Store {
    private val prefs = context.getSharedPreferences("hande", Context.MODE_PRIVATE)

    var relayUrl: String?
        get() = prefs.getString("relay_url", null)?.takeIf { it.isNotBlank() }
        set(value) { prefs.edit().putString("relay_url", value?.trim()?.trimEnd('/')).apply() }

    /** 서버 표시 이름(#584 — `.well-known/hande` 의 `name`). 릴레이 주소와 함께 저장한다; 문서가 없는 서버(주소 직접 입력)는 null. */
    var serverName: String?
        get() = prefs.getString("server_name", null)?.takeIf { it.isNotBlank() }
        set(value) { if (value.isNullOrBlank()) prefs.edit().remove("server_name").apply() else prefs.edit().putString("server_name", value.trim()).apply() }

    /**
     * 가족 운영자가 정해 준 영문 이름(소문자 시작, 영문 소문자·숫자 2~16자). 등록된 뒤에는 바꿀 수 없다(기기 ID 의 일부) —
     * 등록 전에는 「이름 다시 입력」(#1031 B, [forgetDevice])으로 다시 고른다.
     */
    var actor: String?
        get() = prefs.getString("actor", null)?.takeIf { it.isNotBlank() }
        set(value) { prefs.edit().putString("actor", value).apply() }

    val deviceSuffix: String
        get() = prefs.getString("device_suffix", null) ?: ByteArray(3).also { SecureRandom().nextBytes(it) }
            .joinToString("") { "%02x".format(it) }
            .also { prefs.edit().putString("device_suffix", it).apply() }

    val deviceId: String? get() = actor?.let { "$it-android-$deviceSuffix" }

    /** CF Access 세션 값(운영자용 직접 입력). 저장은 봉인본. */
    var accessToken: String?
        get() = prefs.getString("access_token_sealed", null)?.let {
            runCatching {
                val sealed = Base64.decode(it, Base64.NO_WRAP)
                val plain = sealer.open(sealed)
                // #1135: 옛 형식(Keystore 직접 봉인)이면 한 번 데이터 키 봉인으로 바꿔 둔다 — 다음부터는 빠르게 열린다.
                if (sealer.isLegacy(sealed)) prefs.edit().putString("access_token_sealed", Base64.encodeToString(sealer.seal(plain), Base64.NO_WRAP)).apply()
                String(plain, Charsets.UTF_8)
            }.getOrNull()
        }?.takeIf { it.isNotBlank() }
        set(value) {
            if (value.isNullOrBlank()) prefs.edit().remove("access_token_sealed").apply()
            else prefs.edit().putString("access_token_sealed", Base64.encodeToString(sealer.seal(value.trim().toByteArray(Charsets.UTF_8)), Base64.NO_WRAP)).apply()
        }

    /** 진행 중인 가족 로그인의 `state`(비밀 아님 — 공개 난수). 브라우저가 열려 있는 동안 프로세스가 죽어도 콜백을 검증할 수 있게 둔다. */
    var pendingLoginState: String?
        get() = prefs.getString("login_state", null)?.takeIf { it.isNotBlank() }
        set(value) { if (value == null) prefs.edit().remove("login_state").apply() else prefs.edit().putString("login_state", value).apply() }

    val isConfigured: Boolean get() = relayUrl != null && actor != null

    /** 화면 테마(한데 디자인 1차): `HandeThemeMode.key` — `"night"`(기본, 없으면 밤) · `"day"`(낮불) · `"sun"`(볕) · `"auto"`(시스템). 공개 값. `wipe()` 로 함께 지워진다(= 밤). */
    var theme: String?
        get() = prefs.getString("theme", null)?.takeIf { it.isNotBlank() }
        set(value) { if (value.isNullOrBlank()) prefs.edit().remove("theme").apply() else prefs.edit().putString("theme", value.trim()).apply() }

    /** 설정 「화면」 「↑/↓ 키 이동」(#833 · iOS #768): `HardwareKeys.ArrowScrollStep.raw`(없으면 보통 = 보이는 칸 1/3). 키는 iOS 와 같다. 공개 값. */
    var arrowScrollStep: String?
        get() = prefs.getString(HardwareKeys.ArrowScrollStep.STORAGE_KEY, null)?.takeIf { it.isNotBlank() }
        set(value) {
            if (value.isNullOrBlank()) prefs.edit().remove(HardwareKeys.ArrowScrollStep.STORAGE_KEY).apply()
            else prefs.edit().putString(HardwareKeys.ArrowScrollStep.STORAGE_KEY, value).apply()
        }

    /** 형제 기기 초대 대기열(#574, `SelfService.encodeSiblingQueue` 형식 — 공개 값: 기기 ID·방 이름·시각). 비면 지운다. */
    var siblingQueue: String?
        get() = prefs.getString("sibling_invites", null)?.takeIf { it.isNotBlank() }
        set(value) { if (value.isNullOrBlank()) prefs.edit().remove("sibling_invites").apply() else prefs.edit().putString("sibling_invites", value).apply() }

    /** 다시 받아들이기를 해 본 Welcome(#616, `WelcomeAdopt.encodeRetried` 형식 — 공개 값: 방 이름·seq). 비면 지운다. */
    var welcomeRetried: String?
        get() = prefs.getString("welcome_retried", null)?.takeIf { it.isNotBlank() }
        set(value) { if (value.isNullOrBlank()) prefs.edit().remove("welcome_retried").apply() else prefs.edit().putString("welcome_retried", value).apply() }

    /** 빠진 방 재탐색 상태(#616, `SiblingRescan.encodeState` 형식 — 공개 값: 시각·기기 ID·방 이름). */
    var siblingRescanState: String?
        get() = prefs.getString("sibling_rescan", null)?.takeIf { it.isNotEmpty() }
        set(value) { if (value.isNullOrEmpty()) prefs.edit().remove("sibling_rescan").apply() else prefs.edit().putString("sibling_rescan", value).apply() }

    /** 멈춘 참여 복구 기록(#875, `SiblingRepair.encodeState` 형식 — 줄마다 `target|room|atMs`, 공개 값만). */
    var siblingRepairState: String?
        get() = prefs.getString("sibling_repair", null)?.takeIf { it.isNotEmpty() }
        set(value) { if (value.isNullOrEmpty()) prefs.edit().remove("sibling_repair").apply() else prefs.edit().putString("sibling_repair", value).apply() }

    /** 설정 「빠진 방 다시 찾기」 끄기(#616, 기본 켜짐 = false — 켜면 키를 지운다). */
    var siblingRescanOff: Boolean
        get() = prefs.getBoolean("sibling_rescan_off", false)
        set(value) { if (value) prefs.edit().putBoolean("sibling_rescan_off", true).apply() else prefs.edit().remove("sibling_rescan_off").apply() }

    /**
     * 「무시」한 새 기기 승인 요청(#574 후속, `SelfService.encodeDismissals` 형식 — 공개 값: 후보 기기 ID·그 후보의 `created_at`).
     * 프로세스가 다시 떠도 숨긴 채로 두고, 후보 TTL(10분)이 지나면 항목이 스스로 만료된다. 비면 지운다.
     */
    var dismissedCandidates: String?
        get() = prefs.getString("dismissed_candidates", null)?.takeIf { it.isNotBlank() }
        set(value) { if (value.isNullOrBlank()) prefs.edit().remove("dismissed_candidates").apply() else prefs.edit().putString("dismissed_candidates", value).apply() }

    // ---- 읽음 위치(#571 후속, 웹 localStorage `hande:readSeq:<device>:<room>` 과 같은 뜻) ----
    // `messages.db` 는 iOS 와 동결 DDL 을 공유하므로 열을 더하지 않고 여기 둔다. 공개 값(seq 는 릴레이 메타데이터). 줄어들지 않는다.

    /** 이 기기가 `room` 에서 본 마지막 seq(없으면 0). */
    fun readSeq(room: String): Long = prefs.getLong("read_seq:$room", 0L).coerceAtLeast(0L)

    /** `seq` 까지 봤다 — 지금 값보다 클 때만 저장하고, 결과 값을 돌려준다. */
    fun markRead(room: String, seq: Long): Long {
        val current = readSeq(room)
        if (seq <= current) return current
        prefs.edit().putLong("read_seq:$room", seq).apply()
        return seq
    }

    // ---- 대화 목록 순서(#715 room-order v1 · #549, 웹 localStorage `hande:room-order:<device>` · iOS `hande.roomOrder` 와 같은 뜻) ----
    // 공개 값(방 ID 목록 — 릴레이에도 actor 단위로 둔다). 동기화 규칙은 `RoomOrderSync`. `wipe()` 로 함께 지워진다.

    /** 이 기기의 방 순서(`RoomOrder.encode` 형식 JSON 배열). 비면 지운다(= 기본 순서). */
    override var roomOrder: List<String>
        get() = RoomOrder.decode(prefs.getString("room_order", null))
        set(value) { if (value.isEmpty()) prefs.edit().remove("room_order").apply() else prefs.edit().putString("room_order", RoomOrder.encode(value)).apply() }

    /** 마지막으로 본 서버 순서 revision(0 = 서버에 저장된 적 없음/모름). 다음 PUT 의 `base_revision`. */
    override var roomOrderRevision: Long
        get() = prefs.getLong("room_order_revision", 0L).coerceAtLeast(0L)
        set(value) { prefs.edit().putLong("room_order_revision", value.coerceAtLeast(0L)).apply() }

    /** 서버에 아직 올리지 못한 로컬 변경이 있다(오프라인 이동·일시 실패 — 다음 주기에 다시 올린다). */
    override var roomOrderPending: Boolean
        get() = prefs.getBoolean("room_order_pending", false)
        set(value) { prefs.edit().putBoolean("room_order_pending", value).apply() }

    // ---- 사람 닉네임(#1077 nickname v1, 웹 localStorage `hande:nicknames` 와 같은 뜻) ----
    // 공개 값(릴레이가 가족 모두에게 내주는 표 — actor → 닉네임). 릴레이 전체 공통이라 기기별 키가 아니다. 오프라인 시작·알림 제목이 이 표로 먼저 그린다.
    // 동기화 규칙은 `NicknameSync`. `wipe()` 로 함께 지워진다.

    /** 마지막으로 받은 닉네임 표(`Nicknames.encode` 형식 JSON 객체). 비면 지운다(= 기본 이름 표). */
    override var nicknames: Map<String, String>
        get() = Nicknames.decode(prefs.getString("nicknames", null))
        set(value) { if (value.isEmpty()) prefs.edit().remove("nicknames").apply() else prefs.edit().putString("nicknames", Nicknames.encode(value)).apply() }

    /**
     * 마지막으로 받은 봇 주인 표(#1077 v1.1, 웹 localStorage `hande:nickname-owners` — 봇 actor → 주인 actor, `Nicknames.encode` 형식). 공개 값(릴레이가
     * 가족 모두에게 내준다). 오프라인 시작·FCM 알림 제목도 주인이 정한 봇 이름으로 그린다. 비면 지운다(= 봇 이름은 모두 고정 표).
     */
    override var nicknameOwners: Map<String, String>
        get() = Nicknames.decodeOwners(prefs.getString("nickname_owners", null))
        set(value) { if (value.isEmpty()) prefs.edit().remove("nickname_owners").apply() else prefs.edit().putString("nickname_owners", Nicknames.encode(value)).apply() }

    // ---- 알림(#904 D) ----
    // 공개 값만: 릴레이에 올린 FCM 등록의 지문(sha256)·시각(`PushRegistration`) — 토큰 원문은 두지 않는다. `wipe()` 로 함께 지워진다.

    /** 릴레이에 마지막으로 올린 푸시 등록(`ok|<지문>|<ms>` · `refused|…`). 없으면 null. */
    override var pushRegistered: String?
        get() = prefs.getString("push_registered", null)?.takeIf { it.isNotBlank() }
        set(value) { if (value.isNullOrBlank()) prefs.edit().remove("push_registered").apply() else prefs.edit().putString("push_registered", value).apply() }

    /** Android 13+ 알림 권한을 한 번 물었다 — 거절한 사람에게 앱을 열 때마다 다시 묻지 않는다(다시 켜기는 시스템 설정에서). */
    var notificationsAsked: Boolean
        get() = prefs.getBoolean("notifications_asked", false)
        set(value) { prefs.edit().putBoolean("notifications_asked", value).apply() }

    /**
     * 이 기기 지우기(#584 Play 「계정 삭제」 앱 내 경로): 설정 전부(릴레이·이름·봉인된 세션 값·로그인 state·대기열·읽음 위치·방 순서·닉네임 표·봇 주인 표·**기기 ID 접미**)를 지운다.
     * `commit()` — 지운 뒤 바로 처음 설정으로 가므로 디스크 반영을 기다린다. 다음 `deviceSuffix` 는 새 난수 = 새 기기.
     */
    fun wipe() { prefs.edit().clear().commit() }

    /**
     * 등록 전 「이름 다시 입력」(#1031 B): **기기에 묶인 값만** 지운다 — 이름·기기 ID 접미·로그인 state·초대 대기열·「무시」한 후보·읽음 위치·
     * 방 순서·푸시 등록 기록 등. 같은 사람·같은 서버이므로 [RechoosePrefs.KEEP](서버 주소·이름 표시·봉인된 세션 값·화면 설정·릴레이 공통 표)는
     * 그대로 둔다 — 남길 목록을 적는 방식이라 나중에 생기는 기기별 키는 기본으로 지워진다. 봉인된 세션 값은 봉인본을 그대로 옮긴다
     * (Keystore 봉인 키는 허브가 남긴다). `commit()` — 지운 뒤 바로 처음 설정의 ② 이름으로 간다. Editor 는 `clear` 를 put 보다 먼저 적용한다.
     */
    fun forgetDevice() {
        val edit = prefs.edit().clear()
        for ((key, value) in RechoosePrefs.kept(prefs.all)) when (value) {
            is String -> edit.putString(key, value)
            is Boolean -> edit.putBoolean(key, value)
            is Long -> edit.putLong(key, value)
            is Int -> edit.putInt(key, value)
            is Float -> edit.putFloat(key, value)
            is Set<*> -> edit.putStringSet(key, value.filterIsInstance<String>().toSet())
        }
        edit.commit()
    }

    companion object {
        private val ACTOR = Regex("^[a-z][a-z0-9]{1,15}$")
        fun validActor(s: String) = ACTOR.matches(s)
    }
}
