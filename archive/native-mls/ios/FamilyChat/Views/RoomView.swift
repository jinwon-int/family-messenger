// §9-4 방 화면: `MessageStore` 타임라인 + 작성창 + 첨부(사진·파일 ≤256 KiB) + 초대(§12-E). 내 메시지 오른쪽, 상대 왼쪽에 보낸 기기·actor. 봇 배지는 L3 의 actor 판정 뒤.
import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers
import QuickLook
import FamilyMLSCore

struct RoomView: View {
    @EnvironmentObject private var model: AppModel
    /// #405 P3: 방 전환·목록 복귀(단축키) · 이 기기 읽음 표시.
    @EnvironmentObject private var navigator: Navigator
    @EnvironmentObject private var prefs: LocalPrefs
    /// 작성창에 커서가 있는가 — `ComposerTextView`(UITextView)가 입력 시작·끝을 알려 주고, 앱이 바꾸면 커서를 넣고 뺀다.
    @State private var composerFocused = false
    /// iOS 16 `onChange` 는 새 값만 준다 — 줄바꿈 하나가 막 들어왔는지 보려고 직전 글을 쥔다.
    @State private var previousDraft = ""
    @Environment(\.dismiss) private var dismiss
    /// 디자인 1차: 테마(밤/낮불) 색 토큰.
    @Environment(\.hande) private var p
    let room: RoomID
    @State private var draft = ""
    /// 저장된 초안을 작성창에 채우는 중 — 그 한 번의 `onChange(of: draft)` 는 사용자 입력이 아니다.
    @State private var restoringDraft = false
    @State private var messages: [AppModel.TimelineItem] = []
    /// #398: 최하단을 따라가는 중인가 — 방 진입·새 메시지 때 켜지고, 사용자가 끌어 올리면 꺼진다.
    @State private var followLatest = true
    /// 메시지 칸의 마지막 높이(키보드·작성창 높이 변화 감지용, `ScrollFollow.shouldRescrollOnResize`).
    @State private var viewportHeight: Double = 0
    /// 목록 내용의 마지막 높이(진입 직후 실제 배치·이미지 로딩으로 커지면 다시 최하단, `ScrollFollow.shouldRescrollOnContentGrowth`).
    @State private var contentHeight: Double = 0
    /// 타임라인 칸의 너비 — 넓은 뒤로가기 스와이프의 「왼쪽 3/5」 기준(`BackSwipe`).
    @State private var timelineWidth: Double = 0
    @State private var showInvite = false
    /// 방별 알림(mute.go): `POST /mute` 실패 알림.
    @State private var muteFailed = false
    /// 「사진 보내기」 선택 창에서 고른 사진(여러 장, 누른 순서 — `PhotoBatch`). 받자마자 비운다.
    @State private var pickedPhotos: [PhotosPickerItem] = []
    /// 종전 시스템 선택 창 — 사진 보관함 권한을 거절한 사람에게(`PhotoLibraryAccess.Route.system`).
    @State private var showPhotoPicker = false
    /// 사진 보관함 선택 창(끌어서 여러 장 고르기, 오너 요청 2026-12-14) — 보관함 권한을 허용했거나 「선택한 사진만」.
    @State private var showLibraryPicker = false
    /// 사진 여러 장을 보내는 중: (지금 몇 번째, 모두 몇 장). 한 장이면 nil — 종전 「첨부 준비 중…」.
    @State private var photoBatchStep: (current: Int, total: Int)?
    @State private var showFileImporter = false
    @State private var showCamera = false // #947 「사진 찍기」
    /// 「선택해서 복사」 창에 띄울 글(말풍선 꾹 누르기 메뉴). 행이 아니라 방에 둔다 — lazy 행이 화면 밖으로 나가도 창이 닫히지 않게.
    @State private var selecting: SelectableMessage?
    /// 꾹 누르기 「답장」으로 고른 글 — 작성창 위 띠로 보이고, 보낼 때 본문 앞에 인용 한 줄로 붙는다(2026-11-09).
    @State private var replying: ReplyTarget?
    /// #908: 이번 작성창 포커스가 「답장」(밀어서 · 꾹 누르기)에서 왔다 — `onChange(of: composerFocused)` 가 최신 글로 내리지 않고
    /// 한 번 쓰고 지운다. 이미 작성창에 커서가 있던 답장은 포커스 변화가 없으므로 켜지 않는다(다음 직접 진입을 막지 않게).
    @State private var replyFocusPending = false
    @State private var attachBusy = false
    /// #405 P1: 승인 요청 seq → 상태(허락/거절 버튼을 보일지).
    @State private var approvalStates: [Int64: AgentApproval.State] = [:]
    /// agent-choices-v1(#620): 선택지가 있는 에이전트 글 seq → 선택지 + 상태(open/answered/dismissed/closed). 타임라인에서 계산(저장 안 함).
    @State private var choiceCards: [Int64: AgentChoices.Card] = [:]
    /// 「내 차례」 카드(선택지 · 직접 답변)에서 「보내기」·「답변 안 함」(#1009)을 눌러 보내는 중인 질문 글 seq — 그동안 그 카드는 비활성.
    @State private var choiceSending: Set<Int64> = []
    /// 선택지 카드의 체크(글 seq → 번호). 카드가 아니라 방이 들고 있어 §3.1(#629) ⌥1~9 단축키도 같은 선택을 토글한다.
    @State private var choiceSelections: [Int64: Set<Int>] = [:]
    /// #954 보고서 카드를 사용자가 직접 접거나(true) 펼친(false) 글 seq — 다시 그려도(lazy 행이 다시 생겨도) 그대로. 이 방 화면이 열려 있는
    /// 동안만(저장 안 함, 웹 `reportFoldChoice`). 손대지 않은 카드는 아래 기본값을 따른다.
    @State private var reportFoldChoice: [Int64: Bool] = [:]
    /// #1029(오너 선택 2026-12-11): 이 seq 보다 오래된 보고서 카드는 기본 접힘(Core `ReportFold` — 방의 마지막 보고서 3개만 펼침).
    /// 방에 들어올 때 한 번 정하고 고정한다(들어온 뒤 새로 온 보고서는 펼친 채 — 읽는 중에 위 카드가 접혀 화면이 밀리지 않게).
    @State private var reportFoldBelow: Int64?
    /// 리디자인 4차 1b(#954 ④): 방의 열린 「내 차례」(Core `AgentChoices.openTurn` — 열린 카드 먼저, 없으면 직접 답변). 타임라인에서 계산(저장 안 함).
    /// #1039(§10.6): 열린 차례 목록(Core `AgentChoices.openTurns` — 오래된 것 먼저, §10 질문은 여럿).
    @State private var openTurns: [AgentChoices.OpenTurn] = []
    /// 답(또는 「답변 안 함」)을 이 기기가 아닌 곳(내 다른 기기)에서 보낸 answered·dismissed 카드 seq — 접힌 줄 「다른 기기에서 보냄」
    /// (웹 `sentElsewhere` — #1009: 바로 다음 글이 아니라 Core 가 답으로 판정한 글 `Card.by` 의 보낸 기기).
    @State private var choicesAnsweredElsewhere: Set<Int64> = []
    /// 열린 차례 카드가 타임라인 보이는 칸 안에 있다 — 아니면 입력창 위 도크. 실측 전에는 보인다고 둔다(도크 깜빡임 방지).
    /// #1039: 카드가 타임라인 보이는 칸 안에 있는 열린 차례(질문 글 seq) — 나머지는 도크에 줄로 쌓는다. 새 차례는 실측 전까지 보인다고 둔다.
    @State private var visibleTurnCards: Set<Int64> = []
    /// #405 시간 표시: 행별 시간 보임 여부 · 날짜 구분선.
    @State private var stamps: [Int64: TimelineStamps.Stamp] = [:]
    /// 사진 묶음(오너 요청 2026-12-14, Core `PhotoAlbums`): 연달아 온 사진은 첫 사진 행이 묶음 말풍선 하나로 그리고 나머지 행은 그리지 않는다.
    /// 읽음·카드·스크롤 등 다른 계산은 그대로 `messages`(모든 글)를 쓴다 — 그려진 행이 필요한 곳(스크롤 대상·키 이동)만 `rowID`·`shownIDs`.
    @State private var albums = PhotoAlbums.Layout.empty
    /// lead seq → 묶음의 타임라인 항목(그 순서).
    @State private var albumItems: [Int64: [AppModel.TimelineItem]] = [:]
    /// 최하단 표지(높이 1pt, 항상 있음) — 진입·새 메시지·내용 증가 때의 스크롤 목표. 「생각하는 중」 줄은 에이전트가 바로 답하는 방
    /// (family-acc)에서는 높이 0이라 그 줄을 목표로 삼으면 끝까지 가지 않았다(오너 보고 build 31: family 는 되고 family-acc 는 2~3번째).
    private static let bottomSentinelID: Int64 = -2
    /// #472: 맨 위 표지(높이 1pt) — 위로 끌어 올려 이 표지가 가까워지면 과거 글을 한 페이지 더 읽어 위에 붙인다.
    private static let topSentinelID: Int64 = -3
    /// 과거 글을 붙이는 중(한 번에 한 페이지 — 표지 측정이 연달아 와도 중복 읽기 없음).
    @State private var olderBusy = false
    /// #497: 위로 읽는 동안 아래에 새 글이 왔다 — 「새 메시지」 버튼(누르면 최하단).
    @State private var hasNewBelow = false
    /// #497: 프레임마다 바뀌는 실측·스크롤 명령 합치기(참조 상자 — 바꿔도 body 를 다시 그리지 않는다).
    @State private var tracking = ScrollTracking()
    /// 꼬리(lazy 아님)가 시작하는 index · 그 첫 행의 id. LazyVStack 은 화면 밖 행을 만들지 않아, 긴 마지막 글 아래의 바닥 표지가 생성되지
    /// 않으면 측정 보정이 돌지 않고 `scrollTo` 는 추정 위치에 멈춘다(오너 보고 build 33) — 꼬리는 항상 실제 높이라 표지 측정과 `scrollTo` 가
    /// 정확하다. 경계는 **행 id 로 고정**(`TimelineTail`): 종전 "마지막 3행"은 새 글마다 행이 LazyVStack 으로 이사해 추정치가 흔들렸다.
    /// #497 A6: 진입 때 꼬리 = 기본 창 전체(`TimelineTail.rows == AppModel.timelineLimit`)라 `tailStart` 는 0 — lazy 부분은 #472 페이징으로
    /// 과거 글을 위에 붙인 뒤에만 생긴다(미배치 행 추정치가 진입·바닥 추종 중에는 존재하지 않는다).
    @State private var tailStart = 0
    @State private var tailAnchor: Int64?
    /// 대화 읽기 ↑/↓ 로 지난번에 옮겨 간 말풍선(seq). 읽기를 새로 시작하면(Esc·End·작성창 복귀) 비운다 — 마지막 말풍선에서 다시 시작.
    @State private var keyCursor: Int64?
    /// 타임라인 뒤의 UIScrollView — 대화 읽기 ↑/↓ 픽셀 이동(`scrollByPixels`).
    @State private var timelineScroll = TimelineScrollHandle()
    /// 설정 「↑/↓ 키 이동」(`HardwareKeys.ArrowScrollStep`) — 기본 보통(보이는 칸의 1/3), 말풍선 = 종전 방식.
    @AppStorage(HardwareKeys.ArrowScrollStep.storageKey) private var arrowStepRaw = HardwareKeys.ArrowScrollStep.standard.rawValue
    /// 선택 모드(웹 캐럿 모드의 iOS 판): `keyCursor` 말풍선에 점선 테두리. Esc(대화 읽기)로 켜고 Esc 로 끈다.
    @State private var selectingByKey = false
    /// 「복사했습니다」(선택 모드 ⌘C).
    @State private var toast: String?
    /// 「내 마지막 말」 패널이 내려와 있다(우측 상단 버튼으로 여닫음, 오너 2026-11-19). 방을 나가면 닫는다.
    @State private var showLastSent = false

