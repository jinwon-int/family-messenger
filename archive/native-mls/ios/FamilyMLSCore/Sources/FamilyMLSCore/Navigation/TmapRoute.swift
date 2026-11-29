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
    /// 위치를 못 얻으면(거부·제한·시간 초과) `korea` 범위로 검색한다 — 범위를 비우면 MapKit이 한국을 우선하지 않는다
    /// (2026-11-29 실기기 「스타벅스」 후보 3개가 모두 미국 캘리포니아였다, #911 시험 코멘트).
    public static let nearbyRadiusMeters = 20_000.0

    /// 검색 범위(위도·경도 중심과 폭, 도). MapKit `MKCoordinateRegion`으로 그대로 옮긴다.
    public struct SearchArea: Equatable {
        public let latitude: Double
        public let longitude: Double
        public let latitudeDelta: Double
        public let longitudeDelta: Double

        public func contains(latitude lat: Double, longitude lon: Double) -> Bool {
            guard lat.isFinite, lon.isFinite else { return false }
            return abs(lat - latitude) <= latitudeDelta / 2 && abs(lon - longitude) <= longitudeDelta / 2
        }
    }

    /// 대한민국 전체를 덮는 검색 범위(위도 33.0–38.7, 경도 124.5–132.0) — 마라도·백령도·독도까지. 직사각형이라
    /// 후쿠오카·쓰시마 같은 이웃 땅도 들어온다 → 국내 판정은 `domestic`(나라 코드 우선)으로 한다.
    public static let korea = SearchArea(latitude: 35.85, longitude: 128.25, latitudeDelta: 5.7, longitudeDelta: 7.5)

    /// 티맵은 국내 길안내만 하므로 위치가 있든 없든 국외 검색 결과는 후보에서 뺀다.
    /// 나라 코드(ISO, 예 `KR`)가 있으면 그것만 보고, 없을 때만 `korea` 범위로 어림한다.
    public static func domestic(countryCode: String?, latitude: Double, longitude: Double) -> Bool {
        if let code = countryCode?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty {
            return code.uppercased() == "KR"
        }
        return korea.contains(latitude: latitude, longitude: longitude)
    }
    /// 위치를 기다리는 시간(초). 권한을 아직 묻지 않았으면(첫 실행) 오너가 권한 창에 답할 시간을 준다.
    /// 권한이 이미 있을 때 새 위치를 기다리는 시간. 2.5 s였을 때 2026-11-29 실기기(권한 「사용하는 동안」)에서 위치를 못 얻고
    /// 범위 없이 검색했다(#911 코멘트) — `requestLocation`은 정확도를 채울 때까지 몇 초 걸릴 수 있다.
    public static let locationWait = 6.0
    public static let locationPromptWait = 15.0

    /// 최근 위치 재사용 — 기기가 이미 가진 위치(`CLLocationManager.location`)가 충분히 새롭고 정확하면 기다리지 않고 바로 쓴다.
    /// 근처 우선 반경(`nearbyRadiusMeters` 20 km)에 비해 10분 · 1 km 오차는 작다.
    public static let cachedLocationMaxAge = 600.0
    public static let cachedLocationMaxError = 1_000.0

    /// `age` = 지금 − 위치 시각(초), `horizontalError` = 수평 오차(m, 음수 = 잘못된 위치). 둘 다 범위 안이어야 쓴다.
    public static func usableCachedLocation(age: Double, horizontalError: Double) -> Bool {
        guard age.isFinite, horizontalError.isFinite else { return false }
        return (0...cachedLocationMaxAge).contains(age) && (0...cachedLocationMaxError).contains(horizontalError)
    }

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

    /// #911 후속: 장소 이름 한글 우선 — MapKit은 한글 이름이 없는 장소를 영어 이름으로 준다(2026-11-29 실기기 「신세계 백화점」 →
    /// 후보 `Shinsegae…`, 고르면 티맵 목적지 이름도 영어). 앱 언어(`CFBundleDevelopmentRegion: ko`)와 무관하다.
    /// 길안내는 좌표로 잡으므로 이름은 화면에 보이는 표지일 뿐이다.
    public static func hasHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0xAC00...0xD7A3, 0x1100...0x11FF, 0x3130...0x318F: return true
            default: return false
            }
        }
    }

    /// 티맵 목적지 이름. 장소 이름에 한글이 있거나 검색어에도 한글이 없으면(영어로 말한 경우) 장소 이름,
    /// 장소 이름이 한글 없이 오고 검색어가 한글이면 오너가 말한 검색어를 쓴다. 장소 이름이 비면 검색어.
    public static func goalName(_ placeName: String?, query: String) -> String {
        let name = (placeName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return query }
        return hasHangul(name) || !hasHangul(query) ? name : query
    }

    /// 후보 라벨의 이름 부분. `goalName`이 검색어로 바뀌었으면 지점을 구별할 수 있게 원래 이름을 괄호로 붙인다
    /// (예 「신세계 백화점 (Shinsegae Gangnam)」).
    public static func candidateName(_ placeName: String?, query: String) -> String {
        let name = (placeName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let goal = goalName(placeName, query: query)
        return name.isEmpty || goal == name ? goal : "\(goal) (\(name))"
    }

    /// #911 후속: 다시 말하기 — Siri가 목적지를 잘못 들었을 때(2026-11-29 「남천자이」 → 「남천타이」) 같은 실행 안에서
    /// 다시 물어 새로 검색한다. 후보 끝에 `retryOption`을 붙이고, 결과가 없을 때도 다시 묻는다. 한 실행에서 최대 `retryMax`번.
    /// 상한은 Siri 음성 고르기가 되풀이될 수 있다는 보고(Apple Developer Forums 728695, 비공식) 때문에 둔다.
    public static let retryMax = 2
    public static let retryOption = "다시 말하기"
    public static let retryDialog = "다시 말해 주세요. 지점 이름까지 말하면 더 정확해요."

    /// 후보 고르기 목록. 다시 물을 수 있으면 끝에 `retryOption`을 붙인다(장소 라벨과 같으면 붙이지 않는다 — 고른 것을 가를 수 없다).
    public static func choices(_ labels: [String], retriesLeft: Int) -> [String] {
        guard retriesLeft > 0, !labels.contains(retryOption) else { return labels }
        return labels + [retryOption]
    }

    /// 다시 물을 수 있는 동안은 후보가 1곳이어도 묻는다(잘못 들은 말로 찾은 1곳으로 바로 가지 않게). 상한을 다 쓰면 1곳은 묻지 않는다.
    public static func shouldAsk(candidates: Int, retriesLeft: Int) -> Bool {
        candidates > 1 || (candidates == 1 && retriesLeft > 0)
    }

    /// 마지막 글자에 받침이 있는지. 한글 음절이 아니면 nil(조사를 「(으)로」처럼 둘 다 쓴다).
    static func finalConsonant(_ text: String) -> Int? {
        guard let last = text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.last,
              (0xAC00...0xD7A3).contains(last.value) else { return nil }
        return Int((last.value - 0xAC00) % 28)
    }

    /// 「으로/로」 — 받침이 없거나 ㄹ 받침이면 「로」.
    static func euro(_ text: String) -> String {
        guard let jong = finalConsonant(text) else { return "(으)로" }
        return jong == 0 || jong == 8 ? "로" : "으로"
    }

    /// 「을/를」.
    static func eulReul(_ text: String) -> String {
        guard let jong = finalConsonant(text) else { return "을(를)" }
        return jong == 0 ? "를" : "을"
    }

    /// 들은 말을 보여 주는 후보 질문 — 잘못 들었으면 바로 알 수 있게.
    public static func chooseDialog(heard: String) -> String {
        "「\(heard)」\(euro(heard)) 찾았어요. 어느 곳으로 갈까요?"
    }

    /// 결과가 없을 때 다시 묻는 말.
    public static func notFoundRetryDialog(heard: String) -> String {
        "「\(heard)」\(eulReul(heard)) 찾지 못했어요. 다시 말해 주세요."
    }

    /// Siri·단축어가 보이고 읽는 문장.
    public static func opening(_ name: String) -> String { "\(name)(으)로 티맵을 엽니다." }
    public static let badQuery = "목적지를 알아듣지 못했어요. 장소 이름을 다시 말해 주세요."
    public static let notFound = "그 장소를 찾지 못했어요. 지점 이름까지 조금 더 자세히 말해 주세요."
    public static let cannotOpen = "티맵을 열 수 없어요. 티맵이 설치돼 있는지 확인해 주세요."
}
