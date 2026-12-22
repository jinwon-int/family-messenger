// Siri·단축어 「공명에게 묻기」·「공명에게 기록 맡기기」의 규칙(AgentAsk) — 금지어 · `[Siri·…]` 머리글 · 길이 · 기다리기 흐름(가짜 송신·수신).
// AppIntents 파일과 같은 앱 타깃이라 macOS(ios-build)에서만 돈다. AppModel 쪽(seq·답 찾기·기다리기 루프)은 OutgoingTests(Linux 스모크도 돈다).
import XCTest
import FamilyMLSCore
@testable import FamilyChat

@MainActor
final class AskAgentTests: XCTestCase {
    /// 가짜 송신·수신이 받은 것을 적어 둔다.
    private final class Recorder {
        var sent: [String] = []
        var waitedAfter: [Int64] = []
        var waitedTimeout: [TimeInterval] = []
    }

    private func run(_ kind: AgentAsk.Kind, _ text: String, receipt: AppModel.ShortcutReceipt,
                     reply: String?, _ recorder: Recorder) async -> AgentAsk.Outcome {
        await AgentAsk.run(kind, text: text, timeout: 20,
                           send: { recorder.sent.append($0); return receipt },
                           awaitReply: { after, timeout in
                               recorder.waitedAfter.append(after)
                               recorder.waitedTimeout.append(timeout)
                               return reply
                           })
    }

    // MARK: - 금지어

    func testRiskyKoreanAndEnglishWordsAreRefused() {
        let risky = [
            "PR 123 머지하라고 해",
            "어제 만든 빌드 배포해 줘",
            "이 PR 승인해",
            "엄마한테 사진 보내 줘",
            "메일 지워 줘",
            "please merge PR 12",
            "merge해줘",
            "Deploying the relay now",
            "approved?",
            "log out of the account",
            "Cancelled orders",
        ]
        for text in risky {
            XCTAssertFalse(AgentAsk.riskyWords(in: text).isEmpty, "should refuse: \(text)")
            XCTAssertEqual(AgentAsk.refusal(.question, text), Strings.siriRisky, text)
            XCTAssertEqual(AgentAsk.refusal(.note, text), Strings.siriRisky, text)
        }
    }

    func testOrdinaryQuestionsPass() {
        let fine = [
            "오늘 날씨 어때?",
            "내일 일정 알려줘",
            "열린 PR 리뷰 상태 알려줘",
            "걸어서 가는 길",
            "emergency kit 목록 정리해 줘",
            "postgres 버전이 뭐야",
            "What is on my reading list?",
        ]
        for text in fine {
            XCTAssertEqual(AgentAsk.riskyWords(in: text), [], "false positive: \(text)")
            XCTAssertNil(AgentAsk.refusal(.question, text), text)
        }
    }

    func testRiskyWordsAreListedOnce() {
        XCTAssertEqual(AgentAsk.riskyWords(in: "머지하고 배포, merge merged deploy"), ["머지", "배포", "merge", "deploy"])
    }

    // MARK: - 머리글 · 길이

    func testHeaderPrefixes() {
        XCTAssertEqual(AgentAsk.compose(.question, "  오늘 할 일 알려줘 \n"), "[Siri·질문] 오늘 할 일 알려줘")
        XCTAssertEqual(AgentAsk.compose(.note, "우유 사기"), "[Siri·기록] 우유 사기")
    }

    func testEmptyAndTooLongAreRefused() {
        XCTAssertEqual(AgentAsk.refusal(.question, " \n "), Strings.shortcutEmpty)
        XCTAssertNil(AgentAsk.refusal(.question, String(repeating: "가", count: 500)))
        XCTAssertEqual(AgentAsk.refusal(.question, String(repeating: "가", count: 501)), Strings.siriTooLong(500))
        XCTAssertNil(AgentAsk.refusal(.note, String(repeating: "가", count: 1000)))
        XCTAssertEqual(AgentAsk.refusal(.note, String(repeating: "가", count: 1001)), Strings.siriTooLong(1000))
    }

    func testSpokenTruncatesLongRepliesAndHandlesEmpty() {
        XCTAssertEqual(AgentAsk.spoken("  짧은 답 \n"), "짧은 답")
        let long = String(repeating: "나", count: AgentAsk.snippetLimit + 5)
        let clipped = String(repeating: "나", count: AgentAsk.snippetLimit) + Strings.siriMoreInApp
        XCTAssertEqual(AgentAsk.spoken(long), clipped)
        XCTAssertEqual(AgentAsk.spoken("[음성] " + long), clipped, "the voice line has the same cap")
        XCTAssertEqual(AgentAsk.spoken("   \n "), "")
    }