    var body: some View {
        VStack(spacing: 0) {
            // 디자인 2차 2d: 릴레이에 닿지 않는 동안 제목 아래 배너 한 줄(붉은 잉걸 10% 면 + 45% 선, 좌우 16). 연결되면 교체 없이 사라진다.
            if model.reconnecting {
                HandeBanner(kind: .warn, text: Strings.relayUnreachableBanner)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(.opacity)
                    .accessibilityIdentifier("room-reconnecting")
            }
            // #813·#942: 이 방이 릴레이와 어긋났다 — 어긋난 동안 방 위 경고 안내(웹 app.js 방 notice, warn). 알리기만 하고 보내기는 막지 않는다.
            // ⛔ 정지가 더 세다: 정지 안내 상자가 보이는 방에는 띄우지 않는다.
            if haltedReason == nil, model.relayDiverged[room] != nil {
                HandeBanner(kind: .warn, text: Strings.relayDiverged)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(.opacity)
                    .accessibilityIdentifier("room-relay-diverged-notice")
            }
            // #385: 타임라인은 seq 오름차순(오래된 것이 위)이라 기본 ScrollView 는 최상단에서 열린다.
            // 진입 시 최신 메시지(최하단)로 바로 가고, 새 메시지가 붙으면 따라 내려간다.
            ScrollViewReader { proxy in
              VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        // #927 E3: 화면에 걸친 행만 접근성 트리에 올린다(배치는 그대로 — `OnScreenAccessibility`). iOS 17 이하는 E2 그대로
                        // 최근 `TimelineTail.accessibleRows` 행. 아래 두 집합은 그 기본값(E2 창 · 화면 보고 전의 최근 행)이다.
                        let timelineIds = shownIDs
                        let a11yHidden = TimelineTail.accessibilityHidden(ids: timelineIds)
                        let a11yUnreportedHidden = TimelineTail.accessibilityHidden(ids: timelineIds, keep: TimelineTail.unreportedAccessibleRows)
                        // #472: 맨 위 표지의 **실제** 위치 — 위로 읽으러 올라와 표지가 가까워지면 과거 글을 더 읽는다(onAppear 는 삽입 때 한 번만
                        // 불려 쓸 수 없다; 바닥 표지와 같은 preference 실측).
                        Color.clear.frame(height: 1).id(Self.topSentinelID)
                            .background(GeometryReader { geo in
                                Measured(value: Double(geo.frame(in: .named("timeline")).maxY)) { topSentinelChanged($0, proxy) }
                            })
                            // ↑/↓ 픽셀 이동용 — 행 바깥(가로 스크롤 표·코드 블록보다 먼저 타임라인 스크롤 뷰를 만나게).
                            .background(TimelineScrollViewFinder(handle: timelineScroll))
                        // 오래된 글은 lazy(화면에 보일 때 만든다).
                        LazyVStack(alignment: .leading, spacing: 8) {
                            // 사진 묶음의 lead 가 아닌 사진은 lead 행이 함께 그린다(`albums`).
                            ForEach(lazyRows) { item in
                                // 2차 계측: 손을 댄 직후 lazy 행이 새로 만들어지면(=새 측정 → 추정치 변동) 그 사실을 남긴다.
                                Group { row(item, proxy) }
                                    .onScreenAccessibility(id: item.id, recentHidden: a11yHidden, unreportedHidden: a11yUnreportedHidden)
                                    .onAppear {
                                        let sinceDrag = Date().timeIntervalSince(tracking.lastDrag)
                                        if sinceDrag < 3 { model.noteScroll("\(room) lazy-appear \(item.id) sinceDrag=\(Int(sinceDrag * 1000))ms") }
                                    }
                            }
                        }
                        // 꼬리는 lazy 가 아니다: 최근 행·바닥 표지가 항상 실제 높이로 존재해야 `scrollTo` 와 표지 측정이 정확하다.
                        // 새 글은 늘 여기에 붙는다(경계 고정 — `TimelineTail`).
                        ForEach(tailRows) { item in
                            row(item, proxy)
                                .onScreenAccessibility(id: item.id, recentHidden: a11yHidden, unreportedHidden: a11yUnreportedHidden)
                        }
                        // 「…의 답 기다리는 중」 줄은 오너 요청(2026-11-01)으로 없앴다 — 실제 작업 신호는 아래 활동 줄이 보여 준다.
                        // 리디자인 4차 1a(#954 ⑥) 활동 줄: status-v1(#560) 줄(보낸이마다 하나 — 제자리 갱신, 답이 오면·5분 뒤 사라짐) 다음
                        // 입력 중(#562 — 머리글에서 옮겨 옴). 저장하지 않는다(안 읽음 · 새 메시지 판정 밖).
                        let lines = activityLines
                        ForEach(lines) { line in
                            ActivityLineRow(line: line, name: model.personNames.participant(device: line.sender), first: line.id == lines.first?.id)
                        }
                        Color.clear.frame(height: 1).id(Self.bottomSentinelID)
                            // 표지의 **실제** 위치(스크롤 뷰 좌표) — 배치가 끝난 뒤 표지가 화면 아래에 남아 있으면 한 번 더 맞춘다.
                            .background(GeometryReader { geo in
                                Measured(value: Double(geo.frame(in: .named("timeline")).maxY)) { bottomSentinelChanged($0, proxy) }
                            })
                    }
                    .padding()
                    // 내용이 커지면(lazy 행의 실제 배치·이미지 로딩·구분선) 따라가는 중일 때 최하단을 다시 맞춘다.
                    .background(GeometryReader { geo in
                        Measured(value: Double(geo.size.height)) { contentHeightChanged($0, proxy) }
                    })
                }
                .coordinateSpace(name: "timeline")
                // alert-refs-v1: 플릿 알림 말풍선의 `#번호`(hande-alert://<번호>) 는 시스템에 넘기지 않고 원래 알림으로 이동.
                .environment(\.openURL, OpenURLAction { url in
                    guard let id = AlertRefs.id(from: url) else { return .systemAction }
                    jumpToAlert(id, proxy)
                    return .handled
                })
                // #497 A4(오너 build 51 기록으로 확정: 손을 댄 순간 앱의 스크롤 명령 없이 화면이 위로 밀림 = LazyVStack 의 미배치 행이
                // 실체화·재추정되며 내용 높이가 바뀌는데 스크롤 위치가 **위 기준**이라 보이는 행이 밀린다). 바닥 기준으로 바꾼다 —
                // 내용·칸 크기가 바뀌어도 바닥과의 거리를 유지하므로 위쪽 추정치가 아무리 바뀌어도 보이는 행은 그대로. iOS 16 은 종전대로.
                .modifier(BottomAnchoredTimeline())
                // 방을 나가면 창을 기본(최신 `timelineLimit` 건)으로 되돌린다 — 폴링마다 큰 창을 읽지 않는다.
                // #497: 사진 전체 화면 보기가 떠서 불린 경우는 나간 것이 아니다(닫으면 보던 자리 그대로).
                .onDisappear {
                    guard !PhotoViewerPresence.active else { return }
                    model.resetTimelineWindow(room: room)
                    showLastSent = false
                    model.roomHidden(room)   // #659: 바퀴가 이 방을 다시 "변화 없으면 건너뛰기" 대상으로 본다.
                }
                // 손가락으로 끌면(위로 읽으러 감) 늦은 이미지 로딩이 화면을 끌어내리지 않게 한다.
                // #497: 손을 떼고 맨 아래에 멈추면 다시 따라간다(`ScrollFollow.shouldRefollow`).
                .simultaneousGesture(DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        // 2차 계측: 끌기 시작 시점의 자리(그 뒤 높이 변화·표지 이동과 비교).
                        if Date().timeIntervalSince(tracking.lastDrag) > 0.5 {
                            model.noteScroll("\(room) drag-start dy=\(Self.pt(value.translation.height)) sentinel=\(Self.pt(tracking.sentinelBottom)) "
                                             + "content=\(Self.pt(contentHeight)) viewport=\(Self.pt(viewportHeight)) following=\(followLatest)")
                        }
                        tracking.lastDrag = Date()
                        if followLatest { followLatest = false }
                    }
                    .onEnded { value in
                        model.noteScroll("\(room) drag-end dy=\(Self.pt(value.translation.height)) sentinel=\(Self.pt(tracking.sentinelBottom)) content=\(Self.pt(contentHeight))")
                        tracking.lastDrag = Date()
                        DispatchQueue.main.asyncAfter(deadline: .now() + ScrollFollow.settleDelay + 0.1) { refollowIfSettledAtBottom() }
                    })
                // 오너 2026-11-04: 넓은 뒤로가기 — 타임라인 왼쪽 3/5(2026-11-05 넓힘, 종전 2/5) 안에서 시작해 오른쪽으로 밀고 손을 떼면 목록으로(판정 `BackSwipe`).
                // 손가락을 따라 밀리지는 않는다(공개 API만). 기본 가장자리 스와이프는 그대로 — 둘 다 와도 `backToList` 는 같은 결과다.
                // 작성창에는 붙이지 않는다(글자 선택 끌기와 섞이지 않게). 창이 떠 있거나 맨 위가 아니면 쓰지 않는다(`keysBlocked`).
                // #829(오너 2026-11-17): 가로로 넘치는 표·코드 블록 위에서 시작한 끌기는 그 블록의 스크롤 몫 — 뒤로가지 않는다.
                // 끌기가 인식된 첫 변화에서 한 번만 잰다(`TimelineScrollHandle.sideScrollBlocks`). #1144: 맨 왼쪽에 있는 블록은 제외하지 않는다.
                // #1144 D(오너 2026-12-20 「여러 번 밀어야 한 번 됨」): 뒤로가지 않은 오른쪽 밀기는 이유를 진단 기록에 남긴다 —
                // `back-swipe no reason=<BackSwipe.Rejection|blocked|cancelled>`. SwiftUI 는 취소된 끌기에 onEnded 를 부르지 않으므로,
                // 앞 끌기가 끝나지 않은 채 다음 끌기가 시작되면 그때 앞 끌기를 `cancelled` 로 적는다(상태는 참조 상자 — body 를 다시 그리지 않는다).
                .simultaneousGesture(DragGesture(minimumDistance: 20)
                    .onChanged { value in
                        let previous = tracking.backSwipeStart
                        guard previous != value.startLocation else {
                            tracking.backSwipeLast = value.translation
                            return
                        }
                        if let previous {
                            noteBackSwipeRejected("cancelled", start: previous, translation: tracking.backSwipeLast)
                        }
                        tracking.backSwipeStart = value.startLocation
                        tracking.backSwipeLast = value.translation
                        tracking.backSwipeOnSideScroll = backSwipeStartsOnSideScroll(value.startLocation)
                    }
                    .onEnded { value in
                        let onSideScroll = tracking.backSwipeStart == value.startLocation
                            ? tracking.backSwipeOnSideScroll : backSwipeStartsOnSideScroll(value.startLocation)
                        tracking.backSwipeStart = nil
                        tracking.backSwipeLast = .zero
                        let rejected: String? = keysBlocked ? "blocked"
                            : BackSwipe.rejection(startX: Double(value.startLocation.x), width: timelineWidth,
                                                  dx: Double(value.translation.width), dy: Double(value.translation.height),
                                                  startedOnSideScroll: onSideScroll)?.rawValue
                        if let rejected {
                            noteBackSwipeRejected(rejected, start: value.startLocation, translation: value.translation)
                            return
                        }
                        model.noteScroll("\(room) back-swipe x=\(Self.pt(value.startLocation.x)) dx=\(Self.pt(value.translation.width)) width=\(Self.pt(timelineWidth))")
                        navigator.backToList()
                    })
                .background(GeometryReader { geo in
                    Measured(value: Double(geo.size.width)) { timelineWidth = $0 }
                })
                // #497: 위로 읽는 중에 새 글이 왔다 — 화면은 그대로 두고 버튼으로 알린다.
                .overlay(alignment: .bottom) {
                    if hasNewBelow {
                        Button {
                            followLatest = true
                            hasNewBelow = false
                            scrollToLatest(proxy, animated: true)
                        } label: {
                            // 디자인 2차 2d: 높이 36 알약 — 면 #1C2136(밤)/종이 면(낮불) + 따뜻한 선 30%, 주황 점 + 「새 메시지 ↓」. 개수 없음.
                            HStack(spacing: 6) {
                                Circle().fill(p.ember).frame(width: 7, height: 7).accessibilityHidden(true)
                                Text(Strings.newMessagesBelow)
                                Image(systemName: "arrow.down").font(.system(size: 12, weight: .semibold))
                            }
                            .font(.system(size: 14))
                            .foregroundStyle(p.ink)
                            .padding(.horizontal, 16)
                            .frame(height: 36)
                            .background(Capsule().fill(p.isLight ? p.surface : HandeToast.nightFill))
                            .overlay(Capsule().stroke(p.isLight ? p.stroke : HandeToast.nightStroke, lineWidth: p.lineWidth))
                            .shadow(color: Color.black.opacity(0.35 * p.glow), radius: 7, y: 4)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Strings.newMessagesBelow)
                        .padding(.bottom, 10)
                        .transition(.opacity)
                    }
                }
                // 키보드가 올라오거나 작성창이 커져 칸이 줄면 최신 메시지를 키보드 바로 위로 다시 맞춘다.
                // build 51 오너 기록: 모든 scroll 줄이 `viewport=0` — PreferenceKey 경로로는 칸 높이가 한 번도 오지 않아 실측 보정 4종
                // (`needsBottomCorrection`·`isPastContentEnd`·`shouldRefollow`·키보드)이 전부 죽어 있었다. GeometryReader 가 잰 값을 바로 보고한다.
                .background(GeometryReader { geo in
                    Measured(value: Double(geo.size.height)) { viewportChanged($0, proxy) }
                })
                // 쓰려고 작성창을 누르면 = 최신 대화에 답하는 중: 따라가기를 다시 켜고 최하단으로 간다(하드웨어 키보드는 칸이 안 줄어 여기서만 맞춘다).
                .onChange(of: composerFocused) { focused in
                    guard focused else { return }
                    selectingByKey = false
                    let fromReply = replyFocusPending
                    replyFocusPending = false
                    // #908: 답장으로 들어온 포커스는 답할 글 자리를 지킨다(따라가기는 `startReply` 가 이미 껐다).
                    guard ScrollFollow.followOnComposerFocus(fromReply: fromReply) else {
                        model.noteScroll("\(room) composer-focus from=reply following=\(followLatest) → stay")
                        return
                    }
                    followLatest = true
                    hasNewBelow = false
                    scrollToLatest(proxy, animated: true)
                }
                // 하드웨어 키보드(웹 한데 단축키 동등성): 작성창이 먼저 써 버리는 키도 GameController 로 받는다(`HardwareKeyRouter`).
                .onReceive(HardwareKeyRouter.shared.presses) { handleKey($0, proxy) }
                .onAppear {
                    guard !PhotoViewerPresence.active else { return }
                    reload()
                    decideReportFold()   // #1029: 첫 배치 전에(같은 갱신 안에서) 지난 보고서를 접어 둔다
                    model.roomShown(room)   // #659: 보이는 방은 매 바퀴 GET(타이핑·읽음 위치 갱신).
                    model.noteScroll("\(room) appear rows=\(messages.count) tail=\(messages.count - tailStart) viewport=\(Self.pt(viewportHeight)) "
                                     + "content=\(Self.pt(contentHeight)) anchor=\(BottomAnchoredTimeline.mode)")
                    followLatest = true
                    hasNewBelow = false
                    scrollToLatest(proxy, animated: false)
                }
                // #497: 이 방의 신호만 본다. 새 행이 있을 때만 움직인다 — 내 글은 최하단(부드럽게), 남의 글은 따라가는 중이면
                // 애니메이션 없이 한 번, 위로 읽는 중이면 「새 메시지」 버튼. 종전엔 어느 방의 신호든 따라가기를 켜고 애니메이션으로 내렸다.
                .onChange(of: model.roomRevision(room)) { _ in
                    let before = Set(messages.map(\.id))
                    reload()
                    let arrival = ScrollFollow.arrival(before: before, after: messages.map {
                        (id: $0.id, fromThisDevice: $0.outgoing != nil || $0.record.senderDevice == model.deviceId)
                    })
                    let action = ScrollFollow.afterReload(following: followLatest, arrival: arrival)
                    if arrival.mine || arrival.others {
                        model.noteScroll("\(room) new=\(arrival.mine ? "mine " : "")\(arrival.others ? "others" : "") rows=\(messages.count) tail=\(messages.count - tailStart) "
                                         + "following=\(followLatest) sentinel=\(Self.pt(tracking.sentinelBottom)) viewport=\(Self.pt(viewportHeight)) → \(action)")
                    }
                    switch action {
                    case .followAnimated:
                        followLatest = true
                        hasNewBelow = false
                        scrollToLatest(proxy, animated: true)
                        verifyPositionSoon(proxy)
                    case .follow:
                        // 앵커가 있으면 바닥 거리를 유지한 채 새 행이 아래에 붙어 그대로 보인다 — 명령을 내지 않는다(겹치면 꿈틀).
                        // #497 A6: 단, 앵커가 자리를 놓친 상태(build 55: 표지 5273 에 멈춘 채 following)면 새 글 때 한 번 바닥으로 되돌린다.
                        if !Self.anchored {
                            scrollToLatest(proxy, animated: false)
                        } else if ScrollFollow.anchorLostBottom(following: followLatest, sentinelBottom: tracking.sentinelBottom,
                                                                viewportHeight: viewportHeight) {
                            correctBottom(proxy, reason: "follow-anchor-lost")
                        }
                        verifyPositionSoon(proxy)
                    case .markNewBelow:
                        hasNewBelow = true
                        verifyPositionSoon(proxy)
                    case .stay:
                        verifyPositionSoon(proxy)
                    }
                }
                // 리디자인 4차 1b(#954 ④): 열린 「내 차례」 카드가 타임라인 보이는 칸 밖이면 입력창 바로 위 도크(웹 `turnDock`).
                // 꺼진 자리에는 없다(`dockTurn`). 도크가 생기면 칸이 줄 뿐이라 카드가 보이게 되지 않는다(깜빡임 없음).
                if !dockRows.isEmpty {
                    TurnDock(rows: dockRows) { jumpToTurn($0, proxy) }
                        .transition(.opacity)
                }
              }
              // #405 P1 → 오너 2026-11-19: 「내 마지막 말」은 늘 붙어 있지 않고 우측 상단 버튼(`lastSentToolbarButton`)을 누를 때만
              // 위에서 내려온다. 타임라인 위에 겹쳐 그려(오버레이) 대화 칸 높이가 바뀌지 않는다 — 바닥 기준 스크롤 위치가 흔들리지 않는다.
              .overlay(alignment: .top) { lastSentPanel(proxy) }
              .clipped() // 내려오는 동안 제목 줄 위로 삐져나오지 않게.
              // 디자인 2차 2f: 꺼진 자리의 지난 말풍선은 60% 흐림(목록 행 흐림과 같은 값).
              .opacity(haltedReason == nil ? 1 : 0.6)
            }
            if let error = model.lastError {
                // 긴 오류가 대화를 가리지 않게 두 줄까지만(연결 끊김은 여기 오지 않고 제목 아래 「연결 중입니다…」). 주의색은 붉은 잉걸 + 글자.
                Text(error).font(.footnote).foregroundStyle(p.warn).lineLimit(2).padding(.horizontal)
            }
            if attachBusy {
                Text(photoBatchStep.map { Strings.attachPhotosProgress($0.current, $0.total) } ?? Strings.attachPreparing)
                    .font(.footnote).foregroundStyle(p.inkDim).padding(.horizontal)
            }
            if let halted = haltedReason {
                // 디자인 2차 2f: 입력창 자리를 안내 상자로 교체 — 장작 아이콘 + 한 문장 이유 + 운영자 안내 + 작은 주황 링크(보고·지우기·다시 참여 준비).
                HaltedRoomCard(room: room, reason: halted, onForgotten: { dismiss() })
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                    .accessibilityIdentifier("room-halted-notice")
            } else {
                composer
            }
        }
        .background(CampfireBackground())
        .background(keyboardShortcuts)
        .background(AgentChoiceKeyCommands(card: openChoiceKeyCard, perform: choiceKey))
        .handeToast($toast)
        .navigationTitle(model.personNames.roomLabel(room))   // #1077 v1.1: 노드 개인방은 주인이 정한 봇 이름
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 오너 2026-11-19: 바 가운데에는 방 이름 한 줄만(자리 요약 줄 「●●● 가족 · ● 불지기」는 없앴다 — 대화 칸을 위까지).
            // 제목 칸이 길면 UIKit 이 칸을 옆으로 밀어 방 이름이 화면 가운데에서 벗어난다. 꺼진 자리·연결 중은 작성창 자리 안내·경고 배너가 알린다.
            // 입력 중(#562)은 리디자인 4차 1a(#954 ⑥)부터 머리글이 아니라 타임라인 맨 아래 활동 줄(「쩡이 입력 중」)에 있다.
            ToolbarItem(placement: .principal) {
                Text(model.personNames.roomLabel(room)).font(.headline).foregroundStyle(p.ink).lineLimit(1)
            }
            // 오너 2026-11-19: 우측 아이콘(💬 · 🔔 · 초대)은 **한 항목 안의 좁은 HStack** — 따로 둔 ToolbarItem 셋은 시스템 간격이 넓어
            // 오른쪽이 길어지고, 그만큼 제목(방 이름)이 가운데에서 밀렸다. 칸 규격은 `Hande.toolbarIconWidth`·`toolbarIconSpacing`(목록과 같음).
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: Hande.toolbarIconSpacing) {
                    // 「내 마지막 말」 여닫기 — 🔔 왼쪽. 이 방에 내가 한 말이 있을 때만.
                    if lastSent != nil { lastSentToolbarButton }
                    // 방별 알림(server/mute.go): 🔔 켜짐 / 🔕 꺼짐 — 같은 사람의 모든 기기에 적용. 값을 모르면(옛 릴레이) 버튼이 없다.
                    if let muted = model.relayMuted[room] {
                        Button {
                            Task { if !(await model.setMuted(room: room, muted: !muted)) { muteFailed = true } }
                        } label: { Image(systemName: muted ? "bell.slash" : "bell").handeToolbarIcon() }
                            .accessibilityLabel(muted ? Strings.unmuteButton : Strings.muteButton)
                            .accessibilityIdentifier("room-mute")
                    }
                    Button { showInvite = true } label: { Image(systemName: "person.badge.plus").handeToolbarIcon() }
                        .accessibilityLabel(Strings.inviteTitle)
                        .disabled(!model.canRequestJoin)
                }
                .imageScale(.large) // 막대 버튼 항목과 같은 아이콘 크기.
            }
        }
        .sheet(isPresented: $showInvite) { InviteView(room: room).environmentObject(model) }
        .alert(Strings.muteFailed, isPresented: $muteFailed) { Button(Strings.close, role: .cancel) {} }
        .sheet(item: $selecting) { SelectableTextSheet(text: $0.text, focusText: $0.fromKeyboard, onKeyNote: { model.noteKey($0) }) }
        // 여러 장 선택(최대 `PhotoBatch.maxCount`) · `.ordered` = 누른 순서대로 번호가 붙고 그 순서로 보낸다.
        .photosPicker(isPresented: $showPhotoPicker, selection: $pickedPhotos, maxSelectionCount: PhotoBatch.maxCount,
                      selectionBehavior: .ordered, matching: .images)
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.data]) { result in
            Task { await sendFile(result) }
        }
        .onChange(of: pickedPhotos) { items in
            guard !items.isEmpty else { return }
            pickedPhotos = []   // 다음에 열 때 지난 선택이 남아 있지 않게
            Task { await sendPhotos(items) }
        }
        // 사진 보관함 선택 창(끌어서 여러 장 고르기, 오너 요청 2026-12-14) — 고른 순서대로 한 장씩 보낸다(`PhotoBatch`).
        .sheet(isPresented: $showLibraryPicker) {
            PhotoLibraryPickerView(limit: PhotoBatch.maxCount, tint: UIColor(p.ember)) { assets in
                showLibraryPicker = false
                guard !assets.isEmpty else { return }
                Task { await sendAssets(assets) }
            }
            .ignoresSafeArea()
        }
        // #947: 시스템 카메라는 전체 화면으로(시트로 띄우면 셔터 아래가 잘린다).
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker(isPresented: $showCamera) { image in Task { await sendCapturedPhoto(image) } }
                .ignoresSafeArea()
        }
    }

    /// 이 방에서 가장 최근 내 말(없으면 nil — 버튼·패널 모두 없음).
    private var lastSent: LastSent? { LastSent.find(messages.map(\.record), myDevice: model.deviceId) }

    /// 우측 상단 「내 마지막 말」 버튼 — 누르면 패널이 위에서 내려오고, 다시 누르면 올라간다.
    private var lastSentToolbarButton: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { showLastSent.toggle() }
        } label: {
            Image(systemName: showLastSent ? "text.bubble.fill" : "text.bubble").handeToolbarIcon()
        }
        .accessibilityLabel(showLastSent ? Strings.lastSentHide : Strings.lastSentShow)
        .accessibilityIdentifier("room-last-sent")
    }

    /// 버튼을 눌렀을 때만 내려오는 「내 마지막 말」 패널(바 + 펼치면 이전에 내가 한 말 — 오너 2026-11-01).
    /// 말을 눌러 그 자리로 가면 패널은 올라간다(대화를 가리지 않게).
    @ViewBuilder private func lastSentPanel(_ proxy: ScrollViewProxy) -> some View {
        if showLastSent, let last = lastSent {
            VStack(spacing: 0) {
                // 오너 2026-11-19: 버튼으로 열면 처음부터 펼침(이전에 내가 한 말 목록까지).
                LastSentBar(room: room, lastSent: last, startExpanded: true,
                            earlier: LastSent.earlier(messages.map(\.record), myDevice: model.deviceId,
                                                      since: Calendar.current.startOfDay(for: Date()))) { seq in
                    scrollToMessage(seq, proxy)
                    withAnimation(.easeOut(duration: 0.2)) { showLastSent = false }
                }
                .id(room) // 펼침 상태(@State)는 접힘에서 시작 — 방을 바꾸면 새로 만든다.
                // 테마 리디자인 2단계: 방 머리 아래 평평한 한 줄 — 그림자 없이 아래 선만(테마 선 색 · 굵기).
                Rectangle().fill(p.stroke).frame(height: p.lineWidth).accessibilityHidden(true)
            }
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityIdentifier("last-sent-panel")
        }
    }

    /// 작성창(첨부 메뉴 + 둥근 입력칸 + 보내기). 꺼진 자리에서는 자리를 안내 상자가 대신한다.
    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let target = replying { replyBanner(target) }
            composerRow
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(composerBackground)
    }

    /// 작성창 위 「OO에게 답장 · 원문 요약 ✕」 띠. ✕ 는 답장만 취소한다(쓰던 글은 그대로).
    private func replyBanner(_ target: ReplyTarget) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrowshape.turn.up.left.fill").font(.footnote).foregroundStyle(p.ember)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(Strings.replyingTo(target.name)).font(.caption.weight(.semibold)).foregroundStyle(p.ink)
                Text(target.snippet).font(.caption).foregroundStyle(p.inkDim).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button { replying = nil } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(p.inkDim).frame(width: 32, height: 32)
            }
            .accessibilityLabel(Strings.replyCancel)
            .accessibilityIdentifier("reply-cancel")
        }
        .padding(.leading, 14)
        .accessibilityIdentifier("reply-banner")
    }

    /// 꾹 누르기 「답장」: 답할 글을 고르고 작성창에 커서를 넣는다. 저장된 글이면 릴레이 seq 를 함께(v2 `#번호`).
    /// #908: 답할 글이 화면에 남도록 따라가기를 끄고(키보드로 칸이 줄어도 최하단 보정이 돌지 않게) 포커스 진입이 최신 글로
    /// 내리지 않게 표시한다. `lastDrag` 를 찍는 이유는 `scrollToMessage` 와 같다 — 맨 아래 근처 글이면 `shouldRefollow` 가 곧바로
    /// 따라가기를 다시 켜지 않게.
    private func startReply(_ item: AppModel.TimelineItem) {
        guard let original = MessageCopy.text(of: item.record) else { return }
        let seq = item.outgoing == nil && item.record.seq > 0 ? item.record.seq : nil
        replying = ReplyTarget(name: model.personNames.participant(device: item.record.senderDevice), seq: seq, original: original)
        followLatest = false
        tracking.lastDrag = Date()
        if !composerFocused { replyFocusPending = true }
        composerFocused = true
    }

    /// 인용 상자를 눌렀다: 같은 방의 그 seq 글로(지금 불러온 창 안 — `jumpToAlert` 와 같은 이동). 없으면 안내만.
    private func jumpToReplyTarget(_ seq: Int64, _ proxy: ScrollViewProxy) {
        guard messages.contains(where: { $0.outgoing == nil && $0.id == seq }) else {
            toast = Strings.replyTargetMissing
            return
        }
        scrollToMessage(seq, proxy)
    }

    /// 타임라인의 그 글(seq)로 — 따라가기를 끄고 가운데로(「내 마지막 말」 바 · 인용 상자 · 플릿 알림 `#번호` 가 같은 이동).
    /// `lastDrag` 를 지금으로 찍는다: 이동 첫 프레임엔 아직 바닥 근처라 `ScrollFollow.shouldRefollow` 가 따라가기를 다시 켜고
    /// 바닥 보정(iOS 16)·새 글 추종이 화면을 최하단으로 되돌릴 수 있다(종전 바 이동만 이 가드가 없었다).
    private func scrollToMessage(_ seq: Int64, _ proxy: ScrollViewProxy) {
        followLatest = false
        tracking.lastDrag = Date()
        // 사진 묶음 안의 사진이면 묶음 말풍선(lead 행)으로 — 그 사진의 행은 그려지지 않는다.
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(albums.rowID(seq), anchor: .center) }
    }

    /// 첨부 메뉴 + 둥근 입력칸 + 보내기 한 줄.
    private var composerRow: some View {
        HStack(spacing: 10) {
            // `PhotosPicker` 를 Menu 항목으로 두면 iOS 가 선택 창을 띄우지 않는다(build 13 실기기: 파일은 뜨고 사진은 안 뜸).
            // 메뉴는 플래그만 올리고, 선택 창은 뷰에 붙인 `.photosPicker(isPresented:)` 수정자가 띄운다.
            Menu {
                // #947: 카메라가 있는 기기에서만(시뮬레이터·카메라 없는 iPad 는 숨김).
                if CameraPicker.isAvailable {
                    Button { openCamera() } label: { Label(Strings.attachCamera, systemImage: "camera") }
                }
                Button { openPhotos() } label: { Label(Strings.attachPhoto, systemImage: "photo") }
                Button { showFileImporter = true } label: { Label(Strings.attachFile, systemImage: "doc") }
            } label: {
                Image(systemName: "plus").font(.title3.weight(.semibold)).foregroundStyle(p.ember)
                    .frame(width: 44, height: 44)
            }
                .accessibilityLabel(Strings.attachMenu)
                .disabled(!isReady || attachBusy)
            // #405 P2 → 디자인 1차 1c: 둥근 입력칸(면 + 선, 반경 23) + 44pt 불빛 원형 전송 버튼. 「메시지 입력」.
            // 하드웨어 Return 을 입력칸이 스스로 처리하는 UITextView(Return = 보내기 · Shift+Return = 커서 자리 줄바꿈, 커서 유지).
            // SwiftUI TextField 는 하드웨어 Return 에 커서를 놓았다(오너 실기기 70·73·75) — ComposerTextView.swift 머리말.
            ComposerTextView(text: $draft, isFocused: $composerFocused, textColor: UIColor(p.ink),
                             accessibilityLabel: Strings.composerPlaceholder,
                             onSubmit: { text in if let out = HardwareKeys.outgoingText(text) { sendText(out) } },
                             onKeyNote: { model.noteKey($0) })
                .overlay(alignment: .topLeading) {
                    if draft.isEmpty {
                        Text(Strings.composerPlaceholder).foregroundStyle(p.inkDim)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                // 방을 나갔다 오거나 앱을 다시 켜도 쓰던 글이 남는다(웹 drafts.js · 패밀리챗과 같음). 저장분은 이 방이 열릴 때 한 번 채운다.
                .onAppear(perform: restoreDraft)
                // #934 「말로 입력」: 이 방이 떠 있을 때 Siri가 받아쓴 글을 커서 자리에 넣는다(보내지 않음). 입력칸에 못 넣으면 끝에 붙인다.
                .onChange(of: model.composerInsert) { insert in
                    guard let insert, insert.room == room else { return }
                    model.consumeComposerInsert(insert.id)
                    insertDictation(insert.text)
                }
                .onChange(of: draft) { new in
                    prefs.setDraft(new, for: room)
                    // 저장분을 채운 것뿐이면 「입력중…」 신호·키 판정을 하지 않는다(사용자가 친 글이 아니다).
                    if restoringDraft { restoringDraft = false; return }
                    // #562: 다른 기기에 「입력중…」 신호(간격 제한은 AppModel). 비면 clear.
                    model.noteTyping(room: room, clear: new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    previousDraft = new
                    // 하드웨어 Enter 전송·Shift+Enter 줄바꿈은 입력칸(ComposerTextView)이 키로 직접 처리한다 — 글 변화로 판정하지 않는다.
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .foregroundStyle(p.ink)
                .background(RoundedRectangle(cornerRadius: 23).fill(p.surface))
                .overlay(RoundedRectangle(cornerRadius: 23).stroke(composerFocused ? p.focus.opacity(0.6) : p.stroke, lineWidth: p.lineWidth))
            Button {
                sendText(draft)
            } label: {
                Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(p.onEmber)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(canSend ? p.ember : p.ember.opacity(0.35)))
                    .overlay(Circle().stroke(p.isDay ? p.stroke : .clear, lineWidth: p.lineWidth))
            }
            .accessibilityLabel(Strings.sendButton)
            .disabled(!canSend)
        }
    }

    /// 타임라인 한 행(날짜 구분선 + 말풍선). lazy 본문과 꼬리가 같은 행을 쓴다.
    @ViewBuilder private func row(_ item: AppModel.TimelineItem, _ proxy: ScrollViewProxy) -> some View {
        if let day = stamps[item.id]?.dayStart {
            DayDivider(text: Strings.dayLabel(day))
        }
        // 사진 묶음이면 시각은 묶음의 마지막 사진 기준(같은 기기 · 같은 분 묶음의 마지막 행에만 — TimelineStamps).
        let album = albumItems[item.id] ?? []
        let timeItem = album.last ?? item
        MessageRow(item: item, mine: item.record.isMine(device: model.deviceId),   // 같은 사람의 다른 기기도 내 글(오른쪽)
                   time: stamps[timeItem.id]?.showTime == true ? timeItem.record.receivedAt : nil,
                   roster: model.agentRoster, names: model.personNames, approval: approvalStates[item.id], canAnswer: isReady,
                   decide: { number, allow in answerApproval(number, allow: allow) },
                   choiceCard: choiceCards[item.id], choiceSending: choiceSending.contains(item.id),
                   choiceSelected: choiceSelection(item.id),
                   choose: { numbers in Task { await answerChoice(item.id, numbers) } },
                   onAttachmentLoaded: { attachmentLoaded(item.id, proxy) },
                   previewSites: model.previewSites,
                   loadLinkPreview: { await model.linkPreviewCard(for: $0) },
                   retry: { Task { await model.retry(outgoingId: item.id, room: room) } },
                   discard: { Task { await model.discard(outgoingId: item.id, room: room) } },
                   selectText: { selecting = SelectableMessage(text: $0) },
                   reply: isReady && haltedReason == nil ? { startReply(item) } : nil,
                   openReplyTarget: { jumpToReplyTarget($0, proxy) },
                   reportCollapsed: reportCollapse(item.id),
                   copied: { toast = Strings.notifyCopied },
                   choiceElsewhere: choicesAnsweredElsewhere.contains(item.id),
                   askTurn: askQuestion(item.id),
                   writeAnswer: { writeAnswer(item.id, $0) },
                   dismissQuestion: { Task { await dismissQuestion(item.id) } },
                   turnHalted: haltedReason != nil,
                   turnSpan: dockTurns.contains { $0.turn.seq == item.id } ? { span in turnCardMoved(item.id, span) } : nil,
                   questionNumber: multiQuestion(item.id) ? item.id : nil,
                   album: album)
            // 선택 모드: 고른 말풍선 점선 테두리(웹 캐럿 모드의 점선 테두리와 같은 표시).
            .overlay {
                if selectingByKey && keyCursor == item.id {
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(p.focus, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                        .padding(-4)
                        .accessibilityHidden(true)
                }
            }
            .id(item.id)
    }

    /// 리디자인 4차 1a(#954 ⑥) 활동 줄: status 줄(오래된 것부터) 다음 입력 중(#562 — 내 기기 · 같은 사람의 둘째 기기는 뺀다).
    /// status 가 있는 보낸이의 입력 중은 겹치지 않게 뺀다. 1:1 방에서도 이름을 쓴다(Core `ActivityLine.rows`).
    private var activityLines: [ActivityLine] {
        ActivityLine.rows(statuses: model.agentStatuses[room] ?? [], typing: model.typing[room] ?? [],
                          myDevice: model.deviceId, agentActors: model.agentRoster.actors)
    }

    /// 작성창 뒤: 밤은 아래로 짙어지는 불빛, 낮불은 종이 위 선 하나(그라데이션 금지).
    @ViewBuilder private var composerBackground: some View {
        if let glow = p.bgGlow {
            LinearGradient(colors: [glow.opacity(0.0), glow.opacity(0.85)], startPoint: .top, endPoint: .bottom)
        } else {
            p.bgTop.overlay(alignment: .top) { Rectangle().fill(p.stroke).frame(height: p.lineWidth) }
        }
    }

    /// #1029: 지난 보고서 접힘 경계를 정한다(Core `ReportFold.foldBelow` — 불러온 보고서 중 뒤에서 3번째). 진입 때와, 경계가 없을 때의
    /// 과거 글 읽기 뒤에만 부른다 — 동기화로 새 글이 올 때는 부르지 않는다(이미 보이는 카드를 접지 않게).
    private func decideReportFold() {
        let stored = messages.filter { $0.outgoing == nil }.map(\.record)
        reportFoldBelow = ReportFold.foldBelow(stored, roster: model.agentRoster, myDevice: model.deviceId)
    }

    private func reload() {
        messages = model.messages(room: room)
        // 꼬리 경계: 종전 첫 꼬리 행이 아직 있으면 그 자리(새 글·과거 글이 붙어도 행이 이사하지 않는다), 없으면 끝에서 `TimelineTail.rows`.
        tailStart = TimelineTail.start(ids: messages.map(\.id), anchor: tailAnchor)
        tailAnchor = tailStart < messages.count ? messages[tailStart].id : nil
        // #405 P3: 이 방을 보고 있다 = 마지막 글까지 읽음. 보내는 글(음수 seq)은 읽음 표시에 넣지 않는다.
        // #571 B: 릴레이에도 알린다(`POST /read`, 같은 seq 는 한 번) — 같은 사람의 다른 기기에서 N 배지가 꺼지도록.
        if let last = messages.last(where: { $0.outgoing == nil }) {
            prefs.markRead(room, seq: last.id)
            model.noteRead(room: room, seq: last.id)
        }
        approvalStates = AgentApproval.states(messages.map(\.record), roster: model.agentRoster)
        // 규격 §2: 「저장된」 메시지만 본다 — 보내는 중인 글(outgoing, 음수 seq)은 저장소에 오르면 그때 answered·dismissed 가 된다.
        let stored = messages.filter { $0.outgoing == nil }.map(\.record)
        let services = Set(Strings.serviceNames.keys)   // 플릿 알림 ok/hold(§6.1)
        choiceCards = AgentChoices.cards(stored, roster: model.agentRoster, myDevice: model.deviceId, serviceActors: services)
        // 리디자인 4차 1b(#954 ④): 열린 「내 차례」 하나(카드·도크 공용) + 다른 기기에서 답한 카드.
        // #1009(규격 §9.4): 차례는 방의 가장 최근 **질문 글**에 생긴다 — 마지막 글이 아닐 수 있고, `turn.seq` 는 그 질문 글의 seq 다.
        choicesAnsweredElsewhere = MyTurn.answeredElsewhere(stored, cards: choiceCards, myDevice: model.deviceId)
        // #1039(§10.6): 열린 차례 목록 — 새로 열린 차례는 카드가 자리를 보고할 때까지 보인다고 둔다(도크 깜빡임 방지),
        // 닫힌 차례의 자리 기록은 버린다(옛 카드의 보고는 `turnCardMoved` 가 버린다).
        let turns = AgentChoices.openTurns(stored, roster: model.agentRoster, myDevice: model.deviceId, serviceActors: services)
        let seqs = Set(turns.map(\.turn.seq))
        let previous = Set(openTurns.map(\.turn.seq))
        for seq in previous.subtracting(seqs) {
            tracking.turnCardSpans[seq] = nil
            tracking.turnCardsGone.remove(seq)
        }
        let nextVisible = visibleTurnCards.intersection(seqs).union(seqs.subtracting(previous))
        if nextVisible != visibleTurnCards { visibleTurnCards = nextVisible }
        if turns != openTurns { openTurns = turns }
        stamps = TimelineStamps.compute(messages.map(\.record), calendar: .current)
        // 상태는 바뀔 때만 쓴다(폴링마다 같은 값으로 화면을 다시 그리지 않게).
        let layout = PhotoAlbums.compute(messages.map(\.record), calendar: .current)
        if layout != albums { albums = layout }
        var items: [Int64: [AppModel.TimelineItem]] = [:]
        if !layout.albums.isEmpty {
            let byID = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            items = layout.albums.mapValues { album in album.seqs.compactMap { byID[$0] } }
        }
        if items != albumItems { albumItems = items }
    }

    /// 그려지는 행의 id(묶음의 lead 가 아닌 사진은 빠진다) — 키 이동·바닥 추종 판정·접근성 창.
    private var shownIDs: [Int64] { messages.map(\.id).filter { !albums.isHidden($0) } }
    /// 그리는 행 — lazy 부분(꼬리 경계 앞) · 꼬리. 경계(`tailStart`)는 모든 글 기준 index 그대로다.
    private var lazyRows: [AppModel.TimelineItem] { messages.prefix(tailStart).filter { !albums.isHidden($0.id) } }
    private var tailRows: [AppModel.TimelineItem] { messages.dropFirst(tailStart).filter { !albums.isHidden($0.id) } }

    /// 꺼진 자리에는 「내 차례」가 없다(목록 「답변 필요」와 같다) — 도크·직접 답변 카드가 쓴다.
    private var dockTurns: [AgentChoices.OpenTurn] { haltedReason == nil ? openTurns : [] }

    /// 열린 차례 가운데 첫째(가장 오래된 것) — 보고서 접힘 기본값 등 하나만 보는 곳.
    private var openTurn: AgentChoices.Turn? { openTurns.first?.turn }

    /// #1039(§10.6): 카드가 화면 밖인 열린 차례 → 도크 줄(오래된 것 먼저). §10 질문은 `Q<seq>`, 7일 넘으면 「오래됨」.
    private var dockRows: [TurnDockRow] {
        dockTurns.filter { !visibleTurnCards.contains($0.turn.seq) }.map {
            TurnDockRow(seq: $0.turn.seq, summary: Strings.turnDockSummary($0.turn), number: $0.multi ? $0.turn.seq : nil, stale: $0.stale)
        }
    }

    /// 이 글(seq)이 §10 질문(여러 열림 · 번호로 답 묶기)의 열린 차례인가 — 카드 머리 `Q<seq>`, 답에 번호 인용.
    private func multiQuestion(_ seq: Int64) -> Bool {
        openTurns.contains { $0.multi && $0.turn.seq == seq }
    }

    /// 이 글(seq)이 열린 직접 답변 차례면 그 질문.
    private func askQuestion(_ seq: Int64) -> String? {
        for open in dockTurns {
            if case .ask(let turnSeq, let question) = open.turn, turnSeq == seq { return question }
        }
        return nil
    }

    /// 열린 차례 카드의 자리 보고(`TurnCardSpanReporter`). 지금 차례가 아닌 글의 보고(옛 카드가 빠질 때의 nil 등)는 버린다.
    private func turnCardMoved(_ seq: Int64, _ span: TurnCardSpan?) {
        guard dockTurns.contains(where: { $0.turn.seq == seq }) else { return }
        if let span {
            tracking.turnCardSpans[seq] = span
            tracking.turnCardsGone.remove(seq)
        } else {
            tracking.turnCardSpans[seq] = nil
            tracking.turnCardsGone.insert(seq)
        }
        syncTurnDock()
    }

    /// 도크 보이기를 다시 맞춘다(카드 자리 · 칸 높이가 바뀔 때). 카드가 빠졌으면(lazy 행이 사라짐) 화면 밖으로 본다.
    /// 자리를 아직 보고하지 않은 카드는 지금 판정을 그대로 둔다. 상태는 바뀔 때만 쓴다 — 스크롤 프레임마다 화면을 다시 그리지 않게.
    private func syncTurnDock() {
        var visible = visibleTurnCards
        for open in dockTurns {
            let seq = open.turn.seq
            if let span = tracking.turnCardSpans[seq] {
                if span.visible(viewport: viewportHeight) { visible.insert(seq) } else { visible.remove(seq) }
            } else if tracking.turnCardsGone.contains(seq) {
                visible.remove(seq)
            }
        }
        if visible != visibleTurnCards { visibleTurnCards = visible }
    }

    /// 「질문으로 가기」: 그 카드로(카드는 행 아래쪽이라 행 바닥을 칸 바닥에 맞춘다). 따라가기를 끄는 이유는 `scrollToMessage` 와 같다.
    /// `seq` = 질문 글의 seq(`AgentChoices.Turn.seq`) — #1009 부터 질문 뒤에 다른 글이 쌓여 있을 수 있다(마지막 글이 아니다).
    private func jumpToTurn(_ seq: Int64, _ proxy: ScrollViewProxy) {
        followLatest = false
        tracking.lastDrag = Date()
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(seq, anchor: .bottom) }
    }

    /// 「답 쓰기」(4차 1b): 질문을 `> 질문` 한 줄로 작성창 맨 앞에 인용하고(이미 있으면 그대로) 커서를 넣는다.
    /// 초안 저장·「입력중…」은 `onChange(of: draft)` 가 평소처럼 한다.
    private func quoteIntoDraft(_ question: String) {
        guard isReady, haltedReason == nil else { return }
        draft = MyTurn.quotedDraft(draft, quoting: question)
        composerFocused = true
    }

    /// 「답 쓰기」: §10 질문(#1039 §10.3)이면 답장 띠(「OO에게 답장」 — 앱 답장과 같은 미리보기 · 취소)를 띄워 보낼 때 `> 이름 #seq: [직접 답변] 질문`
    /// + 빈 줄을 붙인다(어느 질문의 답인지 번호가 따라간다). §9 질문은 지금처럼 `> 질문` 한 줄을 작성창 맨 앞에.
    private func writeAnswer(_ seq: Int64, _ question: String) {
        guard isReady, haltedReason == nil else { return }
        guard multiQuestion(seq), let record = messages.first(where: { $0.id == seq && $0.outgoing == nil })?.record else {
            quoteIntoDraft(question)
            return
        }
        replying = ReplyTarget(name: model.personNames.participant(device: record.senderDevice), seq: seq,
                               original: "[\(Strings.turnAskKind)] \(question)", askQuestion: question)
        composerFocused = true
    }

    /// 질문 글(seq)을 쓴 쪽의 이름 — 번호 인용 머리 `> 이름 #seq:`(앱 답장과 같은 이름).
    private func askerName(_ seq: Int64) -> String {
        messages.first(where: { $0.id == seq })
            .map { model.personNames.participant(device: $0.record.senderDevice) } ?? ""
    }

    /// #405 P1: 승인 카드 버튼 = 봇이 알아듣는 「승인 n」/「거절 n」 글을 대신 보낸다.
    private func answerApproval(_ number: Int, allow: Bool) {
        Task { _ = await model.send(room: room, text: Strings.approvalReply(number, allow: allow)) }
    }

    /// agent-choices-v1(#620 · 복수 #624): 선택지 카드 「보내기」 = 줄마다 `N. 라벨`(`AgentChoices.composeReply` — 번호보다 내용)을
    /// 평소 전송 경로(`answerApproval` 과 같은 `model.send`)로. 보내는 동안 그 카드는 비활성 — 보낸 글이 저장소에 오르면 상태 규칙(답 판정 B)으로
    /// answered(S) 가 된다(실패하면 다시 고를 수 있다).
    private func answerChoice(_ seq: Int64, _ numbers: [Int]) async {
        guard !numbers.isEmpty, !choiceSending.contains(seq), let card = choiceCards[seq] else { return }
        // #1039(§10.3): §10 질문이면 `> 이름 #seq: [답변 필요] 하나만 선택 · N개` + 빈 줄을 앞에 — 어느 질문의 답인지 번호가 따라간다.
        let reply = card.choices.composeReply(numbers)
        let text = multiQuestion(seq)
            ? AgentChoices.composeQuoted(name: askerName(seq), seq: seq,
                                         question: .choice(mode: card.choices.mode, count: card.choices.items.count), body: reply)
            : reply
        choiceSending.insert(seq)
        defer { choiceSending.remove(seq) }
        _ = await model.send(room: room, text: text)
    }

    /// #1009(규격 §9.2): 카드의 [답변 안 함] = 질문 인용 줄 + `답변 안 함`(`AgentChoices.composeDismiss`)을 내 글로 — 카드 「보내기」와 같은 전송 경로
    /// (`model.send`, 와이어·봇 무변경). 보내는 동안 그 카드(선택지 · 직접 답변)는 비활성 — 보낸 글이 저장소에 오르면 상태 규칙으로 선택 카드는
    /// dismissed, 직접 답변은 닫힘이 된다(실패하면 다시 누를 수 있다). 내 다른 기기에서도 같이 닫히고 에이전트도 글로 안다.
    private func dismissQuestion(_ seq: Int64) async {
        guard isReady, haltedReason == nil, !choiceSending.contains(seq) else { return }
        choiceSending.insert(seq)
        defer { choiceSending.remove(seq) }
        // 어느 질문을 닫는지 인용 줄로 싣는다(§9.2 보낼 글) — 열린 선택 카드면 종류·개수, 아니면 직접 답변 질문 한 줄.
        // #1039(§10.3): §10 질문이면 번호 붙은 인용(`> 이름 #seq: …` + 빈 줄 + `답변 안 함`) — 그 질문 하나만 닫는다.
        let multi = multiQuestion(seq)
        let text: String
        if let card = choiceCards[seq], card.state == .open {
            text = multi
                ? AgentChoices.composeQuoted(name: askerName(seq), seq: seq,
                                             question: .choice(mode: card.choices.mode, count: card.choices.items.count),
                                             body: AgentChoices.dismissText)
                : card.choices.composeDismiss()
        } else if let question = askQuestion(seq) {
            text = multi
                ? AgentChoices.composeQuoted(name: askerName(seq), seq: seq, question: .ask(question), body: AgentChoices.dismissText)
                : AgentChoices.composeDismiss(ask: question)
        } else {
            text = AgentChoices.dismissText
        }
        _ = await model.send(room: room, text: text)
    }

    /// #954 보고서 카드 접힘(글 seq 별) 바인딩. 접는 방(`ReportFold.foldedRooms`, 오너 2026-12-21)은 모든 보고서가 기본 접힘.
    private func reportCollapse(_ seq: Int64) -> Binding<Bool> {
        Binding(get: { reportFoldChoice[seq] ?? ReportFold.foldedByDefault(seq: seq, foldBelow: reportFoldBelow,
                                                                      openTurnSeq: openTurns.contains { $0.turn.seq == seq } ? seq : nil,
                                                                      room: room) },
                set: { reportFoldChoice[seq] = $0 })
    }

    /// 선택지 카드 체크(글 seq 별) 바인딩 — 탭과 ⌥1~9 단축키가 같은 선택을 쓴다.
    private func choiceSelection(_ seq: Int64) -> Binding<Set<Int>> {
        Binding(get: { selectedChoices(seq) }, set: { choiceSelections[seq] = $0 })
    }

    /// 그 카드의 지금 선택. #671 PR B: `one` 카드에 남아 있던 복수 선택 기억은 버린다(웹 ui.js 와 같다).
    private func selectedChoices(_ seq: Int64) -> Set<Int> {
        let remembered = choiceSelections[seq] ?? []
        return choiceCards[seq]?.choices.mode == .one && remembered.count > 1 ? [] : remembered
    }

    /// §3.1(#629): 방의 open 선택지 카드 — 방의 가장 최근 질문 글에만 생기므로 최대 1개(§9.1, #1009: 마지막 글이 아닐 수 있다).
    private var openChoiceSeq: Int64? {
        choiceCards.filter { $0.value.state == .open }.map(\.key).max()
    }

    /// 단축키 판정 입력. 활성 = 방 준비됨 · 보내는 중 아님 · 꺼진 자리 아님 · 창이 떠 있지 않고 이 방이 맨 위.
    private var openChoiceKeyCard: AgentChoiceKeys.Card? {
        guard let seq = openChoiceSeq, let card = choiceCards[seq] else { return nil }
        let enabled = isReady && !choiceSending.contains(seq) && haltedReason == nil && !keysBlocked
        return AgentChoiceKeys.Card(count: card.choices.items.count, selected: selectedChoices(seq), enabled: enabled)
    }

    /// ⌥N = 그 번호 체크 토글(`one` 이면 바꿔 고르기 — 탭과 같은 `AgentChoices.toggle`, #671 PR B) · ⌥Return = 카드 [보내기]와 같은 compose 전송.
    private func choiceKey(_ action: AgentChoiceKeys.Action) {
        guard let seq = openChoiceSeq, let card = choiceCards[seq] else { return }
        switch action {
        case .toggle(let number):
            let next = AgentChoices.toggle(selected: Array(selectedChoices(seq)), number: number, mode: card.choices.mode)
            choiceSelections[seq] = Set(next)
        case .send:
            let numbers = selectedChoices(seq).sorted()
            if card.choices.mode == .one, numbers.count != 1 { return }
            Task { await answerChoice(seq, numbers) }
        }
    }

    /// #472: 과거 글 한 페이지를 위에 붙인다. 보던 행(종전 첫 행)을 화면 위에 그대로 두어 점프하지 않는다 — 새 행이 붙은 뒤
    /// 한 런루프 뒤에 `scrollTo(anchor: .top)`(같은 틱에는 아직 배치되지 않아 조용히 무시된다, `scrollToLatest` 와 같은 이유).
    /// `messagesRevision` 은 올리지 않는다(그 경로는 "새 글 → 최하단").
    /// alert-refs-v1(ALERT-REFS-V1 §2): 같은 방에서 그 번호로 시작하는 가장 최근 플릿 알림(지금 불러온 창 안)으로 — 「내 마지막 말」 바와
    /// 같은 이동(따라가기를 끄고 가운데로). 없으면(옛 글·다이제스트에만 있는 info) 안내만.
    private func jumpToAlert(_ id: String, _ proxy: ScrollViewProxy) {
        guard let seq = AlertRefs.target(id: id, in: messages.filter { $0.outgoing == nil }.map(\.record)) else {
            toast = Strings.alertRefMissing
            return
        }
        scrollToMessage(seq, proxy)
    }

    private func loadOlder(_ proxy: ScrollViewProxy) {
        guard let anchor = messages.first?.id, model.loadOlder(room: room) else { return }
        olderBusy = true
        let before = messages.count
        reload()
        // #1029: 들어올 때 보고서가 3개 미만이라 경계가 없었으면 지금 정한다 — 새로 붙은(더 오래된) 행만 경계 아래에 놓인다.
        if reportFoldBelow == nil { decideReportFold() }
        guard messages.count > before else { olderBusy = false; return }   // 더 읽은 것이 없다(저장소 끝) — 창은 닿았다고 기록됐다.
        DispatchQueue.main.async {
            proxy.scrollTo(anchor, anchor: .top)
            olderBusy = false
        }
    }

    /// #398: 첨부 본체가 읽혀 행이 커졌다 — 끝 쪽 행이고 따라가는 중이면 최하단을 다시 맞춘다.
    private func attachmentLoaded(_ id: Int64, _ proxy: ScrollViewProxy) {
        guard !Self.anchored, ScrollFollow.shouldRescroll(loaded: id, ids: shownIDs, following: followLatest) else { return }
        scrollToLatest(proxy, animated: false)
    }

    /// 마지막 메시지(seq 최대)로 스크롤한다. `messages` 를 바꾼 직후라 LazyVStack 이 아직 그 행을 배치하지 않았을 수 있으므로
    /// 한 런루프 뒤에 부른다 — 같은 틱에 부르면 앵커가 없어 조용히 무시된다(iOS 16 대상이라 `defaultScrollAnchor` 는 못 쓴다).
    /// #497: 같은 런루프의 요청(내용 증가·표지 실측·첨부 로딩·새 글)은 **하나**로 합친다 — 하나라도 즉시면 즉시. 애니메이션 스크롤 뒤에는
    /// 그동안 미룬 보정을 한 번 다시 잰다(애니메이션 중 즉시 보정이 끼어들어 위아래로 흔들렸다).
    private func scrollToLatest(_ proxy: ScrollViewProxy, animated: Bool) {
        // 목표는 높이 1pt 의 최하단 표지— 높이 0 인 뷰는 scrollTo 가 끝까지 가지 않는다.
        guard !messages.isEmpty, tracking.request(animated: animated) else { return }
        let last = Self.bottomSentinelID
        let animation: TimeInterval = 0.2
        DispatchQueue.main.async {
            let animated = tracking.take()
            // 2차 계측: 실제로 낸 스크롤 명령(합친 뒤 1건) — 그 순간의 표지·내용 높이.
            model.noteScroll("\(room) scrollTo animated=\(animated) sentinel=\(Self.pt(tracking.sentinelBottom)) content=\(Self.pt(contentHeight)) viewport=\(Self.pt(viewportHeight))")
            if animated {
                tracking.animatingUntil = Date().addingTimeInterval(animation + 0.05)
                withAnimation(.easeOut(duration: animation)) { proxy.scrollTo(last, anchor: .bottom) }
                DispatchQueue.main.asyncAfter(deadline: .now() + animation + 0.1) {
                    if !Self.anchored, ScrollFollow.needsBottomCorrection(sentinelBottom: tracking.sentinelBottom, viewportHeight: viewportHeight,
                                                                          following: followLatest) {
                        correctBottom(proxy, reason: "after-animation")
                    }
                }
            } else {
                proxy.scrollTo(last, anchor: .bottom)
            }
        }
    }

    /// 스크롤 위치가 내용 끝을 지나 빈 화면이 됐다(오너 보고 build 41) — 맨 아래로 되돌리고 따라간다. 맞췄으면 true.
    @discardableResult
    private func recoverIfPastContentEnd(_ proxy: ScrollViewProxy) -> Bool {
        guard !Self.anchored, ScrollFollow.isPastContentEnd(sentinelBottom: tracking.sentinelBottom, viewportHeight: viewportHeight,
                                            contentHeight: contentHeight, sinceDrag: Date().timeIntervalSince(tracking.lastDrag)) else { return false }
        model.noteScroll("\(room) past-end sentinel=\(Self.pt(tracking.sentinelBottom)) viewport=\(Self.pt(viewportHeight)) content=\(Self.pt(contentHeight)) → bottom")
        followLatest = true
        hasNewBelow = false
        scrollToLatest(proxy, animated: false)
        return true
    }

    // MARK: - 실측 보고(GeometryReader → 상태). 종전엔 PreferenceKey(`value = nextValue()` 축약)로 올렸는데 build 51 실기기에서
    // 칸 높이가 한 번도 도착하지 않았다(모든 scroll 줄 `viewport=0`). 처음 한 번 + 바뀔 때마다 직접 보고한다.

    private func viewportChanged(_ height: Double, _ proxy: ScrollViewProxy) {
        let old = viewportHeight
        viewportHeight = height
        if abs(height - old) >= 24 { model.noteScroll("\(room) viewport \(Self.pt(old))→\(Self.pt(height)) following=\(followLatest)") }
        // 앵커가 있으면 칸이 줄어도(키보드) 바닥 거리를 유지한다 — 명령 불필요.
        if !Self.anchored, ScrollFollow.shouldRescrollOnResize(old: old, new: height, following: followLatest) {
            scrollToLatest(proxy, animated: true)
        }
        // #954 ④: 칸 높이가 바뀌면(첫 실측 · 키보드 · 도크) 카드가 보이는지 다시 본다.
        syncTurnDock()
    }

    private func contentHeightChanged(_ height: Double, _ proxy: ScrollViewProxy) {
        let old = contentHeight
        contentHeight = height
        // 2차 계측: 내용 높이가 크게 바뀐 순간(lazy 행 실체화·추정치 변동·첨부 로딩) — 끌기와의 선후를 본다.
        if abs(height - old) >= 24 {
            model.noteScroll("\(room) content \(Self.pt(old))→\(Self.pt(height)) Δ\(Self.pt(height - old)) following=\(followLatest) "
                             + "sentinel=\(Self.pt(tracking.sentinelBottom)) sinceDrag=\(Self.ms(tracking.lastDrag))")
        }
        // 애니메이션 스크롤이 도는 동안은 보정을 내지 않는다 — 끝난 뒤 `scrollToLatest` 가 한 번 다시 잰다(#497: 둘이 싸워 흔들렸다).
        if !Self.anchored, !tracking.isAnimating, ScrollFollow.shouldRescrollOnContentGrowth(old: old, new: height, following: followLatest) {
            scrollToLatest(proxy, animated: false)
        }
    }

    private func bottomSentinelChanged(_ bottom: Double, _ proxy: ScrollViewProxy) {
        // 2차 계측: 바닥 표지가 한 번에 크게 움직였다(=화면이 튀었다) — 끌기·높이 변화·명령 중 무엇이 먼저였는지.
        let previous = tracking.sentinelBottom
        if previous.isFinite, abs(bottom - previous) >= 120 {
            model.noteScroll("\(room) sentinel-jump \(Self.pt(previous))→\(Self.pt(bottom)) Δ\(Self.pt(bottom - previous)) content=\(Self.pt(contentHeight)) "
                             + "viewport=\(Self.pt(viewportHeight)) following=\(followLatest) sinceDrag=\(Self.ms(tracking.lastDrag))")
        }
        tracking.sentinelBottom = bottom
        if recoverIfPastContentEnd(proxy) { return }
        if !Self.anchored, !tracking.isAnimating, ScrollFollow.needsBottomCorrection(sentinelBottom: bottom, viewportHeight: viewportHeight, following: followLatest) {
            correctBottom(proxy, reason: "sentinel")
        }
        refollowIfSettledAtBottom()
    }

    /// #472: 위로 끝까지 올라오면(따라가기가 꺼진 뒤에만) 과거 글 한 페이지를 위에 붙인다.
    private func topSentinelChanged(_ top: Double, _ proxy: ScrollViewProxy) {
        if ScrollFollow.shouldLoadOlder(sentinelBottom: top, following: followLatest, busy: olderBusy,
                                        exhausted: !model.canLoadOlder(room: room)) {
            loadOlder(proxy)
        }
    }

    /// 실측 보정(바닥 표지가 화면 아래에 남았다) — 진단 기록에 남기고 즉시 최하단.
    private func correctBottom(_ proxy: ScrollViewProxy, reason: String) {
        model.noteScroll("\(room) correct(\(reason)) sentinel=\(Self.pt(tracking.sentinelBottom)) viewport=\(Self.pt(viewportHeight)) → bottom")
        scrollToLatest(proxy, animated: false)
    }

    /// 바닥 앵커가 자리를 지키는 iOS 17+ — 즉시 보정 명령을 내지 않는다(`BottomAnchoredTimeline.isAnchored`).
    private static let anchored = BottomAnchoredTimeline.isAnchored

    /// 진단 기록용 pt 값(미측정 ∞ 는 그대로 표시 — `Int(.infinity)` 는 trap).
    private static func pt(_ value: Double) -> String { value.isFinite ? String(Int(value.rounded())) : "∞" }
    /// 진단 기록용 "그 시각부터 지금까지" ms(끌기 뒤 경과 등). `distantPast` 는 "없음".
    private static func ms(_ since: Date) -> String { since == .distantPast ? "-" : "\(Int(Date().timeIntervalSince(since) * 1000))ms" }

    /// 다시 읽은 뒤 몇 번 더 잰다 — 표지 실측이 다시 오지 않아도(배치가 멈춘 채 빈 화면·최하단 미달) 위치를 바로잡는다.
    private func verifyPositionSoon(_ proxy: ScrollViewProxy) {
        guard !Self.anchored else { return }   // 앵커가 자리를 지킨다 — 재측정 보정은 중복(꿈틀 원인).
        for delay in ScrollFollow.verifyDelays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if recoverIfPastContentEnd(proxy) { return }
                if !tracking.isAnimating, ScrollFollow.needsBottomCorrection(sentinelBottom: tracking.sentinelBottom, viewportHeight: viewportHeight,
                                                                             following: followLatest) {
                    correctBottom(proxy, reason: "verify@\(delay)")
                }
            }
        }
    }

    /// 끌기가 끝나 맨 아래에 멈췄으면 다시 따라간다(#497).
    private func refollowIfSettledAtBottom() {
        guard ScrollFollow.shouldRefollow(following: followLatest, sentinelBottom: tracking.sentinelBottom, viewportHeight: viewportHeight,
                                          sinceDrag: Date().timeIntervalSince(tracking.lastDrag)) else { return }
        followLatest = true
        hasNewBelow = false
    }

    /// #934 받아쓴 글을 작성창 커서 자리에 넣는다(붙여넣기 `.pasteToComposer` 와 같은 길: 포커스 → 잠시 뒤 커서 자리 넣기, 안 되면 끝에).
    /// 진단 기록에는 글자 수만 남긴다(평문 없음).
    private func insertDictation(_ text: String) {
        composerFocused = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let before = FirstResponderText.textBeforeCursor() ?? draft
            let piece = ComposerDictation.insertion(after: before, text: text)
            guard !piece.isEmpty else { return }
            let inserted = FirstResponderText.insert(piece)
            if !inserted { draft = ComposerDictation.merged(draft: draft, text: text) }
            model.noteKey("dictate len=\(text.count) inserted=\(inserted)")
        }
    }

    /// 이 방에 쓰다 만 글을 작성창에 채운다. 이미 글이 있으면(사진 보기에서 돌아온 경우 등) 그대로 둔다.
    private func restoreDraft() {
        guard draft.isEmpty else { return }
        let saved = prefs.draft(for: room)
        guard !saved.isEmpty else { return }
        previousDraft = saved
        restoringDraft = true
        draft = saved
    }

    /// 작성창 글을 보낸다. 암호화 전에 실패하면(동기화 실패·정지 등) 입력을 되돌린다 — 평문은 이 화면만 들고 있다.
    private func sendText(_ text: String) {
        guard isReady, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        previousDraft = ""
        draft = ""
        // 답장이면 본문 앞에 `> 이름 #seq: 요약` + 빈 줄(ReplyQuote). 다시 보내기도 이 본문 그대로다.
        // #1039(§10.3): 직접 답변 「답 쓰기」의 답장이면 요약을 `[직접 답변] 질문` 으로(`composeQuoted`, 공유 벡터 `quoteCompose`).
        let body = replying.map { target -> String in
            if let question = target.askQuestion, let seq = target.seq {
                return AgentChoices.composeQuoted(name: target.name, seq: seq, question: .ask(question), body: text)
            }
            return ReplyQuote.compose(name: target.name, seq: target.seq, original: target.original, reply: text)
        } ?? text
        replying = nil
        // 글은 누르는 즉시 목록에 오른다(`AppModel.outgoing`); 실패하면 말풍선 아래 「보내지 못함 · 다시 보내기」 — 작성창에 되돌리지 않는다.
        Task { _ = await model.send(room: room, text: body) }
    }

    /// #405 P3 하드웨어 키보드 단축키(웹 keyboard.js 차용, iPad 에서 ⌘ 를 누르고 있으면 목록이 보인다):
    /// ⌘↩ 보내기 · Esc 작성창 닫기(대화 읽기) · PageUp/PageDown 이전·다음 대화방 · Home 대화 목록.
    /// 작성창이 키를 먼저 쓰면 여기까지 오지 않아 같은 키를 GameController 로도 받는다(`handleKey`) — 두 길 모두 `perform` 으로 한 번만.
    /// 이 버튼들은 iPad ⌘ 길게 누르기 목록에 이름을 보이는 역할도 한다.
    private var keyboardShortcuts: some View {
        ZStack {
            Button(Strings.sendButton) { if let text = HardwareKeys.outgoingText(draft) { sendText(text) } }.keyboardShortcut(.return, modifiers: .command)
            Button(Strings.shortcutReadTimeline) { shortcut(.escape) }.keyboardShortcut(.escape, modifiers: [])
            Button(Strings.shortcutPreviousRoom) { shortcut(.pageUp) }.keyboardShortcut(.pageUp, modifiers: [])
            Button(Strings.shortcutNextRoom) { shortcut(.pageDown) }.keyboardShortcut(.pageDown, modifiers: [])
            Button(Strings.shortcutRoomList) { shortcut(.home) }.keyboardShortcut(.home, modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private func switchRoom(_ step: Int) {
        let ids = RoomOrder.apply(model.listedRooms, saved: prefs.roomOrder).map(\.room)
        if let next = RoomOrder.neighbor(of: room, in: ids, step: step) { navigator.open(next) }
    }

    /// 이 방이 맨 위에 보이지 않거나 창(초대·복사·사진·파일·알림 실패·사진 전체 화면)이 떠 있으면 키를 쓰지 않는다(웹: 시트가 떠 있으면 가로채지 않음).
    /// #829: 끌기 시작점(타임라인 칸 좌표)이 가로로 넘치는 표·코드 블록 위인가.
    private func backSwipeStartsOnSideScroll(_ start: CGPoint) -> Bool {
        BackSwipe.startsOnSideScroll(x: Double(start.x), y: Double(start.y), blocks: timelineScroll.sideScrollBlocks)
    }

    /// #1144 D: 뒤로가지 않은 끌기의 진단 줄 — 오른쪽 밀기로 보이는 것만(`BackSwipe.looksLikeAttempt`, 세로 스크롤마다 쌓이지 않게).
    private func noteBackSwipeRejected(_ reason: String, start: CGPoint, translation: CGSize) {
        guard BackSwipe.looksLikeAttempt(dx: Double(translation.width), dy: Double(translation.height)) else { return }
        model.noteScroll("\(room) back-swipe no reason=\(reason) x=\(Self.pt(start.x)) dx=\(Self.pt(translation.width)) "
                         + "dy=\(Self.pt(translation.height)) width=\(Self.pt(timelineWidth))")
    }

    private var keysBlocked: Bool {
        navigator.path.last != room || showInvite || muteFailed || selecting != nil || showPhotoPicker || showLibraryPicker || showFileImporter || showCamera
            || PhotoViewerPresence.active
    }

    /// GameController 로 받은 키(`HardwareKeyRouter`). 판정은 Core `HardwareKeys.roomAction`(웹 keyboard.js 휴대폰 세로 규칙).
    /// 지금 키보드가 다루는 곳(작성창 · 대화 읽기 · 선택 모드).
    private var keyMode: HardwareKeys.RoomMode {
        if composerFocused { return .composer }
        return selectingByKey ? .selecting : .reading
    }

    private func handleKey(_ press: HardwareKeys.Press, _ proxy: ScrollViewProxy) {
        let decided = HardwareKeys.roomAction(press, mode: keyMode)
        // 작성 중 글자·방향키는 남기지 않는다(진단 기록을 밀어내고 타이핑 메타데이터가 된다) — 동작이 정해진 키만.
        if decided != nil || keyMode != .composer { model.noteKey("gc \(press.key.rawValue) mods=\(press.modifiers.rawValue) mode=\(keyMode) → \(decided?.rawValue ?? "-")"
                      + (keysBlocked ? " blocked" : "") + " input=\(FirstResponderText.isActive)") }
        guard let action = decided else { return }
        // 같은 물리 키가 SwiftUI 단축키 길로 이미 처리됐으면(앱을 켜고 첫 누름) 버린다 — 그 사이 상태가 바뀌어(예: 작성창 → 읽기)
        // 같은 키가 다른 동작(선택 모드 시작)으로 판정되는 것까지 막으려고 동작 이름이 아니라 키 단위로 거른다.
        HardwareKeyRouter.shared.once("key:" + press.key.rawValue, from: .gameController) { perform(action, proxy) }
    }

    /// SwiftUI 단축키 길 — GameController 가 키를 주기 시작하면 쓰지 않는다(`once`). 화면 위치가 필요한 동작(스크롤·선택)은
    /// 여기서 하지 않고 GameController 길에 맡긴다(proxy 없이 기록만 하고 진짜 처리를 막는 일이 없게).
    private func shortcut(_ key: HardwareKeys.Key) {
        guard let action = HardwareKeys.roomAction(.init(key), mode: keyMode), !Self.needsScrollProxy.contains(action) else { return }
        model.noteKey("shortcut \(key.rawValue) mode=\(keyMode) → \(action.rawValue)")
        HardwareKeyRouter.shared.once("key:" + key.rawValue, from: .shortcut) { perform(action, nil) }
    }

    private static let needsScrollProxy: Set<HardwareKeys.RoomAction> = [.scrollUp, .scrollDown, .startSelecting, .selectUp, .selectDown]

    /// 단축키 동작. 창이 떠 있거나 맨 위가 아니면 어느 길이든 쓰지 않는다(띄운 화면이 시트의 다음 응답자라 SwiftUI 단축키도 닿는다).
    private func perform(_ action: HardwareKeys.RoomAction, _ proxy: ScrollViewProxy?) {
        guard !keysBlocked else { return }
        switch action {
        case .previousRoom: switchRoom(-1)
        case .nextRoom: switchRoom(1)
        case .backToList: navigator.backToList()
        case .readTimeline:
            // 작성창 → 대화 읽기는 마지막 말풍선부터, 선택 모드 → 대화 읽기는 고르던 자리에서 이어 읽는다.
            if !selectingByKey { keyCursor = nil }
            selectingByKey = false
            composerFocused = false
        case .focusComposer:
            keyCursor = nil
            selectingByKey = false
            composerFocused = true   // onChange(of: composerFocused) 가 최신 글로 내려 준다
        case .scrollUp, .scrollDown:
            selectingByKey = false
            if let proxy { scrollByKey(action, proxy) }
        case .send, .newline:
            // 작성창 Return 은 입력칸(ComposerTextView)이 키를 직접 받아 처리한다 — 같은 누름의 GameController 도착은 쓰지 않는다.
            break
        case .startSelecting:
            if let proxy { select(step: 0, proxy) }
        case .selectUp:
            if let proxy { select(step: -1, proxy) }
        case .selectDown:
            if let proxy { select(step: 1, proxy) }
        case .openSelection:
            if let text = selectedText { selecting = SelectableMessage(text: text, fromKeyboard: true) }
            model.noteKey("open-selection len=\(selectedText?.count ?? -1)")
        case .copySelection:
            if let text = selectedText {
                MessageCopy.copy(text)
                toast = Strings.notifyCopied
            }
            model.noteKey("copy-bubble len=\(selectedText?.count ?? -1)")
        case .pasteToComposer:
            // 선택 창에서 블록으로 복사한 글을 답장에 쓰는 흐름: 작성창으로 가서 커서 자리에 붙인다.
            guard let clip = MessageCopy.clipboardText, !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                model.noteKey("paste clipboard=empty")
                break
            }
            keyCursor = nil
            selectingByKey = false
            composerFocused = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                let inserted = FirstResponderText.insert(clip)
                if !inserted { draft += clip }
                model.noteKey("paste len=\(clip.count) inserted=\(inserted) input=\(FirstResponderText.isActive)")
            }
        }
    }

    /// 선택 모드에서 고른 말풍선의 글(복사할 수 없는 첨부·복호화 실패 행은 고르지 않는다).
    private var selectedText: String? {
        guard selectingByKey, let id = keyCursor, let item = messages.first(where: { $0.id == id }) else { return nil }
        return MessageCopy.text(of: item.record)
    }

    /// 선택 모드 시작(`step` 0)·이동(±1). 복사할 글이 있는 말풍선만 오간다.
    private func select(step: Int, _ proxy: ScrollViewProxy) {
        let rows = messages.filter { MessageCopy.text(of: $0.record) != nil }.map(\.id)
        guard let id = HardwareKeys.selectTarget(rows: rows, cursor: keyCursor, step: step) else { return }
        keyCursor = id
        selectingByKey = true
        followLatest = false
        tracking.lastDrag = Date()
        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) }
    }

    /// 대화 읽기 ↑/↓. ↑/↓ 는 설정 「↑/↓ 키 이동」에 따라 보이는 칸의 비율만큼(`scrollByPixels`) 또는 말풍선 하나씩
    /// (`HardwareKeys.scrollTarget`). 위로 가면 따라가기를 끄고, 맨 아래에 닿으면 다시 켠다(「내 마지막 말」 바와 같은 방식).
    private func scrollByKey(_ action: HardwareKeys.RoomAction, _ proxy: ScrollViewProxy) {
        if scrollByPixels(up: action == .scrollUp, proxy) { return }
        let target = HardwareKeys.scrollTarget(rows: shownIDs, cursor: keyCursor, up: action == .scrollUp)
        switch target {
        case .row(let id)?:
            keyCursor = id
            followLatest = false
            // 손가락 끌기와 같게 취급한다: 바닥 근처에서 ↑ 해도 `refollowIfSettledAtBottom`(sinceDrag 기준)이 바로 따라가기를 되돌리지 않게.
            tracking.lastDrag = Date()
            withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) }
        case .latest?:
            keyCursor = nil
            followLatest = true
            hasNewBelow = false
            scrollToLatest(proxy, animated: true)
        case nil:
            break
        }
    }

    /// 설정이 작게·보통·크게면 보이는 칸의 그 비율만큼 픽셀로 옮긴다(`HardwareKeys.pixelScrollTarget`). 처리했으면 true.
    /// 말풍선 단위이거나 스크롤 뷰·칸 크기를 아직 모르면 false — 호출자가 종전 말풍선 단위로 옮긴다.
    /// 말풍선 커서(`keyCursor`)는 비운다: 손가락 스크롤과 같은 취급(선택 모드는 마지막 말풍선에서 시작).
    private func scrollByPixels(up: Bool, _ proxy: ScrollViewProxy) -> Bool {
        guard let fraction = HardwareKeys.ArrowScrollStep.from(arrowStepRaw).viewportFraction,
              let scroll = timelineScroll.attached else { return false }
        let inset = scroll.adjustedContentInset
        let viewport = Double(scroll.bounds.height - inset.top - inset.bottom)
        guard viewport > 0 else { return false }
        let target = HardwareKeys.pixelScrollTarget(offset: Double(scroll.contentOffset.y), viewport: viewport,
                                                    minOffset: Double(-inset.top),
                                                    maxOffset: Double(scroll.contentSize.height + inset.bottom - scroll.bounds.height),
                                                    fraction: fraction, up: up)
        keyCursor = nil
        switch target {
        case .offset(let y)?:
            followLatest = false
            // 손가락 끌기와 같게: 바닥 근처에서 ↑ 해도 `refollowIfSettledAtBottom` 이 바로 따라가기를 되돌리지 않게.
            tracking.lastDrag = Date()
            model.noteScroll("\(room) key-scroll \(up ? "up" : "down") \(Self.pt(Double(scroll.contentOffset.y)))→\(Self.pt(y)) viewport=\(Self.pt(viewport))")
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: CGFloat(y)), animated: true)
        case .latest?:
            followLatest = true
            hasNewBelow = false
            scrollToLatest(proxy, animated: true)
        case nil:
            break   // 맨 위 ↑ = 제자리(과거 글은 맨 위 표지가 가까워지면 종전처럼 더 읽는다)
        }
        return true
    }

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && isReady }

    private var isReady: Bool {
        if case .ready = model.phase { return true }
        return false
    }

    /// 이 방의 정지 사유(다른 방의 정지는 여기 보이지 않는다 — 전역 배너가 알린다).
    private var haltedReason: String? {
        model.rooms.first { $0.room == room }?.haltedReason
    }

    /// 시스템 선택 창에서 고른 사진(보관함 권한을 거절한 경우).
    private func sendPhotos(_ items: [PhotosPickerItem]) async {
        await sendPhotoBatch(items) { try? await $0.loadTransferable(type: Data.self) }
    }

    /// 보관함 선택 창에서 고른 사진 — 원본(iCloud 에만 있으면 받는다)을 한 장씩 읽는다.
    private func sendAssets(_ assets: [PHAsset]) async {
        await sendPhotoBatch(assets) { await PhotoLibraryLoader.data(for: $0) }
    }

    /// 고른 사진들을 고른 순서대로 한 장씩(`PhotoBatch`). 실패 안내는 다 보낸 뒤 한 번 — 한 장이면 종전 문구 그대로.
    private func sendPhotoBatch<Item>(_ items: [Item], load: (Item) async -> Data?) async {
        attachBusy = true
        defer { attachBusy = false; photoBatchStep = nil }
        let report = await PhotoBatch.send(
            items,
            load: load,
            prepare: { AttachmentPreparer.preparePhoto($0) },
            send: { _ = await model.sendAttachment(room: room, data: $0) },
            progress: { current in if items.count > 1 { photoBatchStep = (current, items.count) } })
        if let message = report.message { model.noteError(message) }
    }

    /// 「사진 보내기」: 사진 보관함 권한으로 창을 고른다(`PhotoLibraryAccess`). 아직 묻지 않았으면 먼저 묻는다.
    /// 시트가 뜨기 전에 키보드를 닫는다 — 키보드는 앱 화면보다 위 창이라 시트 아래쪽을 덮는다(「사진 찍기」 #974 와 같은 이유).
    private func openPhotos() {
        composerFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        switch PhotoLibraryAccess.route(PhotoLibraryAccess.status) {
        case .library:
            DispatchQueue.main.async { showLibraryPicker = true }
        case .system:
            DispatchQueue.main.async { showPhotoPicker = true }
        case .ask:
            Task {
                let status = await PhotoLibraryAccess.request()
                if PhotoLibraryAccess.route(status) == .library { showLibraryPicker = true } else { showPhotoPicker = true }
            }
        }
    }

    /// #974: 「사진 찍기」 — 키보드를 먼저 닫고 카메라를 띄운다.
    /// 시스템 키보드는 앱 화면보다 위 창에 그려져서, 입력칸이 포커스를 쥔 채 전체 화면 카메라를 띄우면 키보드가 셔터를 덮는다(오너 실기기 2026-12-06).
    /// 포커스 바인딩만 내리면 입력칸의 응답자 해제가 다음 런루프로 밀린다(`ComposerTextView.updateUIView`). 그래서 여기서 바로 내리고, 카메라는 그다음 런루프에 띄운다.
    private func openCamera() {
        composerFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        DispatchQueue.main.async { showCamera = true }
    }

    /// #947: 카메라로 찍은 한 장 → JPEG(방향은 `jpegData` 가 EXIF 로 담는다) → 사진 선택과 같은 준비·전송 경로.
    private func sendCapturedPhoto(_ image: UIImage) async {
        attachBusy = true
        defer { attachBusy = false }
        guard let raw = image.jpegData(compressionQuality: 0.9) else { model.noteError(Strings.attachCameraUnreadable); return }
        guard let prepared = AttachmentPreparer.preparePhoto(raw) ?? AttachmentPreparer.shrink(image) else {
            model.noteError(Strings.attachmentTooLarge(raw.count)); return
        }
        await model.sendAttachment(room: room, data: prepared)
    }

    private func sendFile(_ result: Result<URL, Error>) async {
        attachBusy = true
        defer { attachBusy = false }
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let raw = try? Data(contentsOf: url) else { model.noteError(Strings.attachFileUnreadable); return }
        guard let prepared = AttachmentPreparer.prepareFile(raw) else { model.noteError(Strings.attachmentTooLarge(raw.count)); return }
        await model.sendAttachment(room: room, data: prepared)
    }
}

