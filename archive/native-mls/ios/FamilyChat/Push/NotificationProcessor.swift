// NSE 처리 (§12-D, #271 §8, 파이널라이저 결정 D4·D5 — NOTES-FINALIZER.md). 플랫폼 무관(UserNotifications 는 FamilyChatNSE 쪽).
//
//   payload {room, seq} → 자격증명·기기 ID(공유 저장) → **App 과 같은 `RoomSyncEngine`**(같은 App Group 의 flock 단일 작성자,
//   방 상태가 없을 때의 시드도 같은 `SeededEngineFactory`) → syncAll(commit·application 처리, messages.db 기록, 원자 영속)
//   → 그 seq 의 행(NSE 든 App 이든 먼저 처리한 쪽이 기록)으로 알림 치환: 제목 = 보낸이 이름(봇이면 노드 닉네임, 🤖 접두 없음 — 2026-10-26 오너;
//   사람이면 #1077 릴레이 닉네임 → 기본 표 → actor, 주인 있는 봇은 v1.1 주인이 정한 이름 → 노드 닉네임, `PersonNames`), 본문 = 텍스트/「사진」/「파일」.
//
// 절대 빈손 없음: 페이로드 이상·자격증명/기기 ID 없음·방 모름·락 대기 초과·네트워크·401·정지·해독 불가·행 없음·예외 → 전부
// "새 메시지가 도착했습니다". 기한은 `NotificationDeadline` 이 따로 건다(시스템 30 s 보다 짧게) — 넘으면 대체 알림을 먼저 내고,
// 남은 작업은 끝까지 가거나 프로세스와 함께 죽는다(상태는 원자 영속·flock 은 fd 와 함께 풀린다 → 손상 없음, D4 가 재처리를 막는다).
import Foundation
import FamilyMLSCore

/// 알림에 넣을 내용. `outcome` 은 테스트·로그용(사용자에게 보이지 않는다).
struct ProcessedNotification: Equatable {
    enum Outcome: Equatable {
        case decrypted(seq: Int64)
        case fallback(String)
    }
    var title: String
    var body: String
    var outcome: Outcome
    /// #1143 A: 결정 카테고리(Core `NotificationDecision.Category` 의 id) — 에이전트의 승인 요청 · 작은 「하나만 선택」 질문만. nil = 일반.
    var category: String? = nil

    static func fallback(_ reason: String) -> Self {
        Self(title: "", body: Strings.pushFallbackBody, outcome: .fallback(reason))
    }

    var isFallback: Bool { if case .fallback = outcome { return true } else { return false } }
}

/// APNs 페이로드의 커스텀 키(server apns.go `pushPayload`): `room` 문자열, `seq` 정수.
struct NotificationPayload: Equatable {
    let room: RoomID
    let seq: Int64

    init?(userInfo: [AnyHashable: Any]) {
        guard let room = userInfo["room"] as? String, !room.isEmpty else { return nil }
        let seq: Int64
        switch userInfo["seq"] {
        case let value as Int64: seq = value
        case let value as Int: seq = Int64(value)
        case let value as NSNumber: seq = value.int64Value
        default: return nil
        }
        guard seq > 0 else { return nil }
        self.room = room
        self.seq = seq
    }

    /// 배너를 눌렀을 때 열 방 — `seq` 가 없어도(오래된 서버·수동 알림) 방 이름만 있으면 이동한다.
    static func room(in userInfo: [AnyHashable: Any]) -> RoomID? {
        guard let room = userInfo["room"] as? String, !room.isEmpty else { return nil }
        return room
    }
}

/// 배너 탭 → 방 이동 규칙(오너 보고 build 30: family 방 알림을 눌렀는데 마지막에 열려 있던 family-acc 가 보임 —
/// 이동 코드가 없었다). 순수 판정: 알림의 방이 **이 기기가 아는 방**이고 화면이 방 목록을 보일 수 있을 때만 그 방을 연다.
/// 아직 로그인·동기화 전이면 nil — 요청은 남겨 두고 준비되면 다시 묻는다.
enum NotificationRoute {
    static func target(requested: RoomID?, knownRooms: [RoomID], ready: Bool) -> RoomID? {
        guard ready, let requested, knownRooms.contains(requested) else { return nil }
        return requested
    }
}

