// 방 머리의 뒤로 단추 옆 수(#1271): 다른 방에서 답을 기다리는 질문 — 이 방과 멈춘 방은 빼고, 답하면 줄고, 새 글이 온 방은 다시 센다.
import XCTest
import FamilyMLSCore
@testable import FamilyChat

@MainActor
final class TurnsElsewhereTests: XCTestCase {
    private let me: DeviceID = "owner-iphone-a1b2c3"
    private let question = "어느 쪽으로 할까요?\n\n**[답변 필요]** 하나만 선택\n1. 네\n2. 아니요"

    private func ask(_ room: RoomID, _ seq: Int64) -> MessageRecord {
        MessageRecord(room: room, seq: seq, senderDevice: "haram-mac", clientId: "q-\(room)-\(seq)", kind: .text, body: question, attachment: nil,
                      receivedAt: Date(), decryptedBy: .app)
    }

    /// 방마다 질문을 그 수만큼 넣는다. 릴레이에도 같은 수의 이벤트를 두고 커서를 그 뒤에 두어, 새로 보내는 글이 다음 번호를 받게 한다.
    private func model(_ questions: KeyValuePairs<RoomID, Int>, halted: Set<RoomID> = []) async throws -> AppModel {
        let relay = InMemoryRelay(), cursors = InMemoryCursorStore()
        let store = InMemoryMessageStore(seedRooms: questions.enumerated().map { index, room in
            RoomRecord(room: room.key, epoch: 0, revision: 0, haltedReason: halted.contains(room.key) ? SyncHaltReason.removedFromRoom : nil,
                       displayOrder: index)
        })
        for (room, count) in questions {
            for seq in 0..<count {
                try store.insert(ask(room, Int64(seq + 1)))
                guard !halted.contains(room) else { continue }
                _ = try await relay.postEvent(room: room, EventPost(device: me, clientId: "seed-\(room)-\(seq)", kind: .application, epoch: 0,
                                                                    bytes: Data("seed".utf8)))
            }
            try cursors.setCursor(room: room, seq: Int64(count))
        }
        let device = me
        var deps = AppModel.Dependencies(
            engineFactory: MemberFakeFactory(), stateStore: InMemoryStateStore(), messageStore: store, outbox: InMemoryOutboxStore(),
            cursors: cursors, identityProvider: { device }, expectedDecryptFormat: { 2 }, makeTransport: { _ in relay })
        deps.agentRoster = AgentRoster(actors: ["haram"])
        let model = AppModel(dependencies: deps)
        await model.bootstrap(); model.login(.bearer("t")); await model.refresh()
        return model
    }

    func testCountsQuestionsInOtherRoomsOnly() async throws {
        let model = try await model(["here": 1, "one": 1, "two": 2, "quiet": 0])
        XCTAssertEqual(model.turnsElsewhere(than: "here"), 3, "질문의 수이지 방의 수가 아니다")
        XCTAssertEqual(model.turnsElsewhere(than: "two"), 2, "이 방의 질문은 이 방에 보인다")
        XCTAssertEqual(model.turnsElsewhere(than: "quiet"), 4)
    }

    func testHaltedRoomsAreNotCounted() async throws {
        let model = try await model(["here": 0, "gone": 2], halted: ["gone"])
        XCTAssertEqual(model.turnsElsewhere(than: "here"), 0, "답할 수 없는 방")
    }

    /// 센 수를 적어 두더라도 그 방의 글이 바뀌면 다시 센다.
    func testAnsweringLowersTheCount() async throws {
        let model = try await model(["here": 0, "one": 1, "two": 1])
        XCTAssertEqual(model.turnsElsewhere(than: "here"), 2)
        guard case .sent? = await model.send(room: "one", text: "1") else { return XCTFail("\(String(describing: model.lastError))") }
        XCTAssertEqual(model.turnsElsewhere(than: "here"), 1)
    }

    func testBackButtonSaysTheCount() {
        XCTAssertEqual(Strings.roomBack(waiting: 0), "대화 목록으로")
        XCTAssertEqual(Strings.roomBack(waiting: 3), "대화 목록으로, 다른 방 답변 필요 3")
        XCTAssertEqual(Strings.roomWaitingCount(99), "99")
        XCTAssertEqual(Strings.roomWaitingCount(100), "99+")
    }
}
