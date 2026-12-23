// 대화 안의 카드와 막대(#405 P1): 허락 카드(허락/거절) · 선택지와 직접 답변의 「내 차례」 카드 · 입력창 위 도크.
// 판정은 모두 Core(AgentApproval·AgentChoices)가 하고, 여기는 그리기만 한다. 말풍선은 RoomBubbles.swift, 보고서 카드는 AgentReportCard.swift.
import SwiftUI
import Combine
import FamilyMLSCore

/// 봇의 `⚠️ 승인 필요 #n` 을 카드로. 버튼은 「승인 n」/「거절 n」 글을 대신 보낸다(봇이 owner actor 의 답만 받는다).
/// 디자인 1차 1c 허락 카드: 에이전트 면 + 열려 있는 동안 강조 테두리 · 머리 「…이 허락을 구합니다」 · 본문 줄(머리말 + 내용) · 허락/거절 48pt
/// → 처리 기다림 → 결과(글자·아이콘으로만, 초록/빨강 없음). 본문은 봇이 보낸 대상·내용·영향 3줄(#619, 방 명령), 없으면 「내용」 1줄.
struct ApprovalCard: View {
    let name: String
    let request: AgentApproval.Request
    let state: AgentApproval.State
    let enabled: Bool
    var time: Date? = nil
    let decide: (Bool) -> Void
    @Environment(\.hande) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                SeatDot(agent: true, size: 8)
                Text(Strings.approvalTitle(name)).font(.subheadline.weight(.semibold)).foregroundStyle(p.agentText)
                Spacer()
                Text("#\(request.number)").font(.caption).foregroundStyle(p.text2)
            }
            // #619: 봇이 대상·내용·영향 줄을 보냈으면 3줄(디자인 1c 고정 순서), 아니면 지금처럼 「내용」 1줄(요약).
            if request.isStructured {
                if let target = request.target { row(Strings.approvalTargetLabel, target) }
                row(Strings.approvalSummaryLabel, request.detail ?? request.summary)
                if let impact = request.impact { row(Strings.approvalImpactLabel, impact) }
            } else if !request.summary.isEmpty {
                row(Strings.approvalSummaryLabel, request.summary)
            }
            switch state {
            case .open:
                HStack(spacing: 10) {
                    Button { decide(true) } label: { Text(Strings.approvalAllow) }
                        .buttonStyle(HandePrimaryButtonStyle())
                    Button { decide(false) } label: { Text(Strings.approvalDeny) }
                        .buttonStyle(HandeSecondaryButtonStyle())
                }
                .disabled(!enabled)
            case .answered:
                Label(Strings.approvalSending, systemImage: "hourglass").font(.footnote).foregroundStyle(p.text2)
            case .allowed:
                Label(Strings.approvalAllowed, systemImage: "checkmark.circle").font(.footnote).foregroundStyle(p.text)
            case .denied:
                Label(Strings.approvalDenied, systemImage: "xmark.circle").font(.footnote).foregroundStyle(p.text)
            case .closed:
                Label(Strings.approvalClosed, systemImage: "minus.circle").font(.footnote).foregroundStyle(p.text2)
            }
            // 시간은 카드 오른쪽 아래(오너 2026-10-30).
            if let time {
                Text(Strings.messageTime(time)).font(.caption2).foregroundStyle(p.text2)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20).fill(p.agentSoft))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(state == .open ? p.accent : p.agentLine,
                                                          lineWidth: state == .open ? p.cardLineWidth : p.lineWidth))
    }

    /// 본문 한 줄: 머리말(대상·내용·영향) + 값.
    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(.subheadline).foregroundStyle(p.text2).frame(width: 40, alignment: .leading)
            Text(value).font(.subheadline).foregroundStyle(p.text).textSelection(.enabled)
        }
    }
}

