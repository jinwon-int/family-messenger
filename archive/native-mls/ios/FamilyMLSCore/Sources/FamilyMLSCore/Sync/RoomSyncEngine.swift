// 방 동기화 엔진 — CONTRACTS.md §2.2 클라이언트 규칙의 구현 (#276 L3, 설계 #271 §7·§12-C).
// relay-app.js `sync()`·봇 `session.rs poll_room` 과 같은 처리 순서를 프로토콜(MlsEngine·MlsStateStore·OutboxStore·
// CursorStore·MessageStore·RelayTransport)만으로 옮겼다. 앱·NSE 는 방마다 이 객체 하나를 쓴다(단일 호출자, 스레드 안전 아님).
//
// 수신 1회(`syncOnce`) = GET 1페이지 = 트랜잭션 1개:
//   ① GET events?after=<영속 커서>&ack=<영속 커서>  — 트랜잭션 **밖**
//   ② withExclusive { load → 엔진 연산들 → MessageStore 기록 → save }  — body 는 동기 클로저라 안에서 await 불가
//        - 이력 공백(joined ∧ first_seq > cursor+1) → 아무것도 처리하지 않고 ⛔ `history_gap`
//        - 내 이벤트: commit echo 이고 pending 이 있으면 merge_pending, 나머지는 건너뜀
//        - 참여 전: Welcome → join, 그 밖은 내 것이 아님(읽지 않음)
//        - 참여 후 Welcome → 무시 / 타인 commit → stage_commit → CommitPolicy ①~④ → merge_staged | discard_staged + ⛔
//        - application → decrypt → MessageStore.insert (거부 = `undecryptable` 행, 엔진은 연산 전 스냅샷으로 복원됨)
//   ③ 커밋된 뒤에만 RoomRecord(epoch·revision·정지 사유) 갱신 → CursorStore.setCursor → 다음 GET 의 ?ack=
//
// 두 프로세스(App ∥ NSE, #271 §4·§8 — 같은 App Group 의 flock)가 같은 방을 처리할 때(파이널라이저 결정 D4):
//   네트워크는 락 밖이라 둘이 같은 커서로 같은 페이지를 받을 수 있고, 커서는 상태 커밋·unlock **뒤**에 쓰인다.
//   그래서 트랜잭션 안에서 (a) 영속 커서를 다시 읽어 그 이하는 건너뛰고 (b) `MessageStore` 에 이미 있는 seq 의 application 은
//   **복호화하지 않는다**(행은 상태 저장과 같은 락 안에서 기록되므로 "다른 쪽이 처리했다" 의 증거) (c) 커서는 단조(max)로만 움직인다.
//   남는 창(상대가 상태를 커밋한 뒤 커서를 쓰기 전 죽음)의 타인 commit 재처리는 엔진이 에폭 불일치로 거부·복원한다(무해).
//
// 송신(`send`): 동기화 → 트랜잭션 { encrypt → save } → OutboxStore.enqueue(정확 바이트) → POST(밖).
//   409 cas_mismatch → 옛 항목 reconciled → clear_pending(대기 commit 이 있으면) → 동기화 → **새 client_id 로 재암호화** 1회.
//   네트워크 실패 → 항목은 pending 으로 남고 `flushOutbox` 가 **같은 바이트**로 재시도(201 또는 200 duplicate).
//
// 등록 대기: 403 `device_subject_mismatch`(정책 체인에 아직 없는 기기) → ⛔ 정지가 아니라 `registrationPending`
//   (등록 JSON = `EnrollmentRequest`). 영속하지 않고 다음 폴링마다 다시 묻는다 — 운영자가 등록하면 그 GET 이 성공해 풀린다.
//   송신 중이면 outbox 항목은 pending 으로 남아 등록 뒤 같은 바이트로 나간다.
//
// 릴레이와 어긋남(#813 1단계·#942 S4, host-core room.rs `RelayDiverged` 와 같은 규칙): S1 `epoch_regressed` · S3 `not_a_member` ·
//   S4 `undecryptable_run` 을 `relayDiverged` 로 알리기만 한다 — 정지·복구 없음, 영속하지 않음(다음 폴링이 다시 판정).
//   이 기기 그룹 epoch 는 엔진이 내준 값(`MlsEngine.epoch`, #1006)을 판정하는 자리에서 읽는다 — 따로 따라가지 않는다.
import Foundation

/// ⛔ 정지 사유 문자열. commit 정책 거부는 `CommitRefusalReason.rawValue` 를 그대로 쓴다(웹·봇과 같은 토큰).
public enum SyncHaltReason {
    public static let historyGap = "history_gap"
    /// 검증된 commit 이 이 기기를 제거했다 — 그 뒤로는 읽을 수 없다(relay-app #289).
    public static let removedFromRoom = "removed_from_room"
    /// stage_commit 출력이 stage report 형식이 아니다(봇 `report_format`).
    public static let reportFormat = "report_format"
    /// 현재 roster 를 엔진에서 읽지 못했다(봇 `roster_unavailable`).
    public static let rosterUnavailable = "roster_unavailable"
    public static let roomClosed = "room_closed"
}

/// #813·#942: 이 방이 릴레이와 어긋났다 — host-core `RelayDiverged`(room.rs)·ios-ffi `RelayDivergedState` 와 같은 값.
/// 알리기만 한다(정지·복구 없음). 영속하지 않는다 — 다음 폴링이 다시 판정한다(`RoomSyncEngine.relayDiverged`).
public struct RelayDiverged: Equatable {
    public enum Reason: String {
        /// S1: 릴레이 방 epoch < 이 기기 MLS epoch — 릴레이가 저장된 commit 을 잃었다(오래된 스냅샷 복원).
        case epochRegressed = "epoch_regressed"
        /// S3: 릴레이가 403 `not_a_member` 인데, 릴레이 로그를 따라잡은 내 그룹은 아직 나를 멤버로 안다.
        case notAMember = "not_a_member"
        /// S4(#942): 내 epoch 로 온 서로 다른 application `undecryptableRunThreshold` 건을 잇달아 풀지 못했다.
        case undecryptableRun = "undecryptable_run"
    }
    public var reason: Reason
    /// 릴레이 방 epoch(마지막 페이지).
    public var relayEpoch: Int64
    /// 이 기기 MLS 그룹 epoch(엔진이 내준 실제 값 — `MlsEngine.epoch`, #1006).
    public var localEpoch: Int64

    public init(reason: Reason, relayEpoch: Int64, localEpoch: Int64) {
        self.reason = reason; self.relayEpoch = relayEpoch; self.localEpoch = localEpoch
    }
}

public enum SyncError: Error, Equatable {
    /// 방이 ⛔ 정지 상태 — 운영자 조치(재추가) 전에는 읽기·송신하지 않는다.
    case halted(String)
    /// 아직 이 방 그룹에 참여하지 않았다(Welcome 전).
    case notJoined
    /// 409 → 동기화 → 재암호화 뒤에도 다시 409.
    case casRetryExhausted
    /// 릴레이가 이 기기를 아직 받지 않는다(403 device_subject_mismatch) — 운영자 등록 대기.
    case registrationPending
    /// 첨부가 `AttachmentFormat.maxBytes` 를 넘는다(암호화 전 거부 — ratchet 을 쓰지 않는다).
    case attachmentTooLarge(Int)
    /// file-v2 blob 업로드 응답의 id 가 계산한 sha256 과 다르다(#499) — 설명자를 보내지 않는다.
    case blobMismatch
}

