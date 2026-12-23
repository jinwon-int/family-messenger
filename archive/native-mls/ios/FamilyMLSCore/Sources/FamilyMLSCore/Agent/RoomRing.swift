// 방 앞의 둘레 표지(「A 둘레」): 불을 둘러앉은 모양으로 「누가 있는 방인가」를 보인다. 여기는 자리만 정하고 그리기는 앱(`RoomRingMark`)이 한다.
// 웹 `strings.js` ringSeats · `icons.js` ringPoints 와 같은 규칙. 웹은 MLS 명단을 보지만 iOS 목록은 방마다 엔진을 열지 않으므로 말한 사람으로
// 근사한다(`RoomGlance.isOneToOne` 과 같은 결). 순수 로직(Linux `swift test`).
import Foundation

public enum RoomRing {
    public enum Seat: Equatable {
        case person, agent
    }

    public struct Point: Equatable {
        public let x: Double
        public let y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    /// 둘레에 찍는 점의 최대 수. 정확한 수는 방 머리의 「멤버 N」이 말한다.
    public static let maxSeats = 5

    /// 나 → 에이전트 → 나머지 사람. 나는 말하지 않았어도 늘 있다. 목록이 쓴다 — 방 머리는 명단을 알므로 `RoomRoster.seats`.
    public static func seats(_ glance: RoomGlance?, myDevice: DeviceID) -> [Seat] {
        let me = MessageRecord.actor(of: myDevice)
        return seats(agents: glance?.agents.count ?? 0, people: glance?.people.filter { $0 != me }.count ?? 0)
    }

    /// 나를 뺀 에이전트 · 사람 수 → 자리. 다섯에서 잘릴 때 사람이나 에이전트가 통째로 빠지면 마지막 자리를 그쪽에 준다(다른 사람이 있는 방이
    /// 나와 에이전트만 있는 방으로 보이지 않게).
    static func seats(agents: Int, people: Int) -> [Seat] {
        let others = [Seat](repeating: .agent, count: agents) + [Seat](repeating: .person, count: people)
        var shown = Array(others.prefix(maxSeats - 1))
        if let missing = others.first(where: { !shown.contains($0) }) { shown[shown.count - 1] = missing }
        return [.person] + shown
    }

    /// 둘레에 `count` 명이 같은 간격으로 앉는 자리(기본은 44 격자). 첫 자리(나)는 늘 맨 아래고, 거기서 왼쪽 · 위 · 오른쪽으로 돈다.
    public static func points(count: Int, center: Double = 22, radius: Double = 14) -> [Point] {
        (0..<count).map { index in
            let angle = Double.pi / 2 + Double(index) * 2 * Double.pi / Double(count)
            return Point(x: center + radius * cos(angle), y: center + radius * sin(angle))
        }
    }
}
