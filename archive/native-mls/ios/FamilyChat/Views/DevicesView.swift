// 「내 기기」(#574 E5)와 새 기기 승인(E2). 결정은 모두 `AppModel` 과 Core `SelfService` 가 하고, 여기서는 보이고 누르게만 한다.
// 앱에는 기기를 폐기하는 API 가 없어 단추도 없다.
import SwiftUI
import UIKit
import FamilyMLSCore

/// 내 기기: 서버가 아는 내 기기(폐기된 것도)와 승인 담당 바꾸기. 승인을 기다리는 새 기기가 있으면 맨 위에 선다.
struct DevicesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var approving: DeviceCandidate?
    /// 승인 담당을 바꾸는 중인 기기.
    @State private var changing: DeviceID?
    @State private var message: (text: String, failed: Bool)?

    var body: some View {
        let view = model.deviceRoles
        HandeSheet(title: Strings.devicesTitle) {
            ForEach(model.candidates) { candidate in
                CandidateNotice(candidate: candidate) { approving = candidate }
            }
            SheetHint(Text(Strings.devicesHint, strong: Strings.registrarPill))
            if view.devices.isEmpty {
                SheetHint(model.me == nil ? Strings.devicesEmpty : Strings.devicesUnknownRelay)
            } else {
                SheetCard {
                    ForEach(view.devices) { row in
                        DeviceRowView(row: row, title: title(of: row, in: view), changing: changing) { grant in
                            Task { await setRegistrar(row.deviceId, grant: grant) }
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Strings.devicesTitle)
                if view.devices.contains(where: \.lastRegistrar) { SheetHint(Strings.lastRegistrarHint) }
                if !view.canSign { SheetHint(Strings.rolesCannotSign) }
            }
        } foot: {
            if let message {
                SheetFoot { SheetMessage(text: message.text, failed: message.failed) }
            }
        }
        .sheet(item: $approving) { CandidateApprovalView(candidate: $0).environmentObject(model) }
    }

    /// 누구 것인지는 시트 제목이 말하므로 종류만 적는다. 종류를 모르거나 다른 이름의 기기가 섞여 있으면 이름까지.
    private func title(of row: SelfService.DeviceRow, in view: SelfService.RolesView) -> String {
        (row.actor == view.actor ? DeviceKindName.of(row.deviceId) : nil) ?? Strings.senderLabel(device: row.deviceId, names: model.personNames)
    }

    private func setRegistrar(_ target: DeviceID, grant: Bool) async {
        changing = target
        message = nil
        defer { changing = nil }
        do {
            try await model.setRegistrar(target, grant: grant)
            message = (Strings.rolesDone(target, grant: grant), false)
        } catch {
            message = (Strings.selfServiceFailure(error), true)
        }
    }
}

/// 기기 하나: 종류와 표지, 기기 이름, 접힌 지문. 승인 담당으로 지정하거나 해제할 수 있으면 단추가 선다(판정은 `SelfService.rolesActions`).
private struct DeviceRowView: View {
    let row: SelfService.DeviceRow
    let title: String
    let changing: DeviceID?
    let onChange: (Bool) -> Void
    @Environment(\.hande) private var p

    private var active: Bool { row.status == SelfService.statusActive }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // 한 줄에 안 들어가면 단추를 아래로, 아주 큰 글자에서는 모두 위아래로.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    name
                    pills
                    Spacer(minLength: 0)
                    change
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        name
                        pills
                    }
                    change.frame(maxWidth: .infinity, alignment: .trailing)
                }
                VStack(alignment: .leading, spacing: 4) {
                    name
                    pills
                    change
                }
            }
            .frame(minHeight: 30)
            Text(verbatim: row.deviceId)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(p.text)
                .textSelection(.enabled)
            if !row.fingerprint.isEmpty {
                SheetFold(Strings.showFingerprint, testID: "device-fingerprint") {
                    Text(verbatim: SelfService.fingerprintGroups(row.fingerprint))
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheetRule()
    }

    private var name: some View {
        Text(title).font(.callout.weight(.bold)).foregroundStyle(active ? p.text : p.text2)
    }

    @ViewBuilder
    private var pills: some View {
        if row.isSelf { SheetPill(text: Strings.thisDevicePill) }
        if !active { SheetPill(text: Strings.revokedPill, look: .dashed) }
        if row.registrar { SheetPill(text: Strings.registrarPill, look: .filled) }
    }

    @ViewBuilder
    private var change: some View {
        if row.grant || row.release {
            Button { onChange(row.grant) } label: {
                Text(changing == row.deviceId ? Strings.rolesBusy : row.grant ? Strings.grantRegistrar : Strings.releaseRegistrar)
                    .foregroundColor(row.release && changing == nil ? p.warnText : nil)
            }
            .buttonStyle(.notice(.secondary, insetX: 14, wide: false))
            .disabled(changing != nil)
            .accessibilityIdentifier(row.grant ? "device-grant" : "device-release")
        }
    }
}