/// agent-choices(#620 · 복수 선택 #624 · §6 #671 PR D): 에이전트가 `[답변 필요]` 로 명시한 번호 선택지 — 말풍선 아래 카드. 행을 누르면 그 행 체크 토글(여러 개 가능),
/// 하나라도 체크돼 있으면 [보내기]가 고른 번호를 넘기고, 방 화면이 줄마다 `N. 라벨`(`AgentChoices.composeReply`)을 평소 전송 경로로 보낸다.
/// 판정·상태는 Core `AgentChoices`, 여기는 그리기만. #671 PR B: 「하나만」(`mode == .one`) 블록은 라디오 — 행 탭은 바꿔 고르기(`AgentChoices.toggle`).
/// open =선택 카드 · answered(S) = 한 줄 「✓ N번 선택 — 라벨」 / 「✓ 1, 3번 선택 — 라벨1 · 라벨3」 · dismissed = 한 줄 「— 답변 안 함」(#1009) ·
/// closed = 그리지 않는다. 열린 카드에는 [보내기] 옆에 조용한 둘째 버튼 [답변 안 함](규격 §9.2) — 잠김은 [보내기]와 같다.
struct AgentChoicesCard: View {
    let choices: AgentChoices
    let state: AgentChoices.State
    /// 방이 준비됐고 보내는 중이 아니다(보내는 동안 카드 비활성).
    let enabled: Bool
    /// 체크한 번호 — 대화방이 글 seq 별로 들고 있다(§3.1 #629: ⌥1~9 단축키도 같은 선택을 토글한다).
    @Binding var selected: Set<Int>
    /// 고른 번호(오름차순).
    let send: ([Int]) -> Void
    /// 리디자인 4차 1b(#954 ④): 「보내기」로 보내는 중 — 카드 전체 잠김 + 버튼 「보내는 중…」(`enabled` 는 이때 false 로 온다).
    var sending = false
    /// 묻는 쪽 이름 — 머리 아래 줄 「공명이 선택을 기다립니다」(서비스 봇은 「…확인을 기다립니다」). nil 이면 그 줄 없음.
    var asker: String? = nil
    /// 묻는 쪽이 알림 전용 서비스 봇(플릿 알림) — 종류 앞 「알림 확인 · 」 + 에이전트 면 대신 남의 말풍선 면(사람도 에이전트도 아님).
    var service = false
    /// answered·dismissed 로 판정된 내 글을 이 기기가 아닌 곳(내 다른 기기)에서 보냈다 — 접힌 줄 아래 「다른 기기에서 보냄」.
    var elsewhere = false
    /// [답변 안 함](#1009, 규격 §9.2): 방 화면이 `답변 안 함` 한 줄을 [보내기]와 같은 전송 경로로 보낸다.
    var dismiss: () -> Void = {}
    /// #1039(§10.6): §10 질문의 관리번호 — 머리에 `Q<seq>`. nil = §9 질문.
    var number: Int64? = nil
    @Environment(\.hande) private var p

    var body: some View {
        switch state {
        case .open:
            VStack(alignment: .leading, spacing: 4) {
                openCard
                // §3.1(#629): 하드웨어 키보드가 있으면 카드 아래 작은 안내.
                if HardwareKeyboard.isConnected {
                    Text(Strings.choiceKeyHint)
                        .font(.caption2)
                        .foregroundStyle(p.text2)
                        .padding(.horizontal, 4)
                }
            }
        case .answered(let numbers):
            // 보냄 — 한 줄로 접히고 차례 표지는 사라진다(4차 1b). 내 다른 기기에서 답했으면 꼬리말.
            foldedLine(Strings.choiceAnswered(numbers, labels: numbers.map { choices.label(of: $0) ?? "" }), id: "choice-answered")
        case .dismissed:
            // 「답변 안 함」으로 닫음(#1009, 규격 §9.2) — 답한 카드처럼 한 줄로 접힌다.
            foldedLine(Strings.choiceDismissed, id: "choice-dismissed")
        case .closed:
            EmptyView()
        }
    }

    /// 접힌 한 줄(답함 · 답변 안 함) + 그 글을 내 다른 기기에서 보냈으면 꼬리말 「다른 기기에서 보냄」.
    private func foldedLine(_ line: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line)
                .font(.footnote)
                .foregroundStyle(p.text2)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityIdentifier(id)
            if elsewhere {
                Text(Strings.turnElsewhere)
                    .font(.caption2)
                    .foregroundStyle(p.text2)
                    .accessibilityIdentifier("choice-elsewhere")
            }
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// [보내기] 가능: many = 하나 이상 · one = 정확히 하나(규격 §5.1).
    private var canSend: Bool { isOne ? selected.count == 1 : !selected.isEmpty }

