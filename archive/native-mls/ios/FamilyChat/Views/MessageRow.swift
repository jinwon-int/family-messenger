// 대화의 한 줄(「A 둘레」, #1174). 위에서부터 보낸이 이름 → 말풍선(또는 보고서 카드) → 부른 에이전트 → 질문 카드 → 상태.
// 말한 이는 면의 색이 가른다: 에이전트는 파랑, 남은 짙은 면, 나는 크림색. 같은 사람이 이어 쓴 글은 이름을 되풀이하지 않고 가까이 붙는다.
// 시각은 말풍선 옆에 서고, 옆이 좁아지는 글(보고서 · 표 · 코드 · 질문 카드 · 아주 큰 글자)에서만 아래로 내려간다.
import SwiftUI
import FamilyMLSCore

struct MessageRow: View {
    let item: AppModel.TimelineItem
    let mine: Bool
    /// #405 시간 표시: 묶음의 마지막 행만 시각을 받는다(nil = 숨김).
    var time: Date? = nil
    /// 바로 앞 글에 이어 쓴 글(Core `MessageRuns`) — 이름 줄을 되풀이하지 않는다. 앞 글과의 사이는 방 화면이 좁힌다.
    var follows = false
    /// #405 P1: 에이전트 글이면 에이전트의 말풍선 · 보고서 카드 · 허락 카드로 그린다.
    var roster = AgentRoster(actors: [])
    /// #1077: 이름줄·카드의 보낸이 이름 규칙(`AppModel.personNames` — 사람은 릴레이 닉네임 → 기본 표 → actor). 닉네임 표가 바뀌면 이 값이
    /// 달라져 행이 다시 그려진다.
    var names: PersonNames = .builtIn
    /// 이 방에서 이름을 불러 말을 걸 수 있는 에이전트 — 내 글이 부른 이름에 표지를 붙인다.
    var callable: CalledAgents = .none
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
    /// 사진 묶음(오너 요청 2026-12-14, Core `PhotoAlbums`): 이 행이 묶음의 첫 사진이면 묶음 전체(2장 이상, 타임라인 순서) — 한자리에 미리보기.
    var album: [AppModel.TimelineItem] = []
    @Environment(\.hande) private var p
    @Environment(\.dynamicTypeSize) private var typeSize
    /// 부른 이름 앞 표지의 크기 — 본문 글자와 함께 커진다.
    @ScaledMetric(relativeTo: .callout) private var calledDot: CGFloat = 6.8
    /// #647(오너 요청 2026-11-01): 사진 옆 공유 아이콘의 공유 파일 — 사진(AttachmentBubble)이 준비되면 알려 준다.
    @State private var photoShareURL: URL?
    /// #683 2단계: 이 행에서 받아 온 미리보기 카드와 그 대상 링크(캐시에 이미 있으면 `shownPreview` 가 첫 프레임부터 그린다).
    /// #690: 사이트 목록이 도착하면 대상이 바뀔 수 있어 링크와 함께 둔다(다른 링크의 카드를 그리지 않게).
    @State private var linkPreview: LoadedLinkPreview?

    private var message: MessageRecord { item.record }
    private var fromAgent: Bool { !mine && roster.isAgent(message) }
    private var isAgentText: Bool { fromAgent && message.kind == .text }
    /// 답장 글이면 인용 머리를 뺀 내 글.
    private var visibleText: String { ReplyQuote.visibleText(message.body) }

    var body: some View {
        rowBody.modifier(SwipeToReply(reply: swipeReply))
    }

