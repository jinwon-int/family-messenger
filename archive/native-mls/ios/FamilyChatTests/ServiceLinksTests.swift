import XCTest
import FamilyMLSCore
@testable import FamilyChat

extension PreviewSites {
    /// 이슈 #690 계약 v2 레지스트리(릴레이 `GET /v2/preview/sites` 가 줄 목록) — 앱 테스트 고정값.
    static let contractV2 = PreviewSites(sites: [
        PreviewSite(id: "x", name: "X", hosts: PreviewSites.xHosts, preview: true),
        PreviewSite(id: "youtube", name: "YouTube", hosts: ["youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be"], preview: true),
        PreviewSite(id: "naver-news", name: "네이버 뉴스", hosts: ["n.news.naver.com", "news.naver.com", "m.news.naver.com"], preview: true),
        PreviewSite(id: "wikipedia", name: "위키백과",
                    hosts: ["ko.wikipedia.org", "en.wikipedia.org", "ko.m.wikipedia.org", "en.m.wikipedia.org"], preview: true),
        PreviewSite(id: "github", name: "GitHub", hosts: ["github.com", "www.github.com"], preview: true),
        PreviewSite(id: "bbc", name: "BBC", hosts: ["bbc.com", "www.bbc.com", "bbc.co.uk", "www.bbc.co.uk"], preview: true),
        PreviewSite(id: "threads", name: "Threads", hosts: ["threads.net", "www.threads.net", "threads.com", "www.threads.com"], preview: false),
        PreviewSite(id: "reuters", name: "Reuters", hosts: ["reuters.com", "www.reuters.com"], preview: false),
    ])
    /// #1162 open 확장: 같은 목록 + 최상위 `"open": true`.
    static let contractV2Open = PreviewSites(sites: PreviewSites.contractV2.sites, isOpen: true)
}

/// 서비스 봇 말풍선 링크: https + 허용 호스트만(웹 tests/service-links.test.mjs 와 같은 사례).
final class ServiceLinksTests: XCTestCase {
    private func hrefs(_ text: String) -> [String] { ServiceLinks.links(in: text).map { $0.url.absoluteString } }

    func testInstagramLinksBecomeLinksAndTextStays() {
        let text = "• 계정 — 2건\n  - [릴스] \"첫 줄\" https://www.instagram.com/reel/AbC_1-x/\n  - [게시물] \"둘째\" https://instagram.com/p/XyZ/"
        XCTAssertEqual(hrefs(text), ["https://www.instagram.com/reel/AbC_1-x/", "https://instagram.com/p/XyZ/"])
        let attributed = ServiceLinks.attributed(text)
        XCTAssertEqual(String(attributed.characters), text)
        let linked = attributed.runs.compactMap { $0.link }.map { $0.absoluteString }
        XCTAssertEqual(linked, ["https://www.instagram.com/reel/AbC_1-x/", "https://instagram.com/p/XyZ/"])
    }

    /// 말풍선 링크는 색이 아니라 밑줄로 구별한다(디자인 시스템 「링크 = 밑줄(색 대신)」, Android `TextDecoration.Underline` 과 같다).
    /// 밤 테마 내 말풍선은 면이 불색이라, 링크를 tint(불색)로 칠하면 글자가 면에 묻혀 사라졌다.
    func testLinksAreUnderlinedAndPlainTextIsNot() {
        let text = "봐 https://x.com/someone/status/1234567890 재밌다"
        let attributed = ServiceLinks.attributed(text, hosts: ["x.com"])
        let runs = Array(attributed.runs)
        XCTAssertEqual(runs.filter { $0.link != nil }.count, 1)
        for run in runs {
            if run.link != nil {
                XCTAssertEqual(run.underlineStyle, .single)
            } else {
                XCTAssertNil(run.underlineStyle)
            }
        }
    }

    func testTrailingPunctuationIsNotPartOfTheLink() {
        XCTAssertEqual(hrefs("보기: https://www.instagram.com/p/AAA/). 끝"), ["https://www.instagram.com/p/AAA/"])
    }

    func testOtherSchemesHostsUserInfoAndPortsStayText() {
        for bad in [
            "http://www.instagram.com/p/A/",
            "https://example.com/p/A/",
            "https://instagram.com.example.com/p/A/",
            "https://evil-instagram.com/p/A/",
            "https://user:pw@www.instagram.com/p/A/",
            "https://www.instagram.com:8443/p/A/",
            "instagram.com/p/A/",
        ] {
            XCTAssertTrue(hrefs("x \(bad) y").isEmpty, bad)
            XCTAssertTrue(ServiceLinks.attributed("x \(bad) y").runs.allSatisfy { $0.link == nil }, bad)
        }
    }

