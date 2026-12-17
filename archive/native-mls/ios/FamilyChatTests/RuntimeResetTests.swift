// #1047 B-3: 메모리 상태를 비우는 경로 다섯(로그인 · 로그아웃 · 세션 만료 · 이 기기 지우기 · 서버 바꾸기)이 화면에 보이는 상태
// 가운데 무엇을 비우고 무엇을 남기는지 고정한다. 손으로 쓴 목록 6곳을 공용 함수(`AppModel.resetRuntime`) 하나로 모으기 **전에** 쓴
// 대조 테스트다 — 모은 뒤에도 같은 표가 나와야 한다(동작 변화 없음). 표를 바꾸는 변경은 이 테스트와 `resetRuntime` 을 함께 고친다.
// A-2(#1052) 회귀 테스트(보내던 말풍선이 지우기 뒤 다시 나가지 않음)는 `OutgoingTests` 에 그대로 있다.
// B-3 후속: 「릴레이와 어긋남」(#813·#942)도 세션이 끝나는 경로(로그아웃 포함)에서 다른 방 상태와 함께 비운다.
import XCTest
import FamilyMLSCore
@testable import FamilyChat

@MainActor
final class RuntimeResetTests: XCTestCase {
    /// 경로를 지난 뒤 남아 있는가(true = 남음, false = 비움).
    private struct Kept: Equatable {
        var typing: Bool
        var relayReadSeq: Bool
        var relayMuted: Bool
        var relayDiverged: Bool
        var me: Bool
        var outgoing: Bool
    }

    private func kept(_ model: AppModel) -> Kept {
        Kept(typing: !model.typing.isEmpty, relayReadSeq: !model.relayReadSeq.isEmpty, relayMuted: !model.relayMuted.isEmpty,
             relayDiverged: !model.relayDiverged.isEmpty, me: model.me != nil, outgoing: !model.outgoing.isEmpty)
    }

    /// 준비된 모델에 화면에 보이는 메모리 상태를 채운다: 입력중(다른 기기) · 같은 사람의 읽음 위치 · 알림 설정 · 릴레이와 어긋남 ·
    /// `/v2/me` · 실패한 말풍선.
    private func populatedModel() async throws -> (AppModel, SwitchableListingRelay) {
        let relay = SwitchableListingRelay()
        let deps = AppModel.Dependencies(
            engineFactory: MemberFakeFactory(), stateStore: InMemoryStateStore(), messageStore: InMemoryMessageStore(),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "owner-iphone-abc123" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in relay })
        let model = AppModel(dependencies: deps)
        await model.bootstrap(); model.login(.bearer("t")); await model.refresh()
        XCTAssertEqual(model.phase, .ready)
        // 릴레이에 방 로그가 있어야 GET /events 가 `typing`·`read_seq`·`muted` 를 준다 — 글 하나를 먼저 보낸다.
        guard case .sent? = await model.send(room: "family", text: "hi") else {
            XCTFail("\(String(describing: model.lastError))"); return (model, relay)
        }
        relay.inner.setTyping(room: "family", devices: ["mom-iphone-1"])
        relay.inner.setRead(room: "family", device: "owner-pc", seq: 1)   // 같은 사람(owner)의 다른 기기
        await model.refresh()
        // 영구 거부(413)는 「실패」 말풍선으로 남고 다음 동기화가 다시 보내지 않는다 — 경로를 지나는 동안 그대로 있다.
        relay.inner.failNextPosts([.refused(code: "room_bytes_cap", status: 413)])
        _ = await model.send(room: "family", text: "too big")
        // #813 S3: 403 `not_a_member` 뒤에도 따라잡은 내 그룹은 나를 멤버로 안다 → 다음 동기화가 방을 「어긋남」으로 알린다.
        // 403 은 영구 거부라 다시 보내지 않는다(다시 보내 성공하면 S3 판정이 지워진다).
        relay.inner.failNextPosts([.refused(code: "not_a_member", status: 403)])
        _ = await model.send(room: "family", text: "refused")
        await model.refresh()
        XCTAssertEqual(kept(model), Kept(typing: true, relayReadSeq: true, relayMuted: true, relayDiverged: true, me: true, outgoing: true),
                       "every field is filled before the path runs")
        return (model, relay)
    }

    /// 로그인(같은 기기, 새 자격증명): 화면에 보이는 것은 그대로 두고 다음 바퀴가 바꾼다. 비우는 것은 세션 판정(보이지 않음)뿐이다.
    func testLoginKeepsWhatIsOnScreen() async throws {
        let (model, _) = try await populatedModel()
        model.login(.bearer("t2"))
        XCTAssertEqual(kept(model), Kept(typing: true, relayReadSeq: true, relayMuted: true, relayDiverged: true, me: true, outgoing: true))
    }

    /// 로그아웃: 릴레이에서 받은 방 상태(어긋남 포함)와 `/v2/me` 를 버린다. 보내던 말풍선은 남는다(다시 로그인하면 이어서 보낸다).
    /// B-3 후속: 어긋남은 #942 가 세션 만료에만 비우게 해서 로그아웃 뒤에도 남았다 — 다른 방 상태와 같은 경로로 맞춘다.
    func testLogoutDropsRelayStateAndKeepsOutgoing() async throws {
        let (model, _) = try await populatedModel()
        model.logout()
        XCTAssertEqual(model.phase, .needsLogin)
        XCTAssertEqual(kept(model), Kept(typing: false, relayReadSeq: false, relayMuted: false, relayDiverged: false, me: false, outgoing: true))
    }

    /// 세션 만료(401): 릴레이에서 받은 방 상태를 버린다. `/v2/me` 는 남는다 — 다음 로그인이 `meDue` 로 다시 묻는다.
    func testExpiredSessionDropsRelayStateAndKeepsMeAndOutgoing() async throws {
        let (model, relay) = try await populatedModel()
        relay.listingRefusal = RelayError.unauthorized
        await model.refresh()
        XCTAssertEqual(model.phase, .needsLogin)
        XCTAssertEqual(model.lastError, Strings.sessionExpired)
        XCTAssertEqual(kept(model), Kept(typing: false, relayReadSeq: false, relayMuted: false, relayDiverged: false, me: true, outgoing: true))
    }

    /// 이 기기 지우기: 전부 버리고 새 기기로 다시 시작한다(A-2 #1052 — 보내던 말풍선 포함).
    func testWipeDeviceDropsEverything() async throws {
        let (model, _) = try await populatedModel()
        try await model.wipeDevice()
        XCTAssertEqual(model.phase, .needsLogin)
        XCTAssertEqual(kept(model), Kept(typing: false, relayReadSeq: false, relayMuted: false, relayDiverged: false, me: false, outgoing: false))
    }

    /// 서버 바꾸기: 전부 버리고 서버 선택 화면으로 간다.
    func testChangeServerDropsEverything() async throws {
        let (model, _) = try await populatedModel()
        await model.changeServer()
        XCTAssertEqual(model.phase, .needsServer)
        XCTAssertEqual(kept(model), Kept(typing: false, relayReadSeq: false, relayMuted: false, relayDiverged: false, me: false, outgoing: false))
    }
}
