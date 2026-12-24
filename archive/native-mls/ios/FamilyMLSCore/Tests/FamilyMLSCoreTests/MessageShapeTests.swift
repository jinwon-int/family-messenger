import XCTest
@testable import FamilyMLSCore

/// 글 하나를 말풍선 · 보고서 카드 · 질문 카드 가운데 무엇으로 그리는가(「A 둘레」 #1174) — 웹 `ui.js` bubble 과 같은 판정.
final class MessageShapeTests: XCTestCase {
    private static let report = "## 보고\n\n| 항목 | 값 |\n|---|---|\n| a | 1 |"
    private static let choices = "**[답변 필요]** 하나만 선택\n1. (권장) 둥근 로고\n2. 네모난 로고"

    private func record(_ body: String, from device: DeviceID = "haram-1a", kind: MessageRecord.Kind = .text) -> MessageRecord {
        MessageRecord(room: "r", seq: 7, senderDevice: device, clientId: "c", kind: kind, body: body,
                      attachment: nil, receivedAt: Date(timeIntervalSince1970: 1_800_000_000), decryptedBy: .app)
    }

    private func card(_ body: String, _ state: AgentChoices.State) throws -> AgentChoices.Card {
        AgentChoices.Card(choices: try XCTUnwrap(AgentChoices.parse(body)), state: state)
    }

    func testPlainTexts() {
        let short = MessageShape(record("네, 켰습니다.\n\n📘 gh-pr-flow"), fromAgent: true)
        XCTAssertEqual(short.text, "네, 켰습니다.")
        XCTAssertEqual(short.skills, ["gh-pr-flow"])
        XCTAssertNil(short.report)
        XCTAssertFalse(short.isAsking)
        XCTAssertEqual(MessageShape(record(Self.report), fromAgent: true).report, .agent)
        XCTAssertNil(MessageShape(record(Self.report, from: "mom-iphone-2"), fromAgent: false).report, "사람의 글은 길어도 말풍선이다")
        XCTAssertNil(MessageShape(record(Self.report, kind: .system), fromAgent: true).report)
    }

    /// 열린 질문은 글까지 카드 한 장, 답한 질문은 머리줄만 뺀 말풍선, 닫힌 질문은 원문 그대로.
    func testChoices() throws {
        let body = "로고를 골라 주세요.\n\n" + Self.choices
        let open = MessageShape(record(body), fromAgent: true, card: try card(body, .open))
        XCTAssertTrue(open.isAsking)
        XCTAssertNil(open.text, "글이 모두 카드 안에 있다")
        XCTAssertEqual(open.layout?.question, "로고를 골라 주세요.")
        for state: AgentChoices.State in [.answered([1]), .dismissed] {
            let done = MessageShape(record(body), fromAgent: true, card: try card(body, state))
            XCTAssertFalse(done.isAsking)
            XCTAssertEqual(done.text, "로고를 골라 주세요.\n\n1. (권장) 둥근 로고\n2. 네모난 로고")
        }
        let closed = MessageShape(record(body), fromAgent: true, card: try card(body, .closed))
        XCTAssertNil(closed.turn)
        XCTAssertEqual(closed.text, body)
    }

    /// 보고서에 든 질문: 나머지 글은 보고서 카드에, 질문은 그 아래 카드에. 질문과 선택지만으로는 보고서가 되지 않는다.
    func testReportWithAQuestion() throws {
        let body = Self.report + "\n\n로고를 골라 주세요.\n\n" + Self.choices + "\n\n내일 바꿉니다."
        let open = MessageShape(record(body), fromAgent: true, card: try card(body, .open))
        XCTAssertEqual(open.report, .agent)
        XCTAssertEqual(open.text, Self.report + "\n\n내일 바꿉니다.")
        let done = MessageShape(record(body), fromAgent: true, card: try card(body, .answered([2])))
        XCTAssertEqual(done.report, .agent)
        XCTAssertEqual(done.text, Self.report + "\n\n로고를 골라 주세요.\n\n1. (권장) 둥근 로고\n2. 네모난 로고\n\n내일 바꿉니다.")

        let many = "로고를 골라 주세요.\n\n**[답변 필요]** 여러 개 선택 가능\n" + (1...9).map { "\($0). 로고 \($0)\n   설명 \($0)" }.joined(separator: "\n")
        XCTAssertTrue(AgentMarkdown.isReport(many), "줄 수만 보면 보고서다")
        XCTAssertNil(MessageShape(record(many), fromAgent: true, card: try card(many, .open)).report)
    }

