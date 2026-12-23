// 방 화면의 머리(「A 둘레」, #1174): 둘레 표지 · 방 이름 · 부제를 한 묶음으로 두고, 누르면 멤버와 초대가 열린다. 오른쪽은 「내 마지막 말」과 ⋯ 둘.
// 바와 뒤로 단추는 시스템 것을 그대로 쓴다 — 바를 숨기고 직접 그리면 화면 가장자리를 밀어 뒤로 가는 동작이 꺼진다.
import SwiftUI
import FamilyMLSCore

/// 바 가운데의 표지 · 이름 · 부제. 이름은 화면 가운데에 둔다(오너 2026-11-19).
struct RoomTitle: View {
    let name: String
    /// 아직 모르면 nil — 자리만 비워 둔다. 알게 될 때 이름이 위로 밀리지 않는다.
    let subtitle: String?
    let kind: RoomBoard.Kind
    let seats: [RoomRing.Seat]
    /// 목록의 이 방과 같은 상태(#1233). 열어 둔 방은 읽은 것이다.
    let mark: RoomBoard.Mark
    /// 멈춘 방 · 닫힌 방.
    let out: Bool
    let action: () -> Void
    @Environment(\.hande) private var p
    @Environment(\.dynamicTypeSize) private var typeSize

    /// 시스템 바는 높이가 정해져 있어 글자를 키우면 두 줄이 들어가지 않는다 — 부제를 숨기고 이름을 남긴다.
    private var twoLines: Bool { typeSize <= .xLarge }

    private var spoken: String { [name, subtitle].compactMap { $0 }.joined(separator: ", ") }

    /// 이름 아래 한 줄(웹 `roomSubtitle`): 멈춤 · 닫힘 → 방의 종류 → 「멤버 N」. 명단을 읽기 전(`members` 가 nil)에는 수를 모른다.
    static func subtitle(halted: String?, kind: RoomBoard.Kind, members: Int?) -> String? {
        if let halted { return halted == SyncHaltReason.roomClosed ? Strings.roomClosedSubtitle : Strings.roomHaltedSubtitle }
        switch kind {
        case .service: return Strings.roomKindService
        case .agent: return Strings.roomKindAgent
        case .person: return members.map { Strings.roomMembers($0) }
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                RoomRingMark(kind: kind, seats: seats, mark: mark, out: out, size: 34)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.callout.weight(.bold)).foregroundStyle(p.text)
                    if twoLines { Text(subtitle ?? " ").font(.footnote).foregroundStyle(p.text2) }
                }
                .lineLimit(1)
            }
        }
        .buttonStyle(RoomTitleStyle())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel(spoken)
        .accessibilityHint(Strings.membersInvite)
        .accessibilityAddTraits(.isHeader)
        .accessibilityShowsLargeContentViewer { Text(spoken) }
        .accessibilityIdentifier("room-title")
    }
}

/// 이름 묶음의 누르는 자리(높이 44). 누르는 동안만 면을 깐다. 면의 양옆 6은 막대에 넓이로 알리지 않는다 — 넓을수록 이름이 가운데에서 밀린다.
private struct RoomTitleStyle: ButtonStyle {
    @Environment(\.hande) private var p
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 6)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: Hande.radiusS).fill(configuration.isPressed ? p.press : Color.clear))
            .contentShape(Rectangle())
            .padding(.horizontal, -6)
    }
}

extension ToolbarContent {
    /// iOS 26 은 막대에 놓은 것마다 유리판을 깐다 — 이 디자인의 단추에는 없는 면이라 끈다. 뒤로 단추의 유리는 시스템 것이라 그대로다.
    @ToolbarContentBuilder func withoutGlass() -> some ToolbarContent {
        if #available(iOS 26.0, *) { sharedBackgroundVisibility(.hidden) } else { self }
    }
}

/// 바 오른쪽의 단추. 여기가 길어지면 이름이 가운데에서 밀리므로 둘까지만 둔다.
struct RoomTools: View {
    /// 「내 마지막 말」이 내려와 있는가. 이 방에 내가 한 말이 없으면 nil(단추 없음).
    let lastSentShown: Bool?
    /// 이 방의 알림이 꺼져 있는가. 모르면(옛 릴레이) nil(항목 없음).
    let muted: Bool?
    let toggleLastSent: () -> Void
    let toggleMute: () -> Void
    let openMembers: () -> Void
    @Environment(\.hande) private var p

    var body: some View {
        HStack(spacing: 0) {
            if let lastSentShown {
                Button(action: toggleLastSent) { HandeLineIcon(.lastSaid) }
                    .buttonStyle(HandeToolStyle(color: lastSentShown ? p.accentText : p.text2))
                    .accessibilityLabel(lastSentShown ? Strings.lastSentHide : Strings.lastSentShow)
                    .accessibilityShowsLargeContentViewer { Text(Strings.lastSentLabel) }
                    .accessibilityIdentifier("room-last-sent")
            }
            Menu {
                // 방별 알림(server/mute.go): 같은 사람의 모든 기기에 적용된다.
                if let muted {
                    Button(action: toggleMute) { Label(muted ? Strings.unmuteButton : Strings.muteButton, systemImage: muted ? "bell" : "bell.slash") }
                        .accessibilityIdentifier("room-mute")
                }
                Button(action: openMembers) { Label(Strings.membersInvite, systemImage: "person.2") }
            } label: {
                HandeLineIcon(.more)
            }
            // 막대에 놓은 메뉴는 시스템 단추 모양의 양옆 여백을 더 받는다 — 옆 단추와 같은 모양을 주어 44로 둔다.
            .menuStyle(.button)
            .buttonStyle(HandeToolStyle(color: p.text2))
            .accessibilityLabel(Strings.roomMore)
            .accessibilityShowsLargeContentViewer { Text(Strings.roomMore) }
            .accessibilityIdentifier("room-more")
        }
    }
}
