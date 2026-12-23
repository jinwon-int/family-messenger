import XCTest
import SwiftUI
import FamilyMLSCore
@testable import FamilyChat

/// 시작 화면과 새 기기 승인: 지문 줄 묶음(OnboardingKit `FingerprintRows`), 단계 막대, 문구 — 규칙은 docs/design/HANDE-DESIGN-SYSTEM.md A-8.
final class OnboardingDesignTests: XCTestCase {
    private let hex64 = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

    /// 64 hex → 4자 묶음 16개를 둘씩 짝지어 「xxxx xxxx」 8행 — 등록 화면과 승인 시트가 같은 행·같은 번호를 보인다(§A1 ①).
    func testSixtyFourHexMakesEightPairedRows() {
        let rows = FingerprintRows.make(hex64)
        XCTAssertEqual(rows.count, 8)
        for row in rows {
            XCTAssertEqual(row.count, 9, "「xxxx xxxx」 — \(row)")
            let halves = row.split(separator: " ")
            XCTAssertEqual(halves.count, 2)
            XCTAssertTrue(halves.allSatisfy { $0.count == 4 })
        }
        XCTAssertEqual(rows[0], "0123 4567")
        XCTAssertEqual(rows[7], "89ab cdef")
        XCTAssertEqual(rows.joined(separator: " ").replacingOccurrences(of: " ", with: ""), hex64, "행을 다 이으면 원래 지문")
        XCTAssertEqual(rows.joined(separator: " "), SelfService.fingerprintGroups(hex64), "묶음·순서는 Core 와 같다")
    }

    /// 짧은 입력은 있는 만큼만 — 채우지 않는다. 공백은 Core 묶음 규칙대로 무시.
    func testShortInputIsGroupedWithoutPadding() {
        XCTAssertEqual(FingerprintRows.make(""), [])
        XCTAssertEqual(FingerprintRows.make("abcd"), ["abcd"])
        XCTAssertEqual(FingerprintRows.make("abcdef"), ["abcd ef"])
        XCTAssertEqual(FingerprintRows.make("abcd1234ff"), ["abcd 1234", "ff"])
        XCTAssertEqual(FingerprintRows.make("abcd 1234 ffff"), ["abcd 1234", "ffff"])
        XCTAssertEqual(FingerprintRows.perRow, 2)
    }

    /// 단계 막대의 칸 이름은 화면의 순서와 같고, 화면 읽기에는 「4단계 중 n단계」로 읽힌다.
    func testStepBarNamesAndLabel() {
        XCTAssertEqual(Strings.onboardingSteps, ["서버", "이름", "로그인", "등록"])
        XCTAssertEqual(Strings.onboardingStep(1, of: 4), "4단계 중 1단계")
        XCTAssertEqual(Strings.onboardingStep(4, of: Strings.onboardingSteps.count), "4단계 중 4단계")
    }

    /// 지난 칸과 남은 칸은 색이 아니어도 구별된다 — 낮불에서는 강조색과 진한 선이 같은 먹이다.
    func testStepBarTellsDoneFromTodoByThickness() {
        XCTAssertEqual(HandePalette.day.accent, HandePalette.day.lineStrong)
        for palette in [HandePalette.night, .day, .sun] {
            let done = StepBar.thickness(done: true, palette), todo = StepBar.thickness(done: false, palette)
            XCTAssertGreaterThanOrEqual(done, todo * 2)
            XCTAssertGreaterThanOrEqual(todo, palette.lineWidth)
        }
    }

    /// 첫 화면은 회원가입이 없다는 말을 늘 보인다(App Store 가이드라인 4.2). 긴 설명은 접힌 줄에 있고, 그 제목은 한 줄이다.
    func testServerAndActorCopy() {
        XCTAssertTrue(Strings.serverDeclaration.contains("회원가입이 없습니다"))
        XCTAssertTrue(Strings.serverDeclaration.contains("가족 운영자가 등록해 줍니다"))
        for title in [Strings.serverStepTitle, Strings.serverAddressHint, Strings.actorStepTitle, Strings.actorStepHint] {
            XCTAssertFalse(title.contains("\n"), title)
        }
        XCTAssertTrue(Strings.serverAddressDetail.contains("http 주소는 쓸 수 없습니다"))
        XCTAssertEqual(Strings.onboardingMore, "자세히")
        XCTAssertEqual(Strings.actorStepInvalid, "영문 소문자와 숫자 2~16자로 써 주세요")
        XCTAssertTrue(Strings.actorStepDetail.contains("2~16자"))
        XCTAssertTrue(Strings.loginManualHint.contains("「\(Strings.loginGoogle)」"), "가족이 누를 단추를 이름으로 가리킨다")
    }

