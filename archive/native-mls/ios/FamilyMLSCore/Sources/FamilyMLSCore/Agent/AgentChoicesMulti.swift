// 질문 관리번호 · 여러 질문 열림(규격 AGENT-CHOICES-V1 §10, family-messenger#1039) — 화면 없이 테스트하는 순수 로직(Linux `swift test`).
// 공유 벡터 `multiState` · `multiRoomList` · `quoteRef` · `quoteCompose` · `supersede` 가 웹(`agent-choices.js`)과 같은 답을 고정한다.
//
// 시작 시점(`multiSince`, 2026-12-13 00:00 KST) 이후의 에이전트 질문은 새 질문이 와도 닫히지 않고 여럿 열린다. 질문의 관리번호는
// 그 글의 릴레이 seq(`Q<seq>`)이고, 답·「답변 안 함」은 답장 인용 v2(`> 이름 #seq: 요약` + 빈 줄, `ReplyQuote`)로 어느 질문의 것인지 싣는다.
// 번호 없는 답(손으로 친 `1`, 옛 앱)은 가장 최근에 열린 질문의 답이다. 알림 전용 서비스 봇 질문은 새 질문이 대신하되, 플릿 알림 카드는 알림 번호마다 따로 열린다(§11, #1269).
// 그 전의 에이전트 질문은 §9(`cards` 의 기존 판정) 그대로다. 상태는 타임라인에서 계산하고 저장하지 않는다.
import Foundation

extension AgentChoices {
    // MARK: - 시작 시점 · 상수(§10.6 · §10.7)

    /// §10.7 시작 시점(공유 벡터 `multiSince`, Unix **밀리초**) — 2026-12-13 00:00 KST.
    public static let multiSinceMs: Int64 = 1_797_087_600_000
    /// 같은 시점의 `Date`. 에이전트 질문 글의 시각이 이 값 이상이면 §10, 그 전이면 §9. 시각을 모르는 글(0 이하)은 §10.
    public static let multiSince = Date(timeIntervalSince1970: 1_797_087_600)
    /// §11 시작 시점(공유 벡터 `alertSince`, Unix **밀리초**) — 2026-12-30 00:00 KST. 이 시각 이후의 플릿 알림 카드는 알림 번호마다 따로 열린다.
    public static let alertSinceMs: Int64 = 1_798_556_400_000
    /// §10.6 「오래됨」 문턱 — 7일(공유 벡터 `multiStaleMs`). 자동으로 닫지 않는다.
    public static let staleInterval: TimeInterval = 7 * 24 * 60 * 60
    /// §10.3 직접 답변 요약 상한 — 답장 인용(#728) 요약과 같다. 유니코드 스칼라(웹은 코드 포인트) 단위.
    public static let quoteSnippetLimit = 200

    static func isMultiEra(_ record: MessageRecord) -> Bool {
        !(record.receivedAt.timeIntervalSince1970 > 0 && record.receivedAt < multiSince)
    }

    // MARK: - 답이 가리키는 질문(§10.3, 공유 벡터 `quoteRef`)

    public struct QuoteRef: Equatable {
        /// 답장 인용 v2 머리의 `#seq`(없으면 nil).
        public let seq: Int64?
        /// 글 앞의 인용 줄(왼쪽 스페이스·탭 뒤 `>`)과 공백뿐인 줄을 뗀 본문 — 답 판정·「답변 안 함」 판정은 이 글로 한다.
        public let body: String

        public init(seq: Int64?, body: String) {
            self.seq = seq
            self.body = body
        }
    }

    /// 내 글이 가리키는 질문 번호와 답 본문. 번호는 `ReplyQuote.parse`(봇 `reply_quote::parse` 와 같은 판정)의 seq.
    public static func quoteRef(_ text: String) -> QuoteRef {
        let lines = splitLines(text)
        var start = 0
        while start < lines.count, isQuoteLine(lines[start]) || isBlank(lines[start]) { start += 1 }
        var body = String.UnicodeScalarView()
        for (offset, line) in lines[start...].enumerated() {
            if offset > 0 { body.append("\n") }
            body.append(contentsOf: line)
        }
        return QuoteRef(seq: ReplyQuote.parse(text)?.seq, body: String(body))
    }

    // MARK: - 카드가 보내는 글(§10.3, 공유 벡터 `quoteCompose`)