/// `syncOnce` 1회의 결과(화면·로그·테스트용).
public struct SyncPass: Equatable {
    public var fetched: Int = 0
    /// 이 패스 뒤 영속 커서.
    public var cursor: Int64 = 0
    /// 이 패스에서 MessageStore 에 새로 들어간 seq.
    public var inserted: [Int64] = []
    /// 엔진이 거부해 건너뛴 seq(poison commit/Welcome, 해독 불가 application).
    public var rejected: [Int64] = []
    public var joined: Bool = false
    public var halted: String?
    /// 403 device_subject_mismatch — 운영자 등록 대기(`RoomSyncEngine.registrationPending`).
    public var registrationPending: Bool = false
    /// 같은 페이지 크기만큼 받았다 — 더 있을 수 있다.
    public var hasMore: Bool = false
    /// `Configuration.maxApplicationBytes` 를 넘는 application 이벤트, 또는 `deferStatusAfter` 뒤의 작업 상태 줄에서 멈췄다(커서는 그 앞).
    /// 제한 없는 호출자(앱)가 처리한다.
    public var deferredSeq: Int64? = nil
    /// #562: 이 페이지의 `typing` — 지금 글을 쓰는 다른 기기(릴레이가 요청 기기를 뺀다). 옛 릴레이·거부·정지 패스는 빈 배열.
    public var typing: [DeviceID] = []
    /// #571 B: 이 페이지의 `read_seq` — 같은 사람(actor)의 어느 기기든 본 가장 큰 seq. 옛 릴레이(필드 없음)·거부·정지 패스는 0.
    public var readSeq: Int64 = 0
    /// 방별 알림 설정(server/mute.go): 이 페이지의 `muted` — 같은 사람(actor)이 이 방 알림을 껐는가. 옛 릴레이(필드 없음)·거부·정지 패스는 nil.
    public var muted: Bool? = nil
    /// status-v1(#560): 이 패스에서 해독한 에이전트 작업 상태 줄(seq 순). MessageStore 에는 넣지 않는다 — 커서·ack 는 그대로 전진.
    public var statuses: [AgentStatusLine] = []
    /// #1036: 이 페이지의 `GET /events` 왕복 초 · 받은 페이지 처리(MLS 상태 불러오기 · 복호화 · 저장) 초. 진단 계측용 — 판정에 쓰지 않는다.
    public var getSeconds: TimeInterval = 0
    public var applySeconds: TimeInterval = 0
}

public enum SendOutcome: Equatable {
    /// 서버 확인. duplicate = 200(같은 바이트 재전송이 이미 저장돼 있었다).
    case sent(clientId: String, seq: Int64, duplicate: Bool)
    /// 네트워크 실패 — pending 으로 남아 `flushOutbox` 가 같은 바이트로 재시도한다.
    case queued(clientId: String)
    /// 재시작 등으로 평문이 없는 pending 항목이 409 를 받았다 — 재암호화할 수 없어 reconciled 로 닫았다.
    /// #497 B: `flushOutbox` 의 영구 거절(413 등)도 여기로 닫는다. 평문을 쥔 호출자는 다시 암호화해 보내면 된다.
    case reconciled(clientId: String)
}

public final class RoomSyncEngine {
    public struct Configuration {
        /// 앱 기본. NSE 는 ≤5s(CONTRACTS §3.1) 안에서 더 짧게.
        public var lockTimeout: TimeInterval = 5
        public var pageLimit: Int = 500
        /// 전면 폴링 주기(CONTRACTS §2.2).
        public var pollInterval: TimeInterval = 4
        /// 확인된 outbox 장부 상한(#177 §3.5).
        public var outboxKeep: Int = 256
        /// `syncAll` 한 번에 따라가는 최대 페이지 수.
        public var maxPages: Int = 20
        /// #659: 릴레이 방 목록의 `last_seq` 힌트(`noteRelayLastSeq`)를 이만큼 오래 믿는다 — 그 안이고 영속 커서와
        /// 같으면 송신 직전 GET 을 생략한다(앱 바퀴 4초 + 여유). 0 이하 = 생략하지 않음.
        public var preSendSyncSkipMaxAge: TimeInterval = 15
        /// 복호화한 프로세스 표시(`MessageRecord.decryptedBy`). NSE 는 `.nse`.
        public var decryptedBy: MessageRecord.DecryptedBy = .app
        /// 이 크기(암호문 바이트)를 넘는 application 이벤트는 처리하지 않고 **그 앞에서 페이지를 끝낸다**(`SyncPass.deferredSeq`,
        /// 커서는 그 앞에 머문다). NSE(24 MB 예산)가 5 MiB 첨부(#364)를 피하고 앱에 넘기는 장치. nil = 제한 없음(앱).
        public var maxApplicationBytes: Int? = nil
        /// 이 seq 뒤의 첫 작업 상태 줄(status-v1) 앞에서 페이지를 끝낸다(`SyncPass.deferredSeq`). NSE 가 알림의 seq 를 넣는다: 상태 줄은
        /// 저장되지 않고 MLS 는 두 번 풀지 못하므로, NSE 가 풀면 앱은 그 「대기 중」·「작업 중」을 영영 보지 못한다. nil = 제한 없음(앱).
        public var deferStatusAfter: Int64? = nil
        public init() {}
    }

    public let room: RoomID
    public let identity: DeviceID
    public let configuration: Configuration

    private let engineFactory: MlsEngineFactory
    private let stateStore: MlsStateStore
    private let outbox: OutboxStore
    private let cursors: CursorStore
    private let messages: MessageStore
    private let transport: RelayTransport
    private let makeClientId: () -> String
    private let enrollmentSubject: String
    /// #665: 내 글의 기록 재료(평문). nil = 종전대로(호출자가 평문을 쥐고 기록한다 — 테스트·옛 조립). 있으면 outbox 에 넣을 때 같이
    /// 쓰고, 서버가 seq 를 주면(`post` — 즉시 송신이든 `flushOutbox` 든) 여기서 `MessageStore` 에 기록한 뒤 지운다.
    private let ownPending: OwnPendingStore?

    /// 마지막으로 저장(또는 로드)한 엔진과 그 generation. 다른 작성자(NSE)가 사이에 쓰면 generation 이 달라져 다시 import 한다.
    private var cached: (generation: UInt64, engine: MlsEngine)?
    private var ackSent: Int64 = 0
    private var ackDisabled = false
    /// 마지막으로 본 릴레이 epoch — POST 의 CAS 값.
    public private(set) var epoch: Int64 = 0
    public private(set) var revision: Int64 = 0
    public private(set) var joined = false
    public private(set) var haltedReason: String?
    /// nil 이 아니면 "운영자 등록 대기" 화면에 이 JSON 을 보여 준다(`EnrollmentRequest.json()`).
    public private(set) var registrationPending: EnrollmentRequest?

    /// #942 S4(오너 A1): 해독하지 못한 서로 다른 application 이 이만큼 잇달아 오면 어긋남 — host-core `UNDECRYPTABLE_RUN_THRESHOLD`.
    public static let undecryptableRunThreshold = 3

    /// #813·#942 판정 재료 — host-core `RoomSync` 의 `diverged`·`refused_member`·`undecryptable_run`. 메모리 전용.
    private struct Divergence {
        var diverged: RelayDiverged?
        /// S3: 403 `not_a_member`(POST·ack)를 받았다 — 다음 페이지가 가린다.
        var refusedMember = false
        /// S4: 내 epoch 에서 해독하지 못한 서로 다른 application(`sha256`, 없으면 `seq:<n>`) — 성공·commit 적용이 비운다.
        var undecryptableRun: [String] = []

        /// S4: 해독 성공 1건이 연속을 끊고 S4 판정을 지운다.
        mutating func decrypted() {
            undecryptableRun.removeAll()
            if diverged?.reason == .undecryptableRun { diverged = nil }
        }

        /// S4: 해독 불가 1건. `localEpoch` = 지금 이 기기 그룹 epoch(`groupEpoch`). 내 epoch 의 행만 센다(옛 epoch 의 늦은 글·같은
        /// 암호문 재전송은 정상 운영에서도 생긴다). 먼저 선 S1·S3 판정은 그대로 둔다 — 그것이 원인이다.
        mutating func undecryptable(_ ev: StoredEvent, relayEpoch: Int64, localEpoch: Int64?) {
            guard localEpoch == ev.epoch else { return }
            let key = ev.sha256.isEmpty ? "seq:\(ev.seq)" : ev.sha256
            if !undecryptableRun.contains(key) { undecryptableRun.append(key) }
            if undecryptableRun.count >= RoomSyncEngine.undecryptableRunThreshold && diverged == nil {
                diverged = RelayDiverged(reason: .undecryptableRun, relayEpoch: relayEpoch, localEpoch: ev.epoch)
            }
        }
    }
    private var divergence = Divergence()

    /// #813·#942: 이 방이 릴레이와 어긋났다(알림 전용 — 화면은 방 위 경고 안내). nil = 어긋남 없음.
    public var relayDiverged: RelayDiverged? { divergence.diverged }

