// 재현 화면(`SwipeReplyHarness`, DEBUG 전용)이 앱에 **실제로 도착한 손가락**을 기록한다(#810).
//
// 시뮬레이터를 막 켠 뒤처럼 기계가 바쁘면 UI 시험이 만든 끌기가 앱에 오지 않을 때가 있다. 원기록으로 확인한 모양(2026-12-22): 손가락이 닿고,
// 움직임은 하나도 없이 570ms 뒤에 취소된다. 그때의 `replied:none` 은 앱의 판정이 아니라 입력 유실이다 — UI 시험(`SwipeReplyUITests`)이
// 이 기록으로 둘을 가른다. 답장 판정(`SwipeReplyPan`)을 거치지 않고 창에서 직접 받으므로, 판정이 잘못되면 가려지지 않는다.
#if DEBUG
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// 창에 붙는 수동 인식기 — 스스로 인식되지 않고, 다른 제스처를 막거나 늦추지 않는다.
final class HarnessTouchRecorder: UIGestureRecognizer, UIGestureRecognizerDelegate {
    /// 손가락 하나가 닿아서 끝날 때까지.
    private struct Stroke {
        let start: CGPoint
        var last: CGPoint
        var end = "down"
    }

    static let shared: HarnessTouchRecorder = {
        let recorder = HarnessTouchRecorder(target: nil, action: nil)
        recorder.cancelsTouchesInView = false
        recorder.delaysTouchesBegan = false
        recorder.delaysTouchesEnded = false
        recorder.delegate = recorder
        return recorder
    }()

    private var strokes: [Stroke] = []

    /// 재현 화면이 뜬 창에 한 번만 붙인다.
    func attach() {
        guard view == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        scenes.flatMap { $0.windows }.first?.addGestureRecognizer(self)
    }

    func clear() { strokes = [] }

    /// `clear` 뒤 첫 손가락과 그때까지 닿은 횟수: `up(-140,0) touches=2` — `up` 떼었다 · `cancelled` 시스템이 취소했다 · `down` 아직 닿아 있다.
    var summary: String {
        guard let first = strokes.first else { return "none" }
        let dx = Int((first.last.x - first.start.x).rounded()), dy = Int((first.last.y - first.start.y).rounded())
        return "\(first.end)(\(dx),\(dy)) touches=\(strokes.count)"
    }

    /// `clear` 를 누른 손가락의 끝처럼 시작을 모르는 터치는 적지 않는다.
    private func update(_ touches: Set<UITouch>, end: String? = nil) {
        guard let touch = touches.first, !strokes.isEmpty else { return }
        strokes[strokes.count - 1].last = touch.location(in: nil)
        if let end { strokes[strokes.count - 1].end = end }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first else { return }
        let place = touch.location(in: nil)
        strokes.append(Stroke(start: place, last: place))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { update(touches) }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        update(touches, end: "up")
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        update(touches, end: "cancelled")
        state = .failed
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
}

/// 실행 인자 `-swipeReplyLateStart`: 밀어서 답장 팬이 **늦게 시작하는** 상황을 만든다(#810). 손가락이 `hold` 만큼 갈 때까지 정하지 않고 남아,
/// 시작 판정을 통과한 팬이 이 인식기를 기다리게 한다 — 실제로는 iOS 의 시스템 제스처 관문이 가끔 이렇게 붙잡는다.
final class HarnessLateStart: UIGestureRecognizer, UIGestureRecognizerDelegate {
    /// 140pt 밀기에서 팬이 시작한 뒤에 남는 거리(40pt)가 답장 문턱(60pt)에 못 미치는 값.
    static let hold: CGFloat = 100

    static let shared: HarnessLateStart = {
        let gate = HarnessLateStart(target: nil, action: nil)
        gate.cancelsTouchesInView = false
        gate.delaysTouchesBegan = false
        gate.delaysTouchesEnded = false
        gate.delegate = gate
        return gate
    }()

    private var start = CGPoint.zero

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first else { return }
        start = touch.location(in: nil)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first else { return }
        if abs(touch.location(in: nil).x - start.x) >= Self.hold { state = .failed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

    /// 이 인식기를 기다리는 것은 밀어서 답장 팬뿐이다(재현 화면에서 스크롤 뷰의 것이 아닌 팬).
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer is UIPanGestureRecognizer && !(otherGestureRecognizer.view is UIScrollView)
    }
}
#endif