    @ViewBuilder private var rowBody: some View {
        if message.kind == .system {
            notice.messageCopyMenu(MessageCopy.text(of: message), select: selectText, reply: reply)
        } else if isAgentText, let request = AgentApproval.request(in: message.body) {
            ApprovalCard(name: participantName, request: request, state: approval ?? .closed, enabled: canAnswer, time: time) { allow in
                decide(request.number, allow)
            }
            // 열린 허락 요청도 「내 차례」다 — 카드가 화면 밖이면 도크가 부른다(차례가 아닌 카드의 보고는 `turnCardMoved` 가 버린다).
            .reportTurnCardSpan(turnSpan)
        } else if isAgentText, AgentApproval.resolution(in: message.body) != nil {
            // 처리 결과(「승인 #1: 허용했습니다.」)는 한 줄 — 위의 허락 카드가 이미 결과를 보여 준다.
            notice
        } else {
            column
        }
    }

    /// 말풍선이 아닌 가운데 한 줄.
    private var notice: some View {
        HStack(spacing: 8) {
            if isAgentText { SeatDot(agent: true, size: 8) }
            Text(message.body).font(.subheadline).multilineTextAlignment(.center)
            if let time { Text(Strings.messageTime(time)).font(.footnote).fixedSize() }
        }
        .foregroundStyle(p.text2)
        .frame(maxWidth: .infinity)
    }

