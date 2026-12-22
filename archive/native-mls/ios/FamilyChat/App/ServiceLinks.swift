// 말풍선의 링크(웹 web/hande/service-links.js · Android core/TextLinks.kt 와 같은 규칙).
// - 에이전트 · 사람(내 글 포함) 말풍선: 호스트 제한 없는 `agentLinks` — http·https 주소면 링크(에이전트 오너 2026-11-16, 사람 #1033 오너
//   2026-12-11 「가족끼리 쓰는 채팅」). 평문은 `anyAttributed`, 서식 글은 Views/MarkdownViews.swift InlineMarkdown.
// - 서비스 봇(알림 전용 — 카드 · 번개장터 알림은 문자 · 모르는 판매자 글을 옮긴다): 허용 호스트의 https 주소만(`links(in:hosts:)`).
//   #690 계약 v2: 허용 호스트 = 인스타그램 + 릴레이 `GET /v2/preview/sites`(`PreviewSites`, AppModel 이 세션당 한 번 받아 메모리에 둔다)의
//   **모든 사이트 hosts 합집합**(`serviceHosts`). 받기 전·실패·404 는 내장 폴백(`PreviewSites.fallback` = v1: x.com 계열만).
//   http·다른 호스트·사용자 정보·포트가 붙은 주소는 글 그대로.
//   #1162 open 모드(사이트 목록 `"open": true` → `PreviewSites.isOpen`): 호스트 조건만 「목록」→「평범한 호스트 이름 아무거나」
//   (`PreviewSites.isOpenHost`, 인자 `open:`) — https · 사용자 정보/포트 없음은 그대로.
// - 미리보기 카드 대상(`previewTarget`)은 말풍선 종류와 상관없이 사이트 목록의 호스트만 — 릴레이가 받아 오는 주소라 목록으로 좁힌다.
//   open 모드에서만 말풍선의 첫 링크(평범한 호스트 이름의 https) — 일반 페이지 수집·주소 검사는 릴레이가 한다.
import Foundation
import FamilyMLSCore

enum ServiceLinks {
    /// v1(#683) x.com 계열 호스트 = 폴백 목록의 링크 호스트.
    static let xHosts: Set<String> = PreviewSites.xHosts
    /// 서비스 봇 전용 추가 호스트 — 인스타그램 새 글 알림(`insta` 봇).
    static let instagramHosts: Set<String> = ["instagram.com", "www.instagram.com"]
    /// 폴백 목록일 때 서비스 봇 말풍선의 호스트(인스타그램 + x.com 계열).
    static let hosts: Set<String> = serviceHosts(.fallback)

    /// 서비스 봇 말풍선에서 링크로 바꿀 호스트 = 인스타그램 + 모든 사이트 hosts.
    static func serviceHosts(_ sites: PreviewSites) -> Set<String> { instagramHosts.union(sites.linkHosts) }

    private static let candidate = try! NSRegularExpression(pattern: "https://[^\\s<>\"'`]+")
    /// 주소 끝에 붙은 문장부호 — 문장의 일부일 때가 많아 링크에서 뺀다.
    private static let trailing = Set<Character>(".,!?;:)]}'\"…")

    /// `https://…` 한 덩어리가 허용 링크면 그 URL, 아니면 nil.
    /// `open`(#1162 open 모드): `hosts` 밖이어도 평범한 호스트 이름(`PreviewSites.isOpenHost`)이면 허용 — 나머지 조건은 같다.
    static func allowedURL(_ text: String, hosts: Set<String> = ServiceLinks.hosts, open: Bool = false) -> URL? {
        guard let parts = URLComponents(string: text),
              parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.port == nil,
              // `encodedHost`: 퓨니코드(`xn--…`) 그대로 — `host` 는 한글 등으로 풀어 돌려준다(#1162).
              let host = parts.encodedHost?.lowercased(), hosts.contains(host) || (open && PreviewSites.isOpenHost(host)),
              let url = parts.url
        else { return nil }
        return url
    }

