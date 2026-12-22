// §9-3 대화 목록(고정 순서 displayOrder → #405 P3 이 기기 저장 순서 → #549 순서 바꾸기 · 맨 위로 고정) + (+) 참여 요청·방 만들기 + 설정 진입.
// 줄의 모양은 RoomRows.swift 에 있다. 치수는 웹 styles.css 「목록 칸」의 폰 값과 같다(「A 둘레」, #1174).
import SwiftUI
import FamilyMLSCore

struct RoomListView: View {
    @EnvironmentObject private var model: AppModel
    /// #405 P3: 이 기기의 방 순서·읽음 표시.
    @EnvironmentObject private var prefs: LocalPrefs
    /// 오너 2026-10-31: 줄 오른쪽에 「>」 없이 — NavigationLink 대신 이 경로로 연다(FamilyChatApp 이 주입).
    @EnvironmentObject private var navigator: Navigator
    @State private var showJoinRequest = false
    @State private var showCreateRoom = false
    /// #1180: 길게 눌러 「목록에서 지우기」를 고른 방(참여 요청만 했던 방) — 확인창이 묻는 동안.
    @State private var forgetTarget: RoomID?
    /// #521: 🔔 알림 시트(받은 초대와 처리 상태).
    @State private var showNotifications = false
    /// #405 P2: 방별 요약(마지막 글·둘러앉은 사람). 목록 진입·새 메시지 때 다시 만든다.
    @State private var glances: [RoomID: RoomGlance] = [:]
    /// 방마다 기다리는 답(AGENT-CHOICES §7 · §9.4 · §10.6 — 고르는 질문 · 직접 답변 · 허락 요청). 답하거나 「답변 안 함」을 보낼 때까지
    /// 남는다(#1009 — 뒤에 다른 글이 와도 사라지지 않는다).
    @State private var turns: [RoomID: RoomTurn] = [:]
    /// #549: 순서 바꾸기(웹 한데 `orderEditing`) — 줄마다 위 · 아래 단추와 끌기, 눌러도 방이 열리지 않음. 시스템 `편집` 대신 머리의 단추가 켠다.
    @State private var editMode: EditMode
    @Environment(\.hande) private var p

    /// 하드웨어 키보드 PageUp/PageDown 으로 표시해 둔 방(웹 한데 목록 roving focus — 열지 않고 테두리만). Enter 로 연다.
    @State private var keyHighlight: RoomID?
    /// 목록이 맨 위에 보이는 동안만 키를 쓴다(설정은 경로 밖 NavigationLink 로 덮으므로 path 만으로는 모른다).
    @State private var listVisible = false

    private var orderEditing: Bool { editMode.isEditing }

    /// `ordering`: 순서 바꾸기를 켠 채로 연다(장면 촬영).
    init(ordering: Bool = false) {
        _editMode = State(initialValue: ordering ? .active : .inactive)
    }

