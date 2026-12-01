// #934 Siri·단축어 「말로 입력」: Siri가 받아쓴 글을 한데 현재 방(화면에 떠 있는 방, 없으면 마지막으로 연 방) 작성창에 넣는다.
// **보내지 않는다** — 넣기만 하고 보내기는 사람이 누른다(남에게 보내기는 에이전트·단축어가 하지 않는다는 원칙). 규칙은
// `ComposerDictation`(Sync/, Linux 스모크도 컴파일), 상태는 `AppModel.dictateIntoComposer`, 커서 자리 넣기는 `RoomView`.
// 말소리를 듣는 것은 Siri 다 — 앱은 마이크를 쓰지 않고 받아쓴 글만 받는다(privacy.md 「마이크 접근 없음」 그대로).
// 결정: 다른 동작과 같이 `openAppWhenRun = true` — 작성창은 앱 화면에 있고, 같은 모델(`AppModelHost.shared`)만 상태를 바꾼다.
// 이 파일은 Linux 스모크(scripts/linux-smoke.sh) 복사 대상이 아니다 — AppIntents 는 Apple 전용.
import AppIntents
import FamilyMLSCore

struct DictateIntoComposerIntent: AppIntent {
    static var title: LocalizedStringResource = "말로 입력"
    static var description = IntentDescription(
        "말한 내용을 한데에서 지금 열린 대화방(없으면 마지막으로 연 방)의 입력칸에 넣습니다. 보내지는 않습니다 — 확인한 뒤 직접 보내 주세요.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "내용", inputOptions: String.IntentInputOptions(multiline: true), requestValueDialog: "무엇을 입력할까요?")
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("입력칸에 \(\.$text) 넣기")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        switch await AppModelHost.shared.dictateIntoComposer(text: text) {
        case .inserted(let room):
            return .result(dialog: IntentDialog(stringLiteral: Strings.dictateInserted(room)))
        case .failed(let reason):
            throw DictateFailure(reason: reason)
        }
    }
}

struct DictateFailure: Error, CustomLocalizedStringResourceConvertible {
    let reason: String
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: reason) }
}
