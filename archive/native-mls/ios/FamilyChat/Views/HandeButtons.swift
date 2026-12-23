// 단추와 고르는 칸 한 벌(「A 둘레」, #1174). 상태별 색과 선은 `HandePalette.buttonFace` 하나가 정하고, 여기서는 놓이는 자리마다 크기만 다르다.
// 아이콘만 있는 단추는 `HandeToolStyle`, 말풍선 안의 작은 단추는 `RowButtonStyle` 이다. 시작 화면은 아직 옛 `HandePrimaryButtonStyle` 들을 쓴다.
import SwiftUI

struct HandeButtonStyle: ButtonStyle {
    let kind: HandePalette.ButtonKind
    var font = Font.callout
    var radius = Hande.radiusM
    var minHeight: CGFloat = 48
    var insetX: CGFloat = 18
    /// 놓인 폭을 다 쓴다. 끄면 글자만큼만.
    var wide = true
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let face = p.buttonFace(kind, pressed: configuration.isPressed, enabled: enabled)
        let box = RoundedRectangle(cornerRadius: radius)
        // 채운 단추의 글자만 더 굵다.
        let filled = kind == .primary || kind == .send
        return configuration.label
            .font(font.weight(filled ? .bold : .semibold))
            .foregroundStyle(face.text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, insetX)
            .padding(.vertical, 6)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: minHeight)
            .background(box.fill(face.fill))
            .overlay(box.strokeBorder(face.stroke, style: face.strokeStyle))
            .contentShape(box)
    }
}

extension ButtonStyle where Self == HandeButtonStyle {
    /// 시트 맨 아래의 단추(48).
    static func sheet(_ kind: HandePalette.ButtonKind) -> HandeButtonStyle { HandeButtonStyle(kind: kind) }

    /// 시트 속 카드의 단추(44).
    static func notice(_ kind: HandePalette.ButtonKind, insetX: CGFloat = 18, wide: Bool = true) -> HandeButtonStyle {
        HandeButtonStyle(kind: kind, font: .subheadline, minHeight: 44, insetX: insetX, wide: wide)
    }

    /// 질문 카드와 도크의 단추(44). 보내기 · 답 쓰기는 `.send`, 「질문으로 가기」는 `.primary`, 「답변 안 함」은 `.secondary`.
    static func turn(_ kind: HandePalette.ButtonKind, insetX: CGFloat = 20) -> HandeButtonStyle {
        HandeButtonStyle(kind: kind, font: .subheadline, radius: Hande.radiusS, minHeight: 44, insetX: insetX)
    }

    /// 허락 카드의 두 단추(46). 질문 카드보다 한 단계 크다.
    static func approval(_ kind: HandePalette.ButtonKind) -> HandeButtonStyle {
        HandeButtonStyle(kind: kind, minHeight: 46, insetX: 28)
    }
}

/// 나란한 단추 둘: 앞의 것은 넓게, 뒤의 것은 제 글자만큼(`even` 이면 똑같이 나눈다). 아주 큰 글자에서는 위아래로 놓는다.
struct ButtonPair<Main: View, Other: View>: View {
    var even = false
    @ViewBuilder let main: () -> Main
    @ViewBuilder let other: () -> Other
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                main()
                other()
            }
        } else {
            HStack(spacing: 8) {
                main()
                other().fixedSize(horizontal: !even, vertical: false)
            }
        }
    }
}

/// 글자 단추(「이름 바꾸기」 「복사」 「열기」 「지우기」): 바탕도 선도 없이 글자만, 누르는 자리는 44.
struct TextButtonStyle: ButtonStyle {
    var danger = false
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let box = RoundedRectangle(cornerRadius: Hande.radiusS)
        let ink = danger ? p.warnText : p.agentText
        return configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(enabled ? ink : p.disabledFg)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(box.fill(configuration.isPressed ? p.press : Color.clear))
            .overlay(box.strokeBorder(enabled ? Color.clear : p.lineStrong, style: StrokeStyle(lineWidth: p.lineWidth, dash: [5, 4])))
            .contentShape(box)
    }
}

/// 줄 전체가 단추일 때(지문 줄 · 설정의 계정 줄): 누르는 동안만 내용보다 8 바깥까지 바탕을 깐다.
struct RowPressStyle: ButtonStyle {
    @Environment(\.hande) private var p

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 6).fill(configuration.isPressed ? p.press : Color.clear).padding(.horizontal, -8))
    }
}

// MARK: 고르는 칸

/// 고르는 칸: 여러 개면 네모에 체크, 하나만이면 동그라미에 점. 질문 카드는 22, 시트의 네모는 24 · 동그라미는 18. 글자와 함께 커진다.
struct PickMark: View {
    private let round, picked, pressed, off: Bool
    private let paper: Color?
    private let side: CGFloat
    @ScaledMetric private var size: CGFloat
    @Environment(\.hande) private var p

    /// `paper` = 칸 안의 색. 비우면 밤에는 질문 카드와 같은 면, 볕과 낮불에는 흰 면이다. `off` = 잠긴 칸(점선).
    init(round: Bool = false, picked: Bool, pressed: Bool = false, off: Bool = false, paper: Color? = nil, side: CGFloat = 22) {
        self.round = round
        self.picked = picked
        self.pressed = pressed
        self.off = off
        self.paper = paper
        self.side = side
        _size = ScaledMetric(wrappedValue: side, relativeTo: .callout)
    }

    var body: some View {
        let unit = size / side
        let paper = self.paper ?? (p.edgeGlow == nil ? p.surface : p.agentSoft)
        let line = picked || pressed ? p.accent : p.lineStrong
        let edge = StrokeStyle(lineWidth: 2 * unit, dash: off ? [4 * unit, 3 * unit] : [])
        Group {
            if round {
                Circle().fill(picked ? p.accent : paper)
                    .overlay {
                        if picked {
                            Circle().fill(paper).padding(2 * unit)
                            Circle().fill(p.accent).padding(6 * unit)
                        }
                    }
                    .overlay(Circle().strokeBorder(line, style: edge))
            } else {
                let box = RoundedRectangle(cornerRadius: 5 * unit)
                box.fill(picked ? p.accent : paper)
                    .overlay {
                        if picked { PickCheck().fill(paper).padding(2 * unit) }
                    }
                    .overlay(box.strokeBorder(line, style: edge))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 네모 칸의 체크(웹 `.choice-check` 와 같은 모양).
private struct PickCheck: Shape {
    func path(in rect: CGRect) -> Path {
        let corners: [CGPoint] = [
            CGPoint(x: 0.12, y: 0.50), CGPoint(x: 0.24, y: 0.38), CGPoint(x: 0.42, y: 0.56),
            CGPoint(x: 0.76, y: 0.18), CGPoint(x: 0.88, y: 0.30), CGPoint(x: 0.42, y: 0.80),
        ]
        var path = Path()
        path.addLines(corners.map { CGPoint(x: rect.minX + rect.width * $0.x, y: rect.minY + rect.height * $0.y) })
        path.closeSubpath()
        return path
    }
}

/// 켜고 끄는 줄: 글은 왼쪽, 네모 칸은 오른쪽. 줄 전체를 누르고, 화면 읽기에는 스위치로 읽힌다.
struct CheckRowStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 12) {
                configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                PickMark(picked: configuration.isOn, side: 24)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}
