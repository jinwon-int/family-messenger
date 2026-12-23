import XCTest
import FamilyMLSCore
@testable import FamilyChat

/// #405 P1: 승인 버튼이 보내는 글은 봇이 알아듣는 형식이어야 하고(native-mls-bot `parse_approval_reply`), 이름 조사는 받침을 따른다.
final class AgentStringsTests: XCTestCase {
    func testApprovalButtonsSendTheBotsReplyFormat() {
        XCTAssertEqual(Strings.approvalReply(3, allow: true), "승인 3")
        XCTAssertEqual(Strings.approvalReply(12, allow: false), "거절 12")
    }

    /// agent-choices-v1(#620 · 복수 #624): 보내기 = 줄마다 `N. 라벨`(번호보다 내용) · 답한 줄 · 접근성 라벨.
    func testChoiceCardStrings() {
        let labels = ["병합", "보류", "롤백"]
        XCTAssertEqual(AgentChoices.compose([2], labels: labels), "2. 보류")
        XCTAssertEqual(AgentChoices.compose([3, 1], labels: labels), "1. 병합\n3. 롤백")
        XCTAssertEqual(AgentChoices.reply(AgentChoices.compose([3, 1], labels: labels), count: 3), [1, 3], "보낸 글이 다시 answered 로 읽혀야 한다")
        XCTAssertEqual(Strings.choiceNumberList([3, 1, 3]), "1, 3")
        XCTAssertEqual(Strings.choiceAnswered([1], labels: ["병합"]), "✓ 1번 선택 — 병합")
        XCTAssertEqual(Strings.choiceAnswered([1, 3], labels: ["병합", "롤백"]), "✓ 1, 3번 선택 — 병합 · 롤백")
        XCTAssertEqual(Strings.choiceRowA11y(2, label: "보류", recommended: false), "2번: 보류")
        XCTAssertEqual(Strings.choiceRowA11y(1, label: "병합", recommended: true), "1번: 병합, 권장")
        XCTAssertEqual(Strings.choiceRowA11yValue(true), "체크됨")
        XCTAssertEqual(Strings.choiceRowA11yValue(false), "체크 안 됨")
        XCTAssertEqual(Strings.choiceSendA11y([2]), "2번 보내기")
        XCTAssertEqual(Strings.choiceSendA11y([3, 1]), "1, 3번 보내기")
        XCTAssertEqual(Strings.choiceSendA11y([]), "보내기")
    }

    /// #954: 도크의 직접 답변 줄 · 보고서 카드 문구(웹 strings.chat.report*)와 같은 말.
    func testAskPreviewAndReportStrings() {
        XCTAssertEqual(Strings.askNeededPreview("서버 주소는?"), "직접 답변 · 서버 주소는?")
        XCTAssertEqual(Strings.reportLabel, "보고서")
        XCTAssertEqual(Strings.reportCollapse, "접기")
        XCTAssertEqual(Strings.reportExpand, "펼치기")
        XCTAssertEqual(Strings.reportCode(5), "코드 5줄")
        XCTAssertEqual(Strings.reportHead(nil), "보고서")
        XCTAssertTrue(Strings.reportHead(Date(timeIntervalSince1970: 0)).hasPrefix("보고서 · "))
    }