    func testUppercaseHostAllowedAndPlainTextUnchanged() {
        XCTAssertNotNil(ServiceLinks.allowedURL("https://WWW.Instagram.com/p/A/"))
        XCTAssertNil(ServiceLinks.allowedURL("javascript:alert(1)"))
        XCTAssertTrue(hrefs("그냥 글").isEmpty)
        XCTAssertEqual(String(ServiceLinks.attributed("").characters), "")
    }

    // MARK: x.com 계열 (#683)

    func testXLinksInBothHostSets() {
        let text = "이거 봐 https://x.com/jack/status/20 그리고 https://twitter.com/i/web/status/1?s=20."
        for hosts in [ServiceLinks.hosts, ServiceLinks.xHosts] {
            XCTAssertEqual(ServiceLinks.links(in: text, hosts: hosts).map { $0.url.absoluteString },
                           ["https://x.com/jack/status/20", "https://twitter.com/i/web/status/1?s=20"])
            let attributed = ServiceLinks.attributed(text, hosts: hosts)
            XCTAssertEqual(String(attributed.characters), text)
        }
        for host in ["www.x.com", "mobile.x.com", "www.twitter.com", "mobile.twitter.com"] {
            XCTAssertNotNil(ServiceLinks.allowedURL("https://\(host)/a/status/1", hosts: ServiceLinks.xHosts), host)
        }
    }

    func testPersonBubbleHostsLeaveInstagramLookalikesAndHttpAsText() {
        for bad in [
            "https://www.instagram.com/p/A/",
            "http://x.com/a/status/1",
            "https://x.com.evil.example/a",
            "https://evilx.com/a",
            "https://t.co/abc",
            "https://user@x.com/a",
            "https://x.com:444/a",
        ] {
            XCTAssertTrue(ServiceLinks.links(in: "보기 \(bad) 끝", hosts: ServiceLinks.xHosts).isEmpty, bad)
        }
        XCTAssertFalse(ServiceLinks.xHosts.contains("instagram.com"))
        XCTAssertNotNil(ServiceLinks.allowedURL("https://x.com/a/status/1"))  // 기본(서비스 봇) 집합에도 포함
    }

    // MARK: 사람 말풍선 평문 (#1033)

    /// 사람 말풍선은 에이전트 규칙 — 사이트 목록 밖 호스트 · http · 포트도 링크(밑줄), 다른 스킴은 글자 그대로. 글자는 원문 그대로.
    func testPersonPlainTextLinksAnyHttpURL() {
        let text = "이거 봐 https://www.coupang.com/vp/products/123?itemId=4. 그리고 http://192.168.0.10:8123/lovelace 도"
        let value = ServiceLinks.anyAttributed(text)
        XCTAssertEqual(String(value.characters), text)
        let linked = value.runs.compactMap { $0.link }.map { $0.absoluteString }
        XCTAssertEqual(linked, ["https://www.coupang.com/vp/products/123?itemId=4", "http://192.168.0.10:8123/lovelace"])
        for run in value.runs where run.link != nil { XCTAssertEqual(run.underlineStyle, .single) }
        for bad in ["javascript:alert(1)", "data:text/html,hi", "file:///etc/passwd"] {
            XCTAssertTrue(ServiceLinks.anyAttributed("a \(bad) b").runs.allSatisfy { $0.link == nil }, bad)
        }
        // 서비스 봇 규칙(`attributed(_:hosts:)`)은 그대로 — 사이트 목록 밖 호스트는 글.
        XCTAssertTrue(ServiceLinks.attributed("https://www.coupang.com/vp/products/123").runs.allSatisfy { $0.link == nil })
    }

    // MARK: 사이트 목록 v2 (#690)

