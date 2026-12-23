// 화면 문구 — iOS `FamilyChat/App/Strings.swift` 와 같은 말을 쓴다(가족이 두 플랫폼에서 같은 안내를 본다).
// 화면(`ui`)뿐 아니라 허브의 알림 · 시스템 알림 · 첨부 자리 표시도 이 문구를 쓰므로 `core` 에 둔다(`core` 는 `ui` 를 모른다 — `LayeringTest`). android.* 없음.
package com.seoyoon_family.hande.core

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

object Strings {
    // ---- 알림(#904 D): 시스템 알림 영역이라 일반어로 쓴다(iOS `newMessagesBelow` · 알림 설정 문구와 같은 말). ----
    /** 알림 채널 이름(시스템 설정 → 앱 → 알림에 보인다). */
    const val pushChannelName = "새 메시지 알림"
    /** 내용을 보일 수 없을 때의 알림 본문(받지 못함·복호화 실패) — 알림 자체는 빠뜨리지 않는다. */
    const val pushGenericBody = "새 메시지"
    /** 내용을 보일 수 없을 때의 알림 제목 = 앱 이름. */
    const val pushGenericTitle = "한데"

    const val appName = "한데"
    const val starting = "불을 피우는 중…"
    const val connecting = "연결 중입니다…"
    /** 앱을 시작할 수 없는 화면(`Phase.Fatal`)의 제목 — iOS `Strings.fatalTitle` 과 같은 말. */
    const val fatalTitle = "앱을 시작할 수 없습니다"

    // 서버 선택(#584 PR 3): 도메인만 적으면 `.well-known/hande` 로 릴레이를 찾는다. 릴레이 주소(https://…)를 그대로 적는 옛 길도 된다.
    const val findServer = "서버 찾기"
    const val findingServer = "서버 찾는 중…"
    const val serverUnnamed = "이름 없는 서버"
    const val serverDirect = "서버 정보가 없어 입력한 주소를 그대로 씁니다."
    const val serverGated = "서버가 로그인 뒤에 있습니다(엣지 인증). 저장하면 가족 로그인으로 이어집니다."
    const val serverBadInput = "주소를 읽을 수 없습니다. 도메인(family.example)이나 https:// 주소를 적어 주세요(http는 localhost만)."
    fun serverTooOld(required: String, current: String) = "이 서버는 앱 $required 이상이 필요합니다(지금 $current). 앱을 업데이트해 주세요."
    fun serverUnreachable(base: String, detail: String) = "$base 서버가 응답하지 않습니다($detail). 주소를 확인해 주세요."
    const val save = "확인"

    const val enrollTitle = "이 기기 등록"
    const val enrollBody = "아래 지문과 등록 정보를 가족 운영자에게 보내면 운영자가 이 기기를 등록합니다. 이미 쓰는 기기가 있으면 그 기기의 「새 기기 승인」에서 지문을 맞춰 보고 승인합니다."
    const val fingerprintLabel = "이 기기의 지문"
    const val copyRegistration = "등록 정보 복사"
    const val enrolledButton = "등록 확인"

    // 기기 셀프서비스(#574, 웹 `strings.js` enroll/candidates/devices 와 같은 말)
    const val enrollSiblingBody = "이미 쓰고 있는 한데 기기(폰·PC)를 열면 「새 기기 승인」 카드가 뜹니다. 그 화면의 지문을 아래 여덟 줄과 한 줄씩 맞춰 보고 승인하세요. 승인되면 이 화면이 저절로 넘어갑니다."
    const val enrollIdTaken = "이 기기 이름은 이미 등록되어 있습니다. 한 번 쓴 이름은 다시 쓸 수 없으니, 이 기기를 지우고 새로 시작하세요."
    /** 409 `device_exists` 뒤(#574 후속): 설정 화면의 「이 기기 지우기」와 같은 동작·같은 확인 대화상자 — 지운 뒤 처음 설정, 새 기기 이름. */
    const val wipeAndRestart = "지우고 새로 시작"
    const val enrollOperatorOnly = "첫 기기(또는 셀프서비스가 없는 서버)는 운영자가 등록합니다."
    const val showOperatorInfo = "운영자 등록 정보 보기"
    const val hideOperatorInfo = "운영자 등록 정보 닫기"
    const val enrolledNow = "이 기기가 등록되었습니다."
    fun siblingWelcome(from: String, room: String) = "내 기기 ${from}에서 「$room」 대화방에 초대했습니다. 자동으로 참여합니다."
    fun roomJoined(room: String) = "$room 대화방에 참여했습니다"

    const val candidatesTitle = "새 기기 승인"
    const val ignoreButton = "무시"
    const val approving = "승인 중…"
    fun candidateNew(id: String) = "새 기기 승인 요청: $id"
    fun candidateApproved(id: String) = "$id 기기를 등록했습니다. 참여 중인 대화방에 자동으로 초대합니다."
    const val candidateMismatch = "서버가 전한 지문이 서명키와 맞지 않아 승인하지 않았습니다. 그 기기에서 다시 요청하게 하세요."
    const val candidateNoRevision = "서버의 기기 정보를 아직 받지 못했습니다. 잠시 뒤 다시 시도하세요."
    fun candidateRejected(detail: String) = "서버가 승인을 거절했습니다: $detail"
    /**
     * 승인 400 bad_candidate + limit(#1054): 정책 크기 한도. 앱에는 기기 폐기 화면이 없어 운영자에게 정리를 부탁한다.
     * 웹 `strings.candidates.limit` · iOS `Strings.candidateLimit` 과 같은 문장.
     */
    fun candidateLimit(limit: String, max: Int) = when (limit) {
        "active_devices" -> "가족 전체 기기 수가 한도(최대 ${max}대)에 닿아 승인하지 못했습니다. 쓰지 않는 기기를 정리해 달라고 운영자에게 요청하세요."
        "active_per_actor" -> "한 사람이 쓸 수 있는 기기 수(최대 ${max}대)가 다 차서 승인하지 못했습니다. 쓰지 않는 기기를 폐기해 달라고 운영자에게 요청하세요."
        "device_records" -> "기기 기록 수가 한도(최대 ${max}건)에 닿아 승인하지 못했습니다. 운영자에게 알려 주세요."
        else -> "서버의 기기 한도($limit, 최대 $max)에 닿아 승인하지 못했습니다. 운영자에게 알려 주세요."
    }
    fun candidateFailed(reason: String) = "승인하지 못했습니다: $reason"
    fun siblingInvited(target: String, room: String) = "$target 기기를 「$room」 대화방에 초대했습니다."
    fun siblingFailed(target: String, room: String, reason: String) = "$target 기기를 「$room」 대화방에 초대하지 못했습니다: $reason"
    /** 진행 없이 하루(`SelfService.SIBLING_INVITE_TTL_MS`) 동안 그 기기의 로비 키가 없어 초대를 그만뒀다(#616). */
    fun siblingGaveUp(target: String, rooms: List<String>) =
        "$target 기기를 ${rooms.joinToString(", ")} 대화방에 초대하지 못했습니다(하루 동안 그 기기의 초대용 키가 없음). 그 기기에서 앱을 열어 두면 「빠진 방 다시 찾기」가 다시 초대합니다."
    /** #616: 빠진 방 재탐색으로 내 다른 기기를 다시 넣었다. */
    /** #875: 명단에는 있는데 30분 넘게 들어오지 못한 내 기기를 그 방에서 내보내고 다시 초대한다(방마다 하루 한 번). */
    fun siblingRepaired(target: String, room: String) = "$target 기기가 「$room」 대화방에 들어오지 못해 내보내고 다시 초대합니다."
    fun siblingRescanned(devices: Int, rooms: Int) = "내 다른 기기 ${devices}대를 대화방 ${rooms}개에 다시 넣었습니다."
    /** #616 설정 「기기 관리」 토글(iOS `siblingRescanTitle`·`siblingRescanHint` 와 같은 문구). */
    const val siblingRescanTitle = "빠진 방 다시 찾기"
    const val siblingRescanHint = "앱을 열 때, 최소 6시간 간격으로 확인합니다. 일부러 내보낸 방은 건너뜁니다."

