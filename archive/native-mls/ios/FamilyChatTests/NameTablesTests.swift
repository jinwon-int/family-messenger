import XCTest
@testable import FamilyChat

/// 고정 이름표 대조(#1047 B-6): 에이전트 · 사람 · 방 · 알림 봇의 이름이 공유 자료 `agent-actors-vectors.json` 의 `names` 와 통째로 같은가 —
/// 웹 names.test.mjs · 안드로이드 AgentActorsTest 도 같은 자료를 본다. 여기서 실패하면: 이름을 바꾼 것이면 그 자료와 세 앱의 표를 함께 고친다.
/// 자료는 저장소 경로(`#filePath` 기준)에서 읽는다 — Linux 스모크 복사 목록에는 넣지 않는다(복사하면 상대 경로가 깨진다).
final class NameTablesTests: XCTestCase {
    func testTablesMatchTheSharedNames() throws {
        var nativeMLS = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { nativeMLS.deleteLastPathComponent() }   // archive/native-mls/
        let data = try Data(contentsOf: nativeMLS.appendingPathComponent("tests/fixtures/agent-actors-vectors.json"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let names = try XCTUnwrap(root["names"] as? [String: Any])
        for (key, table) in [("agents", Strings.agentNames), ("people", Strings.peopleNames), ("rooms", Strings.roomNames), ("services", Strings.serviceNames)] {
            let shared = try XCTUnwrap(names[key] as? [String: String], key)
            XCTAssertEqual(table.keys.sorted(), shared.keys.sorted(), key)
            // 글자 코드로 견준다 — Swift 의 == 는 풀어 쓴 한글(NFD)도 같은 글자로 보지만 웹 · 안드로이드 · 봇은 다르게 본다.
            for (id, name) in shared { XCTAssertEqual(table[id].map { Array($0.unicodeScalars) }, Array(name.unicodeScalars), "\(key).\(id)") }
        }
        let alerts = try XCTUnwrap(root["alert_rooms"] as? [String])
        XCTAssertEqual(Strings.alertRooms, Set(alerts), "알림만 오는 방(#1244)")
    }
}
