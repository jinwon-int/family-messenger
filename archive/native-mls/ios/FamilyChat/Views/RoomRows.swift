// 방 목록에 놓이는 줄들(「A 둘레」, #1174): 방 줄 · 「내 차례」 줄 · 순서 바꾸기 줄 · 안내 띠 · 빈 목록. 뼈대와 동작은 RoomListView 에 있다.
// 치수는 웹 styles.css 「목록 칸」의 폰 값과 같다. 방 줄에는 테두리 · 그림자가 없고, 멈춘 방도 흐리지 않고 보조 글자색으로 그린다.
// 글자는 시스템 크기를 따른다. 손쉬운 사용 크기(AX1 이상)에서는 옆에 있던 것을 이름 아래로 내리고 글을 두 줄까지 쓴다.
import SwiftUI
import FamilyMLSCore

/// 방이 기다리는 답: 가장 오래된 열린 질문(묻힌 것이 먼저 보이게)의 글과 열린 질문 수(AGENT-CHOICES §10.6).
struct RoomTurn: Equatable {
    let preview: String
    var count = 1
}

extension View {
    /// 목록이 그리는 바탕 · 구분선 · 여백을 걷어 낸 줄. 여백은 줄마다 스스로 둔다.
    func plainListRow() -> some View {
        listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}

// MARK: - 방 줄

/// 방 한 줄: 둘레 표지 42 · 이름과 상태 · 미리보기. 누르는 일은 목록의 단추가 맡는다(`RoomRowStyle`).
struct RoomRow: View {
    let room: RoomRecord
    let glance: RoomGlance
    var kind: RoomBoard.Kind = .person
    var seats: [RoomRing.Seat] = [.person]
    /// 이 기기에서 아직 안 본 남의 글이 있다.
    var unread = false
    /// 이 사람이 이 방 알림을 껐다(server/mute.go).
    var muted = false
    /// 최신 status 줄(`StatusActivity.of`) — 저장된 글이 아니다. 답이 오거나 5분 지나면 nil.
    var activity: StatusActivity?
    /// 열린 질문. 답하거나 「답변 안 함」을 보낼 때까지 남는다(#1009).
    var turn: RoomTurn?
    /// 방 이름과 보낸이 이름의 규칙(`AppModel.personNames`). 닉네임 표가 바뀌면 이 값이 달라져 줄이 다시 그려진다.
    var names: PersonNames = .builtIn
    @Environment(\.hande) private var p
    @Environment(\.dynamicTypeSize) private var typeSize

    private var out: Bool { room.haltedReason != nil }
    private var fresh: Bool { unread && !out }
    private var waiting: Bool { turn != nil && !out }
    private var status: RoomBoard.Status {
        RoomBoard.status(out: out, answer: waiting, unread: fresh, activity: activity)
    }
    private var big: Bool { typeSize.isAccessibilitySize }
    /// 불을 켤 때가 되면 이 값을 고쳐 줄을 다시 그린다(#1233).
    @State private var fireClock = Date.distantPast
    private var fireWait: TimeInterval? {
        RoomBoard.fireWait(status: status, agent: glance.lastFromAgent, waiting: activity?.kind == .waiting,
                           at: glance.last?.receivedAt, now: max(fireClock, Date()))
    }

