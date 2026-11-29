// #911 Siri·단축어 「목적지 찾기」(처음 이름 「길안내」) — 말한 목적지를 지도에서 찾아 티맵 길안내로 연다. 메시지·에이전트 방과 무관(보내기 없음).
// 결정(후속): 결과가 2곳 이상이면 앞의 최대 3곳을 「이름 · 주소」로 보여 주고 `requestDisambiguation`으로 고르게 한다(말·터치).
// 결정(후속, 2026-11-29 오너): 다시 말하기 — 후보 질문에 들은 말을 보여 주고 끝에 「다시 말하기」를 붙인다. 고르거나 결과가 없으면
// `requestValue`로 다시 묻고 새로 찾는다(한 실행 최대 `TmapRoute.retryMax`번). 다시 물을 수 있는 동안은 1곳이어도 묻는다.
// 결정(후속): 「앱을 사용하는 동안」 위치로 근처 우선 검색 — 현재 위치 주변 반경 `TmapRoute.nearbyRadiusMeters`를 검색 범위로 준다.
// 위치를 못 얻으면(거부·제한·시간 초과) 대한민국 전체 범위(`TmapRoute.korea`)로 찾고, 국외 결과는 늘 뺀다(티맵은 국내만). 위치는 기기 안에서 MapKit 검색 범위로만 쓰고 한데 서버로 보내지 않는다.
// `openAppWhenRun = true`: 앱 프로세스에서 `UIApplication.open`으로 연다 — 최소 iOS 16이라 `OpenURLIntent`(iOS 18+)를 쓰지 않는다.
// 규칙(검색어·URL·문장)은 Core `TmapRoute`(Linux 테스트). 이 파일은 Linux 스모크 복사 대상이 아니다 — AppIntents·MapKit·UIKit은 Apple 전용.
import AppIntents
import CoreLocation
import FamilyMLSCore
import MapKit
import UIKit

struct NavigateIntent: AppIntent {
    static var title: LocalizedStringResource = "목적지 찾기"
    static var description = IntentDescription(
        "말한 목적지를 지도에서 찾아 티맵으로 엽니다. 현재 위치 근처를 먼저 찾고, 위치가 없으면 국내 전체에서 찾습니다. 지점 이름까지 말하면 더 정확합니다.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "목적지", requestValueDialog: "어디로 갈까요?")
    var destination: String

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$destination) 찾아 티맵으로 열기")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard var query = TmapRoute.query(destination) else { throw NavigateFailure(reason: TmapRoute.badQuery) }
        let region = await Self.searchRegion()
        var retriesLeft = TmapRoute.retryMax
        var chosen: MKMapItem?
        // #911 후속: 잘못 들었으면 같은 실행 안에서 다시 말해 새로 찾는다(최대 `TmapRoute.retryMax`번).
        while chosen == nil {
            let candidates = await Self.candidates(query, in: region)
            if candidates.isEmpty {
                guard retriesLeft > 0 else { throw NavigateFailure(reason: TmapRoute.notFound) }
                retriesLeft -= 1
                query = try await reask(TmapRoute.notFoundRetryDialog(heard: query))
                continue
            }
            guard TmapRoute.shouldAsk(candidates: candidates.count, retriesLeft: retriesLeft) else {
                chosen = candidates[0]  // 다시 물을 수 없고 1곳이면 묻지 않는다
                break
            }
            let labels = TmapRoute.labels(candidates.map { (TmapRoute.candidateName($0.name, query: query), Self.address($0)) })
            let picked = try await $destination.requestDisambiguation(
                among: TmapRoute.choices(labels, retriesLeft: retriesLeft),
                dialog: IntentDialog(stringLiteral: TmapRoute.chooseDialog(heard: query)))
            if picked == TmapRoute.retryOption, retriesLeft > 0, !labels.contains(picked) {
                retriesLeft -= 1
                query = try await reask(TmapRoute.retryDialog)
                continue
            }
            guard let index = labels.firstIndex(of: picked) else { throw NavigateFailure(reason: TmapRoute.notFound) }
            chosen = candidates[index]
        }
        guard let item = chosen else { throw NavigateFailure(reason: TmapRoute.notFound) }
        let coordinate = item.placemark.coordinate
        let name = TmapRoute.goalName(item.name, query: query)  // 한글 이름이 없는 장소는 말한 검색어로(#911)
        guard let url = TmapRoute.url(name: name, latitude: coordinate.latitude, longitude: coordinate.longitude) else {
            throw NavigateFailure(reason: TmapRoute.notFound)
        }
        guard await UIApplication.shared.open(url, options: [:]) else { throw NavigateFailure(reason: TmapRoute.cannotOpen) }
        return .result(dialog: IntentDialog(stringLiteral: TmapRoute.opening(name)))
    }
}