    const val devicesTitle = "내 기기"
    const val devicesEmpty = "서버가 기기 목록을 주지 않습니다. 옛 서버이거나 로그인이 필요합니다."
    const val devicesHint = "새 기기는 승인 담당 기기에서만 들일 수 있습니다. 담당을 정하지 않았으면 쓰고 있는 기기 어디서나 됩니다."
    const val thisDevice = "이 기기"
    const val registrarPill = "승인 담당"
    const val statusRevoked = "폐기됨"
    const val grantButton = "승인 담당으로 지정"
    const val releaseButton = "승인 담당 해제"
    const val lastRegistrarNote = "하나뿐인 승인 담당이라 해제할 수 없습니다. 다른 기기를 먼저 지정하세요."
    fun devicesUnknown(id: String) = "$id 기기는 이 계정의 목록에 없습니다."
    fun rolesDone(id: String, grant: Boolean) = if (grant) "$id 기기를 승인 담당으로 지정했습니다." else "$id 기기를 승인 담당에서 해제했습니다."
    fun rolesRejected(detail: String) = "서버가 승인 담당 변경을 거절했습니다: $detail"
    fun rolesFailed(reason: String) = "승인 담당을 바꾸지 못했습니다: $reason"

    // 로그인(§12-C A, iOS LoginView · AppLogin.swift 와 같은 말)
    const val loginTitle = "가족 로그인"
    const val loginGoogle = "Google 계정으로 로그인"
    const val loginManualTitle = "직접 입력(운영자용)"
    const val loginManualHint = "PC 브라우저의 세션 값(CF_Authorization)을 붙여넣는 운영자용 방법입니다. 가족은 위의 로그인 버튼을 쓰세요."
    const val loginField = "세션 값"
    const val loginButton = "연결"
    fun loginFailed(reason: String) = "로그인하지 못했습니다: $reason"
    fun loginFailure(e: AppLogin.Failure): String = when (e) {
        AppLogin.Failure.BadRelayUrl -> loginFailed("서버 주소가 설정되지 않았거나 올바르지 않습니다.")
        AppLogin.Failure.CannotStart -> loginFailed("로그인 창을 열 수 없습니다(브라우저 없음).")
        AppLogin.Failure.NotCallback -> loginFailed("서버의 응답 주소가 예상과 다릅니다.")
        AppLogin.Failure.StateMismatch -> loginFailed("이 요청의 응답이 아닙니다(state 불일치). 다시 시도해 주세요.")
        AppLogin.Failure.MissingToken -> loginFailed("서버가 세션을 돌려주지 않았습니다(서버가 아직 앱 로그인을 지원하지 않을 수 있습니다).")
        AppLogin.Failure.MalformedToken -> loginFailed("세션 형식이 올바르지 않습니다.")
    }

    // 쉬운 말(새 디자인 「A 둘레」, 오너 2026-12-22) — 웹 strings.js · iOS 와 같은 말: 대화방 · 에이전트 · 닫힌 방(운영자가 닫음) · 멈춘 방(이 기기에서 멈춤).
    // 모닥불 말은 오프닝 · 빈 목록 · 온보딩에만 남긴다.
    const val lobbyKeys = "로비 키"
    const val notJoined = "초대를 기다려 주세요"
    const val halted = "멈춘 방"
    /** 운영자가 닫은 방(`room_closed`)의 목록 미리보기. */
    const val roomClosedPreview = "닫힌 방 · 운영자가 닫음"
    /** 정지된 방의 목록 보조 글자 — 운영자가 닫은 방과 이 기기에서 멈춘 방을 다른 말로 쓴다. 사유 코드는 방을 열면 안내 상자에 그대로 보인다. */
    fun roomOutNote(reason: String?): String = if (reason == "room_closed") roomClosedPreview else halted
    /** 방 머리의 상태 — 운영자가 닫은 방은 「닫힌 방」, 다른 정지는 「멈춘 방」(웹 `closed.subtitle` · `halt.subtitle`). */
    fun roomOutState(reason: String?): String = if (reason == "room_closed") "닫힌 방" else halted
    /** 방 머리의 부제(웹 `roomSubtitle`). 화면 모델에 명단이 없어 여럿이 쓰는 방은 비워 둔다 — 멤버 수를 지어내지 않는다. */
    fun roomSubtitle(kind: RoomBoard.RoomKind): String? = when (kind) {
        RoomBoard.RoomKind.AGENT -> "에이전트 · 개인방"
        RoomBoard.RoomKind.SERVICE -> roomKindLabel(kind)
        RoomBoard.RoomKind.PERSON -> null
    }
    /** 글이 하나도 없는 방(웹 `strings.room.empty` · `emptyHint` · iOS `roomEmptyTitle` · `roomEmptyBody`). */
    const val roomEmptyTitle = "아직 아무도 말하지 않았어요."
    const val roomEmptyBody = "첫 인사를 보내 보세요."
    /** #942 2번 · #813 2단계: 코어가 이 방이 릴레이와 어긋났다고 판정한 동안 대화 위 안내(`RoomNotice`) — 웹 `strings.room.relayDiverged` 와 같은 글. */
    const val relayDiverged = "이 방은 서버와 어긋났습니다. 운영자에게 알려 주세요."
    /** 에이전트를 가리키는 말. 말풍선 위에는 이름만 보이고, 화면 낭독기는 「이름, 에이전트」로 읽는다. */
    const val agentBadge = "에이전트"
    /** #887 3단계 · #834: 답 아래 스킬 칩 줄의 접근성 문구 — 웹 `strings.chat.skillsLabel`(「사용한 스킬」)에 이름을 이어 읽는다. */
    fun skillsLabel(skills: List<String>): String = "사용한 스킬: ${skills.joinToString(", ")}"
    /** #913: 에이전트 「직접 답변」 줄(선택지 없는 필수 질문) 앞 라벨 — 웹 `strings.chat.directAnswerLabel` · iOS `Strings.directAnswerLabel` 과 같은 말. */
    const val directAnswerLabel = "직접 답변"
    // 4차-3 결정 1(#954): 에이전트의 긴 답 = 보고서 카드 — 웹 `strings.chat.reportLabel`·`reportCollapse`·`reportExpand`·`reportCode` 와 같은 말.
    const val reportLabel = "보고서"
    const val reportCollapse = "접기"
    const val reportExpand = "펼치기"
    fun reportCode(lines: Int) = "코드 ${lines}줄"
    /** 알림 카드의 ⋯ 단추(웹 `strings.chat.alertMore` · iOS `Strings.alertMore`) — 누르면 접기 · 복사가 나온다. 공유는 밖에 나와 있다. */
    const val alertMore = "접기, 복사"