    var body: some View {
        let fire = fireWait
        let head = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
        HStack(spacing: 12) {
            // 불만으로 알리지 않는다: 켜질 때는 오른쪽에 「답변 필요」나 「새 글」이 늘 같이 있다. 그래서 「작업 중」이 보이는 방의 새 글에는 켜지 않는다.
            RoomRingMark(kind: kind, seats: seats, lit: fire == 0, out: out)
            VStack(alignment: .leading, spacing: 2) {
                head {
                    title.frame(maxWidth: .infinity, alignment: .leading)
                    RoomStatusCell(status: status, closed: room.haltedReason == SyncHaltReason.roomClosed, last: glance.last?.receivedAt,
                                   turnCount: turn?.count ?? 1)
                }
                previewLine
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        // 새 글이 상태 칸에 안 보일 때(답변 필요 · 작업 중이 앞섬)도 보조기기에는 알린다.
        .accessibilityValue(fresh && status != .unread ? Strings.unreadLabel : "")
        // 다른 일이 없어도 불이 제때 켜지게 한다. 새 글이 오거나 「작업 중」이 다시 뜨면 앞의 기다림은 취소된다.
        .task(id: (fire ?? 0) > 0 ? glance.last?.receivedAt : nil) {
            guard let wait = fireWait, wait > 0 else { return }
            try? await Task.sleep(nanoseconds: UInt64((wait + 0.05) * 1_000_000_000))
            if !Task.isCancelled { fireClock = Date() }
        }
    }

    /// 이름과 알림 끔 표시는 한 묶음이다: 긴 이름은 말줄임되고 표시는 이름 바로 옆에 늘 보인다.
    private var title: some View {
        HStack(spacing: 5) {
            Text(names.roomLabel(room.room))
                .font(.callout.weight(fresh || waiting ? .bold : .semibold))
                .foregroundStyle(out ? p.text2 : p.text)
                .lineLimit(big ? 2 : 1)
            if muted && !out {
                HandeLineIcon(.bellOff, size: 15, label: Strings.mutedLabel).foregroundStyle(p.text2)
            }
        }
    }

    @ViewBuilder private var previewLine: some View {
        let line = Text(preview)
            .font(.subheadline)
            .foregroundStyle(fresh || waiting ? p.text : p.text2)
            .lineLimit(big ? 2 : 1)
        if activity != nil && !waiting && !out {
            line.accessibilityIdentifier("room-working")
        } else {
            line
        }
    }

    /// 미리보기 자리: 멈춘 까닭 > 열린 질문 > 하고 있는 일 > 마지막 글(웹 `roomPreviewSlot`).
    private var preview: String {
        if out { return Strings.roomOutNote(room.haltedReason) }
        if let turn, !turn.preview.isEmpty { return turn.preview }
        if turn == nil, let activity, !activity.detail.isEmpty { return activity.detail }
        guard let last = glance.last else { return Strings.roomNoMessages }
        // 답장 글은 인용 머리(원문 요약)를 빼고 내 글만(ReplyQuote, 2026-11-09).
        // #834: 에이전트 답 끝의 스킬 줄(`📘 …`)은 미리보기에서 뺀다(말풍선에서도 칩이다).
        let body = last.kind.isFile ? Strings.attachmentKind(mime: last.body) : AgentSkills.split(ReplyQuote.visibleText(last.body)).body
        // 1:1 방은 방 이름이 곧 상대라 「이름: 」 접두를 빼고 내용만(오너 2026-10-30, 웹 한데와 같다). 여럿이 말한 방은 누가 했는지 남긴다.
        return Strings.previewLine(name: glance.isOneToOne ? "" : names.participant(device: last.senderDevice), body: body)
    }
}

/// 방 줄을 누르는 동안만 까는 면.
struct RoomRowStyle: ButtonStyle {
    @Environment(\.hande) private var p
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? p.press : Color.clear)
    }
}

/// 첫 줄 끝의 상태 한 칸 — 하나만 보인다(차례는 Core `RoomBoard.status`). 알약은 「답변 필요」 하나뿐이고 나머지는 글자다.
struct RoomStatusCell: View {
    let status: RoomBoard.Status
    /// 운영자가 닫은 방(`SyncHaltReason.roomClosed`)은 「닫힘」, 그 밖의 멈춘 방은 「정지」.
    var closed = false
    /// 마지막 글의 시각. 없으면 비운다.
    var last: Date?
    /// 열린 질문 수 — 2 이상이면 「답변 필요 N」(AGENT-CHOICES §10.6).
    var turnCount = 1
    @Environment(\.hande) private var p

