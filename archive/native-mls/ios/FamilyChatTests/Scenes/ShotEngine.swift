// 장면 촬영용 가짜 엔진(SceneShotsTests). 방 상태 바이트의 첫 줄에 적힌 명단을 `.members` 로 돌려준다 — 방마다 사람이 다른 화면
// (자리 표시 · 멤버 창 · 부를 에이전트)을 그리기 위해서다. 암호화는 하지 않는다. 첫 줄이 명단이 아니면 `FakeEngine` 처럼 아직 참여하지
// 않은 기기로 움직인다(초대 화면이 여기에 기댄다).
import Foundation
import FamilyMLSCore
@testable import FamilyChat

final class ShotEngine: MlsEngine {
    /// 지문 화면에 그럴듯한 값이 보이게 정해 둔 지문. 웹 `tools/scenes.js` 의 `FINGERPRINT` 와 같다.
    static let shownFingerprint = "3f9a0c7e5b2d41a8c6e09f7d1b3a5c2e84d6f0a1927b3c5d6e8f0a2b4c6d8e1f"
    private static let rosterMark = "roster:"

    /// 이 방에 `members` 가 있는 상태 바이트.
    static func state(members: [DeviceID]) -> Data { Data("\(rosterMark)\(members.joined(separator: ","))\n".utf8) }

    let identity: DeviceID
    private var state: Data

    init(identity: DeviceID, state: Data = Data("s0".utf8)) {
        self.identity = identity
        self.state = state
    }

    private var members: [DeviceID] {
        let head = state.prefix { $0 != UInt8(ascii: "\n") }
        guard head.count < state.count else { return [] }
        let line = String(decoding: head, as: UTF8.self)
        guard line.hasPrefix(Self.rosterMark) else { return [] }
        return line.dropFirst(Self.rosterMark.count).split(separator: ",").map(String.init)
    }

    func dispatch(_ method: EngineMethod, _ input: Data) throws -> Data {
        if method == .members, !members.isEmpty { return Self.rosterFrame(members) }
        if method == .policyFingerprint { return Data(Self.shownFingerprint.utf8) }
        if let policy = FakePolicyWire.respond(method, input) { return policy }
        state.append(1)
        return Data("ct:".utf8) + input
    }

    /// 프레임 = u32le count ‖ (u32le idLen ‖ id ‖ 32B key)*  (`CommitPolicy.parseRosterFrame`)
    private static func rosterFrame(_ members: [DeviceID]) -> Data {
        var frame = Data()
        func u32(_ value: Int) {
            var le = UInt32(value).littleEndian
            frame.append(Data(bytes: &le, count: 4))
        }
        u32(members.count)
        for id in members {
            u32(id.utf8.count)
            frame.append(Data(id.utf8))
            frame.append(Data(repeating: 0xab, count: 32))
        }
        return frame
    }

    func exportState() throws -> Data { state }
    func publicKey() throws -> Data { Data(repeating: 0xab, count: 32) }
    func fingerprint() throws -> String { Self.shownFingerprint }
    func hasPending() throws -> Bool { false }
    func epoch() throws -> UInt64? { nil }   // 어긋남 판정(#813)에 관여하지 않는다
}

struct ShotEngineFactory: MlsEngineFactory {
    func create(identity: DeviceID) throws -> MlsEngine { ShotEngine(identity: identity) }
    func importState(identity: DeviceID, bytes: Data) throws -> MlsEngine { ShotEngine(identity: identity, state: bytes) }
}