    // ---- 말풍선 시각 · 날짜 구분선(#1128) — iOS `Strings.messageTime`(ko_KR `a h:mm`) · `Strings.dayLabel` 과 같은 말. 기기 언어와 상관없이 한국어. ----
    /** 말풍선 시각 「오전 9:05」·「오후 12:30」 — 0시는 「오전 12:…」, 12시는 「오후 12:…」(ko_KR `a h:mm`). */
    fun messageTime(ms: Long, zone: ZoneId = ZoneId.systemDefault()): String {
        val t = Instant.ofEpochMilli(ms).atZone(zone)
        val h = t.hour % 12
        return "${if (t.hour < 12) "오전" else "오후"} ${if (h == 0) 12 else h}:${t.minute.toString().padStart(2, '0')}"
    }

    /** 날짜 구분선: 「오늘」 · 「어제」 · 「10월 18일 일요일」 · (다른 해) 「2025년 10월 18일 토요일」. [today] = 지금의 달력 날짜(같은 시간대). */
    fun dayLabel(day: LocalDate, today: LocalDate): String = when (day) {
        today -> "오늘"
        today.minusDays(1) -> "어제"
        else -> "${monthDay(day, today)} ${WEEKDAYS[day.dayOfWeek.value - 1]}"
    }

    /** 「10월 18일」 · (다른 해) 「2025년 10월 18일」. */
    private fun monthDay(day: LocalDate, today: LocalDate): String =
        (if (day.year == today.year) "" else "${day.year}년 ") + "${day.monthValue}월 ${day.dayOfMonth}일"

    /** `DayOfWeek.value` 1(월) … 7(일). */
    private val WEEKDAYS = listOf("월요일", "화요일", "수요일", "목요일", "금요일", "토요일", "일요일")
    /** x.com 링크 미리보기 카드(#683 2단계)의 탭 동작 접근성 문구. */
    const val linkPreviewOpen = "링크 열기"
    const val keyCustody = "키 보관"
    /** 「키 보관」 값: 봉인 키가 아직 없음(`KeystoreSealer`) · 봉인 키로 감싼 데이터 키를 씀(`EnvelopeSealer`). */
    const val keyCustodyNone = "키 없음(첫 저장 때 생성)"
    fun keyCustodyEnvelope(kek: String) = "$kek · 데이터 키 봉투"
    /** 대화방 목록의 안 읽음 표시(#571 후속) — 개수 없이 글자로만 보인다. */
    const val unread = "새 글"
    // #549 · #715 대화 목록 순서 편집 — iOS `Strings.orderEditLabel`/`orderDone`/`orderDoneLabel`/`orderPinTop`/`orderUp`/`orderDown`
    // 와 같은 말(웹 strings.js `rooms.order*` 와 같은 뜻). 안내 한 줄만 동기화 여부를 말한다(#715: 릴레이에 actor 단위로 저장, 옛 릴레이는 이 기기에만).
    const val orderEditLabel = "순서 바꾸기"
    const val orderDone = "완료"
    const val orderDoneLabel = "순서 바꾸기 완료"
    const val orderPinTop = "맨 위로 고정"
    fun orderHint(synced: Boolean) =
        "위아래 단추로 옮기세요. " + if (synced) "내 다른 기기에도 같은 순서로 보입니다." else "이 기기에만 저장됩니다."
    fun orderUp(room: String) = "${AgentActors.roomLabel(room)} 위로"
    fun orderDown(room: String) = "${AgentActors.roomLabel(room)} 아래로"

    // 첨부 자리 표시(v1·v2 같은 모양). 설명자가 잘못된 file-v2 는 웹 `fileV2Invalid` 와 같은 뜻.
    /** 이름을 모르는 첨부(옛 글 · 이름 없이 보낸 것). */
    const val attachmentName = "첨부"
    fun attachmentPlaceholder(bytes: Long) = "📎 $attachmentName($bytes B)"
    /** #1140: 보낸 쪽 이름(file-v2 설명자 `name`)이 있으면 웹·iOS 와 같게 「📎 이름 · 크기」. */
    fun attachmentNamed(name: String, bytes: Long) = "📎 $name · ${byteSize(bytes)}"
    /** 읽기 쉬운 크기(십진 — iOS `ByteCountFormatter` .file 과 같은 단위): 999 B · 553 KB · 3.3 MB · 12 MB. */
    fun byteSize(bytes: Long): String {
        if (bytes < 1000) return "$bytes B"
        val units = listOf("KB", "MB", "GB", "TB")
        var value = bytes / 1000.0
        var unit = 0
        while (value >= 999.5 && unit < units.lastIndex) { value /= 1000.0; unit++ }
        val text = if (value < 10) String.format(java.util.Locale.ROOT, "%.1f", value) else Math.round(value).toString()
        return "$text ${units[unit]}"
    }
    // #366 C · #338 C 단계: 첨부 열기·보내기(웹·iOS 와 같은 뜻 — iOS 「첨부를 열 수 없음 · 눌러서 다시 받기」).
    const val attachmentTapHint = "눌러서 열기"
    const val attachmentOpening = "여는 중…"
    const val attachmentOpenFailed = "첨부를 열 수 없음"
    const val attachmentDamaged = "첨부를 열 수 없음 · 눌러서 다시 받기"
    const val attachmentOffline = "연결되지 않아 첨부를 받지 못했습니다. 다시 눌러 주세요."
    const val attachmentGone = "서버에 첨부가 더 이상 없습니다"
    const val attachmentSending = "첨부 보내는 중…"
    // #837 보내는 글 말풍선 — iOS `Strings.outgoingSending`·`outgoingFailed`·`outgoingRetry` 와 같은 말.
    const val outgoingSending = "보내는 중…"
    const val outgoingFailed = "보내지 못함"
    const val outgoingRetry = "다시 보내기"
    /** 보내지 못한 까닭을 모를 때의 알림. */
    const val sendFailed = "보내지 못했습니다"
    /** 첨부가 재시도 큐에 들어갔을 때의 알림 — iOS `Strings.outgoingQueued` 와 같은 말. */
    const val outgoingQueued = "연결되면 보냅니다"
    const val attachmentSendFailed = "첨부를 보내지 못했습니다"
    const val attachmentTooLarge = "첨부가 너무 큽니다(최대 50 MiB)"
    const val attachmentEmpty = "빈 파일은 보낼 수 없습니다"
    const val attachmentUnreadable = "고른 파일을 읽을 수 없습니다"
    const val attachButton = "첨부 보내기"
    // #947: 첨부 버튼 메뉴 — 카메라로 바로 찍기 · 기존 시스템 선택기(사진·파일). iOS 「사진 찍기」와 같은 말.
    const val takePhoto = "사진 찍기"
    const val attachPickFile = "사진·파일 보내기"
    const val cameraNoApp = "카메라를 열 수 없습니다"
    const val cameraUnreadable = "찍은 사진을 읽지 못했습니다. 다시 찍어 주세요."
    const val attachmentShare = "공유"
    /** #960 사진 보기 좌우 넘기기의 TalkBack 동작 이름(왼쪽으로 밀기 = 다음, 오른쪽으로 밀기 = 이전). */
    const val photoNext = "다음 사진"
    const val photoPrevious = "이전 사진"
    const val attachmentOpenWith = "다른 앱으로 열기"
    const val attachmentNoApp = "열 수 있는 앱이 없습니다"
    /** #698 C3: 앱 안 PDF 뷰어가 열지 못한 PDF(비밀번호로 보호·손상). 아래 「공유」·「다른 앱으로 열기」는 그대로 남는다. */
    const val attachmentPdfUnreadable = "이 PDF는 앱에서 열 수 없습니다(비밀번호로 보호됐거나 손상됨). 공유하거나 다른 앱으로 열 수 있습니다."
    /** PDF 뷰어의 쪽 번호(화면 낭독 · 표시) — 「3 / 12쪽」. [index] 는 0부터. */
    fun pdfPage(index: Int, count: Int): String = "${index + 1} / ${count}쪽"
    /** #698 C2: 말풍선 썸네일의 접근성 이름(누르면 크게 보기). */
    const val attachmentPhoto = "사진 첨부, 눌러서 크게 보기"
    const val fileV2Invalid = "⚠ 첨부 정보가 올바르지 않아 열 수 없음"
    // alert-refs-v1: 플릿 알림의 `#번호` 를 눌렀는데 원래 알림이 이 화면에 없다(웹·iOS 와 같은 문구).
    const val alertRefMissing = "원래 알림이 이 화면에 없습니다"
    // #1024: 대화 맨 위 — 방의 글은 최근 것부터 일부만 읽어 두고, 앞의 글은 이 단추로 더 읽어 온다.
    const val loadOlder = "이전 글 더 보기"
    // #880 말풍선 답장(iOS Strings+Copy 와 같은 문구).
    const val replyCancel = "답장 취소"
    fun replyingTo(name: String): String = if (name.isEmpty()) "답장" else "${name}에게 답장"
    const val replyQuoteOpenHint = "누르면 원래 글로 이동"
    /** 답장 글 위 인용 상자의 접근성 이름(iOS `replyQuoteLabel` 과 같은 말). */
    fun replyQuoteLabel(quote: String): String = "답장한 글: $quote"
    const val replyTargetMissing = "원래 글이 지금 불러온 대화에 없습니다. 위로 올려 이전 대화를 불러온 뒤 다시 눌러 보세요."

