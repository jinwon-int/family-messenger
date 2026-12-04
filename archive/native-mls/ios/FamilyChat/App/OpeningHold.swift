// 오프닝 최소 표시(디자인 4차 후속, 2026-12-05 오너 「오프닝 화면은 너무 빨리 전환돼서 안 보여」).
// 오프닝은 원래 앱 단계가 `.starting`·`.checking` 인 동안만 보인다. 저장된 설치는 등록 확인이 금방 끝나서
// 그림이 한 순간 스치고 방 목록으로 넘어갔다. 차가운 시작에서는 첫 화면이 뜬 뒤 `minimumNanoseconds` 동안
// 다음 화면(방 목록·서버 선택·로그인·등록) 대신 오프닝을 붙잡는다. 처음 설치한 기기도 오프닝을 본 뒤 서버 선택으로 간다.
// SwiftUI 없이 판단만 하는 타입 — FamilyChatTests/OpeningHoldTests 가 표로 확인한다.
import Foundation

enum OpeningHold {
    /// 첫 화면부터 오프닝이 머무는 최소 시간. 4차 그림 + 워드마크 + 부제 한 줄을 읽을 만큼.
    static let minimumNanoseconds: UInt64 = 2_000_000_000

    /// 지금 오프닝을 붙잡아 둘지.
    /// - minimumElapsed: 차가운 시작 뒤 최소 시간이 지났다.
    /// - roomRequested: 알림을 눌러 앱을 열었다 — 사용자가 고른 방으로 바로 간다.
    /// - fatal: 치명 오류 화면은 가리지 않는다.
    static func shouldHold(minimumElapsed: Bool, roomRequested: Bool, fatal: Bool) -> Bool {
        !minimumElapsed && !roomRequested && !fatal
    }
}
