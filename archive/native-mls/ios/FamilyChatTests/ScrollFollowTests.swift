// #398: 사진이 늦게 로드돼 커진 행 → 최하단 다시 따라가기 판정.
import XCTest
@testable import FamilyChat

final class ScrollFollowTests: XCTestCase {
    func testTailRowsRescrollWhileFollowing() {
        let ids: [Int64] = [10, 11, 12, 13, 14]
        XCTAssertTrue(ScrollFollow.shouldRescroll(loaded: 14, ids: ids, following: true), "the last row grew")
        XCTAssertTrue(ScrollFollow.shouldRescroll(loaded: 12, ids: ids, following: true), "third from the end still pushes the bottom")
        XCTAssertFalse(ScrollFollow.shouldRescroll(loaded: 11, ids: ids, following: true), "an older photo does not move the view")
    }

    func testUserScrolledUpNeverRescrolls() {
        XCTAssertFalse(ScrollFollow.shouldRescroll(loaded: 14, ids: [13, 14], following: false))
    }

    func testUnknownRowAndShortTimeline() {
        XCTAssertFalse(ScrollFollow.shouldRescroll(loaded: 99, ids: [1, 2, 3], following: true), "a row no longer in the timeline")
        XCTAssertTrue(ScrollFollow.shouldRescroll(loaded: 1, ids: [1], following: true))
        XCTAssertFalse(ScrollFollow.shouldRescroll(loaded: 1, ids: [], following: true))
    }

    /// 방 진입 직후 lazy 행이 실제 높이로 바뀌거나 이미지가 늦게 커지면 최하단을 다시 맞춘다(build 30: 2~3번째 최신 글에서 멈춤).
    func testContentGrowthRescrollsWhileFollowing() {
        XCTAssertTrue(ScrollFollow.shouldRescrollOnContentGrowth(old: 0, new: 1800, following: true), "first layout")
        XCTAssertTrue(ScrollFollow.shouldRescrollOnContentGrowth(old: 1800, new: 2020, following: true), "an image loaded above the tail")
        XCTAssertFalse(ScrollFollow.shouldRescrollOnContentGrowth(old: 1800, new: 2020, following: false), "reading older messages")
        XCTAssertFalse(ScrollFollow.shouldRescrollOnContentGrowth(old: 2020, new: 1800, following: true), "content shrank (rows recycled)")
        XCTAssertFalse(ScrollFollow.shouldRescrollOnContentGrowth(old: 1800, new: 1800.2, following: true), "sub-point jitter")
    }

    /// 실측 보정: 배치 뒤 바닥 표지가 화면 아래에 남아 있으면(긴 마지막 글의 위만 보임) 한 번 더 맞춘다.
    func testMeasuredBottomCorrection() {
        XCTAssertTrue(ScrollFollow.needsBottomCorrection(sentinelBottom: 900, viewportHeight: 620, following: true), "sentinel below the viewport")
        XCTAssertFalse(ScrollFollow.needsBottomCorrection(sentinelBottom: 619.8, viewportHeight: 620, following: true), "at the bottom")
        XCTAssertFalse(ScrollFollow.needsBottomCorrection(sentinelBottom: 300, viewportHeight: 620, following: true), "short timeline, nothing below")
        XCTAssertFalse(ScrollFollow.needsBottomCorrection(sentinelBottom: 900, viewportHeight: 620, following: false), "reading older messages")
        XCTAssertFalse(ScrollFollow.needsBottomCorrection(sentinelBottom: 900, viewportHeight: 0, following: true), "viewport not measured yet")
    }

    /// 키보드가 올라와 메시지 칸이 줄면 최신 메시지를 키보드 바로 위로 다시 맞춘다.
    func testShrinkingViewportRescrollsWhileFollowing() {
        XCTAssertTrue(ScrollFollow.shouldRescrollOnResize(old: 620, new: 330, following: true), "keyboard up")
        XCTAssertTrue(ScrollFollow.shouldRescrollOnResize(old: 330, new: 300, following: true), "composer grew a line")
        XCTAssertFalse(ScrollFollow.shouldRescrollOnResize(old: 620, new: 330, following: false), "reading older messages")
        XCTAssertFalse(ScrollFollow.shouldRescrollOnResize(old: 330, new: 620, following: true), "keyboard down")
        XCTAssertFalse(ScrollFollow.shouldRescrollOnResize(old: 0, new: 620, following: true), "first layout")
        XCTAssertFalse(ScrollFollow.shouldRescrollOnResize(old: 620, new: 619.8, following: true), "sub-point jitter")
    }

