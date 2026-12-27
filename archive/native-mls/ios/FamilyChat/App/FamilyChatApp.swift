// 한데(코드명 FamilyChat) iOS(독자 E2EE) — 앱 진입점. 파이널라이저 소유(CONTRACTS.md §0). 화면 정보구조는 #271 §9.
// #584: 첫 화면은 서버 선택(`.needsServer`, ServerSelectView) — 저장된 선택도 빌드 기본값도 없을 때. 읽음 위치·방 순서(`LocalPrefs`)는
// 모델이 서버 스코프별로 소유한다(`model.localPrefs`).
// 의존성은 `Dependencies.live()`(L1 파일 저장소 + L3 릴레이 동기화 + ios-ffi 엔진, LiveDependencies.swift).
// 화면이 떠 있는 동안 4초 포그라운드 폴링(CONTRACTS §2.2), 백그라운드 wake 는 푸시(§12-D, NSE).
// 모델은 AppDelegate 가 소유한다 — APNs 토큰·알림 콜백이 UIKit 델리게이트로만 오기 때문(AppDelegate.swift).
import SwiftUI
import UIKit
import FamilyMLSCore

@main
struct FamilyChatApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            // 밀어서 답장 재현 화면(UI 테스트 전용 실행 인자) — 모델 부트스트랩·폴링 없이 행만 그린다.
            if ProcessInfo.processInfo.arguments.contains("-swipeReplyHarness") {
                SwipeReplyHarness()
            } else if ProcessInfo.processInfo.arguments.contains("-photoViewerHarness") {
                // 사진 보기 재현 화면(#844) — 모델은 넘기기만 하고 부트스트랩하지 않는다(폴링 없음 = 아무것도 알리지 않는 모델).
                PhotoViewerHarness().environmentObject(appDelegate.model)
            } else if ProcessInfo.processInfo.arguments.contains("-roomHeadHarness") {
                // 방 머리와 「밀어서 뒤로」 확인 화면(#1257) — 실제 `RoomView` 를 실제 경로로 연다. 모델은 부트스트랩하지 않는다.
                RoomHeadHarness().environmentObject(appDelegate.model)
            } else {
                mainRoot
            }
            #else
            mainRoot
            #endif
        }
    }

    private var mainRoot: some View {
            RootView()
                .environmentObject(appDelegate.model)
                .task {
                    // 하드웨어 키보드 단축키(웹 한데 동등성): GameController 키 변화를 화면들에 넘긴다(ConversationSupport `HardwareKeyRouter`).
                    HardwareKeyRouter.shared.start()
                    // #520: 첫 활성화는 scenePhase 변화가 없어 여기서 읽는다(전면 복귀는 foregrounded 가 다시 읽는다).
                    await appDelegate.model.refreshLockScreenPreview()
                    await appDelegate.model.bootstrap()
                    // #643: 공유 시트에서 맡겨 둔 글·첨부(알림을 누르지 않고 앱을 연 경우도 여기서 보낸다).
                    await appDelegate.model.deliverPendingShares()
                    await appDelegate.model.runForeground()
                }
                // 전면 복귀(#380 로비 보충 시점) — 첫 활성화는 bootstrap 뒤 첫 바퀴가 맡는다(lobbyCheckDue 초기값 true).
                // #701: 백그라운드 전환 — 폴링을 멈추고 진행 중인 일을 끝낼 시간을 받는다(App Group DB 를 쥔 채 정지 = 0xdead10cc).
                .onChange(of: scenePhase) { phase in
                    switch phase {
                    case .active: Task { await appDelegate.model.foregrounded() }
                    case .background: BackgroundDrain.run(named: "hande.background-drain") { await appDelegate.model.backgrounded() }
                    default: break
                    }
                }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    /// #405 P3: 방 전환(PageUp/PageDown)·목록 복귀(Home)를 위해 이동 경로를 쥔다.
    @StateObject private var navigator = Navigator()
    /// #520 경고 배너를 「나중에」로 닫았다(이 실행 동안만 — 다음 실행에 설정이 그대로면 다시 보인다).
    @State private var previewWarningDismissed = false
    /// 디자인 2차-A(§A2 ④): 이 실행에서 온보딩(서버 선택·이름)을 거쳤다 — 그 뒤의 `.starting`(이름 확정 → bootstrap 의 키 생성)과 첫 동기화
    /// 대기는 오프닝 그림 대신 「불을 피우는 중…」(KindlingView). 저장된 설치의 차가운 시작은 그대로 오프닝.
    @State private var sawOnboarding = false
    /// 디자인 1차: 테마 모드(설정 「화면」). 밤이 기본·고정, 낮불은 e-ink·밝은 곳용 고대비 — 기기 표시 설정이라 서버 스코프 밖.
    @AppStorage(HandeThemeMode.storageKey) private var themeRaw = HandeThemeMode.night.rawValue
    private static let openingLimitNanoseconds: UInt64 = 8_000_000_000
    /// 4차 후속: 차가운 시작 뒤 오프닝 최소 시간(`OpeningHold.minimumNanoseconds`)이 지났다. 이 실행에서 한 번만 바뀐다.
    @State private var openingMinimumElapsed = false

    private var theme: HandeThemeMode { HandeThemeMode.from(themeRaw) }
    /// 오프닝에서 다음 화면으로 넘어가는 움직임. 낮불(e-ink)에는 없다.
    private var ease: Animation? { theme == .day ? nil : .easeOut(duration: 0.35) }

    var body: some View {
        // 전역 배너는 화면 위에 겹치지 않고 자리를 차지한다 — 겹치면 방 목록의 단추와 방의 뒤로 가기를 가리고 누르지도 못한다.
        VStack(spacing: 0) {
            banners
            screen
        }
        .animation(ease, value: model.settled)
        .animation(ease, value: holdingOpening)
        // 4차 후속: 첫 화면이 뜬 때부터 최소 시간을 잰다(RootView 는 실행마다 한 번 — 백그라운드 복귀에는 다시 잡지 않는다).
        // 알림으로 연 실행은 붙잡지 않는다.
        .task {
            guard !openingMinimumElapsed, model.requestedRoom == nil else { openingMinimumElapsed = true; return }
            try? await Task.sleep(nanoseconds: OpeningHold.minimumNanoseconds)
            openingMinimumElapsed = true
        }
        // 배너 탭(§12-D): 알림의 방이 아는 방이고 목록을 보일 수 있으면 그 방으로. 로그인·첫 동기화 전이면 준비된 뒤에.
        .onChange(of: model.requestedRoom) { room in
            // 4차 후속: 알림으로 연 실행은 오프닝을 더 붙잡지 않는다 — 요청이 소비돼 nil 로 돌아가도 다시 덮지 않게 여기서 끝낸다.
            if room != nil { openingMinimumElapsed = true }
            openRequestedRoom()
        }
        .onChange(of: model.rooms) { _ in openRequestedRoom() }
        .onChange(of: model.phase) { phase in
            if phase == .needsServer || phase == .needsActor { sawOnboarding = true }
            openRequestedRoom()
        }
        // #571 B: 릴레이가 아는 같은 사람(actor)의 읽음 위치를 이 기기 값에 합쳐 둔다(웹 app.js mergeRelayRead) — `markRead` 는 줄어들지 않는다.
        .onChange(of: model.relayReadSeq) { relay in
            for (room, seq) in relay { model.localPrefs.markRead(room, seq: seq) }
        }
        // #414·#654: 첫 확인이 오래 걸려도(요청이 늦게 끝남) 오프닝에 갇히지 않게 — `.checking` 에 들어설 때마다 상한을 다시 잰다
        // (차가운 시작·로그인 직후 모두). 상한이 지나면 등록 화면이 아니라 「연결 중」으로 본다(`openingTimedOut`).
        .task(id: model.phase == .checking) {
            guard model.phase == .checking else { return }
            try? await Task.sleep(nanoseconds: Self.openingLimitNanoseconds)
            guard !Task.isCancelled else { return }
            model.openingTimedOut()
        }
        // #405 P2: 밤 테마 고정(오너 결정) + 불빛 강조색. 테마 리디자인 5차: 밤 · 낮불 · 볕 · 시스템(라이트면 볕, 아니면 밤) —
        // 팔레트 · 색 체계 · 강조색은 HandeThemeHost 가 건다(시스템을 고르면 iPhone 의 라이트/다크를 따른다).
        .modifier(HandeThemeHost(mode: theme))
    }
}

