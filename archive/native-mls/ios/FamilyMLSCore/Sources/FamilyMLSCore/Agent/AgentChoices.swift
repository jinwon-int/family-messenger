// agent-choices(#620 · v2 #671) — 에이전트가 `[답변 필요]` 로 명시한 번호 선택지를 탭해서 고르는 카드의 판정(화면 없이 테스트하는 순수 로직).
// §6(#671 PR D): 명시 블록만 카드가 된다 — 머리줄 없는 끝 목록을 단서어로 추측하던 v1 판정은 없앴다.
// 정본: archive/native-mls/AGENT-CHOICES-V1.md · 공유 벡터 tests/fixtures/agent-choices-vectors.json(웹·안드로이드와 같은 답).
// 보내는 것은 손으로 치는 것과 같은 꼴의 글 `N. 라벨` 줄들(#624 — 손으로 친 `1, 3` 도 같은 답) 이다 — 봇·브리지·와이어 무변경(승인 카드 「승인 n」과 같은 결).
//
// 플랫폼 간 차이를 없애려고 정규식 대신 유니코드 스칼라를 직접 훑는다: 숫자는 ASCII `0-9` 만(전각 `１` 은 숫자가 아니다),
// 공백(`\s`)은 스페이스·탭·줄바꿈만. Linux Foundation 에서도 같은 결과(Regex 리터럴·NSRegularExpression 미사용).
import Foundation

public struct AgentChoices: Equatable {
    public struct Item: Equatable {
        public let number: Int
        public let label: String

        public init(number: Int, label: String) {
            self.number = number
            self.label = label
        }
    }

    /// v2(#671, 규격 §5) 선택 모드 — 머리줄에 `하나만`·`one` 이 있으면 `one`, 아니면 `many`.
    public enum Mode: String, Equatable {
        case one
        case many
    }

    /// 1부터 이어지는 항목(명시 블록 1~9개).
    public let items: [Item]
    /// 권장 번호(1..items.count) 또는 nil.
    public let recommended: Int?
    /// 권장 번호 모두(규격 §1.7, 오름차순·중복 없음, 없으면 빈 배열) — 라벨이 `(권장)` 으로 **시작**하는 모든 항목(#876).
    /// 접두 `N. (권장) …` 로 여러 항목을 권장할 수 있다. 카드는 이 번호들 모두에 「권장」 알약을 단다.
    public let recommendedNumbers: [Int]
    /// 선택 모드.
    public let mode: Mode
    /// v2 `[답변 필요]` 명시 블록에서 나왔는가 — `parse` 결과는 언제나 true(§6).
    public let explicit: Bool

    /// `recommendedNumbers` 를 주지 않으면 `recommended` 하나(없으면 빈 배열)로 둔다 — 옛 호출 그대로 컴파일된다.
    public init(items: [Item], recommended: Int?, recommendedNumbers: [Int]? = nil, mode: Mode = .many, explicit: Bool = false) {
        self.items = items
        self.recommended = recommended
        self.recommendedNumbers = recommendedNumbers ?? recommended.map { [$0] } ?? []
        self.mode = mode
        self.explicit = explicit
    }

    /// 번호의 라벨(없으면 nil).
    public func label(of number: Int) -> String? { items.first { $0.number == number }?.label }

    /// 타임라인에서 계산하는 카드 상태(저장하지 않는다, 규격 §2).
    public enum State: Equatable {
        /// 그 글 뒤에 저장된 메시지가 없다 — 선택 카드(체크 + 보내기).
        case open
        /// 바로 다음 메시지가 내 글이고 「답 판정」으로 번호 목록 S(오름차순·중복 없음·비어 있지 않음, 모두 1..k)가 된다(#624)
        /// — 한 줄 「✓ N번 선택 — 라벨」 / 여럿이면 「✓ 1, 3번 선택 — 라벨1 · 라벨3」.
        case answered([Int])
        /// 그 밖 — 카드 없음(말풍선만).
        case closed
    }

    /// 선택지가 있는 에이전트 글 하나의 판정 결과.
    public struct Card: Equatable {
        public let choices: AgentChoices
        public let state: State

        public init(choices: AgentChoices, state: State) {
            self.choices = choices
            self.state = state
        }
    }

