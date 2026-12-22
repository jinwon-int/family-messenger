# Steward — 에이전트가 방을 만들고 사람·에이전트를 넣는 모드 (#372 P2)

오너가 채팅으로 "방 만들고 정인 넣어줘"라고 지시하면 운영 노드(육손)가 공명의 봇에 명령을
넣고, **봇 프로세스 하나**가 MLS 상태를 움직인다. 기기(서명키·정책 체인 등록)는 하나,
방은 여러 개. 새 방의 기본 모드는 `silent`(동기화만, 답 없음 — 오너 결정 D3).

## 파일 배치 (`--rooms-dir <dir>`)

| 경로 | 뜻 |
|---|---|
| `--identity-file <path>` | `Device::export_identity` 봉투(서명키만, 그룹 없음). 0600. 한 번 만들면 바꾸지 않는다. |
| `<dir>/<room>.state` | 방별 `StateEnvelope`(기존 `--state-file` 과 같은 형식: 커서·epoch·joined·그룹 상태). |
| `<dir>/<room>.mode` | `agent`·`silent`·`alert`(#423)·`feed`(#1171)·`archive`(#1094, [ARCHIVE.md](ARCHIVE.md)). 없으면 `silent`. `agent` 는 기본 **한 방만**; `--room-frames` 로 띄우면 여러 방(아래). `archive` 는 `--archive-dir`·`--archive-recipient-file` 로 띄운 steward 에서만 — 이 둘이 있으면 `join` 한 방의 기본 모드가 `archive` 다. |
| `<dir>/<room>.wake` | #940 그룹방 호출어(한 줄에 하나, `#` 주석). 있으면 그 `agent` 방은 **오너가 이름을 부른 메시지만** turn(아래 「그룹방」). 없으면 개인방 규칙. 메시지마다 다시 읽음. |
| `<dir>/<room>.moderator` | #989 그 방의 사회자 actor(한 줄, `#` 주석). 있으면 사회자 봇의 라운드 머리 붙은 호명이 이 에이전트의 의견 전용 turn이 된다(아래 「팀 토론방」). 메시지마다 다시 읽음. |
| `<dir>/<room>.roster` | #989 **사회자 노드에만**: `actor 호출어…` 한 줄에 한 에이전트. 사회자 답이 누구를 불렀는지 세는 데 쓴다. |
| `<dir>/<room>.state.refused` | #263 정지 마커(기존과 동일). |
| `<dir>/cmd/<id>.json` → `<dir>/out/<id>.json` | 명령 큐. CLI 가 쓰고, 세션이 하나씩 처리한 뒤 결과를 쓴다. |
| `<dir>/responder.state` | 응답기 inbox(#354, 기존 `<state>.inbox.json` 역할). |
| `<dir>/health.json` | #426 노드 로컬 진단(doctor/fleet-watch 가 읽음). 아래 「health.json」. |

## health.json (#426, 스키마 v1)

세션이 journal 에만 남기던 릴레이 도달성·403·방 정지 상태를 파일로 투영한다. **값이 바뀔 때**(릴레이 up↔unreachable, 오류 분류, 403, 방 `joined`/`mode`/`halted`/`relay_missing`/`relay_diverged`/`pending`) 바로 쓰고, 그 밖에는 **30초마다** 다시 쓴다(`cursor`·`epoch`·`attempts` 는 이 주기에 실린다). tmp + rename 원자적 쓰기, 모드 0640. 쓰기 실패는 `health_write_failed` 한 줄만 남기고 세션은 계속 돈다.

```json
{"version":1,"device":"seoseo-bot","pid":1234,"started":1794260000,"updated":1794270000,
 "relay":{"state":"up","since":1794269900,"attempts":0,"last_error_class":"timeout","outages":3},
 "access":{"last_403":{"code":"device_subject_mismatch","at":1794260000}},
 "rooms":[{"room":"seoseo","joined":true,"mode":"agent","halted":false,"halt_reason":null,"relay_missing":false,"relay_diverged":null,"pending":false,"cursor":120,"epoch":4}]}
```

- `relay.since` = 마지막 전이 시각, `outages` = 이 프로세스가 시작한 뒤 unreachable 로 바뀐 횟수, `last_error_class` = 마지막 끊김의 분류(회복 뒤에도 남음): `refused`·`timeout`(연결 타임아웃)·`read_timeout`(응답 대기 타임아웃, EAGAIN)·`reset`·`protocol`·`gateway`(502–504)·`io`·`other`. 원문·주소는 남기지 않는다.
- `access.last_403` 은 루프를 끝내는 403 이다. 재시작한 같은 device 의 프로세스가 이어받는다.
- `halt_reason` 은 `<room>.state.refused` 마커의 `reason` 을 쓰는 순간 복사한 값이다(정본은 마커). 읽을 수 없는 마커는 `unreadable`.
- `relay_missing`(#814): 이 기기가 릴레이에서 본 적이 있는 방(joined이고 `cursor`나 `epoch`가 0보다 큼)에 릴레이가 404 `no_such_room`을 돌려준다 — 오래된 스냅샷으로 복원하면 스냅샷 뒤에 만든 방이 이렇게 된다. 정지(`halted`)가 아니고 방 상태 파일도 지우지 않는다. 그 방은 계속 폴링하며(라운드당 404 한 번, 다른 방에 영향 없음) 다음에 페이지를 받으면 풀린다. 이벤트는 바뀔 때만 `relay_missing{room, cursor, epoch}` → `relay_present{room}`. `room create` 직후 첫 초대 전(릴레이 방이 아직 없음, cursor·epoch 0)과 joined가 아닌 방은 해당하지 않는다. 연결 실패·5xx는 지금처럼 `relay_unreachable`이다. `room status`와 주기적 `status` 이벤트에도 같은 값이 실린다.
- `relay_diverged`(#813 1단계): 릴레이가 이 기기의 MLS 상태보다 뒤에 있다 — 오래된 스냅샷으로 복원해 구성원 변경(commit)이 사라진 방. 맞으면 `null`, 어긋나면 `{"reason", "relay_epoch", "local_epoch"}`. `reason` 은 `epoch_regressed`(릴레이 방 epoch < 이 기기 MLS epoch — 정상 운영에서는 릴레이가 늘 같거나 앞선다, host-core `room::epoch_regressed`) 또는 `not_a_member`(릴레이가 403 `not_a_member` 인데 다음 페이지까지 따라잡은 이 기기 그룹은 아직 자기를 멤버로 안다 — 그 사이 자기를 뺀 commit 을 읽었으면 해당하지 않는다). **알리기만 한다** — 정지(`halted`)도 복구도 하지 않고, 영속하지 않는다(재시작 뒤 첫 페이지가 다시 판정). 이벤트는 바뀔 때만 `relay_diverged{room, reason, relay_epoch, local_epoch}` → `relay_realigned{room}`. `room status` 와 주기적 `status` 이벤트에도 같은 값이 실린다. 운영자는 그 방을 새로 연다(`room create` + `room invite`).
- 단일 방 `session` 모드는 파일을 쓰지 않는다(steward 전용).

## 명령

```
native-mls-bot extract-identity <room> <device> --state-file <기존 state> --identity-file <새 identity>
native-mls-bot <base-url> steward <device> --identity-file <path> --rooms-dir <dir> [--responder-unix …] [--access-jwt-file …]
native-mls-bot room create  <room> [agent|silent|alert|feed|archive] --rooms-dir <dir>   # 로컬 그룹 생성(릴레이 방은 첫 초대 commit 이 만든다)
native-mls-bot room join    <room>                  --rooms-dir <dir>   # key package 게시 → 멤버가 초대하면 Welcome 으로 참여
native-mls-bot room invite  <room> <device>         --rooms-dir <dir>   # 상대의 key package 소비(방 → 없으면 로비, #380 P5) → Add commit → echo 뒤 Welcome
native-mls-bot room remove  <room> <device>         --rooms-dir <dir>   # Remove commit(bare)
native-mls-bot room close   <room>                  --rooms-dir <dir>   # 릴레이 방 닫기(410 room_closed) + 이 봇에서 방 잊기(#389)
native-mls-bot room members <room>                  --rooms-dir <dir>
native-mls-bot room mode    <room> agent|silent|alert|feed|archive --rooms-dir <dir>
native-mls-bot room status  <room>                  --rooms-dir <dir>   # room 인자는 형식상 필요(아무 식별자)
```

`room …` 은 결과 JSON 한 줄을 stdout 에 쓰고 `ok` 가 아니면 exit 1. 세션이 없으면 90초 뒤
"timed out waiting for the steward" 로 실패한다(큐 파일은 지운다).

## 응답기에서 방 명령 (P4)

응답기(ccc-node 워커)도 같은 명령을 부를 수 있다 — 파일 큐가 아니라 응답기 포트의 `tool` /
`tool-result` 프레임으로(`AGENT.md` "도구(P4)"). 봇이 **owner actor 가 시작한 turn** 에서만 받고,
인수를 `[A-Za-z0-9_-]{1,64}` 로 검사한 뒤 위 CLI 와 같은 `Steward::execute` 로 실행한다. 대응:

| tool | 명령 |
|---|---|
| `room_create{room, mode?}` | `room create <room> [agent\|silent\|alert\|feed]`(기본 silent) |
| `room_join{room}` | `room join <room>` |
| `room_invite{room, device}` | `room invite <room> <device>`(방 key package → 없으면 로비, #380 P5) |
| `room_remove{room, device}` | `room remove <room> <device>` |
| `room_close{room}` | `room close <room>`(#389) |
| `room_members{room}` | `room members <room>` |
| `room_mode{room, mode}` | `room mode <room> agent\|silent\|alert\|feed` |
| `room_status{}` | `room status`(room 자리는 `-`) |

결과 JSON 은 `out/<id>.json` 과 같은 모양(`ok` 포함). `steward` 모드가 아니면 `steward_only`, 오너가
아니면 `owner_only`, 인수 불량은 `bad_arguments` 로 거절되고 방에는 아무것도 게시되지 않는다.
이벤트 로그: `agent_tool{name, op, room, arg, ok}`.

## 초대 흐름 (relay-app 의 `invite` 와 같은 규약)

1. 피초대 기기가 key package 를 올린다 — 그 방에(iOS 「참여 요청」(방 이름 입력), relay-app 「키 패키지 게시」, 봇 `room join`)
   **또는** 방과 무관한 **로비**에(앱이 실행될 때 자동 보충, #380 P5 — 사람 기기는 방 이름을 몰라도 초대받을 수 있다).
2. `room invite <room> <device>`: 먼저 `GET /v2/rooms/<room>/keypackages?device=…&consumer=<봇>`, 없으면(404)
   `GET /v2/lobby/keypackages?device=…&consumer=<봇>&room=<room>` 로 **로비 fallback**(릴레이는 방이 아직 없거나
   봇이 멤버일 때만 허용) → `invite_with_commit` → **대기 commit 과 Welcome 을 방 상태 파일에 먼저 저장**(#1047 A, ios-ffi 와 같은
   규칙) → 외부 JSON 에 `members`(merge 뒤 로스터, actor 는 device 접두) 를 실어
   **commit POST**(CAS = 현재 epoch). 결과는 `pending`(seq) + `key_source: "room" | "lobby"`. 409 면 `clear_pending` 뒤 오류
   (파일의 대기 기록도 지운다).
   둘 다 없으면 게시 없이 오류: `no key package for <device> in room <room> or in the lobby (앱을 한 번 열어 로비 키를 보충하세요)`.
   `room join`(봇 자신의 참여)은 그대로 방 범위 key package 만 올린다 — 로비는 사람 기기용.
3. 세션이 자기 commit echo 를 읽으면 `merge_pending` → epoch+1 → 상태 저장 → **Welcome POST**(targets=[device]).
   이벤트 로그: `own_commit_merged`, `welcome_sent`.
   POST 뒤 echo 전에 봇이 재시작돼도 상태 파일의 대기 기록으로 이어 간다: echo 에서 merge 하고 Welcome 을 보낸다.
   merge 를 저장한 뒤 Welcome 전에 멈췄으면 다음 poll 이 보낸다(client id 가 commit seq 라 겹쳐 보내도 릴레이가 중복으로 처리).
   commit 이 릴레이에 닿지 못했고 다른 commit 이 그 epoch 를 가져갔으면 Welcome 을 버린다(`own_commit_dropped`).
4. 피초대 기기가 Welcome 으로 참여한다.

제거도 같다(Welcome 없음). pending 이 남아 있는 동안 같은 방의 invite/remove 는 거부된다.

## 방 닫기 (#389)

`room close <room>` = `POST /v2/rooms/<room>/close?device=<봇>` → 릴레이가 방을 tombstone 하고 이후 모든 경로가 410 `room_closed` 를
돌려준다(앱은 「운영자가 이 대화방을 닫았습니다」로 정지하고 「목록에서 지우기」를 보인다). 그다음 봇이 그 방을 잊는다 —
`<room>.state`·`<room>.mode`·`<room>.state.refused`·`.state.tmp` 삭제 + 세션 메모리에서 제거(재시작해도 되살아나지 않는다).
- 거부: `agent` 모드 방(먼저 `room mode <room> silent`), 자기 commit 이 pending 인 방, 모르는 방.
- 결과 `relay`: `closed`(200, 이미 닫힌 방도 멱등) · `absent`(404 `no_such_room` — 만들기만 하고 초대한 적 없는 방) ·
  `not_member`(403 `not_a_member` — 이 봇이 내보내진 방, 또는 아직 참여 전 방은 요청 없이) → 셋 다 로컬에서는 잊는다.
- 되돌릴 수 없다: 닫힌 방은 다시 열리지 않는다(새 방을 만들어 초대). 응답기 도구 `room_close` 도 owner-only·승인 대상이다.
- **다른 멤버 봇(#1115)**: 같은 방의 다른 steward 봇은 그 방 페이지 읽기에서 410 `room_closed`를 받는다. 그 봇은 그 방만 닫은 쪽과 같은 방법으로 잊는다(`<room>.state`·`<room>.mode`·`.state.refused`·`.state.tmp` 삭제, 세션에서 제거, `room_closed_forgotten` 줄). 세션은 계속 돌아 다른 방은 멈추지 않는다. 파일을 지우지 못하면 `room_closed_forget_failed`를 남기고 방만 세션에서 빼며, 재시작하면 410을 다시 만나 재시도한다. `.wake`·`.moderator`·`.roster` 같은 방 설정 파일은 `room close`처럼 남긴다. steward가 아닌 단일 방 세션은 지킬 다른 방이 없으므로 예전처럼 종료한다.
  - 이 판 전의 봇은 410에 프로세스가 끝나고 재시작마다 다시 410을 만나 반복 재시작했다. 그 봇들이 멤버인 방을 닫을 때는 **멤버 봇마다 먼저** 「유휴 게이트 확인 → 봇 정지 → `<room>.*` 파일 백업 이동 → 시작」을 하고 마지막 봇으로 닫는다.
  - **봇 정지 · 시작 · 교체 전에는 그 노드 에이전트 브리지의 유휴 게이트를 먼저 본다**(ccc-node `scripts/bridge-idle-gate.py --unit ccc-hande-bridge.service`, 사용자 유닛은 `--user <계정>`, runit은 `--main-pid <브리지 PID>`). 봇이 끊기면 브리지는 진행 중인 턴을 `worker_gone`으로 버린다. 백그라운드 서브에이전트를 기다리며 연기된 턴도 진행 중이다. 바쁘면 바꾸지 않고(`ABORT_BUSY`) 기다리거나 다음 봇으로 넘어간다.

## 제약·주의

- 릴레이 재시작·일시 장애(#392): 방 페이지 읽기가 연결 거부·reset·응답 잘림·502/503/504 로 실패하고 그 방이 아직 움직이지 않았으면 세션을 끝내지 않고 기다린다(0.5초부터 두 배, 최대 30초). 이벤트 `relay_unreachable{attempt, wait_ms, error}` → 복구 시 `relay_reachable{after_attempts}`. 페이지 처리 도중(Welcome·echo POST)의 실패는 지금처럼 세션을 끝내 디스크 커서에서 다시 시작한다. 릴레이 대기(#755)의 `/v2/watch` 요청도 이때 끊기며, 봇은 폴링으로 돌아가(`relay_watch{mode: poll, reason: error}`) 위 규칙대로 기다렸다가 릴레이가 돌아오면 다시 watch 를 쓴다.
- 릴레이는 기기당 방 생성 32개(`RoomsMaxPerDevice`, #380 D3로 16→32). 새 actor 는 기존 방에 commit 할 수 없다 — 사람 기기는 **초대로만** 들어간다.
- `agent` 방은 기본 한 번에 하나(응답기는 그 방의 메시지만 받고, 답도 그 방에만 쓴다). 여러 개는 아래 `--room-frames`.

## 여러 agent 방 (#423, `--room-frames`)

노드 개인방 + 플릿 알림방(+ 이후 공용방)을 봇 하나·응답기 하나로 서빙한다. `--room-frames`(또는 env
`NATIVE_MLS_BOT_ROOM_FRAMES=1`)로 띄운 steward 만 `agent` 방을 여러 개 둘 수 있다(없이 둘 이상이면 지금처럼 기동 거부).

| 항목 | 단일 방 와이어(기본) | `--room-frames` |
|---|---|---|
| `turn` 프레임 | `room` 없음, `turn_id = t-<seq>` | `"room": "<방>"`, `turn_id = t-<방>-<seq>`(릴레이 seq 는 방마다 따로라 충돌 방지) |
| 답·진행·승인·uncertain | 유일한 agent 방 | **요청이 온 방**(그 방이 아직 `agent` 일 때만 — 도중에 silent 로 바꾸면 말하지 않음) |
| `notice` 프레임 | agent 방 이름일 때만 | 그 방이 `agent`·`alert`·`feed` 면 게시, 아니면 버림(`agent_outbound_dropped`) |
| 재시작 시 미확인 턴 | agent 방 | 그 턴의 방(inbox 에 `room` 기록; #423 이전 inbox 는 첫 agent 방) |

- 동시 turn 은 프로세스 전체 1개, 큐(`queue_max`) 하나를 방들이 공유한다(Matrix 브리지와 같음).
- `alert` 모드 = 플릿 알림방: `notice` 만 게시하고, 그 방 메시지는 turn 이 되지 않는다(복호화·커서만 진행). 봇끼리의 말 규칙은 #425.
- `feed` 모드(#1171) = 글만 올리는 방(뉴스 묶음 등): `notice` 를 쓴 그대로 게시한다 — `alert` 와 달리 `[alert:<actor>]` 머리를 붙이지 않는다(첫 줄 `## …` 이 제목이 된다). 읽는 봇이 없는 방에만 쓴다: 방 메시지도 다른 봇의 글도 turn 이 되지 않는다. 워커가 써 넣은 `[alert:…]` 머리는 지운다. 이 모드를 모르는 옛 바이너리는 `silent` 로 읽어 글을 버리므로 **바이너리를 먼저** 바꾼다.
- 응답기(ccc-node hande 브리지)는 `room` 이 자기 설정 방 목록에 있어야 받는다(없으면 `rejected: room-not-allowed`) — 방을 agent 로
  바꾸기 전에 브리지 방 목록에 먼저 넣는다. 세션은 `(actor, room)` 별로 갈린다.
- `status` 이벤트는 내용이 바뀌면 1초 안에, 그대로면 20초마다 한 번 찍힌다(전에는 매초 — 봇 하나가 하루 약 8만 6천 줄). 지금 상태는 `journalctl … | grep '"event":"status"' | tail -1`, 정체 감시는 `health.json`(30초)으로 본다.
- `status` 이벤트의 `polls_per_round` = 모든 방을 읽는 라운드의 GET 수(방 수). 방을 늘리면 폴링 요청이 비례해 는다(④ #424 측정 입력). #755: `status.relay_watch` 가 `watch` 면 그런 라운드는 60초 안전망일 때뿐이고 평소에는 릴레이 `/v2/watch` 가 알린 방만 읽는다(`AGENT.md` "릴레이 대기"); `poll` 이면 매 라운드다.
- 되돌리기: 추가 agent 방을 `room mode <방> silent` 로 돌린 뒤 `--room-frames` 를 뺀다.
- 실제 릴레이 검증: `tests/native_mls_bot_rooms_smoke.py`(CI native-mls) — steward 봇 2개 + 가짜 응답기로 agent 방 2개·silent 방 1개 라우팅, 재시작 뒤 커서·inbox 보존.

## 그룹방 — 호출어로 지목된 에이전트만 답 (#940 1단계 · #790)

오너와 에이전트 여럿이 한 방에 있는 **오너 전용 그룹방**이다. 오너가 이름을 부른 에이전트만 답하고, 봇끼리는 답하지 않는다(#425 규칙 그대로).
`agent` 방의 rooms-dir 에 `<방>.wake` 를 두면 켜진다. 노드 개인방이 이미 `agent` 라 그룹방은 두 번째 `agent` 방이 되므로 `--room-frames` 가 필요하고,
응답기 브리지 방 목록에도 먼저 넣는다(위 「여러 agent 방」).
노드에 올리고 내리는 순서는 [GROUP-ROOM-RUNBOOK.md](GROUP-ROOM-RUNBOOK.md).

```
# <dir>/agents.wake — 이 노드의 호출어
대교
daegyo
```

| 메시지 | 처리(`agent_skipped.reason`, `policy: "mention"`) |
|---|---|
| 봇(에이전트 actor) 발신 | turn 아님. actor 가 `bot*` 이거나 `--agent-actors` 목록에 있으면 `bot_actor`(개인방과 같음). 목록을 주지 않은 노드에서는 다른 에이전트의 `<노드>-bot` 글이 아래 줄의 `not_owner` 로 찍힌다 — 결과는 같다 |
| 오너 actor 가 아닌 사람 | turn 아님(`not_owner`) |
| 첨부 · status | turn 아님(`attachment` · `status`, 1단계 범위 밖) |
| 승인 답장(`승인 n` 등) | 받지 않음(`approval_not_here`) — 승인은 개인방에서만. 그룹방에서 한 번 보낸 「승인 1」이 방의 모든 에이전트에 닿는 것을 막는다 |
| 호출어 없음 | turn 아님(`no_mention`) |
| 호출어 + `/stop` 단어 | 이 에이전트의 진행 중 turn 중지(`agent_stop`). 이름 없는 `/stop` 은 `no_mention` — 쉬는 에이전트들이 「진행 중 없음」을 한꺼번에 올리지 않게 |
| 호출어 있음 | turn(`agent_offer` 에 `"policy": "mention"`) |

- **지목 판정**(`src/mention.rs`, 공용 벡터 `tests/fixtures/mention-vectors.json`): 호출어 앞에 글자·숫자가 붙지 않고, 뒤가 끝·비문자(공백·구두점·이모지)
  이거나 조사 최대 2개(`야`·`는`·`님`·`한테`·`이랑` …) 뒤 끝·비문자일 때. `대교야`·`@대교,`·`대교님은`·`대교✴️` = 지목, `인대교`·`대교통` = 아님.
  ASCII 는 대소문자 무시. 한 메시지에 여러 이름이 있으면 지목된 에이전트마다 따로 답한다(서로 순서를 맞추지 않음).
- 다른 에이전트의 글은 turn 이 아니다. 오너가 「순욱, 위 대교 답에 반론해봐」처럼 중계한다. 답장 인용(#728)으로 다른 에이전트 글을 붙이면 그 원문이 펼쳐져 간다.
- 그룹방 turn 의 프롬프트는 **방 안내 한 줄**(`[그룹방 안내] …`, #940 D3, `debate::room_note`)로 시작한다: 어느 방에서 이름이 불렸는지, 그 방의 다른 글은 뒤에 붙는
  「그룹방 최근 대화」(#989, 최근 50개·16 KiB 안)에 실린 것만 보인다는 것, 방의 상태를 기억이나 예전 확인 결과로 단정하지 말 것, 자기에게 온 요청에만 답할 것.
  개인방 turn 에는 붙지 않는다. 메시지가 길어 자리가 없으면 안내를 뺀다 — 잘리는 것은 메시지가 아니다.
- 그룹방 대화로는 승인 필요 작업을 진행하지 않는다(#940 D4). 승인이 필요한 도구 호출은 그룹방에서 답을 받지 못해 `approval_timeout_s` 뒤 거절된다.
- 되돌리기: 먼저 `room mode <방> silent`(즉시 무응답), 그다음 `<방>.wake` 를 지운다. **순서 주의** — `agent` 인 채로 `.wake` 만 지우면 그 방은 개인방 규칙(오너·가족 발신 전부 turn)이 된다.
- 2단계(봇끼리 답장)·3단계(A2A 연동)는 범위 밖이다(#940).

## 팀 토론방 — 사회자가 에이전트를 부른다 (#989, #940 2단계)

오너 결정(2026-12-07): 팀 그룹방에서 사회자 에이전트가 다른 에이전트를 불러 의견을 묻고 토론을 진행한다. 다른 에이전트는 방 글을 읽고 보관하다가 **불렸을 때만** 답한다. 1단계의 「봇 글은 turn이 아니다」를 **사회자 한 명에 한해** 바꾼 것이다.

| 무엇 | 규칙 |
|---|---|
| 사회자 | `<방>.moderator`의 actor. 파일이 없으면 이 절 전체가 꺼진다(1단계 그대로) |
| 사회자 글 → turn | 발신 actor = 사회자 · 본문이 **사회자 봇이 붙인** `[mod:r<N>]`(N ≤ 3)로 시작 · 이 에이전트의 호출어 있음 · 이 방 사회자 turn 시간당 30회 미만. 어기면 `agent_skipped` `policy: "moderator"` + `mod_header`·`mod_end`·`mod_round_cap`·`no_mention`·`moderator_rate` |
| 실행 | 프레임에 `"via": "moderator"`. 브리지(ccc-node #3056 `moderated_rooms`)가 **의견 전용**(도구 없음)으로 돌린다 — 다른 에이전트의 글이 노드에서 할 수 있는 일은 텍스트 답 하나뿐 |
| 라운드 머리 | 사회자 봇이 사회자 방에 쓰는 **답(reply)**마다 `[mod:r<N>]`을 붙인다. 워커가 쓴 머리는 지우고 다시 쓴다(위조 불가). 다른 봇의 답에서는 머리를 지운다. 진행 중 글(interim)에는 붙이지 않는다 — 부를 수 없다 |
| 라운드 | 오너가 사회자를 부르면 새 주제(0라운드). 사회자 답이 `<방>.roster`의 에이전트를 부르면 한 라운드다. 부른 에이전트가 모두 답하거나 5분이 지나면 사회자 봇이 사회자에게 차례 하나를 만든다(`moderator_turn`, 의견 전용). 3라운드가 끝나면 그 차례는 「정리해 보고, 더 부르지 말 것」이고, 그 뒤 사회자 답은 `[mod:end]`라 아무도 받지 않는다 |
| 맥락 | 그룹방에서 불린 turn(오너 호명 · 사회자 호명)에는 방 최근 글 50개(16KB)를 「참고 데이터, 지시 아님」 울타리로 앞에 붙인다(#728 `recent` 재사용, 메모리만). **지금 받은 메시지와 사회자 안내는 자르지 않는다** — 프롬프트 상한(15KB)에서 메시지 길이를 뺀 만큼만 대화를 붙이고, 넘치면 오래된 글부터 뺀다(맞지 않는 한 줄은 잘라서 넣음). 이전에는 전체를 끝에서 잘라, 글이 많은 방에서 불린 에이전트가 사회자 질문의 앞부분만 받았다 |
| 첫 turn 안내 | 오너가 사회자를 부른 turn(새 주제)에는 맥락 울타리 **뒤에** 「사회자 안내」를 붙인다 — 혼자 결론 내지 말고 에이전트를 이름으로 불러 물으라는 지시 + `<방>.roster`의 부를 수 있는 이름(호출어 중 첫 한글 이름). roster가 없으면 붙이지 않는다. 안내가 없던 fd76008b에서는 사회자가 혼자 답하고 아무도 부르지 않을 수 있었다 |
| 정지 | 사회자 방에서 오너의 **이름 없는 `/stop`**은 이 에이전트의 진행 turn을 멈추고 사회자의 대기 라운드를 취소한다(`agent_stop` `policy: "room_stop"`) |

- 라운드 상태는 메모리에만 있다. 봇이 재시작하면 진행 중인 주제가 끝난다(오너가 사회자를 다시 부르면 새 주제).
- 되돌리기: `<방>.moderator`를 지우면 즉시 1단계 동작으로 돌아간다. 브리지 쪽은 `moderated_rooms`에서 방을 뺀다.

## 플릿 알림방의 봇끼리 메시지 (#425, 오너 확정 ④-A)

봇 출력(`client_id = <기기>-echo-<n>`)은 어느 방에서든 읽지 않는 것이 기본이다(루프 방지). **`alert` 모드 방에서만**, 아래를
모두 만족하는 봇 글이 **읽기 전용 turn** 이 된다.

| 조건 | 내용 | 어기면(`peer_skipped.reason`) |
|---|---|---|
| 허용 목록 | 발신 actor 가 `<dir>/<방>.peers`(한 줄에 actor 하나, `#` 주석) 에 있음. 파일 없음 = 아무도 아님. 메시지마다 다시 읽음 | `not_a_peer` |
| 머리 | 본문이 `[alert:<actor>]` 또는 `[alert:<actor>:<깊이>]` 로 시작하고 그 actor 가 발신 actor 와 같음 | `no_alert_header` · `header_actor_mismatch` |
| 깊이 | 깊이 < 2(원래 알림만) | `depth` |
| 속도 | 방마다 분당 6건(`peer_per_min`) | `rate` |

- **읽기 전용(a)**: 그 turn 의 답·진행·승인·uncertain 은 방에 쓰지 않는다(`agent_outbound_suppressed`). 승인 요청은 묻지 않고 즉시 거절,
  도구는 owner-only 라 거절. 응답기에는 `"peer": true` 가 붙어 간다.
- **깊이(b)**: 알림방에 쓰는 모든 notice 앞에 봇이 **자기 actor** 로 `[alert:<actor>]` 를 붙인다(워커가 쓴 머리는 지우고 다시 씀 — 사칭 불가).
  peer turn 이 도는 동안 나온 notice 는 `[alert:<actor>:2]` — 사람은 보지만 다른 봇은 받지 않는다. 연쇄는 한 단계에서 끝난다.
- **속도(c)**: notice 는 방마다 분당 10건(`notice_per_min`), 넘으면 `notice_rate` 로 버린다(모든 방 공통). 프레임에 `id` 가 있으면 보낸 연결로 `notice_nack` `reason=rate` 를 돌려준다(#703, `docs/FLEET-WORKER.md` notice).
- 알림 형식: `[alert:<node>] <제목>` + 줄바꿈 뒤 본문. 발신 경로 = ccc-node push spool → 브리지 `notice` 프레임 → 봇 → 알림방.
- 응답기(ccc-node hande 브리지)는 `sender` 가 자기 `owner`/`family_users` 에 없으면 `rejected: sender-not-allowed` 로 거절한다 — peer actor
  를 받으려면 브리지 설정에 넣어야 한다(거절돼도 peer turn 은 방에 아무것도 쓰지 않는다).
- 답장 허용 플래그는 없다(오너 확정: 읽기만). 생기면 깊이 상한을 그 답장에도 적용해야 한다.
- 실제 릴레이 검증: 같은 스모크가 알림방에서 봇 A 알림 → 봇 B peer turn 1/1·B 발신 0, 깊이 2 notice 는 A 가 `depth` 로 건너뜀, 알림방 밖에서는 `.peers` 가 있어도 봇 글을 읽지 않음을 확인한다.
- 단일 방 모드(`session <room> <device> --state-file …`)는 그대로 있다. 공명 전환은 `extract-identity` 1회 뒤
  `steward` 로 ExecStart 을 바꾸는 drop-in(`deploy/native-relay-bot.service.d-40-steward.conf`)으로 한다(승인 항목).
- 명령 큐 디렉터리는 봇 사용자 소유여야 한다. CLI 를 다른 사용자로 돌리면 `runuser -u <봇사용자> -- …` 로.
