// UIKit 콜백 → AppModel (§12-D). SwiftUI 앱은 원격 알림 토큰·알림 표시 콜백을 `UIApplicationDelegate`/
// `UNUserNotificationCenterDelegate` 로만 받는다. 모델은 이 객체가 소유하고 `FamilyChatApp` 이 화면에 건넨다.
//
// 결정 D7: 앱이 전면(active)일 때 온 알림은 시스템 배너를 억제하고(표시 옵션 []) 곧바로 동기화해 인앱으로 보인다.
// 백그라운드·비활성이면 NSE 가 바꾼 알림을 그대로 보인다. 알림을 누르면 그 방을 열어 달라고 적고(`requestOpen`) 동기화한다 —
// 실제 이동은 `RootView` 가 방 목록이 준비됐을 때(`NotificationRoute`).
import UIKit
import UserNotifications
import FamilyMLSCore

/// 전면 알림 표시 정책(D7) — 순수 함수(테스트 대상).
enum ForegroundPresentation {
    static func options(appActive: Bool) -> UNNotificationPresentationOptions {
        appActive ? [] : [.banner, .list, .sound]
    }
}

/// 프로세스에 모델은 하나 — UIKit 델리게이트와 단축어(App Intent, `Intents/SendToAgentIntent.swift`)가 같은 인스턴스를 쓴다.
/// SwiftUI 수명주기에서 `UIApplication.shared.delegate` 는 어댑터 프록시라 Intent 가 델리게이트를 거쳐 모델에 닿을 수 없다.
@MainActor
enum AppModelHost {
    static let shared = AppModel(dependencies: .live())
}

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    let model = AppModelHost.shared
    private lazy var notificationDelegate = NotificationCenterDelegate(model: model)

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = notificationDelegate
        // #520: NSE 가 다는 카테고리 — 잠금 상태(미리보기 「잠금 해제 시」)에서는 본문·제목 대신 일반 문구. 매 실행 등록(덮어쓰기, 멱등).
        UNUserNotificationCenter.current().setNotificationCategories(NotificationCategory.registered())
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await model.pushTokenReceived(deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        model.pushTokenFailed(error.localizedDescription)
    }
}

/// `UNUserNotificationCenterDelegate` 는 액터 격리가 없는 Objective-C 프로토콜이라 따로 둔다(시스템은 메인 스레드에서 부른다).
final class NotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate {
    private let model: AppModel

    init(model: AppModel) { self.model = model }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let model = self.model
        // #643: 한데 안에서 공유 시트로 한데를 고른 경우(앱이 떠 있음) — 배너 없이 바로 보낸다.
        let share = notification.request.content.userInfo[ShareHandoff.notificationKey] != nil
        Task { @MainActor in
            let active = UIApplication.shared.applicationState == .active
            completionHandler(ForegroundPresentation.options(appActive: active))
            if active { await model.receivedWhileActive() }
            if share { await model.deliverPendingShares() }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let model = self.model
        let userInfo = response.notification.request.content.userInfo
        // #1143 A: 알림의 결정 버튼(Face ID 를 시스템이 이미 거쳤다) — 앱은 배경에서 깨어 재판정 · 한 번만 송신하고, 방을 열지 않는다.
        if let action = NotificationDecision.Action(rawValue: response.actionIdentifier),
           let payload = NotificationPayload(userInfo: userInfo) {
            Task { @MainActor in
                BackgroundDrain.run(named: "fc.decision") {
                    let result = await model.performNotificationAction(action, room: payload.room, seq: payload.seq)
                    if case .notSent(let reason) = result { await NotificationActionNotice.post(room: payload.room, reason: reason) }
                    completionHandler()
                }
            }
            return
        }
        let room = NotificationPayload.room(in: userInfo)
        // #643: 공유 확장이 띄운 「탭하면 보냅니다」 알림 — 맡김을 보낸다(방은 같은 `room` 키라 위에서 이미 연다).
        let share = userInfo[ShareHandoff.notificationKey] != nil
        Task { @MainActor in
            if let room { model.requestOpen(room: room) }
            await model.receivedWhileActive()
            completionHandler()
            // 시스템 콜백을 첨부 업로드(최대 수십 MB)만큼 붙잡지 않도록 콜백 뒤에 보낸다.
            if share { await model.deliverPendingShares() }
        }
    }
}
