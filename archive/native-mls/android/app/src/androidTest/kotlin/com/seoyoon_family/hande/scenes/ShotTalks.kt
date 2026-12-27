// 장면에 넣는 대화와 방 목록(ShotRunner). 글은 웹 `web/hande/tools/scenes.js` 와 같다 — 한쪽을 고치면 다른 쪽도 고친다.
// 대화 · 사람 · 파일 · 주소는 모두 지어낸 것이다. 웹에만 있는 것(「초대했어요」 알림 · 입력 중 표시)은 앱이 그리지 않으므로 뺐다.
package com.seoyoon_family.hande.scenes

import com.seoyoon_family.hande.core.OutgoingUi
import com.seoyoon_family.hande.core.RoomListSlot
import com.seoyoon_family.hande.core.StatusUi
import com.seoyoon_family.hande.core.Strings

object ShotTalks {
    private fun text(hour: Int, minute: Int, who: String, body: String, day: Int = 0) = ShotLine(ShotClock.at(hour, minute, day), who, body.trimIndent())

    private fun file(hour: Int, minute: Int, who: String, file: ShotFile) = ShotLine(ShotClock.at(hour, minute), who, body = "", file = file)

    // ---- 방 ----

    const val REPORT_TITLE = "가계부 앱 정리 결과"
    private const val REPORT = """
        ## $REPORT_TITLE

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

    private const val COPY_QUESTION = """
        로그인 화면 문구를 골라 주세요. 고르시면 바로 바꾸고 시험까지 돌립니다.

        **[답변 필요]** 하나만 선택
        1. (권장) 새 문구로 바꾸고 오늘 배포
        2. 새 문구로 바꾸되 배포는 내일
        3. 지금 문구를 그대로 둠
    """

    /** 업무방 — 보고서 카드 · 질문 카드 · 작업 중. */
    fun work(): ShotRoom = ShotRoom.of(
        "haram",
        listOf(
            text(16, 40, ShotCast.ME, "어제 맡긴 가계부 앱 정리, 결과 알려 줘"),
            text(16, 42, ShotCast.HARAM, REPORT),
            text(16, 50, ShotCast.ME, "사진 첨부는 왜 보류야?"),
            text(
                16, 51, ShotCast.HARAM,
                """
                한 장에 **20MB**까지 받을지, 자동으로 줄여서 받을지 정해지지 않았습니다. 지금 코드는 `photoMb` 값 하나만 바꾸면 됩니다.

                📘 github-issue-evidence · web-routing
                """,
            ),
            text(17, 3, ShotCast.HARAM, COPY_QUESTION),
        ),
        statuses = listOf(StatusUi(ShotCast.HARAM, "⏳ Working — 12s | Bash: npm test")),
    )

    /** 질문들 — 답한 질문(#301) · 닫은 질문(#303) · 직접 답변 · 여러 개 선택. 답은 앱이 보내는 글 그대로다. */
    fun questions(): ShotRoom = ShotRoom.of(
        "haram",
        listOf(
            text(
                14, 2, ShotCast.HARAM,
                """
                배포 시간을 정해 주세요.

                **[답변 필요]** 하나만 선택
                1. (권장) 오늘 밤 11시
                2. 내일 오전 9시
                """,
            ),
            text(
                14, 5, ShotCast.ME,
                """
                > 하람✴️ #301: [답변 필요] 하나만 선택 · 2개

                1. (권장) 오늘 밤 11시
                """,
            ),
            text(
                14, 20, ShotCast.HARAM,
                """
                정리할 폴더를 골라 주세요.

                **[답변 필요]** 여러 개 선택 가능
                1. 화면 캡처
                2. 내려받은 파일
                """,
            ),
            text(
                14, 25, ShotCast.MY_WEB,
                """
                > 하람✴️ #303: [답변 필요] 여러 개 선택 · 2개

