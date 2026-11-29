import XCTest
@testable import FamilyMLSCore

/// #911: 「목적지 찾기」의 검색어 다듬기와 티맵 URL.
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
        XCTAssertNil(TmapRoute.locationTimeout(.unavailable), "denied or restricted: search the Korea area at once")
        XCTAssertLessThan(TmapRoute.locationWait, TmapRoute.locationPromptWait)
        XCTAssertEqual(TmapRoute.nearbyRadiusMeters, 20_000)
    }

    func testTheAllowedWaitIsLongerThanTheFirstDeviceTry() {
        // 2026-11-29 실기기: 2.5 s 안에 위치를 못 얻었다(권한 「사용하는 동안」).
        XCTAssertGreaterThanOrEqual(TmapRoute.locationWait, 6.0)
    }

    func testARecentAccurateCachedLocationIsUsedAtOnce() {
        XCTAssertTrue(TmapRoute.usableCachedLocation(age: 0, horizontalError: 0))
        XCTAssertTrue(TmapRoute.usableCachedLocation(age: 120, horizontalError: 65))
        XCTAssertTrue(TmapRoute.usableCachedLocation(age: TmapRoute.cachedLocationMaxAge,
                                                     horizontalError: TmapRoute.cachedLocationMaxError))
    }

    func testAStaleVagueOrInvalidCachedLocationIsNotUsed() {
        XCTAssertFalse(TmapRoute.usableCachedLocation(age: TmapRoute.cachedLocationMaxAge + 1, horizontalError: 10), "too old")
        XCTAssertFalse(TmapRoute.usableCachedLocation(age: 30, horizontalError: TmapRoute.cachedLocationMaxError + 1), "too vague")
        XCTAssertFalse(TmapRoute.usableCachedLocation(age: 30, horizontalError: -1), "negative accuracy = invalid fix")
        XCTAssertFalse(TmapRoute.usableCachedLocation(age: -5, horizontalError: 10), "a timestamp in the future")
        XCTAssertFalse(TmapRoute.usableCachedLocation(age: .nan, horizontalError: 10))
        XCTAssertFalse(TmapRoute.usableCachedLocation(age: 30, horizontalError: .infinity))
    }

    func testTheKoreaAreaCoversTheMainlandAndTheFarIslands() {
        let places: [(String, Double, Double)] = [
            ("서울역", 37.5547, 126.9707), ("부산", 35.1796, 129.0756), ("마라도", 33.1142, 126.2669),
            ("백령도", 37.9670, 124.6800), ("독도", 37.2417, 131.8667), ("고성 통일전망대", 38.5870, 128.3740),
        ]
        for (name, lat, lon) in places {
            XCTAssertTrue(TmapRoute.korea.contains(latitude: lat, longitude: lon), name)
            XCTAssertTrue(TmapRoute.domestic(countryCode: nil, latitude: lat, longitude: lon), name)
            XCTAssertTrue(TmapRoute.domestic(countryCode: "KR", latitude: lat, longitude: lon), name)
        }
    }

    func testTheCountryCodeDecidesWhenPresent() {
        // 2026-11-29 실기기 시험의 미국 캘리포니아 후보 — 나라 코드가 있으면 그것만 본다.
        XCTAssertFalse(TmapRoute.domestic(countryCode: "US", latitude: 33.6510, longitude: -117.7430))
        // 범위 직사각형 안이지만 일본인 후쿠오카 · 쓰시마도 코드로 걸러진다.
        XCTAssertFalse(TmapRoute.domestic(countryCode: "JP", latitude: 33.5902, longitude: 130.4017))
        XCTAssertFalse(TmapRoute.domestic(countryCode: "JP", latitude: 34.2000, longitude: 129.2900))
        XCTAssertTrue(TmapRoute.domestic(countryCode: " kr ", latitude: 0, longitude: 0), "the code wins over coordinates")
    }

    func testWithoutACodePlacesFarAbroadAreNotDomestic() {
        let places: [(String, Double, Double)] = [
            ("Irvine Center Dr", 33.6510, -117.7430), ("Long Beach", 33.7701, -118.1937),
            ("도쿄", 35.6762, 139.6503), ("베이징", 39.9042, 116.4074), ("상하이", 31.2304, 121.4737),
        ]
        for (name, lat, lon) in places {
            XCTAssertFalse(TmapRoute.domestic(countryCode: nil, latitude: lat, longitude: lon), name)
            XCTAssertFalse(TmapRoute.domestic(countryCode: "", latitude: lat, longitude: lon), name)
        }
        XCTAssertFalse(TmapRoute.domestic(countryCode: nil, latitude: .nan, longitude: 127))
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
        XCTAssertEqual(TmapRoute.opening("코엑스"), "코엑스(으)로 티맵을 엽니다.")
    }

    // #911 후속: 장소 이름 한글 우선(2026-11-29 「신세계 백화점」 → `Shinsegae…`).
    func testHangulIsDetectedInSyllablesAndJamo() {
        XCTAssertTrue(TmapRoute.hasHangul("신세계 백화점"))
        XCTAssertTrue(TmapRoute.hasHangul("CGV 용산"))
        XCTAssertTrue(TmapRoute.hasHangul("ㅎㅎ"))
        XCTAssertFalse(TmapRoute.hasHangul("Shinsegae Department Store"))
        XCTAssertFalse(TmapRoute.hasHangul("新世界"))
        XCTAssertFalse(TmapRoute.hasHangul(""))
    }

    func testAKoreanPlaceNameIsKept() {
        XCTAssertEqual(TmapRoute.goalName("신세계백화점 강남점", query: "신세계 백화점"), "신세계백화점 강남점")
        XCTAssertEqual(TmapRoute.goalName("CGV 용산아이파크몰", query: "씨지브이"), "CGV 용산아이파크몰")
    }

    func testAnEnglishOnlyPlaceNameGivesTheSpokenKoreanQuery() {
        XCTAssertEqual(TmapRoute.goalName("Shinsegae Department Store", query: "신세계 백화점"), "신세계 백화점")
        XCTAssertEqual(TmapRoute.goalName(nil, query: "서울역"), "서울역")
        XCTAssertEqual(TmapRoute.goalName("  ", query: "서울역"), "서울역")
    }

    func testAnEnglishQueryKeepsThePlaceName() {
        XCTAssertEqual(TmapRoute.goalName("Starbucks Gangnam", query: "Starbucks"), "Starbucks Gangnam")
    }

    func testAReplacedCandidateNameKeepsTheOriginalInBrackets() {
        XCTAssertEqual(TmapRoute.candidateName("Shinsegae Gangnam", query: "신세계 백화점"), "신세계 백화점 (Shinsegae Gangnam)")
        XCTAssertEqual(TmapRoute.candidateName("신세계백화점 본점", query: "신세계 백화점"), "신세계백화점 본점")
        XCTAssertEqual(TmapRoute.candidateName(nil, query: "서울역"), "서울역")
    }

    func testReplacedCandidatesStillGetDistinctLabels() {
        let labels = TmapRoute.labels([
            (TmapRoute.candidateName("Shinsegae", query: "신세계 백화점"), "중구"),
            (TmapRoute.candidateName("Shinsegae", query: "신세계 백화점"), "중구"),
        ])
        XCTAssertEqual(labels, ["신세계 백화점 (Shinsegae) · 중구", "신세계 백화점 (Shinsegae) · 중구 (2)"])
    }

    // #911 후속: 다시 말하기(2026-11-29 「남천자이」 → 「남천타이」).
    func testTheRetryOptionIsAddedOnlyWhileRetriesRemain() {
        XCTAssertEqual(TmapRoute.choices(["가", "나"], retriesLeft: 2), ["가", "나", TmapRoute.retryOption])
        XCTAssertEqual(TmapRoute.choices(["가"], retriesLeft: 1), ["가", TmapRoute.retryOption])
        XCTAssertEqual(TmapRoute.choices(["가", "나"], retriesLeft: 0), ["가", "나"])
    }

    func testAPlaceLabelledLikeTheRetryOptionKeepsTheListUnambiguous() {
        XCTAssertEqual(TmapRoute.choices([TmapRoute.retryOption, "나"], retriesLeft: 2), [TmapRoute.retryOption, "나"])
    }

    func testOnePlaceIsAskedOnlyWhileRetriesRemain() {
        XCTAssertTrue(TmapRoute.shouldAsk(candidates: 1, retriesLeft: 1))
        XCTAssertFalse(TmapRoute.shouldAsk(candidates: 1, retriesLeft: 0))
        XCTAssertTrue(TmapRoute.shouldAsk(candidates: 3, retriesLeft: 0))
        XCTAssertFalse(TmapRoute.shouldAsk(candidates: 0, retriesLeft: 2))
    }

    func testTheRetryLimitIsSmall() {
        XCTAssertGreaterThan(TmapRoute.retryMax, 0)
        XCTAssertLessThanOrEqual(TmapRoute.retryMax, 2)
    }

    func testTheChooseQuestionShowsWhatWasHeardWithTheRightParticle() {
        XCTAssertEqual(TmapRoute.chooseDialog(heard: "남천타이"), "「남천타이」로 찾았어요. 어느 곳으로 갈까요?")
        XCTAssertEqual(TmapRoute.chooseDialog(heard: "서울역"), "「서울역」으로 찾았어요. 어느 곳으로 갈까요?")
        XCTAssertEqual(TmapRoute.chooseDialog(heard: "신세계 백화점"), "「신세계 백화점」으로 찾았어요. 어느 곳으로 갈까요?")
        XCTAssertEqual(TmapRoute.chooseDialog(heard: "광안리 해변길"), "「광안리 해변길」로 찾았어요. 어느 곳으로 갈까요?")
        XCTAssertEqual(TmapRoute.chooseDialog(heard: "CGV"), "「CGV」(으)로 찾았어요. 어느 곳으로 갈까요?")
    }

    func testTheNotFoundQuestionShowsWhatWasHeardWithTheRightParticle() {
        XCTAssertEqual(TmapRoute.notFoundRetryDialog(heard: "남천타이"), "「남천타이」를 찾지 못했어요. 다시 말해 주세요.")
        XCTAssertEqual(TmapRoute.notFoundRetryDialog(heard: "서울역"), "「서울역」을 찾지 못했어요. 다시 말해 주세요.")
        XCTAssertEqual(TmapRoute.notFoundRetryDialog(heard: "IKEA"), "「IKEA」을(를) 찾지 못했어요. 다시 말해 주세요.")
    }
}