    /// 이 기기 MLS 그룹의 epoch — 엔진이 내준 실제 값(#1006: ios-ffi `MlsDevice.epoch`, host-core 가 `MlsGroup::epoch` 로 읽는 것과
    /// 같은 값). 그룹이 없으면 nil. 종전에는 방 기록·이벤트 행에서 따라갔는데, 그 근사는 재시작 직후(방 기록 = 본 릴레이 epoch 의
    /// 최댓값이라 그룹보다 클 수 있다)와 NSE 가 commit 을 먼저 처리한 뒤(앱 프로세스의 값이 작게 남는다)에 실제와 달랐다.
    /// 릴레이 epoch(Int64)와 견주도록 좁힌다 — 넘치면 최댓값(host-core `epoch_regressed` 와 같다).
    private static func groupEpoch(_ engine: MlsEngine) throws -> Int64? {
        try engine.epoch().map { Int64(clamping: $0) }
    }

    /// #659: 릴레이 `GET /v2/rooms` 가 알려 준 이 방의 `last_seq` 와 그때(호출자 시계). 송신 직전 GET 생략 판단에만 쓴다.
    public private(set) var relayLastSeqHint: (seq: Int64, at: Date)?

    /// #659: 마지막 `send` 의 계측(진단 줄·전/후 비교). 평문·바이트 없음.
    public struct SendTiming: Equatable {
        /// 송신 직전 `syncAll` 을 생략했다(`relayHasNothingNew`).
        public var preSyncSkipped: Bool
        /// 송신 직전 동기화에 쓴 초(생략이면 0).
        public var syncSeconds: TimeInterval
        /// 암호화~POST 응답까지(409 재시도 포함) 초.
        public var postSeconds: TimeInterval
        /// 409 `cas_mismatch` 로 재동기화·재암호화했다.
        public var casRetried: Bool
    }
    public private(set) var lastSendTiming: SendTiming?

    /// #1036: 같은 방 목록이 이 기기를 그 방의 멤버로 알렸다(`RoomListing.member` · 닫히지 않음). 앱을 켠 뒤 첫 바퀴에는 엔진의
    /// `joined` 가 아직 없어(방을 한 번 동기화해야 켜진다) 바뀐 것 없는 방도 GET 을 건너뛰지 못했다 — 바퀴의 건너뛰기에만 그 대신 쓴다.
    public private(set) var relayListedMember = false
    /// #1036: 이 실행에서 릴레이 페이지를 한 번이라도 처리해 `joined` 를 확인했다. 첫 바퀴에 건너뛴 방은 false — 진단 기록이
    /// `joined=unchecked` 로 구분한다(목록의 멤버 표시는 「로컬 참여」와 다르다: 로비 초대를 아직 받지 못한 기기도 멤버로 알린다).
    public private(set) var joinedChecked = false

    /// #659: 방 목록(`RoomListing.lastSeq`)을 받은 호출자가 넘긴다. nil(옛 릴레이)은 힌트를 지운다.
    /// #1036: `listedMember` = 그 목록이 이 기기를 멤버로 알렸다(힌트와 같은 응답의 값).
    public func noteRelayLastSeq(_ seq: Int64?, at now: Date = Date(), listedMember: Bool = false) {
        relayLastSeqHint = seq.map { ($0, now) }
        relayListedMember = seq != nil && listedMember
    }

    /// #659: 릴레이에 받을 것이 없다고 믿어도 되는가 — 참여했고, 정지·등록 대기가 아니고, 힌트가 `preSendSyncSkipMaxAge` 안이고,
    /// 힌트가 **영속 커서와 같다**(새 이벤트 없음 = epoch 도 그대로). 송신 직전 GET 과(앱) 바퀴의 방 GET 을 생략하는 근거.
    /// 그 사이 방이 움직였으면 POST 는 릴레이 409 로 알린다 — 정확성은 서버 CAS 가 보장하고, 이 판단은 왕복을 아끼는 최적화일 뿐이다.
    /// #1036: `joined` 가 아직 없어도(앱을 켠 뒤 첫 바퀴) 방 목록이 멤버로 알렸으면 같은 판단을 한다 — GET 을 건너뛰어도 받을 이벤트가 없다
    /// (힌트 = 영속 커서). 송신 직전 생략은 따로 `joined` 를 요구한다(`send` — 참여 전 송신은 먼저 동기화해야 한다).
    public func relayHasNothingNew(now: Date = Date()) -> Bool {
        guard joined || relayListedMember, haltedReason == nil, registrationPending == nil else { return false }
        guard configuration.preSendSyncSkipMaxAge > 0, let hint = relayLastSeqHint else { return false }
        guard now.timeIntervalSince(hint.at) <= configuration.preSendSyncSkipMaxAge, now >= hint.at else { return false }
        guard let cursor = try? cursors.cursor(room: room) else { return false }
        return hint.seq == cursor
    }

    public init(room: RoomID, identity: DeviceID, engineFactory: MlsEngineFactory, stateStore: MlsStateStore,
                outbox: OutboxStore, cursors: CursorStore, messages: MessageStore, transport: RelayTransport,
                configuration: Configuration = Configuration(),
                enrollmentSubject: String = "",
                makeClientId: (() -> String)? = nil,
                ownPending: OwnPendingStore? = nil) throws {
        self.room = room; self.identity = identity; self.configuration = configuration
        self.enrollmentSubject = enrollmentSubject
        self.ownPending = ownPending
        self.engineFactory = engineFactory; self.stateStore = stateStore
        self.outbox = outbox; self.cursors = cursors; self.messages = messages; self.transport = transport
        self.makeClientId = makeClientId ?? { "\(identity)-\(UUID().uuidString.prefix(8).lowercased())" }
        // 재시작 뒤에도 ⛔ 정지는 유지(relay-app localStorage 상당 = rooms.halted_reason).
        if let record = try messages.rooms().first(where: { $0.room == room }) {
            epoch = record.epoch; revision = record.revision; haltedReason = record.haltedReason
        }
    }

    // MARK: - 트랜잭션 (엔진 연산·상태 저장은 여기 안에서만)

    /// load → body(엔진 연산) → dirty 면 save. body 는 동기라 네트워크를 부를 수 없다(CONTRACTS §2.2·§3.4).
    /// body 가 throw 하면 저장소가 디스크를 되돌리고, 메모리의 엔진 캐시도 버린다.
    private func transaction<T>(_ body: (MlsEngine, inout Bool) throws -> T) throws -> T {
        do {
            return try stateStore.withExclusive(room: room, timeout: configuration.lockTimeout) { tx in
                let engine: MlsEngine
                var dirty = false
                if let cached, cached.generation == tx.generation {
                    engine = cached.engine
                } else if let bytes = try tx.load() {
                    engine = try engineFactory.importState(identity: identity, bytes: bytes)
                } else {
                    // 상태 없음: 새 기기. 첫 트랜잭션에서 바로 저장한다 — 안 그러면 매번 새 서명키가 생긴다(등록 JSON 이 흔들림).
                    // 키 패키지 발행(상태 시드)은 호출자 몫 — 시드가 없으면 Welcome join 은 엔진이 거부한다.
                    engine = try engineFactory.create(identity: identity)
                    dirty = true
                }
                let result = try body(engine, &dirty)
                if dirty {
                    try tx.save(try engine.exportState())
                    cached = (tx.generation + 1, engine)
                } else {
                    cached = (tx.generation, engine)
                }
                return result
            }
        } catch {
            cached = nil
            throw error
        }
    }

    /// 이 기기가 그룹 멤버인가 — 엔진 `members`(roster 프레임)에 내 ID 가 있으면 참여 상태.
    /// 그룹이 없으면 파사드가 `.rejected`. `.invalid`(L2 메서드 부재)는 호스트 전제 위반이라 그대로 던진다.
    private func isJoined(_ engine: MlsEngine) throws -> Bool {
        do {
            let frame = try engine.dispatch(.members, Data())
            return CommitPolicy.parseRosterFrame(frame)?.contains { $0.id == identity } ?? false
        } catch EngineError.rejected {
            return false
        }
    }

    // MARK: - 수신

