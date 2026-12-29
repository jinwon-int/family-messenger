// 선으로 그린 아이콘 한 벌(「A 둘레」, #1174): 24 격자, 굵기 `icon-w`, 둥근 끝. 색은 놓인 자리의 글자색이다.
// 모양은 웹 `icons.js` LINE_ICONS 의 path 그대로다 — 웹 시험 web/hande/tests/app-tokens.test.mjs 가 이름과 path 를 하나씩 대조한다.
// 웹에 없는 것은 둘이다: `lastSaid`(「내 마지막 말」을 단추로 여는 것은 iOS 뿐이다)와 `reply`(밀어서 답장은 앱에만 있다). 화면을 옮기는 묶음마다
// 그 화면이 쓰는 것만 더한다.
import SwiftUI

enum HandeLine: CaseIterable {
    case order, bell, bellOff, plus, menu, close, back, next, up, down, alert, more, attach, send, photo, doc, book, copy, share, link, lastSaid, reply

    /// 24 격자의 path. 웹의 `circle(…)` 은 펼쳐 적는다.
    var paths: [String] {
        switch self {
        case .order: return ["M4 7h9M4 12h6M4 17h9", "M18 5v14M15 8l3-3 3 3M15 16l3 3 3-3"]
        case .bell: return ["M6 16v-5a6 6 0 0 1 12 0v5l1.5 2h-15z", "M10 21h4"]
        case .bellOff: return ["M8.5 6.1A6 6 0 0 1 18 11v4M6 11v5l-1.5 2H16M10 21h4M4 4l16 16"]
        case .plus: return ["M12 5v14M5 12h14"]
        case .menu: return ["M4 7h9M17 7h3M4 17h3M11 17h9", "M13 7a2 2 0 1 0 4 0a2 2 0 1 0 -4 0Z", "M7 17a2 2 0 1 0 4 0a2 2 0 1 0 -4 0Z"]
        case .close: return ["M6 6l12 12M18 6L6 18"]
        case .back: return ["M15 5l-7 7 7 7"]
        case .next: return ["M9 5l7 7-7 7"]
        case .up: return ["M6 15l6-6 6 6"]
        case .down: return ["M6 9l6 6 6-6"]
        case .alert: return ["M3.5 12a8.5 8.5 0 1 0 17 0a8.5 8.5 0 1 0 -17 0Z", "M12 7.5v5.5M12 16.2v.1"]
        case .more: return ["M3.8 12a1.2 1.2 0 1 0 2.4 0a1.2 1.2 0 1 0 -2.4 0Z", "M10.8 12a1.2 1.2 0 1 0 2.4 0a1.2 1.2 0 1 0 -2.4 0Z",
                            "M17.8 12a1.2 1.2 0 1 0 2.4 0a1.2 1.2 0 1 0 -2.4 0Z"]
        case .attach: return ["M19 11.5l-7.2 7.2a4.5 4.5 0 0 1-6.4-6.4l7.7-7.7a3 3 0 0 1 4.3 4.3l-7.6 7.6a1.5 1.5 0 0 1-2.2-2.1l6.7-6.7"]
        case .send: return ["M12 19V5M6 11l6-6 6 6"]
        case .photo: return ["M6 5h12a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2z", "M4.5 16.5l4.5-4.5 3.5 3.5 2.5-2.5 4.5 4",
                             "M14.2 9.5a1.3 1.3 0 1 0 2.6 0a1.3 1.3 0 1 0 -2.6 0Z"]
        case .doc: return ["M6 3.5h8l4 4V20.5H6z", "M9 11h6M9 14.5h6"]
        case .book: return ["M5 5a2 2 0 0 1 2-2h12v15H7a2 2 0 0 0-2 2z", "M5 20a2 2 0 0 0 2 1.5h12V18"]
        case .copy: return ["M10 8h7a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-7a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2z",
                            "M16 8V6a2 2 0 0 0-2-2H7a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h1"]
        case .share: return ["M12 15V4M8 7.5L12 4l4 3.5M5 13v5a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-5"]
        case .link: return ["M10 14a4 4 0 0 0 5.7 0l3-3A4 4 0 0 0 13 5.3l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1"]
        case .lastSaid: return ["M6 4.5h12a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-1v3.5l-4-3.5H6a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2z", "M12 13.5V8M9.5 10.5L12 8l2.5 2.5"]
        case .reply: return ["M9.5 6L4 11.5L9.5 17M4 11.5h9.5a6.5 6.5 0 0 1 6.5 6.5v.5"]
        }
    }

    /// 화살표처럼 작게 쓰는 것은 테마와 상관없이 굵기 2 다.
    var strong: Bool {
        switch self {
        case .next, .up, .down, .alert: return true
        default: return false
        }
    }

    /// 24 격자의 그림. 한 번만 읽어 둔다(목록 줄마다 다시 읽지 않는다).
    var path: Path { Self.drawn[self] ?? Path() }

    private static let drawn: [HandeLine: Path] = Dictionary(uniqueKeysWithValues: allCases.map { line in
        (line, line.paths.reduce(into: Path()) { $0.addPath(OpeningArt.path($1)) })
    })
}

/// 선 아이콘 하나. 곁에 글자가 있거나 단추에 이름이 있는 장식이라 보조기기에는 숨긴다. 아이콘만으로 뜻을 전하는 자리는 `label` 을 준다.
struct HandeLineIcon: View {
    let line: HandeLine
    var size: CGFloat
    var label: String?
    @Environment(\.hande) private var p

    init(_ line: HandeLine, size: CGFloat = 20, label: String? = nil) {
        self.line = line
        self.size = size
        self.label = label
    }

    var body: some View {
        if let label {
            drawing.accessibilityElement().accessibilityLabel(label)
        } else {
            drawing.accessibilityHidden(true)
        }
    }

    private var drawing: some View {
        let scale = size / 24
        return line.path
            .applying(CGAffineTransform(scaleX: scale, y: scale))
            .stroke(style: StrokeStyle(lineWidth: (line.strong ? 2 : p.iconWidth) * scale, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }
}

/// 아이콘만 있는 단추 한 칸(44): 평소에는 면이 없고 누르는 동안만 깐다. 꺼지면 다른 단추처럼 점선 테두리에 꺼진 글자색이다.
struct HandeToolStyle: ButtonStyle {
    /// 비우면 목록 머리의 글자색(`onHead`).
    var color: Color?
    /// 꺼짐이 아니라 「이미 그렇게 되어 있음」을 뜻하는 단추(맨 위에 고정된 방의 핀)는 색을 그대로 둔다.
    var fades = true
    /// 아이콘 옆에 글이 붙는 단추(방 머리의 뒤로) — 폭을 내용에 맞춘다.
    var wide = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(HandeToolFace(color: color, fades: fades, pressed: configuration.isPressed, wide: wide))
    }
}

/// `HandeToolStyle` 의 모양. 단추 모양을 받지 않는 메뉴의 라벨에도 쓴다.
struct HandeToolFace: ViewModifier {
    var color: Color?
    var fades = true
    var pressed = false
    var side: CGFloat = 44
    var wide = false
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        let off = fades && !enabled
        let box = RoundedRectangle(cornerRadius: Hande.radiusS)
        return content
            .foregroundStyle(off ? p.disabledFg : color ?? p.onHead)
            .frame(width: wide ? nil : side, height: side)
            .background(box.fill(pressed ? p.press : Color.clear))
            .overlay(box.strokeBorder(off ? p.lineStrong : Color.clear, style: StrokeStyle(lineWidth: p.lineWidth, dash: [5, 4])))
            .contentShape(Rectangle())
    }
}
