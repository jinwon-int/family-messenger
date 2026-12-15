// #1077 nickname v1 — 화면 문구(웹 strings.js `strings.settings2`·`strings.nickname` 과 같은 문장)와 말풍선 이름줄(`Strings.senderLabel`)의
// 닉네임 반영. 화면 전용 소스(Strings+Agent·Strings+Nickname)를 쓰므로 Linux 스모크 복사 목록에는 넣지 않는다(macOS ios-build 가 돌린다).
import XCTest
import FamilyMLSCore
@testable import FamilyChat

final class NicknameStringsTests: XCTestCase {
    /// 웹과 같은 문장(바꾸면 웹·안드로이드와 함께).
    func testWordingMatchesTheWeb() {
        XCTAssertEqual(Strings.myNameSection, "내 이름")
        XCTAssertEqual(Strings.nicknameLabel, "닉네임")
        XCTAssertEqual(Strings.nicknameEdit, "바꾸기")
        XCTAssertEqual(Strings.nicknameRowHint, "가족 모두의 한데에 이 이름으로 보여요.")
        XCTAssertEqual(Strings.nicknameRowUnsupported, "이 서버는 아직 닉네임 바꾸기를 지원하지 않아요.")
        XCTAssertEqual(Strings.nicknameTitle, "닉네임 바꾸기")
        XCTAssertEqual(Strings.nicknameHint,
                       "가족 모두의 한데(내 다른 기기 포함)에 이 이름으로 보여요. 1~20자, 한글·영문·이모지를 쓸 수 있어요. 영문 이름(actor)과 기기 ID 는 바뀌지 않습니다.")
        XCTAssertEqual(Strings.nicknamePlaceholder, "예: 엄마\u{1F34E}")
        XCTAssertEqual(Strings.nicknameSave, "저장")
        XCTAssertEqual(Strings.nicknameSaving, "저장하는 중\u{2026}")
        XCTAssertEqual(Strings.nicknameReset, "기본 이름으로 되돌리기")
        XCTAssertEqual(Strings.nicknameResetting, "되돌리는 중\u{2026}")
    }

    func testOutcomeSentences() {
        XCTAssertEqual(Strings.nicknameOutcome(.saved("엄마")), "닉네임을 「엄마」 이름으로 바꿨어요.")
        XCTAssertEqual(Strings.nicknameOutcome(.reset("진원")), "기본 이름 「진원」 이름으로 되돌렸어요.")
        XCTAssertEqual(Strings.nicknameOutcome(.problem(.empty)), "닉네임을 입력하세요.")
        XCTAssertEqual(Strings.nicknameOutcome(.problem(.space)), "앞뒤 공백은 쓸 수 없어요.")
        XCTAssertEqual(Strings.nicknameOutcome(.problem(.long)), "닉네임은 20자까지 쓸 수 있어요.")
        XCTAssertEqual(Strings.nicknameOutcome(.problem(.char)), "쓸 수 없는 문자(제어 문자·글자 방향 바꿈·보이지 않는 문자)가 들어 있어요.")
        XCTAssertEqual(Strings.nicknameOutcome(.problem(.invisible)), "보이는 글자가 하나는 있어야 해요.")
        XCTAssertEqual(Strings.nicknameOutcome(.taken("진원")), "「진원」은(는) 다른 참여자의 이름이에요 — 헷갈리지 않게 다른 이름을 골라 주세요.")
        XCTAssertEqual(Strings.nicknameOutcome(.failed(.unsupported)),
                       "이 서버는 아직 닉네임 바꾸기를 지원하지 않아요. 운영자에게 릴레이 업데이트를 요청하세요.")
        XCTAssertEqual(Strings.nicknameOutcome(.failed(.network("offline"))), "서버에 연결하지 못했어요. 잠시 뒤 다시 시도해 주세요.")
        XCTAssertEqual(Strings.nicknameOutcome(.failed(.invalid("no visible character"))), "서버가 닉네임 형식을 받지 않았어요: no visible character.")
        XCTAssertEqual(Strings.nicknameOutcome(.failed(.invalid(""))), "서버가 닉네임 형식을 받지 않았어요.")
        XCTAssertEqual(Strings.nicknameOutcome(.failed(.rejected("403 device_subject_mismatch"))),
                       "서버가 닉네임을 저장하지 않았어요: 403 device_subject_mismatch.")
        XCTAssertEqual(Strings.nicknameOutcome(.failed(.rejected(""))), "서버가 닉네임을 저장하지 않았어요.")
        // 이유 토큰 다섯이 모두 문장을 가진다.
        XCTAssertEqual(Set(Nickname.Problem.allCases.map(Strings.nicknameProblem)).count, Nickname.Problem.allCases.count)
    }