    // MARK: - 판정(규격 §1)

    /// 에이전트 글 본문 → 선택지, 아니면 nil. 에이전트가 `[답변 필요]` 머리줄로 명시한 블록(§5)만 카드가 된다 —
    /// 머리줄 없는 번호 목록은 끝에 있어도 nil(§6, #671 PR D — v1 단서어 추측은 쓰지 않는다).
    public static func parse(_ text: String) -> AgentChoices? {
        parseExplicit(splitLines(text))
    }

    // MARK: - v2 명시 블록(규격 §5, #671)

    static let headerMarks: [[Unicode.Scalar]] = ["[답변 필요]", "[answer needed]"].map { Array($0.unicodeScalars) }
    static let oneOnly: [Unicode.Scalar] = Array("하나만".unicodeScalars)

    /// v2 머리줄이면 모드, 아니면 nil: `**`·`__`·`` ` `` 를 (차례로) 지운 줄을 소문자로 바꿔 머리 표시를 찾고,
    /// `하나만` 또는 단어 `one`(앞뒤가 ASCII 영숫자가 아님)이 있으면 `one`.
    static func headerMode(_ line: [Unicode.Scalar]) -> Mode? {
        let clean = removeAll(removeAll(removeAll(line, ["*", "*"]), ["_", "_"]), ["`"])
        var view = String.UnicodeScalarView()
        view.append(contentsOf: clean)
        let lower = Array(String(view).lowercased().unicodeScalars)
        guard headerMarks.contains(where: { scalarsContain(lower, $0) }) else { return nil }
        return scalarsContain(clean, oneOnly) || hasWordOne(lower) ? .one : .many
    }

    /// JS `replaceAll(needle, '')` 와 같은 결과(왼쪽부터 겹치지 않게 지운다).
    static func removeAll(_ hay: [Unicode.Scalar], _ needle: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        var i = 0
        while i < hay.count {
            if i + needle.count <= hay.count, Array(hay[i..<(i + needle.count)]) == needle {
                i += needle.count
                continue
            }
            out.append(hay[i])
            i += 1
        }
        return out
    }

    /// `(^|[^a-z0-9])one([^a-z0-9]|$)` — 소문자로 바꾼 줄에서.
    static func hasWordOne(_ s: [Unicode.Scalar]) -> Bool {
        func isAlnum(_ c: Unicode.Scalar) -> Bool { (c >= "a" && c <= "z") || (c >= "0" && c <= "9") }
        guard s.count >= 3 else { return false }
        for start in 0...(s.count - 3) where s[start] == "o" && s[start + 1] == "n" && s[start + 2] == "e" {
            let beforeOK = start == 0 || !isAlnum(s[start - 1])
            let afterOK = start + 3 == s.count || !isAlnum(s[start + 3])
            if beforeOK && afterOK { return true }
        }
        return false
    }

    /// 명시 블록: 머리줄 = 펜스 밖, `1` 항목 줄 바로 위의 비어 있지 않은 줄. 마지막 유효 명시 블록(항목 1~9)이 결과.
    /// 닫힌 블록은 뒤의 번호 줄로 무효가 되지 않는다(무효는 열린 블록만). 위치·뒤 줄 수·단서어는 보지 않는다.
    static func parseExplicit(_ lines: [[Unicode.Scalar]]) -> AgentChoices? {
        var found: (items: [Item], mode: Mode)?
        var blockItems: [Item] = []
        var blockMode: Mode?
        var blockOpen = false
        var blockInvalid = false
        var prev: (text: [Unicode.Scalar], fenced: Bool)?   // 바로 앞의 비어 있지 않은 줄
        var fenced = false

        func finish() {
            if blockOpen, !blockInvalid, let mode = blockMode, blockItems.count <= 9 { found = (blockItems, mode) }
            blockOpen = false
            blockItems = []
            blockMode = nil
            blockInvalid = false
        }

        for line in lines {
            if isFenceLine(line) {
                fenced.toggle()
                finish()
                prev = (line, true)
                continue
            }
            if fenced {
                finish()
                if !isBlank(line) { prev = (line, true) }
                continue
            }
            if let item = itemLine(line) {
                let label = cleanLabel(item.rest)
                if item.number == 1 {
                    finish()
                    blockOpen = true
                    blockItems = [Item(number: 1, label: label)]
                    if let prev, !prev.fenced { blockMode = headerMode(prev.text) } else { blockMode = nil }
                } else if blockOpen, let last = blockItems.last, item.number == last.number + 1 {
                    blockItems.append(Item(number: item.number, label: label))
                } else if blockOpen {
                    blockInvalid = true
                    finish()
                }
                prev = (line, false)
                continue
            }
            if isBlank(line) { continue }
            if blockOpen, isIndented(line) { continue }   // 이어지는 줄(라벨엔 넣지 않는다)
            finish()
            prev = (line, false)
        }
        finish()
        guard let found else { return nil }
        return AgentChoices(items: found.items, recommended: recommendedNumber(items: found.items),
                            recommendedNumbers: recommendedNumberList(items: found.items),
                            mode: found.mode, explicit: true)
    }

