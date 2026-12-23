// 서버 찾기(#584 PR 2, Matrix 홈서버 방식): 주소 입력 → 탐색(`.well-known/hande` → `/v2/health`) → 이름과 주소 확인 → 「이 서버로 계속」 → 이름 · 로그인.
// 판정은 Core `ServerDiscoverer`(순수), 상태는 AppModel(`serverCandidate` · `discovering` · `lastError`)이고 이 화면은 얇다. 빌드 기본값(`FC_RELAY_URL`)이 있으면 미리 채운다.
// App Store 가이드라인 4.2(#584 PR 4): 서버 주소가 없는 사람도 이 앱이 무엇인지 알 수 있게, 제목 밑의 한 줄과 맨 아래의 안내서 · 개인정보처리방침 링크를 늘 보인다.
// QR 스캔은 없다(카메라 권한이 없다). 웹 설정 화면의 `hande://server?url=…` 링크를 붙여넣거나 열면(onOpenURL, CFBundleURLTypes `hande`) 같은 길로 탐색한다.
// TODO(#584 후속): 카메라 권한과 함께 DataScannerViewController.
import SwiftUI
import FamilyMLSCore

struct ServerSelectView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.hande) private var p
    @State private var input = ""

    private var trimmed: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        OnboardingScreen(step: 1, title: Strings.serverStepTitle, line: Strings.serverDeclaration) {
            SheetField(label: Strings.serverAddressLabel, placeholder: Strings.serverAddressPlaceholder, text: $input,
                       problem: model.lastError, mono: true, keyboard: .URL, contentType: .URL, testID: "server-input", onSubmit: find)
            SheetFold(Strings.serverAddressHint, testID: "server-about") { Text(Strings.serverAddressDetail) }
                .padding(.vertical, -10)
            if let found = model.serverCandidate { card(found) }
        } foot: {
            if let found = model.serverCandidate {
                Button(Strings.serverContinue) { Task { await model.selectServer(found) } }
                    .buttonStyle(.sheet(.primary))
                    .accessibilityIdentifier("server-continue")
            } else {
                Button(model.discovering ? Strings.serverSearching : Strings.serverFind) { find() }
                    .buttonStyle(.sheet(.primary))
                    .disabled(model.discovering || trimmed.isEmpty)
                    .accessibilityIdentifier("server-find")
            }
            StartMore {
                Link(Strings.serverHelp, destination: PolicyLinks.site)
                Link(Strings.privacyPolicy, destination: PolicyLinks.privacy)
            }
        }
        .onAppear {
            if input.isEmpty, let prefill = model.defaultRelayURL { input = prefill.absoluteString }
        }
        .onOpenURL { url in
            guard let link = ServerDiscovery.serverLink(url.absoluteString) else { return }
            input = link
            find()
        }
    }

    /// 찾은 서버. 이름과 주소를 눈으로 확인한 뒤 「이 서버로 계속」을 누른다.
    private func card(_ found: ServerInfo) -> some View {
        SheetCard {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(found.name ?? Strings.serverNoName).font(.callout.weight(.semibold))
                    Text(verbatim: found.baseURL.host ?? found.baseURL.absoluteString)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(p.text2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(Strings.serverFound).font(.subheadline).foregroundStyle(p.text2)
            }
            .padding(.vertical, 12)
            .sheetRule()
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("server-found")
    }

    private func find() {
        let raw = input
        Task { await model.discoverServer(raw) }
    }
}

/// 이름 · 로그인 화면의 맨 아래 줄: 지금 서버와 「다른 서버 선택」(#584). 빌드 기본 서버가 저절로 잡힌 설치가 다른 서버로 가는 길이다.
/// 설정의 「서버 바꾸기」와 같은 `AppModel.changeServer`.
struct ServerSwitchSection: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.hande) private var p

    var body: some View {
        if let server = model.server {
            StartMore {
                Text(Strings.serverCurrentLine(server.displayName)).font(.subheadline).foregroundStyle(p.text2)
                Button(Strings.serverOther) { Task { await model.changeServer() } }
                    .accessibilityIdentifier("server-other")
            }
        }
    }
}
