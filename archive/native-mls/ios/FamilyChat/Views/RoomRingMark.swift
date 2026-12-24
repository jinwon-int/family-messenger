// 둘레 표지(「A 둘레」 #1174, 「불씨」 #1233): 에이전트의 지금 상태를 모닥불로, 누가 있는 방인가를 둘레의 점으로 보인다.
// 모양과 치수는 웹 `icons.js` ringMark · bigRing 과 같다. 누가 어디에 앉는지는 Core `RoomRing` 이 정한다.
import SwiftUI
import FamilyMLSCore

/// 방 앞의 동그라미(44 격자로 그려 목록에서 42) 「불씨」(#1233): 에이전트의 지금 상태를 모닥불로 보인다. 오른쪽 상태 글자와 같은 값에서 나온다.
/// 에이전트와 둘이 쓰는 방은 그림만 크게, 사람들이 있는 방은 둘레의 점(누가 있나, 나는 늘 맨 아래)을 두고 가운데에 작게 그린다.
/// 원의 바탕을 칠하는 것은 답변 필요뿐이다. 멈춘 방과 닫힌 방은 속이 빈 점, 알림만 오는 방은 둥근 네모에 종이다(새 글이나 답할 것이 있으면 불색).
/// 그림은 장식이고 방 종류만 보조기기에 말로 알린다(상태는 곁의 글자가 말한다).
struct RoomRingMark: View {
    let kind: RoomBoard.Kind
    var seats: [RoomRing.Seat] = [.person]
    /// 상태를 보이지 않는 곳(순서 바꾸기)은 읽은 모습이다.
    var mark: RoomBoard.Mark = .read
    var out = false
    var size: CGFloat = 42
    @Environment(\.hande) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 바뀌기 전의 그림. 움직이지 않을 때는 nil.
    @State private var from: RoomBoard.Mark?
    /// 지금까지 움직인 횟수. 한 번 바뀔 때 1 만큼 고르게 흘러간다.
    @State private var turns = 0

    /// 큰 둘레 그림의 불(24 격자) — 웹 `icons.js` RING_FIRE.
    static let fire = "M12 2.5c4.3 4 6.6 7.2 6.6 11a6.6 6.6 0 0 1-13.2 0c0-2.4 1.1-4.2 2.6-5.8.5 1.3 1.2 2 2.1 2.3-.4-2.9.2-5.4 1.9-7.5z"
    static let firePath = OpeningArt.path(fire)

    /// 44 격자 → 화면.
    private var k: CGFloat { size / 44 }

    var body: some View {
        ZStack {
            if kind == .service {
                bell
            } else {
                EmberRing(mark: mark, from: from, full: mark == .answer || kind == .agent, wasFull: from == .answer || kind == .agent,
                          seats: seats, out: out, k: k, p: p, turns: turns, clock: Double(turns))
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Strings.roomKindLabel(kind))
        // 화면에 보이는 줄에서 상태가 바뀐 그때만 움직인다. 처음 열거나 밀어서 나타난 줄은 멈춘 그림이다.
        .onChange(of: mark) { [mark] _ in
            guard !out, !p.isDay, !reduceMotion else { from = nil; return }
            from = mark
            withAnimation(.linear(duration: EmberMotion.duration)) { turns += 1 }
        }
    }

    @ViewBuilder private var bell: some View {
        let box = RoundedRectangle(cornerRadius: Hande.radiusS)
        box.fill(p.ringBg)
            .overlay(box.strokeBorder(out ? p.lineStrong : p.paneEdge, lineWidth: out ? 1.5 : p.lineWidth))
        HandeLineIcon(.bell, size: 22 * k).foregroundStyle(!out && (mark == .unread || mark == .answer) ? p.flame : p.text2)
    }
}

/// 둘레와 가운데 그림. `clock` 이 `turns - 1` 에서 `turns` 까지 흐르는 동안 앞 그림에서 새 그림으로 바뀐다.
private struct EmberRing: View, Animatable {
    let mark: RoomBoard.Mark
    let from: RoomBoard.Mark?
    /// 큰 그림인가(에이전트와 둘이 쓰는 방 · 답변 필요). 아니면 둘레의 점과 작은 그림이다.
    let full: Bool
    let wasFull: Bool
    let seats: [RoomRing.Seat]
    let out: Bool
    let k: CGFloat
    let p: HandePalette
    let turns: Int
    var clock: Double