    /// 4차 1b 「내 차례」 카드: 머리(차례 표지 · 종류 · 누가) → 한 묶음(반경 14) 안 줄 선으로 나눈 행 → 보내기 버튼 하나(48 · 반경 16)
    /// + 그 옆 조용한 [답변 안 함](#1009). 카드 전체가 `enabled` 로 잠기므로 두 버튼은 같이 잠긴다(보내는 중 · 참여 전 · 꺼진 자리).
    private var openCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            TurnHead(kind: Strings.turnKind(choices.mode, service: service),
                     who: asker.map { service ? Strings.turnConfirmWho($0) : Strings.turnChooseWho($0) }, number: number)
            VStack(spacing: 0) {
                ForEach(Array(choices.items.enumerated()), id: \.element.number) { index, item in
                    if index > 0 {
                        Rectangle().fill(innerLine).frame(height: p.lineWidth).accessibilityHidden(true)
                    }
                    row(item)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(innerLine, lineWidth: p.lineWidth))
            .opacity(sending ? 0.7 : 1)
            HStack(spacing: 10) {
                Button {
                    if canSend { send(selected.sorted()) }
                } label: {
                    // 고르기 전 「고른 뒤 보내기」(비활성) → 「1, 3번 보내기」 → 보내는 중 「보내는 중…」.
                    Text(Strings.turnSendLabel(selected.sorted(), sending: sending))
                }
                .buttonStyle(TurnPrimaryButtonStyle())
                .disabled(!canSend)
                .accessibilityLabel(Strings.choiceSendA11y(selected.sorted()))
                .accessibilityIdentifier("choice-send")
                // #1009: 고르지 않고 닫는 길 — 체크와 상관없이 누를 수 있다(카드가 잠겼을 때만 비활성).
                TurnDismissButton(action: dismiss)
            }
        }
        .modifier(TurnCardFrame(service: service))
        .disabled(!enabled)
        .opacity(enabled || sending ? 1 : 0.6)
    }

    /// 카드 안의 줄 선: 에이전트 면 위와 서비스 봇(남의 말풍선 면) 위가 다르다.
    private var innerLine: Color { service ? p.sheetLine : p.agentInner }

    /// #671 PR B(규격 §5.1): 「하나만」 블록 = 라디오(바꿔 고르기). many·v1 은 체크 상자 그대로.
    private var isOne: Bool { choices.mode == .one }

    /// 행 = 체크 상자(둥근 사각 — 복수 선택 관례, `one` 이면 둥근 라디오) + 번호 + 라벨(최대 3줄) + 권장 알약.
    /// 선택 표시는 고른 칸의 강조색 하나로 말한다(줄 면은 칠하지 않는다) — 4차 1b: 행 테두리 없이 묶음 안에서 줄 선으로 나눈다, 최소 높이 50.
    /// 탭은 Core `AgentChoices.toggle`(⌥N 과 같은 규칙).
    private func row(_ item: AgentChoices.Item) -> some View {
        let isSelected = selected.contains(item.number)
        let isRecommended = choices.recommendedNumbers.contains(item.number)   // 권장 번호 모두(§1.7 — 접두 `(권장)` 여럿)
        return Button {
            selected = Set(AgentChoices.toggle(selected: Array(selected), number: item.number, mode: choices.mode))
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: isOne ? (isSelected ? "largecircle.fill.circle" : "circle")
                                        : (isSelected ? "checkmark.square.fill" : "square"))
                    .font(.system(size: 20))
                    .frame(width: 20, height: 20)
                    .foregroundStyle(isSelected ? p.accent : p.lineStrong)
                Text("\(item.number)")
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(p.text)
                Text(item.label)
                    .font(.callout)
                    .foregroundStyle(p.text)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isRecommended {
                    Text(Strings.choiceRecommended)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(p.recText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(p.accentSoft))
                        .overlay(Capsule().stroke(p.isDay ? p.recText : .clear, lineWidth: p.lineWidth))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Strings.choiceRowA11y(item.number, label: item.label, recommended: isRecommended))
        .accessibilityValue(isOne ? Strings.choiceRadioA11yValue(isSelected) : Strings.choiceRowA11yValue(isSelected))
        .accessibilityHint(isOne ? Strings.choiceRadioA11yHint : Strings.choiceA11yHint)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

// MARK: - 리디자인 4차 1b 「내 차례」 가족(#954 조각 ④) — 웹 ui.js turnHead · askCard · turnDock · styles.css .turn-*

/// 차례 알약: 높이 24 · 13/700. 「내 차례」(카드 머리 · 입력창 위 도크 · 목록 맨 위)와 방 줄의 「답변 필요」가 같은 모양이다.
/// 강조 채움 + 그 위 글자: 밤 · 볕 = 불색, 낮불 = 먹(주황은 보내기 버튼에만).
struct TurnPill: View {
    var text = Strings.turnPill
    var testID = "turn-pill"
    @Environment(\.hande) private var p
    var body: some View {
        Text(text)
            .font(.footnote.weight(.bold))
            .foregroundStyle(p.onAccent)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .frame(minHeight: 24)
            .background(Capsule().fill(p.accent))
            .fixedSize()
            .accessibilityIdentifier(testID)
    }
}

/// 「내 차례」 머리: 차례 표지 · 종류 → 아래 줄 「누가 무엇을 기다립니다」(없으면 줄 없음).
struct TurnHead: View {
    let kind: String
    var who: String? = nil
    /// #1039(§10.6): §10 질문의 관리번호(질문 글의 릴레이 seq) — 머리에 `Q<seq>`. nil = 표시 없음(§9 질문).
    var number: Int64? = nil
    @Environment(\.hande) private var p
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                TurnPill()
                Text(kind).font(.subheadline.weight(.semibold)).foregroundStyle(p.text).lineLimit(1)
                if let number {
                    Text(Strings.questionNumber(number))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(p.text2)
                        .lineLimit(1)
                        .accessibilityIdentifier("turn-q")
                }
            }
            if let who {
                Text(who).font(.caption).foregroundStyle(p.text2)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// 「내 차례」 카드 틀(웹 `.turn-card`): 반경 20 · 안쪽 14/16/16 · 강조색 실선, 굵기 `cardLineWidth`(밤 · 볕 1.5 / 낮불 2).
/// 면은 묻는 쪽을 따른다 — 에이전트면 `agentSoft`, 서비스 봇(플릿 알림)이면 남의 말풍선 면 `you`.
struct TurnCardFrame: ViewModifier {
    let service: Bool
    @Environment(\.hande) private var p

    func body(content: Content) -> some View {
        content
            .padding(EdgeInsets(top: 14, leading: 16, bottom: 16, trailing: 16))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20).fill(service ? p.you : p.agentSoft))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(p.accent, lineWidth: p.cardLineWidth))
    }
}

