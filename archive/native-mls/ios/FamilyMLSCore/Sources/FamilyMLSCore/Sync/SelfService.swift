// 새 기기 셀프서비스(#574 PR 3) — 순수 판정·조립 함수(엔진·릴레이·화면 없음). 웹 `web/hande/self-service.js` 와 같은 결정을 Swift 로.
//
// 서버 계약(PR #578, server/devices.go · me.go · lobby.go):
//   POST /v2/devices/candidates  새 기기가 자기 공개 기록을 우편함에 올린다(subject 는 JWT 에서, 본문에 넣지 않는다).
//   GET  /v2/devices/candidates  같은 subject 의 활성 기기가 우편함을 본다 → {policy_revision, candidates}.
//   POST /v2/devices/approvals   E2 증거(approve-device 서명) → 체인 commit. 409 stale_revision 이면 revision 으로 다시 서명.
//   POST /v2/devices/roles       E5 증거(set-roles 서명, roles 는 완전한 정렬 목록) → registrar 부여/해제.
//   GET  /v2/me                  {subject, policy_revision, devices:[{device_id, actor, fingerprint, status, acceptance, roles}]}.
// 누가 서명할 수 있나(devicepolicy.VerifyApproval/VerifyRoles): 이 기기가 활성이고, (registrar 이거나 같은 actor 에 활성 registrar 가 하나도 없을 때).
// 마지막 registrar 는 스스로 해제할 수 없다(다른 기기에 먼저 부여).
import Foundation

public enum SelfService {
    public static let roleRegistrar = "registrar"
    public static let approvalAction = "approve-device"
    public static let approvalAcceptance = "trusted-device-fingerprint"
    /// 형제 기기 초대 대기열의 수명 — **마지막 진행**(넣은 때·초대가 하나라도 성공한 때)부터 잰다(#616). 30분 고정이던 때는 새 기기(백그라운드
    /// 크롬 탭)가 로비 키를 15시간 뒤에야 보충해 9개 방이 영영 빠졌다. 잔량 0 인 동안은 `siblingLobbyRecheck` 마다 잔량만 묻는다. 웹과 같다.
    public static let siblingInviteTTL: TimeInterval = 24 * 60 * 60
    /// #616: 형제 기기 로비 키 잔량이 0 일 때 다음에 다시 물을 때까지(바퀴마다 묻지 않게).
    public static let siblingLobbyRecheck: TimeInterval = 60
    /// 후보 게시의 재게시 여유: 만료(10분) 이만큼 전에 다시 올린다.
    public static let candidateRepostMargin: TimeInterval = 5 * 60
    public static let statusActive = "active"

    public enum Failure: Error, Equatable {
        /// `base_revision` 이 없거나 1 미만 — /v2/me 나 후보 목록이 revision 을 주지 않았다(옛 릴레이).
        case baseRevision
        /// 파사드 출력이 `u32le n ‖ canonical(n) ‖ 64바이트 서명` 이 아니다.
        case signatureFrame
    }

    // MARK: - /v2/me 읽기

    private static func devices(_ me: MeResponse?) -> [MeDevice] { me?.devices ?? [] }
    private static func isActive(_ d: MeDevice) -> Bool { d.status == statusActive }
    public static func isRegistrar(_ d: MeDevice) -> Bool { d.roles.contains(roleRegistrar) }

    /// /v2/me 의 그 기기 기록(없으면 nil — 옛 릴레이거나 아직 체인에 없는 기기).
    public static func record(of me: MeResponse?, device: DeviceID) -> MeDevice? {
        devices(me).first { $0.deviceId == device }
    }

    /// 이 actor 에 활성 registrar 가 하나라도 있나(devicepolicy.HasRegistrar).
    public static func actorHasRegistrar(_ me: MeResponse?, actor: String) -> Bool {
        devices(me).contains { $0.actor == actor && isActive($0) && isRegistrar($0) }
    }