    /// 남은 페이지를 끝까지(최대 `maxPages`) 따라간다. 정지하면 거기서 멈춘다.
    /// #1036: `firstPage` = 미리 받아 둔 첫 페이지(`nextPageRequest` → `RoomSyncEngine.fetchPages`). 처리는 종전과 같은 자리에서 한다.
    @discardableResult
    public func syncAll(firstPage: FetchedPage? = nil) async throws -> [SyncPass] {
        var passes: [SyncPass] = []
        var prefetched = firstPage
        for _ in 0..<max(configuration.maxPages, 1) {
            let pass: SyncPass
            if let page = prefetched {
                prefetched = nil
                pass = try await syncOnce(prefetched: page)
            } else {
                pass = try await syncOnce()
            }
            passes.append(pass)
            if pass.halted != nil || pass.deferredSeq != nil || !pass.hasMore { break }
        }
        return passes
    }

    // MARK: - #1036 첫 페이지 미리 받기(여러 방의 GET 을 동시에)

    /// GET 1페이지 요청 — 어디부터(영속 커서) · ack. 엔진 상태는 바꾸지 않는다. 정지한 방은 nil(GET 하지 않는다).
    public struct PageRequest: Equatable, Sendable {
        public let after: Int64
        public let ack: Int64?
        public let limit: Int
    }

    /// 받아 둔 페이지(또는 받다 난 오류)와 그 왕복 초.
    public struct FetchedPage {
        public let request: PageRequest
        public let result: Result<EventsPage, Error>
        public let seconds: TimeInterval
    }

    /// 다음 페이지 요청을 만든다(`syncOnce` 가 쓰는 것과 같다). 정지한 방은 nil.
    public func nextPageRequest() throws -> PageRequest? {
        if haltedReason != nil { return nil }
        let cursor = try cursors.cursor(room: room)
        // ack 는 영속된 커서만, 참여한 기기만(아니면 403 not_a_member), 같은 값은 다시 보내지 않는다(봇 B-H4).
        let ack: Int64? = (joined && !ackDisabled && cursor > ackSent) ? cursor : nil
        return PageRequest(after: cursor, ack: ack, limit: configuration.pageLimit)
    }

    /// 요청 하나를 보낸다 — 엔진 상태를 건드리지 않으므로 여러 방을 동시에 불러도 된다(`fetchPages`).
    public static func fetch(_ request: PageRequest, room: RoomID, device: DeviceID, transport: RelayTransport) async -> FetchedPage {
        let started = ProcessInfo.processInfo.systemUptime
        do {
            let page = try await transport.getEvents(room: room, device: device, after: request.after, limit: request.limit, ack: request.ack)
            return FetchedPage(request: request, result: .success(page), seconds: ProcessInfo.processInfo.systemUptime - started)
        } catch {
            return FetchedPage(request: request, result: .failure(error), seconds: ProcessInfo.processInfo.systemUptime - started)
        }
    }

    /// 여러 방의 첫 페이지를 동시에 최대 `width` 개씩 받는다(앱을 켠 뒤 방마다 0.3~1 s 인 서버 왕복을 겹친다 — #1036 빌드 169).
    /// 처리 · 저장은 호출자가 방 순서대로 `syncAll(firstPage:)` 로 한다. 결과는 방 → 받은 페이지(오류 포함).
    /// `shouldStop`: 다음 요청을 시작하기 전마다 묻는다 — 참이면 더 시작하지 않고 진행 중인 것만 끝낸다(#599 송신 우선: 줄 선 글이
    /// 남은 방들의 왕복을 기다리지 않게). 받지 못한 방은 결과에 없다(호출자가 그 자리에서 받거나 다음 바퀴가 받는다).
    public static func fetchPages(_ requests: [(room: RoomID, request: PageRequest)], device: DeviceID, transport: RelayTransport,
                                  width: Int, shouldStop: @escaping () async -> Bool = { false }) async -> [RoomID: FetchedPage] {
        guard !requests.isEmpty else { return [:] }
        let width = max(1, width)
        return await withTaskGroup(of: (RoomID, FetchedPage).self) { group in
            var out: [RoomID: FetchedPage] = [:]
            var next = 0
            while next < min(width, requests.count) {
                let item = requests[next]; next += 1
                group.addTask { (item.room, await fetch(item.request, room: item.room, device: device, transport: transport)) }
            }
            while let (room, page) = await group.next() {
                out[room] = page
                if next < requests.count, await !shouldStop() {
                    let item = requests[next]; next += 1
                    group.addTask { (item.room, await fetch(item.request, room: item.room, device: device, transport: transport)) }
                }
            }
            return out
        }
    }

    /// GET 1페이지를 처리한다(위 파일 머리말 ①~③).
    @discardableResult
    public func syncOnce() async throws -> SyncPass {
        guard let request = try nextPageRequest() else {
            return SyncPass(cursor: try cursors.cursor(room: room), joined: joined, halted: haltedReason)
        }
        return try await syncOnce(prefetched: await Self.fetch(request, room: room, device: identity, transport: transport))
    }

    /// #1036: 받아 둔 페이지를 처리한다. 받은 뒤 방이 정지됐으면 버린다. 받은 사이 다른 프로세스(NSE)가 처리 · 영속한 seq 는
    /// 아래 D4(a) 가 다시 보지 않는다(받기와 처리 사이가 벌어져도 종전 GET 과 같은 보호).
    @discardableResult
    public func syncOnce(prefetched fetched: FetchedPage) async throws -> SyncPass {
        if let haltedReason { return SyncPass(cursor: try cursors.cursor(room: room), joined: joined, halted: haltedReason) }
        let cursor = fetched.request.after
        let ack = fetched.request.ack
        let page: EventsPage
        switch fetched.result {
        case .success(let value): page = value
        case .failure(let error):
            if case let RelayError.refused(code, status) = error {
                return try handleReadRefusal(code: code, status: status, ack: ack, cursor: cursor)
            }
            throw error
        }
        let applyStarted = ProcessInfo.processInfo.systemUptime
        if let ack { ackSent = max(ackSent, ack) }
        registrationPending = nil   // 릴레이가 받았다 = 등록됨

        // #813·#942: 어긋남 판정은 사본으로 — 트랜잭션이 실패(throw)하면 이 페이지의 판정도 버린다.
        var tracked = divergence
        var outcome = try transaction { engine, dirty in
            // D4(a): 락을 잡은 지금의 영속 커서 — GET 사이에 다른 프로세스가 처리·영속한 seq 는 다시 보지 않는다.
            try apply(page: page, cursor: max(cursor, try cursors.cursor(room: room)), engine: engine, dirty: &dirty,
                      divergence: &tracked)
        }
        divergence = tracked
        // ③ 상태가 저장된 뒤에만: 방 기록 → 정지 사유 → 커서(D4(c): 단조 — 다른 프로세스가 더 멀리 갔으면 되돌리지 않는다).
        // POST 의 CAS 값은 릴레이가 방금 준 방 epoch 그대로다(#1006 2번 A — 웹 room.js `S.epoch = body.epoch`, host-core
        // `sync.epoch = page.epoch` 와 같다). 릴레이는 POST 의 epoch 가 제 방 epoch 와 같을 때만 받는다(409 `cas_mismatch`). 종전에는
        // 최댓값으로만 올려서, 릴레이가 옛 스냅샷으로 돌아간 방(S1)에서 이 기기만 예전 값으로 계속 409 를 받았다. 어긋남은 그대로
        // 알린다 — 그 판정은 그룹 epoch(`groupEpoch`)와 릴레이 epoch 를 견주며 이 값과 무관하다.
        epoch = page.epoch; revision = max(revision, page.revision)
        try persistRoom(halted: outcome.halted)
        let persisted = try cursors.cursor(room: room)
        if outcome.cursor > persisted { try cursors.setCursor(room: room, seq: outcome.cursor) }
        outcome.cursor = max(outcome.cursor, persisted)
        joined = outcome.joined
        joinedChecked = true
        outcome.fetched = page.events.count
        outcome.hasMore = outcome.halted == nil && outcome.deferredSeq == nil && page.events.count >= configuration.pageLimit
        outcome.typing = page.typing ?? []
        outcome.readSeq = page.readSeq ?? 0
        outcome.muted = page.muted
        outcome.getSeconds = fetched.seconds
        outcome.applySeconds = ProcessInfo.processInfo.systemUptime - applyStarted
        return outcome
    }

