// URLSessionRelayTransport — 네트워크 없이 검증 가능한 순수 경로만 계약 고정.
// (authHeaders / relayFailure / pathComponent / decode / makeRequest URL·쿼리·헤더)
// 실제 왕복(perform)은 Linux corelibs URLSession 이 커스텀 URLProtocol 을 타지 않아 CI 에서 모킹 불가 —
// 상태·코드 분류는 static relayFailure 로 전수 고정하고, 와이어 왕립은 server.go 대조 테스트(RelayTypesTests)와
// 라이브 스모크로 담보한다. server.go 2026-10-05 전수 대조 기준.
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking  // Linux corelibs: HTTPURLResponse (#656)
#endif
@testable import FamilyMLSCore

final class RelayTransportTests: XCTestCase {
    private let baseURL = URL(string: "https://relay.example.com")!

    private func transport(_ credential: RelayCredential, timeout: TimeInterval = 30) -> URLSessionRelayTransport {
        URLSessionRelayTransport(baseURL: baseURL, credential: credential, requestTimeout: timeout)
    }

    // MARK: - authHeaders (인증 #271 §6-A)

    func testAuthHeadersAccessCookieUsesCFAuthorizationCookie() {
        let headers = URLSessionRelayTransport.authHeaders(for: .accessCookie("jwt-abc"))
        XCTAssertEqual(headers, ["Cookie": "CF_Authorization=jwt-abc"])
    }

    func testAuthHeadersBearerUsesAssertionHeaderDirectly() {
        let headers = URLSessionRelayTransport.authHeaders(for: .bearer("jwt-xyz"))
        XCTAssertEqual(headers, ["Cf-Access-Jwt-Assertion": "jwt-xyz"])
        XCTAssertNil(headers["Cookie"], "bearer 는 쿠키를 쓰지 않는다")
    }

    // MARK: - pathComponent (방어적 인코딩)

    func testPathComponentLeavesWellFormedIDsAlone() {
        XCTAssertEqual(URLSessionRelayTransport.pathComponent("owner-pc_1"), "owner-pc_1")
    }

    func testPathComponentEncodesURLHostileCharacters() {
        XCTAssertEqual(URLSessionRelayTransport.pathComponent("a b?c/d&e"), "a%20b%3Fc%2Fd%26e")
    }

    // MARK: - relayFailure (server.go 오류 분류 전수)

    private func body(_ json: String) -> Data { Data(json.utf8) }

