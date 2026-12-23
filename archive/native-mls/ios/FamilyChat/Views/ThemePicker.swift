// 설정 「화면」의 테마 고르기(「A 둘레」, #1174): 그 테마로 그린 작은 그림, 라디오와 이름. 고르면 바로 바뀐다.
// 고른 것은 테두리 · 라디오 · 굵은 이름으로 함께 알린다(색만 쓰지 않는다).
import SwiftUI

struct ThemePicker: View {
    @Binding var picked: HandeThemeMode

    var body: some View {
        RadioGrid(rowGap: 12) {
            ForEach(HandeThemeMode.allCases) { mode in
                let on = mode == picked
                Button { picked = mode } label: {
                    VStack(spacing: 6) {
                        ThemeThumb(mode: mode, picked: on)
                        RadioLabel(text: Strings.themeModeName(mode), picked: on)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Strings.themeModeName(mode))
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("settings-theme-\(mode.rawValue)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Strings.themeLabel)
        .accessibilityIdentifier("settings-theme")
    }
}

/// 고를 것 넷을 한 줄에 놓는다(테마 · ↑/↓ 키 이동). 아주 큰 글자에서는 두 줄로 — 한 줄에 두면 이름이 잘린다.
struct RadioGrid<Content: View>: View {
    var rowGap: CGFloat = 0
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let column = GridItem(.flexible(), spacing: 8, alignment: .top)
        LazyVGrid(columns: Array(repeating: column, count: typeSize.isAccessibilitySize ? 2 : 4), spacing: rowGap) { content() }
    }
}

/// 라디오와 이름. 옆에 다 안 들어가면 이름이 아래로 내려간다.
struct RadioLabel: View {
    let text: String
    let picked: Bool
    @Environment(\.hande) private var p

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) { parts }
            VStack(spacing: 2) { parts }
        }
        .foregroundStyle(p.text)
    }

    @ViewBuilder
    private var parts: some View {
        PickMark(round: true, picked: picked, side: 18)
        Text(text).font(.callout.weight(picked ? .bold : .regular)).lineLimit(1)
    }
}

/// 테마의 축소 그림: 목록 칸과 말풍선 둘(에이전트 · 나). 「시스템」은 반은 볕, 반은 밤이다. 색은 지금 테마와 상관없이 그 테마의 것이다.
private struct ThemeThumb: View {
    let mode: HandeThemeMode
    let picked: Bool
    @Environment(\.hande) private var p

    var body: some View {
        Group {
            if mode == .auto {
                HStack(spacing: 0) {
                    Rectangle().fill(HandePalette.sun.bg)
                    Rectangle().fill(HandePalette.night.bg)
                }
            } else {
                scene(mode.palette)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .padding(3)
        .frame(height: 60)
        .overlay(RoundedRectangle(cornerRadius: Hande.radiusS).strokeBorder(picked ? p.accent : p.lineStrong, lineWidth: picked ? 2 : p.lineWidth))
        .accessibilityHidden(true)
    }

    private func scene(_ paint: HandePalette) -> some View {
        GeometryReader { area in
            let pane = area.size.width * 0.34
            let chat = area.size.width - pane - 10
            HStack(spacing: 0) {
                // 낮불의 목록 칸은 대화 칸과 같은 흰색이라 그대로 그리면 나뉘어 보이지 않는다.
                Rectangle().fill(paint.isDay ? paint.surface2 : paint.bgPane).frame(width: pane)
                VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 4).fill(paint.agentSoft)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(paint.agentLine, lineWidth: 1.5))
                        .frame(width: chat * 0.7, height: 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 0)
                    RoundedRectangle(cornerRadius: 4).fill(paint.me)
                        .frame(width: chat * 0.55, height: 9)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 7)
                .background(paint.bg)
            }
        }
    }
}