    /// 사람의 답장 본문 → 고른 번호 목록(오름차순·중복 없음, 모두 1..count), 아니면 nil. 규격 §2 「답 판정」(#624):
    /// A. 번호 나열(`1` · `1, 3`)을 먼저, nil 이면 B. 줄 형식(카드가 보내는 `1. 라벨` 줄들 — `compose` 결과)을 본다.
    public static func reply(_ text: String, count: Int) -> [Int]? {
        replyNumberList(text, count: count) ?? replyLines(text, count: count)
    }

    /// B. 줄 형식: `\r\n` → `\n` 후 줄로 나누고 공백뿐인 줄(스페이스·탭·`\r`)은 버린다. 남은 **모든** 줄이 §1 항목 줄
    /// (`itemLine` — parse 와 같은 판정)이어야 하고 번호가 모두 1..count. 라벨 글은 비교하지 않는다.
    static func replyLines(_ text: String, count: Int) -> [Int]? {
        let lines = splitLines(text).filter { line in !line.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\r" } }
        guard !lines.isEmpty else { return nil }
        var numbers: [Int] = []
        for line in lines {
            guard let item = itemLine(line) else { return nil }
            numbers.append(item.number)
        }
        guard numbers.allSatisfy({ $0 >= 1 && $0 <= count }) else { return nil }
        return Array(Set(numbers)).sorted()
    }

    /// A. 번호 나열: 정규식 대신 차례로 읽는다 — 번호(ASCII 숫자 1~2자, 뒤에 공백·탭 + `번` 이 있으면 소비) · 구분자(공백·탭, 그리고
    /// `,` `，` `、` `/` `+` `→` `->` 가운데 하나, 다시 공백·탭 — 한 글자 이상 소비, 뒤가 글의 끝이면 안 됨)를 번갈아.
    /// 예: `1` · `2번` · `1, 3` · `1 → 2 → 3` · `1번, 2번`. 유니코드 스칼라 단위(→ ， 、 번 은 각각 스칼라 하나).
    static func replyNumberList(_ text: String, count: Int) -> [Int]? {
        var s = Array(text.unicodeScalars)
        // 1. 양끝의 스페이스·탭·\r·\n 제거 → 끝 `.` 하나 제거 → 다시 오른쪽 공백 제거.
        while let first = s.first, isReplyTrim(first) { s.removeFirst() }
        while let last = s.last, isReplyTrim(last) { s.removeLast() }
        if s.last == "." {
            s.removeLast()
            while let last = s.last, isReplyTrim(last) { s.removeLast() }
        }
        guard !s.isEmpty else { return nil }

        var numbers: [Int] = []
        var i = 0
        while true {
            // 2. 번호: ASCII 숫자 1~2자(3자 이상 nil — 긴 숫자열도 넘치지 않게 앞 두 자리만 셈).
            var value = 0
            var digits = 0
            while i < s.count, let d = digitValue(s[i]) {
                if digits < 2 { value = value * 10 + d }
                digits += 1
                i += 1
            }
            guard digits >= 1, digits <= 2 else { return nil }
            numbers.append(value)
            // (스페이스·탭 0개 이상 +) `번` 이 있으면 거기까지 소비 — 없으면 공백은 구분자 몫으로 남긴다.
            var j = i
            while j < s.count, isSpaceOrTab(s[j]) { j += 1 }
            if j < s.count, s[j] == "번" { i = j + 1 }
            // 3. 글의 끝이면 끝.
            if i == s.count { break }
            // 구분자: 공백·탭 → (선택) 구분 기호 하나 → 공백·탭. 한 글자도 못 먹었거나 뒤가 끝이면 nil.
            let start = i
            while i < s.count, isSpaceOrTab(s[i]) { i += 1 }
            if i < s.count {
                let c = s[i]
                if c == "," || c == "，" || c == "、" || c == "/" || c == "+" || c == "→" {
                    i += 1
                } else if c == "-", i + 1 < s.count, s[i + 1] == ">" {
                    i += 2
                }
            }
            while i < s.count, isSpaceOrTab(s[i]) { i += 1 }
            guard i > start, i < s.count else { return nil }
        }
        // 4. 모두 1..count, 오름차순·중복 제거.
        guard numbers.allSatisfy({ $0 >= 1 && $0 <= count }) else { return nil }
        return Array(Set(numbers)).sorted()
    }

    /// 고른 번호 + 행 하나 탭(또는 ⌥N) → 새 선택(오름차순·중복 없음, #671 PR B, 규격 §5.1). 웹 `choiceToggle` 과 같은 답(공유 벡터 `toggle`).
    /// `many`: 그 번호를 켜고 끈다(#624). `one`: 그 번호 하나로 바꾼다 — 이미 그것만 골랐으면 비운다(남은 복수 선택 기억도 버린다).
    public static func toggle(selected: [Int], number: Int, mode: Mode) -> [Int] {
        let current = Array(Set(selected)).sorted()
        switch mode {
        case .one:
            return current == [number] ? [] : [number]
        case .many:
            return current.contains(number) ? current.filter { $0 != number } : (current + [number]).sorted()
        }
    }

    /// 내 답 → 고른 번호(규격 §2 「답 판정」 + §5.1). `one` 선택지에 번호가 둘 이상이면 답이 아니다(nil → closed).
    /// 웹 `choiceAnswer` 와 같은 답(공유 벡터 `answer`).
    public static func answer(_ choices: AgentChoices, _ text: String) -> [Int]? {
        guard let numbers = reply(text, count: choices.items.count) else { return nil }
        return choices.mode == .one && numbers.count > 1 ? nil : numbers
    }

    /// 보낼 글(규격 §2 「보낼 글」): 오름차순·중복 제거 후 줄마다 `N. 라벨` 을 `\n` 으로 잇는다 — 번호보다 내용이 중요하다(오너).
    /// `labels[N - 1]` = N번의 정리된 라벨(§1.6, `items.map(\.label)`). 라벨이 비었거나 없으면 `N. (내용 없음)`.
    /// 이 글은 답 판정 B 로 다시 같은 번호 집합이 된다(왕복).
    public static func compose(_ numbers: [Int], labels: [String]) -> String {
        Array(Set(numbers)).sorted().map { number -> String in
            let label = (number >= 1 && number <= labels.count) ? labels[number - 1] : ""
            let shown = label.trimmingCharacters(in: .whitespaces).isEmpty ? emptyLabel : label
            return "\(number). \(shown)"
        }.joined(separator: "\n")
    }

    /// 이 선택지의 라벨로 `compose`(카드 「보내기」가 보내는 글).
    public func composeReply(_ numbers: [Int]) -> String {
        AgentChoices.compose(numbers, labels: items.map(\.label))
    }

    /// 라벨이 빈 항목을 보낼 때(예: `1. **`).
    public static let emptyLabel = "(내용 없음)"

    /// 답 판정의 양끝 공백 = 스페이스·탭·\r·\n.
    static func isReplyTrim(_ s: Unicode.Scalar) -> Bool { s == " " || s == "\t" || s == "\r" || s == "\n" }

    // MARK: - 상태(규격 §2)

    /// 선택지가 있는 에이전트 글 seq → 카드(선택지 + 상태). `records` 는 **저장된** 메시지만(seq 오름차순 — 보내는 중인 글 제외).
    /// 볼 메시지 = 글·첨부(시스템 줄·복호화 실패 제외). 「내 것」= `MessageRecord.isMine`(같은 사람의 다른 기기 포함 — 기존 규칙).
    /// `serviceActors` = 알림 전용 서비스 봇 actor(앱 `Strings.serviceNames` 키) — 그 글의 명시 블록도 카드다(§6.1, 플릿 알림 ok/hold).
    public static func cards(_ records: [MessageRecord], roster: AgentRoster, myDevice: DeviceID,
                             serviceActors: Set<String> = []) -> [Int64: Card] {
        let visible = records.filter { $0.kind == .text || $0.kind.isFile }
        var result: [Int64: Card] = [:]
        for (index, record) in visible.enumerated() {
            guard record.kind == .text, roster.isAgent(record) || serviceActors.contains(record.senderActor),
                  !record.isMine(device: myDevice),
                  let choices = parse(record.body) else { continue }
            let state: State
            if index + 1 >= visible.count {
                state = .open
            } else {
                let next = visible[index + 1]
                if next.kind == .text, next.isMine(device: myDevice),
                   let numbers = answer(choices, next.body) {   // one 모드에서 번호 여럿 → nil(closed, #671 PR B)
                    state = .answered(numbers)
                } else {
                    state = .closed
                }
            }
            result[record.seq] = Card(choices: choices, state: state)
        }
        return result
    }

    /// 방 목록 「답변 필요」(#870, 규격 §7 — 공유 벡터 `roomList`, 웹 `roomAnswerNeeded` 와 같은 답)의 요약.
    public struct RoomAnswer: Equatable {
        public let mode: Mode
        /// 선택지 개수.
        public let count: Int
        /// 대표 항목 = 첫 권장 번호(`recommendedNumbers`), 없으면 1번.
        public let number: Int
        /// 대표 항목 라벨(§1.6 정리본 — 「(권장)」 접두 포함).
        public let label: String

        public init(mode: Mode, count: Int, number: Int, label: String) {
            self.mode = mode
            self.count = count
            self.number = number
            self.label = label
        }
    }

    /// 방의 마지막 저장 메시지(글·첨부, 시스템 줄·복호화 실패 제외)의 카드가 `open` 이면 그 요약, 아니면 nil.
    /// `open` 은 마지막 글에만 생기므로 마지막 글 하나만 본다(`cards` 와 같은 판정). 오너가 답하면 다음 글이 생겨 nil 이 된다.
    public static func roomAnswer(_ records: [MessageRecord], roster: AgentRoster, myDevice: DeviceID,
                                  serviceActors: Set<String> = []) -> RoomAnswer? {
        guard let last = records.last(where: { $0.kind == .text || $0.kind.isFile }),
              let card = cards([last], roster: roster, myDevice: myDevice, serviceActors: serviceActors)[last.seq],
              card.state == .open,
              let first = card.choices.items.first else { return nil }
        let choices = card.choices
        let number = choices.recommendedNumbers.first ?? first.number
        let item = choices.items.first { $0.number == number } ?? first
        return RoomAnswer(mode: choices.mode, count: choices.items.count, number: item.number, label: item.label)
    }

    /// 방 목록 「답변 필요」 — 직접 답변(§7.1, 리디자인 4차-3 결정 4 · #954, 공유 벡터 `roomListAsk`, 웹 `roomAskNeeded` 와 같은 답).
    /// 방의 마지막 저장 메시지(글·첨부, 시스템 줄·복호화 실패 제외)가 에이전트·알림 전용 서비스 봇의 글이고(내 글 아님) 스킬 줄(#834)을 뗀
    /// 본문에 「직접 답변」 블록(`AgentMarkdown.Block.ask`, #913)이 있으면 첫 블록의 질문 — 연속 공백(스페이스·탭·줄바꿈)을 한 칸으로 줄인
    /// 한 줄. 아니면 nil. 열린 카드(§7 `roomAnswer`)가 앞선다 — 호출 쪽이 카드를 먼저 본다. 답하면 다음 저장 글이 생겨 nil 이 된다.
    public static func roomAsk(_ records: [MessageRecord], roster: AgentRoster, myDevice: DeviceID,
                               serviceActors: Set<String> = []) -> String? {
        guard let last = records.last(where: { $0.kind == .text || $0.kind.isFile }),
              last.kind == .text, !last.isMine(device: myDevice),
              roster.isAgent(last) || serviceActors.contains(last.senderActor) else { return nil }
        for block in AgentMarkdown.parse(AgentSkills.split(last.body).body) {
            guard case .ask(let text) = block else { continue }
            // 첫 「직접 답변」 블록만 본다(웹 `find`) — 그 글이 비면 뒤 블록으로 넘어가지 않고 nil.
            let flat = text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).joined(separator: " ")
            return flat.isEmpty ? nil : flat
        }
        return nil
    }

