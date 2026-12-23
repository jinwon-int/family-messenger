// 멈춘 방(§9-4 상태줄 "정지 이유"): 방마다 무엇이 일어났는지, 다음에 할 일, 할 수 있는 일(다시 참여 준비 · 운영자에게 알리기 · 목록에서 지우기).
// 정지 사유를 사용자가 지우는 버튼은 없다 — 해제는 `AppModel.prepareRejoin`(상태 폐기 + 재초대 대기) 하나다.
// 내보내졌거나 닫힌 방은 「목록에서 지우기」(`AppModel.forgetRoom`, #389)로 이 기기에서 방 자체를 잊을 수 있다.
import SwiftUI
import UIKit
import FamilyMLSCore

/// 목록 위의 띠: 멈춘 방이 있다는 말 한 줄. 「자세히」가 멈춘 방 시트를 연다.
struct HaltedBanner: View {
    let reason: String
    @State private var showDetails = false

    var body: some View {
        HandeStrip(title: Strings.haltedTitle, text: Strings.haltBannerBody(reason), more: { showDetails = true })
            .sheet(isPresented: $showDetails) { HaltedRoomsView() }
    }
}

/// 멈춘 방 시트. 위에는 이 기기에 무슨 일이 있는지, 그 아래에 방마다 카드 한 장.
struct HaltedRoomsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showSettings = false
    @State private var toast: String?

    var body: some View {
        let rooms = model.haltedRooms
        HandeSheet(title: Strings.haltedRoomsTitle) {
            if rooms.isEmpty {
                // 모든 방의 「다시 참여 준비」가 끝났다(또는 목록에서 지웠다).
                SheetHint(Strings.rejoinPrepareDone)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Strings.haltedTitle).fontWeight(.bold)
                    SheetHint(Strings.haltedDeviceHint)
                }
                ForEach(rooms, id: \.room) { record in
                    HaltedRoomCard(room: record.room, reason: record.haltedReason ?? "", name: model.personNames.roomLabel(record.room))
                }
            }
        } foot: {
            if let first = rooms.first {
                SheetFoot {
                    Button(Strings.notifyCopyLogs) { copyReport(first) }
                        .buttonStyle(.sheet(.primary))
                        .accessibilityIdentifier("halted-copy-report")
                    Button(Strings.lockPreviewOpenSettings) { showSettings = true }
                        .buttonStyle(.sheet(.secondary))
                        .accessibilityIdentifier("halted-open-settings")
                }
            }
        }
        .handeToast($toast)
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(model) }
    }

    /// 첫 정지 방의 보고(방·기기 ID·사유 토큰·시각 — 키 없음)를 클립보드로.
    private func copyReport(_ record: RoomRecord) {
        UIPasteboard.general.string = Strings.haltReport(room: record.room, device: model.deviceId, reason: record.haltedReason ?? "")
        toast = Strings.notifyCopied
    }
}

/// 멈춘 방 한 장: 방 이름 · 까닭 · 다음 할 일 · 할 수 있는 일.
private struct HaltedRoomCard: View {
    let room: RoomID
    let reason: String
    let name: String
    @Environment(\.hande) private var p

    var body: some View {
        let guidance = Strings.haltGuidance(reason)
        VStack(alignment: .leading, spacing: 6) {
            Text(name).font(.callout.weight(.bold)).foregroundStyle(p.text)
            Group {
                Text(guidance.what)
                Text(reason == SyncHaltReason.roomClosed ? Strings.roomClosedBody : guidance.next)
            }
            .font(.subheadline)
            .foregroundStyle(p.text2)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            HaltActions(room: room, reason: reason).padding(.top, 6)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .handeCard(fill: p.group)
    }
}

/// 멈춘 방의 띠(방 머리 바로 아래): 까닭 한 줄. 다음 할 일 · 까닭 코드 · 할 수 있는 일은 「자세히」 안에 있다.
struct HaltedStrip: View {
    let room: RoomID
    let reason: String
    /// 「목록에서 지우기」 뒤 — 방 화면을 닫는다.
    let onForgotten: () -> Void
    @State private var open: Bool
    @Environment(\.hande) private var p

    /// `open`: 「자세히」를 펼친 채로 그린다(장면 촬영).
    init(room: RoomID, reason: String, open: Bool = false, onForgotten: @escaping () -> Void) {
        self.room = room
        self.reason = reason
        self.onForgotten = onForgotten
        _open = State(initialValue: open)
    }