                답변 안 함
                """,
            ),
            text(
                16, 58, ShotCast.HARAM,
                """
                예약을 마무리하려면 하나가 더 필요합니다.

                **[직접 답변]** 숙소 예약 번호를 알려 주세요.
                """,
            ),
            text(
                17, 2, ShotCast.HARAM,
                """
                여행 준비에서 이어서 할 일을 골라 주세요.

                **[답변 필요]** 여러 개 선택 가능
                1. (권장) 기차표 알림 켜기
                2. (권장) 숙소 근처 식당 세 곳 찾기
                3. 날씨가 나쁠 때의 일정도 만들기
                4. 짐 목록을 가족 방에 올리기
                """,
            ),
        ),
    )

    /** 허락 카드 — 허락한 것(#11) · 기다리는 것(#12). */
    fun approval(): ShotRoom = ShotRoom.of(
        "haram",
        listOf(
            text(
                15, 30, ShotCast.HARAM,
                """
                ⚠️ 승인 필요 #11: 새 기기를 가족 방에 초대
                대상: 방 가족 · 기기 dad-ipad-9c8b7a
                내용: 아빠의 새 아이패드를 방에 초대
                영향: 초대한 뒤부터 오는 글을 이 기기에서 읽을 수 있음
                답장: 「승인 11」 또는 「거절 11」 (owner 만)
                """,
            ),
            text(15, 31, ShotCast.ME, "승인 11"),
            text(15, 31, ShotCast.HARAM, "승인 #11: 허용했습니다."),
            text(16, 58, ShotCast.ME, "지난달 사진 중에 흐린 것 지워 줘"),
            text(
                17, 1, ShotCast.HARAM,
                """
                ⚠️ 승인 필요 #12: 사진 38장을 휴지통으로 옮기기
                대상: 가족 사진첩 2026년 11월
                내용: 흐리게 찍힌 사진 38장을 휴지통으로 옮김
                영향: 30일 안에는 되돌릴 수 있고, 그 뒤에는 지워짐
                답장: 「승인 12」 또는 「거절 12」 (owner 만)
                """,
            ),
        ),
    )

    /** 링크와 딸린 글이 있는 선택지. */
    fun stays(): ShotRoom = ShotRoom.of(
        "haram",
        listOf(
            text(
                17, 4, ShotCast.HARAM,
                """
                숙소를 정해 주세요. 두 곳 모두 이틀 전까지 취소할 수 있습니다.