    /// 방의 열린 「내 차례」 하나(리디자인 4차 1b · #954 조각 ④ — 웹 `openTurn` 과 같은 답). 카드·도크가 함께 쓴다.
    public enum Turn: Equatable {
        /// 열린 선택 카드(§7 `roomAnswer` 요약 — 대표 항목 = 첫 권장, 없으면 1번).
        case choice(seq: Int64, answer: RoomAnswer)
        /// 직접 답변 줄(§7.1 `roomAsk` — 첫 질문 한 줄).
        case ask(seq: Int64, question: String)

        /// 그 차례를 낸 글(방의 마지막 저장 메시지) seq.
        public var seq: Int64 {
            switch self {
            case .choice(let seq, _): return seq
            case .ask(let seq, _): return seq
            }
        }
    }

    /// 새 판정은 없다: 열린 카드(§7 `roomAnswer`)가 먼저, 없으면 직접 답변(§7.1 `roomAsk`). 둘 다 마지막 저장 글(글·첨부,
    /// 시스템 줄·복호화 실패 제외)에만 생기므로 방당 많아야 하나다. 없으면 nil.
    public static func openTurn(_ records: [MessageRecord], roster: AgentRoster, myDevice: DeviceID,
                                serviceActors: Set<String> = []) -> Turn? {
        guard let last = records.last(where: { $0.kind == .text || $0.kind.isFile }) else { return nil }
        if let answer = roomAnswer(records, roster: roster, myDevice: myDevice, serviceActors: serviceActors) {
            return .choice(seq: last.seq, answer: answer)
        }
        if let question = roomAsk(records, roster: roster, myDevice: myDevice, serviceActors: serviceActors) {
            return .ask(seq: last.seq, question: question)
        }
        return nil
    }