    var body: some View {
        HStack(spacing: 6) {
            switch status {
            case .state:
                Text(closed ? Strings.roomStateClosed : Strings.roomStateHalted).fontWeight(.semibold)
            case .answer:
                TurnPill(text: Strings.answerNeededPill(count: turnCount), testID: "room-answer")
            case .unread:
                Text(Strings.roomUnread).fontWeight(.bold).foregroundStyle(p.accentText).accessibilityLabel(Strings.unreadLabel)
                time
            case .working, .waiting:
                SeatDot(agent: true, hollow: status == .waiting)
                Text(status == .waiting ? Strings.roomWaiting : Strings.roomWorking).fontWeight(.semibold).foregroundStyle(p.agentText)
            case .time:
                time
            }
        }
        .font(.footnote)
        .foregroundStyle(p.text2)
        .fixedSize()
    }

    /// 마지막 글의 시각(방금 · N분 전 · N시간 전 …, 오너 2026-10-30) — 목록을 열어 둔 동안에도 흘러가도록 30초마다 다시 그린다.
    @ViewBuilder private var time: some View {
        if let last {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(Strings.relativeTime(last, now: context.date))
            }
        }
    }
}

// MARK: - 내 차례 줄

/// 맨 위 「내 차례」: 답을 기다리는 방마다 바로 가는 한 줄(#954 ⑤). 목록 순서 그대로이고 방 순서는 건드리지 않는다.
struct TurnRoomRows: View {
    let rooms: [RoomID]
    var names: PersonNames = .builtIn
    let open: (RoomID) -> Void

    var body: some View {
        VStack(spacing: 8) {
            ForEach(rooms, id: \.self) { room in
                Button { open(room) } label: { TurnRoomLabel(name: names.roomLabel(room)) }
                    .buttonStyle(TurnRoomStyle())
                    .accessibilityIdentifier("turn-room")
            }
        }
        .padding(EdgeInsets(top: 8, leading: 16, bottom: 10, trailing: 16))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Strings.roomTurnTitle)
        .accessibilityIdentifier("turn-rooms")
    }
}

/// 「내 차례」 알약 · 「하람✴️이 답을 기다립니다」 · 화살표.
private struct TurnRoomLabel: View {
    let name: String
    @Environment(\.hande) private var p
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 10) {
            TurnPill()
            (Text(name).fontWeight(.semibold).foregroundColor(p.text) + Text(Strings.roomTurnWait(name)).foregroundColor(p.text2))
                .font(.subheadline)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            HandeLineIcon(.next, size: 18).foregroundStyle(p.text2)
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 10))
        .frame(minHeight: 48)
    }
}

private struct TurnRoomStyle: ButtonStyle {
    @Environment(\.hande) private var p
    func makeBody(configuration: Configuration) -> some View {
        let box = RoundedRectangle(cornerRadius: Hande.radiusM)
        // 낮불은 면이 모두 흰색이라 먹 선 2 로 묶는다. 밤 · 볕은 면의 색으로 갈라진다(`selLine` 이 투명).
        return configuration.label
            .background(box.fill(configuration.isPressed ? p.press : p.surface))
            .overlay(box.strokeBorder(p.selLine, lineWidth: p.isDay ? 2 : 1))
            .contentShape(box)
    }
}

// MARK: - 순서 바꾸기 줄

/// 순서를 바꾸는 동안의 줄: 표지 36 · 이름 · 「맨 위로 고정」 · 위 · 아래 단추 44. 미리보기와 상태는 숨기고, 눌러도 방이 열리지 않는다.
/// 끌기 손잡이는 목록 편집 모드의 시스템 손잡이(오른쪽)를 쓴다 — 같은 손잡이를 둘 그리지 않는다.
struct OrderRow: View {
    let room: RoomRecord
    /// 화면에 보이는 순서 — 끝에 닿은 단추를 끄는 데 쓴다.
    let ids: [RoomID]
    var kind: RoomBoard.Kind = .person
    var seats: [RoomRing.Seat] = [.person]
    var names: PersonNames = .builtIn
    let onPin: () -> Void
    let onStep: (Int) -> Void
    @Environment(\.hande) private var p
    @Environment(\.dynamicTypeSize) private var typeSize