/// 새 기기 승인. 대충 승인하지 못하게 세 겹을 둔다: 새 기기의 등록 화면과 같은 번호로 여덟 줄을 보이고, 한 줄씩 눌러 표시해야 「승인」이 켜지고,
/// 경고와 「다릅니다」가 늘 보인다. 지문은 **이 기기에서** 공개키로 다시 계산하며(`policy_fingerprint`), 서버 값과 다르면 줄 대신 까닭이 선다.
struct CandidateApprovalView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.hande) private var p
    let candidate: DeviceCandidate
    @State private var rows: [String] = []
    @State private var ticked: Set<Int> = []
    @State private var busy = false
    @State private var message: String?
    @State private var outcome: Outcome?
    @State private var toast: String?

    private enum Outcome { case approved, rejected }

    private var allMatched: Bool { !rows.isEmpty && ticked.count == rows.count }

    var body: some View {
        HandeSheet(title: Strings.candidatesSectionTitle) {
            switch outcome {
            case .approved?: SheetState(title: Strings.approvedTitle(candidate.deviceId), text: Strings.approvedBody)
            case .rejected?: SheetState(title: Strings.rejectedTitle, text: Strings.rejectedBody(candidate.deviceId))
            case nil: compare
            }
        } foot: {
            SheetFoot {
                switch outcome {
                case .approved?:
                    Button(Strings.approveConfirmButton) { dismiss() }.buttonStyle(.sheet(.primary))
                case .rejected?:
                    Button(Strings.copyDiagnosticsButton) {
                        UIPasteboard.general.string = model.diagnosticsReport()
                        toast = Strings.notifyCopied
                    }
                    .buttonStyle(.sheet(.secondary))
                case nil: decide
                }
            }
        }
        .handeToast($toast)
        .onAppear(perform: load)
    }

    @ViewBuilder
    private var compare: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Strings.deviceOwner(candidate.deviceId, names: model.personNames)).bold()
                + Text(" ")
                + Text(verbatim: candidate.deviceId).font(.system(.footnote, design: .monospaced))
            Text(Strings.candidateTimes(created: Date(timeIntervalSince1970: TimeInterval(candidate.createdAt)),
                                        expires: Date(timeIntervalSince1970: TimeInterval(candidate.expiresAt))))
                .font(.subheadline)
                .foregroundStyle(p.text2)
        }
        .accessibilityElement(children: .combine)
        if !rows.isEmpty {
            HStack(alignment: .lastTextBaseline, spacing: 12) {
                Text(Strings.approveCompareTitle)
                    .fontWeight(.semibold)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(allMatched ? Strings.approveAllMatched : Strings.approveProgress(ticked.count, of: rows.count))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(p.text2)
                    .accessibilityIdentifier("approve-progress")
            }
            FingerprintList(groups: rows, ticked: $ticked, disabled: busy)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Strings.candidateFingerprintLabel)
                .accessibilityIdentifier("approve-fingerprint")
        }
    }

    /// 경고는 밀리는 본문이 아니라 단추 위에 둔다. 그래야 「다릅니다」와 함께 늘 보인다.
    @ViewBuilder
    private var decide: some View {
        WarnBox(text: Strings.approveWarning)
        if let message { SheetMessage(text: message) }
        // 지문을 계산하지 못했으면 맞출 줄이 없다. 단추는 꺼진 채 이름만 보인다.
        let short = !rows.isEmpty && !allMatched
        Button(busy ? Strings.candidateApproving : short ? Strings.approveDisabled(rows.count) : Strings.approveButton) { Task { await approve() } }
            .buttonStyle(.sheet(.primary))
            .disabled(!allMatched || busy)
            .accessibilityLabel(busy ? Strings.candidateApproving : short ? Strings.approveDisabledAccessibility(rows.count) : Strings.approveButton)
            .accessibilityIdentifier("approve-accept")
        ButtonPair(even: true) {
            Button(Strings.approveMismatchButton) { reject() }
                .buttonStyle(.sheet(.danger))
                .accessibilityIdentifier("approve-reject")
        } other: {
            Button(Strings.approveLaterButton) { dismiss() }
                .buttonStyle(.sheet(.secondary))
                .accessibilityIdentifier("approve-later")
        }
        .disabled(busy)
    }

    private func load() {
        do { rows = FingerprintRows.make(try model.candidateFingerprint(candidate.deviceId)) }
        catch { message = Strings.selfServiceFailure(error) }
    }

    private func approve() async {
        guard allMatched else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            _ = try await model.approveCandidate(candidate.deviceId)
            outcome = .approved
        } catch {
            message = Strings.selfServiceFailure(error)
        }
    }

    /// 「다릅니다」: 승인하지 않고, 이번 실행에서는 이 기기를 다시 묻지 않는다.
    private func reject() {
        model.dismissCandidate(candidate.deviceId)
        outcome = .rejected
    }
}