    private var column: some View {
        VStack(alignment: mine ? .trailing : .leading, spacing: mine ? 4 : 5) {
            if !mine, !follows { SenderLine(speaker: speaker, name: speakerName) }
            if isReport {
                reportCard
            } else if hasBubble || !skills.isEmpty {
                bubbleLine
                    // 이어 쓴 글에도 누구의 글인지는 화면 낭독기에 읽힌다.
                    .overlay(alignment: .topLeading) {
                        if !mine, follows {
                            Color.clear.frame(width: 1, height: 1)
                                .accessibilityElement()
                                .accessibilityLabel(SenderLine.spoken(speaker, speakerName))
                        }
                    }
            }
            if !calledNames.isEmpty { CalledLine(names: calledNames) }
            questionCard
            footer
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    // MARK: 보낸이

    private var speaker: SenderLine.Speaker {
        if fromAgent { return .agent }
        return Strings.serviceNames[message.senderActor] == nil ? .person : .service
    }

    /// #1077 v1.1: 주인이 정한 봇 이름(주인 표에 있는 봇만) → 노드 닉네임.
    private var participantName: String { names.participant(device: message.senderDevice) }

    private var speakerName: String { Self.speakerName(message, roster: roster, names: names) }

    /// 말풍선 위의 이름. 사람은 기기 종류까지(#405 P2 — 「엄마 · 아이폰」).
    static func speakerName(_ message: MessageRecord, roster: AgentRoster, names: PersonNames) -> String {
        roster.isAgent(message) ? names.participant(device: message.senderDevice)
            : Strings.senderLabel(device: message.senderDevice, names: names)
    }

    // MARK: 말풍선

    /// 받은(저장된) 첨부 — 보내는 중인 첨부는 자리 그림이다.
    private var isMedia: Bool { message.kind.isFile && item.outgoing == nil }
    /// 이 행이 사진 묶음을 그린다.
    private var isAlbum: Bool { isMedia && album.count > 1 }
    /// 사진(내용 힌트가 image/*) — 옆에 공유 아이콘. 자리는 첫 프레임부터 둔다.
    /// 묶음은 옆 공유 아이콘을 두지 않는다(어느 사진인지 모호하다) — 전체 보기 창 · 전체 화면 보기에서 한 장씩 공유한다.
    private var isPhotoRow: Bool { isMedia && !isAlbum && AttachmentBubble.sharesBeside(message) }

    /// 내가 붙여 넣은 긴 보고서(오너 2026-12-07, 웹 `.me-report`): 칸을 다 쓰는 종이 면.
    private var isPaper: Bool {
        mine && message.kind == .text && AgentMarkdown.hasMarkdown(visibleText) && AgentMarkdown.isReport(visibleText)
    }

    private var face: BubbleFace {
        if message.kind == .undecryptable { return p.bubble(.unreadable(mine: mine)) }
        switch item.outgoing {
        case .failed?: return p.bubble(.failed)
        case .sending?, .queued?: return p.bubble(.waiting)
        case nil: return p.bubble(isPaper ? .paper : mine ? .mine : fromAgent ? .agent : .other)
        }
    }

    private var bubbleLine: some View {
        HStack(alignment: .bottom, spacing: 7) {
            if mine, !isPaper {
                // 사진 행은 공유 아이콘 자리(44pt)가 반대쪽 여백 몫을 한다 — 좁은 화면에서 사진이 더 줄지 않게.
                Spacer(minLength: isPhotoRow ? 0 : 28)
            }
            if mine, stampPlace == .beside { stamp.padding(.bottom, 3) }
            if isPhotoRow {
                PhotoShareRow(mine: mine, shareURL: photoShareURL) { attachment }
            } else if message.kind.isFile {
                attachment
            } else {
                textBubble
            }
            if !mine {
                if stampPlace == .beside { stamp.padding(.bottom, 3) }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder private var attachment: some View {
        if let state = item.outgoing {
            // 아직 저장소에 없는 첨부: 자리 그림(숫자 · % 없음).
            OutgoingAttachmentPlaceholder(state: state, photo: AttachmentFormat.isImage(mime: message.body))
        } else if isAlbum {
            PhotoAlbumBubble(items: album, onLoaded: onAttachmentLoaded)
        } else {
            // 분리 첨부(#499): attachment 칸은 설명자(키) — 말풍선이 blob 을 받아 열고, 설명자는 화면·공유에 쓰지 않는다.
            AttachmentBubble(item: item, face: face, onLoaded: onAttachmentLoaded, onShareURL: { photoShareURL = $0 })
        }
    }

    @ViewBuilder private var textBubble: some View {
        if message.kind == .undecryptable {
            Text(Strings.undecryptable).modifier(BubbleBox(face: face))
        } else if fromAgent {
            agentBubble
        } else {
            VStack(alignment: .leading, spacing: 9) {
                writtenText
                linkPreviewCard
            }
            .frame(maxWidth: isPaper ? .infinity : nil, alignment: .leading)
            .environment(\.calledInk, calledInk)
            .modifier(BubbleBox(face: face))
            .messageCopyMenu(MessageCopy.text(of: message), select: selectText, reply: reply)
            // #683 2단계: 말풍선이 보일 때 미리보기를 묻는다(lazy). 대상이 없으면 바로 끝난다.
            .task(id: previewTarget) { await loadPreview() }
        }
    }

    /// 에이전트의 짧은 글. 직접 답변 카드가 열려 있으면 본문의 「직접 답변」 줄은 카드로 옮긴다(복사할 글은 그대로) — 남는 글이 없으면 말풍선도 없다.
    @ViewBuilder private var agentBubble: some View {
        if hasBubble {
            VStack(alignment: .leading, spacing: 12) {
                MarkdownBlocksView(blocks: agentBlocks)
                if !skills.isEmpty { SkillChipsRow(skills: skills) }
            }
            .modifier(BubbleBox(face: face))
            // #834: 복사·답장 글에는 스킬 줄을 넣지 않는다.
            .messageCopyMenu(agentCopyText, select: selectText, reply: reply)
        } else {
            SkillChipsRow(skills: skills)
        }
    }

    /// #834: 답이 쓴 스킬 이름.
    private var skills: [String] { isAgentText ? AgentSkills.split(message.body).skills : [] }

    private var agentBlocks: [AgentMarkdown.Block] {
        let blocks = AgentMarkdown.parse(AgentSkills.split(message.body).body)
        return askTurn == nil ? blocks : AgentMarkdown.withoutAsk(blocks)
    }

    private var agentCopyText: String? { MessageCopy.text(of: message).map { AgentSkills.split($0).body } }

    /// 말풍선을 그리는가 — 본문이 직접 답변 카드로 다 옮겨 간 에이전트 글에는 없다.
    private var hasBubble: Bool { !isAgentText || askTurn == nil || !agentBlocks.isEmpty }

    /// 사람과 알림 봇의 글.
    @ViewBuilder private var writtenText: some View {
        if Strings.serviceNames[message.senderActor] != nil {
            // 서비스 봇(알림 전용): 허용 링크(인스타그램 + 사이트 목록 호스트, #1162 open 모드면 평범한 호스트 이름 아무거나)를 누를 수 있게.
            Text(ServiceLinks.attributed(message.body, hosts: ServiceLinks.serviceHosts(previewSites), open: previewSites.isOpen,
                                         alertRefs: message.senderActor == AlertRefs.fleetActor))
        } else if let parsed = ReplyQuote.parse(message.body) {
            // 답장 글(2026-11-09): 인용 상자(원문 요약) + 내 글.
            VStack(alignment: .leading, spacing: 8) {
                ReplyQuoteBox(parsed: parsed, open: openReplyTarget)
                personText(parsed.text)
            }
        } else {
            personText(message.body)
        }
    }

    /// 사람 말풍선 글. 서식 글(에이전트 보고서를 전달·붙여넣은 글 등 — `AgentMarkdown.hasMarkdown`)은 에이전트 글과 같은 블록 · 같은 링크
    /// 규칙으로, 평범한 글은 한 덩어리 평문으로. 링크는 둘 다 http·https 주소면 어떤 호스트든(#1033 오너 2026-12-11 — #1162 open 모드의
    /// 링크 규칙보다 넓어 open 이어도 그대로). 미리보기 카드는 `previewTarget`(사이트 목록 안, open 모드면 첫 링크) 그대로.
    @ViewBuilder private func personText(_ text: String) -> some View {
        if AgentMarkdown.hasMarkdown(text) {
            MarkdownBlocksView(blocks: AgentMarkdown.parse(text))
        } else if let ink = calledInk, !callable.matches(in: text).isEmpty {
            // 이름 앞의 표지는 그림이라 읽을 글에서 뺀다.
            ink.text(ServiceLinks.anyAttributed(text)).accessibilityLabel(text)
        } else {
            Text(ServiceLinks.anyAttributed(text))
        }
    }

    // MARK: 부른 에이전트

    private var calledNames: [String] { mine && message.kind == .text ? callable.names(in: visibleText) : [] }

    /// 부른 이름의 색. 크림색 말풍선 위의 짝(`mentionText`)은 빈 면과 종이 면에서는 읽히지 않는다.
    private var calledInk: CalledInk? {
        guard mine, message.kind == .text, !callable.isEmpty else { return nil }
        let onMine = face.tone == .mine
        return CalledInk(agents: callable, name: onMine ? p.mentionText : p.agentText, mark: onMine ? p.mentionMark : p.agent,
                         diamond: p.isDay, size: calledDot)
    }

    // MARK: 보고서 카드

    /// #954: 에이전트의 긴 답(제목·표·코드 또는 12줄 초과) — 사람의 글은 말풍선 그대로다.
    private var isAgentReport: Bool { isAgentText && AgentMarkdown.isReport(AgentSkills.split(message.body).body) }

    /// 플릿 알림 보고서(#998, ALERT-REFS-V1 §3 — 웹 `ui.js` `fleetReport`): 플릿 알림 봇 글 중 노드 알림(`[노드] #번호` 머리)은 길이와 상관없이,
    /// 릴레이가 만든 글은 긴 것(다이제스트)만 보고서 카드. 회신 확인 · 재통지와 다른 서비스 봇(카드 · 번개장터 · 인스타)은 말풍선 그대로.
    /// #1029: 이 판정과 `isAgentReport` 를 바꾸면 Core `ReportFold.isReportCard`(지난 보고서 기본 접힘)도 같이 바꾼다.
    private var isFleetReport: Bool {
        message.kind == .text && message.senderActor == AlertRefs.fleetActor
            && (AlertRefs.isNodeAlert(message.body) || AgentMarkdown.isReport(message.body))
    }

    private var isReport: Bool { isAgentReport || isFleetReport }

    @ViewBuilder private var reportCard: some View {
        if isAgentReport {
            AgentReportCard(text: AgentSkills.split(message.body).body, skills: skills, time: time, collapsed: reportCollapsed,
                            copyText: agentCopyText, copied: copied, hideAsk: askTurn != nil) { EmptyView() }
                .messageCopyMenu(agentCopyText, select: selectText, reply: reply)
        } else {
            // 플릿 알림(#998): 본문은 서비스 봇 말풍선과 같은 평문(허용 링크 · `#번호` 이동) — 마크다운으로 풀지 않는다.
            // 「복사」·「공유」는 끝의 ok/hold 선택지 블록을 뗀 글(`AlertRefs.shareText`) — 그 답은 플릿 알림 방에서만 뜻이 있다.
            let shareText = AlertRefs.shareText(message.body)
            AgentReportCard(text: shareText, time: time, collapsed: reportCollapsed, copyText: shareText, copied: copied,
                            plain: ServiceLinks.attributed(message.body, hosts: ServiceLinks.serviceHosts(previewSites),
                                                           open: previewSites.isOpen, alertRefs: true)) { linkPreviewCard }
                .messageCopyMenu(shareText, select: selectText, reply: reply)
                .task(id: previewTarget) { await loadPreview() }
        }
    }

    // MARK: 질문 카드

    /// 「내 차례」 카드(선택지 · 직접 답변)의 활성 — 방이 준비됐고, 보내는 중(「보내기」·「답변 안 함」)이 아니고, 꺼진 자리가 아니다.
    /// 「보내기」와 「답변 안 함」은 이 값 하나로 같이 잠긴다(#1009, 규격 §9.2).
    private var turnEnabled: Bool { canAnswer && !choiceSending && !turnHalted }

    /// 선택지(open = 「내 차례」 카드, answered · dismissed = 한 줄, closed 는 말풍선만) 또는 직접 답변. 서비스 봇의 카드(#713, 플릿 알림 ok/hold)는
    /// 「알림 확인」 머리다 — `choiceCard` 와 `askTurn` 은 에이전트 · 서비스 봇 글에만 계산된다.
    @ViewBuilder private var questionCard: some View {
        if mine {
            EmptyView()
        } else if let card = shownChoice {
            AgentChoicesCard(choices: card.choices, state: card.state, enabled: turnEnabled,
                             selected: choiceSelected, send: choose,
                             sending: choiceSending, asker: participantName, service: !fromAgent, elsewhere: choiceElsewhere,
                             dismiss: dismissQuestion, number: questionNumber)
                .reportTurnCardSpan(card.state == .open ? turnSpan : nil)
        } else if let question = askTurn {
            AgentAskCard(question: question, asker: participantName, service: !fromAgent, enabled: turnEnabled, dismiss: dismissQuestion,
                         write: { writeAnswer(question) }, number: questionNumber)
                .reportTurnCardSpan(turnSpan)
        }
    }

    private var shownChoice: AgentChoices.Card? { choiceCard.flatMap { $0.state == .closed ? nil : $0 } }

    // MARK: 시각과 보낸 상태

    private enum StampPlace { case beside, below, hidden }

    private var stampPlace: StampPlace {
        if isReport { return reportCollapsed.wrappedValue ? .hidden : .below }   // 접힌 보고서는 그 줄 안에 시각이 있다
        switch item.outgoing {
        case .queued?, .failed?: return .hidden   // 아래 상태 줄이 말한다
        case .sending?, nil: break
        }
        let crowded = typeSize.isAccessibilitySize || !hasBubble || isPaper || hasWideBlock || (!mine && (shownChoice != nil || askTurn != nil))
        return crowded ? .below : .beside
    }

    /// 사람이 붙여 넣은 글의 표 · 코드 — 옆에 시각까지 두면 좁다.
    private var hasWideBlock: Bool {
        guard message.kind == .text, !fromAgent, AgentMarkdown.hasMarkdown(visibleText) else { return false }
        return AgentMarkdown.parse(visibleText).contains { block in
            switch block {
            case .table, .code: return true
            default: return false
            }
        }
    }

    /// 시각. 보내는 중이면 그 자리에 그 말만.
    @ViewBuilder private var stamp: some View {
        let text: String? = item.outgoing == .sending ? Strings.outgoingSending : time.map { Strings.messageTime($0) }
        if let text { Text(text).font(.footnote).foregroundStyle(p.text2).fixedSize() }
    }

    /// 말풍선 아래: 옆에 두지 못한 시각, 또는 아직 가지 못한 글의 상태와 할 수 있는 일.
    @ViewBuilder private var footer: some View {
        switch item.outgoing {
        case .queued?:
            unsent { Text(Strings.outgoingQueued).foregroundStyle(p.text2) } actions: { discardButton }
        case .failed(let reason)?:
            unsent {
                Text(Strings.outgoingFailed).fontWeight(.bold).foregroundStyle(p.warnText)
                if let time { Text(Strings.messageTime(time)).foregroundStyle(p.text2) }
            } actions: {
                Button(Strings.outgoingRetry, action: retry).accessibilityIdentifier("outgoing-retry")
                discardButton
            }
            .accessibilityHint(reason)
        case .sending?, nil:
            if stampPlace == .below { stamp.padding(.horizontal, 4) }
        }
    }

    private var discardButton: some View {
        Button(Strings.outgoingDiscard, action: discard).accessibilityIdentifier("outgoing-discard")
    }

    /// 상태와 단추를 한 줄에. 큰 글자에서 넘치면 단추가 아래로 내려간다.
    private func unsent<Status: View, Actions: View>(@ViewBuilder _ status: () -> Status, @ViewBuilder actions: () -> Actions) -> some View {
        let words = HStack(spacing: 6) { status() }.font(.footnote)
        let buttons = HStack(spacing: 8) { actions() }.buttonStyle(RowButtonStyle())
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { words; buttons }
            VStack(alignment: .trailing, spacing: 6) { words; buttons }
        }
        .padding(.top, 2)
    }

    // MARK: 밀어서 답장

    /// 밀어서 답장(오너 2026-11-09): 꾹 누르기 「답장」이 있는 말풍선·에이전트 카드만. 승인 카드·처리 결과 한 줄은 메뉴가 없어 제외.
    /// 옆으로 미는 블록(코드·표)이 든 카드도 붙인다 — 그 블록 위에서 시작한 끌기만 블록 스크롤 몫으로 둔다(#737, `SwipeToReply`).
    private var swipeReply: (() -> Void)? {
        guard let reply, MessageCopy.text(of: message) != nil else { return nil }
        if isAgentText {
            guard AgentApproval.request(in: message.body) == nil, AgentApproval.resolution(in: message.body) == nil else { return nil }
        }
        return reply
    }

    // MARK: 링크 미리보기

    /// 미리보기 대상(#690 계약 v2): 저장된 사람·서비스 봇 글 말풍선 링크 중 preview 사이트의 첫 링크(`ServiceLinks.previewTarget`,
    /// 폴백 목록이면 v1 x status 규칙, #1162 open 모드면 평범한 호스트 이름의 첫 https 링크). 에이전트 글에는 미리보기가 없다.
    /// 보내는 중·실패한 내 글은 저장된 뒤에.
    private var previewTarget: URL? {
        guard message.kind == .text, item.outgoing == nil, !fromAgent else { return nil }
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

    /// 링크 미리보기는 말풍선 안 맨 아래에 든다(상자는 한 겹).
    @ViewBuilder private var linkPreviewCard: some View {
        if let target = previewTarget, let card = shownPreview { LinkPreviewCard(url: target, card: card) }
    }
}