    var animatableData: Double {
        get { clock }
        set { clock = newValue }
    }

    /// 바뀐 뒤 흐른 시간. 멈춰 있으면 끝난 모습이다.
    private var motion: EmberMotion {
        EmberMotion(t: from == nil ? EmberMotion.duration : (clock - Double(turns - 1)) * EmberMotion.duration)
    }

    var body: some View {
        let m = motion
        let before = m.t < EmberMotion.duration ? from : nil
        ZStack {
            disc(p.ringBg)
            if out {
                ring
            } else if mark == .answer {
                // 새 원이 가운데에서 차며 앞 그림을 덮는다.
                if let before {
                    if !wasFull { ring }
                    drawing(before, wasFull, nil)
                }
                disc(p.accent).scaleEffect(m.fill)
                drawing(.answer, true, nil).opacity(m.ask)
            } else {
                if !full { ring }
                if let before, before != .answer, !(before.burns && mark.burns) {
                    if before.burns {
                        flame(drawing(before, wasFull, nil), full: wasFull, x: 1 - 0.3 * m.fall, y: 1 - 0.9 * m.fall).opacity(1 - m.fall)
                    } else {
                        drawing(before, wasFull, nil).opacity(1 - m.cool)
                    }
                }
                if mark.burns {
                    flame(drawing(mark, full, nil), full: full, x: 0.7 + 0.3 * m.rise, y: 0.15 + 0.85 * m.rise)
                } else {
                    drawing(mark, full, mark == .unread ? m : nil).opacity(mark == .read ? m.cool : 1)
                }
                if before == .answer { disc(p.accent).scaleEffect(1 - m.drain) }
            }
        }
        .frame(width: 44 * k, height: 44 * k)
    }

    private func disc(_ color: Color) -> some View {
        Circle().fill(color)
            .overlay(Circle().stroke(p.paneEdge, lineWidth: p.lineWidth * k))
            .frame(width: 42 * k, height: 42 * k)
    }

    /// 불은 바닥을 딛고 서고 주저앉는다.
    private func flame(_ view: some View, full: Bool, x: Double, y: Double) -> some View {
        view.scaleEffect(x: x, y: y, anchor: UnitPoint(x: 0.5, y: (full ? 37.6 : 28.9) / 44))
    }

    @ViewBuilder private func drawing(_ mark: RoomBoard.Mark, _ full: Bool, _ motion: EmberMotion?) -> some View {
        let strokes = (full ? EmberArt.full : EmberArt.small)[mark] ?? []
        ZStack {
            ForEach(strokes.indices, id: \.self) { index in
                let stroke = strokes[index]
                if stroke.ink != .core || p.isDay {
                    line(stroke, full, mark, drawn: motion?.smoke ?? 1)
                        .opacity(stroke.ink == .smoke ? 1 : motion?.embers ?? 1)
                }
            }
        }
    }

    @ViewBuilder private func line(_ stroke: EmberArt.Stroke, _ full: Bool, _ mark: RoomBoard.Mark, drawn: Double) -> some View {
        let path = stroke.path.applying(CGAffineTransform(scaleX: k, y: k))
        switch stroke.ink {
        case .seed: path.fill(p.onAccent)
        case .flame: path.fill(p.agent)
        case .heart: path.fill(p.ringBg)
        case .ask: path.stroke(p.onAccent, style: pen(4.2))
        case .hollow: path.stroke(p.agent, style: pen(full ? 2.6 : 1.8, cap: .butt))
        case .smoke: path.trim(from: 0, to: drawn).stroke(p.flame, style: pen(full ? 3.8 : 2))
        case .hot: path.stroke(p.flame, style: pen(full ? 5.2 : 2.5))
        case .gap: path.stroke(p.ringBg, style: pen(mark == .read ? 7.6 : full ? 8 : 4))
        case .cool: path.stroke(p.coal, style: pen(4.8))
        case .core: path.stroke(p.ringBg, style: pen(1.8))
        }
    }

    private func pen(_ width: CGFloat, cap: CGLineCap = .round) -> StrokeStyle {
        StrokeStyle(lineWidth: width * k, lineCap: cap, lineJoin: .round)
    }

    @ViewBuilder private var ring: some View {
        Circle().stroke(p.ringLine, lineWidth: 1.5 * k)
            .frame(width: 28 * k, height: 28 * k)
        let points = RoomRing.points(count: seats.count)
        ForEach(seats.indices, id: \.self) { index in
            seat(seats[index])
                .position(x: points[index].x * k, y: points[index].y * k)
        }
    }