    var body: some View {
        // 하드웨어 키보드(웹 한데 단축키 동등성): 표시한 줄이 목록 밖이면 그 줄까지만 스크롤한다.
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                header
                GeometryReader { area in list(height: area.size.height) }
            }
            .background(CampfireBackground())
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
        // 머리는 목록이 스스로 그린다(시스템 바는 숨김). 제목은 대화방의 뒤로 가기에 hande 로 남는다.
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle(Strings.wordmark)
        .navigationBarTitleDisplayMode(.inline)
        // `.id`: 방을 바꾸면(PageUp/Down · 목록) 새 화면 — 작성창 글(@State)이 다른 방으로 따라가 그 방 초안에 저장되지 않게.
        .navigationDestination(for: RoomID.self) { RoomView(room: $0).id($0) }
        .modifier(ForgetRequestDialog(room: $forgetTarget))
        .sheet(isPresented: $showJoinRequest) { JoinRequestView().environmentObject(model) }
        .sheet(isPresented: $showCreateRoom) { CreateRoomView().environmentObject(model) }
        .sheet(isPresented: $showNotifications) { NotificationsView().environmentObject(model) }
        // 방이 하나뿐이 되면(나감·닫힘) 순서 바꾸기는 뜻이 없다 — 조용히 끈다.
        .onChange(of: orderedRooms.count) { count in if count < 2 && orderEditing { setOrderEditing(false) } }
        .onAppear(perform: reloadGlances)
        .onChange(of: model.messagesRevision) { _ in reloadGlances() }
        .onAppear { model.refreshRooms(); model.requestRoomOrderSync() }
    }

    // MARK: 머리

    /// 왼쪽에 hande, 오른쪽에 도구 단추 44(순서 바꾸기 · 알림 · 새로 만들기 · 설정). 낮불만 아래에 선을 긋는다.
    private var header: some View {
        HStack(spacing: 0) {
            HandeWordmark(size: 24).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            // #549: 방이 둘 이상일 때만. 순서를 바꾸는 동안에는 그 자리에 글자 「완료」가 온다.
            if orderEditing {
                doneButton
            } else if orderedRooms.count > 1 {
                tool(.order, Strings.orderEditLabel) { setOrderEditing(true) }
            }
            // #521: 받은 초대 · 승인을 기다리는 새 기기 · 형제 초대 알림(#574)이 있으면 점 하나. 수는 접근성 이름(「알림 n건」)이 말한다.
            tool(.bell, Strings.notifyButton(model.notificationCount)) { showNotifications = true }
                .overlay(alignment: .topTrailing) { if model.notificationCount > 0 { bellDot } }
            Menu {
                Button { showJoinRequest = true } label: { Label(Strings.joinTitle, systemImage: "person.badge.key") }
                Button { showCreateRoom = true } label: { Label(Strings.createTitle, systemImage: "flame") }
            } label: {
                HandeLineIcon(.plus).modifier(HandeToolFace())
            }
            .disabled(!model.canRequestJoin)
            .accessibilityLabel(Strings.roomActions)
            NavigationLink { SettingsView() } label: { HandeLineIcon(.menu) }
                .buttonStyle(HandeToolStyle())
                .accessibilityLabel(Strings.settingsTitle)
                .accessibilityShowsLargeContentViewer { Text(Strings.settingsTitle) }
        }
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .frame(minHeight: 68)
        .background(p.headBg.ignoresSafeArea(edges: [.top, .horizontal]))
        .overlay(alignment: .bottom) {
            if p.isDay { Rectangle().fill(p.line).frame(height: p.lineWidth) }
        }
    }

    private func tool(_ line: HandeLine, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { HandeLineIcon(line) }
            .buttonStyle(HandeToolStyle())
            .accessibilityLabel(label)
            .accessibilityShowsLargeContentViewer { Text(label) }
    }

    /// 알림 점: 10(머리 바탕색 테두리 2 포함).
    private var bellDot: some View {
        Circle().fill(p.accentText)
            .frame(width: 6, height: 6)
            .padding(2)
            .background(Circle().fill(p.headBg))
            .padding(8)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var doneButton: some View {
        Button { setOrderEditing(false) } label: { Text(Strings.orderDone) }
            .buttonStyle(OrderDoneStyle())
            .padding(.trailing, 4)
            .accessibilityLabel(Strings.orderDoneLabel)
            .accessibilityIdentifier("rooms-order-done")
    }

    // MARK: 목록

    private func list(height: CGFloat) -> some View {
        List {
            Group {
                if orderEditing {
                    Text(Strings.orderHint(synced: !model.roomOrderSync.unsupported))
                        .font(.subheadline)
                        .foregroundStyle(p.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(EdgeInsets(top: 8, leading: 18, bottom: 10, trailing: 18))
                } else if model.reconnecting {
                    // #654: 릴레이에 닿지 않는 동안 「연결 중」 한 줄(방 화면 배너와 같은 모양) — 첫 확인이 실패해도 등록 화면 대신 이 목록이
                    // 보인다. 연결되면 사라진다.
                    HandeBanner(kind: .warn, text: Strings.roomsReconnectingBanner)
                        .padding(EdgeInsets(top: 8, leading: 16, bottom: 0, trailing: 16))
                        .accessibilityIdentifier("rooms-reconnecting")
                }
                if let notice = model.notice {
                    ListNotice(text: notice) { model.clearNotice() }
                }
                if !turnRoomIds.isEmpty {
                    TurnRoomRows(rooms: turnRoomIds, names: model.personNames) { navigator.open($0) }
                }
                // 오너 요청(2026-10-28): 받은 초대(수락·다시 시도·무시)는 목록에 칸을 두지 않고 🔔 알림 시트에만 둔다. 방이 하나도 없고
                // 초대만 있으면 🔔 로 안내한다.
                if model.listedRooms.isEmpty {
                    EmptyRooms(hasInvites: !model.pendingInvites.isEmpty, canCreate: model.canRequestJoin) { showCreateRoom = true }
                        .frame(minHeight: height)
                }
            }
            .moveDisabled(true)
            .plainListRow()
            ForEach(orderedRooms, id: \.room) { room in
                row(room).plainListRow()
            }
            // #405 P3: 끌어서 순서를 바꾼다(웹 room-order.js — 최근 활동순으로 움직이지 않음).
            // #715: 로컬에 바로 저장하고 릴레이에 올린다 — 같은 사람의 다른 기기(웹·안드로이드·다른 아이폰)가 같은 순서를 쓴다.
            .onMove { from, to in model.setRoomOrder(RoomOrder.move(orderedIds, from: from, to: to)) }
        }
        .environment(\.editMode, $editMode)
        .environment(\.defaultMinListRowHeight, 1)   // 높이는 줄마다 스스로 정한다.
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        // 마지막 줄을 잉걸불 위로 올려 볼 수 있게 아래를 비워 둔다.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !model.listedRooms.isEmpty { Color.clear.frame(height: 72).allowsHitTesting(false) }
        }
        // #715: 목록 새로고침 = 방 순서도 다시 묻는다(≥60초 간격은 AppModel 이 지킨다).
        .refreshable { model.requestRoomOrderSync(); await model.refresh() }
    }

    @ViewBuilder private func row(_ room: RoomRecord) -> some View {
        let glance = glances[room.room] ?? RoomGlance.make([], roster: model.agentRoster)
        let kind = RoomBoard.kind(glance, serviceActors: Set(Strings.serviceNames.keys))
        let seats = RoomRing.seats(glance, myDevice: model.deviceId)
        if orderEditing {
            OrderRow(room: room, ids: orderedIds, kind: kind, seats: seats, names: model.personNames,
                     onPin: { pinToTop(room.room) }, onStep: { stepRoom(room.room, by: $0) })
        } else {
            // #571 B: 안 읽음 = 이 기기가 본 위치와 릴레이가 아는 같은 사람의 위치 중 큰 쪽 기준(웹 app.js mergeRelayRead 와 같다).
            let readSeq = max(prefs.readSeq[room.room] ?? 0, model.relayReadSeq[room.room] ?? 0)
            Button { navigator.open(room.room) } label: {
                RoomRow(room: room, glance: glance, kind: kind, seats: seats,
                        unread: Unread.isUnread(last: glance.last, myDevice: model.deviceId, readSeq: readSeq),
                        muted: model.relayMuted[room.room] == true,
                        // status-v1(#560): 최신 status 줄을 상태 칸(「작업 중」 · 「대기 중」)과 미리보기 내용으로 나눈다.
                        activity: StatusActivity.of(AgentStatusBoard.listLine(model.agentStatuses[room.room] ?? [])),
                        turn: turns[room.room],
                        names: model.personNames)
                    // 키보드 위치: 줄 안쪽 선. 줄이 화면 끝까지 닿고 서로 붙어 있어 바깥 선은 잘린다. 낮불은 e-ink 에서도 보이게 굵다(#640).
                    .overlay {
                        if keyHighlight == room.room {
                            Rectangle().strokeBorder(p.focus, lineWidth: p.isDay ? 4.5 : 3).accessibilityHidden(true)
                        }
                    }
            }
            .buttonStyle(RoomRowStyle())
            .accessibilityIdentifier("room-row")
            .contextMenu { rowMenu(room.room) }
        }
    }

    /// 방 줄을 길게 눌렀을 때.
    @ViewBuilder private func rowMenu(_ room: RoomID) -> some View {
        // #549: 「맨 위로 고정」(저장 순서 맨 앞) · 순서 바꾸기.
        if orderedIds.first != room {
            Button { pinToTop(room) } label: { Label(Strings.orderPinTop, systemImage: "pin") }
        }
        if orderedIds.count > 1 {
            Button { setOrderEditing(true) } label: { Label(Strings.orderEditLabel, systemImage: "arrow.up.arrow.down") }
        }
        // #1180: 참여 요청만 했던 방 — 이 기기에만 남은 줄이라 지울 수 있다(확인을 받고).
        if model.unjoinedLeftovers.contains(room) {
            Button(role: .destructive) { forgetTarget = room } label: { Label(Strings.forgetRoomTitle, systemImage: "trash") }
        }
    }
}