    /// 선택지 글 seq → 상태(`cards` 의 상태만).
    public static func states(_ records: [MessageRecord], roster: AgentRoster, myDevice: DeviceID,
                              serviceActors: Set<String> = []) -> [Int64: State] {
        cards(records, roster: roster, myDevice: myDevice, serviceActors: serviceActors).mapValues(\.state)
    }

    // MARK: - 줄 단위 도우미

    /// `\r\n` → `\n` 후 `\n` 으로 나눈다(스칼라 단위 — Swift 는 `\r\n` 을 한 글자로 본다).
    static func splitLines(_ text: String) -> [[Unicode.Scalar]] {
        var lines: [[Unicode.Scalar]] = []
        var current: [Unicode.Scalar] = []
        let scalars = Array(text.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let s = scalars[i]
            if s == "\r", i + 1 < scalars.count, scalars[i + 1] == "\n" {
                i += 1
                continue
            }
            if s == "\n" {
                lines.append(current)
                current = []
            } else {
                current.append(s)
            }
            i += 1
        }
        lines.append(current)
        return lines
    }

    static func isSpaceOrTab(_ s: Unicode.Scalar) -> Bool { s == " " || s == "\t" }

    /// 규격의 공백(`\s`) = 스페이스·탭·줄바꿈.
    static func isSpaceOrNewline(_ s: Unicode.Scalar) -> Bool { s == " " || s == "\t" || s == "\n" }

