// #911 Siri·단축어 「길안내」 — 말한 목적지를 지도에서 찾아(첫 결과) 티맵 길안내로 연다. 메시지·에이전트 방과 무관(보내기 없음).
// 결정: 위치 권한을 새로 요청하지 않는다 → `MKLocalSearch` 자연어 검색(지역 지정 없음, 전국). 지점 이름까지 말하면 정확하다.
// `openAppWhenRun = true`: 앱 프로세스에서 `UIApplication.open`으로 연다 — 최소 iOS 16이라 `OpenURLIntent`(iOS 18+)를 쓰지 않는다.
// 규칙(검색어·URL·문장)은 Core `TmapRoute`(Linux 테스트). 이 파일은 Linux 스모크 복사 대상이 아니다 — AppIntents·MapKit·UIKit은 Apple 전용.
import AppIntents
import FamilyMLSCore
import MapKit
import UIKit

struct NavigateIntent: AppIntent {
    static var title: LocalizedStringResource = "길안내"
    static var description = IntentDescription(
        "말한 목적지를 지도에서 찾아 티맵 길안내로 엽니다. 위치 권한 없이 전국에서 찾으므로 지점 이름까지 말하면 더 정확합니다.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "목적지", requestValueDialog: "어디로 갈까요?")
    var destination: String

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$destination)(으)로 길안내")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let query = TmapRoute.query(destination) else { throw NavigateFailure(reason: TmapRoute.badQuery) }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        guard let item = (try? await MKLocalSearch(request: request).start())?.mapItems.first else {
            throw NavigateFailure(reason: TmapRoute.notFound)
        }
        let coordinate = item.placemark.coordinate
        let name = item.name ?? query
        guard let url = TmapRoute.url(name: name, latitude: coordinate.latitude, longitude: coordinate.longitude) else {
            throw NavigateFailure(reason: TmapRoute.notFound)
        }
        guard await UIApplication.shared.open(url, options: [:]) else { throw NavigateFailure(reason: TmapRoute.cannotOpen) }
        return .result(dialog: IntentDialog(stringLiteral: TmapRoute.opening(name)))
    }
}

/// 실패는 단축어·Siri를 멈추게 던진다 — 사유 문장을 그대로 보인다(`SendToAgentFailure`와 같은 모양).
struct NavigateFailure: Error, CustomLocalizedStringResourceConvertible {
    let reason: String
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: reason) }
}
