// #1077 nickname v1 — 「닉네임 바꾸기」 시트(웹 ui.js `openNicknameSheet`): 입력칸 하나 · 「저장」 · 지금 릴레이 닉네임이 있으면
// 「기본 이름으로 되돌리기」. 검사(이름 규칙·다른 참여자와 겹침)와 저장은 `AppModel.saveNickname`/`resetNickname` — 실패하면 시트 안에 이유
// 한 줄(시트는 그대로), 성공하면 닫고 설정 화면이 토스트로 알린다(웹은 상태줄). 문구는 `Strings+Nickname.swift`(웹과 같은 문장).
// #1077 v1.1: `bot` 을 주면 같은 시트를 봇 문구(제목 「<기본 이름>」 이름 바꾸기 · 봇 안내 · 봇 예시)로 열고, 저장·되돌리기는 주인 경로
// (`AppModel.saveBotNickname`/`resetBotNickname`). 403 `not_owner` 는 「주인만」 문구.
import SwiftUI
import FamilyMLSCore

struct NicknameView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// #1077 v1.1: 이름을 바꿀 봇 actor(설정 「내 봇」). nil = 내 닉네임.
    var bot: String? = nil
    /// 성공 문구 — 설정 화면이 토스트로 띄운다.
    var done: (String) -> Void = { _ in }
    @State private var text = ""
    @State private var busy: Busy?
    @State private var message: String?
    /// 시트를 열 때 내 이름이 릴레이 닉네임이었나 — 열린 사이 GET 이 표를 바꿔도 입력칸·버튼이 흔들리지 않게 한 번만 읽는다.
    @State private var custom = false
    @State private var loaded = false

    private enum Busy { case save, reset }

    var body: some View {
        NavigationStack {
            Form {
                Section(header: Text(Strings.nicknameField), footer: Text(hint)) {
                    TextField(placeholder, text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { Task { await save() } }
                        .disabled(busy != nil)
                        .accessibilityLabel(Strings.nicknameField)
                        .accessibilityIdentifier("nickname-input")
                }
                Section {
                    if let message {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("nickname-message")
                    }
                    Button(busy == .save ? Strings.nicknameSaving : Strings.nicknameSave) { Task { await save() } }
                        .disabled(busy != nil)
                        .accessibilityIdentifier("nickname-submit")
                    if custom {
                        Button(busy == .reset ? Strings.nicknameResetting : Strings.nicknameReset) { Task { await reset() } }
                            .disabled(busy != nil)
                            .accessibilityIdentifier("nickname-reset")
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(Strings.close) { dismiss() } } }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let bot {
                    custom = model.hasCustomBotNickname(bot)
                    if custom { text = model.botName(bot) }
                } else {
                    custom = model.hasCustomNickname
                    // 웹과 같다: 지금 릴레이 닉네임이 있으면 그 값에서, 없으면(기본 이름) 빈칸에서 시작한다.
                    if custom { text = model.myName ?? "" }
                }
            }
        }
    }

    /// 시트 제목·안내·예시 — 봇이면 봇 문구(웹 `openBotNickname` 의 title·hint·placeholder), 제목은 그 봇의 기본(고정) 이름.
    private var title: String { bot.map { Strings.botNicknameTitle(PersonNames.botDefaultName($0)) } ?? Strings.nicknameTitle }
    private var hint: String { bot == nil ? Strings.nicknameHint : Strings.botNicknameHint }
    private var placeholder: String { bot == nil ? Strings.nicknamePlaceholder : Strings.botNicknamePlaceholder }

    private func save() async {
        guard busy == nil else { return }
        busy = .save
        message = nil
        let result: AppModel.NicknameSaveResult
        if let bot { result = await model.saveBotNickname(bot, text) } else { result = await model.saveNickname(text) }
        finish(result)
    }

    private func reset() async {
        guard busy == nil else { return }
        busy = .reset
        message = nil
        let result: AppModel.NicknameSaveResult
        if let bot { result = await model.resetBotNickname(bot) } else { result = await model.resetNickname() }
        finish(result)
    }

    private func finish(_ result: AppModel.NicknameSaveResult) {
        busy = nil
        let line = bot == nil ? Strings.nicknameOutcome(result) : Strings.botNicknameOutcome(result)
        switch result {
        case .saved, .reset:
            done(line)
            dismiss()
        case .problem, .taken, .failed:
            message = line
        }
    }
}
