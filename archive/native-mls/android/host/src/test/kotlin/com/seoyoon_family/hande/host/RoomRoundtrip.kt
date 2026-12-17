// #366 3b · #338 스파이크 A 2차 — JVM(Linux) 왕복: Kotlin 바인딩(`MlsRoom`) + 호스트 어댑터(`FileRoomStore`) + in-memory 릴레이로
// `ios-ffi/tests/room_host.rs` 와 같은 시나리오를 돈다. 외부 테스트 프레임워크 없이 `main` 하나(JUnit 의존 0). 실패면 exit 1.
// 실행: android/scripts/jvm-roundtrip.sh (KOTLINC · JNA_JAR · BINDINGS_DIR · FFI_LIB_DIR).
package com.seoyoon_family.hande.host

import com.seoyoon_family.hande.mls.MlsCandidateList
import com.seoyoon_family.hande.mls.MlsCandidatePost
import com.seoyoon_family.hande.mls.MlsException
import com.seoyoon_family.hande.mls.MlsFileV2Kind
import com.seoyoon_family.hande.mls.MlsFileV2Outgoing
import com.seoyoon_family.hande.mls.MlsInvite
import com.seoyoon_family.hande.mls.MlsLobbySlot
import com.seoyoon_family.hande.mls.MlsLobby
import com.seoyoon_family.hande.mls.MlsPolicyCommit
import com.seoyoon_family.hande.mls.MlsRoom
import com.seoyoon_family.hande.mls.RoomEvent
import com.seoyoon_family.hande.mls.RoomException
import com.seoyoon_family.hande.mls.SendResult
import com.seoyoon_family.hande.mls.fileV2Check
import com.seoyoon_family.hande.mls.fileV2Classify
import com.seoyoon_family.hande.mls.fileV2DisplayName
import com.seoyoon_family.hande.mls.fileV2Open
import com.seoyoon_family.hande.mls.fileV2Seal
import com.seoyoon_family.hande.mls.fileV2Sniff
import java.io.File
import java.nio.file.Files
import java.security.MessageDigest
import kotlin.system.exitProcess

private const val BASE = "http://relay.test"
private val failures = mutableListOf<String>()

private fun check(cond: Boolean, what: String) { if (!cond) { failures += what; println("  FAIL $what") } else println("  ok   $what") }

/** 한 기기 = 방 하나의 `MlsRoom` + 파일 저장소(임시 디렉터리) + 수신 기록. */
private class Device(val identity: String, relay: InMemoryRelay, dir: File) {
    val events = mutableListOf<RoomEvent>()
    val texts = mutableListOf<Triple<Long, String, String>>()
    /** (client_id, 평문) — file-v2 설명자처럼 글이 아닌 메시지를 그대로 본다(#366 C). */
    val raw = mutableListOf<Pair<String, ByteArray>>()
    /** (seq, 릴레이 기록 시각 created_at) — 호스트 콜백까지 그대로 오는지(#1110). */
    val created = mutableListOf<Pair<Long, Long>>()
    val store = FileRoomStore(dir, "room-a", onEvent = { events += it }, onMessage = { seq, sender, cid, pt, at -> texts += Triple(seq, sender, String(pt)); raw += cid to pt; created += seq to at })
    var room: MlsRoom = MlsRoom(identity, "room-a", BASE, relay, store)

    /** 영속된 쌍으로 새 인스턴스를 만든다(재시작 대역). */
    fun restart(relay: InMemoryRelay) {
        val (state, sync) = store.load() ?: error("nothing persisted for $identity")
        room.close()
        room = MlsRoom.`import`(identity, "room-a", state, sync, BASE, relay, store)
    }
}

/** owner 가 방을 만들고 peer 를 초대(`invite`, 로컬 merge) → Welcome 게시 → peer 가 poll 로 join. */
private fun founded(relay: InMemoryRelay, tmp: File): Pair<Device, Device> {
    val owner = Device("owner-phone", relay, File(tmp, "owner"))
    val peer = Device("owner-pc", relay, File(tmp, "peer"))
    peer.room.poll()
    check(peer.events.isEmpty(), "404 no_such_room before the room exists is not an event")
    owner.room.dispatch("create", ByteArray(0))
    val kp = peer.room.dispatch("key_package", ByteArray(0))
    val welcome = owner.room.dispatch("invite", kp)
    val posted = owner.room.postWelcome(welcome, listOf("owner-pc"))
    check(posted.seq == 1L && !posted.duplicate, "welcome posted at seq 1")
    return owner to peer
}