    /// 인용에 싣는 질문의 종류 — 선택지 라벨은 싣지 않는다(§9.2).
    public enum QuotedQuestion: Equatable {
        case choice(mode: Mode, count: Int)
        case ask(String)
    }

    /// `> 이름 #seq: 요약` + 빈 줄 + 본문. 이름이 비었거나 `: `·줄바꿈이 들어 있으면 `#seq` 만.
    /// seq 를 모르면(0 이하·nil) 지금 글 그대로 — 답은 본문만, 「답변 안 함」은 §9.2 옛 꼴(`composeDismiss`).
    public static func composeQuoted(name: String, seq: Int64?, question: QuotedQuestion, body: String) -> String {
        guard let seq, seq > 0 else {
            guard body.trimmingCharacters(in: .whitespacesAndNewlines) == dismissText else { return body }
            switch question {
            case .choice(let mode, let count): return composeDismiss(mode: mode, count: count)
            case .ask(let ask): return composeDismiss(ask: ask)
            }
        }
        let summary: String
        switch question {
        case .choice(let mode, let count):
            summary = "[답변 필요] \(mode == .many ? "여러 개 선택" : "하나만 선택") · \(count)개"
        case .ask(let ask):
            var line: [Unicode.Scalar] = []
            var gap = false
            for s in ask.unicodeScalars {
                if isSpaceOrTab(s) || Character(s).isNewline { gap = true; continue }   // 줄바꿈은 `ReplyQuote.parse` 와 같은 일곱 글자 — 머리는 한 줄
                if gap, !line.isEmpty { line.append(" ") }
                gap = false
                line.append(s)
            }
            if line.count > quoteSnippetLimit {
                line = Array(line.prefix(quoteSnippetLimit))
                while let last = line.last, isSpaceOrTab(last) { line.removeLast() }
                line.append("…")
            }
            var view = String.UnicodeScalarView()
            view.append(contentsOf: line)
            summary = "[직접 답변] \(String(view))"
        }
        let trimmed = name.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        let usable = !trimmed.isEmpty && !trimmed.contains(": ") && !trimmed.contains(where: \.isNewline)
        let label = usable ? "\(trimmed) #\(seq)" : "#\(seq)"
        return "> \(label): \(summary)\n\n\(body)"
    }

    // MARK: - 「대체」 줄(§10.5, 공유 벡터 `supersede`)

    public struct Supersede: Equatable {
        /// `Q<n>` 의 번호들(오름차순·중복 없음).
        public let seqs: [Int64]
        /// `직전`(바로 앞 내 열린 질문)이 있었는가.
        public let previous: Bool

        public init(seqs: [Int64], previous: Bool) {
            self.seqs = seqs
            self.previous = previous
        }
    }

    static let supersedeWord: [Unicode.Scalar] = Array("대체".unicodeScalars)
    static let previousWord: [Unicode.Scalar] = Array("직전".unicodeScalars)

