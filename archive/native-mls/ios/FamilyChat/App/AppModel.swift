// 앱 상태기계 (#271 §5·§9) + 통합(파이널라이저): L1 파일 저장소 · L3 동기화 엔진 · ios-ffi 엔진을 잇는다.
//
//   starting → needsLogin → checking → (needsEnrollment →) ready ⇄ halted(reason)
//                                                ↘ fatal(reason)
//   starting → ready/halted(저장분 먼저, #836: 저장된 세션 + 저장된 방) → 첫 바퀴가 상태를 정한다(그대로 · needsEnrollment · needsLogin)
//
// 규칙(설계 승계):
//  - 지문 외에는 키를 화면·로그에 내지 않는다.
//  - ⛔ 정지는 무음으로 넘기지 않는다: 사유를 들고 `halted` 로 가고, 재시작 뒤에도 유지(`MessageStore.rooms().haltedReason`).
//  - 로그아웃은 자격증명만 지우고 MLS 상태는 지우지 않는다("이 기기 지우기"는 별도, 새 기기가 됨).
//
// 상태 배치(결정 D2): `_identity` 슬롯 = 이 기기의 서명키만 든 파사드 상태(그룹·키 패키지 없음). 방마다 `<room>` 상태가
// 따로 있고, 처음 만들 때 슬롯 바이트를 import 해 시작한다(`SeededEngineFactory`) — 모든 방이 같은 서명키·지문을 쓴다.
//
// 릴레이 연산(동기화·송신·초대)은 `serial` 하나로 줄 세운다: `RoomSyncEngine` 은 방마다 단일 호출자를 전제한다.
// 등록 판정은 확장 ① `GET /v2/rooms`(403 device_subject_mismatch = 등록 대기, 401 = 재로그인)와 방 동기화의
// `registrationPending` 둘 다로 한다. 확장 ① 이 없는 릴레이(404)면 아는 방만 동기화한다.
//
// 로비 key package(#380 P5-3, `LobbyKeyring`): `_lobby` 슬롯에 방 무관 key package 를 두고 릴레이 로비에 게시해 두면
// steward 봇이 어느 방에서든 소비해 초대한다(사람 기기 탭 0). 한 바퀴(`refreshLocked`)의 순서:
//   방 목록 → 아는 방 동기화(방별 key package 로 만든 Welcome 은 여기서 join) → `GET /v2/lobby/welcomes` 로 **아직 참여하지
//   않은** 방을 찾아 (오너 actor = 결정 D1 A) 방 상태를 `_lobby` 로 바꾸고 커서를 Welcome 앞으로 되감아 바로 동기화(join) /
//   (가족 actor = B) `pendingInvites` 에 두고 1탭 수락을 기다린다 → 로그인·전면 복귀·참여 뒤에는 로비 보충(`replenish`).
// 로비가 없는 릴레이(404)는 조용히 건너뛴다. 로비 오류는 메시지 동기화를 막지 않는다(`lastError` 에만).
// 자동 참여(A)가 실패해도 조용히 사라지지 않는다(#521, 웹 #522 와 동일): 같은 Welcome 은 세션당 `adoptTries` 번까지 다시 시도하고,
// 그 뒤에도 `pendingInvites` 에 상태(`inviteStates`: 새 초대 / 수락하는 중 / 자동 수락 실패 n회 — 사유)와 함께 남아 🔔 알림 시트가
// 「다시 시도」(횟수 초기화)·「무시」를 받는다. 참여하지 않은 Welcome 이 쓴 로비 키의 비밀은 보충이 지우지 않는다(`replenish(protect:)`, #518).
//
// 새 기기 셀프서비스(#574 PR 3, 웹 PR 2b 와 동일, 판정은 `SelfService`): 등록 대기(403) 바퀴마다 `GET /v2/me` 로 체인을 보고, 후보를
// `POST /v2/devices/candidates` 에 올린다(만료 5분 전 재게시; 404 = 옛 릴레이 → 운영자 흐름, 409 device_exists → ID 재사용 불가).
// 준비 상태의 바퀴는 `GET /v2/me`(`meEveryRounds` 마다) → 서명할 수 있으면(활성 + registrar 이거나 actor 에 registrar 없음) 우편함을 읽어
// `candidates` 에 두고, 사람이 지문을 비교해 승인하면 `sign_approval` → `POST /v2/devices/approvals`(409 stale_revision 은 한 번 재서명).
// 승인 직후 내가 참여한 방 목록을 `siblingQueue` 에 적고 바퀴마다 초대한다(#616: 새 기기의 로비 키 잔량만큼씩, 진행 없이 하루가 지나면 🔔 에 알리고 포기).
// 새 기기 쪽은 형제 기기(`from` 이 같은 actor 의 활성 기록)가 보낸 로비 Welcome 을 오너 기기처럼 묻지 않고 받는다.
import Foundation
import FamilyMLSCore

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case starting
        /// #584 첫 실행(App Store 빌드): 서버를 고르기 전 — 저장된 선택도 빌드 기본값(`FC_RELAY_URL`)도 없다. `ServerSelectView`.
        case needsServer
        /// 첫 실행: 이 기기 사용자 이름(actor)을 고르기 전. 기기 ID `<actor>-iphone-<hex>` 가 여기서 정해진다(가족 투입).
        case needsActor
        case needsLogin
        /// #654: 자격증명은 있고 첫 등록 확인(동기화 한 바퀴) 전 — 오프닝을 보인다. 확인에 실패하면(릴레이에 닿지 않음 등) 등록 화면이 아니라
        /// 저장된 방이 있으면 방 목록 + 「연결 중」으로 간다(`leaveCheckingUnconfirmed`). 실제 미등록은 403 이 `needsEnrollment` 로 보낸다.
        /// #836: 저장된 세션 + 저장된 방의 차가운 시작은 여기를 거치지 않고 바로 방 목록(`openStoredFirst`) — 새 기기·로그인 직후만 온다.
        case checking
        /// 실제 등록 대기: 릴레이가 403 `device_subject_mismatch` 를 줬거나 방 동기화가 `registrationPending` 이다.
        case needsEnrollment
        case ready
        case halted(String)
        case fatal(String)
    }

    struct Dependencies {
        var engineFactory: MlsEngineFactory
        var stateStore: MlsStateStore
        var messageStore: MessageStore
        var outbox: OutboxStore
        var cursors: CursorStore
        var identityProvider: () -> DeviceID
        var expectedDecryptFormat: () -> UInt32
        /// 자격증명 → 릴레이 전송. nil = 릴레이 주소가 설정되지 않음.
        var makeTransport: (RelayCredential) -> RelayTransport?
        /// 로그인 시트(§12-C A, AppLogin.swift)가 여는 릴레이 기본 주소. nil = 미설정(그때는 makeTransport 도 nil 을 준다).
        var relayURL: URL? = nil
        /// 푸시 등록(§12-D, 결정 D6). 기본 = topic 없음(등록 안 함) — live() 가 Info.plist 로 채운다.
        var push = PushRegistrar.Dependencies(topic: nil)
        var syncConfiguration = RoomSyncEngine.Configuration()
        /// 저장소를 열지 못했다(App Group·Keychain 등) — bootstrap 이 곧바로 fatal 로 간다.
        var startupFailure: String?
        /// 릴레이 자격증명 영속(Keychain, NSE 와 공유 — 결정 D8). 기본 = 메모리(테스트).
        var credentials: CredentialStoring = InMemoryCredentialStore()
        /// 이 기기 사용자 이름(actor). nil = 첫 실행이라 아직 고르지 않음 → `.needsActor`. 기본 = 이미 고름("owner", 테스트).
        var actorStore: ActorStoring = InMemoryActorStore("owner")
        /// 참여 요청 화면이 미리 채우는 대화방 ID(빌드 설정 `FC_DEFAULT_ROOM` → Info.plist `FamilyChatDefaultRoom`).
        /// 기본은 사람 가족 방 `family` — 에이전트 방 `family-acc` 를 기본으로 두면 가족 기기가 거기에 게시한다(#383).
        var defaultRoom: RoomID = "family"
        /// "이 기기 지우기"(§9-5) 훅. 기본 = 아무것도 지우지 않음(테스트는 주입, live() 는 파일·DB·기기 ID 로 채운다).
        var wipe = DeviceWipe()
        /// 로비 key package 목표 수(#380, 오너 결정 D2 = 릴레이 상한 8 과 같게). 0 = 로비를 쓰지 않는다.
        var lobbyTarget = 8
        /// file-v2 송신 스위치(#499 3단계) — 기본 `FileV2Format.sendDefault`(꺼짐). 켜지면 첨부를 v2(blob 업로드 + 설명자)로 보낸다.
        var sendFileV2 = FileV2Format.sendDefault
        /// 로비 Welcome 을 묻지 않고 자동 가입하는 actor(오너 결정 D1 A). 그 밖의 actor 는 1탭 수락(B).
        var autoJoinActors: Set<String> = ["owner"]
        /// 누가 에이전트인가(#405 P1 — 에이전트 카드·승인 버튼·생각 중). 빌드 설정 `FC_AGENT_ACTORS` 가 정본.
        var agentRoster = AgentRoster(actors: ["bot"])
        /// #520: 이 앱의 잠금화면 미리보기 설정을 읽는다. 기본 = 모름(테스트·Linux) — live() 가 UserNotifications 로 채운다.
        var lockScreenPreview: () async -> LockScreenPreview = { .unknown }
        /// #562 타이핑 신호의 방별 최소 간격(초) — 릴레이 TTL(6s)의 절반. 0 = 글이 바뀔 때마다(테스트).
        var typingInterval: TimeInterval = 3
        /// #574 형제 기기 초대 대기열 영속(기기별). 기본 = 메모리(테스트), live() 는 App Group defaults.
        var siblingQueue: SiblingQueueStoring = InMemorySiblingQueueStore()
        /// #616 빠진 방 재탐색 상태·끄기 스위치(기기별). 기본 = 메모리(테스트), live() 는 App Group defaults.
        var siblingRescan: SiblingRescanStoring = InMemorySiblingRescanStore()
        /// #574 준비 상태에서 `GET /v2/me` 를 묻는 간격(바퀴 수, 웹 `ME_EVERY_TICKS` = 4). 로그인·전면 복귀·체인 변경 직후에는 바로 묻는다.
        var meEveryRounds = 4
        /// 시계(후보 재게시·대기열 TTL). 테스트가 돌린다.
        var clock: () -> Date = { Date() }
        /// #836 시작 구간 계측(`StartupTiming`)의 단조 시계(초). 벽시계(`clock`)와 따로 — 시각 맞춤에 흔들리지 않게.
        var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        /// #584 선택한 서버. nil = 아직 고르지 않음 → `.needsServer`. 기본 = 테스트 서버(화면 건너뜀) — live() 가 App Group·빌드 기본값으로 채운다.
        var server: ServerSelection? = .testing
        /// #584 선택 영속(App Group `hande.server`, NSE 도 읽는다). 기본 = 메모리(테스트).
        var serverStore: ServerStoring = InMemoryServerStore()
        /// #584 빌드 기본값(`FC_RELAY_URL`) — 서버 선택 화면 미리 채움. App Store 빌드는 nil.
        var defaultRelayURL: URL? = nil
        /// #584 서버 탐색(`.well-known/hande` → `/v2/health`, Core `ServerDiscoverer`). 기본 = 닿지 않음(테스트는 표를 준다), live() 는 URLSession.
        var discoverServer: (String) async -> Result<ServerInfo, ServerDiscoveryFailure> = { _ in .failure(.network("no discovery")) }
        /// #584 서버를 고르거나 바꾼 뒤 의존성을 새 스코프로 다시 조립한다(live() = 번들에서 다시 읽음). nil = 그 자리에서 `server` 만 바꾼다(테스트).
        var reopen: ((ServerSelection?) -> Dependencies)? = nil
        /// #584 이 기기 표시 설정(읽음 위치·방 순서, `LocalPrefs`)의 defaults — 서버 스코프. 기본 = 앱 전용 standard(스코프 없음).
        var localDefaults = ScopedDefaults(.standard)
        /// #643 공유 확장 맡김(App Group `share-outbox/`, Core `ShareHandoffStore`). nil = 공유 없음(테스트 기본·App Group 없는 빌드).
        var shareStore: ShareHandoffStore? = nil
        /// #643 공유할 수 있는 방 ID 를 써 둘 App Group 서버 스코프 defaults(`ShareHandoff.targetsKey`, 확장이 읽는다). nil = 쓰지 않음.
        /// 방 순서(`localDefaults`)는 앱 전용 standard 라 확장이 못 읽으므로 따로 쓴다.
        var shareTargets: ScopedDefaults? = nil
        /// #1077 사람 닉네임 표 캐시(App Group 서버 스코프 defaults `SharedStorage.nicknamesKey`) — 앱만 쓰고 NSE 는 알림 제목에 읽는다.
        /// 오프라인으로 시작해도 지난번 받은 이름으로 그린다. nil = 캐시 없음(테스트 기본).
        var nicknameCache: ScopedDefaults? = nil
        /// #643 준비 상태(.ready)가 될 때마다 맡김 전달을 다시 시도한다(오프라인·등록 중에 앱을 열었다가 나중에 준비된 경우).
        /// 기본 꺼짐 — 테스트는 `deliverPendingShares()` 를 직접 부른다(결정적). live() 가 켠다.
        var deliverSharesWhenReady = false
        /// #643 맡김 하나를 다 보낸 뒤(맡김 ID) — live() 는 그 공유 알림을 알림 센터에서 지운다.
        var shareDelivered: (String) -> Void = { _ in }
        /// #664 공유 확장의 직접 송신 측정 기록(App Group `share-direct-send.json`, Core `ShareDirectDiagnosticsStore`) — 확장이 쓰고
        /// 앱은 「진단 기록 복사」에 붙이기만 한다(`diagnosticsReport`). nil = 구획 없음(테스트 기본·App Group 없는 빌드).
        var shareDiagnostics: ShareDirectDiagnosticsStore? = nil
        /// #665 내 글의 기록 재료(평문) 영속 — outbox 와 같은 DB(`FileSQLiteStore`). 엔진이 쓰고·기록하고·지운다; 앱은 재시작 뒤
        /// 「연결되면 보냅니다」 말풍선을 여기서 복원하고, 닫힌(reconciled) 글을 새로 암호화해 보낸다. nil = 종전(메모리 평문만, 테스트 기본).
        var ownPending: OwnPendingStore? = nil
        /// #666 공유 시트 맨 윗줄 대화 추천(`INSendMessageIntent` 기부). 기본 = 아무것도 안 함(테스트·Linux), live() 는 Intents.
        var shareSuggestions = ShareSuggestionDonor()
    }

    /// 저장소 밖의 삭제 작업(§9-5). `storage` = MLS 상태 전부(identity 슬롯 포함) + messages.db 행, `identity` = 저장된 기기 ID.
    struct DeviceWipe {
        var storage: () throws -> Void = {}
        var identity: () -> Void = {}
    }

    @Published private(set) var phase: Phase = .starting {
        didSet {
            // #643: 준비 상태가 되면 맡겨 둔 공유를 보낸다(재진입은 deliverPendingShares 가 막는다).
            if phase == .ready, oldValue != .ready, deps.deliverSharesWhenReady, deps.shareStore != nil {
                Task { await self.deliverPendingShares() }
            }
            // #836: 시작 화면(.starting·.checking)을 처음 벗어난 순간 = 첫 화면 — 구간 줄을 진단 기록에 남긴다(실행당 한 번).
            if Self.isOpening(oldValue), !Self.isOpening(phase) { noteFirstScreen() }
        }
    }
    /// #414: 첫 동기화 한 바퀴가 끝났는가. #654 부터 "등록 확인 중" 자리는 `.checking` 이 따로 맡는다(종전에는 `.needsEnrollment` 를
    /// 빌려 써서, 첫 바퀴가 실패하면 등록된 기기에도 「이 기기 등록」이 떴다).
    @Published private(set) var settled = false
    /// #836: 저장된 방으로 먼저 연 화면(`openStoredFirst`)이 아직 첫 바퀴의 답을 기다린다 — `phase` 는 `.ready`/`.halted` 지만 릴레이는
    /// 이 세션을 아직 확인하지 않았다. 첫 바퀴가 끝나면(성공·실패 모두, 취소 제외) 내려가고, 그 뒤는 종전과 같다.
    private(set) var awaitingFirstRound = false
    /// #836 시작 → 첫 화면 구간 계측(실행당 한 번, Core `StartupTiming`). 원점 = 모델을 만든 순간(앱 시작 — AppDelegate 가 만든다).
    private(set) var startup: StartupTiming
    /// #836: 다음 첫 화면의 이름(방 목록일 때) — 그 화면으로 바꾸기 직전에 적고 `noteFirstScreen` 이 비운다. nil = 응답 뒤에 그림(network).
    private var startupScreenHint: String?
    /// 로그인 시트가 여는 릴레이 주소(= 선택한 서버). nil 이면 로그인 화면이 버튼 대신 안내를 보인다.
    var relayURL: URL? { deps.relayURL }
    /// #584 선택한 서버(설정 「서버」·로그인 화면 아래). nil = 서버 선택 화면.
    var server: ServerSelection? { deps.server }
    /// #584 빌드 기본값 — 서버 선택 화면이 미리 채운다.
    var defaultRelayURL: URL? { deps.defaultRelayURL }
    /// #584 탐색으로 찾은 서버(「이 서버로 계속」 전). 실패는 `lastError`.
    @Published private(set) var serverCandidate: ServerInfo?
    @Published private(set) var discovering = false
    @Published private(set) var deviceId: DeviceID = ""
    @Published private(set) var fingerprint: String = ""
    /// 바뀔 때마다 저장소에 반영한다(로그인 = 저장, 로그아웃·401 = 삭제) — NSE 가 같은 세션으로 릴레이를 읽는다.
    @Published private(set) var credential: RelayCredential? {
        didSet {
            guard credential != oldValue else { return }
            if let credential { try? deps.credentials.save(credential) } else { deps.credentials.delete() }
        }
    }
    @Published private(set) var rooms: [RoomRecord] = [] {
        didSet { publishShareTargets() }
    }
    @Published private(set) var lastError: String?
    /// 릴레이에 닿지 않는 중(네트워크 끊김·게이트웨이 502~504) — 방 화면 제목 아래 「연결 중입니다…」(오너 요청, build 29).
    /// 원문 오류(NSURLErrorDomain …)는 화면에 띄우지 않는다. 동기화·송신이 한 번 성공하면 내려간다.
    @Published private(set) var reconnecting = false
    /// #562: 방별로 지금 글을 쓰는 **다른** 기기(릴레이 `GET /events` 의 `typing` — 요청 기기 제외, TTL 6s). 방 화면 제목 옆 「입력중…」.
    /// 동기화 한 바퀴마다 그 방의 마지막 페이지 값으로 바꾸고, 릴레이에 닿지 않으면 비운다(오래된 신호를 보이지 않게).
    @Published private(set) var typing: [RoomID: [DeviceID]] = [:]
    /// status-v1(#560): 방별 에이전트 작업 상태 임시 말풍선(`⏳ Working — 10s | Bash: …`) — 방 화면 타임라인 맨 아래. 저장하지 않는다
    /// (MessageStore 밖 → 안 읽음·목록 미리보기·「내 마지막 말」·복사·알림에 들어가지 않는다). 동기화 한 바퀴마다 다시 판정한다.
    @Published private(set) var agentStatuses: [RoomID: [AgentStatusBoard.Entry]] = [:]
    /// `agentStatuses` 의 원본 — 방별 보낸이 → 최신 status(`AgentStatusBoard`).
    private var statusBoards: [RoomID: AgentStatusBoard] = [:]
    /// 방별 마지막 타이핑 신호 시각(`Dependencies.typingInterval` 간격 제한). clear 를 보내면 지운다.
    private var typingSentAt: [RoomID: Date] = [:]
    /// 릴레이가 타이핑 라우트를 모른다(404 http_404) — 이 세션에서는 다시 보내지 않는다(`lobbyUnsupported` 와 같은 규칙).
    private var typingUnsupported = false
    /// 마지막 타이핑 POST(동기화 `serial` 밖, 최선 노력) — 테스트가 끝나기를 기다린다.
    private(set) var typingInFlight: Task<Void, Never>?
    /// #571 B: 방별로 릴레이가 아는 **같은 사람(actor)** 의 읽음 위치(`GET /events` 의 `read_seq` — 어느 기기든 본 가장 큰 seq).
    /// 동기화 패스의 값과 `POST /read` 응답의 최댓값으로만 오른다(줄어들지 않는다). 안 읽음 판정은 `LocalPrefs.readSeq` 와 이 값의 max.
    @Published private(set) var relayReadSeq: [RoomID: Int64] = [:]
    /// 방별 알림 설정(server/mute.go): 릴레이가 아는 **같은 사람(actor)** 의 값(`GET /events` 의 `muted`, `POST /mute` 응답).
    /// 키가 없으면 아직 모름(또는 필드 없는 옛 릴레이) — 방 화면이 알림 버튼을 숨긴다. 웹 room.js `S.muted` 와 같은 규칙.
    @Published private(set) var relayMuted: [RoomID: Bool] = [:]
    /// #813·#942: 방별 「릴레이와 어긋남」(`RoomSyncEngine.relayDiverged` — 알림 전용, 영속하지 않음). 방 화면 위 경고 안내.
    /// 동기화 한 바퀴마다 엔진 값으로 바꾼다(웹 room.js `S.diverged` 와 같은 규칙).
    @Published private(set) var relayDiverged: [RoomID: RelayDiverged] = [:]
    /// `POST /mute` 가 진행 중인 방 — 그 사이 끝난 동기화 패스(요청 전 값)가 화면의 새 값을 덮지 않게.
    private var muteInFlight: Set<RoomID> = []
    /// 방별로 이 세션에서 `POST /read` 로 올린 마지막 seq — 같은 값을 두 번 보내지 않는다(웹 room.js `readSentSeq`).
    private var readSentSeq: [RoomID: Int64] = [:]
    /// 릴레이가 읽음 라우트를 모른다(404 http_404) — 이 세션에서는 다시 보내지 않는다(`typingUnsupported` 와 같은 규칙).
    private var readUnsupported = false
    /// 마지막 읽음 POST(동기화 `serial` 밖, 최선 노력) — 테스트가 끝나기를 기다린다.
    private(set) var readInFlight: Task<Void, Never>?
    /// 배너를 눌러 열어 달라는 방(`NotificationCenterDelegate`). `RootView` 가 방 목록이 준비되면 열고 지운다.
    @Published private(set) var requestedRoom: RoomID?
    /// 방별 보내는 글(오래된 순). 릴레이가 받으면(`recordOwn`) 빠지고 실제 기록이 그 자리를 잇는다.
    @Published private(set) var outgoing: [RoomID: [OutgoingMessage]] = [:]
    private var nextOutgoingId: Int64 = -1_000
    /// 등록 대기 화면이 보여 줄 JSON 의 원본(운영자 CLI 입력).
    @Published private(set) var registration: EnrollmentRequest?
    /// 메시지가 새로 저장될 때마다 오른다 — 방 목록이 다시 읽는 신호(어느 방이든).
    @Published private(set) var messagesRevision = 0
    /// #497: 방별 신호 — 열린 방 화면은 **자기 방**이 바뀔 때만 다시 읽고 스크롤한다. 전역 신호를 쓰던 때는 다른 방(에이전트 방 등)의
    /// 새 글에도 이 방이 다시 읽히고 최하단으로 끌려 내려갔다.
    @Published private(set) var roomRevisions: [RoomID: Int] = [:]

    func roomRevision(_ room: RoomID) -> Int { roomRevisions[room] ?? 0 }

    /// #1029 제안 2: 값이 바뀔 때만 게시한다. `@Published` 는 같은 값을 넣어도 `objectWillChange` 를 보내 이 모델을 보는 화면(방 · 목록 ·
    /// 설정)이 모두 다시 계산된다. 동기화 바퀴처럼 같은 값을 거듭 쓰는 자리에 쓴다(`didSet` 은 값이 바뀔 때만 돈다 — 종전에도 바뀔 때만
    /// 일을 했다: `phase` 전환 · `rooms` 공유 대상 갱신).
    private func publish<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<AppModel, Value>, _ value: Value) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    /// 동기화 바퀴의 방 목록 다시 읽기: 값이 바뀔 때만 게시하고, 공유 시트 방 목록은 **매번** 다시 맞춘다. 공유 대상은 방 목록만이 아니라
    /// 방 순서(`localPrefs.roomOrder`) · 초대 목록(`listedRooms`)에도 달려 있다 — 종전에는 매 바퀴의 `rooms` 대입이 `didSet` 으로 맞췄다
    /// (#1029 제안 2 첫 판이 이 경로를 끊어 `testShareTargetsArePublishedInListOrderForTheExtension` 이 잡았다). 화면 게시와는 무관하다
    /// (`publishShareTargets` 는 같은 값이면 아무것도 쓰지 않는다).
    private func reloadRooms() throws {
        try publish(\.rooms, deps.messageStore.rooms())
        publishShareTargets()
    }

    /// 그 방이 바뀌었다 — 방별 신호와 전역 신호를 함께 올린다.
    private func bumpRevision(_ room: RoomID) {
        roomRevisions[room, default: 0] += 1
        messagesRevision += 1
    }
    /// 설정 화면의 알림 상태(D6).
    @Published private(set) var pushStatus: PushRegistrar.Status = .off
    /// #520: 잠금화면 미리보기 실효값. `.always` 면 화면이 경고 배너를 보인다. 설정 화면은 측정 기록용으로 값을 보인다.
    @Published private(set) var lockScreenPreview: LockScreenPreview = .unknown
    /// 마지막 refresh 의 outbox 재전송 결과(정확 바이트 재시도 관찰용 — 화면·테스트).
    private(set) var lastFlush: [RoomID: [SendOutcome]] = [:]
    /// 수락 대기 초대 — 로비 Welcome 이 있는, 아직 참여하지 않은 방(오래된 순). 가족 기기(D1 B)는 모두, 오너 기기(A)는 자동 참여가
    /// 실패한 것만 여기 남는다(#521). 상태는 `inviteStates`.
    @Published private(set) var pendingInvites: [PendingWelcome] = []
    /// 초대 처리 상태(🔔 알림 시트, #521) — 웹 `inviteState` 와 같은 셋.
    enum InviteState: Equatable {
        /// 아직 시도하지 않았다(가족 기기의 새 초대).
        case new
        /// 「수락」·「다시 시도」가 진행 중.
        case accepting
        /// 받아들이지 못했다(자동이든 손이든) — 시도 횟수와 마지막 사유.
        case failed(tries: Int, reason: String?)
    }
    /// `pendingInvites` 의 방별 상태. 목록과 함께 갱신된다(`refreshInviteStates`).
    @Published private(set) var inviteStates: [RoomID: InviteState] = [:]
    /// 로비 초대로 새 방에 들어왔을 때의 한 줄 안내(화면이 `clearNotice` 로 지운다).
    @Published private(set) var notice: String?
    /// 설정 화면: 릴레이에 있는 이 기기의 미소비 로비 키 수. nil = 아직 모름(로그인 전·로비 없는 릴레이).
    @Published private(set) var lobbyLive: Int?
    /// 다음 바퀴에 로비 보충을 할지 — 로그인·전면 복귀·새 방 참여 뒤 true(4초 폴링마다 status 를 묻지 않는다).
    private var lobbyCheckDue = true
    /// 릴레이가 로비 라우트를 모른다(404) — 이 세션에서는 다시 묻지 않는다.
    private var lobbyUnsupported = false
    /// 로비 Welcome 을 받아들이지 못한 기록(방 → 마지막 실패). 같은 seq 는 세션당 `adoptTries` 번까지만 자동으로 다시 시도한다
    /// (상태를 바꿔도 join 하지 못한 경우 — 로비 키로 만든 Welcome 이 아니거나 아직 열리지 않음). 손으로 「다시 시도」하면 횟수가 되돌아간다.
    struct AdoptFailure: Equatable {
        var seq: Int64
        var tries: Int
        var reason: String?
    }
    /// 같은 Welcome 의 세션당 자동 시도 상한(웹 `ADOPT_TRIES`, #517): 한 번 더 시도하고 그 뒤에는 🔔·카드에 남긴다.
    static let adoptTries = 2
    private var adoptFailed: [RoomID: AdoptFailure] = [:]
    /// 「수락」·「다시 시도」가 진행 중인 방(상태 줄 「수락하는 중…」).
    private var accepting: Set<RoomID> = []
    /// 마지막 `lobbyWelcomes` 응답 가운데 아직 참여하지 않은 Welcome(무시한 것 포함) — 보충이 그 key package 의 비밀을 지우지 않게(#518).
    private var unadoptedWelcomes: [PendingWelcome] = []
    /// 「무시」한 초대 — 이 세션에서만. Welcome 은 릴레이에 남으므로 다음 실행에 다시 보인다.
    private var dismissedInvites: Set<RoomID> = []
    /// 진단 기록(#535 iOS 판, 웹 `app.logs` 와 동일한 자리): 로비 Welcome 발견·수락·실패, 동기화 거부·정지, 보충 결과, 연결 오류를
    /// 최근 `diagnosticsKeep` 줄만 메모리에 둔다. 비밀값(키·토큰·본문)은 적지 않는다 — 🔔 시트의 「진단 기록 복사」가 기기·방·초대
    /// 상태 요약과 함께 클립보드로 내보낸다(`diagnosticsReport`). Xcode 없이 수락 실패 사유를 보고하기 위한 것.
    static let diagnosticsKeep = 200
    private(set) var diagnostics: [String] = []

    // #574 새 기기 셀프서비스
    /// 마지막 `GET /v2/me`(내 subject 의 체인 기록·정책 revision). nil = 아직 안 물었거나 접근 인증이 꺼진 릴레이(404).
    @Published private(set) var me: MeResponse?
    /// #616: 「빠진 방 다시 찾기」 토글이 바뀔 때 올린다(값은 `siblingRescanEnabled` 가 저장소에서 읽는다).
    @Published private(set) var siblingRescanRevision = 0
    /// 등록 대기 화면의 모드(후보 게시 결과)와 게시 만료 시각.
    struct EnrollmentStatus: Equatable {
        var mode: SelfService.EnrollMode = .operatorFlow
        var expiresAt: Date?
    }
    @Published private(set) var enrollment = EnrollmentStatus()
    /// 우편함의 내 actor 후보(이 기기가 서명할 수 있을 때만, 무시한 것 제외) — 🔔 「새 기기 승인」 칸.
    @Published private(set) var candidates: [DeviceCandidate] = []
    /// 형제 기기 초대의 포기·실패 알림(🔔) — 같은 key 는 한 번만.
    struct SiblingNote: Equatable, Identifiable {
        var id: String
        var text: String
    }
    @Published private(set) var siblingNotes: [SiblingNote] = []
    /// #690 계약 v2: 말풍선 링크·카드 대상을 정하는 사이트 목록(`GET /v2/preview/sites`). 로그인할 때마다(세션당 한 번) 묻고 메모리에만 둔다.
    /// 받기 전·실패·404(옛 릴레이·`-link-preview` 꺼짐)·디코드 실패는 내장 폴백(v1: x 링크 + x status 미리보기). 바뀌면 보이는 말풍선이 다시 그린다.
    @Published private(set) var previewSites: PreviewSites = .fallback
    /// 지금 세션의 사이트 목록 요청(새 로그인·서버 전환이 취소한다; 테스트가 기다린다).
    private(set) var previewSitesLoad: Task<Void, Never>?
    /// 다음 바퀴에 `GET /v2/me` 를 묻는다(로그인·전면 복귀·승인·역할 변경 뒤).
    private var meDue = true
    private var meRoundsSince = 0
    /// 릴레이가 셀프서비스 라우트를 모른다(404) — 이 세션에서는 다시 묻지 않는다(로비·타이핑과 같은 규칙).
    private var selfServiceUnsupported = false
    /// #715 room-order v1: 이 세션(로그인 한 번)의 방 순서 동기화 판정(Core `RoomOrderSync` — 마지막 revision·404·간격·보내지 못한 변경).
    private(set) var roomOrderSync = RoomOrderSync()
    /// #715: 다음 기회(준비된 바퀴·목록 표시·당겨서 새로고침)에 `GET /v2/me/room-order` 를 묻는다 — 로그인·전면 복귀·목록 새로고침·실패 뒤 true.
    /// 실제 간격(≥60초)은 `roomOrderSync.canFetch` 가 정한다.
    private var roomOrderDue = true
    /// #715: 마지막 방 순서 왕복(동기화 `serial` 밖, 최선 노력 — 화면을 막지 않는다). 테스트는 `roomOrderSettled()` 로 기다린다.
    private(set) var roomOrderTask: Task<Void, Never>?
    /// #715: 세션 번호 — 로그인·로그아웃·서버 전환마다 오른다. 늦게 끝난 지난 세션의 왕복은 새 판정기를 건드리지 않는다.
    private var roomOrderSession = 0
    /// #1077 nickname v1: 릴레이의 사람 닉네임 표(actor → 닉네임) — 마지막으로 받은 값. 시작할 때 App Group 캐시에서 읽고, GET(≥60초 간격)·
    /// 내 PUT 응답으로 바뀐다. 화면은 `personNames` 로 쓴다(사람에게만 — 에이전트·알림 봇은 고정 이름).
    @Published private(set) var nicknames: [String: String] = [:]
    /// #1077 v1.1: 봇 주인 표(봇 actor → 주인 actor, 릴레이 GET 의 `owners`) — 이 표에 있는 봇만 주인이 정한 닉네임을 쓴다(`personNames.bot`).
    /// 시작할 때 App Group 캐시에서 읽고 GET 마다 통째로 바꾼다(`owners` 없는 v1 릴레이 → 빈 표 = 봇은 모두 고정 이름). 설정 「내 에이전트」도 이 표.
    @Published private(set) var nicknameOwners: [String: String] = [:]
    /// #1077: 이 릴레이는 닉네임을 모른다(404) — 설정 「이름」이 「바꾸기」 대신 안내를 보인다. 로그인·서버 전환마다 다시 묻는다.
    @Published private(set) var nicknamesUnsupported = false
    /// #1077: 이 세션(로그인 한 번)의 닉네임 동기화 판정(Core `NicknameSync` — 404·60초 간격).
    private(set) var nicknameSync = NicknameSync()
    /// #1077: 세션 번호 — 로그인·로그아웃·서버 전환마다 오른다. 늦게 끝난 지난 세션의 왕복은 표를 건드리지 않는다.
    private var nicknameSession = 0
    /// #1077: 닉네임 왕복(GET·PUT) 줄의 꼬리 — 한 줄로 세워 늦게 끝난 GET 이 방금 저장한 내 닉네임을 덮지 않게(웹 `createNicknameSync` 의 chain).
    /// 동기화 `serial` 과는 따로다(화면을 막지 않는다). 테스트는 `nicknamesSettled()` 로 기다린다.
    private var nicknameTail: Task<Void, Never>?
    /// 후보를 다시 올릴 시각(만료 5분 전). nil = 지금.
    private var nextCandidatePostAt: Date?
    /// 마지막 후보 목록의 `policy_revision` — 승인 서명의 base_revision.
    private var candidateRevision: Int64?
    /// 「무시」한 후보 — 이 세션에서만(우편함에는 TTL 까지 남는다).
    private var dismissedCandidates: Set<DeviceID> = []

    /// #584 서버를 고르거나 바꾸면 새 스코프로 다시 조립한다(`rebind`).
    private var deps: Dependencies
    private(set) var engine: MlsEngine?
    private var identitySeed: Data?
    private var transport: RelayTransport?
    /// #755 3단계: 바퀴 사이 `/v2/watch` 대기(모드·재확인 상태를 들고 있다).
    private let watchWaiter = WatchWaiter()
    /// 지금 진행 중인 바퀴 사이 대기 — 백그라운드로 가면 끊는다(정지된 동안 죽은 연결을 복귀 뒤까지 기다리지 않게).
    private var watchTask: Task<[RoomID], Error>?
    /// `/v2/watch` 가 바뀌었다고 알렸지만 아직 GET 하지 않은 방. 읽음·알림·typing 변화는 행이 없어 `last_seq` 로는 모른다 —
    /// 이 방은 「받을 것 없음」이어도 GET 을 건너뛰지 않는다(웹 `watch-loop.js` `onChanged` 와 같은 일).
    private var changedRooms: Set<RoomID> = []
    private var syncEngines: [RoomID: RoomSyncEngine] = [:]
    /// 아직 서버 확인(seq)을 못 받은 내 메시지의 평문(clientId → 본문). MLS 는 자기 메시지를 복호화하지 못하므로
    /// 내 메시지는 서버가 seq 를 준 순간 여기서 MessageStore 에 쓴다. 앱이 그 전에 끝나면 평문은 사라지고
    /// (바이트는 outbox 에 남아 같은 바이트로 나간다) 내 화면에만 안 보인다 — 상대는 정상 수신.
    private var unconfirmed: [String: PendingOwn] = [:]

    /// 서버 확인 전 내 메시지(텍스트 또는 첨부 바이트 + 추정 MIME).
    struct PendingOwn {
        let room: RoomID
        let kind: MessageRecord.Kind
        let body: String
        /// 다시 보내기용 원본(v1 첨부 = 기록할 본체와 같다, file-v2 = 원본 파일 바이트).
        let attachment: Data?
        /// 내 기록의 attachment 칸으로 남길 값이 원본과 다를 때 — file-v2 는 설명자(키 포함)만 남긴다(FILE-V2.md §4-2).
        var stored: Data? = nil
    }

    /// 보내는 글의 상태(오너 요청 build 31): 누르는 즉시 목록에 올리고 결과는 말풍선 아래에 표시한다.
    enum OutgoingState: Equatable {
        /// 릴레이 응답 대기.
        case sending
        /// 릴레이에 닿지 않아 outbox 에 보관 — 연결되면 같은 바이트로 자동 재전송(`flushOutbox`).
        case queued
        /// 보내지 못했다(참여 전·거부·첨부 한도 등). 사용자가 「다시 보내기」로 재시도한다.
        case failed(String)
    }

    /// 아직 릴레이가 받아 주지 않은 내 글. `id` 는 음수(실제 seq 와 겹치지 않고, 화면의 표지 id -1/-2 보다 작다).
    struct OutgoingMessage: Equatable, Identifiable {
        let id: Int64
        let room: RoomID
        let kind: MessageRecord.Kind
        let body: String
        let attachment: Data?
        let createdAt: Date
        var clientId: String?
        var state: OutgoingState
        /// #665 재시작 뒤 복원된 file-v2 글: 원본 바이트는 없고 설명자만 있다 — 「다시 보내기」는 설명자를 다시 보낸다(blob 은 그대로).
        var descriptor: Data? = nil
    }
    /// 방별 마지막으로 본 영속 커서 — NSE 가 사이에 처리했는지 감지(전면 복귀 시 화면 갱신).
    private var seenCursors: [RoomID: Int64] = [:]
    private let serial = SerialAsyncQueue()
    /// #599: `serial` 에 줄 선 송신 수. 0 보다 크면 동기화 바퀴가 방과 방 사이·부가 작업 앞에서 양보한다(`yieldToSend`) —
    /// 종전에는 FIFO 라 4초 바퀴(방마다 GET 직렬 + push·me·로비·후보)가 끝나야 글이 나갔다.
    private var sendsWaiting = 0
    /// #643 마지막으로 써 둔 공유 대상(같으면 다시 쓰지 않는다 — `rooms` 는 바퀴마다 다시 읽힌다).
    private var publishedShareTargets: [RoomID]?
    /// #643 맡김 전달이 도는 중(시작·전면 복귀·알림 탭이 겹쳐도 한 번만).
    private var deliveringShares = false
    /// #643 이번 실행에서 지난 실행의 claim 찌꺼기를 치웠다.
    private var shareClaimsSwept = false
    /// #599: 마지막 바퀴가 송신에 양보해 남은 방·부가 작업을 건너뛰었다 — 전면 폴링이 기다리지 않고 곧바로 다음 바퀴를 돈다.
    private(set) var syncPreempted = false
    /// #701: 앱이 백그라운드에 있다(scenePhase `.background` → `.active` 사이). 새 동기화 바퀴·outbox 재전송·화면의 타임라인 DB 읽기를
    /// 하지 않는다 — App Group 의 messages.db 를 읽는 중에 정지되면 RunningBoard 가 `0xdead10cc` 로 앱을 죽인다(TestFlight 7건).
    private(set) var suspended = false
    /// #1143 A: 배경 · 전면 전환 횟수 — 알림 버튼 일 동안 사용자가 앱을 열었으면(전면) 끝난 뒤 다시 멈추지 않는다.
    private var suspendGeneration = 0
    /// #701: 방마다 마지막으로 읽은 타임라인. 백그라운드 동안 화면이 다시 그려지면 DB 대신 이것을 준다.
    private var timelineSnapshots: [RoomID: [TimelineItem]] = [:]
    private(set) var push: PushRegistrar
    /// #584 이 기기 표시 설정(읽음 위치·방 순서) — 서버 스코프별. 화면은 `environmentObject` 로 받는다(RootView).
    private(set) var localPrefs: LocalPrefs

    init(dependencies: Dependencies) {
        self.deps = dependencies
        self.push = PushRegistrar(dependencies.push)
        self.localPrefs = LocalPrefs(defaults: dependencies.localDefaults)
        self.startup = StartupTiming(origin: dependencies.uptime())
        // #1077: 지난번 받은 닉네임 표로 먼저 그린다(오프라인 시작) — 다음 GET 이 바꾼다. v1.1 봇 주인 표도 같은 캐시에서.
        self.nicknames = SharedStorage.readNicknames(dependencies.nicknameCache)
        self.nicknameOwners = SharedStorage.readNicknameOwners(dependencies.nicknameCache)
    }

    // MARK: - 수명주기

    func bootstrap() async {
        guard phase == .starting else { return }
        // #836 구간 `launch`: 모델을 만든 뒤 여기까지(첫 장면·잠금화면 미리보기 설정 읽기).
        startup.mark("launch", at: deps.uptime())
        if let failure = deps.startupFailure { phase = .fatal(failure); return }
        guard deps.expectedDecryptFormat() == Framing.decryptFormat else {
            phase = .fatal(Strings.decryptFormatMismatch); return
        }
        // #584: 서버가 없으면(App Store 빌드 첫 실행·「서버 바꾸기」 뒤) 저장소도 스코프도 없다 — 서버 선택 화면.
        guard deps.server != nil else { phase = .needsServer; return }
        // 기기 ID 를 만들기 전에 actor 가 정해져 있어야 한다(기존 설치는 저장된 ID 에서 actor 를 읽으므로 이 화면을 보지 않는다).
        guard deps.actorStore.actor != nil else { phase = .needsActor; return }
        do {
            let id = deps.identityProvider()
            // identity 슬롯: 있으면 복원, 없으면 새 신원을 만들어 즉시 저장(서명키가 흔들리지 않게).
            let (engine, seed): (MlsEngine, Data) = try deps.stateStore.withExclusive(room: Strings.identityRoom, timeout: 2) { tx in
                if let bytes = try tx.load() {
                    return (try deps.engineFactory.importState(identity: id, bytes: bytes), bytes)
                }
                let fresh = try deps.engineFactory.create(identity: id)
                let bytes = try fresh.exportState()
                try tx.save(bytes)
                return (fresh, bytes)
            }
            self.engine = engine
            identitySeed = seed
            deviceId = id
            fingerprint = try engine.fingerprint()
            registration = try EnrollmentRequest(engine: engine, subject: "")
            startup.mark("identity", at: deps.uptime())   // #836: 신원 슬롯 열기·지문
            rooms = try deps.messageStore.rooms()
            // #665: 지난 실행이 보내지 못한 내 글을 지금 바로 말풍선으로 — 릴레이에 닿기 전(오프라인·로그인 전)에도 보인다.
            for record in rooms { try restoreOwnPending(record.room) }
            // 지난 실행의 세션(Keychain)으로 이어 간다 — 만료됐으면 첫 동기화의 401 이 로그인 화면으로 보낸다.
            if credential == nil, let saved = deps.credentials.load() { login(saved) }
            startup.mark("rooms", at: deps.uptime())   // #836: 저장된 방·보내지 못한 글·저장된 세션
            if credential == nil {
                phase = .needsLogin
            } else if rooms.isEmpty {
                // 새 기기(저장된 방 없음): 종전처럼 첫 바퀴(등록 확인)까지 오프닝.
                phase = .checking
            } else {
                openStoredFirst()
            }
        } catch {
            phase = .fatal("\(error)")
        }
    }

    /// 첫 실행의 사용자 이름 선택. 형식이 틀리면 false(화면이 안내), 맞으면 저장 후 시작을 이어 간다. 한 설치에서 한 번뿐이다.
    @discardableResult
    func chooseActor(_ raw: String) async -> Bool {
        guard phase == .needsActor else { return false }
        let actor = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard ActorName.isValid(actor) else { lastError = Strings.actorInvalid; return false }
        deps.actorStore.save(actor)
        lastError = nil
        phase = .starting
        await bootstrap()
        return true
    }

    // MARK: - 서버 선택·전환 (#584 PR 2)

    /// 서버 선택 화면의 「서버 찾기」: 입력(도메인·주소·`hande://server?url=…`)을 탐색해 `serverCandidate` 에 둔다. 실패는 `lastError`.
    func discoverServer(_ raw: String) async {
        guard phase == .needsServer, !discovering else { return }
        discovering = true
        defer { discovering = false }
        lastError = nil
        serverCandidate = nil
        let input = ServerDiscovery.serverLink(raw) ?? raw
        switch await deps.discoverServer(input) {
        case .success(let info): serverCandidate = info
        case .failure(let failure): lastError = Strings.serverDiscoveryFailure(failure)
        }
    }

    /// 「이 서버로 계속」: 선택을 App Group 에 적고(`ServerStore`) 의존성을 그 서버 스코프로 다시 조립한 뒤 시작을 이어 간다
    /// (새 스코프는 비어 있으므로 `.needsActor` → 로그인 → 등록). 같은 서버를 다시 고르면 그 스코프의 데이터가 그대로 돌아온다.
    func selectServer(_ info: ServerInfo) async {
        guard phase == .needsServer else { return }
        let selection = ServerSelection(info: info, at: deps.clock())
        deps.serverStore.save(selection)
        rebind(selection)
        serverCandidate = nil
        lastError = nil
        phase = .starting
        await bootstrap()
    }

    /// 「서버 바꾸기」(설정) · 「다른 서버 선택」(로그인·이름 화면): 로그아웃(푸시 DELETE 최선, 이 스코프의 자격증명 삭제)하고 이 서버의
    /// 로컬 데이터는 그 스코프에 그대로 둔 채 선택을 비우고(`ServerStore.clear` — 다음 실행에 빌드 기본값으로 되돌아가지 않게)
    /// 의존성을 서버 없는 상태로 다시 조립해 서버 선택 화면으로 돌아간다. 동기화와 겹치지 않게 `serial` 안에서.
    func changeServer() async {
        switch phase { case .starting, .fatal, .needsServer: return; default: break }
        let device = deviceId
        let previous = transport
        try? await serial.run {
            await self.push.unregister(device: device, transport: previous)
            self.credential = nil      // didSet → 이 스코프의 Keychain 항목 삭제
            self.transport = nil
            self.resetRuntime(.changeServer)
            self.deps.shareSuggestions.deleteAll()   // #666: 옛 서버의 방 추천은 전부 내린다
            self.publishedShareTargets = nil
            self.deps.serverStore.clear()
            self.rebind(nil)
            self.pushStatus = .off
            self.deviceId = ""; self.fingerprint = ""
            self.lastError = nil; self.serverCandidate = nil
            self.phase = .needsServer
        }
    }

    /// 의존성을 새 서버(또는 없음)로 바꾼다 — live 는 번들·App Group 에서 다시 조립(`reopen`), 테스트는 그 자리에서 `server` 만.
    /// 푸시 등록기·표시 설정도 새 스코프로.
    private func rebind(_ selection: ServerSelection?) {
        if let reopen = deps.reopen {
            deps = reopen(selection)
        } else {
            deps.server = selection
            deps.relayURL = selection?.baseURL
        }
        push = PushRegistrar(deps.push)
        localPrefs = LocalPrefs(defaults: deps.localDefaults)
        // #1077: 닉네임은 릴레이마다 다르다 — 새 스코프의 캐시로(서버가 없으면 빈 표).
        publish(\.nicknames, SharedStorage.readNicknames(deps.nicknameCache))
        publish(\.nicknameOwners, SharedStorage.readNicknameOwners(deps.nicknameCache))
        // #643: 새 스코프의 defaults 에 다시 쓴다(스코프마다 따로).
        publishedShareTargets = nil
        publishShareTargets()
    }

    // MARK: - 메모리 상태 비우기 (#1047 B-3)

    /// 메모리 상태를 비우는 경로. 경로마다 무엇을 비우는지는 `resetRuntime(_:)` 한 곳에 적는다 — 손으로 쓴 목록 6곳이 서로 어긋나
    /// 「이 기기 지우기」 뒤에도 보내던 말풍선이 남았다(A-2 #1052). 메모리 상태를 새로 더하면 `resetRuntime` 에 어느 경로가 비우는지 함께 적는다.
    /// 자격증명 · 전송 · `phase` · `lastError` · 기기 ID · 푸시 상태처럼 경로마다 **새 값을 정하는** 것과 저장소 · 릴레이에 하는 일은 각 경로에 남는다.
    enum RuntimeReset {
        /// `login` — 새 자격증명으로 세션을 연다(세션이 없을 때만 — 시작 · 로그인 화면). 지난 세션의 판정을 버린다.
        case login
        /// `logout` — 자격증명만 지운다. 기기 · 방 · 보내던 글은 남는다.
        case logout
        /// `expireSession` — 동기화가 401 을 받았다.
        case expire
        /// 「이 기기 지우기」 · 「이름 다시 입력」(`discardDeviceLocked`) — 메모리 상태 전부. 저장소는 각 경로가 지운다.
        case wipe
        /// 「서버 바꾸기」(`changeServer`) — `wipe` 와 같은 범위에 서버마다 다른 라우트 판정(`…Unsupported`)까지.
        case changeServer
    }

    /// 메모리 상태를 비우는 유일한 목록(#1047 B-3). 묶음마다 비우는 경로를 적는다 — 경로마다 다르게 둔 곳은 그 줄에 이유가 있다.
    private func resetRuntime(_ reset: RuntimeReset) {
        func on(_ paths: RuntimeReset...) -> Bool { paths.contains(reset) }

        // 동기화 엔진 — 전송이 바뀌면 다시 만든다(커서 · 정지 사유는 저장소에 있다). 모든 경로.
        syncEngines = [:]
        // 이 세션에 릴레이가 알려 준 방 상태(입력중 · 같은 사람의 읽음 위치 · 알림 설정 · 에이전트 작업 상태 ·
        // #813·#942 「릴레이와 어긋남」). 세션이 끝나는 경로. 어긋남은 #942(#1005)가 `expireSession` 에만 넣어 로그아웃 뒤에도
        // 남았다 — #1047 B-3 후속에서 같은 묶음으로 맞췄다(다음 로그인의 첫 동기화가 엔진 값으로 다시 판정한다).
        // `login` 은 비우지 않는다 — 세션이 없을 때만 불린다(시작의 `bootstrap` · 로그인 화면). 로그인 화면으로 오는 길이 이미 비웠다.
        if on(.logout, .expire, .wipe, .changeServer) {
            typing = [:]; relayReadSeq = [:]; relayMuted = [:]; relayDiverged = [:]
            changedRooms = []
            agentStatuses = [:]; statusBoards = [:]
            unjoinedLeftovers = []   // #1180: 다음 로그인의 첫 방 목록이 다시 판정한다
        }
        // 이 세션에서 보낸 것과 세션 판정 — 같은 값을 다시 보내지 않기 · 로비 Welcome 자동 시도 횟수 · 등록 대기 모드 · 후보 게시 시각 ·
        // 셀프서비스 404 · `/v2/me` 다시 묻기. 새 세션을 여는 경로(`logout`·`expire` 뒤에는 `login` 이 버린다).
        if on(.login, .wipe, .changeServer) {
            typingSentAt = [:]; readSentSeq = [:]; adoptFailed = [:]
            enrollment = EnrollmentStatus(); nextCandidatePostAt = nil; selfServiceUnsupported = false; meDue = true
        }
        if on(.login) { meRoundsSince = 0 }
        // 새 기기 후보 · 방 순서(#715) · 닉네임(#1077) 판정. `expire` 는 남긴다 — 다음 `login` 이 버린다.
        if on(.login, .logout, .wipe, .changeServer) {
            candidates = []; candidateRevision = nil
            resetRoomOrderSync()
            resetNicknameSync()
        }
        // 마지막 `/v2/me`. `login` 은 `meDue` 로 다시 묻고, `expire` 는 남긴다(같은 사람 — 다음 로그인 뒤 첫 바퀴가 바꾼다).
        if on(.logout, .wipe, .changeServer) { me = nil }
        // 로비 보충 시점과 라우트 판정(옛 릴레이 404 — 로비 · 타이핑 · 읽음). 새 세션 · 새 서버.
        // `wipe` 는 남긴다 — 같은 서버이고, 지운 뒤에는 로그인 전까지 전송이 없으며 다음 `login` 이 버린다.
        if on(.login, .changeServer) {
            lobbyCheckDue = true; lobbyUnsupported = false
            typingUnsupported = false; readUnsupported = false
        }
        guard on(.wipe, .changeServer) else { return }
        // 이 기기 · 서버의 나머지 메모리 전부: 확인 대기 · 커서 · 재전송 결과 · 보내던 말풍선 · 초대 · 진단 · 후보 무시 · 형제 알림 ·
        // 신원 · 방 목록 · 사이트 목록.
        unconfirmed = [:]; seenCursors = [:]; lastFlush = [:]
        // #1047 A-2: 보내던 말풍선 — 남기면 다음 첫 동기화의 `resendUnsent` 가 지우기 전 평문을 새로 암호화해 보낸다.
        outgoing = [:]
        turnCounts = [:]
        pendingInvites = []; inviteStates = [:]; notice = nil; lobbyLive = nil
        accepting = []; unadoptedWelcomes = []; dismissedInvites = []; diagnostics = []
        dismissedCandidates = []; siblingNotes = []
        engine = nil; identitySeed = nil; registration = nil; rooms = []
        previewSitesLoad?.cancel(); previewSitesLoad = nil
        if previewSites != .fallback { previewSites = .fallback }   // #690: 다른 서버의 사이트 목록을 들고 가지 않는다
    }

    func login(_ credential: RelayCredential) {
        guard let transport = deps.makeTransport(credential) else {
            lastError = Strings.relayNotConfigured; return
        }
        self.credential = credential
        self.transport = transport
        // 새 전송으로 동기화 엔진을 다시 만들고 지난 세션의 판정을 버린다 — 방 순서(#715, 업데이트 뒤 첫 실행의 시드도 여기서) ·
        // 닉네임(#1077, 404 기억도 버린다)은 첫 준비된 바퀴가 바로 묻는다. 등록 subject 도 새 자격증명으로 다시 읽는다(아래).
        resetRuntime(.login)
        loadPreviewSites(transport)
        refreshRegistrationSubject()
        push.loggedIn()
        lastError = nil
        if phase == .needsLogin { phase = .checking }
    }

    /// 등록 JSON 의 `subject` = 자격증명 JWT 의 `sub`(DEVICES-V4 §필드 필수, relay-app `enroll-info` 와 같은 규칙).
    /// 서비스 토큰처럼 `sub` 가 없으면 비워 두고 운영자가 채운다. 릴레이는 등록 subject ≠ 실제 `sub` 면 403 으로 거부하므로
    /// 여기서 읽은 값이 권한을 만들지는 않는다.
    private func refreshRegistrationSubject() {
        guard let engine else { return }
        let subject = credential?.accessSubject ?? ""
        guard registration?.subject != subject, let updated = try? EnrollmentRequest(engine: engine, subject: subject) else { return }
        registration = updated
    }

    /// 자격증명만 지운다. 푸시 등록은 릴레이에서 지운다(DELETE, 최선) — 다음 로그인의 등록과 섞이지 않게 같은 `serial` 에 줄 세운다.
    @discardableResult
    func logout() -> Task<Void, Never> {
        let device = deviceId
        let previous = transport
        credential = nil
        transport = nil
        resetRuntime(.logout)
        phase = .needsLogin
        pushStatus = .off
        return Task {
            try? await self.serial.run { await self.push.unregister(device: device, transport: previous) }
            self.pushStatus = self.push.status
        }
    }

    func halt(reason: String, room: RoomID? = nil) {
        if let room { try? deps.messageStore.setHalted(room: room, reason: reason) }
        // 닫힌 방은 그 방만 「닫힘」 — 앱 전체를 멈춤으로 바꾸지 않는다(#993).
        if Self.blocksDevice(reason: reason) { phase = .halted(reason) }
    }

    /// "이 기기 지우기"(§9-5): 로그아웃과 달리 **MLS 상태(서명키 포함)·대화 기록·기기 ID 를 모두 지우고 새 기기가 된다.**
    /// 순서(모두 `serial` 안, 동기화와 겹치지 않게): ① 푸시 등록 해제(DELETE 최선) → ② 사용자 이름(actor)을 명시 저장(기기 ID 에서
    /// 파생하던 설치도 이름을 잃지 않게) → ③ 세션·메모리 상태 폐기 → ④ 저장소 삭제(`wipe.storage`: MLS 상태 전부 + DB 행)
    /// → ⑤ 기기 ID 삭제(`wipe.identity`) → ⑥ `bootstrap` 다시(새 ID·새 서명키·새 지문 → `needsLogin`).
    /// 릴레이 쪽(정책 체인의 옛 기기·방 멤버십)은 지우지 않는다 — 운영자가 `-revoke` 하고 새 기기를 등록한다. 봉인 키(Keychain)는
    /// 유지한다: 이 프로세스의 저장소 인스턴스가 키를 들고 있어 바꾸면 NSE 와 어긋난다(키는 파일 보호용이지 대화 비밀이 아니다).
    func wipeDevice() async throws {
        switch phase { case .starting, .fatal: return; default: break }
        let device = deviceId
        let previous = transport
        try await serial.run {
            try await self.discardDeviceLocked(device: device, previous: previous, keepActor: true)
            self.phase = .starting
            await self.bootstrap()
        }
    }

    /// 「이 기기 지우기」·「이름 다시 입력」(#1031 B) 공통 ①~⑤ — `serial` 안에서만 부른다. `keepActor` 면 이름을 명시 저장하고(②),
    /// 아니면 기기 ID 를 지운 **뒤에** 이름도 지운다(저장소 삭제가 실패하면 이름은 그대로 — 기기 ID 에서 다시 읽힌다).
    private func discardDeviceLocked(device: DeviceID, previous: RelayTransport?, keepActor: Bool) async throws {
        // #389: 옛 서명키로 만든 로비 키를 먼저 거둔다 — 남겨 두면 초대한 쪽은 "초대됨"인데 새 신원은 그 Welcome 을 열 수 없다(TTL 30일).
        // 최선 노력: 오프라인·세션 만료·로비 없는 릴레이(404)여도 리셋은 계속한다(남은 키는 TTL 로 사라진다).
        if let previous, !device.isEmpty { _ = try? await previous.deleteLobbyKeyPackages(device: device) }
        await push.unregister(device: device, transport: previous)
        pushStatus = push.status
        if keepActor, let actor = deps.actorStore.actor { deps.actorStore.save(actor) }
        credential = nil
        transport = nil
        // #574: 옛 기기 ID 의 초대 대기열·후보·체인 보기도 버린다(새 ID 는 새 대기열).
        deps.siblingQueue.save(SiblingInviteQueue(), device: device)
        deps.siblingRescan.save(SiblingRescan.State(), device: device)
        resetRuntime(.wipe)
        try deps.wipe.storage()
        localPrefs.clearDrafts()
        AttachmentSizeMemory.shared.clear()   // #647: 잰 사진 크기(blob·방 키)도 대화 기록과 함께
        deps.wipe.identity()
        if !keepActor { deps.actorStore.clear() }
        deviceId = ""; fingerprint = ""
        lastError = nil
    }

    // MARK: - 등록 전 「이름 다시 입력」(#1031 B, 웹 #1021·#1023)

    enum RechooseError: Error, Equatable {
        /// 이 기기가 체인에 있거나(활성·폐기) 확인할 수 없다(`/v2/me` 실패·옛 릴레이·409·로그인 없음) — 아무것도 지우지 않았다.
        case unavailable
    }

    /// 등록 대기 화면에 「이름 다시 입력」을 보일까 — 체인에 오른 적 없다고 확인된 기기만(`SelfService.canRechooseActor`).
    var canRechooseActor: Bool {
        phase == .needsEnrollment && SelfService.canRechooseActor(me, device: deviceId, mode: enrollment.mode)
    }

    /// 등록 전 기기의 이름(actor) 다시 고르기. 「이 기기 지우기」는 이름을 남기므로(②, 웹과 같은 설계) 이름을 잘못 넣으면 앱을 지웠다 다시
    /// 설치해야 했다. 누르는 순간 `/v2/me` 를 새로 받아 다시 판정하고(그 사이 승인됐을 수 있다), 받지 못하거나 체인에 기록이 있으면 하지 않는다
    /// (`RechooseError.unavailable`). 하면 「이 기기 지우기」의 ①~⑤ 에 더해 이름까지 지우고 이름 화면(`.needsActor`)으로 간다.
    /// 로그인은 남긴다 — 같은 사람·같은 계정이고(웹도 로그인 쿠키는 그대로), 이름을 고르면 저장된 세션으로 바로 등록 화면이 된다.
    /// 릴레이에는 아무것도 보내지 않는다(로비 키 거둠·푸시 해제는 「이 기기 지우기」와 같은 최선 노력) — 우편함의 옛 후보는 TTL(10분)로 사라진다.
    /// 체인에 오른 기기의 「이 기기 지우기」(같은 이름, 새 ID — #290 ID 재사용 금지)는 바꾸지 않는다.
    func rechooseActor() async throws {
        guard phase == .needsEnrollment else { throw RechooseError.unavailable }
        let device = deviceId
        try await serial.run {
            guard self.phase == .needsEnrollment, self.deviceId == device, let transport = self.transport else { throw RechooseError.unavailable }
            let info: MeResponse
            do {
                info = try await transport.me()
            } catch {
                self.record("rechoose: /v2/me failed (\(Self.brief(error))) — not done")
                throw RechooseError.unavailable
            }
            if info != self.me { self.me = info }
            guard SelfService.canRechooseActor(info, device: device, mode: self.enrollment.mode) else {
                self.record("rechoose: this device is on the chain or the relay cannot tell — not done")
                throw RechooseError.unavailable
            }
            let session = self.credential
            do {
                // ③ 이 세션 자격증명을 지운다(didSet → Keychain 삭제) — 같은 사람이므로 성공·실패와 무관하게 저장소에는 되돌린다.
                // 이름을 고르면 `bootstrap` 이 저장된 세션을 읽어 로그인한다(앱을 다시 연 것과 같은 길).
                defer { if let session { try? self.deps.credentials.save(session) } }
                try await self.discardDeviceLocked(device: device, previous: transport, keepActor: false)
            }
            self.phase = .starting
            await self.bootstrap()
        }
    }

    // MARK: - ⛔ 정지 해제 (§9-4 "정지 이유" + 다음 행동)

    enum RejoinOutcome: Equatable {
        /// 상태를 지우고 키 패키지까지 올렸다 — 재초대를 기다린다.
        case prepared
        /// 상태는 지웠지만 참여 요청(키 패키지 게시)은 실패했다(연결 없음·세션 만료) — `+ 참여 요청` 으로 다시 올릴 수 있다.
        case preparedWithoutPublish(String)
    }

    enum RejoinError: Error, Equatable {
        /// 이 저장소는 방 상태 삭제를 지원하지 않는다(`RoomStateRemoving` 미채택).
        case unsupported
        case notHalted
    }

    /// 정지된 방 목록(화면용). `rooms` 와 같은 순서.
    var haltedRooms: [RoomRecord] { rooms.filter { $0.haltedReason != nil } }

    /// 정지 해제 = 이 기기의 **방 상태를 버리고** 재초대를 기다린다(relay-app·봇과 같은 길: RELAY-APP.md §정지). 거부된 commit 을
    /// 받아들이는 경로는 없다. 순서(모두 `serial` 안):
    ///   ① 방 동기화 객체 폐기 → ② MLS 방 상태 삭제(방 flock 안, `RoomStateRemoving`) → ③ 커서 0·epoch/revision 0·정지 사유 nil
    ///   → ④ 그 방의 pending outbox 는 reconciled(옛 epoch 바이트는 영영 못 들어간다) → ⑤ 가능하면 키 패키지 게시(= 참여 요청).
    /// 메시지 행(`messages`)은 지우지 않는다 — 지난 대화는 화면에 남고, 재참여 뒤 새 seq 만 이어진다.
    func prepareRejoin(room: RoomID) async throws -> RejoinOutcome {
        guard room != Strings.identityRoom, room != LobbyKeyring.slot else { throw RejoinError.unsupported }
        guard let remover = deps.stateStore as? RoomStateRemoving else { throw RejoinError.unsupported }
        guard (try deps.messageStore.rooms().first { $0.room == room })?.haltedReason != nil else { throw RejoinError.notHalted }
        return try await serial.run {
            self.syncEngines[room] = nil
            self.relayDiverged[room] = nil
            self.seenCursors[room] = nil
            try remover.removeState(room: room, timeout: self.deps.syncConfiguration.lockTimeout)
            for entry in try self.deps.outbox.pending(room: room) {
                try self.deps.outbox.mark(room: room, clientId: entry.clientId, status: .reconciled)
            }
            try self.deps.cursors.setCursor(room: room, seq: 0)
            var record = try self.deps.messageStore.rooms().first { $0.room == room }
                ?? RoomRecord(room: room, epoch: 0, revision: 0, haltedReason: nil, displayOrder: 0)
            record.epoch = 0; record.revision = 0; record.haltedReason = nil
            try self.deps.messageStore.upsertRoom(record)
            try self.deps.messageStore.setHalted(room: room, reason: nil)
            self.rooms = try self.deps.messageStore.rooms()
            if case .halted = self.phase { self.phase = self.haltedReasonFromRooms().map { .halted($0) } ?? .ready }
            do {
                guard self.transport != nil else { throw RelayError.unauthorized }
                try await self.membership(room).publishKeyPackage()
                return .prepared
            } catch {
                return .preparedWithoutPublish("\(error)")
            }
        }
    }

    // MARK: - 「목록에서 지우기」(#389)

    enum ForgetError: Error, Equatable {
        /// 저장소가 방 상태(`RoomStateRemoving`)나 방 기록(`RoomForgetting`) 삭제를 지원하지 않는다.
        case unsupported
        /// 내보내졌거나 닫힌 방, 참여 요청만 했던 방만 지운다 — 다른 정지는 '다시 참여 준비'로 돌아갈 수 있다.
        case notForgettable
    }

    /// 목록에서 지울 수 있는 정지 사유: 이 기기가 그 방에 스스로 돌아갈 길이 없다(내보내짐·닫힘).
    nonisolated static func canForget(reason: String?) -> Bool {
        reason == SyncHaltReason.removedFromRoom || reason == SyncHaltReason.roomClosed
    }

    /// 참여 요청만 했던 방(#1180): 이 기기가 참여한 적이 없고, 마지막 방 목록에 이 기기의 자리도 살아 있는 요청(방별 key package, 7일)도
    /// 없다. 이 기기에만 남은 카드라 지울 수 있다(웹 `isLocalOnlyRoom`, #557). 목록을 받지 못했으면(오프라인 · 옛 릴레이) 비어 있다.
    @Published private(set) var unjoinedLeftovers: Set<RoomID> = []

    /// `relayRooms` = 이 바퀴의 방 목록이 기록을 만들게 한 방. 여기 있는 방은 지워도 다음 바퀴가 다시 만드므로 대상이 아니다.
    /// 참여 여부는 저장된 상태로 본다 — 목록에 없는 방만 묻는다(보통 0~1개).
    private func unjoinedRooms(notIn relayRooms: Set<RoomID>) -> Set<RoomID> {
        Set(rooms.filter { record in
            record.haltedReason == nil && !relayRooms.contains(record.room)
                && (try? membership(record.room).status())?.joined == false
        }.map(\.room))
    }

    /// 앱 전체 정지(`phase = .halted` → 모든 화면 위 「이 기기의 대화가 멈췄어요」 배너)로 올릴 사유인가.
    /// 운영자·오너가 닫은 방(`roomClosed`)은 이 기기의 고장이 아니라 결정이다 — 방 목록의 「닫힘」·방 안 카드·「목록에서 지우기」로만
    /// 보이고, 배너는 띄우지 않는다(#993: 오너가 웹에서 시험 방을 닫자 아이폰 전체에 배너가 떴다). 다른 정지 사유는 그대로 배너.
    nonisolated static func blocksDevice(reason: String?) -> Bool {
        guard let reason else { return false }
        return reason != SyncHaltReason.roomClosed
    }

    /// 대화 목록에 보일 방. 가족 기기(D1 B)가 아직 수락하지 않은 로비 초대 방은 🔔 알림 시트의 「새 대화방 초대」 칸에만 둔다 —
    /// 봇의 commit 이 이 기기를 로스터에 넣는 순간 `GET /v2/rooms` 가 그 방을 돌려주므로(#388 리스크) 기록은 이미 있다.
    /// 닫힌 방(`roomClosed`)도 빼낸다(2026-12-07 오너: 「닫힘」으로 남지 말고 목록에서 안 보이게). 목록에서만 뺀다 — 열려 있는 방 화면
    /// (경로 기반이라 닫히지 않는다)·설정의 「멈춘 방」(`haltedRooms` = 전체 `rooms`)·「목록에서 지우기」는 그대로이고, 저장된 순서는
    /// `RoomOrderSync.localOrder` 가 목록에 없는 ID 를 뒤에 붙여 보존한다. 웹 `listedRoomIds`·Android `RoomListSlot.listed` 와 같은 규칙.
    var listedRooms: [RoomRecord] {
        let invited = Set(pendingInvites.map(\.room))
        return rooms.filter { !invited.contains($0.room) && !Self.hiddenFromList(reason: $0.haltedReason) }
    }

    /// 대화 목록에서 뺄 정지 사유: 운영자·오너가 닫은 방.
    nonisolated static func hiddenFromList(reason: String?) -> Bool {
        reason == SyncHaltReason.roomClosed
    }

    /// 내보내졌거나 닫힌 방, 참여 요청만 했던 방(#1180)을 이 기기에서 잊는다(모두 `serial` 안): 동기화 객체 폐기 → MLS 방 상태 삭제
    /// → pending outbox reconciled → 커서 0 → 방 행·메시지 행 삭제. 릴레이는 건드리지 않는다 — 내보내진 기기는 목록에 `member=false`,
    /// 닫힌 방은 `closed=true` 로 나와 `refreshLocked` 가 다시 만들지 않는다. 다시 초대받으면(새 Welcome) 방은 처음부터 다시 생긴다.
    func forgetRoom(room: RoomID) async throws {
        guard room != Strings.identityRoom, room != LobbyKeyring.slot else { throw ForgetError.notForgettable }
        guard let remover = deps.stateStore as? RoomStateRemoving,
              let forgetting = deps.messageStore as? RoomForgetting else { throw ForgetError.unsupported }
        let reason = try deps.messageStore.rooms().first { $0.room == room }?.haltedReason
        let leftover = reason == nil && unjoinedLeftovers.contains(room)
        guard leftover || Self.canForget(reason: reason) else { throw ForgetError.notForgettable }
        try await serial.run {
            // 확인하는 사이에 초대를 받아 참여했으면(이 앱 · 알림 확장) 지우지 않는다.
            if leftover, try self.membership(room).status().joined { throw ForgetError.notForgettable }
            self.syncEngines[room] = nil
            self.relayDiverged[room] = nil
            self.seenCursors[room] = nil
            self.lastFlush[room] = nil
            self.unconfirmed = self.unconfirmed.filter { $0.value.room != room }
            try remover.removeState(room: room, timeout: self.deps.syncConfiguration.lockTimeout)
            for entry in try self.deps.outbox.pending(room: room) {
                try self.deps.outbox.mark(room: room, clientId: entry.clientId, status: .reconciled)
            }
            try self.deps.cursors.setCursor(room: room, seq: 0)
            try forgetting.forgetRoom(room)
            self.rooms = try self.deps.messageStore.rooms()
            self.unjoinedLeftovers.remove(room)
            if case .halted = self.phase { self.phase = self.haltedReasonFromRooms().map { .halted($0) } ?? .ready }
            self.bumpRevision(room)
        }
    }

    /// 포그라운드 폴링(CONTRACTS §2.2: 4초). 화면의 `.task` 가 소유하고 취소하면 끝난다.
    func runForeground() async {
        while !Task.isCancelled {
            // #701: 백그라운드에서는 바퀴를 돌지 않는다(곧 정지된다). 복귀하면 `foregrounded` 가 먼저 한 바퀴를 돈다.
            if suspended {
                try? await Task.sleep(nanoseconds: 250_000_000)
                continue
            }
            await refresh()
            // #599: 송신에 양보한 바퀴 — 건너뛴 방·부가 작업을 기다리지 않고 다시(송신은 `serial` 에서 이 바퀴보다 먼저 처리된다).
            // 바퀴 도중 백그라운드로 갔으면 대기로 들어가지 않는다(복귀 뒤 `pollInterval` 을 헛되이 기다리지 않게).
            if syncPreempted || suspended { continue }
            await waitForChange()
        }
    }

    /// #755 3단계: 바퀴 사이 대기. 준비된 상태면 `serial` 밖에서 `GET /v2/watch` 로 방 전체를 기다렸다가 바뀌면 곧바로 다음 바퀴
    /// (`WatchWaiter` — 미지원·오류면 지금처럼 `pollInterval`). 백그라운드·준비 전에는 그대로 `pollInterval` 대기. 모드가 바뀌면 진단 기록에 남긴다.
    private func waitForChange() async {
        let interval = deps.syncConfiguration.pollInterval
        // 누군가 입력중으로 보이는 동안은 짧게 기다린다 — typing 만료는 릴레이가 알리지 않는다. 고정 주기로 되돌리지 않는다: 에이전트는
        // 일하는 내내 typing 을 보내므로, 그러면 상태가 가장 자주 바뀌는 동안 즉시 전달이 꺼진다(typing 해제는 `since` 가 놓치지 않는다, #755).
        let someoneTyping = typing.values.contains { !$0.isEmpty }
        let waitMilliseconds = someoneTyping ? WatchWaiter.typingWaitMilliseconds : WatchWaiter.waitMilliseconds
        guard let transport, !suspended, phase == .ready, !deviceId.isEmpty else {
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            return
        }
        let targets: [(room: RoomID, after: Int64)] = rooms.filter { $0.haltedReason == nil }.map { record in
            (room: record.room, after: max((try? deps.cursors.cursor(room: record.room)) ?? 0, 0))
        }
        let before = watchWaiter.watching
        let device = deviceId
        let task = Task { [watchWaiter] in
            try await watchWaiter.wait(transport: transport, device: device, rooms: targets, pollInterval: interval,
                                       waitMilliseconds: waitMilliseconds)
        }
        watchTask = task
        let changed = await withTaskCancellationHandler { (try? await task.value) ?? [] } onCancel: { task.cancel() }
        watchTask = nil
        changedRooms.formUnion(changed)
        if watchWaiter.watching != before {
            record(watchWaiter.watching ? "watch: 즉시 전달(/v2/watch) 사용" : "watch: 고정 주기 폴링(\(Int(interval)) s)")
        }
    }

    /// #1036: 첫 페이지 동시 받기(`RoomSyncEngine.fetchPages`)가 다음 요청을 시작하기 전마다 묻는다 — 줄 선 송신 · 백그라운드 전환.
    /// `yieldToSend` 와 달리 양보 표시(`syncPreempted`)를 세우지 않는다(표시는 아래 방 루프가 양보할 때 세운다).
    private var sendIsWaiting: Bool { suspended || sendsWaiting > 0 }

    /// #599: 줄 선 송신이 있으면 이 바퀴의 남은 일을 건너뛰고 `serial` 을 넘긴다. 진행 중인 요청 하나는 끝까지 간다(취소하지 않음 —
    /// 트랜잭션·커서 저장 순서는 그대로). 건너뛴 일은 송신 직후 `runForeground` 의 다음 바퀴가 한다.
    private func yieldToSend() -> Bool {
        // #701: 백그라운드로 갔다 — 남은 방·부가 작업을 여기서 끊는다(`syncPreempted` 는 세우지 않는다: 곧바로 다음 바퀴를 돌 일이 아니다).
        if suspended { return true }
        guard sendsWaiting > 0 else { return false }
        syncPreempted = true
        return true
    }

    /// #659: 이 바퀴에 그 방의 GET 을 건너뛰어도 되는가 — 보이지 않고, 릴레이가 바뀌었다고 알리지 않았고(`changed`), 받을 이벤트가 없다.
    /// 예외: 이 실행에서 아직 GET 하지 않은 방의 마지막 글이 「새 글」이면 한 번은 GET 한다 — 커서는 NSE 가 맞춰 두었어도, 그 글을 다른
    /// 기기에서 이미 읽었는지(`read_seq`)는 GET 응답에만 실려 온다.
    private func canSkipGet(_ room: RoomID, _ sync: RoomSyncEngine, changed: Set<RoomID>) -> Bool {
        guard room != visibleRoom, !changed.contains(room), sync.relayHasNothingNew() else { return false }
        return sync.joinedChecked || !looksUnread(room)
    }

    private func looksUnread(_ room: RoomID) -> Bool {
        guard let loading = deps.messageStore as? AttachmentLoading else { return false }
        let last = (try? loading.messageHeadsTail(room: room, limit: 1))?.last?.record
        return Unread.isUnread(last: last, myDevice: deviceId, readSeq: max(localPrefs.readSeq[room] ?? 0, relayReadSeq[room] ?? 0))
    }

    // MARK: - 동기화

    /// 한 바퀴: 등록 확인·방 목록(확장 ①) → 방마다 syncAll → 정지 아니면 outbox 재전송(같은 바이트).
    func refresh() async {
        guard !suspended else { return }   // #701
        try? await serial.run { await self.refreshLocked() }
        if !reconnecting, !suspended { await resendUnsent() }
    }

    private func refreshLocked() async {
        syncPreempted = false
        // #701: 백그라운드 전환 전에 줄 선 바퀴 — 차례가 왔을 때 이미 백그라운드면 DB 를 열지 않고 끝낸다.
        guard !suspended else { return }
        guard let transport, engine != nil else { return }
        switch phase { case .starting, .needsActor, .needsLogin, .fatal: return; default: break }
        // #836: 이 바퀴가 잡은 오류(nil = 오류 없이 끝남). 취소된 바퀴(화면 `.task` 취소·백그라운드)는 첫 바퀴로 치지 않는다 — 다음 바퀴가 다시 확인한다.
        var roundIssue: ConnectionIssue?
        // #1036: 앱을 켠 뒤 첫 바퀴만 방별 시간을 잰다(진단 기록 — 숫자 · 방 이름만). 오류 없이 방을 하나 이상 돈 바퀴만 남긴다 —
        // 취소 · 닿지 않음 · 등록 대기로 끝난 바퀴는 다음 바퀴가 다시 잰다.
        var timing: FirstSyncTiming? = firstSyncTimed ? nil : FirstSyncTiming()
        let roundStarted = deps.uptime()
        defer {
            if var measured = timing, roundIssue == nil, !measured.rooms.isEmpty {
                measured.total = deps.uptime() - roundStarted
                noteFirstSyncTiming(measured)
            }
            // #1029 제안 2: `@Published` 는 같은 값을 넣어도 화면에 「바뀌었다」를 알린다 — 방 화면 · 목록이 매 바퀴 통째로 다시 계산된다
            // (빌드 166 실기기: 앱을 켜고 21초에 같은 글을 평균 12번 다시 그림). 그래서 바퀴 경로의 게시는 값이 바뀔 때만 쓴다(`publish`).
            publish(\.settled, true)
            if roundIssue != .cancelled { endFirstRound(roundIssue) }
        }
        // 이 바퀴가 GET 해야 할 「바뀐 방」. GET 을 보내기 전에 꺼내 두므로 바퀴 도중 새로 알려 온 변화는 다음 바퀴 몫으로 남고,
        // 양보·오류로 돌지 못한 방은 되돌려 놓는다.
        var changed = changedRooms
        changedRooms = []
        defer { changedRooms.formUnion(changed) }
        // #659: 이 바퀴의 방 목록이 알려 준 `last_seq`(옛 릴레이·목록 실패 = 없음). 방 루프가 엔진 힌트로 넘긴다.
        var listedLastSeq: [RoomID: Int64] = [:]
        var listedAt = Date()
        // #1180: 이 바퀴의 방 목록이 기록을 만들게 한 방(nil = 목록을 받지 못함).
        var relayRooms: Set<RoomID>?
        do {
            do {
                let listing = try await transport.listRooms(device: deviceId)
                timing?.listing = deps.uptime() - roundStarted
                listedAt = Date()
                startup.mark("listing", at: deps.uptime())   // #836: 첫 화면 전일 때만 남는다(그 뒤는 무시)
                let mine = listing.rooms.filter { !$0.closed && ($0.member || $0.keypackagesOutstanding > 0) }.map(\.room)
                for room in mine { try ensureRoomRecord(room) }
                relayRooms = Set(mine)
                for room in listing.rooms { if let seq = room.lastSeq { listedLastSeq[room.room] = seq } }
                // #1036: 목록이 멤버로 알린 방 — 앱을 켠 뒤 첫 바퀴에도 바뀐 것 없는 방의 GET 을 건너뛸 근거(엔진 `joined` 대신).
                listedMembers = Set(listing.rooms.filter { $0.member && !$0.closed }.map(\.room))
            } catch RelayError.refused(let code, let status) where status == 403 && code == RelayErrorCode.deviceSubjectMismatch.rawValue {
                startup.mark("listing", at: deps.uptime())
                phase = .needsEnrollment
                try await enrollTickLocked(transport)   // #574: 후보 게시(형제 기기가 승인) — 옛 릴레이면 운영자 흐름 그대로
                return
            } catch RelayError.refused(_, let status) where status == 404 {
                // 확장 ① 이 없는 릴레이 — 아는 방만 동기화한다.
            }
            var pending = false
            lastFlush = [:]
            let roomRecords = try deps.messageStore.rooms()
            // #1036: 이 바퀴에 GET 할 방의 첫 페이지를 먼저 동시에 받는다(최대 `syncFetchWidth` 개씩). 방마다 0.3~1 s 인 서버 왕복을
            // 겹치는 것뿐 — 페이지 처리 · 저장 · 보내기는 아래 루프가 종전처럼 방 순서대로 하나씩 한다(`syncAll(firstPage:)`).
            // 건너뛸 방(보이지 않고 받을 것 없음)과 정지한 방은 받지 않는다. 받은 뒤 루프가 다르게 판단하면(그 사이 방을 열었다 등)
            // 받은 페이지를 쓰지 않거나 종전처럼 그 자리에서 GET 한다.
            var prefetched: [RoomID: RoomSyncEngine.FetchedPage] = [:]
            if !yieldToSend() {
                var requests: [(room: RoomID, request: RoomSyncEngine.PageRequest)] = []
                for record in roomRecords {
                    let sync = try syncEngine(record.room)
                    sync.noteRelayLastSeq(listedLastSeq[record.room], at: listedAt, listedMember: listedMembers.contains(record.room))
                    if canSkipGet(record.room, sync, changed: changed) { continue }
                    if let request = try sync.nextPageRequest() { requests.append((record.room, request)) }
                }
                let fetchStarted = deps.uptime()
                // #599: 받는 도중 글이 줄 서면 새 요청을 더 시작하지 않는다 — 진행 중인 것(최대 폭만큼)만 끝내고 아래 루프가 양보한다.
                prefetched = await RoomSyncEngine.fetchPages(requests, device: deviceId, transport: transport, width: Self.syncFetchWidth,
                                                             shouldStop: { [weak self] in await self?.sendIsWaiting ?? true })
                if !requests.isEmpty { timing?.fetchWall = deps.uptime() - fetchStarted }
            }
            for record in roomRecords {
                if yieldToSend() { break }   // #599: 남은 방은 송신 뒤 곧바로 도는 다음 바퀴가
                let roomStarted = deps.uptime()
                var syncStarted = roomStarted, syncEnded = roomStarted
                var roomPasses: [SyncPass] = []
                var roomSkipped = false
                defer {   // #1036: `continue`(등록 대기)로 빠져도 그 방까지 잰다
                    if timing != nil {
                        timing?.add(FirstSyncTiming.Room(
                            name: record.room, skipped: roomSkipped, prep: syncStarted - roomStarted,
                            get: roomPasses.reduce(0) { $0 + $1.getSeconds }, apply: roomPasses.reduce(0) { $0 + $1.applySeconds },
                            after: deps.uptime() - syncEnded, events: roomPasses.reduce(0) { $0 + $1.fetched }, pages: roomPasses.count))
                    }
                }
                let sync = try syncEngine(record.room)
                // #665: 지난 실행이 outbox 에 남긴 내 글을 말풍선으로 먼저 — 동기화 전이라 릴레이에 닿지 않아도(오프라인으로 앱을 열어도) 보인다.
                try restoreOwnPending(record.room)
                // #659: 목록의 last_seq 를 엔진 힌트로(송신 직전 GET 생략 근거). 보이지 않는 방이 "받을 것 없음"이면 이 바퀴의
                // GET 도 건너뛴다 — 보이는 방은 매 바퀴 GET(타이핑·읽음 위치·알림 설정은 GET 응답에 실려 온다).
                sync.noteRelayLastSeq(listedLastSeq[record.room], at: listedAt, listedMember: listedMembers.contains(record.room))
                let passes: [SyncPass]
                syncStarted = deps.uptime()
                if canSkipGet(record.room, sync, changed: changed) {
                    passes = []
                    skippedRoomSyncs += 1
                    roomSkipped = true
                } else {
                    passes = try await sync.syncAll(firstPage: prefetched.removeValue(forKey: record.room))
                    changed.remove(record.room)
                }
                syncEnded = deps.uptime()
                roomPasses = passes
                noteSyncPasses(record.room, passes)
                // #562: 이 방에서 지금 글을 쓰는 다른 기기 — 마지막 페이지 값. 같으면 화면을 다시 그리지 않는다.
                let typingNow = passes.last?.typing ?? []
                if typing[record.room] != typingNow { typing[record.room] = typingNow }
                // #813·#942: 엔진의 어긋남 판정(메모리) — 같으면 화면을 다시 그리지 않는다.
                let divergedNow = sync.relayDiverged
                if relayDiverged[record.room] != divergedNow { relayDiverged[record.room] = divergedNow }
                // status-v1(#560): 이 바퀴의 작업 상태 줄 반영 · 답이 온 보낸이는 지움 · 5분 만료.
                try? updateAgentStatuses(record.room, passes.flatMap(\.statuses))   // 말풍선 판정 실패가 동기화를 멈추지 않게
                // #571 B: 같은 사람의 어느 기기든 본 위치 — 패스 값의 최댓값으로만 오른다(옛 릴레이는 0 → 그대로). 같으면 화면을 다시 그리지 않는다.
                let readNow = passes.map(\.readSeq).max() ?? 0
                if readNow > (relayReadSeq[record.room] ?? 0) { relayReadSeq[record.room] = readNow }
                // 방별 알림(mute.go): 마지막으로 값을 실은 패스. 옛 릴레이(nil)는 그대로, POST /mute 진행 중이면 덮지 않는다.
                if let mutedNow = passes.compactMap(\.muted).last, !muteInFlight.contains(record.room),
                   relayMuted[record.room] != mutedNow {
                    relayMuted[record.room] = mutedNow
                }
                // 커서가 움직였으면(이 프로세스든 NSE 든 새로 처리·기록했다) 화면이 다시 읽는다.
                let cursor = try deps.cursors.cursor(room: record.room)
                if passes.contains(where: { !$0.inserted.isEmpty || !$0.rejected.isEmpty }) || seenCursors[record.room] != cursor {
                    bumpRevision(record.room)
                }
                seenCursors[record.room] = cursor
                if sync.registrationPending != nil { pending = true; continue }
                if sync.haltedReason == nil {
                    let outcomes = try await sync.flushOutbox()
                    lastFlush[record.room] = outcomes
                    for case .sent(let clientId, let seq, _) in outcomes { try recordOwn(room: record.room, clientId: clientId, seq: seq) }
                    for case .reconciled(let clientId) in outcomes { try reopenReconciled(room: record.room, clientId: clientId) }
                }
            }
            startup.mark("sync", at: deps.uptime())   // #836: 방 동기화·보낼 것 내보내기
            try reloadRooms()
            publish(\.unjoinedLeftovers, relayRooms.map { unjoinedRooms(notIn: $0) } ?? [])
            publish(\.reconnecting, false)
            if pending {
                publish(\.phase, .needsEnrollment)
                publish(\.lastError, nil)
                try await enrollTickLocked(transport)
            } else {
                publish(\.phase, haltedReasonFromRooms().map { .halted($0) } ?? .ready)
                // #715: 방 목록을 막 불러왔다 — 방 순서를 물을 때면(로그인·전면 복귀·새로고침 뒤, ≥60초) 따로 묻는다(이 바퀴를 기다리게 하지 않는다).
                syncRoomOrderIfDue()
                // #1077: 방 목록을 불러올 때마다 사람 닉네임 표도(≥60초 간격, 기다리지 않는다 — 웹 `nicknameSync.pull()` 과 같은 자리).
                syncNicknamesIfDue()
                try await refreshExtrasLocked(transport)
                try reloadRooms()
                publish(\.phase, haltedReasonFromRooms().map { .halted($0) } ?? .ready)
            }
        } catch RelayError.unauthorized {
            expireSession()
        } catch {
            noteFailure(error)
            // #654: 첫 확인이 실패했다(취소는 다음 바퀴가 다시 확인) — 등록 화면으로 보내지 않는다.
            let issue = ConnectionIssue.classify(error, taskCancelled: Task.isCancelled)
            roundIssue = issue
            if issue != .cancelled { leaveCheckingUnconfirmed(startupScreen: issue == .unreachable ? "offline" : "error") }
        }
    }

    /// #654: 첫 등록 확인(`.checking`)이 답을 얻지 못했다. 이 기기에 저장된 방이 있으면(지난 실행에서 릴레이가 방 목록을 줬다 = 등록 확인됨)
    /// 방 목록으로 가서 「연결 중」(`reconnecting`)을 보이고, 다음 성공 바퀴가 실제 상태를 정한다(정말 해제됐으면 403 → 등록 화면).
    /// 저장된 방이 없으면(새 기기) 종전처럼 등록 화면. `startupScreen` = 이것이 첫 화면이면 계측 줄의 이름(#836).
    /// #836 부터 저장된 방이 있는 차가운 시작은 `.checking` 을 거치지 않으므로(`openStoredFirst`) 여기는 로그인 직후의 첫 확인이 주로 온다.
    private func leaveCheckingUnconfirmed(startupScreen: String) {
        guard phase == .checking else { return }
        if let stored = try? deps.messageStore.rooms() { rooms = stored }
        if rooms.isEmpty { phase = .needsEnrollment; return }
        startupScreenHint = startupScreen
        phase = haltedReasonFromRooms().map { .halted($0) } ?? .ready
    }

    /// #654: 오프닝 상한(RootView, 8초)이 지났는데 첫 확인이 아직 끝나지 않았다(요청이 늦다). 닿지 않는 것으로 보고 위와 같이 넘어간다 —
    /// 늦게 끝난 바퀴가 그 결과로 상태를 다시 정한다.
    func openingTimedOut() {
        guard phase == .checking else { return }
        reconnecting = true
        leaveCheckingUnconfirmed(startupScreen: "timeout")
    }

    /// #836(#766 B): 저장된 방이 있는 기기의 차가운 시작 — 방 목록 응답(첫 바퀴)을 기다리지 않고 저장된 방 목록·대화를 연다.
    /// 화면은 #654 의 대체 경로(`openingTimedOut`)와 같다: 방 목록 + 「연결 중」(`reconnecting` — 같은 사람의 읽음 위치·타이핑·방 순서
    /// 왕복도 첫 성공 바퀴까지 미룬다), 저장된 ⛔ 정지는 정지 화면. 첫 바퀴는 종전 순서 그대로 `runForeground` 가 곧바로 뒤에서 돌고,
    /// 그 결과가 상태를 정한다(성공 → 「연결 중」이 내려감 · 403 → 등록 화면 · 401 → 로그인 · 닿지 않음 → 그대로 「연결 중」).
    /// 저장된 방이 있다 = 지난 실행에서 릴레이가 방 목록을 줬다(등록 확인됨) — #654 와 같은 근거.
    /// 그동안의 보내기는 막지 않는다: `sendOwn` 은 `serial` 에서 첫 바퀴 뒤에(#599 양보 포함) 돌고, 닿지 않으면 종전대로 outbox·「연결되면 보냅니다」.
    private func openStoredFirst() {
        awaitingFirstRound = true
        reconnecting = true
        startupScreenHint = "stored"
        phase = haltedReasonFromRooms().map { .halted($0) } ?? .ready
    }

    /// #836: 동기화 한 바퀴가 끝났다(취소 제외, `issue` = 잡은 오류). 저장분으로 먼저 연 화면이면 이제 릴레이의 답을 안다 —
    /// 계측 줄 `startup: first sync N ms (ready · halted · enroll · login · offline · error)`(실행당 한 번).
    private func endFirstRound(_ issue: ConnectionIssue?) {
        // 저장분으로 먼저 연 화면의 「연결 중」은 닿기 전이라 켜 둔 것 — 릴레이가 답했으면(성공·403·401·그 밖의 거절) 내린다. 닿지 않았으면
        // 그대로(이제는 실제로 닿지 않는 중 — `noteFailure` 가 켠 것과 같다). 그래서 첫 바퀴 뒤의 상태는 #654 경로(`.checking` → 바퀴 → 결과)와 같다.
        if awaitingFirstRound, issue != .unreachable { reconnecting = false }
        awaitingFirstRound = false
        let outcome: String
        switch issue {
        case .unreachable?: outcome = "offline"
        case .other?: outcome = "error"
        default: outcome = Self.startupName(phase)
        }
        if let line = startup.finishFirstSync(outcome, at: deps.uptime()) { record(line) }
    }

    /// #836: 시작 화면을 벗어났다(`phase` didSet) — 첫 화면 줄. 방 목록이면 어떻게 그렸는지(stored · network · timeout · offline · error),
    /// 아니면 그 화면 이름(login · enroll · server · actor · fatal). 저장분·오프닝 상한은 첫 바퀴 전에 그렸으므로 그 바퀴의 끝을 한 줄 더 기다린다.
    private func noteFirstScreen() {
        let hint = startupScreenHint
        startupScreenHint = nil
        let screen: String
        switch phase {
        case .ready, .halted: screen = hint ?? "network"
        default: screen = Self.startupName(phase)
        }
        let ahead = screen == "stored" || screen == "timeout"
        if let line = startup.finish(screen, at: deps.uptime(), awaitingSync: ahead) { record(line) }
    }

    private static func isOpening(_ phase: Phase) -> Bool {
        phase == .starting || phase == .checking
    }

    /// 계측 줄에 쓰는 상태 이름(사유 등 값은 넣지 않는다).
    private static func startupName(_ phase: Phase) -> String {
        switch phase {
        case .starting: return "starting"
        case .needsServer: return "server"
        case .needsActor: return "actor"
        case .needsLogin: return "login"
        case .checking: return "checking"
        case .needsEnrollment: return "enroll"
        case .ready: return "ready"
        case .halted: return "halted"
        case .fatal: return "fatal"
        }
    }

    /// 방 루프 뒤 부가 작업(각 1왕복 안팎). #599: 단계마다 줄 선 송신에 양보한다 — 남은 단계는 송신 직후 다음 바퀴가 한다.
    private func refreshExtrasLocked(_ transport: RelayTransport) async throws {
        if yieldToSend() { return }
        try await syncPushLocked(transport)
        publish(\.lastError, nil)
        // #574: 체인 보기(/v2/me) — 형제 판정·서명 자격·「내 기기」. 로비 Welcome 판정보다 먼저.
        if yieldToSend() { return }
        try await refreshMeLocked(transport, force: false)
        // 로비(#380): 아직 참여하지 않은 방의 Welcome → (A) 바로 참여 / (B) 수락 대기, 그 뒤 보충. 실패는 lastError 에만.
        if yieldToSend() { return }
        try await discoverLobbyWelcomesLocked(transport)
        if lobbyCheckDue {
            if yieldToSend() { return }
            try await replenishLobbyLocked()
        }
        // #574: 우편함의 새 기기 후보 → 🔔 「새 기기 승인」, 승인한 형제 기기 초대 대기열 처리.
        if yieldToSend() { return }
        try await discoverCandidatesLocked(transport)
        if yieldToSend() { return }
        await rescanSiblingsLocked(transport)
        if yieldToSend() { return }
        try await processSiblingInvitesLocked(transport)
    }

    /// 동기화·송신·로비에서 잡힌 오류 하나를 화면 상태로 옮긴다(`ConnectionIssue`): 취소는 무시, 닿지 않음은
    /// 「연결 중입니다…」, 그 밖의 오류만 `lastError`.
    private func noteFailure(_ error: Error) {
        switch ConnectionIssue.classify(error, taskCancelled: Task.isCancelled) {
        case .cancelled: return
        case .unreachable:
            publish(\.reconnecting, true)
            if !typing.isEmpty { typing = [:] }   // #562: 닿지 않는 동안 오래된 「입력중…」을 보이지 않는다
            record("relay unreachable")
        case .other: publish(\.lastError, "\(error)"); record("error: \(error)")
        }
    }

    // MARK: - 에이전트 작업 상태 (status-v1, #560)

    /// 방 하나의 임시 말풍선을 다시 판정한다: 이 바퀴 패스들의 status 줄(`SyncPass.statuses`)을 반영하고, 남은 status 보다 뒤에 **저장된** 같은 보낸이의 글이 있으면
    /// (이 프로세스든 NSE 든 저장했다) 지우고, 5분 지난 것을 지운다. 바뀌었을 때만 화면에 올린다.
    func updateAgentStatuses(_ room: RoomID, _ lines: [AgentStatusLine], now: Date = Date()) throws {
        var board = statusBoards[room] ?? AgentStatusBoard()
        for line in lines { board.apply(line, now: now) }
        if let floor = board.oldestSeq {
            // 행 머리만(첨부 바이트 없이) — 말풍선이 떠 있는 동안 4초마다 읽으므로 사진 본체를 올리지 않는다.
            let after: [MessageRecord]
            if let loading = deps.messageStore as? AttachmentLoading {
                after = try loading.messageHeads(room: room, after: floor, limit: Self.statusClearScan).map(\.record)
            } else {
                after = try deps.messageStore.messages(room: room, after: floor, limit: Self.statusClearScan)
            }
            for message in after where message.kind != .system { board.clear(sender: message.senderDevice, seq: message.seq) }
        }
        board.expire(now: now)
        statusBoards[room] = board.isEmpty ? nil : board
        let visible = board.visible(now: now)
        if (agentStatuses[room] ?? []) != visible { agentStatuses[room] = visible.isEmpty ? nil : visible }
    }
    /// 소멸 판정에 읽는 status 뒤 글 수 상한(그보다 많이 쌓였으면 5분 만료가 먼저 지운다).
    static let statusClearScan = 200

    // MARK: - 타이핑 신호 (#562)

    /// 작성창 글이 바뀔 때 방 화면이 부른다: 다른 기기에 「입력중…」 신호(`POST /v2/rooms/{room}/typing`). 최선 노력 — 동기화 `serial` 에
    /// 줄 세우지 않고 바로 보내며, 결과는 화면에 올리지 않는다. 같은 방에는 `typingInterval` 에 한 번만(릴레이 TTL 6s 가 신호를 잇는다).
    /// `clear`(글을 지움·보냄)는 간격과 무관하게 보내되, 이 세션에서 신호를 보낸 적이 있는 방만(지울 것이 없으면 왕복하지 않는다).
    /// 보내지 않는 때: 전송 없음 · `ready` 아님 · 릴레이에 닿지 않는 중 · 라우트 없는 옛 릴레이(404 → `typingUnsupported`).
    /// 404 `no_such_room`(아직 릴레이에 없는 방)은 라우트 부재가 아니라 그냥 넘긴다.
    func noteTyping(room: RoomID, clear: Bool = false, now: Date = Date()) {
        guard let transport, !reconnecting, !typingUnsupported else { return }
        guard case .ready = phase else { return }
        if clear {
            guard typingSentAt[room] != nil else { return }
            typingSentAt[room] = nil
        } else {
            if let last = typingSentAt[room], now.timeIntervalSince(last) < deps.typingInterval { return }
            typingSentAt[room] = now
        }
        let device = deviceId
        typingInFlight = Task {
            do {
                try await transport.postTyping(room: room, device: device, clear: clear)
            } catch RelayError.refused(let code, let status) where status == 404 && code != "no_such_room" {
                self.typingUnsupported = true
                self.record("typing: relay has no typing route (404 \(code)) — off for this session")
            } catch {
                // 최선 노력: 닿지 않음·거부(403 not_a_member 등)는 다음 글 변화에 다시 시도한다. 동기화가 연결 상태를 따로 판정한다.
            }
        }
    }

    // MARK: - 읽음 위치 공유 (#571 B)

    /// 방 화면이 마지막 글까지 보여 줬을 때 부른다(`RoomView.reload` — `LocalPrefs.markRead` 와 같은 자리): 같은 사람의 다른 기기에서도
    /// N 배지가 꺼지도록 릴레이에 알린다(`POST /v2/rooms/{room}/read`, 웹 room.js `markRead` 와 같은 규칙). 최선 노력 — 동기화 `serial` 에
    /// 줄 세우지 않고 바로 보내며, 응답 중 200 의 `read_seq` 만 `relayReadSeq` 에 올린다(다른 기기가 더 멀리 봤으면 그 값).
    /// 보내지 않는 때: 전송 없음 · `ready` 아님 · 릴레이에 닿지 않는 중 · 라우트 없는 옛 릴레이(404 → `readUnsupported`) ·
    /// `seq` 가 이 세션에서 보낸 값이나 릴레이가 이미 아는 값 이하(같은 seq 는 한 번만). 404 `no_such_room` 은 라우트 부재가 아니라 그냥 넘긴다.
    func noteRead(room: RoomID, seq: Int64) {
        guard let transport, !reconnecting, !readUnsupported else { return }
        guard case .ready = phase else { return }
        guard seq > 0, seq > max(readSentSeq[room] ?? 0, relayReadSeq[room] ?? 0) else { return }
        readSentSeq[room] = seq
        let device = deviceId
        readInFlight = Task {
            do {
                let known = try await transport.postRead(room: room, device: device, seq: seq)
                if known > (self.relayReadSeq[room] ?? 0) { self.relayReadSeq[room] = known }
            } catch RelayError.refused(let code, let status) where status == 404 && code != "no_such_room" {
                self.readUnsupported = true
                self.record("read: relay has no read route (404 \(code)) — off for this session")
            } catch {
                // 최선 노력: 닿지 않음·거부(403 not_a_member·400 bad_seq 등)는 다음 새 글(더 큰 seq)에 다시 시도한다.
            }
        }
    }

    // MARK: - 방별 알림 설정 (server/mute.go)

    /// 방 화면의 🔔/🔕 버튼: 이 사람(actor)의 모든 기기에서 이 방 새 글 알림을 끄거나 켠다(`POST /v2/rooms/{room}/mute`). 릴레이가 꺼진
    /// 사람의 기기에는 APNs 를 보내지 않는다. 화면은 바로 바뀌고(낙관적), 200 이면 응답 값으로 맞추고, 실패하면 이전 값으로 되돌려
    /// `false` 를 돌려준다(방 화면이 실패 문구를 보인다). 값을 아직 모르는 방(옛 릴레이)·`ready` 아님·전송 없음이면 아무것도 하지 않는다.
    @discardableResult
    func setMuted(room: RoomID, muted: Bool) async -> Bool {
        guard let transport, case .ready = phase, let before = relayMuted[room] else { return false }
        relayMuted[room] = muted
        muteInFlight.insert(room)
        defer { muteInFlight.remove(room) }
        do {
            relayMuted[room] = try await transport.postMute(room: room, device: deviceId, muted: muted)
            return true
        } catch {
            relayMuted[room] = before
            record("mute: room=\(room) muted=\(muted) failed: \(error)")
            return false
        }
    }

    // MARK: - 진단 기록 (#535 iOS 판)

    /// 한 줄을 진단 기록에 더한다(UTC 시각 접두, 최근 `diagnosticsKeep` 줄 유지). 비밀값을 넣지 않는다.
    private func record(_ line: String) {
        diagnostics.append("\(Self.diagnosticsClock.string(from: Date())) \(line)")
        if diagnostics.count > Self.diagnosticsKeep { diagnostics.removeFirst(diagnostics.count - Self.diagnosticsKeep) }
    }

    // MARK: - #1036 첫 동기화 방별 시간

    /// 한 바퀴에서 방들의 첫 페이지 GET 을 동시에 몇 개까지 보내나(`RoomSyncEngine.fetchPages`). 릴레이 · 망에 한꺼번에 몰리지 않게 작게.
    static let syncFetchWidth = 4

    /// 첫 바퀴를 재어 남겼다(실행당 한 번 — 다음 바퀴부터는 재지 않는다).
    private(set) var firstSyncTimed = false
    /// 첫 바퀴 요약 한 줄 — 「진단 기록 복사」 머리(`startup:` 줄 아래). 방별 줄은 기록(log)에.
    private(set) var firstSyncSummary: String?

    private func noteFirstSyncTiming(_ timing: FirstSyncTiming) {
        firstSyncTimed = true
        for line in timing.roomLines { record(line) }
        firstSyncSummary = timing.summary
        if let summary = timing.summary { record(summary) }
    }

    // MARK: - #659 보이는 방 · 바퀴 GET 생략 · 송신 계측

    /// #1036: 마지막 방 목록이 이 기기를 멤버로 알린 방(닫힌 방 제외). 목록을 받지 못한 바퀴(옛 릴레이 404)는 비어 있다.
    private(set) var listedMembers: Set<RoomID> = []

    /// 지금 화면에 떠 있는 방(`RoomView` onAppear/onDisappear). 바퀴는 이 방만 매번 GET 하고, 변화 없는 다른 방은 건너뛴다.
    private(set) var visibleRoom: RoomID?
    /// 이 세션에서 바퀴가 "변화 없음"으로 건너뛴 방 GET 수(진단·테스트).
    private(set) var skippedRoomSyncs = 0

    func roomShown(_ room: RoomID) { visibleRoom = room; localPrefs.setLastRoom(room); donateShareSuggestion(room) }
    func roomHidden(_ room: RoomID) { if visibleRoom == room { visibleRoom = nil } }

    /// 송신 1건의 계측을 진단 기록에 한 줄로(평문 없음): 전체 ms · 송신 직전 동기화(생략/ms) · POST ms · 409 재시도.
    private func noteSendTiming(_ room: RoomID, _ timing: RoomSyncEngine.SendTiming?) {
        guard let t = timing else { return }
        func ms(_ s: TimeInterval) -> Int { Int((s * 1000).rounded()) }
        record("send \(room): \(ms(t.syncSeconds + t.postSeconds))ms presync=\(t.preSyncSkipped ? "skip" : "\(ms(t.syncSeconds))ms")"
               + " post=\(ms(t.postSeconds))ms\(t.casRetried ? " cas-retry" : "")")
    }

    private static let diagnosticsClock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// 동기화 한 바퀴의 눈에 띄는 결과만 적는다(거부된 seq·정지·참여) — 평시의 빈 바퀴는 적지 않는다.
    private func noteSyncPasses(_ room: RoomID, _ passes: [SyncPass]) {
        let rejected = passes.flatMap(\.rejected)
        if !rejected.isEmpty { record("sync \(room): rejected seq \(rejected.map { String($0) }.joined(separator: ","))") }
        if let halted = passes.compactMap(\.halted).last { record("sync \(room): halted — \(halted)"); joinedNoted.remove(room) }
        // `joined` 는 패스의 **상태**라 참여 중인 방은 매 바퀴 true — 그대로 적으면 16방 × 4초마다 16줄로 200줄 기록이 1분 안에 넘쳐
        // (build 51 오너 기록: 20초에 48줄 전부 joined) 정작 봐야 할 줄이 밀려난다. 방마다 처음 한 번(정지 뒤 복귀 포함)만 적는다.
        if passes.contains(where: \.joined), !joinedNoted.contains(room) { record("sync \(room): joined"); joinedNoted.insert(room) }
    }
    /// `joined` 를 이미 적은 방(프로세스 수명 동안; 정지되면 지워 복귀를 다시 적는다).
    private var joinedNoted: Set<RoomID> = []

    /// #497 후속: 방 화면의 스크롤 결정(새 글 뒤 동작·실측 보정·빈 화면 복구)을 같은 기록에 남긴다 — 타임라인이 튀는 보고를 Xcode 없이
    /// 「진단 기록 복사」로 재구성하기 위한 것. 한꺼번에 튀면 줄이 쏟아지므로 `scrollNoteWindow` 초 안에 `scrollNoteBudget` 줄까지만 적고
    /// 나머지는 억제 표시 한 줄로 줄인다(동기화 기록을 밀어내지 않게). 비밀값·본문은 넣지 않는다.
    static let scrollNoteBudget = 40
    static let scrollNoteWindow: TimeInterval = 5
    private var scrollNoteTimes: [Date] = []
    private var scrollNotesSuppressed = false
    /// 같은 초 안의 순서를 읽을 수 있게 첫 기록 기준 ms 를 붙인다(2차 계측: 끌기 시작 → 높이 변화 → 명령의 선후가 핵심).
    private var scrollNoteEpoch: Date?

    /// 하드웨어 키보드 진단(오너 실기기 확인용, 알림함 「기록 복사」에 실린다). 글 내용은 넣지 않는다 — 키·상태·길이만.
    /// 사람이 누르는 속도로만 생겨 별도 예산 없이 기록한다.
    func noteKey(_ line: String) {
        record("key \(line)")
    }

    func noteScroll(_ line: String, now: Date = Date()) {
        scrollNoteTimes.removeAll { now.timeIntervalSince($0) > Self.scrollNoteWindow }
        if scrollNoteTimes.count >= Self.scrollNoteBudget {
            if !scrollNotesSuppressed { record("scroll …(억제: \(Self.scrollNoteWindow)초에 \(Self.scrollNoteBudget)줄 초과)"); scrollNotesSuppressed = true }
            return
        }
        scrollNotesSuppressed = false
        scrollNoteTimes.append(now)
        let epoch = scrollNoteEpoch ?? now
        scrollNoteEpoch = epoch
        record("scroll +\(Int(now.timeIntervalSince(epoch) * 1000))ms \(line)")
    }

    /// 🔔 시트 「진단 기록 복사」(웹 `copyDiagnostics` 와 같은 모양): 기기·actor, 방별 `joined/halted/cursor/epoch`, 초대 상태(seq·시도·사유),
    /// 최근 기록. 비밀값 없음 — 기기 ID·방 이름·seq·오류 문구뿐.
    /// #664: 공유 확장(다른 프로세스)의 직접 송신 측정은 App Group 파일에서 읽어 `share direct-send:` 구획으로 붙인다 — 개수·바이트·MB·초뿐,
    /// 결과 없는 기록은 `did-not-finish`(확장이 송신 도중 끝남). 화면은 바뀌지 않는다.
    func diagnosticsReport(now: Date = Date()) -> String {
        let actor = ActorName.of(deviceId: deviceId) ?? deps.actorStore.actor ?? "-"
        let roomLines = rooms.map { r -> String in
            // #1036: 첫 바퀴에 건너뛴 방은 이 실행에서 `joined` 를 아직 확인하지 않았다 — `unchecked`(목록의 멤버 표시는 로컬 참여와 다르다:
            // 로비 초대를 아직 받지 못한 기기도 멤버로 알린다 — LobbyTests).
            let joined: String
            if let engine = syncEngines[r.room] {
                joined = engine.joinedChecked ? String(engine.joined) : "unchecked"
            } else {
                joined = String((try? lobbyKeyring()?.isMember(room: r.room)) ?? false)
            }
            let cursor = (try? deps.cursors.cursor(room: r.room)) ?? -1
            return "\(r.room): joined=\(joined) halted=\(r.haltedReason != nil) cursor=\(cursor) epoch=\(r.epoch)"
        }
        let inviteLines = pendingInvites.map { w -> String in
            let state: String
            switch inviteStates[w.room] {
            case .some(.failed(let tries, let reason)): state = "failed \(tries)x (\(reason ?? "-"))"
            case .some(.accepting): state = "busy"
            default: state = "new"
            }
            return "\(w.room): seq \(w.seq) epoch \(w.epoch) \(state)"
        }
        let stamp = ISO8601DateFormatter().string(from: now)
        // 배열 `+` 를 한 식에 여럿 묶으면 Linux Swift 타입체커가 시간 초과한다(CI 2026-10-27) — 단계별 append 로 쓴다.
        var lines: [String] = ["hande ios diagnostics \(stamp) device=\(deviceId) actor=\(actor) phase=\(phase)"]
        // #836: 시작 → 첫 화면 줄(웹 머리의 `startup:` 과 같은 자리) — 기록이 200줄을 넘겨 밀려나도 머리에 남는다.
        lines.append(contentsOf: startup.lines)
        // #1036: 첫 동기화 방별 시간의 요약(방별 줄은 아래 log 에).
        if let firstSyncSummary { lines.append(firstSyncSummary) }
        // #1029: 글 파싱 캐시 합계(몇 번 다시 불렸고 얼마를 아꼈나 — 글 내용 없음). 화면이 행을 얼마나 자주 다시 계산하는지의 실기기 근거.
        lines.append(TextMemoRegistry.diagnosticsLine())
        // #574: 체인 보기·등록 모드·승인 대기 후보(기기 ID 만 — 키·지문 없음).
        let meLine = me.map { "revision \($0.policyRevision.map { String($0) } ?? "-") devices \($0.devices?.count ?? 0)" } ?? "-"
        lines.append("selfservice: me=\(meLine) enroll=\(enrollment.mode) candidates=\(candidates.map(\.deviceId).joined(separator: ","))")
        lines.append("rooms:")
        lines.append(contentsOf: roomLines)
        lines.append("invites:")
        lines.append(contentsOf: inviteLines)
        if let share = deps.shareDiagnostics { lines.append(contentsOf: share.lines(now: now)) }
        lines.append("log:")
        lines.append(contentsOf: diagnostics)
        return lines.joined(separator: "\n")
    }

    // MARK: - 로비 key package (#380 P5-3)

    /// 이 기기 actor 가 자동 가입 대상인가(오너 결정 D1 A). 기기 ID 의 actor 가 우선, 없으면 저장된 actor.
    var autoJoinsLobbyInvites: Bool {
        guard let actor = ActorName.of(deviceId: deviceId) ?? deps.actorStore.actor else { return false }
        return deps.autoJoinActors.contains(actor)
    }

    private func lobbyKeyring() -> LobbyKeyring? {
        guard let transport, deps.lobbyTarget > 0, !lobbyUnsupported else { return nil }
        return LobbyKeyring(identity: deviceId, engineFactory: roomEngineFactory, stateStore: deps.stateStore, transport: transport,
                            lockTimeout: deps.syncConfiguration.lockTimeout, makeRef: RoomMembership.sha256Hex)
    }

    /// `GET /v2/lobby/welcomes` — 이 기기를 대상으로 한 Welcome 이 있고 아직 ack 하지 않은 방. 방 동기화 **뒤**에 부른다:
    /// 방별 key package 로 만든 Welcome 은 그 방 상태가 열 수 있어 보통의 동기화가 이미 join 했다. 그래도 참여하지 않은 방만
    /// 로비 상태로 바꾼다(`adoptLobbyWelcomeLocked`). 404 = 로비 없는 릴레이(건너뜀), 403 device_not_allowed = 등록 전(다음에).
    private func discoverLobbyWelcomesLocked(_ transport: RelayTransport) async throws {
        guard let keyring = lobbyKeyring() else { return }
        let welcomes: [PendingWelcome]
        do {
            welcomes = try await transport.lobbyWelcomes(device: deviceId)
        } catch RelayError.refused(_, let status) where status == 404 {
            lobbyUnsupported = true; return
        } catch RelayError.refused(let code, _) where code == RelayErrorCode.deviceNotAllowed.rawValue {
            return
        } catch RelayError.unauthorized {
            throw RelayError.unauthorized
        } catch {
            noteFailure(error); return
        }
        var invites: [PendingWelcome] = []
        var unadopted: [PendingWelcome] = []
        // #530: 한 방에 아직 읽지 않은 Welcome 이 여럿일 수 있다(제거→재초대 전의 옛 것은 커서가 지나기 전까지 남는다). 열 수 있는 것은
        // 가장 새 것뿐이라(옛 것의 로비 키 비밀은 이미 지워졌다) 방당 seq 최대 Welcome 만 시도한다(웹 #531 과 동일). 옛 Welcome 의
        // 비밀은 보호 대상에서도 빠진다 — 보충이 지워도 잃을 것이 없다.
        var newest: [RoomID: PendingWelcome] = [:]
        for welcome in welcomes where (newest[welcome.room]?.seq ?? .min) < welcome.seq { newest[welcome.room] = welcome }
        let skipped = welcomes.count - newest.count
        if skipped > 0 { record("lobby: \(welcomes.count) welcomes, \(skipped) older per-room duplicates ignored") }
        for welcome in newest.values.sorted(by: { ($0.createdAt, $0.room) < ($1.createdAt, $1.room) }) {
            if (try? keyring.isMember(room: welcome.room)) == true { continue }   // 참여 끝 — 다음 ack 가 목록에서 지운다
            unadopted.append(welcome)
            if dismissedInvites.contains(welcome.room) || invites.contains(where: { $0.room == welcome.room }) { continue }
            if autoJoinsLobbyInvites || isSiblingWelcome(welcome) {
                // 오너 기기(A)는 묻지 않고 들어간다 — 같은 actor 의 활성 형제 기기가 보낸 초대(#574: 나를 승인한 기기가 자기 방마다 초대)도.
                // 실패는 조용히 사라지지 않는다(#521): 같은 seq 는 세션당 `adoptTries` 번까지 다시
                // 시도하고, 그 뒤에도 상태와 함께 목록에 남아 「다시 시도」가 횟수를 되돌린다(웹 #522 와 동일).
                let failed = adoptFailed[welcome.room]
                let exhausted = failed.map { $0.seq == welcome.seq && $0.tries >= Self.adoptTries } ?? false
                if !exhausted {
                    let joined = await adoptLobbyWelcomeLocked(welcome, keyring: keyring)
                    if joined { unadopted.removeLast(); continue }
                }
            }
            invites.append(welcome)
        }
        unadoptedWelcomes = unadopted
        publish(\.pendingInvites, invites)
        refreshInviteStates()
    }

    /// `pendingInvites` 의 방별 상태를 다시 센다(목록·실패 기록·진행 중이 바뀔 때마다).
    private func refreshInviteStates() {
        var states: [RoomID: InviteState] = [:]
        for invite in pendingInvites {
            if accepting.contains(invite.room) {
                states[invite.room] = .accepting
            } else if let failed = adoptFailed[invite.room], failed.seq == invite.seq {
                states[invite.room] = .failed(tries: failed.tries, reason: failed.reason)
            } else {
                states[invite.room] = .new
            }
        }
        publish(\.inviteStates, states)
    }

    /// 실패 기록: 같은 seq 면 횟수를 올리고, 다른 seq(새 Welcome)면 1 부터. 사유가 없으면 지난 사유를 잇는다.
    private func noteAdoptFailure(_ welcome: PendingWelcome, reason: String?) {
        let previous = adoptFailed[welcome.room]
        let tries = (previous?.seq == welcome.seq ? (previous?.tries ?? 0) : 0) + 1
        adoptFailed[welcome.room] = AdoptFailure(seq: welcome.seq, tries: tries, reason: reason ?? previous?.reason)
        record("lobby \(welcome.room): adopt failed seq \(welcome.seq) try \(tries) — \(reason ?? previous?.reason ?? "-")")
    }

    /// 방 상태 = `_lobby` 슬롯 상태 → 커서를 Welcome 앞으로 → 그 방만 바로 동기화(join). 참여하면 안내하고 보충을 예약한다(true).
    /// join 하지 못하면(로비 키로 만든 Welcome 이 아님·아직 열리지 않음) 실패를 기록하고 false — 재시도 여부는 호출자가 정한다(`adoptTries`).
    @discardableResult
    private func adoptLobbyWelcomeLocked(_ welcome: PendingWelcome, keyring: LobbyKeyring) async -> Bool {
        do {
            guard try keyring.adoptRoom(welcome.room) else { noteAdoptFailure(welcome, reason: Strings.notJoined); return false }
            syncEngines[welcome.room] = nil
            seenCursors[welcome.room] = nil
            if try deps.cursors.cursor(room: welcome.room) >= welcome.seq {
                try deps.cursors.setCursor(room: welcome.room, seq: welcome.seq - 1)
            }
            try ensureRoomRecord(welcome.room)
            let sync = try syncEngine(welcome.room)
            try await sync.syncAll()
            seenCursors[welcome.room] = try deps.cursors.cursor(room: welcome.room)
            bumpRevision(welcome.room)
            if sync.joined {
                adoptFailed[welcome.room] = nil
                record("lobby \(welcome.room): joined via welcome seq \(welcome.seq) epoch \(welcome.epoch)")
                notice = Strings.lobbyJoined(welcome.room)
                lobbyCheckDue = true   // key package 하나가 쓰였다 — 보충
                return true
            }
            noteAdoptFailure(welcome, reason: Strings.notJoined)
            return false
        } catch RelayError.unauthorized {
            expireSession()
            return false
        } catch {
            noteAdoptFailure(welcome, reason: "\(error)")
            noteFailure(error)
            return false
        }
    }

    /// `_lobby` 보충(`LobbyKeyring.replenish`). 404 = 로비 없음(이 세션에서 다시 묻지 않음), 403 device_not_allowed = 등록 전(다음에).
    /// #518: 아직 참여하지 않은 Welcome 이 쓴 key package 의 비밀은 지우지 않는다 — 릴레이가 준 `key_package_ref` 를 보호하고, ref 를 모르는
    /// Welcome(옛 릴레이, 또는 수락 전에 릴레이의 소비 행이 만료된 경우)이 하나라도 있으면 이번에는 아무것도 지우지 않는다(발행은 계속, 웹 `lobbyPrune` 과 동일).
    /// #1134: 예전에는 자동 수락 실패 기록이 있을 때만 그랬다 — 가족 기기(B)는 자동 수락을 하지 않아 실패 기록이 없으므로, 누르기 전의 초대 비밀을 지워
    /// 그 초대를 영영 열 수 없게 됐다.
    private func replenishLobbyLocked() async throws {
        guard let keyring = lobbyKeyring() else { return }
        let refs = unadoptedWelcomes.compactMap { $0.keyPackageRef }.filter { !$0.isEmpty }
        let unknown = unadoptedWelcomes.contains { ($0.keyPackageRef ?? "").isEmpty }
        let prune = !unknown
        do {
            let report = try await keyring.replenish(target: deps.lobbyTarget, protect: Set(refs), prune: prune)
            publish(\.lobbyLive, report.live)
            lobbyCheckDue = false
            record("lobby replenish: live \(report.live) protect \(refs.count) prune=\(prune)")
        } catch RelayError.refused(_, let status) where status == 404 {
            lobbyUnsupported = true
        } catch RelayError.refused(let code, _) where code == RelayErrorCode.deviceNotAllowed.rawValue {
            // 정책 체인에 아직 없는 기기 — 등록되면 다음 바퀴가 올린다.
        } catch RelayError.unauthorized {
            throw RelayError.unauthorized
        } catch {
            noteFailure(error)
        }
    }

    /// #701: 앱이 백그라운드로 갔다(scenePhase background). 새 바퀴·재전송·화면의 DB 읽기를 멈추고, 이미 `serial` 에 들어간 일
    /// (누른 송신·진행 중인 바퀴 — 바퀴는 다음 양보 지점에서 끊긴다)이 끝날 때까지 기다린다. 호출부(FamilyChatApp)는 이 동안
    /// `beginBackgroundTask` 로 시간을 받는다 — 진행 중인 SQLite 읽기가 끝나기 전에 정지되지 않게. outbox 는 그대로 남아 복귀 뒤 재전송된다.
    func backgrounded() async {
        suspended = true
        suspendGeneration &+= 1
        watchTask?.cancel()   // 복귀하면 `runForeground` 가 곧바로 새로 기다린다
        try? await serial.run {}
    }

    /// #1143 A: 알림 버튼(배경 실행)이 깨운 일 — #701 의 「배경에서는 동기화 · DB 읽기 · 송신 안 함」을 **그 일 동안만** 푼다. 호출부는
    /// `BackgroundDrain` 으로 시스템 배경 시간을 받은 채 부른다. 끝나면 그 사이 앱이 전면으로 오지 않았을 때만 다시 멈추고 진행 중인
    /// 일이 끝나기를 기다린다(`backgrounded`, 정지 중 SQLite 읽기 방지).
    func runWhileWokenByNotification<T>(_ work: () async -> T) async -> T {
        guard suspended else { return await work() }
        let generation = suspendGeneration
        suspended = false
        let result = await work()
        if generation == suspendGeneration { await backgrounded() }
        return result
    }

    /// 앱이 전면으로 돌아왔다(scenePhase active) — 다음 바퀴에 로비 보충을 다시 본다.
    func foregrounded() async {
        suspended = false   // #701: 폴링·재전송·타임라인 읽기 재개
        suspendGeneration &+= 1
        lobbyCheckDue = true
        meDue = true
        roomOrderDue = true   // #715: 다른 기기에서 바꾼 순서(≥60초 간격)
        // 설정 앱에서 미리보기를 바꾸고 돌아온 경우가 여기다(#520).
        await refreshLockScreenPreview()
        await refresh()
        // #643: 앱 밖(공유 시트)에서 맡긴 글·첨부.
        await deliverPendingShares()
    }

    /// #520: 미리보기 설정을 다시 읽는다 — 실행 시작·전면 복귀·알림 권한 허용(토큰 수신) 뒤.
    func refreshLockScreenPreview() async {
        lockScreenPreview = await deps.lockScreenPreview()
    }

    /// 「수락」·「다시 시도」(🔔 알림 시트, 가족 B 와 오너 A 모두): 그 방의 Welcome 을 로비 상태로 받아들여 참여한다. 손으로 누르면
    /// 세션당 자동 시도 횟수(`adoptTries`)를 되돌린다. 들어가면 목록에서 빠지고, 못 들어가면 상태(실패 n회 — 사유)와 함께 남는다 + throw.
    func acceptInvite(room: RoomID) async throws {
        try await serial.run {
            guard let welcome = self.pendingInvites.first(where: { $0.room == room }) else { return }
            guard let keyring = self.lobbyKeyring() else { throw RelayError.unauthorized }
            self.adoptFailed[room] = nil
            self.accepting.insert(room)
            self.refreshInviteStates()
            let joined = await self.adoptLobbyWelcomeLocked(welcome, keyring: keyring)
            self.accepting.remove(room)
            if joined {
                self.pendingInvites.removeAll { $0.room == room }
                self.unadoptedWelcomes.removeAll { $0.room == room }
            }
            self.refreshInviteStates()
            self.rooms = try self.deps.messageStore.rooms()
            if !joined { throw SyncError.notJoined }
        }
    }

    /// 「무시」: 이 세션에서는 보이지 않는다. Welcome 은 릴레이에 남아(커서 미이동) 다음 실행에 다시 묻는다 — 그 key package 의 비밀도
    /// 그때까지 남는다(`unadoptedWelcomes` 에는 그대로).
    func dismissInvite(room: RoomID) {
        dismissedInvites.insert(room)
        pendingInvites.removeAll { $0.room == room }
        refreshInviteStates()
    }

    func clearNotice() { notice = nil }

    // MARK: - 새 기기 셀프서비스 (#574 PR 3, 웹 app.js enrollTick · discoverCandidates · approveViaRelay · setRoles · processSiblingInvites)

    enum SelfServiceError: Error, Equatable {
        /// 릴레이가 전한 지문이 공개키에서 계산한 값(`policy_fingerprint`)과 다르다 — 승인하지 않는다.
        case fingerprintMismatch
        /// `base_revision` 을 모른다(후보 목록·/v2/me 둘 다 없음 — 옛 릴레이).
        case baseRevisionUnknown
        case unknownCandidate
        case unknownDevice
        case notReady
    }

    /// 이 기기의 actor(기기 ID 우선, 없으면 저장된 이름).
    private var myActor: String? { ActorName.of(deviceId: deviceId) ?? deps.actorStore.actor }

    /// 로비 Welcome 을 같은 actor 의 활성 형제 기기가 보냈나(`from`, #574) — 그러면 가족 기기도 묻지 않고 받는다.
    private func isSiblingWelcome(_ welcome: PendingWelcome) -> Bool {
        SelfService.isSibling(from: welcome.from, me: me, actor: myActor, device: deviceId)
    }

    /// 「내 기기」 화면의 행(체인의 내 subject 기기 전부 + 이 기기가 할 수 있는 역할 변경).
    var deviceRoles: SelfService.RolesView { SelfService.rolesActions(me, device: deviceId) }

    /// 🔔 배지 수: 받은 초대 + 승인 대기 새 기기 + 형제 초대 알림.
    var notificationCount: Int { pendingInvites.count + candidates.count + siblingNotes.count }

    /// `GET /v2/me`. 준비 상태의 바퀴는 `meEveryRounds` 마다(또는 `meDue`), 등록 대기·승인 뒤에는 `force`. 404 = 접근 인증 없는 릴레이(me 없음).
    private func refreshMeLocked(_ transport: RelayTransport, force: Bool) async throws {
        if !force && !meDue {
            meRoundsSince += 1
            if meRoundsSince < deps.meEveryRounds { return }
        }
        do {
            let info = try await transport.me()
            if info != me { me = info }
            meDue = false; meRoundsSince = 0
        } catch RelayError.refused(_, let status) where status == 404 {
            publish(\.me, nil); meDue = false; meRoundsSince = 0
        } catch RelayError.unauthorized {
            throw RelayError.unauthorized
        } catch {
            noteFailure(error)
        }
    }

    /// 등록 대기(403) 바퀴: /v2/me 를 새로 보고(체인에 올라왔으면 다음 바퀴의 /v2/rooms 가 성공한다), 후보를 (다시) 올린다 — 처음 한 번,
    /// 그 뒤 만료 5분 전. 404 → 셀프서비스 없는 릴레이(운영자 흐름, 다시 묻지 않음) · 409 device_exists → ID 재사용 불가 ·
    /// 403 first_device_out_of_band 등 → 운영자 흐름(5분 뒤 다시 — 그사이 형제 기기가 등록됐을 수 있다).
    private func enrollTickLocked(_ transport: RelayTransport) async throws {
        try await refreshMeLocked(transport, force: true)
        let now = deps.clock()
        guard !selfServiceUnsupported, enrollment.mode != .idTaken, let registration else { return }
        if let next = nextCandidatePostAt, now < next { return }
        do {
            let posted = try await transport.postDeviceCandidate(DeviceCandidatePost(registration))
            let expires = Date(timeIntervalSince1970: TimeInterval(posted.expiresAt))
            enrollment = EnrollmentStatus(mode: .sibling, expiresAt: expires)
            nextCandidatePostAt = expires.addingTimeInterval(-SelfService.candidateRepostMargin)
            record("enroll: candidate posted (policy revision \(posted.policyRevision), expires \(posted.expiresAt))")
        } catch RelayError.unauthorized {
            throw RelayError.unauthorized
        } catch {
            noteCandidatePostFailure(error, now: now)
        }
    }

    private func noteCandidatePostFailure(_ error: Error, now: Date) {
        let mode = SelfService.enrollMode(afterPost: error)
        if mode != enrollment.mode { record("enroll: mode \(enrollment.mode) → \(mode) (\(Self.brief(error)))") }
        enrollment = EnrollmentStatus(mode: mode, expiresAt: nil)
        switch error {
        case RelayError.refused(_, let status) where status == 404:
            selfServiceUnsupported = true
        case RelayError.refused(let code, let status) where status == 409 && code == RelayErrorCode.deviceExists.rawValue:
            nextCandidatePostAt = .distantFuture
        default:
            nextCandidatePostAt = now.addingTimeInterval(SelfService.candidateRepostMargin)
            if ConnectionIssue.classify(error, taskCancelled: Task.isCancelled) == .unreachable { noteFailure(error) }
        }
    }

    /// 기록·알림용 짧은 오류 문구(릴레이 거부는 코드만, 비밀값 없음).
    nonisolated static func brief(_ error: Error) -> String {
        switch error {
        case RelayError.refused(let code, let status): return "\(status) \(code)"
        case MembershipError.noKeyPackage(let device): return "no key package for \(device)"
        case let refusal as DevicePolicyRefusal: return refusal.detail ?? refusal.code
        default: return "\(error)"
        }
    }

    /// 우편함(바퀴마다, 이 기기가 서명할 수 있을 때만): 내 actor 의 후보에서 이 세션에 무시한 것을 뺀다. 403 = 아직 활성 아님, 404 = 셀프서비스 없음.
    private func discoverCandidatesLocked(_ transport: RelayTransport) async throws {
        guard !selfServiceUnsupported, let actor = myActor, SelfService.canApprove(me, device: deviceId) else {
            if !candidates.isEmpty { candidates = [] }
            return
        }
        let list: DeviceCandidates
        do {
            list = try await transport.listDeviceCandidates(device: deviceId)
        } catch RelayError.refused(_, let status) where status == 404 {
            selfServiceUnsupported = true; publish(\.candidates, []); return
        } catch RelayError.refused(_, let status) where status == 403 {
            publish(\.candidates, []); return
        } catch RelayError.unauthorized {
            throw RelayError.unauthorized
        } catch {
            noteFailure(error); return
        }
        candidateRevision = list.policyRevision
        let rows = SelfService.candidates(in: list, actor: actor).filter { !dismissedCandidates.contains($0.deviceId) }
        for c in rows where !candidates.contains(where: { $0.deviceId == c.deviceId }) {
            record("candidate: \(c.deviceId) asks for approval (fingerprint \(c.fingerprint.prefix(8))…)")
        }
        if rows != candidates { candidates = rows }
    }

    /// 후보의 지문을 **이 기기에서** 공개키로 다시 계산한다(`policy_fingerprint`) — 릴레이가 전한 값과 다르면 `fingerprintMismatch`.
    /// 승인 시트가 비교 단계에 보일 값(릴레이 값을 그대로 믿지 않는다).
    func candidateFingerprint(_ candidateId: DeviceID) throws -> String {
        guard let candidate = candidates.first(where: { $0.deviceId == candidateId }) else { throw SelfServiceError.unknownCandidate }
        guard let engine else { throw SelfServiceError.notReady }
        let local = String(decoding: try engine.dispatch(.policyFingerprint, Data(candidate.signingKey.utf8)), as: UTF8.self)
        guard local == candidate.fingerprint else {
            record("candidate \(candidateId): fingerprint mismatch (relay \(candidate.fingerprint.prefix(8))… ≠ local \(local.prefix(8))…) — not approved")
            throw SelfServiceError.fingerprintMismatch
        }
        return local
    }

    /// 「이 지문이 맞습니다」: 지문을 다시 확인하고 `sign_approval` → `POST /v2/devices/approvals`. 409 stale_revision 이면 릴레이가 준 revision 으로
    /// 한 번 다시 서명한다. 성공하면 후보가 빠지고, /v2/me 를 새로 읽고, 내가 참여한 방들에 초대할 대기열을 적는다(`processSiblingInvitesLocked`).
    @discardableResult
    func approveCandidate(_ candidateId: DeviceID) async throws -> DevicePolicyCommit {
        try await serial.run {
            guard let transport = self.transport, let engine = self.engine else { throw SelfServiceError.notReady }
            guard let candidate = self.candidates.first(where: { $0.deviceId == candidateId }) else { throw SelfServiceError.unknownCandidate }
            let fingerprint = try self.candidateFingerprint(candidateId)
            var base = self.candidateRevision ?? self.me?.policyRevision
            for attempt in 0..<2 {
                guard let baseRevision = base, baseRevision >= 1 else { throw SelfServiceError.baseRevisionUnknown }
                let args = try SelfService.approvalArgs(candidate, baseRevision: baseRevision)
                let signature = try SelfService.signatureHex(framed: try engine.dispatch(.signApproval, try JSONEncoder().encode(args)))
                do {
                    // approved_by = 이 기기(self.deviceId), 대상 = 후보(candidateId).
                    let commit = try await transport.postDeviceApproval(
                        SelfService.approvalEvidence(args, signature: signature, fingerprint: fingerprint, approvedBy: self.deviceId))
                    self.record("candidate \(candidateId): approved → policy revision \(commit.revision) (approved_by \(commit.approvedBy))")
                    self.candidates.removeAll { $0.deviceId == candidateId }
                    self.notice = Strings.candidateApproved(candidateId)
                    self.meDue = true
                    try await self.refreshMeLocked(transport, force: true)
                    self.queueSiblingInvites(target: candidateId)
                    return commit
                } catch let refusal as DevicePolicyRefusal where refusal.code == RelayErrorCode.staleRevision.rawValue && attempt == 0 {
                    self.record("candidate \(candidateId): stale revision \(baseRevision) → \(refusal.revision.map { String($0) } ?? "?") — re-signing")
                    if let current = refusal.revision { base = current } else {
                        try await self.refreshMeLocked(transport, force: true)
                        base = self.me?.policyRevision
                    }
                } catch RelayError.unauthorized {
                    self.expireSession()
                    throw RelayError.unauthorized
                }
            }
            throw SelfServiceError.baseRevisionUnknown
        }
    }

    /// 「무시」: 이 세션에서는 보이지 않는다(우편함에는 TTL 까지 남아 다음 실행에 다시 보인다).
    func dismissCandidate(_ candidateId: DeviceID) {
        dismissedCandidates.insert(candidateId)
        candidates.removeAll { $0.deviceId == candidateId }
    }

    /// 「내 기기」의 승인 담당 지정/해제(E5): `sign_roles` → `POST /v2/devices/roles`. roles 는 완전한 정렬 목록. 409 stale_revision 이면
    /// /v2/me 를 다시 읽고(대상의 역할도 움직였을 수 있다) 한 번 다시 서명한다.
    @discardableResult
    func setRegistrar(_ targetId: DeviceID, grant: Bool) async throws -> DevicePolicyCommit {
        try await serial.run {
            guard let transport = self.transport, let engine = self.engine else { throw SelfServiceError.notReady }
            var base = self.me?.policyRevision
            for attempt in 0..<2 {
                guard let target = SelfService.record(of: self.me, device: targetId) else { throw SelfServiceError.unknownDevice }
                guard let baseRevision = base, baseRevision >= 1 else { throw SelfServiceError.baseRevisionUnknown }
                let args = try SelfService.rolesArgs(target, roles: SelfService.nextRoles(target.roles, grant: grant), baseRevision: baseRevision)
                let signature = try SelfService.signatureHex(framed: try engine.dispatch(.signRoles, try JSONEncoder().encode(args)))
                do {
                    let commit = try await transport.postDeviceRoles(SelfService.rolesEvidence(args, signature: signature, approvedBy: self.deviceId))
                    self.record("roles \(targetId) = \(args.roles) → policy revision \(commit.revision)")
                    self.meDue = true
                    try await self.refreshMeLocked(transport, force: true)
                    return commit
                } catch let refusal as DevicePolicyRefusal where refusal.code == RelayErrorCode.staleRevision.rawValue && attempt == 0 {
                    self.record("roles \(targetId): stale revision \(baseRevision) → \(refusal.revision.map { String($0) } ?? "?") — re-signing")
                    try await self.refreshMeLocked(transport, force: true)
                    base = refusal.revision ?? self.me?.policyRevision
                } catch RelayError.unauthorized {
                    self.expireSession()
                    throw RelayError.unauthorized
                }
            }
            throw SelfServiceError.baseRevisionUnknown
        }
    }

    func dismissSiblingNote(_ id: String) { siblingNotes.removeAll { $0.id == id } }

    private func addSiblingNote(_ id: String, _ text: String) {
        guard !siblingNotes.contains(where: { $0.id == id }) else { return }
        siblingNotes.append(SiblingNote(id: id, text: text))
    }

    /// 이 방 그룹의 현재 명단(기기 ID) — 초대 창 「이 대화방에 있는 사람」(오너 2026-11-19). 읽기만 한다(`RoomMembership.status`).
    /// 방 상태가 없거나 읽지 못하면 nil.
    func roomRoster(_ room: RoomID) -> [DeviceID]? {
        (try? membership(room).status())?.roster
    }

    /// 한 방의 초대 판정 입력(웹 `roomsView()`): 참여·정지·내 commit 대기·명단. 상태를 읽을 수 없으면 참여 안 함으로.
    private func roomView(_ record: RoomRecord) -> SelfService.RoomView {
        let status = (try? membership(record.room).status()) ?? RoomMembership.Status(joined: false, pending: false, roster: nil)
        return SelfService.RoomView(roomId: record.room, joined: status.joined, halted: record.haltedReason != nil, pending: status.pending, roster: status.roster)
    }

    /// 설정 「빠진 방 다시 찾기」(#616, 기본 켜짐).
    var siblingRescanEnabled: Bool { !deps.siblingRescan.isOff(device: deviceId) }

    func setSiblingRescanEnabled(_ on: Bool) {
        deps.siblingRescan.setOff(!on, device: deviceId)
        siblingRescanRevision += 1   // 설정 화면 갱신(@Published) — Linux 스모크의 Combine 대역에는 objectWillChange 가 없다
        record("sibling rescan \(on ? "on" : "off")")
    }

    /// #616 빠진 방 주기적 재탐색(오너 D1~D3, 웹 `rescanSiblings`): 최소 6시간마다 내 다른 활성 기기가 빠진 방을 형제 초대 대기열에 넣는다.
    /// commit 으로 내보낸 방(`LobbyStatus.excludedRooms`)은 건너뛰고, 그 필드가 없는 옛 릴레이면 그 기기는 재탐색하지 않는다(fail-closed).
    /// 방마다 초대 기기는 하나: 그 방의 내 기기 중 ID 최소가 바로, 나머지는 30분 뒤에도 빠져 있을 때만. 바퀴는 모든 방을 동기화한 뒤 여기에
    /// 오므로 명단은 최신이다(`RoomView.synced` 기본 true). 조회 실패는 이번 재탐색을 미룬다(다음 바퀴).
    private func rescanSiblingsLocked(_ transport: RelayTransport) async {
        guard !deps.siblingRescan.isOff(device: deviceId) else { return }
        let siblings = SiblingRescan.siblings(me: me, device: deviceId)
        guard !siblings.isEmpty else { return }
        let now = deps.clock()
        let state = deps.siblingRescan.load(device: deviceId)
        guard SiblingRescan.due(state, now: now) else { return }
        var excluded: [DeviceID: [RoomID]?] = [:]
        for target in siblings {
            do { excluded[target] = try await transport.lobbyStatus(device: target).excludedRooms }
            catch { record("sibling rescan: lobby status \(target) failed — \(Self.brief(error)); retry next round"); return }
        }
        let views = rooms.filter { $0.room != Strings.identityRoom && $0.room != LobbyKeyring.slot }.map(roomView)
        let turn = SiblingRescan.turn(rooms: views, device: deviceId, siblings: siblings, excluded: excluded, state: state, now: now)
        guard turn.ready else { return }
        deps.siblingRescan.save(turn.state, device: deviceId)
        let skipped = siblings.filter { (excluded[$0] ?? nil) == nil }
        if !skipped.isEmpty { record("sibling rescan: relay gave no excluded_rooms — skipped \(skipped.joined(separator: ","))") }
        guard !turn.enqueue.isEmpty else { return }
        var queue = deps.siblingQueue.load(device: deviceId)
        for item in turn.enqueue {
            queue = queue.enqueued(target: item.target, rooms: item.rooms, now: now, origin: SiblingRescan.origin)
            record("sibling rescan: \(item.target) missing from \(item.rooms.joined(separator: ","))")
        }
        deps.siblingQueue.save(queue, device: deviceId)
    }

    /// 승인 직후: 새 기기를 들일 방(내가 참여한·정지 아닌·명단에 없는 방)을 대기열에 적는다 — 초대 자체는 바퀴마다(`processSiblingInvitesLocked`).
    private func queueSiblingInvites(target: DeviceID) {
        let views = rooms.filter { $0.room != Strings.identityRoom && $0.room != LobbyKeyring.slot }.map(roomView)
        let targets = SelfService.siblingInviteRooms(views, target: target)
        guard !targets.isEmpty else { return }
        let queue = deps.siblingQueue.load(device: deviceId).enqueued(target: target, rooms: targets, now: deps.clock())
        deps.siblingQueue.save(queue, device: deviceId)
        record("sibling \(target): invite queue \(targets.joined(separator: ","))")
    }

    /// 다시 시도할 실패(다음 바퀴에): 상대의 키 패키지가 아직 없다(새 기기는 활성이 된 다음 바퀴에야 로비 키를 올린다) · 내 commit 확인 전 ·
    /// 방이 먼저 바뀜(409) · 릴레이에 닿지 않음. 그 밖(정책 거절 등)은 포기하고 🔔 에 남긴다.
    nonisolated static func isRetryableInviteError(_ error: Error) -> Bool {
        switch error {
        case MembershipError.noKeyPackage, MembershipError.ownCommitNotMerged, RelayError.cas, RelayError.network: return true
        case RelayError.refused(_, let status): return ConnectionIssue.isTransient(status: status)
        default: return error is CancellationError || error is URLError
        }
    }

    /// 형제 기기 초대 대기열(바퀴 끝): TTL(마지막 진행부터) 지난 항목은 🔔 에 알리고 버린다; 살아 있는 항목은 `SiblingInviteQueue.turn` —
    /// #616: 형제 기기의 로비 키 잔량(`lobbyStatus`)만큼만 방마다 `RoomMembership.invite`, 잔량 0 이면 시도 없이 기다리고(`recheckAt`), 다시 시도할
    /// 실패는 남기고, 그 밖의 실패는 🔔 에 남기고 버린다.
    private func processSiblingInvitesLocked(_ transport: RelayTransport) async throws {
        let queue = deps.siblingQueue.load(device: deviceId)
        guard !queue.isEmpty else { return }
        let now = deps.clock()
        let (live, expired) = queue.split(now: now)
        for e in expired {
            record("sibling \(e.target): gave up after \(Int(SelfService.siblingInviteTTL / 3600)) h without progress — \(e.rooms.joined(separator: ","))")
            // #616: 재탐색이 넣은 항목은 🔔 없이 — 다음 재탐색이 다시 시도한다.
            if e.origin != SiblingRescan.origin { addSiblingNote("sibling-expired:\(e.target)", Strings.siblingGaveUp(e.target, e.rooms)) }
        }
        var next: [SiblingInviteQueue.Entry] = []
        var rescannedDevices: Set<DeviceID> = [], rescannedRooms = 0
        for e in live {
            let turn = try await SiblingInviteQueue.turn(
                e, now: now,
                lobbyLive: { try? await transport.lobbyStatus(device: e.target).live },
                roomView: { room in self.rooms.first(where: { $0.room == room }).map(self.roomView) },
                invite: { room in try await self.membership(room).invite(target: e.target, sync: try self.syncEngine(room)) },
                isRetryable: Self.isRetryableInviteError,
                isNoKey: { if case MembershipError.noKeyPackage = $0 { return true } else { return false } })
            for room in turn.invited {
                record("sibling \(e.target): invited into \(room)")
                notice = Strings.siblingInvited(e.target, room)
            }
            if e.origin == SiblingRescan.origin, !turn.invited.isEmpty { rescannedDevices.insert(e.target); rescannedRooms += turn.invited.count }
            for failure in turn.failed {
                record("sibling \(e.target): invite into \(failure.room) failed (giving up) — \(Self.brief(failure.error))")
                if e.origin != SiblingRescan.origin {
                    addSiblingNote("sibling-failed:\(e.target):\(failure.room)", Strings.siblingInviteFailed(e.target, failure.room, Self.brief(failure.error)))
                }
            }
            if let entry = turn.entry {
                if let recheck = entry.recheckAt, recheck != e.recheckAt {
                    record("sibling \(e.target): no lobby key left — \(entry.rooms.count) room(s) wait for a replenish")
                }
                next.append(entry)
            }
        }
        deps.siblingQueue.save(SiblingInviteQueue(next), device: deviceId)
        if rescannedRooms > 0 {
            addSiblingNote("sibling-rescan:\(Int(now.timeIntervalSince1970))", Strings.siblingRescanned(devices: rescannedDevices.count, rooms: rescannedRooms))
        }
    }

    // MARK: - 푸시 (§12-D)

    /// `didRegisterForRemoteNotificationsWithDeviceToken` — 등록된 기기면 곧바로 릴레이에 올린다(아니면 ready 때).
    func pushTokenReceived(_ token: Data) async {
        push.tokenReceived(token)
        try? await serial.run {
            guard let transport = self.transport, self.isEnrolledPhase else { return }
            do { try await self.syncPushLocked(transport) } catch RelayError.unauthorized { self.expireSession() }
        }
        pushStatus = push.status
        // 첫 권한 허용 직후에는 전면 복귀가 없으므로 여기서 읽는다(#520).
        await refreshLockScreenPreview()
    }

    func pushTokenFailed(_ reason: String) {
        push.tokenFailed(reason)
        pushStatus = push.status
    }

    /// 앱이 전면일 때 온 푸시(D7): 시스템 알림은 억제했고 여기서 바로 동기화해 화면에 보인다.
    /// NSE 가 먼저 복호화했으면 동기화로는 새 행이 안 생기므로(커서가 이미 지났다) 화면 갱신 신호를 직접 올린다.
    func receivedWhileActive() async {
        await refresh()
        refreshRooms()
        // 방 목록만 다시 읽힌다(전역 신호). 열린 방은 `refreshLocked` 가 커서 변화(NSE 가 먼저 처리한 경우 포함)로 그 방 신호를 이미
        // 올렸다 — 여기서 방 신호까지 또 올리면 사진 한 장에 방 화면이 두 번 다시 읽히고 두 번 스크롤했다(#497).
        messagesRevision += 1
    }

    /// 배너 탭: 그 알림의 방을 열어 달라고 적어 둔다(열기는 화면 — `NotificationRoute`).
    func requestOpen(room: RoomID) { requestedRoom = room }
    func consumeRequestedRoom() { requestedRoom = nil }

    // MARK: - #934 「말로 입력」(Siri 받아쓰기 → 현재 방 작성창, 보내지 않음)

    /// 화면에 떠 있는 방 작성창에 넣어 달라는 요청 — 그 방 `RoomView` 가 커서 자리에 넣고 `consumeComposerInsert` 로 지운다.
    struct ComposerInsert: Equatable {
        let id = UUID()
        let room: RoomID
        let text: String
    }
    @Published private(set) var composerInsert: ComposerInsert?
    func consumeComposerInsert(_ id: UUID) { if composerInsert?.id == id { composerInsert = nil } }

    enum DictateResult: Equatable {
        case inserted(RoomID)
        case failed(String)
    }

    /// 단축어 「말로 입력」(App Intent, `openAppWhenRun`)이 부른다. 넣을 방(`ComposerDictation.target`)이 화면에 떠 있으면 그 작성창
    /// 커서 자리에 넣어 달라고 적고, 아니면 그 방 초안 끝에 붙인 뒤 그 방을 열어 달라고 적는다(방이 열릴 때 초안을 채운다).
    /// **보내지 않는다** — 송신 경로(`send`)를 타지 않으므로 MLS 상태·릴레이를 건드리지 않는다.
    func dictateIntoComposer(text: String) async -> DictateResult {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return .failed(Strings.dictateEmpty) }
        await bootstrap()
        if !isEnrolledPhase || awaitingFirstRound { await refresh() }
        guard isEnrolledPhase else { return .failed(Strings.notReady) }
        guard let room = ComposerDictation.target(visible: visibleRoom, last: localPrefs.lastRoom, known: rooms.map(\.room))
        else { return .failed(Strings.dictateNoRoom) }
        if visibleRoom == room {
            composerInsert = ComposerInsert(room: room, text: body)
        } else {
            localPrefs.setDraft(ComposerDictation.merged(draft: localPrefs.draft(for: room), text: body), for: room)
            requestOpen(room: room)
        }
        return .inserted(room)
    }

    private var isEnrolledPhase: Bool {
        switch phase { case .ready, .halted: return true; default: return false }
    }

    private func syncPushLocked(_ transport: RelayTransport) async throws {
        push.activate()
        try await push.syncIfNeeded(device: deviceId, transport: transport)
        publish(\.pushStatus, push.status)
    }

    private func expireSession() {
        credential = nil; transport = nil
        resetRuntime(.expire)
        phase = .needsLogin
        lastError = Strings.sessionExpired
    }

    // MARK: - 방 참여·만들기·초대 (§12-E: JoinRequestView · CreateRoomView · InviteView)

    /// 참여 요청·방 만들기·초대 버튼을 보일지: 등록이 끝나 `ready` 이고 전송이 있을 때만(정지·등록 대기 중에는 무의미하다).
    var canRequestJoin: Bool {
        if case .ready = phase { return transport != nil }
        return false
    }

    /// 참여 요청 화면이 미리 채우는 대화방 ID.
    var defaultRoom: RoomID { deps.defaultRoom }
    var agentRoster: AgentRoster { deps.agentRoster }

    /// 이 방에 키 패키지를 게시한다(상대가 초대할 수 있게). 방 목록에 바로 나타난다.
    func requestJoin(room: RoomID) async throws {
        try await serial.run {
            try await self.membership(room).publishKeyPackage()
            try self.ensureRoomRecord(room)
            self.rooms = try self.deps.messageStore.rooms()
        }
    }

    /// 로컬 그룹을 만든다. 릴레이의 방은 첫 초대 commit 이 만든다.
    func createRoom(room: RoomID) async throws {
        try await serial.run {
            try self.membership(room).createGroup()
            try self.ensureRoomRecord(room)
            self.rooms = try self.deps.messageStore.rooms()
        }
    }

    func invite(room: RoomID, target: DeviceID) async throws {
        try await serial.run {
            try await self.membership(room).invite(target: target, sync: try self.syncEngine(room))
        }
    }

    // MARK: - 송신

    /// 동기화 → encrypt → outbox(정확 바이트) → POST. 409 는 엔진이 1회 재암호화, 네트워크 실패는 pending 으로 남는다.
    @discardableResult
    func send(room: RoomID, text: String) async -> SendOutcome? {
        let pending = PendingOwn(room: room, kind: .text, body: text, attachment: nil)
        return await sendOwn(room: room, pending: pending, outgoing: enqueueOutgoing(pending)) { try await $0.send(text: text) }
    }

    /// #1143 A: 한 번만 보내기 — 평소 송신과 같은 경로지만, 릴레이가 받지 않았으면(보관 · 실패) 그 글을 버린다(`discard`). 알림 버튼의
    /// 결정은 나중에 저절로 다시 나가지 않는다(질문이 그 사이 바뀌었을 수 있어 중복 · 늦은 승인을 막는다). 받았으면 true.
    func sendOnce(room: RoomID, text: String) async -> Bool {
        let pending = PendingOwn(room: room, kind: .text, body: text, attachment: nil)
        let id = enqueueOutgoing(pending)
        let outcome = await sendOwn(room: room, pending: pending, outgoing: id) { try await $0.send(text: text) }
        switch outcome {
        case .sent?, .reconciled?:
            return true
        case .queued?, nil:
            await discard(outgoingId: id, room: room)
            return false
        }
    }

    /// 단축어 「에이전트에게 보내기」의 결과(화면 위임 1단계 — 텍스트).
    enum ShortcutSendResult: Equatable {
        /// 릴레이가 받았다(또는 이미 받은 글로 정리됨).
        case sent
        /// 릴레이에 닿지 않아 보관 — 연결되면 같은 바이트로 다시 보낸다.
        case queued
        /// 보내지 못했다(사유는 사람이 읽는 문장).
        case failed(String)
    }

    /// 단축어 송신 결과 + 릴레이가 준 내 글의 seq(답 기다리기의 기준). seq 는 `.sent` 이고 릴레이 확인을 받았을 때만 있다
    /// (이미 받은 글로 정리된 `.reconciled` 는 seq 를 모른다 — 그때는 답을 기다리지 않는다).
    struct ShortcutReceipt: Equatable {
        let result: ShortcutSendResult
        var seq: Int64? = nil
    }

    /// 단축어(App Intent, `openAppWhenRun`)가 부르는 송신: 앱 프로세스의 **같은 모델**로만 보낸다 — 새 작성자(확장)를 만들지 않아
    /// flock·`serial`·내 글 기록(`unconfirmed`→`recordOwn`)이 화면 송신과 똑같다. 앱이 막 떠서 아직 준비 전이면 시작과 한 바퀴
    /// 동기화를 기다린다. 보낸 뒤 그 방을 열어 달라고 적는다(답이 그 방으로 온다).
    func sendFromShortcut(room: RoomID, text: String) async -> ShortcutSendResult {
        await shortcutSend(room: room, text: text).result
    }

    /// `sendFromShortcut` 의 본체 — 「에이전트에게 묻기」(AskAgentIntent)는 돌려받은 seq 이후의 에이전트 답을 기다린다.
    func shortcutSend(room: RoomID, text: String) async -> ShortcutReceipt {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return ShortcutReceipt(result: .failed(Strings.shortcutEmpty)) }
        await bootstrap()
        // #836: 저장분으로 먼저 연 화면(`awaitingFirstRound`)도 종전처럼 첫 바퀴를 먼저 돈다 — 이 송신이 첫 동기화를 앞지르지 않게.
        if phase != .ready || awaitingFirstRound { await refresh() }
        guard case .ready = phase else { return ShortcutReceipt(result: .failed(Strings.notReady)) }
        guard rooms.contains(where: { $0.room == room }) else { return ShortcutReceipt(result: .failed(Strings.shortcutUnknownRoom(room))) }
        let outcome = await send(room: room, text: body)
        requestOpen(room: room)
        switch outcome {
        case .sent(_, let seq, _)?: return ShortcutReceipt(result: .sent, seq: seq)
        case .reconciled?: return ShortcutReceipt(result: .sent)
        case .queued?: return ShortcutReceipt(result: .queued)
        case nil:
            switch outgoing[room]?.last?.state {
            case .queued?: return ShortcutReceipt(result: .queued)
            case .failed(let reason)?: return ShortcutReceipt(result: .failed(reason))
            default: return ShortcutReceipt(result: .failed(Strings.outgoingFailed))
            }
        }
    }

    /// 「에이전트에게 묻기」가 답을 찾는 범위(내 글 seq 뒤 몇 건까지 볼지).
    static let replyScanLimit = 50
    /// 답 기다리기의 확인 간격(초). 앱이 전경이라 `runForeground`(watch)가 글을 저장소에 넣는다 — 여기서는 저장소만 본다(네트워크 없음).
    static let replyPollStep: TimeInterval = 0.5

    /// 방 `room` 에서 seq `after` 뒤에 온 글 가운데 `accept` 가 받는 **첫 에이전트 글**(text, 빈 글 제외). 없으면 nil. 저장소만 읽는다.
    /// #1142: Siri 질문은 `[음성]` 줄이 든 글만 받는다(`AgentAsk.isAnswer` — 이 파일은 Linux 스모크에 복사되고 `AgentAsk` 는 아니라서 주입받는다).
    func agentReply(room: RoomID, after seq: Int64, accept: (String) -> Bool = { _ in true }) -> String? {
        guard !suspended else { return nil }   // #701: 백그라운드에서는 DB 를 열지 않는다
        let records = (try? deps.messageStore.messages(room: room, after: seq, limit: Self.replyScanLimit)) ?? []
        return records.first { record in
            record.kind == .text && deps.agentRoster.isAgent(record)
                && !record.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && accept(record.body)
        }?.body
    }

    /// #1142 「답 들려줘」가 읽는 범위(방의 최신 몇 건).
    static let siriAnswerScan = 200

    /// 방의 최신 `limit` 건(seq 오름차순, 첨부 바이트 없이). 저장소만 읽는다 — #1142 「답 들려줘」(`AgentAsk.swift` 의 `latestSiriAnswer`)가 쓴다.
    /// 판정은 `AgentAsk` 쪽에 둔다(이 파일은 Linux 스모크에 복사되고 `AgentAsk` 는 복사되지 않는다).
    func recentRecords(room: RoomID, limit: Int) -> [MessageRecord] {
        guard !suspended else { return [] }   // #701: 백그라운드에서는 DB 를 열지 않는다
        if let loading = deps.messageStore as? AttachmentLoading,
           let heads = try? loading.messageHeadsTail(room: room, limit: limit) {
            return heads.map(\.record)
        }
        return Array(((try? deps.messageStore.messages(room: room, after: 0, limit: Int.max)) ?? []).suffix(limit))
    }

    /// 내 글(seq `after`) 뒤의 에이전트 답을 최대 `timeout` 초 기다린다. 시간 안에 오지 않으면 nil — 다시 보내지 않는다(중복 질문 방지).
    func awaitAgentReply(room: RoomID, after seq: Int64, timeout: TimeInterval,
                         accept: (String) -> Bool = { _ in true }) async -> String? {
        await Self.waitForReply(timeout: timeout, step: Self.replyPollStep, now: deps.uptime,
                                sleep: { seconds in _ = try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) },
                                poll: { self.agentReply(room: room, after: seq, accept: accept) })
    }

    /// 기다리기 순수 루프(시계·잠자기·확인을 주입 — 시험은 가짜 시계로 시간 초과 경로를 바로 돈다). 먼저 한 번 보고, 마감 전까지
    /// `step`(남은 시간보다 길면 남은 시간)씩 자고 다시 본다. 취소되면 마지막으로 한 번 보고 끝낸다.
    static func waitForReply(timeout: TimeInterval, step: TimeInterval, now: () -> TimeInterval,
                             sleep: (TimeInterval) async -> Void, poll: () -> String?) async -> String? {
        let deadline = now() + max(timeout, 0)
        while true {
            if let reply = poll() { return reply }
            let left = deadline - now()
            if left <= 0 || Task.isCancelled { return nil }
            await sleep(min(max(step, 0.01), left))
        }
    }

    // MARK: - #643 공유 확장 맡김

    /// 공유할 수 있는 방(목록 화면 순서, 정지된 방 제외)을 App Group 서버 스코프 defaults 에 써 둔다 — 공유 확장의 방 고르기 목록.
    /// 순서를 바꾸면 다음 동기화 바퀴(`rooms` 다시 읽기)에 반영된다.
    private func publishShareTargets() {
        let ids = ShareHandoff.targets(listedRooms, saved: localPrefs.roomOrder)
        guard ids != publishedShareTargets else { return }
        // #666: 목록에서 빠진 방(정지·탈퇴)은 공유 시트 추천에서도 내린다 — 추천 집합 = 확장의 방 목록.
        if let scope = shareScope {
            let retired = ShareSuggestions.retired(previous: publishedShareTargets ?? [], current: ids)
            if !retired.isEmpty { deps.shareSuggestions.delete(retired.map { ShareSuggestions.conversation(scope: scope, room: $0) }) }
        }
        publishedShareTargets = ids
        deps.shareTargets?.set(ids, forKey: ShareHandoff.targetsKey)
    }

    /// #666 대화 식별자의 스코프(= 서버 스코프 ID). 서버가 없으면 nil.
    private var shareScope: String? { deps.server.map { ServerScope(baseURL: $0.baseURL).id } }

    /// #666: 방을 열거나 보냈다 — 공유 시트 맨 윗줄 추천에 올린다(공유할 수 있는 방일 때만, 이름은 화면과 같은 `roomLabel`).
    private func donateShareSuggestion(_ room: RoomID) {
        guard let scope = shareScope, publishedShareTargets?.contains(room) == true else { return }
        deps.shareSuggestions.donate(ShareSuggestions.conversation(scope: scope, room: room), Strings.roomLabel(room))
    }

    /// 공유 확장이 맡긴 글·첨부를 보낸다(#643 D4) — 화면·단축어와 **같은 모델·같은 송신 경로**(`send`·`sendAttachment`)라
    /// flock·`serial`·내 글 기록·보관(「연결되면 보냅니다」)·실패(「다시 보내기」)가 같다. 시작(bootstrap 뒤)·전면 복귀·공유 알림(탭·앱 안 표시)·
    /// 준비 상태 전환(live)에서 부른다. 준비 전이면 맡김을 남긴다. 보내는 도중 준비 상태가 풀리면(로그아웃·정지) 못 보낸 부분만 되돌리고 멈춘다.
    /// 없어진 방의 맡김은 버리고 알린다. 다 보낸 맡김 수.
    @discardableResult
    func deliverPendingShares() async -> Int {
        guard let store = deps.shareStore, deps.server != nil, !deliveringShares else { return 0 }
        deliveringShares = true
        defer { deliveringShares = false }
        if !shareClaimsSwept {
            store.discardStaleClaims()
            shareClaimsSwept = true
        }
        guard let server = deps.server else { return 0 }
        let scope = ServerScope(baseURL: server.baseURL).id
        guard !store.pending(scope: scope, now: deps.clock()).isEmpty else { return 0 }
        // 알림을 눌러 차갑게 켜진 경우 시작 작업보다 먼저 올 수 있다 — 단축어처럼 시작과 한 바퀴를 기다린다.
        await bootstrap()
        // #836: 저장분으로 먼저 연 화면(`awaitingFirstRound`)도 종전처럼 첫 바퀴를 먼저 돈다 — 이 송신이 첫 동기화를 앞지르지 않게.
        if phase != .ready || awaitingFirstRound { await refresh() }
        var delivered = 0
        // 준비를 기다리는 동안 새로 맡겨졌을 수 있으니 다시 읽는다.
        for item in store.pending(scope: scope, now: deps.clock()) {
            guard case .ready = phase else { break }   // 남은 맡김은 그대로 다음 기회에
            // #669: 확장이 직접 보낸 조각(sent/queued/refused 표시)은 `claim` 이 빼고 준다 — 나머지만 보낸다. 전부 처리돼 있으면 빈 Item → finish.
            guard var remaining = store.claim(item.id) else { continue }
            guard rooms.contains(where: { $0.room == remaining.room }) else {
                lastError = Strings.shareRoomGone(remaining.room)
                store.finish(remaining.id)
                continue
            }
            var interrupted = false
            if let text = remaining.text {
                _ = await send(room: remaining.room, text: text)
                remaining.text = nil
            }
            while let name = remaining.files.first {
                guard case .ready = phase else { interrupted = true; break }
                if let data = try? Data(contentsOf: store.fileURL(remaining, name)) {
                    _ = await sendAttachment(room: remaining.room, data: data)
                } else {
                    lastError = Strings.shareFileUnreadable
                }
                remaining.files.removeFirst()
            }
            if interrupted {
                store.release(remaining)   // 못 보낸 파일만 되돌린다
                break
            }
            store.finish(remaining.id)
            deps.shareDelivered(remaining.id)
            requestOpen(room: remaining.room)
            delivered += 1
        }
        return delivered
    }

    /// 보내는 글을 목록 맨 아래에 바로 올린다(결과는 `sendOwn` 이 갱신).
    private func enqueueOutgoing(_ pending: PendingOwn) -> Int64 {
        let id = nextOutgoingId
        nextOutgoingId -= 1
        outgoing[pending.room, default: []].append(OutgoingMessage(
            id: id, room: pending.room, kind: pending.kind, body: pending.body, attachment: pending.attachment,
            createdAt: Date(), clientId: nil, state: .sending))
        bumpRevision(pending.room)
        return id
    }

    private func updateOutgoing(_ id: Int64, room: RoomID, _ change: (inout OutgoingMessage) -> Void) {
        guard var list = outgoing[room], let index = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[index])
        outgoing[room] = list
        bumpRevision(room)
    }

    private func removeOutgoing(id: Int64? = nil, clientId: String? = nil, room: RoomID) {
        guard var list = outgoing[room] else { return }
        let before = list.count
        list.removeAll { ($0.id == id && id != nil) || ($0.clientId == clientId && clientId != nil) }
        guard list.count != before else { return }
        outgoing[room] = list.isEmpty ? nil : list
        bumpRevision(room)
    }

    /// 「다시 보내기」: 실패한 글을 같은 내용으로 다시 보낸다(새 보내는 글로).
    func retry(outgoingId: Int64, room: RoomID) async {
        guard let failed = outgoing[room]?.first(where: { $0.id == outgoingId }) else { return }
        removeOutgoing(id: outgoingId, room: room)
        switch failed.kind {
        case .fileV2 where failed.attachment == nil:
            // #665 복원된 글(원본 없음): 설명자를 새 client_id 로 다시 보낸다 — blob 은 이미 올라가 있다.
            if let descriptor = failed.descriptor { _ = await resendFileV2(room: room, descriptor: descriptor, mime: failed.body) }
        case .attachment, .fileV2:
            if let data = failed.attachment { _ = await sendAttachment(room: room, data: data) }
        default:
            _ = await send(room: room, text: failed.body)
        }
    }

    /// 「삭제」(오너 요청 2026-12-07): 아직 나가지 않은 내 글(「연결되면 보냅니다」·「보내지 못함」)을 버린다 — 다시 보내지 않는다.
    /// 화면에서만 지우면 연결이 돌아왔을 때 `flushOutbox`(같은 바이트)·`resendUnsent`(평문)가 그대로 보내고, 재시작하면
    /// `restoreOwnPending` 이 되살린다. 그래서 `serial` 안에서(동기화 바퀴의 재전송과 겹치지 않게) 세 곳을 모두 치운다:
    /// outbox 항목은 닫고(reconciled — 재전송 대상인 pending 에서 빠진다), 기록 재료(own_pending)와 평문(`unconfirmed`)을 지운 뒤 말풍선을 뺀다.
    /// 「보내는 중」은 지우지 않는다(이미 릴레이로 가는 중일 수 있다). 차례를 기다리는 사이에 나가 버렸으면(`.sent` 가 말풍선을 거뒀다) 할 일이 없다.
    func discard(outgoingId: Int64, room: RoomID) async {
        guard let message = outgoing[room]?.first(where: { $0.id == outgoingId }), message.state != .sending else { return }
        do {
            try await serial.run { () async throws -> Void in
                guard let current = self.outgoing[room]?.first(where: { $0.id == outgoingId }), current.state != .sending else { return }
                if let clientId = current.clientId {
                    if try self.deps.outbox.entry(room: room, clientId: clientId)?.status == .pending {
                        try self.deps.outbox.mark(room: room, clientId: clientId, status: .reconciled)
                    }
                    try self.deps.ownPending?.removeOwnPending(room: room, clientId: clientId)
                    self.unconfirmed.removeValue(forKey: clientId)
                }
                self.removeOutgoing(id: outgoingId, room: room)
            }
        } catch {
            lastError = "\(error)"
        }
    }

    /// #665: 설명자만 남은 file-v2 글을 다시 보낸다(`RoomSyncEngine.resend(fileV2Descriptor:)`). 기록은 설명자 행(.fileV2).
    private func resendFileV2(room: RoomID, descriptor: Data, mime: String) async -> SendOutcome? {
        var pending = PendingOwn(room: room, kind: .fileV2, body: mime, attachment: nil)
        pending.stored = descriptor
        let id = enqueueOutgoing(pending)
        updateOutgoing(id, room: room) { $0.descriptor = descriptor }
        let sent = mime == AttachmentFormat.fallbackMime ? nil : mime
        return await sendOwn(room: room, pending: pending, outgoing: id, stored: { descriptor }) {
            try await $0.resend(fileV2Descriptor: descriptor, mime: sent)
        }
    }

    /// 첨부(≤256 KiB, 원본 바이트 그대로 — AttachmentFormat). 한도 초과는 암호화 전에 `lastError` 로 거절한다.
    @discardableResult
    func sendAttachment(room: RoomID, data: Data) async -> SendOutcome? {
        if deps.sendFileV2 { return await sendFileV2(room: room, data: data) }
        guard data.count <= AttachmentFormat.maxBytes else { lastError = Strings.attachmentTooLarge(data.count, limit: AttachmentFormat.maxBytes); return nil }
        let pending = PendingOwn(room: room, kind: .attachment, body: AttachmentFormat.sniffMime(data), attachment: data)
        return await sendOwn(room: room, pending: pending, outgoing: enqueueOutgoing(pending)) { try await $0.send(attachment: data) }
    }

    /// file-v2 첨부(#499 3단계, 스위치가 켜졌을 때만): 엔진이 새 키로 암호화·업로드한 뒤 설명자를 MLS 로 보낸다.
    /// 내 기록은 `.fileV2` 행(body = 내용으로 정한 MIME, attachment = 설명자) — 화면은 다른 기기와 같이 blob 을 받아 연다.
    /// 「다시 보내기」는 원본 바이트로 처음부터(새 키·새 blob — 업로드는 멱등이라 이전 blob 은 보존 기간 뒤 정리된다).
    private func sendFileV2(room: RoomID, data: Data) async -> SendOutcome? {
        guard (1...FileV2Format.maxFileBytes).contains(data.count) else { lastError = Strings.attachmentTooLarge(data.count, limit: FileV2Format.maxFileBytes); return nil }
        let mime = AttachmentFormat.sniffMime(data)
        // #647 ①: 사진이면 표시 방향 픽셀 크기를 설명자 w/h 힌트로 싣는다 — 받는 기기가 디코드 전에 말풍선을 최종 크기로 잡는다.
        // 헤더만 읽는다(ImageIO, 디코드 없음). 모르면(이미지 아님·범위 밖·Linux) 빼고 보낸다 — 보내기를 막지 않는다.
        let pixels = AttachmentFormat.isImage(mime: mime) ? ImagePixelSize.probe(data) : nil
        let pending = PendingOwn(room: room, kind: .fileV2, body: mime, attachment: data)
        let descriptor = DescriptorBox()
        return await sendOwn(room: room, pending: pending, outgoing: enqueueOutgoing(pending), stored: { descriptor.value }) { engine in
            let sent = try await engine.send(fileV2: data, mime: mime == AttachmentFormat.fallbackMime ? nil : mime,
                                             name: AttachmentFormat.sendName(data),
                                             width: pixels?.width, height: pixels?.height)
            descriptor.value = sent.descriptor
            return sent.outcome
        }
    }

    /// `sendOwn` 의 작업이 만든 설명자를 기록 쪽으로 넘기는 상자(메인 액터 위에서만 쓴다).
    private final class DescriptorBox { var value: Data? }

    /// 보내기 결과를 보내는 글(`outgoing`)에 반영한다: 받아 주면 빠지고 실제 기록이 잇는다 · 보관되면 「연결되면 보냅니다」 ·
    /// 실패하면 「보내지 못함」(사유) + 다시 보내기. 실패 사유는 말풍선에 있으므로 화면 위 `lastError` 로 겹쳐 보이지 않는다.
    private func sendOwn(room: RoomID, pending: PendingOwn, outgoing id: Int64, stored: () -> Data? = { nil },
                         _ operation: @escaping (RoomSyncEngine) async throws -> SendOutcome) async -> SendOutcome? {
        guard case .ready = phase else {
            updateOutgoing(id, room: room) { $0.state = .failed(Strings.notReady) }
            return nil
        }
        // #599: 줄 선 송신을 알린다 — 진행 중인 동기화 바퀴가 다음 방·단계 앞에서 `serial` 을 넘긴다. 차례가 오면 곧바로 내린다
        // (클로저 첫 줄 — 어떤 경로로 끝나도 남지 않는다. 남으면 바퀴가 매번 양보해 폴링이 쉬지 않고 돈다).
        sendsWaiting += 1
        do {
            let outcome = try await serial.run { () async throws -> SendOutcome in
                self.sendsWaiting = max(0, self.sendsWaiting - 1)
                return try await operation(try self.syncEngine(room))
            }
            noteSendTiming(room, syncEngines[room]?.lastSendTiming)   // #659
            var pending = pending
            if let value = stored() { pending.stored = value }
            switch outcome {
            case .sent(let clientId, let seq, _):
                unconfirmed[clientId] = pending
                removeOutgoing(id: id, room: room)
                try recordOwn(room: room, clientId: clientId, seq: seq)
                lastError = nil
                reconnecting = false
                donateShareSuggestion(room)   // #666
            case .queued(let clientId):
                // 릴레이에 닿지 않아 outbox 에 보관 — 연결되면 같은 바이트로 다시 보낸다(`recordOwn` 이 그때 지운다).
                unconfirmed[clientId] = pending
                updateOutgoing(id, room: room) { $0.clientId = clientId; $0.state = .queued }
                reconnecting = true
                donateShareSuggestion(room)   // #666
            case .reconciled:
                removeOutgoing(id: id, room: room)
                lastError = nil
                reconnecting = false
            }
            return outcome
        } catch SyncError.attachmentTooLarge(let size) {
            let limit = pending.kind == .fileV2 ? FileV2Format.maxFileBytes : AttachmentFormat.maxBytes
            updateOutgoing(id, room: room) { $0.state = .failed(Strings.attachmentTooLarge(size, limit: limit)) }
        } catch SyncError.halted(let reason) {
            updateOutgoing(id, room: room) { $0.state = .failed(Strings.outgoingFailed) }
            halt(reason: reason, room: room)
        } catch SyncError.registrationPending {
            updateOutgoing(id, room: room) { $0.state = .failed(Strings.outgoingFailed) }
            phase = .needsEnrollment
        } catch SyncError.notJoined {
            updateOutgoing(id, room: room) { $0.state = .failed(Strings.notJoined) }
        } catch SyncError.casRetryExhausted {
            // #1006: 종전에는 마지막 `catch` 가 오류 이름(`casRetryExhausted`)을 말풍선과 화면 위에 그대로 썼다. 사유는 말풍선에만 —
            // 어긋난 방(방금 한 동기화의 판정)이면 방 위 안내와 같은 원인을, 아니면 웹과 같은 「동기화 뒤 다시 시도」를 쓴다.
            let diverged = syncEngines[room]?.relayDiverged != nil
            updateOutgoing(id, room: room) { $0.state = .failed(Strings.sendCasExhausted(diverged: diverged)) }
        } catch EngineError.rejected(let reason) {
            updateOutgoing(id, room: room) { $0.state = .failed(Strings.sendRejected(reason)) }
        } catch RelayError.refused(let code, let status) where !ConnectionIssue.isTransient(status: status) {
            // #497 B: 릴레이의 영구 거절(413 용량 등) — 엔진이 outbox 항목을 닫았다. 사람이 읽는 사유로 말풍선에만(날것의 오류 대신).
            updateOutgoing(id, room: room) { $0.state = .failed(Strings.sendRejected("\(status) \(code)")) }
        } catch {
            // 릴레이에 닿지 않음(취소 포함): 글은 「연결되면 보냅니다」로 남기고, 연결이 돌아온 첫 동기화 뒤에 다시 보낸다
            // (`resendUnsentLocked` — outbox 에 들어가기 전에 실패한 글이라 앱이 직접 다시 보낸다).
            switch ConnectionIssue.classify(error, taskCancelled: Task.isCancelled) {
            case .cancelled, .unreachable:
                updateOutgoing(id, room: room) { $0.state = .queued }
                reconnecting = true
            case .other:
                updateOutgoing(id, room: room) { $0.state = .failed("\(error)") }
                lastError = "\(error)"
            }
        }
        return nil
    }

    /// #497 B: outbox 에 보관됐던 내 글이 닫혔다(reconciled — 방이 움직여 409, 또는 영구 거절). 종전에는 `.sent` 만 처리해
    /// 말풍선이 「연결되면 보냅니다」에 영원히 남았다. 평문을 쥐고 있으면(`unconfirmed`) clientId 를 떼어 「연결되면 보냅니다」(outbox 밖)로
    /// 되돌린다 — 이 바퀴 뒤 `resendUnsent` 가 새로 암호화해 한 번 보낸다. 그 송신이 다시 거절되면 `sendOwn` 이 「보내지 못함」으로
    /// 바꾸므로 되풀이되지 않는다. 평문이 없으면(재시작 뒤) 보일 말풍선도 없다.
    private func reopenReconciled(room: RoomID, clientId: String) throws {
        if let pending = unconfirmed.removeValue(forKey: clientId) {
            guard let id = outgoing[pending.room]?.first(where: { $0.clientId == clientId })?.id else { return }
            updateOutgoing(id, room: pending.room) { $0.clientId = nil; $0.state = .queued }
            try deps.ownPending?.removeOwnPending(room: room, clientId: clientId)
            return
        }
        // #665: 평문이 메모리에 없다(재시작 뒤) — 기록 재료로 되살린다. 재료도 없으면 보일 말풍선이 없다(종전).
        guard let store = deps.ownPending, let material = try store.ownPending(room: room, clientId: clientId) else { return }
        try store.removeOwnPending(room: room, clientId: clientId)
        if let id = outgoing[room]?.first(where: { $0.clientId == clientId })?.id {
            updateOutgoing(id, room: room) { $0.clientId = nil; $0.state = .queued }
        } else {
            appendRestored([material], keepClientId: false)
        }
    }

    /// #665: 지난 실행(또는 다른 프로세스, #664)이 남긴 내 글을 outbox 항목의 상태로 가려 말풍선으로 복원하고, 짝을 잃은 재료는 치운다.
    /// - pending → 「연결되면 보냅니다」(clientId 있음 — `flushOutbox` 가 같은 바이트로 보내고 `.sent` 가 거둔다)
    /// - reconciled → 「연결되면 보냅니다」(clientId 없음 — `resendUnsent` 가 새로 암호화해 보낸다), 재료는 새 송신이 새로 만든다
    /// - sent(기록 전에 죽어 seq 를 모름)·없음(장부에서 지워짐) → 포기(상대는 정상 수신 — 종전과 같다)
    /// 이 실행이 보낸 글(`unconfirmed`)은 메모리가 정본이라 건드리지 않는다.
    private func restoreOwnPending(_ room: RoomID) throws {
        guard let store = deps.ownPending else { return }
        var pending: [OwnPendingRecord] = []
        var reopened: [OwnPendingRecord] = []
        for material in try store.ownPending(room: room) where unconfirmed[material.clientId] == nil {
            let shown = (outgoing[room] ?? []).contains(where: { $0.clientId == material.clientId })
            switch try deps.outbox.entry(room: room, clientId: material.clientId)?.status {
            case .pending?:
                if !shown { pending.append(material) }
            case .reconciled?:
                try store.removeOwnPending(room: room, clientId: material.clientId)
                if let id = outgoing[room]?.first(where: { $0.clientId == material.clientId })?.id {
                    updateOutgoing(id, room: room) { $0.clientId = nil; $0.state = .queued }
                } else {
                    reopened.append(material)
                }
            case .sent?, nil:
                try store.removeOwnPending(room: room, clientId: material.clientId)
                if shown { removeOutgoing(clientId: material.clientId, room: room) }
            }
        }
        appendRestored(pending, keepClientId: true)
        appendRestored(reopened, keepClientId: false)
    }

    /// 복원된 글을 보내는 글 목록 **앞에**(지난 실행의 글이라 이 실행의 어떤 글보다 오래됐다) 보낸 순서로 끼운다.
    /// `keepClientId` = outbox 항목이 살아 있어 같은 바이트로 나갈 글(true) / 새로 암호화할 글(false — `resendUnsent` 대상).
    private func appendRestored(_ materials: [OwnPendingRecord], keepClientId: Bool) {
        guard !materials.isEmpty else { return }
        var restored: [OutgoingMessage] = []
        for material in materials.sorted(by: { $0.createdAt < $1.createdAt }) {
            let id = nextOutgoingId
            nextOutgoingId -= 1
            let isV2 = material.kind == .fileV2
            restored.append(OutgoingMessage(id: id, room: material.room, kind: material.kind, body: material.body,
                                            attachment: isV2 ? nil : material.attachment, createdAt: material.createdAt,
                                            clientId: keepClientId ? material.clientId : nil, state: .queued,
                                            descriptor: isV2 ? material.attachment : nil))
        }
        let room = materials[0].room
        outgoing[room] = restored + (outgoing[room] ?? [])
        bumpRevision(room)
    }

    /// 연결이 돌아왔다(동기화 성공): outbox 에 못 들어가고 「연결되면 보냅니다」로 남은 글을 같은 내용으로 다시 보낸다.
    /// outbox 에 있는 글(`clientId` 있음)은 `flushOutbox` 가 같은 바이트로 보내므로 여기서 건드리지 않는다.
    private func resendUnsent() async {
        let due = outgoing.values.flatMap { $0 }.filter { $0.state == .queued && $0.clientId == nil }
        for message in due {
            await retry(outgoingId: message.id, room: message.room)
        }
    }

    // MARK: - 화면용 읽기

    /// 화면 쪽 오류(첨부 읽기 실패 등)를 같은 자리(`lastError`)에 보인다.
    func noteError(_ message: String) { lastError = message }

    /// 화면이 엔진의 공개 정보(공개키)만 읽는 좁은 창. 키 자체는 노출하지 않는다.
    func engineForUI() -> MlsEngine? { engine }

    /// 타임라인 1행: 첨부 본체는 빼고(`record.attachment == nil`) 크기만. 본체는 `attachment(room:seq:)` 로 화면이 보일 때 읽는다(#364).
    struct TimelineItem: Equatable, Identifiable {
        let record: MessageRecord
        let attachmentBytes: Int
        /// 보내는 글이면 그 상태(실제 기록은 nil). seq 는 음수.
        var outgoing: OutgoingState? = nil
        var id: Int64 { record.seq }
    }

    /// 보내는 글을 타임라인 항목으로(실제 기록 뒤에 이어 붙인다).
    private func outgoingItems(room: RoomID) -> [TimelineItem] {
        (outgoing[room] ?? []).map { message in
            TimelineItem(record: MessageRecord(room: room, seq: message.id, senderDevice: deviceId, clientId: message.clientId ?? "",
                                               kind: message.kind, body: message.body, attachment: nil,
                                               receivedAt: message.createdAt, decryptedBy: .app),
                         attachmentBytes: message.attachment?.count ?? 0, outgoing: message.state)
        }
    }

    func messages(room: RoomID) -> [TimelineItem] {
        storedMessages(room: room) + outgoingItems(room: room)
    }

    /// 타임라인 창 = 방의 **최신** N건(#469 는 500). 종전 `after: 0, limit: 500` 은 가장 오래된 500건이라 501번째부터
    /// — 내가 방금 보낸 글도 — 화면에 오르지 않았다(웹 `history-store.list` 와 같은 "최신 N건"으로 맞춤).
    /// #497 A5: 500 → 120. build 54 오너 기록: 진입 뒤 20초 동안 내용 높이가 46730→28351 로 계속 줄었다 — LazyVStack 이 미배치 460행의
    /// 추정치를 거듭 재계산한 것(그때마다 바닥 앵커가 자리를 다시 잡는다). 창을 줄이면 추정 대상이 1/5 로 준다. 과거 글은 #472 페이징.
    /// #497 A6: `TimelineTail.rows` 가 이 값과 같다 — 기본 창은 전부 실제 높이(lazy 아님)로 그려 미배치 행 추정치가 아예 없다.
    static let timelineLimit = 120
    /// #472: 위로 끝까지 올라오면 창을 이만큼 넓혀 과거 글을 더 읽는다(저장소 API 추가 없이 `messageHeadsTail(limit:)` 의 창만 키운다).
    static let olderPage = 120
    /// 방별 타임라인 창(행 수). 기본 `timelineLimit`; `loadOlder` 가 넓히고 `resetTimelineWindow` 가 되돌린다(방을 나갈 때).
    private var timelineWindows: [RoomID: Int] = [:]
    /// 마지막 읽기가 창보다 적게 돌아온 방 = 가장 오래된 행까지 다 올렸다 — 더 읽을 것이 없다.
    private var timelineExhausted: Set<RoomID> = []

    func timelineWindow(room: RoomID) -> Int { timelineWindows[room] ?? Self.timelineLimit }

    /// 아직 위에 더 읽을 글이 있는가(마지막 `messages(room:)` 읽기 기준). 방을 한 번도 읽지 않았으면 true.
    func canLoadOlder(room: RoomID) -> Bool { !timelineExhausted.contains(room) }

    /// 창을 한 페이지 넓힌다. 다음 `messages(room:)` 가 더 오래된 행을 앞에 붙여 돌려준다. 더 읽을 것이 없으면 false(창 불변).
    /// `messagesRevision` 은 올리지 않는다 — 그 경로는 "새 글 → 최하단" 이라 과거 읽기에서 화면이 튀면 안 된다(RoomView 가 직접 다시 읽는다).
    @discardableResult
    func loadOlder(room: RoomID) -> Bool {
        guard canLoadOlder(room: room) else { return false }
        timelineWindows[room] = timelineWindow(room: room) + Self.olderPage
        return true
    }

    /// 방을 나가면 창을 기본으로 되돌린다(다음 진입은 다시 최신 500건, 폴링마다 큰 창을 읽지 않는다).
    func resetTimelineWindow(room: RoomID) {
        timelineWindows[room] = nil
        timelineExhausted.remove(room)
    }

    // MARK: 답을 기다리는 질문

    /// 방마다 마지막으로 센 열린 질문 수와 그때의 방 신호. 방 머리는 글자를 칠 때마다 다시 그려지므로 글이 바뀐 방만 다시 읽는다.
    private var turnCounts: [RoomID: (revision: Int, count: Int)] = [:]

    /// 방의 열린 질문(AGENT-CHOICES §10.6). `records` 는 그 방의 `messages(room:)` 이다. 플릿 알림 ok/hold 도 답할 카드다(§6.1).
    func openTurns(room: RoomID, in records: [MessageRecord]) -> [AgentChoices.OpenTurn] {
        let open = AgentChoices.openTurns(records, roster: agentRoster, myDevice: deviceId, serviceActors: Set(Strings.serviceNames.keys))
        // 백그라운드에서 받은 것은 옛 글일 수 있어 적어 두지 않는다(#701).
        if !suspended { turnCounts[room] = (roomRevision(room), open.count) }
        return open
    }

    /// 이 방 말고 다른 방에서 답을 기다리는 질문 수 — 방 머리의 뒤로 단추 옆에 보인다. 목록의 「답변 필요」처럼 멈춘 방은 세지 않는다.
    func turnsElsewhere(than room: RoomID) -> Int {
        listedRooms.reduce(0) { sum, other in
            guard other.room != room, other.haltedReason == nil else { return sum }
            if let known = turnCounts[other.room], known.revision == roomRevision(other.room) { return sum + known.count }
            return sum + openTurns(room: other.room, in: messages(room: other.room).map(\.record)).count
        }
    }

    private func storedMessages(room: RoomID) -> [TimelineItem] {
        // #701: 백그라운드에서 화면이 다시 그려지면(메인 스레드) DB 를 읽지 않고 마지막에 읽은 그대로.
        if suspended { return timelineSnapshots[room] ?? [] }
        let window = timelineWindow(room: room)
        let items: [TimelineItem]
        if let loading = deps.messageStore as? AttachmentLoading,
           let heads = try? loading.messageHeadsTail(room: room, limit: window) {
            items = heads.map { TimelineItem(record: $0.record, attachmentBytes: $0.attachmentBytes) }
        } else {
            // 지연 로딩을 모르는 저장소(동결 `MessageStore` 만): 종전처럼 BLOB 포함으로 읽되 뒤 N 건만 올린다.
            let all = (try? deps.messageStore.messages(room: room, after: 0, limit: Int.max)) ?? []
            items = all.suffix(window).map { r in
                TimelineItem(record: MessageRecord(room: r.room, seq: r.seq, senderDevice: r.senderDevice, clientId: r.clientId, kind: r.kind,
                                                   body: r.body, attachment: nil, receivedAt: r.receivedAt, decryptedBy: r.decryptedBy),
                             attachmentBytes: r.attachment?.count ?? 0)
            }
        }
        // 창보다 적게 왔다 = 저장소의 가장 오래된 행까지 올렸다(#472).
        if items.count < window { timelineExhausted.insert(room) } else { timelineExhausted.remove(room) }
        timelineSnapshots[room] = items
        return items
    }

    /// 첨부 본체(≤ `AttachmentFormat.maxBytes`). 말풍선이 보일 때 한 번 읽는다.
    func attachment(room: RoomID, seq: Int64) -> Data? {
        if let loading = deps.messageStore as? AttachmentLoading { return try? loading.attachment(room: room, seq: seq) }
        return (try? deps.messageStore.messages(room: room, after: seq - 1, limit: 1))?.first { $0.seq == seq }?.attachment
    }

    /// file-v2 설명자(#499) — `.fileV2` 행의 attachment 칸. **파일 키가 들어 있다** — 화면·공유에 쓰지 않고 `fileV2Bytes` 만 쓴다.
    func fileV2Descriptor(room: RoomID, seq: Int64) -> FileV2Format.Descriptor? {
        guard let data = attachment(room: room, seq: seq) else { return nil }
        return try? FileV2Format.parseDescriptor(data)
    }

    /// file-v2 첨부를 연다: 설명자 → `GET /v2/rooms/{room}/blobs/{blob}?device=<나>` → 길이·sha256·GCM·크기 검증(FILE-V2.md §4-3).
    /// 파일 바이트는 기기 이력에 보관하지 않는다(다시 볼 때 다시 받는다, §4-2). 실패는 던진다 — 말풍선이 「열 수 없음 — 다시 시도」.
    func fileV2Bytes(room: RoomID, seq: Int64) async throws -> Data {
        guard let descriptor = fileV2Descriptor(room: room, seq: seq) else { throw FileV2Format.Rejected(reason: "descriptor") }
        guard let transport, !deviceId.isEmpty else { throw RelayError.unauthorized }
        let ciphertext = try await transport.getBlob(room: room, device: deviceId, id: descriptor.blob)
        // 최대 50 MiB 해시·복호화는 메인 스레드 밖에서.
        return try await Task.detached(priority: .userInitiated) { try FileV2Format.open(ciphertext, descriptor) }.value
    }

    // MARK: - 방 순서 동기화 (#715 room-order v1)

    /// 목록 화면이 보이거나 당겨서 새로고침했다 — 방 순서를 다시 물을 때가 됐으면(≥60초) 묻는다.
    func requestRoomOrderSync() {
        roomOrderDue = true
        syncRoomOrderIfDue()
    }

    /// 목록 화면의 순서 바꾸기(끌기 · ▲▼ · 「맨 위로 고정」): 로컬에 바로 저장하고(화면은 곧바로 바뀐다) 릴레이에 올린다
    /// (`PUT base_revision = 마지막으로 본 revision`, 규칙 2). 아직 revision 을 모르면 다음 GET 뒤에 올린다. 404 릴레이면 로컬만.
    func setRoomOrder(_ ids: [RoomID]) {
        localPrefs.setOrder(ids)
        let action = roomOrderSync.reordered(saved: localPrefs.roomOrder, rooms: listedRooms.map(\.room))
        runRoomOrder(action)
        if roomOrderSync.revision == nil { requestRoomOrderSync() }
    }

    /// 지금 묻는다: 전송·기기 ID 가 있고, 준비(또는 정지 표시) 상태이고, 릴레이에 닿고, 앞으로(백그라운드 아님) — 그리고 판정기가 허락할 때
    /// (404 아님 · 왕복 없음 · 마지막 GET 뒤 60초). 결과는 판정기가 정한다: 채택(revision > 0) · 시드(revision 0 + 로컬 사용자 순서) · 올리기.
    private func syncRoomOrderIfDue() {
        guard roomOrderDue, let transport, !deviceId.isEmpty, !reconnecting, !suspended else { return }
        switch phase { case .ready, .halted: break; default: return }
        guard roomOrderSync.beginFetch(now: deps.clock()) else { return }
        roomOrderDue = false
        let device = deviceId, session = roomOrderSession
        roomOrderTask = Task {
            do {
                let server = try await transport.roomOrder(device: device)
                guard self.roomOrderSession == session else { return }   // 그 사이 로그아웃·재로그인·서버 전환
                self.runRoomOrder(self.roomOrderSync.fetched(server, saved: self.localPrefs.roomOrder, rooms: self.listedRooms.map(\.room)))
            } catch {
                guard self.roomOrderSession == session else { return }
                self.roomOrderFailed(error, route: "GET")
            }
        }
    }

    private func runRoomOrder(_ action: RoomOrderSync.Action) {
        switch action {
        case .none:
            return
        case .adopt(let rooms):
            localPrefs.setOrder(rooms)
            record("room-order: adopted relay order r\(roomOrderSync.revision ?? 0) (\(rooms.count) rooms)")
        case .put(let rooms, let base):
            guard let transport, !deviceId.isEmpty else { roomOrderSync.failed(.transient); return }
            let device = deviceId, session = roomOrderSession
            roomOrderTask = Task {
                do {
                    let result = try await transport.putRoomOrder(device: device, rooms: rooms, baseRevision: base)
                    guard self.roomOrderSession == session else { return }
                    if case .conflict(let server) = result { self.record("room-order: 409 base r\(base) → relay r\(server.revision)") }
                    else if base == 0 { self.record("room-order: seeded relay with this device's order (\(rooms.count) rooms)") }
                    self.runRoomOrder(self.roomOrderSync.putFinished(result, saved: self.localPrefs.roomOrder, rooms: self.listedRooms.map(\.room)))
                } catch {
                    guard self.roomOrderSession == session else { return }
                    self.roomOrderFailed(error, route: "PUT")
                }
            }
        }
    }

    /// 404 → 이 세션은 로컬만(다시 묻지 않는다) · 400 → 그 변경은 버림 · 그 밖(닿지 않음 등) → 다음 주기(≥60초)에 다시. 화면에는 올리지 않는다.
    private func roomOrderFailed(_ error: Error, route: String) {
        let failure = RoomOrderSync.Failure.classify(error)
        roomOrderSync.failed(failure)
        switch failure {
        case .unsupported: record("room-order: relay has no room-order route (404) — local order only this session")
        case .rejected: record("room-order: \(route) rejected: \(error)")
        case .transient: roomOrderDue = true
        }
    }

    private func resetRoomOrderSync() {
        roomOrderTask?.cancel(); roomOrderTask = nil
        roomOrderSession += 1
        roomOrderSync = RoomOrderSync()
        roomOrderDue = true
    }

    /// 테스트: 이어지는 방 순서 왕복(GET → PUT → …)이 다 끝날 때까지 기다린다.
    func roomOrderSettled() async {
        var last: Task<Void, Never>?
        while let task = roomOrderTask, task != last {
            await task.value
            last = task
        }
    }

    // MARK: - 사람 닉네임 (#1077 nickname v1 — 판정은 Core `NicknameSync`, 이름 규칙은 Strings+Names `PersonNames`)

    /// 「이름 바꾸기」 결과 — 설정 화면이 문구로 바꾼다(`Strings.nicknameOutcome`, 웹 `strings.nickname` 과 같은 문장).
    enum NicknameSaveResult: Equatable, Sendable {
        /// 저장했다(그 닉네임).
        case saved(String)
        /// 기본 이름으로 되돌렸다(이제 보이는 기본 이름).
        case reset(String)
        /// 이름 규칙에 맞지 않다 — 보내지 않았다.
        case problem(Nickname.Problem)
        /// 다른 참여자(에이전트·알림 봇·다른 사람)의 이름과 겹친다 — 보내지 않았다. 값은 그 이름.
        case taken(String)
        /// 릴레이가 받지 않았거나 닿지 않았다.
        case failed(NicknameSync.SaveFailure)
    }

    /// 화면·알림이 쓰는 이름 규칙 — 지금 닉네임 표 + 봇 주인 표(v1.1) + 이 빌드의 에이전트 actor(`FC_AGENT_ACTORS`). 사람은 닉네임,
    /// 봇은 주인 표에 있을 때만 주인이 정한 닉네임을 쓴다.
    var personNames: PersonNames {
        PersonNames(nicknames: nicknames, owners: nicknameOwners, agentActors: deps.agentRoster.actors)
    }

    /// 설정 「이름」: 이 기기 사용자(actor). nil = 아직 이름을 고르지 않았다.
    var nicknameActor: String? { myActor }

    /// 설정 「이름」: 지금 보이는 내 이름(닉네임 → 기본 표 → actor).
    var myName: String? { myActor.map { personNames.person($0) } }

    /// 내 이름이 릴레이 닉네임이다 — 바꾸기 시트가 지금 값을 채우고 「기본 이름으로」를 보인다.
    var hasCustomNickname: Bool { myActor.map { nicknames[$0] != nil } ?? false }

    /// 「저장」: 앞뒤 공백을 걷고 이름 규칙(`Nickname.problem`)·겹침(`PersonNames.takenBy`)을 본 뒤 `PUT /v2/me/nickname`(GET 과 한 줄).
    /// 성공하면 응답 actor 의 칸을 바로 바꾸고 캐시에 쓴다(다른 기기는 다음 GET 에서).
    func saveNickname(_ input: String) async -> NicknameSaveResult {
        let value = Nickname.normalize(input)
        if let problem = Nickname.problem(value) { return .problem(problem) }
        guard let actor = myActor else { return .failed(.rejected("no actor")) }
        if let taken = personNames.takenBy(value, selfActor: actor) { return .taken(taken) }
        return await putNickname(value)
    }

    /// 「기본 이름으로」: `nickname: ""` — 릴레이가 내 칸을 지우고, 이름은 기본 표 → actor 로 돌아간다.
    func resetNickname() async -> NicknameSaveResult {
        await putNickname("")
    }

    private func putNickname(_ value: String) async -> NicknameSaveResult {
        if nicknameSync.unsupported { return .failed(.unsupported) }
        guard let transport, !deviceId.isEmpty else { return .failed(.network("not logged in")) }
        let device = deviceId, session = nicknameSession
        return await nicknameRun { () -> NicknameSaveResult in
            guard self.nicknameSession == session else { return .failed(.network("session ended")) }
            do {
                let result = try await transport.putNickname(device: device, nickname: value)
                guard self.nicknameSession == session else { return .failed(.network("session ended")) }
                switch self.nicknameSync.putFinished(result, nickname: value, current: self.nicknames) {
                case .success(let saved):
                    self.adoptNicknames(saved.table)
                    self.record(value.isEmpty ? "nickname: reset to the built-in name" : "nickname: saved")
                    return value.isEmpty ? .reset(self.personNames.person(saved.actor)) : .saved(value)
                case .failure(let failure):
                    self.record("nickname: PUT refused: \(failure)")
                    return .failed(failure)
                }
            } catch {
                guard self.nicknameSession == session else { return .failed(.network("session ended")) }
                let failure = self.nicknameSync.putFailed(error)
                if failure == .unsupported {
                    self.publish(\.nicknamesUnsupported, true)
                    self.record("nickname: relay has no nickname route (PUT 404) — built-in names only this session")
                }
                return .failed(failure)
            }
        }.value
    }

    // MARK: 내 에이전트 (#1077 v1.1 봇 닉네임은 봇 주인이 — 웹 app.js `openBotNickname`·nicknames.js `saveOwned`)

    /// 설정 「내 에이전트」: 내가 주인인 봇 actor(봇 주인 표, actor 순). 릴레이가 닉네임을 모르면(404) 없다 — 웹처럼 칸 자체가 안 보인다.
    var myBots: [String] { nicknamesUnsupported ? [] : personNames.ownedBots(of: myActor) }

    /// 「내 에이전트」 행·시트: 지금 보이는 봇 이름(주인이 정한 이름 → 고정 이름).
    func botName(_ actor: String) -> String { personNames.bot(actor) }

    /// 그 봇 이름이 릴레이 닉네임이다 — 시트가 지금 값을 채우고 「기본 이름으로」를 보인다(웹 `custom`).
    func hasCustomBotNickname(_ actor: String) -> Bool { nicknames[actor] != nil }

    /// 「저장」(봇): 사람 닉네임과 같은 규칙·겹침 검사 — 겹침의 「자기」는 그 봇이라 그 봇의 고정 이름은 겹침이 아니다 — 뒤
    /// `PUT /v2/actors/{actor}/nickname`(GET·내 PUT 과 한 줄). 성공하면 그 봇의 칸을 바로 바꾸고 캐시에 쓴다.
    func saveBotNickname(_ actor: String, _ input: String) async -> NicknameSaveResult {
        let value = Nickname.normalize(input)
        if let problem = Nickname.problem(value) { return .problem(problem) }
        if let taken = personNames.takenBy(value, selfActor: actor) { return .taken(taken) }
        return await putBotNickname(actor, value)
    }

    /// 「기본 이름으로」(봇): `nickname: ""` — 이름은 그 봇의 고정 이름으로 돌아간다.
    func resetBotNickname(_ actor: String) async -> NicknameSaveResult {
        await putBotNickname(actor, "")
    }

    /// 주인 경로 PUT. 403 `not_owner` → `.failed(.notOwner)`, 404(주인 경로 없는 릴레이) → `.failed(.unsupported)` — 어느 것도 사람
    /// 닉네임 동기화를 끄지 않는다(`nicknamesUnsupported` 는 그대로).
    private func putBotNickname(_ actor: String, _ value: String) async -> NicknameSaveResult {
        if nicknameSync.unsupported { return .failed(.unsupported) }
        guard let transport, !deviceId.isEmpty else { return .failed(.network("not logged in")) }
        let device = deviceId, session = nicknameSession
        return await nicknameRun { () -> NicknameSaveResult in
            guard self.nicknameSession == session else { return .failed(.network("session ended")) }
            do {
                let result = try await transport.putActorNickname(device: device, actor: actor, nickname: value)
                guard self.nicknameSession == session else { return .failed(.network("session ended")) }
                switch self.nicknameSync.ownedPutFinished(result, actor: actor, nickname: value, current: self.nicknames) {
                case .success(let saved):
                    self.adoptNicknames(saved.table)
                    self.record(value.isEmpty ? "nickname: bot \(actor) reset to the built-in name" : "nickname: bot \(actor) saved")
                    return value.isEmpty ? .reset(PersonNames.botDefaultName(actor)) : .saved(value)
                case .failure(let failure):
                    self.record("nickname: bot PUT refused: \(failure)")
                    return .failed(failure)
                }
            } catch {
                guard self.nicknameSession == session else { return .failed(.network("session ended")) }
                let failure = self.nicknameSync.ownedPutFailed(error)
                self.record("nickname: bot PUT failed: \(failure)")
                return .failed(failure)
            }
        }.value
    }

    /// 지금 묻는다: 전송·기기 ID 가 있고, 준비(또는 정지 표시) 상태이고, 릴레이에 닿고, 앞으로(백그라운드 아님) — 그리고 판정기가 허락할 때
    /// (404 아님 · 마지막 GET 뒤 60초). 동기화 바퀴가 방 목록을 다시 읽을 때마다 부른다(웹: 목록 새로고침마다 `pull()`, 간격은 판정기가).
    private func syncNicknamesIfDue() {
        guard let transport, !deviceId.isEmpty, !reconnecting, !suspended else { return }
        switch phase { case .ready, .halted: break; default: return }
        guard nicknameSync.beginFetch(now: deps.clock()) else { return }
        let device = deviceId, session = nicknameSession
        nicknameRun { () -> Void in
            guard self.nicknameSession == session else { return }
            do {
                let list = try await transport.nicknames(device: device)
                guard self.nicknameSession == session else { return }   // 그 사이 로그아웃·재로그인·서버 전환
                // v1.1: 봇 주인 표도 통째로(없으면 빈 표) — 닉네임 표가 같아도 주인 표만 바뀌면 봇 이름이 달라지므로 게시한다.
                if let owners = self.nicknameSync.fetchedOwners(list, current: self.nicknameOwners) {
                    self.adoptNicknameOwners(owners)
                    self.record("nickname: adopted bot owners (\(owners.count) bots)")
                }
                if let table = self.nicknameSync.fetched(list, current: self.nicknames) {
                    self.adoptNicknames(table)
                    self.record("nickname: adopted relay table (\(table.count) people)")
                }
            } catch {
                guard self.nicknameSession == session else { return }
                switch self.nicknameSync.fetchFailed(error) {
                case .unsupported:
                    self.publish(\.nicknamesUnsupported, true)
                    self.record("nickname: relay has no nickname route (404) — built-in names only this session")
                case .transient:
                    self.record("nickname: GET failed (next cycle, ≥60 s): \(error)")
                }
            }
        }
    }

    /// 새 닉네임 표를 쓴다: 화면(게시 → 이름이 보이는 곳이 다시 그린다) + App Group 캐시(NSE 알림 제목·다음 시작). 같으면 아무것도 하지 않는다.
    /// 캐시를 쓰는 곳은 여기 하나(메인 액터) — NSE·공유 확장은 읽기만 한다.
    private func adoptNicknames(_ table: [String: String]) {
        guard table != nicknames else { return }
        nicknames = table
        SharedStorage.writeNicknames(table, to: deps.nicknameCache)
    }

    /// #1077 v1.1: 새 봇 주인 표를 쓴다 — 화면(게시) + App Group 캐시(NSE 알림 제목·다음 시작). 같으면 아무것도 하지 않는다. 쓰는 곳은 여기 하나.
    private func adoptNicknameOwners(_ owners: [String: String]) {
        guard owners != nicknameOwners else { return }
        nicknameOwners = owners
        SharedStorage.writeNicknameOwners(owners, to: deps.nicknameCache)
    }

    /// GET·PUT 을 한 줄로 세운다: 앞 왕복이 끝난 뒤 시작한다(결과는 반환 Task 로).
    @discardableResult
    private func nicknameRun<T: Sendable>(_ operation: @escaping @MainActor () async -> T) -> Task<T, Never> {
        let previous = nicknameTail
        let task = Task { @MainActor () async -> T in
            await previous?.value
            return await operation()
        }
        nicknameTail = Task { _ = await task.value }
        return task
    }

    /// 로그인·로그아웃·서버 전환: 새 판정기(404 기억·간격을 버린다). 표는 그대로 둔다(같은 서버 — 서버 전환은 `rebind` 가 새 스코프 캐시로).
    private func resetNicknameSync() {
        nicknameSession += 1
        nicknameSync = NicknameSync()
        publish(\.nicknamesUnsupported, false)
    }

    /// 테스트: 줄에 선 닉네임 왕복이 다 끝날 때까지 기다린다.
    func nicknamesSettled() async {
        var last: Task<Void, Never>?
        while let task = nicknameTail, task != last {
            await task.value
            last = task
        }
    }

    // MARK: - 링크 미리보기 (#683 2단계 — 캐시·카드는 앱 전용 `LinkPreviewStore`/`LinkPreviewCard`)

    /// #690: 이 세션의 사이트 목록을 한 번 묻는다(`login` 이 부른다). 같은 전송·인증 헤더. 성공 = 받은 목록, 실패(404·네트워크·디코드) = 폴백.
    /// 그 사이 다시 로그인했거나 로그아웃·서버 전환으로 전송이 바뀌었으면 결과를 버린다.
    private func loadPreviewSites(_ transport: RelayTransport) {
        previewSitesLoad?.cancel()
        previewSitesLoad = Task { [weak self] in
            let loaded = try? await transport.previewSites()
            guard let self, !Task.isCancelled, self.transport === transport else { return }
            let sites = loaded ?? .fallback
            if self.previewSites != sites { self.previewSites = sites }
        }
    }

    /// 지금 릴레이 전송이 있다(로그인됨). 없으면 미리보기를 묻지도 캐시하지도 않는다.
    var canLoadLinkPreviews: Bool { transport != nil }

    /// `GET /v2/preview?url=` — 다른 릴레이 요청과 **같은 전송·인증 헤더**(CF Access 쿠키/assertion). 라우트가 꺼진 릴레이는 404 로 던진다.
    func linkPreview(url: URL) async throws -> LinkPreview {
        guard let transport else { throw RelayError.unauthorized }
        return try await transport.linkPreview(url: url)
    }

    /// `GET /v2/preview/image?u=` — 미리보기 응답의 `image`(릴레이 상대 경로). 같은 인증 헤더로 받는다(일반 이미지 로더에 URL 만 넘기지 않는다).
    func linkPreviewImage(path: String) async throws -> Data {
        guard let transport else { throw RelayError.unauthorized }
        return try await transport.linkPreviewImage(path: path)
    }

    func refreshRooms() {
        rooms = (try? deps.messageStore.rooms()) ?? []
    }

    /// 등록 JSON(운영자 CLI 입력). subject 는 로그인한 자격증명 JWT 의 `sub`(`refreshRegistrationSubject`) — 없으면 빈값, 운영자가 채운다.
    func registrationJSON() -> String {
        (try? registration?.json()) ?? ""
    }

    // MARK: - 내부

    private var roomEngineFactory: MlsEngineFactory {
        SeededEngineFactory(base: deps.engineFactory) { [identitySeed] in
            guard let identitySeed else { throw StateStoreError.io("identity slot not loaded") }
            return identitySeed
        }
    }

    private func syncEngine(_ room: RoomID) throws -> RoomSyncEngine {
        if let existing = syncEngines[room] { return existing }
        guard let transport else { throw RelayError.unauthorized }
        let sync = try RoomSyncEngine(room: room, identity: deviceId, engineFactory: roomEngineFactory, stateStore: deps.stateStore,
                                      outbox: deps.outbox, cursors: deps.cursors, messages: deps.messageStore, transport: transport,
                                      configuration: deps.syncConfiguration, enrollmentSubject: registration?.subject ?? "",
                                      ownPending: deps.ownPending)
        syncEngines[room] = sync
        return sync
    }

    private func membership(_ room: RoomID) throws -> RoomMembership {
        guard let transport else { throw RelayError.unauthorized }
        return RoomMembership(room: room, identity: deviceId, engineFactory: roomEngineFactory, stateStore: deps.stateStore,
                              transport: transport, lockTimeout: deps.syncConfiguration.lockTimeout)
    }

    private func ensureRoomRecord(_ room: RoomID) throws {
        let existing = try deps.messageStore.rooms()
        guard !existing.contains(where: { $0.room == room }) else { return }
        try deps.messageStore.upsertRoom(RoomRecord(room: room, epoch: 0, revision: 0, haltedReason: nil,
                                                    displayOrder: (existing.map(\.displayOrder).max() ?? -1) + 1))
    }

    /// 서버가 seq 를 준 내 메시지를 기록한다(이미 있으면 건너뜀 — 같은 seq 를 두 번 쓰지 않는다).
    private func recordOwn(room: RoomID, clientId: String, seq: Int64) throws {
        guard let pending = unconfirmed.removeValue(forKey: clientId) else {
            // #665: 평문이 메모리에 없다(재시작 뒤 복원된 글·다른 프로세스가 넣은 항목) — 엔진이 기록 재료로 이미 기록했다.
            // 복원된 말풍선만 거두고 화면이 다시 읽게 한다(재료가 없었으면 종전처럼 기록 없이 지나간다).
            removeOutgoing(clientId: clientId, room: room)
            bumpRevision(room)
            return
        }
        // outbox 에서 나간 글(「연결되면 보냅니다」)은 이제 실제 기록이 잇는다.
        removeOutgoing(clientId: clientId, room: pending.room)
        // file-v2 는 설명자(stored)만 기록한다 — 원본 바이트를 .fileV2 행에 넣으면 설명자로 읽히지 않는다.
        if pending.kind == .fileV2 && pending.stored == nil { bumpRevision(pending.room); return }
        if try deps.messageStore.messages(room: pending.room, after: seq - 1, limit: 1).first?.seq != seq {
            try deps.messageStore.insert(MessageRecord(room: pending.room, seq: seq, senderDevice: deviceId, clientId: clientId,
                                                       kind: pending.kind, body: pending.body, attachment: pending.stored ?? pending.attachment,
                                                       receivedAt: Date(), decryptedBy: .app))
        }
        bumpRevision(pending.room)
    }

    private func haltedReasonFromRooms() -> String? {
        rooms.compactMap(\.haltedReason).first(where: { Self.blocksDevice(reason: $0) })
    }
}

