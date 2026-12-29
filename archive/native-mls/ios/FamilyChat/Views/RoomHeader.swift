// 방 화면의 머리(「A 둘레」, #1174): 가운데에 방 이름과 부제를 한 묶음으로 두고, 누르면 멤버와 초대가 열린다. 왼쪽은 뒤로, 오른쪽은
// 「내 마지막 말」과 ⋯ 둘. 대화 목록처럼 머리를 스스로 그린다(#1257) — 시스템 바는 iOS 26 에서 높이 54 에 뒤로 단추가 44 유리 원이고 둘 다
// 줄일 수 없다. 바를 숨기면 꺼지는 「밀어서 뒤로」는 `PopSwipeKeeper` 가 되살린다.
import SwiftUI
import FamilyMLSCore

/// 머리 한 줄. 높이는 누르는 자리의 최소인 44 다.
struct RoomHead<Title: View, Tools: View>: View {
    /// 다른 방에서 답을 기다리는 질문 수. 0 이면 뒤로 단추만 보인다.
    var waiting = 0
    let back: () -> Void
    @ViewBuilder let title: () -> Title
    @ViewBuilder let tools: () -> Tools
    @Environment(\.hande) private var p

    var body: some View {
        RoomHeadLayout {
            Button(action: back) {
                HStack(spacing: 0) {
                    HandeLineIcon(.back, size: 24).frame(width: 44)
                    if waiting > 0 { TurnPill(text: Strings.roomWaitingCount(waiting), testID: "room-waiting").padding(.trailing, 6) }
                }
            }
            .buttonStyle(HandeToolStyle(wide: true))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityLabel(Strings.roomBack(waiting: waiting))
            .accessibilityShowsLargeContentViewer { Text(Strings.roomBack(waiting: waiting)) }
            .accessibilityIdentifier("room-back")
            title()
            tools()
        }
        .padding(.horizontal, 6)
        .background(p.headBg.ignoresSafeArea(edges: [.top, .horizontal]))
    }
}

/// 왼쪽 단추 · 이름 · 오른쪽 단추. 이름은 화면 가운데에 두고, 길어서 단추에 닿으면 닿지 않을 만큼만 비킨다. 그래도 모자라면 말줄임한다.
struct RoomHeadLayout: Layout {
    static let minHeight: CGFloat = 44
    /// 이름과 단추 사이.
    static let gap: CGFloat = 6

    /// 이름의 왼쪽 끝과 너비.
    static func title(ideal: CGFloat, width: CGFloat, leading: CGFloat, trailing: CGFloat) -> (x: CGFloat, width: CGFloat) {
        let from = leading + gap, to = max(from, width - trailing - gap)
        let shown = min(ideal, to - from)
        return (min(max((width - shown) / 2, from), to - shown), shown)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let natural = sizes.reduce(0) { $0 + $1.width } + Self.gap * 2
        return CGSize(width: proposal.width ?? natural, height: sizes.reduce(Self.minHeight) { max($0, $1.height) })
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let name = Self.title(ideal: sizes[1].width, width: bounds.width, leading: sizes[0].width, trailing: sizes[2].width)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(sizes[0]))
        subviews[1].place(at: CGPoint(x: bounds.minX + name.x, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: name.width, height: sizes[1].height))
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: ProposedViewSize(sizes[2]))
    }
}

/// 머리 가운데의 이름과 부제. 이름은 화면 가운데에 둔다(오너 2026-11-19). 상태 표지는 목록에만 있다(#1240).
struct RoomTitle: View {
    let name: String
    /// 아직 모르거나 없으면 nil.
    let subtitle: String?
    let kind: RoomBoard.Kind
    let action: () -> Void
    @Environment(\.hande) private var p
    @Environment(\.dynamicTypeSize) private var typeSize

    /// 글자를 키우면 두 줄이 머리 높이(44)에 들어가지 않는다 — 부제를 숨기고 이름을 남긴다.
    private var twoLines: Bool { typeSize <= .xLarge }

    /// 에이전트와 둘이 쓰는 방은 이름만 둔다. 다른 방은 부제를 아직 몰라도 자리를 비워 둔다 — 알게 될 때 이름이 위로 밀리지 않는다.
    private var line: String? { subtitle ?? (kind == .agent ? nil : " ") }

    private var spoken: String { [name, subtitle].compactMap { $0 }.joined(separator: ", ") }

    /// 이름 아래 한 줄(웹 `roomSubtitle`): 멈춤 · 닫힘 → 「알림만 오는 방」 → 「멤버 N」. 에이전트와 둘이 쓰는 방에는 없다(#1240). 명단을 읽기 전(`members` 가 nil)에는 수를 모른다.
    static func subtitle(halted: String?, kind: RoomBoard.Kind, members: Int?) -> String? {
        if let halted { return halted == SyncHaltReason.roomClosed ? Strings.roomClosedSubtitle : Strings.roomHaltedSubtitle }
        switch kind {
        case .service: return Strings.roomKindService
        case .agent: return nil
        case .person: return members.map { Strings.roomMembers($0) }
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(name).font(.callout.weight(.bold)).foregroundStyle(p.text)
                if twoLines, let line { Text(line).font(.footnote).foregroundStyle(p.text2) }
            }
            .lineLimit(1)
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

/// 이름 묶음의 누르는 자리(높이 44). 누르는 동안만 면을 깐다. 면의 양옆 6은 넓이로 알리지 않는다 — 넓을수록 긴 이름이 일찍 비킨다.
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

/// 머리 오른쪽의 단추. 여기가 길어지면 이름이 가운데에서 밀리므로 둘까지만 둔다.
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
            // 메뉴도 옆 단추와 같은 모양(44)으로 둔다.
            .menuStyle(.button)
            .buttonStyle(HandeToolStyle(color: p.text2))
            .accessibilityLabel(Strings.roomMore)
            .accessibilityShowsLargeContentViewer { Text(Strings.roomMore) }
            .accessibilityIdentifier("room-more")
        }
    }
}