private fun scenarioRoundtrip(tmp: File) {
    println("① two devices roundtrip")
    val relay = InMemoryRelay(BASE)
    val (owner, peer) = founded(relay, File(tmp, "s1"))
    val sent = owner.room.send("hello pc".toByteArray())
    check(sent is SendResult.Sent && sent.seq == 2L, "owner send → Sent seq 2 ($sent)")
    val id = (sent as SendResult.Sent).clientId
    check(id.startsWith("owner-phone-") && id.length == "owner-phone-".length + 8 && !id.contains("-echo-"), "dedup client_id <identity>-<8 hex>: $id")
    peer.room.poll()
    check(peer.events.any { it is RoomEvent.Joined }, "peer joined from the Welcome")
    check(peer.texts == listOf(Triple(2L, "owner-phone", "hello pc")), "peer decrypted the owner's message (${peer.texts})")
    check(peer.created == listOf(2L to InMemoryRelay.createdAt(2L)), "relay created_at reaches the host callback (#1110, ${peer.created})")
    val sync = peer.room.syncState()
    check(sync.cursor == 2L && sync.joined && sync.acked == 2L, "persisted after the page: cursor 2, acked == cursor")
    val back = peer.room.send("hello phone".toByteArray())
    check(back is SendResult.Sent && back.seq == 3L, "peer send → seq 3")
    owner.room.poll()
    check(owner.texts.lastOrNull() == Triple(3L, "owner-pc", "hello phone"), "owner decrypted the reply")
    check(owner.events.any { it is RoomEvent.OwnEvent && it.seq == 2L }, "own echo reported as OwnEvent")
    val persist = relay.trace.indexOfFirst { it.startsWith("POST application owner-phone-") }
    val stateFile = File(tmp, "s1/owner/room-a.state")
    check(persist > 0 && stateFile.exists(), "state file written before the first POST (B-H2)")
    peer.room.poll()
    check(relay.trace.any { it == "GET owner-pc after=2 ack=2" }, "next GET acks the persisted cursor (${relay.trace.filter { it.startsWith("GET owner-pc") }})")
}

private fun scenarioConflict(tmp: File) {
    println("② 409 cas_mismatch → queued → replayed after the next poll")
    val relay = InMemoryRelay(BASE)
    val (owner, peer) = founded(relay, File(tmp, "s2"))
    peer.room.poll()
    relay.bumpEpoch("room-a")
    val queued = owner.room.send("late".toByteArray())
    check(queued is SendResult.Queued, "send into a moved room → Queued ($queued)")
    check(owner.events.lastOrNull() is RoomEvent.Conflict, "Conflict event")
    check(relay.rows("room-a").none { it.kind == "application" }, "nothing stored on 409")
    owner.room.poll()
    val replayed = owner.events.filterIsInstance<RoomEvent.Replayed>().firstOrNull()
    check(replayed != null && replayed.epoch == 1L && replayed.clientId != (queued as SendResult.Queued).clientId, "replayed at epoch 1 with a fresh dedup key ($replayed)")
    peer.room.poll()
    check(peer.texts.lastOrNull()?.third == "late", "peer reads the replayed message")
}

private fun scenarioRestart(tmp: File) {
    println("③ restart from FileRoomStore (import) resumes at the cursor")
    val relay = InMemoryRelay(BASE)
    val (owner, peer) = founded(relay, File(tmp, "s3"))
    owner.room.send("one".toByteArray())
    peer.room.poll()
    check(peer.texts.map { it.third } == listOf("one"), "read one")
    val (_, sync) = peer.store.load()!!
    check(sync.cursor == 2L && sync.joined && sync.sends == 0UL, "sync file round-trips (cursor 2, joined, sends 0)")
    peer.restart(relay)
    owner.room.send("two".toByteArray())
    peer.room.poll()
    check(peer.texts.map { it.third } == listOf("one", "two"), "after restart only what came after the cursor (${peer.texts.map { it.third }})")
    val sent = peer.room.send("back".toByteArray())
    check(sent is SendResult.Sent, "the restored ratchet still encrypts ($sent)")
    val wrong = try { MlsRoom.`import`("owner-pc", "room-b", peer.store.load()!!.first, peer.store.load()!!.second, BASE, relay, peer.store); null } catch (e: RoomException) { e }
    check(wrong is RoomException.Host, "state bound to its room: import for another room is a Host error ($wrong)")
}

