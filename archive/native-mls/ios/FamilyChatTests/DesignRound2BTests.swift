import XCTest
import SwiftUI
import FamilyMLSCore
@testable import FamilyChat

/// 디자인 2차-B(2026-10-31): 낮불 세부(B1) · 컴포넌트 상태표(B3)의 값(순수 값만 — 그리기는 CI 의 컴파일로 확인).
final class DesignRound2BTests: XCTestCase {
    /// 꺼진 단추: 세 테마의 네 단추가 모두 같다 — 바탕 없이 점선 테두리 + 꺼진 글자색(투명도로 흐리지 않는다).
    func testDisabledButtons() {
        for palette in [HandePalette.night, .day, .sun] {
            for kind in HandePalette.ButtonKind.allCases {
                let off = HandeButtonFace(fill: .clear, stroke: palette.lineStrong, text: palette.disabledFg,
                                          lineWidth: palette.lineWidth, dash: [5, 4])
                XCTAssertEqual(palette.buttonFace(kind, pressed: false, enabled: false), off, "\(kind)")
                XCTAssertEqual(palette.buttonFace(kind, pressed: true, enabled: false), off, "\(kind)")
                XCTAssertTrue(palette.buttonFace(kind, pressed: false).dash.isEmpty, "켜진 단추에는 점선이 없다: \(kind)")
            }
        }
    }

    /// 켜진 단추와 눌림(웹 styles.css 의 `button.primary` · 보내기 · `.secondary` · `.danger` 와 같은 짝).
    func testPressedButtons() {
        for palette in [HandePalette.night, .day, .sun] {
            let primary = palette.buttonFace(.primary, pressed: false)
            XCTAssertEqual(primary.fill, palette.accent)
            XCTAssertEqual(primary.text, palette.onAccent)
            XCTAssertEqual(primary.stroke, .clear, "주 단추에는 테두리가 없다")
            XCTAssertEqual(palette.buttonFace(.primary, pressed: true).fill, palette.accentPress)
            let send = palette.buttonFace(.send, pressed: false)
            XCTAssertEqual(send.fill, palette.primary)
            XCTAssertEqual(send.text, palette.onPrimary)
            XCTAssertEqual(send.stroke, palette.primaryLine)
            XCTAssertEqual(palette.buttonFace(.send, pressed: true).fill, palette.primaryPress)
            let secondary = palette.buttonFace(.secondary, pressed: false)
            XCTAssertEqual(secondary.fill, .clear)
            XCTAssertEqual(secondary.stroke, palette.lineStrong)
            XCTAssertEqual(palette.buttonFace(.secondary, pressed: true).fill, palette.press)
            let danger = palette.buttonFace(.danger, pressed: false)
            XCTAssertEqual(danger.fill, palette.warnSoft)
            XCTAssertEqual(danger.stroke, palette.warn)
            XCTAssertEqual(danger.text, palette.warnText)
            XCTAssertEqual(danger.lineWidth, palette.warnLineWidth)
            XCTAssertEqual(palette.buttonFace(.danger, pressed: true).stroke, palette.warnText)
        }
        XCTAssertEqual(HandePalette.day.accentPress, HandePalette.day.accent, "낮불의 먹 단추는 더 어두워질 수 없다")
    }

    /// 위험은 낮불에서 굵은 선으로도 말한다(먹 한 색이라 색으로는 갈리지 않는다).
    func testWarnLines() {
        let day = HandePalette.day, night = HandePalette.night
        XCTAssertGreaterThan(day.warnLineWidth, day.lineWidth)
        XCTAssertEqual(night.warnLineWidth, night.lineWidth)
        XCTAssertEqual(HandeButtonFace(fill: .clear, stroke: .clear, text: .clear, lineWidth: 1.5, dash: [5, 4]).strokeStyle.dash, [5, 4])
        _ = HandeFieldHelper(Strings.actorStepInvalid)
    }
}
