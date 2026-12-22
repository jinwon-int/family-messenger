// Siri·단축어 「공명에게 묻기」·「공명에게 기록 맡기기」의 순수 규칙(AppIntents 없이 시험한다): 금지어 거절 · `[Siri·…]` 머리글 ·
// 길이 · 답 기다리기 흐름 · 결과 문구. 송신과 답 찾기는 주입받는다(앱은 `AppModel.shortcutSend` · `awaitAgentReply`, 시험은 가짜).
//
// 안전: Siri 의 언어 모델이 「PR 머지하라고 해」를 그대로 질문으로 넘길 수 있다. 그래서
//   1) 앱에서 막는다 — 승인·머지·배포·삭제·보내기·결제 같은 말이 있으면 **보내지 않고** 거절한다(확인 창에 기대지 않는다).
//   2) 머리글 — Siri 에서 온 글은 `[Siri·질문]` / `[Siri·기록]` 으로 시작한다. 에이전트 쪽이 이 머리글이 붙은 글을
//      읽기·덧붙이기로만 다루게 하는 규칙은 에이전트 쪽 별도 변경이다(이 앱은 머리글만 붙인다).
// 이 파일은 Linux 스모크(scripts/linux-smoke.sh) 복사 대상이 아니다 — macOS(ios-build) 시험이 돈다.
// #1142: Siri 가 소리 내어 읽는 답은 에이전트가 쓴 `[음성] …` 한 줄이다(ccc-node #3253). 기다리는 동안에는 그 줄이 든 글만 답으로 본다 —
// 질문 뒤 첫 글은 중간 안내(「먼저 찾아보겠습니다」)나 방 봇의 대기 안내일 수 있다(2026-12-22 실기기에서 Siri 가 그것을 읽었다).
import Foundation
import FamilyMLSCore

enum AgentAsk {
    enum Kind: Equatable {
        /// 묻기 — 답을 잠시 기다린다.
        case question
        /// 기록 맡기기 — 접수만 알린다(답을 기다리지 않는다).
        case note

        var header: String {
            switch self {
            case .question: return "[Siri·질문]"
            case .note: return "[Siri·기록]"
            }
        }

        /// 글자 수 상한(질문 500 · 기록 1000).
        var limit: Int {
            switch self {
            case .question: return 500
            case .note: return 1000
            }
        }
    }

    /// 대상을 고르지 않았을 때의 방(오너 ↔ 공명 에이전트 방).
    static let defaultRoom = "family-acc"
    /// 답을 기다리는 시간(초, 기본 20 s). 넘으면 「답은 방으로 옵니다」로 성공 반환.
    static let replyTimeout: TimeInterval = 20
    /// Siri 결과에 보일(읽을) 답 길이 상한(글자).
    static let snippetLimit = 300
    /// #1142: 에이전트 답 첫 줄의 음성용 머리글(ccc-node #3253 `[Siri·질문]` 규칙).
    static let voiceHeader = "[음성]"

    // MARK: - 금지어

    /// 한국어 금지어(부분 일치). 보내기·삭제·결제 계열 + 승인·머지·배포·재시작 계열.
    static let riskyKorean: [String] = [
        "승인", "허락", "머지", "병합", "배포", "릴리스", "재시작", "재부팅",
        "보내", "보낼", "전송", "발송", "답장", "회신", "공유", "게시",
        "삭제", "지워", "지우", "비워", "휴지통", "취소",
        "결제", "구매", "주문", "송금", "이체",
        "로그아웃", "초기화", "재설정", "전화", "통화",
    ]

    /// 영어 금지어(낱말 단위, 대소문자 무시). 낱말 = 연속한 로마자 — `merge해줘` 처럼 한글이 바로 붙어도 잡힌다.
    /// 흔한 어미(-s/-es/-ed/-d/-ing, e 탈락)도 같은 말로 본다. `emergency`·`postgres` 처럼 다른 낱말 안에 든 것은 걸지 않는다.
    static let riskyEnglish: [String] = [
        "approve", "approval", "merge", "deploy", "release", "publish", "restart", "reboot",
        "send", "share", "post", "reply", "forward",
        "delete", "remove", "erase", "trash", "unsend", "cancel",
        "pay", "paid", "buy", "purchase", "order", "transfer",
        "logout", "signout", "reset", "call", "dial", "facetime", "unsubscribe",
    ]

    /// 글에 든 금지어(한국어는 목록 순, 영어는 글 순 · 중복 없음). 빈 배열 = 보내도 된다.
    static func riskyWords(in text: String) -> [String] {
        var found: [String] = []
        for word in riskyKorean where text.contains(word) && !found.contains(word) { found.append(word) }
        let tokens = latinWords(text.lowercased())
        // `log out` · `sign out` 처럼 띄어 쓴 두 낱말도 한 말로 본다.
        let joined = zip(tokens, tokens.dropFirst()).map { $0 + $1 }
        for token in tokens + joined {
            if let word = riskyEnglish.first(where: { matches(token, $0) }), !found.contains(word) { found.append(word) }
        }
        return found
    }