private fun scenarioTransientAndGap(tmp: File) {
    println("④ transport failure is transient · pruned history halts the room")
    val relay = InMemoryRelay(BASE)
    val (owner, peer) = founded(relay, File(tmp, "s4"))
    peer.room.poll()
    relay.down = true
    val err = try { owner.room.poll(); null } catch (e: RoomException) { e }
    check(err is RoomException.Relay && (err as RoomException.Relay).transient, "relay down → Relay(transient=true) ($err)")
    relay.down = false
    owner.room.poll()
    for (t in listOf("a", "b", "c")) owner.room.send(t.toByteArray())
    relay.pruneBefore("room-a", 4)
    peer.room.poll()
    check(peer.store.isHalted() && peer.store.haltReason() == "history_gap", "gap → halted marker 'history_gap' (${peer.store.haltReason()})")
    check(peer.room.syncState().cursor == 1L && peer.texts.isEmpty(), "nothing of the page moved")
    val before = relay.trace.count { it.startsWith("GET owner-pc") }
    peer.room.poll()
    check(relay.trace.count { it.startsWith("GET owner-pc") } == before, "a halted room is never fetched again")
    peer.restart(relay)
    check(peer.room.syncState().halted, "halt survives a restart via the persisted sync")
}

/** #366 3c — 기기 수준 객체 `MlsLobby`: 로비 key package 보충·Welcome 받아들이기(`MlsRoom.adopt`)·방 목록·방 닫기·푸시 등록. */
private fun scenarioLobby(tmp: File) {
    println("⑤ lobby: replenish → steward invites with a lobby package → adopt → rooms · close · push")
    val relay = InMemoryRelay(BASE)
    val dir = File(tmp, "s5")
    val lobbyStore = FileLobbyStore(File(dir, "phone"))
    var lobby = MlsLobby("owner-phone", BASE, relay, lobbyStore)
    check(lobbyStore.load()?.published?.isEmpty() == true, "the seed is persisted before anything else")
    val first = lobby.replenish(3u)
    check(first.minted == 3u && first.pruned == 0u && first.live == 3u && relay.lobbyLive("owner-phone") == 3, "replenish(3) → minted 3, live 3 ($first)")
    val persistIdx = relay.trace.indexOfFirst { it.startsWith("POST lobby owner-phone n=3") }
    check(persistIdx > 0 && File(dir, "phone/lobby.slot").exists(), "slot file written before the lobby POST")
    check(lobby.replenish(3u).minted == 0u, "steady state mints nothing")

    // 재시작 대역: 슬롯으로 복원해도 장부·비밀이 남는다.
    lobby.close()
    lobby = MlsLobby.`import`("owner-phone", lobbyStore.load()!!, BASE, relay, lobbyStore)
    check(lobby.publishedCount() == 3u, "import restores the ledger (${lobby.publishedCount()})")

    // steward 가 room-b 를 만들고 로비 키로 초대한다(봇 `invite` 로비 폴백).
    val stewardStore = FileRoomStore(File(dir, "steward"), "room-b", onMessage = { _, _, _, _, _ -> })
    val steward = MlsRoom("bot-steward", "room-b", BASE, relay, stewardStore)
    steward.dispatch("create", ByteArray(0))
    val kp = relay.consumeLobby("owner-phone", "bot-steward", "room-b") ?: error("no lobby package")
    // #616: 소비와 Welcome 게시 사이에 돈 보충(주기 틱)은 그 키의 비밀을 지우지 않는다 — 지우면 그 Welcome 은 영영 열 수 없다.
    val gap = lobby.replenish(3u)
    check(gap.pruned == 0u && gap.kept == 1u && gap.minted == 1u, "a consumed package is kept until its Welcome is joined ($gap)")
    val welcome = steward.dispatch("invite", kp)
    val posted = steward.postWelcome(welcome, listOf("owner-phone"))
    val pending = lobby.welcomes()
    check(pending.size == 1 && pending[0].room == "room-b" && pending[0].seq == posted.seq, "welcomes lists room-b at seq ${posted.seq} ($pending)")
    check(pending[0].keyPackageRef.isNotEmpty(), "the relay names the lobby package the Welcome used")
    val waiting = lobby.replenish(3u)
    check(waiting.pruned == 0u && waiting.kept == 1u && waiting.minted == 0u, "still kept while the Welcome waits ($waiting)")

    // adopt: 로비 상태로 방 엔진을 만들고 커서를 Welcome 앞에 둔다 → poll 이 join.
    val texts = mutableListOf<String>()
    val phoneStore = FileRoomStore(File(dir, "phone"), "room-b", onMessage = { _, _, _, pt, _ -> texts += String(pt) })
    val phone = MlsRoom.adopt("owner-phone", "room-b", lobby.seedState(), posted.seq - 1, BASE, relay, phoneStore)
    check(phoneStore.load() != null, "adopt persists the pair before any network")
    phone.poll()
    check(phone.syncState().joined, "joined room-b from the lobby Welcome")
    steward.send("welcome aboard".toByteArray())
    phone.poll()
    check(texts == listOf("welcome aboard"), "decrypted with the adopted ratchet ($texts)")
    check(phone.send("thanks".toByteArray()) is SendResult.Sent, "the adopted room sends")
    phone.poll()
    check(lobby.welcomes().isEmpty(), "ack past the Welcome clears the pending listing")
    val rooms = lobby.rooms()
    check(rooms.size == 1 && rooms[0].room == "room-b" && rooms[0].member && !rooms[0].closed, "rooms lists room-b as a membership ($rooms)")
    val after = lobby.replenish(3u)
    check(after.pruned == 1u && after.kept == 0u && after.minted == 0u, "the consumed package is pruned once its Welcome is read past ($after)")

    // 방 닫기: 멤버 전원 410 room_closed. 없는 방은 false.
    check(steward.closeRoom(), "steward closes room-b")
    val closed = try { phone.poll(); null } catch (e: RoomException) { e }
    check(closed is RoomException.Relay && !closed.transient && closed.reason.contains("room_closed"), "closed room → Relay(room_closed) ($closed)")
    val never = MlsRoom("owner-phone", "room-z", BASE, relay, FileRoomStore(File(dir, "phone"), "room-z", onMessage = { _, _, _, _, _ -> }))
    check(!never.closeRoom(), "closing an unknown room is false, not an error")

    // 푸시 등록 왕복.
    val token = ByteArray(32) { 0xAB.toByte() }
    lobby.registerPush(token, "com.seoyoon_family.familychat")
    check(relay.pushRows.size == 1 && relay.pushRows[0].token.contentEquals(token) && relay.pushRows[0].topic == "com.seoyoon_family.familychat", "push token registered")
    lobby.unregisterPush()
    check(relay.pushRows.isEmpty(), "push token unregistered")

    // 회수(#389): 서버 풀과 로컬 비밀을 함께 비운다.
    check(lobby.withdraw() == 3uL && relay.lobbyLive("owner-phone") == 0 && lobby.publishedCount() == 0u, "withdraw empties the pool and the ledger")
    check(lobby.replenish(8u).minted == 8u, "all local secrets were freed (8 fresh possible)")
    val slot: MlsLobbySlot = lobbyStore.load()!!
    check(slot.published.size == 8, "slot file follows the ledger (${slot.published.size})")
}

