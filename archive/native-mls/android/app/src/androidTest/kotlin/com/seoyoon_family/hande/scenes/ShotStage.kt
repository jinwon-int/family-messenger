// 장면 촬영의 무대(ShotRunner) — 지어낸 사람 · 시각 · 방으로 화면 상태(`HubUi` · `RoomUi`)를 만든다. 허브 · 릴레이 · 네트워크는 쓰지 않는다.
// 사람 · 방 이름 · 시각은 웹 `web/hande/tools/scenes.js`, iOS `FamilyChatTests/Scenes/ShotStage.swift` 와 같다. 그래야 세 앱의 그림을 나란히 놓고 볼 수 있다.
package com.seoyoon_family.hande.scenes

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import com.seoyoon_family.hande.HandeApp
import com.seoyoon_family.hande.core.AgentActors
import com.seoyoon_family.hande.core.AttachmentFiles
import com.seoyoon_family.hande.core.CandidateUi
import com.seoyoon_family.hande.core.HubNotice
import com.seoyoon_family.hande.core.HubUi
import com.seoyoon_family.hande.core.MessageUi
import com.seoyoon_family.hande.core.OutgoingUi
import com.seoyoon_family.hande.core.Phase
import com.seoyoon_family.hande.core.RoomUi
import com.seoyoon_family.hande.core.SelfService
import com.seoyoon_family.hande.core.Settings
import com.seoyoon_family.hande.core.StatusUi
import com.seoyoon_family.hande.core.Strings
import com.seoyoon_family.hande.core.ThumbnailSizing
import java.time.LocalDate
import java.time.ZoneId

/** 장면에 나오는 기기와 이름. 모두 지어낸 것이다. */
object ShotCast {
    /** 이 안드로이드 폰. */
    const val ME = "owner-android-4d5e6f"
    /** 같은 사람의 웹. */
    const val MY_WEB = "owner-web-1a2b3c"
    const val MOM = "mom-iphone-7a8b9c"
    const val DAD = "dad-android-0d1e2f"
    const val HARAM = "haram-mac"
    const val NURI = "nuri-server"
    const val DAON = "daon-server"
    const val RAON = "raon-server"
    const val MARU = "maru-phone"
    const val SAERON = "saeron-server"
    const val ALERT_BOT = "fleet-bot"
    const val LEDGER_BOT = "card-bot"
    /** 승인을 기다리는 새 기기. */
    const val NEW_PHONE = "owner-android-7b8c9d"

    /** 방 ID. 에이전트 방은 앱처럼 에이전트 이름이 곧 방 ID 다. */
    const val ROOM_LONG_NAME = "winter-trip-long"
    /** 보고서를 접어 두는 방(`AgentMarkdown.REPORT_FOLD_ROOMS`) — 이 ID 여야 접힌다. */
    const val ROOM_NEWS = "community-news"

    /** 사람 닉네임 표(릴레이가 주는 것과 같은 꼴). */
    val PEOPLE = mapOf("owner" to "오너", "mom" to "엄마", "dad" to "아빠")
    /** 내가 주인인 에이전트. */
    val OWNERS = mapOf("haram" to "owner", "nuri" to "owner")

    private val AGENTS = mapOf("haram" to "하람✴️", "nuri" to "누리✳️", "daon" to "다온✴️", "raon" to "라온✳️", "maru" to "마루✴️", "saeron" to "새론✴️")
    /** 바쁜 목록(`ShotTalks.busy`)에만 나오는 방 이름. */
    private val MORE_ROOMS = mapOf("gaon" to "가온✳️", "narae" to "나래✴️", "dodam" to "도담✳️", "mir" to "미르✴️", "ara" to "아라✳️")
    private val SERVICES = mapOf("fleet" to "🔔 서버 알림", "card" to "💳 가계부 알림")
    private val ROOMS = mapOf(
        "server-alerts" to "🔔 서버 알림", "ledger-alerts" to "💳 가계부 알림", "trip" to "겨울 여행 준비", "reading" to "책 모임",
        "shopping" to "주말 장보기", "movie" to "영화 고르기", "birthday" to "생일 준비",
        ROOM_LONG_NAME to "겨울 여행 준비와 기차표 예매를 함께 하는 아주 긴 이름의 방",
    )

    /** 앱의 고정 이름표에 지어낸 이름을 더한다(이 프로세스 안에서만). 표는 읽기 전용으로 내놓지만 속은 고칠 수 있는 LinkedHashMap 이다. */
    fun introduce() {
        (AgentActors.NAMES as MutableMap<String, String>).putAll(AGENTS)
        (AgentActors.ACTORS as MutableSet<String>).addAll(AGENTS.keys)
        (AgentActors.SERVICE_NAMES as MutableMap<String, String>).putAll(SERVICES)
        (AgentActors.ROOM_NAMES as MutableMap<String, String>).putAll(ROOMS + MORE_ROOMS)
        AgentActors.useNicknames(PEOPLE)
        AgentActors.useNicknameOwners(OWNERS)
    }
}

/** 장면의 시각. 촬영 스크립트가 에뮬레이터 시계를 2026-12-22 오후 5:05(한국)로 맞춰 두고 부른다. */
object ShotClock {
    /** 오늘([day] 0) 또는 며칠 전(음수)의 그 시각(ms). */
    fun at(hour: Int, minute: Int, day: Int = 0): Long {
        val zone = ZoneId.systemDefault()
        return LocalDate.now(zone).plusDays(day.toLong()).atTime(hour, minute).atZone(zone).toInstant().toEpochMilli()
    }
}

