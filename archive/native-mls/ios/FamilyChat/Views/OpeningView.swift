// 오프닝 화면(#414 → 디자인 4차 2026-12-05): 해 진 하늘의 은하수 아래, 모닥불가에 모인 사람 다섯 · 에이전트 넷 + hande 워드마크.
// 그림은 4차 채택본의 세로 합본(`HandeOpening`, 780×1688 = 390×844 @2x — 하늘 이미지 + 산·나무·모닥불·인물 벡터를 합친 것,
// 원본은 docs/design/opening/)을 화면 전체에 cover 로 깐다. 글자는 그림 아래쪽 어두운 땅 위, 화면 아래에서 64pt.
// 앱이 시작해서 첫 등록 확인(`.checking`, #654)이 끝날 때까지 보인다(RootView) — 그 사이 「이 기기 등록」이 스치지 않게.
// 확인이 금방 끝나도 차가운 시작 뒤 최소 2초는 보인다(`OpeningHold`, 4차 후속). 알림으로 연 실행은 기다리지 않는다.
import SwiftUI
import FamilyMLSCore

struct OpeningView: View {
    /// 바깥에서 고른 테마. 그림 안쪽은 늘 밤 팔레트다.
    @Environment(\.hande) private var chosen

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                // 그림이 덜 그려진 순간·가장자리에 보이는 바탕 — 그림 맨 아래 땅 색과 같은 계열.
                OpeningArt.ground
                Image("HandeOpening")
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                VStack(spacing: 0) {
                    // 불빛 번짐은 오프닝의 워드마크에만 있다.
                    HandeWordmark(size: 42, color: OpeningArt.wordmark)
                        .shadow(color: HandePalette.night.flame.opacity(0.18), radius: 14)
                    Text(Strings.openingKorean)
                        .font(.footnote.weight(.medium))
                        .kerning(8)
                        .padding(.leading, 8)
                        .foregroundStyle(OpeningArt.koreanMark)
                        .padding(.top, 14)
                    Text(Strings.openingTagline)
                        .font(.footnote)
                        .foregroundStyle(OpeningArt.tagline)
                        .padding(.top, 10)
                    LoadingEmbers(still: chosen.isDay).padding(.top, 22)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 64)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .ignoresSafeArea()
        }
        .ignoresSafeArea()
        // 그림은 테마와 무관하게 늘 밤하늘이다 — 낮불 팔레트를 받으면 자리 점이 먹색이 되어 하늘에 묻힌다. 밤 팔레트로 고정.
        .environment(\.hande, .night)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Strings.openingAccessibility)
    }
}

/// 준비 중 표시: 사람 둘과 에이전트 하나의 자리 점이 차례로 밝아진다. 낮불(e-ink)과 움직임 줄이기에서는 셋 다 켜진 채 멈춰 있다.
private struct LoadingEmbers: View {
    let still: Bool
    private static let interval = 0.45
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if still || reduceMotion {
            row(lit: nil)
        } else {
            TimelineView(.periodic(from: .now, by: Self.interval)) { timeline in
                let lit = Int(timeline.date.timeIntervalSinceReferenceDate / Self.interval) % 3
                row(lit: lit).animation(.easeInOut(duration: Self.interval * 0.6), value: lit)
            }
        }
    }

    private func row(lit: Int?) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { index in
                SeatDot(agent: index == 2).opacity(lit == nil || lit == index ? 1 : 0.3)
            }
        }
    }
}

/// 오프닝 · 워드마크가 함께 쓰는 색과 path 도우미. 4차부터 오프닝 장면은 그림 파일이라 여기서 그리지 않는다
/// (3차까지의 Canvas 장면 코드는 git 이력에 있다). `path` 는 Theme(워드마크 · 아이콘) · HandeLineIcon · RoomRingMark 가 쓴다.
enum OpeningArt {
    static let ground = rgb(0x0b0d17)
    static let wordmark = rgb(0xf8ead3), koreanMark = rgb(0xe8b678), tagline = rgb(0xcdb8a0)

    /// path 문자열 → Path(짧아서 프레임마다 다시 해석해도 싸다 — 공유 캐시를 두지 않는다).
    static func path(_ d: String) -> Path {
        var p = Path()
        for command in SVGPathData.parse(d) ?? [] {
            switch command {
            case .move(let a): p.move(to: CGPoint(x: a.x, y: a.y))
            case .line(let a): p.addLine(to: CGPoint(x: a.x, y: a.y))
            case .cubic(let c1, let c2, let e):
                p.addCurve(to: CGPoint(x: e.x, y: e.y), control1: CGPoint(x: c1.x, y: c1.y), control2: CGPoint(x: c2.x, y: c2.y))
            case .quad(let q, let e): p.addQuadCurve(to: CGPoint(x: e.x, y: e.y), control: CGPoint(x: q.x, y: q.y))
            case .close: p.closeSubpath()
            }
        }
        return p
    }

    static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
}