/** #571 후속 — 읽음 위치: `poll` 이 `GET /events` read_seq(actor 단위)를 실어 오고 `markRead` 가 `POST /read` 로 올린다(`ios-ffi/tests/room_host.rs` 와 같은 시나리오). */
private fun scenarioReadSeq(tmp: File) {
    println("⑥ read position: shared per actor via GET /events read_seq · markRead posts · old relay ignored")
    val relay = InMemoryRelay(BASE)
    val (owner, peer) = founded(relay, File(tmp, "s6")) // owner-phone · owner-pc = 같은 사람
    peer.room.poll()
    owner.room.send("one".toByteArray()) // seq 2
    owner.room.send("two".toByteArray()) // seq 3
    peer.room.poll()
    check(peer.room.readSeq() == 0L, "nothing read yet")
    relay.setRead("room-a", "owner", 2) // 같은 사람의 웹이 2 까지 읽었다
    peer.room.poll()
    check(peer.room.readSeq() == 2L, "GET /events read_seq merged on poll (${peer.room.readSeq()})")
    check(peer.room.markRead(3) == 3L && relay.readSeq("room-a", "owner") == 3L, "markRead posts and the relay stores it per actor")
    check(relay.trace.any { it == "READ owner-pc seq=3" }, "POST /read {device, seq}")
    check(owner.room.readSeq() == 0L && owner.room.markRead(1) == 3L && owner.room.readSeq() == 3L, "a lower post learns the actor max from the answer")
    val before = relay.trace.count { it.startsWith("READ ") }
    check(peer.room.markRead(2) == 3L && relay.trace.count { it.startsWith("READ ") } == before, "nothing at or below the known position is posted")
    val bad = try { peer.room.markRead(99); null } catch (e: RoomException) { e }
    check(bad is RoomException.Relay && !bad.transient && bad.reason.contains("bad_seq"), "past last_seq → Relay(bad_seq) ($bad)")
    check(peer.room.syncState().acked == 3L, "read position never touches the MLS cursor/ack")
    relay.noReadRoute = true
    owner.room.send("three".toByteArray()) // seq 4
    peer.room.poll()
    check(peer.room.readSeq() == 3L, "old relay page (no read_seq) keeps the known value")
    check(peer.room.markRead(4) == 3L && relay.readSeq("room-a", "owner") == 3L, "bare 404 on /read is a no-op, not an error")
    relay.noReadRoute = false
    val never = MlsRoom("owner-watch", "room-z", BASE, relay, FileRoomStore(File(tmp, "s6/watch"), "room-z", onMessage = { _, _, _, _, _ -> }))
    check(never.markRead(1) == 0L, "404 no_such_room (room not on the relay yet) is a no-op")
}