/// 「내 차례」 주 버튼(보내기 · 답 쓰기): 높이 48 · 반경 16 · 불색 — 낮불에서 주황이 남는 자리. 상태표는 `HandePalette.buttonFace(.send)`.
struct TurnPrimaryButtonStyle: ButtonStyle {
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let face = p.buttonFace(.send, pressed: configuration.isPressed, enabled: enabled)
        return configuration.label
            .font(.body.weight(.bold))
            .foregroundStyle(face.text)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 16).fill(face.fill))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(face.stroke, style: face.strokeStyle))
            .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}

/// [답변 안 함](#1009, 규격 §9.2) — 열린 선택 카드의 [보내기] 옆 · 직접 답변 카드의 「답 쓰기」 옆 조용한 둘째 버튼(웹 ui.js `dismissButton`).
/// 누르면 방 화면이 평소 전송 경로로 `답변 안 함` 한 줄을 내 글로 보낸다 — 내 다른 기기에서도 같이 닫히고 에이전트도 글로 안다.
/// 잠김(보내는 중 · 참여 전 · 꺼진 자리)은 둘러싼 카드의 `disabled` 를 그대로 따른다.
struct TurnDismissButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(Strings.choiceDismiss)
        }
        .buttonStyle(TurnQuietButtonStyle())
        .accessibilityHint(Strings.choiceDismissHint)
        .accessibilityIdentifier("turn-dismiss")
    }
}

/// 「내 차례」 둘째 버튼: 높이 48 · 반경 16 · 면 없음 + 선 — 불색은 주 버튼에만 쓴다(웹 styles.css `.turn-skip`).
/// 글자만큼만 차지한다(주 버튼이 남은 폭을 쓴다). 꺼지면 점선(`HandePalette.buttonFace`).
struct TurnQuietButtonStyle: ButtonStyle {
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let face = p.buttonFace(.secondary, pressed: configuration.isPressed, enabled: enabled)
        return configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(face.text)
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 16).fill(face.fill))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(face.stroke, style: face.strokeStyle))
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .fixedSize()
    }
}

