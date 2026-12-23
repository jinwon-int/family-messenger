// 장면 촬영의 무대(SceneShotsTests) — 지어낸 사람 · 시각 · 방으로 `AppModel` 하나를 세운다. 네트워크는 쓰지 않는다(메모리 릴레이).
// 사람 · 방 이름 · 시각은 웹 `web/hande/tools/scenes.js` 와 같다. 그래야 웹 · iOS · Android 그림을 나란히 놓고 볼 수 있다.
import Foundation
import FamilyMLSCore
@testable import FamilyChat

/// 장면에 나오는 기기와 이름. 모두 지어낸 것이다.
enum ShotCast {
    /// 이 아이폰.
    static let me: DeviceID = "owner-iphone-4d5e6f"
    /// 같은 사람의 웹.
    static let myWeb: DeviceID = "owner-web-1a2b3c"
    static let mom: DeviceID = "mom-iphone-7a8b9c"
    static let dad: DeviceID = "dad-android-0d1e2f"
    static let haram: DeviceID = "haram-mac"
    static let nuri: DeviceID = "nuri-server"
    static let daon: DeviceID = "daon-server"
    static let raon: DeviceID = "raon-server"
    static let maru: DeviceID = "maru-phone"
    static let saeron: DeviceID = "saeron-server"
    static let alertBot: DeviceID = "fleet-bot"
    static let ledgerBot: DeviceID = "card-bot"
    /// 승인을 기다리는 새 기기.
    static let newPhone: DeviceID = "owner-android-7b8c9d"

    static let people = ["owner": "오너", "mom": "엄마", "dad": "아빠"]
    static let agents = ["haram": "하람✴️", "nuri": "누리✳️", "daon": "다온✴️", "raon": "라온✳️", "maru": "마루✴️", "saeron": "새론✴️"]
    static let services = ["fleet": "🔔 서버 알림", "card": "💳 가계부 알림"]

    static let family = [me, myWeb, mom, dad, haram]
    static func with(_ other: DeviceID) -> [DeviceID] { [me, myWeb, other] }

    /// 방 ID. 앱은 이름표에 없는 방을 ID 그대로 보여 주므로 지어낸 이름을 ID 로 쓴다(가족방만 이름표에 있는 `family`).
    enum Room {
        static let haram: RoomID = "하람✴️"
        static let nuri: RoomID = "누리✳️"
        static let family: RoomID = "family"
        static let daon: RoomID = "다온✴️"
        static let alerts: RoomID = "🔔 서버 알림"
        static let ledger: RoomID = "💳 가계부 알림"
        static let raon: RoomID = "라온✳️"
        static let trip: RoomID = "겨울 여행 준비"
        static let maru: RoomID = "마루✴️"
        static let saeron: RoomID = "새론✴️"
        static let reading: RoomID = "책 모임"
        /// 보고서를 접어 두는 방(`ReportFold.foldedRooms`) — 이 ID 여야 접힌다.
        static let news: RoomID = "community-news"
        static let longName: RoomID = "겨울 여행 준비와 기차표 예매를 함께 하는 아주 긴 이름의 방"
    }
}

/// 화면은 실제 시각(`Date()`)을 읽는다. 언제 찍어도 같은 시각이 보이게 **시간대**를 옮겨 처음 부른 때를 오후 5:05 로 만든다.
/// 시각 서식은 한 번 만든 뒤 계속 쓰이므로 되돌리지 않는다 — 촬영 폴더를 준 실행(CI 의 scenes 작업)에서만 부른다.
enum ShotClock {
    private static let zone: TimeZone = {
        let target = 17 * 3_600 + 5 * 60
        let secondOfDay = Int(Date().timeIntervalSince1970) % 86_400
        // 분 단위로 자른다 — 초까지 맞춘 시간대는 이름으로 적을 수 없다. 범위는 약 -7 ~ +17 시간.
        let offset = (target - secondOfDay / 60 * 60)
        let zone = TimeZone(secondsFromGMT: offset) ?? .current
        setenv("TZ", zone.identifier, 1)
        tzset()
        NSTimeZone.resetSystemTimeZone()
        NSTimeZone.default = zone
        return zone
    }()

    /// 시간대를 옮긴다(여러 번 불러도 처음 한 번만).
    static func begin() { _ = zone }

    /// 오늘(`day` 0) 또는 며칠 전(음수)의 그 시각.
    static func at(_ hour: Int, _ minute: Int, day: Int = 0) -> Date {
        let offset = zone.secondsFromGMT()
        let local = Int(Date().timeIntervalSince1970) + offset
        let midnight = local - local % 86_400 - offset
        return Date(timeIntervalSince1970: TimeInterval(midnight + day * 86_400 + hour * 3_600 + minute * 60))
    }

