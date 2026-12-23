// §12-E 방 만들기: 이 기기에 로컬 그룹을 만든다(`AppModel.createRoom`). 릴레이의 방은 첫 초대 commit 이 만든다(relay-app §2).
import SwiftUI
import FamilyMLSCore

/// 대화방 ID 규칙(relay-app 과 같은 결): 영문 소문자·숫자로 시작, 소문자·숫자·하이픈 최대 48자.
enum RoomName {
    static func isValid(_ room: String) -> Bool {
        guard (1...48).contains(room.count), let first = room.unicodeScalars.first,
              ("a"..."z").contains(first) || ("0"..."9").contains(first) else { return false }
        return room.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
    }
}

struct CreateRoomView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var room = ""
    @State private var busy = false
    @State private var message: String?

    private var trimmed: String { room.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    var body: some View {
        HandeSheet(title: Strings.createSheetTitle) {
            SheetField(label: Strings.joinField, placeholder: Strings.joinPlaceholder, text: $room, hint: Strings.createHint, testID: "create-room")
                .disabled(busy)
            SheetHint(Strings.createMore)
        } foot: {
            SheetFoot {
                if let message { SheetMessage(text: message) }
                Button(busy ? Strings.createBusy : Strings.createButton) { Task { await create() } }
                    .buttonStyle(.sheet(.primary))
                    .disabled(busy || trimmed.isEmpty || !model.canRequestJoin)
                    .accessibilityIdentifier("create-submit")
            }
        }
    }

    private func create() async {
        guard RoomName.isValid(trimmed) else { message = Strings.roomIdInvalid; return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            try await model.createRoom(room: trimmed)
            dismiss()
        } catch {
            message = Strings.membershipFailure(error)
        }
    }
}
