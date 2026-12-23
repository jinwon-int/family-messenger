// §12-E 초대: 상대 기기의 키 패키지를 소비해 Add commit + Welcome 을 올린다(`AppModel.invite`, relay-app `초대`와 같은 순서).
// 상대가 먼저 이 방에 '참여 요청'(키 패키지 게시)을 해 두어야 한다 — 없으면 원인과 다음 행동을 안내한다.
import SwiftUI
import FamilyMLSCore

/// 기기 ID 규칙(릴레이 `validIdentifier`): 영문·숫자·`-`·`_`, 1~64자.
enum DeviceName {
    static func isValid(_ id: String) -> Bool {
        guard (1...64).contains(id.count) else { return false }
        return id.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_"
        }
    }
}

/// 멤버 한 명: 사람은 기기 ID 앞부분(actor)으로, 에이전트는 노드로 묶는다. 방 머리의 「멤버 N」과 같은 규칙이다(Core `RoomRoster`).
struct RoomPerson: Equatable, Identifiable {
    let id: String
    let name: String
    let devices: [DeviceID]
    let isMe: Bool
    let isAgent: Bool
}

enum RoomMemberList {
    /// 명단(기기 ID) → 멤버. 순서: 나 → 가족(이름순) → 에이전트(이름순). 한 멤버의 기기는 명단 순서 그대로.
    static func people(roster: [DeviceID], myDevice: DeviceID, agentActors: Set<String>,
                       name: (DeviceID) -> String) -> [RoomPerson] {
        let myActor = MessageRecord.actor(of: myDevice)
        var seen: Set<DeviceID> = []
        let devices = roster.filter { seen.insert($0).inserted }
        let rows = RoomRoster(devices: devices, agents: AgentRoster(actors: agentActors), serviceActors: []).participants.map { member in
            let first = member.devices.first ?? member.key
            return RoomPerson(id: member.isAgent ? first : member.key, name: name(first), devices: member.devices,
                              isMe: !member.isAgent && !myDevice.isEmpty && member.key == myActor, isAgent: member.isAgent)
        }
        func rank(_ p: RoomPerson) -> Int { p.isMe ? 0 : (p.isAgent ? 2 : 1) }
        return rows.sorted { a, b in rank(a) != rank(b) ? rank(a) < rank(b) : a.name < b.name }
    }
}

/// 멤버와 초대. 누가 있는지가 먼저, 초대 칸이 그 아래다(오너 2026-11-19).
struct InviteView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.hande) private var p
    let room: RoomID
    @State private var target = ""
    @State private var busy = false
    @State private var message: (text: String, failed: Bool)?
    /// 이 방의 멤버(nil = 명단을 아직 읽지 못함). 시트가 뜰 때와 초대한 뒤 다시 읽는다.
    @State private var people: [RoomPerson]?

    private var trimmed: String { target.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HandeSheet(title: Strings.membersTitle(model.personNames.roomLabel(room))) {
            Group {
                if let people, !people.isEmpty {
                    SheetCard { ForEach(people) { memberRow($0) } }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(Strings.membersLabel)
                } else {
                    SheetHint(Strings.membersUnavailable)
                }
            }
            .accessibilityIdentifier("invite-members")
            SheetField(label: Strings.inviteField, placeholder: Strings.invitePlaceholder, text: $target, hint: Strings.inviteHint, testID: "invite-device")
                .disabled(busy)
        } foot: {
            SheetFoot {
                if let message { SheetMessage(text: message.text, failed: message.failed) }
                Button(busy ? Strings.inviteBusy : Strings.inviteButton) { Task { await invite() } }
                    .buttonStyle(.sheet(.primary))
                    .disabled(busy || trimmed.isEmpty || !model.canRequestJoin)
                    .accessibilityIdentifier("invite-submit")
            }
        }
        .onAppear(perform: loadPeople)
        // #1077: 시트가 열린 사이 닉네임 표가 바뀌면(GET·내 저장) 명단 이름도 다시.
        .onChange(of: model.nicknames) { _ in loadPeople() }
        .onChange(of: model.nicknameOwners) { _ in loadPeople() }   // v1.1: 봇 주인 표만 바뀌어도(봇 이름)
    }

    private func loadPeople() {
        guard let roster = model.roomRoster(room) else { people = nil; return }
        let names = model.personNames   // #1077: 사람은 릴레이 닉네임 → 기본 표 → actor
        people = RoomMemberList.people(roster: roster, myDevice: model.deviceId, agentActors: model.agentRoster.actors,
                                       name: { names.participant(device: $0) })
    }

    /// 멤버 한 명과 그 아래 기기들.
    private func memberRow(_ person: RoomPerson) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetWho(agent: person.isAgent, name: person.name, note: person.isMe ? Strings.memberMe : nil).frame(minHeight: 28)
            ForEach(person.devices, id: \.self) { deviceRow($0) }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheetRule()
    }

    /// 기기 한 줄: 종류(모르면 없음)와 기기 이름. 누를 것이 없는 줄이라 웹(44)보다 낮다.
    private func deviceRow(_ device: DeviceID) -> some View {
        let code = Text(verbatim: device).font(.system(.footnote, design: .monospaced)).foregroundColor(p.text2)
        return HStack(spacing: 10) {
            Group {
                if let kind = DeviceKindName.of(device) { Text(kind + " ") + code } else { code }
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            if device == model.deviceId { SheetPill(text: Strings.thisDevicePill) }
        }
        .frame(minHeight: 32)
        .padding(.leading, 18)
        .accessibilityElement(children: .combine)
    }

    private func invite() async {
        guard DeviceName.isValid(trimmed) else { message = (Strings.deviceIdInvalid, true); return }
        guard trimmed != model.deviceId else { message = (Strings.inviteSelf, true); return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            try await model.invite(room: room, target: trimmed)
            message = (Strings.inviteDone(trimmed), false)
            await model.refresh()
            loadPeople()
        } catch {
            message = (Strings.membershipFailure(error), true)
        }
    }
}