                **[답변 필요]** 하나만 선택
                1. (권장) **바다 앞 숙소** · [사진 보기](https://stay.example.com/sea)
                   - 아침 식사 포함
                   - 역에서 차로 15분
                2. 역 앞 숙소 · [사진 보기](https://stay.example.com/station)

                금요일까지 정하면 지금 가격으로 예약됩니다.
                """,
            ),
        ),
    )

    /** 가족방 — 사진 · 링크 카드 · 날짜. */
    fun family(): ShotRoom = ShotRoom.of(
        "family",
        listOf(
            text(19, 34, ShotCast.MOM, "내일 저녁에 다 같이 밥 먹자", day = -1),
            text(19, 40, ShotCast.DAD, "좋아요. 장은 내가 봐 올게", day = -1),
            text(16, 10, ShotCast.MOM, "오늘 7시 괜찮지? 여기 어때\n${ShotPictures.RESTAURANT}"),
            text(16, 20, ShotCast.ME, "저는 7시 반쯤 도착해요"),
            text(16, 21, ShotCast.ME, "하람, 식당 근처 주차할 곳 알려 줘"),
            text(16, 22, ShotCast.HARAM, "식당 건너편 공영주차장이 가장 가까워요. 걸어서 2분이고, 저녁 6시 이후에는 1시간 무료예요."),
            file(16, 24, ShotCast.MOM, ShotFile("저녁-하늘.jpg", 1_840_000, photo = true, bytes = ShotPictures.eveningSky)),
            text(16, 30, ShotCast.MOM, "고마워 👍 그럼 7시에 보자"),
        ),
    )

    /** 그룹방 — 사람 셋, 에이전트 둘. */
    fun group(): ShotRoom = ShotRoom.of(
        "trip",
        listOf(
            text(16, 30, ShotCast.DAD, "이번 주말에 거실 전등 바꾸려는데 뭐부터 해야 하지"),
            text(16, 31, ShotCast.HARAM, "차단기를 먼저 내리고, 지금 전등의 소켓 규격을 확인하세요. 규격은 전구 옆면에 `E26`처럼 적혀 있어요."),
            text(
                16, 33, ShotCast.NURI,
                """
                집 재고 목록에는 `E26` LED 전구가 **세 개** 남아 있습니다.

                1. 거실 서랍에 두 개
                2. 창고 선반에 한 개
                """,
            ),
            text(16, 35, ShotCast.MOM, "그럼 새로 안 사도 되겠네 👍"),
            text(16, 40, ShotCast.ME, "하람은 작업 순서를 정리하고, 누리는 사다리 있는지 찾아 줘"),
        ),
        statuses = listOf(
            StatusUi(ShotCast.HARAM, "⏳ Working — 8s | Read: 작업-순서.md"),
            StatusUi(ShotCast.NURI, "⏳ Waiting for results · 창고 재고 확인"),
        ),
    )

    /** 알림 봇 방 — 알림 보고서 · 확인 질문. */
    fun alerts(): ShotRoom = ShotRoom.of(
        "server-alerts",
        listOf(
            text(
                9, 0, ShotCast.ALERT_BOT,
                """
                #a1b2c3 어제 알림 요약

                - 저장 공간 85%: 한 번
                - 백업 완료: 세 번
                - 다시 시작: 없음
                """,
            ),
            text(13, 10, ShotCast.ALERT_BOT, "[부엌 태블릿] #p7q8r9 백업 완료\n사진 214장, 1.8GB를 올렸습니다."),
            text(
                14, 5, ShotCast.ALERT_BOT,
                """
                [거실 서버] #k3m9x2 저장 공간 85%
                일주일 안에 가득 찰 수 있습니다. 가장 큰 폴더는 영상(212GB)입니다.

                [답변 필요] 하나만 선택
                1. ok k3m9x2
                2. hold k3m9x2
                """,
            ),
        ),
    )

    /** 소식 방 — 접힌 보고서. */
    fun news(): ShotRoom {
        fun digest(title: String, day: Int) = text(
            8, 0, ShotCast.NURI,
            """
            # $title

            ## 눈에 띄는 글

            1. 겨울철 창문 결로를 줄이는 방법
            2. 집에서 만드는 귤잼

            | 분류 | 글 수 |
            |---|---|
            | 살림 | 12 |
            | 여행 | 7 |
            """,
            day,
        )
        return ShotRoom.of(
            ShotCast.ROOM_NEWS,
            listOf(
                digest("12월 20일 아침 소식", -2), digest("12월 21일 아침 소식", -1), digest("12월 22일 아침 소식", 0),
                text(8, 20, ShotCast.ME, "귤잼 글은 주소도 같이 보내 줘"),
                text(8, 21, ShotCast.NURI, "여기 있습니다. https://recipe.example.com/tangerine-jam"),
            ),
        )
    }

    /** 열 수 없는 사진 · 문서 · 파일 · 못 읽는 글 · 보내지 못한 글 · 보내는 중인 글. */
    fun states(): ShotRoom = ShotRoom.of(
        "family",
        listOf(
            text(16, 30, ShotCast.MOM, "사진 잘 받았어?"),
            file(16, 31, ShotCast.MOM, ShotFile("눈-온-마당.jpg", 2_400_000, photo = true)),
            file(16, 33, ShotCast.DAD, ShotFile("숙소-예약-확인서.pdf", 318_000, photo = false)),
            file(16, 34, ShotCast.DAD, ShotFile("짐-목록.xlsx", 42_000, photo = false)),
            ShotLine(ShotClock.at(16, 36), ShotCast.MOM, Strings.fileV2Invalid, unreadable = true),
            text(16, 40, ShotCast.ME, "확인했어요"),
        ),
        outgoing = listOf(OutgoingUi(1, "지금 지하철이라 잠깐 끊길 수 있어요", failed = true), OutgoingUi(2, "도착하면 연락할게요")),
    )

    const val STRESS_TITLE = "여섯 칸짜리 표와 긴 코드"

    /** 넘침 확인 — 긴 글 · 긴 주소 · 넓은 표 · 긴 코드. */
    fun stress(): ShotRoom = ShotRoom.of(
        ShotCast.ROOM_LONG_NAME,
        listOf(
            text(15, 0, ShotCast.MOM, "이름이아주길고띄어쓰기가전혀없는문장을그대로붙여넣으면말풍선밖으로넘치는지확인하려고만든글입니다그래서일부러길게씁니다"),
            text(15, 1, ShotCast.ME, "https://maps.example.com/directions/seoul-station/gangneung-station?mode=train&date=2026-12-24&passengers=4&seat=window"),
            text(
                15, 5, ShotCast.HARAM,
                """
                ## $STRESS_TITLE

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
                """,
            ),
        ),
    )

    /** 글이 없는 새 방. */
    fun empty(): ShotRoom = ShotRoom.of("reading", emptyList())

    // ---- 방 목록 ----

    /** 목록의 방들 — 순서 · 이름 · 마지막 글 · 시각이 웹 `ROWS` 와 같다. 앱은 말한 사람으로 방의 종류를 정하므로 방마다 내 말을 하나씩 둔다. */
    fun list(): List<ShotRoom> {
        fun room(id: String, who: String, hour: Int, minute: Int, body: String, day: Int = 0, unread: Boolean = false, status: String? = null) = ShotRoom.of(
            id, listOf(text(hour, minute - 5, ShotCast.ME, "부탁해", day), text(hour, minute, who, body, day)),
            statuses = listOfNotNull(status?.let { StatusUi(who, it) }), unread = unread,
        )
        return listOf(
            room("haram", ShotCast.HARAM, 17, 5, COPY_QUESTION, unread = true),
            room("nuri", ShotCast.NURI, 17, 5, "사진 정리를 시작했어요", status = "⏳ Working — 3m 10s | Bash: python3 sort_photos.py --year 2026"),
            ShotRoom.of(
                "family",
                listOf(
                    text(16, 20, ShotCast.ME, "저는 7시 반쯤 도착해요"), text(16, 22, ShotCast.HARAM, "식당 건너편 공영주차장이 가장 가까워요."),
                    text(16, 25, ShotCast.DAD, "장은 내가 봐 올게"), text(16, 30, ShotCast.MOM, "고마워 👍 그럼 7시에 보자"),
                ),
                unread = true,
            ),
            room("daon", ShotCast.DAON, 15, 12, "여행 일정표를 만들어 두었어요", status = "⏳ Waiting for results · 예매 확인 메일"),
            ShotRoom.of("server-alerts", listOf(text(14, 5, ShotCast.ALERT_BOT, "[거실 서버] #k3m9x2 저장 공간 85%")), unread = true),
            ShotRoom.of("ledger-alerts", listOf(text(13, 22, ShotCast.LEDGER_BOT, "편의점 4,800원"))),
            room("raon", ShotCast.RAON, 11, 40, "주간 가계부 요약을 올렸습니다"),
            ShotRoom.of(
                "trip",
                listOf(
                    text(15, 0, ShotCast.ME, "숙소는 어디로 할까요?", day = -1), text(15, 2, ShotCast.MOM, "바다가 보이면 좋겠다", day = -1),
                    text(15, 5, ShotCast.DAD, "숙소는 바다 쪽으로 잡았어", day = -1),
                ),
            ),
            room("maru", ShotCast.MARU, 11, 5, "휴대폰 백업을 확인했어요", day = -1),
            ShotRoom.of("reading", emptyList()).with { copy(joined = false) },
            room("saeron", ShotCast.SAERON, 17, 5, "지난주 정리 글", day = -12).with { copy(halted = REMOVED) },
        )
    }

    private fun question(text: String) = "$text\n\n**[답변 필요]** 하나만 선택\n1. 네\n2. 아니요"

    /** 바쁜 목록: 작업 중 다섯 사이에서 답변 필요 하나가 먼저 보이는가(#1233). 이름과 글은 웹 `BUSY` 와 같다. */
    fun busy(): List<ShotRoom> {
        fun room(id: String, hour: Int, minute: Int, body: String, status: String? = null, unread: Boolean = false) = ShotRoom.of(
            id, listOf(text(hour, minute - 2, ShotCast.ME, "부탁해"), text(hour, minute, ShotCast.HARAM, body)),
            statuses = listOfNotNull(status?.let { StatusUi(ShotCast.HARAM, it) }), unread = unread,
        )
        return listOf(
            room("haram", 17, 4, "시험을 돌립니다", "⏳ Working — 41s | Bash: npm test"),
            room("nuri", 17, 4, "사진 정리를 시작했어요", "⏳ Working — 3m 10s | Bash: python3 sort_photos.py --year 2026"),
            room("daon", 16, 52, "예매 확인 메일을 정리했습니다", unread = true),
            room("raon", 17, 4, "12월 영수증을 읽고 있습니다", "⏳ Working — 12s"),
            room("maru", 15, 10, "휴대폰 백업을 확인했어요"),
            room("gaon", 17, 4, question("숙소를 바다 쪽으로 바꿀까요?"), unread = true),
            room("narae", 17, 4, "어제 바뀐 것을 봅니다", "⏳ Working — 1m 2s | Bash: git log --since=yesterday"),
            room("dodam", 14, 31, "장보기 목록을 저장했습니다"),
            room("mir", 17, 4, "사진 312장을 날짜별로 나눕니다", "⏳ Working — 8s"),
            room("ara", 13, 47, "내일 날씨와 옷차림을 적었습니다", unread = true),
        )
    }

    /** 사람들이 있는 방의 다섯 상태. 이름과 글은 웹 `GROUPS` 와 같다. */
    fun groups(): List<ShotRoom> {
        fun room(id: String, last: ShotLine, status: String? = null, unread: Boolean = false) = ShotRoom.of(
            id,
            listOf(
                text(12, 0, ShotCast.ME, "안녕하세요"), text(12, 1, ShotCast.HARAM, "도울 일이 있으면 말씀하세요"), text(12, 2, ShotCast.DAD, "반가워"),
                text(12, 3, ShotCast.MOM, "나도 왔어"), last,
            ),
            statuses = listOfNotNull(status?.let { StatusUi(ShotCast.HARAM, it) }), unread = unread,
        )
        return listOf(
            room("family", text(16, 30, ShotCast.MOM, "고마워 👍 그럼 7시에 보자")),
            room("trip", text(16, 21, ShotCast.DAD, "숙소는 바다 쪽으로 잡았어"), unread = true),
            room("shopping", text(17, 3, ShotCast.MOM, "우유도 부탁해"), "⏳ Working — 20s | Bash: ls"),
            room("movie", text(17, 3, ShotCast.DAD, "저녁 시간이 좋겠어"), "⏳ Waiting for results · 상영 시간표"),
            room("birthday", text(17, 4, ShotCast.HARAM, question("케이크는 어느 것으로 할까요?")), unread = true),
        )
    }

    /** 이 기기가 내보내진 방의 정지 사유(코어 낱말 그대로). */
    const val REMOVED = "removed_from_room"
    /** 운영자가 닫은 방. */
    const val CLOSED = RoomListSlot.CLOSED
}
