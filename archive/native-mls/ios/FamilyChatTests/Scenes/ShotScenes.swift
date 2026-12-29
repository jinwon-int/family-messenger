// 찍을 장면의 목록(SceneShotsTests). 이름은 웹 `web/hande/tools/scenes.js` 의 `SCENES` 와 같다 — 앱에 없는 화면(파일 칸 · 메뉴 ·
// AI 동의 · 보고서 보내기)은 빼고, 앱에만 있는 화면(서버 고르기 · 로그인 · 멈춘 방 목록)은 더했다. 새 화면을 만들면 여기에 하나 더한다.
import SwiftUI
import UIKit
import FamilyMLSCore
@testable import FamilyChat

/// 한 장면.
struct Shot {
    let name: String
    /// nil = 폰 화면 그대로. 값이 있으면 그만큼 긴 화면에 그려 스크롤 아래까지 한 장에 담는다.
    let height: CGFloat?
    /// 글자를 키운 한 벌에도 넣는다.
    let large: Bool
    let open: @MainActor (HandeThemeMode) async throws -> ShotScreen
}

@MainActor
enum ShotScenes {
    static let all: [Shot] = lists + rooms + sheets + starts

    // MARK: 방 목록

    private static let lists: [Shot] = [
        root("list", large: true) { ShotStage(rooms: ShotTalks.list()) },
        // 새 기기를 승인한 뒤의 안내 띠 · 받은 초대(🔔 의 점) · 허락 요청을 기다리는 방.
        root("listalerts", { ShotStage(rooms: ShotTalks.list(asking: true), invites: [ShotCast.Room.reading], candidate: true) }, before: { model, _ in
            _ = try await model.approveCandidate(ShotCast.newPhone)
        }),
        part("listorder", large: true, { ShotStage(rooms: ShotTalks.list()) }) { _ in AnyView(NavigationStack { RoomListView(ordering: true) }) },
        // 작업 중 다섯과 답변 필요 하나 · 사람들이 있는 방의 다섯 상태(#1233).
        root("listbusy") { ShotStage(rooms: ShotTalks.busy()) },
        root("listgroups") { ShotStage(rooms: ShotTalks.groups()) },
        root("listempty") { ShotStage(invites: [ShotCast.Room.reading]) },
        root("listhalted") { ShotStage(rooms: ShotTalks.list() + [ShotTalks.haltedRoom()]) },
        root("listoffline", { ShotStage(rooms: ShotTalks.list()) }, before: { model, relay in
            try await relay.stop()
            await model.refresh()
        }),
    ]

    // MARK: 방

    private static let rooms: [Shot] = [
        room("work", large: true) { ShotTalks.work() },
        // 다른 방에 답할 질문이 있을 때의 뒤로 단추.
        room("waiting", large: true, others: { ShotTalks.busy().filter { $0.id != ShotCast.Room.haram } }) { ShotTalks.work() },
        // 보고서는 접힌 채로 오므로(`work`) 펼친 모습은 방 화면만 따로 그린다.
        openReport("report", after: { try scrollToTop($0) }),
        openReport("reportfull", height: 1_900),
        room("questions", large: true) { ShotTalks.questions() },
        // 답한 질문 · 닫은 질문 · 내 답까지 다 보이는 긴 화면.
        room("questionsfull", height: 1_400) { ShotTalks.questions() },
        room("approval", large: true) { ShotTalks.approval() },
        // 눌러야 보이는 모습이라 카드와 도크만 그린다.
        part("answering", height: 1_700, { ShotStage(rooms: [ShotTalks.work()]) }) { model in AnyView(OnPage { AnsweringCards(names: model.personNames) }) },
        part("dock", large: true, { ShotStage(rooms: [ShotTalks.work()]) }) { _ in
            AnyView(OnPage {
                TurnDock(rows: [TurnDockRow(seq: 305, question: "로그인 화면 문구를 골라 주세요.")], jump: { _ in })
                TurnDock(rows: [TurnDockRow(seq: 298, question: "숙소 예약 번호를 알려 주세요.", number: 298, stale: true),
                                TurnDockRow(seq: 306, question: "여행 준비에서 이어서 할 일을 골라 주세요.", number: 306)], jump: { _ in })
            })
        },
        room("family", large: true) { ShotTalks.family() },
        // 날짜 줄 · 링크 카드까지 다 보이는 긴 화면.
        room("familyfull", height: 1_300) { ShotTalks.family() },
        room("group") { ShotTalks.group() },
        room("alerts") { ShotTalks.alerts() },
        room("news") { ShotTalks.news() },
        room("states", { ShotTalks.states() }, before: { model, relay, room in
            relay.failNextPosts([.refused(code: "room_bytes_cap", status: 413)])
            await model.send(room: room, text: "지금 지하철이라 잠깐 끊길 수 있어요")   // 보내지 못함
            try await relay.stop()
            await model.send(room: room, text: "도착하면 연락할게요")                   // 연결되면 보냄
            await model.refresh()
        }),
        part("lastsent", large: true, { ShotStage(rooms: [ShotTalks.work()]) }) { _ in
            AnyView(NavigationStack { RoomView(room: ShotCast.Room.haram, lastSentShown: true) })
        },
        room("stress") { ShotTalks.stress() },
        room("halted", large: true) { ShotTalks.family().with { $0.halted = SyncHaltReason.removedFromRoom } },
        // 멈춘 방 띠의 「자세히」 안. 방 화면에서는 눌러야 펼쳐지므로 띠만 그린다.
        part("haltedmore", large: true, { ShotStage(rooms: [ShotTalks.haltedRoom()]) }) { _ in
            AnyView(OnPage { HaltedStrip(room: ShotCast.Room.saeron, reason: SyncHaltReason.removedFromRoom, open: true, onForgotten: {}) })
        },
        room("closed") { ShotTalks.family().with { $0.halted = SyncHaltReason.roomClosed } },
        room("emptyroom") { ShotTalks.empty() },
    ]

