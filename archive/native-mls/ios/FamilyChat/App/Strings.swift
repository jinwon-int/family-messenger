// 사용자 문구 단일 출처(web/app `strings.js` 규칙 승계). 추출·동기화는 후속(#271 §9).
import Foundation
import FamilyMLSCore

enum Strings {
    static let appName = "한데"
    static let starting = "불을 피우는 중…"
    static let fatalTitle = "앱을 시작할 수 없습니다"
    static let decryptFormatMismatch = "암호화 모듈 버전이 맞지 않습니다(decrypt format). 앱을 업데이트해 주세요."
    static let identityRoom = "_identity"
    static let relayNotConfigured = "서버 주소가 설정되지 않았습니다. 설정에서 서버를 다시 선택해 주세요."
    static let sessionExpired = "로그인 세션이 만료되었습니다. 다시 로그인해 주세요."
    static func storageUnavailable(_ detail: String) -> String {
        "이 기기에 저장된 대화를 열지 못했습니다. 앱을 완전히 종료했다가 다시 열어도 같으면 아래 내용을 운영자에게 보내 주세요.\n\n원인: \(detail)"
    }

    // 서버 선택(#584 PR 2) — AppModel 이 쓰는 탐색 실패 문구는 여기(NSE·Linux 스모크 공유 파일), 화면 문구는 Strings+Server.swift
    static func serverDiscoveryFailure(_ failure: ServerDiscoveryFailure) -> String {
        switch failure {
        case .invalidInput:
            return "서버 주소 형식이 맞지 않습니다. 도메인(예: example.com)이나 https:// 주소를 입력하세요."
        case .insecure(let host):
            return "\(host) 은(는) 암호화되지 않은 http 주소입니다. https 주소만 쓸 수 있습니다."
        case .notFound(let host):
            return "\(host) 에서 한데 서버를 찾지 못했습니다. 주소를 확인하거나 운영자에게 서버 주소를 물어보세요."
        case .healthFailed(let baseURL, let detail):
            return "서버 정보는 찾았지만 \(baseURL.absoluteString) 서버가 응답하지 않습니다(\(detail)). 잠시 뒤 다시 시도해 주세요."
        case .tooOld(let minimum, let current):
            return "이 서버는 앱 \(minimum) 이상이 필요합니다(지금 \(current)). 앱을 업데이트해 주세요."
        case .network:
            return "서버에 닿지 않습니다. 네트워크 연결을 확인해 주세요."
        }
    }

    // 사용자 이름(actor) — 첫 실행 1회
    static let actorTitle = "이 기기 사용자"
    static let actorField = "이름(영문 소문자)"
    static let actorHint = "한데는 가족 운영자가 구성원을 등록하는 비공개 메신저라 이름도 운영자가 정해 줍니다. 운영자가 정해 준 영문 이름을 입력하세요(예: mom, dad, jiyu). 소문자로 시작하는 영문 소문자·숫자 2~16자입니다. 기기 이름은 이 영문 이름으로 시작하며, 한 번 정하면 바꿀 수 없습니다(바꾸려면 앱을 지우고 새 기기로 다시 등록)."
    static let actorButton = "확인"
    static let actorInvalid = "이름이 맞지 않습니다. 영문 소문자로 시작해 소문자와 숫자로 2~16자까지 적습니다(하이픈·공백 불가)."

    // 로그인(§12-C A, LoginView · AppLogin.swift)
    static let loginTitle = "가족 로그인"
    static let loginGoogle = "Google 계정으로 로그인"
    static let loginHint = "한데에는 회원가입이 없습니다. 가족 운영자가 자기 서버에 허용해 둔 Google 계정으로 로그인합니다(운영자 서버의 접근 제어). 로그인 창은 iPhone 의 Safari 가 열고, 비밀번호는 앱에 전달되지 않습니다. 로그인이 끝나면 이 앱으로 자동으로 돌아옵니다."
    static func loginFailed(_ reason: String) -> String { "로그인하지 못했습니다: \(reason)" }
    static let loginManualTitle = "직접 입력(운영자용)"
    static let loginManualHint = "PC 브라우저의 세션 값(CF_Authorization)을 붙여넣는 운영자용 방법입니다. 가족은 위의 로그인 버튼을 쓰세요."
    static let loginField = "세션 값"
    static let loginButton = "연결"