final class NotificationProcessor {
    struct Environment {
        var identity: () -> DeviceID?
        var credential: () -> RelayCredential?
        var makeTransport: (RelayCredential) -> RelayTransport?
        var engineFactory: MlsEngineFactory
        var stateStore: MlsStateStore
        var messages: MessageStore
        var outbox: OutboxStore
        var cursors: CursorStore
        /// 봇 actor(빌드 설정 `FC_AGENT_ACTORS`, 쉼표 구분) — 제목을 노드 닉네임(Strings.agentNames)으로.
        var agentActors: Set<String> = []
        /// #1077 사람 닉네임 표 — 앱이 App Group 서버 스코프 defaults 에 써 둔 마지막 릴레이 값(`SharedStorage.readNicknames`). NSE 는
        /// 읽기만 한다(쓰는 쪽은 앱 하나). 기본 = 없음(기본 이름 표만).
        var nicknames: () -> [String: String] = { [:] }
        /// #1077 v1.1 봇 주인 표(`SharedStorage.readNicknameOwners`, 앱이 써 둔 값 — 읽기만). 이 표에 있는 봇만 제목에 주인이 정한 이름을 쓴다.
        /// 기본 = 없음(봇은 고정 이름).
        var nicknameOwners: () -> [String: String] = { [:] }
        var configuration: RoomSyncEngine.Configuration = NotificationProcessor.defaultConfiguration
    }

    /// NSE 예산(30 s·24 MB) 안: 락 대기 3 s(CONTRACTS §3.1 ≤5 s), 페이지 100 × 최대 5.
    static var defaultConfiguration: RoomSyncEngine.Configuration {
        var configuration = RoomSyncEngine.Configuration()
        configuration.lockTimeout = 3
        configuration.pageLimit = 100
        configuration.maxPages = 5
        configuration.decryptedBy = .nse
        // #364: 5 MiB 첨부는 NSE 24 MB 예산(암호문+base64+평문 사본)을 위협한다 — 1 MiB 를 넘는 application 은 앱에 넘긴다(대체 알림).
        configuration.maxApplicationBytes = 1 << 20
        return configuration
    }

    let environment: Environment

    init(_ environment: Environment) { self.environment = environment }

    /// 던지지 않는다 — 어떤 실패든 대체 알림.
    func process(_ userInfo: [AnyHashable: Any]) async -> ProcessedNotification {
        guard let payload = NotificationPayload(userInfo: userInfo) else { return .fallback("payload") }
        do {
            return try await process(payload)
        } catch StateStoreError.lockTimeout {
            return .fallback("lock_timeout")
        } catch RelayError.unauthorized {
            return .fallback("unauthorized")
        } catch RelayError.network {
            return .fallback("network")
        } catch {
            return .fallback("error: \(type(of: error))")
        }
    }

    private func process(_ payload: NotificationPayload) async throws -> ProcessedNotification {
        let env = environment
        guard let identity = env.identity(), !identity.isEmpty else { return .fallback("no_identity") }
        guard let credential = env.credential() else { return .fallback("no_credential") }
        guard let transport = env.makeTransport(credential) else { return .fallback("no_relay") }
        guard try env.messages.rooms().contains(where: { $0.room == payload.room }) else { return .fallback("unknown_room") }

        // 방 상태가 없을 때만 쓰는 시드(D2) — 앱과 같은 규칙. 방 락 안에서 identity 락을 잠깐 잡는다(앱도 같은 순서: 방 → identity).
        let store = env.stateStore
        let lockTimeout = env.configuration.lockTimeout
        let factory = SeededEngineFactory(base: env.engineFactory) {
            guard let seed = try store.withExclusive(room: Strings.identityRoom, timeout: lockTimeout, { try $0.load() }) else {
                throw StateStoreError.io("identity slot missing")
            }
            return seed
        }
        // 알림의 글 뒤에 온 작업 상태 줄(「대기 중」 등)은 풀지 않고 앱에 남긴다 — 여기서 풀면 화면에 나올 길이 없다.
        var configuration = env.configuration
        configuration.deferStatusAfter = payload.seq
        let sync = try RoomSyncEngine(room: payload.room, identity: identity, engineFactory: factory, stateStore: store,
                                      outbox: env.outbox, cursors: env.cursors, messages: env.messages, transport: transport,
                                      configuration: configuration)
        if let halted = sync.haltedReason { return .fallback("halted: \(halted)") }
        let passes = try await sync.syncAll()
        if let halted = passes.last?.halted ?? sync.haltedReason { return .fallback("halted: \(halted)") }
        if passes.last?.registrationPending == true { return .fallback("registration_pending") }
        if let deferred = passes.last?.deferredSeq, deferred <= payload.seq { return .fallback("deferred_large_attachment") }

        guard let record = try env.messages.messages(room: payload.room, after: payload.seq - 1, limit: 1).first,
              record.seq == payload.seq else {
            return .fallback("no_message_at_seq")   // Welcome 알림·페이지 상한 너머 등
        }
        return content(for: record) ?? .fallback("undecryptable")
    }