    /// 이 기기가 같은 actor 의 새 기기를 승인(E2)하거나 역할(E5)에 서명할 수 있나:
    /// 활성이고, registrar 이거나 그 actor 에 활성 registrar 가 없다(#574 이전 체인의 「활성 기기면 누구나」 규칙).
    public static func canApprove(_ me: MeResponse?, device: DeviceID) -> Bool {
        guard let rec = record(of: me, device: device), isActive(rec) else { return false }
        return isRegistrar(rec) || !actorHasRegistrar(me, actor: rec.actor)
    }

    /// 로비 Welcome 을 보낸 기기가 내 형제 기기인가 — 내가 아니고, 체인에 그 ID 의 활성 기록이 있고, 같은 actor.
    /// 오너가 아닌 가족도 자기 다른 기기가 보낸 초대는 묻지 않고 받는다. 옛 릴레이(from 없음)는 false.
    public static func isSibling(from: DeviceID?, me: MeResponse?, actor: String?, device: DeviceID) -> Bool {
        guard let from, !from.isEmpty, from != device, let actor, !actor.isEmpty,
              let rec = record(of: me, device: from) else { return false }
        return rec.actor == actor && isActive(rec)
    }

    // MARK: - 후보 · 승인(E2)

    private static func isHex64(_ s: String) -> Bool {
        s.count == 64 && s.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    /// 우편함에서 내 actor 의 후보만(모양이 온전한 것만). 승인은 같은 actor 사이에서만 유효하다.
    public static func candidates(in list: DeviceCandidates?, actor: String) -> [DeviceCandidate] {
        (list?.candidates ?? []).filter { !$0.deviceId.isEmpty && $0.actor == actor && isHex64($0.signingKey) && isHex64($0.fingerprint) }
    }

    /// `sign_approval` 입력(파사드가 받는 정확한 키 집합 — 알 수 없는 키는 거부된다).
    public struct ApprovalArgs: Codable, Equatable {
        public var action: String
        public var deviceId: DeviceID
        public var actor: String
        public var subject: String
        public var signingKey: String
        public var acceptance: String
        public var baseRevision: Int64
        enum CodingKeys: String, CodingKey {
            case action, actor, subject, acceptance
            case deviceId = "device_id", signingKey = "signing_key", baseRevision = "base_revision"
        }
    }

    public static func approvalArgs(_ candidate: DeviceCandidate, baseRevision: Int64?) throws -> ApprovalArgs {
        guard let base = baseRevision, base >= 1 else { throw Failure.baseRevision }
        return ApprovalArgs(action: approvalAction, deviceId: candidate.deviceId, actor: candidate.actor, subject: candidate.subject,
                            signingKey: candidate.signingKey, acceptance: approvalAcceptance, baseRevision: base)
    }

    /// POST /v2/devices/approvals 본문 = AddDeviceEvidence(strict JSON): action·acceptance 는 뺀다.
    public static func approvalEvidence(_ args: ApprovalArgs, signature: String, fingerprint: String, approvedBy: DeviceID) -> DeviceApprovalEvidence {
        DeviceApprovalEvidence(deviceId: args.deviceId, actor: args.actor, subject: args.subject, signingKey: args.signingKey,
                               baseRevision: args.baseRevision, signature: signature, fingerprint: fingerprint, approvedBy: approvedBy)
    }

    // MARK: - 역할(E5)

    /// 역할 목록에 registrar 를 넣거나 빼서 **완전한 정렬 목록**으로(서버 CanonicalRoles 와 같은 모양 — 중복 없음).
    public static func nextRoles(_ roles: [String], grant: Bool) -> [String] {
        var set = Set(roles)
        if grant { set.insert(roleRegistrar) } else { set.remove(roleRegistrar) }
        return set.sorted()
    }

    /// `sign_roles` 입력 `{device_id, actor, roles, base_revision}`.
    public struct RolesArgs: Codable, Equatable {
        public var deviceId: DeviceID
        public var actor: String
        public var roles: [String]
        public var baseRevision: Int64
        enum CodingKeys: String, CodingKey { case actor, roles; case deviceId = "device_id", baseRevision = "base_revision" }
    }

    public static func rolesArgs(_ target: MeDevice, roles: [String], baseRevision: Int64?) throws -> RolesArgs {
        guard let base = baseRevision, base >= 1 else { throw Failure.baseRevision }
        return RolesArgs(deviceId: target.deviceId, actor: target.actor, roles: Array(Set(roles)).sorted(), baseRevision: base)
    }

    /// POST /v2/devices/roles 본문 = RolesEvidence.
    public static func rolesEvidence(_ args: RolesArgs, signature: String, approvedBy: DeviceID) -> DeviceRolesEvidence {
        DeviceRolesEvidence(deviceId: args.deviceId, actor: args.actor, roles: args.roles, baseRevision: args.baseRevision,
                            signature: signature, approvedBy: approvedBy)
    }

    /// 「내 기기」 화면의 행: 체인의 내 subject 기기 전부(폐기 포함) + 이 기기가 각 기기에 할 수 있는 역할 변경.
    public struct DeviceRow: Equatable, Identifiable {
        public var deviceId: DeviceID
        public var actor: String
        public var fingerprint: String
        public var status: String
        public var roles: [String]
        public var registrar: Bool
        public var isSelf: Bool
        /// registrar 를 부여할 수 있다(대상이 활성·같은 actor·아직 registrar 아님).
        public var grant: Bool
        /// registrar 를 해제할 수 있다(대상이 활성·같은 actor·registrar 이고 해제 뒤에도 활성 registrar 가 남을 때).
        public var release: Bool
        /// 해제하면 registrar 가 없어진다 — 다른 기기에 먼저 부여.
        public var lastRegistrar: Bool
        public var id: DeviceID { deviceId }
    }

    public struct RolesView: Equatable {
        /// 이 기기가 E5 에 서명할 수 있나(= canApprove).
        public var canSign: Bool
        public var actor: String?
        public var devices: [DeviceRow]
        public static let empty = RolesView(canSign: false, actor: nil, devices: [])
    }

    /// - 서명 가능 = canApprove(E5 도 같은 규칙: 활성 + registrar 이거나 actor 에 registrar 없음).
    /// - 부여: 대상이 활성·같은 actor·아직 registrar 가 아닐 때. 해제: 대상이 활성·같은 actor·registrar 이고 해제 뒤에도 활성 registrar 가 남을 때.
    public static func rolesActions(_ me: MeResponse?, device: DeviceID) -> RolesView {
        let all = devices(me)
        let selfRecord = record(of: me, device: device)
        let canSign = canApprove(me, device: device)
        let actor = selfRecord?.actor
        let activeRegistrars = all.filter { $0.actor == actor && isActive($0) && isRegistrar($0) }.count
        let rows = all.map { d -> DeviceRow in
            let registrar = isRegistrar(d)
            let eligible = canSign && isActive(d) && d.actor == actor
            let release = eligible && registrar && activeRegistrars - 1 > 0
            return DeviceRow(deviceId: d.deviceId, actor: d.actor, fingerprint: d.fingerprint, status: d.status, roles: d.roles, registrar: registrar,
                             isSelf: d.deviceId == device, grant: eligible && !registrar, release: release, lastRegistrar: eligible && registrar && !release)
        }
        return RolesView(canSign: canSign, actor: actor, devices: rows)
    }

    // MARK: - 형제 기기 초대

    /// 한 방의 초대 판정 입력(웹 `roomsView()` 와 같은 모양).
    public struct RoomView: Equatable {
        public var roomId: RoomID
        public var joined: Bool
        public var halted: Bool
        /// 내 commit 이 대기 중(epoch 가 움직이는 중) — 다음 바퀴에.
        public var pending: Bool
        /// 현재 명단(모르면 nil = 명단 검사 없음).
        public var roster: [DeviceID]?
        /// #616 재탐색: 명단이 이번 실행에서 최신으로 확인됐나. 앱 바퀴는 모든 방을 동기화한 뒤에만 재탐색하므로 기본 true(웹은 방마다 `syncedAt`).
        public var synced: Bool
        public init(roomId: RoomID, joined: Bool, halted: Bool, pending: Bool, roster: [DeviceID]?, synced: Bool = true) {
            self.roomId = roomId; self.joined = joined; self.halted = halted; self.pending = pending; self.roster = roster; self.synced = synced
        }
    }

    /// 새 형제 기기를 초대할 방: 내가 참여했고, 정지가 아니고, 내 commit 이 대기 중이 아니고, 아직 명단에 없는 방.
    public static func siblingInviteRooms(_ rooms: [RoomView], target: DeviceID) -> [RoomID] {
        rooms.filter { $0.joined && !$0.halted && !$0.pending && !($0.roster?.contains(target) ?? false) }.map(\.roomId)
    }

    // MARK: - 등록 화면 모드

    /// POST /v2/devices/candidates 의 결과 → 등록 화면 모드. 201 = 형제 기기가 승인한다(`sibling`); 409 device_exists = 이 ID 는 다시 쓸 수 없다
    /// (`idTaken`); 403 first_device_out_of_band·subject_mismatch, 404(옛 릴레이·접근 인증 꺼짐), 그 밖 = 운영자 흐름(`operator`).
    public enum EnrollMode: Equatable {
        case operatorFlow, sibling, idTaken
    }

    public static func enrollMode(afterPost error: Error?) -> EnrollMode {
        guard let error else { return .sibling }
        if case RelayError.refused(let code, let status) = error, status == 409, code == RelayErrorCode.deviceExists.rawValue { return .idTaken }
        return .operatorFlow
    }

    /// #1031 B(웹 `canRechooseActor`, #1021): 등록 화면에서 이름(actor)을 다시 고를 수 있나 — 이 기기 ID 가 체인에 오른 적이 없다고
    /// **확인될 때만**. 릴레이가 `devices` 를 주고(체인을 아는 릴레이), 거기에 이 기기 기록이 없고(활성·폐기 어느 쪽도 아님), 승인을 기다리는
    /// 모드(운영자·형제 기기)일 때. 409(`idTaken`)·폐기·옛 릴레이(`devices` 없음)·`/v2/me` 실패(nil)는 false — 그때는 「이 기기 지우기」
    /// (같은 이름, 새 ID — #290)만 남는다.
    public static func canRechooseActor(_ me: MeResponse?, device: DeviceID, mode: EnrollMode) -> Bool {
        guard mode != .idTaken, !device.isEmpty, me?.devices != nil else { return false }
        return record(of: me, device: device) == nil
    }

    // MARK: - 파사드 프레임 · 표시

    /// 파사드 출력 `u32le(n) ‖ canonical payload(n바이트) ‖ Ed25519 서명(64)` → 서명 lowercase hex(128자). 웹 `signatureOf` 와 동일.
    public static func signatureHex(framed: Data) throws -> String {
        guard framed.count >= 4 else { throw Failure.signatureFrame }
        let n = framed.prefix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        let start = framed.startIndex + 4 + n
        guard start <= framed.endIndex, framed.endIndex - start == 64 else { throw Failure.signatureFrame }
        return framed[start..<framed.endIndex].map { String(format: "%02x", $0) }.joined()
    }

    /// 지문을 눈으로 한 자리씩 비교하기 쉽게 4자씩 띄운다(웹 `groupFingerprint`). 공백은 먼저 지운다.
    public static func fingerprintGroups(_ hex: String) -> String {
        let clean = hex.filter { !$0.isWhitespace }
        var groups: [String] = []
        var index = clean.startIndex
        while index < clean.endIndex {
            let end = clean.index(index, offsetBy: 4, limitedBy: clean.endIndex) ?? clean.endIndex
            groups.append(String(clean[index..<end]))
            index = end
        }
        return groups.joined(separator: " ")
    }
}

// MARK: - 형제 기기 초대 대기열

/// 새 기기는 활성이 된 다음 틱에야 로비 키를 올리므로 승인 직후의 초대는 「키 패키지 없음」으로 실패한다. 승인한 기기가 방 목록을 적어 두고
/// 바퀴마다 다시 시도한다; TTL 이 지나면 🔔 에 알리고 버린다. 웹 `hande:sibling-invites:<device>` 와 같은 뜻(여기서는 UserDefaults).
public struct SiblingInviteQueue: Equatable {
    public struct Entry: Codable, Equatable {
        public var target: DeviceID
        public var rooms: [RoomID]
        /// 처음 넣은 시각(Unix 초).
        public var since: TimeInterval
        /// #616: 마지막으로 초대가 성공한 시각(Unix 초). TTL 은 이것(없으면 `since`)부터. 옛 저장값에는 없다(nil).
        public var progress: TimeInterval?
        /// #616: 형제 기기 로비 키가 0 이라 이 시각(Unix 초)까지는 잔량도 묻지 않는다.
        public var recheckAt: TimeInterval?
        /// #616 재탐색이 만든 항목이면 `SiblingRescan.origin` — 포기·실패해도 🔔 를 띄우지 않는다(다음 재탐색이 다시 시도). 옛 저장값·승인 항목은 nil.
        public var origin: String?
        public init(target: DeviceID, rooms: [RoomID], since: TimeInterval, progress: TimeInterval? = nil, recheckAt: TimeInterval? = nil, origin: String? = nil) {
            self.target = target; self.rooms = rooms; self.since = since; self.progress = progress; self.recheckAt = recheckAt; self.origin = origin
        }
    }