    /// 점 하나. 바탕색 테두리를 둘러 고리에서 떼어 놓는다. 낮불의 에이전트는 ◆ 다.
    @ViewBuilder private func seat(_ seat: RoomRing.Seat) -> some View {
        let fill = out ? p.ringBg : seat == .agent ? p.agent : p.person
        let edge = out ? p.lineStrong : p.ringBg
        let width = (out ? 1.5 : 2) * k
        if seat == .agent && p.isDay {
            Rectangle().fill(fill)
                .overlay(Rectangle().stroke(edge, lineWidth: width))
                .frame(width: 8.4 * k, height: 8.4 * k)
                .rotationEffect(.degrees(45))
        } else {
            Circle().fill(fill)
                .overlay(Circle().stroke(edge, lineWidth: width))
                .frame(width: 10.8 * k, height: 10.8 * k)
        }
    }
}

/// 「불씨」의 도형(44 격자) — 웹 `icons.js` EMBER · EMBER_SMALL 과 같은 글자다. 먼저 적은 것이 아래에 그려진다.
enum EmberArt {
    enum Ink: String {
        case ask, seed, flame, heart, smoke, hot, gap, hollow, cool, core
    }

    struct Stroke {
        let ink: Ink
        let d: String
        let path: Path

        init(_ ink: Ink, _ d: String) {
            self.ink = ink
            self.d = d
            path = OpeningArt.path(d)
        }
    }

    static let full: [RoomBoard.Mark: [Stroke]] = [
        .answer: [
            Stroke(.ask, "M14.6 14.8 c0.3 -4.3 3.5 -7.1 7.6 -7.1 4.3 0 7.5 2.8 7.5 6.6 0 5 -7.7 5.2 -7.7 10"),
            Stroke(.seed, "M22.22 27.41 C25.11 29.7 26.44 31.55 26.44 33.92 A4.44 4.44 0 0 1 17.56 33.92 c0 -1.48 0.67 -2.59 1.63 -3.55 0.3 0.67 0.74 1.04 1.33 1.18 C20.37 30 20.89 28.45 22.22 27.41 z"),
        ],
        .work: [
            Stroke(.flame, "M22 5.51 c1.12 5.12 6.32 7.44 7.44 13.21 1.21 -0.93 1.86 -2.33 2.05 -4.28 2.42 2.79 3.72 6.04 3.72 9.67 C35.21 31.83 29.44 37.6 22 37.6 S8.79 31.83 8.79 24.2 c0 -3.72 1.4 -7.07 3.91 -9.77 0.19 1.95 0.84 3.44 2.05 4.37 C15.49 13.42 17.82 8.95 22 5.51 z"),
            Stroke(.heart, "M22.28 22.25 c3.26 2.7 5.12 5.02 5.12 7.91 a5.3 5.3 0 0 1 -10.7 0 c0 -1.86 0.74 -3.26 1.95 -4.56 0.47 1.02 1.02 1.58 1.86 1.77 -0.19 -1.95 0.37 -3.72 1.77 -5.12 z"),
        ],
        .unread: [
            Stroke(.smoke, "M22 23 c-5.1 -3.06 -5.1 -5.78 0 -8.5 s5.1 -5.61 0 -8.5"),
            Stroke(.hot, "M11.8 28.4 L32.2 35.6"),
            Stroke(.gap, "M11.8 35.6 L32.2 28.4"),
            Stroke(.hot, "M11.8 35.6 L32.2 28.4"),
        ],
        .wait: [
            Stroke(.hollow, "M22 7.07 c1.01 4.62 5.71 6.72 6.72 11.93 1.09 -0.84 1.68 -2.1 1.85 -3.86 2.18 2.52 3.36 5.46 3.36 8.74 C33.93 30.84 28.72 36.05 22 36.05 S10.07 30.84 10.07 23.95 c0 -3.36 1.26 -6.38 3.53 -8.82 0.17 1.76 0.76 3.11 1.85 3.95 C16.12 14.21 18.22 10.18 22 7.07 z"),
        ],
        .read: [
            Stroke(.cool, "M12 22.3 L32 29.7"),
            Stroke(.core, "M12 22.3 L32 29.7"),
            Stroke(.gap, "M12 29.7 L32 22.3"),
            Stroke(.cool, "M12 29.7 L32 22.3"),
            Stroke(.core, "M12 29.7 L32 22.3"),
        ],
    ]