/// 직접 답변 카드(§8 「직접 답변」 줄 · 4차 1b ②): 질문(굵게 + 밑줄) + 안내 + 「답 쓰기」 — 작성창 맨 앞에 질문을 `> 질문` 으로 인용하고
/// 커서를 둔다(방 화면 `quoteIntoDraft`). 답은 평소처럼 쓴다 — 보내는 글은 사용자가 친 그대로.
/// #1009: 「답 쓰기」 옆 [답변 안 함] — 내 글은 무엇이든 이 질문을 닫으므로(§9.3) `답변 안 함` 한 줄도 닫는다.
struct AgentAskCard: View {
    let question: String
    /// 묻는 쪽 이름 — 「…이 답을 기다립니다」. nil 이면 그 줄 없음.
    var asker: String? = nil
    var service = false
    /// 방이 준비됐다(쓸 수 있다) — [답변 안 함]을 보내는 중이거나 꺼진 자리면 false(두 버튼이 같이 잠긴다).
    var enabled = true
    /// [답변 안 함](#1009, 규격 §9.2): 방 화면이 `답변 안 함` 한 줄을 평소 전송 경로로 보낸다.
    var dismiss: () -> Void = {}
    let write: () -> Void
    /// #1039(§10.6): §10 질문의 관리번호 — 머리에 `Q<seq>`. nil = §9 질문.
    var number: Int64? = nil
    @Environment(\.hande) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TurnHead(kind: Strings.turnAskKind, who: asker.map { Strings.turnAskWho($0) }, number: number)
            Text(question).bold().underline()
                .foregroundStyle(p.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ask-question")
            Text(Strings.turnAskHint).font(.caption).foregroundStyle(p.text2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(action: write) {
                    Text(Strings.turnAskWrite)
                }
                .buttonStyle(TurnPrimaryButtonStyle())
                .accessibilityIdentifier("ask-write")
                TurnDismissButton(action: dismiss)
            }
            .disabled(!enabled)
        }
        .modifier(TurnCardFrame(service: service))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ask-card")
    }
}

/// 입력창 위 「내 차례」 도크: 열린 카드가 타임라인 보이는 칸 밖일 때만(방 화면이 `TurnCardSpan` 으로 판정). 표지 + 한 줄 요약 +
/// 「질문으로 가기」(그 카드로 스크롤).
/// 도크 한 줄(#1039 §10.6): 그 질문의 seq · 요약 · 관리번호(§10 질문만) · 7일 넘음.
struct TurnDockRow: Equatable, Identifiable {
    let seq: Int64
    let summary: String
    var number: Int64? = nil
    var stale = false
    var id: Int64 { seq }
}

struct TurnDock: View {
    /// 화면 밖에 있는 열린 차례들 — 오래된 것 먼저(#1039 §10.6: 열린 질문이 여럿이면 쌓는다).
    let rows: [TurnDockRow]
    /// 「질문으로 가기」: 그 질문 글의 seq.
    let jump: (Int64) -> Void
    @Environment(\.hande) private var p

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            TurnPill()
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(rows) { row in
                    HStack(spacing: 6) {
                        if let number = row.number {
                            Text(Strings.questionNumber(number))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(p.text2)
                                .fixedSize()
                                .accessibilityIdentifier("turn-dock-q")
                        }
                        Text(row.summary)
                            .font(.footnote)
                            .foregroundStyle(p.text)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if row.stale {
                            Text(Strings.turnStale)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(p.text2)
                                .padding(.horizontal, 6)
                                .overlay(Capsule().stroke(p.lineStrong, lineWidth: p.lineWidth))
                                .fixedSize()
                                .accessibilityIdentifier("turn-stale")
                        }
                        Button(Strings.turnDockJump) { jump(row.seq) }
                            .buttonStyle(.borderless)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(p.agentText)
                            .frame(minHeight: 32)
                            .fixedSize()
                            .accessibilityIdentifier("turn-dock-jump")
                    }
                }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 14).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(p.accent, lineWidth: p.isDay ? p.cardLineWidth : p.lineWidth))
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("turn-dock")
    }
}

