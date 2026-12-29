// 입력줄 위의 도크(「A 둘레」, #1174): 답을 기다리는 카드가 화면 밖에 있을 때만 그 질문을 한 줄로 부르고 「질문으로 가기」를 둔다.
// 카드가 보이는지(`TurnCardSpan`)와 「내 차례」의 나머지 화면 판정(`MyTurn`)도 여기 있다.
import SwiftUI
import FamilyMLSCore

/// 도크 한 줄(#1039 §10.6).
struct TurnDockRow: Equatable, Identifiable {
    /// 질문 글의 seq.
    let seq: Int64
    let question: String
    /// 관리번호 — 열린 차례가 둘 이상일 때만 보인다(하나뿐이면 부를 이름이 필요 없다).
    var number: Int64? = nil
    /// 7일 넘게 열린 질문.
    var stale = false
    var id: Int64 { seq }
}

struct TurnDock: View {
    /// 오래된 것부터 이만큼만 줄로 보이고 나머지는 「외 N건」(§11 — 알림이 몰린 방에서 도크가 대화를 덮지 않게).
    static let limit = 3
    /// 화면 밖에 있는 열린 차례들 — 오래된 것 먼저.
    let rows: [TurnDockRow]
    /// 「질문으로 가기」: 그 질문 글의 seq.
    let jump: (Int64) -> Void
    @Environment(\.hande) private var p
    @Environment(\.dynamicTypeSize) private var typeSize

    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        let box = RoundedRectangle(cornerRadius: Hande.radiusM)
        let place = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        place {
            TurnPill().padding(.top, large ? 0 : 10)
            VStack(alignment: .leading, spacing: large ? 12 : 4) {
                ForEach(rows.prefix(Self.limit)) { line($0) }
                if rows.count > Self.limit {
                    Text(Strings.turnDockMore(rows.count - Self.limit))
                        .font(.footnote)
                        .foregroundStyle(p.text2)
                        .accessibilityIdentifier("turn-dock-more")
                }
            }
        }
        .padding(EdgeInsets(top: large ? 12 : 6, leading: 14, bottom: large ? 14 : 6, trailing: large ? 14 : 6))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(box.fill(p.surface))
        .overlay(box.strokeBorder(p.accent, lineWidth: p.isDay ? p.cardLineWidth : p.lineWidth))
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("turn-dock")
    }

    @ViewBuilder private func line(_ row: TurnDockRow) -> some View {
        let several = rows.count > 1
        let question = Text(row.question)
            .font(.subheadline)
            .foregroundStyle(p.text)
            .lineLimit(several || large ? 2 : 1)
            .truncationMode(.tail)
        let button = Button(Strings.turnDockJump) { jump(row.seq) }
            .buttonStyle(.turn(.primary, insetX: 14))
            .accessibilityIdentifier("turn-dock-jump")
        if large {
            VStack(alignment: .leading, spacing: 8) {
                marks(row, stacked: false)
                question
                button
            }
        } else {
            HStack(spacing: 10) {
                marks(row, stacked: several)
                question.frame(maxWidth: .infinity, alignment: .leading)
                button.fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    /// 번호와 「오래됨」. 줄이 여럿이면 위아래로 모아 질문 글의 폭을 남긴다.
    @ViewBuilder private func marks(_ row: TurnDockRow, stacked: Bool) -> some View {
        if row.number != nil || row.stale {
            let place = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
            place {
                if let number = row.number {
                    Text(Strings.questionNumber(number))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .accessibilityIdentifier("turn-dock-q")
                }
                if row.stale {
                    Text(Strings.turnStale)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .overlay(Capsule().strokeBorder(p.lineStrong, lineWidth: p.lineWidth))
                        .accessibilityIdentifier("turn-stale")
                }
            }
            .font(.footnote)
            .foregroundStyle(p.text2)
            .fixedSize()
        }
    }
}

// MARK: 카드가 보이는가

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

// MARK: 화면 없이 시험하는 판정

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