    public var entries: [Entry]
    public init(_ entries: [Entry] = []) { self.entries = entries }
    public var isEmpty: Bool { entries.isEmpty }

    /// (target, rooms) 를 넣는다 — 같은 target 이 있으면 방을 합치고 시각·출처는 유지. 방이 없으면 그대로.
    public func enqueued(target: DeviceID, rooms: [RoomID], now: Date, origin: String? = nil) -> SiblingInviteQueue {
        var add: [RoomID] = []
        for room in rooms where !room.isEmpty && !add.contains(room) { add.append(room) }
        guard !add.isEmpty else { return self }
        var next = entries
        if let index = next.firstIndex(where: { $0.target == target }) {
            for room in add where !next[index].rooms.contains(room) { next[index].rooms.append(room) }
        } else {
            next.append(Entry(target: target, rooms: add, since: now.timeIntervalSince1970, origin: origin))
        }
        return SiblingInviteQueue(next)
    }

    /// 처리할 것과 포기할 것(마지막 진행 `progress`, 없으면 `since` 부터 TTL 지남)으로 나눈다.
    public func split(now: Date, ttl: TimeInterval = SelfService.siblingInviteTTL) -> (live: [Entry], expired: [Entry]) {
        var live: [Entry] = [], expired: [Entry] = []
        for e in entries { if now.timeIntervalSince1970 - (e.progress ?? e.since) > ttl { expired.append(e) } else { live.append(e) } }
        return (live, expired)
    }

