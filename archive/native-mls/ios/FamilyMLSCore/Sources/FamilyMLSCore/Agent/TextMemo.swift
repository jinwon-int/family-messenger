// #1029: 같은 글의 순수 판정·파싱 결과를 기억해 둔다. 순수 Swift(Linux `swift test`).
//
// 왜: 대화방 화면은 글자 입력·동기화 바퀴마다 타임라인 행을 다시 계산하고, 행은 그때마다 같은 글을 다시 파싱했다
// (`AgentMarkdown.parse` · `isReport` · `AgentSkills.split` · `AgentApproval.request` …). 글이 같으면 결과도 같으므로
// (모두 순수 함수) 한 번 계산한 결과를 돌려준다. 화면 구조·스크롤 로직과는 무관하다.
//
// 열쇠는 글의 UTF-8 바이트 그대로다 — Swift `String` 의 `==` 는 정준 등가(NFC/NFD)를 같다고 보지만, 이 함수들의 결과는
// 바이트가 다르면 달라질 수 있다(`utf16.count` 상한, 돌려주는 글 조각). 바이트가 같을 때만 같은 결과를 돌려준다.
//
// 한도: 두 세대(young · old). young 이 건수·바이트 한도를 넘으면 old 를 버리고 young 을 old 로 내린다 — 최근에 쓴 글은 남고
// 오래 안 쓴 글만 빠진다(LRU 근사). 한 캐시가 쥐는 열쇠는 많아야 한도의 두 배다.
import Foundation

/// `TextMemo` 하나의 누적 통계(진단 기록용 — 글 내용 없음).
public struct TextMemoStats: Equatable {
    public var hits = 0
    public var misses = 0
    /// 새로 계산하는 데 든 시간의 합(ns).
    public var missNanos: UInt64 = 0
    /// 기억해 둔 결과를 돌려준 덕에 다시 쓰지 않은 시간의 합(ns) — 그 글을 처음 계산할 때 잰 값을 hit 마다 더한다(추정).
    public var savedNanos: UInt64 = 0
    /// 지금 쥐고 있는 글 수(두 세대 합).
    public var entries = 0

    public init() {}
}

/// 글 → 결과 캐시. `compute` 는 순수 함수여야 한다(같은 글이면 같은 결과). 여러 스레드에서 불러도 된다.
public final class TextMemo<Value>: @unchecked Sendable {
    public let name: String
    private let maxEntries: Int
    private let maxBytes: Int
    private let lock = NSLock()
    private var young: [TextMemoKey: Entry] = [:]
    private var old: [TextMemoKey: Entry] = [:]
    private var youngBytes = 0
    private var counters = TextMemoStats()

    private struct Entry {
        let value: Value
        let nanos: UInt64
    }

    /// - Parameters:
    ///   - name: 진단 기록에 쓰는 짧은 이름.
    ///   - maxEntries: 한 세대가 쥐는 글 수 상한.
    ///   - maxBytes: 한 세대가 쥐는 열쇠(UTF-8) 바이트 상한.
    ///   - registered: `TextMemoRegistry` 에 올릴지(진단 기록 합계). 테스트용 캐시는 false.
    public init(name: String, maxEntries: Int = 1024, maxBytes: Int = 1 << 20, registered: Bool = true) {
        self.name = name
        self.maxEntries = max(1, maxEntries)
        self.maxBytes = max(1, maxBytes)
        if registered { TextMemoRegistry.register(name: name, stats: { [weak self] in self?.stats ?? TextMemoStats() }, clear: { [weak self] in self?.removeAll() }) }
    }

    /// 기억해 둔 결과, 없으면 `compute(text)` 를 한 번 돌려 기억한다. 계산은 잠금 밖에서 한다(다른 캐시를 다시 불러도 된다).
    public func value(for text: String, compute: (String) -> Value) -> Value {
        let key = TextMemoKey(text)
        lock.lock()
        if let entry = young[key] {
            counters.hits += 1
            counters.savedNanos &+= entry.nanos
            lock.unlock()
            return entry.value
        }
        if let entry = old.removeValue(forKey: key) {
            // 최근에 다시 쓴 글 — young 으로 올린다(다음 세대 교체에서 살아남는다).
            counters.hits += 1
            counters.savedNanos &+= entry.nanos
            insert(key, entry)
            lock.unlock()
            return entry.value
        }
        lock.unlock()

        let started = DispatchTime.now().uptimeNanoseconds
        let value = compute(text)
        let nanos = DispatchTime.now().uptimeNanoseconds &- started

        lock.lock()
        counters.misses += 1
        counters.missNanos &+= nanos
        insert(key, Entry(value: value, nanos: nanos))
        lock.unlock()
        return value
    }

