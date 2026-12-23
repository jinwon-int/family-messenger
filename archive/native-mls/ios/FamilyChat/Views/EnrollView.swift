// 이 기기 등록(§5 E1): 이 기기의 지문을 보이고 승인을 기다린다. 키는 보이지 않는다(지문 · 공개키 hex 만, relay-app §1 과 같다).
// 무엇을 기다리는지는 `AppModel.enrollment.mode` 가 정한다.
// - `sibling`(#574): 릴레이 우편함에 올렸다 — 이미 쓰는 내 기기가 승인 시트에서 같은 번호 · 같은 줄을 맞춰 본다.
// - `operatorFlow`: 등록 정보를 운영자에게 보내고 기다린다.
// - `idTaken`: 이미 쓴 기기 이름이라 기다려도 승인되지 않는다. 지우고 새로 시작하는 것이 주 단추다.
// 지금 문제를 푸는 일이 주 단추, 다음이 그 옆, 나머지는 아래 글자 단추다. 「이름 다시 입력」(#1031 B)은 체인에 오른 적 없는 기기에만 있고,
// 누르면 모델이 `/v2/me` 로 다시 판정한다. 「지우고 새로 시작」은 설정의 「이 기기 지우기」와 같은 확인창 · 같은 일이다.
import SwiftUI
import FamilyMLSCore

struct EnrollView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.hande) private var p
    @State private var confirmRechoose = false
    @State private var confirmWipe = false
    @State private var busy = false
    /// 이름을 다시 입력하지 못하거나 지우지 못한 까닭.
    @State private var failure: String?

    private var mode: SelfService.EnrollMode { model.enrollment.mode }

    var body: some View {
        OnboardingScreen(step: 4, title: Strings.enrollTitle, line: Strings.enrollStepLine) {
            SheetSection(Strings.fingerprintLabel) {
                FingerprintList(groups: FingerprintRows.make(model.fingerprint))
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(Strings.fingerprintLabel)
                    .accessibilityIdentifier("enroll-fingerprint")
                (Text(Strings.deviceIdLabel + " ") + Text(verbatim: model.deviceId).font(.system(.footnote, design: .monospaced)))
                    .font(.subheadline)
                    .foregroundStyle(p.text2)
                    .textSelection(.enabled)
            }
            if mode == .idTaken { WarnBox(text: Strings.enrollIdTakenBody) } else { waiting }
            SheetFold(Strings.onboardingMore, testID: "enroll-about") {
                Text(mode == .sibling ? Strings.enrollSiblingBody : Strings.enrollOperatorBody)
            }
            .padding(.vertical, -10)
        } foot: {
            if let failure { SheetMessage(text: failure) }
            if mode == .idTaken {
                withShare(Button(Strings.wipeConfirmButton) { failure = nil; confirmWipe = true }.accessibilityIdentifier("enroll-wipe"))
                StartMore { checkNow }
            } else {
                withShare(checkNow)
                if model.canRechooseActor {
                    StartMore {
                        Button(Strings.rechooseButton) { failure = nil; confirmRechoose = true }
                            .accessibilityIdentifier("enroll-rechoose")
                    }
                }
            }
        }
        .disabled(busy)
        .confirmationDialog(Strings.rechooseTitle, isPresented: $confirmRechoose, titleVisibility: .visible) {
            Button(Strings.rechooseConfirm, role: .destructive) { run { try await model.rechooseActor() } }
            Button(Strings.close, role: .cancel) {}
        } message: {
            Text(Strings.rechooseWarning(ActorName.of(deviceId: model.deviceId) ?? ""))
        }
        .confirmationDialog(Strings.wipeConfirmTitle, isPresented: $confirmWipe, titleVisibility: .visible) {
            Button(Strings.wipeConfirmButton, role: .destructive) { run { try await model.wipeDevice() } }
            Button(Strings.close, role: .cancel) {}
        } message: {
            Text(Strings.wipeWarning)
        }
    }

    private var checkNow: some View {
        Button(Strings.enrolledButton) { Task { await model.refresh() } }
            .accessibilityIdentifier("enroll-check")
    }

    /// 주 단추와 그 옆의 「등록 정보 공유」.
    private func withShare(_ main: some View) -> some View {
        ButtonPair {
            main.buttonStyle(.sheet(.primary))
        } other: {
            ShareLink(item: model.registrationJSON()) { Text(Strings.shareRegistration) }.buttonStyle(.sheet(.secondary))
        }
    }

    /// 기다리는 줄: 움직임 없는 점 셋과 무엇을 기다리는지. 요청이 끝나는 시각만 적고 남은 시간은 세지 않는다.
    private var waiting: some View {
        HStack(spacing: 12) {
            SeatDots(people: 2, agents: 1, size: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(mode == .sibling ? Strings.enrollWaitingSibling : Strings.enrollWaitingOperator).fontWeight(.semibold)
                if mode == .sibling, let until = model.enrollment.expiresAt {
                    Text(Strings.enrollUntil(until)).font(.subheadline).foregroundStyle(p.text2)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// 확인창에서 고른 일. 되면 모델이 다음 화면으로 옮기고, 안 되면 까닭을 단추 위에 적는다.
    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await work()
            } catch AppModel.RechooseError.unavailable {
                failure = Strings.rechooseUnavailable
            } catch {
                failure = Strings.wipeFailed("\(error)")
            }
        }
    }
}
