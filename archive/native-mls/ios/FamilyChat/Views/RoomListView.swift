// §9-3 대화 목록(고정 순서 displayOrder → #405 P3 이 기기 저장 순서 → #549 「↕ 순서」 모드 ▲▼·맨 위로 고정) + (+) 참여 요청·방 만들기 + 설정 진입.
import SwiftUI
import FamilyMLSCore

struct RoomListView: View {
    @EnvironmentObject private var model: AppModel
    /// #405 P3: 이 기기의 방 순서·읽음 표시.
    @EnvironmentObject private var prefs: LocalPrefs
    /// 오너 2026-10-31: 행 오른쪽 「>」 없이 카드를 끝까지 — NavigationLink 대신 이 경로로 연다(FamilyChatApp 이 주입).
    @EnvironmentObject private var navigator: Navigator
    @State private var showJoinRequest = false
    @State private var showCreateRoom = false
    /// #1180: 길게 눌러 「목록에서 지우기」를 고른 방(참여 요청만 했던 방) — 확인창이 묻는 동안.
    @State private var forgetTarget: RoomID?
    /// #521: 🔔 알림 시트(받은 초대와 처리 상태).
    @State private var showNotifications = false
    /// #405 P2: 방별 카드 요약(마지막 글·둘러앉은 자리). 목록 진입·새 메시지 때 다시 만든다.
    @State private var glances: [RoomID: RoomGlance] = [:]
    /// #870(AGENT-CHOICES §7 · §9.4): 가장 최근 질문의 `[답변 필요]` 카드가 열린 방 → 요약(목록 「답변 필요」 알약 + 질문 미리보기).
    /// #1009: 답하거나 「답변 안 함」을 보내거나 새 질문이 올 때까지 남는다(뒤에 다른 글이 와도 사라지지 않는다).
    @State private var answers: [RoomID: AgentChoices.RoomAnswer] = [:]
    /// §7.1(#954) · §9.3: 열린 카드가 없고 가장 최근 질문이 「직접 답변」으로 묻는 방 → 첫 질문 한 줄(같은 「답변 필요」 알약 + `직접 답변 · 질문`).
    @State private var asks: [RoomID: String] = [:]
    /// #1039(§10.6): 방마다 열린 질문 수 — 2 이상이면 「답변 필요 N」.
    @State private var answerCounts: [RoomID: Int] = [:]
    /// #549: 「↕ 순서」 모드(웹 한데 `orderEditing`) — 행마다 ▲▼, ≡ 끌기, 행 탭으로 방이 열리지 않음. 시스템 `편집` 대신 이 버튼이 켠다.
    @State private var editMode: EditMode = .inactive
    @Environment(\.hande) private var p

    /// 하드웨어 키보드 PageUp/PageDown 으로 표시해 둔 방(웹 한데 목록 roving focus — 열지 않고 테두리만). Enter 로 연다.
    @State private var keyHighlight: RoomID?
    /// 목록이 맨 위에 보이는 동안만 키를 쓴다(설정은 경로 밖 NavigationLink 로 덮으므로 path 만으로는 모른다).
    @State private var listVisible = false

    private var orderEditing: Bool { editMode.isEditing }

    var body: some View {
        // 하드웨어 키보드(웹 한데 단축키 동등성): 표시 행이 목록 밖이면 그 행까지만 스크롤한다.
        ScrollViewReader { proxy in
            listBody
                .onReceive(HardwareKeyRouter.shared.presses) { handleKey($0, proxy) }
                .onAppear {
                    listVisible = true
                    keyHighlight = nil
                }
                .onDisappear {
                    listVisible = false
                    keyHighlight = nil
                }
        }
    }

