// #934 「말로 입력」 규칙(ComposerDictation) · 마지막으로 연 방(LocalPrefs.lastRoom) · Intent 고정값. 모델 경로는 OutgoingTests.
import XCTest
import FamilyMLSCore
@testable import FamilyChat

@MainActor
final class ComposerDictationTests: XCTestCase {
    private var suites: [String] = []

    override func tearDown() {
        for suite in suites { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        super.tearDown()
    }

    private func defaults() throws -> UserDefaults {
        let suite = "hande.tests.lastroom.\(UUID().uuidString)"
        suites.append(suite)
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    // MARK: - 넣을 방

    func testTargetPrefersTheVisibleRoomThenTheLastOne() {
        XCTAssertEqual(ComposerDictation.target(visible: "family", last: "jingun", known: ["family", "jingun"]), "family")
        XCTAssertEqual(ComposerDictation.target(visible: nil, last: "jingun", known: ["family", "jingun"]), "jingun")
        XCTAssertNil(ComposerDictation.target(visible: nil, last: nil, known: ["family"]))
    }

    func testTargetSkipsRoomsThisDeviceDoesNotKnow() {
        XCTAssertEqual(ComposerDictation.target(visible: "gone", last: "jingun", known: ["jingun"]), "jingun")
        XCTAssertNil(ComposerDictation.target(visible: nil, last: "left-room", known: ["family"]), "left the room since")
    }

    // MARK: - 넣을 조각 · 붙인 결과

    func testInsertionTrimsAndSpacesOnlyAfterText() {
        XCTAssertEqual(ComposerDictation.insertion(after: "", text: "  반가워 \n"), "반가워", "empty composer: no leading space")
        XCTAssertEqual(ComposerDictation.insertion(after: "안녕", text: "반가워"), " 반가워")
        XCTAssertEqual(ComposerDictation.insertion(after: "안녕 ", text: "반가워"), "반가워", "already ends with a space")
        XCTAssertEqual(ComposerDictation.insertion(after: "첫 줄\n", text: "반가워"), "반가워", "already on a new line")
        XCTAssertEqual(ComposerDictation.insertion(after: "안녕", text: " \n "), "", "nothing heard: nothing to insert")
    }

    func testMergedAppendsToTheDraft() {
        XCTAssertEqual(ComposerDictation.merged(draft: "", text: "반가워"), "반가워")
        XCTAssertEqual(ComposerDictation.merged(draft: "안녕", text: "반가워"), "안녕 반가워")
        XCTAssertEqual(ComposerDictation.merged(draft: "안녕", text: ""), "안녕")
    }

    // MARK: - 마지막으로 연 방

    func testLastRoomSurvivesANewPrefsInstanceAndAWipe() throws {
        let base = try defaults()
        let prefs = LocalPrefs(defaults: base)
        XCTAssertNil(prefs.lastRoom)
        prefs.setLastRoom("jingun")
        prefs.setDraft("쓰다 만 글", for: "jingun")
        let again = LocalPrefs(defaults: base)
        XCTAssertEqual(again.lastRoom, "jingun", "app restart keeps it")
        again.clearDrafts()
        XCTAssertEqual(LocalPrefs(defaults: base).lastRoom, "jingun", "a wipe clears plaintext drafts, not the room id")
    }

    // MARK: - Intent 고정값

    func testIntentOpensTheAppAndHasAKoreanPhrase() throws {
        XCTAssertTrue(DictateIntoComposerIntent.openAppWhenRun, "the composer lives in the app screen; single writer")
        let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let strings = try String(contentsOf: ios.appendingPathComponent("FamilyChat/ko.lproj/AppShortcuts.strings"), encoding: .utf8)
        XCTAssertTrue(strings.contains("에 말로 입력"))
        XCTAssertTrue(strings.contains("에서 받아 적기"))
    }
}