struct MessageRow: View {
    let item: AppModel.TimelineItem
    let mine: Bool
    /// #405 시간 표시: 묶음의 마지막 행만 시각을 받는다(nil = 숨김).
    var time: Date? = nil
    /// #405 P1: 에이전트 글이면 카드·승인 카드로 그린다.
    var roster = AgentRoster(actors: [])
    /// #1077: 이름줄·카드의 보낸이 이름 규칙(`AppModel.personNames` — 사람은 릴레이 닉네임 → 기본 표 → actor). 닉네임 표가 바뀌면 이 값이
    /// 달라져 행이 다시 그려진다.
    var names: PersonNames = .builtIn
    var approval: AgentApproval.State? = nil
    var canAnswer = true
    var decide: (Int, Bool) -> Void = { _, _ in }
    /// agent-choices-v1(#620 · 복수 #624): 이 에이전트 글의 선택지 카드(nil = 선택지 없음) · 보내는 중 · 「보내기」(고른 번호, 오름차순).
    var choiceCard: AgentChoices.Card? = nil
    var choiceSending = false
    /// 카드의 체크(대화방이 글 seq 별로 들고 있다 — §3.1 단축키와 공유).
    var choiceSelected: Binding<Set<Int>> = .constant([])
    var choose: ([Int]) -> Void = { _ in }
    /// #398: 첨부 본체를 읽어 행 높이가 바뀐 뒤 한 번.
    var onAttachmentLoaded: () -> Void = {}
    /// #690 계약 v2: 링크·카드 대상을 정하는 사이트 목록(`AppModel.previewSites` — 받기 전·실패면 내장 폴백). 바뀌면 이 행이 다시 그려진다.
    var previewSites: PreviewSites = .fallback
    /// #683 2단계: 링크 미리보기 카드를 받아 온다(방 화면이 `AppModel.linkPreviewCard` — 같은 릴레이 인증·앱 메모리 캐시). nil = 카드 없음.
    var loadLinkPreview: (URL) async -> LinkPreviewStore.Card? = { _ in nil }
    /// 보내는 글이 실패했을 때 「다시 보내기」.
    var retry: () -> Void = {}
    /// 아직 나가지 않은 글(연결되면 보냅니다·보내지 못함)의 「삭제」 — 다시 보내지 않고 버린다.
    var discard: () -> Void = {}
    /// 꾹 누르기 메뉴 「선택해서 복사」 — 방 화면이 창을 띄운다.
    var selectText: (String) -> Void = { _ in }
    /// 꾹 누르기 메뉴 「답장」 — nil 이면 항목 없음(보낼 수 없는 방).
    var reply: (() -> Void)? = nil
    /// 인용 상자를 누르면 그 seq 글로(방 화면이 스크롤).
    var openReplyTarget: (Int64) -> Void = { _ in }
    /// #954: 보고서 카드 접힘(방이 글 seq 별로 들고 있다) · 카드 「복사」 뒤 방의 「복사했습니다」.
    var reportCollapsed: Binding<Bool> = .constant(false)
    var copied: () -> Void = {}
    /// 리디자인 4차 1b(#954 ④): answered·dismissed 카드의 답(또는 「답변 안 함」)을 이 기기가 아닌 곳(내 다른 기기)에서 보냈다 — 접힌 줄 「다른 기기에서 보냄」.
    var choiceElsewhere = false
    /// 이 글이 방의 열린 직접 답변 차례면 그 질문(한 줄) — 직접 답변 카드 + 본문의 「직접 답변」 줄 숨김. nil = 없음.
    var askTurn: String? = nil
    /// 「답 쓰기」: 방 화면이 질문을 작성창 맨 앞에 인용하고 커서를 넣는다.
    var writeAnswer: (String) -> Void = { _ in }
    /// #1009(규격 §9.2) [답변 안 함]: 방 화면이 `답변 안 함` 한 줄을 카드 「보내기」와 같은 전송 경로로 보낸다(선택 카드 · 직접 답변 카드 공용).
    var dismissQuestion: () -> Void = {}
    /// 꺼진 자리(정지된 방) — 「내 차례」 카드의 「보내기」·「답변 안 함」을 잠근다(§3.1 단축키의 활성 조건과 같다).
    var turnHalted = false
    /// 이 글이 방의 열린 「내 차례」면 그 카드의 세로 자리 보고(입력창 위 도크 보이기). nil = 보고 안 함.
    var turnSpan: ((TurnCardSpan?) -> Void)? = nil
    /// #1039(§10.6): 이 글이 §10 질문의 열린 차례면 그 관리번호(질문 글 seq) — 카드 머리 `Q<seq>`. nil = 표시 없음.
    var questionNumber: Int64? = nil
    /// 사진 묶음(오너 요청 2026-12-14, Core `PhotoAlbums`): 이 행이 묶음의 첫 사진이면 묶음 전체(2장 이상, 타임라인 순서) — 말풍선 하나에 미리보기.
    var album: [AppModel.TimelineItem] = []
    @Environment(\.hande) private var p
    /// #647(오너 요청 2026-11-01): 사진 말풍선 옆 공유 아이콘의 공유 파일 — 말풍선(AttachmentBubble)이 준비되면 알려 준다.
    @State private var photoShareURL: URL?
    /// #683 2단계: 이 행에서 받아 온 미리보기 카드와 그 대상 링크(캐시에 이미 있으면 `shownPreview` 가 첫 프레임부터 그린다).
    /// #690: 사이트 목록이 도착하면 대상이 바뀔 수 있어 링크와 함께 둔다(다른 링크의 카드를 그리지 않게).
    @State private var linkPreview: LoadedLinkPreview?
    private var message: MessageRecord { item.record }
    /// 받은(저장된) 첨부 말풍선 — 보내는 중인 첨부는 한 줄 글이라 종전 여백.
    private var isMedia: Bool { message.kind.isFile && item.outgoing == nil }
    /// 사진 말풍선(내용 힌트가 image/*) — 「저장·공유」 줄 대신 말풍선 바깥 옆에 공유 아이콘. 자리는 첫 프레임부터 둔다.
    /// 묶음은 옆 공유 아이콘을 두지 않는다(어느 사진인지 모호하다) — 전체 보기 창 · 전체 화면 보기에서 한 장씩 공유한다.
    private var isPhotoRow: Bool { isMedia && !isAlbum && AttachmentBubble.sharesBeside(message) }
    /// 이 행이 사진 묶음 말풍선을 그린다.
    private var isAlbum: Bool { isMedia && album.count > 1 }
    /// 사진 말풍선의 테두리 두께(pt).
    static let mediaInset: CGFloat = 3