    /// #472: 위로 끝까지 올라오면 과거 글을 더 읽는다 — 따라가는 중(진입 직후, 표지가 화면에 있어도)·읽는 중·끝에 닿은 방은 읽지 않는다.
    func testLoadOlderOnlyWhenScrolledUpNearTheTop() {
        XCTAssertTrue(ScrollFollow.shouldLoadOlder(sentinelBottom: -100, following: false, busy: false, exhausted: false), "near the top while reading up")
        XCTAssertTrue(ScrollFollow.shouldLoadOlder(sentinelBottom: 12, following: false, busy: false, exhausted: false), "sentinel on screen")
        XCTAssertFalse(ScrollFollow.shouldLoadOlder(sentinelBottom: -5_000, following: false, busy: false, exhausted: false), "far above the viewport")
        XCTAssertFalse(ScrollFollow.shouldLoadOlder(sentinelBottom: 12, following: true, busy: false, exhausted: false), "entry: following the bottom")
        XCTAssertFalse(ScrollFollow.shouldLoadOlder(sentinelBottom: 12, following: false, busy: true, exhausted: false), "a page is already loading")
        XCTAssertFalse(ScrollFollow.shouldLoadOlder(sentinelBottom: 12, following: false, busy: false, exhausted: true), "oldest row already shown")
        // 표지가 아주 위에 있다(종전 PreferenceKey 기본값 -100_000; 지금은 `Measured` 가 처음부터 실측을 주지만 멀리 있는 표지는 같은 뜻).
        XCTAssertFalse(ScrollFollow.shouldLoadOlder(sentinelBottom: -100_000, following: false, busy: false, exhausted: false), "far above the viewport")
    }

    // MARK: #497 — 상대 사진 뒤 위·아래 점프 반복

    /// 새로 생긴 행만 본다: 이 기기에서 보낸 글(보내는 중 포함)과 남의 글(내 다른 기기 포함)을 가른다.
    func testArrivalSeparatesThisDeviceFromOthers() {
        let before: Set<Int64> = [10, 11]
        XCTAssertEqual(ScrollFollow.arrival(before: before, after: [(10, false), (11, false)]), .init(), "nothing new")
        XCTAssertEqual(ScrollFollow.arrival(before: before, after: [(10, false), (11, false), (12, false)]), .init(mine: false, others: true))
        XCTAssertEqual(ScrollFollow.arrival(before: before, after: [(10, false), (11, false), (-1_000, true)]), .init(mine: true, others: false),
                       "my outgoing bubble")
        XCTAssertEqual(ScrollFollow.arrival(before: [10, -1_000], after: [(10, false), (12, true)]), .init(mine: true, others: false),
                       "outgoing replaced by its record (new seq)")
        XCTAssertEqual(ScrollFollow.arrival(before: before, after: [(10, false)]), .init(), "a row left the window — not an arrival")
    }

    /// 내 글은 언제나 최하단(부드럽게) · 남의 글은 따라가는 중이면 즉시 한 번, 위로 읽는 중이면 버튼만 · 새 행이 없으면 아무것도.
    func testAfterReloadDecision() {
        XCTAssertEqual(ScrollFollow.afterReload(following: false, arrival: .init(mine: true, others: true)), .followAnimated)
        XCTAssertEqual(ScrollFollow.afterReload(following: true, arrival: .init(mine: false, others: true)), .follow)
        XCTAssertEqual(ScrollFollow.afterReload(following: false, arrival: .init(mine: false, others: true)), .markNewBelow,
                       "reading older messages: a new photo does not pull the view down")
        XCTAssertEqual(ScrollFollow.afterReload(following: true, arrival: .init()), .stay, "status change only: no scroll command")
        XCTAssertEqual(ScrollFollow.afterReload(following: false, arrival: .init()), .stay)
    }