    private var first: Bool { ids.first == room.room }
    private var out: Bool { room.haltedReason != nil }

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                RoomRingMark(kind: kind, seats: seats, out: out, size: 36)
                Text(names.roomLabel(room.room))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(p.text)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                Button(action: onPin) {
                    Image(systemName: first ? "pin.fill" : "pin").font(.system(size: 17, weight: .medium))
                }
                .buttonStyle(HandeToolStyle(color: first ? p.accentText : p.text2, fades: !first))
                .disabled(first || out)
                .accessibilityLabel(Strings.orderPinTop)
                step(-1, .up, Strings.orderUp(room.room))
                step(1, .down, Strings.orderDown(room.room))
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)   // 시스템이 오른쪽에 그리는 끌기 손잡이와 떼어 놓는다.
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
    }

    private func step(_ delta: Int, _ line: HandeLine, _ label: String) -> some View {
        Button { onStep(delta) } label: { HandeLineIcon(line) }
            .buttonStyle(OrderStepStyle())
            .disabled(!RoomOrder.canStep(ids, room: room.room, by: delta))
            .accessibilityLabel(label)
    }
}

/// 위 · 아래 단추: 둘째 단추와 같은 테두리의 네모 44. 끝에 닿으면 점선이다.
private struct OrderStepStyle: ButtonStyle {
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let face = p.buttonFace(.secondary, pressed: configuration.isPressed, enabled: enabled)
        let box = RoundedRectangle(cornerRadius: Hande.radiusS)
        return configuration.label
            .foregroundStyle(face.text)
            .frame(width: 44, height: 44)
            .background(box.fill(face.fill))
            .overlay(box.strokeBorder(face.stroke, style: face.strokeStyle))
            .contentShape(Rectangle())
    }
}

// MARK: - 안내 띠 · 빈 목록

/// 목록 위의 안내 한 줄과 닫기.
struct ListNotice: View {
    let text: String
    let onClose: () -> Void
    @Environment(\.hande) private var p

    var body: some View {
        HStack(spacing: 8) {
            Text(text).font(.subheadline).foregroundStyle(p.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onClose) { HandeLineIcon(.close, size: 18) }
                .buttonStyle(HandeToolStyle(color: p.text2))
                .accessibilityLabel(Strings.close)
        }
        .padding(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 4))
        .frame(minHeight: 48)
        .handeCard(radius: Hande.radiusM)
        .padding(EdgeInsets(top: 8, leading: 16, bottom: 0, trailing: 16))
    }
}

/// 방이 하나도 없을 때: 점선 고리에 내 자리 하나 · 제목 · 한 줄 · 「불 피우기」. 받은 초대가 있으면 그 한 줄 대신 어디서 받는지 알린다.
struct EmptyRooms: View {
    let hasInvites: Bool
    let canCreate: Bool
    let onCreate: () -> Void
    @Environment(\.hande) private var p

    var body: some View {
        VStack(spacing: 8) {
            BigRingArt(seats: [.person], lit: false, size: 132)
            Text(Strings.campfireEmpty).font(.title3.weight(.bold)).foregroundStyle(p.text)
                .padding(.top, 12)
            if hasInvites {
                HStack(spacing: 10) {
                    Circle().fill(p.accentText).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(Strings.invitesInBellPlain).font(.subheadline).foregroundStyle(p.text)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .handeCard(radius: Hande.radiusM)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("rooms-empty-invites")
            } else {
                Text(Strings.emptyRoomsHint).font(.subheadline).foregroundStyle(p.text2)
            }
            Button(Strings.kindleRoom, action: onCreate)
                .buttonStyle(EmptyCreateStyle())
                .disabled(!canCreate)
                .padding(.top, 12)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 28)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("rooms-empty")
    }
}

private struct EmptyCreateStyle: ButtonStyle {
    @Environment(\.hande) private var p
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let face = p.buttonFace(.secondary, pressed: configuration.isPressed, enabled: enabled)
        let box = RoundedRectangle(cornerRadius: Hande.radiusM)
        return configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(face.text)
            .padding(.horizontal, 18)
            .frame(minHeight: 46)
            .background(box.fill(face.fill))
            .overlay(box.strokeBorder(face.stroke, style: face.strokeStyle))
            .contentShape(box)
    }
}