    private func handleReadRefusal(code: String, status: Int, ack: Int64?, cursor: Int64) throws -> SyncPass {
        // 방이 아직 없다(첫 commit 전) — 오류가 아니라 볼 것이 없음.
        if status == 404 && code == "no_such_room" { return SyncPass(cursor: cursor, joined: joined) }
        // 릴레이가 ack 를 거부(방 리셋 뒤 bad_ack, 제거 뒤 not_a_member) → ack 만 끈다, 세션은 계속(봇과 같음).
        if ack != nil && ((status == 400 && code == "bad_ack") || (status == 403 && code == RelayErrorCode.notAMember.rawValue)) {
            ackDisabled = true
            // #813 S3: 제거된 기기도 ack 를 보낸다 — 다음 페이지가 가린다(host-core `poll`).
            if status == 403 { divergence.refusedMember = true }
            return SyncPass(cursor: cursor, joined: joined)
        }
        if status == 403 && code == RelayErrorCode.deviceSubjectMismatch.rawValue {
            try markRegistrationPending()
            return SyncPass(cursor: cursor, joined: joined, registrationPending: true)
        }
        if code == RelayErrorCode.roomClosed.rawValue {
            try persistRoom(halted: SyncHaltReason.roomClosed)
            return SyncPass(cursor: cursor, joined: joined, halted: SyncHaltReason.roomClosed)
        }
        throw RelayError.refused(code: code, status: status)
    }

    /// 등록 JSON 을 엔진의 공개 정보로 만든다(트랜잭션 안: 새 기기면 이때 상태가 저장된다).
    private func markRegistrationPending() throws {
        registrationPending = try transaction { engine, _ in try EnrollmentRequest(engine: engine, subject: enrollmentSubject) }
    }

    /// #497 B: 다시 보내면 될 거절 — 게이트웨이(502~504: 엣지·터널이 릴레이에 못 닿음, 504 는 릴레이가 이미 저장했을 수도)와
    /// 429(속도 제한). 같은 바이트·같은 client_id 재전송은 릴레이가 `200 duplicate` 로 받으므로 두 번 저장되지 않는다.
    /// 종전에는 이 거절이 `send`·`flushOutbox` 밖으로 던져져, 앱이 outbox 에 이미 있는 글을 **재암호화해 한 번 더** 보냈다(사진 이중 전송).
    static func isTransientRefusal(_ error: Error) -> Bool {
        if case RelayError.refused(_, let status) = error { return status == 429 || (502...504).contains(status) }
        return false
    }

    private static func isRegistrationRefusal(_ error: Error) -> Bool {
        if case RelayError.refused(let code, let status) = error {
            return status == 403 && code == RelayErrorCode.deviceSubjectMismatch.rawValue
        }
        return false
    }

    /// #813 S3: 릴레이가 이 기기를 방 멤버로 받지 않는다(403 `not_a_member`, host-core `refuses_member`).
    private static func isMemberRefusal(_ error: Error) -> Bool {
        if case RelayError.refused(let code, let status) = error {
            return status == 403 && code == RelayErrorCode.notAMember.rawValue
        }
        return false
    }

    private enum CommitVerdict { case applied, rejected, refused(String), removed }

    /// 트랜잭션 안: 한 페이지의 이벤트를 순서대로 적용한다. 네트워크 없음.
    private func apply(page: EventsPage, cursor: Int64, engine: MlsEngine, dirty: inout Bool,
                       divergence div: inout Divergence) throws -> SyncPass {
        var pass = SyncPass(cursor: cursor)
        var joinedNow = try isJoined(engine)
        pass.joined = joinedNow
        // #268: 참여한 기기가 읽지 못한 seq 를 릴레이가 지웠다 → 페이지의 어떤 것도 커서를 움직이기 전에 정지.
        if joinedNow, let first = page.firstSeq, first > 0, first > cursor + 1 {
            pass.halted = SyncHaltReason.historyGap
            return pass
        }
        // #813 S1(host-core `poll`·`epoch_regressed`), 이 페이지가 그룹을 움직이기 전: 릴레이는 내가 merge 한 epoch 에 모두 닿아
        // 있다 — commit 을 잃지 않았다면. 다시 같거나 앞서면 S1 판정만 지운다. 알리기만 한다(페이지는 그대로 읽는다).
        if joinedNow, let local = try Self.groupEpoch(engine), page.epoch < local {
            div.diverged = RelayDiverged(reason: .epochRegressed, relayEpoch: page.epoch, localEpoch: local)
        } else if div.diverged?.reason == .epochRegressed {
            div.diverged = nil
        }
        for ev in page.events where ev.seq > pass.cursor {
            if ev.device == identity {
                // 내 echo. MLS 는 자기 메시지를 처리하지 않는다 — 내 commit 의 echo 가 merge_pending 의 자리.
                if ev.kind == .commit, joinedNow, try engine.hasPending() {
                    do { _ = try engine.dispatch(.mergePending, Data()); dirty = true }
                    catch EngineError.rejected { pass.rejected.append(ev.seq) }
                }
                pass.cursor = ev.seq
                continue
            }
            switch ev.kind {
            case .welcome where !joinedNow:
                do {
                    _ = try engine.dispatch(.join, ev.bytes)
                    dirty = true
                    joinedNow = try isJoined(engine)
                } catch EngineError.rejected {
                    pass.rejected.append(ev.seq)   // poison Welcome: 엔진 복원됨, 건너뜀
                }
            case .welcome:
                break   // 이미 참여한 기기에 온 Welcome(재초대) — 무시, 치명 아님
            case .commit where joinedNow:
                switch try applyForeignCommit(ev, page: page, engine: engine) {
                case .applied:
                    dirty = true
                    div.undecryptableRun.removeAll()   // #942 S4: 새 epoch 는 새 연속
                case .rejected:
                    pass.rejected.append(ev.seq)
                case .refused(let reason):
                    // 거부된 commit 은 지나가지 않는다: 커서는 그 앞에 머물러 릴레이 보존(pruning gate)을 붙든다.
                    dirty = true
                    pass.halted = reason
                    pass.joined = joinedNow
                    return pass
                case .removed:
                    dirty = true
                    div.undecryptableRun.removeAll()
                    pass.cursor = ev.seq
                    pass.halted = SyncHaltReason.removedFromRoom
                    pass.joined = false
                    return pass
                }
            case .application where joinedNow && configuration.maxApplicationBytes.map({ ev.bytes.count > $0 }) == true:
                // 큰 첨부(#364): 이 프로세스의 예산을 넘는다 — 커서를 여기 앞에 두고 페이지를 끝낸다. 제한 없는 앱이 이어서 처리한다.
                pass.deferredSeq = ev.seq
                pass.joined = joinedNow
                return pass
            case .application where joinedNow && StatusFormat.isClientId(ev.clientId)
                && configuration.deferStatusAfter.map({ ev.seq > $0 }) == true:
                pass.deferredSeq = ev.seq   // 화면이 있는 앱이 풀게 남긴다
                pass.joined = joinedNow
                return pass
            case .application where joinedNow:
                if try isStored(ev.seq) {
                    break   // D4(b): 다른 프로세스가 이미 복호화·기록했다 — MLS 는 같은 메시지를 다시 풀 수 없다(재시도 = 거부)
                }
                if StatusFormat.isClientId(ev.clientId) {
                    // status-v1(#560): 저장하지 않는다(이력·안 읽음·미리보기·알림 밖). 해독 불가도 행을 남기지 않는다.
                    // #942 S4: 해독 불가는 세지 않는다 — NSE 가 이미 풀었을 수 있다(D4, `decryptStatus` 머리말).
                    if let line = try decryptStatus(ev, engine: engine, dirty: &dirty) { pass.statuses.append(line); div.decrypted() }
                } else {
                    switch try storeApplication(ev, engine: engine, dirty: &dirty) {
                    case .stored:
                        pass.inserted.append(ev.seq); div.decrypted()
                    case .refused:
                        pass.rejected.append(ev.seq); div.decrypted()   // MLS 해독은 됐다(host-core `decrypt` Ok)
                    case .undecryptable:
                        pass.rejected.append(ev.seq)
                        div.undecryptable(ev, relayEpoch: page.epoch, localEpoch: try Self.groupEpoch(engine))
                    }
                }
            default:
                break   // Welcome 이전의 commit·application 은 이 기기가 읽을 것이 아니다
            }
            pass.cursor = ev.seq
        }
        pass.joined = joinedNow
        // #813 S3(host-core `confirm_refusal`): 403 not_a_member 뒤, 이 페이지까지 따라잡은 내 그룹이 아직 나를 멤버로 안다 →
        // 사라진 commit 으로 들어온 기기. 나를 뺀 commit 을 읽었으면 위에서 removed_from_room 으로 멈췄다(어긋남 아님).
        // 먼저 선 S1 판정은 그대로 둔다 — 그것이 원인이다.
        if div.refusedMember {
            div.refusedMember = false
            if div.diverged == nil, try isJoined(engine) {
                div.diverged = RelayDiverged(reason: .notAMember, relayEpoch: page.epoch, localEpoch: try Self.groupEpoch(engine) ?? 0)
            }
        }
        return pass
    }