extension NavigateIntent {
    /// 다시 묻고 새 검색어를 받는다. 알아듣지 못한 말이면 끝낸다.
    @MainActor
    private func reask(_ dialog: String) async throws -> String {
        let again = try await $destination.requestValue(IntentDialog(stringLiteral: dialog))
        guard let query = TmapRoute.query(again) else { throw NavigateFailure(reason: TmapRoute.badQuery) }
        return query
    }

    /// 검색 범위 — 현재 위치 주변(근처 우선), 위치가 없으면 대한민국 전체(범위를 비우면 미국 결과가 나왔다, #911). 다시 찾을 때도 같은 범위.
    @MainActor
    static func searchRegion() async -> MKCoordinateRegion {
        if let here = await OneShotLocation.current() {
            let span = TmapRoute.nearbyRadiusMeters * 2
            return MKCoordinateRegion(center: here, latitudinalMeters: span, longitudinalMeters: span)
        }
        let area = TmapRoute.korea
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: area.latitude, longitude: area.longitude),
            span: MKCoordinateSpan(latitudeDelta: area.latitudeDelta, longitudeDelta: area.longitudeDelta))
    }

    /// 검색 → 국내 결과 앞의 최대 `TmapRoute.candidateMax`곳. 범위는 우선일 뿐이라 MapKit이 밖의 장소도 낸다 → 티맵이 못 가는 국외 결과는 뺀다.
    @MainActor
    static func candidates(_ query: String, in region: MKCoordinateRegion) async -> [MKMapItem] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = region
        let found = (try? await MKLocalSearch(request: request).start())?.mapItems ?? []
        let domestic = found.filter {
            let at = $0.placemark.coordinate
            return TmapRoute.domestic(countryCode: $0.placemark.countryCode, latitude: at.latitude, longitude: at.longitude)
        }
        return Array(domestic.prefix(TmapRoute.candidateMax))
    }

    /// 후보 라벨의 주소 — 도로명 + 번지, 없으면 동네(시·구), 없으면 nil.
    static func address(_ item: MKMapItem) -> String? {
        let placemark = item.placemark
        let street = [placemark.thoroughfare, placemark.subThoroughfare].compactMap { $0 }.joined(separator: " ")
        if !street.isEmpty { return street }
        return placemark.subLocality ?? placemark.locality
    }
}

/// 실패는 단축어·Siri를 멈추게 던진다 — 사유 문장을 그대로 보인다(`SendToAgentFailure`와 같은 모양).
struct NavigateFailure: Error, CustomLocalizedStringResourceConvertible {
    let reason: String
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: reason) }
}

/// 현재 위치 한 번(근처 우선 검색용). 권한을 아직 묻지 않았으면 「앱을 사용하는 동안」을 묻는다.
/// 거부·제한이면 바로 nil, 그 밖에는 `TmapRoute.locationTimeout` 안에 못 얻으면 nil(= 대한민국 전체 범위).
@MainActor
final class OneShotLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocationCoordinate2D?, Never>?

    static func current() async -> CLLocationCoordinate2D? {
        let box = OneShotLocation()
        return await box.run()
    }

    private static func access(_ status: CLAuthorizationStatus) -> TmapRoute.LocationAccess {
        switch status {
        case .notDetermined: return .asking
        case .authorizedWhenInUse, .authorizedAlways: return .allowed
        default: return .unavailable
        }
    }

    private func run() async -> CLLocationCoordinate2D? {
        let status = manager.authorizationStatus
        guard let timeout = TmapRoute.locationTimeout(Self.access(status)) else { return nil }
        // 권한이 있고 기기가 최근 위치를 이미 갖고 있으면 기다리지 않는다(#911: 새 위치 대기가 시간을 넘겼다).
        if Self.access(status) == .allowed, let last = manager.location,
           TmapRoute.usableCachedLocation(age: -last.timestamp.timeIntervalSinceNow, horizontalError: last.horizontalAccuracy) {
            return last.coordinate
        }
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            if status == .notDetermined { manager.requestWhenInUseAuthorization() } else { manager.requestLocation() }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                self?.finish(nil)
            }
        }
    }

    private func finish(_ coordinate: CLLocationCoordinate2D?) {
        continuation?.resume(returning: coordinate)
        continuation = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            switch Self.access(status) {
            case .allowed: self.manager.requestLocation()
            case .unavailable: self.finish(nil)
            case .asking: break  // 아직 답하지 않음
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coordinate = locations.last?.coordinate
        Task { @MainActor in self.finish(coordinate) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
}