    var body: some View {
        rowBody.modifier(SwipeToReply(reply: swipeReply))
    }

    @ViewBuilder private var rowBody: some View {
        if isAgentRow {
            agentRow
        } else if isFleetReport {
            // #998: 플릿 알림 보고서는 에이전트 보고서처럼 행 전체 폭 — 시각은 카드 머리로(옆 시각 · 반대쪽 여백 없음).
            bubbleColumn(fleetReport: true)
        } else {
            bubbleRow
        }
    }

    private var isAgentRow: Bool { !mine && message.kind == .text && roster.isAgent(message) }

    /// 「내 차례」 카드(선택지 · 직접 답변)의 활성 — 방이 준비됐고, 보내는 중(「보내기」·「답변 안 함」)이 아니고, 꺼진 자리가 아니다.
    /// 「보내기」와 「답변 안 함」은 이 값 하나로 같이 잠긴다(#1009, 규격 §9.2).
    private var turnEnabled: Bool { canAnswer && !choiceSending && !turnHalted }

    /// 플릿 알림 보고서(#998, ALERT-REFS-V1 §3 — 웹 `ui.js` `fleetReport`): 플릿 알림 봇 글 중 노드 알림(`[노드] #번호` 머리)은 길이와 상관없이,
    /// 릴레이가 만든 글은 긴 것(다이제스트)만 보고서 카드. 회신 확인 · 재통지와 다른 서비스 봇(카드 · 번개장터 · 인스타)은 말풍선 그대로.
    /// #1029: 이 판정과 `agentRow` 의 보고서 갈래를 바꾸면 Core `ReportFold.isReportCard`(지난 보고서 기본 접힘)도 같이 바꾼다.
    private var isFleetReport: Bool {
        message.kind == .text && message.senderActor == AlertRefs.fleetActor
            && (AlertRefs.isNodeAlert(message.body) || AgentMarkdown.isReport(message.body))
    }

