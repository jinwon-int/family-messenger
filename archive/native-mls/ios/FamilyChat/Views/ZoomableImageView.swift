// 전체 화면 사진 줌 — UIKit `UIScrollView` 줌(핀치 위치 기준 확대·관성·바운스, 두 번 탭은 탭 위치로 확대/원래,
// 한 번 탭은 `onSingleTap` — 사진 보기 닫기, 줌 1 에서 위·아래로 밀기는 `onSwipeDismiss` — 역시 닫기, 오너 2026-11-05;
// 줌 1 에서 왼쪽·오른쪽으로 밀기는 `onSwipePage` — 끄는 동안 거리와 놓을 때 판정, 다음·이전 사진, 오너 2026-12-05 #960).
// SwiftUI `MagnificationGesture` 는 iOS 16 에서 거칠다(ryohey/Zoomable README caveat: 핀치 위치가 좌상단 고정;
// home-assistant/ios#4592 도 순수 SwiftUI 제스처에서 UIKit 으로 전환) — 오너 보고 build 32 "투박하고 되다 안 되다".
// UIKit 전용(Linux 스모크 목록에 넣지 말 것).
import SwiftUI
import UIKit
import FamilyMLSCore

struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage
    var maxZoom: CGFloat = 4
    var doubleTapZoom: CGFloat = 2.5
    /// 한 번 탭(두 번 탭이 아닐 때만). 사진 보기에서는 닫기.
    var onSingleTap: (() -> Void)? = nil
    /// 줌 1 에서 위나 아래로 밀어 손을 뗐을 때(판정 `PhotoSwipeDismiss`). 사진 보기에서는 닫기.
    var onSwipeDismiss: (() -> Void)? = nil
    /// 줌 1 에서 왼쪽·오른쪽으로 미는 동안(`moved`)과 손을 뗐을 때(`released`). 사진 보기에서는 넘기기(#960) — 사진을 옆으로 움직이다가 넘기거나 되돌린다.
    var onSwipePage: ((PageSwipe) -> Void)? = nil

    /// 좌우 밀기 알림. `moved.dx` = 시작점에서 오른쪽(+)·왼쪽(-)으로 움직인 거리, `width` = 화면 너비(pt).
    /// `released.step` = 판정(`PhotoSwipePage`) — `+1` 다음(왼쪽으로 밀기)·`-1` 이전·`0` 넘기지 않음(짧거나 비스듬하거나 취소).
    enum PageSwipe {
        case moved(dx: CGFloat, width: CGFloat)
        case released(step: Int)
    }

    func makeUIView(context: Context) -> ZoomScrollView {
        let scroll = ZoomScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = maxZoom
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.bouncesZoom = true
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.backgroundColor = .black
        // UI 테스트(PhotoViewerUITests, #844)가 「사진 보기가 실제로 떴다」를 판정하는 표지 — 화면·VoiceOver 에는 드러나지 않는다.
        scroll.accessibilityIdentifier = "photo-viewer-scroll"
        let imageView = UIImageView(image: image)
        imageView.accessibilityIdentifier = "photo-viewer-image"
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        scroll.addSubview(imageView)
        context.coordinator.imageView = imageView
        context.coordinator.doubleTapZoom = doubleTapZoom
        context.coordinator.onSingleTap = onSingleTap
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)
        // 한 번 탭은 두 번 탭이 실패한 뒤에만 인식한다 — 두 번 탭 확대가 닫기로 새지 않는다.
        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTapped(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scroll.addGestureRecognizer(singleTap)
        // 위·아래로 밀어 닫기 · 좌우로 밀어 넘기기(#960) — 한 손가락, 줌 1 에서 시작한 끌기만(`gestureRecognizerShouldBegin`).
        // 확대 중 끌기(사진 이동)와 섞이지 않는다. 시작 방향(세로·가로)으로 받을지 정하고, 손을 뗄 때 두 판정 중 하나로 닫거나 넘긴다.
        let swipe = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panned(_:)))
        swipe.maximumNumberOfTouches = 1
        swipe.delegate = context.coordinator
        scroll.addGestureRecognizer(swipe)
        context.coordinator.onSwipeDismiss = onSwipeDismiss
        context.coordinator.onSwipePage = onSwipePage
        // 처음·회전 때 화면 크기에 맞춰 잡는다(makeUIView 시점엔 bounds 가 0).
        scroll.onLayout = { [weak scroll, coordinator = context.coordinator] in
            if let scroll { coordinator.fit(scroll) }
        }
        return scroll
    }

    func updateUIView(_ scroll: ZoomScrollView, context: Context) {
        context.coordinator.onSingleTap = onSingleTap
        context.coordinator.onSwipeDismiss = onSwipeDismiss
        context.coordinator.onSwipePage = onSwipePage
        if let imageView = context.coordinator.imageView, imageView.image !== image {
            // 사진 보기는 넘긴 사진마다 새 뷰를 만들어 옆으로 밀어 넣는다(`.id`) — 이 길은 같은 뷰에 다른 사진을 줄 때만:
            // 짧게 겹쳐 바꾸고 줌 1 · 화면 맞춤으로 다시 잡는다.
            UIView.transition(with: imageView, duration: 0.15, options: .transitionCrossDissolve) { imageView.image = image }
            context.coordinator.fittedSize = .zero
            scroll.setNeedsLayout()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// `layoutSubviews` 를 코디네이터에 알리는 UIScrollView.
    final class ZoomScrollView: UIScrollView {
        var onLayout: (() -> Void)?
        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout?()
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var imageView: UIImageView?
        var doubleTapZoom: CGFloat = 2.5
        var onSingleTap: (() -> Void)?
        var onSwipeDismiss: (() -> Void)?
        var onSwipePage: ((PageSwipe) -> Void)?
        var fittedSize: CGSize = .zero
        /// 지금 끌기가 가로로 시작했다(넘기기용) — 끄는 동안 `moved` 를 보내고, 어떻게 끝나든 `released` 를 꼭 한 번 보낸다.
        private var pagingPan = false

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        @objc func singleTapped(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            onSingleTap?()
        }

        /// 밀기 끌기는 줌 1(확대 안 함)에서만 받는다 — 세로로 시작하면 닫기용(`onSwipeDismiss` 가 있을 때), 가로로 시작하면 넘기기용(`onSwipePage` 가 있을 때, #960).
        /// 탭 인식기에는 delegate 를 두지 않으므로 여기 오는 것은 이 끌기뿐이다.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer, let scroll = pan.view as? UIScrollView else { return true }
            guard scroll.zoomScale <= scroll.minimumZoomScale + 0.01 else { return false }
            let velocity = pan.velocity(in: scroll)
            let vertical = abs(velocity.y) > abs(velocity.x)
            let begins = vertical ? onSwipeDismiss != nil : onSwipePage != nil
            pagingPan = begins && !vertical
            return begins
        }

        /// 스크롤 뷰 자체의 끌기·핀치와 함께 인식한다(줌 1 에서는 내용이 화면 크기라 스크롤 뷰는 움직이지 않는다).
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        /// 밀어 닫기는 한 번 탭 닫기와 똑같이 닫는다(오너 2026-11-05 build 94: "한 번 탭해서 꺼질 때랑 똑같이").
        /// 닫기용(세로로 시작) 끌기 동안 사진은 움직이지 않는다. 손을 떼었을 때 판정(`PhotoSwipeDismiss`)이 참이면 `onSwipeDismiss` — 화면은 기본 닫힘 애니메이션으로 닫힌다.
        /// 넘기기용(가로로 시작) 끌기는 끄는 동안 `moved` 로 사진을 옆으로 움직이게 하고(오너 2026-12-05 2차), 손을 떼면 `released`.
        /// 두 번째 손가락이 닿거나 핀치가 시작되면 이 끌기를 취소한다(닫지도 넘기지도 않는다 — `released(0)` 로 제자리).
        /// 끄는 거리는 창(window) 좌표로 잰다 — 사진 보기가 이 뷰(와 SwiftUI 가 둔 부모)를 옆으로 옮겨도 거리가 되먹임되지 않는다.
        @objc func panned(_ pan: UIPanGestureRecognizer) {
            guard let scroll = pan.view as? UIScrollView else { return }
            let moved = pan.translation(in: nil)
            switch pan.state {
            case .changed:
                if scroll.isZooming || pan.numberOfTouches > 1 {
                    pan.isEnabled = false   // → .cancelled 로 끝난다
                    pan.isEnabled = true
                } else if pagingPan {
                    onSwipePage?(.moved(dx: moved.x, width: scroll.bounds.width))
                }
            case .ended:
                // 두 판정은 동시에 참일 수 없다(각자 상대 축의 1.5배를 요구 — PhotoSwipePageTests).
                let step = PhotoSwipePage.step(dx: Double(moved.x), dy: Double(moved.y))
                if PhotoSwipeDismiss.shouldDismiss(dx: Double(moved.x), dy: Double(moved.y)) {
                    onSwipeDismiss?()
                    if pagingPan { onSwipePage?(.released(step: 0)) }
                } else if pagingPan || step != 0 {
                    onSwipePage?(.released(step: step))
                }
                pagingPan = false
            case .cancelled, .failed:
                if pagingPan { onSwipePage?(.released(step: 0)) }
                pagingPan = false
            default:
                break
            }
        }

        /// 줌 1 = 화면에 맞춤(이미지 뷰 = 화면 크기, aspect-fit 으로 안에 그린다). 화면 크기가 바뀔 때만 다시 잡는다.
        func fit(_ scroll: UIScrollView) {
            guard let imageView, scroll.bounds.size != .zero, scroll.bounds.size != fittedSize else { return }
            fittedSize = scroll.bounds.size
            scroll.zoomScale = 1
            imageView.frame = CGRect(origin: .zero, size: scroll.bounds.size)
            scroll.contentSize = scroll.bounds.size
            scroll.contentOffset = .zero
        }

        @objc func doubleTapped(_ recognizer: UITapGestureRecognizer) {
            guard let scroll = recognizer.view as? UIScrollView, let imageView else { return }
            if scroll.zoomScale > scroll.minimumZoomScale + 0.01 {
                scroll.setZoomScale(scroll.minimumZoomScale, animated: true)
            } else {
                // 탭한 곳이 가운데 오게 그 주변 사각형으로 확대한다.
                let point = recognizer.location(in: imageView)
                let scale = min(scroll.maximumZoomScale, doubleTapZoom)
                let size = CGSize(width: scroll.bounds.width / scale, height: scroll.bounds.height / scale)
                scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
            }
        }
    }
}
