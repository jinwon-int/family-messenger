// #1029: 같은 글의 결과를 기억하는 캐시(`TextMemo`) — 한 번만 계산 · 바이트가 같을 때만 같은 열쇠 · 한도 · 통계,
// 그리고 캐시를 거친 공개 함수가 종전 계산(`…Uncached`)과 같은 결과를 내는지.
import XCTest
@testable import FamilyMLSCore

final class TextMemoTests: XCTestCase {
    private func memo<V>(_ type: V.Type = V.self, maxEntries: Int = 1024, maxBytes: Int = 1 << 20) -> TextMemo<V> {
        TextMemo<V>(name: "test", maxEntries: maxEntries, maxBytes: maxBytes, registered: false)
    }

    func testComputesOncePerText() {
        let cache = memo(Int.self)
        var calls = 0
        let length: (String) -> Int = { calls += 1; return $0.count }
        XCTAssertEqual(cache.value(for: "모닥불", compute: length), 3)
        XCTAssertEqual(cache.value(for: "모닥불", compute: length), 3)
        XCTAssertEqual(cache.value(for: "모닥불 옆", compute: length), 5)
        XCTAssertEqual(calls, 2, "the same text is computed once")
        XCTAssertEqual(cache.stats.hits, 1)
        XCTAssertEqual(cache.stats.misses, 2)
        XCTAssertEqual(cache.stats.entries, 2)
    }

    /// 새로 만든(저장소가 다른) 같은 글도 같은 열쇠다 — 행을 다시 만들 때마다 `String` 이 새로 생겨도 맞는다.
    func testEqualBytesInDifferentStorageHit() {
        let cache = memo(Int.self)
        var calls = 0
        let first = String(repeating: "보고서 ", count: 40)
        let second = String(first.unicodeScalars.map { Character($0) })   // 같은 바이트, 다른 저장소
        _ = cache.value(for: first) { calls += 1; return $0.utf8.count }
        _ = cache.value(for: second) { calls += 1; return $0.utf8.count }
        XCTAssertEqual(calls, 1)
    }

    /// Swift `String` 은 정준 등가(NFC/NFD)를 같다고 보지만 결과는 바이트를 따른다 — 열쇠는 바이트 그대로.
    func testKeyIsByteExactNotCanonicallyEquivalent() {
        let composed = "\u{AC00}"             // 가 (NFC)
        let decomposed = "\u{1100}\u{1161}"   // 가 (NFD)
        XCTAssertEqual(composed, decomposed, "precondition: String == treats them as equal")
        XCTAssertNotEqual(TextMemoKey(composed), TextMemoKey(decomposed))
        let cache = memo(Int.self)
        XCTAssertEqual(cache.value(for: composed) { $0.utf16.count }, 1)
        XCTAssertEqual(cache.value(for: decomposed) { $0.utf16.count }, 2, "a canonically equal text must not reuse the other's result")
    }

    func testEntryLimitKeepsRecentlyUsedTexts() {
        let cache = memo(Int.self, maxEntries: 2)
        var calls: [String] = []
        let compute: (String) -> Int = { calls.append($0); return $0.count }
        _ = cache.value(for: "a", compute: compute)
        _ = cache.value(for: "b", compute: compute)   // young = a,b (가득)
        _ = cache.value(for: "c", compute: compute)   // 세대 교체: old = a,b · young = c
        _ = cache.value(for: "a", compute: compute)   // old 에서 찾아 young 으로 올린다 — 다시 계산하지 않는다
        XCTAssertEqual(calls, ["a", "b", "c"])
        _ = cache.value(for: "d", compute: compute)   // 세대 교체: old = c,a · young = d — b 는 빠진다
        _ = cache.value(for: "a", compute: compute)
        XCTAssertEqual(calls, ["a", "b", "c", "d"], "a recently used text survives a generation change")
        _ = cache.value(for: "b", compute: compute)
        XCTAssertEqual(calls, ["a", "b", "c", "d", "b"], "the text left unused is computed again")
        XCTAssertLessThanOrEqual(cache.stats.entries, 4, "at most two generations of maxEntries")
    }

