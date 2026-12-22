import XCTest
import SwiftUI
import FamilyMLSCore
@testable import FamilyChat

/// 테마: 밤이 기본·고정, 낮불은 설정에서 고르는 별도 고대비 테마. 색 55개와 선 · 반지름 값은 웹 시험 `app-tokens.test.mjs` 가
/// 정본 docs/design/hande-tokens.json 과 하나씩 대조한다 — 여기서는 값이 아니라 테마마다 지켜야 하는 규칙을 본다.
final class HandeThemeTests: XCTestCase {
    func testNightIsTheDefaultAndUnknownValuesFallBack() {
        XCTAssertEqual(HandeThemeMode.from(nil), .night)
        XCTAssertEqual(HandeThemeMode.from(""), .night)
        XCTAssertEqual(HandeThemeMode.from("light"), .night, "밤을 뒤집은 라이트 모드는 없다 — 낮불만")
        XCTAssertEqual(HandeThemeMode.from("day"), .day)
        XCTAssertEqual(HandeThemeMode.from("sun"), .sun)
        XCTAssertEqual(HandeThemeMode.from("auto"), .auto)
        XCTAssertEqual(HandeThemeMode.from("office"), .night, "office 는 웹 전용 — 앱은 밤으로")
        XCTAssertEqual(HandeThemeMode.storageKey, "hande.theme")
        XCTAssertEqual(HandeThemeMode.allCases, [.night, .day, .sun, .auto], "설정 타일 순서: 밤 · 낮불 · 볕 · 시스템")
    }

    /// 볕 = 밝은 바탕 + 밤과 같은 모양 규칙(● · 실선), 시스템 = 라이트면 볕 · 아니면 밤.
    func testSunAndSystemFollow() {
        let sun = HandePalette.sun
        XCTAssertFalse(sun.isDay, "볕은 e-ink 모양 규칙(점선 · ◆)을 쓰지 않는다")
        XCTAssertTrue(sun.agentDash.isEmpty)
        XCTAssertEqual(sun.lineWidth, 1)
        XCTAssertNil(sun.edgeGlow, "잉걸불은 밤의 목록 아래에만")
        XCTAssertEqual(sun.paneEdge, .clear, "볕의 묶음은 면 색으로 갈라진다 — 테두리는 낮불만")
        XCTAssertEqual(HandeThemeMode.sun.colorScheme, .light)
        XCTAssertNil(HandeThemeMode.auto.colorScheme, "시스템 = 색 체계를 비워 iPhone 을 따른다")
        XCTAssertEqual(HandeThemeMode.auto.resolved(systemLight: true), .sun)
        XCTAssertEqual(HandeThemeMode.auto.resolved(systemLight: false), .night)
        XCTAssertEqual(HandeThemeMode.day.resolved(systemLight: false), .day)
        XCTAssertEqual(HandeThemeMode.night.resolved(systemLight: true), .night, "밤은 시스템 라이트를 따르지 않는다")
        XCTAssertEqual(HandeThemeMode.sun.palette, .sun)
        XCTAssertEqual(Strings.themeModeName(.sun), "볕")
        XCTAssertEqual(Strings.themeModeName(.auto), "시스템")
        XCTAssertTrue(Strings.themeModeHint(.auto).contains("볕"))
        // 대화 목록 머리 hande 워드마크는 머리 글자색이다 — 볕 바탕에서 크림이면 묻힌다(오너 2026-12-17).
        for palette in [HandePalette.night, .day, .sun] { XCTAssertEqual(palette.onHead, palette.text) }
    }