    // 등록
    static let enrollTitle = "이 기기 등록"
    static let enrollBody = "아래 지문과 등록 정보를 가족 운영자에게 보내면 운영자가 이 기기를 등록합니다. 이미 쓰는 기기가 있으면 그 기기의 「새 기기 승인」에서 지문을 맞춰 보고 승인합니다."
    static let fingerprintLabel = "이 기기의 지문"
    static let shareRegistration = "등록 정보 공유"
    static let enrolledButton = "등록 확인"
    static let waitingOperator = "운영자 등록 대기 중 (403 device_subject_mismatch)"

    // 새 기기 셀프서비스(#574 PR 3) — AppModel 이 쓰는 문구는 여기(NSE·Linux 스모크 공유 파일), 화면 전용은 Strings+Devices.swift
    /// 형제 기기 승인 뒤 한 줄 안내(`notice`).
    static func candidateApproved(_ device: String) -> String { "\(device) 기기를 승인했습니다. 이 기기가 참여한 대화방에 자동으로 초대합니다." }
    /// 형제 기기를 어느 방에 초대했다(`notice`).
    static func siblingInvited(_ device: String, _ room: String) -> String { "\(device) 기기를 「\(roomLabel(room))」에 초대했습니다." }
    /// 🔔 알림: 진행 없이 하루(`SelfService.siblingInviteTTL`) 동안 새 기기의 로비 키가 없어 초대를 포기했다.
    static func siblingGaveUp(_ device: String, _ rooms: [String]) -> String {
        "\(device) 기기를 \(rooms.map(roomLabel).joined(separator: ", ")) 대화방에 초대하지 못했습니다(하루 동안 그 기기의 초대용 키가 없음). 그 기기에서 앱을 연 뒤 「초대」로 직접 초대하세요."
    }
    /// #616 🔔: 빠진 방 재탐색으로 내 다른 기기를 다시 넣었다.
    static func siblingRescanned(devices: Int, rooms: Int) -> String { "내 다른 기기 \(devices)대를 대화방 \(rooms)개에 다시 넣었습니다." }
    /// #616 설정 「기기 관리」 토글.
    static let siblingRescanTitle = "빠진 방 다시 찾기"
    static let siblingRescanHint = "앱을 열 때, 최소 6시간 간격으로 확인합니다. 일부러 내보낸 방은 건너뜁니다."
    /// 🔔 알림: 초대가 정책 거절 등으로 실패해 포기했다(다시 시도하지 않는 오류).
    static func siblingInviteFailed(_ device: String, _ room: String, _ reason: String) -> String {
        "\(device) 기기를 「\(roomLabel(room))」에 초대하지 못했습니다: \(reason)"
    }

