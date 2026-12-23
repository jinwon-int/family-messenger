// 에이전트 대화 판정(#405 P1) — 화면 없이 테스트하는 순수 로직. 기준은 화면이 받은 타임라인(seq 오름차순)이다.
//   · AgentRoster: 누가 에이전트인가 — 빌드 설정 `FC_AGENT_ACTORS`(웹 `participants.js` 와 같은 원칙: 명시 목록이 정본, ID 모양으로 추측하지 않는다).
//   · AgentApproval: 봇의 `⚠️ 승인 필요 #n` 요청이 아직 열려 있는가 — 버튼은 「승인 n」/「거절 n」 글을 대신 보낼 뿐(봇·서버 무변경).
//   · LastSent: 대화창 위 "내 마지막 말" 바(웹 `last-sent.js`).
//   · AgentThinking: 에이전트가 답을 만드는 중으로 보이는가(입력 중 신호가 프로토콜에 없어 앱이 추정).
import Foundation

public struct AgentRoster: Equatable {
    public let actors: Set<String>

    public init(actors: Set<String>) { self.actors = actors }

    /// `FC_AGENT_ACTORS` 값(쉼표 구분, 공백·빈 항목 무시).
    public init(setting: String?) {
        actors = Set((setting ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    public func isAgent(_ record: MessageRecord) -> Bool { actors.contains(record.senderActor) }

    public func isAgent(device: DeviceID) -> Bool { actors.contains(MessageRecord.actor(of: device)) }

    /// 에이전트 기기 → 노드 이름. 옛 `bot-<node>` 는 둘째 마디, 새 `<node>-<suffix>` 는 actor(웹 `agentNode`).
    public static func node(of device: DeviceID) -> String {
        let parts = device.split(separator: "-").map(String.init)
        guard parts.first == "bot" else { return parts.first ?? device }
        return parts.count > 1 ? parts[1] : "bot"
    }

    /// 에이전트 기기 → 보여 줄 이름. `bot-gongmyoung` → names["gongmyoung"] ?? "gongmyoung".
    /// 이름표에 있는 actor 는 그 이름: `botpc-study` → names["botpc"].
    /// 사람 기기는 actor 그대로(`owner-iphone-27a879` → names["owner"] ?? "owner").
    public static func displayName(device: DeviceID, names: [String: String]) -> String {
        let parts = device.split(separator: "-", maxSplits: 1).map(String.init)
        let actor = parts.first ?? device
        if parts.count == 2, names[actor] == nil, actor == "bot" || actor.hasPrefix("bot") {
            let node = parts[1]
            return names[node] ?? node
        }
        return names[actor] ?? actor
    }
}

public enum AgentApproval {
    public struct Request: Equatable {
        public let number: Int
        /// 첫 줄의 `: ` 뒤(무엇을 허락하는지). 없으면 빈 문자열.
        public let summary: String
        /// #619 허락 카드 3줄(디자인 1차 1c): 첫 줄과 `답장:` 줄 사이의 `대상:`·`내용:`·`영향:` 줄. 봇이 방 명령(`mcp__steward__room_*`)에만
        /// 보낸다 — 없으면 nil 이고 카드는 「내용」 1줄(summary)로 그린다.
        public let target: String?
        public let detail: String?
        public let impact: String?

        public init(number: Int, summary: String, target: String? = nil, detail: String? = nil, impact: String? = nil) {
            self.number = number
            self.summary = summary
            self.target = target
            self.detail = detail
            self.impact = impact
        }

        /// 구조화 줄이 하나라도 있는가 — 카드가 3줄(대상·내용·영향)로 그리는가.
        public var isStructured: Bool { target != nil || detail != nil || impact != nil }

        /// 방 목록 「답변 필요」와 도크 한 줄의 내용(웹 `approvalLabel`): `내용:` 줄, 없으면 머리줄 요약. 둘 다 없으면 빈 글.
        public var label: String { detail ?? summary }
    }

    public enum State: Equatable {
        /// 아직 답이 없다 — 허락/거절 버튼을 보인다.
        case open
        /// 내가 「승인 n」/「거절 n」을 보냈고 봇의 처리 글을 기다린다.
        case answered(allowed: Bool)
        case allowed
        case denied
        /// 같은 번호의 새 요청이 왔거나, 그 turn 이 끝났다(봇 재시작·불확실 안내·다음 답) — 버튼 없음.
        case closed
    }

    /// `⚠️ 승인 필요 #n: <요약>\n[대상: …\n내용: …\n영향: …\n]답장: 「승인 n」 또는 「거절 n」 (owner 만)` (native-mls-bot responder.rs,
    /// 3줄은 #619 — 방 명령만). 3줄은 첫 줄 바로 다음부터 `답장:` 줄 전까지에서만 읽고, 같은 머리말이 두 번 오면 처음 것을 쓴다.
    /// #1029: 같은 글은 한 번만 읽는다(`TextMemo`) — 행을 다시 계산할 때마다 불린다.
    public static func request(in body: String) -> Request? {
        requestMemo.value(for: body, compute: requestUncached)
    }

    private static let requestMemo = TextMemo<Request?>(name: "approval")
    private static let resolutionMemo = TextMemo<(number: Int, allowed: Bool)?>(name: "resolution")

    static func requestUncached(in body: String) -> Request? {
        guard let range = body.range(of: "승인 필요 #") else { return nil }
        let rest = body[range.upperBound...]
        let digits = rest.prefix(while: { $0.isASCII && $0.isNumber })
        guard let n = Int(digits), !digits.isEmpty else { return nil }
        var after = rest.dropFirst(digits.count)
        if after.hasPrefix(":") { after = after.dropFirst() }
        let lines = after.split(separator: "\n", omittingEmptySubsequences: false)
        let firstLine = lines.first ?? ""
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("답장:") { break }
            for label in ["대상", "내용", "영향"] where t.hasPrefix(label + ":") && fields[label] == nil {
                let value = t.dropFirst(label.count + 1).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { fields[label] = value }
            }
        }
        return Request(number: n, summary: firstLine.trimmingCharacters(in: .whitespaces),
                       target: fields["대상"], detail: fields["내용"], impact: fields["영향"])
    }

    /// `승인 #n: 허용했습니다.` / `승인 #n: 거절했습니다.` (native-mls-bot session.rs `agent_text`).
    public static func resolution(in body: String) -> (number: Int, allowed: Bool)? {
        resolutionMemo.value(for: body, compute: resolutionUncached)
    }

    static func resolutionUncached(in body: String) -> (number: Int, allowed: Bool)? {
        let t = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("승인 #") else { return nil }
        let rest = t.dropFirst("승인 #".count)
        let digits = rest.prefix(while: { $0.isASCII && $0.isNumber })
        guard let n = Int(digits), !digits.isEmpty else { return nil }
        if rest.contains("허용") { return (n, true) }
        if rest.contains("거절") { return (n, false) }
        return nil
    }

    /// 사람이 보낸 답장 `승인 n` / `거절 n`(`#` 허용, approve/deny 도) — 봇 `parse_approval_reply` 와 같은 모양.
    public static func reply(in body: String) -> (number: Int, allowed: Bool)? {
        let t = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let words: [(String, Bool)] = [("승인", true), ("거절", false), ("approve", true), ("deny", false)]
        for (word, allowed) in words where t.lowercased().hasPrefix(word) {
            var rest = t.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("#") { rest = String(rest.dropFirst()) }
            if let n = Int(rest), n > 0 { return (n, allowed) }
        }
        return nil
    }

    /// 「승인 11」이 무엇에 답한 글인지.
    public struct Answer: Equatable {
        /// 답한 요청 글의 seq.
        public let seq: Int64
        public let request: Request
        public let allowed: Bool

        public init(seq: Int64, request: Request, allowed: Bool) {
            self.seq = seq
            self.request = request
            self.allowed = allowed
        }
    }

    /// 허락 요청에 답한 글의 seq → 그 요청과 답. 같은 번호면 그 글 앞의 가장 새 요청이고, 앞에 요청이 없으면 보통 글이다(웹 `timelineRows`).
    public static func answers(_ records: [MessageRecord], roster: AgentRoster) -> [Int64: Answer] {
        var asked: [Int: (seq: Int64, request: Request)] = [:]
        var result: [Int64: Answer] = [:]
        for record in records where record.kind == .text {
            if roster.isAgent(record) {
                if let request = request(in: record.body) { asked[request.number] = (record.seq, request) }
            } else if let reply = reply(in: record.body), let target = asked[reply.number] {
                result[record.seq] = Answer(seq: target.seq, request: target.request, allowed: reply.allowed)
            }
        }
        return result
    }

    /// 봇의 "끝까지 확인하지 못했습니다" 안내 — 그 turn 의 열린 요청은 닫힌다.
    static func isUncertainNotice(_ body: String) -> Bool { body.contains("끝까지 확인하지 못했습니다") }

    /// 아직 답을 기다리는 요청(`records` 색인, 오래된 것 먼저) — 방 목록이 방마다 부른다.
    /// 요청도 처리 글도 아닌 에이전트 글은 그 앞의 열린 요청을 모두 닫으므로(`states`) 마지막 그런 글의 뒤만 훑어도 결과가 같다.
    static func openRequests(_ records: [MessageRecord], roster: AgentRoster) -> [(index: Int, request: Request)] {
        let ended = records.lastIndex { record in
            record.kind == .text && roster.isAgent(record) && request(in: record.body) == nil && resolution(in: record.body) == nil
        }
        let start = ended.map { $0 + 1 } ?? 0
        let current = states(Array(records[start...]), roster: roster)
        return records.indices[start...].compactMap { index -> (index: Int, request: Request)? in
            guard current[records[index].seq] == .open, let request = request(in: records[index].body) else { return nil }
            return (index: index, request: request)
        }
    }

    /// 요청 메시지 seq → 상태.
    public static func states(_ records: [MessageRecord], roster: AgentRoster) -> [Int64: State] {
        var result: [Int64: State] = [:]
        var pending: [Int: Int64] = [:]  // 번호 → 요청 seq
        for record in records where record.kind == .text {
            if roster.isAgent(record) {
                if let req = request(in: record.body) {
                    if let old = pending[req.number] { result[old] = .closed }
                    pending[req.number] = record.seq
                    result[record.seq] = .open
                } else if let res = resolution(in: record.body) {
                    if let seq = pending.removeValue(forKey: res.number) {
                        result[seq] = res.allowed ? .allowed : .denied
                    }
                } else {
                    // 일반 답장·불확실 안내 = 그 turn 이 끝났다. 열린 요청은 더는 답을 받지 않는다.
                    for seq in pending.values { result[seq] = .closed }
                    pending.removeAll()
                }
            } else if let reply = reply(in: record.body), let seq = pending[reply.number], result[seq] == .open {
                result[seq] = .answered(allowed: reply.allowed)
            }
        }
        return result
    }
}

public struct LastSent: Equatable {
    public let record: MessageRecord
    /// 그 뒤에 다른 사람이 보낸 메시지 수(글·첨부).
    public let repliesAfter: Int

    /// 내 마지막 글/첨부 — 같은 사람의 다른 기기에서 보낸 것도 내 글(`MessageRecord.isMine`). 승인 답장(「승인 1」)은
    /// "내가 한 말"로 치지 않는다 — 에이전트에게 무엇을 시켰는지가 이 바의 목적.
    public static func find(_ records: [MessageRecord], myDevice: DeviceID) -> LastSent? {
        guard !myDevice.isEmpty else { return nil }
        guard let index = records.lastIndex(where: { isSpoken($0, myDevice: myDevice) }) else { return nil }
        let replies = records[(index + 1)...].filter { !$0.isMine(device: myDevice) && ($0.kind == .text || $0.kind.isFile) }.count
        return LastSent(record: records[index], repliesAfter: replies)
    }

    /// 바를 펼쳤을 때 기본으로 채우는 이전 내 말 수(오너 2026-11-01 「10개 이상」).
    public static let earlierMinimum = 10
    /// 펼친 목록 상한(웹 `lastSentView` 와 같음).
    public static let earlierLimit = 50

    /// 바를 펼쳤을 때의 목록(웹 last-sent.js `lastSentView` 의 `earlierSent` + 오너 2026-11-01 「과거에 쓴 말 10개 이상」):
    /// 가장 최근 내 말(`find`, 바 본문)을 **뺀** 그 이전 내 말을 최신순으로.
    /// - 오늘(`since` 이후) 쓴 말은 모두(최대 `limit`).
    /// - 오늘 말이 `minimum` 개보다 적으면 날짜와 무관하게 `minimum` 개까지 채운다(웹은 오늘 말만 — 아침에 한 말이 없으면 빈 목록이었다).
    /// 각 항목의 답 수 = 그 말 뒤부터 **다음 내 말 전까지** 남이 쓴 글·첨부. 승인 답장(「승인 1」)은 내 말이 아니어서 목록에도
    /// 경계에도 들지 않는다(`find` 와 같은 규칙 — 바 본문의 답 수 = `find(...).repliesAfter`).
    public static func earlier(_ records: [MessageRecord], myDevice: DeviceID, since: Date,
                               minimum: Int = earlierMinimum, limit: Int = earlierLimit) -> [LastSent] {
        guard !myDevice.isEmpty, limit > 0 else { return [] }
        let atLeast = min(max(0, minimum), limit)
        var out: [LastSent] = []
        var replies = 0
        var passedLatest = false
        for record in records.reversed() {
            if !record.isMine(device: myDevice) {
                if record.kind == .text || record.kind.isFile { replies += 1 }
                continue
            }
            guard isSpoken(record, myDevice: myDevice) else { continue }
            if !passedLatest {
                // 바 본문(가장 최근 내 말) — 목록에는 넣지 않고 경계로만 쓴다.
                passedLatest = true
                replies = 0
                continue
            }
            if out.count >= limit { break }
            if out.count >= atLeast && record.receivedAt < since { break }
            out.append(LastSent(record: record, repliesAfter: replies))
            replies = 0
        }
        return out
    }

    /// 내 말로 치는 기록 — 내(같은 actor) 글(승인 답장 제외)·첨부.
    static func isSpoken(_ record: MessageRecord, myDevice: DeviceID) -> Bool {
        record.isMine(device: myDevice) && (record.kind.isFile || (record.kind == .text && AgentApproval.reply(in: record.body) == nil))
    }
}

public enum AgentThinking {
    /// 봇 워치독(1200초)과 같은 상한 — 이보다 오래 답이 없으면 "답 기다리는 중"을 내린다(봇이 불확실 안내를 따로 보낸다).
    /// 이 판정은 타임라인만 보는 **추정**이다(봇·브리지가 멈춰도 참) — 화면은 작업 중이라고 말하지 않는다(#601).
    public static let window: TimeInterval = 20 * 60

    /// 생각 중으로 보이는 에이전트 기기, 아니면 nil.
    /// 조건: 이 방에서 에이전트가 말한 적이 있고 · 마지막 메시지가 내 글(같은 사람의 다른 기기 포함 · 승인 답장 포함 · 첨부 제외 — 봇은 첨부에 답하지 않는다)이며
    /// · 그 글이 `window` 안이다. 에이전트의 마지막 글이 열린 승인 요청이면 "내 차례"라 nil.
    public static func agent(_ records: [MessageRecord], roster: AgentRoster, myDevice: DeviceID, now: Date) -> DeviceID? {
        guard !myDevice.isEmpty else { return nil }
        let visible = records.filter { $0.kind == .text || $0.kind.isFile }
        guard let last = visible.last, last.isMine(device: myDevice), last.kind == .text else { return nil }
        guard now.timeIntervalSince(last.receivedAt) < window else { return nil }
        guard let agent = visible.last(where: { roster.isAgent($0) }) else { return nil }
        return agent.senderDevice
    }
}
