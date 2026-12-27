// 방 머리와 「밀어서 뒤로」 확인 화면(DEBUG 전용, 실행 인자 `-roomHeadHarness`, #1257). 앱과 같은 `NavigationStack` · `Navigator` 로 실제
// `RoomView` 를 연다(FamilyChatUITests/RoomHeadUITests). 글이 없는 방이라 네트워크도 저장소도 쓰지 않는다.
#if DEBUG
import SwiftUI
import FamilyMLSCore

struct RoomHeadHarness: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var navigator = Navigator()

    var body: some View {
        NavigationStack(path: $navigator.path) {
            Button("harness-open") { navigator.open("harness") }
                .accessibilityIdentifier("harness-open")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: RoomID.self) { RoomView(room: $0).id($0) }
        }
        .environmentObject(navigator)
        .environmentObject(model.localPrefs)
    }
}
#endif
