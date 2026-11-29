// #911 Siri·단축어 「목적지 찾기」(처음 이름 「길안내」)의 순수 규칙 — 말한 목적지를 검색어로 다듬고, 고른 장소를 티맵 길안내 URL로 만든다.
// URL 형식 `tmap://route?goalname=<이름>&goalx=<경도>&goaly=<위도>`는 공식 문서가 아니라 커뮤니티 보고 형식이다
// (SK open API Q&A 2026-11-12). iPhone에서 목적지 1곳이 잡히는 것은 2026-11-29 단축어로 확인했다
// (iphone-agent-cast docs/shortcuts/tmap-route.md, 서울역). 경유지는 반영되지 않는다는 보고가 있어 쓰지 않는다.
import Foundation

public enum TmapRoute {
    /// 검색어 최대 길이(글자). 장소 이름 한두 마디를 넘는 말은 받아쓰기 잡음일 가능성이 크다.
    public static let queryMax = 60

    /// 말한 목적지 → 검색어. 앞뒤 공백·줄바꿈을 지우고 안쪽 공백을 하나로 줄인다. 비었거나 `queryMax`를 넘으면 nil.
    public static func query(_ spoken: String) -> String? {
        let words = spoken.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        let joined = words.joined(separator: " ")
        guard !joined.isEmpty, joined.count <= queryMax else { return nil }
        return joined
    }

    /// 고른 장소의 이름·좌표 → 티맵 길안내 URL. 이름이 비었거나 좌표가 범위 밖이면 nil.
    /// 이름의 `&`·`=`·`+`·`#`·`?`·`/`도 인코딩한다(`URLComponents.queryItems`는 값 안의 `&`를 그대로 둔다).
    public static func url(name: String, latitude: Double, longitude: Double) -> URL? {
        guard latitude.isFinite, longitude.isFinite,
              (-90.0...90.0).contains(latitude), (-180.0...180.0).contains(longitude) else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: valueAllowed) else {
            return nil
        }
        return URL(string: "tmap://route?goalname=\(encoded)&goalx=\(coordinate(longitude))&goaly=\(coordinate(latitude))")
    }

    /// 좌표 문자열 — 소수 6자리(약 0.1 m), 로캘과 무관하게 점(.)을 쓴다.
    static func coordinate(_ value: Double) -> String {
        String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    static let valueAllowed: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&=+#?/")
        return set
    }()

    /// #911 후속: 근처 우선 검색 — 현재 위치를 얻으면 그 주변 반경(m)을 검색 범위로 준다(MapKit은 범위 밖도 낼 수 있다 = 우선일 뿐).
    /// 위치를 못 얻으면(거부·제한·시간 초과) 전국 검색 그대로.
    public static let nearbyRadiusMeters = 20_000.0
    /// 위치를 기다리는 시간(초). 권한을 아직 묻지 않았으면(첫 실행) 오너가 권한 창에 답할 시간을 준다.
    public static let locationWait = 2.5
    public static let locationPromptWait = 15.0

    /// 권한 상태에 따른 대기 시간. `asking` = 권한 창이 뜰 상태(notDetermined). 쓸 수 없으면(denied·restricted) nil = 기다리지 않는다.
    public enum LocationAccess: Equatable { case asking, allowed, unavailable }
    public static func locationTimeout(_ access: LocationAccess) -> Double? {
        switch access {
        case .asking: return locationPromptWait
        case .allowed: return locationWait
        case .unavailable: return nil
        }
    }

    /// #911 후속: 후보 고르기 — 검색 결과 앞의 최대 `candidateMax`곳을 「이름 · 주소」로 보여 주고 고르게 한다(1곳이면 묻지 않는다).
    public static let candidateMax = 3

    /// 후보 라벨. 주소가 없거나 이름과 같으면 이름만. 같은 라벨이 겹치면 뒤의 것에 「(2)」「(3)」을 붙여 고른 것을 되찾을 수 있게 한다.
    public static func labels(_ places: [(name: String, detail: String?)]) -> [String] {
        var seen: [String: Int] = [:]
        return places.prefix(candidateMax).map { place in
            let name = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = (place.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let base = detail.isEmpty || detail == name ? name : "\(name) · \(detail)"
            let n = (seen[base] ?? 0) + 1
            seen[base] = n
            return n == 1 ? base : "\(base) (\(n))"
        }
    }

    /// Siri·단축어가 보이고 읽는 문장.
    public static func opening(_ name: String) -> String { "\(name)(으)로 티맵을 엽니다." }
    public static let chooseDialog = "어느 곳으로 갈까요?"
    public static let badQuery = "목적지를 알아듣지 못했어요. 장소 이름을 다시 말해 주세요."
    public static let notFound = "그 장소를 찾지 못했어요. 지점 이름까지 조금 더 자세히 말해 주세요."
    public static let cannotOpen = "티맵을 열 수 없어요. 티맵이 설치돼 있는지 확인해 주세요."
}
