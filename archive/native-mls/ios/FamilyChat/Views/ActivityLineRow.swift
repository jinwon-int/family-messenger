// 활동 줄(#954 ⑥, 새 디자인 「A 둘레」 #1174): 대화 맨 아래, 보낸이마다 한 줄 — 점 · 이름 · 상태 · 하는 일(고정폭, 말줄임). 상자도 선도 없이
// 왼쪽에 붙는다. status-v1(#560) 임시 말풍선과 방 머리글의 입력 중 표시를 이 줄로 모았다(웹 ui.js activityRow · typingRow · activityRows).
// 사람 「쩡이 입력 중」, 에이전트 「생각하는 중 → 작업 중 · Bash: … → 대기 중 · PR …」. 저장하지 않는다(`AppModel.agentStatuses` ·
// `AppModel.typing`) — 안 읽음 · 새 메시지 · 복사 · 알림에 들어가지 않는다. 답이 오면 사라진다.
import SwiftUI
import FamilyMLSCore

struct ActivityLineRow: View {
    let line: ActivityLine
    let name: String
    @Environment(\.hande) private var p

    private var label: String? { line.kind.map { Strings.activityLabel($0) } }
    private var testID: String { line.id.hasPrefix("typing:") ? "typing-line" : "status-bubble" }

    var body: some View {
        HStack(spacing: 8) {
            SeatDot(agent: line.agent, hollow: line.hollow, size: 9)
            // 이름과 상태가 먼저 자리를 잡고, 하는 일이 남는 폭에서 줄어든다. 이름만으로 넘치면 이름도 말줄임이다.
            Text(name)
                .fontWeight(.semibold)
                .foregroundStyle(p.text)
                .lineLimit(1)
                .layoutPriority(1)
            if let label {
                Text(label)
                    .fontWeight(.semibold)
                    .foregroundStyle(line.agent ? p.agentText : p.text2)
                    .lineLimit(1)
                    .fixedSize()
            }
            if !line.detail.isEmpty {
                Text(line.detail)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(p.text2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .font(.subheadline)
        .padding(.leading, 3)
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        // 칸 사이는 실제 공백 글자 — 화면 낭독기에서 「mom입력 중」처럼 붙지 않게. 5초마다 바뀌므로 따로 알리지 않는다.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Strings.activityAccessibility(name: name, label: label, detail: line.detail))
        .accessibilityIdentifier(testID)
    }
}
