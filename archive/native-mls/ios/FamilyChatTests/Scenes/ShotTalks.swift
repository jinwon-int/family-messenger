// 장면에 넣는 대화와 방 목록(SceneShotsTests). 글은 웹 `web/hande/tools/scenes.js` 와 같다 — 한쪽을 고치면 다른 쪽도 고친다.
// 대화 · 사람 · 파일 · 주소는 모두 지어낸 것이다. 웹에만 있는 줄(「초대했어요」 알림)은 앱이 그리지 않으므로 뺐다.
import UIKit
import FamilyMLSCore
@testable import FamilyChat

@MainActor
enum ShotTalks {
    private static func text(_ hour: Int, _ minute: Int, _ who: DeviceID, _ body: String, day: Int = 0) -> ShotLine {
        ShotLine(at: ShotClock.at(hour, minute, day: day), sender: who, content: .text(body))
    }

    private static func file(_ hour: Int, _ minute: Int, _ who: DeviceID, _ data: Data) -> ShotLine {
        ShotLine(at: ShotClock.at(hour, minute), sender: who, content: .file(data))
    }

    // MARK: 방

    static let report = """
    ## 가계부 앱 정리 결과

    세 가지를 끝냈고 하나는 남겼습니다.

    | 항목 | 결과 | 메모 |
    |---|---|---|
    | 로그인 화면 문구 | 끝 | 세 줄을 한 줄로 줄임 |
    | 월별 합계 오류 | 끝 | 말일에 하루가 빠지던 문제 |
    | 사진 첨부 | 보류 | 용량 제한을 먼저 정해야 함 |

    - 시험 214건이 모두 통과했습니다.
    - 바뀐 파일은 네 개입니다.

    ```js
    export const LIMITS = {photoMb: 20, perMonth: 300};
    export const THEMES = ['light', 'dark'];
    ```
    """

    static let copyQuestion = """
    로그인 화면 문구를 골라 주세요. 고르시면 바로 바꾸고 시험까지 돌립니다.

    **[답변 필요]** 하나만 선택
    1. (권장) 새 문구로 바꾸고 오늘 배포
    2. 새 문구로 바꾸되 배포는 내일
    3. 지금 문구를 그대로 둠
    """

    /// 업무방 — 보고서 카드 · 질문 카드 · 작업 중.
    static func work() -> ShotRoom {
        ShotRoom(ShotCast.Room.haram, ShotCast.with(ShotCast.haram), [
            text(16, 40, ShotCast.me, "어제 맡긴 가계부 앱 정리, 결과 알려 줘"),
            text(16, 42, ShotCast.haram, report),
            text(16, 50, ShotCast.me, "사진 첨부는 왜 보류야?"),
            text(16, 51, ShotCast.haram, """
            한 장에 **20MB**까지 받을지, 자동으로 줄여서 받을지 정해지지 않았습니다. 지금 코드는 `photoMb` 값 하나만 바꾸면 됩니다.

            📘 github-issue-evidence · web-routing
            """),
            text(17, 3, ShotCast.haram, copyQuestion),
        ]).with { $0.statuses = [(ShotCast.haram, "⏳ Working — 12s | Bash: npm test")] }
    }