    /// #616: 이번 차례에 초대를 시도할 방 수. 방마다 형제 기기의 로비 키를 하나씩 쓰는데(상한 8), 17개 방을 한꺼번에 돌면 9번째부터
    /// 「키 패키지 없음」만 쌓인다. `live` = 형제 기기 `GET /v2/lobby/status` — nil(옛 릴레이·오류)이면 제한 없이 예전처럼.
    public static func budget(live: Int?) -> Int {
        guard let live else { return Int.max }
        return max(0, live)
    }

    /// #616: 항목 하나의 이번 차례 결과(`turn`).
    public struct Turn {
        /// 다음 대기열 항목(남은 방이 없으면 nil).
        public var entry: Entry?
        public var invited: [RoomID] = []
        /// 다시 시도하지 않을 실패(🔔).
        public var failed: [(room: RoomID, error: Error)] = []
    }

    /// #616: 대기열 항목 하나의 이번 차례(AppModel `processSiblingInvitesLocked` 가 항목마다 부른다 — 엔진·릴레이 없이 테스트 가능). 웹 `siblingInviteTurn`.
    /// - `lobbyLive()` → 형제 기기 잔량(nil = 모름). 잔량만큼만 초대하고, 0 이면 시도 없이 `recheckAt` 까지 기다린다.
    /// - `roomView(room)` → 판정 입력(nil = 이 기기에 없는 방). `invite(room)` 이 던지면 `isRetryable` 이면 남기고,
    ///   `isNoKey` 면 이번 차례 예산을 0 으로(잔량 수치가 낡았다). `invite` 가 `RelayError.unauthorized` 를 던지면 그대로 올린다.
    @MainActor
    public static func turn(_ e: Entry, now: Date, lobbyLive: () async -> Int?, roomView: (RoomID) -> SelfService.RoomView?,
                            invite: (RoomID) async throws -> Void, isRetryable: (Error) -> Bool, isNoKey: (Error) -> Bool) async throws -> Turn {
        let t = now.timeIntervalSince1970
        if let recheckAt = e.recheckAt, t < recheckAt { return Turn(entry: e) }
        var budget = Self.budget(live: await lobbyLive())
        var starved = budget == 0
        var remaining: [RoomID] = []
        var result = Turn(entry: nil)
        for room in e.rooms {
            guard let view = roomView(room) else { continue }   // 이 기기에서 사라진 방
            guard !SelfService.siblingInviteRooms([view], target: e.target).isEmpty else {
                if view.pending && view.joined && !view.halted { remaining.append(room) }   // 내 commit 대기 → 다음 바퀴
                continue   // 이미 명단에 있음 / 정지 / 참여 안 함 — 끝
            }
            guard budget > 0 else { remaining.append(room); continue }   // 이번 차례에 쓸 로비 키가 없다
            budget -= 1
            do {
                try await invite(room)
                result.invited.append(room)
            } catch RelayError.unauthorized {
                throw RelayError.unauthorized
            } catch {
                if isRetryable(error) {
                    remaining.append(room)
                    if isNoKey(error) { budget = 0; starved = true }
                } else {
                    result.failed.append((room, error))
                }
            }
        }
        guard !remaining.isEmpty else { return result }
        var next = e
        next.rooms = remaining
        let progressed = !result.invited.isEmpty
        if progressed { next.progress = t }
        next.recheckAt = (starved && !progressed) ? t + SelfService.siblingLobbyRecheck : nil
        result.entry = next
        return result
    }
}

/// 대기열 영속(기기별). 앱은 UserDefaults, 테스트는 메모리.
public protocol SiblingQueueStoring: AnyObject {
    func load(device: DeviceID) -> SiblingInviteQueue
    func save(_ queue: SiblingInviteQueue, device: DeviceID)
}

public final class InMemorySiblingQueueStore: SiblingQueueStoring {
    private var queues: [DeviceID: SiblingInviteQueue] = [:]
    public init() {}
    public func load(device: DeviceID) -> SiblingInviteQueue { queues[device] ?? SiblingInviteQueue() }
    public func save(_ queue: SiblingInviteQueue, device: DeviceID) { queues[device] = queue.isEmpty ? nil : queue }
}

/// `hande.siblingInvites.<device>` 키에 JSON 배열. 깨진 값은 빈 대기열, 비면 키를 지운다(웹과 동일).
public final class UserDefaultsSiblingQueueStore: SiblingQueueStoring {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults) { self.defaults = defaults }
    public static func key(_ device: DeviceID) -> String { "hande.siblingInvites.\(device)" }