    private var listBody: some View {
        List {
            // 오너 요청: 목록 머리 = 오프닝과 같은 hande 워드마크(내비게이션 큰 제목 대신). 그 아래 글줄은 뺐다(오너 2026-12-22 — 오프닝에만 둔다).
            // 디자인 2차 2c: 순서 모드에서는 머리를 「순서 바꾸기」 + 주황 「완료」 + 안내 한 줄로 바꿔 모드가 바뀐 것이 분명하게.
            Section {
                if orderEditing {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .center) {
                            Text(Strings.orderModeTitle).font(.system(size: 22, weight: .semibold)).foregroundStyle(p.ink)
                                .accessibilityAddTraits(.isHeader)
                            Spacer()
                            Button { setOrderEditing(false) } label: {
                                Text(Strings.orderDone)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(p.onEmber)
                                    .padding(.horizontal, 16)
                                    .frame(height: 36)
                                    .background(Capsule().fill(p.ember))
                                    .overlay(Capsule().stroke(p.isDay ? p.stroke : .clear, lineWidth: p.lineWidth))
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(Strings.orderDoneLabel)
                            .accessibilityIdentifier("rooms-order-done")
                        }
                        Text(Strings.orderHint(synced: !model.roomOrderSync.unsupported)).font(.system(size: 14)).foregroundStyle(p.inkDim)
                    }
                    .padding(.top, 4)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .moveDisabled(true)
                } else {
                    // 2차-B 낮불: 머리 아래 1.5 먹 가는 선(밤은 없음).
                    HandeWordmark(size: 34)
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                        .padding(.bottom, p.isDay ? 12 : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .bottom) {
                            if p.isDay { Rectangle().fill(p.stroke).frame(height: 1.5) }
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            // #654: 릴레이에 닿지 않는 동안 목록 머리 아래 「연결 중」 한 줄(방 화면 배너와 같은 모양) — 첫 확인이 실패해도 등록 화면 대신
            // 이 목록이 보인다. 연결되면 사라진다. 순서 모드에서는 머리가 바뀌므로 숨긴다.
            if model.reconnecting && !orderEditing {
                Section {
                    HandeBanner(kind: .warn, text: Strings.roomsReconnectingBanner)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .moveDisabled(true)
                        .accessibilityIdentifier("rooms-reconnecting")
                }
            }
            if let notice = model.notice {
                Section {
                    HStack {
                        Text(notice).font(.footnote)
                        Spacer()
                        Button(Strings.close) { model.clearNotice() }.font(.footnote)
                    }
                }
            }
            // 4차 1a(#954 ⑤): 맨 위 「내 차례」 모음 — 답을 기다리는 방 이름만(개수 없음), 목록 순서 그대로. 누르면 그 방이 열린다.
            // 순서 편집 중에는 없다. 방 순서는 건드리지 않는다.
            let turnIds = turnRoomIds
            if !turnIds.isEmpty {
                Section {
                    TurnRoomsStrip(rooms: turnIds, names: model.personNames) { navigator.open($0) }
                        .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .moveDisabled(true)
                }
            }
            // 오너 요청(2026-10-28): 받은 초대(수락·다시 시도·무시)는 목록에 칸을 두지 않고 🔔 알림 시트에만 둔다 —
            // 배지 수가 🔔 에 보이므로 목록은 대화방 카드만. 방이 하나도 없고 초대만 있으면 🔔 로 안내한다.
            // 디자인 2차 2c: 빈 상태에만 불 그림(꺼진 장작 + 불씨 1점 + 흐린 자리 점 2) — 초대가 있으면 건수 없이 「있어요」 카드.
            if model.listedRooms.isEmpty {
                Section {
                    VStack(spacing: 16) {
                        EmptyCampfireArt()
                        Text(Strings.campfireEmpty).font(.system(size: 20, weight: .semibold)).foregroundStyle(p.ink)
                            .multilineTextAlignment(.center)
                        Text(Strings.emptyRoomsHint).font(.system(size: 15)).foregroundStyle(p.inkDim)
                            .multilineTextAlignment(.center)
                        if !model.pendingInvites.isEmpty {
                            HStack(spacing: 10) {
                                Circle().fill(p.ember).frame(width: 8, height: 8).accessibilityHidden(true)
                                Text(Strings.invitesInBellPlain).font(.system(size: 15)).foregroundStyle(p.ink)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .handeCard()
                            .padding(.top, 8)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("rooms-empty-invites")
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 56)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("rooms-empty")
                }
            }
            ForEach(orderedRooms, id: \.room) { room in
                let glance = glances[room.room] ?? RoomGlance.make([], roster: model.agentRoster)
                // #571 B: 안 읽음 = 이 기기가 본 위치와 릴레이가 아는 같은 사람의 위치 중 큰 쪽 기준(웹 app.js mergeRelayRead 와 같다).
                let readSeq = max(prefs.readSeq[room.room] ?? 0, model.relayReadSeq[room.room] ?? 0)
                let card = CampfireCard(room: room, glance: glance,
                                        unread: Unread.isUnread(last: glance.last, myDevice: model.deviceId, readSeq: readSeq),
                                        muted: model.relayMuted[room.room] == true,
                                        // status-v1(#560) → 4차 1a(#954 ⑤): 최신 status 줄을 상태 열(「작업 중」·「대기 중」) + 미리보기 내용으로 나눈다.
                                        activity: StatusActivity.of(AgentStatusBoard.listLine(model.agentStatuses[room.room] ?? [])),
                                        // #870: 답할 카드가 열린 방은 「답변 필요」가 작업 상태보다 앞선다.
                                        answer: answers[room.room],
                                        // §7.1(#954): 카드가 없을 때만 — 직접 답변도 같은 자리·같은 우선순위.
                                        ask: asks[room.room],
                                        answerCount: answerCounts[room.room] ?? 1,
                                        // 4차 1a(#954 ⑤): 왼쪽 표지 = 누구 방인지(에이전트 1:1 · 사람 · 서비스 봇).
                                        kind: RoomBoard.kind(glance, serviceActors: Set(Strings.serviceNames.keys)),
                                        // #1077: 미리보기 「이름: 」 접두의 이름 규칙(사람 = 릴레이 닉네임 → 기본 표 → actor).
                                        names: model.personNames)
                Group {
                    if orderEditing {
                        // 순서 모드(디자인 2차 2c): 불 세기·미리보기·안 읽음은 숨기고 이름 + 고정 핀 + ▲▼ 만(끝에서는 비활성) + 시스템 ≡ 끌기.
                        // 방은 열리지 않는다. 꺼진 자리는 60% 흐림 + 고정 불가.
                        OrderRow(room: room, isFirst: orderedIds.first == room.room,
                                 steps: OrderStepButtons(room: room.room, ids: orderedIds) { delta in stepRoom(room.room, by: delta) },
                                 onPin: { pinToTop(room.room) }, names: model.personNames)
                    } else {
                        // 오너 2026-10-31: List 안 NavigationLink 는 행 오른쪽에 「>」를 붙여 카드가 그만큼 좁아진다 —
                        // 평범한 버튼으로 같은 경로(navigator.open = path [room])를 열어 표시를 없애고 카드를 오른쪽 끝까지 쓴다.
                        Button { navigator.open(room.room) } label: {
                            card.overlay {
                                if keyHighlight == room.room {
                                    if p.isDay {
                                        // #640: 낮불은 카드 선이 이미 1.5 먹이라 같은 자리 2px 먹 선은 묻힌다 — 안쪽 2.5px 선으로 테두리만 굵게
                                        // (오너 2026-11-01 "더 얇게, 테두리만 구분이 가면 돼": 막대 없음, 웹 낮불 목록 위치 표시와 같은 모양).
                                        RoundedRectangle(cornerRadius: Hande.radiusM).strokeBorder(p.focus, lineWidth: 2.5)
                                            .accessibilityHidden(true)
                                    } else {
                                        RoundedRectangle(cornerRadius: Hande.radiusM).stroke(p.focus, lineWidth: 2)
                                            .accessibilityHidden(true)
                                    }
                                }
                            }
                        }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("room-row")
                            // #549: 길게 눌러 「맨 위로 고정」(저장 순서 맨 앞) · 「순서」 모드 진입.
                            .contextMenu {
                                if orderedIds.first != room.room {
                                    Button { pinToTop(room.room) } label: { Label(Strings.orderPinTop, systemImage: "pin") }
                                }
                                if orderedIds.count > 1 {
                                    Button { setOrderEditing(true) } label: { Label(Strings.orderEditLabel, systemImage: "arrow.up.arrow.down") }
                                }
                                // #1180: 참여 요청만 했던 방 — 이 기기에만 남은 카드라 지울 수 있다(확인을 받고).
                                if model.unjoinedLeftovers.contains(room.room) {
                                    Button(role: .destructive) { forgetTarget = room.room } label: { Label(Strings.forgetRoomTitle, systemImage: "trash") }
                                }
                            }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 5, leading: 14, bottom: 5, trailing: 14))
            }
            // #405 P3: 순서 모드에서 끌어 순서를 바꾼다(웹 room-order.js — 최근 활동순으로 움직이지 않음).
            // #715: 로컬에 바로 저장하고 릴레이에 올린다 — 같은 사람의 다른 기기(웹·안드로이드·다른 아이폰)가 같은 순서를 쓴다.
            .onMove { from, to in model.setRoomOrder(RoomOrder.move(orderedIds, from: from, to: to)) }
        }
        .environment(\.editMode, $editMode)
        // 방이 하나뿐이 되면(나감·닫힘) 순서 모드는 뜻이 없다 — 조용히 끈다.
        .onChange(of: orderedRooms.count) { count in if count < 2 && orderEditing { setOrderEditing(false) } }
        .modifier(ForgetRequestDialog(room: $forgetTarget))
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(CampfireBackground())
        // 오너 2026-10-31: 목록 아래 「불 피우기」 알약은 뺀다 — 목록이 화면 아래까지 늘어난다.
        // 방 만들기는 오른쪽 위 + 메뉴에 그대로 있다(웹 한데 ⚙ 메뉴 · Android 와 같은 결).
        // 바 제목은 비우고(머리글이 제목 역할), 대화방의 뒤로 가기에는 hande 가 보이게 한다.
        .navigationTitle(Strings.wordmark)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reloadGlances)
        .onChange(of: model.messagesRevision) { _ in reloadGlances() }
        // `.id`: 방을 바꾸면(PageUp/Down · 목록) 새 화면 — 작성창 글(@State)이 다른 방으로 따라가 그 방 초안에 저장되지 않게.
        .navigationDestination(for: RoomID.self) { RoomView(room: $0).id($0) }
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
            // 오른쪽 네 버튼을 한 묶음으로(오너 2026-10-31): 「↕ 순서」가 왼쪽에 홀로 떨어져 있던 것을 🔔 · + · ⚙ 앞에 붙이고,
            // 간격은 시스템 기본(항목마다 따로 둘 때)보다 좁게. 그림만 두고 글자는 접근성 문구로.
            // 오너 2026-11-19: 칸 규격을 대화방 오른쪽 위와 같게(`Hande.toolbarIconWidth` 34 · 사이 2 · 높이 44, 종전 HStack 12pt).
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: Hande.toolbarIconSpacing) {
                    // #549: 웹 한데의 「↕ 순서」 — 시스템 `편집` 대신. 자리가 0~1개면 숨김(디자인 2차 2c).
                    // 「완료」는 순서 모드의 머리(「순서 바꾸기」 옆 주황 알약)에만 — 바에 또 두지 않는다.
                    if orderedRooms.count > 1 && !orderEditing {
                        Button { setOrderEditing(true) } label: { Image(systemName: "arrow.up.arrow.down").handeToolbarIcon() }
                            .accessibilityLabel(Strings.orderEditLabel)
                    }
                    // #521: 🔔 받은 초대 수를 배지로(웹 `bellButton`). 오너 기기의 자동 참여 실패도 여기 남는다. #574: 승인 대기 새 기기·형제 초대 알림도 센다.
                    // 오너 2026-12-01: 알림 표시는 `bell.badge` 심볼에 든 점 하나만. 덧붙인 `InviteCountBadge`(테두리 점)를 함께 두면
                    // 종 위에 점이 둘로 보여 뺐다. 수는 접근성 라벨(「알림 n건」)이 말한다. 설정 화면의 배지는 그대로 둔다.
                    Button { showNotifications = true } label: {
                        Image(systemName: model.notificationCount == 0 ? "bell" : "bell.badge")
                            .handeToolbarIcon()
                    }
                    .accessibilityLabel(Strings.notifyButton(model.notificationCount))
                    Menu {
                        Button { showJoinRequest = true } label: { Label(Strings.joinTitle, systemImage: "person.badge.key") }
                        Button { showCreateRoom = true } label: { Label(Strings.createTitle, systemImage: "flame") }
                    } label: { Image(systemName: "plus").handeToolbarIcon() }
                        .accessibilityLabel(Strings.roomActions)
                        .disabled(!model.canRequestJoin)
                    NavigationLink { SettingsView() } label: { Image(systemName: "gearshape").handeToolbarIcon() }
                }
                .imageScale(.large) // 대화방 오른쪽 위와 같은 아이콘 크기.
            }
        }
        .sheet(isPresented: $showJoinRequest) { JoinRequestView().environmentObject(model) }
        .sheet(isPresented: $showCreateRoom) { CreateRoomView().environmentObject(model) }
        .sheet(isPresented: $showNotifications) { NotificationsView().environmentObject(model) }
        // #715: 목록 새로고침 = 방 순서도 다시 묻는다(≥60초 간격은 AppModel 이 지킨다).
        .refreshable { model.requestRoomOrderSync(); await model.refresh() }
        .onAppear { model.refreshRooms(); model.requestRoomOrderSync() }
    }
}