    /// 타인 commit 2단계 적용(#261/#263): stage → 정책 → merge | discard.
    private func applyForeignCommit(_ ev: StoredEvent, page: EventsPage, engine: MlsEngine) throws -> CommitVerdict {
        let reportBytes: Data
        do { reportBytes = try engine.dispatch(.stageCommit, ev.bytes) }
        catch EngineError.rejected { return .rejected }   // poison commit — 엔진은 stage 전으로 복원
        func refuse(_ reason: String) -> CommitVerdict {
            _ = try? engine.dispatch(.discardStaged, Data())   // 순수: staged 만 버리고 epoch 유지
            return .refused(reason)
        }
        guard let report = CommitPolicy.parseStageReport(reportBytes) else { return refuse(SyncHaltReason.reportFormat) }
        guard let frame = try? engine.dispatch(.members, Data()), let roster = CommitPolicy.parseRosterFrame(frame) else {
            return refuse(SyncHaltReason.rosterUnavailable)
        }
        // outer(릴레이가 추적하는 roster)는 이 commit 이 페이지의 최신 epoch 일 때 비교한다 — 이 기기를 제거하는
        // commit 도(#295 F1: 릴레이는 모든 독자에게 roster 를 준다). 멤버십을 추적하지 않는 릴레이(members 빔)만 예외.
        let removesMe = report.removes.contains { $0.id == identity }
        let outer = CommitPolicy.outerForCommit(report: report, identity: identity, eventEpoch: ev.epoch,
                                                pageEpoch: page.epoch, members: page.members)
        switch CommitPolicy.checkCommit(report: report, roster: roster.map(\.id), committer: ev.device, outer: outer) {
        case .failure(let refusal):
            return refuse(refusal.reason.rawValue)
        case .success:
            do { _ = try engine.dispatch(.mergeStaged, Data()) }
            catch EngineError.rejected { return .rejected }
            return removesMe ? .removed : .applied
        }
    }

    private func isStored(_ seq: Int64) throws -> Bool {
        try messages.messages(room: room, after: seq - 1, limit: 1).first?.seq == seq
    }

    /// `storeApplication` 의 결과. #942 S4 는 MLS 해독 자체의 성패(`undecryptable`)만 센다 — `refused` 는 해독은 됐지만
    /// 내용을 보이지 않는 경우(발신자 불일치)다(host-core `MlsGroup::decrypt` 가 Ok 를 돌려주는 자리).
    private enum StoreOutcome { case stored, refused, undecryptable }

    /// application 1건: decrypt → MessageStore. 이미 저장된 seq 면(저장 실패 뒤 재처리) 다시 넣지 않는다.
    /// 반환 = 해독 결과(`stored` 만 성공). 해독 불가도 화면에 보이도록 `undecryptable` 행을 남긴다.
    private func storeApplication(_ ev: StoredEvent, engine: MlsEngine, dirty: inout Bool) throws -> StoreOutcome {
        var record: MessageRecord
        var outcome = StoreOutcome.stored
        // #405 시간 표시: 메시지 시각 = 릴레이가 기록한 시각(`created_at`, Unix 초). 복호화한 순간(Date())을 쓰면
        // 앱을 오래 닫아 뒀다가 열었을 때 밀린 메시지가 모두 연 시각으로 찍힌다. 값이 없으면(0) 지금.
        let sentAt = Self.sentAt(ev)
        do {
            let output = try engine.dispatch(.decrypt, Framing.decryptInput(room: room, ciphertext: ev.bytes))
            dirty = true   // 수신 ratchet 전진 — 저장해야 한다
            let decrypted = try Framing.parseDecrypted(output)
            if decrypted.senderDevice == ev.device {
                // clientId = 릴레이 행의 dedup 키(AAD client_id 는 항상 발신 기기 ID 라 구분 정보가 없다).
                // 첨부 판정은 relay-app 과 같다: 바깥 client_id 가 `file-v1-<uuid>` 면 바이트를 첨부로, 아니면 UTF-8 텍스트로(AttachmentFormat).
                if AttachmentFormat.isAttachment(clientId: ev.clientId) {
                    record = MessageRecord(room: room, seq: ev.seq, senderDevice: decrypted.senderDevice, clientId: ev.clientId,
                                           kind: .attachment, body: AttachmentFormat.sniffMime(decrypted.plaintext),
                                           attachment: decrypted.plaintext, receivedAt: sentAt, decryptedBy: configuration.decryptedBy)
                } else if FileV2Format.isFileV2Message(clientId: ev.clientId) {
                    // file-v2(#499): 평문 = 파일 키가 든 설명자 — 어떤 경우에도 .text 로 두지 않는다(화면·NSE 알림·DB 유출).
                    // 해독 자체는 성공했으므로 outcome 은 stored 그대로(ack 정상 진행, FILE-V2.md §4-1).
                    if FileV2Format.isClientId(ev.clientId), let descriptor = try? FileV2Format.parseDescriptor(decrypted.plaintext) {
                        record = MessageRecord(room: room, seq: ev.seq, senderDevice: decrypted.senderDevice, clientId: ev.clientId,
                                               kind: .fileV2, body: descriptor.mime ?? "",
                                               attachment: decrypted.plaintext, receivedAt: sentAt, decryptedBy: configuration.decryptedBy)
                    } else {
                        record = undecryptable(ev, reason: "file_v2_descriptor")
                    }
                } else {
                    record = MessageRecord(room: room, seq: ev.seq, senderDevice: decrypted.senderDevice, clientId: ev.clientId,
                                           kind: .text, body: String(decoding: decrypted.plaintext, as: UTF8.self),
                                           attachment: nil, receivedAt: sentAt, decryptedBy: configuration.decryptedBy)
                }
            } else {
                // 릴레이 row 의 기기와 MLS 발신자가 다르다 — 내용을 보이지 않는다.
                outcome = .refused
                record = undecryptable(ev, reason: "sender_mismatch")
            }
        } catch EngineError.rejected(let reason) {
            outcome = .undecryptable
            record = undecryptable(ev, reason: reason)
        } catch is Framing.FramingError {
            outcome = .undecryptable   // host-core facade_wire::decrypt_output: 출력 프레임을 읽지 못하면 None
            record = undecryptable(ev, reason: "decrypt_format")
        }
        if try !isStored(ev.seq) {
            try messages.insert(record)
        }
        return outcome
    }

    /// status-v1(#560): `status-<uuid>` application 1건을 해독만 한다(수신 ratchet 전진 → dirty) — MessageStore 에 쓰지 않는다.
    /// 해독 거부·형식 오류·발신자 불일치는 nil: 지나간 작업 상태는 다시 볼 가치가 없고, 다른 프로세스(NSE)가 이미 해독해 ratchet 이
    /// 지나간 경우(D4 — status 는 `isStored` 로 거를 수 없다)에도 「해독할 수 없는 메시지」 행이 생기지 않는다.
    private func decryptStatus(_ ev: StoredEvent, engine: MlsEngine, dirty: inout Bool) throws -> AgentStatusLine? {
        do {
            let output = try engine.dispatch(.decrypt, Framing.decryptInput(room: room, ciphertext: ev.bytes))
            dirty = true
            let decrypted = try Framing.parseDecrypted(output)
            guard decrypted.senderDevice == ev.device else { return nil }
            return AgentStatusLine(sender: decrypted.senderDevice, text: String(decoding: decrypted.plaintext, as: UTF8.self),
                                   seq: ev.seq, sentAt: Self.sentAt(ev))
        } catch EngineError.rejected {
            return nil
        } catch is Framing.FramingError {
            return nil
        }
    }