extension RootView {
    /// 화면 맨 위의 전역 배너(없으면 자리도 없다). 오프닝 그림을 붙잡는 동안에는 띄우지 않는다.
    /// 멈춘 방을 열어 두었으면 그 방의 띠(`HaltedStrip`)가 까닭과 할 일을 말한다 — 같은 말을 두 번 띄우지 않는다.
    @ViewBuilder private var banners: some View {
        if !holdingOpening, !openRoomHalted, case .halted(let reason) = model.phase { HaltedBanner(reason: reason) }
        // #520: 미리보기 「항상」이면 잠금화면에 본문이 보인다 — 방 목록이 보이는 동안 경고(「나중에」는 이 실행에서만 닫힘).
        if canShowRooms, !holdingOpening, model.lockScreenPreview.needsWarning, !previewWarningDismissed {
            LockPreviewWarningBanner { previewWarningDismissed = true }
        }
    }

    @ViewBuilder private var screen: some View {
        if holdingOpening {
            // 4차 후속: 확인이 금방 끝나도 오프닝 그림이 최소 시간은 보이게 — 다음 화면은 그 뒤에.
            OpeningView()
        } else {
            switch model.phase {
            case .starting, .checking:
                // #654: 등록 확인 중(.checking)은 오프닝 — 확인이 실패하거나 상한을 넘기면 AppModel 이 방 목록(연결 중)으로 넘긴다.
                if sawOnboarding { KindlingView() } else { OpeningView() }
            case .needsServer:
                ServerSelectView()
            case .needsActor:
                ActorSetupView()
            case .needsLogin:
                LoginView()
            case .needsEnrollment:
                EnrollView()
            case .ready, .halted:
                NavigationStack(path: $navigator.path) { RoomListView() }
                    .environmentObject(navigator)
                    .environmentObject(model.localPrefs)
            case .fatal(let reason):
                FatalView(reason: reason)
            }
        }
    }