    public func load(device: DeviceID) -> SiblingInviteQueue {
        guard let data = defaults.data(forKey: Self.key(device)),
              let entries = try? JSONDecoder().decode([SiblingInviteQueue.Entry].self, from: data) else { return SiblingInviteQueue() }
        return SiblingInviteQueue(entries.filter { !$0.target.isEmpty })
    }

    public func save(_ queue: SiblingInviteQueue, device: DeviceID) {
        if queue.isEmpty { defaults.removeObject(forKey: Self.key(device)); return }
        if let data = try? JSONEncoder().encode(queue.entries) { defaults.set(data, forKey: Self.key(device)) }
    }
}

// MARK: - 빠진 방 주기적 재탐색(#616, 오너 결정 D1~D3) — 웹 self-service.js `siblingRescanTurn` 과 같은 규칙

/// 승인할 때 한 번 만든 대기열은 하루 뒤 포기하거나 저장값이 사라지면 다시 생기지 않는다. 그래서 앱이 바퀴를 도는 동안 최소 6시간마다
/// 「내 다른 활성 기기가 빠진 방」을 다시 계산해 같은 대기열(잔량 예산·진행 기준 TTL)에 넣는다.
/// D1: commit 으로 내보낸 방(`LobbyStatus.excludedRooms`)만 건너뛴다 — 한 번도 안 들어간 방은 대상. nil(옛 릴레이)이면 그 기기는 건너뛴다.
public enum SiblingRescan {
    /// D3: 마지막 재탐색 뒤 최소 간격.
    public static let interval: TimeInterval = 6 * 60 * 60
    /// 같은 방에 내 기기가 여럿이면 ID 가 가장 작은 기기만 바로 초대하고, 나머지는 이만큼 지나도 빠져 있을 때만.
    public static let deferral: TimeInterval = 30 * 60
    /// 대기열 항목 출처 표시.
    public static let origin = "rescan"