    func testByteLimitRotatesGenerations() {
        let cache = memo(Int.self, maxEntries: 100, maxBytes: 10)
        var calls = 0
        let compute: (String) -> Int = { calls += 1; return $0.count }
        _ = cache.value(for: "123456", compute: compute)   // 6바이트
        _ = cache.value(for: "abcdef", compute: compute)   // 12 > 10 → 세대 교체
        _ = cache.value(for: "ABCDEF", compute: compute)   // 또 교체 — "123456" 은 빠진다
        XCTAssertLessThanOrEqual(cache.stats.entries, 2)
        _ = cache.value(for: "123456", compute: compute)
        XCTAssertEqual(calls, 4)
        // 한도보다 큰 글 하나도 기억한다(가장 비싼 글이다).
        let big = String(repeating: "x", count: 50)
        _ = cache.value(for: big, compute: compute)
        _ = cache.value(for: big, compute: compute)
        XCTAssertEqual(calls, 5)
    }

    func testStatsAccumulateSavedTimeOnHits() {
        let cache = memo(Int.self)
        let slow: (String) -> Int = { text in
            Thread.sleep(forTimeInterval: 0.002)
            return text.count
        }
        _ = cache.value(for: "글", compute: slow)
        XCTAssertEqual(cache.stats.savedNanos, 0)
        XCTAssertGreaterThanOrEqual(cache.stats.missNanos, 1_000_000)
        _ = cache.value(for: "글", compute: slow)
        _ = cache.value(for: "글", compute: slow)
        XCTAssertEqual(cache.stats.savedNanos, cache.stats.missNanos * 2, "each hit adds the time the first computation took")
        cache.removeAll()
        XCTAssertEqual(cache.stats.entries, 0)
        XCTAssertEqual(cache.stats.hits, 2, "clearing keeps the counters")
    }

    func testConcurrentUseIsSafe() {
        let cache = memo(Int.self, maxEntries: 8)
        DispatchQueue.concurrentPerform(iterations: 2000) { i in
            let text = "글 \(i % 40)"
            XCTAssertEqual(cache.value(for: text) { $0.utf8.count }, text.utf8.count)
        }
        let stats = cache.stats
        XCTAssertEqual(stats.hits + stats.misses, 2000)
        XCTAssertLessThanOrEqual(stats.entries, 16)
    }

    func testDiagnosticsLineFormat() {
        var blocks = TextMemoStats(); blocks.hits = 3100; blocks.misses = 80; blocks.savedNanos = 2_000_400_000; blocks.missNanos = 90_000_000
        var report = TextMemoStats(); report.hits = 10; report.misses = 2; report.savedNanos = 600_000; report.missNanos = 5_600_000
        let unused = TextMemoStats()
        XCTAssertEqual(TextMemoRegistry.format([("blocks", blocks), ("report", report), ("skills", unused)]),
                       "text-cache: hit 3110 · miss 82 · saved≈2001 ms · spent 96 ms — blocks 3100/80 · report 10/2")
        XCTAssertEqual(TextMemoRegistry.format([("skills", unused)]), "text-cache: hit 0 · miss 0 · saved≈0 ms · spent 0 ms")
    }

    func testRegistryCountsTheSharedCaches() {
        let text = "## 레지스트리 확인 \(UUID().uuidString)\n\n본문"
        func blocks() -> TextMemoStats { TextMemoRegistry.snapshot().first { $0.name == "blocks" }?.stats ?? TextMemoStats() }
        let before = blocks()
        _ = AgentMarkdown.parse(text)
        _ = AgentMarkdown.parse(text)
        let after = blocks()
        XCTAssertEqual(after.misses - before.misses, 1)
        XCTAssertEqual(after.hits - before.hits, 1)
        XCTAssertTrue(TextMemoRegistry.diagnosticsLine().hasPrefix("text-cache: hit "))
    }