    private var canShowRooms: Bool {
        switch model.phase { case .ready, .halted: return true; default: return false }
    }

    private var openRoomHalted: Bool {
        model.rooms.contains { $0.room == navigator.path.last && $0.haltedReason != nil }
    }

    /// 4차 후속: 오프닝을 붙잡는 중 — 알림으로 연 실행·치명 오류는 붙잡지 않는다(`OpeningHold`).
    private var holdingOpening: Bool {
        var fatal = false
        if case .fatal = model.phase { fatal = true }
        return OpeningHold.shouldHold(minimumElapsed: openingMinimumElapsed, roomRequested: model.requestedRoom != nil, fatal: fatal)
    }

    private func openRequestedRoom() {
        guard let room = NotificationRoute.target(requested: model.requestedRoom, knownRooms: model.rooms.map(\.room), ready: canShowRooms)
        else { return }
        openingMinimumElapsed = true
        model.consumeRequestedRoom()
        navigator.open(room)
    }
}

/// #701: 백그라운드로 가는 순간 진행 중인 일(송신·동기화 한 바퀴의 SQLite 읽기)을 끝낼 시간을 UIKit 에 받는다.
/// 일이 끝나면 곧바로, 시간이 다 되면(만료 콜백) 그때 반납한다 — 반납하지 않으면 시스템이 앱을 죽인다.
@MainActor
enum BackgroundDrain {
    private final class Token { var id: UIBackgroundTaskIdentifier = .invalid }

    static func run(named name: String, _ work: @escaping @MainActor () async -> Void) {
        let token = Token()
        let end = {
            guard token.id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(token.id)
            token.id = .invalid
        }
        token.id = UIApplication.shared.beginBackgroundTask(withName: name) { end() }
        Task { @MainActor in
            await work()
            end()
        }
    }
}
