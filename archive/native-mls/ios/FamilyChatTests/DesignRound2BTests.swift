import XCTest
import SwiftUI
import FamilyMLSCore
@testable import FamilyChat

/// 디자인 2차-B(2026-10-31): 한데 고유 UI 아이콘 세트(B2) · 낮불 세부(B1) · 컴포넌트 상태표(B3)의 값(순수 값만 — 그리기는 CI 의 컴파일로 확인).
final class DesignRound2BTests: XCTestCase {
    /// B2: 아이콘 14종(불 세기 3 + 11) — 모두 path 가 있고, 파서가 끝까지 읽는다(호 `a` 포함).
    func testEveryIconParses() throws {
        XCTAssertEqual(HandeIcon.allCases.count, 14)
        for icon in HandeIcon.allCases {
            XCTAssertFalse(icon.paths.isEmpty, "\(icon)")
            for d in icon.paths {
                let commands = try XCTUnwrap(SVGPathData.parse(d), "\(icon): \(d)")
                XCTAssertFalse(commands.isEmpty)
            }
        }
        // 호를 쓰는 아이콘은 베지어로 바뀌어 나온다(기기 몸체·지문 틀·벨·덮개·점).
        for icon in [HandeIcon.deviceIPhone, .fingerprintRows, .inviteBell, .cover, .seat, .embersOut, .keeper, .deviceAndroid] {
            let hasCubic = icon.paths.contains { d in
                (SVGPathData.parse(d) ?? []).contains { if case .cubic = $0 { return true } else { return false } }
            }
            XCTAssertTrue(hasCubic, "\(icon)")
        }
        XCTAssertEqual(HandeIconArt.icons.map(\.id), ["hande.embers-out", "hande.keeper", "hande.fingerprint-rows", "hande.device-iphone",
                                                     "hande.device-android", "hande.device-pc", "hande.device-web", "hande.seat",
                                                     "hande.invite-bell", "hande.reorder", "hande.cover"])
    }

    /// B2 불 세기: 켜진 갈래 수 = 단계(1 = 가운데, 2 = 가운데+왼쪽, 3 = 모두). 갈래 역할색은 가운데 ember · 양옆 ember-deep.
    func testFlameTonguesLightUpByLevel() {
        let tongues = HandeIconArt.tongues
        XCTAssertEqual(tongues.count, 3)
        XCTAssertEqual(tongues.map(\.litFrom), [2, 1, 3])
        XCTAssertEqual(tongues.map(\.role), [.emberDeep, .ember, .emberDeep])
        for level in 1...3 {
            XCTAssertEqual(tongues.filter { level >= $0.litFrom }.count, level, "level \(level)")
        }
        XCTAssertEqual(FlameIcon.tongues, tongues.map(\.d))
        XCTAssertEqual(HandeIcon.flame(2).paths, FlameIcon.tongues)
        XCTAssertNil(HandeIcon.flame(1).art)
    }

    /// B2: 역할색 채움 — 사람·에이전트 점은 `seat` 에만, 낮불의 에이전트 점은 ◆ 로 바꿔 그린다. 불지기의 불티는 파랑(agent).
    func testRoleFills() {
        let seat = HandeIconArt.seat
        XCTAssertEqual(seat.fills.map(\.role), [.person, .agent, .person, .agent, .person], "크림·파랑 교대 5점")
        XCTAssertEqual(seat.fills.compactMap(\.dayDiamond).count, 2)
        for fill in seat.fills {
            XCTAssertEqual(fill.dayDiamond != nil, fill.role == .agent)
        }
        XCTAssertEqual(HandeIconArt.keeper.fills.map(\.role), [.agent])
        XCTAssertEqual(HandeIconArt.deviceAndroid.fills.map(\.role), [.ink])
        let strokeOnly: [HandeIconArt.Icon] = [HandeIconArt.embersOut, HandeIconArt.fingerprintRows, HandeIconArt.deviceIPhone,
                                               HandeIconArt.devicePC, HandeIconArt.deviceWeb, HandeIconArt.inviteBell,
                                               HandeIconArt.reorder, HandeIconArt.cover]
        for icon in strokeOnly {
            XCTAssertTrue(icon.fills.isEmpty, icon.id)
        }
        _ = HandeIconView(.seat, size: 48)
        _ = HandeIconView(.flame(3), size: 26, color: nil, dim: true)
        _ = LogIcon(size: 24)
    }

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
        XCTAssertEqual(Strings.unreadPill, "새 글")
    }
}