/// 머리의 「완료」: 주 단추 색의 글자 단추(높이 44).
private struct OrderDoneStyle: ButtonStyle {
    @Environment(\.hande) private var p
    func makeBody(configuration: Configuration) -> some View {
        let face = p.buttonFace(.primary, pressed: configuration.isPressed)
        return configuration.label
            .font(.subheadline.weight(.bold))
            .foregroundStyle(face.text)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: Hande.radiusS).fill(face.fill))
    }
}

extension RoomListView {
    /// 저장된 순서를 먼저, 새 방은 기본 순서로 뒤에.
    fileprivate var orderedRooms: [RoomRecord] { RoomOrder.apply(model.listedRooms, saved: prefs.roomOrder) }
    fileprivate var orderedIds: [RoomID] { orderedRooms.map(\.room) }

    /// 맨 위 「내 차례」 줄이 될 방(#954 ⑤): 답을 기다리는 방(멈춘 방 제외) — 목록 순서, 순서를 바꾸는 동안에는 없음.
    fileprivate var turnRoomIds: [RoomID] {
        RoomBoard.turnRooms(orderedRooms, editing: orderEditing) { $0.haltedReason == nil && turns[$0.room] != nil }.map(\.room)
    }

    /// GameController 로 받은 키(`HardwareKeyRouter`). 판정은 Core `HardwareKeys.listAction`(웹 keyboard.js `listPageMove`).
    /// 창(참여 요청·새 대화방·알림함)이 떠 있거나 대화방·설정이 덮고 있으면 쓰지 않는다.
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