    /// 질문들 — 답한 질문(#301) · 닫은 질문(#303) · 직접 답변 · 여러 개 선택. 답은 앱이 보내는 글 그대로(`AgentChoices.composeQuoted`).
    static func questions() -> ShotRoom {
        ShotRoom(ShotCast.Room.haram, ShotCast.with(ShotCast.haram), [
            text(14, 2, ShotCast.haram, """
            배포 시간을 정해 주세요.

            **[답변 필요]** 하나만 선택
            1. (권장) 오늘 밤 11시
            2. 내일 오전 9시
            """),
            text(14, 5, ShotCast.me, """
            > 하람✴️ #301: [답변 필요] 하나만 선택 · 2개

            1. (권장) 오늘 밤 11시
            """),
            text(14, 20, ShotCast.haram, """
            정리할 폴더를 골라 주세요.

            **[답변 필요]** 여러 개 선택 가능
            1. 화면 캡처
            2. 내려받은 파일
            """),
            text(14, 25, ShotCast.myWeb, """
            > 하람✴️ #303: [답변 필요] 여러 개 선택 · 2개

            답변 안 함
            """),
            text(16, 58, ShotCast.haram, """
            예약을 마무리하려면 하나가 더 필요합니다.

            **[직접 답변]** 숙소 예약 번호를 알려 주세요.
            """),
            text(17, 2, ShotCast.haram, """
            여행 준비에서 이어서 할 일을 골라 주세요.

            **[답변 필요]** 여러 개 선택 가능
            1. (권장) 기차표 알림 켜기
            2. (권장) 숙소 근처 식당 세 곳 찾기
            3. 날씨가 나쁠 때의 일정도 만들기
            4. 짐 목록을 가족 방에 올리기
            """),
        ])
    }

    /// 허락 카드 — 허락한 것(#11) · 기다리는 것(#12).
    static func approval() -> ShotRoom {
        ShotRoom(ShotCast.Room.haram, ShotCast.with(ShotCast.haram), [
            text(15, 30, ShotCast.haram, """
            ⚠️ 승인 필요 #11: 새 기기를 가족 방에 초대
            대상: 방 가족 · 기기 dad-ipad-9c8b7a
            내용: 아빠의 새 아이패드를 방에 초대
            영향: 초대한 뒤부터 오는 글을 이 기기에서 읽을 수 있음
            답장: 「승인 11」 또는 「거절 11」 (owner 만)
            """),
            text(15, 31, ShotCast.me, "승인 11"),
            text(15, 31, ShotCast.haram, "승인 #11: 허용했습니다."),
            text(16, 58, ShotCast.me, "지난달 사진 중에 흐린 것 지워 줘"),
            text(17, 1, ShotCast.haram, """
            ⚠️ 승인 필요 #12: 사진 38장을 휴지통으로 옮기기
            대상: 가족 사진첩 2026년 11월
            내용: 흐리게 찍힌 사진 38장을 휴지통으로 옮김
            영향: 30일 안에는 되돌릴 수 있고, 그 뒤에는 지워짐
            답장: 「승인 12」 또는 「거절 12」 (owner 만)
            """),
        ])
    }

    /// 링크와 딸린 글이 있는 선택지.
    static func stays() -> ShotRoom {
        ShotRoom(ShotCast.Room.haram, ShotCast.with(ShotCast.haram), [
            text(17, 4, ShotCast.haram, """
            숙소를 정해 주세요. 두 곳 모두 이틀 전까지 취소할 수 있습니다.

            **[답변 필요]** 하나만 선택
            1. (권장) **바다 앞 숙소** · [사진 보기](https://stay.example.com/sea)
               - 아침 식사 포함
               - 역에서 차로 15분
            2. 역 앞 숙소 · [사진 보기](https://stay.example.com/station)

            금요일까지 정하면 지금 가격으로 예약됩니다.
            """),
        ])
    }

    /// 가족방 — 사진 · 링크 카드 · 입력 중 · 날짜.
    static func family() -> ShotRoom {
        ShotRoom(ShotCast.Room.family, ShotCast.family, [
            text(19, 34, ShotCast.mom, "내일 저녁에 다 같이 밥 먹자", day: -1),
            text(19, 40, ShotCast.dad, "좋아요. 장은 내가 봐 올게", day: -1),
            text(16, 10, ShotCast.mom, "오늘 7시 괜찮지? 여기 어때\n\(ShotPictures.restaurant.absoluteString)"),
            text(16, 20, ShotCast.me, "저는 7시 반쯤 도착해요"),
            text(16, 21, ShotCast.me, "하람, 식당 근처 주차할 곳 알려 줘"),
            text(16, 22, ShotCast.haram, "식당 건너편 공영주차장이 가장 가까워요. 걸어서 2분이고, 저녁 6시 이후에는 1시간 무료예요."),
            file(16, 24, ShotCast.mom, ShotPictures.eveningSky),
            text(16, 30, ShotCast.mom, "고마워 👍 그럼 7시에 보자"),
        ]).with { $0.typing = [ShotCast.dad] }
    }