extension RoomListView {
    /// 저장된 순서를 먼저, 새 방은 기본 순서로 뒤에.
    fileprivate var orderedRooms: [RoomRecord] { RoomOrder.apply(model.listedRooms, saved: prefs.roomOrder) }
    fileprivate var orderedIds: [RoomID] { orderedRooms.map(\.room) }

    /// 「내 차례」 모음(4차 1a · #954 ⑤): 미리보기 자리가 「답변 필요」인 방(열린 카드 · 직접 답변, 꺼진 자리 제외) — 목록 순서, 순서 편집 중엔 없음.
    fileprivate var turnRoomIds: [RoomID] {
        let waiting = RoomBoard.turnRooms(orderedRooms, editing: orderEditing) { room in
            room.haltedReason == nil && (answers[room.room] != nil || asks[room.room] != nil)
        }
        return waiting.map(\.room)
    }

    /// GameController 로 받은 키(`HardwareKeyRouter`). 판정은 Core `HardwareKeys.listAction`(웹 keyboard.js `listPageMove`).
    /// 창(참여 요청·자리 만들기·알림함)이 떠 있거나 대화방·설정이 덮고 있으면 쓰지 않는다.
    fileprivate func handleKey(_ press: HardwareKeys.Press, _ proxy: ScrollViewProxy) {
        guard listVisible, navigator.path.isEmpty, !showJoinRequest, !showCreateRoom, !showNotifications else { return }
        let ids = orderedIds
        let highlighted = keyHighlight.flatMap { ids.firstIndex(of: $0) }
        let anchor = navigator.lastOpened.flatMap { ids.firstIndex(of: $0) }
        switch HardwareKeys.listAction(press, count: ids.count, highlighted: highlighted, anchor: anchor, orderEditing: orderEditing) {
        case .highlight(let index)?:
            keyHighlight = ids[index]
            withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(ids[index]) }
        case .open(let index)?:
            navigator.open(ids[index])
        case nil:
            break
        }
    }

    fileprivate func setOrderEditing(_ on: Bool) {
        withAnimation { editMode = on ? .active : .inactive }
    }

    /// ▲(−1)/▼(+1): 화면 순서에서 한 칸 옮겨 저장 — 저장 순서에 없던 방도 화면 순서로 함께 저장되므로 유실 없음.
    fileprivate func stepRoom(_ room: RoomID, by delta: Int) {
        guard let next = RoomOrder.step(orderedIds, room: room, by: delta) else { return }
        withAnimation { model.setRoomOrder(next) }
    }

    /// 「맨 위로 고정」: 저장 순서 맨 앞으로.
    fileprivate func pinToTop(_ room: RoomID) {
        guard let next = RoomOrder.moveToTop(orderedIds, room: room) else { return }
        withAnimation { model.setRoomOrder(next) }
    }

    fileprivate func reloadGlances() {
        var next: [RoomID: RoomGlance] = [:]
        var nextAnswers: [RoomID: AgentChoices.RoomAnswer] = [:]
        var nextAsks: [RoomID: String] = [:]
        var nextCounts: [RoomID: Int] = [:]
        let services = Set(Strings.serviceNames.keys)   // 플릿 알림 ok/hold 도 답할 카드다(§6.1)
        for room in model.listedRooms {
            let records = model.messages(room: room.room).map(\.record)
            next[room.room] = RoomGlance.make(records, roster: model.agentRoster)
            // §7.1(#954): 열린 카드가 먼저 — 카드가 없을 때만 직접 답변을 본다(웹 `roomAnswerNeeded ?? roomAskNeeded` = Core `openTurn`).
            // #1009(§9.4): 방의 가장 최근 질문을 본다(마지막 글이 아닐 수 있다) — 타임라인은 한 번만 거슬러 훑는다.
            // #1039(§10.6): 열린 질문이 여럿이면 미리보기는 **가장 오래된** 것(묻힌 것이 먼저 보이게), 알약은 「답변 필요 N」.
            // #1047 B-3: `records` 에는 보내는 글(음수 seq)도 있다 — 보내는 중 · 전송 실패한 내 답은 Core(`isStored`)가 건너뛰어
            // 방 화면(저장된 글만 넘김)과 같은 답이 된다.
            let turns = AgentChoices.openTurns(records, roster: model.agentRoster, myDevice: model.deviceId, serviceActors: services)
            switch turns.first?.turn {
            case .choice(_, let answer)?: nextAnswers[room.room] = answer
            case .ask(_, let question)?: nextAsks[room.room] = question
            case nil: break
            }
            if !turns.isEmpty { nextCounts[room.room] = turns.count }
        }
        glances = next
        answers = nextAnswers
        asks = nextAsks
        answerCounts = nextCounts
    }
}