    const val composerPlaceholder = "메시지 입력"
    /** 멈춘 방의 입력칸 자리(웹 `placeholderDisabled` · iOS `composerHalted`). */
    const val composerHalted = "지금은 보낼 수 없습니다"
    const val sendButton = "보내기"
    const val back = "뒤로"

    // 에이전트 선택지 카드(agent-choices-v1 #620 §3 · 복수 선택 #624): 행 = 체크 상자 + N + 라벨 + 「권장」 알약, [보내기] 는 고른 번호들
    // (줄마다 `N. 라벨` — `AgentChoices.compose`) 을 평소 전송 경로로.
    const val choiceRecommended = "권장"
    const val choiceSend = "보내기"
    /** 행 접근성 라벨 「N번: 라벨」(+ 「, 권장」). 체크 상태는 semantics `toggleableState` 로 따로 알린다. */
    fun choiceRowLabel(number: Int, label: String, recommended: Boolean) = "${number}번: $label" + (if (recommended) ", $choiceRecommended" else "")
    /** [보내기] 접근성 라벨 「1, 3번 보내기」(오름차순·중복 없음) — 고른 번호가 없으면 그냥 「보내기」. */
    fun choiceSendLabel(numbers: Collection<Int>) =
        if (numbers.isEmpty()) choiceSend else "${numbers.toSortedSet().joinToString(", ")}번 보내기"
    /** 답한 뒤 한 줄 「✓ N번 선택 — 라벨」 / 여럿이면 「✓ 1, 3번 선택 — 라벨1 · 라벨3」(라벨이 없는 번호는 뺀다). */
    fun choiceAnswered(numbers: List<Int>, labels: List<String?>): String {
        val head = "✓ ${numbers.joinToString(", ")}번 선택"
        val tail = labels.filterNot { it.isNullOrEmpty() }.joinToString(" · ")
        return if (tail.isEmpty()) head else "$head — $tail"
    }

    // 「내 차례」 가족(리디자인 4차 1b · #954 ④) — 웹 strings.js `choices.*`(turn · kindOne · kindMany · alertKind · chooseWho · confirmWho · sendIdle ·
    // askKind · askWho · askHint · askWrite · elsewhere · dismiss · dismissLabel · dismissed · dockChoice · dockJump)와 같은 말: 카드 머리 · 도크 ·
    // 직접 답변 카드 · 접힌 줄 꼬리말.
    const val choiceTurn = "내 차례"
    const val choiceKindOne = "하나만 선택"
    const val choiceKindMany = "여러 개 선택"
    const val choiceAlertKind = "알림 확인"
    fun choiceChooseWho(name: String) = "$name${subjectParticle(name)} 선택을 기다립니다"
    fun choiceConfirmWho(name: String) = "$name${subjectParticle(name)} 확인을 기다립니다"
    const val choiceSendIdle = "고른 뒤 보내기"
    const val choiceSending = "보내는 중…"
    const val choiceAskKind = "직접 답변"
    fun choiceAskWho(name: String) = name + roomTurnWait(name)
    const val choiceAskHint = "입력창에 이 질문을 인용해 둡니다. 답은 평소처럼 씁니다."
    const val choiceAskWrite = "답 쓰기"
    const val choiceElsewhere = "다른 기기에서 보냄"
    // 「답변 안 함」(#1009, 규격 §9.2): 열린 카드·직접 답변 카드의 둘째 버튼 — `답변 안 함` 한 줄(`AgentChoices.DISMISS_TEXT`)을 내 글로 보내 질문을 닫는다.
    const val choiceDismiss = "답변 안 함"
    /** [답변 안 함] 접근성 라벨. */
    const val choiceDismissLabel = "답하지 않고 이 질문 닫기"
    /** 「답변 안 함」으로 닫은 카드의 접힌 한 줄. */
    const val choiceDismissed = "— 답변 안 함"
    const val choiceDockJump = "질문으로 가기"
    /** #1039(§10.1): 질문 관리번호 — 질문 글의 릴레이 seq(웹 strings.choices.qLabel · iOS Strings.questionNumber). 카드 머리·도크 줄. */
    fun questionNumber(seq: Long): String = "Q$seq"
    /** #1039(§10.6): 7일 넘게 열린 질문 — 도크에 표시만 한다(자동으로 닫지 않는다, 웹 strings.choices.stale · iOS Strings.turnStale). */
    const val turnStale = "오래됨"
    /** 카드 머리의 종류: 「하나만 선택」/「여러 개 선택」 — 알림 전용 서비스 봇(플릿 알림)이 물으면 앞에 「알림 확인 · 」. */
    fun choiceKind(mode: AgentChoices.Mode, service: Boolean): String =
        (if (service) "$choiceAlertKind · " else "") + (if (mode == AgentChoices.Mode.MANY) choiceKindMany else choiceKindOne)
    /** 카드 주 버튼: 고르기 전 「고른 뒤 보내기」(비활성) → 「1, 3번 보내기」 → 보내는 동안 「보내는 중…」. */
    fun choiceSendButton(numbers: Collection<Int>, sending: Boolean): String = when {
        sending -> choiceSending
        numbers.isEmpty() -> choiceSendIdle
        else -> choiceSendLabel(numbers)
    }
    /** 도크 한 줄 「하나만 선택 · 1. (권장) 웹부터 구현」(방향안 1b) — 개수는 카드에 있으니 뺀다. */
    fun choiceDockChoice(a: AgentChoices.RoomAnswer): String =
        "${if (a.mode == AgentChoices.Mode.MANY) choiceKindMany else choiceKindOne} · ${a.number}. ${a.label}"
    /** 도크 한 줄(직접 답변) — 웹 도크와 같이 목록 미리보기 글 「직접 답변 · 질문」. */
    fun choiceDockAsk(question: String): String = askNeededPreview(question)

