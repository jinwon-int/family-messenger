// 전체 화면 사진 보기 「좌우로 밀어 이전·다음 사진」 판정(순수 로직, Linux `swift test`) — 오너 2026-12-05, #960.
// 앱(`ZoomableImageView`)은 확대하지 않은(줌 1) 상태에서 가로로 시작한 끌기만 받는다 — 확대 중 한 손가락 끌기는 사진 이동이다.
// 위·아래로 밀어 닫기(`PhotoSwipeDismiss`)와 같은 원칙: 끄는 동안 사진은 따라 움직이지 않고, 손을 뗄 때 이 판정으로 넘긴다.
//
// 방향(iOS 사진 앱과 같다): **왼쪽으로 밀기 = 다음(더 최신) 사진**, 오른쪽으로 밀기 = 이전(더 오래된) 사진.
// 판정(모두 만족해야 넘김):
//   - 왼쪽 또는 오른쪽으로 `minimumDistance` 이상 이동
//   - 가로 이동이 세로 이동의 `horizontalDominance` 배보다 큼 — 비스듬한 끌기는 넘기지 않는다
import Foundation

public enum PhotoSwipePage {
    /// 왼쪽이나 오른쪽으로 이만큼(pt) 이상 밀어야 한다.
    public static let minimumDistance = 60.0
    /// 가로 이동이 세로 이동의 이 배수보다 커야 한다.
    public static let horizontalDominance = 1.5

    /// 넘길 방향: `+1` = 다음(더 최신, 왼쪽으로 밀기) · `-1` = 이전(더 오래된, 오른쪽으로 밀기) · `0` = 넘기지 않음.
    /// - Parameters:
    ///   - dx: 오른쪽(+)·왼쪽(-)으로 움직인 거리(pt)
    ///   - dy: 아래(+)·위(-)로 움직인 거리(pt) — UIKit 좌표
    public static func step(dx: Double, dy: Double) -> Int {
        let horizontal = abs(dx)
        guard horizontal >= minimumDistance, horizontal > abs(dy) * horizontalDominance else { return 0 }
        return dx < 0 ? 1 : -1
    }

    /// 지금 사진(`from`)에서 `step` 방향으로 열어 볼 사진 후보 — 가까운 것부터. 앱은 앞에서부터 열어 보고 사진으로 열리는 첫 것을 보인다
    /// (열 수 없는 사진은 건너뛴다). `seqs` 는 같은 방의 사진 첨부 seq(순서 무관, 중복 허용). `from` 이 목록에 없어도 seq 크기로 자리를 정한다.
    /// - Returns: `step` 이 `+1` 이면 `from` 보다 큰 seq 오름차순, `-1` 이면 작은 seq 내림차순. 그 밖의 `step` 은 빈 목록.
    public static func candidates(_ seqs: [Int64], from: Int64, step: Int) -> [Int64] {
        let unique = Set(seqs)
        switch step {
        case 1: return unique.filter { $0 > from }.sorted()
        case -1: return unique.filter { $0 < from }.sorted(by: >)
        default: return []
        }
    }
}
