// 시스템 바를 숨긴 방 화면에서 「밀어서 뒤로」를 지킨다(#1257). UIKit 은 바가 숨으면 두 인식기의 시작을 스스로 막는다 — 그 판정을 맡은
// delegate 를 이 앱의 것으로 바꾼다. 원래 delegate 에 넘기지 않는다: iOS 26 은 `shouldBegin` 보다 앞선 비공개 판정에서도 막는다.
import SwiftUI
import UIKit

/// 방 화면의 뒤에 까는 보이지 않는 뷰. 자기가 놓인 내비게이션 컨트롤러에 `PopSwipeGate` 를 건다.
struct PopSwipeKeeper: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Finder { Finder() }
    func updateUIViewController(_ controller: Finder, context: Context) {}

    final class Finder: UIViewController {
        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            if let navigation = navigationController { PopSwipeGate.install(on: navigation) }
        }
    }
}

/// 「밀어서 뒤로」의 판정. 내비게이션 컨트롤러마다 하나이고 되돌리지 않는다 — 목록(맨 아래 화면)에서는 `count > 1` 이 막는다.
final class PopSwipeGate: NSObject, UIGestureRecognizerDelegate {
    private weak var navigation: UINavigationController?
    private static var key: UInt8 = 0

    private init(_ navigation: UINavigationController) { self.navigation = navigation }

    static func install(on navigation: UINavigationController) {
        let gate = objc_getAssociatedObject(navigation, &key) as? PopSwipeGate ?? PopSwipeGate(navigation)
        // 인식기는 delegate 를 붙들지 않는다 — 컨트롤러가 붙든다.
        objc_setAssociatedObject(navigation, &key, gate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        navigation.interactivePopGestureRecognizer?.delegate = gate
        if #available(iOS 26.0, *) { navigation.interactiveContentPopGestureRecognizer?.delegate = gate }
    }

    /// 맨 아래 화면이거나 화면이 넘어가는 중에 시작하면 화면이 멈춘다.
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let navigation else { return false }
        return navigation.viewControllers.count > 1 && navigation.transitionCoordinator == nil
    }

    /// 화면 가장자리에서 시작한 밀기는 스크롤보다 먼저다.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        isEdge(recognizer) && other is UIPanGestureRecognizer && !isPop(other)
    }

    /// 화면 안쪽에서 시작한 밀기(iOS 26)는 옆으로 밀리는 표 · 코드와 밀어서 답장에 양보한다. 위아래로만 움직이는 스크롤은 기다리지 않는다.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        guard !isEdge(recognizer), other is UIPanGestureRecognizer, !isPop(other) else { return false }
        guard let scroll = other.view as? UIScrollView, other === scroll.panGestureRecognizer else { return true }
        return scroll.contentSize.width > scroll.bounds.width + 1
    }

    private func isEdge(_ recognizer: UIGestureRecognizer) -> Bool { recognizer === navigation?.interactivePopGestureRecognizer }

    private func isPop(_ recognizer: UIGestureRecognizer) -> Bool {
        if isEdge(recognizer) { return true }
        if #available(iOS 26.0, *) { return recognizer === navigation?.interactiveContentPopGestureRecognizer }
        return false
    }
}