    /// 리디자인 4차 1b 「내 차례」(#954 ④): 웹 tests/my-turn.test.mjs 「문구」와 같은 말.
    func testMyTurnStrings() {
        XCTAssertEqual(Strings.turnPill, "내 차례")
        XCTAssertEqual(Strings.turnKindOne, "하나만 선택")
        XCTAssertEqual(Strings.turnKindMany, "여러 개 선택")
        XCTAssertEqual(Strings.turnAlertKind, "알림 확인")
        XCTAssertEqual(Strings.turnKind(.one, service: true), "알림 확인 · 하나만 선택")
        XCTAssertEqual(Strings.turnKind(.many, service: false), "여러 개 선택")
        XCTAssertEqual(Strings.turnChooseWho("서서"), "서서가 선택을 기다립니다")
        XCTAssertEqual(Strings.turnAskWho("순욱"), "순욱이 답을 기다립니다")
        XCTAssertEqual(Strings.turnConfirmWho("플릿 알림"), "플릿 알림이 확인을 기다립니다")
        // 웹 subjectParticle 과 같이 꼬리 이모지를 건너뛴다 · 한글이 없으면 「이」.
        XCTAssertEqual(Strings.turnChooseWho("공명✴️"), "공명✴️이 선택을 기다립니다")
        XCTAssertEqual(Strings.turnChooseWho("bot"), "bot이 선택을 기다립니다")
        XCTAssertEqual(Strings.turnSendIdle, "고른 뒤 보내기")
        XCTAssertEqual(Strings.turnSendLabel([], sending: false), "고른 뒤 보내기")
        XCTAssertEqual(Strings.turnSendLabel([1], sending: false), "1번 보내기")
        XCTAssertEqual(Strings.turnSendLabel([3, 1], sending: false), "1, 3번 보내기")
        XCTAssertEqual(Strings.turnSendLabel([1], sending: true), "보내는 중…")
        XCTAssertEqual(Strings.turnAskKind, "직접 답변")
        XCTAssertEqual(Strings.turnAskHint, "입력창에 이 질문을 인용해 둡니다. 답은 평소처럼 씁니다.")
        XCTAssertEqual(Strings.turnAskWrite, "답 쓰기")
        XCTAssertEqual(Strings.turnElsewhere, "다른 기기에서 보냄")
        // #1009(규격 §9.2) 「답변 안 함」: 버튼 글자 = 보내는 글(웹 strings.choices.dismiss = DISMISS_TEXT) · 접힌 줄.
        XCTAssertEqual(Strings.choiceDismiss, "답변 안 함")
        XCTAssertEqual(Strings.choiceDismiss, AgentChoices.dismissText)
        XCTAssertEqual(Strings.choiceDismissHint, "답하지 않고 이 질문 닫기")
        XCTAssertEqual(Strings.choiceDismissed, "— 답변 안 함")
        XCTAssertEqual(Strings.turnDockChoice(AgentChoices.RoomAnswer(mode: .one, count: 2, number: 1, label: "(권장) 웹부터 구현")),
                       "하나만 선택 · 1. (권장) 웹부터 구현")
        XCTAssertEqual(Strings.turnDockSummary(.ask(seq: 7, question: "서버 주소는?")), "직접 답변 · 서버 주소는?")
        XCTAssertEqual(Strings.turnDockSummary(.approval(seq: 8, number: 3, label: "기기를 방에 초대")), "허락 요청 #3 · 기기를 방에 초대")
        XCTAssertEqual(Strings.turnDockJump, "질문으로 가기")
    }

    /// 「답 쓰기」: `> 질문` 한 줄을 작성창 맨 앞에 — 같은 인용을 두 번 넣지 않는다(웹 app.js quoteIntoDraft).
    func testMyTurnQuoteIntoDraft() {
        XCTAssertEqual(MyTurn.quotedDraft("", quoting: "서버 주소는?"), "> 서버 주소는?\n")
        XCTAssertEqual(MyTurn.quotedDraft("쓰던 글", quoting: "서버  주소는?\n\t어디"), "> 서버 주소는? 어디\n쓰던 글")
        let once = MyTurn.quotedDraft("쓰던 글", quoting: "서버 주소는?")
        XCTAssertEqual(MyTurn.quotedDraft(once, quoting: "서버 주소는?"), once)
    }