    /** 이름 뒤 주격 조사(웹 `subjectParticle`): 끝에서부터 첫 한글 음절에 받침이 없으면 「가」, 있거나 한글이 없으면 「이」. */
    fun subjectParticle(name: String): String {
        for (i in name.indices.reversed()) {
            val code = name[i].code
            if (code in 0xAC00..0xD7A3) return if ((code - 0xAC00) % 28 == 0) "가" else "이"
        }
        return "이"
    }

    // 화면 테마(한데 디자인 1차): 밤이 기본·고정, 낮불은 e-ink·밝은 곳용 고대비(설정에서 고른다 — `Settings.theme`).
    const val themeSection = "화면"

    // 설정·정보(#584 Play 출시): 앱 안의 개인정보처리방침·계정 삭제 링크(Play 정책 요건) · 「이 기기 지우기」(앱 내 삭제 경로, README 「계정 삭제」 참고)
    const val settingsTitle = "설정"
    const val settingsButton = "설정"
    const val aboutSection = "정보"
    const val privacyPolicy = "개인정보처리방침"
    const val deleteAccount = "계정 및 데이터 삭제"
    const val openLinkFailed = "링크를 열 브라우저가 없습니다."
    const val wipeDevice = "이 기기 지우기"
    const val wipeDeviceHint = "이 기기의 암호화 키·대화 기록·설정·로그인 세션을 모두 지우고 처음 설정으로 돌아갑니다. 지운 기기 이름은 다시 쓸 수 없고 새 이름으로 다시 등록합니다. 서버의 기기 기록은 이 앱이 지울 수 없으며 「계정 및 데이터 삭제」 안내로 요청합니다."
    const val cancel = "취소"
    const val wipeDone = "이 기기의 자료를 지웠습니다. 새 기기로 다시 설정합니다."

    // ---- 한데 디자인 2차-A(2026-10-31, docs/design/HANDE-DESIGN-SYSTEM.md §A1~A6) — iOS `Strings+Onboarding.swift`·`Strings+Agent.swift` 와 같은 말.
    // 규칙: 설명은 1줄 + 「자세히」, 성공 표시는 글자로만, 숫자 카운트다운 없음, 기술값(403 …)은 화면에서 빼고 진단 기록으로.

    // 공통(HandeKit)
    const val wordmark = "hande"
    const val onboardingMore = "자세히"
    const val onboardingLess = "접기"
    const val onboardingBack = "뒤로"
    fun onboardingStep(step: Int, total: Int) = "${total}단계 중 ${step}단계"
    /** 지문 행 접근성: 「3번, 1a2b 3c4d, 맞춤 표시 안 됨」(표시가 없는 목록은 번호·값만). */
    fun fingerprintRowLabel(number: Int, value: String, ticked: Boolean?): String =
        if (ticked == null) "${number}번, $value" else "${number}번, $value, 맞춤 표시 ${if (ticked) "됨" else "안 됨"}"
    const val close = "닫기"
    const val copyAction = "복사"
    const val copiedToast = "복사했습니다"

    // ① 서버 찾기
    const val serverStepTitle = "가족 서버를\n찾아 주세요"
    const val serverDeclaration = "한데에는 회원가입이 없습니다. 가족 운영자가 등록해 줍니다."
    const val serverAddressLabel = "서버 주소"
    const val serverAddressPlaceholder = "example.com"
    const val serverAddressHint = "운영자에게 받은 주소를 입력하세요."
    const val serverAddressDetail = "도메인(예: example.com)이나 https:// 주소. http 주소는 쓸 수 없습니다."
    const val serverFound = "찾았어요"
    const val serverContinue = "이 서버로 계속"

    // ② 이름
    const val actorStepTitle = "이 기기를 쓰는 분의\n이름"
    const val actorStepLabel = "운영자가 정해 준 영문 이름"
    const val actorStepPlaceholder = "영문 이름"
    const val actorStepHint = "한 번 정하면 바꿀 수 없어요."
    /**
     * #1031 B: 웹 #1023 `actorDetail` 과 같은 앞부분(등록 전 「이름 다시 입력」). 등록 뒤는 Android 의 실제 동작대로 — 설정의 「이 기기 지우기」가
     * 이름까지 지우므로 그것으로 지우고 새 기기로 다시 등록한다(웹·iOS 는 지우기가 이름을 남긴다).
     */
    const val actorStepDetail = "이 이름은 기기를 구별하는 데 씁니다. 가족에게 보이는 이름은 설정에서 언제든 바꿀 수 있습니다. 영문 소문자로 시작해 소문자와 숫자로 2~16자까지 적습니다(예: mom, dad, jiyu). 잘못 넣었으면 등록되기 전까지는 등록 화면의 「이름 다시 입력」으로 고칠 수 있습니다. 등록된 뒤에 바꾸려면 설정의 「이 기기 지우기」로 지우고 새 기기로 다시 등록합니다."
    /** 형식 오류 — 판정은 `Settings.validActor` 그대로, 화면에는 이 한 줄. */
    const val actorStepInvalid = "영문 소문자와 숫자 2~16자로 써 주세요"

    // ③ Google 로그인
    const val loginStepLine = "운영자가 허용해 둔 Google 계정으로 들어갑니다."
    const val loginStepDetail = "로그인 창은 브라우저가 열고, 비밀번호는 앱에 전달되지 않습니다. 끝나면 자동으로 돌아옵니다."

    // ④ 이 기기 등록
    const val enrollStepLine = "이미 쓰는 내 기기나 운영자가 지문 여덟 줄을 맞춰 보고 승인합니다."
    const val enrollWaitingOperator = "운영자 승인을 기다리는 중"
    const val enrollWaitingSibling = "다른 기기의 승인을 기다리는 중"
    fun enrollWaitingSiblingUntil(at: String) = "$enrollWaitingSibling · ${at}까지"
    const val shareRegistration = "등록 정보 공유"
    const val deviceIdLabel = "기기 이름"

    // 새 기기 승인(§A1) — 후보 카드 · ApproveScreen
    const val candidateIncoming = "새 기기가 들어오려고 합니다"
    /** 「21:10에 요청했고 21:40에 끝납니다.」 — 시각만, 카운트다운 없음. 요청 시각을 모르면 끝나는 시각만, 둘 다 모르면 null. */
    fun candidateTimes(created: String?, expires: String?): String? = when {
        created != null && expires != null -> "${created}에 요청했고 ${expires}에 끝납니다."
        expires != null -> "${expires}에 끝납니다."
        created != null -> "${created}에 요청했습니다."
        else -> null
    }
    /**
     * 목록 위 카드의 설명: 「오너의 안드로이드. 17:11까지 승인할 수 있습니다.」 — 웹 strings.js `candidates.cardBody` · `ownedDeviceLabel` 과 같은 글.
     * [owner] = 그 기기 주인의 보이는 이름, [until] = 끝나는 시각(모르면 null). 기기 이름은 승인 화면에서 본다.
     */
    fun candidateBody(owner: String, device: String, until: String?): String {
        val who = "${owner}의 ${DEVICE_KINDS[device.split('-').getOrNull(1)?.lowercase()] ?: "새 기기"}"
        return if (until == null) "$who. 지문이 같을 때만 승인하세요." else "$who. ${until}까지 승인할 수 있습니다."
    }
    /** 기기 이름의 둘째 마디(`mom-iphone-27a879`) → 종류. */
    private val DEVICE_KINDS = mapOf("iphone" to "아이폰", "ipad" to "아이패드", "pc" to "PC", "web" to "PC", "android" to "안드로이드", "mac" to "맥")
    const val candidateCompareButton = "지문 맞춰 보기"
    const val approveCompareTitle = "새 기기 화면과 한 줄씩 맞춰 보고, 같은 줄을 누르세요."
    fun approveProgress(ticked: Int, total: Int) = "$ticked / $total"
    const val approveAllMatched = "모두 맞췄습니다"
    const val approveWarning = "한 줄이라도 다르면 승인하지 말고 운영자에게 알려 주세요."
    const val approveConfirm = "승인"
    fun approveDisabled(total: Int) = "${total}줄을 모두 맞춰 보세요"
    fun approveDisabledAccessibility(total: Int) = "${total}줄을 모두 맞춘 뒤 승인할 수 있습니다"
    const val approveMismatchButton = "다릅니다"
    const val approveLaterButton = "나중에"
    fun approvedTitle(device: String) = "$device 기기를 승인했습니다"
    const val approvedBody = "이 기기가 있는 대화방에 자동으로 초대합니다."
    const val approveConfirmButton = "확인"
    const val rejectedTitle = "승인하지 않았습니다"
    fun rejectedBody(device: String) = "$device 기기는 들어오지 못합니다. 운영자에게 지문이 달랐다고 알려 주세요."
    const val copyDiagnosticsButton = "진단 기록 복사"