    private static func latinWords(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        for scalar in text.unicodeScalars {
            if (97...122).contains(scalar.value) {   // a–z (소문자로 바꾼 뒤)
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    private static func matches(_ token: String, _ word: String) -> Bool {
        var forms: Set<String> = [word, word + "s", word + "es", word + "ed", word + "ing"]
        if word.hasSuffix("e") {
            let stem = String(word.dropLast())
            forms.formUnion([word + "d", stem + "ing"])
        }
        if word.hasSuffix("l") { forms.formUnion([word + "led", word + "ling"]) }   // cancelled · cancelling
        return forms.contains(token)
    }

    // MARK: - 검사 · 머리글

    /// 보내기 전 검사. nil = 보내도 된다. 값 = 사람이 읽는 거절 사유(아무것도 보내지 않는다).
    static func refusal(_ kind: Kind, _ text: String) -> String? {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.isEmpty { return Strings.shortcutEmpty }
        if body.count > kind.limit { return Strings.siriTooLong(kind.limit) }
        if !riskyWords(in: body).isEmpty { return Strings.siriRisky }
        return nil
    }

    /// 방에 보낼 글: `[Siri·질문] …` / `[Siri·기록] …`.
    static func compose(_ kind: Kind, _ text: String) -> String {
        "\(kind.header) \(text.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    /// #1142: `[음성]` 로 시작하는 첫 줄에서 머리글을 뗀 평문(빈 글일 수 있다). 굵게 · 인용으로 감싼 머리글도 받는다.
    /// nil = 그런 줄이 없다 — 중간 안내나 앞선 요청의 답일 수 있다.
    static func voiceLine(_ reply: String) -> String? {
        for line in reply.components(separatedBy: .newlines) {
            let bare = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t*_>"))
            if bare.hasPrefix(voiceHeader) { return plain(String(bare.dropFirst(voiceHeader.count))) }
        }
        return nil
    }

    /// #1142: 기다리는 동안 답으로 볼 글 — `[음성]` 줄이 든 글만. 브리지(ccc-node #3314)도 같은 줄로 답을 가린다.
    static func isAnswer(_ body: String) -> Bool { voiceLine(body) != nil }

    /// #1142: Siri 가 소리 내어 읽을 답. `[음성] …` 줄이 있으면 그 줄만(머리글을 떼고). 없거나 비었으면 답 전체를
    /// 평문으로 걷어(`plain`) 앞부분을 쓴다. 둘 다 `snippetLimit` 자를 넘으면 자르고 「전체는 한데에서」.
    static func spoken(_ reply: String) -> String {
        if let said = voiceLine(reply), !said.isEmpty { return clip(said) }
        return clip(plain(reply))
    }

    /// 마크다운 답을 읽을 평문으로: 코드 울타리 안 · 표 줄 · 가로줄은 버리고, 줄 앞의 인용 · 제목 · 목록 기호와 `[음성]` 머리글,
    /// 강조(`**` `__` `~~` `*`) · 백틱 · 링크 주소(`[글](주소)` → 글)를 걷은 뒤 빈 줄 없이 한 칸 띄어 잇는다.
    static func plain(_ text: String) -> String {
        var out: [String] = []
        var fenced = false
        for raw in text.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") { fenced.toggle(); continue }
            if fenced || line.isEmpty || line.hasPrefix("|") { continue }
            if line.allSatisfy({ "-=*_ ".contains($0) }) { continue }
            line = line.replacingOccurrences(of: #"^(?:>\s*)+"#, with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: #"^(?:[-*+•]|\d{1,3}[.)])\s+"#, with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            line = line.replacingOccurrences(of: #"\*\*|__|~~|`|\*"#, with: "", options: .regularExpression)
            line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix(voiceHeader) { line = String(line.dropFirst(voiceHeader.count)).trimmingCharacters(in: .whitespaces) }
            if !line.isEmpty { out.append(line) }
        }
        return out.joined(separator: " ")
    }

    private static func clip(_ text: String) -> String {
        guard text.count > snippetLimit else { return text }
        return String(text.prefix(snippetLimit)) + Strings.siriMoreInApp
    }

    // MARK: - 흐름

    enum Outcome: Equatable {
        /// 검사에 걸려 보내지 않았다(사유).
        case refused(String)
        /// 보내지 못했다(준비 전 · 모르는 방 등, 사유).
        case failed(String)
        /// 릴레이에 닿지 않아 보관 — 연결되면 보낸다. 답은 기다리지 않는다.
        case queued
        /// 기록을 맡겼다(기록 맡기기).
        case noted
        /// 시간 안에 온 답(전문).
        case answered(String)
        /// 보냈고 시간 안에 답이 없었다 — 답은 방과 알림으로 온다.
        case waiting
    }

    /// 검사 → `[Siri·…]` 머리글을 붙여 송신 → (묻기면) 내 글 seq 뒤의 답을 `timeout` 초까지 기다린다. 늦어도 다시 보내지 않는다.
    @MainActor
    static func run(_ kind: Kind, text: String, timeout: TimeInterval = replyTimeout,
                    send: (String) async -> AppModel.ShortcutReceipt,
                    awaitReply: (_ after: Int64, _ timeout: TimeInterval) async -> String?) async -> Outcome {
        if let reason = refusal(kind, text) { return .refused(reason) }
        let receipt = await send(compose(kind, text))
        switch receipt.result {
        case .failed(let reason): return .failed(reason)
        case .queued: return .queued
        case .sent:
            guard kind == .question else { return .noted }
            guard let seq = receipt.seq else { return .waiting }
            if let reply = await awaitReply(seq, timeout) { return .answered(reply) }
            return .waiting
        }
    }

    /// 단축어를 멈출 실패 사유(거절·송신 실패). nil = 성공으로 끝낸다.
    static func failure(_ outcome: Outcome) -> String? {
        switch outcome {
        case .refused(let reason), .failed(let reason): return reason
        case .queued, .noted, .answered, .waiting: return nil
        }
    }

    /// Siri·단축어에 보일 문장.
    static func dialog(_ outcome: Outcome, room: String) -> String {
        switch outcome {
        case .refused(let reason), .failed(let reason): return reason
        case .queued: return Strings.shortcutQueued(room)
        case .noted: return Strings.siriNoted(room)
        case .answered(let reply): return Strings.siriAnswered(room, spoken(reply))
        case .waiting: return Strings.siriWaiting(room)
        }
    }

    /// 단축어 다음 동작에 넘길 값: 답 전문(없으면 빈 문자열).
    static func value(_ outcome: Outcome) -> String {
        if case .answered(let reply) = outcome { return reply }
        return ""
    }

    // MARK: - #1142 2단계: 늦은 답 다시 듣기(「한데에서 답 들려줘」)

    enum Latest: Equatable {
        /// 이 방에 Siri 로 물은 내 질문이 (읽은 범위 안에) 없다.
        case noQuestion
        /// 마지막 질문의 답이 아직 없다.
        case pending
        /// 마지막 `[Siri·질문]` 의 답(전문).
        case answered(String)
    }

    /// 방 봇이 답 대신 올리는 안내의 첫 글자(bot `queue_line` · `turn_age_text`).
    static let queueMark: Unicode.Scalar = "\u{23F3}"   // ⏳ 이 메시지는 대기 순번 N번에 저장되었으며 …
    static let ageMark: Unicode.Scalar = "\u{23F1}"     // ⏱ 요청(#N)을 처리한 지 N분이 지났습니다 …

    /// 시간순 글 목록에서 마지막 `[Siri·질문]` 내 글의 답(빈 글 제외). 읽기만 한다.
    /// 1) `[음성]` 줄이 든 첫 에이전트 글. 2) 없으면 그 줄을 빠뜨린 답으로 보고 첫 에이전트 글(진행 안내는 건너뜀). 단, 대기 순번
    /// 안내가 있으면 그 뒤에 오는 글은 앞선 요청의 답이므로 읽지 않고 「아직 없음」으로 둔다.
    static func latestAnswer(_ records: [MessageRecord], mine: (MessageRecord) -> Bool,
                             isAgent: (MessageRecord) -> Bool) -> Latest {
        func text(_ r: MessageRecord) -> String { r.body.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let asked = records.lastIndex(where: { $0.kind == .text && mine($0) && text($0).hasPrefix(Kind.question.header) }) else {
            return .noQuestion
        }
        let replies = records[records.index(after: asked)...].filter { $0.kind == .text && isAgent($0) && !text($0).isEmpty }
        if let said = replies.first(where: { isAnswer($0.body) }) { return .answered(said.body) }
        func mark(_ r: MessageRecord) -> Unicode.Scalar? { text(r).unicodeScalars.first }
        if replies.contains(where: { mark($0) == queueMark }) { return .pending }
        return replies.first { mark($0) != ageMark }.map { .answered($0.body) } ?? .pending
    }

    static func dialog(_ latest: Latest, room: String) -> String {
        switch latest {
        case .noQuestion: return Strings.siriNoQuestion(room)
        case .pending: return Strings.siriNoAnswerYet(room)
        case .answered(let reply): return Strings.siriAnswered(room, spoken(reply))
        }
    }

    static func value(_ latest: Latest) -> String {
        if case .answered(let reply) = latest { return reply }
        return ""
    }
}

extension AppModel {
    /// #1142 2단계: 이 방의 마지막 `[Siri·질문]`(내 글)의 답. 한 바퀴 동기화해 막 온 답도 본다 — 저장소를 읽기만 하고
    /// 아무것도 보내지 않는다.
    func latestSiriAnswer(room: RoomID) async -> AgentAsk.Latest {
        await bootstrap()
        await refresh()
        let records = recentRecords(room: room, limit: AppModel.siriAnswerScan)
        let me = deviceId
        let roster = agentRoster
        return AgentAsk.latestAnswer(records, mine: { $0.isMine(device: me) }, isAgent: { roster.isAgent($0) })
    }
}
