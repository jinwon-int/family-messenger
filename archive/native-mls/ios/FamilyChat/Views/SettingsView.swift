// §9-5 설정. 순서는 자주 쓰는 것부터: 이름(#1077) → 화면 → 알림(§12-D) → 기기(#574 · #584) → 계정 → 정보. 되돌릴 수 없는 「이 기기 지우기」는 기기 칸의 맨 끝에 있다.
import SwiftUI
import UIKit
import FamilyMLSCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.hande) private var p
    @Environment(\.dynamicTypeSize) private var typeSize
    /// 테마(`RootView` 가 같은 키를 읽어 앱 전체를 칠한다).
    @AppStorage(HandeThemeMode.storageKey) private var themeRaw = HandeThemeMode.night.rawValue
    /// 대화를 읽을 때 ↑/↓ 한 번의 이동(`RoomView` 가 같은 키를 읽는다).
    @AppStorage(HardwareKeys.ArrowScrollStep.storageKey) private var arrowStepRaw = HardwareKeys.ArrowScrollStep.standard.rawValue
    @State private var panel: Panel?
    @State private var toast: String?
    /// 잠금화면 경고를 이 화면에서만 접었다(목록 위의 띠는 `RootView` 가 따로 닫는다).
    @State private var lockWarningLater = false
    @State private var confirmServerChange = false
    @State private var changingServer = false
    @State private var confirmWipe = false
    @State private var wiping = false
    @State private var wipeFailure: String?

    /// 설정 위에 뜨는 시트.
    private enum Panel: Identifiable {
        /// 이름 바꾸기. `bot` 이 없으면 내 이름, 있으면 내가 주인인 그 에이전트의 이름.
        case rename(bot: String?)
        case devices

        var id: String {
            switch self {
            case .rename(let bot): return "rename:\(bot ?? "")"
            case .devices: return "devices"
            }
        }
    }

    var body: some View {
        HandeSheet(title: Strings.settingsTitle) {
            VStack(alignment: .leading, spacing: 24) {
                names
                screen
                notifications
                device
                account
                about
            }
        }
        .handeToast($toast)
        .task { await model.refreshLockScreenPreview() }
        .sheet(item: $panel) { panel in
            Group {
                switch panel {
                case .rename(let bot): NicknameView(bot: bot) { toast = $0 }
                case .devices: DevicesView()
                }
            }
            .environmentObject(model)
        }
        .confirmationDialog(Strings.serverChange, isPresented: $confirmServerChange, titleVisibility: .visible) {
            Button(Strings.serverChangeConfirm, role: .destructive) { Task { await changeServer() } }
            Button(Strings.close, role: .cancel) {}
        } message: {
            Text(Strings.serverChangeWarning)
        }
        .confirmationDialog(Strings.wipeConfirmTitle, isPresented: $confirmWipe, titleVisibility: .visible) {
            Button(Strings.wipeConfirmButton, role: .destructive) { Task { await wipe() } }
            Button(Strings.close, role: .cancel) {}
        } message: {
            Text(Strings.wipeWarning)
        }
    }

    // MARK: 이름

    /// 내 이름과 내가 주인인 에이전트(릴레이 `owners`, #1077 v1.1). 서버가 이름 바꾸기를 모르면(404) 단추 대신 그렇다는 안내가 선다.
    @ViewBuilder
    private var names: some View {
        let mine = model.myName
        let bots = model.myBots
        if mine != nil || !bots.isEmpty {
            SheetSection(mine == nil ? Strings.myBotsSection : Strings.myNameSection) {
                SheetCard {
                    if let mine {
                        SheetRow {
                            SheetWho(agent: false, name: mine).accessibilityIdentifier("settings-nickname-current")
                        } aside: {
                            if !model.nicknamesUnsupported {
                                textButton(Strings.nicknameEdit, reads: Strings.nicknameTitle, id: "settings-nickname-edit") { panel = .rename(bot: nil) }
                            }
                        }
                    }
                    ForEach(bots, id: \.self) { actor in
                        SheetRow {
                            SheetWho(agent: true, name: model.botName(actor)).accessibilityIdentifier("settings-bot-name-\(actor)")
                        } aside: {
                            textButton(Strings.nicknameEdit, reads: Strings.botNicknameTitle(PersonNames.botDefaultName(actor)), id: "settings-bot-edit-\(actor)") {
                                panel = .rename(bot: actor)
                            }
                        }
                    }
                }
                SheetHint(model.nicknamesUnsupported ? Strings.nicknameRowUnsupported : bots.isEmpty ? Strings.nicknameRowHint : Strings.myBotsHint)
            }
        }
    }

    // MARK: 화면

    private var screen: some View {
        let theme = Binding(get: { HandeThemeMode.from(themeRaw) }, set: { themeRaw = $0.rawValue })
        let step = HardwareKeys.ArrowScrollStep.from(arrowStepRaw)
        return SheetSection(Strings.themeSection) {
            ThemePicker(picked: theme)
            SheetHint(Strings.themeModeHint(theme.wrappedValue))
            // 하드웨어 키보드로 대화를 읽을 때(오너 2026-11-11: 말풍선 하나씩은 너무 많이 움직였다).
            SheetCard {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Strings.arrowStepLabel).font(.callout).foregroundStyle(p.text)
                    arrowSteps(step)
                    Text(Strings.arrowStepHint(step)).font(.subheadline).foregroundStyle(p.text2)
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .sheetRule()
            }
        }
    }

    private func arrowSteps(_ current: HardwareKeys.ArrowScrollStep) -> some View {
        RadioGrid {
            ForEach(HardwareKeys.ArrowScrollStep.allCases, id: \.self) { step in
                Button { arrowStepRaw = step.rawValue } label: {
                    RadioLabel(text: Strings.arrowStepChip(step), picked: step == current)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(step == current ? .isSelected : [])
                .accessibilityIdentifier("settings-arrow-step-\(step.rawValue)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Strings.arrowStepLabel)
        .accessibilityIdentifier("settings-arrow-step")
    }

    // MARK: 알림

    /// #520: 미리보기가 「항상」이면 잠금화면에 본문이 보인다. 값 아래에 경고 카드가 서고, 고치는 곳은 iPhone 의 설정 앱이다.
    private var notifications: some View {
        let exposed = model.lockScreenPreview.needsWarning
        return SheetSection(Strings.notifications) {
            SheetCard {
                SheetRow { SheetWords(title: Strings.pushLabel) } aside: { value(Self.describe(model.pushStatus)) }
                    .accessibilityElement(children: .combine)
                SheetRow { SheetWords(title: Strings.lockPreviewLabel) } aside: {
                    value(Strings.lockPreviewShort(model.lockScreenPreview), warns: exposed).accessibilityLabel(Strings.lockPreview(model.lockScreenPreview))
                }
                .accessibilityElement(children: .combine)
            }
            if exposed && !lockWarningLater {
                NoticeCard(title: Strings.lockPreviewWarningTitle, text: Strings.lockPreviewWarningBodyShort, failed: true) {
                    ButtonPair {
                        Button(Strings.lockPreviewOpenSettings) { LockPreviewWarningBanner.openNotificationSettings() }
                            .buttonStyle(.notice(.primary))
                            .accessibilityIdentifier("settings-lock-preview-open")
                    } other: {
                        Button(Strings.lockPreviewLater) { lockWarningLater = true }.buttonStyle(.notice(.secondary))
                    }
                }
            }
        }
    }

    // MARK: 기기

    private var device: some View {
        SheetSection(Strings.settingsDevice) {
            SheetCard {
                SheetRow {
                    SheetWords(title: Strings.devicesTitle, sub: model.candidates.isEmpty ? nil : Strings.devicesWaiting)
                } aside: {
                    textButton(Strings.open, reads: Strings.openLabel(Strings.devicesTitle), id: "settings-devices") { panel = .devices }
                }
                // #616: 내 다른 기기가 빠진 방을 주기로 다시 찾아 초대한다(기본 켜짐).
                Toggle(isOn: Binding(get: { model.siblingRescanEnabled }, set: { model.setSiblingRescanEnabled($0) })) {
                    SheetWords(title: Strings.siblingRescanTitle, sub: Strings.siblingRescanHint).padding(.vertical, 8)
                }
                .toggleStyle(CheckRowStyle())
                .accessibilityIdentifier("settings-sibling-rescan")
                .sheetRule()
                SheetRow { SheetWords(title: Strings.deviceIdLabel, code: model.deviceId) } aside: {
                    textButton(Strings.copyAction, reads: "\(Strings.deviceIdLabel) \(Strings.copyAction)", id: "settings-copy-device-id") {
                        UIPasteboard.general.string = model.deviceId
                        toast = Strings.notifyCopied
                    }
                }
                // #584: 로그아웃하고 서버 고르는 화면으로 간다. 이 서버의 대화와 키는 서버별로 남는다.
                SheetRow {
                    SheetWords(title: Strings.serverSection, sub: model.server?.name, code: model.server.map { $0.baseURL.host ?? $0.baseURL.absoluteString })
                } aside: {
                    textButton(Strings.serverChangeShort, reads: Strings.serverChange, id: "settings-change-server") { confirmServerChange = true }
                        .disabled(changingServer)
                }
                SheetRow { SheetWords(title: Strings.wipeTitle, sub: Strings.wipeDangerBody) } aside: {
                    textButton(Strings.wipeShort, reads: Strings.wipeTitle, id: "settings-wipe-device", danger: true) { confirmWipe = true }
                        .disabled(wiping)
                }
            }
            if let wipeFailure { SheetMessage(text: wipeFailure) }
            SheetFold(Strings.operatorInfo, testID: "settings-operator-info") {
                fact(Strings.fingerprintLabel, SelfService.fingerprintGroups(model.fingerprint), mono: true)
                fact(Strings.lobbyKeysLabel, Strings.lobbyKeys(model.lobbyLive))
                Text(Strings.lobbyHintPlain)
            }
        }
    }

    // MARK: 계정 · 정보

    /// 로그아웃은 세션만 지운다. 암호화 상태는 남아 다시 로그인하면 같은 기기로 이어진다.
    private var account: some View {
        SheetSection(Strings.settingsAccount) {
            SheetCard {
                Button {
                    dismiss()
                    _ = model.logout()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Strings.logout).font(.callout.weight(.semibold)).foregroundStyle(p.agentText)
                        Text(Strings.logoutHintPlain).font(.subheadline).foregroundStyle(p.text2)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("settings-logout")
                .sheetRule()
            }
        }
    }

    /// 정책 링크는 심사 요건이다(#584 PR 4, App Store 5.1.1(v) · Play 정책). Safari 로 연다.
    private var about: some View {
        SheetSection(Strings.settingsAbout) {
            SheetCard {
                SheetRow { SheetWords(title: Strings.privacyPolicy) } aside: {
                    link(to: PolicyLinks.privacy, reads: Strings.openLabel(Strings.privacyPolicy), id: "settings-privacy")
                }
                SheetRow { SheetWords(title: Strings.deleteDataGuide) } aside: {
                    link(to: PolicyLinks.deleteAccount, reads: Strings.openLabel(Strings.deleteAccount), id: "settings-delete-account")
                }
                SheetRow { SheetWords(title: Strings.versionShort) } aside: {
                    Text(Self.appVersionLine(.main))
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(p.text2)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: 조각

    private func textButton(_ title: String, reads label: String, id: String, danger: Bool = false, _ action: @escaping () -> Void) -> some View {
        rowEnd(Button(title, action: action), reads: label, id: id, danger: danger)
    }

    private func link(to destination: URL, reads label: String, id: String) -> some View {
        rowEnd(Link(Strings.open, destination: destination), reads: label, id: id)
    }

    /// 줄 끝의 글자 단추. 아주 큰 글자에서는 말 아래에 서므로, 단추의 안쪽 여백만큼 당겨 위의 말과 줄을 맞춘다.
    private func rowEnd(_ control: some View, reads label: String, id: String, danger: Bool = false) -> some View {
        control
            .buttonStyle(TextButtonStyle(danger: danger))
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
            .padding(.leading, typeSize.isAccessibilitySize ? -10 : 0)
    }

    private func value(_ text: String, warns: Bool = false) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(warns ? p.warnText : p.text2)
            .padding(.vertical, 8)
    }

    private func fact(_ title: String, _ text: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
            Text(verbatim: text)
                .font(mono ? .system(.footnote, design: .monospaced) : .subheadline)
                .foregroundStyle(p.text)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: 동작

    private func changeServer() async {
        changingServer = true
        defer { changingServer = false }
        await model.changeServer()
        dismiss()
    }

    private func wipe() async {
        wiping = true
        wipeFailure = nil
        defer { wiping = false }
        do {
            try await model.wipeDevice()
            dismiss()
        } catch {
            wipeFailure = Strings.wipeFailed("\(error)")
        }
    }

    /// `CFBundleShortVersionString (CFBundleVersion)` — 둘 다 없으면 "?"(무서명 로컬 빌드).
    static func appVersionLine(_ bundle: Bundle) -> String {
        Strings.appVersion(bundle.familyChatValue("CFBundleShortVersionString") ?? "?",
                           bundle.familyChatValue("CFBundleVersion") ?? "?")
    }

    static func describe(_ status: PushRegistrar.Status) -> String {
        switch status {
        case .off: return Strings.pushOff
        case .unavailable(let reason): return reason
        case .waitingForToken: return Strings.pushWaiting
        case .registered: return Strings.pushRegistered
        case .failed(let reason): return Strings.pushFailed(reason)
        }
    }
}

/// 목록 위의 띠(#520): 잠금화면에 메시지 본문이 보이는 설정이면 알린다. 「나중에」는 이번 실행에서만 닫는다.
struct LockPreviewWarningBanner: View {
    let onDismiss: () -> Void

    var body: some View {
        HandeStrip(title: Strings.lockPreviewWarningTitle, text: Strings.lockPreviewWarningBody, actions: {
            HStack(spacing: 4) {
                Button(Strings.lockPreviewOpenSettings) { Self.openNotificationSettings() }
                Button(Strings.lockPreviewLater, action: onDismiss)
            }
            .buttonStyle(TextButtonStyle())
            .padding(.leading, -10)   // 글자 단추의 안쪽 여백만큼 당겨 위의 글과 줄을 맞춘다.
        })
    }

    /// 이 앱의 알림 설정 화면(iOS 16+). 열 수 없으면 아무것도 하지 않는다.
    @MainActor
    static func openNotificationSettings() {
        guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