    /// 글 속 허용 링크의 위치(NSRange, UTF-16)와 URL. 앞에서부터, 겹치지 않게.
    static func links(in text: String, hosts: Set<String> = ServiceLinks.hosts, open: Bool = false) -> [(range: NSRange, url: URL)] {
        let whole = NSRange(text.startIndex..<text.endIndex, in: text)
        var found: [(range: NSRange, url: URL)] = []
        for match in candidate.matches(in: text, range: whole) {
            guard var range = Range(match.range, in: text) else { continue }
            while range.lowerBound < range.upperBound, trailing.contains(text[text.index(before: range.upperBound)]) {
                range = range.lowerBound..<text.index(before: range.upperBound)
            }
            guard range.lowerBound < range.upperBound, let url = allowedURL(String(text[range]), hosts: hosts, open: open) else { continue }
            found.append((NSRange(range, in: text), url))
        }
        return found
    }

    // MARK: 에이전트 · 사람 말풍선 링크 (오너 2026-11-16 「에이전트가 주는 url 은 어떤 주소든 링크로」, 사람 #1033)
    // 호스트 목록 없이 http·https 주소면 모두 링크(포트 허용 — 노드 내부 주소 `http://100.x.y.z:8080` 같은 것).
    // 사용자 정보가 붙은 주소(`https://id@host`)도 링크(오너 2026-11-16 「말 그대로 어떤 주소든」). 막는 것은 다른 스킴(후보 정규식이
    // http(s) 만 잡는다)과 호스트 없는 주소뿐.
    // 웹 service-links.js `agentLinkParts` · Android `TextLinks.agentLinks` 와 같은 규칙·같은 테스트 벡터.

    /// 에이전트 글의 주소 후보. 한국어 글에서 주소를 감싸는 낫표·괄호(「」『』【】〈〉《》（）)에서 끊는다.
    private static let agentCandidate = try! NSRegularExpression(pattern: "https?://[^\\s<>\"'`「」『』【】〈〉《》（）]+", options: [.caseInsensitive])
    /// 에이전트 주소 끝에서 떼어 낼 문장부호 — 사람 말풍선 규칙 + 한국어 마침표·쉼표.
    private static let agentTrailing = trailing.union(["。", "、", "，"])

    /// 에이전트 글의 `http(s)://…` 한 덩어리가 열 수 있는 주소면 그 URL, 아니면 nil(호스트 제한 없음).
    static func agentURL(_ text: String) -> URL? {
        guard let parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = parts.host, !host.isEmpty,
              let url = parts.url
        else { return nil }
        return url
    }

    /// 에이전트 글 속 링크의 위치(NSRange, UTF-16)와 URL. 앞에서부터, 겹치지 않게.
    /// 끝 문장부호는 빼되 `)` 는 주소 안에 짝이 되는 `(` 가 있으면 남긴다(위키백과 `Foo_(bar)`).
    static func agentLinks(in text: String) -> [(range: NSRange, url: URL)] {
        let whole = NSRange(text.startIndex..<text.endIndex, in: text)
        var found: [(range: NSRange, url: URL)] = []
        for match in agentCandidate.matches(in: text, range: whole) {
            guard var range = Range(match.range, in: text) else { continue }
            while range.lowerBound < range.upperBound {
                let last = text[text.index(before: range.upperBound)]
                guard agentTrailing.contains(last) else { break }
                if last == ")" {
                    let head = text[range]
                    if head.filter({ $0 == "(" }).count >= head.filter({ $0 == ")" }).count { break }
                }
                range = range.lowerBound..<text.index(before: range.upperBound)
            }
            guard range.lowerBound < range.upperBound, let url = agentURL(String(text[range])) else { continue }
            found.append((NSRange(range, in: text), url))
        }
        return found
    }

    /// 사람 말풍선의 평문(서식 없는 글) — 글 속 http·https 주소면 호스트와 상관없이 링크 + 밑줄(#1033, 아래 `attributed` 와 같은 모양).
    static func anyAttributed(_ text: String) -> AttributedString {
        var value = AttributedString(text)
        for link in agentLinks(in: text) {
            guard let range = Range(link.range, in: value) else { continue }
            value[range].link = link.url
            value[range].underlineStyle = .single
        }
        return value
    }

    // MARK: 미리보기 카드 대상 (#690 계약 v2 클라이언트 절)