    // MARK: 시트

    /// 앱에서처럼 대화 목록 위에 실제로 띄운다 — 내용만큼의 높이, 둥근 모서리, 뒤의 어두운 막까지 그림에 남는다.
    private static let sheets: [Shot] = [
        sheet("settings", large: true, settingsStage) { _ in list(open: .settings) },
        // 스크롤 아래까지 다 보이는 긴 화면.
        sheet("settingsfull", height: 2_000, large: true, settingsStage) { _ in list(open: .settings) },
        Shot(name: "notify", height: nil, large: true) { mode in
            let (model, _) = try await ShotStage(rooms: [ShotTalks.work()], invites: [ShotCast.Room.reading, ShotCast.Room.trip], candidate: true).open()
            try? await model.acceptInvite(room: ShotCast.Room.trip)   // 한 번 실패한 초대
            return shown(list(open: .notifications), model, mode)
        },
        sheet("notifyempty", { ShotStage(rooms: [ShotTalks.work()]) }) { _ in list(open: .notifications) },
        sheet("members", large: true, { ShotStage(rooms: [ShotTalks.family()]) }) { model in over(model, InviteView(room: ShotCast.Room.family)) },
        sheet("devices", large: true, { ShotStage(rooms: [ShotTalks.work()], devices: true) }) { model in over(model, DevicesView()) },
        sheet("approve", large: true, { ShotStage(rooms: [ShotTalks.work()], candidate: true) }) { model in
            guard let candidate = model.candidates.first else { throw Missing.candidate }
            return over(model, CandidateApprovalView(candidate: candidate))
        },
        sheet("nickname", { ShotStage(rooms: [ShotTalks.work()]) }) { model in over(model, NicknameView()) },
        sheet("join", { ShotStage(rooms: [ShotTalks.work()]) }) { _ in list(open: .join) },
        sheet("create", { ShotStage(rooms: [ShotTalks.work()]) }) { _ in list(open: .create) },
        sheet("haltedrooms", large: true, { ShotStage(rooms: [ShotTalks.work(), ShotTalks.haltedRoom()]) }) { model in over(model, HaltedRoomsView()) },
        sheet("selecttext", { ShotStage(rooms: [ShotTalks.work()]) }) { model in
            over(model, SelectableTextSheet(text: "차단기를 먼저 내리고, 지금 전등의 소켓 규격을 확인하세요. 규격은 전구 옆면에 E26처럼 적혀 있어요."))
        },
        sheet("album", { ShotStage(rooms: [ShotTalks.album()]) }) { model in
            over(model, PhotoAlbumSheet(items: model.messages(room: ShotCast.Room.family)))
        },
    ]

    /// 목록의 머리 단추를 누른 것처럼 연 시트.
    private static func list(open panel: RoomListView.Panel) -> AnyView {
        AnyView(NavigationStack { RoomListView(open: panel) })
    }

    /// 다른 화면에서 여는 시트. 뒤에는 목록을 둔다.
    private static func over(_ model: AppModel, _ content: some View) -> AnyView {
        AnyView(NavigationStack { RoomListView() }.sheet(isPresented: .constant(true)) { content.environmentObject(model) })
    }

    private static func settingsStage() -> ShotStage { ShotStage(rooms: ShotTalks.list(), devices: true, ownedAgents: ["haram", "nuri"]) }