    /// #1031 B: 이름 화면 안내가 실제 동작과 맞는다(등록 전 「이름 다시 입력」, 등록 뒤에는 「이 기기 지우기」도 이름을 남김) — 웹 #1023 과 같은 뜻.
    func testActorDetailAndRechooseCopyMatchTheBehaviour() {
        XCTAssertTrue(Strings.actorStepDetail.contains("「\(Strings.rechooseButton)」"))
        XCTAssertTrue(Strings.actorStepDetail.contains("이름은 그대로"))
        XCTAssertFalse(Strings.actorStepDetail.contains("앱을 지우고"), "앱을 지웠다 다시 설치할 필요가 없어졌다")
        XCTAssertEqual(Strings.rechooseButton, "이름 다시 입력")
        let warning = Strings.rechooseWarning("mother")
        XCTAssertTrue(warning.contains("지금 이름(mother)"))
        XCTAssertTrue(warning.contains("잃는 대화가 없습니다"))
        XCTAssertTrue(warning.contains("새 등록 정보를 다시 보내세요"))
        XCTAssertFalse(Strings.rechooseUnavailable.contains("\n"))
    }

    /// 등록 대기 문구에서 기술값(403 device_subject_mismatch)은 빠지고 진단 토큰으로만 남는다. 형제 기기 모드는 만료 시각(HH:mm)만.
    func testEnrollWaitingCopyHasNoTechnicalToken() {
        XCTAssertFalse(Strings.enrollWaitingOperator.contains("403"))
        XCTAssertFalse(Strings.enrollWaitingSibling.contains("403"))
        XCTAssertFalse(Strings.enrollStepLine.contains("device_subject_mismatch"))
        XCTAssertEqual(Strings.enrollDiagnosticToken, "403 device_subject_mismatch")

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        let at = cal.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 21, minute: 40))!
        XCTAssertEqual(Strings.clockLabel(at), "21:40")
        XCTAssertEqual(Strings.enrollUntil(at), "21:40까지")
        let created = cal.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 21, minute: 10))!
        XCTAssertEqual(Strings.candidateTimes(created: created, expires: at), "21:10에 요청했고 21:40에 끝납니다.")
        XCTAssertEqual(Strings.kindlingTitle, "불을 피우는 중…")
        XCTAssertEqual(Strings.kindlingBody, "암호 키를 만들고 있어요")
    }

    /// 지문은 「자세히」보다 위에 있으므로 접힌 글은 「아래」가 아니라 「이 화면」의 여덟 줄이라고 한다. 이미 쓴 이름의 안내는 그 화면의 주 단추와 같은 일을 말한다.
    func testEnrollCopyPointsAtWhatIsOnScreen() {
        XCTAssertTrue(Strings.enrollStepLine.contains("아래 여덟 줄"))
        XCTAssertTrue(Strings.enrollSiblingBody.contains("이 화면의 여덟 줄"))
        XCTAssertFalse(Strings.enrollOperatorBody.contains("아래"))
        XCTAssertTrue(Strings.enrollIdTakenBody.contains("지우고 새로 시작"))
        XCTAssertEqual(Strings.wipeConfirmButton, "지우고 새로 시작")
    }

    /// 새 기기 승인: 8행을 모두 맞추기 전 「승인」 문구·VoiceOver, 진행 문구, 결과 문구(글자로만).
    func testApprovalGateCopy() {
        XCTAssertEqual(Strings.approveDisabled(8), "8줄을 모두 맞춰 보세요")
        XCTAssertEqual(Strings.approveDisabledAccessibility(8), "8줄을 모두 맞춘 뒤 승인할 수 있습니다")
        XCTAssertEqual(Strings.approveProgress(3, of: 8), "3 / 8")
        XCTAssertEqual(Strings.approveAllMatched, "모두 맞췄습니다")
        XCTAssertEqual(Strings.approveButton, "승인")
        XCTAssertEqual(Strings.approveMismatchButton, "다릅니다")
        XCTAssertEqual(Strings.approveLaterButton, "나중에")
        XCTAssertEqual(Strings.approvedTitle("jiyu-ipad"), "jiyu-ipad 기기를 승인했습니다")
        XCTAssertEqual(Strings.rejectedBody("jiyu-ipad"), "jiyu-ipad 기기는 들어오지 못합니다. 운영자에게 지문이 달랐다고 알려 주세요.")
        XCTAssertEqual(Strings.fingerprintRowLabel(3, "0123 4567", ticked: false), "3번, 0123 4567, 맞춤 표시 안 됨")
        XCTAssertEqual(Strings.fingerprintRowLabel(3, "0123 4567", ticked: true), "3번, 0123 4567, 맞춤 표시 됨")
        XCTAssertEqual(Strings.fingerprintRowLabel(1, "0123 4567", ticked: nil), "1번, 0123 4567")
        XCTAssertTrue(Strings.approveWarning.contains("승인하지 말고"))
    }

    /// 승인 시트가 실제 지문으로 만드는 행 수 = 「n줄을 모두 맞춰 보세요」의 n — 64 hex 면 8.
    func testGateCountFollowsRowCount() {
        let rows = FingerprintRows.make(hex64)
        XCTAssertEqual(Strings.approveDisabled(rows.count), "8줄을 모두 맞춰 보세요")
        var ticked: Set<Int> = []
        for index in rows.indices { ticked.insert(index) }
        XCTAssertEqual(ticked.count, rows.count)
    }
}
