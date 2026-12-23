// 서식 표의 칸 폭(「A 둘레」, #1174) — 앱이 잰 칸마다의 제 폭과 쓸 수 있는 폭으로 정한다. 그리기는 앱의 `MarkdownTable`.
//
// 네 칸까지는 옆으로 밀지 않고 카드 폭 안에서 줄을 바꾼다: 밀어야 보이는 칸은 없는 칸처럼 지나치기 쉽다.
// 다섯 칸부터는 한 칸이 너무 좁아져서 칸마다 정한 폭을 잡고 옆으로 민다(웹 styles.css `.md-table` · `.wide` 와 같은 규칙).

public enum TableColumns {
    /// 옆으로 밀지 않는 가장 많은 칸 수.
    public static let fitLimit = 4
    /// 옆으로 미는 표에서 한 칸이 차지하는 폭.
    public static let wide: Double = 116

    /// 옆으로 미는 표인가.
    public static func scrolls(_ count: Int) -> Bool { count > fitLimit }

    /// 칸 폭. 합은 언제나 `available` 이다.
    /// 다 들어가면 제 폭의 비율대로 늘려 채운다. 넘치면 짧은 칸은 제 폭을 지키고, 긴 칸끼리 남은 폭을 똑같이 나눈다 —
    /// 「결과」 같은 짧은 칸이 긴 설명 때문에 글자 단위로 쪼개지지 않는다.
    /// - Parameter ideal: 칸마다 줄을 바꾸지 않았을 때의 폭(그 칸에서 가장 긴 것, 안쪽 여백까지)
    public static func widths(ideal: [Double], available: Double) -> [Double] {
        guard available > 0 else { return ideal.map { _ in 0 } }
        let wanted = ideal.map { max($0, 1) }
        let total = wanted.reduce(0, +)
        if total <= available { return wanted.map { $0 * available / total } }
        var widths = wanted
        var open = Array(wanted.indices)
        var left = available
        while !open.isEmpty {
            let share = left / Double(open.count)
            let short = open.filter { wanted[$0] <= share }
            if short.isEmpty {
                for column in open { widths[column] = share }
                break
            }
            for column in short { left -= wanted[column] }
            open.removeAll { wanted[$0] <= share }
        }
        return widths
    }
}