    func testDayThemeIsFlatAndHighContrast() {
        let day = HandePalette.day, night = HandePalette.night
        XCTAssertNil(day.edgeGlow, "낮불: 그라데이션 금지")
        XCTAssertNotNil(night.edgeGlow)
        XCTAssertEqual(day.lineWidth, 1.5, "e-ink 1px 끊김 방지")
        XCTAssertEqual(night.lineWidth, 1)
        XCTAssertEqual(day.glow, 0, "낮불: 빛남·그림자 0")
        XCTAssertEqual(day.paneEdge, day.line, "낮불은 면이 모두 흰색이라 묶음을 먹 선으로 가른다")
        XCTAssertEqual(night.paneEdge, .clear)
        XCTAssertEqual(day.agentDash, [6, 4], "낮불 에이전트는 점선 — 회색 16단계에서도 모양으로 구별")
        XCTAssertTrue(night.agentDash.isEmpty)
        XCTAssertEqual(HandeThemeMode.day.colorScheme, .light)
        XCTAssertEqual(HandeThemeMode.night.colorScheme, .dark)
    }

    /// 낮불에서 주황은 보내기와 답 쓰기에만 쓴다. 다른 강조는 모두 먹이고, 내 말풍선도 불색이 아니다.
    func testOrangeInTheDayThemeIsForSendingOnly() {
        let day = HandePalette.day
        XCTAssertEqual(day.buttonFace(.send, pressed: false).fill, day.primary)
        XCTAssertNotEqual(day.primary, day.accent)
        for color in [day.accent, day.accentText, day.flame, day.me, day.warn, day.buttonFace(.primary, pressed: false).fill] {
            XCTAssertEqual(color, day.text)
        }
        for palette in [HandePalette.night, .day, .sun] { XCTAssertNotEqual(palette.me, palette.primary) }
    }

    /// 사람과 에이전트는 색으로도 갈린다(모양은 낮불의 ◆ · 점선이 맡는다).
    func testPeopleAndAgentsNeverShareAColour() {
        for palette in [HandePalette.night, .day, .sun] {
            XCTAssertNotEqual(palette.person, palette.agent)
            XCTAssertNotEqual(palette.text2, palette.agentText)
        }
    }

    /// 벡터 아이콘의 path 가 파서(M/L/H/V/C/Q/A/Z)로 끝까지 읽힌다 — 반쯤 그려지는 일이 없게. 2차-B 정본(HandeIconArt)은 호(`a`)를 쓴다.
    func testIconPathsParse() throws {
        XCTAssertEqual(FlameIcon.tongues.count, 3)
        for d in FlameIcon.tongues {
            let commands = try XCTUnwrap(SVGPathData.parse(d), d)
            XCTAssertEqual(commands.last, .close)
        }
        XCTAssertEqual(HandeIconArt.icons.count, 11)
        XCTAssertFalse(HandeIconArt.allPaths.isEmpty)
        for d in HandeIconArt.allPaths {
            let commands = try XCTUnwrap(SVGPathData.parse(d), d)
            XCTAssertFalse(commands.isEmpty, d)
            // 24 뷰박스 안(제어점 포함).
            for command in commands {
                switch command {
                case .move(let a), .line(let a):
                    XCTAssertTrue((0...24).contains(a.x) && (0...24).contains(a.y), "\(d) → \(a)")
                case .cubic(let c1, let c2, let e):
                    for a in [c1, c2, e] { XCTAssertTrue((-0.5...24.5).contains(a.x) && (-0.5...24.5).contains(a.y), "\(d) → \(a)") }
                case .quad(let q, let e):
                    for a in [q, e] { XCTAssertTrue((0...24).contains(a.x) && (0...24).contains(a.y), "\(d) → \(a)") }
                case .close: break
                }
            }
        }
    }

    /// 선 아이콘과 둘레 표지의 불도 끝까지 읽히고 24 격자를 벗어나지 않는다. 모양이 웹과 같은지는 웹 시험 app-tokens.test.mjs 가 본다.
    func testLineIconPathsParse() throws {
        for d in HandeLine.allCases.flatMap(\.paths) + [RoomRingMark.fire] {
            XCTAssertFalse(try XCTUnwrap(SVGPathData.parse(d), d).isEmpty, d)
            let box = OpeningArt.path(d).boundingRect
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 24, height: 24).contains(box), "\(d) → \(box)")
        }
        for line in HandeLine.allCases { XCTAssertFalse(line.path.isEmpty, "\(line)") }
    }
}