extension Strings {
    /// 2차-B 낮불 목록의 안 읽음 알약(주황 점 대신 — 작은 점은 e-ink 잔상에 묻힌다). 밤은 종전 주황 점.
    static let unreadPill = "새 글"
}

/// #405 P2 → 디자인 1차 1b → 리디자인 4차 1a 목록 관제판(#954 ⑤): 방 = 모닥불 카드(면 + 따뜻한 선, 반경 16).
/// 왼쪽 = 누구 방인지만(`RoomMark` — 에이전트 1:1 파랑 ● · 사람 크림 ● · 서비스 봇 네모, 꺼진 자리 점선). 오늘의 불 세기는 목록 행에서 뺐다(1e).
/// 오른쪽 = 상태 열 한 칸(`RoomStatusCell` — 정지·닫힘 > 답변 필요 > 작업 중 > 새 글 > 대기 중 > 시각).
/// 꺼진 자리는 60% 흐림. 2차-B 낮불: 안 읽음 = 먹 선 알약 「새 글」 + 이름 800 · 꺼진 자리 = 점선 #8A8178 테두리 + 회색 글자(투명도 0).
/// 테마 리디자인 2단계: 밤 · 볕은 카드가 아니라 평평한 줄(면 · 선 없음), 낮불만 흰 카드 + 선.
struct CampfireCard: View {
    let room: RoomRecord
    let glance: RoomGlance
    /// #405 P3: 이 기기에서 아직 안 본 남의 글이 있다(불씨 점 + 굵은 미리보기).
    var unread = false
    /// 방별 알림(server/mute.go): 이 사람이 이 방 알림을 껐다 — 이름 옆 🔕(웹 목록 `room-muted` 와 같다).
    var muted = false
    /// status-v1(#560) → 4차 1a(#954 ⑤): 최신 status 줄을 나눈 것(`StatusActivity.of`) — 상태 열 「작업 중」·「대기 중」 + 미리보기 자리에
    /// 내용(`Bash: ls` · `PR #963 CI`, 없으면 평소 미리보기)을 에이전트 색으로. 저장된 글이 아니다. 답이 오거나 5분 지나면 nil.
    var activity: StatusActivity? = nil
    /// #870(AGENT-CHOICES §7 · §9.4): 가장 최근 질문의 `[답변 필요]` 카드가 열려 있다 — 상태 열 「답변 필요」 알약 + 미리보기 자리에 질문 요약.
    /// 미리보기 자리 우선순위: 답변 필요 > 작업 상태 내용 > 평소 미리보기(웹 `roomPreviewSlot` 과 같다). 꺼진 자리는 평소 미리보기.
    var answer: AgentChoices.RoomAnswer? = nil
    /// §7.1(#954): 카드 없이 「직접 답변」으로 물은 질문(한 줄) — `answer` 가 없을 때만 같은 알약 + 미리보기 자리 `직접 답변 · 질문`.
    var ask: String? = nil
    /// #1039(§10.6): 열린 질문 수 — 2 이상이면 알약이 「답변 필요 N」.
    var answerCount = 1
    /// 4차 1a(#954 ⑤): 왼쪽 표지 종류(`RoomBoard.kind`).
    var kind: RoomBoard.Kind = .person
    /// #1077: 미리보기 보낸이 이름 규칙(`AppModel.personNames`). 닉네임 표가 바뀌면 이 값이 달라져 카드가 다시 그려진다.
    /// v1.1: 방 이름(노드 개인방 = 주인이 정한 봇 이름)도 이것으로.
    var names: PersonNames = .builtIn
    @Environment(\.hande) private var p

