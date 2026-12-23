// §12-E 대화방 참여 요청 = 이 기기의 키 패키지를 방에 게시(`AppModel.requestJoin`). 초대는 운영자 기기(relay-app
// '초대')가 하므로 이 화면은 요청까지만 한다.
import SwiftUI
import FamilyMLSCore

struct JoinRequestView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var room: String = ""
    @State private var busy = false
    @State private var message: String?

    private var trimmedRoom: String { room.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HandeSheet(title: Strings.joinTitle) {
            SheetField(label: Strings.joinField, placeholder: Strings.joinPlaceholder, text: $room, hint: Strings.joinHint, testID: "join-room")
                .disabled(busy)
            SheetFold(Strings.joinMoreTitle, testID: "join-more") { Text(Strings.joinMore) }
        } foot: {
            SheetFoot {
                if let message { SheetMessage(text: message) }
                Button(busy ? Strings.joinBusy : Strings.joinButton) { Task { await request() } }
                    .buttonStyle(.sheet(.primary))
                    .disabled(busy || trimmedRoom.isEmpty)
                    .accessibilityIdentifier("join-submit")
            }
        }
        .onAppear { if room.isEmpty { room = model.defaultRoom } }
    }

    private func request() async {
        busy = true
        message = nil
        defer { busy = false }
        do {
            try await model.requestJoin(room: trimmedRoom)
            dismiss()
        } catch {
            message = Strings.joinFailed("\(error)")
        }
    }
}