    /// #1142: `[음성] …` 줄이 있으면 그 줄만 읽는다 — 굵게 감싼 머리글도 받는다. 앞뒤의 다른 내용은 읽지 않는다.
    func testSpokenPrefersTheVoiceLine() {
        XCTAssertEqual(AgentAsk.spoken("[음성] 플릿은 정상이에요. 확인할 것 1개.\n\n## 자세히\n| a | b |\n- 항목"),
                       "플릿은 정상이에요. 확인할 것 1개.")
        XCTAssertEqual(AgentAsk.spoken("\n  **[음성]** 결론입니다.\n본문"), "결론입니다.")
        XCTAssertEqual(AgentAsk.spoken("[음성]\n둘째 줄"), "둘째 줄", "an empty voice line falls back to the cleaned reply")
        XCTAssertEqual(AgentAsk.spoken("찾아봤어요.\n\n[음성] 늦은 줄\n본문"), "늦은 줄", "the voice line is read wherever it stands")
    }

    /// #1142: 기다리는 동안 답으로 보는 글 — `[음성]` 줄이 든 글만. 중간 안내와 방 봇의 안내는 답이 아니다.
    func testOnlyATextWithTheVoiceLineIsAnAnswer() {
        for answer in ["[음성] 결론", "\n  **[음성]** 결론\n본문", "찾아봤어요.\n\n[음성] 결론", "[음성]\n둘째 줄"] {
            XCTAssertTrue(AgentAsk.isAnswer(answer), answer)
        }
        for other in ["「콜렉」이 무엇인지 먼저 찾아보겠습니다.", Self.queued, Self.aged, "본문에 [음성] 이라는 말", ""] {
            XCTAssertFalse(AgentAsk.isAnswer(other), other)
        }
    }

    /// #1142: `[음성]` 줄이 없는 답은 마크다운을 걷어 읽는다 — 표 · 코드 · 제목 · 목록 기호 · 강조 · 링크 주소 없이.
    func testSpokenWithoutVoiceLineStripsMarkdown() {
        let reply = "## 요약\n**확정 사실**\n- 노드 12개 정상\n1. (권장) 계속\n| 표 | 값 |\n|---|---|\n```\ncode\n```\n---\n[링크](https://x.example) 참고 `id`"
        XCTAssertEqual(AgentAsk.spoken(reply), "요약 확정 사실 노드 12개 정상 (권장) 계속 링크 참고 id")
        XCTAssertEqual(AgentAsk.plain("> 인용\n*기울임* 끝"), "인용 기울임 끝")
    }

    // MARK: - #1142 2단계: 늦은 답 다시 듣기

    /// 방 봇의 안내(bot `queue_line` · `turn_age_text`) — 답이 아니다.
    private static let queued = "⏳ 이 메시지는 대기 순번 1번에 저장되었으며 도착 순서대로 처리됩니다."
    private static let aged = "⏱ 요청(#3)을 처리한 지 10분이 지났습니다. 이 알림만으로 진행 중이라고 확정할 수는 없습니다."

    private func record(_ seq: Int64, _ device: String, _ body: String, kind: MessageRecord.Kind = .text) -> MessageRecord {
        MessageRecord(room: "family-acc", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: kind, body: body,
                      attachment: nil, receivedAt: Date(timeIntervalSince1970: 0), decryptedBy: .app)
    }

    func testLatestAnswerFollowsTheLastSiriQuestion() {
        let mine: (MessageRecord) -> Bool = { $0.isMine(device: "owner-iphone-abc123") }
        let agent: (MessageRecord) -> Bool = { $0.senderActor == "gongmyoung" }
        let none = [record(1, "owner-iphone-abc123", "안녕"), record(2, "gongmyoung-bot", "네"),
                    record(3, "owner-iphone-abc123", "[Siri·기록] 우유 사기")]
        XCTAssertEqual(AgentAsk.latestAnswer(none, mine: mine, isAgent: agent), .noQuestion, "a record request is not a question")
        XCTAssertEqual(AgentAsk.dialog(AgentAsk.Latest.noQuestion, room: "family-acc"), Strings.siriNoQuestion("family-acc"))

        let asked = [record(1, "owner-iphone-abc123", "[Siri·질문] 첫 질문"), record(2, "gongmyoung-bot", "[음성] 첫 답"),
                     record(3, "owner-iphone-abc123", "[Siri·질문] 둘째 질문"), record(4, "owner-ipad-def456", "다른 글"),
                     record(5, "gongmyoung-bot", "", kind: .attachment)]
        XCTAssertEqual(AgentAsk.latestAnswer(asked, mine: mine, isAgent: agent), .pending, "the last question's answer has not come yet")
        XCTAssertEqual(AgentAsk.dialog(AgentAsk.Latest.pending, room: "family-acc"), Strings.siriNoAnswerYet("family-acc"))
        XCTAssertEqual(AgentAsk.value(AgentAsk.Latest.pending), "")

        let answered = asked + [record(6, "gongmyoung-bot", "   "), record(7, "gongmyoung-bot", "[음성] 둘째 답\n자세히")]
        let latest = AgentAsk.latestAnswer(answered, mine: mine, isAgent: agent)
        XCTAssertEqual(latest, .answered("[음성] 둘째 답\n자세히"))
        XCTAssertEqual(AgentAsk.dialog(latest, room: "family-acc"), Strings.siriAnswered("family-acc", "둘째 답"))
        XCTAssertEqual(AgentAsk.value(latest), "[음성] 둘째 답\n자세히", "the shortcut value is the full answer")
    }