    static func digitValue(_ s: Unicode.Scalar) -> Int? {
        guard s.value >= 0x30, s.value <= 0x39 else { return nil }
        return Int(s.value - 0x30)
    }

    /// 공백뿐인 줄(빈 줄 포함).
    static func isBlank(_ line: [Unicode.Scalar]) -> Bool { line.allSatisfy(isSpaceOrNewline) }

    /// 들여쓴 줄: 공백 2칸 이상 또는 탭으로 시작.
    static func isIndented(_ line: [Unicode.Scalar]) -> Bool {
        if line.first == "\t" { return true }
        return line.count >= 2 && line[0] == " " && line[1] == " "
    }

    /// 왼쪽 공백을 뺀 줄이 ``` 로 시작한다.
    static func isFenceLine(_ line: [Unicode.Scalar]) -> Bool {
        let rest = line.drop(while: isSpaceOrTab)
        return rest.count >= 3 && rest.prefix(3).allSatisfy { $0 == "`" }
    }

    /// 항목 줄 `^ {0,3}([0-9]{1,2})[.)][ \t]+(\S.*)$` → (번호, 마커 뒤 글).
    static func itemLine(_ line: [Unicode.Scalar]) -> (number: Int, rest: [Unicode.Scalar])? {
        var i = 0
        while i < line.count, line[i] == " " { i += 1 }
        guard i <= 3 else { return nil }
        var value = 0
        var digits = 0
        while i < line.count, let d = digitValue(line[i]) {
            if digits < 2 { value = value * 10 + d }   // 3자리 이상은 어차피 항목이 아니다(긴 숫자열 넘침 방지)
            digits += 1
            i += 1
        }
        guard digits >= 1, digits <= 2 else { return nil }
        guard i < line.count, line[i] == "." || line[i] == ")" else { return nil }
        i += 1
        var gap = 0
        while i < line.count, isSpaceOrTab(line[i]) { i += 1; gap += 1 }
        guard gap >= 1, i < line.count else { return nil }   // 그 다음 글자는 공백이 아니다(\S)
        return (number: value, rest: Array(line[i...]))
    }

