// 새 기기 셀프서비스 화면 문구(Strings+Devices) — 승인 실패를 사람이 읽을 문구로. iOS 전용: Linux 스모크(scripts/linux-smoke.sh)는
// Strings+Devices 를 복사하지 않으므로 이 파일도 그 목록에 넣지 않는다.
import XCTest
import FamilyMLSCore
@testable import FamilyChat

@MainActor
final class DeviceStringsTests: XCTestCase {
    /// #1054: 정책 크기 한도는 한도 이름마다 다른 문장(웹 `strings.candidates.limit` · Android `Strings.candidateLimit` 과 같은 문장), 모두 운영자 안내.
    func testCandidateLimitWordingPerLimit() {
        XCTAssertEqual(Strings.candidateLimit("active_devices", max: 48),
                       "가족 전체 기기 수가 한도(최대 48대)에 닿아 승인하지 못했습니다. 쓰지 않는 기기를 정리해 달라고 운영자에게 요청하세요.")
        XCTAssertEqual(Strings.candidateLimit("active_per_actor", max: 6),
                       "한 사람이 쓸 수 있는 기기 수(최대 6대)가 다 차서 승인하지 못했습니다. 쓰지 않는 기기를 폐기해 달라고 운영자에게 요청하세요.")
        XCTAssertEqual(Strings.candidateLimit("device_records", max: 96),
                       "기기 기록 수가 한도(최대 96건)에 닿아 승인하지 못했습니다. 운영자에게 알려 주세요.")
        XCTAssertEqual(Strings.candidateLimit("policy_bytes", max: 65536),
                       "릴레이의 기기 한도(policy_bytes, 최대 65536)에 닿아 승인하지 못했습니다. 운영자에게 알려 주세요.")
    }

    /// 한도가 실린 거부는 한도 문구, 한도 없는 거부는 종전 문구 그대로.
    func testSelfServiceFailurePicksTheLimitWording() {
        let limited = DevicePolicyRefusal(code: "bad_candidate", status: 400, detail: "too many active devices: 49 > 48",
                                          limit: "active_devices", current: 49, max: 48)
        XCTAssertEqual(Strings.selfServiceFailure(limited), Strings.candidateLimit("active_devices", max: 48))
        let rejected = DevicePolicyRefusal(code: "approval_rejected", status: 403, detail: "approver is not a registrar")
        XCTAssertEqual(Strings.selfServiceFailure(rejected), "릴레이가 거부했습니다: approver is not a registrar")
        XCTAssertEqual(Strings.selfServiceFailure(RelayError.refused(code: "bad_candidate", status: 400)), "릴레이가 거부했습니다(bad_candidate).")
    }
}
