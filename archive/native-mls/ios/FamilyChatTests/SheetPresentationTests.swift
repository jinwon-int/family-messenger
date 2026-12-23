// 떠 있는 시트가 앱의 변화를 따르는지 — 시트는 앱 뿌리와 따로 떠 있어서, 뿌리가 바뀌어도 저절로 따라온다고 믿을 수 없다.
import SwiftUI
import UIKit
import XCTest
import FamilyMLSCore
@testable import FamilyChat

@MainActor
final class SheetPresentationTests: XCTestCase {
    /// 설정 시트에서 테마를 고르면 그 시트도 바로 바뀐다. 「시스템」은 걸어 둔 색 체계를 거두는 길이라 앞뒤로 다른 테마를 두고 지나가 본다.
    func testOpenSheetFollowsTheTheme() async throws {
        let rig = ThemeRig()
        let window = try show(ThemedApp(rig: rig))
        defer { close(window) }
        rig.open = true
        try await until("시트가 뜨지 않았다") { rig.seen == .night }

        let systemLight = window.windowScene?.traitCollection.userInterfaceStyle == .light
        for mode in [HandeThemeMode.sun, .day, .auto, .night] {
            rig.mode = mode
            let expected = mode.resolved(systemLight: systemLight).palette
            try await until("시트가 \(mode) 테마를 따라오지 않았다") { rig.seen == expected }
        }
    }

    /// 시트가 떠 있는 동안 방이 열리면(알림을 누름) 시트가 닫혀 그 방이 보인다.
    func testOpeningARoomClosesTheSheet() async throws {
        let deps = AppModel.Dependencies(
            engineFactory: FakeFactory(), stateStore: InMemoryStateStore(),
            messageStore: InMemoryMessageStore(seedRooms: [RoomRecord(room: "family", epoch: 1, revision: 1, haltedReason: nil, displayOrder: 0)]),
            outbox: InMemoryOutboxStore(), cursors: InMemoryCursorStore(),
            identityProvider: { "owner-iphone-abc123" }, expectedDecryptFormat: { 2 }, makeTransport: { _ in InMemoryRelay() })
        let model = AppModel(dependencies: deps)
        let navigator = Navigator()
        let window = try show(ListApp().environmentObject(model).environmentObject(model.localPrefs).environmentObject(navigator))
        defer { close(window) }
        try await until("시트가 뜨지 않았다") { window.rootViewController?.presentedViewController != nil }

        navigator.open("family")
        try await until("방이 열렸는데 시트가 남아 있다") { window.rootViewController?.presentedViewController == nil }
        XCTAssertEqual(navigator.path, ["family"], "시트만 닫힌다")
    }

    // MARK: 무대

    private final class ThemeRig: ObservableObject {
        @Published var mode = HandeThemeMode.night
        @Published var open = false
        /// 시트 안에서 마지막으로 받은 색.
        var seen: HandePalette?
    }

    private struct ThemedApp: View {
        @ObservedObject var rig: ThemeRig
        var body: some View {
            Color.clear
                .sheet(isPresented: $rig.open) { PaletteProbe { rig.seen = $0 } }
                .modifier(HandeThemeHost(mode: rig.mode))
        }
    }

    private struct PaletteProbe: View {
        let seen: (HandePalette) -> Void
        @Environment(\.hande) private var p
        var body: some View {
            Color.clear
                .onAppear { seen(p) }
                .onChange(of: p) { seen($0) }
        }
    }

    private struct ListApp: View {
        @EnvironmentObject private var navigator: Navigator
        var body: some View {
            NavigationStack(path: $navigator.path) { RoomListView(open: .notifications) }
        }
    }

    private func show(_ view: some View) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        return window
    }

    private func close(_ window: UIWindow) {
        window.rootViewController?.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
    }

    private func until(_ failure: String, _ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail(failure)
    }
}
