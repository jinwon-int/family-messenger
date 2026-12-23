// 둘레 표지(「A 둘레」, #1174): 불을 둘러앉은 모양으로 「누가 있는 방인가」를 보인다. 첫 글자를 딴 표지를 대신한다.
// 모양과 치수는 웹 `icons.js` ringMark · bigRing 과 같다. 누가 어디에 앉는지는 Core `RoomRing` 이 정한다.
import SwiftUI
import FamilyMLSCore

/// 방 앞의 동그라미(44 격자로 그려 목록에서 42). 둘레의 점이 멤버이고 나는 늘 맨 아래다. 답변 필요이거나 다 말한 새 글이 있으면 가운데 불이 켜진다 —
/// 불만으로 알리지 않는다: 켜질 때는 오른쪽에 「답변 필요」나 「새 글」 글자가 늘 같이 있다.
/// 멈춘 방과 닫힌 방은 속이 빈 점, 알림만 오는 방은 둥근 네모에 종이다. 그림은 장식이고 방 종류만 보조기기에 말로 알린다.
struct RoomRingMark: View {
    let kind: RoomBoard.Kind
    var seats: [RoomRing.Seat] = [.person]
    var lit = false
    var out = false
    var size: CGFloat = 42
    @Environment(\.hande) private var p

    /// 가운데 불(24 격자) — 웹 `icons.js` RING_FIRE.
    static let fire = "M12 2.5c4.3 4 6.6 7.2 6.6 11a6.6 6.6 0 0 1-13.2 0c0-2.4 1.1-4.2 2.6-5.8.5 1.3 1.2 2 2.1 2.3-.4-2.9.2-5.4 1.9-7.5z"
    static let firePath = OpeningArt.path(fire)

    /// 44 격자 → 화면.
    private var k: CGFloat { size / 44 }

    var body: some View {
        ZStack {
            if kind == .service { bell } else { ring }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Strings.roomKindLabel(kind))
    }

    @ViewBuilder private var ring: some View {
        Circle().fill(p.ringBg)
            .overlay(Circle().stroke(p.paneEdge, lineWidth: p.lineWidth * k))
            .frame(width: 42 * k, height: 42 * k)
        Circle().stroke(p.ringLine, lineWidth: 1.5 * k)
            .frame(width: 28 * k, height: 28 * k)
        if lit && !out {
            Self.firePath
                .applying(CGAffineTransform(scaleX: k, y: k).translatedBy(x: 14.2, y: 13.4).scaledBy(x: 0.65, y: 0.65))
                .fill(p.flame)
        }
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

    @ViewBuilder private var bell: some View {
        let box = RoundedRectangle(cornerRadius: Hande.radiusS)
        box.fill(p.ringBg)
            .overlay(box.strokeBorder(out ? p.lineStrong : p.paneEdge, lineWidth: out ? 1.5 : p.lineWidth))
        HandeLineIcon(.bell, size: 22 * k).foregroundStyle(p.text2)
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
