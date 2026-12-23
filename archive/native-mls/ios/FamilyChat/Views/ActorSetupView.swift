// 이름 고르기(#271 §5): 처음 켤 때 이 기기를 쓰는 사람의 영문 이름(actor)을 한 번 정한다. 기기 ID `<actor>-iphone-<hex>` 가 이 이름으로 만들어지고
// 정책 체인 · relay-app · 알림 제목이 모두 이 actor 를 쓴다. 기존 설치(ID 가 이미 있음)는 이 화면을 보지 않는다.
// 뒤로 가는 길은 「다른 서버 선택」(`changeServer`)뿐이다. 형식 규칙은 접힌 줄에 있고, 틀리면 칸 밑에 짧게 다시 적는다(모델 값 `Strings.actorInvalid` 는 그대로).
import SwiftUI
import FamilyMLSCore

struct ActorSetupView: View {
    @EnvironmentObject private var model: AppModel
    @State private var name = ""
    @State private var busy = false

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        OnboardingScreen(step: 2, title: Strings.actorStepTitle) {
            SheetField(label: Strings.actorStepLabel, placeholder: Strings.actorStepPlaceholder, text: $name,
                       problem: model.lastError == nil ? nil : Strings.actorStepInvalid, mono: true, testID: "actor-input", onSubmit: submit)
            SheetFold(Strings.actorStepHint, testID: "actor-about") { Text(Strings.actorStepDetail) }
                .padding(.vertical, -10)
        } foot: {
            Button(Strings.actorButton) { submit() }
                .buttonStyle(.sheet(.primary))
                .disabled(busy || trimmed.isEmpty)
                .accessibilityIdentifier("actor-submit")
            ServerSwitchSection()
        }
    }

    private func submit() {
        guard !busy, !trimmed.isEmpty else { return }
        busy = true
        Task {
            await model.chooseActor(name)
            busy = false
        }
    }
}
