// 전체 화면 사진 보기 「좌우로 밀어 이전·다음 사진」 판정(순수 로직, Linux `swift test`) — 오너 2026-12-05, #960.
// 앱(`ZoomableImageView`)은 확대하지 않은(줌 1) 상태에서 가로로 시작한 끌기만 받는다 — 확대 중 한 손가락 끌기는 사진 이동이다.
// 넘길지는 손을 뗄 때 이 판정으로 정한다. 끄는 동안 사진은 손가락을 따라 옆으로 움직이고(오너 2026-12-05 2차), 그쪽에 넘길 사진이
// 없으면(끝) `edgeOffset` 만큼만 — 고무줄처럼 덜 따라오다가 손을 떼면 제자리로 튕겨 돌아간다(「여기가 끝」).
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
    /// 끝에서 끌 때의 저항 — UIScrollView 바운스와 같은 식의 계수. 작을수록 덜 따라온다.
    public static let edgeResistance = 0.55

    /// 끝(그쪽에 넘길 사진이 없음)에서 `dx` 만큼 끌었을 때 사진이 실제로 움직일 거리(pt) — 고무줄.
    /// 처음엔 손가락의 약 `edgeResistance` 배로 따라오다 멀리 끌수록 더 무거워진다. 부호는 `dx` 와 같고, 크기는 늘 `|dx|` 보다 작으며 `width` 를 넘지 않는다
    /// (화면 너비만큼 끌어도 약 0.35배). `width` 가 0 이하면 움직이지 않는다.
    public static func edgeOffset(dx: Double, width: Double) -> Double {
        guard width > 0, dx != 0 else { return 0 }
        let pulled = abs(dx) * width * edgeResistance / (width + edgeResistance * abs(dx))
        return dx < 0 ? -pulled : pulled
    }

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