    private var out: Bool { room.haltedReason != nil }
    /// 꺼진 자리 글자: 낮불 #8A8178 / 밤 보조색.
    private var mutedText: Color { p.isDay ? p.ash : p.inkDim }
    /// 낮불 안 읽음 = 이름 800(밤은 굵기 그대로 — 주황 점이 말한다).
    private var nameFont: Font { p.isDay && unread && !out ? .headline.weight(.heavy) : .headline }
    private var needsAnswer: Bool { !out && (answer != nil || ask != nil) }
    private var status: RoomBoard.Status {
        RoomBoard.status(out: out, answer: needsAnswer, unread: unread && !out, activity: activity)
    }
    /// 안 읽음이 상태 열에 안 보일 때(답변 필요·작업 중이 앞섬)도 보조기기에는 알린다(웹과 같다).
    private var hiddenUnread: Bool { unread && !out && status != .unread }
    /// 행 테두리: 낮불만(꺼진 자리 = 재 색 점선), 밤 · 볕은 평평한 줄이라 없음.
    private var cardStroke: Color {
        guard p.isDay else { return .clear }
        return out ? p.ash : p.stroke
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RoomMark(kind: kind, initial: RoomBoard.initial(names.roomLabel(room.room)), out: out)
            VStack(alignment: .leading, spacing: 5) {
                nameRow
                previewText
            }
            Spacer(minLength: 0)
            RoomStatusCell(status: status, closed: room.haltedReason == SyncHaltReason.roomClosed, last: glance.last?.receivedAt,
                           answerCount: answerCount)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        // 테마 리디자인 2단계(웹 5차-5 목록 행): 밤 · 볕은 평평한 줄(면 · 선 없음), 낮불은 흰 카드 + 선(e-ink) 그대로.
        // 키보드 위치(열 방)는 목록이 포커스 색 테두리를 덧그린다(`keyHighlight`).
        .background(RoundedRectangle(cornerRadius: Hande.radiusM).fill(p.isDay ? p.surface : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: Hande.radiusM)
            .stroke(cardStroke, style: StrokeStyle(lineWidth: p.lineWidth, dash: out ? p.disabledDash : [])))
        // 면이 없어도 행 전체(빈 자리 포함)를 누를 수 있게 — 종전 카드 면과 같은 누름 영역.
        .contentShape(RoundedRectangle(cornerRadius: Hande.radiusM))
        // 낮불은 투명도 금지 — 꺼진 자리는 점선·회색으로만.
        .opacity(out && !p.isDay ? 0.6 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityValue(hiddenUnread ? Strings.unreadLabel : "")
    }

    private var nameRow: some View {
        HStack(spacing: 8) {
            Text(names.roomLabel(room.room)).font(nameFont).foregroundStyle(out ? mutedText : p.ink)
                .lineLimit(1).truncationMode(.tail)
            if muted && !out {
                Image(systemName: "bell.slash").font(.caption).foregroundStyle(p.inkDim)
                    .accessibilityLabel(Strings.mutedLabel)
            }
            // 「에이전트」 배지는 넣지 않는다(오너 2026-10-31 #613 — 웹 #540 과 같다; 디자인 1차 1b 의 배지보다 이 결정이 우선).
            // 자리 점(사람 크림 ● · 에이전트 파랑)은 이름 줄의 🔕 옆에(오너 2026-10-31: 맨 아래 줄을 점만 차지해 공간 낭비).
            // 이름이 길면 이름이 줄고(…) 점은 줄지 않는다.
            if !out && (!glance.people.isEmpty || glance.hasAgent) {
                SeatDots(people: glance.people.count, agents: glance.agents.count, size: 8).fixedSize()
            }
        }
    }

    @ViewBuilder private var previewText: some View {
        if let answer, !out {
            Text(Strings.answerNeededPreview(answer)).font(.footnote.weight(.semibold))
                .foregroundStyle(p.ink).lineLimit(1).truncationMode(.tail)
                .accessibilityLabel(Strings.answerNeededListAccessibility(answer))
        } else if let ask, !out {
            Text(Strings.askNeededPreview(ask)).font(.footnote.weight(.semibold))
                .foregroundStyle(p.ink).lineLimit(1).truncationMode(.tail)
                .accessibilityLabel(Strings.askNeededListAccessibility(ask))
        } else if let activity, !out {
            // 4차 1a(#954 ⑤): 상태는 상태 열이 말하고, 미리보기 자리에는 내용만 — 내용이 없으면 평소 미리보기(웹 `roomPreviewSlot`).
            Text(activity.detail.isEmpty ? preview : activity.detail).font(.footnote.weight(.semibold))
                .foregroundStyle(p.agentText).lineLimit(1).truncationMode(.tail)
                .accessibilityIdentifier("room-working")
        } else {
            Text(preview).font(unread && !out ? .footnote.weight(.semibold) : .footnote)
                .foregroundStyle(out ? mutedText : (unread ? p.ink : p.inkDim)).lineLimit(1)
        }
    }

    private var preview: String {
        if out { return Strings.roomOutNote(room.haltedReason) }
        guard let last = glance.last else { return Strings.roomNoMessages }
        // 답장 글은 인용 머리(원문 요약)를 빼고 내 글만(ReplyQuote, 2026-11-09).
        // #834: 에이전트 답 끝의 스킬 줄(`📘 …`)은 미리보기에서 뺀다(말풍선에서도 칩이다).
        let body = last.kind.isFile ? Strings.attachmentImage : AgentSkills.split(ReplyQuote.visibleText(last.body)).body
        // 1:1 방은 방 이름이 곧 상대라 「이름: 」 접두를 빼고 내용만(오너 2026-10-30, 웹 한데와 같다). 여럿이 말한 방은 누가 했는지 남긴다.
        return Strings.previewLine(name: glance.isOneToOne ? "" : names.participant(device: last.senderDevice), body: body)
    }
}

/// 방 행 왼쪽 표지(리디자인 4차 1a · #954 ⑤ — 「누구 방인지만」): 40pt, 이름 첫 글자. 에이전트 1:1 방 = 파랑 원(낮불 점선) · 사람 방 = 크림 원 ·
/// 서비스 봇 방 = 둥근 네모. 닫히거나 멈춘 방은 점선 + 면 없음. 글자는 장식, 종류는 보조기기만 말로(「에이전트 방」 · 「대화방」 · 「알림만 오는 방」).
struct RoomMark: View {
    let kind: RoomBoard.Kind
    let initial: String
    var out = false
    var size: CGFloat = 40
    @Environment(\.hande) private var p

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: kind == .service ? 10 : size / 2) }

    private var tint: Color {
        switch kind {
        case .agent: return p.agent
        case .person: return p.person
        case .service: return p.stroke
        }
    }

    /// 면: 낮불은 투명도 금지라 없음, 꺼진 자리도 없음.
    private var fillColor: Color {
        if out || p.isDay { return .clear }
        switch kind {
        case .agent: return p.agent.opacity(0.18)
        case .person: return p.person.opacity(0.16)
        case .service: return p.ink.opacity(0.06)
        }
    }

    private var textColor: Color {
        if out { return p.isDay ? p.ash : p.inkDim }
        switch kind {
        case .agent: return p.agentText
        case .person: return p.ink
        case .service: return p.inkDim
        }
    }

    private var dash: [CGFloat] {
        if out { return [3, 3] }
        return kind == .agent ? p.agentDash : []
    }

    var body: some View {
        Text(initial)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(textColor)
            .lineLimit(1)
            .frame(width: size, height: size)
            .background(shape.fill(fillColor))
            .overlay(shape.strokeBorder(tint, style: StrokeStyle(lineWidth: 1.5, dash: dash)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Strings.roomKindLabel(kind))
    }
}