    /// 사람들이 있는 방의 가운데. 답변 필요는 큰 그림을 쓰고, 읽은 방은 점만 둔다.
    static let small: [RoomBoard.Mark: [Stroke]] = [
        .work: [
            Stroke(.flame, "M22 15.08 c0.48 2.2 2.72 3.2 3.2 5.68 0.52 -0.4 0.8 -1 0.88 -1.84 1.04 1.2 1.6 2.6 1.6 4.16 C27.68 26.4 25.2 28.88 22 28.88 S16.32 26.4 16.32 23.12 c0 -1.6 0.6 -3.04 1.68 -4.2 0.08 0.84 0.36 1.48 0.88 1.88 C19.2 18.48 20.2 16.56 22 15.08 z"),
        ],
        .unread: [
            Stroke(.smoke, "M22 22 c-2.64 -1.58 -2.64 -2.99 0 -4.4 s2.64 -2.9 0 -4.4"),
            Stroke(.hot, "M17.6 25.2 L26.4 27.8"),
            Stroke(.gap, "M17.6 27.8 L26.4 25.2"),
            Stroke(.hot, "M17.6 27.8 L26.4 25.2"),
        ],
        .wait: [
            Stroke(.hollow, "M22 15.77 c0.43 1.98 2.45 2.88 2.88 5.11 0.47 -0.36 0.72 -0.9 0.79 -1.66 0.94 1.08 1.44 2.34 1.44 3.74 C27.11 25.96 24.88 28.19 22 28.19 S16.89 25.96 16.89 23.01 c0 -1.44 0.54 -2.74 1.51 -3.78 0.07 0.76 0.32 1.33 0.79 1.69 C19.48 18.83 20.38 17.1 22 15.77 z"),
        ],
    ]
}

/// 에이전트가 말을 마치는 때(`RoomBoard.speechWait`)에 한 번 다시 그린다 — 그 사이 다른 일이 없어도 상태가 바뀌게.
struct SpeechEnd: ViewModifier {
    let last: Date?
    let wait: TimeInterval
    @Binding var clock: Date

    func body(content: Content) -> some View {
        // 새 글이 오면 앞의 기다림은 취소된다.
        content.task(id: wait > 0 ? last : nil) {
            guard wait > 0 else { return }
            try? await Task.sleep(nanoseconds: UInt64((wait + 0.05) * 1_000_000_000))
            if !Task.isCancelled { clock = Date() }
        }
    }
}

/// 큰 둘레 그림(웹 `bigRing` — 220 격자에서 여백 10 을 잘라 200 으로 그린다). 불이 켜지면 실선 고리에 둘러앉은 여섯이고,
/// 꺼지면 점선 고리다(빈 목록과 빈 방은 내 자리 하나).
struct BigRingArt: View {
    var seats: [RoomRing.Seat] = [.person, .agent, .person, .agent, .person, .person]
    var lit = true
    var size: CGFloat = 200
    @Environment(\.hande) private var p

    var body: some View {
        let k = size / 200
        let points = RoomRing.points(count: seats.count, center: 100, radius: 78)
        ZStack {
            Circle()
                .stroke(lit || p == .sun ? p.ringLine : p.lineStrong, style: StrokeStyle(lineWidth: 1.5 * k, dash: lit ? [] : [4 * k, 6 * k]))
                .frame(width: 156 * k, height: 156 * k)
            if lit {
                RoomRingMark.firePath
                    .applying(CGAffineTransform(scaleX: k, y: k).translatedBy(x: 64, y: 60).scaledBy(x: 3, y: 3))
                    .fill(p.flame)
            }
            ForEach(seats.indices, id: \.self) { index in
                seat(seats[index], k).position(x: points[index].x * k, y: points[index].y * k)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// 표지와 달리 테두리가 없다.
    @ViewBuilder private func seat(_ seat: RoomRing.Seat, _ k: CGFloat) -> some View {
        if seat == .agent && p.isDay {
            Rectangle().fill(p.agent).frame(width: 18 * k, height: 18 * k).rotationEffect(.degrees(45))
        } else {
            Circle().fill(seat == .agent ? p.agent : p.person).frame(width: 22 * k, height: 22 * k)
        }
    }
}