    /// 접힌 줄 「다른 기기에서 보냄」: 답(또는 「답변 안 함」)으로 판정된 글(`Card.by`)을 이 기기가 아닌 곳(내 다른 기기)에서 보냈을 때만
    /// (웹 app.js sentElsewhere). #1009: 그 글은 바로 다음 글이 아닐 수 있다 — 사이에 낀 글의 보낸 기기는 보지 않는다.
    func testMyTurnAnsweredElsewhere() {
        let roster = AgentRoster(setting: "bot")
        let me: DeviceID = "owner-iphone-27a879"
        let card = "**[답변 필요]** 하나만 선택\n1. 가\n2. 나"
        func rec(_ seq: Int64, _ device: DeviceID, _ body: String, kind: MessageRecord.Kind = .text) -> MessageRecord {
            MessageRecord(room: "family-acc", seq: seq, senderDevice: device, clientId: "c\(seq)", kind: kind, body: body,
                          attachment: nil, receivedAt: Date(timeIntervalSince1970: 0), decryptedBy: .app)
        }
        let fromPC = [rec(1, "bot-gongmyoung", card), rec(2, "relay", "입장", kind: .system), rec(3, "owner-pc", "1. 가")]
        XCTAssertEqual(MyTurn.answeredElsewhere(fromPC, cards: AgentChoices.cards(fromPC, roster: roster, myDevice: me), myDevice: me), [1])
        let fromHere = [rec(1, "bot-gongmyoung", card), rec(2, me, "2. 나")]
        XCTAssertEqual(MyTurn.answeredElsewhere(fromHere, cards: AgentChoices.cards(fromHere, roster: roster, myDevice: me), myDevice: me), [])
        let open = [rec(1, "bot-gongmyoung", card)]
        XCTAssertEqual(MyTurn.answeredElsewhere(open, cards: AgentChoices.cards(open, roster: roster, myDevice: me), myDevice: me), [])
        // 에이전트가 한 줄 더 보낸 뒤 이 기기에서 답했다 — 「다음 글」(에이전트 기기)이 아니라 답한 글을 본다.
        let laterHere = [rec(1, "bot-gongmyoung", card), rec(2, "bot-gongmyoung", "한 줄 더"), rec(3, me, "1")]
        XCTAssertEqual(MyTurn.answeredElsewhere(laterHere, cards: AgentChoices.cards(laterHere, roster: roster, myDevice: me), myDevice: me), [])
        // 이 기기에서 딴말을 한 뒤 PC 에서 「답변 안 함」 — dismissed 도 꼬리말이 붙는다.
        let dismissedOnPC = [rec(1, "bot-gongmyoung", card), rec(2, me, "잠깐만"), rec(3, "owner-pc", "답변 안 함")]
        let cards = AgentChoices.cards(dismissedOnPC, roster: roster, myDevice: me)
        XCTAssertEqual(cards[1]?.state, .dismissed)
        XCTAssertEqual(MyTurn.answeredElsewhere(dismissedOnPC, cards: cards, myDevice: me), [1])
    }

    /// 도크 보이기: 카드가 타임라인 보이는 칸과 8pt 넘게 겹치면 보인다(웹 syncTurnDock) · 칸 높이를 모르면 보인다고 본다.
    func testTurnCardSpanVisibility() {
        XCTAssertTrue(TurnCardSpan(minY: 100, maxY: 300).visible(viewport: 600))
        XCTAssertFalse(TurnCardSpan(minY: -300, maxY: 4).visible(viewport: 600), "위로 지나감")
        XCTAssertFalse(TurnCardSpan(minY: 596, maxY: 800).visible(viewport: 600), "아래에 있음")
        XCTAssertTrue(TurnCardSpan(minY: -300, maxY: 900).visible(viewport: 600), "칸보다 큰 카드")
        XCTAssertTrue(TurnCardSpan(minY: 2000, maxY: 2100).visible(viewport: 0), "칸 높이 실측 전")
    }

    func testSubjectParticleFollowsTheFinalConsonant() {
        XCTAssertEqual(Strings.approvalTitle("공명"), "공명이 허락을 구합니다")
        XCTAssertEqual(Strings.approvalTitle("루나"), "루나가 허락을 구합니다")
        XCTAssertEqual(Strings.subjectParticle("newnode"), "이(가)")
    }

    func testSenderLabelUsesNamesAndDeviceKind() {
        XCTAssertEqual(Strings.senderLabel(device: "owner-pc"), "진원 · PC")
        XCTAssertEqual(Strings.senderLabel(device: "jungin-iphone-1b89e3"), "쩡이🍎 · 아이폰")
        XCTAssertEqual(Strings.senderLabel(device: "dad"), "dad")
        XCTAssertEqual(Strings.senderLabel(device: "bot-gongmyoung"), "공명✴️")
        XCTAssertEqual(Strings.senderLabel(device: "dungae-bot"), "등애🎭")
        XCTAssertEqual(Strings.senderLabel(device: "sogyo-bot"), "소교✴️")
    }

    func testPreviewLineDropsMarkdownNoise() {
        XCTAssertEqual(Strings.previewLine(name: "공명", body: "## 결과\n| 방 | 모드 |\n**두 개**입니다 `room_status`"),
                       "공명: 결과 방 | 모드 | 두 개입니다 room_status")
        XCTAssertEqual(Strings.previewLine(name: "", body: "**두 개**입니다"), "두 개입니다", "1:1 방 — 이름 접두 없음")
    }