    /// 밀어서 답장(오너 2026-11-09): 꾹 누르기 「답장」이 있는 말풍선·에이전트 카드만. 승인 카드·처리 결과 한 줄은 메뉴가 없어 제외.
    /// 옆으로 미는 블록(코드·표)이 든 카드도 붙인다 — 그 블록 위에서 시작한 끌기만 블록 스크롤 몫으로 둔다(#737, `SwipeToReply`).
    private var swipeReply: (() -> Void)? {
        guard let reply, MessageCopy.text(of: message) != nil else { return nil }
        if isAgentRow {
            guard AgentApproval.request(in: message.body) == nil, AgentApproval.resolution(in: message.body) == nil else { return nil }
        }
        return reply
    }

    @ViewBuilder private var agentRow: some View {
        // #1077 v1.1: 주인이 정한 봇 이름(주인 표에 있는 봇만) → 노드 닉네임 — 말풍선 이름줄과 같은 `PersonNames`.
        let name = names.participant(device: message.senderDevice)
        if let request = AgentApproval.request(in: message.body) {
            ApprovalCard(name: name, request: request, state: approval ?? .closed, enabled: canAnswer, time: time) { allow in
                decide(request.number, allow)
            }
        } else if AgentApproval.resolution(in: message.body) != nil {
            // 처리 결과(「승인 #1: 허용했습니다.」)는 카드 대신 한 줄 — 위 승인 카드가 이미 결과를 보여 준다.
            HStack(spacing: 6) {
                SeatDot(agent: true, size: 6)
                Text(message.body).font(.caption).foregroundStyle(p.inkDim)
                if let time { Text("· \(Strings.messageTime(time))").font(.caption2).foregroundStyle(p.inkDim) }
            }
            .frame(maxWidth: .infinity, alignment: .center)
        } else {
            // #834: 복사·답장 글에는 스킬 줄(칩)을 넣지 않는다.
            let copyText = MessageCopy.text(of: message).map { AgentSkills.split($0).body }
            let split = AgentSkills.split(message.body)
            VStack(alignment: .leading, spacing: 6) {
                if AgentMarkdown.isReport(split.body) {
                    // #954: 긴 답(제목·표·코드 또는 12줄 초과) = 보고서 카드 — 시각은 머리로. 에이전트 글에만(사람·서비스 봇은 이 행에 오지 않는다).
                    AgentReportCard(name: name, text: split.body, skills: split.skills, time: time,
                                    collapsed: reportCollapsed, copyText: copyText, copied: copied, hideAsk: askTurn != nil)
                        .messageCopyMenu(copyText, select: selectText, reply: reply)
                } else {
                    // #954 ④: 직접 답변 카드가 열려 있으면 본문의 「직접 답변」 줄은 카드로 옮긴다(복사 글은 그대로).
                    AgentMessageCard(name: name, text: message.body, time: time, hideAsk: askTurn != nil)
                        .messageCopyMenu(copyText, select: selectText, reply: reply)
                }
                // 선택지(open = 「내 차례」 카드, answered · dismissed = 한 줄). closed 는 말풍선만.
                if let card = choiceCard, card.state != .closed {
                    AgentChoicesCard(choices: card.choices, state: card.state, enabled: turnEnabled,
                                     selected: choiceSelected, send: choose,
                                     sending: choiceSending, asker: name, service: false, elsewhere: choiceElsewhere,
                                     dismiss: dismissQuestion, number: questionNumber)
                        .reportTurnCardSpan(card.state == .open ? turnSpan : nil)
                } else if let question = askTurn {
                    // 리디자인 4차 1b(#954 ④): 선택 카드가 없는 가장 최근 질문 글(에이전트)의 「직접 답변」 → 「내 차례」 카드(답 쓰기 · 답변 안 함).
                    AgentAskCard(question: question, asker: name, enabled: turnEnabled, dismiss: dismissQuestion,
                                 write: { writeAnswer(question) }, number: questionNumber)
                        .reportTurnCardSpan(turnSpan)
                }
            }
        }
    }