    /// `last` = 마지막 실행 시각(Unix 초), `pending` = ["target|room": 처음 빠진 것을 본 시각](내가 리더가 아닌 방).
    public struct State: Codable, Equatable {
        public var last: TimeInterval?
        public var pending: [String: TimeInterval]
        public init(last: TimeInterval? = nil, pending: [String: TimeInterval] = [:]) { self.last = last; self.pending = pending }
    }

    public struct Turn: Equatable {
        /// false = 참여한 방 중 명단이 최신이 아닌 방이 있어 아무것도 안 했다(상태 그대로, 다음 바퀴에).
        public var ready: Bool
        public var enqueue: [(target: DeviceID, rooms: [RoomID])]
        public var state: State
        public static func == (a: Turn, b: Turn) -> Bool {
            a.ready == b.ready && a.state == b.state && a.enqueue.map(\.target) == b.enqueue.map(\.target) && a.enqueue.map(\.rooms) == b.enqueue.map(\.rooms)
        }
    }

    /// 내 actor 의 다른 활성 기기 ID(정렬). 내 기록이 체인에 없거나 활성이 아니면 빈 목록.
    public static func siblings(me: MeResponse?, device: DeviceID) -> [DeviceID] {
        let devices = me?.devices ?? []
        guard let mine = devices.first(where: { $0.deviceId == device }), mine.status == "active", !mine.actor.isEmpty else { return [] }
        return devices.filter { $0.deviceId != device && $0.actor == mine.actor && $0.status == "active" }.map(\.deviceId).sorted()
    }

