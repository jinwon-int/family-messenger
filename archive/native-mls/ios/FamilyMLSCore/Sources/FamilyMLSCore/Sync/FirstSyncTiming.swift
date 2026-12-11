// #1036: 앱을 켠 뒤 첫 동기화 한 바퀴의 방별 시간(진단 기록). 순수 값 타입(시계 없음, Linux `swift test`).
//
// 왜: 빌드 168 실기기 첫 동기화가 28.8 s 였고(24방), 새 이벤트가 0개인 방도 1~2 s 씩 걸렸다. 방마다 그 시간을 어디에 쓰는지
// (망 왕복 · 릴레이 처리 · 기기 쪽 MLS 상태 불러오기 · 저장) 지금 기록으로는 가를 수 없어, 구간별로 남긴다.
//
// 구간(호출자가 단조 시계로 잰 초를 넘긴다):
//   prep  = 방 엔진 준비 · 지난 실행의 내 글 복원(동기화 전)
//   get   = 릴레이 `GET /events` 왕복(페이지 합)
//   apply = 받은 페이지 처리 — MLS 상태 불러오기(첫 접근 때 파일 잠금 · `importState`) · 복호화 · 저장(페이지 합)
//   after = 동기화 뒤 일(상태 줄 · 커서 · 보낼 것 내보내기)
// 줄 모양(진단 기록 — 숫자 · 방 이름만, 본문 없음):
//   first-sync family-acc: 1180 ms — prep 40 · get 640 · apply 420 · after 80 · events 12 · pages 1
//   first-sync fleet-alerts: skipped (nothing new)
//   first-sync rooms: 24 (skipped 0) · total 28778 ms — listing 410 · prep 980 · get 14210 · apply 8100 · after 2300 · events 6280 · slowest dungae 2100
//   (첫 페이지를 동시에 받은 바퀴는 listing 뒤에 `fetch-wall N` — 실제 경과 시간. 방별 get 은 각자의 왕복이라 겹쳐서 합이 더 크다.)
import Foundation

public struct FirstSyncTiming: Equatable, Sendable {
    public struct Room: Equatable, Sendable {
        public let name: String
        public let skipped: Bool
        public let prep: TimeInterval
        public let get: TimeInterval
        public let apply: TimeInterval
        public let after: TimeInterval
        public let events: Int
        public let pages: Int

        public init(name: String, skipped: Bool = false, prep: TimeInterval = 0, get: TimeInterval = 0, apply: TimeInterval = 0,
                    after: TimeInterval = 0, events: Int = 0, pages: Int = 0) {
            self.name = name; self.skipped = skipped
            self.prep = max(0, prep); self.get = max(0, get); self.apply = max(0, apply); self.after = max(0, after)
            self.events = max(0, events); self.pages = max(0, pages)
        }

        public var total: TimeInterval { prep + get + apply + after }
    }

    /// 방 줄 수 상한(로그가 진단 기록을 밀어내지 않게 — 방 상한 32 를 넉넉히 덮는다).
    public static let maxRooms = 64

    public private(set) var rooms: [Room] = []
    /// 방 목록 응답(`GET /v2/rooms`) 왕복.
    public var listing: TimeInterval = 0
    /// 바퀴 전체(목록 요청부터 방 루프 끝까지).
    public var total: TimeInterval = 0
    /// #1036: 방들의 첫 페이지를 동시에 받은 실제 경과 시간(0 = 받지 않음). 방별 `get` 은 각자의 왕복이라 겹쳐 있어, 합이 이 값보다 크다.
    public var fetchWall: TimeInterval = 0

    public init() {}

    public mutating func add(_ room: Room) {
        guard rooms.count < Self.maxRooms else { return }
        rooms.append(room)
    }

    static func ms(_ seconds: TimeInterval) -> Int { Int((max(0, seconds) * 1000).rounded()) }

    /// 방 하나의 줄.
    public static func line(_ room: Room) -> String {
        if room.skipped { return "first-sync \(room.name): skipped (nothing new)" }
        return "first-sync \(room.name): \(ms(room.total)) ms — prep \(ms(room.prep)) · get \(ms(room.get)) · apply \(ms(room.apply))"
            + " · after \(ms(room.after)) · events \(room.events) · pages \(room.pages)"
    }

    public var roomLines: [String] { rooms.map(Self.line) }

    /// 요약 한 줄(진단 기록 머리). 방이 없으면 nil.
    public var summary: String? {
        guard !rooms.isEmpty else { return nil }
        let skipped = rooms.filter(\.skipped).count
        func sum(_ key: KeyPath<Room, TimeInterval>) -> Int { Self.ms(rooms.reduce(0) { $0 + $1[keyPath: key] }) }
        let events = rooms.reduce(0) { $0 + $1.events }
        var line = "first-sync rooms: \(rooms.count) (skipped \(skipped)) · total \(Self.ms(total)) ms — listing \(Self.ms(listing))"
        if fetchWall > 0 { line += " · fetch-wall \(Self.ms(fetchWall))" }
        line += " · prep \(sum(\.prep)) · get \(sum(\.get)) · apply \(sum(\.apply)) · after \(sum(\.after)) · events \(events)"
        if let slowest = rooms.filter({ !$0.skipped }).max(by: { $0.total < $1.total }) {
            line += " · slowest \(slowest.name) \(Self.ms(slowest.total))"
        }
        return line
    }
}