/// 방 행 오른쪽 상태 열 한 칸(리디자인 4차 1a · #954 ⑤, 웹 `roomStatusCell`): 정지·닫힘 알약 > 「답변 필요」 알약(불 채움 — 「내 차례」 표지와
/// 같은 모양) > 작업 중(파랑 ●) > 새 글(밤 · 볕 불 점 / 낮불 먹 선 알약 「새 글」) + 시각 > 대기 중(파랑 ○) > 시각.
struct RoomStatusCell: View {
    let status: RoomBoard.Status
    /// 운영자가 닫은 방(`SyncHaltReason.roomClosed`) — 「닫힘」, 그 밖의 꺼진 자리는 「정지」.
    var closed = false
    /// 마지막 글 시각. 없으면 시각 칸이 없다.
    var last: Date? = nil
    /// #1039(§10.6): 열린 질문 수 — 2 이상이면 「답변 필요 N」.
    var answerCount = 1
    @Environment(\.hande) private var p

    var body: some View {
        HStack(spacing: 6) {
            content
        }
        .frame(minHeight: 20)
        .fixedSize()
    }

    @ViewBuilder private var content: some View {
        switch status {
        case .state:
            statePill
        case .answer:
            answerPill
        case .unread:
            unreadMark
            timeText
        case .working, .waiting:
            ActivityDot(agent: true, hollow: status == .waiting)
            Text(status == .waiting ? Strings.roomWaiting : Strings.roomWorking)
                .font(.caption.weight(.semibold))
                .foregroundStyle(p.agentText)
        case .time:
            timeText
        }
    }

    private var statePill: some View {
        Text(closed ? Strings.roomStateClosed : Strings.roomStateHalted)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(p.isDay ? p.ash : p.inkDim)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .overlay(Capsule().stroke(p.ash, lineWidth: p.lineWidth))
    }

    /// 「답변 필요」 — 차례 표지 알약(`TurnPill` 과 같은 면 · 글자 · 선, 12/700 · 높이 20): 밤 · 볕 불 채움(볕 진한 선), 낮불 먹 채움.
    private var answerPill: some View {
        Text(Strings.answerNeededPill(count: answerCount))
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(p.turnText)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(p.turnFill))
            .overlay(Capsule().strokeBorder(p.turnLine, lineWidth: 1))
            .accessibilityIdentifier("room-answer")
    }

    @ViewBuilder private var unreadMark: some View {
        if p.isDay {
            // 테마 리디자인 2단계(웹 5차-5 · Android 1d): 먹 **선** 알약 「새 글」 20pt · 12/700 먹 글자 — 먹 채움은 「답변 필요」가 쓴다.
            Text(Strings.unreadPill)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(p.ink)
                .padding(.horizontal, 7)
                .frame(height: 20)
                .background(Capsule().fill(p.surface))
                .overlay(Capsule().strokeBorder(p.ink, lineWidth: p.lineWidth))
                .accessibilityLabel(Strings.unreadLabel)
        } else {
            Circle().fill(p.ember).frame(width: 10, height: 10).shadow(color: p.ember.opacity(0.6 * p.glow), radius: 4)
                .accessibilityLabel(Strings.unreadLabel)
        }
    }

    /// 마지막 말 시각(방금 · N분 전 · N시간 전 …, 오너 2026-10-30) — 목록을 열어 둔 동안에도 흘러가도록 30초마다 다시 그린다.
    @ViewBuilder private var timeText: some View {
        if let last {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(Strings.relativeTime(last, now: context.date))
                    .font(.caption2).foregroundStyle(p.inkDim)
                    .fixedSize()
            }
        }
    }
}