    /// 말풍선 이름줄: 사람은 닉네임 · 기기 종류, 에이전트·알림 봇은 닉네임이 있어도 고정 이름. 이름 표 없이 부르면 종전과 같다.
    func testSenderLabelUsesNicknamesForPeopleOnly() throws {
        let names = PersonNames(nicknames: ["owner": "엄마", "jungin": "정인", "card": "가짜", "gongmyoung": "가짜"])
        XCTAssertEqual(Strings.senderLabel(device: "owner-pc", names: names), "엄마 · PC")
        XCTAssertEqual(Strings.senderLabel(device: "jungin-iphone-1b89e3", names: names), "정인 · 아이폰")
        XCTAssertEqual(Strings.senderLabel(device: "card-bot", names: names), Strings.serviceNames["card"])
        XCTAssertEqual(Strings.senderLabel(device: "bot-gongmyoung", names: names), Strings.agentNames["gongmyoung"])
        XCTAssertEqual(Strings.senderLabel(device: "owner-pc"), "진원 · PC")
    }

    // MARK: - v1.1 봇 닉네임은 봇 주인이

    /// 「내 봇」 칸·봇 이름 시트 문구 — 웹 strings.js `settings2.myBots`·`nickname.bot*`·`notOwner` 와 같은 문장.
    func testBotWordingMatchesTheWeb() throws {
        XCTAssertEqual(Strings.myBotsSection, "내 봇")
        XCTAssertEqual(Strings.myBotsHint, "내가 주인인 봇이에요. 바꾼 이름은 가족 모두의 한데에 보여요.")
        XCTAssertEqual(Strings.botNicknameTitle("가면"), "「가면」 이름 바꾸기")
        XCTAssertEqual(Strings.botNicknameHint,
                       "가족 모두의 한데에 이 봇이 이 이름으로 보여요. 1~20자, 한글·영문·이모지를 쓸 수 있어요. 봇의 영문 이름(actor)은 바뀌지 않습니다.")
        XCTAssertEqual(Strings.botNicknamePlaceholder, "예: " + (try XCTUnwrap(Strings.agentNames["dungae"])))
        XCTAssertEqual(Strings.nicknameNotOwner, "이 봇의 주인만 이름을 바꿀 수 있어요.")
        XCTAssertEqual(Strings.botNicknameOutcome(.saved("파도")), "봇 이름을 「파도」 이름으로 바꿨어요.")
        let fixed = try XCTUnwrap(Strings.agentNames["dungae"])
        XCTAssertEqual(Strings.botNicknameOutcome(.reset(fixed)), "기본 이름 「\(fixed)」 이름으로 되돌렸어요.")
        XCTAssertEqual(Strings.botNicknameOutcome(.failed(.notOwner)), "이 봇의 주인만 이름을 바꿀 수 있어요.")
        XCTAssertEqual(Strings.nicknameOutcome(.failed(.notOwner)), Strings.nicknameNotOwner)
        XCTAssertEqual(Strings.botNicknameOutcome(.failed(.unsupported)), Strings.nicknameUnsupported)
        XCTAssertEqual(Strings.botNicknameOutcome(.taken("엄마")), Strings.nicknameTaken("엄마"))
    }

    /// 말풍선 이름줄: 주인 표에 있는 봇만 주인이 정한 이름, 주인 없는 봇은 값이 있어도 고정 이름.
    func testSenderLabelUsesOwnerSetNamesForOwnedBotsOnly() {
        let names = PersonNames(nicknames: ["dungae": "파도", "card": "카드봇", "gongmyoung": "가짜"],
                                owners: ["dungae": "owner", "card": "owner"])
        XCTAssertEqual(Strings.senderLabel(device: "dungae-bot", names: names), "파도")
        XCTAssertEqual(Strings.senderLabel(device: "bot-dungae", names: names), "파도")
        XCTAssertEqual(Strings.senderLabel(device: "card-bot", names: names), "카드봇")
        XCTAssertEqual(Strings.senderLabel(device: "bot-gongmyoung", names: names), Strings.agentNames["gongmyoung"])
    }
}
