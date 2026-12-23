// 서식 표의 칸 폭: 들어가면 채우고, 넘치면 짧은 칸을 지킨다. 옆으로 미는 것은 다섯 칸부터.
import XCTest
@testable import FamilyMLSCore

final class TableColumnsTests: XCTestCase {
    private func assertWidths(_ ideal: [Double], _ available: Double, _ expected: [Double], line: UInt = #line) {
        let widths = TableColumns.widths(ideal: ideal, available: available)
        XCTAssertEqual(widths.count, expected.count, line: line)
        for (width, want) in zip(widths, expected) { XCTAssertEqual(width, want, accuracy: 0.001, line: line) }
    }

    func testFillsTheCardInProportionWhenEverythingFits() {
        assertWidths([50, 150], 400, [100, 300])
        assertWidths([100, 100], 200, [100, 100])
        assertWidths([80], 320, [320])
    }

    func testShortColumnsKeepTheirWidthAndLongOnesShareTheRest() {
        assertWidths([40, 60, 400], 340, [40, 60, 240])
        assertWidths([300, 500, 40], 340, [150, 150, 40])
    }

    /// 짧은 칸을 빼고 나면 몫이 커진다 — 처음 몫(110)보다 긴 칸도 새 몫에 들어가면 제 폭을 지킨다.
    func testShareGrowsAfterShortColumnsAreSettled() {
        assertWidths([20, 130, 400], 330, [20, 130, 180])
        assertWidths([100, 130, 400], 330, [100, 115, 115])
    }

    func testWidthsAlwaysAddUpToTheCard() {
        for ideal in [[10, 20, 30, 40], [500, 500], [1, 999, 3], [333.3, 0.2, 71.7, 1200]] as [[Double]] {
            for available in [90, 250.5, 356, 700] as [Double] {
                let widths = TableColumns.widths(ideal: ideal, available: available)
                XCTAssertEqual(widths.reduce(0, +), available, accuracy: 0.001, "\(ideal) \(available)")
                XCTAssertTrue(widths.allSatisfy { $0 > 0 }, "\(ideal) \(available)")
            }
        }
    }

    func testEmptyTableAndNoRoom() {
        assertWidths([], 300, [])
        assertWidths([0, 0], 300, [150, 150])
        assertWidths([40, 50], 0, [0, 0])
    }

    func testOnlyFiveOrMoreColumnsScroll() {
        XCTAssertFalse(TableColumns.scrolls(1))
        XCTAssertFalse(TableColumns.scrolls(4))
        XCTAssertTrue(TableColumns.scrolls(5))
        XCTAssertEqual(TableColumns.wide, 116)
    }
}
