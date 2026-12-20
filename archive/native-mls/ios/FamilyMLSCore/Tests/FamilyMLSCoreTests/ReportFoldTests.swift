// #1029: 지난 보고서 카드 기본 접힘(`ReportFold`) — 보고서 판정 · 경계(마지막 3개) · 열린 차례 · 새 글 · 과거 글.
import XCTest
@testable import FamilyMLSCore

final class ReportFoldTests: XCTestCase {
    private let roster = AgentRoster(actors: ["sogyo"])
    private let me: DeviceID = "owner-phone"

    private static let report = "## 보고\n\n| 항목 | 값 |\n|---|---|\n| a | 1 |\n\n끝."
    private static let long = (1...14).map { "줄 \($0)" }.joined(separator: "\n")

    private func record(_ seq: Int64, _ device: DeviceID, _ body: String, kind: MessageRecord.Kind = .text) -> MessageRecord {
        MessageRecord(room: "family-acc", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: kind, body: body,
                      attachment: nil, receivedAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(seq)), decryptedBy: .app)
    }

    func testIsReportCardMatchesTheRowBranches() {
        XCTAssertTrue(ReportFold.isReportCard(record(1, "sogyo-bot", Self.report), roster: roster, myDevice: me), "agent report (table)")
        XCTAssertTrue(ReportFold.isReportCard(record(2, "sogyo-bot", Self.long), roster: roster, myDevice: me), "agent report (> 12 lines)")
        XCTAssertFalse(ReportFold.isReportCard(record(3, "sogyo-bot", "짧은 답입니다."), roster: roster, myDevice: me), "short agent answer is a message card")
        XCTAssertFalse(ReportFold.isReportCard(record(4, "owner-phone", Self.report), roster: roster, myDevice: me), "my own text is a bubble")
        XCTAssertFalse(ReportFold.isReportCard(record(5, "mom-phone", Self.report), roster: roster, myDevice: me), "a person's text is a bubble")
        XCTAssertFalse(ReportFold.isReportCard(record(6, "sogyo-bot", Self.report, kind: .system), roster: roster, myDevice: me), "only text rows")
        // 승인 요청 · 처리 결과는 보고서 모양이어도 승인 카드 · 한 줄이다.
        let request = "⚠️ 승인 필요 #3: 방 만들기\n" + Self.long + "\n답장: 「승인 3」 또는 「거절 3」 (owner 만)"
        XCTAssertFalse(ReportFold.isReportCard(record(7, "sogyo-bot", request), roster: roster, myDevice: me))
        XCTAssertFalse(ReportFold.isReportCard(record(8, "sogyo-bot", "승인 #3: 허용했습니다."), roster: roster, myDevice: me))
        // 스킬 줄을 뗀 본문으로 본다 — 스킬 줄 때문에 줄 수가 넘지 않는다.
        let twelve = (1...12).map { "줄 \($0)" }.joined(separator: "\n")
        XCTAssertFalse(ReportFold.isReportCard(record(9, "sogyo-bot", twelve + "\n\n📘 gh-pr-flow"), roster: roster, myDevice: me))
        // 플릿 알림: 노드 알림 머리이거나 보고서 모양.
        XCTAssertTrue(ReportFold.isReportCard(record(10, "fleet-relay", Self.long), roster: roster, myDevice: me), "fleet digest")
        XCTAssertTrue(ReportFold.isReportCard(record(12, "fleet-relay", "[육손] #p3tw6n 🔔 ccc-node [SelfUpdate] · yukson\nself-update 완료"), roster: roster, myDevice: me), "node alert head")
        XCTAssertFalse(ReportFold.isReportCard(record(11, "fleet-relay", "회신 확인"), roster: roster, myDevice: me), "short fleet notice stays a bubble")
    }

    func testFoldBelowKeepsTheLatestThreeReports() {
        let rows = [
            record(10, "sogyo-bot", Self.report), record(11, "mom-phone", "네"), record(12, "sogyo-bot", Self.report),
            record(13, "sogyo-bot", "짧은 답"), record(14, "sogyo-bot", Self.report), record(15, "sogyo-bot", Self.long),
            record(16, "mom-phone", "좋아요"), record(17, "sogyo-bot", Self.report),
        ]
        // 보고서 = 10, 12, 14, 15, 17 → 마지막 3개(14, 15, 17) 펼침, 경계 = 14.
        let below = ReportFold.foldBelow(rows, roster: roster, myDevice: me)
        XCTAssertEqual(below, 14)
        let folded = rows.map(\.seq).filter { ReportFold.foldedByDefault(seq: $0, foldBelow: below, openTurnSeq: nil) }
        XCTAssertEqual(folded.filter { seq in rows.contains { $0.seq == seq && ReportFold.isReportCard($0, roster: roster, myDevice: me) } }, [10, 12])
        // 경계보다 오래된 줄이 보고서가 아니면 접힘은 화면이 쓰지 않는다(접기 바인딩은 보고서 카드에만 쓰인다).
        XCTAssertTrue(ReportFold.foldedByDefault(seq: 11, foldBelow: below, openTurnSeq: nil))
    }

    func testFewerThanThreeReportsFoldNothing() {
        let rows = [record(1, "sogyo-bot", Self.report), record(2, "mom-phone", "네"), record(3, "sogyo-bot", Self.long)]
        XCTAssertNil(ReportFold.foldBelow(rows, roster: roster, myDevice: me))
        XCTAssertFalse(ReportFold.foldedByDefault(seq: 1, foldBelow: nil, openTurnSeq: nil))
        XCTAssertNil(ReportFold.foldBelow([], roster: roster, myDevice: me))
        XCTAssertNil(ReportFold.foldBelow(rows, roster: roster, myDevice: me, keep: 0))
    }

    func testOpenTurnQuestionStaysOpen() {
        XCTAssertTrue(ReportFold.foldedByDefault(seq: 5, foldBelow: 20, openTurnSeq: nil))
        XCTAssertFalse(ReportFold.foldedByDefault(seq: 5, foldBelow: 20, openTurnSeq: 5), "the open question is read and answered — never folded")
        XCTAssertTrue(ReportFold.foldedByDefault(seq: 6, foldBelow: 20, openTurnSeq: 5))
    }

    /// 경계는 진입 때 고정 — 그 뒤 온 보고서(seq 가 더 큼)는 펼친 채, 위로 더 읽은 과거 글(seq 가 더 작음)은 접힌 채.
    func testFixedBoundaryLeavesNewReportsOpenAndOlderPagesFolded() {
        let below: Int64 = 100
        XCTAssertFalse(ReportFold.foldedByDefault(seq: 100, foldBelow: below, openTurnSeq: nil), "the boundary report itself is one of the three")
        XCTAssertFalse(ReportFold.foldedByDefault(seq: 250, foldBelow: below, openTurnSeq: nil), "a report that arrives after entry stays open")
        XCTAssertTrue(ReportFold.foldedByDefault(seq: 3, foldBelow: below, openTurnSeq: nil), "an older page loaded later is folded")
        XCTAssertFalse(ReportFold.foldedByDefault(seq: -1, foldBelow: below, openTurnSeq: nil), "sending rows (negative seq) are never folded")
    }

    /// 경계가 없던 방(보고서 2개)에서 과거 글을 더 읽으면 그때 정하고, 이미 보이던 두 카드는 펼친 채다.
    func testBoundaryDecidedAfterOlderPageOnlyFoldsTheNewRows() {
        let visible = [record(50, "sogyo-bot", Self.report), record(60, "sogyo-bot", Self.long)]
        XCTAssertNil(ReportFold.foldBelow(visible, roster: roster, myDevice: me))
        let older = [record(10, "sogyo-bot", Self.report), record(20, "sogyo-bot", Self.report), record(30, "sogyo-bot", Self.long)]
        let below = ReportFold.foldBelow(older + visible, roster: roster, myDevice: me)
        XCTAssertEqual(below, 30)
        for seq: Int64 in [50, 60] { XCTAssertFalse(ReportFold.foldedByDefault(seq: seq, foldBelow: below, openTurnSeq: nil)) }
        XCTAssertEqual([10, 20, 30].filter { ReportFold.foldedByDefault(seq: $0, foldBelow: below, openTurnSeq: nil) }, [10, 20])
    }

    func testSendingRowsAreNotCounted() {
        let rows = [record(-2, "sogyo-bot", Self.report), record(1, "sogyo-bot", Self.report), record(2, "sogyo-bot", Self.report)]
        XCTAssertNil(ReportFold.foldBelow(rows, roster: roster, myDevice: me), "negative seq rows are not reports of the room yet")
    }

    // MARK: - 접는 방(오너 2026-12-21, 공유 벡터 `report.fold_rooms` — 목록 자체는 AgentMarkdownReportTests 가 벡터와 맞춘다)

    /// 접는 방은 가장 새 보고서도 접은 채로 연다 — 경계 위(마지막 3개 · 들어온 뒤 온 글)도, 경계가 없어도(보고서 3개 미만).
    func testFoldedRoomFoldsEveryReport() {
        let room = "community-news"
        XCTAssertTrue(ReportFold.foldedRooms.contains(room))
        XCTAssertTrue(ReportFold.foldedByDefault(seq: 250, foldBelow: 100, openTurnSeq: nil, room: room), "a report newer than the boundary")
        XCTAssertTrue(ReportFold.foldedByDefault(seq: 100, foldBelow: 100, openTurnSeq: nil, room: room), "the boundary report itself")
        XCTAssertTrue(ReportFold.foldedByDefault(seq: 1, foldBelow: nil, openTurnSeq: nil, room: room), "no boundary yet (fewer than three reports)")
        XCTAssertTrue(ReportFold.foldedByDefault(seq: 3, foldBelow: 100, openTurnSeq: nil, room: room), "an older report stays folded")
        XCTAssertFalse(ReportFold.foldedByDefault(seq: -1, foldBelow: nil, openTurnSeq: nil, room: room), "sending rows (negative seq) are never folded")
    }

    func testFoldedRoomKeepsTheOpenTurnOpen() {
        let room = "community-news"
        XCTAssertFalse(ReportFold.foldedByDefault(seq: 250, foldBelow: 100, openTurnSeq: 250, room: room), "the open question is read and answered — never folded")
        XCTAssertFalse(ReportFold.foldedByDefault(seq: 5, foldBelow: nil, openTurnSeq: 5, room: room))
        XCTAssertTrue(ReportFold.foldedByDefault(seq: 6, foldBelow: nil, openTurnSeq: 5, room: room))
    }

    /// 다른 방 · 방 없음(nil)은 마지막 3개 규칙 그대로.
    func testOtherRoomsKeepTheLatestThreeRule() {
        for room: String? in [nil, "family-acc", "community-news-archive"] {
            let label = room ?? "nil"
            XCTAssertFalse(ReportFold.foldedByDefault(seq: 250, foldBelow: 100, openTurnSeq: nil, room: room), "[\(label)] a new report stays open")
            XCTAssertFalse(ReportFold.foldedByDefault(seq: 100, foldBelow: 100, openTurnSeq: nil, room: room), "[\(label)] boundary report is open")
            XCTAssertTrue(ReportFold.foldedByDefault(seq: 3, foldBelow: 100, openTurnSeq: nil, room: room), "[\(label)] older report is folded")
            XCTAssertFalse(ReportFold.foldedByDefault(seq: 1, foldBelow: nil, openTurnSeq: nil, room: room), "[\(label)] no boundary → nothing folded")
            XCTAssertFalse(ReportFold.foldedByDefault(seq: 5, foldBelow: 20, openTurnSeq: 5, room: room), "[\(label)] open turn stays open")
        }
    }
}
