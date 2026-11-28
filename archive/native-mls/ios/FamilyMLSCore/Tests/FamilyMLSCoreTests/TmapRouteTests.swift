import XCTest
@testable import FamilyMLSCore

/// #911: 「길안내」의 검색어 다듬기와 티맵 URL.
final class TmapRouteTests: XCTestCase {
    func testTheQueryIsTrimmedAndItsSpacesCollapsed() {
        XCTAssertEqual(TmapRoute.query("  서울역  "), "서울역")
        XCTAssertEqual(TmapRoute.query("스타벅스\n  강남역점 "), "스타벅스 강남역점")
    }

    func testAnEmptyOrOverlongQueryIsNil() {
        XCTAssertNil(TmapRoute.query(""))
        XCTAssertNil(TmapRoute.query(" \n\t "))
        XCTAssertNil(TmapRoute.query(String(repeating: "가", count: TmapRoute.queryMax + 1)))
        XCTAssertEqual(TmapRoute.query(String(repeating: "가", count: TmapRoute.queryMax))?.count, TmapRoute.queryMax)
    }

    func testTheUrlPutsLongitudeInGoalxAndLatitudeInGoaly() throws {
        let url = try XCTUnwrap(TmapRoute.url(name: "서울역", latitude: 37.554648, longitude: 126.972559))
        XCTAssertEqual(url.scheme, "tmap")
        XCTAssertEqual(url.host, "route")
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.map(\.name), ["goalname", "goalx", "goaly"])
        XCTAssertEqual(items[0].value, "서울역")
        XCTAssertEqual(items[1].value, "126.972559")
        XCTAssertEqual(items[2].value, "37.554648")
    }

    func testReservedCharactersInTheNameAreEncoded() throws {
        let url = try XCTUnwrap(TmapRoute.url(name: "A&B=C+D #1?/", latitude: 37.5, longitude: 127.0))
        let query = try XCTUnwrap(url.query)
        XCTAssertEqual(query.components(separatedBy: "&").count, 3, "the name's & must not start a new item: \(query)")
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items[0].value, "A&B=C+D #1?/")
    }

    func testABlankNameOrAnOutOfRangeCoordinateGivesNoUrl() {
        XCTAssertNil(TmapRoute.url(name: "  ", latitude: 37.5, longitude: 127.0))
        XCTAssertNil(TmapRoute.url(name: "서울역", latitude: 91, longitude: 127.0))
        XCTAssertNil(TmapRoute.url(name: "서울역", latitude: 37.5, longitude: -181))
        XCTAssertNil(TmapRoute.url(name: "서울역", latitude: .nan, longitude: 127.0))
        XCTAssertNil(TmapRoute.url(name: "서울역", latitude: 37.5, longitude: .infinity))
    }

    func testCoordinatesUseADotAndSixDecimals() {
        XCTAssertEqual(TmapRoute.coordinate(127), "127.000000")
        XCTAssertEqual(TmapRoute.coordinate(-0.1234567), "-0.123457")
    }

    func testTheLocationWaitDependsOnTheAccessState() {
        XCTAssertEqual(TmapRoute.locationTimeout(.asking), TmapRoute.locationPromptWait, "the first run waits for the prompt")
        XCTAssertEqual(TmapRoute.locationTimeout(.allowed), TmapRoute.locationWait)
        XCTAssertNil(TmapRoute.locationTimeout(.unavailable), "denied or restricted: search nationwide at once")
        XCTAssertLessThan(TmapRoute.locationWait, TmapRoute.locationPromptWait)
        XCTAssertEqual(TmapRoute.nearbyRadiusMeters, 20_000)
    }

    func testCandidateLabelsAreNameAndAddressAtMostThree() {
        let labels = TmapRoute.labels([("스타벅스 삼성역점", "영동대로 513"), ("스타벅스 코엑스몰점", " 봉은사로 524 "),
                                       ("스타벅스 무역센터점", "테헤란로 517"), ("스타벅스 넷째", "어딘가")])
        XCTAssertEqual(labels, ["스타벅스 삼성역점 · 영동대로 513", "스타벅스 코엑스몰점 · 봉은사로 524", "스타벅스 무역센터점 · 테헤란로 517"])
        XCTAssertEqual(TmapRoute.candidateMax, 3)
    }

    func testAMissingOrRepeatedAddressGivesTheNameAlone() {
        XCTAssertEqual(TmapRoute.labels([("서울역", nil), ("코엑스", ""), ("코엑스", "코엑스")]), ["서울역", "코엑스", "코엑스 (2)"])
    }

    func testRepeatedLabelsStayDistinct() {
        let labels = TmapRoute.labels([("스타벅스", "강남"), ("스타벅스", "강남"), ("스타벅스", "강남")])
        XCTAssertEqual(labels, ["스타벅스 · 강남", "스타벅스 · 강남 (2)", "스타벅스 · 강남 (3)"])
        XCTAssertEqual(Set(labels).count, 3, "each pick maps back to one place")
    }

    func testTheOpeningSentenceNamesThePlace() {
        XCTAssertEqual(TmapRoute.opening("코엑스"), "코엑스(으)로 티맵 길안내를 엽니다.")
    }
}