    /// 펜스 밖 줄에서 `**`·`__` 를 지우고 양끝 스페이스·탭을 뺀 글이 `대체` + (스페이스·탭) + `:` 로 시작하고, 쉼표로 나눈 토큰이 **모두**
    /// `Q` + ASCII 숫자 1~18자(0보다 큼) 또는 `직전` 이면 대체 줄. 여러 줄은 합친다. 없으면 nil.
    public static func supersede(_ text: String) -> Supersede? {
        guard text.contains("대체") else { return nil }
        var seqs = Set<Int64>()
        var previous = false
        var hit = false
        var fence = false
        for raw in splitLines(text) {
            if isFenceLine(raw) { fence.toggle(); continue }
            if fence { continue }
            var line = removePairs(raw)
            while let first = line.first, isSpaceOrTab(first) { line.removeFirst() }
            while let last = line.last, isSpaceOrTab(last) { line.removeLast() }
            guard line.count > supersedeWord.count, Array(line.prefix(supersedeWord.count)) == supersedeWord else { continue }
            var rest = Array(line.dropFirst(supersedeWord.count))
            while let first = rest.first, isSpaceOrTab(first) { rest.removeFirst() }
            guard rest.first == ":" else { continue }
            rest.removeFirst()
            var found: [Int64] = []
            var prev = false
            var ok = true
            for part in rest.split(separator: ",", omittingEmptySubsequences: false) {
                var token = Array(part)
                while let first = token.first, isSpaceOrTab(first) { token.removeFirst() }
                while let last = token.last, isSpaceOrTab(last) { token.removeLast() }
                if token == previousWord {
                    prev = true
                } else if token.first == "Q", token.count >= 2, token.count <= 19,
                          token.dropFirst().allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }),
                          let n = Int64(String(String.UnicodeScalarView(token.dropFirst()))), n > 0 {
                    found.append(n)
                } else {
                    ok = false
                    break
                }
            }
            guard ok else { continue }
            hit = true
            seqs.formUnion(found)
            previous = previous || prev
        }
        return hit ? Supersede(seqs: seqs.sorted(), previous: previous) : nil
    }

    /// `**`·`__` 를 모두 지운다(웹 `replaceAll('**','')` 다음 `replaceAll('__','')` 와 같은 순서).
    static func removePairs(_ line: [Unicode.Scalar]) -> [Unicode.Scalar] {
        func strip(_ input: [Unicode.Scalar], _ mark: Unicode.Scalar) -> [Unicode.Scalar] {
            var out: [Unicode.Scalar] = []
            var i = 0
            while i < input.count {
                if input[i] == mark, i + 1 < input.count, input[i + 1] == mark { i += 2; continue }
                out.append(input[i])
                i += 1
            }
            return out
        }
        return strip(strip(line, "*"), "_")
    }

    // MARK: - 상태(§10.4, 공유 벡터 `multiState`)

    /// §10 질문의 상태.
    public enum MultiState: Equatable {
        case open
        /// 선택 카드는 고른 번호, 직접 답변은 nil.
        case answered([Int]?)
        case dismissed
        /// 같은 보낸 사람의 「대체」 줄이 닫았다.
        case superseded
        /// 알림 봇 질문 뒤에 새 질문이 왔다(하나 열림 질문).
        case closed
    }

    public struct MultiResult: Equatable {
        public let state: MultiState
        /// 상태를 정한 글의 seq(open 은 nil).
        public let by: Int64?

        public init(state: MultiState, by: Int64?) {
            self.state = state
            self.by = by
        }
    }

    enum QuestionKind {
        case choice(AgentChoices)
        case ask(String)
    }

    struct OpenRow {
        let index: Int
        let seq: Int64
        let sender: DeviceID
        let single: Bool
        /// §11 카드의 알림 번호. nil 이면 알림 카드가 아니다.
        let alert: String?
        let kind: QuestionKind
    }

    /// §11 카드의 알림 번호: 시작 시점 이후 알림 봇 글의 ok/hold 블록. 아니면 nil(하나 열림 질문).
    static func alertID(_ record: MessageRecord, service: Bool, kind: QuestionKind) -> String? {
        let time = record.receivedAt.timeIntervalSince1970
        guard service, !(time > 0 && time * 1000 < Double(alertSinceMs)), case .choice = kind else { return nil }
        return AlertRefs.cardID(record.body)
    }

    /// 묻는 쪽 글의 질문 종류 — 선택 카드가 먼저(§7.1), 없으면 직접 답변.
    static func questionKind(_ record: MessageRecord) -> QuestionKind? {
        guard maybeQuestion(record.body) else { return nil }
        if let choices = parse(record.body) { return .choice(choices) }
        if let ask = askLine(record.body) { return .ask(ask) }
        return nil
    }

    /// §10 훑기에 드는 질문 글인가(§10.2): 시작 시점 이후 에이전트 질문 + 알림 봇 질문(§9.5 전 알림은 옛 §2 그대로).
    static func inMulti(_ record: MessageRecord, askers: Askers) -> Bool {
        guard askers.wrote(record) else { return false }
        return askers.serviceActors.contains(record.senderActor) ? isSticky(record) : isMultiEra(record)
    }

    /// 방 타임라인을 한 번 훑어 §10 질문마다 상태를 정한다. 키 = `records` 색인.
    static func simulate(_ records: [MessageRecord], askers: Askers) -> [Int: (state: MultiState, by: Int?)] {
        var out: [Int: (state: MultiState, by: Int?)] = [:]
        var open: [OpenRow] = []
        func finish(_ row: OpenRow, _ state: MultiState, by: Int) {
            out[row.index] = (state, by)
            open.removeAll { $0.index == row.index }
        }
        for (j, record) in records.enumerated() {
            guard isStored(record) else { continue }
            let mine = record.isMine(device: askers.myDevice)
            let service = askers.serviceActors.contains(record.senderActor)
            // 1. 「대체」 — 같은 보낸 사람(에이전트 기기)의 열린 질문만
            if !mine, record.kind == .text, askers.roster.isAgent(record), !service, !open.isEmpty,
               let sup = supersede(record.body) {
                let own = open.filter { !$0.single && $0.sender == record.senderDevice }
                var targets = own.filter { sup.seqs.contains($0.seq) }
                if sup.previous, let last = own.last, !targets.contains(where: { $0.index == last.index }) { targets.append(last) }
                for row in targets { finish(row, .superseded, by: j) }
            }
            // §11: 알림 봇의 회신 접수 글 · 「해결된 알림」 줄 — 같은 봇의 그 알림 카드만
            if !mine, record.kind == .text, service, open.contains(where: { $0.alert != nil }) {
                for close in AlertRefs.closes(record.body) {
                    guard let row = open.first(where: { $0.alert == close.id && $0.sender == record.senderDevice }) else { continue }
                    finish(row, close.number.map { MultiState.answered([$0]) } ?? .closed, by: j)
                }
            }
            // 2. 새 질문 — 하나 열림 질문과 같은 알림의 앞 카드(§11)는 닫히고, §10 질문이면 목록 끝에
            if !mine, askers.wrote(record), let kind = questionKind(record) {
                let alert = alertID(record, service: service, kind: kind)
                for row in open where row.single || (alert != nil && row.alert == alert && row.sender == record.senderDevice) {
                    finish(row, .closed, by: j)
                }
                if inMulti(record, askers: askers) {
                    open.append(OpenRow(index: j, seq: record.seq, sender: record.senderDevice,
                                        single: service && alert == nil, alert: alert, kind: kind))
                }
                continue
            }
            // 3. 내 글 — 가리킨 번호의 질문, 번호가 없으면 가장 최근에 열린 질문
            guard mine, !open.isEmpty else { continue }
            var target: OpenRow?
            var body = ""
            // 알림 카드는 번호가 든 답(아래)이나 「답변 안 함」만 받는다 — 릴레이가 `1` 을 회신으로 읽지 않는다(§11)
            let plain = open.last { $0.alert == nil }
            if record.kind == .text {
                let ref = quoteRef(record.body)
                body = ref.body
                if let reply = AlertRefs.reply(body), let number = reply.number, let row = open.first(where: { $0.alert == reply.id }) {
                    finish(row, .answered([number]), by: j)
                    continue
                }
                let dismiss = isDismiss(record.body)
                if let seq = ref.seq { target = open.first { $0.seq == seq } } else { target = dismiss ? open.last : plain }
                if dismiss, let row = target { finish(row, .dismissed, by: j); continue }
            } else {
                target = plain
            }
            guard let row = target, row.alert == nil else { continue }
            switch row.kind {
            case .ask:
                finish(row, .answered(nil), by: j)
            case .choice(let choices):
                guard record.kind == .text, let numbers = answer(choices, body) else { continue }   // 다른 질문으로 넘기지 않는다
                finish(row, .answered(numbers), by: j)
            }
        }
        for row in open { out[row.index] = (.open, nil) }
        return out
    }

    /// §10 질문 글 seq → 상태(공유 벡터 `multiState`). §10 밖의 질문(시작 시점 전 에이전트 질문)은 넣지 않는다 — 그 판정은 `cards`(§9).
    public static func multiStates(_ records: [MessageRecord], roster: AgentRoster, myDevice: DeviceID,
                                   serviceActors: Set<String> = []) -> [Int64: MultiResult] {
        let askers = Askers(roster: roster, myDevice: myDevice, serviceActors: serviceActors)
        var result: [Int64: MultiResult] = [:]
        for (index, item) in simulate(records, askers: askers) {
            result[records[index].seq] = MultiResult(state: item.state, by: item.by.map { records[$0].seq })
        }
        return result
    }

    /// §10 결과 → 기존 `Card`(선택 카드만). superseded·closed 는 `.closed`(카드 없음).
    static func multiCard(_ choices: AgentChoices, _ item: (state: MultiState, by: Int?)?, in records: [MessageRecord]) -> Card {
        guard let item else { return Card(choices: choices, state: .closed) }
        let by = item.by.map { records[$0].seq }
        switch item.state {
        case .open: return Card(choices: choices, state: .open)
        case .answered(let numbers): return Card(choices: choices, state: .answered(numbers ?? []), by: by)
        case .dismissed: return Card(choices: choices, state: .dismissed, by: by)
        case .superseded, .closed: return Card(choices: choices, state: .closed)
        }
    }

    // MARK: - 열린 차례 목록(§10.6, 공유 벡터 `multiRoomList`)

    /// 방의 열린 「내 차례」 하나와 그 표시 정보.
    public struct OpenTurn: Equatable {
        public let turn: Turn
        /// §10 질문인가 — 그렇다면 카드·도크에 `Q<seq>` 를 붙이고 답에 번호 인용을 싣는다. §9 질문은 false.
        public let multi: Bool
        /// 질문 시각과 `now` 의 차가 7일 이상(시각을 모르면 false). 자동으로 닫지 않는다 — 도크에 「오래됨」만.
        public let stale: Bool

        public init(turn: Turn, multi: Bool, stale: Bool) {
            self.turn = turn
            self.multi = multi
            self.stale = stale
        }
    }

    /// 방의 열린 차례 목록 — 오래된 것 먼저. 방 목록 「답변 필요 N」·미리보기(가장 오래된 것)·도크·직접 답변 카드가 함께 쓴다.
    /// §10 질문은 여럿일 수 있고, 시작 시점 전의 질문(§9)이 열려 있으면 그것 하나뿐이다(그 뒤에 질문이 없으므로). 열린 허락 요청(§7.2)도 든다.
    public static func openTurns(_ records: [MessageRecord], roster: AgentRoster, myDevice: DeviceID,
                                 serviceActors: Set<String> = [], now: Date = Date()) -> [OpenTurn] {
        let askers = Askers(roster: roster, myDevice: myDevice, serviceActors: serviceActors)
        var turns: [(index: Int, turn: OpenTurn)] = []
        func stale(_ record: MessageRecord) -> Bool {
            record.receivedAt.timeIntervalSince1970 > 0 && now.timeIntervalSince(record.receivedAt) >= staleInterval
        }
        for (index, item) in simulate(records, askers: askers) where item.state == .open {
            let record = records[index]
            switch questionKind(record) {
            case .choice(let choices)?:
                turns.append((index, OpenTurn(turn: .choice(seq: record.seq, answer: summary(choices)), multi: true, stale: stale(record))))
            case .ask(let question)?:
                turns.append((index, OpenTurn(turn: .ask(seq: record.seq, question: question), multi: true, stale: stale(record))))
            case nil:
                break
            }
        }
        if let at = latestQuestion(records, askers: askers), !inMulti(records[at], askers: askers),
           let legacy = latestOpen(records, askers: askers) {
            let record = records[at]
            if let answer = legacy.answer {
                turns.append((at, OpenTurn(turn: .choice(seq: legacy.seq, answer: answer), multi: false, stale: stale(record))))
            } else if let question = legacy.ask {
                turns.append((at, OpenTurn(turn: .ask(seq: legacy.seq, question: question), multi: false, stale: stale(record))))
            }
        }
        // 허락 요청은 질문이 아니다(§7.2) — 질문 규칙과 따로 열린 것만 더한다. 번호로 답을 묶지 않으므로 `multi` 는 늘 false.
        for (index, request) in AgentApproval.openRequests(records, roster: roster) {
            let turn = Turn.approval(seq: records[index].seq, number: request.number, label: request.label)
            turns.append((index, OpenTurn(turn: turn, multi: false, stale: stale(records[index]))))
        }
        // 한 글이 질문이면서 허락 요청이면 질문이 먼저다(더한 순서 그대로).
        return turns.enumerated()
            .sorted { ($0.element.index, $0.offset) < ($1.element.index, $1.offset) }
            .map { $0.element.turn }
    }

    /// §7 요약: 대표 항목 = 첫 권장 번호, 없으면 1번.
    static func summary(_ choices: AgentChoices) -> RoomAnswer {
        let first = choices.items[0]
        let number = choices.recommendedNumbers.first ?? first.number
        let item = choices.items.first { $0.number == number } ?? first
        return RoomAnswer(mode: choices.mode, count: choices.items.count, number: item.number, label: item.label)
    }
}