/**
 * #574 PR 4 — 기기 셀프서비스(`ios-ffi/tests/lobby_host.rs`·`room_host.rs` 의 #574 시나리오와 같은 순서): 새 기기가 후보를 올리고 →
 * 등록 기기가 우편함에서 보고 지문 대조·서명·승인(`MlsLobby.approve`) → 체인 반영(`/v2/me`) → 역할 부여/해제(`setRoles`) →
 * 형제 기기 초대(`MlsRoom.invite`: 로비 키 소비 → commit → echo → Welcome `from`) → 새 기기가 adopt → 같은 방에서 읽는다 → 옛 릴레이.
 */
private fun scenarioSelfService(tmp: File) {
    println("⑦ self-service: candidate → approval → roles → sibling invite (`from`) → adopt · old relay")
    val relay = InMemoryRelay(BASE)
    val dir = File(tmp, "s7")
    val sha256 = { bytes: ByteArray -> MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) } }
    val phone = MlsLobby("owner-phone", BASE, relay, FileLobbyStore(File(dir, "phone")))
    val droid = MlsLobby("owner-android", BASE, relay, FileLobbyStore(File(dir, "droid")))

    // 첫 기기가 없으면 자기 승인은 불가(E1 은 운영자 의식).
    val first = droid.postCandidate()
    check(first is MlsCandidatePost.Refused && first.refusal.status.toInt() == 403 && first.refusal.code == "first_device_out_of_band", "no first device → 403 first_device_out_of_band ($first)")
    relay.enroll("owner-phone", sha256(phone.publicKey()), listOf("registrar"))
    val me = phone.me()
    check(me.subject == InMemoryRelay.SUBJECT && me.policyRevision == 2uL && me.devices.size == 1 && me.devices[0].roles == listOf("registrar"), "/v2/me: subject · revision 2 · my registrar record ($me)")

    // 새 기기가 후보를 올린다(본문은 subject 없는 strict JSON — 대역이 검사). 같은 ID 재게시는 갱신.
    val posted = droid.postCandidate()
    check(posted is MlsCandidatePost.Posted && posted.policyRevision == 2uL && posted.expiresAt == InMemoryRelay.CANDIDATE_TTL_SECONDS && posted.fingerprint == sha256(droid.publicKey()), "candidate posted ($posted)")
    droid.postCandidate()
    // trace 는 403(첫 기기 없음) 거부 전에 남으므로 위의 첫 호출까지 3건 — 행은 하나뿐이어야 한다(CI 2026-10-29 정정).
    check(relay.candidates.size == 1 && relay.trace.count { it == "CANDIDATE owner-android" } == 3, "re-post refreshes the single row")
    val asCandidate = droid.listCandidates()
    check(asCandidate is MlsCandidateList.Refused && asCandidate.refusal.status.toInt() == 403, "a device not on the chain cannot read the mailbox ($asCandidate)")
    val listed = phone.listCandidates()
    check(listed is MlsCandidateList.Listed && listed.policyRevision == 2uL && listed.candidates.size == 1, "the registrar lists one candidate ($listed)")
    val c = (listed as MlsCandidateList.Listed).candidates[0]
    check(c.deviceId == "owner-android" && c.actor == "owner" && c.fingerprint == sha256(droid.publicKey()) && c.signingKey.length == 64, "candidate row ($c)")

    // 지문이 공개키와 맞지 않으면 서명하지 않는다; 낡은 revision 은 409 + 현재 revision; 그걸로 다시 서명하면 201.
    val mismatch = try { phone.approve(c.copy(fingerprint = "00".repeat(32)), 2uL); null } catch (e: RoomException) { e }
    check(mismatch is RoomException.Mls && mismatch.reason.contains("fingerprint mismatch"), "tampered fingerprint → Mls(fingerprint mismatch) ($mismatch)")
    check(relay.trace.none { it.startsWith("APPROVE ") }, "nothing posted on a mismatch")
    val stale = phone.approve(c, 1uL)
    check(stale is MlsPolicyCommit.Refused && stale.refusal.status.toInt() == 409 && stale.refusal.code == "stale_revision" && stale.refusal.revision == 2L, "stale base_revision → 409 with the current revision ($stale)")
    val committed = phone.approve(c, 2uL)
    check(committed is MlsPolicyCommit.Committed && committed.revision == 3uL && committed.approvedBy == "owner-phone" && committed.deviceId == "owner-android", "approval committed ($committed)")
    check(relay.chainDevice("owner-android")?.status == "active" && relay.candidates.isEmpty(), "the chain has the new device; the candidate row is gone")
    check(droid.me().devices.any { it.deviceId == "owner-android" && it.status == "active" && it.roles.isEmpty() }, "the new device sees itself active on /v2/me")
    val taken = droid.postCandidate()
    check(taken is MlsCandidatePost.Refused && taken.refusal.status.toInt() == 409 && taken.refusal.code == "device_exists", "ids are never reused ($taken)")

    // 역할(E5): registrar 만 바꿀 수 있고, roles 는 완전한 정렬 목록; 마지막 registrar 는 해제 불가.
    val byNonRegistrar = droid.setRoles("owner-android", "owner", listOf("registrar"), 3uL)
    check(byNonRegistrar is MlsPolicyCommit.Refused && byNonRegistrar.refusal.status.toInt() == 403 && byNonRegistrar.refusal.detail.contains("not a registrar"), "non-registrar cannot grant ($byNonRegistrar)")
    val granted = phone.setRoles("owner-android", "owner", listOf("registrar", "registrar"), 3uL)
    check(granted is MlsPolicyCommit.Committed && granted.roles == listOf("registrar") && granted.revision == 4uL, "grant → [registrar], revision 4 ($granted)")
    val released = droid.setRoles("owner-android", "owner", emptyList(), 4uL)
    check(released is MlsPolicyCommit.Committed && released.roles.isEmpty() && released.revision == 5uL, "a registrar may release itself while another remains ($released)")
    val last = phone.setRoles("owner-phone", "owner", emptyList(), 5uL)
    check(last is MlsPolicyCommit.Refused && last.refusal.status.toInt() == 403 && last.refusal.detail.contains("last registrar"), "the last registrar cannot release ($last)")

    // 형제 기기 초대: phone 이 room-a 를 만들고(시드에서) 새 기기를 초대한다 — 로비 키가 아직 없으면 NoKeyPackage, 올린 뒤 Invited.
    val phoneStore = FileRoomStore(File(dir, "phone"), "room-a", onMessage = { _, _, _, _, _ -> })
    val phoneRoom = MlsRoom.adopt("owner-phone", "room-a", phone.seedState(), 0, BASE, relay, phoneStore)
    phoneRoom.dispatch("create", ByteArray(0))
    check(phoneRoom.invite("owner-android") is MlsInvite.NoKeyPackage, "no lobby key yet → NoKeyPackage (retry next tick)")
    check(relay.trace.any { it == "CONSUME room owner-android by owner-phone for room-a" }, "room pool is asked first")
    droid.replenish(1u)
    val invited = phoneRoom.invite("owner-android")
    check(invited is MlsInvite.Invited && invited.commitSeq == 1L && invited.welcomeSeq == 2L && invited.epoch == 1L, "invite: commit seq 1 · echo merged · welcome seq 2 ($invited)")
    check(relay.trace.any { it == "CONSUME lobby owner-android by owner-phone for room-a" }, "the lobby package was consumed")
    val pending = droid.welcomes()
    check(pending.size == 1 && pending[0].room == "room-a" && pending[0].seq == 2L && pending[0].from == "owner-phone", "welcomes carries `from` = the inviting sibling ($pending)")
    val texts = mutableListOf<String>()
    val droidRoom = MlsRoom.adopt("owner-android", "room-a", droid.seedState(), pending[0].seq - 1, BASE, relay, FileRoomStore(File(dir, "droid"), "room-a", onMessage = { _, _, _, pt, _ -> texts += String(pt) }))
    droidRoom.poll()
    check(droidRoom.syncState().joined, "the new device joined from the sibling's Welcome")
    phoneRoom.send("hello sibling".toByteArray())
    droidRoom.poll()
    check(texts == listOf("hello sibling"), "the sibling reads the room ($texts)")
    val bad = try { phoneRoom.invite("bad target"); null } catch (e: RoomException) { e }
    check(bad is RoomException.Host, "identifier rule on the target ($bad)")

    // #574 후속 — 대기 Welcome 영속(`ios-ffi/tests/room_host.rs` 국면 (1)): Welcome POST 가 끊겨도 `<room>.sync` 에 남아(commit 게시 전에 적힌다),
    // 저장소에서 다시 만든 방(`FileRoomStore.load` → `import`)의 다음 `poll` 이 올린다 — `from` 은 복원된 초대 기기.
    val watch = MlsLobby("owner-watch", BASE, relay, FileLobbyStore(File(dir, "watch")))
    watch.replenish(1u)
    relay.failNextWelcome = true
    val cut = try { phoneRoom.invite("owner-watch"); null } catch (e: RoomException) { e }
    check(cut is RoomException.Relay && cut.transient, "welcome POST cut → Relay(transient) ($cut)")
    val (phoneState, phoneSync) = phoneStore.load()!!
    val pi = phoneSync.pendingInvite
    check(pi != null && pi.commitSeq == 4L && pi.targets == listOf("owner-watch") && pi.welcome.isNotEmpty(), "the pending welcome round-trips through the sync file ($pi)")
    check(relay.rows("room-a").none { it.kind == "welcome" && "owner-watch" in it.targets }, "nothing reached the relay")
    phoneRoom.close()
    val phoneAgain = MlsRoom.`import`("owner-phone", "room-a", phoneState, phoneSync, BASE, relay, phoneStore)
    check(phoneAgain.invite("owner-watch") is MlsInvite.Pending, "a waiting welcome blocks new invites")
    phoneAgain.poll()
    check(relay.rows("room-a").any { it.kind == "welcome" && it.device == "owner-phone" && it.targets == listOf("owner-watch") }, "the restored room posted the welcome")
    check(phoneAgain.syncState().pendingInvite == null && phoneStore.load()!!.second.pendingInvite == null, "cleared in memory and on disk")
    check(watch.welcomes().singleOrNull()?.from == "owner-phone", "welcomes carries `from` = the restored inviter (${watch.welcomes()})")

    // 옛 릴레이(#574 이전): /v2/me 는 {subject} 만, 셀프서비스는 봉투 없는 404 → 운영자 흐름.
    relay.noSelfService = true
    val old = droid.me()
    check(old.subject == InMemoryRelay.SUBJECT && old.policyRevision == null && old.devices.isEmpty(), "old relay: subject only ($old)")
    val unsupported = droid.postCandidate()
    check(unsupported is MlsCandidatePost.Refused && unsupported.refusal.status.toInt() == 404 && unsupported.refusal.code.isEmpty(), "old relay: bare 404 is a refusal with an empty code ($unsupported)")
}