    /// #1142: 질문 뒤 첫 글이 답이 아닐 수 있다 — 중간 안내(2026-12-22 실기기) · 대기 순번 뒤의 앞선 요청 답 · 오래 걸림 안내.
    func testLatestAnswerSkipsProgressQueueAndAgeNotices() {
        let mine: (MessageRecord) -> Bool = { $0.isMine(device: "owner-iphone-abc123") }
        let agent: (MessageRecord) -> Bool = { $0.senderActor == "gongmyoung" }
        let asked = record(1, "owner-iphone-abc123", "[Siri·질문] 콜렉 괜찮아")
        func latest(_ bodies: String...) -> AgentAsk.Latest {
            let replies = bodies.enumerated().map { record(Int64($0.offset) + 2, "gongmyoung-bot", $0.element) }
            return AgentAsk.latestAnswer([asked] + replies, mine: mine, isAgent: agent)
        }
        let answer = "[음성] 플릿은 정상이에요.\n자세히"
        XCTAssertEqual(latest("「콜렉」이 무엇인지 먼저 찾아보겠습니다.", answer), .answered(answer), "progress text is not the answer")
        XCTAssertEqual(latest(Self.queued), .pending)
        XCTAssertEqual(latest(Self.queued, "앞선 요청의 답"), .pending, "queued: the next text answers the request before mine")
        XCTAssertEqual(latest(Self.queued, "앞선 요청의 답", answer), .answered(answer))
        XCTAssertEqual(latest(Self.aged), .pending)
        XCTAssertEqual(latest(Self.aged, "줄을 빠뜨린 답"), .answered("줄을 빠뜨린 답"), "an answer without the voice line is still read")
    }

    // MARK: - 흐름(가짜 송신·수신)

    func testQuestionTimeoutReturnsWaitingDialogWithoutResending() async {
        let recorder = Recorder()
        let outcome = await run(.question, " 오늘 할 일 알려줘 ", receipt: AppModel.ShortcutReceipt(result: .sent, seq: 41), reply: nil, recorder)
        XCTAssertEqual(outcome, .waiting)
        XCTAssertEqual(recorder.sent, ["[Siri·질문] 오늘 할 일 알려줘"], "sent once, with the header")
        XCTAssertEqual(recorder.waitedAfter, [41], "waits for a reply after my own message")
        XCTAssertEqual(recorder.waitedTimeout, [20])
        XCTAssertNil(AgentAsk.failure(outcome), "a late answer is still a success — no retry")
        XCTAssertEqual(AgentAsk.dialog(outcome, room: AgentAsk.defaultRoom), Strings.siriWaiting(AgentAsk.defaultRoom))
        XCTAssertTrue(AgentAsk.dialog(outcome, room: AgentAsk.defaultRoom).contains(Strings.roomLabel(AgentAsk.defaultRoom)))
        XCTAssertEqual(AgentAsk.value(outcome), "")
    }

    func testQuestionAnsweredInTime() async {
        let recorder = Recorder()
        let outcome = await run(.question, "오늘 할 일", receipt: AppModel.ShortcutReceipt(result: .sent, seq: 7), reply: "세 가지예요.", recorder)
        XCTAssertEqual(outcome, .answered("세 가지예요."))
        XCTAssertEqual(AgentAsk.dialog(outcome, room: "family-acc"), Strings.siriAnswered("family-acc", "세 가지예요."))
        XCTAssertEqual(AgentAsk.value(outcome), "세 가지예요.")
    }