    // 방
    // 용어(2026-12-05 · 12-22 오너): 대화방 · 새 대화방 · 입력 중 · 새 메시지. 모닥불 말은 오프닝, 빈 목록, 온보딩(「불을 피우는 중…」)에만 남긴다.
    // 안내와 오류는 「합니다」, 단추는 누르면 일어나는 일. 웹 strings.js · Android Strings.kt 와 같은 말을 쓴다.
    static let roomsTitle = "대화방"
    static let noRooms = "아직 대화방이 없습니다. 오른쪽 위 + 로 참여를 요청하고, 운영자가 초대하면 여기 나타납니다."
    static let composerPlaceholder = "메시지 입력"
    static let sendButton = "보내기"
    static let undecryptable = "이 글은 이 기기에서 읽을 수 없습니다"
    static func sendRejected(_ reason: String) -> String { "보내지 못했습니다(\(reason)). 동기화 뒤 다시 시도해 주세요." }
    /// #813·#942: 이 방이 릴레이와 어긋났다(`AppModel.relayDiverged`) — 방 위 경고 안내. 웹 strings.js `room.relayDiverged` 와 같은 글자.
    /// (#1006: 송신 실패 사유에도 쓰여 `AppModel` 과 같은 파일 묶음에 둔다 — Linux 스모크는 `Strings+Agent.swift` 를 복사하지 않는다.)
    static let relayDiverged = "이 방은 서버와 어긋났습니다. 운영자에게 알려 주세요."
    /// #1006: 409 `cas_mismatch` 가 재동기화 · 재암호화 뒤에도 났다(`SyncError.casRetryExhausted`). 어긋난 방이면 방 위 안내와 같은
    /// 글(`relayDiverged` — 「동기화 뒤 다시 시도」로는 풀리지 않는다), 아니면 웹 `sendFailed("409 cas_mismatch")` 와 같은 글.
    static func sendCasExhausted(diverged: Bool) -> String { diverged ? relayDiverged : sendRejected("409 cas_mismatch") }
    /// 방 화면 제목 아래: 릴레이에 닿지 않는 동안(`AppModel.reconnecting`).
    static let connecting = "연결 중입니다…"
    /// #562 방 화면 제목 옆: 다른 사람이 글을 쓰는 중(1:1 방 — 이름 없이). AppModel 과 같은 Linux 스모크 복사 파일에 둔다.
    static let typing = "입력 중"
    /// 여럿이 있는 방: 「정인 입력 중」 · 「쩡이🍎, 진원 입력 중」. 이름이 없으면 `typing` 만(웹 strings.chat.typing 과 같은 말).
    static func typingLabel(_ names: [String]) -> String {
        names.isEmpty ? typing : names.joined(separator: ", ") + " " + typing
    }
    /// 이름 뒤 주격 조사 — 웹 한데 `subjectParticle` 과 같은 규칙: 꼬리의 이모지·기호를 건너뛰고 마지막 한글 음절의 받침으로,
    /// 한글이 없으면(영문 ID) 「이」. 질문 카드(`turnChooseWho` 등)가 쓴다.
    static func typingParticle(_ name: String) -> String {
        guard let syllable = name.unicodeScalars.last(where: { (0xAC00...0xD7A3).contains($0.value) }) else { return "이" }
        return (syllable.value - 0xAC00) % 28 == 0 ? "가" : "이"
    }
    /// 받침 있으면 "이", 없으면 "가"(공명이 · 루나가). 한글 음절이 아니면 "이(가)". (허락 카드 제목 — NSE·Linux 스모크 공유 파일.)
    static func subjectParticle(_ name: String) -> String {
        guard let last = name.unicodeScalars.last, (0xAC00...0xD7A3).contains(last.value) else { return "이(가)" }
        return (last.value - 0xAC00) % 28 == 0 ? "가" : "이"
    }
    /// 보내는 글(오너 요청 build 31: 누르는 즉시 목록에 올리고, 상태는 말풍선 아래에).
    static let outgoingSending = "보내는 중…"
    static let outgoingQueued = "연결되면 보냅니다"
    static let outgoingFailed = "보내지 못함"
    static let outgoingRetry = "다시 보내기"
    /// 아직 나가지 않은 내 글(연결되면 보냅니다·보내지 못함)을 버린다(오너 요청 2026-12-07).
    static let outgoingDiscard = "삭제"
    static let outgoingAttachment = "사진·파일 보내는 중"
    /// #497: 위로 읽는 동안 아래에 새 글이 왔다(누르면 최하단).
    static let newMessagesBelow = "새 메시지"
    static let sendQueued = "서버에 닿지 않아 보관했습니다. 연결되면 같은 내용 그대로 다시 보냅니다."
    static let notReady = "아직 준비되지 않았습니다. 잠시 뒤 다시 보내 주세요."
    static let notJoined = "아직 이 대화방에 참여하지 않았습니다. 초대를 기다려 주세요."
    /// 단축어 「에이전트에게 보내기」(SendToAgentIntent) 결과 — AppModel.sendFromShortcut 이 쓰므로 여기(Linux 스모크 복사 파일)에 둔다.
    static let shortcutEmpty = "보낼 내용이 비어 있습니다."
    static func shortcutUnknownRoom(_ room: String) -> String { "이 기기에는 '\(room)' 대화방이 없습니다. 한데에서 그 방에 초대받았는지 확인해 주세요." }
    static func shortcutSent(_ room: String) -> String { "\(roomLabel(room))에게 보냈습니다. 답은 한데 대화방으로 옵니다." }
    /// #934 단축어 「말로 입력」(DictateIntoComposerIntent) — AppModel.dictateIntoComposer 가 쓰므로 여기(Linux 스모크 복사 파일)에 둔다.
    static let dictateEmpty = "넣을 내용이 비어 있습니다."
    static let dictateNoRoom = "넣을 대화방이 없습니다. 한데에서 대화방을 한 번 연 뒤 다시 해 주세요."
    static func dictateInserted(_ room: String) -> String { "「\(roomLabel(room))」 입력칸에 넣었습니다. 확인하고 보내 주세요." }
    static func shortcutQueued(_ room: String) -> String { "\(roomLabel(room))에게 보낼 글을 보관했습니다. 연결되면 그대로 보냅니다." }
    /// #643 공유 확장 맡김 전달(AppModel.deliverPendingShares) — Linux 스모크 복사 파일이라 여기에 둔다.
    static func shareRoomGone(_ room: String) -> String { "공유한 내용을 보내지 못했습니다: 이 기기에 「\(roomLabel(room))」 대화방이 없습니다." }
    static let shareFileUnreadable = "공유한 파일 하나를 읽지 못해 보내지 못했습니다. 다시 공유해 주세요."
    /// 첨부 한도 초과 — AppModel 이 쓰므로 여기(NSE 공유 파일)에 둔다. `limit` 기본값 = 지금 송신 경로의 한도
    /// (file-v2 송신 켜짐 50 MiB · 꺼짐 v1 5 MiB, ShareHandoff.maxFileBytes). v1 은 사진을 한도 안으로 줄이지만 file-v2 는 원본을 보낸다.
    static func attachmentTooLarge(_ bytes: Int, limit: Int = ShareHandoff.maxFileBytes()) -> String {
        let head = "첨부는 \(limit / (1024 * 1024)) MiB(\(limit.formatted())바이트) 이하여야 합니다(지금 \(bytes.formatted())바이트)."
        return limit <= AttachmentFormat.maxBytes ? head + " 사진은 자동으로 줄이지만 파일은 줄일 수 없습니다." : head
    }