    /// 지금 재탐색할 차례인가 — 한 번도 안 했거나 간격이 지났거나, 미뤄 둔 방의 30분이 찼을 때.
    public static func due(_ state: State, now: Date) -> Bool {
        let t = now.timeIntervalSince1970
        guard let last = state.last, t - last < interval else { return true }
        return state.pending.values.contains { t - $0 >= deferral }
    }

    /// 재탐색 한 번(순수). `excluded[target]` 이 nil(옛 릴레이·오류)이면 그 기기는 건너뛴다.
    public static func turn(rooms: [SelfService.RoomView], device: DeviceID, siblings: [DeviceID],
                            excluded: [DeviceID: [RoomID]?], state: State, now: Date) -> Turn {
        if rooms.contains(where: { $0.joined && !$0.synced }) { return Turn(ready: false, enqueue: [], state: state) }
        let t = now.timeIntervalSince1970
        let mine = Set([device] + siblings)
        var pending: [String: TimeInterval] = [:]
        var enqueue: [(target: DeviceID, rooms: [RoomID])] = []
        for target in siblings {
            guard let skipped = excluded[target] ?? nil else { continue }   // fail-closed
            let out = Set(skipped)
            var take: [RoomID] = []
            for roomId in SelfService.siblingInviteRooms(rooms, target: target) where !out.contains(roomId) {
                guard let view = rooms.first(where: { $0.roomId == roomId }) else { continue }
                let present = (view.roster ?? []).filter { mine.contains($0) }
                let leader = Set([device] + present).sorted().first ?? device
                if leader == device { take.append(roomId); continue }
                let key = "\(target)|\(roomId)"
                let seen = state.pending[key] ?? t
                if t - seen >= deferral { take.append(roomId) } else { pending[key] = seen }
            }
            if !take.isEmpty { enqueue.append((target, take)) }
        }
        return Turn(ready: true, enqueue: enqueue, state: State(last: t, pending: pending))
    }
}

