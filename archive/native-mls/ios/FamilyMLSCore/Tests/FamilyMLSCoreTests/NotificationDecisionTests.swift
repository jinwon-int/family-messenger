// #1143 A: 알림 카테고리 판정과 「보내기 직전 재판정」 — 버튼이 보내는 글은 카드(RoomView `answerChoice` · `dismissQuestion` ·
// `answerApproval`)와 같은 Core 함수로 만든 글과 바이트 단위로 같아야 한다.
import XCTest
@testable import FamilyMLSCore

final class NotificationDecisionTests: XCTestCase {
    let roster = AgentRoster(setting: "bot")
    let me: DeviceID = "owner-iphone-27a879"
    let bot: DeviceID = "bot-gongmyoung"
    let one2 = "어느 쪽으로 할까요\n**[답변 필요]** 하나만 선택\n1. (권장) 계속\n2. 보류"
    let one3 = "**[답변 필요]** 하나만 선택\n1. 가\n2. 나\n3. 다"
    let one4 = "**[답변 필요]** 하나만 선택\n1. 가\n2. 나\n3. 다\n4. 라"
    let many2 = "**[답변 필요]** 여러 개 선택 가능\n1. 가\n2. 나"
    let approval = "⚠️ 승인 필요 #3: 방 만들기\n답장: 「승인 3」 또는 「거절 3」 (owner 만)"

    /// `at` 을 주지 않으면 §9 시작 시점 뒤 · §10 시작 시점 전(질문 하나만 열림, 인용 없음).
    func rec(_ seq: Int64, _ device: DeviceID, _ body: String, at: Date? = nil) -> MessageRecord {
        MessageRecord(room: "family-acc", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: .text, body: body,
                      attachment: nil, receivedAt: at ?? AgentChoices.stickySince.addingTimeInterval(TimeInterval(seq)),
                      decryptedBy: .app)
    }

    func reply(_ action: NotificationDecision.Action, _ seq: Int64, _ records: [MessageRecord]) -> NotificationDecision.Reply {
        NotificationDecision.reply(for: action, seq: seq, records: records, roster: roster, myDevice: me,
                                   askerName: { _ in "공명" })
    }

    // MARK: - 카테고리(NSE)

    func testCategoryIsOnlyForApprovalAndSmallSingleChoice() {
        XCTAssertEqual(NotificationDecision.category(for: approval), .approval)
        XCTAssertEqual(NotificationDecision.category(for: one2), .choice2)
        XCTAssertEqual(NotificationDecision.category(for: one3), .choice3)
        XCTAssertNil(NotificationDecision.category(for: one4), "4 items: choose in the app")
        XCTAssertNil(NotificationDecision.category(for: many2), "multiple selection: choose in the app")
        XCTAssertNil(NotificationDecision.category(for: "그냥 보고입니다."))
    }

    func testButtonsCarryNoContent() {
        XCTAssertEqual(NotificationDecision.actions(for: .approval), [.allow, .deny])
        XCTAssertEqual(NotificationDecision.actions(for: .choice2), [.pick1, .pick2, .dismiss])
        XCTAssertEqual(NotificationDecision.actions(for: .choice3), [.pick1, .pick2, .pick3, .dismiss])
        XCTAssertEqual(NotificationDecision.Action.allCases.map(\.rawValue),
                       ["fc.allow", "fc.deny", "fc.pick.1", "fc.pick.2", "fc.pick.3", "fc.dismiss"])
        XCTAssertEqual(NotificationDecision.Category.allCases.map(\.rawValue), ["fc.approval", "fc.choice2", "fc.choice3"])
    }

    // MARK: - 선택 카드와 같은 글

    func testOpenSingleChoiceSendsWhatTheCardSends() throws {
        let records = [rec(1, me, "어떻게 할까"), rec(2, bot, one2)]
        let choices = try XCTUnwrap(AgentChoices.parse(one2))
        XCTAssertEqual(reply(.pick2, 2, records), .text(choices.composeReply([2])))
        XCTAssertEqual(reply(.pick1, 2, records), .text(choices.composeReply([1])))
        XCTAssertEqual(reply(.dismiss, 2, records), .text(choices.composeDismiss()))
        XCTAssertEqual(reply(.pick3, 2, records), .mismatch, "no third item")
        XCTAssertEqual(reply(.allow, 2, records), .mismatch, "an approval button on a choice")
    }

    func testAnsweredDismissedOrMissingQuestionSendsNothing() throws {
        let choices = try XCTUnwrap(AgentChoices.parse(one3))
        let open = [rec(1, me, "어떻게 할까"), rec(2, bot, one3)]
        XCTAssertEqual(reply(.pick1, 2, open + [rec(3, me, choices.composeReply([2]))]), .closed, "answered elsewhere")
        XCTAssertEqual(reply(.pick1, 2, open + [rec(3, me, choices.composeDismiss())]), .closed, "dismissed")
        XCTAssertEqual(reply(.pick1, 9, open), .closed, "not stored")
        XCTAssertEqual(reply(.pick1, 2, [rec(2, me, one3)]), .closed, "my own text is not a question")
    }

    func testSection10QuestionGetsTheNumberedQuote() throws {
        let at = AgentChoices.multiSince
        let records = [rec(1, me, "두 가지 물어봐", at: at.addingTimeInterval(1)),
                       rec(2, bot, one2, at: at.addingTimeInterval(2)),
                       rec(3, bot, one3, at: at.addingTimeInterval(3))]
        let open = AgentChoices.openTurns(records, roster: roster, myDevice: me)
        XCTAssertTrue(open.contains { $0.multi && $0.turn.seq == 2 }, "precondition: a §10 question")
        let choices = try XCTUnwrap(AgentChoices.parse(one2))
        XCTAssertEqual(reply(.pick1, 2, records),
                       .text(AgentChoices.composeQuoted(name: "공명", seq: 2, question: .choice(mode: .one, count: 2),
                                                        body: choices.composeReply([1]))))
        XCTAssertEqual(reply(.dismiss, 2, records),
                       .text(AgentChoices.composeQuoted(name: "공명", seq: 2, question: .choice(mode: .one, count: 2),
                                                        body: AgentChoices.dismissText)))
        // 다른 열린 질문(seq 3)은 그대로 — 이 버튼은 seq 2 만 답한다.
        if case .text(let three) = reply(.pick3, 3, records) {
            XCTAssertTrue(three.contains("#3"), three)
        } else {
            XCTFail("seq 3 is still open")
        }
    }

    // MARK: - 승인 카드와 같은 답

    func testApprovalButtonsMatchTheApprovalCard() {
        let records = [rec(1, me, "방 하나 만들어 줘"), rec(2, bot, approval)]
        XCTAssertEqual(reply(.allow, 2, records), .approval(number: 3, allow: true))
        XCTAssertEqual(reply(.deny, 2, records), .approval(number: 3, allow: false))
        XCTAssertEqual(reply(.pick1, 2, records), .mismatch, "a number button on an approval")
        XCTAssertEqual(reply(.allow, 2, records + [rec(3, me, "승인 3")]), .closed, "already answered")
        XCTAssertEqual(reply(.allow, 2, records + [rec(3, bot, "승인 #3: 허용했습니다.")]), .closed, "already resolved")
        XCTAssertEqual(reply(.allow, 2, records + [rec(3, bot, "다른 답입니다.")]), .closed, "the turn ended")
    }
}