    /// 목록의 「몇 분 전」이 찍는 동안 바뀌지 않게 20초를 더 뺀다.
    static func ago(_ minutes: Int) -> Date { Date().addingTimeInterval(-TimeInterval(minutes * 60 + 20)) }
}

/// 방에 넣는 글 하나.
struct ShotLine {
    enum Content {
        case text(String)
        /// 사진 · 파일. 종류는 내용으로 정해진다(`AttachmentFormat.sniffMime`).
        case file(Data)
        case unreadable
    }

    let at: Date
    let sender: DeviceID
    let content: Content

    func record(room: RoomID, seq: Int64) -> MessageRecord {
        switch content {
        case .text(let body):
            return MessageRecord(room: room, seq: seq, senderDevice: sender, clientId: "shot-\(seq)", kind: .text, body: body,
                                 attachment: nil, receivedAt: at, decryptedBy: .app)
        case .file(let data):
            return MessageRecord(room: room, seq: seq, senderDevice: sender, clientId: AttachmentFormat.newClientId(), kind: .attachment,
                                 body: AttachmentFormat.sniffMime(data), attachment: data, receivedAt: at, decryptedBy: .app)
        case .unreadable:
            return MessageRecord(room: room, seq: seq, senderDevice: sender, clientId: "shot-\(seq)", kind: .undecryptable, body: "",
                                 attachment: nil, receivedAt: at, decryptedBy: .app)
        }
    }
}

/// 방 하나.
struct ShotRoom {
    /// 첫 글의 번호. 웹 장면과 같아서 질문 번호(`#301`)도 같다.
    static let firstSeq: Int64 = 301

    let id: RoomID
    let members: [DeviceID]
    let lines: [ShotLine]
    var unread = false
    var muted = false
    var halted: String?
    /// 에이전트가 하고 있는 일(status-v1 줄).
    var statuses: [(sender: DeviceID, text: String)] = []
    var typing: [DeviceID] = []

    init(_ id: RoomID, _ members: [DeviceID], _ lines: [ShotLine]) {
        self.id = id
        self.members = members
        self.lines = lines
    }

    var lastSeq: Int64 { Self.firstSeq + Int64(lines.count) - 1 }

    /// 한두 칸만 바꾼 방.
    func with(_ change: (inout ShotRoom) -> Void) -> ShotRoom {
        var copy = self
        change(&copy)
        return copy
    }
}

/// 방과 기기를 넣어 앱 모델 하나를 준비한다.
@MainActor
struct ShotStage {
    var rooms: [ShotRoom] = []
    /// 받은 초대(엄마가 보냈다).
    var invites: [RoomID] = []
    /// 등록부에 내 기기 둘(과 지운 기기 하나)이 있다 — 「내 기기」 · 새 기기 승인.
    var devices = false
    /// 승인을 기다리는 새 기기가 있다.
    var candidate = false
    /// 설정 「내 에이전트」에 나올 에이전트. nil = 모두.
    var ownedAgents: [String]?
    var signedIn = true
    /// 방 목록을 거절하는 릴레이(등록되지 않은 기기).
    var refusal: RelayError?
    /// 모델을 만들기 직전에 바꿀 것.
    var prepare: (InMemoryRelay, inout AppModel.Dependencies) -> Void = { _, _ in }

    private static var opened = 0