    private func undecryptable(_ ev: StoredEvent, reason: String) -> MessageRecord {
        MessageRecord(room: room, seq: ev.seq, senderDevice: ev.device, clientId: ev.clientId, kind: .undecryptable,
                      body: reason, attachment: nil, receivedAt: Self.sentAt(ev), decryptedBy: configuration.decryptedBy)
    }

    /// 릴레이 기록 시각(`created_at`, Unix 초) — 없으면(0) 지금.
    static func sentAt(_ ev: StoredEvent) -> Date {
        messageTime(createdAt: ev.createdAt, fallback: Date())
    }

    /// 글 시각 — 공유 벡터 `messageTime`(#1110): 릴레이 기록 시각 `createdAt`(Unix 초)이 양수면 그것, 아니면(0 · 음수) `fallback`(받은 순간).
    /// 웹 `status-v1.js` `messageTimeMs` · Android `MessageSchema.messageTimeMs` 와 같은 규칙.
    static func messageTime(createdAt: Int64, fallback: Date) -> Date {
        createdAt > 0 ? Date(timeIntervalSince1970: TimeInterval(createdAt)) : fallback
    }

    private func persistRoom(halted: String?) throws {
        var record = try messages.rooms().first(where: { $0.room == room })
            ?? RoomRecord(room: room, epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)
        record.epoch = epoch; record.revision = revision
        if let halted { record.haltedReason = halted }
        try messages.upsertRoom(record)
        if let halted {
            try messages.setHalted(room: room, reason: halted)
            haltedReason = halted
        }
    }

    // MARK: - 송신

    public func send(text: String) async throws -> SendOutcome {
        try await send(plaintext: Data(text.utf8), own: OwnPayload(kind: .text, body: text, attachment: nil))
    }

    /// 첨부(원본 바이트 그대로, ≤256 KiB): 릴레이 client_id 만 `file-v1-<uuid>` 로 바꾼다(AttachmentFormat). 409 재암호화도 새 `file-v1-` ID.
    public func send(attachment: Data) async throws -> SendOutcome {
        guard attachment.count <= AttachmentFormat.maxBytes else { throw SyncError.attachmentTooLarge(attachment.count) }
        return try await send(plaintext: attachment, clientId: { AttachmentFormat.newClientId() },
                              own: OwnPayload(kind: .attachment, body: AttachmentFormat.sniffMime(attachment), attachment: attachment))
    }

    /// #665: 설명자가 이미 있는 file-v2 를 다시 보낸다(blob 은 그대로, 새 `file-v2-` client_id) — 재시작 뒤 outbox 항목이 닫힌(reconciled)
    /// 내 글을 원본 바이트 없이 되살리는 길. `send(fileV2:)` 의 409 재암호화와 같은 동작이다.
    public func resend(fileV2Descriptor descriptor: Data, mime: String?) async throws -> SendOutcome {
        try await send(plaintext: descriptor, clientId: { FileV2Format.newClientId() },
                       own: OwnPayload(kind: .fileV2, body: mime ?? AttachmentFormat.fallbackMime, attachment: descriptor))
    }

    /// #665: 송신 1건의 기록 재료 — `OwnPendingRecord` 의 내용 칸(평문 바이트와 별개로, 기록이 보일 모습).
    private struct OwnPayload {
        let kind: MessageRecord.Kind
        let body: String
        let attachment: Data?
    }

    /// file-v2 첨부(#499 3단계, FILE-V2.md §3): 새 키로 암호화 → `POST /blobs`(멱등, 응답 id = sha256 확인) → 설명자 JSON 을
    /// MLS 로 보낸다(client_id `file-v2-<uuid>`, 409 재암호화도 새 ID — blob 은 그대로). outbox 에는 MLS 암호문만 남는다(키는 그 안).
    /// 업로드가 실패하면 throw — ratchet 을 쓰지 않는다. 반환 `descriptor` 는 내 기록(attachment 칸)용.
    public func send(fileV2 file: Data, mime: String? = nil, name: String? = nil,
                     width: Int? = nil, height: Int? = nil) async throws -> (outcome: SendOutcome, descriptor: Data) {
        if let haltedReason { throw SyncError.halted(haltedReason) }
        guard (1...FileV2Format.maxFileBytes).contains(file.count) else { throw SyncError.attachmentTooLarge(file.count) }
        let sealed = try FileV2Format.seal(file)
        let upload = try await transport.postBlob(room: room, device: identity, bytes: sealed.ciphertext)
        guard upload.id == sealed.blob else { throw SyncError.blobMismatch }
        let descriptor = try FileV2Format.encodeDescriptor(blob: sealed.blob, size: sealed.size, key: sealed.key, nonce: sealed.nonce,
                                                           mime: mime, name: name, width: width, height: height)
        // 내 기록(#665)은 수신 쪽과 같은 모습: kind file-v2 · body = MIME · attachment = 설명자(원본 바이트가 아니다 — FILE-V2.md §4-2).
        let outcome = try await send(plaintext: descriptor, clientId: { FileV2Format.newClientId() },
                                     own: OwnPayload(kind: .fileV2, body: mime ?? AttachmentFormat.fallbackMime, attachment: descriptor))
        return (outcome, descriptor)
    }

    /// 동기화 → encrypt → outbox(정확 바이트) → POST. 409 면 새 client_id 로 1회 재암호화.
    /// 먼저 동기화하는 것은 relay-app `send` 와 같다: 새 epoch·commit 을 적용한 뒤 암호화해야 409 가 드물고,
    /// 릴레이에 닿지 않으면 ratchet 을 쓰기 전에 실패한다(평문은 호출자가 들고 있다).
    /// `clientId` = 릴레이 dedup 키 생성기(기본 = 생성자의 `makeClientId`; 첨부는 `file-v1-` 접두). 시도마다 새로 부른다.
    public func send(plaintext: Data, clientId: (() -> String)? = nil) async throws -> SendOutcome {
        try await send(plaintext: plaintext, clientId: clientId, own: nil)
    }

    /// `own` 이 있고 `ownPending` 저장소가 조립됐으면 outbox 항목과 함께 기록 재료를 남긴다(#665). 날 바이트 송신(`own` nil)은 종전대로.
    private func send(plaintext: Data, clientId: (() -> String)? = nil, own: OwnPayload?) async throws -> SendOutcome {
        if let haltedReason { throw SyncError.halted(haltedReason) }
        // #659: 방 목록 힌트가 "받을 것이 없다"고 하면 GET 을 건너뛰고 바로 POST — 왕복 1회. 틀렸으면(그 사이 commit)
        // 릴레이 409 가 아래 재동기화 경로로 보낸다. 옛 릴레이·힌트 없음·참여 전·힌트 만료는 종전대로 먼저 동기화.
        let started = Date()
        let skipped = joined && relayHasNothingNew(now: started)   // #1036: 목록의 멤버 표시만으로는 생략하지 않는다(참여 전 송신)
        if !skipped { try await syncAll() }
        let synced = Date()
        // 생략이면 동기화 시간은 정의상 0(두 Date() 사이 마이크로초를 동기화로 보고하지 않는다).
        var timing = SendTiming(preSyncSkipped: skipped, syncSeconds: skipped ? 0 : synced.timeIntervalSince(started), postSeconds: 0, casRetried: false)
        defer { timing.postSeconds = Date().timeIntervalSince(synced); lastSendTiming = timing }
        var retried = false
        while true {
            if let haltedReason { throw SyncError.halted(haltedReason) }
            if registrationPending != nil { throw SyncError.registrationPending }   // 409 뒤 재동기화에서 403 이 났을 수도
            let entry = try encryptAndEnqueue(plaintext, clientId: (clientId ?? makeClientId)(), own: own)
            do {
                return try await post(entry)
            } catch RelayError.cas {
                // 방이 움직였다: 이 바이트는 영영 못 들어간다 → reconciled. 대기 commit 은 버리고 동기화 후 새 epoch 로 다시.
                // 기록 재료(#665)도 이 client_id 와 함께 닫는다 — 재암호화가 새 client_id 로 새 행을 만든다(포기해도 평문은 호출자가 쥐고 있다).
                try outbox.mark(room: room, clientId: entry.clientId, status: .reconciled)
                try ownPending?.removeOwnPending(room: room, clientId: entry.clientId)
                if retried { throw SyncError.casRetryExhausted }
                retried = true
                timing.casRetried = true
                try transaction { engine, dirty in
                    if try engine.hasPending() { _ = try engine.dispatch(.clearPending, Data()); dirty = true }
                }
                try await syncAll()
            } catch RelayError.network {
                return .queued(clientId: entry.clientId)
            } catch where Self.isTransientRefusal(error) {
                // #497 B: 네트워크 실패와 같다 — pending 그대로, flushOutbox 가 같은 바이트로.
                return .queued(clientId: entry.clientId)
            } catch where Self.isRegistrationRefusal(error) {
                // 바이트는 유효하다 — pending 으로 두고 등록 뒤 flushOutbox 가 같은 바이트로 보낸다.
                try markRegistrationPending()
                throw SyncError.registrationPending
            } catch RelayError.refused(let code, let status) {
                // #497 B: 영구 거절(413 용량·400·403·410 등) — 같은 바이트는 다시 보내도 같다. 닫아서 폴링마다 다시 올리지 않게 하고
                // 호출자에게 그대로 알린다(평문을 쥔 호출자가 「전송 안 됨」으로 보인다). 기록 재료(#665)도 함께 닫는다.
                try outbox.mark(room: room, clientId: entry.clientId, status: .reconciled)
                try ownPending?.removeOwnPending(room: room, clientId: entry.clientId)
                throw RelayError.refused(code: code, status: status)
            }
        }
    }