/// 목록 맨 위 「내 차례」 모음(리디자인 4차 1a · #954 ⑤): 「내 차례」 알약 + 「답을 기다리는 방」 + 방 이름 버튼(목록 순서, 누르면 그 방).
/// 개수는 쓰지 않는다. 버튼은 가로로 밀어 본다(웹은 줄바꿈).
struct TurnRoomsStrip: View {
    let rooms: [RoomID]
    /// #1077 v1.1: 방 이름 규칙(노드 개인방 = 주인이 정한 봇 이름).
    var names: PersonNames = .builtIn
    let open: (RoomID) -> Void
    @Environment(\.hande) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TurnPill()
                Text(Strings.roomTurnHint).font(.caption).foregroundStyle(p.inkDim)
            }
            .accessibilityElement(children: .combine)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(rooms, id: \.self) { room in
                        roomButton(room)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(p.isDay ? p.surface : p.agent.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(p.isDay ? p.agent : p.agent.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: p.agentDash)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Strings.roomTurnTitle)
        .accessibilityIdentifier("turn-rooms")
    }

    private func roomButton(_ room: RoomID) -> some View {
        Button { open(room) } label: {
            Text(names.roomLabel(room))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(p.ink)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(Capsule().fill(p.surface))
                .overlay(Capsule().stroke(p.stroke, lineWidth: p.lineWidth))
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("turn-room")
    }
}

/// #549: 순서 모드의 ▲▼(웹 한데 `orderUp`/`orderDown`). 끝에서는 비활성, 눌러도 방은 열리지 않는다(`.borderless` 로 행 탭과 분리).
/// 디자인 2차 2c: 각 40×22, 주황 글자, 면 없음 — 끌기가 어려운 조부모용.
struct OrderStepButtons: View {
    let room: RoomID
    let ids: [RoomID]
    let onStep: (Int) -> Void
    @Environment(\.hande) private var p

    var body: some View {
        VStack(spacing: 0) {
            stepButton(delta: -1, symbol: "chevron.up", label: Strings.orderUp(room))
            stepButton(delta: 1, symbol: "chevron.down", label: Strings.orderDown(room))
        }
        .buttonStyle(.borderless)
    }

    private func stepButton(delta: Int, symbol: String, label: String) -> some View {
        let enabled = RoomOrder.canStep(ids, room: room, by: delta)
        return Button { onStep(delta) } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 40, height: 22)
                .contentShape(Rectangle())
                .foregroundStyle(enabled ? p.ember : p.inkDim.opacity(0.35))
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// 디자인 2차 2c: 순서 모드의 행 — 카드(면 + 선) 안에 이름 17/600 + 보조 13(「맨 위 고정」 / 「닫힌 방 · 운영자가 닫음」 / 「멈춘 방」) +
/// 고정 핀 40pt(켜짐 = 주황 16% 면 + 주황 핀, 꺼짐 = 면 없이 보조색) + ▲▼. 불 세기·미리보기·안 읽음은 보이지 않는다.
/// 끌기 손잡이 ≡ 는 List 편집 모드의 시스템 손잡이(오른쪽)를 그대로 쓴다 — 같은 손잡이를 둘 그리지 않는다.
struct OrderRow: View {
    let room: RoomRecord
    let isFirst: Bool
    let steps: OrderStepButtons
    let onPin: () -> Void
    /// #1077 v1.1: 방 이름 규칙(노드 개인방 = 주인이 정한 봇 이름 — 목록 카드와 같은 이름).
    var names: PersonNames = .builtIn
    @Environment(\.hande) private var p

    private var out: Bool { room.haltedReason != nil }
    private var note: String? {
        if out { return Strings.roomOutNote(room.haltedReason) }
        return isFirst ? Strings.orderPinnedNote : nil
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(names.roomLabel(room.room)).font(.system(size: 17, weight: .semibold)).foregroundStyle(p.ink)
                    .lineLimit(1).truncationMode(.tail)
                if let note {
                    Text(note).font(.system(size: 13)).foregroundStyle(p.inkDim).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button(action: onPin) {
                Image(systemName: isFirst ? "pin.fill" : "pin")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(isFirst ? p.ember : p.inkDim)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(isFirst ? p.ember.opacity(0.16) : Color.clear))
            }
            .buttonStyle(.borderless)
            .disabled(isFirst || out)
            .accessibilityLabel(Strings.orderPinTop)
            steps
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .handeCard()
        .opacity(out ? 0.6 : 1)
    }
}

/// 디자인 2차 2c: 목록 빈 상태 그림(96×64) — 꺼진 장작 두 토막 + 가지 둘(재 색) + 남은 불씨 1점 + 둘러앉을 자리 점 2개(크림·파랑, 흐림).
/// 불 그림은 이 빈 상태에만 쓴다. 정적(움직이지 않는다).
struct EmptyCampfireArt: View {
    @Environment(\.hande) private var p
    /// 디자인 원문 SVG path(장작 2 + 가지 2) — SVGPathData 가 읽는다(M/L/H/V/C/Q/A/Z).
    static let logs = "M18 50h60M22 58h52M30 46l14-12M66 46L52 34"
    static let size = CGSize(width: 96, height: 64)

    var body: some View {
        ZStack {
            OpeningArt.path(Self.logs)
                .stroke(p.ash, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            Circle().fill(p.ember.opacity(0.7)).frame(width: 6, height: 6).position(x: 48, y: 30)
            Circle().fill(p.person.opacity(0.5)).frame(width: 8, height: 8).position(x: 20, y: 40)
            Circle().fill(p.agent.opacity(0.5)).frame(width: 8, height: 8).position(x: 76, y: 40)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .accessibilityHidden(true)
    }
}

/// 참여 요청만 했던 방을 지우기 전의 확인(#1180). 멈춘 방 · 닫힌 방의 확인은 `HaltedRoomCard` 에 있다.
private struct ForgetRequestDialog: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @Binding var room: RoomID?
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .confirmationDialog(Strings.forgetRoomTitle, isPresented: isPresent($room), titleVisibility: .visible, presenting: room) { target in
                Button(Strings.forgetRoomTitle, role: .destructive) { Task { await forget(target) } }
                Button(Strings.close, role: .cancel) {}
            } message: { target in
                Text(Strings.forgetRequestConfirm(model.personNames.roomLabel(target)))
            }
            .alert(Strings.forgetRoomTitle, isPresented: isPresent($failure), presenting: failure) { _ in
                Button(Strings.close, role: .cancel) {}
            } message: { reason in
                Text(reason)
            }
    }

