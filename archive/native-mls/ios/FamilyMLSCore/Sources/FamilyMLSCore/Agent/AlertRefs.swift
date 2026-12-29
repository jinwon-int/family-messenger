// alert-refs-v1(archive/native-mls/ALERT-REFS-V1.md, 오너 요청 2026-11-07) — 플릿 알림의 `#번호` 를 눌러 원래 알림으로 이동.
// 판정은 세 앱 공통(공유 벡터 tests/fixtures/alert-refs-vectors.json). 유니코드 스칼라 단위로 훑는다(라벨 40 = 코드 포인트).
import Foundation

public enum AlertRefs {
    /// 플릿 알림 봇 actor(기기 `fleet-bot`). 링크는 이 봇의 글에만.
    public static let fleetActor = "fleet"
    /// 앱 안 이동용 링크 주소(`hande-alert://<번호>`) — 시스템으로 넘기지 않고 방 화면이 가로챈다.
    public static let scheme = "hande-alert"

    /// 참조 하나: 번호와 글 안 위치(유니코드 스칼라 offset, `#` 포함 [start, end)).
    public struct Ref: Equatable {
        public let id: String
        public let start: Int
        public let end: Int
    }

    public struct Parsed: Equatable {
        public let selfID: String?
        public let refs: [Ref]
    }

    static func isIDChar(_ c: Unicode.Scalar) -> Bool { (c >= "0" && c <= "9") || (c >= "a" && c <= "z") }
    static func isWord(_ c: Unicode.Scalar) -> Bool { (c >= "0" && c <= "9") || (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || c == "_" }

    /// s[i] 에서 시작하는 번호(§1 경계 규칙)면 6자, 아니면 nil.
    static func id(at i: Int, in s: [Unicode.Scalar]) -> String? {
        guard i < s.count, s[i] == "#" else { return nil }
        if i > 0, isWord(s[i - 1]) || s[i - 1] == "#" { return nil }
        guard i + 7 <= s.count else { return nil }
        let body = s[(i + 1)..<(i + 7)]
        guard body.allSatisfy(isIDChar) else { return nil }
        if i + 7 < s.count, isWord(s[i + 7]) { return nil }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: body)
        return String(view)
    }

    /// `[라벨] ` 접두(라벨 1~40 스칼라, `]`·줄바꿈 없음)의 길이, 없으면 0.
    static func labelLength(_ s: [Unicode.Scalar]) -> Int {
        guard s.first == "[" else { return 0 }
        var i = 1
        while i < s.count, i <= 41, s[i] != "]", s[i] != "\n" { i += 1 }
        let label = i - 1
        guard (1...40).contains(label), i + 1 < s.count, s[i] == "]", s[i + 1] == " " else { return 0 }
        return i + 2
    }

    public static func parse(_ text: String) -> Parsed {
        let s = Array(text.unicodeScalars)
        guard !s.isEmpty else { return Parsed(selfID: nil, refs: []) }
        let at = labelLength(s)
        var selfID: String?
        if let own = id(at: at, in: s), at + 7 == s.count || s[at + 7] == " " || s[at + 7] == "\n" { selfID = own }
        var refs: [Ref] = []
        var i = 0
        while i < s.count {
            if selfID != nil, i == at { i += 7; continue }
            if let ref = id(at: i, in: s), ref != selfID {
                refs.append(Ref(id: ref, start: i, end: i + 7))
                i += 7
                continue
            }
            i += 1
        }
        return Parsed(selfID: selfID, refs: refs)
    }

    // MARK: 보고서 카드 (ALERT-REFS-V1 §3, 오너 요청 2026-12-07 — 웹 alert-refs.js `isNodeAlert` · `alertShareText`, 공유 벡터 `nodeAlert` · `shareText`)

    /// 노드가 보낸 알림인가 — `[노드 이름] #번호` 머리로 시작하는 글(ccc-node 수신기가 붙인다).
    /// 릴레이가 만든 글(회신 확인 · 재통지 · 다이제스트)은 라벨 없이 번호로 시작하므로 여기에 들지 않는다.
    public static func isNodeAlert(_ text: String) -> Bool {
        labelLength(Array(text.unicodeScalars)) > 0 && parse(text).selfID != nil
    }

    /// 릴레이가 action/critical 알림 끝에 붙이는 ok/hold 선택지 블록(ccc-node `fleet_alerts_outbox.reply_choices`) — 번호 둘이 같아야 한다.
    /// 웹 `REPLY_BLOCK` 과 같은 식. 끝은 `\z`(글의 맨 끝)로 쓴다 — ICU 의 `$` 는 마지막 줄바꿈 글자(`\r` 등) 앞에서도 맞아 JS 의 `$` 와 다르다.
    private static let replyBlock = try! NSRegularExpression(
        pattern: "\\n+\\[답변 필요\\][^\\n]*\\n1\\. ok ([0-9a-z]{6})\\n2\\. hold \\1[ \\t\\n]*\\z")

