// #1077 nickname v1 — 설정 「내 이름」 칸과 「닉네임 바꾸기」 시트 문구. 웹 `web/hande/strings.js` 의 `strings.settings2`(myName…)·
// `strings.nickname` 과 **같은 문장**(바꾸면 웹·안드로이드와 함께). 화면 전용 — NSE·Linux 스모크 복사 목록에 넣지 않는다
// (AppModel 은 결과를 `AppModel.NicknameSaveResult` 로만 돌려주고 문장은 여기서 고른다).
import Foundation
import FamilyMLSCore

extension Strings {
    // 설정 「내 이름」 칸(웹 strings.settings2)
    static let myNameSection = "내 이름"
    static let nicknameLabel = "닉네임"
    static let nicknameEdit = "바꾸기"
    static let nicknameRowHint = "가족 모두의 한데에 이 이름으로 보여요."
    static let nicknameRowUnsupported = "이 서버는 아직 닉네임 바꾸기를 지원하지 않아요."
    // #1077 v1.1: 설정 「내 봇」 칸 — 내가 주인인 봇(릴레이 owners)의 이름 바꾸기(웹 strings.settings2.myBots·myBotsHint).
    static let myBotsSection = "내 봇"
    static let myBotsHint = "내가 주인인 봇이에요. 바꾼 이름은 가족 모두의 한데에 보여요."

    // 닉네임 바꾸기 시트(웹 strings.nickname)
    static let nicknameTitle = "닉네임 바꾸기"
    static let nicknameField = "닉네임"
    static let nicknameHint = "가족 모두의 한데(내 다른 기기 포함)에 이 이름으로 보여요. 1~20자, 한글·영문·이모지를 쓸 수 있어요. 영문 이름(actor)과 기기 ID 는 바뀌지 않습니다."
    static let nicknamePlaceholder = "예: 엄마🍎"
    static let nicknameSave = "저장"
    static let nicknameSaving = "저장하는 중…"
    static let nicknameReset = "기본 이름으로 되돌리기"
    static let nicknameResetting = "되돌리는 중…"
    static func nicknameSaved(_ name: String) -> String { "닉네임을 「\(name)」 이름으로 바꿨어요." }
    static func nicknameResetDone(_ name: String) -> String { "기본 이름 「\(name)」 이름으로 되돌렸어요." }
    static func nicknameProblem(_ problem: Nickname.Problem) -> String {
        switch problem {
        case .empty: return "닉네임을 입력하세요."
        case .space: return "앞뒤 공백은 쓸 수 없어요."
        case .long: return "닉네임은 20자까지 쓸 수 있어요."
        case .char: return "쓸 수 없는 문자(제어 문자·글자 방향 바꿈·보이지 않는 문자)가 들어 있어요."
        case .invisible: return "보이는 글자가 하나는 있어야 해요."
        }
    }
    static func nicknameTaken(_ name: String) -> String { "「\(name)」은(는) 다른 참여자의 이름이에요 — 헷갈리지 않게 다른 이름을 골라 주세요." }
    static let nicknameUnsupported = "이 서버는 아직 닉네임 바꾸기를 지원하지 않아요. 운영자에게 릴레이 업데이트를 요청하세요."
    static let nicknameNetwork = "서버에 연결하지 못했어요. 잠시 뒤 다시 시도해 주세요."
    static func nicknameInvalid(_ detail: String) -> String { "서버가 닉네임 형식을 받지 않았어요\(detail.isEmpty ? "" : ": \(detail)")." }
    static func nicknameRejected(_ detail: String) -> String { "서버가 닉네임을 저장하지 않았어요\(detail.isEmpty ? "" : ": \(detail)")." }

    // #1077 v1.1: 봇 이름 바꾸기(주인만) — 같은 시트를 봇 문구로 연다(웹 strings.nickname.botTitle·botHint·botPlaceholder·botSaved·notOwner).
    static func botNicknameTitle(_ name: String) -> String { "「\(name)」 이름 바꾸기" }
    static let botNicknameHint = "가족 모두의 한데에 이 봇이 이 이름으로 보여요. 1~20자, 한글·영문·이모지를 쓸 수 있어요. 봇의 영문 이름(actor)은 바뀌지 않습니다."
    static let botNicknamePlaceholder = "예: 등애🎭"
    static func botNicknameSaved(_ name: String) -> String { "봇 이름을 「\(name)」 이름으로 바꿨어요." }
    static let nicknameNotOwner = "이 봇의 주인만 이름을 바꿀 수 있어요."

    /// PUT 실패 → 시트 안 한 줄(웹 app.js `openNickname` 의 `failure`).
    static func nicknameFailure(_ failure: NicknameSync.SaveFailure) -> String {
        switch failure {
        case .unsupported: return nicknameUnsupported
        case .network: return nicknameNetwork
        case .invalid(let detail): return nicknameInvalid(detail)
        case .rejected(let detail): return nicknameRejected(detail)
        case .notOwner: return nicknameNotOwner
        }
    }

    /// 저장·되돌리기 결과 → (성공이면 설정 화면 토스트, 실패면 시트 안 한 줄) 문구.
    static func nicknameOutcome(_ result: AppModel.NicknameSaveResult) -> String {
        switch result {
        case .saved(let name): return nicknameSaved(name)
        case .reset(let name): return nicknameResetDone(name)
        case .problem(let problem): return nicknameProblem(problem)
        case .taken(let name): return nicknameTaken(name)
        case .failed(let failure): return nicknameFailure(failure)
        }
    }

    /// 봇 이름 저장·되돌리기 결과 → 문구. 저장만 봇 문장(웹 `botSaved`), 나머지는 `nicknameOutcome` 과 같다(되돌리기 = 그 봇의 고정 이름).
    static func botNicknameOutcome(_ result: AppModel.NicknameSaveResult) -> String {
        if case .saved(let name) = result { return botNicknameSaved(name) }
        return nicknameOutcome(result)
    }
}