    /// 사람·서비스 봇 말풍선 글 속 사이트 목록 호스트의 https 주소 중 **preview:true 사이트에 속하는 첫 링크**. 없으면 nil(카드 없음).
    /// 사람 말풍선은 어떤 주소든 링크지만(#1033) 카드는 이 규칙대로 사이트 목록 안에서만 고른다.
    /// 경로 규칙은 릴레이가 판정한다(맞지 않으면 400 → 카드 없음, 음성 캐시). 링크만 사이트(Threads·Reuters 등)는 건너뛴다.
    /// 폴백 목록(사이트 목록을 못 받음)에서는 v1 규칙 — x.com 계열 상태 글 주소(`isStatusURL`)인 첫 링크.
    /// #1162 open 모드(`sites.isOpen`, 폴백은 언제나 false)에서는 사이트와 상관없이 **첫 링크**(https · 평범한 호스트 이름 · 사용자 정보/포트
    /// 없음) — 등록 사이트 판정과 일반 수집은 릴레이 몫. 요청·실패 처리·캐시·카드는 같다.
    static func previewTarget(in text: String, sites: PreviewSites = .fallback) -> URL? {
        if sites.isOpen { return links(in: text, hosts: sites.linkHosts, open: true).first?.url }
        let candidates = links(in: text, hosts: sites.linkHosts)
        if sites.isFallback { return candidates.first { isStatusURL($0.url) }?.url }
        return candidates.first { link in
            URLComponents(url: link.url, resolvingAgainstBaseURL: false)?.host.map(sites.isPreviewHost) ?? false
        }?.url
    }

    /// (폴백 전용) v1 릴레이 입력 규칙과 같은 경로: `/{handle}/status/{id}` 또는 `/i/web/status/{id}` — handle `[A-Za-z0-9_]{1,15}`, id 숫자 1–25자리.
    /// 그 뒤 경로(`/photo/1` 등)·쿼리는 있어도 된다(릴레이가 버린다). 호스트·스킴은 `links(in:hosts:)` 가 이미 걸렀다.
    static func isStatusURL(_ url: URL) -> Bool {
        guard let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath, path.hasPrefix("/") else { return false }
        let s = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if s.count >= 4, s[0] == "i", s[1] == "web", s[2] == "status" { return isStatusID(s[3]) }
        return s.count >= 3 && isHandle(s[0]) && s[1] == "status" && isStatusID(s[2])
    }

    private static func isHandle(_ s: String) -> Bool {
        guard (1...15).contains(s.utf8.count) else { return false }
        return s.utf8.allSatisfy { (b: UInt8) -> Bool in
            switch b {
            case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "_"):
                return true
            default:
                return false
            }
        }
    }

    private static func isStatusID(_ s: String) -> Bool {
        guard (1...25).contains(s.utf8.count) else { return false }
        return s.utf8.allSatisfy { (b: UInt8) -> Bool in UInt8(ascii: "0") <= b && b <= UInt8(ascii: "9") }
    }

    /// 말풍선 글: 허용 링크 구간에만 `.link`(누르면 시스템이 연다) + 밑줄, 나머지는 글 그대로.
    /// 링크는 색이 아니라 밑줄로 구별한다(디자인 시스템 「링크 = 밑줄(색 대신)」 · Android 와 같다). 색은 말풍선이 `.tint` 로 글자색에 맞춘다
    /// — 앱 tint(불색) 그대로면 밤 테마 내 말풍선(불색 면)에서 링크가 면에 묻혀 안 보였다.
    /// `alertRefs`(플릿 알림 봇 글): 참조 `#번호` 에 `hande-alert://<번호>` — 방 화면의 openURL 이 가로채 원래 알림으로 간다(ALERT-REFS-V1).
    /// 허용 링크와 겹치는 번호는 링크가 이긴다. `open`(#1162): `allowedURL` 과 같다 — 목록 밖이어도 평범한 호스트 이름이면 링크.
    static func attributed(_ text: String, hosts: Set<String> = ServiceLinks.hosts, open: Bool = false, alertRefs: Bool = false) -> AttributedString {
        var value = AttributedString(text)
        let found = links(in: text, hosts: hosts, open: open)
        for link in found {
            guard let range = Range(link.range, in: value) else { continue }
            value[range].link = link.url
            value[range].underlineStyle = .single
        }
        guard alertRefs else { return value }
        let scalars = text.unicodeScalars
        for ref in AlertRefs.parse(text).refs {
            let lower = scalars.index(scalars.startIndex, offsetBy: ref.start)
            let upper = scalars.index(scalars.startIndex, offsetBy: ref.end)
            let ns = NSRange(lower..<upper, in: text)
            guard !found.contains(where: { NSIntersectionRange($0.range, ns).length > 0 }),
                  let range = Range(ns, in: value), let url = AlertRefs.url(for: ref.id) else { continue }
            value[range].link = url
            value[range].underlineStyle = .single
        }
        return value
    }
}