/**
 * ⑧ #366 3d — file-v2 규칙을 Kotlin 에서 Rust(host-core `file_v2`)로 부른다: 검증 · 분류 · 내용 판별 · 봉인 → 열기 왕복 · 변조 거부.
 * 판정 전체는 `ios-ffi/tests/file_v2_ffi.rs` 가 공유 벡터로 고정한다. 여기서는 JNA 경계(ByteArray · ULong · sealed class · 예외)를 본다.
 */
private fun scenarioFileV2() {
    println("⑧ file-v2 (host-core via ffi)")
    val uuid = "0f3c2a9b-1d2e-4f5a-8b6c-7d8e9fa0b1c2"
    val png = byteArrayOf(0x89.toByte(), 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a) + "hande file-v2 jvm".toByteArray()
    val sniff = fileV2Sniff(png)
    check(sniff.mime == "image/png" && sniff.kind == "image", "sniff by content (${sniff.mime}/${sniff.kind})")
    val sealed = fileV2Seal(png, sniff.mime, "사진.png")
    val info = fileV2Check(sealed.descriptor)
    check(info.blob == sealed.blob && info.size == png.size.toULong() && info.name == "사진.png" && info.mime == "image/png", "sealed descriptor validates ($info)")
    check(sealed.ciphertext.size == png.size + 16, "ciphertext = size + GCM tag")
    check(fileV2Open(sealed.descriptor, sealed.ciphertext).contentEquals(png), "seal → open round trip")
    val tampered = sealed.ciphertext.copyOf().also { it[0] = (it[0].toInt() xor 1).toByte() }
    val integrity = try { fileV2Open(sealed.descriptor, tampered); null } catch (e: MlsException.Rejected) { e.reason }
    check(integrity == "integrity", "tampered ciphertext is refused ($integrity)")
    val missing = try { fileV2Check("""{"v":2}""".toByteArray()); null } catch (e: MlsException.Rejected) { e.reason }
    check(missing == "missing blob", "bad descriptor reason is a fixed code ($missing)")
    val v2 = fileV2Classify("file-v2-$uuid", sealed.descriptor)
    check(v2 is MlsFileV2Kind.FileV2 && v2.size == png.size.toULong(), "classify file-v2 ($v2)")
    check(fileV2Classify("file-v2-${uuid.uppercase()}", sealed.descriptor) is MlsFileV2Kind.Undecryptable, "non-canonical id → undecryptable")
    check(fileV2Classify("status-$uuid", "생각 중".toByteArray()) is MlsFileV2Kind.Status, "status line → not stored")
    check(fileV2Classify("web-$uuid", "안녕".toByteArray()) is MlsFileV2Kind.Text, "other ids → text")
    check(fileV2DisplayName("photo\u202egpj.exe") == null && fileV2DisplayName("사진.jpg") == "사진.jpg", "bidi names are not used")
}