    /// 가족방에 연달아 온 사진 다섯 장.
    static func album() -> ShotRoom {
        ShotRoom(ShotCast.Room.family, ShotCast.family, [
            file(16, 24, ShotCast.mom, ShotPictures.eveningSky),
            file(16, 24, ShotCast.mom, ShotPictures.restaurantCover),
            file(16, 24, ShotCast.mom, ShotPictures.eveningSky),
            file(16, 24, ShotCast.mom, ShotPictures.restaurantCover),
            file(16, 24, ShotCast.mom, ShotPictures.eveningSky),
        ])
    }

    /// 그룹방 — 사람 셋, 에이전트 둘.
    static func group() -> ShotRoom {
        ShotRoom(ShotCast.Room.trip, ShotCast.family + [ShotCast.nuri], [
            text(16, 30, ShotCast.dad, "이번 주말에 거실 전등 바꾸려는데 뭐부터 해야 하지"),
            text(16, 31, ShotCast.haram, "차단기를 먼저 내리고, 지금 전등의 소켓 규격을 확인하세요. 규격은 전구 옆면에 `E26`처럼 적혀 있어요."),
            text(16, 33, ShotCast.nuri, """
            집 재고 목록에는 `E26` LED 전구가 **세 개** 남아 있습니다.

            1. 거실 서랍에 두 개
            2. 창고 선반에 한 개
            """),
            text(16, 35, ShotCast.mom, "그럼 새로 안 사도 되겠네 👍"),
            // 지어낸 이름은 앱의 고정 이름표에 없어 「하람은」으로는 부른 것이 되지 않는다 — 노드 이름으로 부른다.
            text(16, 40, ShotCast.me, "haram은 작업 순서를 정리하고, nuri는 사다리 있는지 찾아 줘"),
        ]).with {
            $0.statuses = [(ShotCast.haram, "⏳ Working — 8s | Read: 작업-순서.md"),
                           (ShotCast.nuri, "⏳ Waiting for results · 창고 재고 확인")]
        }
    }

    /// 알림 봇 방 — 알림 보고서 · 확인 질문.
    static func alerts() -> ShotRoom {
        ShotRoom(ShotCast.Room.alerts, ShotCast.with(ShotCast.alertBot), [
            text(9, 0, ShotCast.alertBot, """
            #a1b2c3 어제 알림 요약

            - 저장 공간 85%: 한 번
            - 백업 완료: 세 번
            - 다시 시작: 없음
            """),
            text(13, 10, ShotCast.alertBot, "[부엌 태블릿] #p7q8r9 백업 완료\n사진 214장, 1.8GB를 올렸습니다."),
            text(14, 5, ShotCast.alertBot, """
            [거실 서버] #k3m9x2 저장 공간 85%
            일주일 안에 가득 찰 수 있습니다. 가장 큰 폴더는 영상(212GB)입니다.

            [답변 필요] 하나만 선택
            1. ok k3m9x2
            2. hold k3m9x2
            """),
        ])
    }

    /// 소식 방 — 접힌 보고서.
    static func news() -> ShotRoom {
        func digest(_ title: String, day: Int) -> ShotLine {
            text(8, 0, ShotCast.nuri, """
            # \(title)

            ## 눈에 띄는 글

            1. 겨울철 창문 결로를 줄이는 방법
            2. 집에서 만드는 귤잼

            | 분류 | 글 수 |
            |---|---|
            | 살림 | 12 |
            | 여행 | 7 |
            """, day: day)
        }
        return ShotRoom(ShotCast.Room.news, ShotCast.with(ShotCast.nuri), [
            digest("12월 20일 아침 소식", day: -2), digest("12월 21일 아침 소식", day: -1), digest("12월 22일 아침 소식", day: 0),
            text(8, 20, ShotCast.me, "귤잼 글은 주소도 같이 보내 줘"),
            text(8, 21, ShotCast.nuri, "여기 있습니다. https://recipe.example.com/tangerine-jam"),
        ])
    }