    var body: some View {
        HandeStrip(title: Strings.haltedTitle, text: Strings.haltBannerBody(reason), open: $open) {
            VStack(alignment: .leading, spacing: 8) {
                Text(Strings.haltGuidance(reason).next)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(Strings.haltedReasonLabel): \(reason)").font(.system(.footnote, design: .monospaced))
                HaltActions(room: room, reason: reason, onForgotten: onForgotten)
            }
            .foregroundStyle(p.text2)
        }
    }
}

/// 멈춘 방의 입력줄: 쓸 수 없다는 말만 남은 점선 칸.
struct HaltedComposer: View {
    @Environment(\.hande) private var p

    var body: some View {
        let face = p.buttonFace(.secondary, pressed: false, enabled: false)
        Text(Strings.composerHalted)
            .font(.callout)
            .foregroundStyle(face.text)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 23).strokeBorder(face.stroke, style: face.strokeStyle))
            .padding(10)
    }
}

/// 운영자가 닫은 방의 입력줄 자리: 무슨 일인지와 할 수 있는 일.
struct ClosedRoomNote: View {
    let room: RoomID
    let onForgotten: () -> Void
    @Environment(\.hande) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Strings.roomClosedTitle).font(.callout.weight(.bold)).foregroundStyle(p.text)
                Text(Strings.roomClosedBody).font(.subheadline).foregroundStyle(p.text2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            HaltActions(room: room, reason: SyncHaltReason.roomClosed, onForgotten: onForgotten)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 멈춘 방에서 할 수 있는 일: 다시 참여 준비 · 운영자에게 알리기(공유) · 목록에서 지우기. 되돌릴 수 없는 둘은 한 번 더 묻는다.
/// 사유 토큰은 보고 본문에 들어간다. 방 화면과 멈춘 방 목록이 같이 쓴다.
struct HaltActions: View {
    @EnvironmentObject private var model: AppModel
    let room: RoomID
    let reason: String
    /// 정지 목록은 목록에서 빠지는 것으로 충분하다.
    var onForgotten: () -> Void = {}
    @State private var confirmRejoin = false
    @State private var confirmForget = false
    @State private var busy = false
    @State private var message: String?
    @Environment(\.hande) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let message {
                Text(message).font(.footnote).foregroundStyle(p.warnText).fixedSize(horizontal: false, vertical: true)
            }
            WrapLayout(spacing: 8) {
                if Strings.haltGuidance(reason).canPrepareRejoin {
                    Button(Strings.rejoinPrepareTitle) { confirmRejoin = true }.disabled(busy)
                }
                ShareLink(item: Strings.haltReport(room: room, device: model.deviceId, reason: reason)) { Text(Strings.reportToOperator) }
                if AppModel.canForget(reason: reason) {
                    Button(Strings.forgetRoomTitle) { confirmForget = true }.disabled(busy)
                }
            }
            .buttonStyle(RowButtonStyle())
        }
        .confirmationDialog(Strings.forgetRoomTitle, isPresented: $confirmForget, titleVisibility: .visible) {
            Button(Strings.forgetRoomTitle, role: .destructive) { Task { await forget() } }
            Button(Strings.close, role: .cancel) {}
        } message: {
            Text(Strings.forgetRoomConfirm)
        }
        .confirmationDialog(Strings.rejoinPrepareTitle, isPresented: $confirmRejoin, titleVisibility: .visible) {
            Button(Strings.rejoinPrepareTitle, role: .destructive) { Task { await prepare() } }
            Button(Strings.close, role: .cancel) {}
        } message: {
            Text(Strings.rejoinPrepareConfirm)
        }
    }

    private func forget() async {
        busy = true
        defer { busy = false }
        do {
            try await model.forgetRoom(room: room)
            onForgotten()
        } catch {
            message = Strings.forgetRoomFailed("\(error)")
        }
    }

    private func prepare() async {
        busy = true
        defer { busy = false }
        do {
            switch try await model.prepareRejoin(room: room) {
            case .prepared: message = Strings.rejoinPrepareDone
            case .preparedWithoutPublish: message = Strings.rejoinPublishFailed
            }
        } catch AppModel.RejoinError.unsupported {
            message = Strings.haltedUnsupportedRecovery
        } catch {
            message = Strings.rejoinPrepareFailed("\(error)")
        }
    }
}