    // MARK: - 캐시를 거친 공개 함수 = 종전 계산

    private static let samples: [String] = [
        "",
        "네 확인했습니다",
        "네 확인했습니다 https://github.com/jinwon-int/family-messenger/pull/1028",
        "**굵게** 와 `코드` 가 든 한 줄",
        "# 제목\n\n- 하나\n- 둘\n  이어지는 줄\n\n| 조건 | 값 |\n|---|---|\n| 가 | 1 |\n\n```swift\nlet x = 1\n```\n\n> 인용\n\n---\n끝",
        "**[직접 답변]** 정부24 신청내역의 처리 상태를 알려 주세요.",
        "결과입니다.\r\n\r\n1. 첫째\r\n2. 둘째\r\n\r\n📘 gh-pr-flow · wiki-record",
        "본문 한 줄\n\n📘 gh-pr-flow",
        "📘 gh-pr-flow",
        "⚠️ 승인 필요 #3: 방 만들기\n대상: family\n내용: 새 방 「여행」\n영향: 가족 모두 초대\n답장: 「승인 3」 또는 「거절 3」 (owner 만)",
        "승인 #3: 허용했습니다.",
        "승인 #4: 거절했습니다.",
        (1...14).map { "줄 \($0)" }.joined(separator: "\n"),
        "\u{1100}\u{1161} 나다 — NFD 로 쓴 글\n## 제목",
    ]

    func testMemoizedFunctionsMatchTheUncachedOnes() {
        for round in 0..<2 {   // 두 번째 바퀴는 전부 캐시에서 온다
            for text in Self.samples {
                XCTAssertEqual(AgentMarkdown.parse(text), AgentMarkdown.parseUncached(text), "parse round \(round): \(text.prefix(20))")
                XCTAssertEqual(AgentMarkdown.isReport(text), AgentMarkdown.isReportUncached(text), "isReport round \(round): \(text.prefix(20))")
                XCTAssertEqual(AgentMarkdown.hasMarkdown(text), AgentMarkdown.hasMarkdownUncached(text), "hasMarkdown round \(round): \(text.prefix(20))")
                let split = AgentSkills.split(text), plain = AgentSkills.splitUncached(text)
                XCTAssertEqual(split.body, plain.body, "split body round \(round): \(text.prefix(20))")
                XCTAssertEqual(split.skills, plain.skills, "split skills round \(round): \(text.prefix(20))")
                XCTAssertEqual(AgentApproval.request(in: text), AgentApproval.requestUncached(in: text), "request round \(round): \(text.prefix(20))")
                let resolved = AgentApproval.resolution(in: text), plainResolved = AgentApproval.resolutionUncached(in: text)
                XCTAssertEqual(resolved?.number, plainResolved?.number, "resolution round \(round): \(text.prefix(20))")
                XCTAssertEqual(resolved?.allowed, plainResolved?.allowed, "resolution round \(round): \(text.prefix(20))")
            }
        }
    }

    /// 표본이 실제로 각 갈래를 밟는지(빈 결과끼리 같다고 통과하지 않게).
    func testSamplesCoverEachBranch() {
        XCTAssertTrue(Self.samples.contains { AgentMarkdown.isReport($0) })
        XCTAssertTrue(Self.samples.contains { !AgentMarkdown.isReport($0) && AgentMarkdown.hasMarkdown($0) })
        XCTAssertTrue(Self.samples.contains { !AgentSkills.split($0).skills.isEmpty })
        XCTAssertTrue(Self.samples.contains { AgentApproval.request(in: $0) != nil })
        XCTAssertTrue(Self.samples.contains { AgentApproval.resolution(in: $0)?.allowed == true })
        XCTAssertTrue(Self.samples.contains { AgentApproval.resolution(in: $0)?.allowed == false })
        XCTAssertTrue(Self.samples.contains { AgentMarkdown.parse($0).contains { if case .ask = $0 { return true } else { return false } } })
    }
}
