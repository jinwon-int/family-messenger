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
        XCTAssertEqual(HandeThemeMode.allCases, [.night, .sun, .day, .auto], "설정의 고르기 차례는 웹과 같다: 밤 · 볕 · 낮불 · 시스템")
    }

    /// 볕 = 밝은 바탕 + 밤과 같은 모양 규칙(● · 실선), 시스템 = 라이트면 볕 · 아니면 밤.
    func testSunAndSystemFollow() {
        let sun = HandePalette.sun
        XCTAssertFalse(sun.isDay, "볕은 e-ink 모양 규칙(◆ · 굵은 선)을 쓰지 않는다")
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
        XCTAssertEqual(day.paneEdge, day.line, "낮불은 면이 모두 흰색이라 묶음을 먹 선으로 가른다")
        XCTAssertEqual(night.paneEdge, .clear)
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

    /// 사람과 에이전트는 색으로도 갈린다(모양은 낮불의 ◆ 가 맡는다. 점선은 꺼진 것 · 기다리는 것 · 못 보낸 것의 표시라 쓰지 않는다).
    func testPeopleAndAgentsNeverShareAColour() {
        for palette in [HandePalette.night, .day, .sun] {
            XCTAssertNotEqual(palette.person, palette.agent)
            XCTAssertNotEqual(palette.text2, palette.agentText)
        }
    }

    /// 선 아이콘과 둘레 표지의 불도 끝까지 읽히고 24 격자를 벗어나지 않는다. 모양이 웹과 같은지는 웹 시험 app-tokens.test.mjs 가 본다.
    func testLineIconPathsParse() throws {
        for d in HandeLine.allCases.flatMap(\.paths) + [RoomRingMark.fire] {
            XCTAssertFalse(try XCTUnwrap(SVGPathData.parse(d), d).isEmpty, d)
            let box = OpeningArt.path(d).boundingRect
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 24, height: 24).contains(box), "\(d) → \(box)")
        }
        // 「불씨」(#1233)는 44 격자이고 바탕 원(반지름 21) 안에 든다.
        XCTAssertEqual(Set(EmberArt.full.keys), Set(RoomBoard.Mark.allCases))
        XCTAssertEqual(Set(EmberArt.small.keys), [.work, .unread, .wait])
        for stroke in (Array(EmberArt.full.values) + Array(EmberArt.small.values)).flatMap({ $0 }) {
            XCTAssertFalse(try XCTUnwrap(SVGPathData.parse(stroke.d), stroke.d).isEmpty, stroke.d)
            XCTAssertTrue(CGRect(x: 4, y: 4, width: 36, height: 36).contains(stroke.path.boundingRect), "\(stroke.d) → \(stroke.path.boundingRect)")
        }
        for line in HandeLine.allCases { XCTAssertFalse(line.path.isEmpty, "\(line)") }
    }
}
