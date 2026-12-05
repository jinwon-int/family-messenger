// 리디자인 4차 1a(#954 조각 ⑤⑥) — status-v1 한 줄 나누기와 타임라인 맨 아래 활동 줄(웹 `status-v1.js` activityOf · activityLineOf,
// `ui.js` activityRows, `strings.js` typingPeople 과 같은 판정). 순수 로직(Linux `swift test`).
//   · StatusActivity.of: `⏳ Working — 10s | Bash: ls` → 작업 중 + `Bash: ls`, `⏳ Waiting for results · PR #963 CI` → 대기 중 + `PR #963 CI`.
//   · StatusActivity.line: 도구 줄 없는 Working(경과 시간뿐)·Waiting for progress 는 「생각하는 중」.
//   · ActivityLine.rows: status 줄(오래된 것부터) 다음 입력 중 — status 가 있는 보낸이의 입력 중은 뺀다.
import Foundation

public struct StatusActivity: Equatable {
    /// 활동 줄 상태: 사람 입력 중 · 에이전트 생각하는 중 → 작업 중 → 대기 중. `of` 는 working/waiting 만, `line` 은 thinking 도 준다.
    public enum Kind: String, Equatable, CaseIterable {
        case typing, thinking, working, waiting
    }

    public let kind: Kind
    /// 상태 뒤 내용(`Bash: ls` · `PR #963 CI`). 없으면 빈 문자열.
    public let detail: String

    public init(kind: Kind, detail: String) {
        self.kind = kind
        self.detail = detail
    }

    /// 방 목록 상태 열(#954 ⑤, 웹 `activityOf`): status 한 줄 → 「작업 중」·「대기 중」 + 내용. 빈 글·nil → nil.
    /// 모르는 모양은 working(내용 없음). `Waiting for progress` 도 턴은 도는 중이라 working.
    public static func of(_ text: String?) -> StatusActivity? {
        guard let text else { return nil }
        let line = normalized(text)
        guard !line.isEmpty else { return nil }
        if line.range(of: "Waiting for results", options: [.anchored, .caseInsensitive]) != nil || line.hasPrefix("대기 중") {
            return StatusActivity(kind: .waiting, detail: after(line, " · "))
        }
        guard let bar = line.range(of: " | ", options: .backwards) else {
            return StatusActivity(kind: .working, detail: "")
        }
        let detail = String(line[bar.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return StatusActivity(kind: .working, detail: detail)
    }

    /// 활동 줄(#954 ⑥, 웹 `activityLineOf`): 도구 줄 없는 Working 은 「생각하는 중」.
    public static func line(_ text: String?) -> StatusActivity? {
        guard let activity = of(text) else { return nil }
        if activity.kind == .working && activity.detail.isEmpty { return StatusActivity(kind: .thinking, detail: "") }
        return activity
    }

    /// 앞의 공백·⏳ 를 떼고, 공백·탭·줄바꿈 묶음을 공백 하나로 접은 뒤 양끝 공백을 뗀다(웹 `replace(/^[\s⏳]+/u)` · `replace(/[ \t\r\n]+/g, ' ')` · `trim`).
    static func normalized(_ text: String) -> String {
        let hourglass: Unicode.Scalar = "\u{23F3}"
        let rest = text.unicodeScalars.drop(while: { $0.properties.isWhitespace || $0 == hourglass })
        var out = String.UnicodeScalarView()
        var inRun = false
        for scalar in rest {
            if scalar == " " || scalar == "\t" || scalar == "\r" || scalar == "\n" {
                if !inRun { out.append(" ") }
                inRun = true
            } else {
                out.append(scalar)
                inRun = false
            }
        }
        return String(out).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 첫 `separator` 뒤 글(양끝 공백 뗌). 없으면 빈 문자열.
    private static func after(_ line: String, _ separator: String) -> String {
        guard let range = line.range(of: separator) else { return "" }
        return String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 타임라인 맨 아래 활동 줄 한 줄(#954 ⑥) — 보낸이마다 하나. 저장된 글이 아니다(안 읽음·새 메시지·복사에 들어가지 않는다).
public struct ActivityLine: Equatable, Identifiable {
    /// `status:<기기>` · `typing:<기기>` — 같은 보낸이는 같은 자리에서 글만 바뀐다.
    public let id: String
    public let sender: DeviceID
    /// 에이전트 줄(파랑 점 · 상태 글자 에이전트 색). status 줄은 늘 에이전트.
    public let agent: Bool
    /// nil = 모르는 모양의 status — 상태 글자 없이 원문을 내용 칸에(웹 statusRow 의 `line ? … : null`).
    public let kind: StatusActivity.Kind?
    public let detail: String

    public init(id: String, sender: DeviceID, agent: Bool, kind: StatusActivity.Kind?, detail: String) {
        self.id = id
        self.sender = sender
        self.agent = agent
        self.kind = kind
        self.detail = detail
    }

    /// 대기 중은 빈 점(○).
    public var hollow: Bool { kind == .waiting }

    /// 지금 입력 중인 남의 기기 → 사람 단위(같은 사람의 PC·폰은 하나, 처음 기기). 내 기기(같은 actor)는 뺀다 — 웹 `typingPeople`.
    /// 1:1 방에서도 뺀 사람 없이 그대로 준다(활동 줄은 늘 이름을 쓴다).
    public static func typingPeople(_ devices: [DeviceID], myDevice: DeviceID, agentActors: Set<String>) -> [DeviceID] {
        let me = myDevice.isEmpty ? nil : MessageRecord.actor(of: myDevice)
        var seen: Set<String> = []
        var out: [DeviceID] = []
        for device in devices where !device.isEmpty {
            if let me, MessageRecord.actor(of: device) == me { continue }
            let who = participant(device, agentActors: agentActors)
            if seen.contains(who) { continue }
            seen.insert(who)
            out.append(device)
        }
        return out
    }

    /// 참여자 단위 키(웹 `participantOf`): 에이전트는 `agent:<노드>`(옛 `bot-<노드>` 는 둘째 마디), 사람은 actor.
    static func participant(_ device: DeviceID, agentActors: Set<String>) -> String {
        let actor = MessageRecord.actor(of: device)
        guard agentActors.contains(actor) else { return actor }
        guard actor == "bot" else { return "agent:" + actor }
        let rest = device.dropFirst(actor.count + 1)
        let node = rest.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).first.map { String($0) } ?? ""
        return "agent:" + node
    }

    /// 타임라인 맨 아래 활동 줄들(웹 `activityRows`): status 줄(오래된 것부터) 다음 입력 중. status 가 있는 보낸이의 입력 중은 뺀다.
    /// 입력 중: 사람 「입력 중」, 에이전트(아직 status 를 안 보냄) 「생각하는 중」.
    public static func rows(statuses: [AgentStatusBoard.Entry], typing: [DeviceID], myDevice: DeviceID,
                            agentActors: Set<String>) -> [ActivityLine] {
        var out: [ActivityLine] = []
        var busy: Set<DeviceID> = []
        for status in statuses {
            busy.insert(status.sender)
            let activity = StatusActivity.line(status.text)
            out.append(ActivityLine(id: "status:" + status.sender, sender: status.sender, agent: true,
                                    kind: activity?.kind, detail: activity?.detail ?? status.text))
        }
        for device in typingPeople(typing, myDevice: myDevice, agentActors: agentActors) where !busy.contains(device) {
            let agent = agentActors.contains(MessageRecord.actor(of: device))
            out.append(ActivityLine(id: "typing:" + device, sender: device, agent: agent,
                                    kind: agent ? .thinking : .typing, detail: ""))
        }
        return out
    }
}
