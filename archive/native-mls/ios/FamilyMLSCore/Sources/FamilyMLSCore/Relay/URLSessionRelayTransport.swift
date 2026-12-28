// 계약 2 구현 — RelayTransport 의 URLSession 실구현(CONTRACTS.md §2, server.go 2026-10-05 전수 대조).
// 인증(#271 §6-A): accessCookie → `Cookie: CF_Authorization=<jwt>`(엣지가 검증 후 `Cf-Access-Jwt-Assertion` 주입),
// bearer → `Cf-Access-Jwt-Assertion` 헤더 직접(server/auth.go bearerToken — `Authorization: Bearer` 는 툴링 폴백).
// 요청 빌드·오류 매핑은 네트워크 없이 검증 가능한 internal 순수 함수로 분리했다(Linux CI 제약).
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public final class URLSessionRelayTransport: RelayTransport {

    /// 릴레이 오리진(예: `https://relay.example.com`). 경로는 이 클래스가 붙인다.
    public let baseURL: URL
    public let credential: RelayCredential
    public let session: URLSession
    /// 모바일 망 지연 감안. 포그라운드 폴링(4s)보다 훨씬 길게 — 타임아웃은 폴링 리듬이 아니라 왕복 상한이다.
    public var requestTimeout: TimeInterval

    public init(baseURL: URL, credential: RelayCredential, session: URLSession = .shared, requestTimeout: TimeInterval = 30) {
        self.baseURL = baseURL
        self.credential = credential
        self.session = session
        self.requestTimeout = requestTimeout
    }

    // MARK: - 요청 빌드 (순수 함수 — 테스트 대상)

    /// server.go 식별자 규칙 `[A-Za-z0-9_-]{1,64}` — URL 에 안전하지만, 방어적으로 percent-encoding 한다.
    /// RFC 3986 unreserved 만 통과(`.urlPathAllowed` 는 `/`·`&` 를 남겨 경로 세그먼트를 깰 수 있다).
    static let pathSegmentAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func pathComponent(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? id
    }

    static func authHeaders(for credential: RelayCredential) -> [String: String] {
        switch credential {
        case .accessCookie(let jwt):
            // Cloudflare Access 세션 쿠키. 서버가 아니라 엣지가 이 쿠키를 검증해 assertion 헤더를 주입한다.
            return ["Cookie": "CF_Authorization=\(jwt)"]
        case .bearer(let jwt):
            // 봇 레인·툴링 폴백: assertion 을 엣지 없이 직접 전달(server/auth.go bearerToken).
            return ["Cf-Access-Jwt-Assertion": jwt]
        }
    }

    /// `encodedQuery` = 이미 percent-encoding 한 쿼리(`queryValue` 로 만든 값만) — 값에 URL 이 들어가는 라우트(#683 미리보기)용.
    /// `queryItems` 대입은 `+`·`&` 를 그대로 두는 등 값 전체를 보존하지 않아 쓰지 않는다. 주면 `query` 는 무시한다.
    func makeRequest(method: String, path: String, query: [URLQueryItem] = [], encodedQuery: String? = nil, body: Data? = nil) throws -> URLRequest {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        // `path` 는 pathComponent 로 이미 인코딩돼 있으므로 percentEncodedPath 로 넣는다(`.path` 대입은 `%` 를 다시 인코딩한다).
        // 기준 경로는 로컬로 복사(같은 식에서 components 를 읽고 쓰면 Swift 6 exclusivity 오류), 끝 `/` 는 하나로 합친다.
        var basePath = components?.percentEncodedPath ?? ""
        if basePath.hasSuffix("/") { basePath.removeLast() }
        components?.percentEncodedPath = basePath + path
        if let encodedQuery {
            components?.percentEncodedQuery = encodedQuery
        } else if !query.isEmpty {
            components?.queryItems = query
        }
        guard let url = components?.url else {
            throw RelayError.network("bad relay url: \(baseURL) \(path)")
        }
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.httpMethod = method
        request.httpBody = body
        for (k, v) in Self.authHeaders(for: credential) { request.setValue(v, forHTTPHeaderField: k) }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return request
    }

    // MARK: - 응답 매핑 (순수 함수 — 테스트 대상)

    /// server.go 오류 분류 → RelayError. 409 cas_mismatch 만 epoch/revision 을 실어 `.cas` 로,
    /// 401 은 `.unauthorized`, 나머지는 코드가 있는 거부로 `.refused`. 코드 없는 비정상 바디도 status 로 격리한다.
    static func relayFailure(status: Int, data: Data) -> RelayError {
        if status == 401 { return .unauthorized }
        let body = try? JSONDecoder().decode(RelayErrorBody.self, from: data)
        if status == 409, body?.error == RelayErrorCode.casMismatch.rawValue,
           let epoch = body?.epoch, let revision = body?.revision {
            return .cas(epoch: epoch, revision: revision)
        }
        return .refused(code: body?.error ?? "http_\(status)", status: status)
    }

    /// #656: Cloudflare Access 세션 만료·무효는 401 이 아니라 Access 로그인 페이지로의 302 다. URLSession 은 이를 따라가
    /// 200 + HTML(「Sign in ・ Cloudflare Access」)을 받는데, 이것을 그대로 JSON 으로 읽으면 `decoding(...dataCorrupted)` 이 되어
    /// 재로그인 화면(`AppModel` `catch .unauthorized → expireSession()`)에 닿지 못한다. 최종 URL(따라간 경우) 또는
    /// 3xx `Location`(따라가지 않은 경우)이 Access 로그인이면 `.unauthorized` 로 본다. 릴레이 자체 응답은 판정에 걸리지 않는다.
    static func isAccessLoginResponse(_ http: HTTPURLResponse) -> Bool {
        if let url = http.url, isAccessLoginURL(url) { return true }
        if (300..<400).contains(http.statusCode),
           let location = http.value(forHTTPHeaderField: "Location"),
           let target = URL(string: location, relativeTo: http.url),
           isAccessLoginURL(target) {
            return true
        }
        return false
    }

    /// Access 로그인 위치: 팀 도메인(`<team>.cloudflareaccess.com`) 또는 앱 도메인의 `/cdn-cgi/access/login` 경로.
    static func isAccessLoginURL(_ url: URL) -> Bool {
        let host = (url.host ?? "").lowercased()
        if host == "cloudflareaccess.com" || host.hasSuffix(".cloudflareaccess.com") { return true }
        return url.path.hasPrefix("/cdn-cgi/access/login")
    }

    /// 기기 셀프서비스 라우트(#574, devices.go)의 거부 매핑: 본문을 호출자가 써야 하는 셋 — 409 `stale_revision`(`revision` = 현재, 다시 서명)
    /// · 403 `approval_rejected`(`detail` = 사유) · 400 `bad_candidate` + `limit`(정책 크기 한도, #1054) — 만 `DevicePolicyRefusal` 로, 그 밖(401·404 옛
    /// 릴레이·409 device_exists·403 first_device_out_of_band·한도가 아닌 400 bad_candidate 등)은 `relayFailure` 그대로. 코드는 같은데 본문이 깨졌으면
    /// `RelayError` 로 떨어진다.
    static func deviceRouteFailure(status: Int, data: Data) -> Error {
        let failure = relayFailure(status: status, data: data)
        guard case .refused(let code, _) = failure,
              let body = try? JSONDecoder().decode(RelayErrorBody.self, from: data) else { return failure }
        switch code {
        case RelayErrorCode.staleRevision.rawValue, RelayErrorCode.approvalRejected.rawValue:
            return DevicePolicyRefusal(code: code, status: status, detail: body.detail, revision: body.revision)
        case RelayErrorCode.badCandidate.rawValue:
            guard let limit = body.limit, !limit.isEmpty, let max = body.max, max > 0 else { return failure }
            return DevicePolicyRefusal(code: code, status: status, detail: body.detail, limit: limit, current: body.current, max: max)
        default:
            return failure
        }
    }

    func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw RelayError.decoding("\(T.self): \(error)") }
    }

    /// 한 왕복: 전송 실패는 `.network`, HTTP 가 아니면 `.network` — 상태코드 판정은 호출자가 한다.
    private func exchange(_ request: URLRequest) async throws -> (status: Int, data: Data) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw RelayError.network("\(error)")
        }
        guard let http = response as? HTTPURLResponse else {
            throw RelayError.network("non-http response")
        }
        if Self.isAccessLoginResponse(http) { throw RelayError.unauthorized }
        return (http.statusCode, data)
    }

    /// 공통 왕복: 성공(2xx)이면 바디를 돌려주고, 아니면 relayFailure 매핑으로 던진다.
    func perform(_ request: URLRequest) async throws -> Data {
        let (status, data) = try await exchange(request)
        guard (200..<300).contains(status) else { throw Self.relayFailure(status: status, data: data) }
        return data
    }

    /// 기기 셀프서비스 왕복: `perform` 과 같되 거부를 `deviceRouteFailure` 로 매핑한다.
    func performDeviceRoute(_ request: URLRequest) async throws -> Data {
        let (status, data) = try await exchange(request)
        guard (200..<300).contains(status) else { throw Self.deviceRouteFailure(status: status, data: data) }
        return data
    }

    // MARK: - RelayTransport

    public func postKeyPackages(room: RoomID, _ post: KeyPackagePost) async throws -> KeyPackagesResponse {
        let body = try JSONEncoder().encode(post)
        let request = try makeRequest(method: "POST", path: "/v2/rooms/\(Self.pathComponent(room))/keypackages", body: body)
        return try decode(KeyPackagesResponse.self, await perform(request))
    }

    public func consumeKeyPackage(room: RoomID, device: DeviceID, target: DeviceID) async throws -> StoredKeyPackage? {
        // server.go handleConsumeKeyPackage: `device`=패키지 소유자(상대), `consumer`=소비자(나, CF Access subject 로 강제 바인딩).
        let query = [URLQueryItem(name: "device", value: target), URLQueryItem(name: "consumer", value: device)]
        let request = try makeRequest(method: "GET", path: "/v2/rooms/\(Self.pathComponent(room))/keypackages", query: query)
        do {
            return try decode(StoredKeyPackage.self, await perform(request))
        } catch let RelayError.refused(code, status) where status == 404 && code == "no_live_key_package" {
            return nil   // 원자 소비의 정상 공백 — 오류가 아니다.
        }
    }

    public func postEvent(room: RoomID, _ post: EventPost) async throws -> EventPostResponse {
        let body = try JSONEncoder().encode(post)
        // 201 created / 200 duplicate(정확 바이트 재전송, K4) — 바디 형태는 동일하다.
        let request = try makeRequest(method: "POST", path: "/v2/rooms/\(Self.pathComponent(room))/events", body: body)
        return try decode(EventPostResponse.self, await perform(request))
    }

    public func getEvents(room: RoomID, device: DeviceID, after: Int64, limit: Int, ack: Int64?) async throws -> EventsPage {
        // ?device= 필수, ?after= 순수 읽기 커서, ?limit= 서버가 min(v,2000) 클램프, ?ack= 만 durable 커서를 움직인다(M2).
        var query = [
            URLQueryItem(name: "device", value: device),
            URLQueryItem(name: "after", value: String(after)),
            URLQueryItem(name: "limit", value: String(min(max(limit, 1), 2000))),
        ]
        if let ack { query.append(URLQueryItem(name: "ack", value: String(ack))) }
        let request = try makeRequest(method: "GET", path: "/v2/rooms/\(Self.pathComponent(room))/events", query: query)
        return try decode(EventsPage.self, await perform(request))
    }

    /// #755 3: 기기 단위 대기. 요청 타임아웃은 대기 + 10 s(기본 `requestTimeout` 30 s 가 25 s 대기와 너무 붙지 않게).
    /// 봉투 없는 404(#424 이전 릴레이의 Go mux 기본 응답) = `nil`. 그 밖의 비정상은 `relayFailure` 그대로.
    public func watch(device: DeviceID, rooms: [(room: RoomID, after: Int64)], waitMilliseconds: Int, since: String?) async throws -> WatchResponse? {
        let request = try watchRequest(device: device, rooms: rooms, waitMilliseconds: waitMilliseconds, since: since)
        let (status, data) = try await exchange(request)
        return try Self.watchResult(status: status, data: data)
    }

    /// `GET /v2/watch?device=&wait=&room=<방>:<after>…` 요청(방 1~64개, `wait` 0~25 000 ms).
    func watchRequest(device: DeviceID, rooms: [(room: RoomID, after: Int64)], waitMilliseconds: Int, since: String? = nil) throws -> URLRequest {
        guard !rooms.isEmpty, rooms.count <= 64 else { throw RelayError.network("watch needs 1...64 rooms") }
        let wait = min(max(waitMilliseconds, 0), 25_000)
        var query = [URLQueryItem(name: "device", value: device), URLQueryItem(name: "wait", value: String(wait))]
        if let since { query.append(URLQueryItem(name: "since", value: since)) }
        for entry in rooms { query.append(URLQueryItem(name: "room", value: "\(entry.room):\(max(entry.after, 0))")) }
        var request = try makeRequest(method: "GET", path: "/v2/watch", query: query)
        request.timeoutInterval = max(requestTimeout, Double(wait) / 1000 + 10)
        return request
    }

    /// 응답 해석: 2xx = 디코드, 봉투 없는 404 = `nil`(#424 이전), 그 밖 = `relayFailure`.
    static func watchResult(status: Int, data: Data) throws -> WatchResponse? {
        if status == 404, (try? JSONDecoder().decode(RelayErrorBody.self, from: data)) == nil { return nil }
        guard (200..<300).contains(status) else { throw relayFailure(status: status, data: data) }
        do { return try JSONDecoder().decode(WatchResponse.self, from: data) }
        catch { throw RelayError.decoding("WatchResponse: \(error)") }
    }

    public func getBlob(room: RoomID, device: DeviceID, id: String) async throws -> Data {
        try await perform(try getBlobRequest(room: room, device: device, id: id))
    }

    /// file-v2 blob GET(#499). 응답은 원시 암호문(application/octet-stream) — 검증(길이·sha256·GCM)은 `FileV2Format.open`.
    func getBlobRequest(room: RoomID, device: DeviceID, id: String) throws -> URLRequest {
        var request = try makeRequest(method: "GET", path: "/v2/rooms/\(Self.pathComponent(room))/blobs/\(Self.pathComponent(id))",
                                      query: [URLQueryItem(name: "device", value: device)])
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        return request
    }

    public func postBlob(room: RoomID, device: DeviceID, bytes: Data) async throws -> BlobUpload {
        let request = try postBlobRequest(room: room, device: device, bytes: bytes)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw RelayError.network("\(error)")
        }
        guard let http = response as? HTTPURLResponse else { throw RelayError.network("non-http response") }
        if Self.isAccessLoginResponse(http) { throw RelayError.unauthorized }
        guard http.statusCode == 201 || http.statusCode == 200 else { throw Self.relayFailure(status: http.statusCode, data: data) }
        var upload = try decode(BlobUpload.self, data)
        upload.created = http.statusCode == 201
        return upload
    }

    /// file-v2 blob POST(#499 3단계). 본문 = 암호문 원시 바이트(Content-Type application/octet-stream), 응답 JSON {id, size}.
    func postBlobRequest(room: RoomID, device: DeviceID, bytes: Data) throws -> URLRequest {
        var request = try makeRequest(method: "POST", path: "/v2/rooms/\(Self.pathComponent(room))/blobs",
                                      query: [URLQueryItem(name: "device", value: device)])
        request.httpBody = bytes
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        return request
    }

    public func closeRoom(room: RoomID, device: DeviceID) async throws {
        // §3.4 삭제 경로(B1). 성공 200 {"closed":true} — 이후 모든 계약 라우트는 410 room_closed.
        let request = try makeRequest(method: "POST", path: "/v2/rooms/\(Self.pathComponent(room))/close",
                                      query: [URLQueryItem(name: "device", value: device)])
        _ = try await perform(request)
    }

    // MARK: - 확장 ① 방 목록 · ② 푸시 등록 (L2 #282·#275 서버 구현)

    public func listRooms(device: DeviceID) async throws -> RoomsResponse {
        // server rooms.go handleListRooms: JWT subject 의 기기만(타 기기·미등록 403 device_subject_mismatch).
        // 확장 ① 이 없는 옛 릴레이는 404 → `.refused(code:"http_404"…)` 로 그대로 던진다(호출자가 "아는 방만" 으로 폴백).
        return try decode(RoomsResponse.self, await perform(try listRoomsRequest(device: device)))
    }

    func listRoomsRequest(device: DeviceID) throws -> URLRequest {
        try makeRequest(method: "GET", path: "/v2/rooms", query: [URLQueryItem(name: "device", value: device)])
    }

    public func registerPush(_ registration: PushRegistration) async throws {
        // server push.go handleRegisterPush: 204, 같은 기기는 upsert(토큰 교체) — 같은 값 재전송도 204(멱등).
        // 400 bad_apns_token / bad_topic / topic_not_allowed, 403 device_subject_mismatch(JWT subject ↔ device).
        _ = try await perform(try registerPushRequest(registration))
    }

    public func unregisterPush(device: DeviceID) async throws {
        // server push.go handleUnregisterPush: 204(등록이 없어도) — 로그아웃 경로.
        _ = try await perform(try unregisterPushRequest(device: device))
    }

    func registerPushRequest(_ registration: PushRegistration) throws -> URLRequest {
        // apns_token 은 JSONEncoder 기본(표준 base64) — 서버 encoding/json []byte 와 같다.
        try makeRequest(method: "POST", path: "/v2/push/devices", body: try JSONEncoder().encode(registration))
    }

    func unregisterPushRequest(device: DeviceID) throws -> URLRequest {
        try makeRequest(method: "DELETE", path: "/v2/push/devices", query: [URLQueryItem(name: "device", value: device)])
    }

    // MARK: - 타이핑 (#562, server/typing.go)

    public func postTyping(room: RoomID, device: DeviceID, clear: Bool) async throws {
        // typing.go handlePostTyping: 204(바디 없음). 404 no_such_room · 410 room_closed · 403 device_not_allowed/not_a_member · 400.
        // 라우트가 없는 옛 릴레이는 404(코드 http_404) — 호출자(AppModel)가 이 세션에서는 다시 보내지 않는다.
        _ = try await perform(try postTypingRequest(room: room, device: device, clear: clear))
    }

    func postTypingRequest(room: RoomID, device: DeviceID, clear: Bool) throws -> URLRequest {
        try makeRequest(method: "POST", path: "/v2/rooms/\(Self.pathComponent(room))/typing",
                        body: try JSONEncoder().encode(TypingPost(device: device, clear: clear)))
    }

    // MARK: - 읽음 위치 (#571 B, server/read.go)

    public func postRead(room: RoomID, device: DeviceID, seq: Int64) async throws -> Int64 {
        // read.go handlePostRead: 200 {read_seq}(요청 뒤 actor 의 값 — 올린 값보다 클 수 있다). 404 no_such_room · 410 room_closed ·
        // 403 device_not_allowed/not_a_member · 400 bad_seq. 라우트가 없는 옛 릴레이는 404(코드 http_404) — 호출자(AppModel)가 이 세션에서는 다시 보내지 않는다.
        try decode(ReadResponse.self, await perform(try postReadRequest(room: room, device: device, seq: seq))).readSeq
    }

    func postReadRequest(room: RoomID, device: DeviceID, seq: Int64) throws -> URLRequest {
        try makeRequest(method: "POST", path: "/v2/rooms/\(Self.pathComponent(room))/read",
                        body: try JSONEncoder().encode(ReadPost(device: device, seq: seq)))
    }

    // MARK: - 방별 알림 설정 (server/mute.go)

    public func postMute(room: RoomID, device: DeviceID, muted: Bool) async throws -> Bool {
        // mute.go handlePostMute: 200 {muted}. 404 no_such_room · 410 room_closed · 403 device_not_allowed/not_a_member · 400.
        try decode(MuteResponse.self, await perform(try postMuteRequest(room: room, device: device, muted: muted))).muted
    }

    func postMuteRequest(room: RoomID, device: DeviceID, muted: Bool) throws -> URLRequest {
        try makeRequest(method: "POST", path: "/v2/rooms/\(Self.pathComponent(room))/mute",
                        body: try JSONEncoder().encode(MutePost(device: device, muted: muted)))
    }

    // MARK: - 로비 key package (#380 P5-1, server/lobby.go)

    public func postLobbyKeyPackages(_ post: KeyPackagePost) async throws -> KeyPackagesResponse {
        // lobby.go handlePostLobbyKeyPackages: 바디·규칙은 방별 게시와 같다(readKeyPackagePost). 201 stored / 200 전부 duplicate.
        // 403 device_not_allowed(미등록, 정책 체인 켜짐) · 409 key_package_limit {live,max} · 409 key_package_ref_conflict.
        return try decode(KeyPackagesResponse.self, await perform(try postLobbyKeyPackagesRequest(post)))
    }

    public func consumeLobbyKeyPackage(device: DeviceID, target: DeviceID, room: RoomID) async throws -> StoredKeyPackage? {
        // lobby.go handleConsumeLobbyKeyPackage: `device`=패키지 소유자(상대), `consumer`=나(JWT subject 바인딩), `room`=쓸 방
        // (아직 없어도 됨 — 첫 commit 이 만든다; 멤버십이 추적되는 방이면 멤버만, 닫힌 방 410).
        do {
            return try decode(StoredKeyPackage.self, await perform(try consumeLobbyKeyPackageRequest(device: device, target: target, room: room)))
        } catch let RelayError.refused(code, status) where status == 404 && code == RelayErrorCode.noLiveKeyPackage.rawValue {
            return nil
        }
    }

    public func lobbyStatus(device: DeviceID) async throws -> LobbyStatus {
        try decode(LobbyStatus.self, await perform(try lobbyStatusRequest(device: device)))
    }

    public func lobbyWelcomes(device: DeviceID) async throws -> [PendingWelcome] {
        try decode(LobbyWelcomes.self, await perform(try lobbyWelcomesRequest(device: device))).welcomes
    }

    public func deleteLobbyKeyPackages(device: DeviceID) async throws -> Int {
        // lobby.go handleDeleteLobbyKeyPackages(#389): 미소비 로비 키만 삭제(소비된 행은 Welcome 추적용으로 남는다), 멱등(200 deleted=0).
        try decode(LobbyDeleteResponse.self, await perform(try deleteLobbyKeyPackagesRequest(device: device))).deleted
    }

    func deleteLobbyKeyPackagesRequest(device: DeviceID) throws -> URLRequest {
        try makeRequest(method: "DELETE", path: "/v2/lobby/keypackages", query: [URLQueryItem(name: "device", value: device)])
    }

    func postLobbyKeyPackagesRequest(_ post: KeyPackagePost) throws -> URLRequest {
        try makeRequest(method: "POST", path: "/v2/lobby/keypackages", body: try JSONEncoder().encode(post))
    }

    func consumeLobbyKeyPackageRequest(device: DeviceID, target: DeviceID, room: RoomID) throws -> URLRequest {
        try makeRequest(method: "GET", path: "/v2/lobby/keypackages", query: [
            URLQueryItem(name: "device", value: target), URLQueryItem(name: "consumer", value: device), URLQueryItem(name: "room", value: room)])
    }

    func lobbyStatusRequest(device: DeviceID) throws -> URLRequest {
        try makeRequest(method: "GET", path: "/v2/lobby/status", query: [URLQueryItem(name: "device", value: device)])
    }

    func lobbyWelcomesRequest(device: DeviceID) throws -> URLRequest {
        try makeRequest(method: "GET", path: "/v2/lobby/welcomes", query: [URLQueryItem(name: "device", value: device)])
    }

    // MARK: - 기기 셀프서비스 (#574 D1, server/devices.go · me.go)

    public func postDeviceCandidate(_ post: DeviceCandidatePost) async throws -> DeviceCandidatePosted {
        // devices.go handlePostCandidate: JWT 만(아직 체인에 없는 기기). 201 · 409 device_exists · 403 first_device_out_of_band/subject_mismatch ·
        // 400 bad_candidate. 라우트가 없는 옛 릴레이(또는 접근 인증·기기 저장소 없음)는 404 — 호출자(AppModel)가 운영자 흐름으로 간다.
        try decode(DeviceCandidatePosted.self, await performDeviceRoute(try postDeviceCandidateRequest(post)))
    }

    public func listDeviceCandidates(device: DeviceID) async throws -> DeviceCandidates {
        // devices.go handleListCandidates: `device` 는 호출자 subject 의 활성 기기(bindDevice) — 아니면 403 device_subject_mismatch.
        try decode(DeviceCandidates.self, await performDeviceRoute(try listDeviceCandidatesRequest(device: device)))
    }

    public func postDeviceApproval(_ evidence: DeviceApprovalEvidence) async throws -> DevicePolicyCommit {
        // devices.go handlePostApproval = devicepolicy.ApplyAddDevice + subject 바인딩. 409 stale_revision(revision) · 403 approval_rejected(detail)
        // · 400 bad_candidate + limit(정책 크기 한도, #1054) 는 DevicePolicyRefusal, 403 subject_mismatch/device_subject_mismatch · 그 밖 400 은 RelayError.refused.
        try decode(DevicePolicyCommit.self, await performDeviceRoute(try postDeviceApprovalRequest(evidence)))
    }

    public func postDeviceRoles(_ evidence: DeviceRolesEvidence) async throws -> DevicePolicyCommit {
        // devices.go handlePostRoles = devicepolicy.ApplySetRoles + subject 바인딩. 거부 매핑은 승인과 같다.
        try decode(DevicePolicyCommit.self, await performDeviceRoute(try postDeviceRolesRequest(evidence)))
    }

    public func me() async throws -> MeResponse {
        // me.go handleMe: 접근 인증이 켜진 릴레이만(아니면 404). 기기 저장소가 있으면 policy_revision·devices 가 함께 온다.
        try decode(MeResponse.self, await perform(try meRequest()))
    }

    func postDeviceCandidateRequest(_ post: DeviceCandidatePost) throws -> URLRequest {
        try makeRequest(method: "POST", path: "/v2/devices/candidates", body: try JSONEncoder().encode(post))
    }

    func listDeviceCandidatesRequest(device: DeviceID) throws -> URLRequest {
        try makeRequest(method: "GET", path: "/v2/devices/candidates", query: [URLQueryItem(name: "device", value: device)])
    }

    func postDeviceApprovalRequest(_ evidence: DeviceApprovalEvidence) throws -> URLRequest {
        try makeRequest(method: "POST", path: "/v2/devices/approvals", body: try JSONEncoder().encode(evidence))
    }

    func postDeviceRolesRequest(_ evidence: DeviceRolesEvidence) throws -> URLRequest {
        try makeRequest(method: "POST", path: "/v2/devices/roles", body: try JSONEncoder().encode(evidence))
    }

    func meRequest() throws -> URLRequest {
        try makeRequest(method: "GET", path: "/v2/me")
    }

    // MARK: - 링크 미리보기 (#683 2단계, 계약 v1 — 릴레이 `-link-preview`)

    public func linkPreview(url: URL) async throws -> LinkPreview {
        // 404(라우트 없음 = 플래그 off·옛 릴레이, 또는 no_preview) · 502 upstream_failed · 400 bad_url 은 relayFailure 로 던진다.
        try decode(LinkPreview.self, await perform(try linkPreviewRequest(url: url)))
    }

    public func linkPreviewImage(path: String) async throws -> Data {
        try await perform(try linkPreviewImageRequest(path: path))
    }

    /// #690 계약 v2: 사이트 목록. 404(라우트 없음)는 relayFailure 로, version ≠ 2·유효 항목 없음은 `.decoding` 으로 던진다(앱은 폴백).
    public func previewSites() async throws -> PreviewSites {
        try decode(PreviewSites.self, await perform(try previewSitesRequest()))
    }

    /// GET /v2/preview/sites — 다른 라우트와 같은 인증 헤더(makeRequest).
    func previewSitesRequest() throws -> URLRequest {
        try makeRequest(method: "GET", path: PreviewSites.routePath)
    }

    // MARK: - 방 순서 (#715 room-order v1)

    public func roomOrder(device: DeviceID) async throws -> RoomOrderState {
        // 200 {rooms, revision, updated_at}. 라우트가 없는 옛 릴레이는 404(코드 http_404) — 호출자가 이 세션에서는 다시 묻지 않는다.
        try decode(RoomOrderState.self, await perform(try roomOrderRequest(device: device)))
    }

    public func putRoomOrder(device: DeviceID, rooms: [RoomID], baseRevision: Int64) async throws -> RoomOrderPutResult {
        let (status, data) = try await exchange(try putRoomOrderRequest(device: device, rooms: rooms, baseRevision: baseRevision))
        return try roomOrderPutResult(status: status, data: data)
    }

    /// GET /v2/me/room-order?device= — 다른 라우트와 같은 인증 헤더(makeRequest).
    func roomOrderRequest(device: DeviceID) throws -> URLRequest {
        try makeRequest(method: "GET", path: RoomOrderState.routePath, query: [URLQueryItem(name: "device", value: device)])
    }

    func putRoomOrderRequest(device: DeviceID, rooms: [RoomID], baseRevision: Int64) throws -> URLRequest {
        try makeRequest(method: "PUT", path: RoomOrderState.routePath,
                        body: try JSONEncoder().encode(RoomOrderPut(device: device, rooms: rooms, baseRevision: baseRevision)))
    }

    /// PUT 응답 매핑: 2xx → `.saved`, 409 `revision_conflict`(본문 = 서버 현재 값) → `.conflict`, 그 밖 → `relayFailure`
    /// (409 인데 본문이 깨졌으면 `.refused(revision_conflict, 409)` — 앱은 다음 주기의 GET 으로 서버 값을 받는다).
    func roomOrderPutResult(status: Int, data: Data) throws -> RoomOrderPutResult {
        if (200..<300).contains(status) { return .saved(try decode(RoomOrderState.self, data)) }
        if status == 409,
           (try? JSONDecoder().decode(RelayErrorBody.self, from: data))?.error == RelayErrorCode.revisionConflict.rawValue,
           let current = try? JSONDecoder().decode(RoomOrderState.self, from: data) {
            return .conflict(current)
        }
        throw Self.relayFailure(status: status, data: data)
    }

    // MARK: - 사람 닉네임 (#1077 nickname v1)

    public func nicknames(device: DeviceID) async throws -> NicknameList {
        // 200 {nicknames, updated_at}. 라우트가 없는 옛 릴레이는 404(코드 http_404) — 호출자가 이 세션에서는 다시 묻지 않는다.
        try decode(NicknameList.self, await perform(try nicknamesRequest(device: device)))
    }

    public func putNickname(device: DeviceID, nickname: String) async throws -> NicknamePutResult {
        let (status, data) = try await exchange(try putNicknameRequest(device: device, nickname: nickname))
        return try nicknamePutResult(status: status, data: data)
    }

    public func putActorNickname(device: DeviceID, actor: String, nickname: String) async throws -> NicknamePutResult {
        // #1077 v1.1: 응답 매핑은 내 닉네임 PUT 과 같다(2xx · 400 bad_nickname · 그 밖 relayFailure — 403 not_owner 는 code "not_owner").
        let (status, data) = try await exchange(try putActorNicknameRequest(device: device, actor: actor, nickname: nickname))
        return try nicknamePutResult(status: status, data: data)
    }

    /// GET /v2/nicknames?device= — 다른 라우트와 같은 인증 헤더(makeRequest).
    func nicknamesRequest(device: DeviceID) throws -> URLRequest {
        try makeRequest(method: "GET", path: NicknameList.routePath, query: [URLQueryItem(name: "device", value: device)])
    }

    func putNicknameRequest(device: DeviceID, nickname: String) throws -> URLRequest {
        try makeRequest(method: "PUT", path: NicknameEntry.routePath,
                        body: try JSONEncoder().encode(NicknamePut(device: device, nickname: nickname)))
    }

    /// PUT /v2/actors/{actor}/nickname — 본문은 내 닉네임 PUT 과 같은 `{device, nickname}`(#1077 v1.1).
    func putActorNicknameRequest(device: DeviceID, actor: String, nickname: String) throws -> URLRequest {
        try makeRequest(method: "PUT", path: NicknameEntry.actorRoutePath(actor),
                        body: try JSONEncoder().encode(NicknamePut(device: device, nickname: nickname)))
    }

    /// PUT 응답 매핑: 2xx → `.saved`(actor 형식이 아니면 `.decoding`), 400 `bad_nickname` → `.invalid(detail)`, 그 밖 → `relayFailure`.
    func nicknamePutResult(status: Int, data: Data) throws -> NicknamePutResult {
        if (200..<300).contains(status) { return .saved(try decode(NicknameEntry.self, data)) }
        if status == 400, let body = try? JSONDecoder().decode(RelayErrorBody.self, from: data),
           body.error == RelayErrorCode.badNickname.rawValue {
            return .invalid(detail: body.detail ?? "")
        }
        throw Self.relayFailure(status: status, data: data)
    }

    /// 쿼리 값 인코딩: RFC 3986 unreserved 만 통과(`:`·`/`·`?`·`&`·`=`·`+`·`%` 모두 인코딩) — 서버 `Query().Get` 이 원래 값을 그대로 받는다.
    static func queryValue(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? value
    }

    /// GET /v2/preview?url=<말풍선의 원래 링크> — 사이트 판정·정규화(경로 규칙·쿼리 버림)는 릴레이가 한다(#690 계약 v2). 인증 헤더는 다른 라우트와 같다(makeRequest).
    func linkPreviewRequest(url: URL) throws -> URLRequest {
        try makeRequest(method: "GET", path: LinkPreview.routePath, encodedQuery: "url=" + Self.queryValue(url.absoluteString))
    }

    /// GET /v2/preview/image?u=<원본> — 응답 `image` 경로를 검증(`LinkPreview.imageSource`)한 뒤 **이 릴레이 기준 주소**에 다시 붙인다
    /// (응답이 다른 호스트·경로를 가리켜도 따라가지 않는다). 인증 헤더는 같고 Accept 만 이미지.
    func linkPreviewImageRequest(path: String) throws -> URLRequest {
        guard let source = LinkPreview.imageSource(path) else { throw RelayError.refused(code: "bad_url", status: 400) }
        var request = try makeRequest(method: "GET", path: LinkPreview.imageRoutePath, encodedQuery: "u=" + Self.queryValue(source))
        request.setValue("image/jpeg, image/png, image/webp, image/gif", forHTTPHeaderField: "Accept")
        return request
    }
}
