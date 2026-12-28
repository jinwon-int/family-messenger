# archive/native-mls — 「한데」 운영 트리 (독자 MLS 전달층 v2)

**상태:** 운영 중. 「한데」의 운영 전달층이 이 트리다(릴레이 · 봇 · 웹 · iOS · Android).
에이전트 채팅은 [2026-10-19 결정](../../docs/DECISION-2026-10-19-AGENT-CHAT-TO-HANDE.md)대로 Matrix에서 한데로 옮겼고
(전제조건 추적 [#420](https://github.com/jinwon-int/family-messenger/issues/420) 완료), 가족도 Matrix 대신 한데만 쓴다
(2026-11-13 오너 확인, [#787](https://github.com/jinwon-int/family-messenger/issues/787)). 남은 Matrix 구성요소의 퇴역은 #787 등 별도 이슈에서 진행한다.

이 트리는 결정 E(2026-09-21)로 main에 복원된 뒤 재설계 [#177](https://github.com/jinwon-int/family-messenger/issues/177)로 v2를 새로 만든 것이다.
경로 이름 `archive/`는 그 시절의 흔적이다. 운영 트리를 `archive/` 밖으로 옮기는 일은
[#1047](https://github.com/jinwon-int/family-messenger/issues/1047) B-7의 다음 단계다(B 작업이 끝난 뒤).

- 구성: `server/` 한데 릴레이(Go, 아래 v2 계약) · `bot/` 에이전트 봇(Rust) · `web/hande/` 한데 웹 · `ios/`(+ Rust 파사드 `ios-ffi/`) ·
  `android/` · `host-core/` 봇과 파사드가 함께 쓰는 Rust 코어 · `pc/` 윈도우 PC 조작 프로그램(만드는 중, [#1200](https://github.com/jinwon-int/family-messenger/issues/1200)) · `tests/` 스모크와 공유 벡터. MLS 파사드 크레이트는 `../experiments/openmls-browser/`다.
- CI: `native-mls`(main 필수 체크, 모든 PR · 머지 큐에서 돌고 바뀐 범위만 무거운 단계를 돈다), `native-mls-ios` · `native-mls-android`(경로 필터).
  CodeQL도 이 트리를 스캔한다([#1047](https://github.com/jinwon-int/family-messenger/issues/1047) A-3). 트리 개요는 [archive/README.md](../README.md).

## 무엇이 있었나 (v1, M0에서 제거)

우리 Go 서버(`server/`)가 직접 E2EE 전달층이 되려던 v1 코드: `/v1/mls/*` 16 라우트, 스키마 3→12의
`mls_*` 13 테이블, successor 9단계(context·reservation·custody·handshake·confirmation·lease·retirement·
enrollment·closure), `-tags synthetic_*` UI 번들 12종. 약 8,100줄 Go + 12,400줄 테스트로 "2인 방 기기
1대 교체" 하나를 만들었지만 그 교체를 완성하지 못했다(#177 §1.1·§1.4). 이 코드는 라이브 `chat` 패키지의
`Store`·스키마에 의존해 단독 컴파일이 불가했다.

전부 태그 [`archive-frozen-20260917`](https://github.com/jinwon-int/family-messenger/tree/archive-frozen-20260917/archive/native-mls)에
남아 있다. v1에서 v2로 가져갈 계약(#177 §1.2): 방당 단일 전순서 로그, epoch/revision CAS,
`UNIQUE(room,device,client_id)` + 바이트 동일 재시도(200/201), 엄격 JSON 디코더 `decodeMLS`.

## 운영 서버에 남은 것

- `server/internal/chat/schema_frozen.go`의 스키마 3~12 마이그레이션과 `mls_*` 테이블은 **그대로**다. 기존
  스키마-12 DB는 이전처럼 열린다. 테이블 삭제·변경·스키마 13 추가는 하지 않는다.
- `/v1/mls/*`는 404. `internal/access`의 `successors.go`·`activation.go`(정책 v2·v3)는 M3 정책 v4에서 정리한다.

## v2 (#177 §3.4, M1)

`archive/native-mls/server/`에 **별도 Go 모듈·별도 SQLite 파일**로 새로 만든다: 라우트 4개
(`keypackages` POST/GET, `events` POST/GET) + `close`, 테이블 5개(`mls_rooms`·`mls_events`·
`mls_keypackages`·`mls_cursors`·`mls_members`), 서버 측 MLS 상태기계 없음, 멤버 누구나 commit,
iOS 확장(#275, CONTRACTS §2.3): `GET /v2/rooms?device=`(기기의 방 목록, 공개 필드만),
`POST`/`DELETE /v2/push/devices` + 테이블 `push_devices`, 새 application/welcome 이벤트 뒤
APNs 알림(`-apns-key`·`-apns-team-id`·`-apns-key-id`, 선택 `-apns-host`·`-apns-topics`),
Android FCM data-only 깨움(`-fcm-service-account`, #904 G3 — 없으면 `fcm_token` 등록은 저장만 하고 보내지 않는다),
Welcome 타깃 필터링, 바이트 기준 보존/프루닝, `BEGIN IMMEDIATE`(`_txlock=immediate`) 안의 CAS.
타이핑 표시(#562 PR A, `server/typing.go`): `POST /v2/rooms/{room}/typing` 본문 `{"device","clear"}` → 204, 결과는
같은 방 멤버의 `GET /v2/rooms/{room}/events` 응답 `typing`(요청 기기 제외, 정렬된 device 목록)에만 실린다 —
메모리 전용·TTL 6초·테이블·푸시 없음(한도는 `server/DEVICES-V4.md` 서버 안전성).
long-poll(#424, #755 0단계, `server/wait.go`): `GET /v2/rooms/{room}/events?…&wait=<ms>` — 쪽이 비었으면
방이 바뀔 때(새 이벤트·typing·read·mute·close)까지 또는 `wait`가 끝날 때까지 기다렸다가 다시 읽는다(상한 25 s,
넘는 값은 25 s로 줄임, 음수·숫자 아님은 400 `bad_wait`). `ack`는 첫 읽기에서만 적용된다. `wait`가 없으면 지금처럼
즉시 응답한다(호환). 누가 입력 중인 방은 대기를 TTL(6 s)로 줄인다(만료 표시가 25 s 동안 남지 않게).
기기당 동시 대기 8개를 넘는 요청은 기다리지 않고 바로 응답한다. 기기 단위 대기 `GET /v2/watch?device=&wait=&room=<방>:<after>`
(반복, 최대 64개): 이미 `after` 뒤에 이 기기가 볼 수 있는 행이 있는 방이 있으면 즉시(다른 기기 앞 Welcome은 세지 않는다), 없으면
처음 바뀐 방들을 `{"changed":[…],"since":"…"}`로 준다. typing·read·mute는 행을 남기지 않으므로, 클라이언트는 받은 `since`를 다음
요청에 `&since=`로 그대로 돌려준다 — 그러면 두 요청 사이에 **다른 기기가** 바꾼 방도 즉시 받는다(#755). `since`는 뜻을 해석하지
않는 문자열이다. 없거나 릴레이가 재시작하기 전 값이면 무시한다. typing이 해제 신호 없이 TTL로 끝나는 것은 알리지 않는다.
방별 거부(`no_such_room`·`room_closed`)는 `"errors"`에 담고 그 방은 기다리지 않는다. 인증·기기 바인딩은 GET …/events와
같고 「after 뒤에 행이 있다」 외에 더 드러내지 않는다. 대기 상태는 메모리 전용이며, 재시작하면 대기 요청이 끊기고 클라이언트가 재시도한다.
status-v1(#560, `STATUS-V1.md`, `server/status.go`): 에이전트의 작업 상태 한 줄은 바깥 `client_id` 가
`status-<uuid>` 인 application 이벤트다 — 저장·커서·보존은 다른 이벤트와 같지만 **APNs 푸시는 보내지 않는다**
(몇 초마다 바뀌는 임시 글; 정규형 `^status-[a-f0-9-]{36}$` 만 예외, 그 밖의 `status-…` 는 일반 글).
file-v1 수신 중단(#499 결정 6, `server/file_v1.go`): **2026-12-03 00:00 KST부터** 바깥 `client_id` 가 `file-v1-` 로
시작하는 **새** application 게시는 410 `file_v1_retired` 다(정규형만이 아니라 접두 전체 — 옛 host-core 는 접두만으로 첨부로
봤다). 거절은 인증·기기 바인딩 뒤, 저장 전이라 방·행·CAS·바이트 상한·푸시에 흔적이 없다. 이미 저장된 v1 행은 GET
/events·/watch·보존에서 그대로다. 컷오프 전에 저장된 행의 바이트 동일 재시도도 410(200 중복 아님). commit·welcome 은
대상이 아니다. 시각은 절대 시각이라 일찍 배포해도 일찍 켜지지 않는다. `-file-v1-retire-at <RFC 3339>|off` 로 바꿀 수 있다
(`off` 는 v1 을 아직 보내는 옛 relay-app 수락 스모크 전용).

호출자 인증은 기본 **켜짐**(`-access-mode required`): 모든 계약 라우트가 CF Access JWT
(`Cf-Access-Jwt-Assertion`, fallback `Authorization: Bearer`)를 요구하고, 요청이 행동하는 device의
정책 `subject`에 `sub`를 묶는다(401 / 403 `device_subject_mismatch`). 기동 플래그
`-access-issuer`·`-access-audience`·`-access-jwks`(파일 또는 https URL)·`-device-state`가 전부
필요하고, `-access-mode disabled`는 로컬 개발 전용이다. 계약 전문은
[`server/DEVICES-V4.md`](server/DEVICES-V4.md)(인증·멤버십·커서 유예·서버 안전성 섹션).
인증이 켜져 있을 때만 데이터가 아닌 보조 라우트 하나가 더 있다: `GET /v2/app-login?state=`(#271 §12-C A,
`server/applogin.go`) — 엣지가 주입한 JWT 를 검증한 뒤 iOS 앱의 고정 스킴 `hande://auth#jwt=…&state=…` 로
302 한다(앱 로그인 시트용, 플래그·테이블 없음).
서버 탐색(#584, `server/wellknown.go`): `-well-known-public-url https://<relay>`를 주면 `GET /.well-known/hande`가
`{"version":1,"relay":{"base_url","app_login"},"hande":{"web_url"},"name","min_app":{"ios","android"}}`를 무인증·5분 캐시·CORS `*`로
답한다(API 호스트와 한데 호스트 모두, 한데 호스트에서는 정적 파일보다 먼저). 공개 클라이언트는 도메인만 입력해
`https://<도메인>/.well-known/hande` → `https://hande.<도메인>/…` → 입력값을 릴레이 base URL로 직접 시도한다. 공개 URL은 요청
Host로 추정하지 않고 운영자가 명시해야 켜진다(`-well-known-name`·`-well-known-min-ios/-android`는 선택).
한데 웹(#431 1단계, `server/hande.go`·`server/me.go`): `-hande-host`·`-hande-dir`(둘 다 함께)를 주면 Host 헤더가
그 이름(대소문자 무시, `:port` 무시)인 요청은 `/v2/*` 를 제외한 모든 경로를 `-hande-dir` 의 파일로 응답한다
(`/` = `index.html`, 점파일·`..`·디렉터리·없는 파일 404, GET/HEAD 외 405, 기동 시 `index.html` 필수). 다른 Host 의
동작(`/app/*` 포함)은 그대로이고 한데 호스트는 `-static-dir` 의 relay-app 파일을 내지 않는다. 인증이 켜져 있을 때만
`GET /v2/me` 가 엣지 JWT 를 검증해 `{"subject":"…"}` 를 돌려준다(웹앱 기기 등록 JSON 의 `subject` 용, 플래그·테이블
없음; `-access-mode disabled` 에서는 app-login 처럼 라우트가 없어 404). `-device-state` 가 있으면 같은 응답에 `policy_revision` 과
호출자 subject 의 `devices`(서명 키 없음)가 붙는다(#574).
기기 셀프서비스(#574 D1, `server/devices.go`, 인증 + `-device-state` 둘 다 있을 때만): `POST`/`GET /v2/devices/candidates`(새 기기의 공개
기록 우편함, 테이블 `device_candidates`, TTL 10분) · `POST /v2/devices/approvals`(E2, CLI `-add-device` 와 같은 증거) ·
`POST /v2/devices/roles`(E5 registrar 역할) — 검증은 CLI 와 같은 `internal/devicepolicy`, 호출자 subject 바인딩 추가. 계약은
`server/DEVICES-V4.md` 「등록 기기」·「셀프서비스 라우트」, 운영은 `docs/NATIVE-RELAY-OPERATIONS.md` 「기기 셀프서비스 운영」.
대화방 순서(#715 room-order v1, `server/room_order.go`, 같은 조건 — 인증 + `-device-state`): `GET /v2/me/room-order?device=` →
`{rooms, revision, updated_at}` · `PUT /v2/me/room-order {device, rooms, base_revision}` → 200(revision+1) 또는 409 `revision_conflict`
(현재 값). 정책 체인 actor 단위 한 행(테이블 `actor_room_order`), `rooms` ≤ 64·식별자·중복 없음. 계약은 `server/DEVICES-V4.md`
「대화방 순서는 actor 단위」.
사람 닉네임(#1077 nickname v1, `server/nickname.go`, 같은 조건): `PUT /v2/me/nickname {device, nickname}` → 200 `{actor, nickname, updated_at}`
(`""` = 지우기) · `GET /v2/nicknames?device=` → `{nicknames: {actor: 닉네임}, updated_at}`(가족 전체). 정책 체인 actor 단위 한 행(테이블
`actor_nickname`), 1~20 코드포인트·제어/bidi/보이지 않는 문자 금지. 계약은 `server/DEVICES-V4.md` 「사람 닉네임은 actor 단위」.
봇 닉네임(#1077 v1.1, `server/actor_owners.go`, `-actor-owners` 운영자 파일이 있을 때): 봇 주인만 `PUT /v2/actors/{actor}/nickname`
(그 밖 403 `not_owner`), 봇 자신의 `PUT /v2/me/nickname` 은 403 `owned_actor`, `GET /v2/nicknames` 에 `owners` 추가. 계약은
`server/DEVICES-V4.md` 「봇 닉네임은 봇 소유자가」.
링크 미리보기(#683 2단계 → #690 계약 v2, `server/preview.go` + 사이트 레지스트리 `server/preview_sites.go`, 플래그 `-link-preview`
기본 **off** — 끄면 세 라우트 모두 없어 404). 라우트 3개, 모두 다른 라우트와 같은 호출자 인증 뒤에 있다:
`GET /v2/preview/sites` → `{"version":2,"sites":[{"id","name","hosts","preview"}]}`(`Cache-Control: private, max-age=3600`,
클라이언트가 세션당 한 번 받아 링크·카드 대상을 정한다), `GET /v2/preview?url=<원 링크>` → 호스트로 사이트를 고르고 그 사이트의
경로 규칙으로 정규 URL 을 만들어 og 태그를 가져와 `{"url","site","title","description","image"}`(`site` = 사이트 이름; 링크만
사이트·경로 불일치·잘못된 링크 400 `bad_url`, og 태그 없음 404 `no_preview`, 상류 실패 502 `upstream_failed`),
`GET /v2/preview/image?u=<이미지 URL>` → 이미지 바이트(허용 = 미리보기 사이트 이미지 호스트의 합집합, jpeg/png/webp/gif,
2 MiB 상한, `nosniff`, CSP sandbox). 레지스트리(호스트는 소문자 정확히 일치):

| id | 이름 | hosts | 미리보기 | 경로 → 정규 URL | 이미지 호스트 |
|---|---|---|---|---|---|
| `x` | X | x.com, www./mobile.x.com, twitter.com, www./mobile.twitter.com | ✓ | `/{handle}/status/{id}`, `/i/web/status/{id}` → `https://x.com/…`(v1 그대로) | pbs.twimg.com, abs.twimg.com, jf.x.com(동영상 글의 og:image) |
| `youtube` | YouTube | youtube.com, www./m.youtube.com, youtu.be | ✓ | `/watch?v={id}`, `/shorts/{id}`, youtu.be `/{id}` → `https://www.youtube.com/watch?v={id}` | i.ytimg.com |
| `naver-news` | 네이버 뉴스 | n.news.naver.com, news.naver.com, m.news.naver.com | ✓ | `/article/{oid}/{aid}`, `/mnews/article/{oid}/{aid}` → `https://n.news.naver.com/article/{oid}/{aid}` | imgnews.pstatic.net |
| `wikipedia` | 위키백과 | ko./en.wikipedia.org, ko.m./en.m.wikipedia.org | ✓ | `/wiki/{title}`(1–300 바이트, 인코딩 유지) → `https://{ko\|en}.wikipedia.org/wiki/{title}` | thumb.wikimedia.org, upload.wikimedia.org |
| `github` | GitHub | github.com, www.github.com | ✓ | `/{owner}/{repo}`, `/{owner}/{repo}/(issues\|pull\|discussions)/{n}` → `https://github.com/…` | opengraph.githubassets.com, repository-images.githubusercontent.com, avatars.githubusercontent.com |
| `bbc` | BBC | bbc.com, www.bbc.com, bbc.co.uk, www.bbc.co.uk | ✓ | `/news/articles/{id}` → `https://www.bbc.com/news/articles/{id}` | ichef.bbci.co.uk |
| `threads` | Threads | threads.net, www.threads.net, threads.com, www.threads.com | 링크만 | — | — |
| `reuters` | Reuters | reuters.com, www.reuters.com | 링크만 | — | — |
| `bunjang` | 번개장터 | m.bunjang.co.kr, bunjang.co.kr, www.bunjang.co.kr | 링크만 | — | — |
| `naver-me` | 네이버 | naver.me | ✓(단축) | `/{code}`(영숫자 4–16) → `https://naver.me/{code}` 의 리다이렉트를 **한 번 읽기만** 하고(따라가지 않음) 목적지를 위 미리보기 사이트 규칙으로 정규화 — 목적지가 미리보기 사이트가 아니거나 다시 단축 링크면 404 `no_preview`(목적지에는 요청하지 않음). 응답 `site`·`url`·이미지 허용은 목적지 사이트 것 | — |

새 사이트는 레지스트리 한 항목 + (미리보기 사이트면) 경로 규칙 함수 + `normalizeImageURL` 의 호스트별 리터럴 접두 case 만
추가한다(테스트가 레지스트리·switch 불일치를 잡는다). 릴레이는 고정 허용 호스트에만 https 로 접속하고(UA 기본
`Twitterbot/1.0`, 사이트별 필드), 리다이렉트는 **요청한 사이트의 hosts**(이미지는 그 사이트의 이미지 호스트)로만 최대 3회,
사설/루프백/CGNAT 주소는 다이얼하지 않으며, 5초 타임아웃·페이지 512 KiB 상한·동시 상류 요청 4개·메모리 캐시(키 = 사이트 id +
정규 URL — x 는 v1 처럼 status id 기준 `https://x.com/i/web/status/{id}`; 성공 6시간·실패 10분, 최대 512개)를 쓴다. 상류 URL 은
페이지·이미지 모두 호스트별 상수 `https://<host>/` 접두에 검증된 경로만 이어 붙여 만든다(CodeQL go/request-forgery).
클라이언트의 쿠키·인증 헤더는 상류로 보내지 않는다. **프라이버시:** 플래그를 켜면 릴레이(운영자)는 가족이 어떤 페이지를
미리보기했는지 요청 시점에 알 수 있고, 각 사이트는 릴레이 IP 에서 온 요청을 본다. 로그에는 사이트 id·상태·호스트·시간만 남기고
URL 경로·id 는 남기지 않는다(캐시는 메모리 전용, 재시작하면 사라짐). 계약 전문은 이슈 #690 「계약 v2」(v1: #683 「2단계 API 계약 v1」).

**open 확장(#1162, 플래그 `-link-preview-open`, `-link-preview` 필요, 기본 off, `server/preview_open.go`)**: 사이트 목록에
`"open": true` 가 붙고(같은 version 2 문서 — 옛 앱은 무시), 레지스트리 밖 링크(레지스트리 사이트라도 경로 규칙이 안 맞거나 링크만
사이트인 링크 포함)도 미리보기한다. 조건: `https` · 사용자 정보 없음 · 포트 없음(또는 443) · 평범한 DNS 호스트(라벨 `[a-z0-9-]`,
2개 이상, 마지막 라벨에 글자 — IP 리터럴·`localhost` 거절) · 2048 B 이하, 조각 버림. 리다이렉트·이미지도 같은 조건으로만(최대 3회),
다이얼 검사(사설·루프백·링크로컬·CGNAT/tailnet·멀티캐스트 거절)는 그대로. `text/html` 페이지만 읽는다. 선언된 문자셋(HTTP 머리 →
`<meta>`)이 UTF-8/ASCII 가 아니면 UTF-8 로 바꿔 읽고(#1179 — WHATWG 이름표 + `ms949`·`cp949`·`x-windows-949`·`euckr`, BOM 이
있으면 BOM 이 먼저), 모르는 이름이면 404, 선언이 없으면 UTF-8 로 본다(추측하지 않는다). 상류 4xx 는 404 · 5xx·전송 실패는 502.
필드는 og → twitter → `<title>`/meta description, 사이트 이름은 `og:site_name` → 호스트(`www.` 뺌), 이미지는 최종 페이지 기준으로
푼 주소(`http://` 로 적혀 있으면 같은 주소를 https 로 받는다 — #1179, http 로는 접속하지 않는다). open 이미지 라우트는 공개 https
이미지 아무거나(jpeg/png/webp/gif, 2 MiB).
open 수집 로그는 `site=open`/`host=open` + 상태·시간만 — **호스트도 남기지 않는다**. **프라이버시:** 켜면 릴레이는 가족이 공유한
모든 https 링크 페이지를 대신 받는다(받은 사이트는 릴레이 IP 를 본다).

### 로비 key package (P5, #380)

방별 `mls_keypackages`는 기기가 먼저 그 방에 패키지를 올려야 초대가 가능해, 스튜어드 봇이 **아직 없는 방**으로
사람 기기를 초대할 수 없었다. 방과 무관한 로비 풀(테이블 `mls_lobby_keypackages`, `server/lobby.go`)과
초대받은 방을 기기가 스스로 찾는 목록을 추가한다. 라우트 4개(모두 JWT 인증 + 행동 device를 `sub`에 묶음,
본문 한도·엄격 JSON·식별자 규칙은 방 라우트와 동일):

- `POST /v2/lobby/keypackages` — 본문 `{"device","packages":[{"ref","bytes"}]}` (방 라우트와 같은 모양).
  기기당 라이브 **8개**, TTL **30일**(`LobbyKeyPackagesMaxPerDevice`/`LobbyKeyPackageTTLSeconds`,
  플래그 `-lobby-key-packages-max`·`-lobby-key-package-ttl-seconds`). 바이트 동일 재시도는 200(`duplicates`),
  같은 ref 다른 바이트 409 `key_package_ref_conflict`, 초과 409 `key_package_limit {live,max}`.
  응답 `{"stored","duplicates","live"}` — `live`는 쓰기 뒤 라이브 수(방 라우트 응답에도 같이 붙는다).
- `GET /v2/lobby/keypackages?device=<대상>&consumer=<호출자>&room=<방>` — 대상 기기의 가장 오래된 라이브
  패키지 하나를 원자적으로 소비(`consumed_by`·`consumed_room` 기록, 만료까지 행 보존). **방 규칙:** 방이 없으면
  허용(호출자가 첫 commit으로 방을 세운다; 여기서 방 행을 만들지 않음), 멤버가 추적되는 방이면 호출자가 멤버여야
  함(403 `not_a_member`), 닫힌 방 410 `room_closed`, 남은 패키지 없음 404 `no_live_key_package`.
  응답은 방 소비와 같은 `{"ref","bytes","expires_at"}`.
- `GET /v2/lobby/status?device=` — `{"device","live","max","ttl_seconds"}` (만료 행 정리 뒤). 앱의 보충 판단용.
  `excluded_rooms`(#616): 이 기기가 commit으로 내보내진 뒤 다시 추가되지 않은 열린 방 목록입니다(`mls_room_exclusions`, 커서 prune과 무관하게 유지되며 재추가하면 사라짐). 항상 배열이고, 필드가 없으면 옛 릴레이입니다. 형제 기기의 '빠진 방 재탐색'은 이 방들을 건너뛰고, 필드가 없으면 재탐색하지 않습니다.
- `DELETE /v2/lobby/keypackages?device=` — 이 기기의 **미소비** 로비 키를 모두 거둔다(소비된 행은 Welcome 추적용으로 만료까지 남음).
  `{"device","deleted"}`, 멱등(남은 게 없으면 200 `deleted=0`), 정책 게이트 없음(자기 키 회수). 앱 「이 기기 지우기」가 신원을 버리기 전에 부른다(#389).
- `GET /v2/lobby/welcomes?device=` — 이 기기를 `targets`로 하는 `welcome` 이벤트 중 기기의 커서가 아직 지나지
  않은 것(커서 없음 또는 `cursor.seq < seq`)이 있는 **열린** 방 목록. 각 항목의 `key_package_ref` = 그 방으로 가장 최근에
  소비된 이 기기의 로비 key package ref(방 key package 로 만든 Welcome 이면 없음) — 클라이언트는 그 비밀을 Welcome 을 받아들일 때까지 지우지 않는다(#517). 기기의 현재 자리(`mls_members.added_seq`) 이전의 Welcome(제거 후 재초대 전 것)은 목록에 싣지 않는다(#530)
  `{"welcomes":[{"room","seq","epoch","created_at"}]}`(오래된 순, 최대 100). 읽기 전용 — 커서는 기존
  `GET /v2/rooms/{room}/events?device=…&ack=`로만 움직이고, Welcome 본문도 그 라우트로 받는다.

같은 결정으로 기기당 방 생성 상한 `RoomsMaxPerDevice`는 16 → **32**.

### 첨부 blob 저장소 (file-v2 1단계, #499)

지금까지 첨부는 파일 원본 바이트를 MLS application 메시지 하나에 통째로 실었다(#364, ≤ 5 MiB) — 릴레이 이벤트·전
기기 동기화·브라우저 워커 장부·iOS NSE가 모두 원본 크기를 지나갔다(#371·#495·#496). file-v2는 Matrix의
"Sending encrypted attachments"처럼 파일을 MLS 경로 밖으로 뺀다: 보내는 기기가 파일마다 새 키로 암호화
(AES-256-GCM, 클라이언트)해 **암호문만** 여기 올리고, MLS 메시지(`client_id = file-v2-<uuid>`, 2단계)에는 blob id·키·
nonce·sha256만 담는다. **릴레이는 키를 보지 않는다** — blob 단독으로는 불투명한 암호문이고, 릴레이가 아는 것은 이벤트와
같은 크기·시각·게시 기기뿐이다. 라우트 2개(`server/blobs.go`, 테이블 `mls_blobs`, 파일 `<data-dir>/blobs/<room>/<id>`):

- `POST /v2/rooms/{room}/blobs?device=` — 본문 = **원시 암호문 바이트**(JSON·base64 아님). 상한 **50 MiB + 64 KiB**
  (`maxBlobBytes`, 초과 413 `blob_too_large`; JSON 본문 한도 `maxBodyBytes`와 별개), 빈 본문 400 `empty_body`.
  id = 받은 바이트의 소문자 hex sha256(내용 주소). 응답 `{"id","size"}` — 새로 저장 201, 같은 방에 이미 있으면 200(재시도 멱등).
- `GET /v2/rooms/{room}/blobs/{id}?device=` — 같은 바이트(`application/octet-stream`, `Cache-Control: no-store`,
  `nosniff`, Range 지원). id 형식 위반 400 `bad_blob_id`, 없음 404 `no_such_blob`.
- **공통 게이트**(이벤트 라우트와 동일): JWT 인증 + `device`를 `sub`에 묶음(403 `device_subject_mismatch`, 본문을 읽기 전),
  application 이벤트와 같은 멤버십(정책 활성 + 시드된 방이면 추적 멤버, 403 `not_a_member`/`device_not_allowed`, 트랜잭션
  안에서 재확인). **이미 있는 방만**(404 `no_such_room`, 방 행을 만들지 않음), 닫힌 방 410 `room_closed`.
- **상한**: blob 바이트는 이벤트 바이트와 **같은** `RoomBytesCap`(방 1 GiB)·`DeviceBytesCap`(기기 4 GiB)으로 센다
  (413 `room_bytes_cap`/`device_bytes_cap`).
- **보존**: `AppEventTTLSeconds`(30일)가 지나고 방의 모든 리더 커서가 업로드 시점의 방 seq(`after_seq`)를 지나면 삭제
  (참조하는 file-v2 메시지는 업로드 뒤에만 올 수 있다), 리더가 ack하지 않아도 **2×TTL**에는 무조건 삭제. 방을 닫으면 즉시 삭제.
  행은 쓰기 트랜잭션(prune·close)에서 지우고, 파일은 행 없는 파일·1시간 넘은 업로드 임시 파일을 지우는 스윕
  (기동 시·10분마다·close 직후)이 지운다. `-reset-room`도 방의 blob 행·파일을 지운다(출력에 `blobs=N`).
- 전송 시간: 두 라우트만 서버 Read/WriteTimeout 대신 10분 기한을 쓴다(휴대폰 회선의 50 MiB).
- **와이어 형식 정본**: [FILE-V2.md](FILE-V2.md) — `file-v2-<uuid>` MLS 메시지의 설명자(blob id·키·nonce·크기), AES-256-GCM, 수신·검증 규칙.

## tests/

| 파일 | 대상 | 서버 필요 |
|---|---|---|
| `native_mls_browser_smoke.py` | 메모리 전용 워커 2 컨텍스트 왕복·변조·재생·잘못된 그룹·제거 | 없음 |
| `native_mls_persistence_smoke.py` | `durable-worker.js` IDB 단일 tx·결함 주입·손상 거부 | 없음 |
| `native_trusted_state_smoke.py` | `trusted-state-worker.js` 핀 + 서명 디렉터리 | 라이브 `family-dev`/`family-policy` |
| `native_device_browser_smoke.py` | `trust-worker.js` 첫 기기 디렉터리 게이트 | 라이브 `family-dev`/`family-policy` |
| `native_v2_relay_smoke.py` | v2 릴레이 종단(등록 기기, 결함 주입 a–j, CF Access 대역 JWT) | `native-mls-relay`/`native-devices` (`cryptography`로 ES256 토큰 민팅) |