    /// 보내는 글의 상태(말풍선 아래): 보내는 중 · 연결되면 보냅니다 + 삭제 · 보내지 못함 + 다시 보내기 + 삭제.
    @ViewBuilder private var outgoingStatus: some View {
        switch item.outgoing {
        case .sending?:
            Text(Strings.outgoingSending).font(.caption2).foregroundStyle(p.inkDim)
        case .queued?:
            HStack(spacing: 4) {
                Label(Strings.outgoingQueued, systemImage: "clock").foregroundStyle(p.inkDim)
                Text("·").foregroundStyle(p.inkDim)
                Button(Strings.outgoingDiscard, action: discard).buttonStyle(.borderless).font(.caption2.weight(.semibold)).foregroundStyle(p.inkDim)
                    .accessibilityIdentifier("outgoing-discard")
            }
            .font(.caption2)
        case .failed(let reason)?:
            // 주의/실패 = 붉은 잉걸 + 글자(디자인 2차 2d: 「보내지 못함 · 다시 보내기」, 링크 600) — 색만이 아니라 글자로 남긴다.
            // 2차-B B3: 글자 600, 밤은 #F08A70(붉은 잉걸 위 가독).
            HStack(spacing: 4) {
                Text("\(Strings.outgoingFailed) ·").foregroundStyle(p.warnText)
                Button(Strings.outgoingRetry, action: retry).buttonStyle(.borderless).font(.caption2.weight(.semibold)).foregroundStyle(p.warnText)
                    .accessibilityIdentifier("outgoing-retry")
                Text("·").foregroundStyle(p.warnText)
                Button(Strings.outgoingDiscard, action: discard).buttonStyle(.borderless).font(.caption2.weight(.semibold)).foregroundStyle(p.warnText)
                    .accessibilityIdentifier("outgoing-discard")
            }
            .font(.caption2.weight(.semibold))
            .accessibilityHint(reason)
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private var timeLabel: some View {
        if let time {
            Text(Strings.messageTime(time)).font(.caption2).foregroundStyle(p.inkDim).fixedSize()
        }
    }

    private var failed: Bool {
        if case .failed? = item.outgoing { return true }
        return false
    }
    private var queued: Bool {
        if case .queued? = item.outgoing { return true }
        return false
    }
    /// 낮불의 「연결되면 보냅니다」 = 흰 면 + 1.5 먹 점선 + 먹 글자(투명도 대신 — 2차-B B3).
    private var queuedDay: Bool { mine && queued && p.isDay }
    /// 보내는 중인 첨부(저장소에 아직 없음) — 200×150 자리 그림 말풍선(여백 0).
    private var isPendingAttachment: Bool { message.kind.isFile && item.outgoing != nil }

    /// 내 말풍선 = 불(낮불은 먹 — 주황은 허락·보내기 버튼만), 남의 말풍선 = 면 + 선. 디자인 1차 1c/1d.
    /// 보내지 못함(디자인 2차 2d) = 밤 면 주황 22% + 선 1.5 붉은 잉걸 + 크림 글자 / 낮불 흰 면 + 2px 붉은 잉걸 + 먹 글자(2차-B).
    private var bubbleFill: Color {
        if isPendingAttachment { return .clear }
        if mine && failed { return p.isDay ? p.surface : p.ember.opacity(0.22) }
        if queuedDay { return p.surface }
        return mine ? (p.isDay ? p.ink : p.ember) : p.surface
    }
    private var bubbleText: Color {
        if mine && (failed || queuedDay) { return p.ink }
        return mine ? (p.isDay ? p.bgTop : p.onEmber) : p.ink
    }
    private var bubbleStroke: Color {
        if failed { return p.warn }
        if queuedDay { return p.ink }
        return mine ? .clear : p.stroke
    }
    private var bubbleStrokeWidth: CGFloat {
        if failed { return p.warnLineWidth }
        return queuedDay ? 1.5 : p.lineWidth
    }
    private var bubbleDash: [CGFloat] { queuedDay ? p.disabledDash : [] }
    /// 연결되면 보냅니다·보내는 중 = 밤 75% 흐림(시계 아이콘과 함께). 보내지 못함은 흐리지 않는다 — 색·선·글자로 말한다. 낮불은 투명도 0.
    private var bubbleOpacity: Double { item.outgoing == nil || failed || p.isDay ? 1 : 0.75 }
    private var contentInset: CGFloat { isMedia ? Self.mediaInset : (isPendingAttachment ? 0 : 14) }
    private var contentInsetV: CGFloat { isMedia ? Self.mediaInset : (isPendingAttachment ? 0 : 11) }

    private var bubbleRow: some View {
        HStack(alignment: .bottom, spacing: 6) {
            // 사진 행은 공유 아이콘 자리(44pt)가 반대쪽 여백 몫을 한다 — 좁은 화면에서 사진이 종전보다 더 줄지 않게.
            if mine { Spacer(minLength: isPhotoRow ? 0 : 40); timeLabel }
            if isPhotoRow {
                PhotoShareRow(mine: mine, shareURL: photoShareURL) { bubbleColumn() }
            } else {
                bubbleColumn()
            }
            if !mine { timeLabel; Spacer(minLength: isPhotoRow ? 0 : 40) }
        }
    }

    /// 말풍선 한 칸(보낸이 · 말풍선 · 미리보기 카드 · 선택 카드 · 전송 상태). `fleetReport` = 말풍선 자리에 플릿 알림 보고서 카드(#998).
    private func bubbleColumn(fleetReport: Bool = false) -> some View {
        VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
            if !mine {
                // #405 P2: 기기 ID 대신 이름 · 기기 종류(오너 · PC). 앞에 사람 점 ●(크림).
                HStack(spacing: 5) {
                    SeatDot(size: 7)
                    Text(Strings.senderLabel(device: message.senderDevice, names: names)).font(.caption).foregroundStyle(p.inkDim)
                }
                .padding(.leading, 4)
            }
            if fleetReport {
                fleetReportCard
                    .task(id: previewTarget) { await loadPreview() }
            } else {
                content
                    // 첨부(사진·파일)는 베젤을 최소화(오너 요청 2026-10-27) — 사진이 말풍선을 거의 채우고, 글 줄은 AttachmentBubble 이 자체 여백을 준다.
                    .padding(.horizontal, contentInset)
                    .padding(.vertical, contentInsetV)
                    .background(bubbleFill)
                    .foregroundStyle(bubbleText)
                    .clipShape(BubbleShape(mine: mine))
                    .overlay(BubbleShape(mine: mine).stroke(bubbleStroke, style: StrokeStyle(lineWidth: bubbleStrokeWidth, dash: bubbleDash)))
                    .contentShape(.contextMenuPreview, BubbleShape(mine: mine))
                    .messageCopyMenu(MessageCopy.text(of: message), select: selectText, reply: reply)
                    .opacity(bubbleOpacity)
                    // #683 2단계: 말풍선이 보일 때 미리보기를 묻는다(lazy). 대상이 없으면 바로 끝난다.
                    .task(id: previewTarget) { await loadPreview() }
            }
            // 접힌 플릿 알림 보고서는 미리보기 카드도 숨긴다(웹 `.fleet-report.collapsed .link-preview`).
            if let target = previewTarget, let card = shownPreview, !(fleetReport && reportCollapsed.wrappedValue) {
                LinkPreviewCard(url: target, card: card)
            }
            // §6.1(#713): 서비스 봇 글(플릿 알림 ok/hold)의 명시 블록 카드. `choiceCard` 는 에이전트·서비스 봇 글에만 계산되고
            // 에이전트 글은 `agentRow` 가 그리므로, 여기 오는 카드는 서비스 봇 몫이다(#713 은 계산만 넓히고 이 행에 그리지 않았다).
            // 4차 1b(#954 ④): 서비스 봇 카드는 「알림 확인 · 」 머리 + 중립 선. 직접 답변 줄도 같은 「내 차례」 카드(본문 글은 평문 그대로).
            if !mine, let card = choiceCard, card.state != .closed {
                AgentChoicesCard(choices: card.choices, state: card.state, enabled: turnEnabled,
                                 selected: choiceSelected, send: choose,
                                 sending: choiceSending, asker: names.participant(device: message.senderDevice), service: true,
                                 elsewhere: choiceElsewhere, dismiss: dismissQuestion, number: questionNumber)
                    .reportTurnCardSpan(card.state == .open ? turnSpan : nil)
            } else if !mine, let question = askTurn {
                AgentAskCard(question: question, asker: names.participant(device: message.senderDevice), service: true,
                             enabled: turnEnabled, dismiss: dismissQuestion, write: { writeAnswer(question) }, number: questionNumber)
                    .reportTurnCardSpan(turnSpan)
            }
            outgoingStatus
        }
    }

    /// 플릿 알림 보고서 카드(#998): 에이전트 보고서와 같은 머리(「보고서 · 시각」 + 접기 · 복사 · 공유). 본문은 서비스 봇 말풍선과 같은 평문
    /// (허용 링크 · `#번호` 이동, `content` 의 서비스 봇 가지와 같은 글) — 마크다운으로 풀지 않는다.
    /// 「복사」·「공유」(머리 버튼과 꾹 누르기 메뉴)는 끝의 ok/hold 선택지 블록을 뗀 글(`AlertRefs.shareText`) — 그 답은 플릿 알림 방에서만
    /// 뜻이 있다. 선택 카드 자체는 지금처럼 카드 아래(`bubbleColumn`)에 그린다.
    private var fleetReportCard: some View {
        let shareText = AlertRefs.shareText(message.body)
        return AgentReportCard(name: names.participant(device: message.senderDevice), text: shareText, time: time,
                               collapsed: reportCollapsed, copyText: shareText, copied: copied,
                               plain: ServiceLinks.attributed(message.body, hosts: ServiceLinks.serviceHosts(previewSites),
                                                              open: previewSites.isOpen, alertRefs: true))
            .messageCopyMenu(shareText, select: selectText, reply: reply)
    }

    /// 미리보기 대상(#690 계약 v2): 저장된 사람·서비스 봇 글 말풍선 링크 중 preview 사이트의 첫 링크(`ServiceLinks.previewTarget`,
    /// 폴백 목록이면 v1 x status 규칙, #1162 open 모드면 평범한 호스트 이름의 첫 https 링크). 에이전트 글은 `agentRow`(링크 지움)로 가서
    /// 여기 오지 않는다. 보내는 중·실패한 내 글은 저장된 뒤에.
    private var previewTarget: URL? {
        guard message.kind == .text, item.outgoing == nil else { return nil }
        // 답장 글은 인용 머리(원문 요약)의 링크가 아니라 내 글의 링크로.
        return ServiceLinks.previewTarget(in: ReplyQuote.visibleText(message.body), sites: previewSites)
    }

    /// 그릴 카드: 이 행이 지금 대상으로 받아 온 것, 없으면 캐시(행이 새로 만들어져도 첫 프레임부터 같은 높이 — 첨부 `AttachmentPreviewCache` 와 같은 이유).
    private var shownPreview: LinkPreviewStore.Card? {
        guard let target = previewTarget else { return nil }
        if let loaded = linkPreview, loaded.url == target { return loaded.card }
        return LinkPreviewStore.shared.cached(target)?.card
    }

    private func loadPreview() async {
        guard let target = previewTarget, linkPreview?.url != target else { return }
        if let hit = LinkPreviewStore.shared.cached(target) {
            linkPreview = hit.card.map { LoadedLinkPreview(url: target, card: $0) }
            return
        }
        let card = await loadLinkPreview(target)
        guard !Task.isCancelled, let card else { return }
        linkPreview = LoadedLinkPreview(url: target, card: card)
        onAttachmentLoaded()   // 행 높이가 바뀌었다 — 맨 아래를 따라가는 중이면 다시 붙인다(첨부 로딩과 같은 경로)
    }

    @ViewBuilder private var content: some View {
        switch message.kind {
        case .attachment where item.outgoing != nil, .fileV2 where item.outgoing != nil:
            // 아직 저장소에 없는 첨부(보내는 중): 디자인 2차 2d — 200×150 자리 그림 + 아래 「사진·파일 보내는 중」 + 진행선 3px(숫자·% 없음).
            OutgoingAttachmentPlaceholder()
        case .attachment, .fileV2:
            // 분리 첨부(#499): attachment 칸은 설명자(키) — 말풍선이 blob 을 받아 열고, 설명자는 화면·공유에 쓰지 않는다.
            if isAlbum {
                PhotoAlbumBubble(items: album, onLoaded: onAttachmentLoaded)
            } else {
                AttachmentBubble(item: item, onLoaded: onAttachmentLoaded, onShareURL: { photoShareURL = $0 })
            }
        case .undecryptable:
            Text(Strings.undecryptable)
        default:
            // 링크 색 = 말풍선 글자색(+ ServiceLinks 의 밑줄). 앱 tint(불색)를 그대로 쓰면 밤 테마 내 말풍선(불색 면)에서 링크가 안 보였다.
            if Strings.serviceNames[message.senderActor] != nil {
                // 서비스 봇(알림 전용): 허용 링크(인스타그램 + 사이트 목록 호스트, #1162 open 모드면 평범한 호스트 이름 아무거나)를 누를 수 있게.
                Text(ServiceLinks.attributed(message.body, hosts: ServiceLinks.serviceHosts(previewSites), open: previewSites.isOpen,
                                             alertRefs: message.senderActor == AlertRefs.fleetActor))
                    .tint(bubbleText)
            } else {
                // 사람 말풍선: http·https 주소면 어떤 호스트든 링크(#1033). 에이전트 글은 agentRow 로 가서 여기 오지 않는다.
                if let parsed = ReplyQuote.parse(message.body) {
                    // 답장 글(2026-11-09): 인용 상자(원문 요약) + 내 글.
                    VStack(alignment: .leading, spacing: 6) {
                        ReplyQuoteBox(parsed: parsed, open: openReplyTarget)
                        personText(parsed.text)
                    }
                } else {
                    personText(message.body)
                }
            }
        }
    }

    /// 사람 말풍선 글. 서식 글(에이전트 보고서를 전달·붙여넣은 글 등 — `AgentMarkdown.hasMarkdown`)은 에이전트 카드와 같은 블록 · 같은 링크
    /// 규칙으로, 평범한 글은 한 덩어리 평문으로. 링크는 둘 다 http·https 주소면 어떤 호스트든(#1033 오너 2026-12-11 — #1162 open 모드의
    /// 링크 규칙보다 넓어 open 이어도 그대로). 미리보기 카드는 `previewTarget`(사이트 목록 안, open 모드면 첫 링크) 그대로.
    @ViewBuilder private func personText(_ text: String) -> some View {
        if AgentMarkdown.hasMarkdown(text) {
            MarkdownBlocksView(blocks: AgentMarkdown.parse(text))
                .tint(bubbleText)
        } else {
            Text(ServiceLinks.anyAttributed(text))
                .tint(bubbleText)
        }
    }
}

/// 말풍선 「밀어서 답장」(오너 2026-11-09, 판정 `SwipeReply`): 왼쪽으로 밀면 행이 손가락을 따라가고 오른쪽 끝에 답장 아이콘이 드러난다.
/// 문턱을 넘으면 진동 한 번, 그 상태로 손을 떼면 `reply`(꾹 누르기 「답장」과 같은 `startReply`). 오른쪽 밀기는 「넓은 뒤로가기」 몫이라 쓰지 않는다.
///
/// 오너 2026-11-09 TestFlight 107: 말풍선 위에서 시작한 세로 스크롤이 안 됐다 — iOS 18+ 에서는 ScrollView 안 행에 붙인 SwiftUI
/// `DragGesture` 가 `simultaneousGesture` 여도 스크롤 팬을 막는다. iOS 18+ 는 UIKit 팬(`SwipeReplyPan`)으로 바꿔 **왼쪽 가로 끌기일 때만
/// 시작**(`gestureRecognizerShouldBegin` → `SwipeReply.shouldBegin`)하게 한다 — 세로 끌기는 팬이 아예 시작하지 않아 스크롤이 받는다.
/// iOS 16·17 은 종전 SwiftUI 경로(그 버전에선 스크롤을 막지 않는다).
/// `reply` 가 nil 이면(보낼 수 없는 방·대상 아님) 제스처를 끈다 — 뷰 구조는 그대로 두어 말풍선 안 상태(사진 로딩 등)가 다시 만들어지지 않게.
///
/// #737(오너 2026-11-10 「소교 보고서에서 밀어서 답장이 안 됨」): 종전엔 코드·표가 든 에이전트 카드 전체에서 밀기를 껐다. 이제 그 블록들이
/// 행 좌표(`SwipeReply.rowSpace`)로 자기 영역을 알리고(`SideScrollZoneMark`), **시작점이 영역 안인 끌기만** 밀기를 시작하지 않는다 —
/// 블록 위 가로 끌기는 블록 스크롤이, 문단·제목·목록 위 왼쪽 끌기는 답장이 받는다. 행 좌표라 타임라인 스크롤 중엔 영역 보고가 없다.
struct SwipeToReply: ViewModifier {
    let reply: (() -> Void)?
    @Environment(\.hande) private var p

    private struct Live: Equatable {
        let start: CGPoint
        let translation: CGSize
    }

    private struct Lock: Equatable {
        let start: CGPoint
        let axis: SwipeReply.Axis
    }

    // iOS 16·17 SwiftUI 경로.
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.3, dampingFraction: 0.8)))
    private var live: Live?
    /// 이번 끌기의 축 — 시작점으로 끌기를 구분한다(취소된 끌기의 값이 다음 끌기에 남지 않게).
    @State private var lock: Lock?
    // iOS 18+ UIKit 경로: 팬이 시작한(=이미 왼쪽 가로로 판정된) 끌기의 이동. 끝나거나 취소되면 nil.
    @State private var panTranslation: CGSize?
    /// #737: 이 행 안 옆으로 미는 블록(코드·표)의 영역 — 블록 번호별. 표·코드 없는 행은 비어 있다.
    @State private var zones: [Int: SwipeReply.Zone] = [:]

    private var zoneList: [SwipeReply.Zone] { Array(zones.values) }

    private var zoneReporter: SideScrollZoneReporter {
        SideScrollZoneReporter { [zones = _zones] id, zone in
            if zones.wrappedValue[id] != zone { zones.wrappedValue[id] = zone }
        }
    }

    private var translation: CGSize? {
        if let panTranslation { return panTranslation }
        guard let live, let lock, lock.start == live.start, lock.axis == .reply else { return nil }
        return live.translation
    }

    private var offset: CGFloat {
        guard let t = translation else { return 0 }
        return CGFloat(SwipeReply.offset(dx: Double(t.width)))
    }

    private var armed: Bool {
        guard let t = translation else { return false }
        return SwipeReply.shouldReply(dx: Double(t.width), dy: Double(t.height))
    }

    @ViewBuilder func body(content: Content) -> some View {
        // 좌표계는 `offset` 안쪽(행 원래 자리)에 단다 — 밀리는 동안에도 블록 영역 값이 바뀌지 않게. 끌기 시작 순간엔 offset 이 0 이라
        // 제스처의 `.local` 과 같은 기준이다.
        let moved = content
            .coordinateSpace(name: SwipeReply.rowSpace)
            .environment(\.sideScrollZoneReporter, zoneReporter)
            .offset(x: offset)
            .background(alignment: .trailing) { icon }
            .onChange(of: armed) { on in
                if on { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            }
        if #available(iOS 18.0, *) {
            moved.gesture(SwipeReplyPan(enabled: reply != nil, zones: zoneList, changed: { panTranslation = $0 }, ended: panEnded))
        } else {
            moved.simultaneousGesture(drag, including: reply == nil ? .subviews : .all)
        }
    }

    private func panEnded(_ t: CGSize, cancelled: Bool) {
        let fire = !cancelled && SwipeReply.shouldReply(dx: Double(t.width), dy: Double(t.height))
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { panTranslation = nil }
        if fire { reply?() }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: SwipeReply.lockDistance)
            .updating($live) { value, state, _ in
                state = Live(start: value.startLocation, translation: value.translation)
            }
            .onChanged { value in
                guard lock?.start != value.startLocation else { return }
                let axis = SwipeReply.axis(dx: Double(value.translation.width), dy: Double(value.translation.height))
                // #737: 코드·표 위에서 시작한 끌기는 그 블록의 가로 스크롤 몫 — 이 끌기 동안 말풍선은 움직이지 않는다.
                let inBlock = SwipeReply.startsInSideScroll(x: Double(value.startLocation.x), y: Double(value.startLocation.y),
                                                            zones: zoneList)
                lock = axis.map { Lock(start: value.startLocation, axis: inBlock ? .ignore : $0) }
            }
            .onEnded { value in
                let fire = lock?.start == value.startLocation && lock?.axis == .reply
                    && SwipeReply.shouldReply(dx: Double(value.translation.width), dy: Double(value.translation.height))
                lock = nil
                if fire { reply?() }
            }
    }

    private var icon: some View {
        let progress = min(1, Double(-offset) / SwipeReply.triggerDistance)
        return Image(systemName: "arrowshape.turn.up.left.fill")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(armed ? p.ember : p.inkDim)
            .frame(width: 30, height: 30)
            .background(Circle().fill(p.inkDim.opacity(0.15)))
            .scaleEffect(armed ? 1.1 : 0.6 + 0.4 * progress)
            .opacity(progress)
            .padding(.trailing, 10)
            .accessibilityHidden(true)
    }
}

/// 밀어서 답장 팬의 판정 기록(재현 화면 `SwipeReplyHarness` 용). DEBUG 에서 재현 화면이 받을 곳을 달았을 때만 쓴다 — 출시 빌드는 빈 함수.
enum SwipeReplyTrace {
    #if DEBUG
    static var sink: ((String) -> Void)?
    #endif
    static func note(_ line: @autoclosure () -> String) {
        #if DEBUG
        sink?(line())
        #endif
    }
}

/// iOS 18+ 밀어서 답장 팬. 시작 순간의 속도가 왼쪽 가로 우세일 때만 시작한다(`SwipeReply.shouldBegin`) — 세로·오른쪽 끌기는
/// 시작하지 않으므로 타임라인 스크롤·넓은 뒤로가기가 그대로 받는다. 시작한 뒤에는 다른 인식기와 함께 돈다(꾹 누르기 메뉴 등) —
/// 타임라인 세로 스크롤만 예외로, 밀리는 동안 잠근다(#745).
/// #737: 시작점이 코드·표 영역(`zones`, 행 좌표) 안이면 시작하지 않는다 — 그 끌기는 블록의 가로 스크롤이 받는다.
@available(iOS 18.0, *)
struct SwipeReplyPan: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let zones: [SwipeReply.Zone]
    let changed: (CGSize) -> Void
    let ended: (CGSize, _ cancelled: Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(converter: converter) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.enabled = enabled
        context.coordinator.zones = zones
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.zones = zones
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let size = context.coordinator.dragged(recognizer)
        if recognizer.state != .changed {
            let t = recognizer.translation(in: nil)
            SwipeReplyTrace.note("pan state=\(recognizer.state.rawValue) t=(\(Int(size.width)),\(Int(size.height))) "
                                 + "uikit=(\(Int(t.x)),\(Int(t.y)))")
        }
        switch recognizer.state {
        case .began, .changed: changed(size)
        case .ended: ended(size, false)
        case .cancelled, .failed: ended(size, true)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var enabled = true
        var zones: [SwipeReply.Zone] = []
        /// 이번 끌기가 출발한 자리(창 좌표) — 시작 판정 때 정한다.
        private var origin = CGPoint.zero
        /// 인식기 위치 → 제스처가 붙은 SwiftUI 뷰의 `.local`(= 행 좌표, 시작 순간 offset 0).
        let converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter

        init(converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter) {
            self.converter = converter
        }

        /// 출발한 자리부터 지금까지 민 거리(#810). 팬의 `translation` 을 그대로 쓰지 않는다 — 시작 판정이 「시작」이라고 답해도 iOS 가 다른
        /// 인식기(시스템 제스처 관문)를 기다리면 팬은 늦게 시작하고, 그때 `translation` 이 0 으로 돌아간다. 그사이 민 거리가 빠져 넉넉히 밀어도
        /// 답장이 열리지 않을 수 있었다. 늦게 시작하지 않은 끌기에서는 두 값이 같다(실측 249번 모두).
        func dragged(_ pan: UIPanGestureRecognizer) -> CGSize {
            let now = pan.location(in: nil)
            return CGSize(width: now.x - origin.x, height: now.y - origin.y)
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard enabled, let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let at = pan.location(in: nil), gone = pan.translation(in: nil)
            origin = CGPoint(x: at.x - gone.x, y: at.y - gone.y)
            let v = pan.velocity(in: pan.view)
            let local = converter.location(in: .local)
            SwipeReplyTrace.note("begin? v=(\(Int(v.x)),\(Int(v.y))) local=(\(Int(local.x)),\(Int(local.y))) "
                                 + "t=(\(Int(pan.translation(in: pan.view).x)),\(Int(pan.translation(in: pan.view).y))) "
                                 + "view=\(pan.view.map { String(describing: type(of: $0)) } ?? "nil") zones=\(zones.count)"
                                 + zones.map { " [\(Int($0.minX)),\(Int($0.minY))-\(Int($0.maxX)),\(Int($0.maxY))]" }.joined())
            guard SwipeReply.shouldBegin(vx: Double(v.x), vy: Double(v.y)) else { return false }
            guard !zones.isEmpty else { return true }
            // 팬은 손가락이 조금 움직인 뒤에 판정한다 — 지금 위치에서 그동안의 이동을 빼 시작점을 구한다.
            let now = local
            let moved = pan.translation(in: pan.view)
            return !SwipeReply.startsInSideScroll(x: Double(now.x - moved.x), y: Double(now.y - moved.y), zones: zones)
        }

        /// #745: 타임라인의 세로 스크롤 팬인가(가로로 넘치는 표·코드 블록의 스크롤은 아니다 — 그 끌기는 영역 판정이 맡는다).
        static func isTimelineScrollPan(_ other: UIGestureRecognizer) -> Bool {
            guard let scroll = other.view as? UIScrollView, other === scroll.panGestureRecognizer else { return false }
            return scroll.contentSize.width <= scroll.bounds.width + 1
        }

        /// 다른 인식기(꾹 누르기 메뉴 등)와는 함께 돈다. 타임라인 세로 스크롤과는 함께 돌지 않는다(#745) — 아래 실패 요구와 짝.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !Self.isTimelineScrollPan(other)
        }

        /// #745: 타임라인 세로 스크롤은 이 팬이 실패한 뒤에 시작한다. 세로 끌기는 시작 판정(`shouldBegin`)에서 곧바로 실패하므로 스크롤은
        /// 종전과 같고, 왼쪽 밀기가 시작되면 그 끌기 동안 타임라인이 같이 움직이지 않는다 — 종전엔 엄지가 위아래로 조금만 흔들려도
        /// 화면이 세로로 밀려 말풍선이 손가락 아래에서 빠져나갔다(위쪽 말풍선일수록 엄지 궤적이 비스듬해 잦았다).
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            Self.isTimelineScrollPan(other)
        }

        #if DEBUG
        /// 재현 화면 판정 기록: 터치가 이 인식기에 왔는지, 그 순간 타임라인 스크롤이 끌리는 중·감속 중이었는지.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            SwipeReplyTrace.note("recv \(SwipeReplyTrace.scrollState(from: touch.view))")
            return true
        }
        #endif
    }
}