/** 첨부 하나. [bytes] 가 null 이면 받지 못한 파일이다. */
class ShotFile(val name: String, val size: Long, val photo: Boolean, val bytes: ByteArray? = null)

/** 방에 넣는 글 하나 — 글이거나([body]) 첨부다([file]). */
class ShotLine(val at: Long, val who: String, val body: String, val file: ShotFile? = null, val unreadable: Boolean = false)

/** 대화를 채운 방 하나와 그 첨부. */
class ShotRoom(val ui: RoomUi, private val files: Map<Long, ShotFile> = emptyMap()) {
    fun preview(seq: Long): ThumbnailSizing.Preview? = files[seq]?.let { ThumbnailSizing.Preview(candidate = it.photo) }

    fun open(seq: Long): AttachmentFiles.OpenResult {
        val file = files[seq]
        val bytes = file?.bytes ?: return AttachmentFiles.OpenFailed(Strings.attachmentOpenFailed, retry = false)
        return AttachmentFiles.Opened(bytes, if (file.photo) "image/jpeg" else "application/octet-stream", if (file.photo) "image" else "file", file.name)
    }

    fun with(change: RoomUi.() -> RoomUi): ShotRoom = ShotRoom(ui.change(), files)

    companion object {
        /** 웹 장면과 같은 번호에서 시작한다(답의 인용이 「#301」을 가리킨다). */
        private const val FIRST_SEQ = 301L

        fun of(
            id: String, lines: List<ShotLine>, statuses: List<StatusUi> = emptyList(), outgoing: List<OutgoingUi> = emptyList(), unread: Boolean = false,
        ): ShotRoom {
            val messages = lines.mapIndexed { i, line ->
                MessageUi(
                    seq = FIRST_SEQ + i, sender = line.who, text = line.file?.let { Strings.attachmentNamed(it.name, it.size) } ?: line.body,
                    mine = AgentActors.actorOf(line.who) == "owner", attachment = line.file != null, undecryptable = line.unreadable, receivedAtMs = line.at,
                )
            }
            val files = lines.withIndex().mapNotNull { (i, line) -> line.file?.let { FIRST_SEQ + i to it } }.toMap()
            return ShotRoom(
                RoomUi(
                    id, joined = true, halted = null, messages = messages, unread = unread, statuses = statuses, working = statuses.lastOrNull()?.text,
                    outgoing = outgoing, senders = lines.map { it.who }.distinct(),
                ),
                files,
            )
        }
    }
}

/** 화면에 넘기는 상태. */
object ShotStage {
    const val SERVER = "hande.example.com"
    const val FINGERPRINT = "3f9a0c7e5b2d41a8c6e09f7d1b3a5c2e84d6f0a1927b3c5d6e8f0a2b4c6d8e1f"

    fun hub(
        rooms: List<ShotRoom> = emptyList(), phase: Phase = Phase.Ready, candidates: List<CandidateUi> = emptyList(), connecting: Boolean = false,
        notice: HubNotice? = null, deviceId: String = ShotCast.ME,
    ): HubUi = HubUi(
        phase = phase, deviceId = deviceId, fingerprint = FINGERPRINT, keyCustody = "Android Keystore (StrongBox)", rooms = rooms.map { it.ui },
        lobbyLive = 8, lobbyMax = 10, connecting = connecting, notice = notice, candidates = candidates, devices = devices, server = "우리 집",
        nicknames = ShotCast.PEOPLE, nicknameOwners = ShotCast.OWNERS,
    )

    /** 승인을 기다리는 새 기기 하나. */
    fun candidate(): CandidateUi = CandidateUi(
        ShotCast.NEW_PHONE, "owner", FINGERPRINT, expiresAt = ShotClock.at(17, 11), busy = false, message = null, createdAt = ShotClock.at(17, 1),
    )

    private val devices: SelfService.RolesView = SelfService.RolesView(
        canSign = true, actor = "owner",
        devices = listOf(
            device(ShotCast.ME, FINGERPRINT, registrar = true, isSelf = true, lastRegistrar = true),
            device(ShotCast.MY_WEB, FINGERPRINT.reversed(), grant = true),
            device("owner-pc-c0ffee", FINGERPRINT.drop(8) + FINGERPRINT.take(8), status = "revoked"),
        ),
    )

    private fun device(
        id: String, fingerprint: String, status: String = SelfService.STATUS_ACTIVE, registrar: Boolean = false, isSelf: Boolean = false,
        grant: Boolean = false, lastRegistrar: Boolean = false,
    ) = SelfService.DeviceRow(
        deviceId = id, actor = "owner", fingerprint = fingerprint, status = status, roles = if (registrar) listOf("member", "registrar") else listOf("member"),
        registrar = registrar, isSelf = isSelf, grant = grant, release = false, lastRegistrar = lastRegistrar,
    )

    /** 지어낸 설정 한 벌([name] 마다 따로). 앱의 저장소(`hande`)는 건드리지 않고 다른 이름의 저장소에 둔다. */
    fun settings(context: Context, name: String, relay: String? = null, actor: String? = null): Settings {
        val app = context.applicationContext as HandeApp
        val apart = object : ContextWrapper(app) {
            override fun getSharedPreferences(file: String?, mode: Int): SharedPreferences = super.getSharedPreferences("shots-$name-$file", mode)
        }
        apart.getSharedPreferences("hande", Context.MODE_PRIVATE).edit().clear().commit()
        return Settings(apart, app.sealer).also { made ->
            if (relay != null) made.relayUrl = relay
            if (actor != null) made.actor = actor
        }
    }
}
