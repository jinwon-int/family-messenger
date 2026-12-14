// 사진 선택 창의 선택 규칙(오너 요청 2026-12-14 「사진 선택 창에서 드래그로 여러 장」) — 순수 로직(Linux `swift test`).
// iOS 시스템 선택 창(PHPicker)은 끌어서 고르기를 켤 방법이 없어(공개 API 없음, 오너 실기기 확인) 앱이 선택 창을 직접 그린다.
// 그 창의 선택 상태만 여기 둔다 — 화면(UIKit 격자)·사진 보관함과 무관하게 같은 규칙을 테스트한다.
//   · 선택은 **순서가 있다**: 번호 = 고른 순서(1부터), 보내는 순서도 이 순서. 빼면 뒤 번호가 하나씩 당겨진다.
//   · 상한(`limit`)을 넘겨 고를 수 없다.
//   · 누르기 = 그 칸 토글.
//   · 끌기(사진 앱과 같은 방식): 시작 칸이 안 골라져 있었으면 「고르기」, 골라져 있었으면 「빼기」. 시작 칸부터 지금 칸까지(격자의 읽는
//     순서로 그 사이 전부) 를 그 동작으로 바꾼다. 손가락이 되돌아오면 범위가 줄어든 만큼 **끌기 전 상태**로 돌아간다 — 매번 시작 때의
//     선택(`Drag.base`)에서 다시 계산한다. 고르기는 시작 칸에서 가까운 칸부터 번호를 붙이고 상한에서 멈춘다.
// 칸은 식별자(`ID` — 앱은 사진 보관함의 localIdentifier)로 다룬다: 보관함이 바뀌어 칸 위치가 달라져도 고른 사진은 그대로다.
import Foundation

public struct PickerSelection<ID: Hashable>: Equatable {
    public let limit: Int
    /// 고른 칸(고른 순서).
    public private(set) var order: [ID]

    public init(limit: Int, order: [ID] = []) {
        self.limit = max(0, limit)
        self.order = Array(order.prefix(self.limit))
    }

    public var count: Int { order.count }
    public var isFull: Bool { order.count >= limit }
    public func contains(_ id: ID) -> Bool { order.contains(id) }
    /// 이 칸의 번호(1부터). 안 골랐으면 nil.
    public func number(of id: ID) -> Int? { order.firstIndex(of: id).map { $0 + 1 } }

    /// 누르기: 고른 칸이면 빼고, 아니면 상한 안에서 끝에 붙인다. 상한이라 붙이지 못했으면 false(화면이 「최대 N장」을 알린다).
    @discardableResult
    public mutating func toggle(_ id: ID) -> Bool {
        if let index = order.firstIndex(of: id) {
            order.remove(at: index)
            return true
        }
        guard !isFull else { return false }
        order.append(id)
        return true
    }

    /// 끌기 한 번 — 시작 때 정해진 동작과 시작 때의 선택.
    public struct Drag: Equatable {
        /// true = 고르기(시작 칸이 안 골라져 있었다), false = 빼기.
        public let selecting: Bool
        public let base: [ID]
    }

    public func beginDrag(on id: ID) -> Drag { Drag(selecting: !contains(id), base: order) }

    /// 끌기 범위를 적용한다. `span` = 시작 칸부터 지금 칸까지(시작 칸이 처음, 지금 칸이 마지막 — 끄는 방향 순서).
    /// 반환 = 고르기가 상한 때문에 범위의 일부를 고르지 못했다(화면이 한 번 알린다).
    @discardableResult
    public mutating func applyDrag<S: Sequence>(_ drag: Drag, over span: S) -> Bool where S.Element == ID {
        if drag.selecting {
            var next = drag.base
            var chosen = Set(next)
            for id in span where !chosen.contains(id) {
                guard next.count < limit else {
                    order = next
                    return true
                }
                next.append(id)
                chosen.insert(id)
            }
            order = next
            return false
        }
        let removed = Set(span)
        order = drag.base.filter { !removed.contains($0) }
        return false
    }

    /// 보관함에서 사라진 칸을 뺀다(남은 칸의 순서는 그대로).
    public mutating func keepOnly(_ isPresent: (ID) -> Bool) {
        order = order.filter(isPresent)
    }
}

extension PickerSelection: Sendable where ID: Sendable {}
extension PickerSelection.Drag: Sendable where ID: Sendable {}
