// 활동 줄(리디자인 4차 1a · #954 ⑥): 타임라인 맨 아래, 보낸이마다 한 줄 — 점 · 이름 · 상태 · 내용(고정폭, 말줄임). 말풍선 상자 없이
// 점선 위 선만. status-v1(#560) 임시 말풍선과 방 머리글의 입력 중 표시를 이 줄로 모았다(웹 ui.js activityRow · typingRow · activityRows).
// 사람 「쩡이 입력 중」, 에이전트 「생각하는 중 → 작업 중 · Bash: … → 대기 중 · PR …」. 저장하지 않는다(`AppModel.agentStatuses` ·
// `AppModel.typing`) — 안 읽음 · 새 메시지 · 복사 · 알림에 들어가지 않는다. 답이 오면 사라진다.
import SwiftUI
import FamilyMLSCore

struct ActivityLineRow: View {
    let line: ActivityLine
    let name: String
    /// 첫 줄만 점선 위 선(웹 `.activity-line + .activity-line { border-top: none }`).
    var first = true
    @Environment(\.hande) private var p

    private var label: String? { line.kind.map { Strings.activityLabel($0) } }
    private var testID: String { line.id.hasPrefix("typing:") ? "typing-line" : "status-bubble" }

    var body: some View {
        HStack(spacing: 8) {
            ActivityDot(agent: line.agent, hollow: line.hollow)
            Text(name)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(p.text)
                .lineLimit(1)
                .fixedSize()
            if let label {
                Text(label)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(line.agent ? p.agentText : p.text2)
                    .lineLimit(1)
                    .fixedSize()
            }
            if !line.detail.isEmpty {
                Text(line.detail)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(p.text2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.top, first ? 6 : 2)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            if first {
                DashedRule()
                    .stroke(p.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .frame(height: 1)
                    .accessibilityHidden(true)
            }
        }
        // 칸 사이는 실제 공백 글자 — 화면 낭독기에서 「mom입력 중」처럼 붙지 않게. 5초마다 바뀌므로 따로 알리지 않는다.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Strings.activityAccessibility(name: name, label: label, detail: line.detail))
        .accessibilityIdentifier(testID)
    }
}

/// 활동 점: 에이전트색 ●(낮불 ◆) · 사람색 ● · 대기 중에는 속이 빈 에이전트 점(목록의 상태 칸과 같은 점).
struct ActivityDot: View {
    let agent: Bool
    var hollow = false
    var size: CGFloat = 8
    @Environment(\.hande) private var p

    /// 낮불의 에이전트는 색이 없어도 갈리게 마름모다.
    private var diamond: Bool { agent && p.isDay }

    var body: some View {
        Group {
            switch (diamond, hollow) {
            case (true, true): RoundedRectangle(cornerRadius: 1).strokeBorder(p.agent, lineWidth: 2).rotationEffect(.degrees(45))
            case (true, false): RoundedRectangle(cornerRadius: 1).fill(p.agent).padding(0.5).rotationEffect(.degrees(45))
            case (false, true): Circle().strokeBorder(p.agent, lineWidth: 2)
            case (false, false): Circle().fill(agent ? p.agent : p.person)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 가로 한 줄(점선 위 선용).
struct DashedRule: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}