    func testFallbackHostsAreV1() {
        XCTAssertEqual(PreviewSites.fallback.linkHosts, ServiceLinks.xHosts)
        XCTAssertEqual(ServiceLinks.serviceHosts(.fallback), ServiceLinks.hosts)
        XCTAssertEqual(ServiceLinks.hosts, ServiceLinks.instagramHosts.union(ServiceLinks.xHosts))
        XCTAssertTrue(ServiceLinks.links(in: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", hosts: PreviewSites.fallback.linkHosts).isEmpty,
                      "목록을 받기 전엔 v1 그대로 — YouTube 는 글")
    }

    func testPersonHostsAreUnionOfAllSitesIncludingLinkOnly() {
        let text = "스레드 https://www.threads.net/t/AbC 로이터 https://www.reuters.com/world/asia/ 영상 https://youtu.be/dQw4w9WgXcQ "
            + "기사 https://n.news.naver.com/article/001/0012345678 인스타 https://www.instagram.com/p/A/ 위키 https://ko.wikipedia.org/wiki/A"
        let person = PreviewSites.contractV2.linkHosts
        XCTAssertEqual(ServiceLinks.links(in: text, hosts: person).map { $0.url.absoluteString },
                       ["https://www.threads.net/t/AbC", "https://www.reuters.com/world/asia/", "https://youtu.be/dQw4w9WgXcQ",
                        "https://n.news.naver.com/article/001/0012345678", "https://ko.wikipedia.org/wiki/A"],
                       "링크만 사이트(Threads·Reuters)도 목록에 든다, 인스타그램은 목록 밖")
        XCTAssertEqual(String(ServiceLinks.attributed(text, hosts: person).characters), text)
        for host in ["threads.com", "www.threads.com", "threads.net", "reuters.com", "github.com", "www.bbc.co.uk", "en.m.wikipedia.org", "x.com"] {
            XCTAssertNotNil(ServiceLinks.allowedURL("https://\(host)/a", hosts: person), host)
        }
        XCTAssertFalse(person.contains("instagram.com"))

        let service = ServiceLinks.serviceHosts(.contractV2)
        XCTAssertEqual(ServiceLinks.links(in: text, hosts: service).count, 6, "서비스 봇 = 인스타그램 + 합집합")
        XCTAssertTrue(service.isSuperset(of: person))
        XCTAssertTrue(service.isSuperset(of: ServiceLinks.instagramHosts))
    }

    func testV2HostsStillRejectHttpUserInfoPortsAndLookalikes() {
        let person = PreviewSites.contractV2.linkHosts
        for bad in [
            "http://www.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://youtube.com.evil.example/watch",
            "https://evilyoutube.com/watch",
            "https://user@github.com/a/b",
            "https://github.com:444/a/b",
            "https://de.wikipedia.org/wiki/A",
            "https://news.naver.com.evil.example/a",
            "https://bbc.co.uk.evil.example/news",
            "https://t.co/abc",
        ] {
            XCTAssertTrue(ServiceLinks.links(in: "보기 \(bad) 끝", hosts: person).isEmpty, bad)
        }
    }

    // MARK: open 모드 (#1162) — 호스트 조건만 「목록 합집합」→「평범한 호스트 이름 아무거나」

    func testOpenModeLinksAnyPlainHostHttps() {
        let text = "쿠팡 https://www.coupang.com/vp/products/123?itemId=4. 블로그 https://blog.example.co.kr/a 인스타 https://www.instagram.com/p/A/ "
            + "퓨니코드 https://xn--3e0b707e.kr/ 영상 https://youtu.be/dQw4w9WgXcQ"
        let expected = ["https://www.coupang.com/vp/products/123?itemId=4", "https://blog.example.co.kr/a", "https://www.instagram.com/p/A/",
                        "https://xn--3e0b707e.kr/", "https://youtu.be/dQw4w9WgXcQ"]
        let sites = PreviewSites.contractV2Open
        XCTAssertTrue(sites.isOpen)
        let service = ServiceLinks.serviceHosts(sites)
        XCTAssertEqual(ServiceLinks.links(in: text, hosts: service, open: sites.isOpen).map { $0.url.absoluteString }, expected)
        let attributed = ServiceLinks.attributed(text, hosts: service, open: sites.isOpen, alertRefs: true)
        XCTAssertEqual(String(attributed.characters), text)
        XCTAssertEqual(attributed.runs.compactMap { $0.link }.map { $0.absoluteString }, expected)
        for run in attributed.runs where run.link != nil { XCTAssertEqual(run.underlineStyle, .single) }
        // 목록이 비어도 호스트 규칙만으로(대소문자 무시, 링크는 쓴 그대로).
        XCTAssertEqual(ServiceLinks.allowedURL("https://Example.COM/a", hosts: [], open: true)?.absoluteString, "https://Example.COM/a")
        XCTAssertNil(ServiceLinks.allowedURL("https://Example.COM/a", hosts: [], open: false))
    }

    func testOpenModeStillRejectsHttpUserInfoPortsAndNonPlainHosts() {
        for bad in [
            "http://example.com/a",
            "https://user@example.com/a",
            "https://u:p@example.com/a",
            "https://example.com:8443/a",
            "https://example.com:443/a",
            "https://1.2.3.4/a",
            "https://10.0.0.1:8080/a",
            "https://localhost/a",
            "https://a_b.com/a",
            "https://[::1]/a",
            "ftp://example.com/a",
            "javascript:alert(1)",
        ] {
            XCTAssertTrue(ServiceLinks.links(in: "보기 \(bad) 끝", hosts: [], open: true).isEmpty, bad)
            XCTAssertTrue(ServiceLinks.attributed("보기 \(bad) 끝", open: true).runs.allSatisfy { $0.link == nil }, bad)
        }
    }

    /// open 이 false(키 없음·다른 타입)거나 폴백이면 지금 규칙 그대로 — 목록 밖 호스트는 글.
    func testOpenFalseOrFallbackKeepsTheListHosts() {
        let text = "https://www.coupang.com/vp/products/123"
        let lists: [PreviewSites] = [.contractV2, .fallback, PreviewSites(sites: PreviewSites.contractV2.sites, isFallback: true, isOpen: true)]
        for sites in lists {
            XCTAssertFalse(sites.isOpen)
            XCTAssertTrue(ServiceLinks.links(in: text, hosts: ServiceLinks.serviceHosts(sites), open: sites.isOpen).isEmpty)
            XCTAssertTrue(ServiceLinks.attributed(text, hosts: ServiceLinks.serviceHosts(sites), open: sites.isOpen).runs.allSatisfy { $0.link == nil })
        }
    }

    // MARK: 에이전트 말풍선(오너 2026-11-16) — 호스트 제한 없이 http·https. 웹 tests/service-links.test.mjs · Android TextLinksTest 와 같은 벡터.

    private func agentHrefs(_ text: String) -> [String] { ServiceLinks.agentLinks(in: text).map { $0.url.absoluteString } }

    func testAgentLinksAnyHostHttpAndPort() {
        let text = "PR https://github.com/jinwon-int/family-messenger/pull/825 · 대시보드 http://100.64.0.1:8080/status 그리고 https://example.org"
        XCTAssertEqual(agentHrefs(text), [
            "https://github.com/jinwon-int/family-messenger/pull/825",
            "http://100.64.0.1:8080/status",
            "https://example.org",
        ])
    }

    func testAgentLinksTrimPunctuationAndKoreanBrackets() {
        let cases: [(String, String)] = [
            ("확인: https://a.example/x.", "https://a.example/x"),
            ("(https://a.example/x)", "https://a.example/x"),
            ("「https://a.example/x」 참고", "https://a.example/x"),
            ("주소（https://a.example/x）", "https://a.example/x"),
            ("https://a.example/x。", "https://a.example/x"),
            ("https://ko.wikipedia.org/wiki/Foo_(bar) 보기", "https://ko.wikipedia.org/wiki/Foo_(bar)"),
            ("(위키 https://ko.wikipedia.org/wiki/Foo_(bar))", "https://ko.wikipedia.org/wiki/Foo_(bar)"),
        ]
        for (text, href) in cases { XCTAssertEqual(agentHrefs(text), [href], text) }
    }

    func testAgentLinksRejectOtherSchemesAndHostless() {
        for bad in ["javascript:alert(1)", "data:text/html,x", "ftp://a.example/x", "https://", "hande-alert://3"] {
            XCTAssertTrue(ServiceLinks.agentLinks(in: "보기 \(bad) 끝").isEmpty, bad)
        }
        XCTAssertNil(ServiceLinks.agentURL("javascript:alert(1)"))
        // 사용자 정보가 붙은 주소도 링크(오너 2026-11-16 「말 그대로 어떤 주소든」).
        XCTAssertEqual(agentHrefs("보기 https://id@a.example/a 와 https://u:p@b.example/ 끝"), ["https://id@a.example/a", "https://u:p@b.example/"])
        XCTAssertTrue(ServiceLinks.agentLinks(in: "주소 없음").isEmpty)
    }
}
