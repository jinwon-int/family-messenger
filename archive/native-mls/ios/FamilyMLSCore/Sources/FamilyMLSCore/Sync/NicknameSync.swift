// 사람 닉네임(#1077 「nickname v1」) — 앱 안에서 내 닉네임을 바꾸고, 가족 모두의 닉네임을 릴레이에서 받아 사람 이름 표시에 쓴다.
// 여기는 와이어 타입 · 닉네임 규칙 · 겹침 검사 · **순수 판정**만(Linux `swift test`). 웹 `web/hande/nicknames.js` 와 같은 규칙.
//
// 릴레이 계약(server/nickname.go, server/DEVICES-V4.md 「사람 닉네임은 actor 단위」):
//   GET /v2/nicknames?device=<id> → 200 {"nicknames":{<actor>:<닉네임>…},"updated_at":N}(저장된 적 없으면 {} · 0, 가족 전체).
//   PUT /v2/me/nickname {"device","nickname"} → 200 {"actor","nickname","updated_at"}. "" = 지움(기본 이름으로 되돌림).
//       400 bad_nickname(`detail` = 이유). actor 는 그 기기의 정책 체인 기록 — 남의 닉네임은 바꿀 수 없다.
//   옛 릴레이 = 404 → 이 세션은 기본 이름 표만(다시 묻지 않는다).
// 클라이언트 규칙(iOS·웹·안드로이드 공통):
//   1. 방 목록을 불러올 때(최소 60초 간격) GET → 받은 표를 통째로 채택하고 기기에 캐시(오프라인 시작·알림 제목용).
//   2. 내가 바꾸면 PUT 응답의 actor 로 바로 반영한다. GET 과 PUT 은 한 줄로 — 늦게 온 GET 이 방금 바꾼 내 닉네임을 덮지 않게(호출자 AppModel).
//   3. 사람에게만 쓴다 — 에이전트·알림 봇 이름은 앱의 고정 표(앱 `Strings+Names.swift` `PersonNames`).
//   4. 404 → 이 세션은 기본 표만. 네트워크 오류·그 밖의 거부 → 다음 주기에 다시.
// 문자 규칙은 릴레이 `nicknameProblem` 과 같다(바뀌면 릴레이·웹·안드로이드와 함께 고친다). 앞뒤 공백 판정은 릴레이(Go `strings.TrimSpace`)
// 와 같은 Unicode White_Space 집합이다 — 거부되는 이름은 웹과 같고, 거부 이유 토큰만 경계 문자(U+0085·U+FEFF)에서 웹과 다를 수 있다.
import Foundation

public enum Nickname {
    /// 닉네임 최대 길이(코드포인트 — 그래핌 묶음이 아니다) — 릴레이 `maxNicknameRunes`.
    public static let maxScalars = 20

    /// 이름 검사 결과(웹 `nicknameProblem` 의 이유 토큰과 같다).
    public enum Problem: String, Equatable, Sendable, CaseIterable {
        /// 비어 있다.
        case empty
        /// 앞이나 뒤에 공백이 있다.
        case space
        /// 20자(코드포인트)를 넘는다.
        case long
        /// 금지 문자(제어 · 글자 방향 바꿈 · 줄·문단 구분 · 보이지 않는 문자)가 있다.
        case char
        /// 보이는 글자(글자·숫자·기호·문장부호)가 하나도 없다.
        case invisible
    }