    // 참여 요청(JoinRequestView, §12-E) — 기본 대화방 영문 이름은 빌드 설정 FC_DEFAULT_ROOM(AppModel.defaultRoom)
    static let joinTitle = "참여 요청"
    static let joinField = "대화방 영문 이름"
    static let joinButton = "참여 요청"
    static let joinHint = "운영자가 알려 준 영문을 그대로 적으세요. 가족 대화방은 보통 family입니다. 이 기기를 알아볼 공개 정보만 갑니다. 메시지나 비밀키는 보내지 않습니다. 운영자가 다른 기기에서 초대하면 대화가 시작됩니다."
    static let joinRequested = "참여를 요청했습니다. 운영자의 초대를 기다려 주세요."
    static func joinFailed(_ reason: String) -> String { "참여 요청에 실패했습니다: \(reason)" }
    static let close = "닫기"
    static let roomActions = "대화방"

    // #549 대화 목록 고정 순서(웹 한데 strings.js `orderEdit`/`orderDone`/`orderHint` 와 같은 뜻)
    static let orderEdit = "순서"
    static let orderEditLabel = "순서 바꾸기"
    static let orderDone = "완료"
    static let orderDoneLabel = "순서 바꾸기 완료"
    /// 순서 모드 머리 아래 한 줄(목록은 최근 대화순으로 움직이지 않는다). synced: 순서를 사람 단위로 서버에 맞추고 있는가(#715) —
    /// 서버가 모르면(404, `RoomOrderSync.unsupported`) 이 기기에만 남는다.
    static func orderHint(synced: Bool) -> String {
        "끌거나 위아래 단추로 옮기세요. " + (synced ? "내 다른 기기에도 같은 순서로 보입니다." : "이 기기에만 저장됩니다.")
    }
    static func orderUp(_ room: String) -> String { "\(roomLabel(room)) 위로" }
    static func orderDown(_ room: String) -> String { "\(roomLabel(room)) 아래로" }
    static let orderPinTop = "맨 위로 고정"

    // 방 만들기(CreateRoomView, §12-E)
    static let createTitle = "새 대화방"
    static let createSheetTitle = "새 대화방"
    static let createHint = "영문 소문자, 숫자, 하이픈으로 48자까지 적습니다. 만든 뒤 방에 들어가 다른 기기를 초대하세요. 다른 기기에는 초대한 뒤부터 보입니다."
    static let createButton = "만들기"
    static let createDone = "대화방을 만들었습니다. 방에 들어가 다른 기기를 초대하세요."
    static let roomIdInvalid = "대화방 영문 이름이 맞지 않습니다. 영문 소문자나 숫자로 시작해, 소문자·숫자·하이픈으로 48자까지 적습니다."

    // 방별 알림 설정(server/mute.go, 웹 strings.chat.muteButton 과 같은 문구): 방 화면 🔔/🔕 · 목록 카드 🔕.
    static let muteButton = "이 방 알림 끄기"
    static let unmuteButton = "이 방 알림 켜기"
    static let mutedLabel = "알림 꺼짐"
    static let muteFailed = "알림 설정을 바꾸지 못했습니다. 잠시 뒤 다시 시도해 주세요."