/// 열린 「내 차례」 카드의 세로 자리(타임라인 스크롤 뷰 좌표 `timeline` — 스크롤하면 바뀐다).
struct TurnCardSpan: Equatable {
    let minY: Double
    let maxY: Double

    /// 타임라인 보이는 칸(높이 `viewport`)과 겹치는가 — 웹 `syncTurnDock` 와 같이 위아래 8pt 여유. 칸 높이를 아직 모르면(0) 보인다고 본다
    /// (방 진입 첫 프레임에 도크가 깜빡이지 않게).
    func visible(viewport: Double) -> Bool {
        viewport <= 0 || (maxY > 8 && minY < viewport - 8)
    }
}

/// 카드 뒤에 깔아 자리를 보고한다: 처음 한 번 + 바뀔 때마다, 카드가 빠지면(lazy 행이 사라짐 · 카드 닫힘) nil.
struct TurnCardSpanReporter: View {
    let span: TurnCardSpan
    let report: (TurnCardSpan?) -> Void
    var body: some View {
        Color.clear
            .onAppear { report(span) }
            .onChange(of: span) { report($0) }
            .onDisappear { report(nil) }
    }
}

extension View {
    /// 열린 「내 차례」 카드면(`report` 가 nil 이 아니면) 그 세로 자리를 방 화면에 보고한다.
    @ViewBuilder func reportTurnCardSpan(_ report: ((TurnCardSpan?) -> Void)?) -> some View {
        if let report {
            background(GeometryReader { geo in
                TurnCardSpanReporter(span: TurnCardSpan(minY: Double(geo.frame(in: .named("timeline")).minY),
                                                        maxY: Double(geo.frame(in: .named("timeline")).maxY)),
                                     report: report)
            })
        } else {
            self
        }
    }
}

/// 「내 차례」 화면 판정(화면 없이 테스트) — 웹 app.js `quoteIntoDraft` · `answeredElsewhere` 와 같은 규칙.
enum MyTurn {
    /// 「답 쓰기」(4차 1b): 질문을 `> 질문` 한 줄로 작성창 맨 앞에 인용한다 — 이미 그 인용으로 시작하면 두 번 넣지 않는다.
    static func quotedDraft(_ draft: String, quoting question: String) -> String {
        let flat = question.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r\n" || $0 == "\r" })
            .joined(separator: " ")
        let quote = "> \(flat)\n"
        return draft.hasPrefix(quote) ? draft : quote + draft
    }

    /// answered·dismissed 카드 가운데 그렇게 판정된 내 글(`Card.by` — 답 또는 「답변 안 함」)을 이 기기가 아닌 곳에서 보낸 카드의 글 seq.
    /// #1009(규격 §9.1): 답은 바로 다음 글이 아닐 수 있다 — 「다음 글」이 아니라 Core 가 준 그 글(`by`)의 보낸 기기를 본다(웹 `sentElsewhere`).
    /// `records` 는 저장된 글만. 「내 답」 판정(같은 사람의 다른 기기 포함)은 Core `AgentChoices.cards` 가 이미 했다 — 여기서는 보낸 기기만 본다.
    static func answeredElsewhere(_ records: [MessageRecord], cards: [Int64: AgentChoices.Card], myDevice: DeviceID) -> Set<Int64> {
        let answering = Set(cards.values.compactMap { $0.by })
        guard !answering.isEmpty else { return [] }
        var senders: [Int64: DeviceID] = [:]
        for record in records where answering.contains(record.seq) { senders[record.seq] = record.senderDevice }
        var result: Set<Int64> = []
        for (seq, card) in cards {
            guard let by = card.by, let sender = senders[by] else { continue }
            if !sender.isEmpty && sender != myDevice { result.insert(seq) }
        }
        return result
    }
}

extension AgentMarkdown {
    /// 「직접 답변」 블록을 뺀 본문 블록 — 직접 답변 카드가 열린 동안 그 줄은 카드로 옮긴다(웹 `.turn-ask-open .md-ask` 숨김).
    static func withoutAsk(_ blocks: [AgentMarkdown.Block]) -> [AgentMarkdown.Block] {
        blocks.filter { block in
            if case .ask = block { return false }
            return true
        }
    }
}