    // MARK: 시작

    private static let starts: [Shot] = [
        root("server") { ShotStage(signedIn: false, prepare: { _, deps in deps.server = nil }) },
        search("serverfound", .success(ServerInfo(baseURL: URL(string: "https://hande.example.com")!, name: "우리 집", discoveredVia: .wellKnown))),
        search("servererror", .failure(.notFound(host: "example.com"))),
        root("name", large: true) { ShotStage(signedIn: false, prepare: { _, deps in deps.actorStore = InMemoryActorStore(nil) }) },
        root("nameerror", { ShotStage(signedIn: false, prepare: { _, deps in deps.actorStore = InMemoryActorStore(nil) }) }, before: { model, _ in
            _ = await model.chooseActor("엄마")
        }),
        root("login", large: true) { ShotStage(signedIn: false, prepare: { _, deps in deps.relayURL = URL(string: "https://hande.example.com") }) },
        root("enroll", large: true) { ShotStage(refusal: unregistered, prepare: { relay, _ in
            relay.now = { Date() }
            relay.seedDevice(ShotCast.myWeb, roles: ["registrar"])
        }) },
        root("enrolltaken") { ShotStage(refusal: unregistered, prepare: { relay, _ in
            relay.seedDevice(ShotCast.myWeb, roles: ["registrar"])
            relay.seedDevice(ShotCast.me, status: "revoked")
        }) },
        part("starting", { ShotStage(signedIn: false) }) { _ in AnyView(OpeningView()) },
        part("kindling", { ShotStage(signedIn: false) }) { _ in AnyView(KindlingView()) },
        root("fatal") { ShotStage(signedIn: false, prepare: { _, deps in deps.startupFailure = Strings.storageUnavailable("방 저장소 응답 없음") }) },
    ]

    /// 「서버 찾기」를 눌러 답을 받은 화면.
    private static func search(_ name: String, _ answer: Result<ServerInfo, ServerDiscoveryFailure>) -> Shot {
        root(name, { ShotStage(signedIn: false, prepare: { _, deps in
            deps.server = nil
            deps.defaultRelayURL = URL(string: "https://example.com")   // 칸을 미리 채운다
            deps.discoverServer = { _ in answer }
        }) }, before: { model, _ in await model.discoverServer("https://example.com") })
    }

    /// 릴레이가 이 기기를 모른다.
    private static let unregistered = RelayError.refused(code: "device_subject_mismatch", status: 403)

    private enum Missing: Error { case candidate, scrollView }

    // MARK: 만드는 법

    /// 앱 뿌리(`RootView`)가 스스로 고른 화면 — 방 목록과 시작 화면들.
    private static func root(_ name: String, large: Bool = false, _ stage: @escaping @MainActor () -> ShotStage,
                             before: (@MainActor (AppModel, InMemoryRelay) async throws -> Void)? = nil) -> Shot {
        Shot(name: name, height: nil, large: large) { _ in
            let (model, relay) = try await stage().open()
            if let before { try await before(model, relay) }
            model.requestOpen(room: "모르는 방")   // 오프닝을 붙잡지 않게 한다. 모르는 방이라 화면은 옮겨 가지 않는다.
            return ShotScreen(view: AnyView(RootView().environmentObject(model)))
        }
    }

    /// 방 하나를 연 화면 — 앱 뿌리를 띄운 뒤 알림을 누른 것처럼 그 방으로 간다. `before` 는 띄우기 전, `after` 는 방이 열린 뒤.
    private static func room(_ name: String, height: CGFloat? = nil, large: Bool = false,
                             others: @escaping @MainActor () -> [ShotRoom] = { [] }, _ talk: @escaping @MainActor () -> ShotRoom,
                             before: (@MainActor (AppModel, InMemoryRelay, RoomID) async throws -> Void)? = nil,
                             after: (@MainActor (UIWindow) throws -> Void)? = nil) -> Shot {
        Shot(name: name, height: height, large: large) { _ in
            let room = talk()
            let (model, relay) = try await ShotStage(rooms: [room] + others()).open()
            if let before { try await before(model, relay, room.id) }
            return ShotScreen(view: AnyView(RootView().environmentObject(model)), then: { window in
                model.requestOpen(room: room.id)
                try await ShotCamera.wait(1.6)   // 들어온 뒤 바닥으로 맞추는 동안
                try await filesReady(room)
                try after?(window)
            })
        }
    }