    /// 열 수 없는 사진 · 문서 · 파일 · 동영상 · 못 읽는 글. 보내지 못한 글과 보내는 중인 글은 장면이 실제로 보내서 만든다.
    static func states() -> ShotRoom {
        ShotRoom(ShotCast.Room.family, ShotCast.family, [
            text(16, 30, ShotCast.mom, "사진 잘 받았어?"),
            file(16, 31, ShotCast.mom, ShotPictures.brokenPhoto),
            file(16, 33, ShotCast.dad, ShotPictures.document),
            file(16, 34, ShotCast.dad, ShotPictures.archive),
            file(16, 35, ShotCast.dad, ShotPictures.video),
            ShotLine(at: ShotClock.at(16, 36), sender: ShotCast.mom, content: .unreadable),
            text(16, 40, ShotCast.me, "확인했어요"),
        ])
    }

    /// 넘침 확인 — 긴 글 · 긴 주소 · 넓은 표 · 긴 코드.
    static func stress() -> ShotRoom {
        ShotRoom(ShotCast.Room.longName, ShotCast.family, [
            text(15, 0, ShotCast.mom, "이름이아주길고띄어쓰기가전혀없는문장을그대로붙여넣으면말풍선밖으로넘치는지확인하려고만든글입니다그래서일부러길게씁니다"),
            text(15, 1, ShotCast.me,
                 "https://maps.example.com/directions/seoul-station/gangneung-station?mode=train&date=2026-12-24&passengers=4&seat=window"),
            text(15, 5, ShotCast.haram, """
            ## 여섯 칸짜리 표와 긴 코드

            | 날짜 | 출발 | 도착 | 걸리는 시간 | 좌석 | 메모 |
            |---|---|---|---|---|---|
            | 12월 24일 | 서울 07:01 | 강릉 09:02 | 2시간 1분 | 5호차 12A, 12B, 13A, 13B | 창가 두 자리 |
            | 12월 26일 | 강릉 18:30 | 서울 20:31 | 2시간 1분 | 3호차 4C, 4D, 5C, 5D | 유아 동반 칸 |

            ```bash
            python3 make_itinerary.py --from "서울" --to "강릉" --date 2026-12-24 --people 4 --seat window --output ~/Documents/2026-winter-trip/itinerary-final-v3.xlsx
            ```

            > 표가 화면보다 넓으면 표만 옆으로 밀려야 합니다.

            ### 다음에 할 일

            1. 좌석 확인
            2. 숙소에 도착 시간 알리기
               - 전화
               - 문자
            """),
        ])
    }

    /// 글이 없는 새 방.
    static func empty() -> ShotRoom { ShotRoom(ShotCast.Room.reading, [ShotCast.me], []) }

    // MARK: 방 목록