    /// JS `String.prototype.trim` 이 떼는 글자(WhiteSpace + LineTerminator) — 「남는 글이 없다」 판정을 웹과 같게.
    static func isBlank(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: return true
        default: return false
        }
    }

    /// 플릿 알림을 「복사」·「공유」할 때 쓰는 글: 끝의 ok/hold 선택지 블록을 뗀다 — 그 답은 플릿 알림 방에서만 뜻이 있다.
    /// 블록이 없으면 글 그대로, 블록을 떼고 남는 글이 없으면(블록뿐) 글 그대로.
    public static func shareText(_ text: String) -> String {
        let whole = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = replyBlock.firstMatch(in: text, range: whole) else { return text }
        // 블록은 글 끝까지다 — 그 앞만 남긴다. UTF-16 자리로 자른다: `\r` 바로 뒤 `\n` 에서 시작하는 블록은 글자(`\r\n` 한 덩어리) 경계가 아니다.
        let cut = String(decoding: text.utf16.prefix(match.range.location), as: UTF16.self)
        return cut.unicodeScalars.allSatisfy(isBlank) ? text : cut
    }

    // MARK: 카드(AGENT-CHOICES-V1 §11, #1269 — 웹 alert-refs.js `alertCardId` · `alertReply` · `alertCloses`, 공유 벡터 `cardId` · `reply` · `closes`)

    private static func groups(_ regex: NSRegularExpression, _ text: String) -> [String]? {
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) else { return nil }
        let whole = NSString(string: text)
        return (1..<match.numberOfRanges).map { whole.substring(with: match.range(at: $0)) }
    }

    /// 글 끝의 ok/hold 선택지 블록이 가리키는 알림 번호, 블록이 없으면 nil. 재통지는 원래 알림의 번호를 싣는다.
    public static func cardID(_ text: String) -> String? { groups(replyBlock, text)?.first }

    /// 알림 번호와 카드의 선택지 번호(1 ok · 2 hold). 「해결된 알림」은 번호 없이 닫는다(nil).
    public struct Answer: Equatable {
        public let id: String
        public let number: Int?

        public init(id: String, number: Int?) {
            self.id = id
            self.number = number
        }
    }

    /// 릴레이 회신 판정(ccc-node `fleet_alerts_reply.REPLY_RE`)과 같은 꼴 — 카드 답 `1. ok <번호>` 와 손으로 친 `ok <번호>`.
    private static let replyLine = try! NSRegularExpression(
        pattern: "\\A[ \\t\\r\\n]*(?:[0-9]{1,2}[.)][ \\t]+)?(?:\\((?:권장|recommended)\\)[ \\t]+)?(ok|hold)[ \\t\\r\\n]+#?([0-9a-z]{6})[ \\t\\r\\n]*\\z",
        options: [.caseInsensitive])

    public static func reply(_ text: String) -> Answer? {
        guard let found = groups(replyLine, text) else { return nil }
        return Answer(id: found[1].lowercased(), number: found[0].lowercased() == "ok" ? 1 : 2)
    }

    private static let receipt = try! NSRegularExpression(pattern: "\\A#[0-9a-z]{6} (?:✅|⏸) #([0-9a-z]{6}) (ok|hold) 접수 ")
    private static let resolved = try! NSRegularExpression(pattern: "\\A해결된 알림: (#[0-9a-z]{6}(?:, #[0-9a-z]{6})*)\\z")

    /// 알림 봇의 글이 닫는 알림들: 회신 접수 글(다른 곳에서 답한 것)과 「해결된 알림: #번호, #번호」 줄. 없으면 빈 목록.
    public static func closes(_ text: String) -> [Answer] {
        if let found = groups(receipt, text) { return [Answer(id: found[0], number: found[1] == "ok" ? 1 : 2)] }
        guard text.contains("해결된 알림: ") else { return [] }
        return text.components(separatedBy: "\n").flatMap { line in
            (groups(resolved, line)?.first ?? "").components(separatedBy: ", ").filter { !$0.isEmpty }
                .map { Answer(id: String($0.dropFirst()), number: nil) }
        }
    }

    public static func url(for id: String) -> URL? { URL(string: "\(scheme)://\(id)") }

    /// `hande-alert://<번호>` → 번호(형식이 맞을 때만).
    public static func id(from url: URL) -> String? {
        guard url.scheme == scheme, let host = url.host, host.unicodeScalars.count == 6,
              host.unicodeScalars.allSatisfy(isIDChar) else { return nil }
        return host
    }

    /// 이동 대상 seq: records(seq 오름차순) 중 플릿 알림 봇 글로 자기 번호가 id 인 가장 최근 것. 누른 글(`from`)은 뺀다.
    public static func target(id: String, in records: [MessageRecord], from: Int64? = nil) -> Int64? {
        for record in records.reversed() where record.kind == .text && record.seq != from && record.senderActor == fleetActor {
            if parse(record.body).selfID == id { return record.seq }
        }
        return nil
    }
}
