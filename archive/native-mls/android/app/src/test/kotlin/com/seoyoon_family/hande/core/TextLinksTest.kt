// 말풍선 링크(#683) — 웹 tests/service-links.test.mjs · iOS ServiceLinksTests 와 같은 경우들. android.* 없이 JVM 에서 돈다.
package com.seoyoon_family.hande.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class TextLinksTest {
    private fun urls(text: String) = TextLinks.links(text).map { it.url }

    @Test fun xLinksBecomeLinksWithExactRanges() {
        val text = "이거 봐 https://x.com/jack/status/20 그리고 https://twitter.com/i/web/status/1?s=20."
        val links = TextLinks.links(text)
        assertEquals(listOf("https://x.com/jack/status/20", "https://twitter.com/i/web/status/1?s=20"), links.map { it.url })
        for (l in links) assertEquals(l.url, text.substring(l.start, l.end))
    }

    @Test fun trailingPunctuationIsNotPartOfTheLink() {
        assertEquals(listOf("https://x.com/a/status/1"), urls("보기: https://x.com/a/status/1). 끝"))
    }

    @Test fun allXHostVariants() {
        for (host in listOf("x.com", "www.x.com", "mobile.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com", "X.COM")) {
            assertNotNull(TextLinks.allowedUrl("https://$host/a/status/1"), host)
        }
    }

    @Test fun otherSchemesHostsUserInfoAndPortsStayText() {
        for (bad in listOf(
            "https://www.instagram.com/p/A/",
            "http://x.com/a/status/1",
            "https://x.com.evil.example/a",
            "https://evilx.com/a",
            "https://t.co/abc",
            "https://user@x.com/a",
            "https://x.com:444/a",
            "x.com/a/status/1",
        )) {
            assertTrue(urls("보기 $bad 끝").isEmpty(), bad)
        }
        assertNull(TextLinks.allowedUrl("javascript:alert(1)"))
        assertNull(TextLinks.allowedUrl("https://"))
        assertFalse("instagram.com" in TextLinks.xHosts)
    }

    @Test fun plainAndEmptyText() {
        assertTrue(TextLinks.links("그냥 글").isEmpty())
        assertTrue(TextLinks.links("").isEmpty())
    }

    // ---- open 모드(#1162) — 같은 규칙, 호스트만 평범한 호스트 이름 아무거나 ----

    @Test fun openUrlAcceptsAnyPlainHttpsHost() {
        for (ok in listOf(
            "https://example.co.kr",
            "https://example.co.kr/news/1?id=2#top",
            "https://Sub.Example.COM/x",
            "https://xn--3e0b707e.xn--3e0b707e/a",
            "https://www.instagram.com/p/A/",
            "https://x.com/a/status/1",
        )) {
            assertEquals(ok, TextLinks.openUrl(ok), ok)
        }
        for (bad in listOf(
            "http://example.com/a",
            "ftp://example.com/a",
            "https://1.2.3.4/a",
            "https://10.0.0.1/a",
            "https://localhost/a",
            "https://intranet/a",
            "https://a_b.com/a",
            "https://user@example.com/a",
            "https://u:p@example.com/a",
            "https://example.com:443/a",
            "https://example.com:8443/a",
            "https://[::1]/a",
            "https://서울.kr/a",
            "https://example.com./a",
            "https://",
            "javascript:alert(1)",
            "example.com/a",
        )) {
            assertNull(TextLinks.openUrl(bad), bad)
        }
    }

    @Test fun openLinksKeepRangesAndTrailingPunctuationRule() {
        val text = "보기: https://example.co.kr/a). 그리고 https://www.instagram.com/p/A/, 끝 http://example.org/b https://1.2.3.4/c"
        val links = TextLinks.openLinks(text)
        assertEquals(listOf("https://example.co.kr/a", "https://www.instagram.com/p/A/"), links.map { it.url })
        for (l in links) assertEquals(l.url, text.substring(l.start, l.end))
        // 기본(허용 호스트) 규칙은 그대로
        assertTrue(TextLinks.links(text).isEmpty())
        assertNull(TextLinks.allowedUrl("https://example.co.kr/a"))
        assertTrue(TextLinks.openLinks("그냥 글").isEmpty())
    }

    // ---- 에이전트 말풍선(오너 2026-11-16) — 호스트 제한 없이 http·https. 웹 tests/service-links.test.mjs · iOS ServiceLinksTests 와 같은 벡터. ----

    private fun agentUrls(text: String) = TextLinks.agentLinks(text).map { it.url }

    @Test fun agentLinksAnyHostHttpAndPort() {
        val text = "PR https://github.com/jinwon-int/family-messenger/pull/825 · 대시보드 http://100.64.0.1:8080/status 그리고 https://example.org"
        val links = TextLinks.agentLinks(text)
        assertEquals(
            listOf("https://github.com/jinwon-int/family-messenger/pull/825", "http://100.64.0.1:8080/status", "https://example.org"),
            links.map { it.url },
        )
        for (l in links) assertEquals(l.url, text.substring(l.start, l.end))
    }

    @Test fun agentLinksTrimPunctuationAndKoreanBrackets() {
        val cases = listOf(
            "확인: https://a.example/x." to "https://a.example/x",
            "(https://a.example/x)" to "https://a.example/x",
            "「https://a.example/x」 참고" to "https://a.example/x",
            "주소（https://a.example/x）" to "https://a.example/x",
            "https://a.example/x。" to "https://a.example/x",
            "https://ko.wikipedia.org/wiki/Foo_(bar) 보기" to "https://ko.wikipedia.org/wiki/Foo_(bar)",
            "(위키 https://ko.wikipedia.org/wiki/Foo_(bar))" to "https://ko.wikipedia.org/wiki/Foo_(bar)",
        )
        for ((text, url) in cases) assertEquals(listOf(url), agentUrls(text), text)
    }

    @Test fun agentLinksRejectOtherSchemesAndHostless() {
        for (bad in listOf("javascript:alert(1)", "data:text/html,x", "ftp://a.example/x", "https://", "hande-alert://3")) {
            assertTrue(TextLinks.agentLinks("보기 $bad 끝").isEmpty(), bad)
        }
        assertNull(TextLinks.agentUrl("javascript:alert(1)"))
        // 사용자 정보가 붙은 주소도 링크(오너 2026-11-16 「말 그대로 어떤 주소든」).
        assertEquals(listOf("https://id@a.example/a", "https://u:p@b.example/"), agentUrls("보기 https://id@a.example/a 와 https://u:p@b.example/ 끝"))
        assertNotNull(TextLinks.agentUrl("http://100.64.0.1:8080/x"))
        assertTrue(TextLinks.agentLinks("주소 없음").isEmpty())
    }
}