    /// 이 코드포인트를 닉네임에 쓸 수 없는가 — C0/C1 제어, bidi 제어(FILE-V2 저장 이름 규칙과 같은 집합), 줄·문단 구분자,
    /// 보이지 않는 문자(zero width space · word joiner · BOM). ZWJ·ZWNJ·변형 선택자는 이모지에 필요해 허용한다.
    public static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00...0x1F, 0x7F...0x9F:
            return true
        case 0x061C, 0x200B, 0x200E, 0x200F, 0x2028, 0x2029, 0x202A...0x202E, 0x2060, 0x2066...0x2069, 0xFEFF:
            return true
        default:
            return false
        }
    }

    /// 보이는 글자인가 — 일반 분류 L·N·S·P(릴레이 `unicode.In(r, L, N, S, P)`). 결합 기호·변형 선택자·ZWJ 는 아니다.
    static func isVisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber,
             .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol,
             .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation:
            return true
        default:
            return false
        }
    }

    /// 닉네임 검사(릴레이 `nicknameProblem` 과 같은 규칙). 맞으면 nil. 순서: 빔 → 앞뒤 공백 → 금지 문자 → 길이 → 보이는 글자.
    /// 입력칸 값은 `normalize` 로 먼저 앞뒤 공백을 걷는다.
    public static func problem(_ name: String) -> Problem? {
        let scalars = name.unicodeScalars
        guard let first = scalars.first, let last = scalars.last else { return .empty }
        if first.properties.isWhitespace || last.properties.isWhitespace { return .space }
        if scalars.contains(where: isForbidden) { return .char }
        if scalars.count > maxScalars { return .long }
        if !scalars.contains(where: isVisible) { return .invisible }
        return nil
    }

    /// 입력칸 값 → 보낼 닉네임: 앞뒤의 공백(Unicode White_Space)과 BOM 을 걷는다(웹 `normalizeNickname` = `trim()`).
    public static func normalize(_ input: String) -> String {
        let scalars = Array(input.unicodeScalars)
        let blank: (Unicode.Scalar) -> Bool = { $0.properties.isWhitespace || $0.value == 0xFEFF }
        guard let start = scalars.firstIndex(where: { !blank($0) }),
              let end = scalars.lastIndex(where: { !blank($0) }) else { return "" }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars[start...end])
        return String(view)
    }

    /// 비교용 모양: NFC · 소문자 · 변형 선택자(U+FE0E·U+FE0F) 제거 — 「진군✳️」와 「진군✳」을 같은 이름으로 본다(웹 `nameShape`).
    static func shape(_ name: String) -> String {
        let lowered = name.precomposedStringWithCanonicalMapping.lowercased()
        var view = String.UnicodeScalarView()
        view.append(contentsOf: lowered.unicodeScalars.filter { $0.value != 0xFE0E && $0.value != 0xFE0F })
        return String(view)
    }

    /// 다른 참여자와 겹치는 이름인가(웹 `nameTakenBy`) — 고정 이름(에이전트·알림 봇), 다른 사람의 기본 이름(`people`)·지금 닉네임
    /// (`nicknames`)과 모양이 같으면 그 이름, 아니면 nil. 자기 자신(`selfActor`)의 기본 이름·닉네임은 겹침이 아니다. 클라이언트에서만
    /// 막는다(사칭 방지 — 릴레이는 이름을 모른다). 같은 모양이 여럿이면 고정 → 기본 표 → 닉네임 순, 각 표 안은 actor 순으로 첫 것.
    public static func takenBy(_ name: String, selfActor: String, nicknames: [String: String],
                               fixedNames: [String], people: [String: String]) -> String? {
        let target = shape(name)
        func others(_ table: [String: String]) -> [String] {
            table.filter { $0.key != selfActor }.sorted { $0.key < $1.key }.map(\.value)
        }
        return (fixedNames + others(people) + others(nicknames)).first { shape($0) == target }
    }

    /// actor 형식(릴레이 `validIdentifier` `[A-Za-z0-9_-]{1,64}`) — 이 밖의 키는 받은 표·캐시에서 버린다.
    public static func isRelayIdentifier(_ actor: String) -> Bool {
        RoomOrderSync.isValidRoomID(actor)
    }

    /// 표에서 actor 형식이 아니거나 규칙에 맞지 않는 항목을 뺀다(릴레이가 이미 거른 값이지만, 화면·알림에 그릴 문자열이라 한 번 더 막는다).
    public static func sanitized(_ table: [String: String]) -> [String: String] {
        table.filter { isRelayIdentifier($0.key) && problem($0.value) == nil }
    }
}