    func testRelayFailure401WinsBeforeBodyDecode() {
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 401, data: body(#"{"error":"cas_mismatch"}"#)), .unauthorized)
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 401, data: Data("not json".utf8)), .unauthorized)
    }

    func testRelayFailure409CasCarriesEpochAndRevision() {
        XCTAssertEqual(
            URLSessionRelayTransport.relayFailure(status: 409, data: body(#"{"error":"cas_mismatch","epoch":4,"revision":7}"#)),
            .cas(epoch: 4, revision: 7))
    }

    func testRelayFailure409CasWithoutStateFallsBackToRefused() {
        XCTAssertEqual(
            URLSessionRelayTransport.relayFailure(status: 409, data: body(#"{"error":"cas_mismatch"}"#)),
            .refused(code: "cas_mismatch", status: 409))
    }

    func testRelayFailureRefusedCodesPassThrough() {
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 403, data: body(#"{"error":"device_subject_mismatch"}"#)),
                       .refused(code: "device_subject_mismatch", status: 403))
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 410, data: body(#"{"error":"room_closed"}"#)),
                       .refused(code: "room_closed", status: 410))
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 404, data: body(#"{"error":"no_live_key_package"}"#)),
                       .refused(code: "no_live_key_package", status: 404))
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 409, data: body(#"{"error":"not_a_member"}"#)),
                       .refused(code: "not_a_member", status: 409))
    }

    func testRelayFailureUndecodableBodyIsolatedByStatus() {
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 500, data: Data("<html>oops</html>".utf8)),
                       .refused(code: "http_500", status: 500))
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 503, data: Data()),
                       .refused(code: "http_503", status: 503))
    }

    // MARK: - Access 세션 만료(#656) — 302→로그인 HTML 200 을 .unauthorized 로

    private let accessLogin = "https://seoyoon-family.cloudflareaccess.com/cdn-cgi/access/login/relay.example.com?kid=k&redirect_url=%2Fv2%2Frooms"

    private func http(_ url: String, _ status: Int, headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: url)!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    func testFollowedRedirectToAccessLoginIsUnauthorized() {
        // 빌드 83 증상: URLSession 이 302 를 따라가 최종 200 text/html 로그인 페이지를 받는다.
        XCTAssertTrue(URLSessionRelayTransport.isAccessLoginResponse(http(accessLogin, 200, headers: ["Content-Type": "text/html"])))
    }

    func testUnfollowedRedirectToAccessLoginIsUnauthorized() {
        XCTAssertTrue(URLSessionRelayTransport.isAccessLoginResponse(
            http("https://relay.example.com/v2/rooms?device=d", 302, headers: ["Location": accessLogin])))
        // 같은 호스트의 상대 경로 로그인(앱 도메인 /cdn-cgi/access/login)도 같다.
        XCTAssertTrue(URLSessionRelayTransport.isAccessLoginResponse(
            http("https://relay.example.com/v2/rooms?device=d", 302, headers: ["Location": "/cdn-cgi/access/login/relay.example.com"])))
    }

    func testRelayOwnResponsesAreNotAccessLogin() {
        let rooms = "https://relay.example.com/v2/rooms?device=d"
        XCTAssertFalse(URLSessionRelayTransport.isAccessLoginResponse(http(rooms, 200, headers: ["Content-Type": "application/json"])))
        XCTAssertFalse(URLSessionRelayTransport.isAccessLoginResponse(http(rooms, 401)))
        XCTAssertFalse(URLSessionRelayTransport.isAccessLoginResponse(http(rooms, 403)))
        // 로그인이 아닌 곳으로의 3xx 는 종전대로 relayFailure(http_3xx) 몫이다.
        XCTAssertFalse(URLSessionRelayTransport.isAccessLoginResponse(http(rooms, 302, headers: ["Location": "https://relay.example.com/v2/other"])))
        // 이름이 비슷한 다른 도메인에 속지 않는다.
        XCTAssertFalse(URLSessionRelayTransport.isAccessLoginURL(URL(string: "https://evilcloudflareaccess.com/cdn-cgi/x")!))
        XCTAssertTrue(URLSessionRelayTransport.isAccessLoginURL(URL(string: "https://team.CloudflareAccess.com/")!))
    }

    // MARK: - makeRequest (URL · 쿼리 · 헤더 빌드)

    func testConsumeKeyPackageQueryIsDeviceTargetAndConsumerDevice() throws {
        let request = try transport(.bearer("t")).makeRequest(
            method: "GET", path: "/v2/rooms/r1/keypackages",
            query: [URLQueryItem(name: "device", value: "mate-pc"), URLQueryItem(name: "consumer", value: "me-pc")])
        XCTAssertEqual(request.url?.absoluteString,
                       "https://relay.example.com/v2/rooms/r1/keypackages?device=mate-pc&consumer=me-pc")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cf-Access-Jwt-Assertion"), "t")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertNil(request.value(forHTTPHeaderField: "Content-Type"), "바디 없는 GET 에 Content-Type 을 붙이지 않는다")
    }

    func testGetEventsQueryOrderAndOptionalAck() throws {
        let base = [URLQueryItem(name: "device", value: "me-pc"),
                    URLQueryItem(name: "after", value: "11"),
                    URLQueryItem(name: "limit", value: "50")]
        let without = try transport(.accessCookie("ck")).makeRequest(method: "GET", path: "/v2/rooms/r1/events", query: base)
        XCTAssertEqual(without.url?.query, "device=me-pc&after=11&limit=50")
        XCTAssertNil(without.url?.absoluteString.range(of: "ack="), "ack nil 은 ?ack= 를 붙이지 않는다(durable 커서 이동 금지)")
        XCTAssertEqual(without.value(forHTTPHeaderField: "Cookie"), "CF_Authorization=ck")

        let with = try transport(.accessCookie("ck")).makeRequest(
            method: "GET", path: "/v2/rooms/r1/events", query: base + [URLQueryItem(name: "ack", value: "12")])
        XCTAssertEqual(with.url?.query, "device=me-pc&after=11&limit=50&ack=12")
    }

    func testGetEventsLimitClampedToServerWindow() throws {
        func limitInQuery(_ raw: Int) throws -> String {
            let request = try transport(.bearer("t")).makeRequest(
                method: "GET", path: "/v2/rooms/r1/events",
                query: [URLQueryItem(name: "limit", value: String(min(max(raw, 1), 2000)))])
            return try XCTUnwrap(request.url?.query)
        }
        XCTAssertEqual(try limitInQuery(0), "limit=1")
        XCTAssertEqual(try limitInQuery(1), "limit=1")
        XCTAssertEqual(try limitInQuery(2000), "limit=2000")
        XCTAssertEqual(try limitInQuery(9999), "limit=2000")
    }

    func testPostRequestCarriesJSONBodyAndContentType() throws {
        let bodyData = Data(#"{"device":"me-pc"}"#.utf8)
        let request = try transport(.bearer("t")).makeRequest(
            method: "POST", path: "/v2/rooms/r1/events", query: [], body: bodyData)
        XCTAssertEqual(request.url?.absoluteString, "https://relay.example.com/v2/rooms/r1/events")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.httpBody, bodyData)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    func testCloseRoomUsesDeviceQueryOnClosePath() throws {
        let request = try transport(.bearer("t")).makeRequest(
            method: "POST", path: "/v2/rooms/r1/close",
            query: [URLQueryItem(name: "device", value: "me-pc")])
        XCTAssertEqual(request.url?.absoluteString, "https://relay.example.com/v2/rooms/r1/close?device=me-pc")
    }

    func testRequestTimeoutPropagates() throws {
        let request = try transport(.bearer("t"), timeout: 4.5).makeRequest(method: "GET", path: "/v2/rooms/r1/events")
        XCTAssertEqual(request.timeoutInterval, 4.5)
    }

    func testPathEncodingSurvivesURLBuild() throws {
        let request = try transport(.bearer("t")).makeRequest(
            method: "GET", path: "/v2/rooms/\(URLSessionRelayTransport.pathComponent("a b")).keypackages")
        XCTAssertEqual(request.url?.path, "/v2/rooms/a b.keypackages", "percent-encoding 은 URL 빌드에서 원문으로 복원된다")
    }

    // MARK: - decode (바디 → 계약 타입, 실패는 .decoding 격리)

    func testDecodeStoredKeyPackageSnakeCase() throws {
        let stored = try transport(.bearer("t")).decode(
            StoredKeyPackage.self, body(#"{"ref":"kp-1","bytes":"AQID","expires_at":1700000123}"#))
        XCTAssertEqual(stored, StoredKeyPackage(ref: "kp-1", bytes: Data([1, 2, 3]), expiresAt: 1_700_000_123))
    }

    func testDecodeFailureThrowsRelayErrorDecoding() {
        XCTAssertThrowsError(try transport(.bearer("t")).decode(StoredKeyPackage.self, Data("[".utf8))) { error in
            guard case RelayError.decoding(let message) = error else {
                return XCTFail("expected .decoding, got \(error)")
            }
            XCTAssertTrue(message.contains("StoredKeyPackage"))
        }
    }

    // MARK: - 확장 ① 방 목록(#282 서버 구현) · ② 푸시 등록(#275 서버 구현, §12-D)

    /// file-v2 blob GET(#499, server/blobs.go): GET /v2/rooms/{room}/blobs/{id}?device= · 원시 바이트(Accept octet-stream) · 같은 인증 헤더.
    func testGetBlobRequestMatchesServerWire() throws {
        let id = String(repeating: "ab", count: 32)
        let request = try transport(.bearer("t")).getBlobRequest(room: "family", device: "me-pc", id: id)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.absoluteString, "https://relay.example.com/v2/rooms/family/blobs/\(id)?device=me-pc")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cf-Access-Jwt-Assertion"), "t")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/octet-stream")
        XCTAssertNil(request.httpBody)
        let weird = try transport(.bearer("t")).getBlobRequest(room: "fa/mily", device: "me-pc", id: "x/../y")
        XCTAssertEqual(weird.url?.absoluteString, "https://relay.example.com/v2/rooms/fa%2Fmily/blobs/x%2F..%2Fy?device=me-pc",
                       "ids stay one path segment each")
    }

    /// file-v2 송신(#499 3단계): POST /v2/rooms/{room}/blobs?device= · 본문 = 원시 암호문 · Content-Type octet-stream.
    func testPostBlobRequestMatchesServerWire() throws {
        let bytes = Data([1, 2, 3, 0xFF])
        let request = try transport(.bearer("t")).postBlobRequest(room: "family", device: "me-pc", bytes: bytes)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://relay.example.com/v2/rooms/family/blobs?device=me-pc")
        XCTAssertEqual(request.httpBody, bytes)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/octet-stream")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cf-Access-Jwt-Assertion"), "t")
        let upload = try JSONDecoder().decode(BlobUpload.self, from: Data(#"{"id":"ab","size":4}"#.utf8))
        XCTAssertEqual(upload, BlobUpload(id: "ab", size: 4, created: false))
    }

    func testDefaultGetBlobIsNotFound() async {
        final class Bare: RelayTransport {
            func postKeyPackages(room: RoomID, _ post: KeyPackagePost) async throws -> KeyPackagesResponse { fatalError() }
            func consumeKeyPackage(room: RoomID, device: DeviceID, target: DeviceID) async throws -> StoredKeyPackage? { nil }
            func postEvent(room: RoomID, _ post: EventPost) async throws -> EventPostResponse { fatalError() }
            func getEvents(room: RoomID, device: DeviceID, after: Int64, limit: Int, ack: Int64?) async throws -> EventsPage { fatalError() }
            func closeRoom(room: RoomID, device: DeviceID) async throws {}
            func listRooms(device: DeviceID) async throws -> RoomsResponse { fatalError() }
            func registerPush(_ registration: PushRegistration) async throws {}
            func unregisterPush(device: DeviceID) async throws {}
        }
        do { _ = try await Bare().getBlob(room: "family", device: "me-pc", id: "x"); XCTFail("default must throw") }
        catch { XCTAssertEqual(error as? RelayError, .refused(code: "not_found", status: 404)) }
    }

    func testListRoomsRequestAndDecode() throws {
        let request = try transport(.bearer("t")).listRoomsRequest(device: "me-pc")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.absoluteString, "https://relay.example.com/v2/rooms?device=me-pc")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cf-Access-Jwt-Assertion"), "t")
        let listing = try transport(.bearer("t")).decode(RoomsResponse.self, body(
            #"{"rooms":[{"room":"family","epoch":3,"revision":5,"member":true,"keypackages_outstanding":0,"closed":false}]}"#))
        XCTAssertEqual(listing.rooms, [RoomListing(room: "family", epoch: 3, revision: 5, member: true, keypackagesOutstanding: 0, closed: false)])
        XCTAssertNil(listing.rooms[0].lastSeq, "옛 릴레이(키 없음) → nil")
        // #659: 새 릴레이는 last_seq 를 싣는다(rooms.go). 0 = 이벤트 없는 방.
        let withSeq = try transport(.bearer("t")).decode(RoomsResponse.self, body(
            #"{"rooms":[{"room":"family","epoch":3,"revision":5,"member":true,"keypackages_outstanding":0,"closed":false,"last_seq":1598},"#
            + #"{"room":"k","epoch":0,"revision":0,"member":false,"keypackages_outstanding":1,"closed":false,"last_seq":0}]}"#))
        XCTAssertEqual(withSeq.rooms.map(\.lastSeq), [1598, 0])
    }

    /// server push.go handleRegisterPush: POST /v2/push/devices, JSON {device, apns_token(std base64), topic} — strictJSON 이라 다른 키 없음.
    func testRegisterPushRequestMatchesServerWire() throws {
        let token = Data((0..<32).map { UInt8($0) })
        let request = try transport(.bearer("t")).registerPushRequest(
            PushRegistration(device: "owner-iphone-0a0b0c", apnsToken: token, topic: "com.seoyoon-family.hande"))
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://relay.example.com/v2/push/devices")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cf-Access-Jwt-Assertion"), "t")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["device", "apns_token", "topic"])
        XCTAssertEqual(json["device"] as? String, "owner-iphone-0a0b0c")
        XCTAssertEqual(json["apns_token"] as? String, token.base64EncodedString(), "표준 base64(서버 encoding/json []byte)")
        XCTAssertEqual(json["topic"] as? String, "com.seoyoon-family.hande")
    }

    func testRegisterPushRequestUsesAccessCookieBehindEdge() throws {
        let request = try transport(.accessCookie("jwt")).registerPushRequest(
            PushRegistration(device: "me-pc", apnsToken: Data([1]), topic: "com.example.app"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "CF_Authorization=jwt")
    }

    /// server push.go handleUnregisterPush: DELETE /v2/push/devices?device= (바디 없음).
    func testUnregisterPushRequestMatchesServerWire() throws {
        let request = try transport(.bearer("t")).unregisterPushRequest(device: "owner-iphone-0a0b0c")
        XCTAssertEqual(request.httpMethod, "DELETE")
        XCTAssertEqual(request.url?.absoluteString, "https://relay.example.com/v2/push/devices?device=owner-iphone-0a0b0c")
        XCTAssertNil(request.httpBody)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cf-Access-Jwt-Assertion"), "t")
    }

    /// #562 server/typing.go handlePostTyping: POST /v2/rooms/{room}/typing, JSON {device, clear} — strictJSON 이라 다른 키 없음. 204.
    func testPostTypingRequestMatchesServerWire() throws {
        let request = try transport(.bearer("t")).postTypingRequest(room: "family", device: "owner-iphone-0a0b0c", clear: false)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://relay.example.com/v2/rooms/family/typing")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cf-Access-Jwt-Assertion"), "t")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["device", "clear"])
        let post = try JSONDecoder().decode(TypingPost.self, from: try XCTUnwrap(request.httpBody))
        XCTAssertEqual(post, TypingPost(device: "owner-iphone-0a0b0c", clear: false))

        let clear = try transport(.accessCookie("jwt")).postTypingRequest(room: "fa/mily", device: "me-pc", clear: true)
        XCTAssertEqual(clear.url?.absoluteString, "https://relay.example.com/v2/rooms/fa%2Fmily/typing", "room stays one path segment")
        XCTAssertEqual(clear.value(forHTTPHeaderField: "Cookie"), "CF_Authorization=jwt")
        let cleared = try JSONDecoder().decode(TypingPost.self, from: try XCTUnwrap(clear.httpBody))
        XCTAssertEqual(cleared, TypingPost(device: "me-pc", clear: true))
    }

    /// #571 B server/read.go handlePostRead: POST /v2/rooms/{room}/read, JSON {device, seq} — strictJSON 이라 다른 키 없음. 200 {read_seq}.
    func testPostReadRequestMatchesServerWire() throws {
        let request = try transport(.bearer("t")).postReadRequest(room: "family", device: "owner-iphone-0a0b0c", seq: 42)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://relay.example.com/v2/rooms/family/read")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cf-Access-Jwt-Assertion"), "t")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["device", "seq"])
        let post = try JSONDecoder().decode(ReadPost.self, from: try XCTUnwrap(request.httpBody))
        XCTAssertEqual(post, ReadPost(device: "owner-iphone-0a0b0c", seq: 42))

        let cookie = try transport(.accessCookie("jwt")).postReadRequest(room: "fa/mily", device: "me-pc", seq: 0)
        XCTAssertEqual(cookie.url?.absoluteString, "https://relay.example.com/v2/rooms/fa%2Fmily/read", "room stays one path segment")
        XCTAssertEqual(cookie.value(forHTTPHeaderField: "Cookie"), "CF_Authorization=jwt")
        XCTAssertEqual(try JSONDecoder().decode(ReadPost.self, from: try XCTUnwrap(cookie.httpBody)), ReadPost(device: "me-pc", seq: 0))
        // 응답·거부는 다른 라우트와 같은 매핑: 200 {read_seq}(올린 값보다 클 수 있다) · 400 bad_seq(0..last_seq 밖).
        XCTAssertEqual(try JSONDecoder().decode(ReadResponse.self, from: body(#"{"read_seq":9}"#)), ReadResponse(readSeq: 9))
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 400, data: body(#"{"error":"bad_seq","detail":"read seq 9 outside 0..last_seq 3"}"#)),
                       .refused(code: "bad_seq", status: 400))
    }

    // MARK: - 로비(server/lobby.go, #380 P5-1) — 4 라우트의 URL·쿼리·바디

    func testLobbyRequestsMatchServerRoutes() throws {
        let t = transport(.bearer("t"))
        let post = try t.postLobbyKeyPackagesRequest(KeyPackagePost(device: "owner-iphone-1", packages: [KeyPackageInput(ref: "abcd", bytes: Data([1, 2]))]))
        XCTAssertEqual(post.httpMethod, "POST")
        XCTAssertEqual(post.url?.absoluteString, "https://relay.example.com/v2/lobby/keypackages")
        XCTAssertEqual(post.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(post.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["device", "packages"], "방별 게시와 같은 바디(readKeyPackagePost) — room 은 없다")
        XCTAssertEqual(((json["packages"] as? [[String: Any]])?.first?["ref"]) as? String, "abcd")

        let consume = try t.consumeLobbyKeyPackageRequest(device: "me-pc", target: "mom-iphone-1", room: "ops-yukson")
        XCTAssertEqual(consume.httpMethod, "GET")
        XCTAssertEqual(consume.url?.absoluteString,
                       "https://relay.example.com/v2/lobby/keypackages?device=mom-iphone-1&consumer=me-pc&room=ops-yukson",
                       "device=상대(패키지 소유자) · consumer=나 · room=쓸 방")
        XCTAssertEqual(try t.lobbyStatusRequest(device: "me-pc").url?.absoluteString, "https://relay.example.com/v2/lobby/status?device=me-pc")
        XCTAssertEqual(try t.lobbyWelcomesRequest(device: "me-pc").url?.absoluteString, "https://relay.example.com/v2/lobby/welcomes?device=me-pc")
        XCTAssertEqual(try t.lobbyWelcomesRequest(device: "me-pc").httpMethod, "GET")
        let delete = try t.deleteLobbyKeyPackagesRequest(device: "me-pc")
        XCTAssertEqual(delete.httpMethod, "DELETE", "#389")
        XCTAssertEqual(delete.url?.absoluteString, "https://relay.example.com/v2/lobby/keypackages?device=me-pc")
        XCTAssertNil(delete.httpBody)
    }

    func testLobbyRefusalsMapLikeOtherRoutes() {
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 403, data: body(#"{"error":"device_not_allowed","detail":"x"}"#)),
                       .refused(code: "device_not_allowed", status: 403))
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 409, data: body(#"{"error":"key_package_limit","live":8,"max":8}"#)),
                       .refused(code: "key_package_limit", status: 409))
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 404, data: body(#"{"error":"no_live_key_package"}"#)),
                       .refused(code: "no_live_key_package", status: 404))
    }

    // MARK: - watch (#755 3단계, server/wait.go)

    func testWatchRequestQueryClampAndTimeout() throws {
        let t = transport(.accessCookie("ck"))
        let r = try t.watchRequest(device: "owner-iphone", rooms: [(room: "family", after: 12), (room: "gone", after: -3)], waitMilliseconds: 99_000)
        XCTAssertEqual(r.httpMethod, "GET")
        XCTAssertEqual(r.url?.path, "/v2/watch")
        XCTAssertEqual(r.url?.query, "device=owner-iphone&wait=25000&room=family:12&room=gone:0")
        XCTAssertEqual(r.timeoutInterval, 35, accuracy: 0.001, "대기 25 s + 10 s — 기본 30 s 보다 길게")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Cookie"), "CF_Authorization=ck")
        let short = try transport(.accessCookie("ck"), timeout: 30).watchRequest(device: "d", rooms: [(room: "r", after: 1)], waitMilliseconds: 1000)
        XCTAssertEqual(short.timeoutInterval, 30, accuracy: 0.001)
        let next = try t.watchRequest(device: "d", rooms: [(room: "r", after: 1)], waitMilliseconds: 1000, since: "b.1")
        XCTAssertTrue(next.url?.query?.contains("since=b.1") == true, "\(String(describing: next.url))")
        XCTAssertThrowsError(try t.watchRequest(device: "d", rooms: [], waitMilliseconds: 1))
        let many = (0...64).map { (room: "r\($0)", after: Int64(0)) }
        XCTAssertThrowsError(try t.watchRequest(device: "d", rooms: many, waitMilliseconds: 1))
    }

    func testWatchResultMapping() throws {
        XCTAssertEqual(try URLSessionRelayTransport.watchResult(status: 200, data: body(#"{"changed":["family"],"errors":{"gone":"room_closed"}}"#)),
                       WatchResponse(changed: ["family"], errors: ["gone": "room_closed"]))
        XCTAssertEqual(try URLSessionRelayTransport.watchResult(status: 200, data: body(#"{"changed":[]}"#)), WatchResponse())
        XCTAssertEqual(try URLSessionRelayTransport.watchResult(status: 200, data: body(#"{"changed":[],"since":"b.1"}"#)), WatchResponse(since: "b.1"))
        XCTAssertNil(try URLSessionRelayTransport.watchResult(status: 404, data: body("404 page not found\n")), "#424 이전 릴레이 = 미지원")
        XCTAssertThrowsError(try URLSessionRelayTransport.watchResult(status: 404, data: body(#"{"error":"no_such_room"}"#))) {
            XCTAssertEqual($0 as? RelayError, .refused(code: "no_such_room", status: 404))
        }
        XCTAssertThrowsError(try URLSessionRelayTransport.watchResult(status: 400, data: body(#"{"error":"too_many_rooms"}"#))) {
            XCTAssertEqual($0 as? RelayError, .refused(code: "too_many_rooms", status: 400))
        }
        XCTAssertThrowsError(try URLSessionRelayTransport.watchResult(status: 200, data: body("not json")))
    }

    /// 로비 라우트를 구현하지 않은 전송(옛 테스트 대역·옛 릴레이)은 프로토콜 기본 구현이 404 를 던진다 — 호출자가 "로비 없음" 으로 건너뛴다.
    func testTransportWithoutLobbyDefaultsTo404() async {
        final class Legacy: RelayTransport {
            func postKeyPackages(room: RoomID, _ post: KeyPackagePost) async throws -> KeyPackagesResponse { KeyPackagesResponse(stored: 0, duplicates: 0) }
            func consumeKeyPackage(room: RoomID, device: DeviceID, target: DeviceID) async throws -> StoredKeyPackage? { nil }
            func postEvent(room: RoomID, _ post: EventPost) async throws -> EventPostResponse { throw RelayError.network("n/a") }
            func getEvents(room: RoomID, device: DeviceID, after: Int64, limit: Int, ack: Int64?) async throws -> EventsPage { throw RelayError.network("n/a") }
            func closeRoom(room: RoomID, device: DeviceID) async throws {}
            func listRooms(device: DeviceID) async throws -> RoomsResponse { RoomsResponse(rooms: []) }
            func registerPush(_ registration: PushRegistration) async throws {}
            func unregisterPush(device: DeviceID) async throws {}
        }
        let legacy = Legacy()
        do {
            let watched = try await legacy.watch(device: "me", rooms: [(room: "r", after: 1)], waitMilliseconds: 1000, since: nil)
            XCTAssertNil(watched, "watch 를 구현하지 않은 전송 = 미지원(nil)")
        } catch {
            XCTFail("watch 기본 구현은 던지지 않는다: \(error)")
        }
        await XCTAssertThrowsErrorAsync(try await legacy.lobbyStatus(device: "me")) { XCTAssertEqual($0 as? RelayError, .refused(code: "not_found", status: 404)) }
        await XCTAssertThrowsErrorAsync(try await legacy.lobbyWelcomes(device: "me")) { XCTAssertEqual($0 as? RelayError, .refused(code: "not_found", status: 404)) }
        await XCTAssertThrowsErrorAsync(try await legacy.consumeLobbyKeyPackage(device: "me", target: "you", room: "r")) {
            XCTAssertEqual($0 as? RelayError, .refused(code: "not_found", status: 404))
        }
        await XCTAssertThrowsErrorAsync(try await legacy.deleteLobbyKeyPackages(device: "me")) { XCTAssertEqual($0 as? RelayError, .refused(code: "not_found", status: 404)) }
        // #562: 타이핑 라우트도 같은 규칙 — 호출자(AppModel)는 404 를 보면 이 세션에서 그만둔다.
        await XCTAssertThrowsErrorAsync(try await legacy.postTyping(room: "r", device: "me", clear: false)) {
            XCTAssertEqual($0 as? RelayError, .refused(code: "not_found", status: 404))
        }
        // #571 B: 읽음 라우트도 같은 규칙.
        await XCTAssertThrowsErrorAsync(try await legacy.postRead(room: "r", device: "me", seq: 1)) {
            XCTAssertEqual($0 as? RelayError, .refused(code: "not_found", status: 404))
        }
    }

    // MARK: - 기기 셀프서비스(#574, server/devices.go · me.go) — 5 라우트의 URL·바디 · 거부 매핑

    func testDeviceSelfServiceRequestsMatchServerRoutes() throws {
        let t = transport(.bearer("t"))
        let key = String(repeating: "ab", count: 32), fp = String(repeating: "cd", count: 32)
        let post = try t.postDeviceCandidateRequest(DeviceCandidatePost(deviceId: "mom-iphone-1", actor: "mom", signingKey: key, fingerprint: fp))
        XCTAssertEqual(post.httpMethod, "POST")
        XCTAssertEqual(post.url?.absoluteString, "https://relay.example.com/v2/devices/candidates")
        XCTAssertEqual(post.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(post.value(forHTTPHeaderField: "Cf-Access-Jwt-Assertion"), "t")
        let postJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(post.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(postJSON.keys), ["device_id", "actor", "signing_key", "fingerprint"], "strictJSON — subject 없음")

        let list = try t.listDeviceCandidatesRequest(device: "mom-web-a")
        XCTAssertEqual(list.httpMethod, "GET")
        XCTAssertEqual(list.url?.absoluteString, "https://relay.example.com/v2/devices/candidates?device=mom-web-a")
        XCTAssertNil(list.httpBody)

        let approval = try t.postDeviceApprovalRequest(DeviceApprovalEvidence(deviceId: "mom-iphone-1", actor: "mom", subject: "sub-1", signingKey: key, baseRevision: 7,
                                                                                signature: String(repeating: "ff", count: 64), fingerprint: fp, approvedBy: "mom-web-a"))
        XCTAssertEqual(approval.httpMethod, "POST")
        XCTAssertEqual(approval.url?.absoluteString, "https://relay.example.com/v2/devices/approvals")
        let approvalJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(approval.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(approvalJSON.keys), ["device_id", "actor", "subject", "signing_key", "base_revision", "signature", "fingerprint", "approved_by"])

        let roles = try t.postDeviceRolesRequest(DeviceRolesEvidence(deviceId: "mom-iphone-1", actor: "mom", roles: ["registrar"], baseRevision: 8,
                                                                      signature: String(repeating: "ee", count: 64), approvedBy: "mom-web-a"))
        XCTAssertEqual(roles.httpMethod, "POST")
        XCTAssertEqual(roles.url?.absoluteString, "https://relay.example.com/v2/devices/roles")
        let rolesJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(roles.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(rolesJSON.keys), ["device_id", "actor", "roles", "base_revision", "signature", "approved_by"])

        let me = try transport(.accessCookie("jwt")).meRequest()
        XCTAssertEqual(me.httpMethod, "GET")
        XCTAssertEqual(me.url?.absoluteString, "https://relay.example.com/v2/me")
        XCTAssertEqual(me.value(forHTTPHeaderField: "Cookie"), "CF_Authorization=jwt")
        XCTAssertNil(me.httpBody)
    }

    /// devices.go 거부: 본문을 써야 하는 둘만 `DevicePolicyRefusal`(409 stale_revision 의 `revision`, 403 approval_rejected 의 `detail`), 나머지는 RelayError.
    func testDeviceRouteFailureMapping() {
        XCTAssertEqual(URLSessionRelayTransport.deviceRouteFailure(status: 409, data: body(#"{"error":"stale_revision","detail":"revision 7 is not current","revision":9}"#)) as? DevicePolicyRefusal,
                       DevicePolicyRefusal(code: "stale_revision", status: 409, detail: "revision 7 is not current", revision: 9))
        XCTAssertEqual(URLSessionRelayTransport.deviceRouteFailure(status: 403, data: body(#"{"error":"approval_rejected","detail":"approver is not a registrar"}"#)) as? DevicePolicyRefusal,
                       DevicePolicyRefusal(code: "approval_rejected", status: 403, detail: "approver is not a registrar", revision: nil))
        XCTAssertEqual(URLSessionRelayTransport.deviceRouteFailure(status: 401, data: Data()) as? RelayError, .unauthorized)
        XCTAssertEqual(URLSessionRelayTransport.deviceRouteFailure(status: 409, data: body(#"{"error":"device_exists","detail":"ids are never reused"}"#)) as? RelayError,
                       .refused(code: "device_exists", status: 409))
        XCTAssertEqual(URLSessionRelayTransport.deviceRouteFailure(status: 403, data: body(#"{"error":"first_device_out_of_band"}"#)) as? RelayError,
                       .refused(code: "first_device_out_of_band", status: 403))
        XCTAssertEqual(URLSessionRelayTransport.deviceRouteFailure(status: 404, data: Data("404 page not found".utf8)) as? RelayError,
                       .refused(code: "http_404", status: 404), "라우트 없는 옛 릴레이")
        XCTAssertEqual(URLSessionRelayTransport.deviceRouteFailure(status: 404, data: body(#"{"error":"not_found"}"#)) as? RelayError,
                       .refused(code: "not_found", status: 404), "기기 저장소 없는 릴레이")
        XCTAssertEqual(URLSessionRelayTransport.deviceRouteFailure(status: 409, data: body(#"{"error":"cas_mismatch","epoch":1,"revision":2}"#)) as? RelayError,
                       .cas(epoch: 1, revision: 2), "다른 라우트의 매핑은 그대로")
        // #1054: 정책 크기 한도의 400 bad_candidate 는 한도 이름·개수를 싣고 DevicePolicyRefusal 로 — 화면이 「기기 한도」 문구를 고른다.
        XCTAssertEqual(URLSessionRelayTransport.deviceRouteFailure(status: 400, data: body(#"{"error":"bad_candidate","detail":"too many active devices: 49 > 48","limit":"active_devices","current":49,"max":48}"#)) as? DevicePolicyRefusal,
                       DevicePolicyRefusal(code: "bad_candidate", status: 400, detail: "too many active devices: 49 > 48", limit: "active_devices", current: 49, max: 48))
        XCTAssertEqual(URLSessionRelayTransport.deviceRouteFailure(status: 400, data: body(#"{"error":"bad_candidate","limit":"active_per_actor","max":6}"#)) as? DevicePolicyRefusal,
                       DevicePolicyRefusal(code: "bad_candidate", status: 400, limit: "active_per_actor", max: 6), "current 가 없어도 한도")
        XCTAssertEqual(URLSessionRelayTransport.deviceRouteFailure(status: 400, data: body(#"{"error":"bad_candidate","detail":"ids are never reused"}"#)) as? RelayError,
                       .refused(code: "bad_candidate", status: 400), "한도가 아닌 bad_candidate·#1054 전 릴레이는 그대로")
        XCTAssertEqual(URLSessionRelayTransport.deviceRouteFailure(status: 400, data: body(#"{"error":"bad_candidate","limit":"active_devices","max":0}"#)) as? RelayError,
                       .refused(code: "bad_candidate", status: 400), "깨진 한도 값은 한도로 보지 않는다")
    }

    /// 셀프서비스 라우트를 구현하지 않은 전송(옛 테스트 대역)은 프로토콜 기본 구현이 404 — 호출자(AppModel)는 운영자 흐름으로.
    func testTransportWithoutDeviceSelfServiceDefaultsTo404() async {
        final class Legacy: RelayTransport {
            func postKeyPackages(room: RoomID, _ post: KeyPackagePost) async throws -> KeyPackagesResponse { KeyPackagesResponse(stored: 0, duplicates: 0) }
            func consumeKeyPackage(room: RoomID, device: DeviceID, target: DeviceID) async throws -> StoredKeyPackage? { nil }
            func postEvent(room: RoomID, _ post: EventPost) async throws -> EventPostResponse { throw RelayError.network("n/a") }
            func getEvents(room: RoomID, device: DeviceID, after: Int64, limit: Int, ack: Int64?) async throws -> EventsPage { throw RelayError.network("n/a") }
            func closeRoom(room: RoomID, device: DeviceID) async throws {}
            func listRooms(device: DeviceID) async throws -> RoomsResponse { RoomsResponse(rooms: []) }
            func registerPush(_ registration: PushRegistration) async throws {}
            func unregisterPush(device: DeviceID) async throws {}
        }
        let legacy = Legacy()
        let notFound = RelayError.refused(code: "not_found", status: 404)
        await XCTAssertThrowsErrorAsync(try await legacy.postDeviceCandidate(DeviceCandidatePost(deviceId: "d", actor: "a", signingKey: "k", fingerprint: "f"))) {
            XCTAssertEqual($0 as? RelayError, notFound)
        }
        await XCTAssertThrowsErrorAsync(try await legacy.listDeviceCandidates(device: "me")) { XCTAssertEqual($0 as? RelayError, notFound) }
        await XCTAssertThrowsErrorAsync(try await legacy.me()) { XCTAssertEqual($0 as? RelayError, notFound) }
    }

    /// 등록 라우트의 서버 거부는 다른 라우트와 같은 매핑(재로그인·등록 대기·설정 오류를 호출자가 가른다).
    func testPushRefusalsMapLikeOtherRoutes() {
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 401, data: Data()), .unauthorized)
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 403, data: body(#"{"error":"device_subject_mismatch"}"#)),
                       .refused(code: "device_subject_mismatch", status: 403))
        XCTAssertEqual(URLSessionRelayTransport.relayFailure(status: 400, data: body(#"{"error":"topic_not_allowed"}"#)),
                       .refused(code: "topic_not_allowed", status: 400))
    }
}

/// Linux CI 호환 비동기 throw 단정 헬퍼(XCTest 의 async XCTAssertThrowsError 부재 보완).
func XCTAssertThrowsErrorAsync<T>(_ expression: @autoclosure () async throws -> T,
                                  _ handler: @escaping (Error) -> Void) async {
    do {
        _ = try await expression()
        XCTFail("expected error, got success")
    } catch {
        handler(error)
    }
}
