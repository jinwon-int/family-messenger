// 이어 쓴 글(「A 둘레」 #1174) — 같은 사람이 10분 안에 이어 쓴 글은 이름을 다시 보이지 않고 앞 글에 붙여 그린다. 웹 `ui.js` followsUp 과 같은
// 규칙이다. 순수 로직(Linux `swift test`). 시각을 어느 글에 붙이는지는 `TimelineStamps` 가 따로 정한다.
import Foundation

public enum MessageRuns {
    /// 이어 쓴 글로 볼 사이. 넘으면 이름을 다시 보인다.
    public static let maxGap: TimeInterval = 10 * 60

    /// 앞 글에 이어 쓴 글의 seq. 날짜가 바뀌거나 사이에 안내 줄이 끼면 끊긴다.
    /// - Parameters:
    ///   - records: 타임라인 순서 그대로(저장된 글 다음에 보내는 글).
    ///   - cards: 카드로 그리는 글(보고서 · 답을 기다리는 질문) — 스스로도 이어지지 않고, 다음 글도 여기에 이어지지 않는다.
    ///   - ends: 앞 글에는 이어지지만 다음 글은 이어지지 않는 글 — 아래에 줄이 하나 더 붙는다(보내지 못한 글의 단추, 답한 질문의 고른 답).
    ///   - mine: 내 글인가. 내 글은 이름이 보이지 않으니 어느 기기에서 썼든 이어진다.
    ///   - sender: 화면에 보이는 보낸이 이름.
    public static func followUps(_ records: [MessageRecord], cards: Set<Int64>, ends: Set<Int64> = [], calendar: Calendar,
                                 mine: (MessageRecord) -> Bool, sender: (MessageRecord) -> String) -> Set<Int64> {
        var out: Set<Int64> = []
        var previous: MessageRecord?
        for record in records {
            guard record.kind != .system else {
                previous = nil
                continue
            }
            if let previous, !cards.contains(record.seq), continues(previous, record, calendar: calendar, mine: mine, sender: sender) {
                out.insert(record.seq)
            }
            previous = cards.contains(record.seq) || ends.contains(record.seq) ? nil : record
        }
        return out
    }

    private static func continues(_ previous: MessageRecord, _ record: MessageRecord, calendar: Calendar,
                                  mine: (MessageRecord) -> Bool, sender: (MessageRecord) -> String) -> Bool {
        let gap = record.receivedAt.timeIntervalSince(previous.receivedAt)
        guard gap >= 0, gap <= maxGap, calendar.isDate(previous.receivedAt, inSameDayAs: record.receivedAt) else { return false }
        let isMine = mine(record)
        guard isMine == mine(previous) else { return false }
        return isMine || sender(previous) == sender(record)
    }
}