    /// 라벨: `**`·`__`·`` ` `` 를 지우고(왼쪽부터 한 번 훑기), 연속 공백 → 한 칸, 양끝 공백 제거.
    static func cleanLabel(_ raw: [Unicode.Scalar]) -> String {
        var stripped: [Unicode.Scalar] = []
        var i = 0
        while i < raw.count {
            let s = raw[i]
            if i + 1 < raw.count, (s == "*" && raw[i + 1] == "*") || (s == "_" && raw[i + 1] == "_") {
                i += 2
                continue
            }
            if s == "`" {
                i += 1
                continue
            }
            stripped.append(s)
            i += 1
        }
        var out = String.UnicodeScalarView()
        var pendingSpace = false
        for s in stripped {
            if isSpaceOrNewline(s) {
                pendingSpace = !out.isEmpty
            } else {
                if pendingSpace { out.append(" ") }
                pendingSpace = false
                out.append(s)
            }
        }
        return String(out)
    }

    // MARK: - 권장

    static func scalarsContain(_ hay: [Unicode.Scalar], _ needle: [Unicode.Scalar]) -> Bool {
        guard !needle.isEmpty else { return true }
        guard hay.count >= needle.count else { return false }
        for start in 0...(hay.count - needle.count) {
            var match = true
            for k in 0..<needle.count where hay[start + k] != needle[k] {
                match = false
                break
            }
            if match { return true }
        }
        return false
    }

    /// 권장 접두(§1.7, #876): §1.6 으로 정리한 라벨이 이 글자로 **시작**할 때만 권장이다.
    static let recommendedPrefix = Array("(권장)".unicodeScalars)

    /// 권장 번호 모두(§1.7, #876): 라벨이 `(권장)` 으로 시작하는 항목 — 오름차순·중복 없음, 없으면 빈 배열.
    /// 접두 `N. (권장) …` 만 권장이다. 라벨 중간·끝의 `권장`(「권장하지 않음」·「비권장」·옛 접미 `… (권장)`)과
    /// 본문의 `권장 N번` 은 보지 않는다 — 알약은 언제나 라벨 앞의 `(권장)` 과 같이 다닌다.
    static func recommendedNumberList(items: [Item]) -> [Int] {
        // items 는 1..k 오름차순이라 거르기만 하면 오름차순·중복 없음이다. 스칼라로 비교한다(웹·Android 의 접두 비교와 같게).
        items.filter { Array($0.label.unicodeScalars).starts(with: recommendedPrefix) }.map(\.number)
    }

    /// 권장 번호: 권장 번호 모두의 첫 번호, 없으면 nil(옛 필드 — 하위 호환).
    static func recommendedNumber(items: [Item]) -> Int? {
        recommendedNumberList(items: items).first
    }
}