    // 목록 빈 상태(§A3) · 닫힌 방과 멈춘 방(§A6)
    const val campfireEmpty = "아직 피운 모닥불이 없습니다"
    const val emptyRoomsHint = "운영자가 초대하면 여기에 자리가 생겨요."
    // 가로 화면 2단(오너 요청 2026-12-04): 오른쪽 대화창 자리에 방이 아직 없을 때.
    const val pickRoom = "왼쪽 목록에서 모닥불을 고르세요."
    const val roomClosedTitle = "운영자가 이 대화방을 닫았습니다"
    const val roomClosedBody = "지난 글은 읽을 수 있습니다. 다시 열려면 운영자에게 말해 주세요."
    const val haltedDeviceTitle = "이 기기의 대화가 멈췄습니다"
    /** 멈춘 까닭 — 사유 토큰을 쉬운 말로(웹 strings.js · iOS `Strings+Halt` 의 `what` 과 같은 글). 토큰은 「자세히」의 「사유 코드」에만 적는다. */
    fun haltedReason(reason: String): String = when (reason) {
        "history_gap" ->
            "이 기기가 아직 읽지 않은 글을 서버가 지웠습니다. 앱을 오래 열지 않았거나 기기가 오래 꺼져 있었을 때 생깁니다. 그 사이의 글은 되찾을 수 없습니다."
        "removed_from_room" -> "다른 기기가 이 기기를 내보냈습니다."
        RoomListSlot.CLOSED -> "$roomClosedTitle."
        "report_format", "roster_unavailable" -> "암호화 모듈이 예상과 다르게 응답했습니다. 앱 결함일 수 있습니다."
        in COMMIT_REFUSALS -> "다른 기기가 올린 대화방 변경(초대·내보내기)이 규칙에 어긋나, 이 기기가 받아들이지 않고 안전을 위해 멈췄습니다."
        else -> "알 수 없는 사유($reason)로 멈췄습니다."
    }
    /** 대화방 변경을 거절한 사유 토큰(`host-core/src/policy.rs` · iOS `CommitRefusalReason`). */
    private val COMMIT_REFUSALS = setOf(
        "committer_path", "committer_mismatch", "committer_not_member", "unexpected_update_proposal", "add_already_member", "add_duplicate",
        "remove_not_member", "remove_duplicate", "add_remove_overlap", "outer_inner_mismatch",
    )
    const val haltedReadable = "지난 글은 읽을 수 있습니다."
    fun haltedCode(reason: String): String = "사유 코드: $reason"
    const val haltedDeviceHint = "운영자에게 알려 주세요. 위 사유 코드를 함께 보내면 원인을 찾을 수 있습니다."

    // 설정(§A5)
    const val settingsServer = "서버"
    const val settingsThisDevice = "이 기기"
    const val settingsDeviceManage = "기기 관리"
    const val settingsDanger = "위험 구역"
    const val themeChipNight = "밤"
    const val themeChipDay = "낮불"
    const val themeNightHint = "밤이 기본입니다. 시스템 다크/라이트를 따르지 않습니다."
    const val themeDayHint = "e-ink·강한 햇빛용. 종이 바탕에 먹 글자, 고대비에 움직임이 꺼집니다."
    // 테마 리디자인 5차: 볕 · 시스템 + 목록 줄 설명.
    const val themeChipSun = "볕"
    const val themeChipAuto = "시스템"
    const val themeSunHint = "밝은 곳의 일반 화면입니다. 부드러운 종이 색에 불 색은 밤과 같습니다."
    const val themeAutoHint = "기기가 다크 모드면 밤, 아니면 볕으로 바뀝니다."
    const val themeNightDesc = "기본. 오래 읽어도 편한 어두운 화면"
    const val themeDayDesc = "e-ink·강한 햇빛. 고대비, 움직임 없음"
    const val themeSunDesc = "밝은 곳의 일반 화면. 부드러운 종이 색"
    const val themeAutoDesc = "기기가 다크 모드면 밤, 아니면 볕"
    fun themeModeName(mode: HandeThemeMode): String = when (mode) {
        HandeThemeMode.NIGHT -> themeChipNight
        HandeThemeMode.DAY -> themeChipDay
        HandeThemeMode.SUN -> themeChipSun
        HandeThemeMode.AUTO -> themeChipAuto
    }
    fun themeModeDesc(mode: HandeThemeMode): String = when (mode) {
        HandeThemeMode.NIGHT -> themeNightDesc
        HandeThemeMode.DAY -> themeDayDesc
        HandeThemeMode.SUN -> themeSunDesc
        HandeThemeMode.AUTO -> themeAutoDesc
    }
    /** 목록 아래 한 줄 안내 — 지금 고른 테마. */
    fun themeModeHint(mode: HandeThemeMode): String = when (mode) {
        HandeThemeMode.NIGHT -> themeNightHint
        HandeThemeMode.DAY -> themeDayHint
        HandeThemeMode.SUN -> themeSunHint
        HandeThemeMode.AUTO -> themeAutoHint
    }
    const val operatorInfo = "운영자용 정보"
    const val relayLabel = "서버"
    const val lobbyHintPlain = "로비 키는 이 기기의 공개 키 묶음입니다. 앱을 열 때마다 채웁니다."
    const val wipeDangerBody = "이 기기의 키와 대화가 모두 지워집니다. 되돌릴 수 없습니다."
    /** 정보 칸의 링크 이름(목적지는 `BuildConfig.DELETE_ACCOUNT_URL` 그대로). */
    const val deleteDataGuide = "데이터 삭제 안내"
    const val versionShort = "버전"
    fun versionLine(name: String, code: Int) = "$name ($code)"

