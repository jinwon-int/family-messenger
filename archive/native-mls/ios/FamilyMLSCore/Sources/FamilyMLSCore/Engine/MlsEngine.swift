// 계약 1 — MLS 엔진 경계 (CONTRACTS.md §1).
// ios-ffi `MlsDevice`(uniffi)를 그대로 비추는 프로토콜. 앱 타깃이 xcframework 로 구현하고,
// Core 의 모든 로직·테스트는 이 프로토콜(가짜 엔진)만 본다. 메서드 이름은 durable-worker `allowed`
// (web/durable-worker.js)·봇·ios-ffi `METHODS` 와 글자 그대로 같다.
import Foundation

public typealias RoomID = String
public typealias DeviceID = String

public enum EngineError: Error, Equatable {
    /// 파사드가 거부(사유 = 파사드 고정 문자열). 호출자는 기기 객체가 연산 전 스냅샷으로 복원됐다고 가정해도 된다(ios-ffi 계약).
    case rejected(String)
    /// 호스트 전제 위반(알 수 없는 메서드 등).
    case invalid(String)
}

/// `dispatch` 메서드. rawValue 가 와이어 이름이다.
public enum EngineMethod: String, CaseIterable {
    case keyPackage = "key_package"
    case deleteKeyPackage = "delete_key_package"
    case create
    case invite
    case inviteWithCommit = "invite_with_commit"
    case join
    case encrypt
    case decrypt
    case remove
    case removePending = "remove_pending"
    case commit
    case mergePending = "merge_pending"
    case clearPending = "clear_pending"
    case stageCommit = "stage_commit"
    case mergeStaged = "merge_staged"
    case discardStaged = "discard_staged"
    // L2 가 파사드 `Session` 공개 API 로 추가하는 것(CONTRACTS.md §2). 추가 전에는 엔진이 `.invalid` 를 던진다.
    case members
    case membersAfterPending = "members_after_pending"
    case policyFingerprint = "policy_fingerprint"
    case signApproval = "sign_approval"
    /// E5 registrar 역할 서명(#574, ios-ffi `METHODS` · 파사드 `policy_wire("sign_roles")`): 입력 `{device_id, actor, roles, base_revision}` JSON,
    /// 출력은 `sign_approval` 과 같은 프레임(u32le n ‖ canonical ‖ 64바이트 서명) — `SelfService.signatureHex`.
    case signRoles = "sign_roles"
}

public protocol MlsEngine: AnyObject {
    var identity: DeviceID { get }
    func dispatch(_ method: EngineMethod, _ input: Data) throws -> Data
    /// 전체 상태 스냅샷(봉인 전 평문 바이트). 저장은 `MlsStateStore` 가 한다.
    func exportState() throws -> Data
    func publicKey() throws -> Data
    /// sha256(publicKey) lowercase hex — DEVICES-V4 의 지문.
    func fingerprint() throws -> String
    func hasPending() throws -> Bool
    /// 이 기기 MLS 그룹의 epoch(ios-ffi `MlsDevice.epoch` = 파사드 `Device::epoch`). 그룹이 없으면(참여 전·퇴역) nil.
    /// 릴레이와 어긋남 판정(#813 S1·#942 S4, `RoomSyncEngine`)의 재료 — host-core 가 `MlsGroup::epoch` 로 읽는 것과 같은 값이다(#1006).
    func epoch() throws -> UInt64?
}

public protocol MlsEngineFactory {
    func create(identity: DeviceID) throws -> MlsEngine
    func importState(identity: DeviceID, bytes: Data) throws -> MlsEngine
}