    func open() async throws -> (model: AppModel, relay: InMemoryRelay) {
        ShotClock.begin()
        let relay: InMemoryRelay
        let transport: RelayTransport
        if let refusal {
            let refusing = RefusingRelay(refusal)
            relay = refusing.inner
            transport = refusing
        } else {
            relay = InMemoryRelay()
            transport = relay
        }
        name(relay)
        relay.previewSiteList = PreviewSites(sites: [], isOpen: true)   // 링크를 모두 여는 릴레이(#1162)
        relay.roomOrderRoute = true                                     // 모르는 릴레이면 순서 바꾸기의 안내가 답이 온 때에 따라 달라진다
        relay.now = { Date().addingTimeInterval(-240) }                 // 새 기기가 「4분 전」에 요청했다
        relay.typingTTL = 600

        let store = InMemoryMessageStore(seedRooms: rooms.enumerated().map { index, room in
            RoomRecord(room: room.id, epoch: 1, revision: 1, haltedReason: room.halted, displayOrder: index)
        })
        let state = InMemoryStateStore()
        let cursors = InMemoryCursorStore()
        for room in rooms {
            for (offset, line) in room.lines.enumerated() { try store.insert(line.record(room: room.id, seq: ShotRoom.firstSeq + Int64(offset))) }
            try state.withExclusive(room: room.id, timeout: 1) { tx in try tx.save(ShotEngine.state(members: room.members)) }
            try cursors.setCursor(room: room.id, seq: room.lastSeq)
            try await seed(room, into: relay)
        }
        for room in invites { relay.seedWelcome(room: room, target: ShotCast.me, bot: ShotCast.mom) }
        if devices || candidate { try await register(relay) }

        var deps = AppModel.Dependencies(
            engineFactory: ShotEngineFactory(), stateStore: state, messageStore: store, outbox: InMemoryOutboxStore(), cursors: cursors,
            identityProvider: { ShotCast.me }, expectedDecryptFormat: { 2 }, makeTransport: { _ in transport })
        deps.agentRoster = AgentRoster(actors: Set(ShotCast.agents.keys))
        deps.autoJoinActors = []   // 초대가 저절로 받아지지 않게
        deps.server = ServerSelection(baseURL: URL(string: "https://hande.example.com")!, name: "우리 집", discoveredVia: .wellKnown,
                                      selectedAt: Date())
        deps.localDefaults = Self.scratchDefaults()
        prepare(relay, &deps)

        let model = AppModel(dependencies: deps)
        await model.bootstrap()
        guard signedIn else { return (model, relay) }
        model.login(.bearer("shot"))
        await model.refresh()
        await model.nicknamesSettled()
        await model.previewSitesLoad?.value
        for room in rooms where !room.statuses.isEmpty {
            let lines = room.statuses.enumerated().map { index, status in
                AgentStatusLine(sender: status.sender, text: status.text, seq: room.lastSeq + 1 + Int64(index), sentAt: Date())
            }
            try model.updateAgentStatuses(room.id, lines)
        }
        return (model, relay)
    }

    /// 앱에 들어 있는 이름표 대신 지어낸 이름만 보이게 한다. 에이전트와 알림 봇은 주인이 정한 이름만 쓰인다(#1077 v1.1).
    private func name(_ relay: InMemoryRelay) {
        let bots = ShotCast.agents.merging(ShotCast.services) { agent, _ in agent }
        let owned = ownedAgents.map { Set($0) } ?? Set(bots.keys)
        relay.nicknameRoute = true
        relay.nicknameOwners = Dictionary(uniqueKeysWithValues: owned.map { ($0, "owner") })
        for (actor, name) in ShotCast.people { relay.setNickname(actor: actor, name) }
        for (actor, name) in bots where owned.contains(actor) { relay.setNickname(actor: actor, name, by: "owner") }
    }

    /// 릴레이에도 그 방이 있어야 앱이 정상으로 여긴다 — 이 기기가 올린 이벤트 하나를 두고 커서를 그 뒤에 둔다.
    private func seed(_ room: ShotRoom, into relay: InMemoryRelay) async throws {
        guard room.halted == nil else { return }
        _ = try await relay.postEvent(room: room.id, EventPost(device: ShotCast.me, clientId: "shot-seed", kind: .application, epoch: 0,
                                                               bytes: Data("shot".utf8)))
        if !room.unread, !room.lines.isEmpty { relay.setRead(room: room.id, device: ShotCast.me, seq: room.lastSeq) }
        if room.muted { _ = try await relay.postMute(room: room.id, device: ShotCast.me, muted: true) }
        relay.setTyping(room: room.id, devices: room.typing)
    }

    private func register(_ relay: InMemoryRelay) async throws {
        let shown = ShotEngine.shownFingerprint
        relay.seedDevice(ShotCast.me, roles: ["registrar"], fingerprint: shown)
        relay.seedDevice(ShotCast.myWeb, fingerprint: String(shown.reversed()))
        relay.seedDevice("owner-pc-c0ffee", status: "revoked")
        guard candidate else { return }
        _ = try await relay.postDeviceCandidate(DeviceCandidatePost(deviceId: ShotCast.newPhone, actor: "owner",
                                                                    signingKey: String(repeating: "ab", count: 32), fingerprint: shown))
    }

    /// 읽은 자리 · 방 순서가 장면끼리 섞이지 않게 장면마다 새 저장소를 쓴다.
    private static func scratchDefaults() -> ScopedDefaults {
        opened += 1
        let suite = "hande.shots.\(opened)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return ScopedDefaults(defaults)
    }
}
