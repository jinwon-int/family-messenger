// 디자인 2차-A 문구 조립 고정(`Strings` — android.* 없음): 후보 카드 시각 줄·지문 행 접근성·승인 꺼짐 문구. iOS `Strings+Onboarding.swift` 와 같은 결과.
package com.seoyoon_family.hande.core

import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class StringsTest {
    // #1140: 첨부 말풍선의 읽기 쉬운 크기(십진, iOS ByteCountFormatter .file 과 같은 단위) · 이름 붙은 말풍선.
    @Test fun attachmentNamedUsesReadableSize() {
        assertEquals("999 B", Strings.byteSize(999))
        assertEquals("553 KB", Strings.byteSize(552_584))
        assertEquals("1.0 MB", Strings.byteSize(999_600))
        assertEquals("3.3 MB", Strings.byteSize(3_345_347))
        assertEquals("12 MB", Strings.byteSize(12_345_678))
        assertEquals("📎 시험-12쪽.pdf · 3.3 MB", Strings.attachmentNamed("시험-12쪽.pdf", 3_345_347))
    }

    @Test fun candidateTimesShowOnlyWhatIsKnown() {
        assertEquals("21:10에 요청했고 21:40에 끝납니다.", Strings.candidateTimes("21:10", "21:40"))
        assertEquals("21:40에 끝납니다.", Strings.candidateTimes(null, "21:40"), "요청 시각을 모르면 끝나는 시각만")
        assertEquals("21:10에 요청했습니다.", Strings.candidateTimes("21:10", null))
        assertNull(Strings.candidateTimes(null, null))
    }

    @Test fun candidateLimitNamesTheLimit() {
        // #1054: 승인 400 bad_candidate + limit — 웹 strings.candidates.limit · iOS Strings.candidateLimit 과 같은 문장.
        assertEquals("가족 전체 기기 수가 한도(최대 48대)에 닿아 승인하지 못했습니다. 쓰지 않는 기기를 정리해 달라고 운영자에게 요청하세요.",
            Strings.candidateLimit("active_devices", 48))
        assertEquals("한 사람이 쓸 수 있는 기기 수(최대 6대)가 다 차서 승인하지 못했습니다. 쓰지 않는 기기를 폐기해 달라고 운영자에게 요청하세요.",
            Strings.candidateLimit("active_per_actor", 6))
        assertEquals("기기 기록 수가 한도(최대 96건)에 닿아 승인하지 못했습니다. 운영자에게 알려 주세요.", Strings.candidateLimit("device_records", 96))
        assertEquals("서버의 기기 한도(policy_bytes, 최대 65536)에 닿아 승인하지 못했습니다. 운영자에게 알려 주세요.",
            Strings.candidateLimit("policy_bytes", 65536))
    }

    @Test fun fingerprintRowLabelAndApproveGate() {
        assertEquals("3번, 1a2b 3c4d, 맞춤 표시 안 됨", Strings.fingerprintRowLabel(3, "1a2b 3c4d", ticked = false))
        assertEquals("3번, 1a2b 3c4d, 맞춤 표시 됨", Strings.fingerprintRowLabel(3, "1a2b 3c4d", ticked = true))
        assertEquals("1번, 1a2b 3c4d", Strings.fingerprintRowLabel(1, "1a2b 3c4d", ticked = null), "표시가 없는 등록 화면")
        assertEquals("8줄을 모두 맞춰 보세요", Strings.approveDisabled(8))
        assertEquals("3 / 8", Strings.approveProgress(3, 8))
        assertEquals("21:40까지", Strings.enrollUntil("21:40"))
        assertEquals("4단계 중 2단계", Strings.onboardingStep(2, 4))
        assertEquals(4, Strings.onboardingSteps.size)
    }

    /** #887 3단계: 스킬 칩 줄 접근성 문구 — 웹 `skillsLabel` 과 같은 머리말. */
    @Test fun skillChipsLabel() {
        assertEquals("사용한 스킬: gh-pr-flow, wiki-record", Strings.skillsLabel(listOf("gh-pr-flow", "wiki-record")))
        assertEquals("사용한 스킬: one", Strings.skillsLabel(listOf("one")))
    }

    /** #913: 「직접 답변」 블록 라벨 — 웹 `strings.chat.directAnswerLabel` · iOS `Strings.directAnswerLabel` 과 같은 말. */
    @Test fun directAnswerLabel() {
        assertEquals("직접 답변", Strings.directAnswerLabel)
    }

    /** #1077 이름 바꾸기 — 웹 strings.js `nickname` · `settings2.myName…` 과 같은 말, 저장 실패 갈래는 웹 app.js `failure` 와 같다. */
    @Test fun nicknameLines() {
        assertEquals("이름", Strings.settingsMyName)
        assertEquals("이름 바꾸기", Strings.nicknameEdit)
        assertEquals("이름 바꾸기", Strings.nicknameTitle)
        assertEquals("이름을 바꿨습니다: 엄마", Strings.nicknameSaved("엄마"))
        assertEquals("기본 이름으로 되돌렸습니다: 진원", Strings.nicknameResetDone("진원"))
        assertEquals("「진원」은(는) 다른 참여자의 이름입니다. 헷갈리지 않게 다른 이름을 골라 주세요.", Strings.nicknameTaken("진원"))
        assertEquals("이름을 입력하세요.", Strings.nicknameProblem(Nicknames.Problem.EMPTY))
        assertEquals("이름은 20자까지 쓸 수 있습니다.", Strings.nicknameProblem(Nicknames.Problem.LONG))
        assertEquals("보이는 글자가 하나는 있어야 합니다.", Strings.nicknameProblem(Nicknames.Problem.INVISIBLE))
        assertNull(Strings.nicknameFailure(NicknameSync.SaveResult.Saved("mom", "엄마")))
        assertEquals("이 서버는 아직 이름 바꾸기를 지원하지 않습니다. 운영자에게 서버 업데이트를 요청하세요.",
            Strings.nicknameFailure(NicknameSync.SaveResult.Unsupported))
        assertEquals("서버에 연결하지 못했습니다. 잠시 뒤 다시 시도해 주세요.", Strings.nicknameFailure(NicknameSync.SaveResult.Network))
        assertEquals("서버가 이 이름을 받지 않았습니다: forbidden character U+202E.",
            Strings.nicknameFailure(NicknameSync.SaveResult.Invalid("forbidden character U+202E")))
        assertEquals("서버가 이 이름을 받지 않았습니다.", Strings.nicknameFailure(NicknameSync.SaveResult.Invalid("")))
        assertEquals("서버가 이름을 저장하지 않았습니다: 403 device_subject_mismatch.",
            Strings.nicknameFailure(NicknameSync.SaveResult.Rejected("403 device_subject_mismatch")))
    }

    /** #1077 v1.1 「내 에이전트」 — 웹 strings.js `settings2.myBots…` · `nickname.botTitle`·`botHint`·`botPlaceholder`·`botSaved`·`notOwner` 와 같은 말. */
    @Test fun botNicknameLines() {
        assertEquals("내 에이전트", Strings.settingsMyBots)
        assertEquals("나와 내 에이전트의 이름입니다. 가족 모두에게 이 이름으로 보입니다.", Strings.myBotsHint)
        assertEquals("「알림봇」 이름 바꾸기", Strings.botNicknameTitle("알림봇"))
        assertEquals(
            "1~20자. 한글, 영문, 이모지를 쓸 수 있습니다. 가족 모두에게 이 이름으로 보이고, 에이전트의 영문 이름은 바뀌지 않습니다.",
            Strings.botNicknameHint,
        )
        assertEquals("에이전트 이름을 바꿨습니다: 바다봇", Strings.botNicknameSaved("바다봇"))
        assertEquals("이 에이전트의 주인만 이름을 바꿀 수 있습니다.", Strings.nicknameNotOwner)
        assertEquals("이 에이전트의 주인만 이름을 바꿀 수 있습니다.",
            Strings.nicknameFailure(NicknameSync.SaveResult.NotOwner("actor mom is not the owner of dungae")))
        assertNull(Strings.nicknameFailure(NicknameSync.SaveResult.Saved("dungae", "바다봇")))
    }

    /** #549 · #715 순서 편집 — iOS `Strings.orderUp`/`orderDown`/`orderPinTop` 와 같은 말. */
    @Test fun roomOrderLabels() {
        assertEquals("zz-room 위로", Strings.orderUp("zz-room"), "모르는 방은 ID 그대로")
        assertEquals("zz-room 아래로", Strings.orderDown("zz-room"))
        assertEquals("맨 위로 고정", Strings.orderPinTop)
        assertEquals("순서 바꾸기", Strings.orderEditLabel)
        assertEquals("위아래 단추로 옮기세요. 이 기기에만 저장됩니다.", Strings.orderHint(synced = false))
        assertEquals("위아래 단추로 옮기세요. 내 다른 기기에도 같은 순서로 보입니다.", Strings.orderHint(synced = true))
    }

    @Test fun agentChoiceLabels() {
        assertEquals("2번: 롤백, 권장", Strings.choiceRowLabel(2, "롤백", recommended = true))
        assertEquals("1번: 유지", Strings.choiceRowLabel(1, "유지", recommended = false))
        assertEquals("2번 보내기", Strings.choiceSendLabel(setOf(2)))
        assertEquals("1, 3번 보내기", Strings.choiceSendLabel(setOf(3, 1)))
        assertEquals("보내기", Strings.choiceSendLabel(emptySet()))
        assertEquals("✓ 2번 선택 — 롤백", Strings.choiceAnswered(listOf(2), listOf("롤백")))
        assertEquals("✓ 1, 3번 선택 — 유지 · 보류", Strings.choiceAnswered(listOf(1, 3), listOf("유지", "보류")))
        assertEquals("✓ 2번 선택", Strings.choiceAnswered(listOf(2), listOf(null)))
    }

    /** #833 설정 「↑/↓ 키 이동」 — iOS `Strings.arrowStepChip`/`arrowStepHint` 와 같은 말. */
    @Test fun arrowStepLabels() {
        assertEquals("↑/↓ 키 이동", Strings.arrowStepLabel)
        assertEquals(listOf("작게", "보통", "크게", "말풍선"), HardwareKeys.ArrowScrollStep.entries.map { Strings.arrowStepChip(it) })
        assertEquals("키보드 ↑/↓ 한 번에 화면의 1/3씩 움직입니다. 기본값입니다.", Strings.arrowStepHint(HardwareKeys.ArrowScrollStep.MEDIUM))
        assertEquals("선택해서 복사", Strings.messageSelectCopy)
    }

    /** 답을 기다리는 방의 미리보기는 질문 문장이다. 요청 글이 없는 허락 요청만 번호로 부른다(iOS `Strings.turnPreview` 와 같은 답). */
    @Test fun turnPreviewSpeaksTheQuestion() {
        val question = MessageUi(seq = 1L, sender = "bot-gongmyoung", text = "점심을 정해 주세요.\n\n**[답변 필요]** 하나만 선택\n1. 국수\n2. 밥", mine = false)
        val choice = AgentChoices.openTurn(listOf(question))!!
        assertEquals("점심을 정해 주세요.", Strings.turnPreview(choice, listOf(question)))
        assertEquals("기기를 방에 초대", Strings.turnPreview(AgentChoices.Turn.Approval(0, 1L, 3L, "기기를 방에 초대"), emptyList()))
        assertEquals("허락 요청 #12", Strings.turnPreview(AgentChoices.Turn.Approval(0, 1L, 12L, ""), emptyList()))
    }

    /** 목록 미리보기 한 줄 — iOS `testPreviewLine…` · 웹 `previewLine` 과 같은 경우. */
    @Test fun previewLineFlattensMarkdown() {
        assertEquals("공명: 결과 방 | 모드 | 두 개입니다 room_status", Strings.previewLine("공명", "## 결과\n| 방 | 모드 |\n**두 개**입니다 `room_status`"))
        assertEquals("보냈어요", Strings.previewLine("", "\n  > 보냈어요  \n\n"), "이름이 비면(1:1 방) 앞에 붙이지 않는다")
        assertEquals("", Strings.previewLine("", ""))
    }

    /** 목록의 시각 — iOS `testRelativeTime…` 과 같은 경계. */
    @Test fun relativeTimeBoundaries() {
        val seoul = ZoneId.of("Asia/Seoul")
        val now = LocalDateTime.of(2026, 10, 27, 12, 0).atZone(seoul).toInstant().toEpochMilli()
        fun ago(seconds: Long) = Strings.relativeTime(now - seconds * 1000, now, seoul)
        assertEquals(listOf("방금", "방금", "방금"), listOf(ago(0), ago(59), ago(-120)), "시계가 앞선 기기의 글도 방금")
        assertEquals(listOf("1분 전", "59분 전"), listOf(ago(60), ago(3_599)))
        assertEquals(listOf("1시간 전", "23시간 전"), listOf(ago(3_600), ago(86_399)))
        assertEquals(listOf("1일 전", "6일 전"), listOf(ago(86_400), ago(7 * 86_400 - 1)))
        assertEquals("10월 20일", ago(7 * 86_400))
        assertEquals("2025년 10월 27일", ago(365 * 86_400))
    }

    /** 새 기기 카드의 설명 — 웹 strings.js `candidates.cardBody` · `ownedDeviceLabel` 과 같은 글. */
    @Test fun candidateBodySaysWhoseDeviceAndUntilWhen() {
        assertEquals("엄마의 아이폰. 17:11까지 승인할 수 있습니다.", Strings.candidateBody("엄마", "mom-iphone-27a879", "17:11"))
        assertEquals("엄마의 PC. 지문이 같을 때만 승인하세요.", Strings.candidateBody("엄마", "mom-WEB-1b89e3", null))
        assertEquals(listOf("엄마의 새 기기", "엄마의 새 기기"), listOf("mom-fridge-1", "mom").map { Strings.candidateBody("엄마", it, null).substringBefore('.') })
    }

    /** 4차 1b(#954 ④): 「내 차례」 머리 · 보내기 · 직접 답변 · 도크 — 웹 `my-turn.test.mjs` 의 문구 사례와 같다. */
    @Test fun myTurnLabels() {
        assertEquals("내 차례", Strings.choiceTurn)
        assertEquals("하나만 선택", Strings.choiceKindOne)
        assertEquals("여러 개 선택", Strings.choiceKindMany)
        assertEquals(listOf("고른 뒤 보내기", "이 답 보내기", "2개 보내기"), listOf(0, 1, 2).map { Strings.choiceSendButton(it, sending = false) })
        assertEquals("보내는 중…", Strings.choiceSendButton(1, sending = true))
        assertEquals("1, 3번 보내기", Strings.choiceSendLabel(listOf(3, 1)), "어느 번호를 보내는지는 접근성 이름이 말한다")
        assertEquals("하나만 선택", Strings.choiceKind(AgentChoices.Mode.ONE, service = false))
        assertEquals("알림 확인", Strings.choiceKind(AgentChoices.Mode.ONE, service = true))
        assertEquals("여러 개 선택", Strings.choiceKind(AgentChoices.Mode.MANY, service = false))
        assertEquals("직접 답변", Strings.choiceAskKind)
        assertEquals("입력창에 이 질문을 인용해 둡니다. 답은 평소처럼 씁니다.", Strings.choiceAskHint)
        assertEquals("답 쓰기", Strings.choiceAskWrite)
        assertEquals("다른 기기에서 보냄", Strings.choiceElsewhere)
        assertEquals("질문으로 가기", Strings.choiceDockJump)
        assertEquals("외 2건", Strings.choiceDockMore(2))
    }

    /** #1009(규격 §9.2): 「답변 안 함」 — 웹 strings.js `choices.dismiss` · `dismissLabel` · `dismissed` 와 같은 말. 버튼이 보내는 글은 판정에 맞아야 한다. */
    @Test fun dismissLabels() {
        assertEquals("답변 안 함", Strings.choiceDismiss)
        assertEquals("답하지 않고 이 질문 닫기", Strings.choiceDismissLabel)
        assertEquals("— 답변 안 함", Strings.choiceDismissed)
        assertEquals("답변 안 함", AgentChoices.DISMISS_TEXT)
        assertEquals(true, AgentChoices.isDismiss(AgentChoices.DISMISS_TEXT))
    }

    /** #1039(§10.1 · §10.6): 관리번호 · 「답변 필요 N」 · 「오래됨」 — 웹 strings.choices.qLabel · rooms.answerBadgeCount · choices.stale · iOS 와 같은 말. */
    @Test fun questionNumberLabels() {
        assertEquals("Q4821", Strings.questionNumber(4821))
        assertEquals("답변 필요", Strings.answerNeededCount(1))
        assertEquals("답변 필요 2", Strings.answerNeededCount(2))
        assertEquals("답변 필요 3", Strings.answerNeededCount(3))
        assertEquals("오래됨", Strings.turnStale)
    }

    /** 방 목록(#954 ⑤ · #1174) — 웹 strings.rooms.working · waiting · turnTitle · turnWait · noMessages · kindLabel · pending/halted/closed 와 같은 말. */
    @Test fun roomBoardLabels() {
        assertEquals("작업 중", Strings.roomWorking)
        assertEquals("대기 중", Strings.roomWaiting)
        assertEquals("내 차례, 답을 기다리는 방", Strings.turnTitle)
        assertEquals(listOf("이 답을 기다립니다", "가 답을 기다립니다"), listOf("하람✴️", "누리✳️").map(Strings::roomTurnWait))
        assertEquals("아직 아무도 말하지 않았어요", Strings.roomNoMessages)
        assertEquals(
            listOf("에이전트 방", "대화방", "알림만 오는 방"),
            listOf(RoomBoard.RoomKind.AGENT, RoomBoard.RoomKind.PERSON, RoomBoard.RoomKind.SERVICE).map { Strings.roomKindLabel(it) },
        )
        assertEquals(listOf("초대 대기", "정지", "닫힘"), listOf(Strings.roomStatePending, Strings.roomStateHalted, Strings.roomStateClosed))
    }

    /**
     * 쉬운 말(새 디자인 「A 둘레」, 오너 2026-12-22): 웹 `wording.test.mjs` · iOS `testPlainTerminology` 와 같은 말.
     * 모닥불 말은 빈 목록과 온보딩에만 남는다.
     */
    @Test fun plainTerminology() {
        assertEquals("에이전트", Strings.agentBadge)
        assertEquals("메시지 입력", Strings.composerPlaceholder)
        assertEquals("보내지 못함", Strings.outgoingFailed)
        assertEquals("기기 이름", Strings.deviceIdLabel)
        assertEquals("승인 담당", Strings.registrarPill)
        assertEquals("운영자가 이 대화방을 닫았습니다", Strings.roomClosedTitle)
        assertEquals("보내기", Strings.sendButton)
        assertEquals("아직 피운 모닥불이 없습니다", Strings.campfireEmpty, "빈 목록에는 모닥불 말을 남긴다")
        assertEquals("불을 피우는 중…", Strings.starting, "온보딩에는 모닥불 말을 남긴다")
    }

    /** #1047 B-2: 코드에 직접 적혀 있다가 옮겨 온 화면 글 — 글자를 그대로 고정한다. */
    @Test fun linesMovedFromCodeKeepTheirText() {
        assertEquals("앱을 시작할 수 없습니다", Strings.fatalTitle)
        assertEquals("gajok 대화방에 참여했습니다", Strings.roomJoined("gajok"))
        assertEquals("보내지 못했습니다", Strings.sendFailed)
        assertEquals("연결되면 보냅니다", Strings.outgoingQueued)
        assertEquals("키 없음(첫 저장 때 생성)", Strings.keyCustodyNone)
        assertEquals("Android Keystore · TEE · 데이터 키 봉투", Strings.keyCustodyEnvelope("Android Keystore · TEE"))
        assertEquals("1 / 12쪽", Strings.pdfPage(0, 12), "번호는 1부터")
        assertEquals("12 / 12쪽", Strings.pdfPage(11, 12))
    }

    /** 정지된 방의 글자: 운영자가 닫은 방과 이 기기에서 멈춘 방을 다른 말로 쓴다(목록 줄 · 순서 바꾸기 줄 · 방 머리). iOS `roomOutNote` 와 같은 말. */
    @Test fun roomOutTellsClosedFromHalted() {
        assertEquals("닫힌 방 · 운영자가 닫음", Strings.roomOutNote("room_closed"))
        assertEquals("멈춘 방", Strings.roomOutNote("removed_from_room"), "사유 코드는 목록에 쓰지 않는다(방 안의 안내 상자가 보인다)")
        assertEquals("멈춘 방", Strings.roomOutNote(null))
        assertEquals("닫힌 방", Strings.roomOutState("room_closed"))
        assertEquals("멈춘 방", Strings.roomOutState("removed_from_room"))
    }

    /** 4차 1a(#954 ⑥): 활동 줄 — 웹 strings.chat.activity 와 같은 말(입력 중 · 생각하는 중 · 작업 중 · 대기 중). */
    @Test fun activityLineLabels() {
        assertEquals(
            listOf("입력 중", "생각하는 중", "작업 중", "대기 중"),
            listOf(ActivityLine.Kind.TYPING, ActivityLine.Kind.THINKING, ActivityLine.Kind.WORKING, ActivityLine.Kind.WAITING).map { Strings.activityLabel(it) },
        )
    }

    /** 4차-3 결정 1(#954): 보고서 카드 문구 — 웹 `report-card.test.mjs` 의 문구 사례와 같다. */
    @Test fun reportCardLabels() {
        assertEquals("보고서", Strings.reportLabel)
        assertEquals("접기", Strings.reportCollapse)
        assertEquals("펼치기", Strings.reportExpand)
        assertEquals("코드 5줄", Strings.reportCode(5))
    }

    /** #1031 B: 이름 안내가 실제 동작과 맞고(등록 전 「이름 다시 입력」), 확인 시트는 웹 `strings.rechoose` · iOS 와 같은 문장. */
    @Test fun actorDetailAndRechooseCopyMatchTheBehaviour() {
        assertTrue(Strings.actorStepDetail.contains("「${Strings.rechooseButton}」"))
        assertTrue(Strings.actorStepDetail.contains("「이 기기 지우기」로 지우고 새 기기로 다시 등록"), "Android 의 지우기는 이름까지 지운다")
        assertFalse(Strings.actorStepDetail.contains("앱을 지우고"))
        assertEquals("이름 다시 입력", Strings.rechooseButton)
        assertEquals(
            "지금 이름(mother)을 지우고 이름 입력 화면으로 돌아갑니다.\n• 이 기기는 아직 등록되지 않아 잃는 대화가 없습니다.\n" +
                "• 기기 이름과 지문이 새로 만들어집니다. 운영자에게 등록 정보를 이미 보냈다면 새 등록 정보를 다시 보내세요.",
            Strings.rechooseDialogBody("mother"),
        )
        assertFalse(Strings.rechooseUnavailable.contains("\n"))
    }

    /** 「이 기기 지우기」 확인 시트: 첫 문단이 경고 상자(굵은 말로 시작), 나머지는 목록 두 줄이 된다. */
    @Test fun wipeBodySplitsIntoAWarningAndAList() {
        val parts = Strings.wipeDialogBody.split("\n• ")
        assertEquals(3, parts.size)
        assertTrue(parts.first().startsWith(Strings.wipeForever))
        assertTrue(parts.none { "\n" in it })
        assertTrue(parts.last().contains("「${Strings.deleteAccount}」"), "서버의 기록을 어디에 요청하는지")
    }

    /** 기기의 종류는 이름의 둘째 마디로 안다. 모르는 종류는 「새 기기」. */
    @Test fun deviceOwnerNamesTheKind() {
        assertEquals("아이폰", Strings.deviceKind("mom-iphone-27a879"))
        assertNull(Strings.deviceKind("mom"))
        assertEquals("엄마의 안드로이드", Strings.deviceOwner("엄마", "mom-android-27a879"))
        assertEquals("엄마의 새 기기", Strings.deviceOwner("엄마", "mom-toaster-27a879"))
        assertEquals("엄마의 아이폰. 17:11까지 승인할 수 있습니다.", Strings.candidateBody("엄마", "mom-iphone-27a879", "17:11"))
    }

    // #1128: 말풍선 시각 · 날짜 구분선 · 보고서 머리 — iOS `Strings.messageTime`(ko_KR `a h:mm`) · `Strings.dayLabel` 과 같은 말.
    @Test fun messageTimeIsKoreanTwelveHour() {
        val seoul = ZoneId.of("Asia/Seoul")
        fun at(h: Int, m: Int) = LocalDateTime.of(2026, 10, 18, h, m).atZone(seoul).toInstant().toEpochMilli()
        assertEquals("오후 3:58", Strings.messageTime(at(15, 58), seoul))
        assertEquals("오전 9:05", Strings.messageTime(at(9, 5), seoul))
        assertEquals("오전 12:00", Strings.messageTime(at(0, 0), seoul), "0시는 오전 12시")
        assertEquals("오후 12:30", Strings.messageTime(at(12, 30), seoul), "12시는 오후 12시")
        assertEquals("오후 11:59", Strings.messageTime(at(23, 59), seoul))
        assertEquals("오전 6:58", Strings.messageTime(at(15, 58), ZoneId.of("UTC")), "기기 시간대를 따른다")
    }

    @Test fun dayLabelTodayYesterdayWeekdayAndYear() {
        val today = LocalDate.of(2026, 10, 18) // 일요일
        assertEquals("오늘", Strings.dayLabel(today, today))
        assertEquals("어제", Strings.dayLabel(today.minusDays(1), today))
        assertEquals("10월 15일 목요일", Strings.dayLabel(today.minusDays(3), today))
        assertEquals("10월 18일 일요일", Strings.dayLabel(today, LocalDate.of(2026, 12, 18)))
        assertEquals("2025년 9월 13일 토요일", Strings.dayLabel(today.minusDays(400), today), "다른 해는 연도까지")
        assertEquals("1월 1일 금요일", Strings.dayLabel(LocalDate.of(2027, 1, 1), LocalDate.of(2027, 1, 3)))
        assertEquals("2026년 12월 31일 목요일", Strings.dayLabel(LocalDate.of(2026, 12, 31), LocalDate.of(2027, 1, 2)))
    }

    @Test fun roomSubtitleSaysOnlyWhatIsKnown() {
        assertNull(Strings.roomSubtitle(RoomBoard.RoomKind.AGENT), "에이전트와 둘이 쓰는 방은 이름만")
        assertEquals("알림만 오는 방", Strings.roomSubtitle(RoomBoard.RoomKind.SERVICE))
        assertNull(Strings.roomSubtitle(RoomBoard.RoomKind.PERSON), "명단이 없어 멤버 수를 말하지 않는다")
    }

    @Test fun haltedReasonExplainsEveryKnownToken() {
        // 사유 토큰은 공용 코어의 것이다(`host-core/src/policy.rs` · `room.rs`). 아는 토큰이면 토큰이 글에 나오지 않는다.
        val known = listOf(
            "history_gap", "removed_from_room", "room_closed", "report_format", "roster_unavailable", "committer_path", "committer_mismatch", "committer_not_member",
            "unexpected_update_proposal", "add_already_member", "add_duplicate", "remove_not_member", "remove_duplicate", "add_remove_overlap", "outer_inner_mismatch",
        )
        for (token in known) assertFalse(token in Strings.haltedReason(token), token)
        assertEquals("다른 기기가 이 기기를 내보냈습니다.", Strings.haltedReason("removed_from_room"))
        assertEquals("운영자가 이 대화방을 닫았습니다.", Strings.haltedReason("room_closed"))
        assertEquals("알 수 없는 사유(new_token)로 멈췄습니다.", Strings.haltedReason("new_token"))
    }
}
