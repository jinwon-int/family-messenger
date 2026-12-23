// §12-C A 가족 로그인: 「Google 계정으로 로그인」→ 시스템 브라우저 시트(AppLogin.swift)에서 Cloudflare Access 로그인 →
// 릴레이가 고정 스킴으로 돌려준 세션으로 연결한다. 세션 값 붙여넣기(뼈대)는 운영자용 폴백으로 접어 둔다 — 가족 흐름에 쓰지 않는다.
// 이 화면의 할 일은 로그인 하나다. 설명과 운영자용 「직접 입력」은 접힌 줄에 있다.
import SwiftUI
import FamilyMLSCore
#if canImport(AuthenticationServices)
import AuthenticationServices
#endif

struct LoginView: View {
    @EnvironmentObject private var model: AppModel
    @State private var busy = false
    @State private var failure: String?
    @State private var value = ""
    #if canImport(AuthenticationServices) && canImport(UIKit)
    @State private var session = AccessLoginSession()
    #endif

    private var trimmedValue: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        OnboardingScreen(step: 3, title: Strings.loginTitle, line: Strings.loginStepLine) {
            VStack(spacing: 0) {
                SheetFold(Strings.onboardingMore, testID: "login-about") { Text(Strings.loginStepDetail) }
                // 세션 값을 붙여넣는 길. 숨기지 않되 가족 눈에는 덜 띄게 접어 둔다.
                SheetFold(Strings.loginManualTitle, testID: "login-manual") {
                    Text(Strings.loginManualHint)
                    HandeField(placeholder: Strings.loginField, text: $value, mono: true, secure: true, onSubmit: connect)
                    Button(Strings.loginButton) { connect() }
                        .buttonStyle(.notice(.secondary))
                        .disabled(trimmedValue.isEmpty)
                }
            }
            .padding(.vertical, -10)
        } foot: {
            if let problem { SheetMessage(text: problem) }
            Button(Strings.loginGoogle) { Task { await signIn() } }
                .buttonStyle(.sheet(.primary))
                .disabled(busy || model.relayURL == nil)
                .accessibilityIdentifier("login-google")
            ServerSwitchSection()
        }
    }

    /// 단추 위의 글: 로그인하지 못한 까닭, 없으면 쓰던 중에 이 화면으로 돌아온 까닭(세션 만료).
    private var problem: String? {
        if let failure { return failure }
        if model.relayURL == nil { return Strings.relayNotConfigured }
        return model.lastError == Strings.sessionExpired ? Strings.sessionExpired : nil
    }

    private func connect() {
        let token = trimmedValue
        guard !token.isEmpty else { return }
        model.login(.accessCookie(token))
        value = ""
    }

    @MainActor
    private func signIn() async {
        guard let relayURL = model.relayURL else { failure = Strings.relayNotConfigured; return }
        busy = true
        failure = nil
        defer { busy = false }
        #if canImport(AuthenticationServices) && canImport(UIKit)
        do {
            let credential = try await session.run(relayURL: relayURL)
            model.login(credential)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // 사용자가 시트를 닫았다 — 오류가 아니다.
        } catch {
            failure = Strings.loginFailure(error)
        }
        #else
        failure = Strings.loginFailure(AppLogin.Failure.cannotStart)
        #endif
    }
}