#if DEBUG
extension SwipeReplyTrace {
    /// 터치한 뷰에서 위로 올라가 처음 만나는 세로 스크롤뷰의 상태(끌기·감속·스크롤 팬 상태).
    static func scrollState(from view: UIView?) -> String {
        var v = view
        while let cur = v {
            if let sv = cur as? UIScrollView, sv.contentSize.height > sv.bounds.height {
                return "sv(drag=\(sv.isDragging) decel=\(sv.isDecelerating) track=\(sv.isTracking) pan=\(sv.panGestureRecognizer.state.rawValue))"
            }
            v = cur.superview
        }
        return "sv(none)"
    }
}
#endif

/// 디자인 2차 2d: 보내는 중인 첨부의 자리 그림 — 200×150(말풍선 모양은 바깥 BubbleShape 18/6), 어두운 두 색 그라데이션 면(밝은 바탕 — 낮불 · 볕 — 은 흰 면),
/// 아래 덮개에 「사진·파일 보내는 중」 13 + 진행선 3px. 진행률 값이 없으므로 선은 45% 토막이 오가는 부정형(reduce motion·낮불은 고정).
struct OutgoingAttachmentPlaceholder: View {
    @Environment(\.hande) private var p
    static let size = CGSize(width: 200, height: 150)

    var body: some View {
        ZStack(alignment: .bottom) {
            if p.isLight {
                p.surface
            } else {
                LinearGradient(colors: [Color(hande: 0x3A2A22), Color(hande: 0x2A2230)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(Strings.outgoingAttachment).font(.system(size: 13)).foregroundStyle(p.ink)
                IndeterminateBar()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [p.bgTop.opacity(0), p.bgTop.opacity(p.isLight ? 0 : 0.85)], startPoint: .top, endPoint: .bottom))
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Strings.outgoingAttachment)
    }
}

/// 3px 부정형 진행선: 주황 45% 토막이 왼쪽↔오른쪽을 오간다(숫자·% 없음). reduce motion 이거나 낮불(움직임 0)이면 45% 고정.
struct IndeterminateBar: View {
    @Environment(\.hande) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var toEnd = false

    private var still: Bool { reduceMotion || p.isDay }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(p.ink.opacity(0.15))
                Capsule().fill(p.ember)
                    .frame(width: width * 0.45)
                    .offset(x: toEnd && !still ? width * 0.55 : 0)
            }
        }
        .frame(height: 3)
        .onAppear {
            guard !still else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { toEnd = true }
        }
        .accessibilityHidden(true)
    }
}

/// 첨부 말풍선: 본체는 보일 때 한 번 읽는다(#364 지연 로딩). 이미지는 미리보기(긴 변 ≤220pt), 그 밖은 종류·크기. 둘 다 저장·공유(ShareLink → 임시 파일).
/// #497: 준비물(축소 비트맵 + 공유 파일)은 `AttachmentPreviewCache` 에 행마다 한 번 — 꼬리↔LazyVStack 경계를 넘어 뷰가 새로 만들어져도
/// 첫 프레임부터 실제 높이다. body 는 디코드·파일 쓰기를 하지 않는다.
/// #647 ①: 사진 자리는 **최종 크기**로 시작한다 — 설명자 w/h 힌트 또는 이 기기가 전에 잰 크기(`AttachmentSizeMemory`)를
/// `AttachmentThumbnail.displaySize` 에 넣어 빈 자리와 썸네일이 같은 틀(`photoFrame`)을 쓴다. 사진 말풍선 안에는 「저장·공유」 줄이 없다(아래).
/// 크기를 모르는 구 사진만 첫 디코드에서 한 번 바뀌고(4:3 → 실제), 그 크기를 기억해 다음 진입부터는 바뀌지 않는다.
/// 사진의 저장·공유는 말풍선 안 줄이 아니라 바깥 옆 아이콘(`PhotoShareRow`, 오너 요청 2026-11-01) — 말풍선은 공유 파일을 `onShareURL` 로 알린다.
/// 사진이 아닌 파일은 종전처럼 말풍선 안 「저장·공유」 줄.
struct AttachmentBubble: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.displayScale) private var displayScale
    let item: AppModel.TimelineItem
    var onLoaded: () -> Void = {}
    /// 사진 말풍선의 공유 파일(준비되면 URL, 아니면 nil) — 행이 말풍선 옆 공유 아이콘에 쓴다.
    var onShareURL: (URL?) -> Void = { _ in }
    @State private var preview: AttachmentPreview?
    /// 사진 탭 → 전체 화면 보기(오너 요청 build 30). 확대용 원본은 누를 때 디코드한다. nil = 닫힘(닫으면 원본 비트맵도 놓는다).
    /// #844: 커버 내용은 이 값을 **인자로** 받는다(`fullScreenCover(item:)`). 종전에는 `isPresented` + 따로 둔 `viewerImage` 였는데 둘 다
    /// `body` 가 읽지 않는 상태라, 누른 직후 `body` 가 다시 계산되지 않아 커버 클로저가 옛 값(nil)을 봤다 — 내용 없는 검은 커버가 뜨고
    /// 닫을 수단이 없었다(모델이 알려 `body` 가 다시 돌 때에야 사진이 들어왔다: 4초 폴링 때는 수 초, #763 뒤로는 최대 25초).
    @State private var viewer: ViewerPhoto?
    /// PDF 탭 → QuickLook 전체 화면 보기(오너 요청 2026-11-06). nil = 닫힘.
    @State private var quickLookURL: URL?
    /// 본체를 끝내 읽지 못했다(재시도 소진) — 「불러오는 중」에 영원히 머물지 않게.
    @State private var unreadable = false
    /// file-v2 「다시 시도」 — 바뀌면 `.task(id:)` 가 다시 돈다.
    @State private var reload = 0
    /// file-v2 설명자의 평문 크기(받기 전 「불러오는 중」 표시용).
    @State private var v2Size: Int?

    /// 크기를 모르는 사진의 로딩 자리(4:3 가로) — #647 부터는 w/h 힌트·잰 크기가 없을 때만 쓴다.
    static let placeholderSize = AttachmentThumbnail.fallbackSize
    /// 저장소 읽기 재시도(앱·NSE 가 같은 DB 를 쓸 때 잠깐 잠길 수 있다).
    static let readAttempts = 3

    init(item: AppModel.TimelineItem, onLoaded: @escaping () -> Void = {}, onShareURL: @escaping (URL?) -> Void = { _ in }) {
        self.item = item
        self.onLoaded = onLoaded
        self.onShareURL = onShareURL
        _preview = State(initialValue: AttachmentPreviewCache.shared.preview(room: item.record.room, seq: item.record.seq))
    }

    /// 이 행의 공유를 말풍선 바깥 옆 아이콘으로 하는가 = 사진 힌트(image/*). `MessageRow` 가 첫 프레임부터 아이콘 자리를 두는 기준이라
    /// 받은 내용과 무관하게 행마다 고정이다(디코드 실패한 사진도 옆 아이콘으로 공유한다).
    static func sharesBeside(_ record: MessageRecord) -> Bool { AttachmentFormat.isImage(mime: record.body) }

    private var message: MessageRecord { item.record }
    /// 자리 표시 모양만 정한다(v1 = sniff 한 MIME, file-v2 = 보낸 쪽 힌트). 실제 미리보기 여부는 받은 내용으로 정한다.
    private var isImage: Bool { AttachmentFormat.isImage(mime: message.body) }
    private var isV2: Bool { message.kind == .fileV2 }
    /// 표시 크기: 준비물이 있으면 실제 바이트, v2 는 설명자 size, v1 은 저장된 본체 크기(v2 행의 attachmentBytes 는 설명자 길이라 쓰지 않는다).
    private var byteCount: Int { preview?.size ?? (isV2 ? (v2Size ?? 0) : item.attachmentBytes) }
    /// #647: 이 행의 크기 출처(설명자 w/h · 기억 키). file-v2 설명자는 프로세스 동안 행마다 한 번만 읽는다.
    private var sizeRow: AttachmentSizeMemory.Row {
        AttachmentSizeMemory.shared.row(room: message.room, seq: message.seq, isFileV2: isV2) {
            model.fileV2Descriptor(room: message.room, seq: message.seq)
        }
    }
    /// 사진 틀 크기(pt): 디코드 전엔 아는 크기(힌트·기억), 디코드 뒤엔 힌트와 실측 중 `ImagePixelSize.resolve` 가 고른 것 — 비가 맞으면 같은 값.
    private var photoSize: CGSize {
        let known = AttachmentSizeMemory.shared.knownSize(sizeRow)
        return AttachmentThumbnail.displaySize(ImagePixelSize.resolve(hint: known, measured: preview?.pixelSize))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let thumbnail = preview?.thumbnail {
                // 썸네일은 고유 크기가 아니라 빈 자리와 같은 틀에 채운다(#647) — 비가 같아 잘리는 곳은 반올림 1px 뿐.
                photoFrame {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                }
                .contentShape(RoundedRectangle(cornerRadius: AttachmentThumbnail.cornerRadius))
                .onTapGesture { openViewer() }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Strings.attachmentImage)
                .accessibilityAddTraits(.isButton)
            } else if preview == nil && !unreadable && isImage {
                photoFrame {
                    Text(Strings.attachmentLoading(byteCount)).font(.footnote)
                }
            } else if preview == nil && !unreadable && isPDFHint {
                // PDF 카드 자리를 최종 크기로 먼저 잡는다(#647) — 받기·첫 장 그리기가 끝나도 행 높이가 그대로다.
                PDFAttachmentCard(firstPage: nil, byteCount: byteCount, loading: true)
            } else if preview == nil && !unreadable {
                Text(Strings.attachmentLoading(byteCount)).font(.footnote).modifier(AttachmentTextInset())
            } else if unreadable && isV2 {
                // 받기·검증·복호화 실패(403·404·410·변조·네트워크) — 타임라인은 그대로, 눌러서 다시 받는다(FILE-V2.md §4-3).
                Button { unreadable = false; reload += 1 } label: { Text(Strings.fileV2Failed(byteCount)).font(.footnote) }
                    .buttonStyle(.plain)
                    .modifier(AttachmentTextInset())
            } else if let url = pdfURL {
                // PDF(받은 바이트를 sniff 한 결과 — 보낸 쪽 힌트 아님): 첫 장 미리보기 카드, 누르면 QuickLook(#696). 저장·공유 줄은 아래 그대로.
                Button { openPDF(url) } label: { PDFAttachmentCard(firstPage: preview?.pdfFirstPage, byteCount: byteCount, loading: false, name: preview?.name) }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Strings.attachmentPDFOpen)
                    .accessibilityAddTraits(.isButton)
            } else {
                Text(Strings.attachmentFile(byteCount, preview?.mime ?? message.body, name: preview?.name)).font(.footnote)
                    .lineLimit(3).truncationMode(.middle).modifier(AttachmentTextInset())
            }
            // 사진은 말풍선 바깥 옆 아이콘(`PhotoShareRow`)으로 공유한다 — 말풍선 안 줄이 없어 로딩 뒤 높이가 바뀔 일이 없다(#647).
            if !Self.sharesBeside(message), let url = preview?.shareURL {
                ShareLink(item: url) { Label(Strings.attachmentSave, systemImage: "square.and.arrow.up") }.font(.caption)
                    .modifier(AttachmentTextInset(bottomOnly: true))
            }
        }
        .onAppear { onShareURL(preview?.shareURL) }
        .quickLookPreview($quickLookURL)
        .onChange(of: quickLookURL) { url in
            // 사진 보기와 같은 #497 규칙: 떠 있는 동안 밑의 방 화면이 "나갔다"로 보지 않게, 닫힌 뒤(다음 런루프)에 내린다.
            guard url == nil else { return }
            DispatchQueue.main.async { PhotoViewerPresence.active = false }
        }
        .fullScreenCover(item: $viewer, onDismiss: {
            // 밑의 방 화면이 다시 나타나는 콜백(onAppear)이 지난 뒤에 내린다.
            DispatchQueue.main.async { PhotoViewerPresence.active = false }
        }) { photo in
            // 실제로 떴을 때만 세운다(못 뜨면 onDismiss 도 없어 영영 남는다).
            ImageViewer(photo: photo, pager: PhotoPager(model: model, room: message.room, scale: displayScale))
                .onAppear { PhotoViewerPresence.active = true }
        }
        .task(id: "\(message.seq)#\(reload)") {
            guard preview == nil else { return }
            if isV2 { await loadFileV2(); return }
            for attempt in 0..<Self.readAttempts {
                if let data = model.attachment(room: message.room, seq: message.seq) {
                    preview = await AttachmentPreviewCache.shared.prepare(record: message, bytes: data, scale: displayScale)
                    onShareURL(preview?.shareURL)
                    rememberSize()
                    onLoaded()
                    return
                }
                if attempt + 1 < Self.readAttempts { try? await Task.sleep(nanoseconds: 700_000_000) }
                if Task.isCancelled { return }
            }
            unreadable = true
        }
    }

    /// file-v2(#499): 설명자 → blob 받기·검증·복호화 → **내용으로 MIME 을 정한** 표시용 행으로 준비물을 만든다.
    /// 표시용 행에는 설명자(키)를 싣지 않는다(attachment: nil, 바이트는 따로 넘긴다). 파일 바이트는 이력에 저장하지 않는다(§4-2).
    private func loadFileV2() async {
        guard let descriptor = model.fileV2Descriptor(room: message.room, seq: message.seq) else { unreadable = true; return }
        v2Size = descriptor.size
        do {
            let bytes = try await model.fileV2Bytes(room: message.room, seq: message.seq)
            if Task.isCancelled { return }
            let shown = Self.shownRecord(message, bytes: bytes)
            // #851: 보낸 쪽 이름 힌트는 공유 파일 이름·말풍선 표시에만 — 종류(미리보기·QuickLook)는 위에서 sniff 한 내용으로 정한다.
            preview = await AttachmentPreviewCache.shared.prepare(record: shown, bytes: bytes, scale: displayScale, nameHint: descriptor.name)
            onShareURL(preview?.shareURL)
            rememberSize()
            onLoaded()
        } catch {
            if !Task.isCancelled { unreadable = true }   // 화면 밖으로 나가 취소된 것은 실패가 아니다
        }
    }

    /// file-v2 행을 받은 바이트로 표시용 행으로 바꾼다 — 종류는 내용을 sniff 한 MIME, 설명자(키)는 싣지 않는다. 사진 넘기기(#960)도 쓴다.
    static func shownRecord(_ message: MessageRecord, bytes: Data) -> MessageRecord {
        MessageRecord(room: message.room, seq: message.seq, senderDevice: message.senderDevice, clientId: message.clientId,
                      kind: .attachment, body: AttachmentFormat.sniffMime(bytes), attachment: nil,
                      receivedAt: message.receivedAt, decryptedBy: message.decryptedBy)
    }

    private func photoFrame<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        AttachmentPhotoFrame(size: photoSize, content: content())
    }

    /// #647: 디코드해 잰 크기를 기억한다 — w/h 힌트 없는 구 사진이 다음 진입부터 처음부터 같은 크기로 잡히게.
    private func rememberSize() {
        guard let pixels = preview?.pixelSize else { return }
        AttachmentSizeMemory.shared.remember(pixels, for: sizeRow)
    }

    /// 로딩 자리 모양만 정한다(v1 = sniff 한 MIME, file-v2 = 보낸 쪽 힌트) — 실제 카드·QuickLook 은 받은 내용(`pdfURL`)으로 정한다.
    private var isPDFHint: Bool { AttachmentFormat.isPDF(mime: message.body) }

    /// 준비물이 내용으로 PDF 라고 판별했고 공유 파일(`attachment-<seq>.pdf`)이 있으면 그 URL.
    private var pdfURL: URL? {
        guard let preview, AttachmentFormat.isPDF(mime: preview.mime) else { return nil }
        return preview.shareURL
    }

    /// PDF 를 QuickLook 으로 연다. 임시 파일이 지워졌으면(시스템 정리) 아무것도 하지 않는다 — 사진 보기(`openViewer`)와 같은 전제.
    private func openPDF(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        PhotoViewerPresence.active = true
        quickLookURL = url
    }

    /// 전체 화면은 확대(최대 4배)가 있어 원본을 디코드한다 — 누를 때 한 번. file-v2 는 준비물의 공유 파일(복호화한 원본)에서 읽는다.
    private func openViewer() {
        let original = isV2 ? preview?.shareURL.flatMap { try? Data(contentsOf: $0) } : model.attachment(room: message.room, seq: message.seq)
        guard let data = original, let image = UIImage(data: data) else { return }
        viewer = ViewerPhoto(image: image, seq: message.seq, shareURL: preview?.shareURL)
    }
}

/// 전체 화면으로 띄울 사진 한 장(#844) — `fullScreenCover(item:)` 의 항목. 누를 때마다 새 id 라 같은 사진을 다시 눌러도 새로 뜬다.
/// `seq`·`shareURL`(#960): 좌우로 넘길 때 지금 자리와, 공유 버튼이 지금 보이는 사진의 파일을 가리키게.
struct ViewerPhoto: Identifiable {
    let id = UUID()
    let image: UIImage
    var seq: Int64 = 0
    var shareURL: URL? = nil
}

/// 사진 보기 좌우 넘기기(오너 2026-12-05, #960): 같은 방의 사진 첨부 목록과, 그중 하나를 전체 화면용으로 여는 일.
/// 목록 = 지금 타임라인 창(`messages(room:)`)의 받은 첨부 중 사진 — 캐시에 준비물이 있으면 그 판정(썸네일 유무, 내용 기준),
/// 없으면 MIME 힌트(v1 = 받을 때 sniff, file-v2 = 보낸 쪽 힌트). 그래서 PDF·파일은 넘기려고 받지 않는다.
/// 연 사진은 말풍선과 같은 준비물 캐시에 넣는다(공유 파일 · 나중에 그 말풍선이 보일 때 다시 준비하지 않게).
@MainActor
struct PhotoPager {
    let model: AppModel
    let room: RoomID
    let scale: CGFloat
    /// 한 번 밀 때 열어 볼 후보 수 상한 — 열 수 없는 사진이 이어져도 받기를 끝없이 하지 않는다.
    static let maxAttempts = 5

    /// seq → 행. 보내는 중인 글(seq 음수)은 뺀다.
    func photos() -> [Int64: MessageRecord] {
        var found: [Int64: MessageRecord] = [:]
        for record in model.messages(room: room).map(\.record) where record.seq > 0 && record.kind.isFile {
            let isPhoto = AttachmentPreviewCache.shared.preview(room: room, seq: record.seq).map { $0.thumbnail != nil }
                ?? AttachmentFormat.isImage(mime: record.body)
            if isPhoto { found[record.seq] = record }
        }
        return found
    }

    /// `from` 에서 다음(왼쪽으로 밀기)·이전(오른쪽으로 밀기) 쪽에 넘길 사진 후보가 있는지 — 없는 쪽은 끝(고무줄로 끌리고 튕겨 돌아간다).
    func neighbors(from: Int64) -> (next: Bool, previous: Bool) {
        let seqs = Array(photos().keys)
        return (!PhotoSwipePage.candidates(seqs, from: from, step: 1).isEmpty,
                !PhotoSwipePage.candidates(seqs, from: from, step: -1).isEmpty)
    }

    /// 사진 하나를 전체 화면용으로 연다 — 말풍선의 `openViewer`·`loadFileV2` 와 같은 원본. 사진으로 열 수 없으면 nil.
    func open(_ record: MessageRecord) async -> ViewerPhoto? {
        let cached = AttachmentPreviewCache.shared.preview(room: room, seq: record.seq)
        let bytes: Data
        var shown = record
        var nameHint: String?
        if record.kind == .fileV2 {
            if let url = cached?.shareURL, let data = try? Data(contentsOf: url) {
                bytes = data
            } else {
                guard let data = try? await model.fileV2Bytes(room: room, seq: record.seq) else { return nil }
                bytes = data
            }
            shown = AttachmentBubble.shownRecord(record, bytes: bytes)
            nameHint = model.fileV2Descriptor(room: room, seq: record.seq)?.name
        } else {
            guard let data = model.attachment(room: room, seq: record.seq) else { return nil }
            bytes = data
        }
        guard let image = UIImage(data: bytes) else { return nil }
        let prepared = await AttachmentPreviewCache.shared.prepare(record: shown, bytes: bytes, scale: scale, nameHint: nameHint)
        return ViewerPhoto(image: image, seq: record.seq, shareURL: prepared.shareURL)
    }
}

/// PDF 카드(오너 요청 2026-11-06): 고정 크기(`PDFFirstPage.cardWidth` × 미리보기 칸 + 아래 줄) — 첫 장 미리보기(없으면 문서 아이콘)와
/// 「PDF · 크기 · 눌러서 보기」. 빈 자리·로딩·완료가 같은 틀이라 행 높이가 바뀌지 않는다(#647).
struct PDFAttachmentCard: View {
    let firstPage: UIImage?
    let byteCount: Int
    let loading: Bool
    /// #1140: 보낸 쪽 파일 이름(file-v2 설명자 `name`, 받은 뒤에만). 한 줄 · 가운데 줄임이라 카드 높이는 그대로다(#647).
    var name: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.primary.opacity(0.06)
                if let firstPage {
                    Image(uiImage: firstPage)
                        .resizable()
                        .scaledToFit()
                        .shadow(color: .black.opacity(0.15), radius: 1.5, y: 0.5)
                        .padding(8)
                } else {
                    Image(systemName: "doc.richtext")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: PDFFirstPage.cardWidth, height: PDFFirstPage.pageHeight)
            HStack(spacing: 6) {
                Image(systemName: "doc.fill").foregroundStyle(.red)
                Text(Strings.attachmentPDFSize(byteCount, name: name)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                // 오너 2026-12-20: 「눌러서 보기」를 빼 파일 이름 자리를 넓힌다(카드 전체가 버튼 — 접근성 라벨이 「열기」를 말한다).
                if loading { Text(Strings.attachmentPDFLoading).foregroundStyle(.secondary) }
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: PDFFirstPage.cardWidth)
        }
        .clipShape(RoundedRectangle(cornerRadius: AttachmentThumbnail.cornerRadius))
        .contentShape(RoundedRectangle(cornerRadius: AttachmentThumbnail.cornerRadius))
    }
}

/// #647: 사진 틀 — 빈 자리·썸네일 공통. 비 = `size`, 최대 폭 = `size.width`(남은 폭이 더 좁으면 같은 비로 줄어든다 —
/// 종전 4:3 자리와 같은 규칙). 내용(`content`)은 겹쳐 그릴 뿐 크기에 관여하지 않는다 — 그래서 로딩 전후 높이가 같다.
struct AttachmentPhotoFrame<Content: View>: View {
    let size: CGSize
    let content: Content