    /// pending outbox 항목을 **같은 바이트**로 다시 보낸다(K4). 409 는 평문이 없어 재암호화할 수 없으므로 reconciled.
    /// 네트워크 실패·게이트웨이 502~504·429 면 거기서 멈추고 남은 항목은 pending 으로 둔다. 그 밖의 거절(413 등)은 그 항목만
    /// reconciled 로 닫고 계속한다(#497 B — 던지지 않는다).
    @discardableResult
    public func flushOutbox() async throws -> [SendOutcome] {
        var outcomes: [SendOutcome] = []
        for entry in try outbox.pending(room: room) {
            do {
                outcomes.append(try await post(entry))
            } catch RelayError.cas {
                try outbox.mark(room: room, clientId: entry.clientId, status: .reconciled)
                outcomes.append(.reconciled(clientId: entry.clientId))
            } catch RelayError.network {
                outcomes.append(.queued(clientId: entry.clientId))
                break
            } catch where Self.isTransientRefusal(error) {
                outcomes.append(.queued(clientId: entry.clientId))
                break
            } catch where Self.isRegistrationRefusal(error) {
                try markRegistrationPending()
                outcomes.append(.queued(clientId: entry.clientId))
                break
            } catch RelayError.refused {
                // #497 B: 영구 거절 — 종전에는 여기서 던져져 앱의 동기화 바퀴 전체(뒤의 방들·푸시·로비)가 멈추고, 4초마다 같은 바이트를
                // 다시 올렸다. 닫고(reconciled) 다음 항목으로 — 평문을 쥔 호출자(앱)가 다시 암호화해 보내거나 실패로 보인다.
                try outbox.mark(room: room, clientId: entry.clientId, status: .reconciled)
                outcomes.append(.reconciled(clientId: entry.clientId))
            }
        }
        return outcomes
    }

    private func encryptAndEnqueue(_ plaintext: Data, clientId: String, own: OwnPayload? = nil) throws -> OutboxEntry {
        let bytes = try transaction { engine, dirty -> Data in
            guard try isJoined(engine) else { throw SyncError.notJoined }
            // AAD client_id 는 **기기 ID**(파사드 리뷰 H1: 수신측 decrypt 가 인증된 발신 기기와 같지 않으면 거부, 봇 session.rs 와 같음).
            // `clientId` 는 릴레이 행의 dedup 키(outbox·POST)로만 쓴다 — 둘을 섞으면 실 엔진에서 모든 수신이 거부된다.
            let ciphertext = try engine.dispatch(.encrypt, Framing.encryptInput(room: room, clientId: identity, plaintext: plaintext))
            dirty = true   // 송신 ratchet 전진 — 바이트가 나가기 전에 저장(봇 B-H2)
            return ciphertext
        }
        // 상태 저장 뒤 outbox: 저장이 실패하면 outbox 에도 없다(같은 sender generation 의 재사용 금지).
        let entry = OutboxEntry(room: room, clientId: clientId, kind: EventKind.application.rawValue, epoch: epoch,
                                bytes: bytes, status: .pending, createdAt: Date())
        try outbox.enqueue(entry)
        // #665: 기록 재료는 outbox 항목 **뒤에**(같은 DB, 같은 client_id). 사이에서 죽으면 종전과 같은 상태(항목만 있음)라 더 나빠지지 않고,
        // 재료만 있고 항목이 없는 경우는 생기지 않는다.
        if let own, let ownPending {
            try ownPending.putOwnPending(OwnPendingRecord(room: room, clientId: clientId, kind: own.kind, body: own.body,
                                                          attachment: own.attachment, createdAt: entry.createdAt))
        }
        return entry
    }

    private func post(_ entry: OutboxEntry) async throws -> SendOutcome {
        let post = EventPost(device: identity, clientId: entry.clientId, kind: EventKind(rawValue: entry.kind) ?? .application,
                             epoch: entry.epoch, bytes: entry.bytes)
        let response: EventPostResponse
        do {
            response = try await transport.postEvent(room: room, post)
        } catch {
            // #813 S3(host-core `send_application`): 릴레이의 멤버십 판정 — 다음 페이지가 가린다. 오류는 그대로 호출자에게.
            if Self.isMemberRefusal(error) { divergence.refusedMember = true }
            throw error
        }
        // #813: 릴레이가 이 기기를 다시 멤버로 받았다 — S3 판정만 지운다(S1 은 페이지가 지운다).
        if divergence.diverged?.reason == .notAMember { divergence.diverged = nil }
        try outbox.mark(room: room, clientId: entry.clientId, status: .sent)
        try recordOwn(clientId: entry.clientId, seq: response.seq)
        try outbox.prune(room: room, keepingLast: configuration.outboxKeep)
        return .sent(clientId: entry.clientId, seq: response.seq, duplicate: response.duplicate)
    }

    /// #665: 서버가 seq 를 준 내 글을 기록 재료로 `MessageStore` 에 쓴다(이미 그 seq 가 있으면 건너뜀) — 즉시 송신·`flushOutbox`·
    /// 다른 프로세스가 넣은 항목 모두 같은 길. 재료가 없으면(옛 조립·날 바이트 송신) 호출자가 기록한다(종전).
    private func recordOwn(clientId: String, seq: Int64) throws {
        guard let ownPending, let own = try ownPending.ownPending(room: room, clientId: clientId) else { return }
        if try !isStored(seq) {
            try messages.insert(MessageRecord(room: room, seq: seq, senderDevice: identity, clientId: clientId, kind: own.kind,
                                              body: own.body, attachment: own.attachment, receivedAt: own.createdAt,
                                              decryptedBy: configuration.decryptedBy))
        }
        try ownPending.removeOwnPending(room: room, clientId: clientId)
    }

    // MARK: - 전면 폴링

    /// 포그라운드 폴링: 동기화 → outbox 비우기 → `pollInterval` 대기. 취소·정지되면 끝난다. 백그라운드는 푸시 wake(파이널라이저).
    /// 오류는 `onError` 로 알리고 다음 주기에 다시 시도한다.
    public func runForeground(onError: (Error) -> Void = { _ in },
                              sleep: (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) async {
        while !Task.isCancelled {
            do {
                try await syncAll()
                // 등록 대기 중에는 outbox 를 건드리지 않는다(같은 403 만 받는다) — 폴링은 계속해 등록되면 풀린다.
                if haltedReason == nil && registrationPending == nil { try await flushOutbox() }
            } catch {
                onError(error)
            }
            if haltedReason != nil { return }
            do { try await sleep(configuration.pollInterval) } catch { return }
        }
    }
}