/// `GET /v2/nicknames` 의 200 본문. 디코드는 웹 `parseNicknames` 와 같다: `nicknames` 가 객체가 아니면(없음·null·배열·문자열) 실패,
/// actor 형식이 아니거나 값이 문자열이 아니거나 규칙에 맞지 않는 항목은 버린다. `updated_at` 은 정수가 아니면 0.
public struct NicknameList: Equatable, Sendable, Decodable {
    public static let routePath = "/v2/nicknames"
    /// 저장된 적 없음(릴레이 기본값).
    public static let empty = NicknameList(nicknames: [:], updatedAt: 0)

    public var nicknames: [String: String]
    public var updatedAt: Int64

    public init(nicknames: [String: String], updatedAt: Int64) {
        self.nicknames = nicknames; self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey { case nicknames; case updatedAt = "updated_at" }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.nestedContainer(keyedBy: AnyKey.self, forKey: .nicknames)
        var table: [String: String] = [:]
        for key in raw.allKeys {
            guard let name = try? raw.decode(String.self, forKey: key) else { continue }
            table[key.stringValue] = name
        }
        nicknames = Nickname.sanitized(table)
        updatedAt = (try? c.decodeIfPresent(Int64.self, forKey: .updatedAt)) ?? 0
    }
}

/// `PUT /v2/me/nickname` 의 200 본문. `actor` 는 릴레이 식별자 형식이어야 한다(아니면 디코드 실패 = 거부로 본다).
public struct NicknameEntry: Equatable, Sendable, Decodable {
    public static let routePath = "/v2/me/nickname"

    public var actor: String
    public var nickname: String
    public var updatedAt: Int64

    public init(actor: String, nickname: String, updatedAt: Int64) {
        self.actor = actor; self.nickname = nickname; self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey { case actor, nickname; case updatedAt = "updated_at" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        actor = try c.decode(String.self, forKey: .actor)
        guard Nickname.isRelayIdentifier(actor) else {
            throw DecodingError.dataCorruptedError(forKey: .actor, in: c, debugDescription: "actor is not a relay identifier")
        }
        nickname = try c.decodeIfPresent(String.self, forKey: .nickname) ?? ""
        updatedAt = (try? c.decodeIfPresent(Int64.self, forKey: .updatedAt)) ?? 0
    }
}

/// `PUT /v2/me/nickname` 본문. `nickname: ""` = 지우기.
public struct NicknamePut: Equatable, Sendable, Encodable {
    public var device: DeviceID
    public var nickname: String
    public init(device: DeviceID, nickname: String) { self.device = device; self.nickname = nickname }
}

/// `PUT` 결과: 200 = 저장됨, 400 `bad_nickname` = 릴레이가 이름 규칙으로 거부(`detail` = 이유). 그 밖의 거부는 `RelayError` 로 던진다.
public enum NicknamePutResult: Equatable, Sendable {
    case saved(NicknameEntry)
    case invalid(detail: String)
}

/// 한 세션(로그인 한 번)의 닉네임 동기화 판정. 앱(`AppModel`)이 왕복을 하고 결과를 넣는다. GET·PUT 을 한 줄로 세우는 일은 앱이 한다.
public struct NicknameSync: Equatable, Sendable {
    /// GET 최소 간격(초) — 계약 규칙 1(room-order 와 같은 60초).
    public static let minFetchInterval: TimeInterval = 60

    /// GET 실패.
    public enum Failure: Equatable, Sendable {
        /// 404 — 라우트 없는 옛 릴레이. 이 세션은 기본 표만.
        case unsupported
        /// 그 밖(닿지 않음·5xx·403·401·디코드) — 표는 그대로, 다음 주기에 다시.
        case transient

        public static func classify(_ error: Error) -> Failure {
            if case .refused(_, let status)? = error as? RelayError, status == 404 { return .unsupported }
            return .transient
        }
    }

