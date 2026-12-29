import XCTest
@testable import FamilyMLSCore

/// alert-refs-v1: 공유 벡터(웹·안드로이드와 같은 답) + 이동 대상.
final class AlertRefsTests: XCTestCase {
    /// 공유 벡터의 한 묶음(`parse` · `nodeAlert` · `shareText`).
    private func fixture(_ key: String = "parse") throws -> [[String: Any]] {
        let relative = "archive/native-mls/tests/fixtures/alert-refs-vectors.json"
        var dir = URL(fileURLWithPath: #filePath)
        for _ in 0..<10 {
            dir.deleteLastPathComponent()
            let candidate = dir.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: candidate.path) {
                let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: candidate)) as? [String: Any])
                return try XCTUnwrap(root[key] as? [[String: Any]], key)
            }
        }
        XCTFail("alert-refs-vectors.json not found")
        return []
    }

    func testParseVectors() throws {
        let vectors = try fixture()
        XCTAssertGreaterThanOrEqual(vectors.count, 10)
        for raw in vectors {
            let name = raw["name"] as? String ?? "?"
            let text = try XCTUnwrap(raw["text"] as? String)
            let got = AlertRefs.parse(text)
            XCTAssertEqual(got.selfID, raw["self"] as? String, name)
            XCTAssertEqual(got.refs.map(\.id), try XCTUnwrap(raw["refs"] as? [String]), name)
            let scalars = Array(text.unicodeScalars)
            for ref in got.refs {
                var view = String.UnicodeScalarView()
                view.append(contentsOf: scalars[ref.start..<ref.end])
                XCTAssertEqual(String(view), "#\(ref.id)", name)
            }
        }
    }

    // ---- 플릿 알림 보고서 카드(ALERT-REFS-V1 §3, 오너 2026-12-07): 노드 알림 판정 · 공유 글 ----

    func testNodeAlertVectors() throws {
        let vectors = try fixture("nodeAlert")
        XCTAssertGreaterThanOrEqual(vectors.count, 10)
        for raw in vectors {
            let name = raw["name"] as? String ?? "?"
            let text = try XCTUnwrap(raw["text"] as? String, name)
            XCTAssertEqual(AlertRefs.isNodeAlert(text), try XCTUnwrap(raw["expected"] as? Bool, name), name)
        }
    }

    func testShareTextVectors() throws {
        let vectors = try fixture("shareText")
        XCTAssertGreaterThanOrEqual(vectors.count, 8)
        for raw in vectors {
            let name = raw["name"] as? String ?? "?"
            let text = try XCTUnwrap(raw["text"] as? String, name)
            XCTAssertEqual(AlertRefs.shareText(text), try XCTUnwrap(raw["expected"] as? String, name), name)
        }
    }

    // ---- 카드(AGENT-CHOICES-V1 §11, #1269): 카드의 알림 번호 · 회신 글 · 알림을 닫는 글 ----

    private func answer(_ raw: Any?) throws -> AlertRefs.Answer {
        let raw = try XCTUnwrap(raw as? [String: Any])
        return AlertRefs.Answer(id: try XCTUnwrap(raw["id"] as? String), number: (raw["number"] as? NSNumber)?.intValue)
    }

    func testCardVectors() throws {
        let ids = try fixture("cardId"), replies = try fixture("reply"), closes = try fixture("closes")
        XCTAssertGreaterThanOrEqual(ids.count, 7)
        for raw in ids {
            XCTAssertEqual(AlertRefs.cardID(try XCTUnwrap(raw["text"] as? String)), raw["expected"] as? String, raw["name"] as? String ?? "?")
        }
        XCTAssertGreaterThanOrEqual(replies.count, 15)
        for raw in replies {
            let text = try XCTUnwrap(raw["text"] as? String)
            XCTAssertEqual(AlertRefs.reply(text), raw["expected"] is NSNull ? nil : try answer(raw["expected"]), text)
        }
        XCTAssertGreaterThanOrEqual(closes.count, 9)
        for raw in closes {
            let want = try XCTUnwrap(raw["expected"] as? [Any]).map { try answer($0) }
            XCTAssertEqual(AlertRefs.closes(try XCTUnwrap(raw["text"] as? String)), want, raw["name"] as? String ?? "?")
        }
    }

    /// 공유 벡터의 노드 알림: 판정과 공유 글이 서로 맞는다(웹 alert-refs.test.mjs 와 같은 확인).
    func testShareTextKeepsTheNodeAlertHead() throws {
        let original = try XCTUnwrap(try fixture().first { $0["name"] as? String == "original alert with sender label" })
        let text = try XCTUnwrap(original["text"] as? String)
        XCTAssertTrue(AlertRefs.isNodeAlert(text))
        XCTAssertEqual(AlertRefs.shareText(text), "[서서] #7pdo6k 🧪 테스트 알림(오너 요청) — 한데 ok/hold 카드 확인용입니다.")
        XCTAssertEqual(AlertRefs.parse(AlertRefs.shareText(text)).selfID, original["self"] as? String)
    }

    /// 웹 `REPLY_BLOCK` 의 끝(`[ \t\n]*$`)과 `trim()` 을 그대로: 블록 뒤는 스페이스·탭·줄바꿈만, 「남는 글」은 JS 공백을 뺀 것.
    func testShareTextEndAndBlankRulesMatchTheWeb() {
        let block = "\n\n[답변 필요] 하나만 선택\n1. ok 7pdo6k\n2. hold 7pdo6k"
        XCTAssertEqual(AlertRefs.shareText("[서서] #7pdo6k 글\(block) \t\n\n"), "[서서] #7pdo6k 글")
        // 블록 뒤 `\r` 은 떼는 글자가 아니다(ICU `$` 라면 여기서 맞아 버린다).
        XCTAssertEqual(AlertRefs.shareText("[서서] #7pdo6k 글\(block)\r"), "[서서] #7pdo6k 글\(block)\r")
        XCTAssertEqual(AlertRefs.shareText("[서서] #7pdo6k 글\(block)\r\n"), "[서서] #7pdo6k 글\(block)\r\n")
        // 블록 앞 `\r` 은 남는다(웹과 같다) — `\r\n` 한 글자 가운데서 잘라도 된다.
        XCTAssertEqual(AlertRefs.shareText("[서서] #7pdo6k 글\r\(block)"), "[서서] #7pdo6k 글\r")
        // 블록을 떼면 공백만 남는 글은 그대로 — JS trim 은 U+FEFF 를 떼고 U+0085 는 떼지 않는다.
        XCTAssertEqual(AlertRefs.shareText(" \t\u{FEFF}\(block)"), " \t\u{FEFF}\(block)")
        XCTAssertEqual(AlertRefs.shareText("\u{85}\(block)"), "\u{85}")
        XCTAssertEqual(AlertRefs.shareText(""), "")
    }

    func testURLRoundTrip() throws {
        let url = try XCTUnwrap(AlertRefs.url(for: "6c9kzj"))
        XCTAssertEqual(url.absoluteString, "hande-alert://6c9kzj")
        XCTAssertEqual(AlertRefs.id(from: url), "6c9kzj")
        XCTAssertNil(AlertRefs.id(from: try XCTUnwrap(URL(string: "https://6c9kzj"))))
        XCTAssertNil(AlertRefs.id(from: try XCTUnwrap(URL(string: "hande-alert://6c9kz"))))
    }

    private func rec(_ seq: Int64, _ device: DeviceID, _ body: String) -> MessageRecord {
        MessageRecord(room: "fleet-alerts", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: .text, body: body,
                      attachment: nil, receivedAt: Date(timeIntervalSince1970: 0), decryptedBy: .app)
    }

    func testTargetIsTheLatestFleetAlertWithThatSelfID() {
        let records = [
            rec(1, "fleet-bot", "[서서] #6c9kzj 첫 알림"),
            rec(2, "owner-iphone-1", "#6c9kzj 사람이 쓴 글"),
            rec(3, "card-bot", "#6c9kzj 카드 봇"),
            rec(4, "fleet-bot", "#69pgri ⏰ 재통지 1/3 #6c9kzj"),
        ]
        XCTAssertEqual(AlertRefs.target(id: "6c9kzj", in: records, from: 4), 1)
        XCTAssertEqual(AlertRefs.target(id: "69pgri", in: records, from: 9), 4)
        XCTAssertNil(AlertRefs.target(id: "69pgri", in: records, from: 4))
        XCTAssertNil(AlertRefs.target(id: "zzzzzz", in: records))
        XCTAssertEqual(AlertRefs.target(id: "6c9kzj", in: records + [rec(5, "fleet-bot", "#6c9kzj 나중 글")], from: 4), 5)
    }
}