    /// 업무방의 보고서(둘째 글)를 펼친 채로 연 화면.
    private static func openReport(_ name: String, height: CGFloat? = nil, after: (@MainActor (UIWindow) throws -> Void)? = nil) -> Shot {
        Shot(name: name, height: height, large: false) { mode in
            let (model, _) = try await ShotStage(rooms: [ShotTalks.work()]).open()
            var screen = shown(AnyView(NavigationStack { RoomView(room: ShotCast.Room.haram, openReport: ShotRoom.firstSeq + 1) }), model, mode)
            screen.then = { window in
                try await ShotCamera.wait(1.6)
                try after?(window)
            }
            return screen
        }
    }

    /// 사진 · 파일의 미리보기가 만들어질 때까지(길어도 10초) — PDF 첫 장은 시스템 서비스가 그려서 늦을 때가 있다.
    private static func filesReady(_ room: ShotRoom) async throws {
        var waiting: [Int64] = []
        for (offset, line) in room.lines.enumerated() {
            if case .file = line.content { waiting.append(ShotRoom.firstSeq + Int64(offset)) }
        }
        for _ in 0..<40 {
            waiting.removeAll { AttachmentPreviewCache.shared.preview(room: room.id, seq: $0) != nil }
            if waiting.isEmpty { return }
            try await ShotCamera.wait(0.25)
        }
    }

    /// 앱 뿌리 없이 그 화면이나 조각만 그린 장면.
    private static func part(_ name: String, height: CGFloat? = nil, large: Bool = false, _ stage: @escaping @MainActor () -> ShotStage,
                             _ content: @escaping @MainActor (AppModel) throws -> AnyView) -> Shot {
        Shot(name: name, height: height, large: large) { mode in
            let (model, _) = try await stage().open()
            return shown(try content(model), model, mode)
        }
    }

    /// 목록 위에 뜬 시트.
    private static func sheet(_ name: String, height: CGFloat? = nil, large: Bool = false, _ stage: @escaping @MainActor () -> ShotStage,
                              _ content: @escaping @MainActor (AppModel) throws -> AnyView) -> Shot {
        part(name, height: height, large: large, stage, content)
    }

    private static func shown(_ content: AnyView, _ model: AppModel, _ mode: HandeThemeMode) -> ShotScreen {
        ShotScreen(view: AnyView(content.environmentObject(model).environmentObject(model.localPrefs).environmentObject(Navigator())
            .modifier(HandeThemeHost(mode: mode))))
    }

    /// 대화를 맨 위로 — 화면에서 가장 큰 스크롤이 대화다.
    private static func scrollToTop(_ window: UIWindow) throws {
        var views: [UIView] = [window]
        var tallest: UIScrollView?
        while let view = views.popLast() {
            views += view.subviews
            if let scroll = view as? UIScrollView, scroll.contentSize.height > (tallest?.contentSize.height ?? 0) { tallest = scroll }
        }
        guard let timeline = tallest else { throw Missing.scrollView }
        timeline.setContentOffset(CGPoint(x: 0, y: -timeline.adjustedContentInset.top), animated: false)
    }
}

/// 답하는 중인 카드: 하나를 고른 뒤 · 여러 개를 골라 보내는 중 · 허락을 누른 뒤 · 링크와 딸린 글이 있는 선택지.
private struct AnsweringCards: View {
    let names: PersonNames
    private let roster = AgentRoster(actors: Set(ShotCast.agents.keys))

    var body: some View {
        VStack(spacing: 14) {
            lastCard(of: ShotTalks.work(), picked: [1])
            lastCard(of: ShotTalks.questions(), picked: [1, 3], sending: true)
            lastCard(of: ShotTalks.approval(), pressed: true)
            lastCard(of: ShotTalks.stays(), picked: [2])
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
    }

    /// 그 방의 마지막 글이 답을 기다리는 카드다.
    private func lastCard(of room: ShotRoom, picked: Set<Int> = [], sending: Bool = false, pressed: Bool? = nil) -> some View {
        let record = room.lines[room.lines.count - 1].record(room: room.id, seq: room.lastSeq)
        let card = AgentChoices.cards([record], roster: roster, myDevice: ShotCast.me)[record.seq]
        let state = AgentApproval.states([record], roster: roster)[record.seq]
        return MessageRow(item: AppModel.TimelineItem(record: record, attachmentBytes: 0), mine: false,
                          shape: MessageShape(record, fromAgent: true, approval: state, card: card),
                          time: record.receivedAt, roster: roster, names: names, approvalPressed: pressed, choiceSending: sending,
                          choiceSelected: .constant(picked), questionNumber: card == nil ? nil : record.seq)
    }
}

/// 화면의 한 조각을 앱의 바탕 위에 놓는다.
private struct OnPage<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.hande) private var p

    var body: some View {
        VStack(spacing: 0) {
            content
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .background(p.bg.ignoresSafeArea())
    }
}