    /// 목록의 방들 — 순서 · 이름 · 마지막 글이 웹 `ROWS` 와 같다. 시각은 앱의 말(「2분 전」)로 나오도록 지금에서 거꾸로 센다.
    /// 앱은 그 방에서 말한 사람으로 방의 종류를 정하므로 에이전트 방마다 내 말을 하나씩 둔다. `asking` 이면 라온이 허락을 기다린다(웹 장면에는 없다).
    static func list(asking: Bool = false) -> [ShotRoom] {
        func line(_ minutesAgo: Int, _ who: DeviceID, _ body: String) -> ShotLine {
            ShotLine(at: ShotClock.ago(minutesAgo), sender: who, content: .text(body))
        }
        func agentRoom(_ id: RoomID, _ agent: DeviceID, _ minutesAgo: Int, _ body: String) -> ShotRoom {
            ShotRoom(id, ShotCast.with(agent), [line(minutesAgo + 5, ShotCast.me, "부탁해"), line(minutesAgo, agent, body)])
        }
        let haram = agentRoom(ShotCast.Room.haram, ShotCast.haram, 0, copyQuestion).with { $0.unread = true }
        let nuri = agentRoom(ShotCast.Room.nuri, ShotCast.nuri, 2, "사진 정리를 시작했어요")
            .with { $0.statuses = [(ShotCast.nuri, "⏳ Working — 3m 10s | Bash: python3 sort_photos.py --year 2026")] }
        let family = ShotRoom(ShotCast.Room.family, ShotCast.family, [
            line(47, ShotCast.me, "저는 7시 반쯤 도착해요"),
            line(45, ShotCast.haram, "식당 건너편 공영주차장이 가장 가까워요."),
            line(40, ShotCast.dad, "장은 내가 봐 올게"),
            line(35, ShotCast.mom, "고마워 👍 그럼 7시에 보자"),
        ]).with { $0.unread = true }
        let daon = agentRoom(ShotCast.Room.daon, ShotCast.daon, 113, "여행 일정표를 만들어 두었어요")
            .with { $0.statuses = [(ShotCast.daon, "⏳ Waiting for results · 예매 확인 메일")] }
        let alerts = ShotRoom(ShotCast.Room.alerts, ShotCast.with(ShotCast.alertBot), [
            line(180, ShotCast.alertBot, "[거실 서버] #k3m9x2 저장 공간 85%"),
        ]).with { $0.unread = true }
        let ledger = ShotRoom(ShotCast.Room.ledger, ShotCast.with(ShotCast.ledgerBot), [
            line(223, ShotCast.ledgerBot, "편의점 4,800원"),
        ]).with { $0.muted = true }
        let raon = agentRoom(ShotCast.Room.raon, ShotCast.raon, 325, asking ? receiptRequest : "주간 가계부 요약을 올렸습니다")
        let trip = ShotRoom(ShotCast.Room.trip, ShotCast.family, [
            line(1_569, ShotCast.me, "숙소는 어디로 할까요?"),
            line(1_565, ShotCast.mom, "바다가 보이면 좋겠다"),
            line(1_560, ShotCast.dad, "숙소는 바다 쪽으로 잡았어"),
        ])
        let maru = agentRoom(ShotCast.Room.maru, ShotCast.maru, 1_800, "휴대폰 백업을 확인했어요")
        return [haram, nuri, family, daon, alerts, ledger, raon, trip, maru]
    }

    private static func ago(_ minutes: Int, _ who: DeviceID, _ body: String) -> ShotLine {
        ShotLine(at: ShotClock.ago(minutes), sender: who, content: .text(body))
    }

    private static func question(_ text: String) -> String { "\(text)\n\n**[답변 필요]** 하나만 선택\n1. 네\n2. 아니요" }

    /// 바쁜 목록: 작업 중 다섯 사이에서 답변 필요 하나가 먼저 보이는가(#1233). 이름과 글은 웹 `BUSY` 와 같다.
    static func busy() -> [ShotRoom] {
        let rows: [(RoomID, Int, String, String?, Bool)] = [
            ("하람✴️", 1, "시험을 돌립니다", "⏳ Working — 41s | Bash: npm test", false),
            ("누리✳️", 1, "사진 정리를 시작했어요", "⏳ Working — 3m 10s | Bash: python3 sort_photos.py --year 2026", false),
            ("다온✴️", 13, "예매 확인 메일을 정리했습니다", nil, true),
            ("라온✳️", 1, "12월 영수증을 읽고 있습니다", "⏳ Working — 12s", false),
            ("마루✴️", 115, "휴대폰 백업을 확인했어요", nil, false),
            ("가온✳️", 1, question("숙소를 바다 쪽으로 바꿀까요?"), nil, true),
            ("나래✴️", 1, "어제 바뀐 것을 봅니다", "⏳ Working — 1m 2s | Bash: git log --since=yesterday", false),
            ("도담✳️", 154, "장보기 목록을 저장했습니다", nil, false),
            ("미르✴️", 1, "사진 312장을 날짜별로 나눕니다", "⏳ Working — 8s", false),
            ("아라✳️", 198, "내일 날씨와 옷차림을 적었습니다", nil, true),
        ]
        return rows.map { id, minutes, body, status, unread in
            ShotRoom(id, ShotCast.with(ShotCast.haram), [ago(minutes + 5, ShotCast.me, "부탁해"), ago(minutes, ShotCast.haram, body)]).with {
                $0.unread = unread
                if let status { $0.statuses = [(ShotCast.haram, status)] }
            }
        }
    }