    func testMessageTimeAndDayLabels() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let now = Date(timeIntervalSince1970: 1_792_306_680)  // 2026-10-18 15:58 KST(토)
        XCTAssertEqual(Strings.dayLabel(now, now: now, calendar: calendar), "오늘")
        XCTAssertEqual(Strings.dayLabel(now.addingTimeInterval(-86_400), now: now, calendar: calendar), "어제")
        XCTAssertTrue(Strings.dayLabel(now.addingTimeInterval(-3 * 86_400), now: now, calendar: calendar).hasSuffix("요일"))
        XCTAssertTrue(Strings.dayLabel(now.addingTimeInterval(-400 * 86_400), now: now, calendar: calendar).contains("년"))
        let time = Strings.messageTime(now)
        XCTAssertTrue(time.hasPrefix("오전") || time.hasPrefix("오후"), time)
    }

    /// 방 목록 카드 오른쪽의 마지막 말 시각(오너 2026-10-30).
    func testRelativeTimeForRoomList() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let now = Date(timeIntervalSince1970: 1_792_306_680)  // 2026-10-18 15:58 KST
        func rel(_ ago: TimeInterval) -> String { Strings.relativeTime(now.addingTimeInterval(-ago), now: now, calendar: calendar) }
        XCTAssertEqual(rel(0), "방금")
        XCTAssertEqual(rel(59), "방금")
        XCTAssertEqual(rel(-120), "방금")  // 시계 어긋남(미래)
        XCTAssertEqual(rel(60), "1분 전")
        XCTAssertEqual(rel(59 * 60 + 59), "59분 전")
        XCTAssertEqual(rel(3_600), "1시간 전")
        XCTAssertEqual(rel(23 * 3_600 + 59 * 60), "23시간 전")
        XCTAssertEqual(rel(86_400), "1일 전")
        XCTAssertEqual(rel(6 * 86_400), "6일 전")
        let older = rel(10 * 86_400)
        XCTAssertTrue(older.hasSuffix("일") && older.contains("월") && !older.contains("년"), older)
        XCTAssertTrue(rel(400 * 86_400).contains("년"))
    }

    /// 목록 머리는 워드마크만이다 — 「오늘 밤, 모닥불에 한데 모여」는 뺐고, 모닥불 인사말은 오프닝에만 둔다(오너 2026-12-22).
    func testListHeaderIsTheWordmarkAndTheTaglineStaysInTheOpening() {
        XCTAssertEqual(Strings.wordmark, "hande")
        XCTAssertEqual(Strings.openingTagline, "모닥불가에 한데 모여 이야기를 나눠요")
    }

    /// 쉬운 말(새 디자인 「A 둘레」, 오너 2026-12-22): 대화방 · 에이전트 · 새 대화방 · 입력 중 · 새 메시지 · 닫힌 방 · 멈춘 방 — 웹 tests/wording.test.mjs 와 같은 말.
    /// 모닥불 말은 오프닝 · 빈 목록 · 온보딩에만 남는다.
    func testPlainTerminology() {
        XCTAssertEqual(Strings.roomsTitle, "대화방")
        XCTAssertEqual(Strings.agentBadge, "에이전트")
        XCTAssertEqual(Strings.createTitle, "새 대화방")
        XCTAssertEqual(Strings.createSheetTitle, "새 대화방")
        XCTAssertEqual(Strings.pushHiddenPreviewPlaceholder, "새 메시지")
        XCTAssertEqual(Strings.roomClosedByOperator, "닫힌 방 · 운영자가 닫음")
        XCTAssertEqual(Strings.haltedRoomsTitle, "멈춘 방")
        XCTAssertEqual(Strings.sendButton, "보내기")
        XCTAssertTrue(Strings.noRooms.contains("대화방"))
        XCTAssertEqual(Strings.campfireEmpty, "아직 피운 모닥불이 없습니다", "빈 목록에는 모닥불 말을 남긴다")
        XCTAssertEqual(Strings.kindlingTitle, "불을 피우는 중…", "온보딩에는 모닥불 말을 남긴다")
    }

    /// 정지된 방의 보조 글자: 운영자가 닫은 방과 이 기기에서 멈춘 방을 다른 말로 쓴다(목록 줄 · 순서 바꾸기 줄 공용).
    func testRoomOutNoteTellsClosedFromHalted() {
        XCTAssertEqual(Strings.roomOutNote(SyncHaltReason.roomClosed), "닫힌 방 · 운영자가 닫음")
        XCTAssertEqual(Strings.roomOutNote(SyncHaltReason.removedFromRoom), "멈춘 방")
        XCTAssertEqual(Strings.roomOutNote(nil), "멈춘 방")
    }

    /// 「정인 입력 중」: 활동 줄과 같은 꼴 — 이름 뒤에 조사를 붙이지 않는다(웹 strings.chat.typing 과 같은 벡터). 1:1 방은 이름 없이.
    func testTypingLabelIsNameAndState() {
        XCTAssertEqual(Strings.typing, "입력 중")
        XCTAssertEqual(Strings.typingLabel([]), "입력 중")
        XCTAssertEqual(Strings.typingLabel(["정인"]), "정인 입력 중")
        XCTAssertEqual(Strings.typingLabel(["루나"]), "루나 입력 중")
        XCTAssertEqual(Strings.typingLabel(["쩡이🍎"]), "쩡이🍎 입력 중")
        XCTAssertEqual(Strings.typingLabel(["공명✴️"]), "공명✴️ 입력 중")
        XCTAssertEqual(Strings.typingLabel(["쩡이🍎", "진원"]), "쩡이🍎, 진원 입력 중")
        XCTAssertEqual(Strings.typingLabel(["jinon86"]), "jinon86 입력 중")
    }

    /// 방 목록의 미리보기는 무엇을 묻는지 말한다(AGENT-CHOICES §7.3). 내용 없는 허락 요청은 번호로 부른다.
    func testTurnPreviewSaysWhatIsAsked() {
        XCTAssertEqual(Strings.turnPreview(.ask(seq: 7, question: "서버 주소는?"), in: []), "서버 주소는?")
        XCTAssertEqual(Strings.turnPreview(.approval(seq: 8, number: 3, label: ""), in: []), "허락 요청 #3")
        XCTAssertEqual(Strings.approvalPreview(number: 3, label: "기기를 방에 초대"), "허락 요청 #3 · 기기를 방에 초대")
    }

    /// 리디자인 4차 1a(#954 ⑤⑥) → 「A 둘레」(#1174): 방 목록 · 활동 줄 문구 — 웹 strings.rooms.working · waiting · unreadBadge · turnTitle · turnWait · kindLabel,
    /// strings.chat.activity 와 같은 말. 활동 줄의 낭독 글은 칸 사이 실제 공백(웹 스모크 「mom 입력 중」).
    func testBoardAndActivityStrings() {
        XCTAssertEqual(Strings.roomWorking, "작업 중")
        XCTAssertEqual(Strings.roomWaiting, "대기 중")
        XCTAssertEqual(Strings.roomTurnTitle, "내 차례, 답을 기다리는 방")
        XCTAssertEqual("하람✴️" + Strings.roomTurnWait("하람✴️"), "하람✴️이 답을 기다립니다")
        XCTAssertEqual("누리" + Strings.roomTurnWait("누리"), "누리가 답을 기다립니다")
        XCTAssertEqual(Strings.roomUnread, "새 글")
        XCTAssertEqual(Strings.turnPill, "내 차례")
        XCTAssertEqual(RoomBoard.Kind.allCases.map { Strings.roomKindLabel($0) }, ["에이전트 방", "대화방", "알림만 오는 방"])
        XCTAssertEqual(StatusActivity.Kind.allCases.map { Strings.activityLabel($0) }, ["입력 중", "생각하는 중", "작업 중", "대기 중"])
        XCTAssertEqual(Strings.activityAccessibility(name: "mom", label: Strings.activityLabel(.typing), detail: ""), "mom 입력 중")
        XCTAssertEqual(Strings.activityAccessibility(name: "서서", label: "작업 중", detail: "Bash: xcodebuild test"), "서서 작업 중 Bash: xcodebuild test")
        XCTAssertEqual(Strings.activityAccessibility(name: "서서", label: nil, detail: "⏳ ?"), "서서 ⏳ ?")
    }

    /// 오늘의 불 세기는 말로만(숫자 없음).
    func testFireLevelLabel() {
        XCTAssertEqual(Strings.fireLevelLabel(1), "오늘의 불 세기 조용함")
        XCTAssertEqual(Strings.fireLevelLabel(2), "오늘의 불 세기 보통")
        XCTAssertEqual(Strings.fireLevelLabel(3), "오늘의 불 세기 활발")
        XCTAssertEqual(Strings.seatAgents(["공명✴️"]), "에이전트 공명✴️")
        XCTAssertEqual(Strings.seatPeople(3), "가족 3")
    }

    /// 워드마크 윤곽: 파서가 끝까지 읽고(h1·a2·n1·d2·e2 = 닫힌 윤곽 8개), 모든 점이 선언한 칸 안에 있다.
    func testWordmarkArtParsesWithinItsBox() throws {
        let commands = try XCTUnwrap(SVGPathData.parse(HandeWordmarkArt.d))
        XCTAssertEqual(commands.filter { $0 == .close }.count, 8)
        var points: [SVGPathData.Point] = []
        for command in commands {
            switch command {
            case .move(let a), .line(let a): points.append(a)
            case .cubic(let c1, let c2, let e): points += [c1, c2, e]
            case .quad(let q, let e): points += [q, e]
            case .close: break
            }
        }
        XCTAssertFalse(points.isEmpty)
        for p in points {
            XCTAssertTrue((0...HandeWordmarkArt.width).contains(p.x) && (0...HandeWordmarkArt.height).contains(p.y), "\(p)")
        }
    }

    /// #422 · 결정 2026-10-19 ③: 닉네임·방 이름 = Matrix 와 동일(웹 strings.test.mjs 와 같은 벡터).
    func testNamesMatchMatrix() {
        XCTAssertEqual(Strings.agentNames["gongmyoung"], "공명✴️")
        XCTAssertEqual(Strings.agentNames.count, 16)  // 노드 12 + 상향(정인 전용, 2026-12-05) + PC 3(#1200)
        XCTAssertEqual(Strings.roomLabel("sanghyang"), "상향✴️")
        XCTAssertEqual(Strings.roomLabel("family"), "🏠 가족")
        XCTAssertEqual(Strings.roomLabel("family-acc"), "공명✴️")
        XCTAssertEqual(Strings.roomLabel("dungae"), "등애🎭")
        XCTAssertEqual(Strings.roomLabel("sogyo"), "소교✴️")
        XCTAssertEqual(Strings.roomLabel("test-rs2"), "test-rs2")
    }

    func testServiceBotNames() {
        XCTAssertEqual(Strings.senderLabel(device: "card-bot"), "💳 카드 알림")
        XCTAssertEqual(Strings.roomLabel("family-card"), "💳 가족 카드 알림")
        XCTAssertEqual(Strings.senderLabel(device: "fleet-bot"), "🔔 플릿 알림")
        XCTAssertEqual(Strings.roomLabel("fleet-alerts"), "🔔 플릿 알림")
        XCTAssertEqual(Strings.senderLabel(device: "bunjang-bot"), "⚡ 번개장터 알림")
        XCTAssertEqual(Strings.roomLabel("bunjang-alerts"), "⚡ 번개장터 알림")
        XCTAssertEqual(Strings.senderLabel(device: "insta-bot"), "📷 인스타 알림")
        XCTAssertEqual(Strings.roomLabel("insta-news"), "📷 인스타 새 글")
    }

    /// #1039(§10.1 · §10.6): 관리번호 · 「답변 필요 N」 · 「오래됨」 — 웹 strings.choices.qLabel · rooms.answerBadgeCount · choices.stale 와 같은 말.
    func testQuestionNumberStrings() {
        XCTAssertEqual(Strings.questionNumber(4821), "Q4821")
        XCTAssertEqual(Strings.answerNeededPill(count: 1), "답변 필요")
        XCTAssertEqual(Strings.answerNeededPill(count: 3), "답변 필요 3")
        XCTAssertEqual(Strings.turnStale, "오래됨")
    }

    /// #1039(§10.3): 직접 답변 「답 쓰기」의 답장은 요약이 `[직접 답변] 질문` 인 번호 인용이고, 보통 답장 띠와 같은 꼴로 읽힌다.
    func testAskReplyComposesNumberedQuote() {
        let body = AgentChoices.composeQuoted(name: "에이전트", seq: 4822, question: .ask("처리 상태를 알려 주세요."), body: "접수 완료")
        XCTAssertEqual(body, "> 에이전트 #4822: [직접 답변] 처리 상태를 알려 주세요.\n\n접수 완료")
        XCTAssertEqual(ReplyQuote.parse(body)?.seq, 4822)
        XCTAssertEqual(ReplyQuote.visibleText(body), "접수 완료")
    }
}
