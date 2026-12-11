// 이 기기에 두는 표시 설정(#549 방 순서 · #571 읽음 위치). 방 순서는 #715(room-order v1)부터 릴레이가 같은 사람(actor)의 기기들 사이에서
// 공유한다 — 여기 값이 화면의 정본이고, `AppModel.setRoomOrder` 가 사용자 변경을 올리며(PUT), 서버 순서를 받으면(GET revision > 0·409)
// `setOrder` 로 덮어쓴다. 서버에 아직 순서가 없으면(revision 0) 여기 저장된 순서가 시드가 된다. 읽음 위치는 #571 B 부터 릴레이가 같은 사람(actor)의
// 기기들 사이에서 공유한다 — 방 화면이 `markRead` 와 함께 `AppModel.noteRead`(`POST /read`)를 부르고, 릴레이 값(`AppModel.relayReadSeq`)은
// `RootView` 가 여기에 합친다(줄어들지 않음). MLS 상태·메시지 DB 와 섞지 않으려고 UserDefaults 에 둔다(방 행 displayOrder 는 동기화 엔진도
// 고쳐 쓰므로 건드리지 않는다). #584: 서버별 스코프(`ScopedDefaults`) — `AppModel.localPrefs` 가 서버를 바꿀 때 새로 만든다.
// (Views/ 에서 Sync/ 로 옮김 — AppModel 이 소유하므로 Linux 스모크·앱이 같은 파일을 컴파일한다.)
import Foundation
import FamilyMLSCore

@MainActor
final class LocalPrefs: ObservableObject {
    static let readKey = "hande.readSeq"
    static let orderKey = "hande.roomOrder"
    /// 방별 작성 중인 글(웹 drafts.js `hande:draft:<device>:<room>` 과 같은 역할). 서버 스코프 안이라 기기·서버별로 따로다.
    static let draftKey = "hande.drafts"
    /// 글자 상한 — 한 방의 초안이 설정 저장소를 독차지하지 않게(웹 `DRAFT_LIMIT`).
    static let draftLimit = 20_000
    /// #934 마지막으로 연 방 — 「말로 입력」이 화면에 떠 있는 방이 없을 때(앱이 막 켜졌을 때 등) 넣을 방.
    static let lastRoomKey = "hande.lastRoom"

    private let defaults: ScopedDefaults

    @Published private(set) var readSeq: [RoomID: Int64]
    @Published private(set) var roomOrder: [RoomID]
    /// `@Published` 가 아니다 — 글자마다 바뀌므로 방 목록 등 다른 화면을 다시 그리지 않게 한다. 방 화면이 열릴 때 한 번 읽는다.
    private var drafts: [RoomID: String]
    /// #934 마지막으로 연 방(그리지 않으므로 `@Published` 아님). 평문이 아니라 기기 지우기(`clearDrafts`)에서도 둔다.
    private(set) var lastRoom: RoomID?

    init(defaults: ScopedDefaults) {
        self.defaults = defaults
        // 플랫폼에 따라 NSNumber 또는 Int 로 돌아온다(Linux 스모크).
        readSeq = (defaults.dictionary(forKey: Self.readKey) ?? [:]).compactMapValues { value in
            (value as? NSNumber)?.int64Value ?? (value as? Int64) ?? (value as? Int).map(Int64.init)
        }
        roomOrder = defaults.stringArray(forKey: Self.orderKey) ?? []
        drafts = (defaults.dictionary(forKey: Self.draftKey) ?? [:]).compactMapValues { $0 as? String }
        lastRoom = defaults.string(forKey: Self.lastRoomKey)
    }

    convenience init(defaults: UserDefaults = .standard) { self.init(defaults: ScopedDefaults(defaults)) }

    /// 이 방을 `seq` 까지 봤다(줄어들지 않는다).
    func markRead(_ room: RoomID, seq: Int64) {
        guard seq > (readSeq[room] ?? 0) else { return }
        readSeq[room] = seq
        defaults.set(readSeq.mapValues { NSNumber(value: $0) }, forKey: Self.readKey)
    }

    func setOrder(_ ids: [RoomID]) {
        guard ids != roomOrder else { return }   // #1029 제안 2: 같은 순서로 화면(방 목록 · 방 화면)을 다시 그리지 않는다
        roomOrder = ids
        defaults.set(ids, forKey: Self.orderKey)
    }

    /// 이 방에 쓰다 만 글(없으면 빈 문자열).
    func draft(for room: RoomID) -> String { drafts[room] ?? "" }

    /// 작성창이 바뀔 때마다 부른다. 빈 글은 지운다(보낸 뒤 · 다 지운 뒤). 같은 값이면 저장하지 않는다.
    func setDraft(_ text: String, for room: RoomID) {
        let value = String(text.prefix(Self.draftLimit))
        if value.isEmpty {
            guard drafts.removeValue(forKey: room) != nil else { return }
        } else {
            guard drafts[room] != value else { return }
            drafts[room] = value
        }
        if drafts.isEmpty { defaults.removeObject(forKey: Self.draftKey) } else { defaults.set(drafts, forKey: Self.draftKey) }
    }

    /// #934 방 화면이 열릴 때 부른다(`AppModel.roomShown`). 같은 값이면 저장하지 않는다.
    func setLastRoom(_ room: RoomID) {
        guard lastRoom != room else { return }
        lastRoom = room
        defaults.set(room, forKey: Self.lastRoomKey)
    }

    /// 기기 지우기: 메시지 저장소와 함께 쓰다 만 글(평문)도 남기지 않는다. 읽음 위치·방 순서는 표시 설정이라 그대로 둔다.
    func clearDrafts() {
        drafts = [:]
        defaults.removeObject(forKey: Self.draftKey)
    }
}
