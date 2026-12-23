import XCTest
@testable import FamilyMLSCore

/// 이어 쓴 글(#1174) — 웹 `ui.js` followsUp 과 같은 규칙인가.
final class MessageRunsTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return c
    }()

    /// 2026-10-18 15:58:00 KST
    private let base: TimeInterval = 1_792_306_680

    private func message(_ seq: Int64, _ device: DeviceID, at offset: TimeInterval, kind: MessageRecord.Kind = .text) -> MessageRecord {
        MessageRecord(room: "r", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: kind, body: "글",
                      attachment: nil, receivedAt: Date(timeIntervalSince1970: base + offset), decryptedBy: .app)
    }

    private func followUps(_ records: [MessageRecord], cards: Set<Int64> = [], ends: Set<Int64> = []) -> Set<Int64> {
        MessageRuns.followUps(records, cards: cards, ends: ends, calendar: calendar, mine: { $0.isMine(device: "owner-iphone-1") },
                              sender: { $0.senderActor })
    }

    func testSameSenderWithinTenMinutesFollows() {
        let records = [message(1, "mom-iphone-2", at: 0), message(2, "mom-iphone-2", at: 600), message(3, "mom-iphone-2", at: 1201)]
        XCTAssertEqual(followUps(records), [2], "10분까지는 이어지고, 넘으면 이름을 다시 보인다")
    }

    func testAnotherSenderStartsAgain() {
        let records = [message(1, "mom-iphone-2", at: 0), message(2, "dad-android-3", at: 10), message(3, "owner-iphone-1", at: 20),
                       message(4, "mom-iphone-2", at: 30)]
        XCTAssertEqual(followUps(records), [])
    }

    /// 내 글은 이름이 보이지 않으니 어느 기기에서 썼든 이어진다. 남의 글은 보이는 이름이 같으면 이어진다.
    func testDevicesOfOnePersonFollowEachOther() {
        let records = [message(1, "owner-iphone-1", at: 0), message(2, "owner-pc-9", at: 10), message(3, "mom-iphone-2", at: 20),
                       message(4, "mom-ipad-4", at: 30)]
        XCTAssertEqual(followUps(records), [2, 4])
    }

    func testNoticesAndNewDaysBreakTheRun() {
        let withNotice = [message(1, "mom-iphone-2", at: 0), message(2, "relay", at: 5, kind: .system), message(3, "mom-iphone-2", at: 10)]
        XCTAssertEqual(followUps(withNotice), [])
        let overMidnight = [message(1, "mom-iphone-2", at: 8 * 3_600 + 60), message(2, "mom-iphone-2", at: 8 * 3_600 + 180)]
        XCTAssertEqual(followUps(overMidnight), [], "23:59 와 다음 날 00:01")
    }

    func testCardsStandAlone() {
        let records = (1...4).map { message($0, "haram-1a", at: TimeInterval($0)) }
        XCTAssertEqual(followUps(records), [2, 3, 4])
        XCTAssertEqual(followUps(records, cards: [2]), [4], "카드 자신도, 그다음 글도 이어지지 않는다")
    }

    /// 보내지 못한 글과 답한 질문은 앞 글에 이어지지만, 아래에 줄이 하나 더 있어 다음 글은 떨어진다.
    func testMessageWithALineBelowEndsTheRun() {
        let records = (1...3).map { message($0, "owner-iphone-1", at: TimeInterval($0)) }
        XCTAssertEqual(followUps(records, ends: [2]), [2])
    }

    func testClockGoingBackwardsDoesNotFollow() {
        XCTAssertEqual(followUps([message(1, "mom-iphone-2", at: 60), message(2, "mom-iphone-2", at: 0)]), [])
    }
}