    /// 저장된 행 → 알림 문구. 해독 불가 행은 nil(대체 알림).
    func content(for record: MessageRecord) -> ProcessedNotification? {
        // 제목 = 앱 화면과 같은 이름 규칙(Strings+Names `PersonNames`, #1077): 에이전트·알림 봇은 주인이 정한 이름(v1.1 — 앱이 캐시한 주인 표에
        // 있는 봇만) → 고정 이름, 사람은 릴레이 닉네임(앱이 캐시한 표) → 기본 표(Matrix 와 같은 닉네임) → actor.
        let names = PersonNames(nicknames: environment.nicknames(), owners: environment.nicknameOwners(), agentActors: environment.agentActors)
        let title = names.participant(device: record.senderDevice)
        let isAgent = AgentRoster(actors: environment.agentActors).isAgent(record)
        let body: String
        switch record.kind {
        case .text, .system:
            // 답장 글은 인용 머리를 빼고 내 글만(ReplyQuote — 잠금화면에 원문 요약이 겹쳐 보이지 않게). 에이전트 글은 서식 기호와 앱이 읽는
            // 줄도 뺀다(#1184 `AgentNotice`). 남는 글자가 없으면 기본 문구.
            let visible = ReplyQuote.visibleText(record.body)
            let shown = isAgent ? AgentNotice.text(visible) : visible
            body = shown.isEmpty ? Strings.pushFallbackBody : shown
        case .attachment, .fileV2:
            // fileV2 의 body 는 보낸 쪽 mime 힌트(설명자 JSON·키는 attachment 칸에만) — 「사진」/「동영상」/「파일」 문구만 고른다.
            body = Self.isImage(record.body) ? Strings.pushPhoto : AttachmentFormat.isVideo(mime: record.body) ? Strings.pushVideo : Strings.pushFile
        case .undecryptable:
            return nil
        }
        // #1143 A: 에이전트 글이면 알림에서 바로 결정할 수 있는 질문인지 **원문으로** 본다(사람 글 · 첨부는 언제나 일반).
        var category: String?
        if record.kind == .text, isAgent {
            category = NotificationDecision.category(for: record.body)?.rawValue
        }
        return ProcessedNotification(title: title, body: body, outcome: .decrypted(seq: record.seq), category: category)
    }

    /// 첨부 표시 메타(MIME 또는 파일명)가 이미지인가.
    static func isImage(_ meta: String) -> Bool {
        let lower = meta.lowercased()
        if lower.hasPrefix("image/") { return true }
        let ext = (lower as NSString).pathExtension
        return ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp"].contains(ext)
    }

    /// `FC_AGENT_ACTORS` 값 → 집합(공백·빈 항목 무시).
    static func agentActors(from setting: String?) -> Set<String> {
        Set((setting ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }
}

/// 한 번만 통과시키는 깃발(대체 알림과 늦게 끝난 결과가 둘 다 전달되지 않게).
final class OnceFlag {
    private let lock = NSLock()
    private var claimed = false
    /// 처음 부른 쪽만 true.
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

enum NotificationDeadline {
    /// NSE 처리 기한(시스템 30 s 보다 여유 있게). `serviceExtensionTimeWillExpire` 는 별도 안전망.
    static let budget: TimeInterval = 25

    /// `work` 와 기한을 경주한다. 기한이 먼저면 대체 알림("timeout"). 작업은 취소하지 않는다(flock 대기·HTTP 는 협조적 취소가 없다).
    static func race(budget: TimeInterval = budget,
                     _ work: @escaping () async -> ProcessedNotification) async -> ProcessedNotification {
        await withCheckedContinuation { (continuation: CheckedContinuation<ProcessedNotification, Never>) in
            let once = OnceFlag()
            Task.detached {
                let result = await work()
                if once.claim() { continuation.resume(returning: result) }
            }
            Task.detached {
                try? await Task.sleep(nanoseconds: UInt64(max(budget, 0) * 1_000_000_000))
                if once.claim() { continuation.resume(returning: .fallback("timeout")) }
            }
        }
    }
}
