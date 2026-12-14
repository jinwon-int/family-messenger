# iOS 독자 E2EE 앱 — 계약 동결 (#271 §12 B~E, 3레인 병렬 구현)

> **상태: 동결 (2026-10-05, 오너 결정 "1": 3레인 병렬).** 이 문서와 `FamilyMLSCore/` 의 프로토콜·타입·계약 테스트가
> 레인 간 경계다. 바꾸려면 **이 문서를 고치는 PR 을 먼저** 올리고 세 레인이 그 PR 에 코멘트한다. 설계 전문은
> [#271](https://github.com/jinwon-int/family-messenger/issues/271), 독자 트랙 설계 [#177](https://github.com/jinwon-int/family-messenger/issues/177),
> 스파이크 A 결과 [#272](https://github.com/jinwon-int/family-messenger/pull/272).

## 0. 레인·소유권·통합 순서

| 레인 | 범위(#271) | **쓰기 허용 경로(이 밖은 금지)** | 검증 | 머지 순서 |
|---|---|---|---|---|
| **L1 Swift 저장** | §12-B | `ios/FamilyMLSCore/Sources/FamilyMLSCore/Store/File*`, `ios/FamilyMLSCore/Tests/FamilyMLSCoreTests/File*` (새 파일만; `StateStore.swift`·`InMemory*`·`MessageRecord.swift` 수정 금지) | `StateStoreContract.run` 통과 + 결함 주입(§3.5) · Linux `swift test` + macOS job | 1 |
| **L2 백엔드** | 파사드 `Session` 공개 API + 릴레이 확장 ①② | `archive/experiments/openmls-browser/src/**`, `archive/native-mls/ios-ffi/**`, `archive/native-mls/server/**`, `archive/native-mls/tests/**`(Go/Python 스모크) | 파사드 host/wasm 테스트 · ios-ffi host 테스트 · Go 테스트 · `native-mls.yml`/`native-mls-ios.yml` | 2 (L1 과 독립, 순서는 리뷰 편의) |
| **L3 Swift 프로토콜** | §12-C 네트워크·동기화·commit 정책 | `ios/FamilyMLSCore/Sources/FamilyMLSCore/{Relay/URLSession*,Sync/**,Policy/**}`, `ios/FamilyMLSCore/Tests/FamilyMLSCoreTests/{Relay*,Sync*,Policy*}` (새 파일만; `RelayTypes.swift`·`RelayTransport.swift` 수정 금지) | Linux `swift test`(가짜 엔진·InMemory 스토어·가짜 전송) + 격리 릴레이 스모크(§2.4) | 3 |
| **파이널라이저**(1인) | 통합 + §12-D 푸시/NSE + §12-E 화면 | `ios/FamilyChat/**`(앱 타깃: 상태기계·화면·FFI 어댑터), `ios/project.yml`, `.github/workflows/**`, 이 문서 | macOS job 전체 | L1→L2→L3 뒤 |

- 공통 금지: 운영 서버·실계정·실제 도메인/호스트명(CONTRIBUTING). 비밀값은 Keychain/서버 root-only, 코드·로그·픽스처에 없음.
- 세 레인 모두 **이슈 claim 규칙**(DOC-3508)을 따르고, PR 본문에 "삭제/추가 줄 수·CI 분"을 적는다(#177 관례).
- 공유 픽스처 `archive/native-mls/tests/fixtures/commit-policy-vectors.json` 은 **L2 만** 수정(웹·봇·iOS 3구현이 함께 돌린다).

## 1. 엔진 경계 — `MlsEngine` / `Framing` (`Engine/`)

- `MlsEngine.dispatch(_ method: EngineMethod, _ input: Data) throws -> Data` = ios-ffi `MlsDevice.dispatch(method:input:)`. 메서드 wire 이름은 `EngineMethod.rawValue`(durable-worker `allowed` 와 동일).
- 실패 계약: `.rejected` 뒤 엔진은 **연산 전 스냅샷으로 복원**돼 있다(ios-ffi 가 보장). 호스트는 `.rejected` 를 받으면 그 연산의 outbox 항목을 만들지 않는다.
- 프레이밍은 `Framing` 하나로만(봇 테스트와 동일): encrypt 입력 `u32le‖room‖u32le‖client_id‖plaintext`, decrypt 입력 `u32le‖room‖ciphertext`, decrypt 출력 format **2**. 앱은 시작 시 `decrypt_format()==2` 를 확인하고 아니면 중단.
- **L2 추가분**(§2.1 전까지 엔진은 `.invalid`): `members`, `members_after_pending`, `policy_fingerprint(signing_key_hex utf8) -> fingerprint utf8`, `sign_approval(json utf8) -> framed signature bytes` — 입력·출력 바이트 형식은 `web/durable-worker.js` 가 보내고 받는 것과 **동일**(relay-app `enroll.js` 의 `sign_approval` 인자 JSON 그대로).
- **2026-10-29 #574 E5**: `sign_roles(json utf8) -> framed signature bytes` — 입력 `{device_id, actor, roles, base_revision}`(`roles` = 완전한 정렬 목록, 알 수 없는 키 거부), 출력은 `sign_approval` 과 같은 프레임 `u32le n ‖ canonical ‖ 64바이트 서명`(`SelfService.signatureHex` 가 서명 hex 를 꺼낸다). ios-ffi `METHODS`·파사드 `policy_wire` 와 동일(#579).
- **2026-12-10 #1006**: `MlsEngine.epoch() throws -> UInt64?` = ios-ffi `MlsDevice.epoch()`(파사드 `Device::epoch`) — 이 기기 MLS 그룹의 epoch, 그룹이 없으면 nil. `dispatch` 메서드가 아니라 `fingerprint()`·`hasPending()` 같은 읽기 전용 접근자다(상태를 바꾸지 않는다). `RoomSyncEngine` 의 어긋남 판정(#813 S1·#942 S4)이 이 값을 쓴다 — host-core `MlsGroup::epoch` 와 같은 값이라 Rust 호스트(Android·봇)와 판정이 같다.

## 2. 릴레이 경계 — `RelayTransport` / `RelayTypes` (`Relay/`)

### 2.1 와이어(동결, server.go 2026-10-05 main)
| 호출 | 요청 | 응답 | 오류 |
|---|---|---|---|
| `POST /v2/rooms/{r}/keypackages` | `KeyPackagePost{device, packages[{ref=sha256hex, bytes}]}` | `KeyPackagesResponse{stored, duplicates}` | 401/403 · 410 `room_closed` |
| `GET /v2/rooms/{r}/keypackages?device=<패키지 소유 기기>&consumer=<소비하는 나>` | (L3 가 server.go `handleConsumeKeyPackage` 로 확정, `consumer` 가 JWT subject 에 묶임) | `StoredKeyPackage{ref, bytes, expires_at}` | 404 `no_live_key_package` → `nil` · 410 `room_closed` |
| `POST /v2/rooms/{r}/events` | `EventPost{device, client_id, kind, epoch, revision?, group_id?, targets?, members?, bytes}` | 201 `EventPostResponse{seq, epoch, revision, duplicate:false}` · 200 `duplicate:true`(정확 바이트 재전송) | 409 `{"error":"cas_mismatch",epoch,revision}` → `RelayError.cas` · 403 `not_a_member`/`device_subject_mismatch` → `.refused` · **410 `room_closed`** → `.refused(code:"room_closed", status:410)` |
| `GET /v2/rooms/{r}/events?device=&after=&limit=&ack=` | | `EventsPage{epoch, revision, events[StoredEvent], next_after, cursor?, first_seq?, members?}` | 404 `no_such_room` · 410 `room_closed` |
| `POST /v2/rooms/{r}/close?device=` | | **200 `{"closed":true}`**(이미 닫힌 방도 200, 멱등) | 404 `no_such_room` · 403 `not_a_member`(멤버십 강제 시) · 이후 모든 계약 라우트 410 `room_closed` |
| 인증 | `RelayCredential.accessCookie` → `Cookie: CF_Authorization=…` (**CF 엣지 경유 전용** — 엣지가 쿠키를 검증해 `Cf-Access-Jwt-Assertion` 을 주입한다) / `.bearer` → `Cf-Access-Jwt-Assertion` 직접 | 401 → `.unauthorized` | 릴레이(origin)는 **헤더만** 읽는다(`auth.go bearerToken`: `Cf-Access-Jwt-Assertion` → `Authorization: Bearer`). 엣지 없는 직결(로컬·격리 스모크)에서 쿠키는 무시된다 → `.bearer` 를 쓴다 |

> **2026-10-07 정정(파이널라이저, #282 기록 3건)**: 위 표의 close·`room_closed`·쿠키 행은 동결 당시 문서가 서버와 달랐다.
> 서버(`server.go handleCloseRoom`·`fail(410)`, `auth.go bearerToken`)와 Python 스모크(`tests/native_v2_relay_smoke.py` j: close 200 → 410)가
> 기준이고 서버는 바꾸지 않는다 — 멱등 close 200·410 Gone 은 의도된 동작이고, origin 이 쿠키를 직접 읽게 하면 브라우저 자동 첨부로 CSRF 면이 생긴다.
> iOS 구현 영향 없음: `URLSessionRelayTransport.closeRoom` 은 2xx 를 성공으로, `RoomSyncEngine` 은 상태코드가 아니라 코드 `room_closed` 로 판정한다.

### 2.2 클라이언트 규칙(L3 가 구현, 테스트로 고정)
- 수신 처리 순서(relay-app §3 = 봇): 내 commit echo → `merge_pending`; Welcome(참여 전) → `join`; 타인 commit → `stage_commit` → **commit 정책 검사 ①~④**(`web/commit-policy.js` 를 Swift 로 포팅, 픽스처 공유) → `merge_staged` / 위반 `discard_staged` + ⛔ 정지(`RoomRecord.haltedReason`); application → `decrypt` → `MessageStore.insert`.
- 처리·영속이 끝난 seq 만 `CursorStore.setCursor` 하고 다음 GET 의 `?ack=` 로 보낸다. `first_seq > cursor+1` → 정지 사유 `history_gap`.
- 송신: `encrypt` → `OutboxStore.enqueue`(정확 바이트) → POST. 409 → `clear_pending` → 동기화 → **새 client_id 로 재암호화**, 옛 항목 `reconciled`. 재시도는 항상 같은 바이트.
- **네트워크는 `withExclusive` 밖**. 엔진 연산과 상태 저장은 안. (수신 1페이지 = 트랜잭션 1개: load → 연산들 → save.)
- 전면 폴링 4초, 백그라운드는 푸시 wake(파이널라이저).

### 2.3 확장 ①② (L2 서버)
- `GET /v2/rooms?device=` → `RoomsResponse{rooms[RoomListing{room, epoch, revision, member, keypackages_outstanding, closed, last_seq}]}` — JWT subject 의 기기만. 공개 정보만. `last_seq`(2026-11-03, #659) = 방의 마지막 이벤트 seq(없으면 0): 영속 커서와 같으면 받을 것이 없다 — 클라이언트는 바퀴의 방 GET 과 송신 직전 GET 을 생략할 수 있다(옛 릴레이는 키 없음 → Swift `lastSeq == nil` → 생략 안 함). 생략 뒤 방이 움직였으면 POST 는 종전처럼 409 `cas_mismatch` → 재동기화·재암호화.
- `POST /v2/push/devices` `PushRegistration{device, apns_token(base64), topic}` → 204, 멱등(같은 기기 upsert = 토큰 교체). `DELETE /v2/push/devices?device=` → 204(등록이 없어도). 둘 다 JWT subject ↔ device 바인딩(미등록 403 `device_subject_mismatch`), topic 거부 400 `bad_topic`/`topic_not_allowed`. events insert 트랜잭션 **밖**에서 APNs HTTP/2(p8) 전송, 페이로드 `{"aps":{"mutable-content":1,"alert":{"loc-key":"NEW_MESSAGE"},"thread-id":"<room>"},"room":"<room>","seq":N}`. 토큰·p8 은 리포 밖. Go 테이블 `push_devices(device PK, token, topic, updated_at)`.
- 오너 결정 §14-2 = **허용**(2026-10-05, 3레인 선택에 포함). Bundle ID 는 미정 → `topic` 은 설정값.
- **2026-10-28 타이핑(#562, server/typing.go)**: `POST /v2/rooms/{r}/typing` `TypingPost{device, clear}` → 204(404 `no_such_room` · 410 `room_closed` · 403 `device_not_allowed`/`not_a_member` · 400; 라우트 없는 옛 릴레이는 404 `http_404` → 앱은 그 세션 동안 보내지 않는다). `GET /v2/rooms/{r}/events` 응답에 `typing?: [device]`(요청 기기 제외·미만료, TTL 6s, 정렬; 없으면 nil → `SyncPass.typing = []`). 릴레이는 그 기기의 새 application 이벤트를 저장할 때 신호를 지운다. `RelayTransport.postTyping(room:device:clear:)` 기본 구현은 404 `not_found`(옛 대역 호환). 메모리 전용 — 영속·푸시 없음.
- **2026-10-30 방별 알림 설정(server/mute.go)**: `POST /v2/rooms/{r}/mute` `MutePost{device, muted}` → 200 `MuteResponse{muted}`(요청 뒤 **같은 사람(actor)** 의 값; 게이트·오류는 `/read` 와 같고 `muted` 없으면 400 `muted_required`). `GET /v2/rooms/{r}/events` 응답에 `muted: bool`(옛 릴레이는 싣지 않는다 → nil → `SyncPass.muted = nil`). `RelayTransport.postMute(room:device:muted:) -> Bool` 기본 구현은 404 `not_found`. 릴레이는 꺼진 actor 의 기기를 application APNs 대상에서 뺀다(welcome 은 그대로). 앱: `AppModel.relayMuted`(키 없음 = 모름 → `RoomView` 툴바 🔔/🔕 버튼 숨김), `AppModel.setMuted(room:muted:)` 는 낙관적으로 바꾸고 실패하면 되돌려 `false`(방 화면이 알림), 진행 중에는 동기화 패스 값이 덮지 않는다. 목록 `CampfireCard` 는 꺼진 방 이름 옆에 `bell.slash`.
- **2026-10-29 읽음 위치 공유(#571 B 후속, server/read.go)**: `POST /v2/rooms/{r}/read` `ReadPost{device, seq}` → 200 `ReadResponse{read_seq}`(요청 뒤 **같은 사람(actor)** 의 읽음 위치 — 다른 기기가 더 멀리 봤으면 올린 값보다 크다; 404 `no_such_room` · 410 `room_closed` · 403 `device_not_allowed`/`not_a_member` · 400 `bad_seq`(0..last_seq 밖); 라우트 없는 옛 릴레이는 404 `http_404` → 앱은 그 세션 동안 보내지 않는다). `GET /v2/rooms/{r}/events` 응답에 `read_seq: int`(없으면 0; 옛 릴레이는 싣지 않는다 → nil → `SyncPass.readSeq = 0`). `RelayTransport.postRead(room:device:seq:) -> Int64` 기본 구현은 404 `not_found`. 앱: `AppModel.relayReadSeq`(패스·응답 값의 max 로만 오름) ↔ `LocalPrefs.readSeq`(안 읽음 판정은 두 값의 max; 릴레이 값은 `RootView` 가 prefs 에도 합쳐 둔다), `RoomView.reload` 가 `markRead` 와 함께 `AppModel.noteRead` 로 올린다(seq 가 이 세션에서 보낸 값·릴레이 값보다 클 때만, 같은 seq 는 한 번; 200 의 `read_seq` 만 반영). 릴레이 쪽 actor 는 mls_members 기준이라 참여 전 기기는 403 `not_a_member`(앱은 무시).

- **2026-10-29 새 기기 셀프서비스(#574 PR 3, server/devices.go · me.go · lobby.go, DEVICES-V4 「셀프서비스 라우트」)**: `POST /v2/devices/candidates` `DeviceCandidatePost{device_id, actor, signing_key, fingerprint}`(strict JSON, subject 는 JWT) → 201 `DeviceCandidatePosted{device_id, fingerprint, policy_revision, expires_at}`(TTL 10분, 앱은 만료 5분 전 재게시; 409 `device_exists` = ID 재사용 불가, 403 `first_device_out_of_band` = 운영자 E1, 404 = 옛 릴레이 → 운영자 흐름, 세션 동안 다시 묻지 않음) · `GET /v2/devices/candidates?device=` → `DeviceCandidates{policy_revision, candidates[DeviceCandidate]}`(같은 subject 의 활성 기기만) · `POST /v2/devices/approvals` `DeviceApprovalEvidence`(= `devicepolicy.AddDeviceEvidence`) → 201 `DevicePolicyCommit{device_id, approved_by, revision}` · `POST /v2/devices/roles` `DeviceRolesEvidence`(= `RolesEvidence`, roles 완전 목록) → 201 `DevicePolicyCommit{…, roles}` · `GET /v2/me` → `MeResponse{subject[, policy_revision, devices[MeDevice{device_id, actor, fingerprint, status, acceptance, roles}]]}`(옛 릴레이는 subject 만). 거부 가운데 본문을 써야 하는 둘 — 409 `stale_revision`(`revision` = 현재 → 한 번 재서명) · 403 `approval_rejected`(`detail`) — 만 `DevicePolicyRefusal` 로 던지고(`URLSessionRelayTransport.deviceRouteFailure`), 그 밖은 `RelayError`. `GET /v2/lobby/welcomes` 항목에 `from`(보낸 기기; 옛 릴레이는 nil). `RelayTransport` 의 다섯 메서드 기본 구현은 404 `not_found`. 판정(누가 서명하나 = 활성 + registrar 이거나 actor 에 registrar 없음, 형제 판정, 후보 필터, 증거 조립, 역할 완전 목록, 초대할 방, 등록 모드, 대기열 TTL 30분)은 `Sync/SelfService.swift`(웹 `self-service.js` 와 동일, Linux 테스트). 앱: 등록 대기 바퀴마다 `/v2/me` + 후보 게시(`AppModel.enrollment`), 준비 바퀴는 `/v2/me`(`meEveryRounds`=4) → 서명 자격이 있으면 우편함 → `candidates`(🔔 「새 기기 승인」, 설정 「내 기기」) → 지문을 **로컬** `policy_fingerprint` 로 다시 계산해 같을 때만 승인 시트 → `sign_approval` → POST → 승인 직후 내가 참여한 방을 `siblingQueue`(App Group defaults, 기기별)에 적고 바퀴마다 초대(키 패키지 없음·409·닿지 않음은 재시도, 30분 뒤 🔔 알림) · 형제 기기(`from` 이 같은 actor 의 활성 기록)가 보낸 Welcome 은 가족 기기도 자동 수락 · 「내 기기」의 registrar 부여/해제는 `sign_roles` → POST(마지막 registrar 해제 불가).
- **2026-11-05 x.com 링크 미리보기(#683 2단계, 이슈 #683 「2단계 API 계약 v1」)**: 릴레이 플래그 `-link-preview`(기본 off — 끄면 라우트 없음 404). `GET /v2/preview?url=<x.com 주소, unreserved 외 전부 percent-encoding>` → 200 `LinkPreview{url, site, title, description, image}`(`image` = 릴레이 상대 경로 `/v2/preview/image?u=…` 또는 null) · 404 `no_preview` · 502 `upstream_failed` · 400 `bad_url`. `GET /v2/preview/image?u=` → 이미지 원시 바이트. 둘 다 **다른 라우트와 같은 인증 헤더**(`makeRequest`) — 이미지 경로는 `LinkPreview.imageSource`(경로 정확히 `/v2/preview/image`, `u` = https + pbs/abs.twimg.com)로 검증한 뒤 이 릴레이 기준 주소에 다시 붙인다. `RelayTransport.linkPreview(url:)`·`linkPreviewImage(path:)` 기본 구현은 404 `not_found`. 앱: 사람·서비스 봇 글 말풍선의 첫 x.com 상태 글 링크(`ServiceLinks.previewTarget`)를 보일 때 묻고(`LinkPreviewStore`, 메모리 캐시 — 실패도 담아 10분 뒤 다시) 말풍선 아래 카드(`LinkPreviewCard`); 모든 실패는 카드 없이 링크만.
- **2026-11-11 기기 단위 대기(#755 3단계, 릴레이 #424 `server/wait.go`)**: `GET /v2/watch?device=&wait=<ms>&room=<방>:<after>`(반복, 1~64개, `wait` 상한 25 000) → 200 `WatchResponse{changed:[방], errors:{방: 코드}}` — `after` 뒤에 행이 있는 방이 있으면 즉시, 없으면 처음 바뀐 방(새 글·typing·읽음·알림·닫힘) 또는 대기 뒤 빈 결과. 방별 거부(`no_such_room`·`room_closed`)는 `errors`, 그 방은 기다리지 않는다. 라우트 없는 옛 릴레이는 **봉투 없는 404** → `RelayTransport.watch(device:rooms:waitMilliseconds:) -> WatchResponse?` 가 `nil`(기본 구현도 `nil` — 옛 대역 호환, 오류 아님). `URLSessionRelayTransport` 는 요청 타임아웃을 `max(requestTimeout, 대기 + 10 s)`. 앱: `AppModel.runForeground` 의 바퀴 사이 `pollInterval` 대기를 `serial` **밖에서** `WatchWaiter.wait`(`Sync/WatchWaiter.swift`, Linux 테스트)로 — 지원하면 바뀌는 즉시 다음 바퀴(최소 1 s), `nil` 이면 5분 동안 `pollInterval`, 오류면 그 바퀴만 `pollInterval`. 준비(`ready`)·포그라운드일 때만, 멈춘 방 제외. **누군가 입력중으로 보이는 동안은 `pollInterval`**(바퀴 사이 빈틈에 온 typing 해제는 행이 없어 다음 watch 가 알려 주지 않는다 — 웹 #765 와 같은 이유). 모드가 바뀌면 진단 기록 `watch: …`. 웹 `watch-loop.js`·Android `DeviceHub.waitForChange` 와 같은 규칙.
- **2026-11-05 미리보기 사이트 v2(#690 「계약 v2」 클라이언트 절)**: `GET /v2/preview/sites`(같은 인증, `makeRequest`) → 200 `PreviewSites{version: 2, sites[PreviewSite{id, name, hosts, preview}]}` — 디코드는 엄격(`version` ≠ 2·`sites` 가 배열 아님·유효 항목 0개 → `.decoding`; 형식이 틀린 항목 — 필드 없음/타입 다름/빈 이름/id 형식/평범한 소문자 호스트 이름(`PreviewSites.isPlainHost`)이 아닌 호스트 하나라도 — 은 그 항목만 버림, 같은 id 는 처음 것). `RelayTransport.previewSites()` 기본 구현은 404 `not_found`. 앱: `AppModel.login` 마다(세션당 한 번) 묻고 `@Published previewSites` 메모리 보관 — 받기 전·실패·404 는 내장 폴백 `PreviewSites.fallback`(= v1: x 호스트 링크 + `ServiceLinks.isStatusURL` 미리보기), 서버 전환·지우기는 폴백으로 되돌림. 링크: 서비스 봇 = 인스타그램 + 합집합(`serviceHosts`). 사람 · 에이전트 말풍선은 사이트 목록과 상관없이 http·https 주소면 링크(에이전트 2026-11-16, 사람 #1033 2026-12-11 — `ServiceLinks.anyAttributed` · `InlineMarkdown`). 카드 대상: preview:true 사이트에 속한 첫 링크(`ServiceLinks.previewTarget(in:sites:)`, 경로 판정은 릴레이 — 400/404/502/네트워크 = 카드 없음, URL별 음성 캐시 10분) → `GET /v2/preview?url=<링크 그대로>`; 카드에 응답 `site` 를 작게, 탭 = 말풍선 원 링크. 이미지 경로 검증(`LinkPreview.imageSource`)은 호스트 목록 대신 모양만(https + 평범한 호스트 이름) — 이미지 호스트 허용은 릴레이가 판정하고 요청은 언제나 이 릴레이 기준 주소로만 나간다.
- **2026-11-16 에이전트 말풍선 링크(오너 요청 「에이전트가 주는 url 은 어떤 주소든 링크로」, 클라이언트만 — 와이어·릴레이 무변경)**: 위 v2 절의 「에이전트 그대로(링크 없음)」를 대체. 에이전트 카드(`InlineMarkdown`)는 글 속 주소와 `[글자](주소)` 를 **호스트 제한 없이** http·https 면 링크(`ServiceLinks.agentLinks`·`agentURL` — 포트 허용, 코드 안은 글자 그대로). 막는 것: 다른 스킴(javascript: 등)·상대 경로(글자만) — 사용자 정보가 붙은 주소(`https://id@host`)도 링크(오너 「말 그대로 어떤 주소든」). 끝 문장부호·한국어 낫표·괄호는 주소에서 빼고, 짝 있는 `)` 는 남긴다. 미리보기 카드는 여전히 사람·서비스 봇 말풍선만. 웹 `service-links.js agentLinkParts`·Android `TextLinks.agentLinks` 와 같은 규칙·같은 테스트 벡터.
- **2026-12-14 기기 정책 크기 한도 구분(#1054, server/devices.go `policyFailure`)**: 승인의 400 `bad_candidate` 가 정책 크기 한도 때문이면 본문에 `limit`(`active_devices` · `active_per_actor` · `device_records`) · `current`(거부된 수) · `max`(한도)가 함께 온다 — 코드는 그대로라 그 전 앱은 종전처럼 읽는다. `RelayErrorBody` 에 세 필드, `deviceRouteFailure` 가 이 경우를 `DevicePolicyRefusal(limit:current:max:)` 로 올리고 화면은 `Strings.candidateLimit` 문구(웹 `strings.candidates.limit`·Android `Strings.candidateLimit` 과 같은 문장)를 보인다. 한도가 아닌 400 `bad_candidate` 는 종전처럼 `RelayError.refused`. 같은 변경에서 전체 활성 한도 32 → 48(DEVICES-V4).
- **2026-12-15 사람 닉네임(#1077 nickname v1, server/nickname.go · DEVICES-V4 「사람 닉네임은 actor 단위」)**: `GET /v2/nicknames?device=` → 200 `NicknameList{nicknames: {actor: 닉네임}, updated_at}`(가족 전체; 디코드는 `nicknames` 가 객체가 아니면 실패, actor 형식·이름 규칙에 맞지 않는 항목은 버림) · `PUT /v2/me/nickname` `NicknamePut{device, nickname}`(`""` = 지움) → 200 `NicknameEntry{actor, nickname, updated_at}`(actor = 그 기기의 정책 체인 기록) · 400 `bad_nickname` + `detail` → `NicknamePutResult.invalid`, 그 밖은 `RelayError`. 앞단·404(옛 릴레이)는 room-order 와 같고 `RelayTransport` 두 메서드의 기본 구현은 404 `not_found`. 이름 규칙·겹침 검사·판정은 `Sync/NicknameSync.swift`(`Nickname.problem` = 릴레이 `nicknameProblem`: 앞뒤 공백 없음 · 1~20 **코드포인트** · 금지 U+0000–001F·007F–009F·061C·200B·200E–200F·2028–2029·202A–202E·2060·2066–2069·FEFF · 글자·숫자·기호·문장부호 하나 이상; `Nickname.takenBy` = NFC·소문자·U+FE0E/FE0F 제거로 비교, Linux 테스트). 앱: 준비 바퀴마다 `syncNicknamesIfDue`(≥60초 간격, 404 면 세션 동안 끔 → `AppModel.nicknamesUnsupported`), GET·PUT 은 `nicknameRun` 한 줄(늦은 GET 이 방금 저장한 이름을 덮지 않게), 저장은 응답 actor 칸을 바로 바꾼다. 이름 우선순위는 `Strings+Names.swift` `PersonNames` **한 곳**(에이전트·알림 봇 = 고정 이름, 사람 = 닉네임 → `peopleNames` → actor) — 말풍선 이름줄·목록 미리보기·멤버·「내 기기」·입력 중·답장·NSE 알림 제목이 모두 이것을 쓴다. **NSE 공유**: 앱이 받은 표를 App Group 서버 스코프 defaults `hande.nicknames.<id>` 에 쓰고(`SharedStorage.writeNicknames` — `AppModel.adoptNicknames` 메인 액터 한 곳뿐), NSE 는 `SharedStorage.readNicknames` 로 **읽기만** 한다(`hande.shareTargets` 와 같은 단일 작성자 규칙; 캐시는 비밀이 아닌 표시 메타데이터, 지우기·로그아웃에도 남아 오프라인 시작에 쓴다). 웹 `nicknames.js`·Android 와 같은 규칙.

### 2.4 L3 수용
- 가짜 전송·가짜 엔진으로 Linux `swift test`: 정책 벡터 전부, 409 재암호화, 정확 바이트 재시도, 커서/ack, history_gap 정지.
- 격리 릴레이(`-access-mode disabled`, loopback) 스모크: relay-app 스모크와 같은 시나리오(초대→참여→양방향→릴레이 중단/재시작→재전송 200 duplicate). 실행은 macOS job 또는 수동(Linux 에선 Swift+xcframework 불가) — 최소한 벡터·전송 디코딩은 Linux 에서.

### 2.5 서버 탐색 `.well-known/hande` · 앱 서버 선택 (2026-10-29 #584 PR 2, `Relay/ServerDiscovery.swift`)
- **문서(릴레이 PR 1 이 서빙, 무인증, `Cache-Control: max-age=300`)**: `GET https://<host>/.well-known/hande` →
  `{"version":1,"relay":{"base_url":"https://<relay-host>","app_login":"/v2/app-login"},"hande":{"web_url":"https://hande.<도메인>"},"name":"<표시 이름>","min_app":{"ios":"0.1.0","android":"0.1.0"}}`.
  앱은 **엄격히** 읽는다(`ServerDiscovery.parseDocument`): `version` 은 정수 1 · `relay.base_url` 은 https(루프백만 http)·host 있음·사용자정보/query/fragment 없음·**끝 `/` 없음**(정규화하지 않고 거부 — 릴레이 `-well-known-public-url` 이 정규형을 광고한다) · `relay.app_login` 은 `/` 로 시작(없으면 `/v2/app-login`) · `hande.web_url` 은 같은 주소 규칙(선택) · `name` 은 다듬어 64자(선택) · `min_app.ios` 문자열(선택). 읽을 수 없는 문서는 **없는 것**으로 본다(다음 후보 → 직접).
- **탐색 순서(`ServerDiscoverer.discover`)**: 입력 정규화(스킴 없음 → https, host 소문자, 끝 `/` 제거, query/fragment 버림, 사용자정보 거부, http 는 localhost·127.0.0.1·::1 만) → 후보 `https://<host>/.well-known/hande` → `https://hande.<host>/.well-known/hande`(host 가 이미 `hande.` 이거나 루프백·IP 리터럴이면 첫 번째만; 입력 경로는 버리고 포트는 지킨다) → 문서가 없으면 **입력값 자체**가 릴레이 base URL(`discoveredVia: .direct`) → `GET <base>/v2/health` 가 200 `{"ok":true}` 일 때만 성공. 문서의 `min_app.ios` 가 앱 `CFBundleShortVersionString` 보다 크면(`AppVersion` 숫자 조각 비교) health 전에 `.tooOld`.
- **결과** `ServerInfo{baseURL, name?, appLoginPath, webURL?, discoveredVia: wellKnown|direct|buildDefault, minAppIOS?}` · 실패 `ServerDiscoveryFailure` = invalidInput · insecure(host) · notFound(host, 직접 경로의 health 실패) · healthFailed(baseURL, detail, 문서는 있는데 릴레이가 안 받음) · tooOld(minimum, current) · network.
- **앱(FamilyChat, `Sync/ServerStore.swift`·`Sync/ServerScope.swift`)**: 선택은 App Group UserDefaults `hande.server` 에 JSON `{baseURL, name?, discoveredVia, selectedAt(ISO 8601)}`, 「서버 바꾸기」는 값을 지우고 `hande.server.cleared=true`(다음 실행에 빌드 기본값으로 되돌아가지 않게). 해석(앱·NSE 동일 `ServerStore.resolve`): 선택 → 비움이면 없음 → 빌드 설정 `FC_RELAY_URL`(Info.plist `FamilyChatRelayURL`, `discoveredVia: .buildDefault`) → 없음(`AppModel.Phase.needsServer`, `ServerSelectView`). 로그인은 선택한 서버의 `app_login`(§12-C A, `hande://auth` 콜백 불변).
- **서버별 네임스페이스** `ServerScope(id = FNV-1a 64비트(정규화 base URL) hex 16자 — 보안 해시 아님, 로컬 이름 공간 이름)`: 파일 `<컨테이너>/servers/<id>/{mls/, messages.db}` · App Group defaults 키 `familychat.deviceId.<id>`·`familychat.actor.<id>`·`hande.nicknames.<id>`(#1077, 앱만 씀·NSE 읽기) · 앱 전용 defaults 키 `familychat.push.registration.v1.<id>`·`hande.readSeq.<id>`·`hande.roomOrder.<id>` · Keychain 자격증명 account `v1.<id>`(service `familychat.relay-credential`). 스코프하지 않음: 봉인 키 `fm.mls.state-seal`/`seal-v1`(파일 보호 키) · `hande.siblingInvites.<device>`(기기 ID 가 스코프마다 새로 남) · `hande.server`. 옛 설치(스코프 없는 자리)는 업데이트 뒤 첫 실행에 `LegacyScopeMigration` 이 기본 서버 스코프로 한 번 옮기고(`mls/`·`messages.db*` 이동, 키 복사 후 옛 키 삭제, Keychain `v1` → `v1.<id>`) `hande.server` 에 기본 서버를 적는다. NSE 는 스코프 디렉터리가 아직 없으면(이관 전) 아무것도 만들지 않고 대체 알림만 낸다.
- 딥링크 `hande://server?url=<주소>`(웹 설정 화면이 QR·링크로 노출) — 앱은 붙여넣기·`onOpenURL` 로 받아 같은 탐색을 돈다. QR 스캔은 카메라 권한과 함께 후속.

## 3. 저장 경계 — `MlsStateStore` 등 (`Store/`)

### 3.1 파일 구현(L1) 요구
- 경로: App Group 컨테이너 `mls/<room>.state`(봉인 바이트), `mls/<room>.lock`(0바이트, flock 앵커), `mls/<room>.gen`(generation, 원자 교체), `messages.db`(SQLite, §4).
- 잠금: `flock(LOCK_EX)` on `<room>.lock`, `timeout` 은 폴링(50 ms)으로. 재진입은 오류. **NSE 는 timeout 짧게(≤5 s)** — 못 얻으면 대체 알림(파이널라이저).
- 원자 영속: `<room>.state.tmp` 쓰기 → `fsync` → `rename` → 디렉터리 `fsync` → `.gen` 갱신. 봇 `persist_state` 와 동일.
- 봉인: 평문 `export_state` → libsodium secretstream(또는 CryptoKit `ChaChaPoly` — **둘 중 하나로 L1 이 결정·기록**, 직접 만든 KDF/nonce 금지) 키 = Keychain 32B(`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, iCloud 금지). 파일 보호 `.completeUntilFirstUserAuthentication`.
- 무결성: 파사드 record HMAC 은 바이트 안에 이미 있음; 파일 레벨은 봉인의 AEAD 태그로 충분.

### 3.2 계약 테스트
`Tests/FamilyMLSCoreTests/StateStoreContract.swift` 의 `StateStoreContract.run(label:makePair:)` 를 **그대로** 호출(InMemory 가 기준). `makePair` = 같은 디렉터리를 여는 두 스토어 인스턴스(두 프로세스 대역).

### 3.3 결함 주입(L1 추가 테스트, PERSISTENCE.md 26검사 대응)
abort-before-write · abort-after-tmp-before-rename · abort-after-rename-before-gen · 손상 파일(봉인 태그 불일치 → `sealing`) · 잠금 보유 중 프로세스 "죽음"(flock 은 fd 닫히면 해제 — 테스트로 증명) · 두 인스턴스 교대 쓰기 1,000회 generation 단조 증가.

### 3.4 호출자 규칙
트랜잭션 안: `load` → 엔진 연산 → `save`. 밖: 네트워크·UI. 연산이 `.rejected` 면 `save` 하지 않고 throw(디스크 불변).

### 3.5 선택 계약 — 방 상태 삭제 `RoomStateRemoving` (2026-10-15 추가, `Store/StateRemoval.swift`)
`MlsStateStore` 는 그대로(동결). ⛔ 정지 해제(#271 §9-4 "정지 이유" 의 다음 행동)는 **이 기기의 방 상태를 버리고 재초대를 기다리는 것**뿐이라
`removeState(room:timeout:)` 를 별도 프로토콜로 두고 `FileStateStore` 만 채택한다(`stateStore as? RoomStateRemoving` 로 선택 적합).
규칙: 방 flock 안에서 `<room>.state(.tmp)`·`<room>.gen(.tmp)` 삭제 → 디렉터리 fsync, `.lock` 앵커는 유지, 멱등, 그 뒤 `generation == 0`·`load() == nil`.
`_identity` 슬롯은 호출자(AppModel)가 거부한다. 거부된 commit 을 받아들이는 경로는 어디에도 없다.
`removeAllState(timeout:)` 는 "이 기기 지우기"(§9-5) 전용 — 디스크의 모든 방(`_identity` 포함)을 방마다 잠금을 잡고 지운다. 잠금 실패는 거기서 throw(부분 삭제, 재호출 멱등).
같은 용도의 `FileSQLiteStore.wipe()` 는 네 테이블의 행만 지우고 연결·스키마는 유지한다(열린 핸들이 있어 파일 unlink 는 쓰지 않는다).

### 4.1 선택 계약 — 첨부 지연 로딩 `AttachmentLoading` (2026-10-15 추가, `Store/AttachmentLoading.swift`, #364)
`MessageStore` 는 그대로. 첨부 상한이 5 MiB 가 되면서 타임라인 500행을 BLOB 포함으로 읽을 수 없어, `messageHeads(room:after:limit:)`(BLOB 없이 `attachmentBytes` 만)
+ `attachment(room:seq:)`(본체 한 건)를 별도 프로토콜로 두고 `FileSQLiteStore` 가 채택한다(`messageStore as? AttachmentLoading`). 미채택이면 종전 읽기.
2026-10-21 추가(#469): `messageHeadsTail(room:limit:)` — 방의 **최신** `limit` 건(seq 오름차순). 타임라인은 이것을 쓴다; `messageHeads(after: 0, limit: 500)` 는 가장 오래된 500건이라 501번째 행부터 화면에 오르지 않았다. 프로토콜 확장 기본 구현(전부 읽어 꼬리) 이 있어 기존 채택자는 그대로 컴파일되고, `FileSQLiteStore` 는 `ORDER BY seq DESC LIMIT` 로 덮어쓴다.
`RoomSyncEngine.Configuration.maxApplicationBytes`(기본 nil) 는 프로세스 예산 보호: 넘는 application 이벤트 **앞에서** 페이지를 끝내고(`SyncPass.deferredSeq`, 커서 불변) 제한 없는 호출자(앱)가 처리한다. NSE 기본 1 MiB.

## 4. 메시지 보관 — `MessageStore` / `MessageSchema.ddl` (`Store/MessageRecord.swift`)
DDL v1 동결(`schema_version`). `messages(room, seq)` PK, `rooms.halted_reason`, `outbox(room, client_id)` PK + `sha256`, `cursors`. L1 이 SQLite(`sqlite3` C API, 의존 0)로 구현하고 `MessageStore`·`OutboxStore`·`CursorStore` 를 **한 DB** 에 둔다(Data Protection 동일).

## 5. CI 예산
- `native-mls-ios.yml`: `swift-core-linux` ≤10분(순수 Swift) · `ios-ffi-host` ≤15분 · `ios-build` 2줄(matrix) — `main` ≤25분(아래 측정 클래스 제외) · `a11y` ≤20분(`A11yTraversalUITests`만, #1047 B-8). 경로 필터로 무관한 PR 은 스킵.
- L2 는 `native-mls.yml`(≤25분)·`native-mls-bot`(≤15분) 안에서.

## 6. 기록된 결정
- 2026-10-05 오너: 3레인 병렬(1번). §14-2 릴레이 확장 허용. 인증 기본 A(쿠키), 파일럿 B 폴백 허용. Bundle ID 미정(설정값).
- 파이널라이저 = bangtong(오너가 바꿀 수 있음). → **2026-10-07 오너 재배정: 파이널라이저 = seoseo(서서)**("다른 노드에서 하자 서서로 하자"). 작업 노트 `NOTES-FINALIZER.md`.
- 2026-10-07 파이널라이저: §2.1 close 200·`room_closed` 410·쿠키는 엣지 경유 전용으로 정정(서버 기준, #282 기록). 서버 무변경.
- 2026-10-07 파이널라이저(§12-D, 오너 승인): `URLSessionRelayTransport.registerPush`/`unregisterPush` 를 §2.3 와이어 그대로 구현(서버 `push.go` 대조, 404 고정 제거). 프로토콜·타입 무변경. 토큰 재등록 정책·NSE 정합 규칙은 `NOTES-FINALIZER.md` D4~D8.
- 2026-10-05 오너 배정: **L1 = soonwook(순욱) · L2 = gwakga(곽가) · L3 = nosuk(노숙)**. 레인 이슈 #274 / #275 / #276. L2 는 제안이 그대로 채택된 것이며 고정은 아니다(Linux 로컬 컴파일이 가능한 유일한 레인).
- 2026-10-17 #380 P5-3(오너 결정 D1 A·D2 8/30d·D3 32): `RelayTransport` 에 로비 4 라우트(`postLobbyKeyPackages`·`consumeLobbyKeyPackage`·`lobbyStatus`·`lobbyWelcomes`, server/lobby.go 와이어 그대로; 프로토콜 기본 구현 = 404 → 옛 릴레이·옛 대역 호환) + `LobbyKeyring`(`_lobby` 슬롯 = 파사드 상태 + 게시 장부 JSON; 릴레이 FIFO 소비 전제로 `published.count − live` 만큼 로컬 비밀 삭제 후 보충). 앱은 방 동기화 **뒤** `lobbyWelcomes` 로 미참여 방을 찾아 방 상태를 슬롯 사본으로 바꾸고 커서를 Welcome 앞으로 되감아 join(오너 actor 자동 / 가족 1탭). `RoomMembership.invite` 는 방별 → 로비 순서로 소비(봇과 동일).
- 2026-10-27 #521 iOS(웹 #518·#522 와 동일 동작): `PendingWelcome.keyPackageRef`(릴레이 `key_package_ref`, 옛 릴레이는 nil) + `LobbyKeyring.replenish(target:protect:prune:)` — 아직 참여하지 않은 Welcome 이 쓴 key package 의 비밀은 지우지 않고 장부 앞쪽에 남긴다(`LobbyReport.kept`; ref 를 모르는 Welcome 과 실패가 함께 있으면 `prune: false`). 앱: 자동 참여 실패는 세션당 `AppModel.adoptTries`(2) 번까지 재시도 뒤 `pendingInvites`+`inviteStates`(새 초대/수락하는 중/자동 수락 실패 n회 — 사유)에 남고, 대화 목록 🔔(`NotificationsView`)·초대 카드가 수락/다시 시도(횟수 초기화)/무시를 받는다. 와이어·서버 무변경.
- 2026-10-29 #584 PR 2(오너 결정: 공개 출시 전제, Matrix 홈서버 방식): Core 에 `Relay/ServerDiscovery.swift`(순수 탐색·문서 파싱·버전 비교, §2.5) 추가. `RelayTransport`·`RelayTypes` 무변경. 앱은 `FC_RELAY_URL` 을 기본값으로 강등하고(비면 서버 선택 화면) 모든 로컬 저장을 서버 스코프로 옮겼다(§2.5 표). 릴레이 쪽 `.well-known/hande` 라우트는 PR 1(별도).
- 2026-10-29 #584 PR 4(App Store 준비, 앱 트리만 — 계약·와이어·서버 무변경): 앱·NSE `PrivacyInfo.xcprivacy`(수집 유형 = `docs/hande/app-store-review.md` §1-1, Required Reason API = UserDefaults `CA92.1`+`1C8F.1` · FileTimestamp `C617.1`(Rust 정적 라이브러리) — 근거 표는 `README.md` 「App Store 준비」), 릴리스 워크플로 `distribution` 입력(`appstore-public` = `FC_RELAY_URL` 빈 값), 온보딩 문구, 설정 정책 링크(`Strings+Policy.swift`). 새 코드 파일은 앱 전용(NSE 소스 목록에 넣지 않는다).