    // ---- 사람 이름 바꾸기(#1077 nickname v1) — 웹 strings.js `settings2.myName…` · `nickname` 과 같은 말 ----
    /** 설정 맨 위 「이름」 칸: 지금 보이는 내 이름 + 「바꾸기」. 릴레이가 이름 바꾸기를 모르면(404) 버튼 대신 안내 한 줄. */
    const val settingsMyName = "이름"
    const val nicknameLabel = "가족에게 보이는 이름"
    const val nicknameEdit = "바꾸기"
    const val nicknameRowHint = "가족 모두에게 이 이름으로 보입니다."
    const val nicknameRowUnsupported = "이 서버는 아직 이름 바꾸기를 지원하지 않습니다."
    /** 「이름 바꾸기」 대화상자(웹 시트). 규칙은 `core/Nicknames`(릴레이와 같은 규칙). */
    const val nicknameTitle = "이름 바꾸기"
    const val nicknameField = "가족에게 보이는 이름"
    const val nicknameSheetHint = "1~20자. 한글, 영문, 이모지를 쓸 수 있습니다. 영문 이름과 기기 이름은 바뀌지 않습니다."
    const val nicknamePlaceholder = "예: 엄마🍎"
    const val nicknameSave = "저장"
    const val nicknameBusy = "저장하는 중…"
    const val nicknameReset = "기본 이름으로"
    const val nicknameResetBusy = "되돌리는 중…"
    fun nicknameSaved(name: String) = "이름을 바꿨습니다: $name"
    fun nicknameResetDone(name: String) = "기본 이름으로 되돌렸습니다: $name"
    fun nicknameProblem(problem: Nicknames.Problem): String = when (problem) {
        Nicknames.Problem.EMPTY -> "이름을 입력하세요."
        Nicknames.Problem.SPACE -> "앞뒤 공백은 쓸 수 없습니다."
        Nicknames.Problem.LONG -> "이름은 20자까지 쓸 수 있습니다."
        Nicknames.Problem.CHAR -> "쓸 수 없는 문자(제어 문자·글자 방향 바꿈·보이지 않는 문자)가 들어 있습니다."
        Nicknames.Problem.INVISIBLE -> "보이는 글자가 하나는 있어야 합니다."
    }
    fun nicknameTaken(name: String) = "「${name}」은(는) 다른 참여자의 이름입니다. 헷갈리지 않게 다른 이름을 골라 주세요."
    const val nicknameUnsupported = "이 서버는 아직 이름 바꾸기를 지원하지 않습니다. 운영자에게 서버 업데이트를 요청하세요."
    const val nicknameNetwork = "서버에 연결하지 못했습니다. 잠시 뒤 다시 시도해 주세요."
    fun nicknameInvalid(detail: String) = "서버가 이 이름을 받지 않았습니다${if (detail.isNotEmpty()) ": $detail" else ""}."
    fun nicknameRejected(detail: String) = "서버가 이름을 저장하지 않았습니다${if (detail.isNotEmpty()) ": $detail" else ""}."
    /** 저장 실패 → 대화상자 안에 보일 문구(웹 app.js `failure`). 저장됐으면 null. 사람·에이전트 이름 저장이 같이 쓴다. */
    fun nicknameFailure(result: NicknameSync.SaveResult): String? = when (result) {
        is NicknameSync.SaveResult.Saved -> null
        NicknameSync.SaveResult.Unsupported -> nicknameUnsupported
        NicknameSync.SaveResult.Network -> nicknameNetwork
        is NicknameSync.SaveResult.Invalid -> nicknameInvalid(result.detail)
        is NicknameSync.SaveResult.NotOwner -> nicknameNotOwner
        is NicknameSync.SaveResult.Rejected -> nicknameRejected(result.detail)
    }

    // ---- 에이전트 이름(#1077 v1.1 에이전트 이름은 그 주인이) — 웹 strings.js `settings2.myBots…` · `nickname.bot…` · `nickname.notOwner` 와 같은 말 ----
    /** 설정 「내 에이전트」 칸: 내가 주인인 에이전트(릴레이 `owners`)마다 지금 이름 + 「바꾸기」(`nicknameEdit`). 없으면 칸이 없다. */
    const val settingsMyBots = "내 에이전트"
    const val myBotsHint = "내가 주인인 에이전트입니다. 가족 모두에게 이 이름으로 보입니다."
    /** 같은 「이름 바꾸기」 대화상자를 에이전트 문구로 연다 — 제목은 그 에이전트의 기본 이름(고정 표). */
    fun botNicknameTitle(name: String) = "「${name}」 이름 바꾸기"
    const val botNicknameHint = "1~20자. 한글, 영문, 이모지를 쓸 수 있습니다. 가족 모두에게 이 이름으로 보이고, 에이전트의 영문 이름은 바뀌지 않습니다."
    const val botNicknamePlaceholder = "예: 등애🎭"
    fun botNicknameSaved(name: String) = "에이전트 이름을 바꿨습니다: $name"
    /** 403 `not_owner` — 주인이 바뀌었거나 주인이 아닌 기기. */
    const val nicknameNotOwner = "이 에이전트의 주인만 이름을 바꿀 수 있습니다."

    // ---- 한데 디자인 3차-A(2026-10-31, Android Material 3 관용구) · 2차-B 낮불 세부
    /** 등록되면 목록 위 M3 Snackbar 한 줄(허브의 `HubNotice.Enrolled` 를 이 문구로 보인다). */
    const val enrolledSnackbar = "등록됐어요. 불 곁으로 오세요"
    /** 「이 기기 지우기」 AlertDialog(반경 28) — 제목 24 · 본문 15 · TextButton 「취소」/「지우기」(error 색). */
    const val wipeDialogTitle = "이 기기를 지울까요"
    const val wipeDialogBody = "이 기기의 키와 대화가 모두 지워집니다. 다시 쓰려면 새 기기로 등록하고 다른 기기에서 승인받아야 합니다."
    const val wipeDialogConfirm = "지우기"

    // #1031 B: 등록 전 「이름 다시 입력」 — 체인에 오른 적 없는 기기의 등록 대기 화면에만(웹 #1021 `strings.rechoose` · iOS `Strings.rechoose*` 와 같은 문장).
    const val rechooseButton = "이름 다시 입력"
    const val rechooseDialogTitle = "이름 다시 입력"
    fun rechooseDialogBody(actor: String) =
        "지금 이름($actor)을 지우고 이름 입력 화면으로 돌아갑니다.\n• 이 기기는 아직 등록되지 않아 잃는 대화가 없습니다.\n• 기기 이름과 지문이 새로 만들어집니다. 운영자에게 등록 정보를 이미 보냈다면 새 등록 정보를 다시 보내세요.\n계속할까요?"
    const val rechooseDialogConfirm = "지우고 이름 다시 입력"
    const val rechooseDone = "지웠습니다. 이름을 다시 입력하세요."
    const val rechooseUnavailable = "지금은 이름을 다시 입력할 수 없습니다. 이 기기가 이미 등록됐거나 등록 여부를 확인하지 못했습니다. 잠시 뒤 다시 시도하세요."

    // ---- #870(AGENT-CHOICES §7): 방 목록 「답변 필요」 — 웹 strings.rooms.answerBadge · iOS Strings+Agent 와 같은 말
    /** 열린 질문이 있는 방의 알약(§9.4 — 답할 때까지 남는다). */
    const val answerNeededPill = "답변 필요"
    /** #1039(§10.6): 열린 질문이 여럿이면 「답변 필요 N」(웹 strings.rooms.answerBadgeCount · iOS Strings.answerNeededPill(count:)). */
    fun answerNeededCount(count: Int): String = if (count >= 2) "$answerNeededPill $count" else answerNeededPill
    /** 답을 기다리는 방의 미리보기 = 질문 문장(`AgentQuestion`). 요청 글이 없는 허락 요청은 번호로 부른다. */
    fun turnPreview(turn: AgentChoices.Turn, messages: List<MessageUi>): String = AgentQuestion.turnQuestion(turn, messages)
        .ifEmpty { (turn as? AgentChoices.Turn.Approval)?.let { approvalNeededPreview(it.number, "") }.orEmpty() }
    /** §7.1(#954): 「직접 답변」으로 물은 질문의 도크 한 줄 「직접 답변 · 질문」. */
    fun askNeededPreview(question: String): String = "$directAnswerLabel · $question"
    /** #954 4번 · #1058: 열린 허락 요청의 도크 한 줄 「허락 요청 #3 · 기기를 방에 초대」. */
    fun approvalNeededPreview(number: Long, label: String): String = if (label.isEmpty()) "허락 요청 #$number" else "허락 요청 #$number · $label"