    public var stats: TextMemoStats {
        lock.lock(); defer { lock.unlock() }
        var out = counters
        out.entries = young.count + old.count
        return out
    }

    /// 쥐고 있는 결과를 모두 버린다(통계는 둔다).
    public func removeAll() {
        lock.lock(); defer { lock.unlock() }
        young = [:]; old = [:]; youngBytes = 0
    }

    /// 잠금 안에서만 부른다.
    private func insert(_ key: TextMemoKey, _ entry: Entry) {
        if young[key] != nil { young[key] = entry; return }   // 두 스레드가 같은 글을 동시에 계산했다 — 바이트를 두 번 세지 않는다
        let bytes = key.byteCount
        if young.count >= maxEntries || (youngBytes + bytes > maxBytes && !young.isEmpty) {
            old = young
            young = [:]
            youngBytes = 0
        }
        young[key] = entry
        youngBytes += bytes
    }
}

/// UTF-8 바이트가 같을 때만 같은 열쇠(파일 머리말).
struct TextMemoKey: Hashable {
    let text: String
    init(_ text: String) { self.text = text }

    var byteCount: Int { text.utf8.count }

    static func == (lhs: TextMemoKey, rhs: TextMemoKey) -> Bool {
        let a = lhs.text.utf8, b = rhs.text.utf8
        guard a.count == b.count else { return false }
        let same = a.withContiguousStorageIfAvailable { pa in
            b.withContiguousStorageIfAvailable { pb -> Bool in
                guard let ba = pa.baseAddress, let bb = pb.baseAddress else { return pa.count == pb.count }
                return ba == bb || memcmp(ba, bb, pa.count) == 0
            }
        }
        if let inner = same, let result = inner { return result }
        return a.elementsEqual(b)   // 이어진 저장소가 없는 글(브리지된 NSString 등)
    }

    func hash(into hasher: inout Hasher) {
        let done: Void? = text.utf8.withContiguousStorageIfAvailable { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
        if done == nil { for byte in text.utf8 { hasher.combine(byte) } }
    }
}

/// 앱 안의 모든 `TextMemo` 합계 — 「진단 기록 복사」 머리의 한 줄(`diagnosticsLine`)과 테스트용 비우기.
public enum TextMemoRegistry {
    private struct Item {
        let name: String
        let stats: () -> TextMemoStats
        let clear: () -> Void
    }
    private static let lock = NSLock()
    private static var items: [Item] = []

    static func register(name: String, stats: @escaping () -> TextMemoStats, clear: @escaping () -> Void) {
        lock.lock(); defer { lock.unlock() }
        items.append(Item(name: name, stats: stats, clear: clear))
    }

    /// (이름, 통계) — 올린 순서.
    public static func snapshot() -> [(name: String, stats: TextMemoStats)] {
        lock.lock()
        let current = items
        lock.unlock()
        return current.map { ($0.name, $0.stats()) }
    }

    /// 올라 있는 캐시를 모두 비운다(통계는 둔다) — 테스트 · 메모리 경고.
    public static func removeAll() {
        lock.lock()
        let current = items
        lock.unlock()
        current.forEach { $0.clear() }
    }

    /// 진단 기록 한 줄: 합계(hit · miss · 아낀 시간 · 계산에 쓴 시간) + 캐시별 `이름 hit/miss`. 글 내용은 없다.
    /// 예: `text-cache: hit 12840 · miss 310 · saved≈2150 ms · spent 96 ms — blocks 3100/80 · report 3200/78`
    public static func diagnosticsLine() -> String {
        format(snapshot())
    }

    static func format(_ rows: [(name: String, stats: TextMemoStats)]) -> String {
        var hits = 0, misses = 0
        var saved: UInt64 = 0, spent: UInt64 = 0
        for row in rows {
            hits += row.stats.hits; misses += row.stats.misses
            saved &+= row.stats.savedNanos; spent &+= row.stats.missNanos
        }
        func ms(_ nanos: UInt64) -> Int { Int((Double(nanos) / 1_000_000).rounded()) }
        let detail = rows.filter { $0.stats.hits + $0.stats.misses > 0 }
            .map { "\($0.name) \($0.stats.hits)/\($0.stats.misses)" }.joined(separator: " · ")
        let head = "text-cache: hit \(hits) · miss \(misses) · saved≈\(ms(saved)) ms · spent \(ms(spent)) ms"
        return detail.isEmpty ? head : head + " — " + detail
    }
}