/// 비동기 연산을 들어온 순서대로 하나씩 실행한다(메인 액터 위의 단일 호출자 보장).
@MainActor
final class SerialAsyncQueue {
    private var tail: Task<Void, Never>?

    func run<T>(_ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = tail
        let task = Task { @MainActor () async throws -> T in
            await previous?.value
            return try await operation()
        }
        tail = Task { _ = try? await task.value }
        return try await task.value
    }
}

/// 오류 하나가 화면에 무엇이 되는가(오너 요청, build 29 스크린샷: `NSURLErrorDomain Code=-999 "취소됨"` 원문이 대화를 가림).
/// - `.cancelled`: 화면 `.task` 취소·백그라운드 전환으로 끊긴 요청(URLError -999 / CancellationError) — 장애가 아니다, 표시 안 함.
/// - `.unreachable`: 릴레이에 닿지 않음(네트워크 오류 · 게이트웨이 502~504) — 「연결 중입니다…」, 다음 바퀴가 다시 시도.
/// - `.other`: 그 밖(설정 오류 · 응답 해석 실패 · 거부 등) — `lastError` 로 보인다.
enum ConnectionIssue: Equatable {
    case cancelled, unreachable, other

    static func classify(_ error: Error, taskCancelled: Bool) -> ConnectionIssue {
        if taskCancelled || error is CancellationError { return .cancelled }
        if let urlError = error as? URLError { return urlError.code == .cancelled ? .cancelled : .unreachable }
        switch error as? RelayError {
        case .network(let detail)?:
            // URLSessionRelayTransport 는 URLError 를 문자열로 감싼다(`RelayError.network("\(error)")`).
            if detail.contains("NSURLErrorDomain Code=-999") { return .cancelled }
            if detail.hasPrefix("bad relay url") { return .other }
            return .unreachable
        case .refused(_, let status)? where isTransient(status: status):
            return .unreachable
        default:
            return .other
        }
    }

    /// 다시 시도하면 될 거절(게이트웨이 502~504 · 속도 제한 429) — `RoomSyncEngine.isTransientRefusal` 과 같은 기준(#497 B).
    static func isTransient(status: Int) -> Bool { status == 429 || (502...504).contains(status) }
}