/// 재탐색 상태·끄기 스위치 영속(기기별). 앱은 UserDefaults, 테스트는 메모리.
public protocol SiblingRescanStoring: AnyObject {
    func load(device: DeviceID) -> SiblingRescan.State
    func save(_ state: SiblingRescan.State, device: DeviceID)
    /// 설정 「빠진 방 다시 찾기」 끄기(기본 켜짐 = false).
    func isOff(device: DeviceID) -> Bool
    func setOff(_ off: Bool, device: DeviceID)
}

public final class InMemorySiblingRescanStore: SiblingRescanStoring {
    private var states: [DeviceID: SiblingRescan.State] = [:]
    private var off: Set<DeviceID> = []
    public init() {}
    public func load(device: DeviceID) -> SiblingRescan.State { states[device] ?? SiblingRescan.State() }
    public func save(_ state: SiblingRescan.State, device: DeviceID) { states[device] = state }
    public func isOff(device: DeviceID) -> Bool { off.contains(device) }
    public func setOff(_ value: Bool, device: DeviceID) { if value { off.insert(device) } else { off.remove(device) } }
}

/// `hande.siblingRescan.<device>`(JSON) · `hande.siblingRescanOff.<device>`(Bool). 깨진 값은 빈 상태.
public final class UserDefaultsSiblingRescanStore: SiblingRescanStoring {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults) { self.defaults = defaults }
    public static func key(_ device: DeviceID) -> String { "hande.siblingRescan.\(device)" }
    public static func offKey(_ device: DeviceID) -> String { "hande.siblingRescanOff.\(device)" }
    public func load(device: DeviceID) -> SiblingRescan.State {
        guard let data = defaults.data(forKey: Self.key(device)), let state = try? JSONDecoder().decode(SiblingRescan.State.self, from: data) else { return SiblingRescan.State() }
        return state
    }
    public func save(_ state: SiblingRescan.State, device: DeviceID) {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: Self.key(device)) }
    }
    public func isOff(device: DeviceID) -> Bool { defaults.bool(forKey: Self.offKey(device)) }
    public func setOff(_ off: Bool, device: DeviceID) { if off { defaults.set(true, forKey: Self.offKey(device)) } else { defaults.removeObject(forKey: Self.offKey(device)) } }
}