    func testRiskyQuestionSendsNothing() async {
        let recorder = Recorder()
        let outcome = await run(.question, "PR 123 머지하라고 해", receipt: AppModel.ShortcutReceipt(result: .sent, seq: 1), reply: "x", recorder)
        XCTAssertEqual(outcome, .refused(Strings.siriRisky))
        XCTAssertEqual(recorder.sent, [], "nothing reaches the room")
        XCTAssertEqual(recorder.waitedAfter, [])
        XCTAssertEqual(AgentAsk.failure(outcome), Strings.siriRisky, "the shortcut stops with the reason")
    }

    func testQueuedQuestionDoesNotWait() async {
        let recorder = Recorder()
        let outcome = await run(.question, "오늘 할 일", receipt: AppModel.ShortcutReceipt(result: .queued), reply: "x", recorder)
        XCTAssertEqual(outcome, .queued)
        XCTAssertEqual(recorder.waitedAfter, [])
        XCTAssertEqual(AgentAsk.dialog(outcome, room: "family-acc"), Strings.shortcutQueued("family-acc"))
    }

    func testSentWithoutSeqDoesNotWait() async {
        let recorder = Recorder()
        let outcome = await run(.question, "오늘 할 일", receipt: AppModel.ShortcutReceipt(result: .sent), reply: "x", recorder)
        XCTAssertEqual(outcome, .waiting, "no seq to anchor on — the answer arrives in the room")
        XCTAssertEqual(recorder.waitedAfter, [])
    }

    func testFailedSendStopsTheShortcut() async {
        let recorder = Recorder()
        let outcome = await run(.question, "오늘 할 일", receipt: AppModel.ShortcutReceipt(result: .failed(Strings.notReady)), reply: nil, recorder)
        XCTAssertEqual(outcome, .failed(Strings.notReady))
        XCTAssertEqual(AgentAsk.failure(outcome), Strings.notReady)
    }

    func testNoteIsSentWithHeaderAndNeverWaits() async {
        let recorder = Recorder()
        let outcome = await run(.note, "우유 사기", receipt: AppModel.ShortcutReceipt(result: .sent, seq: 3), reply: "x", recorder)
        XCTAssertEqual(outcome, .noted)
        XCTAssertEqual(recorder.sent, ["[Siri·기록] 우유 사기"])
        XCTAssertEqual(recorder.waitedAfter, [], "recording does not wait for an answer")
        XCTAssertEqual(AgentAsk.dialog(outcome, room: AgentAsk.defaultRoom), Strings.siriNoted(AgentAsk.defaultRoom))
    }

    // MARK: - Intent 고정값

    func testIntentsOpenTheAppSoTheSameModelSends() {
        XCTAssertTrue(AskAgentIntent.openAppWhenRun, "single writer: the app process, not a background extension")
        XCTAssertTrue(RecordNoteIntent.openAppWhenRun)
        XCTAssertTrue(ReadLatestAgentReplyIntent.openAppWhenRun)
        if case .requiresAuthentication = ReadLatestAgentReplyIntent.authenticationPolicy {} else {
            XCTFail("#1142: reading an answer aloud needs an unlocked device (#520)")
        }
        XCTAssertEqual(AgentAsk.defaultRoom, "family-acc")
        XCTAssertEqual(AgentAsk.replyTimeout, 20)
    }

    func testAppShortcutsCoverAskRecordReplayNavigateAndDictate() {  // #911 목적지 찾기 · #934 말로 입력 · #1142 답 들려줘
        XCTAssertEqual(HandeAppShortcuts.appShortcuts.count, 5)
    }

    /// #911: Siri가 기본 기능으로 먼저 잡는 말은 문구에 쓰지 않는다 — 「한데에서 길안내」가 Apple 지도 길안내로 넘어가
    /// 「대한민국에서는 지도 길안내 기능을 지원하지 않습니다」가 나왔다(2026-11-29, 0.1.0 (140)). 한국어 문구 파일(Siri가 읽는 쪽)로 확인한다.
    func testShortcutPhrasesAvoidSiriBuiltInNavigationWords() throws {
        let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let strings = try String(contentsOf: ios.appendingPathComponent("FamilyChat/ko.lproj/AppShortcuts.strings"), encoding: .utf8)
        let phrases = strings.split(separator: "\n").filter { $0.hasPrefix("\"") }
        XCTAssertFalse(phrases.isEmpty)
        for phrase in phrases {
            for word in ["길안내", "안내", "길찾기", "경로"] {
                XCTAssertFalse(phrase.contains(word), "\(phrase) contains \(word)")
            }
        }
        XCTAssertTrue(strings.contains("에서 목적지 찾기"))
    }
}