    /// #908: 작성창을 직접 누르면 최신 글로 내려가고, 말풍선 「답장」(밀어서 · 꾹 누르기)으로 들어오면 답할 글 자리를 지킨다.
    func testComposerFocusFollowsLatestUnlessEnteredFromReply() {
        XCTAssertTrue(ScrollFollow.followOnComposerFocus(fromReply: false), "tapping the composer answers the latest conversation")
        XCTAssertFalse(ScrollFollow.followOnComposerFocus(fromReply: true), "replying to an older bubble keeps it on screen")
    }

    /// 끌기로 따라가기가 꺼져도 손을 떼고 맨 아래에 멈추면 다시 따라간다 — 끄는 중에는 아니다.
    func testRefollowOnlyAfterSettlingAtTheBottom() {
        XCTAssertTrue(ScrollFollow.shouldRefollow(following: false, sentinelBottom: 604, viewportHeight: 620, sinceDrag: 1))
        XCTAssertTrue(ScrollFollow.shouldRefollow(following: false, sentinelBottom: 640, viewportHeight: 620, sinceDrag: 1), "within nearBottom")
        XCTAssertFalse(ScrollFollow.shouldRefollow(following: false, sentinelBottom: 604, viewportHeight: 620, sinceDrag: 0.05), "still dragging")
        XCTAssertFalse(ScrollFollow.shouldRefollow(following: false, sentinelBottom: 900, viewportHeight: 620, sinceDrag: 1), "reading older")
        XCTAssertFalse(ScrollFollow.shouldRefollow(following: true, sentinelBottom: 604, viewportHeight: 620, sinceDrag: 1), "already following")
        XCTAssertFalse(ScrollFollow.shouldRefollow(following: false, sentinelBottom: 604, viewportHeight: 0, sinceDrag: 1), "not measured")
    }

    /// 같은 런루프의 스크롤 요청은 하나 — 하나라도 즉시면 즉시, 꺼낸 뒤에는 다시 받는다.
    func testScrollRequestsCoalescePerRunLoop() {
        let tracking = ScrollTracking()
        XCTAssertTrue(tracking.request(animated: true), "first request schedules")
        XCTAssertFalse(tracking.request(animated: true), "second one joins")
        XCTAssertTrue(tracking.take(), "all animated → animated")
        XCTAssertTrue(tracking.request(animated: true))
        XCTAssertFalse(tracking.request(animated: false))
        XCTAssertFalse(tracking.take(), "any immediate → immediate")
        XCTAssertTrue(tracking.request(animated: false), "taken: a new request schedules again")
        XCTAssertFalse(tracking.isAnimating)
        tracking.animatingUntil = Date().addingTimeInterval(10)
        XCTAssertTrue(tracking.isAnimating)
    }

    /// 2026-10-28 오너 보고: 상대 **글** 하나에도 위·아래 반복 — 꼬리 경계는 행 id 로 고정돼 새 글·과거 글이 붙어도 행이 LazyVStack 으로
    /// 이사하지 않는다(이사 = 새 측정 → 미배치 행 추정치가 함께 흔들려 내용이 위로 밀렸다).
    func testTailBoundaryStaysOnTheSameRow() {
        // 꼬리보다 긴 타임라인(페이징으로 창이 넓어진 뒤) — 경계가 0 이 아니어야 "같은 행에 머무는지"를 볼 수 있다.
        let count = TimelineTail.rows + 50
        let ids = Array(Int64(1)...Int64(count))
        XCTAssertEqual(TimelineTail.start(ids: ids, anchor: nil), count - TimelineTail.rows, "entry: the last `rows` rows are eager")
        let anchor = ids[count - TimelineTail.rows]
        XCTAssertEqual(TimelineTail.start(ids: ids + [Int64(count + 1), Int64(count + 2)], anchor: anchor), count - TimelineTail.rows,
                       "new rows join the tail; nothing moves into the lazy part")
        XCTAssertEqual(TimelineTail.start(ids: Array(Int64(-199)...Int64(count)), anchor: anchor), 200 + count - TimelineTail.rows,
                       "older rows prepended: the boundary stays on the same row")
        XCTAssertEqual(TimelineTail.start(ids: ids, anchor: 7_777), count - TimelineTail.rows, "anchor gone (window reset): recomputed from the end")
        XCTAssertEqual(TimelineTail.start(ids: [1, 2, 3], anchor: nil), 0, "short timeline: everything eager")
        XCTAssertEqual(TimelineTail.start(ids: [], anchor: nil), 0)
    }

