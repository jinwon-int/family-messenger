// 그룹방 호출어 지목 판정(#940 · #790) — 표시 전용(내 말풍선의 부른 이름과 「하람에게」, 앱 `CalledAgents`). 화면 없이 테스트하는 순수 로직
// (Linux `swift test`).
//
// 그룹방에서는 오너가 이름을 부른 에이전트만 답한다(봇 `bot/src/mention.rs`). 화면이 "누가 불렸는가"를 말할 때 봇과 다른
// 답을 내지 않도록 같은 규칙을 그대로 옮겼고, 같은 공용 벡터(`tests/fixtures/mention-vectors.json`)로 검증한다
// (웹 `hande/mention.js` · 안드로이드 `Mention.kt` 도 같다). 클라이언트는 판정만 한다 — 답하지 않는다.
//
// 규칙: 호출어 앞에 글자·숫자가 붙지 않고, 뒤가 끝·비문자(공백·구두점·이모지)이거나 조사 최대 2개 뒤 끝·비문자.
// `대교야` · `@대교,` · `대교님은` · `대교✴️` = 지목, `인대교` · `대교통` = 아님. ASCII 는 대소문자 무시.
import Foundation

public enum Mention {
    /// 호출어 뒤에 겹칠 수 있는 조사 수(`대교님은` = 님 + 은).
    static let particleChainMax = 2

    /// 긴 것부터 — `이랑` 이 `이` 보다, `께서` 가 `께` 보다 먼저 맞는다(봇과 같은 순서).
    static let particles: [[Unicode.Scalar]] = [
        "께서", "에게", "한테", "이랑", "하고", "부터", "까지", "야", "아", "은", "는", "이", "가", "을", "를", "도", "님", "씨", "의",
        "랑", "와", "과", "께", "만", "요",
    ].map { (particle: String) in Array(particle.unicodeScalars) }

    /// 유니코드 스칼라 배열, ASCII 대문자만 소문자로(봇 `to_ascii_lowercase`).
    static func fold(_ text: String) -> [Unicode.Scalar] {
        text.unicodeScalars.map { (scalar: Unicode.Scalar) -> Unicode.Scalar in
            if scalar.value >= 0x41, scalar.value <= 0x5A, let lower = Unicode.Scalar(scalar.value + 0x20) { return lower }
            return scalar
        }
    }

    /// Rust `char::is_alphanumeric` 과 같은 범위: Alphabetic 이거나 숫자(Nd · Nl · No).
    static func isAlnum(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isAlphabetic { return true }
        switch scalar.properties.generalCategory {
        case .decimalNumber, .letterNumber, .otherNumber: return true
        default: return false
        }
    }

    static func starts(_ hay: [Unicode.Scalar], at: Int, with needle: [Unicode.Scalar]) -> Bool {
        guard at + needle.count <= hay.count else { return false }
        for i in 0..<needle.count where hay[at + i] != needle[i] { return false }
        return true
    }

    static func atBoundary(_ hay: [Unicode.Scalar], _ index: Int) -> Bool { index >= hay.count || !isAlnum(hay[index]) }

    /// 호출어 바로 뒤(`at`)에서 이름이 끝나는가: 끝·비문자이거나, 조사 사슬(최대 2개) 뒤가 그렇다.
    static func boundaryAfter(_ hay: [Unicode.Scalar], at: Int) -> Bool {
        if atBoundary(hay, at) { return true }
        var pos = at
        for _ in 0..<particleChainMax {
            var matched: [Unicode.Scalar]?
            for particle in particles where starts(hay, at: pos, with: particle) {
                matched = particle
                break
            }
            guard let particle = matched else { return false }
            pos += particle.count
            if atBoundary(hay, pos) { return true }
        }
        return false
    }

    /// 이름이 불린 자리 하나.
    public struct Match: Equatable {
        /// 원문에서 부른 이름의 자리. 뒤에 붙은 조사는 들지 않는다.
        public let range: Range<String.Index>
        /// 넘겨받은 호출어 그대로(대소문자를 접지 않은 것).
        public let word: String

        public init(range: Range<String.Index>, word: String) {
            self.range = range
            self.word = word
        }
    }

    /// `text` 에서 호출어가 이름으로 쓰인 자리 — 앞에서부터, 겹치지 않게(같은 자리면 긴 호출어). 화면이 부른 이름에 표지를 붙일 때 쓴다
    /// (웹 `mentionRanges`).
    public static func matches(_ text: String, wakeWords: [String]) -> [Match] {
        let hay = fold(text)
        let words = wakeWords.map { (word: $0, needle: fold($0)) }
            .filter { !$0.needle.isEmpty && $0.needle.count <= hay.count }
            .sorted { $0.needle.count > $1.needle.count }
        guard !words.isEmpty else { return [] }
        // `fold` 는 스칼라 수를 바꾸지 않으므로 hay 의 번호가 곧 원문의 스칼라 번호다.
        let positions = Array(text.unicodeScalars.indices) + [text.unicodeScalars.endIndex]
        var out: [Match] = []
        var i = 0
        while i < hay.count {
            let hit = words.first {
                starts(hay, at: i, with: $0.needle) && (i == 0 || !isAlnum(hay[i - 1])) && boundaryAfter(hay, at: i + $0.needle.count)
            }
            guard let hit else {
                i += 1
                continue
            }
            out.append(Match(range: positions[i]..<positions[i + hit.needle.count], word: hit.word))
            i += hit.needle.count
        }
        return out
    }

    /// `text` 가 `wakeWords` 중 하나라도 지목하는가.
    public static func isMentioned(_ text: String, wakeWords: [String]) -> Bool { !matches(text, wakeWords: wakeWords).isEmpty }
}
