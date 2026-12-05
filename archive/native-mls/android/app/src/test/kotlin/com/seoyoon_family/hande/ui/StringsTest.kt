// 디자인 2차-A 문구 조립 고정(ui/Strings.kt — android.* 없음): 후보 카드 시각 줄·지문 행 접근성·승인 꺼짐 문구. iOS `Strings+Onboarding.swift` 와 같은 결과.
package com.seoyoon_family.hande.ui

import com.seoyoon_family.hande.core.HardwareKeys
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class StringsTest {
    @Test fun candidateTimesShowOnlyWhatIsKnown() {
        assertEquals("요청 21:10 · 21:40에 만료", Strings.candidateTimes("21:10", "21:40"))
        assertEquals("21:40에 만료", Strings.candidateTimes(null, "21:40"), "요청 시각을 모르면 만료만")
        assertEquals("요청 21:10", Strings.candidateTimes("21:10", null))
        assertNull(Strings.candidateTimes(null, null))
    }

    @Test fun fingerprintRowLabelAndApproveGate() {
        assertEquals("3번, 1a2b 3c4d, 맞춤 표시 안 됨", Strings.fingerprintRowLabel(3, "1a2b 3c4d", ticked = false))
        assertEquals("3번, 1a2b 3c4d, 맞춤 표시 됨", Strings.fingerprintRowLabel(3, "1a2b 3c4d", ticked = true))
        assertEquals("1번, 1a2b 3c4d", Strings.fingerprintRowLabel(1, "1a2b 3c4d", ticked = null), "표시가 없는 등록 화면")
        assertEquals("8줄을 모두 맞춰 보세요", Strings.approveDisabled(8))
        assertEquals("같으면 눌러 표시하세요 · 3 / 8", Strings.approveProgress(3, 8))
        assertEquals("다른 기기의 승인을 기다리는 중 · 21:40까지", Strings.enrollWaitingSiblingUntil("21:40"))
        assertEquals("4단계 중 2단계", Strings.onboardingStep(2, Strings.onboardingSteps))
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

    /** #549 · #715 순서 편집 — iOS `Strings.orderUp`/`orderDown`/`orderPinTop` 와 같은 말. */
    @Test fun roomOrderLabels() {
        assertEquals("zz-room 위로", Strings.orderUp("zz-room"), "모르는 방은 ID 그대로")
        assertEquals("zz-room 아래로", Strings.orderDown("zz-room"))
        assertEquals("맨 위로 고정", Strings.orderPinTop)
        assertEquals("자리 순서 편집", Strings.orderEditLabel)
        assertEquals("▲▼로 순서를 바꾸세요. 이 기기에만 저장돼요.", Strings.orderHint(synced = false))
        assertEquals("▲▼로 순서를 바꾸세요. 내 다른 기기에도 같은 순서로 맞춰져요.", Strings.orderHint(synced = true))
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
        assertEquals("키보드 ↑/↓ 한 번에 화면의 1/3씩 움직여요. 기본값이에요.", Strings.arrowStepHint(HardwareKeys.ArrowScrollStep.MEDIUM))
        assertEquals("선택해서 복사", Strings.messageSelectCopy)
    }

    // #870: 방 목록 「답변 필요」 문구 — 웹 strings.rooms.answerPreview · iOS Strings.answerNeededPreview 와 같은 글
    @Test fun answerNeededPreviewMatchesWebAndIos() {
        val one = com.seoyoon_family.hande.core.AgentChoices.RoomAnswer(com.seoyoon_family.hande.core.AgentChoices.Mode.ONE, 3, 1, "(권장) A안으로 진행")
        assertEquals("하나만 선택 · 3개 · 1. (권장) A안으로 진행", Strings.answerNeededPreview(one))
        val many = com.seoyoon_family.hande.core.AgentChoices.RoomAnswer(com.seoyoon_family.hande.core.AgentChoices.Mode.MANY, 2, 2, "B")
        assertEquals("여러 개 선택 · 2개 · 2. B", Strings.answerNeededPreview(many))
        assertEquals("답변 필요, 여러 개 선택 · 2개 · 2. B", Strings.answerNeededA11y(many))
    }

    // §7.1(#954): 직접 답변 미리보기 — 웹 strings.rooms.askPreview 와 같은 글
    @Test fun askNeededPreviewMatchesWeb() {
        assertEquals("직접 답변 · 서버 주소를 알려 주세요.", Strings.askNeededPreview("서버 주소를 알려 주세요."))
        assertEquals("답변 필요, 직접 답변 · 서버 주소?", Strings.askNeededA11y("서버 주소?"))
    }

    /** 4차-3 결정 1(#954): 보고서 카드 문구 — 웹 `report-card.test.mjs` 의 문구 사례와 같다. */
    @Test fun reportCardLabels() {
        assertEquals("보고서", Strings.reportLabel)
        assertEquals("접기", Strings.reportCollapse)
        assertEquals("펼치기", Strings.reportExpand)
        assertEquals("코드 5줄", Strings.reportCode(5))
    }
}