    /// 플릿 알림은 알림 글도 카드에 들어간다 — 그 글에서 머리줄과 선택지만 뺀다.
    func testAlertWithAQuestion() throws {
        let body = "[거실 서버] #k3m9x2 저장 공간 85%\n일주일 안에 가득 찹니다.\n\n**[답변 필요]** 하나만 선택\n1. ok k3m9x2\n2. hold k3m9x2"
        let open = MessageShape(record(body, from: "fleet-relay"), fromAgent: false, card: try card(body, .open))
        XCTAssertEqual(open.report, .alert)
        XCTAssertEqual(open.text, "[거실 서버] #k3m9x2 저장 공간 85%\n일주일 안에 가득 찹니다.")
        // 다른 알림 봇의 질문은 보고서가 아니라서 글이 모두 카드 안에 있다.
        let other = MessageShape(record(body, from: "market-relay"), fromAgent: false, card: try card(body, .open))
        XCTAssertNil(other.report)
        XCTAssertNil(other.text)
    }

    /// 보고서 카드는 접힌 채로 온다(오너 2026-12-24). 질문이 든 보고서도 접힌다 — 질문은 아래 카드에 남는다. 알림의 질문만 답할 때까지 펼쳐 둔다.
    func testReportsStartFolded() throws {
        XCTAssertTrue(MessageShape(record(Self.report), fromAgent: true).startsFolded)
        XCTAssertFalse(MessageShape(record("네, 켰습니다."), fromAgent: true).startsFolded, "보고서가 아니면 접을 것이 없다")
        let asking = Self.report + "\n\n로고를 골라 주세요.\n\n" + Self.choices
        XCTAssertTrue(MessageShape(record(asking), fromAgent: true, card: try card(asking, .open)).startsFolded)
        XCTAssertTrue(MessageShape(record(Self.report), fromAgent: true, ask: "예약 번호를 알려 주세요.").startsFolded)
        XCTAssertTrue(MessageShape(record("[거실 서버] #a1b2c3 디스크 92%", from: "fleet-relay"), fromAgent: false).startsFolded)
        let alert = "[거실 서버] #a1b2c3 디스크 92%\n\n" + Self.choices
        let open = MessageShape(record(alert, from: "fleet-relay"), fromAgent: false, card: try card(alert, .open))
        XCTAssertTrue(open.alertAsks)
        XCTAssertFalse(open.startsFolded)
        XCTAssertTrue(MessageShape(record(alert, from: "fleet-relay"), fromAgent: false, card: try card(alert, .answered([1]))).startsFolded)
    }

    /// 보고서 카드로 그리는 글의 경계: 12줄 초과, 스킬 줄은 세지 않음, 플릿 알림은 노드 알림 머리이거나 긴 글.
    func testReportCards() {
        func lines(_ count: Int) -> String { (1...count).map { "줄 \($0)" }.joined(separator: "\n") }
        XCTAssertEqual(MessageShape(record(lines(13)), fromAgent: true).report, .agent)
        XCTAssertNil(MessageShape(record(lines(12) + "\n\n📘 gh-pr-flow"), fromAgent: true).report)
        XCTAssertEqual(MessageShape(record(lines(13), from: "fleet-relay"), fromAgent: false).report, .alert)
        XCTAssertEqual(MessageShape(record("[거실 서버] #p3tw6n 🔔 ccc-node\nself-update 완료", from: "fleet-relay"), fromAgent: false).report, .alert)
        XCTAssertNil(MessageShape(record("회신 확인", from: "fleet-relay"), fromAgent: false).report)
    }