    /// PUT 실패 — 화면 문구를 고르는 이유(웹 `save` 의 `reason` 과 같은 넷).
    public enum SaveFailure: Error, Equatable, Sendable {
        /// 릴레이에 닿지 않았다.
        case network(String)
        /// 404 — 이 릴레이는 닉네임을 모른다(이 세션은 기본 표만).
        case unsupported
        /// 400 `bad_nickname` — 릴레이가 이름 규칙으로 거부(`detail`).
        case invalid(String)
        /// 그 밖의 거부(`<status> <code>` — 웹 `rejected` 의 detail 과 같은 모양).
        case rejected(String)

        public static func classify(_ error: Error) -> SaveFailure {
            guard let relay = error as? RelayError else { return .network("\(error)") }
            switch relay {
            case .network(let detail):
                return .network(detail)
            case .refused(_, let status) where status == 404:
                return .unsupported
            case .refused(let code, let status):
                return .rejected(code == "http_\(status)" ? "\(status)" : "\(status) \(code)")
            case .unauthorized:
                return .rejected("401 unauthorized")
            case .cas:
                return .rejected("409 cas_mismatch")
            case .decoding:
                // 2xx 인데 본문이 계약 모양이 아니다(actor 형식 등) — 웹은 `200` 만 남긴다.
                return .rejected("200")
            }
        }
    }

    /// PUT 200 뒤의 새 표(응답 actor 의 칸만 바꾼 지금 표).
    public struct Saved: Equatable, Sendable {
        public let actor: String
        public let nickname: String
        public let table: [String: String]
    }

    /// 404 를 봤다 — 이 세션은 다시 묻지 않는다(설정 화면은 「바꾸기」 대신 안내).
    public private(set) var unsupported = false
    /// 마지막 GET 시작 시각(간격 판정). 실패해도 이 시각부터 60초 뒤에 다시 묻는다.
    public private(set) var lastFetchAt: Date?

    public init() {}

    /// 지금 GET 을 시작해도 되는가(404 아님 · 마지막 GET 뒤 60초).
    public func canFetch(now: Date) -> Bool {
        guard !unsupported else { return false }
        guard let lastFetchAt else { return true }
        return now.timeIntervalSince(lastFetchAt) >= Self.minFetchInterval
    }

    /// GET 을 시작한다(`canFetch` 가 거짓이면 false — 보내지 않는다).
    public mutating func beginFetch(now: Date) -> Bool {
        guard canFetch(now: now) else { return false }
        lastFetchAt = now
        return true
    }

    /// GET 200: 받은 표를 통째로 채택한다(다른 기기에서 지운 닉네임도 빠진다). 지금 표와 같으면 nil — 다시 그리거나 쓰지 않는다.
    public func fetched(_ list: NicknameList, current: [String: String]) -> [String: String]? {
        list.nicknames == current ? nil : list.nicknames
    }

    /// GET 실패. 404 면 이 세션을 끈다.
    public mutating func fetchFailed(_ error: Error) -> Failure {
        let failure = Failure.classify(error)
        if failure == .unsupported { unsupported = true }
        return failure
    }

    /// PUT 응답: 200 → 응답 actor 의 칸을 보낸 값으로 바꾼 표(""면 그 칸을 지운다), 400 `bad_nickname` → `.invalid`.
    public func putFinished(_ result: NicknamePutResult, nickname: String, current: [String: String]) -> Result<Saved, SaveFailure> {
        switch result {
        case .invalid(let detail):
            return .failure(.invalid(detail))
        case .saved(let entry):
            var table = current
            table[entry.actor] = nickname.isEmpty ? nil : nickname
            return .success(Saved(actor: entry.actor, nickname: nickname, table: table))
        }
    }

    /// PUT 이 던졌다. 404 면 이 세션을 끈다.
    public mutating func putFailed(_ error: Error) -> SaveFailure {
        let failure = SaveFailure.classify(error)
        if failure == .unsupported { unsupported = true }
        return failure
    }
}