    /// #927 E2: 최근 `accessibleRows` 행만 접근성 트리에 남고, 그보다 오래된 행은 숨긴다 — 새 글이 오면 경계가 한 칸씩 따라간다.
    func testAccessibilityWindowKeepsOnlyTheNewestRows() {
        let n = TimelineTail.accessibleRows
        let ids = Array(Int64(1)...Int64(TimelineTail.rows))
        let hidden = TimelineTail.accessibilityHidden(ids: ids)
        XCTAssertEqual(hidden.count, TimelineTail.rows - n)
        XCTAssertFalse(hidden.contains(ids.last!), "the newest row stays accessible")
        XCTAssertFalse(hidden.contains(ids[ids.count - n]), "the oldest of the newest `n` rows stays accessible")
        XCTAssertTrue(hidden.contains(ids[ids.count - n - 1]), "one row older is hidden")
        let grown = TimelineTail.accessibilityHidden(ids: ids + [Int64(TimelineTail.rows + 1)])
        XCTAssertTrue(grown.contains(ids[ids.count - n]), "a new row pushes the boundary by one")
        XCTAssertTrue(TimelineTail.accessibilityHidden(ids: Array(Int64(1)...Int64(n))).isEmpty, "short room: nothing hidden")
        XCTAssertTrue(TimelineTail.accessibilityHidden(ids: []).isEmpty)
        XCTAssertLessThan(n, TimelineTail.rows, "the window is smaller than the eager tail")
    }

    /// #927 E3: 화면 보고 전의 기본값은 E2 창보다 좁다 — 진입 직후 최신 몇 행만 트리에 남고, 나머지는 화면에 걸쳤다는 보고가 올린다.
    func testUnreportedAccessibilityWindowIsNarrowerThanTheLegacyWindow() {
        let keep = TimelineTail.unreportedAccessibleRows
        let ids = Array(Int64(1)...Int64(TimelineTail.rows))
        let hidden = TimelineTail.accessibilityHidden(ids: ids, keep: keep)
        XCTAssertEqual(hidden.count, TimelineTail.rows - keep)
        XCTAssertFalse(hidden.contains(ids.last!), "the newest row stays accessible before any report")
        XCTAssertFalse(hidden.contains(ids[ids.count - keep]))
        XCTAssertTrue(hidden.contains(ids[ids.count - keep - 1]))
        XCTAssertTrue(TimelineTail.accessibilityHidden(ids: ids).isSubset(of: hidden), "everything the legacy window hides is hidden here too")
        XCTAssertLessThan(keep, TimelineTail.accessibleRows)
        XCTAssertGreaterThan(keep, 0, "the newest rows must not drop out of the tree while reports are pending")
        XCTAssertEqual(TimelineTail.accessibilityHidden(ids: ids, keep: 0).count, ids.count)
        XCTAssertEqual(TimelineTail.accessibilityHidden(ids: ids, keep: -3).count, ids.count, "a negative keep is treated as zero")
        XCTAssertGreaterThan(TimelineTail.onScreenThreshold, 0)
        XCTAssertLessThan(TimelineTail.onScreenThreshold, 0.01, "a report many screens tall still counts as on screen when a part shows")
    }