    private func isPresent(_ value: Binding<String?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private func forget(_ target: RoomID) async {
        do { try await model.forgetRoom(room: target) } catch { failure = Strings.forgetRoomFailed("\(error)") }
    }
}

/// 로비 초대 1탭(🔔 알림 시트 전용 — 목록 칸은 오너 요청 2026-10-28 로 뺌): 수락 = 방 상태를 로비 키로 받아들여 참여, 무시 = 이 세션에서 숨김(다음 실행에 다시 보임).
/// 가족 기기(오너 결정 D1 B)의 새 초대와, 오너 기기(A)의 자동 참여가 실패한 초대(#521 — 「다시 시도」가 횟수를 되돌린다)가 같은 줄을 쓴다.
/// 디자인 2차 2e — 카드 3상태: 기본(수락 주 44pt / 무시 보조) · 수락하는 중(크림 점 3 + 글자, 버튼 자리 대체) ·
/// 실패(카드 선 붉은 잉걸 45% + 사람 말 한 줄, 「다시 시도」/「무시」). 실패 횟수 숫자·기술 사유는 진단 기록으로.
struct LobbyInviteRow: View {
    @EnvironmentObject private var model: AppModel
    let room: RoomID
    /// 초대가 올라온 시각(릴레이 `created_at`, Unix 초) — 카드 머리의 「방금 · N분 전」. 모르면 nil.
    var createdAt: Int64? = nil
    @State private var busy = false
    @State private var message: String?
    @Environment(\.hande) private var p

    private var state: AppModel.InviteState? { model.inviteStates[room] }
    /// 실패한 초대는 「수락」 대신 「다시 시도」.
    private var failed: Bool {
        if case .some(.failed) = state { return true }
        return false
    }
    private var accepting: Bool {
        if case .some(.accepting) = state { return true }
        return busy
    }
    private var tries: Int {
        if case .some(.failed(let tries, _)) = state { return tries }
        return 0
    }
    private var label: String { model.personNames.roomLabel(room) }   // #1077 v1.1

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Strings.inviteKickerLine(relativeTime)).font(.system(size: 13)).foregroundStyle(p.inkDim)
            Text(failed ? Strings.inviteFailedTitle(label) : Strings.inviteCardBody(label))
                .font(.system(size: 16)).foregroundStyle(p.ink)
                .fixedSize(horizontal: false, vertical: true)
            if failed {
                Text(Strings.inviteAutoFailedPlain(tries)).font(.system(size: 14)).foregroundStyle(p.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message { Text(message).font(.system(size: 13)).foregroundStyle(p.warn) }
            if accepting {
                HStack(spacing: 10) {
                    DotsRow(color: p.person, size: 8)
                    Text(Strings.inviteAccepting).font(.system(size: 15)).foregroundStyle(p.inkDim)
                }
                .frame(height: 28)
            } else {
                HStack(spacing: 8) {
                    if failed {
                        Button(Strings.retryInvite) { Task { await accept() } }
                            .buttonStyle(HandeSecondaryButtonStyle())
                            .accessibilityIdentifier("invite-accept")
                    } else {
                        Button(Strings.acceptInvite) { Task { await accept() } }
                            .buttonStyle(HandePrimaryButtonStyle())
                            .accessibilityIdentifier("invite-accept")
                    }
                    Button(Strings.ignoreInvite) { model.dismissInvite(room: room) }
                        .buttonStyle(HandeSecondaryButtonStyle())
                        .accessibilityIdentifier("invite-ignore")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .handeCard(stroke: failed ? p.warn.opacity(0.45) : nil)
    }

    private var relativeTime: String? {
        guard let createdAt, createdAt > 0 else { return nil }
        return Strings.relativeTime(Date(timeIntervalSince1970: TimeInterval(createdAt)))
    }

    private func accept() async {
        busy = true
        message = nil
        defer { busy = false }
        do {
            try await model.acceptInvite(room: room)
        } catch {
            // 사유는 상태 줄(실패 n회 — 사유)에 있으면 그것을, 없으면 오류 원문을.
            if case .some(.failed(_, let reason?)) = model.inviteStates[room], !reason.isEmpty {
                message = Strings.inviteAcceptFailed(reason)
            } else {
                message = Strings.inviteAcceptFailed("\(error)")
            }
        }
    }
}

/// 초대 처리 상태 한 줄(웹 `inviteState`): 수락하는 중… / 자동 수락 실패 n회 — 사유. 새 초대는 비운다.
struct InviteStateLine: View {
    let state: AppModel.InviteState?
    @Environment(\.hande) private var p

    var body: some View {
        switch state {
        case .some(.accepting):
            Text(Strings.inviteAccepting).font(.footnote).foregroundStyle(p.inkDim)
        case .some(.failed(let tries, let reason)):
            Text(Strings.inviteAutoFailed(tries, reason)).font(.footnote).foregroundStyle(p.warn)
        default:
            EmptyView()
        }
    }
}

/// 🔔 배지: 받은 초대 수(목록 카드의 불씨 점과 같은 색). 0 이면 그리지 않는다.
struct InviteCountBadge: View {
    let count: Int
    @Environment(\.hande) private var p

    /// 2차-B B3(오너 결정 2026-10-31): 숫자 없이 점 하나 — 10pt + 2px 바탕색 테두리(밤 불 / 낮불 먹). 수는 버튼의 접근성 라벨(「알림 n건」)이 말한다.
    var body: some View {
        if count > 0 {
            Circle().fill(p.isDay ? p.ink : p.ember)
                .frame(width: 10, height: 10)
                .overlay(Circle().stroke(p.bgTop, lineWidth: 2))
                .offset(x: 4, y: -4)
                .accessibilityHidden(true)
        }
    }
}
