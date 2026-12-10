// #927 E3: 대화방 타임라인의 행을 「화면에 걸쳤을 때만」 접근성 트리에 올린다.
//
// 대화방은 진입 때 최근 120행을 lazy 없이 모두 만든다(#497 A6 — 미배치 행의 높이 추정이 화면을 튀게 했다). 그 대가로 앱 밖 보조 기술
// (음성 명령 · 스위치 제어 · 화면 읽기)이 화면 요소 목록을 요청하면 주 스레드가 그 행들의 글(링크 · 표 · 목록)을 전부 풀어야 했다.
// E2(#937)는 최근 30행만 남겼지만 음성 명령처럼 계속 요청하는 쪽 앞에서는 부족했다(빌드 164, 2026-12-11: 120초 중 CPU 90초).
//
// 여기서는 배치를 건드리지 않고 트리만 줄인다: 행마다 `onScrollVisibilityChange` 로 자기가 화면에 걸쳤는지 알고, 걸치지 않은 동안은
// `accessibilityHidden` 이다. 상태가 행 안에 있어 스크롤 중 방 화면 body 를 다시 계산하지 않는다(행 하나만 다시 그린다).
// lazy 목록과 같은 성질이 된다 — 화면 밖 행은 트리에 없고, 스크롤해 들어오면 생긴다(E2 와 달리 오래된 글도 화면에 오면 읽힌다).
import SwiftUI

struct OnScreenAccessibility: ViewModifier {
    /// iOS 17 이하(화면 보고 API 없음): 최근 `TimelineTail.accessibleRows` 행 안인가 — E2 그대로.
    let recent: Bool
    /// iOS 18+: 이 행의 화면 보고가 아직 없을 때의 값 — 최근 `TimelineTail.unreportedAccessibleRows` 행 안인가.
    let recentUnreported: Bool
    /// 마지막 화면 보고. nil = 아직 보고 없음(만들어진 뒤 한 번도 화면 경계를 넘지 않았다).
    @State private var onScreen: Bool?

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .accessibilityHidden(!(onScreen ?? recentUnreported))
                .onScrollVisibilityChange(threshold: TimelineTail.onScreenThreshold) { visible in
                    if onScreen != visible { onScreen = visible }
                }
        } else {
            content.accessibilityHidden(!recent)
        }
    }
}

extension View {
    /// 타임라인 행 `id` 에 화면 기준 접근성 창을 건다. `recentHidden` · `unreportedHidden` 은 `TimelineTail.accessibilityHidden` 의 두 결과
    /// (`keep:` 기본값 · `unreportedAccessibleRows`) — 방 화면이 body 마다 한 번씩만 만든다.
    func onScreenAccessibility(id: Int64, recentHidden: Set<Int64>, unreportedHidden: Set<Int64>) -> some View {
        modifier(OnScreenAccessibility(recent: !recentHidden.contains(id), recentUnreported: !unreportedHidden.contains(id)))
    }
}