    /// 위(−1) · 아래(+1): 화면 순서에서 한 칸 옮겨 저장 — 저장 순서에 없던 방도 화면 순서로 함께 저장되므로 유실 없음.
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
        var nextGlances: [RoomID: RoomGlance] = [:]
        var nextTurns: [RoomID: RoomTurn] = [:]
        let services = Set(Strings.serviceNames.keys)   // 플릿 알림 ok/hold 도 답할 카드다(§6.1)
        for room in model.listedRooms {
            let records = model.messages(room: room.room).map(\.record)
            nextGlances[room.room] = RoomGlance.make(records, roster: model.agentRoster)
            // §10.6(#1039): 열린 질문이 여럿이면 미리보기는 **가장 오래된** 것(묻힌 것이 먼저 보이게), 알약은 「답변 필요 N」.
            // #1047 B-3: `records` 에는 보내는 글(음수 seq)도 있다 — 보내는 중 · 전송 실패한 내 답은 Core(`isStored`)가 건너뛰어
            // 방 화면(저장된 글만 넘김)과 같은 답이 된다.
            let open = AgentChoices.openTurns(records, roster: model.agentRoster, myDevice: model.deviceId, serviceActors: services)
            if let oldest = open.first {
                nextTurns[room.room] = RoomTurn(preview: Strings.turnPreview(oldest.turn, in: records), count: open.count)
            }
        }
        glances = nextGlances
        turns = nextTurns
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
            Text(Strings.inviteKickerLine(relativeTime)).font(.system(size: 13)).foregroundStyle(p.text2)
            Text(failed ? Strings.inviteFailedTitle(label) : Strings.inviteCardBody(label))
                .font(.system(size: 16)).foregroundStyle(p.text)
                .fixedSize(horizontal: false, vertical: true)
            if failed {
                Text(Strings.inviteAutoFailedPlain(tries)).font(.system(size: 14)).foregroundStyle(p.warnText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message { Text(message).font(.system(size: 13)).foregroundStyle(p.warnText) }
            if accepting {
                HStack(spacing: 10) {
                    DotsRow(color: p.person, size: 8)
                    Text(Strings.inviteAccepting).font(.system(size: 15)).foregroundStyle(p.text2)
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
        .handeCard(fill: p.group, stroke: failed ? p.warn : nil, lineWidth: failed ? p.warnLineWidth : nil)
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
            Text(Strings.inviteAccepting).font(.footnote).foregroundStyle(p.text2)
        case .some(.failed(let tries, let reason)):
            Text(Strings.inviteAutoFailed(tries, reason)).font(.footnote).foregroundStyle(p.warnText)
        default:
            EmptyView()
        }
    }
}

/// 🔔 배지: 받은 초대 수(목록 카드의 불씨 점과 같은 색). 0 이면 그리지 않는다.
struct InviteCountBadge: View {
    let count: Int
    @Environment(\.hande) private var p

    /// 2차-B B3(오너 결정 2026-10-31): 숫자 없이 점 하나 — 10pt + 2px 바탕색 테두리(밤 · 볕 불색 / 낮불 먹). 수는 버튼의 접근성 라벨(「알림 n건」)이 말한다.
    var body: some View {
        if count > 0 {
            Circle().fill(p.accentText)
                .frame(width: 10, height: 10)
                .overlay(Circle().stroke(p.headBg, lineWidth: 2))
                .offset(x: 4, y: -4)
                .accessibilityHidden(true)
        }
    }
}