    var body: some View {
        RoundedRectangle(cornerRadius: AttachmentThumbnail.cornerRadius)
            .fill(Color.primary.opacity(0.06))
            .aspectRatio(size.width / size.height, contentMode: .fit)
            .frame(maxWidth: size.width)
            .overlay(content)
            .clipShape(RoundedRectangle(cornerRadius: AttachmentThumbnail.cornerRadius))
    }
}

/// #647(오너 요청 2026-11-01): 사진 말풍선 + 바깥 옆 공유 아이콘. 받은 사진 = 말풍선 오른쪽 바깥, 내 사진 = 왼쪽 바깥, 아래 맞춤
/// (텔레그램의 옆 공유 단추처럼). 아이콘 자리(44×44 누름 영역, 아이콘은 말풍선 쪽으로 붙여 간격 ≈ `spacing`)는 공유 파일이 준비되기 전에도
/// 같은 크기로 둔다(흐린 비활성 단추) — 준비돼도 행 높이·말풍선 위치가 바뀌지 않는다. 사진 말풍선(최소 48 + 테두리)이 아이콘보다 높아 행 높이는 말풍선이 정한다.
struct PhotoShareRow<Bubble: View>: View {
    enum Part: Hashable { case bubble, share }

    let mine: Bool
    let shareURL: URL?
    let bubble: () -> Bubble
    @Environment(\.hande) private var p

    // private 환경 값이 있어 멤버별 생성자가 파일 밖(테스트)에서 안 보이므로 직접 둔다.
    init(mine: Bool, shareURL: URL?, @ViewBuilder bubble: @escaping () -> Bubble) {
        self.mine = mine
        self.shareURL = shareURL
        self.bubble = bubble
    }

    static var slot: CGFloat { 44 }
    static var iconSize: CGFloat { 18 }
    static var spacing: CGFloat { 6 }

    /// 왼쪽 → 오른쪽 배치. 내 사진(오른쪽 말풍선)은 아이콘이 왼쪽 바깥, 받은 사진은 오른쪽 바깥.
    static func order(mine: Bool) -> [Part] { mine ? [.share, .bubble] : [.bubble, .share] }

    var body: some View {
        HStack(alignment: .bottom, spacing: Self.spacing) {
            ForEach(Self.order(mine: mine), id: \.self) { part in
                switch part {
                case .bubble: bubble()
                case .share: shareButton
                }
            }
        }
    }

    /// 아이콘(작게) + 44×44 누름 영역 — 단추의 라벨 자체가 44pt 라야 누름 영역이 넓어진다. 아이콘은 말풍선 쪽 끝에 붙인다.
    private func shareIcon(_ color: Color) -> some View {
        Image(systemName: "square.and.arrow.up")
            .font(.system(size: Self.iconSize, weight: .regular))
            .foregroundStyle(color)
            .frame(width: Self.slot, height: Self.slot, alignment: mine ? .trailing : .leading)
            .contentShape(Rectangle())
    }

    @ViewBuilder private var shareButton: some View {
        Group {
            if let shareURL {
                ShareLink(item: shareURL) { shareIcon(p.inkDim) }
            } else {
                // 준비 전: 같은 크기의 비활성 단추(흐림) — 자리를 미리 차지한다.
                Button {} label: { shareIcon(p.inkDim.opacity(0.35)) }.disabled(true)
            }
        }
        .buttonStyle(.plain)
        .frame(width: Self.slot, height: Self.slot)
        .accessibilityLabel(Strings.attachmentSave)
    }
}

/// 첨부 말풍선 안의 글 줄 여백 — 말풍선 테두리는 3pt 뿐이라(사진용) 글은 여기서 숨 쉴 자리를 준다.
/// 「저장·공유」는 늘 앞 줄(사진·파일 줄) 뒤에 오고 위쪽 간격은 VStack 에 있으므로 좌우·아래만(`bottomOnly`).
struct AttachmentTextInset: ViewModifier {
    var bottomOnly = false
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .padding(.top, bottomOnly ? 0 : 6)
            .padding(.bottom, 6)
    }
}

/// #497: 전체 화면 사진 보기가 떠 있다. iOS 는 fullScreenCover 를 띄우고 닫을 때 밑의 방 화면에 onDisappear/onAppear 를 부를 수 있다 —
/// 그때 타임라인 창을 되돌리고(`resetTimelineWindow`) 최하단으로 가면 옛 사진을 보고 닫는 순간 보던 자리를 잃는다.
@MainActor
enum PhotoViewerPresence {
    static var active = false
}

/// 전체 화면 사진 보기: 검은 바탕 · UIKit 줌(핀치 위치 기준 1~4배, 두 번 탭은 탭 위치로 2.5배/원래, `ZoomableImageView`) · 저장·공유.
/// 닫기는 사진을 한 번 탭하거나 줌 1 에서 위·아래로 밀기(X 버튼 없음). VoiceOver 는 「닫기」 접근성 동작.
/// #960: 줌 1 에서 왼쪽으로 밀면 다음(더 최신) 사진, 오른쪽으로 밀면 이전 사진(`PhotoPager`). VoiceOver 는 「다음 사진」·「이전 사진」 동작.
/// 모션(오너 2026-12-05 2차): 끄는 동안 사진이 손가락을 따라 옆으로 움직이고, 넘기면 지금 사진이 옆으로 빠지며 다음 사진이 반대쪽에서 밀려 들어온다.
/// 끝(그쪽에 사진 없음)에서는 고무줄처럼 덜 따라오다(`PhotoSwipePage.edgeOffset`) 손을 떼면 튕겨 제자리로 — 「여기가 끝」.
struct ImageViewer: View {
    let pager: PhotoPager?
    @State private var photo: ViewerPhoto
    /// 넘기는 중(이웃 사진을 받는 중) — 그동안 더 민 것은 무시한다. 사진은 손을 뗀 자리에 머물다가 새 사진이 오면 함께 밀려 간다.
    @State private var paging = false
    /// 받는 데 오래 걸린다(0.3초 넘게) — 가운데 도는 표시.
    @State private var slowPaging = false
    /// 사진(과 넘겨 들어오는 사진)을 옆으로 옮긴 거리(pt).
    @State private var dragOffset: CGFloat = 0
    /// 넘기는 방향(+1 다음 · -1 이전) — 바뀌는 사진이 어느 쪽으로 나가고 어느 쪽에서 들어올지. 끄는 동안 미리 정해 둔다
    /// (SwiftUI 는 사라지는 뷰에 마지막으로 그린 때의 전환을 쓰므로 사진을 바꾸기 전에 그려져 있어야 한다).
    @State private var direction = 1
    /// 이번 끌기에서 다음·이전 쪽에 넘길 사진이 있는지 — 끌기마다 처음 한 번만 본다(`PhotoPager.neighbors`).
    @State private var neighbors: (next: Bool, previous: Bool)?
    @Environment(\.dismiss) private var dismiss
    /// 「동작 줄이기」를 켰으면 옆으로 밀려 가는 대신 겹쳐 바꾼다.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 넘길 때 두 사진이 함께 밀려 가는 움직임.
    static let slide = Animation.spring(response: 0.32, dampingFraction: 0.9)
    /// 넘기지 않고 놓았을 때 제자리로.
    static let settle = Animation.spring(response: 0.3, dampingFraction: 0.8)
    /// 끝에서 놓았을 때 — 살짝 지나쳤다 돌아오는 튕김.
    static let edgeBounce = Animation.spring(response: 0.42, dampingFraction: 0.55)

    init(photo: ViewerPhoto, pager: PhotoPager? = nil) {
        self.pager = pager
        _photo = State(initialValue: photo)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            ZStack {
                // 사진마다 새 뷰(`.id`) — 바뀔 때 지금 것은 `direction` 쪽으로 빠지고 새 것은 반대쪽에서 들어온다. 둘 다 `dragOffset` 에서 출발해
                // 0 으로 함께 움직이므로, 손을 뗀 자리에서 끊김 없이 이어서 밀려 간다.
                ZoomableImageView(image: photo.image, onSingleTap: { dismiss() }, onSwipeDismiss: { dismiss() },
                                  onSwipePage: pager == nil ? nil : { swiped($0) })
                    .id(photo.id)
                    .transition(reduceMotion ? .opacity
                                : .asymmetric(insertion: .move(edge: direction > 0 ? .trailing : .leading),
                                              removal: .move(edge: direction > 0 ? .leading : .trailing)))
            }
            .offset(x: dragOffset)
            .ignoresSafeArea()
            if slowPaging {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
            }
            if let shareURL = photo.shareURL {
                ShareLink(item: shareURL) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel(Strings.attachmentSave)
                    .accessibilityIdentifier("photo-viewer-share")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(14)
            }
        }
        .accessibilityHint(Strings.attachmentViewerHint)
        .accessibilityAction(named: Text(Strings.attachmentViewerClose)) { dismiss() }
        .accessibilityAction(named: Text(Strings.attachmentViewerNext)) { _ = page(1) }
        .accessibilityAction(named: Text(Strings.attachmentViewerPrevious)) { _ = page(-1) }
        .preferredColorScheme(.dark)
    }

    /// 좌우 밀기: 끄는 동안 사진을 옆으로 옮기고(끝 쪽은 고무줄), 놓으면 넘기거나 제자리로 돌린다.
    private func swiped(_ event: ZoomableImageView.PageSwipe) {
        switch event {
        case let .moved(dx, width):
            guard !paging else { return }   // 앞 사진을 받는 중 — 손을 뗀 자리에 그대로 둔다
            let sides = neighbors ?? pager?.neighbors(from: photo.seq) ?? (next: false, previous: false)
            neighbors = sides
            if dx != 0 { direction = dx < 0 ? 1 : -1 }
            let open = dx < 0 ? sides.next : sides.previous
            dragOffset = open ? dx : CGFloat(PhotoSwipePage.edgeOffset(dx: Double(dx), width: Double(width)))
        case let .released(step):
            let sides = neighbors ?? pager?.neighbors(from: photo.seq) ?? (next: false, previous: false)
            neighbors = nil
            guard !paging else { return }
            let open = step > 0 ? sides.next : step < 0 ? sides.previous : false
            if open, page(step) { return }
            // 넘기지 않음: 짧게 밀었으면 조용히, 끝에서 밀었으면 튕기며 제자리로.
            withAnimation(step != 0 ? Self.edgeBounce : Self.settle) { dragOffset = 0 }
        }
    }

    /// `step` 방향의 가까운 사진부터 열어 보고, 사진으로 열리는 첫 것으로 바꾼다(`PhotoSwipePage.candidates`) — 두 사진이 함께 옆으로 밀려 간다.
    /// 열리는 것이 없으면 끝처럼 튕겨 제자리로. 받기를 시작했으면 true(이미 넘기는 중이면 false).
    @discardableResult
    private func page(_ step: Int) -> Bool {
        guard let pager, !paging else { return false }
        paging = true
        direction = step
        let from = photo.seq
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            if paging && photo.seq == from { slowPaging = true }
        }
        Task { @MainActor in
            defer { paging = false; slowPaging = false }
            let records = pager.photos()
            for seq in PhotoSwipePage.candidates(Array(records.keys), from: from, step: step).prefix(PhotoPager.maxAttempts) {
                guard let record = records[seq] else { continue }
                if let next = await pager.open(record) {
                    withAnimation(Self.slide) {
                        photo = next
                        dragOffset = 0
                    }
                    return
                }
            }
            withAnimation(Self.edgeBounce) { dragOffset = 0 }
        }
        return true
    }
}

/// #405 P2: 말풍선 — 말한 쪽 아래 모서리만 덜 둥글다(꼬리 자리).
struct BubbleShape: Shape {
    let mine: Bool
    /// iOS 16 대상이라 `UnevenRoundedRectangle`(17+) 대신 직접 그린다.
    func path(in rect: CGRect) -> Path {
        let big = min(18, rect.height / 2, rect.width / 2), small = min(6, big)
        let tl = big, tr = big, bl = mine ? big : small, br = mine ? small : big
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
        p.addArc(center: CGPoint(x: rect.maxX - tr, y: rect.minY + tr), radius: tr, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
        p.addArc(center: CGPoint(x: rect.maxX - br, y: rect.maxY - br), radius: br, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.minX + bl, y: rect.maxY - bl), radius: bl, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
        p.addArc(center: CGPoint(x: rect.minX + tl, y: rect.minY + tl), radius: tl, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}

/// #405 시간 표시: 날짜가 바뀌는 자리의 구분선(오늘 · 어제 · 10월 18일 토요일).
struct DayDivider: View {
    let text: String
    @Environment(\.hande) private var p
    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(p.stroke).frame(height: p.lineWidth)
            Text(text).font(.caption2.weight(.semibold)).foregroundStyle(p.inkDim).fixedSize()
            Rectangle().fill(p.stroke).frame(height: p.lineWidth)
        }
        .padding(.vertical, 6)
        .accessibilityAddTraits(.isHeader)
    }
}

/// GeometryReader 가 잰 값을 바로 보고한다(처음 한 번 + 바뀔 때마다). PreferenceKey 축약(`value = nextValue()`)은 build 51 실기기에서
/// 칸 높이를 한 번도 올리지 못했다(모든 scroll 줄 `viewport=0`) — 상태 보고를 축약 순서에 기대지 않는다.
struct Measured: View {
    let value: Double
    let report: (Double) -> Void
    var body: some View {
        Color.clear
            .onAppear { report(value) }
            .onChange(of: value) { report($0) }
    }
}

/// #497 A4: 타임라인 스크롤의 기준점을 **바닥**으로. iOS 18+ 는 역할별로(처음 자리 = 바닥, 내용·칸 크기 변화 = 바닥 거리 유지),
/// iOS 17 은 한 값으로(세 역할 모두 바닥), iOS 16 은 API 가 없어 종전(위 기준 + 보정)대로. 어느 쪽이 적용됐는지는 `mode` 로 진단 기록에 남긴다.
/// 알려진 트레이드오프: 위로 읽는 중 새 글이 오면 그 글 높이만큼 보이는 행이 위로 밀린다(바닥 거리 유지) — 「새 메시지 ↓」 버튼은 그대로.
struct BottomAnchoredTimeline: ViewModifier {
    static var mode: String {
        if #available(iOS 18, *) { return "ios18-roles" }
        if #available(iOS 17, *) { return "ios17-single" }
        return "ios16-top"
    }

    /// 바닥 앵커가 살아 있다(iOS 17+). 이때 "최하단을 다시 맞추는" 즉시 보정(내용 증가·표지 실측·첨부 로딩·칸 축소·빈 화면 복구)은 앵커가
    /// 이미 하는 일이라 **중복**이고, 앵커의 조정과 같은 프레임에 겹쳐 꿈틀거림이 된다(오너 build 54: "점프는 없는데 계속 꿈틀") — 끈다.
    /// 남기는 명령은 사용자 의도가 있는 것뿐: 내 글 전송·「새 메시지 ↓」·작성창 포커스·방 진입.
    static var isAnchored: Bool {
        if #available(iOS 17, *) { return true }
        return false
    }

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
        } else if #available(iOS 17, *) {
            content.defaultScrollAnchor(.bottom)
        } else {
            content
        }
    }
}

/// #472: 맨 위 표지의 아래 끝 y(스크롤 뷰 "timeline" 좌표) — 위로 밀려 있으면 음수, `ScrollFollow.olderPrefetch` 안으로 오면 과거 글을 읽는다.

// 밀어서 답장 재현 화면(DEBUG 전용, 실행 인자 `-swipeReplyHarness`). 오너 2026-11-10 「최신 말풍선은 되는데 두 번째부터 잘 안 됨」을
// 시뮬레이터 UI 테스트(FamilyChatUITests)로 재현·검증한다. 실제 `MessageRow`·`SwipeToReply` 와 방 타임라인의 제스처 구성
// (ScrollView 위 동시 DragGesture 두 개 · 바닥 앵커)을 그대로 쓰고, 어느 행이 답장됐는지와 팬 판정 기록(`SwipeReplyTrace`)을 화면에 낸다.
#if DEBUG
struct SwipeReplyHarness: View {
    /// 행 수(`-swipeReplyRows N`, 기본 8 — 한 화면에 다 들어가는 수).
    let rows: Int
    @State private var replied = "none"
    /// 판정 기록은 참조 상자에 모은다 — 끌기 도중 상태를 바꿔 화면을 다시 그리면 재현 조건이 달라진다. 「dump」를 눌러야 보인다.
    /// 첫 줄 `input:` 은 앱에 실제로 도착한 손가락(`HarnessTouchRecorder`, #810).
    @State private var box = TraceBox()
    @State private var shown = ""
    @State private var followLatest = true

    init() {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-swipeReplyRows"), i + 1 < args.count, let n = Int(args[i + 1]) {
            rows = max(1, n)
        } else {
            rows = 8
        }
    }

    /// `-swipeReplyAgent`: 모든 행을 표·목록이 든 에이전트 카드로(오너가 주로 답하는 보고서 모양).
    private var agentMode: Bool { ProcessInfo.processInfo.arguments.contains("-swipeReplyAgent") }
    /// `-swipeReplyLinks`(#927): 카드마다 링크 문단을 하나 더 — 접근성 순회의 링크 회전자 비용까지 재현(`A11yTraversalUITests`).
    private var linksMode: Bool { ProcessInfo.processInfo.arguments.contains("-swipeReplyLinks") }
    /// `-swipeReplyA11y recent|onscreen`(#927): 방 화면의 접근성 창을 재현 화면에도 건다 — `recent` = E2(최근 30행만), `onscreen` = E3
    /// (화면에 걸친 행만, 방 화면이 쓰는 `onScreenAccessibility`). 없으면 종전처럼 모든 행이 트리에 있다(기존 SwipeReply 테스트 조건 유지).
    private var a11yMode: String {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-swipeReplyA11y"), i + 1 < args.count else { return "" }
        return args[i + 1]
    }

    @ViewBuilder
    private func a11yWindow<Row: View>(_ row: Row, id: Int64, recentHidden: Set<Int64>, unreportedHidden: Set<Int64>) -> some View {
        switch a11yMode {
        case "recent": row.accessibilityHidden(recentHidden.contains(id))
        case "onscreen": row.onScreenAccessibility(id: id, recentHidden: recentHidden, unreportedHidden: unreportedHidden)
        default: row
        }
    }
    private static let roster = AgentRoster(actors: ["sogyo"])

    private static func agentBody(_ n: Int, links: Bool = false) -> String {
        // 링크를 끄면 글이 종전과 바이트까지 같다(기존 SwipeReply 테스트의 재현 조건 유지).
        let linkLine = links ? "\n\n참고 [문서 \(n)](https://example.com/doc/\(n)) · https://example.org/r/\(n) 를 보세요." : ""
        return """
        ## 보고 \(n)

        첫 문단 \(n)입니다. 밀어서 답장 재현용 글.\(linkLine)

        | 항목 | 값 | 비고 |
        |---|---|---|
        | 표칸 \(n) | 1 | 표가 가로로 넘치도록 아주 길게 쓴 설명 텍스트가 이 칸에 들어갑니다 |
        | b | 2 | x |

        - 목록 하나 \(n)
        - 목록 둘

        마지막 문단 \(n)입니다.
        """
    }

    private var items: [AppModel.TimelineItem] {
        (1...rows).map { n in
            let mine = !agentMode && n % 3 == 0
            let record = MessageRecord(room: "harness", seq: Int64(n),
                                       senderDevice: agentMode ? "sogyo-bot" : (mine ? "me-phone" : "mom-phone"),
                                       clientId: "c\(n)", kind: .text,
                                       body: agentMode ? Self.agentBody(n, links: linksMode) : "메시지 \(n) — 밀어서 답장 재현용 문장입니다",
                                       attachment: nil, receivedAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(n) * 60),
                                       decryptedBy: .app)
            return AppModel.TimelineItem(record: record, attachmentBytes: 0)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("replied:\(replied)")
                .accessibilityIdentifier("harness-replied")
            Text(shown)
                .font(.caption2)
                .lineLimit(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("harness-trace")
            HStack {
                Button("clear") { replied = "none"; box.lines = []; shown = ""; HarnessTouchRecorder.shared.clear() }
                    .accessibilityIdentifier("harness-clear")
                Button("dump") {
                    shown = (["input:\(HarnessTouchRecorder.shared.summary)"] + box.lines.suffix(12)).joined(separator: "\n")
                }
                    .accessibilityIdentifier("harness-dump")
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        let rowIds = (1...rows).map { Int64($0) }
                        let recentHidden = TimelineTail.accessibilityHidden(ids: rowIds)
                        let unreportedHidden = TimelineTail.accessibilityHidden(ids: rowIds, keep: TimelineTail.unreportedAccessibleRows)
                        ForEach(items) { item in
                            a11yWindow(
                                MessageRow(item: item, mine: item.record.senderDevice == "me-phone",
                                           // 실제 방처럼 묶음의 마지막 행만 시각(에이전트 모드) — 최신 행과 그 위 행의 모양 차이를 그대로 둔다.
                                           time: !agentMode || item.id == Int64(rows) ? item.record.receivedAt : nil,
                                           roster: Self.roster,
                                           reply: { replied = String(item.id) })
                                    .id(item.id),
                                id: item.id, recentHidden: recentHidden, unreportedHidden: unreportedHidden)
                        }
                        Color.clear.frame(height: 1).id(Int64(-2))
                    }
                    .padding()
                }
                .coordinateSpace(name: "timeline")
                .modifier(BottomAnchoredTimeline())
                // 방 화면과 같은 타임라인 동시 제스처 두 개(스크롤 따라가기 · 넓은 뒤로가기).
                .simultaneousGesture(DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        if !box.svDragging {
                            box.svDragging = true
                            SwipeReplyTrace.note("sv-drag start t=(\(Int(value.translation.width)),\(Int(value.translation.height)))")
                        }
                        if followLatest { followLatest = false }
                    }
                    .onEnded { _ in box.svDragging = false })
                .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { _ in })
                .onAppear { proxy.scrollTo(Int64(-2), anchor: .bottom) }
            }
        }
        .onAppear {
            SwipeReplyTrace.sink = { [box] line in box.lines.append(line) }
            // 창은 첫 화면이 붙은 다음 차례에 있다.
            DispatchQueue.main.async {
                HarnessTouchRecorder.shared.attach()
                // `-swipeReplyLateStart`: 팬이 늦게 시작하는 상황을 만든다(#810).
                if ProcessInfo.processInfo.arguments.contains("-swipeReplyLateStart") {
                    HarnessTouchRecorder.shared.view?.addGestureRecognizer(HarnessLateStart.shared)
                }
            }
        }
    }
}
final class TraceBox {
    var lines: [String] = []
    var svDragging = false
}

#endif