    // 초대(InviteView, §12-E)
    /// 오너 2026-11-19: 「기기 초대」 → 「사람 초대」. 입력은 기기 이름이지만, 한 사람의 기기 하나가 들어오면 그 기기가 같은 사람의
    /// 다른 기기를 이 방에 불러온다(#616 「빠진 방 다시 찾기」, 기본 켜짐) — 사용자에게는 사람을 초대하는 일이다.
    static let inviteTitle = "사람 초대"
    static let inviteField = "초대할 사람의 기기 이름"
    /// 초대 창 맨 위 「이 대화방에 있는 사람」(오너 2026-11-19).
    static func membersSection(_ count: Int) -> String { "이 대화방에 있는 사람 \(count)명" }
    static let membersInviteSection = "새로 초대하기"
    static let memberMe = "나"
    static let memberAgent = "에이전트"
    static func memberDeviceCount(_ count: Int) -> String { "기기 \(count)대" }
    static let membersUnavailable = "명단을 아직 읽지 못했습니다. 대화가 동기화되면 보입니다."
    static let inviteHint = "상대 기기의 설정에 있는 기기 이름(예: mom-iphone-1a2b3c)을 적으세요. 상대가 그 기기에서 한데를 최근에 열었어야 초대할 수 있습니다."
    static let inviteButton = "초대"
    static func inviteDone(_ device: String) -> String { "\(device) 기기를 초대했습니다. 상대 앱에서 목록을 새로고침하면 대화가 열립니다." }
    static let inviteSelf = "자기 자신은 초대할 수 없습니다."
    static let deviceIdInvalid = "기기 이름이 맞지 않습니다. 영문·숫자·하이픈·밑줄로 64자까지 적습니다."

    // 정지
    // 디자인 2차 2f: ⛔ 이모지 없이 사람 말로. 정지 화면의 큰 제목은 줄바꿈 판(Strings+Agent `haltedDeviceTitle`).
    static let haltedTitle = "이 기기의 대화가 멈췄습니다"

    // 설정
    static let settingsTitle = "설정"
    static let deviceIdLabel = "기기 이름"
    static let notifications = "알림"
    static let notificationsHint = "새 메시지 알림은 이 기기가 등록된 뒤 켜집니다. 알림에는 서버가 내용을 싣지 않고, 기기가 받아서 직접 복호화합니다. 잠금 상태에서는 「새 메시지」만 보이고 본문은 잠금을 푼 뒤에 보입니다(미리보기 「잠금 해제 시」 기준)."
    static let pushOff = "꺼짐"
    static let pushWaiting = "알림 토큰 대기 중"
    static let pushRegistered = "켜짐"
    static let pushNoTopic = "이 빌드에는 푸시 설정(FC_PUSH_TOPIC)이 없습니다"
    static let pushDenied = "알림 권한이 꺼져 있습니다(설정 앱에서 켤 수 있습니다)"
    static let pushNetwork = "서버에 닿지 않음"
    static func pushFailed(_ reason: String) -> String { "등록 실패: \(reason). 잠시 뒤 다시 시도합니다." }
    static let logout = "로그아웃"
    static let logoutHint = "세션만 지웁니다. 이 기기의 암호화 상태는 유지되어 다시 로그인하면 같은 기기로 이어집니다."