/**
 * ⑨ #366 C — `MlsRoom.sendFileV2` / `openFileV2` 를 Kotlin 에서: 업로드 → `file-v2-<uuid>` 게시 → 다른 기기가 분류·열기 ·
 * 409 뒤 재시도도 file-v2 client_id · 변조 바이트는 `RoomException.Host("file-v2 integrity")` · 없는 blob 은 Relay 오류.
 * 판정 전체는 `ios-ffi/tests/file_v2_room.rs`. 여기서는 JNA 경계(ByteArray 50 MiB 이하 · 레코드 안 enum · 예외 종류)를 본다.
 */
private fun scenarioFileV2Room(tmp: File) {
    println("⑨ file-v2 send/open over MlsRoom")
    val relay = InMemoryRelay(BASE)
    val (owner, peer) = founded(relay, File(tmp, "s9"))
    peer.room.poll()
    val png = byteArrayOf(0x89.toByte(), 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a) + ByteArray(300_000) { (it % 251).toByte() }
    val out: MlsFileV2Outgoing = owner.room.sendFileV2(png, null, "사진.png")
    val sent = out.result
    check(sent is SendResult.Sent && sent.clientId.startsWith("file-v2-") && sent.clientId.length == "file-v2-".length + 36, "descriptor posted under file-v2-<uuid> ($sent)")
    check(out.mime == "image/png" && out.kind == "image" && out.size == png.size.toULong(), "sniffed mime/kind, size (${out.mime}/${out.kind}/${out.size})")
    check(relay.rows("room-a").any { it.clientId.startsWith("file-v2-") } && relay.blobCount() == 1, "relay holds one blob and the file-v2 row")
    peer.room.poll()
    val (cid, descriptor) = peer.raw.last()
    check(descriptor.contentEquals(out.descriptor), "the peer's MLS plaintext is the descriptor")
    check(fileV2Classify(cid, descriptor) is MlsFileV2Kind.FileV2, "the peer classifies it as file-v2")
    check(peer.room.openFileV2(descriptor).contentEquals(png), "the peer opens 300 KB through the relay blob")
    relay.corruptNextBlob = true
    val tampered = try { peer.room.openFileV2(descriptor); "opened" } catch (e: RoomException.Host) { e.reason }
    check(tampered == "file-v2 integrity", "tampered bytes → RoomException.Host(file-v2 integrity) ($tampered)")
    relay.bumpEpoch("room-a")
    val queued = owner.room.sendFileV2("%PDF-1.7".toByteArray(), "application/pdf", "r.pdf").result
    check(queued is SendResult.Queued && queued.clientId.startsWith("file-v2-"), "409 → Queued under a file-v2 id ($queued)")
    owner.room.poll()
    val apps = relay.rows("room-a").filter { it.kind == "application" }
    check(apps.size == 2 && apps.all { it.clientId.startsWith("file-v2-") }, "the replay kept a file-v2 client id (${apps.map { it.clientId }})")
}

fun main() {
    val tmp = Files.createTempDirectory("hande-jvm-roundtrip").toFile()
    try {
        scenarioRoundtrip(tmp)
        scenarioConflict(tmp)
        scenarioRestart(tmp)
        scenarioTransientAndGap(tmp)
        scenarioLobby(tmp)
        scenarioReadSeq(tmp)
        scenarioSelfService(tmp)
        scenarioFileV2()
        scenarioFileV2Room(tmp)
    } catch (e: Throwable) {
        failures += "exception: $e"
        e.printStackTrace()
    } finally {
        tmp.deleteRecursively()
    }
    if (failures.isEmpty()) {
        println("ROUNDTRIP PASS (9 scenarios)")
    } else {
        println("ROUNDTRIP FAIL ${failures.size}: $failures")
        exitProcess(1)
    }
}