    /// #497 A6: 진입 때 보이는 기본 창(`AppModel.timelineLimit` 행)은 전부 꼬리(실제 높이) — LazyVStack 미배치 행 추정치가 없다.
    /// lazy 부분은 #472 페이징으로 과거 글을 위에 붙인 뒤에만 생긴다.
    func testDefaultWindowIsEntirelyEager() {
        XCTAssertEqual(TimelineTail.rows, AppModel.timelineLimit)
        let window = Array(Int64(1)...Int64(AppModel.timelineLimit))
        XCTAssertEqual(TimelineTail.start(ids: window, anchor: nil), 0, "entry: no lazy rows")
        XCTAssertEqual(TimelineTail.start(ids: window + [Int64(AppModel.timelineLimit) + 1], anchor: window[0]), 0,
                       "a new message keeps everything eager")
        let paged = Array(Int64(1 - AppModel.olderPage)...Int64(AppModel.timelineLimit))
        XCTAssertEqual(TimelineTail.start(ids: paged, anchor: window[0]), AppModel.olderPage, "after paging only the older page is lazy")
    }

    /// #497 A6: 바닥 앵커가 자리를 놓쳤다(build 55: 표지 5273 에 멈춘 채 following) — 새 글 때 한 번 되돌릴 조건.
    func testAnchorLostBottomOnlyWhenFollowingAndFarFromTheBottom() {
        XCTAssertTrue(ScrollFollow.anchorLostBottom(following: true, sentinelBottom: 5_273, viewportHeight: 598))
        XCTAssertFalse(ScrollFollow.anchorLostBottom(following: true, sentinelBottom: 582, viewportHeight: 598), "at the bottom (padding)")
        XCTAssertFalse(ScrollFollow.anchorLostBottom(following: true, sentinelBottom: 598 + ScrollFollow.nearBottom, viewportHeight: 598),
                       "within nearBottom")
        XCTAssertFalse(ScrollFollow.anchorLostBottom(following: false, sentinelBottom: 5_273, viewportHeight: 598), "reading older: leave it")
        XCTAssertFalse(ScrollFollow.anchorLostBottom(following: true, sentinelBottom: 5_273, viewportHeight: 0), "viewport not measured")
        XCTAssertFalse(ScrollFollow.anchorLostBottom(following: true, sentinelBottom: .infinity, viewportHeight: 598), "sentinel not measured")
    }

    /// build 41 오너 보고: 사진 한 장에 채팅 없이 배경만 — 내용이 화면보다 긴데 바닥 표지가 화면 위쪽에서 끝나면 내용 끝을 지난 것.
    func testPastContentEndIsDetected() {
        XCTAssertTrue(ScrollFollow.isPastContentEnd(sentinelBottom: -300, viewportHeight: 620, contentHeight: 5_000, sinceDrag: 10),
                      "everything above the viewport: blank screen")
        XCTAssertTrue(ScrollFollow.isPastContentEnd(sentinelBottom: 400, viewportHeight: 620, contentHeight: 5_000, sinceDrag: 10),
                      "a large empty band below the last message")
        XCTAssertFalse(ScrollFollow.isPastContentEnd(sentinelBottom: 604, viewportHeight: 620, contentHeight: 5_000, sinceDrag: 10),
                       "resting at the bottom (sentinel = viewport - padding)")
        XCTAssertFalse(ScrollFollow.isPastContentEnd(sentinelBottom: 560, viewportHeight: 620, contentHeight: 5_000, sinceDrag: 10),
                       "a small bounce at the end")
        XCTAssertFalse(ScrollFollow.isPastContentEnd(sentinelBottom: 300, viewportHeight: 620, contentHeight: 5_000, sinceDrag: 0.2),
                       "finger just lifted: rubber-band, not a stuck offset")
        XCTAssertFalse(ScrollFollow.isPastContentEnd(sentinelBottom: 300, viewportHeight: 620, contentHeight: 400, sinceDrag: 10),
                       "short timeline: the empty space below is normal")
        XCTAssertFalse(ScrollFollow.isPastContentEnd(sentinelBottom: .infinity, viewportHeight: 620, contentHeight: 5_000, sinceDrag: 10),
                       "not measured yet")
        XCTAssertFalse(ScrollFollow.isPastContentEnd(sentinelBottom: -300, viewportHeight: 0, contentHeight: 5_000, sinceDrag: 10),
                       "viewport not measured yet")
    }
}