    // 로비 키(#380 P5-3) — AppModel 이 쓰므로 여기(NSE 공유 파일)에 둔다
    static let lobbyKeysLabel = "로비 키"
    static func lobbyKeys(_ live: Int?) -> String { live.map { "\($0)개" } ?? "확인 전" }
    static let lobbyHint = "로비 키는 이 기기의 공개 키 패키지입니다. 운영자가 steward 봇에게 지시하면 이 키로 탭 없이 새 대화방에 초대됩니다(오너 기기는 자동 가입, 가족 기기는 수락 1탭). 앱을 열 때마다 모자란 만큼 채웁니다."
    static func lobbyJoined(_ room: String) -> String { "새 대화방 「\(room)」에 들어왔습니다." }
    static let inviteSectionTitle = "새 대화방 초대"
    /// 방은 없고 받은 초대만 있을 때 목록 빈 화면의 안내(초대 칸은 🔔 알림 시트에만 — 오너 요청 2026-10-28).
    static func invitesInBell(_ count: Int) -> String { "받은 초대 \(count)건이 있습니다. 오른쪽 위 🔔 알림에서 수락하거나 무시할 수 있습니다." }
    static func inviteBody(_ room: String) -> String { "운영자가 「\(room)」 대화방에 이 기기를 초대했습니다. 수락하면 대화에 들어갑니다." }
    static let acceptInvite = "수락"
    static let ignoreInvite = "무시"
    static func inviteAcceptFailed(_ reason: String) -> String { "초대를 받아들이지 못했습니다: \(reason)" }
    // 🔔 알림(#521, 웹 `strings.notify` 와 동일) — 받은 초대와 처리 상태. 오너 기기의 자동 참여가 실패해도 로그가 아니라 여기 남는다.
    static let notifyTitle = "알림"
    static func notifyButton(_ count: Int) -> String { count > 0 ? "알림 \(count)건" : "알림" }
    // 디자인 2차 2e: 빈 상태 제목(본문은 Strings+Agent `notifyEmptyBody`) · 기술어(Welcome) 없는 안내 한 줄.
    static let notifyEmpty = "새 알림이 없어요"
    static let notifyHint = "수락이 안 되면 「기록 복사」로 운영자에게 보내 주세요. 비밀값은 들어가지 않습니다."
    static let inviteAccepting = "수락하는 중…"
    static func inviteAutoFailed(_ tries: Int, _ reason: String?) -> String {
        let detail = reason.flatMap { $0.isEmpty ? nil : ": \($0)" } ?? ""
        return "자동 수락 실패 \(tries)회\(detail)"
    }
    static let retryInvite = "다시 시도"
    // 「진단 기록 복사」(#535 iOS 판, 웹 `strings.notify.copyLogs` 와 동일) — 최근 기록·방/초대 상태를 클립보드로. 비밀값 없음.
    static let notifyCopyLogs = "진단 기록 복사"
    static let notifyCopyLogsHint = "기기·방·초대 상태와 최근 기록을 클립보드로 복사합니다(비밀값 없음). 수락이 안 될 때 운영자에게 붙여넣어 보내 주세요."
    static let notifyCopied = "복사했습니다"

    // 알림 확장(NSE, §12-D) — 대체 문구는 앱 번들 `ko.lproj/Localizable.strings` 의 `NEW_MESSAGE` 와 같아야 한다
    // (NSE 가 죽거나 시간을 넘기면 iOS 가 원래 alert 의 loc-key 를 그 파일로 푼다).
    static let pushFallbackBody = "새 메시지가 도착했습니다"
    /// #520: 미리보기를 숨길 때(잠금 상태 · 설정 「잠금 해제 시」) 잠금화면에 보이는 일반 문구. 제목(보낸 사람)도 함께 숨는다.
    static let pushHiddenPreviewPlaceholder = "새 메시지"
    // #1143 A: 알림에서 바로 결정하는 버튼 — 이름에는 질문 내용이 없다(잠금 화면에 선택지 글이 새지 않게). 누르면 Face ID 부터.
    static let notificationActionAllow = "허락"
    static let notificationActionDeny = "거절"
    static func notificationActionPick(_ number: Int) -> String { "\(number)번" }
    static let notificationActionDismiss = "답변 안 함"
    /// 버튼으로 보내지 못했을 때의 로컬 알림(자동으로 다시 보내지 않는다 — 탭하면 그 방이 열린다).
    static let notificationActionNoticeTitle = "보내지 못했습니다"
    static let notificationActionFailed = "연결이 안 돼 보내지 않았습니다. 앱에서 다시 보내 주세요."
    static let notificationActionClosed = "이미 답했거나 닫힌 질문이라 보내지 않았습니다. 앱에서 확인해 주세요."

    // 잠금화면 미리보기(#520) — 설정 화면 값·경고 배너
    static let lockPreviewLabel = "잠금화면 미리보기"
    static func lockPreview(_ value: LockScreenPreview) -> String {
        switch value {
        case .unknown: return "확인 전"
        case .off: return "잠금화면 알림 꺼짐"
        case .whenUnlocked: return "잠금 해제 시(본문 숨김)"
        case .never: return "안 함(본문 숨김)"
        case .always: return "항상(잠금화면에 본문이 보입니다)"
        }
    }
    static let lockPreviewWarningTitle = "잠금화면에 메시지 본문이 보입니다"
    static let lockPreviewWarningBody = "설정 › 알림 › 한데 › 미리보기 보기를 「잠금 해제 시」로 바꾸면 잠금화면에는 「새 메시지」만 보입니다."
    static let lockPreviewOpenSettings = "설정 열기"
    static let lockPreviewLater = "나중에"
    static let pushPhoto = "「사진」"
    static let pushFile = "「파일」"
}