    /// 사람들이 있는 방의 다섯 상태. 이름과 글은 웹 `GROUPS` 와 같다.
    static func groups() -> [ShotRoom] {
        func room(_ id: RoomID, _ last: ShotLine) -> ShotRoom {
            ShotRoom(id, ShotCast.family, [ago(300, ShotCast.me, "안녕하세요"), ago(299, ShotCast.haram, "도울 일이 있으면 말씀하세요"),
                                           ago(298, ShotCast.dad, "반가워"), ago(297, ShotCast.mom, "나도 왔어"), last])
        }
        return [
            room(ShotCast.Room.family, ago(35, ShotCast.mom, "고마워 👍 그럼 7시에 보자")),
            room(ShotCast.Room.trip, ago(44, ShotCast.dad, "숙소는 바다 쪽으로 잡았어")).with { $0.unread = true },
            room("주말 장보기", ago(2, ShotCast.mom, "우유도 부탁해")).with { $0.statuses = [(ShotCast.haram, "⏳ Working — 20s | Bash: ls")] },
            room("영화 고르기", ago(2, ShotCast.dad, "저녁 시간이 좋겠어")).with { $0.statuses = [(ShotCast.haram, "⏳ Waiting for results · 상영 시간표")] },
            room("생일 준비", ago(1, ShotCast.haram, question("케이크는 어느 것으로 할까요?"))).with { $0.unread = true },
        ]
    }

    private static let receiptRequest = """
    ⚠️ 승인 필요 #7: 영수증 사진 24장을 휴지통으로 옮기기
    대상: 가계부 2026년 11월
    내용: 금액을 옮겨 적은 영수증 사진 24장을 휴지통으로 옮김
    영향: 30일 안에는 되돌릴 수 있고, 그 뒤에는 지워짐
    답장: 「승인 7」 또는 「거절 7」 (owner 만)
    """

    /// 이 기기가 내보내진 방. 앱은 멈춘 방이 하나라도 있으면 어느 화면에서나 맨 위에 알림을 띄우므로 따로 둔 장면에만 넣는다.
    static func haltedRoom() -> ShotRoom {
        ShotRoom(ShotCast.Room.saeron, ShotCast.with(ShotCast.saeron), [
            ShotLine(at: ShotClock.ago(12 * 24 * 60), sender: ShotCast.saeron, content: .text("지난주 정리 글")),
        ]).with { $0.halted = SyncHaltReason.removedFromRoom }
    }
}

/// 장면에 넣는 그림과 파일. 모두 코드로 만든다(저장소에 그림을 두지 않는다).
@MainActor
enum ShotPictures {
    static let restaurant = URL(string: "https://table.example.com/dongnae-kalguksu")!

    /// 저녁 하늘 사진(1200×800).
    static let eveningSky: Data = picture(CGSize(width: 1_200, height: 800)) { context, size in
        gradient(context, size, [(0.0, 0x27, 0x30, 0x5E), (0.45, 0x8A, 0x4F, 0x7D), (0.72, 0xF0, 0x8A, 0x5D), (1.0, 0xFF, 0xD0, 0x8A)])
        color(0xFF, 0xEE, 0xC2).setFill()
        UIBezierPath(ovalIn: CGRect(x: 800, y: 455, width: 120, height: 120)).fill()
        let hills = UIBezierPath()
        hills.move(to: CGPoint(x: 0, y: 620))
        hills.addCurve(to: CGPoint(x: 600, y: 600), controlPoint1: CGPoint(x: 200, y: 500), controlPoint2: CGPoint(x: 400, y: 660))
        hills.addCurve(to: CGPoint(x: 1_200, y: 570), controlPoint1: CGPoint(x: 800, y: 540), controlPoint2: CGPoint(x: 1_000, y: 640))
        hills.addLine(to: CGPoint(x: 1_200, y: 800))
        hills.addLine(to: CGPoint(x: 0, y: 800))
        hills.close()
        color(0x1F, 0x25, 0x44).setFill()
        hills.fill()
    }

