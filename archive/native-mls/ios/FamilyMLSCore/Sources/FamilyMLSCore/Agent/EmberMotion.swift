// 둘레 표지 「불씨」(#1233)가 바뀌는 순간의 움직임. 상태가 바뀐 그때 한 번뿐이고 0.4초 안에 끝난다. 되풀이하지 않는다.
// 웹 `styles.css` 의 `mark-*` keyframes 와 같은 시간과 곡선. 순수 로직(Linux `swift test`) — 그리기는 앱(`RoomRingMark`)이 한다.
import Foundation

/// 바뀐 뒤 `t` 초의 모습. 값은 모두 0…1 이다.
public struct EmberMotion: Equatable {
    /// 가장 긴 움직임(연기가 다 그려질 때)까지.
    public static let duration: TimeInterval = 0.4

    public let t: TimeInterval

    public init(t: TimeInterval) { self.t = min(max(t, 0), Self.duration) }

    /// 불이 바닥에서 선다: 0 = 가로 0.7 · 세로 0.15, 1 = 제 크기.
    public var rise: Double { part(0.32, curve: (0.2, 0.8, 0.3, 1)) }
    /// 불이 주저앉으며 사라진다: 1 = 다 사라졌다.
    public var fall: Double { part(0.2, curve: (0.5, 0, 0.8, 0.4)) }
    /// 답변 필요의 원이 가운데에서 찬다.
    public var fill: Double { part(0.2, curve: (0.2, 0.8, 0.3, 1)) }
    /// 원이 가운데로 줄어든다: 1 = 다 줄었다.
    public var drain: Double { part(0.2, curve: (0.4, 0, 0.7, 0.5)) }
    /// 물음표가 나타난다.
    public var ask: Double { part(0.12, after: 0.12) }
    /// 달아오른 숯이 나타난다.
    public var embers: Double { part(0.1, after: 0.12) }
    /// 연기가 그려진다.
    public var smoke: Double { part(0.24, after: 0.16, curve: (0, 0, 0.58, 1)) }
    /// 읽은 숯이 나타나고, 숯과 연기가 걷힌다.
    public var cool: Double { part(0.16) }

    private func part(_ length: TimeInterval, after delay: TimeInterval = 0, curve: (Double, Double, Double, Double)? = nil) -> Double {
        let x = min(max((t - delay) / length, 0), 1)
        guard let curve, x > 0, x < 1 else { return x }
        return Self.bezier(x, curve)
    }

    /// CSS `cubic-bezier(x1, y1, x2, y2)`: 가로가 x 인 곳의 세로.
    static func bezier(_ x: Double, _ c: (Double, Double, Double, Double)) -> Double {
        func at(_ s: Double, _ a: Double, _ b: Double) -> Double {
            let r = 1 - s
            return 3 * r * r * s * a + 3 * r * s * s * b + s * s * s
        }
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if at(middle, c.0, c.2) < x { low = middle } else { high = middle }
        }
        return at((low + high) / 2, c.1, c.3)
    }
}