    // 허락 카드(#1058, 웹 strings.js `approval.*` · iOS Strings.approval* 와 같은 문구): 에이전트 봇의 `⚠️ 승인 필요 #n` 요청.
    // 버튼은 「승인 n」/「거절 n」 글을 보낸다(`AgentApproval.compose`).
    fun approvalTitle(name: String): String = if (name.isEmpty()) "허락을 구합니다" else "$name${subjectParticle(name)} 허락을 구합니다"
    fun approvalNumber(n: Long): String = "#$n"
    const val approvalTarget = "대상"
    const val approvalSummary = "내용"
    const val approvalImpact = "영향"
    const val approvalAllow = "허락"
    const val approvalDeny = "거절"
    fun approvalAllowLabel(n: Long): String = "허락, 「승인 $n」 보내기"
    fun approvalDenyLabel(n: Long): String = "거절, 「거절 $n」 보내기"
    const val approvalSending = "답을 보냈습니다 · 처리 기다리는 중"
    const val approvalAllowed = "허락했습니다"
    const val approvalDenied = "거절했습니다"
    const val approvalClosed = "더는 답할 수 없는 요청입니다"

    // ---- 방 목록(리디자인 4차 1a · #954 ⑤ → 「A 둘레」 #1174) — 웹 strings.rooms.working · waiting · turnTitle · turnWait · kindLabel · noMessages 와 같은 말
    const val roomWorking = "작업 중"
    const val roomWaiting = "대기 중"
    /** 맨 위 「내 차례」 줄들의 접근성 이름(개수 없음). */
    const val turnTitle = "내 차례, 답을 기다리는 방"
    /** 「내 차례」 줄에서 방 이름에 붙는 말: 「하람✴️」 + 「이 답을 기다립니다」. */
    fun roomTurnWait(name: String) = "${subjectParticle(name)} 답을 기다립니다"
    /** 글이 없는 방의 미리보기. */
    const val roomNoMessages = "아직 아무도 말하지 않았어요"

    /**
     * 목록의 마지막 글 시각: 「방금」 · 「5분 전」 · 「3시간 전」 · 「6일 전」 · 그 앞은 날짜 — iOS `Strings.relativeTime` 과 같은 답.
     * 보낸 기기의 시계가 앞서 미래인 글은 「방금」이다.
     */
    fun relativeTime(ms: Long, now: Long, zone: ZoneId = ZoneId.systemDefault()): String {
        val minutes = (now - ms) / 60_000
        val day = 24 * 60
        return when {
            minutes < 1 -> "방금"
            minutes < 60 -> "${minutes}분 전"
            minutes < day -> "${minutes / 60}시간 전"
            minutes < 7 * day -> "${minutes / day}일 전"
            else -> monthDay(Instant.ofEpochMilli(ms).atZone(zone).toLocalDate(), Instant.ofEpochMilli(now).atZone(zone).toLocalDate())
        }
    }

    /** 미리보기 한 줄: 여러 줄을 잇고 줄 앞의 `#` `>` `|` 와 `**` · `` ` `` 를 걷어 낸다(웹 `previewLine` · iOS 와 같은 답). [name] 이 비면 앞에 붙이지 않는다. */
    fun previewLine(name: String, body: String): String {
        val flat = body.lineSequence().map { line -> line.trimStart { it.isWhitespace() || it in "#>|" }.trimEnd() }
            .filter { it.isNotEmpty() }.joinToString(" ").replace("**", "").replace("`", "")
        return if (name.isEmpty()) flat else "$name: $flat"
    }

    /** 방 표지의 종류(보조기기용 — 그림은 장식이다). */
    fun roomKindLabel(kind: RoomBoard.RoomKind): String = when (kind) {
        RoomBoard.RoomKind.AGENT -> "에이전트 방"
        RoomBoard.RoomKind.PERSON -> "대화방"
        RoomBoard.RoomKind.SERVICE -> "알림만 오는 방"
    }
    /** 들어가지 못했거나 멈춘 방의 상태 칸(웹 strings.rooms.pending · halted · closed). */
    const val roomStatePending = "초대 대기"
    const val roomStateHalted = "정지"
    const val roomStateClosed = "닫힘"

    // ---- 활동 줄(리디자인 4차 1a · #954 ⑥) — 웹 strings.chat.activity 와 같은 말
    fun activityLabel(kind: ActivityLine.Kind): String = when (kind) {
        ActivityLine.Kind.TYPING -> "입력 중"
        ActivityLine.Kind.THINKING -> "생각하는 중"
        ActivityLine.Kind.WORKING -> "작업 중"
        ActivityLine.Kind.WAITING -> "대기 중"
    }

    // ---- 하드웨어 키보드(#833 — iOS `Strings+Agent.swift`·`Strings+Copy.swift` 와 같은 말)
    /** 설정 「화면」 — 하드웨어 키보드로 대화를 읽을 때 ↑/↓ 한 번의 이동(`HardwareKeys.ArrowScrollStep`). */
    const val arrowStepLabel = "↑/↓ 키 이동"
    fun arrowStepChip(step: HardwareKeys.ArrowScrollStep) = when (step) {
        HardwareKeys.ArrowScrollStep.SMALL -> "작게"
        HardwareKeys.ArrowScrollStep.MEDIUM -> "보통"
        HardwareKeys.ArrowScrollStep.LARGE -> "크게"
        HardwareKeys.ArrowScrollStep.BUBBLE -> "말풍선"
    }
    fun arrowStepHint(step: HardwareKeys.ArrowScrollStep) = when (step) {
        HardwareKeys.ArrowScrollStep.SMALL -> "키보드 ↑/↓ 한 번에 화면의 1/6씩 움직입니다."
        HardwareKeys.ArrowScrollStep.MEDIUM -> "키보드 ↑/↓ 한 번에 화면의 1/3씩 움직입니다. 기본값입니다."
        HardwareKeys.ArrowScrollStep.LARGE -> "키보드 ↑/↓ 한 번에 화면의 2/3씩 움직입니다."
        HardwareKeys.ArrowScrollStep.BUBBLE -> "키보드 ↑/↓ 한 번에 말풍선 하나씩 움직입니다(예전 방식)."
    }
    /** 선택 모드 Enter 로 여는 창 — 글 칸에서 Shift+방향키로 블록을 잡고 Ctrl+C 로 복사, Esc 로 닫기. */
    const val messageSelectCopy = "선택해서 복사"
    // 말풍선 꾹 누르기 메뉴(iOS `Strings+Copy` 와 같은 말).
    const val messageReply = "답장"
    const val messageCopy = "복사"
    const val messageShare = "공유"
    const val messageMenuHint = "메뉴 열기"
    const val messageCopyAll = "전체 복사"
}