    /// 링크 카드에 붙는 식당 그림(1200×630).
    static let restaurantCover: Data = picture(CGSize(width: 1_200, height: 630)) { context, size in
        gradient(context, size, [(0.0, 0xE9, 0xD8, 0xB8), (1.0, 0xCB, 0xA6, 0x72)])
        color(0xF8, 0xF3, 0xE8).setFill()
        UIBezierPath(ovalIn: CGRect(x: 390, y: 105, width: 420, height: 420)).fill()
        color(0xE3, 0xBE, 0x7E).setFill()
        UIBezierPath(ovalIn: CGRect(x: 440, y: 155, width: 320, height: 320)).fill()
        color(0xF6, 0xE7, 0xC6).setStroke()
        for index in 0..<7 {
            let y = CGFloat(215 + index * 32)
            let noodle = UIBezierPath()
            noodle.move(to: CGPoint(x: 480, y: y))
            noodle.addCurve(to: CGPoint(x: 720, y: y), controlPoint1: CGPoint(x: 560, y: y - 26), controlPoint2: CGPoint(x: 640, y: y + 26))
            noodle.lineWidth = 11
            noodle.stroke()
        }
    }

    /// 머리만 사진인 파일 — 앱이 사진으로 알고 열려다 실패한다.
    static let brokenPhoto = Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: 0x20, count: 2_400_000)

    /// 한 쪽짜리 문서.
    static let document: Data = {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            UIColor.white.setFill()
            context.fill(page)
            ("숙소 예약 확인서" as NSString).draw(at: CGPoint(x: 60, y: 70), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 34)])
            UIColor(white: 0.75, alpha: 1).setFill()
            for (index, width) in [420, 380, 440, 300, 410, 360].enumerated() {
                context.fill(CGRect(x: 60, y: 160 + index * 44, width: width, height: 14))
            }
        }
    }()

    /// 3초짜리 동영상(`VideoTests` 와 같은 파일).
    static let video: Data = Bundle(for: VideoTests.self).url(forResource: "sample-video", withExtension: "mov").flatMap { try? Data(contentsOf: $0) } ?? Data()

    /// 종류만 알 수 있는 파일(압축 파일 머리).
    static let archive = Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 0x20, count: 42_000)

    /// 링크 카드를 미리 받아 둔다 — 촬영은 네트워크를 쓰지 않는다. 카드의 글은 웹 촬영 도구가 넣는 것과 같다.
    static func warmLinkCard() async {
        _ = await LinkPreviewStore.shared.load(restaurant, fetch: { url in
            LinkPreview(url: url.absoluteString, site: url.host, title: "동네칼국수 — 바지락 칼국수와 손만두",
                        description: "매일 11시부터 21시까지. 단체석은 하루 전에 예약해 주세요.", image: "/v2/preview/image?u=shot")
        }, fetchImage: { _ in restaurantCover })
    }

    private static func color(_ red: Int, _ green: Int, _ blue: Int) -> UIColor {
        UIColor(red: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }

    /// 위에서 아래로 흐르는 색.
    private static func gradient(_ context: CGContext, _ size: CGSize, _ stops: [(at: CGFloat, red: Int, green: Int, blue: Int)]) {
        let colors = stops.map { color($0.red, $0.green, $0.blue).cgColor } as CFArray
        guard let ramp = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: stops.map { $0.at }) else { return }
        context.drawLinearGradient(ramp, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
    }

    private static func picture(_ size: CGSize, _ draw: (CGContext, CGSize) -> Void) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.9) { draw($0.cgContext, size) }
    }
}