    func testDirectAnswer() {
        let body = "예약을 마무리하려면 하나가 더 필요합니다.\n**[직접 답변]** 예약 번호를 알려 주세요."
        let open = MessageShape(record(body), fromAgent: true, ask: "예약 번호를 알려 주세요.")
        XCTAssertTrue(open.isAsking)
        XCTAssertNil(open.text)
        XCTAssertEqual(MessageShape(record(body), fromAgent: true).text, body)
        // 보고서면 글은 보고서 카드에 그대로 있고, 알림 봇의 글은 말풍선에 남는다.
        let long = Self.report + "\n\n" + body
        XCTAssertEqual(MessageShape(record(long), fromAgent: true, ask: "예약 번호를 알려 주세요.").text, long)
        XCTAssertEqual(MessageShape(record(body, from: "market-relay"), fromAgent: false, ask: "예약 번호를 알려 주세요.").text, body)
    }

    func testApproval() {
        let body = "⚠️ 승인 필요 #12: 사진 정리\n대상: 가족 사진첩\n" + (1...14).map { "줄 \($0)" }.joined(separator: "\n") + "\n답장: 「승인 12」 또는 「거절 12」 (owner 만)"
        let open = MessageShape(record(body), fromAgent: true, approval: .open)
        XCTAssertTrue(open.isAsking)
        XCTAssertNil(open.report)
        XCTAssertNil(open.text)
        for state: AgentApproval.State in [.answered(allowed: true), .allowed, .denied, .closed] {
            XCTAssertFalse(MessageShape(record(body), fromAgent: true, approval: state).isAsking)
        }
        guard case .approval(let request, .closed)? = MessageShape(record(body), fromAgent: true).turn else { return XCTFail("상태를 모르면 닫힌 요청이다") }
        XCTAssertEqual(request.number, 12)
        XCTAssertEqual(MessageShape(record(body, from: "mom-iphone-2"), fromAgent: false).text, body, "사람이 옮겨 적은 글은 요청이 아니다")
        XCTAssertEqual(MessageShape(record("승인 #12: 허용했습니다."), fromAgent: true).text, "승인 #12: 허용했습니다.")
    }

    // MARK: 「승인 11」이 답한 요청

    func testApprovalAnswers() {
        let roster = AgentRoster(actors: ["haram"])
        func row(_ seq: Int64, _ device: DeviceID, _ body: String) -> MessageRecord {
            MessageRecord(room: "r", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: .text, body: body,
                          attachment: nil, receivedAt: Date(timeIntervalSince1970: 1_800_000_000), decryptedBy: .app)
        }
        let rows = [
            row(1, "owner-pc-9", "승인 11"),   // 앞에 요청이 없다
            row(2, "haram-1a", "⚠️ 승인 필요 #11: 기기 초대\n답장: 「승인 11」 또는 「거절 11」 (owner 만)"),
            row(3, "owner-pc-9", "승인 11"),
            row(4, "haram-1a", "승인 #11: 허용했습니다."),
            row(5, "haram-1a", "⚠️ 승인 필요 #11: 사진 정리\n답장: 「승인 11」 또는 「거절 11」 (owner 만)"),
            row(-1, "owner-iphone-1", "거절 #11"),   // 보내는 중인 글
            row(6, "owner-pc-9", "승인 12"),
        ]
        let answers = AgentApproval.answers(rows, roster: roster)
        XCTAssertEqual(answers.mapValues(\.seq), [3: 2, -1: 5])
        XCTAssertEqual(answers[3]?.request.summary, "기기 초대")
        XCTAssertEqual(answers[3]?.allowed, true)
        XCTAssertEqual(answers[-1]?.request.summary, "사진 정리")
        XCTAssertEqual(answers[-1]?.allowed, false)
    }
}
