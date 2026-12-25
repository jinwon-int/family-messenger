# 기록 모드 `archive` — 한데 대화·사진 장기 보관 (#1094)

릴레이는 장기 보관소가 아니다. 첨부는 30일이 지나고 모두 읽으면, 늦어도 60일이면 지워지고, 메시지는 30일이 지나고
모든 기기가 읽으면 지워진다(`server/blobs.go`, `server/retention.go` prune). 릴레이와 그 스냅샷에는 **암호문만** 있고,
MLS 전방 보안 때문에 기기가 키를 지운 뒤의 옛 암호문은 읽을 수 없다(`docs/NATIVE-E2EE.md`). 그래서 읽을 수 있는
기록은 **방 구성원**만 만들 수 있다 — 이 모드는 그 구성원 하나(기록 전용 봇)가 받은 메시지를 디스크에 남기게 한다.

오너 결정(2026-12-16, #1094): 기록 전용 봇 · 대화는 오너 공개키로 봉인해 Drive에 2년 · 사진은 파일보관함 영구 ·
가족방은 정인 동의 뒤 초대. 이 문서는 봇 쪽(작업 분해 1·2번)만 다룬다. Drive 동기화·730일 정리, 파일보관함 배치,
기기 등록, 방 초대는 운영 작업이고 각각 승인 대상이다. 배치·Drive·감시 스크립트와 유닛은
[deploy/hande-archive](../../../deploy/hande-archive/README.md)(작업 분해 3·4·6번 — 기록 봇 유닛과 설치 절차 포함).

## 동작

- `archive` 방은 **답하지 않는다**(turn·타이핑·진행 줄 없음). 받은 메시지는 **봇 답까지 전부** 기록한다 —
  다른 봇의 echo(`<device>-echo-<n>`)를 건너뛰는 규칙보다 앞에서 가로챈다.
- **순서: 기록 → 방 상태 저장(flush) → 커서 ack.** `room::poll` 은 복호화한 즉시 커서를 움직이고, `run_rounds` 가
  라운드 끝에 flush·ack 한다. 기록은 `echo()` 안에서 fsync 까지 끝낸다.
- **기록 실패 = 세션 종료.** 디스크 오류, 봉인 실패, 첨부 GET 실패(5xx·네트워크·**401 포함**)는 `BotError::Detail` 로
  올라가 일시 오류도 인증 대기도 아닌 치명 오류가 된다. 그 방은 flush 되지 않은 채 세션이 끝나고, 재시작하면 마지막
  저장 커서에서 같은 메시지를 다시 복호화해 다시 기록한다. 같은 메시지가 **두 번** 남을 수는 있어도 **빠지지는 않는다**
  (`archive-open` 이 `(방, seq)` 하나로 줄인다). 401을 그대로 올리면 라운드 루프가 인증 대기로 보고 flush 해 버리므로
  반드시 바꿔 올린다.
- 첨부가 릴레이에 **없으면**(404·410) 메시지는 `file.status = "missing"` 으로 남기고 넘어간다(영원히 재시작하지 않게).
  복호화가 안 되는 blob 은 `undecryptable`. 둘 다 파일은 없다.
- 상태 줄(`status-<uuid>`)은 일시적이라 남기지 않는다.
- 기록 설정 없이 `archive` 방이 있으면 steward 가 **시작하지 않고**, `room create/mode … archive` 도 거부한다.
- 기록 설정을 주고 띄운 steward 는 `join` 한 방을 처음부터 `archive` 로 둔다(초대 직후 메시지가 `silent` 로 흘러가지 않게).
- 에이전트 도구(`room_create`·`room_mode`)는 `archive` 를 받지 않는다. 기록 방 전환은 운영자 CLI 로만 한다.

## 켜는 법

1. **키 만들기 — 오너 쪽, 기록 호스트 밖에서.**
   ```bash
   native-mls-bot archive-keygen /안전한/곳/hande-archive.secret   # 새 파일, 0600. 이미 있으면 거부
   # stdout 한 줄 = 기록 호스트에 둘 recipient: "hande-archive-x25519-v1 <base64>"
   ```
   비밀 파일을 잃으면 대화 기록을 **영영 열 수 없다**. 보관 위치 두 곳은 오너가 정한다(#1094 D6). 기록 호스트에는
   recipient 줄만 둔다.
2. **steward 에 붙이기.**
   ```bash
   native-mls-bot <relay> steward archive-<host> --identity-file … --rooms-dir … \
     --archive-dir /var/lib/hande-archive --archive-recipient-file /etc/hande-archive/recipient
   # 또는 env NATIVE_MLS_BOT_ARCHIVE_DIR / NATIVE_MLS_BOT_ARCHIVE_RECIPIENT_FILE
   ```
   `--archive-dir` 는 절대 경로이고, 이미 있는 디렉터리여야 하며 심링크면 안 된다. 둘 중 하나만 주면 시작하지 않는다.
   recipient 가 HPKE 로 봉인할 수 없는 키면 시작할 때 실패한다.
3. **방에 넣기** — 방 구성원이 기록 봇 기기를 초대한다(`room join <room>` → 초대 → Welcome). 이미 있는 방을 바꿀 때는
   `room mode <room> archive`.

## 파일 배치 (`--archive-dir`)

| 경로 | 내용 |
|---|---|
| `chat/<room>/<YYYY-MM-DD>.jsonl` | 그날(KST, 릴레이 `created_at` 기준) 메시지. 한 줄 = 봉인된 기록 하나. 0600 |
| `files/<room>/<YYYY-MM>/<YYYYMMDD-HHMMSS>_<actor>_<seq>_<이름>` | 복호화한 첨부 원본. `.part` 에 쓰고 fsync 뒤 rename. 0600 |

- 디렉터리는 0700. 새 파일을 만들면 디렉터리도 fsync 한다.
- 파일 이름의 원래 이름은 글자(모든 문자)·숫자·`.`·`-`·`_` 만 남기고 앞의 `.` 와 양방향 제어 문자를 지우며 120바이트로
  자른다(확장자 유지). 없으면 `file.<mime 확장자>`. 이름이 `(방, seq)` 로 정해지므로 재기록 때 같은 파일을 그대로 쓴다.
- 줄이 중간에 잘린 채 남아 있으면(쓰는 중 중단) 다음 쓰기 전에 줄바꿈을 넣어 그 줄만 못 읽는 한 줄로 남긴다.

## 봉인 형식

- **HPKE base mode (RFC 9180)** — DHKEM(X25519, HKDF-SHA256) · HKDF-SHA256 · ChaCha20-Poly1305. MLS 암호 묶음 0x0003 의
  HPKE 와 같고, 봇이 이미 쓰는 `openmls_rust_crypto 0.7.0` 구현을 그대로 쓴다(새 크레이트 없음).
- `info = "hande-archive-v1"`, `aad = "hande-archive-v1|<room>|<seq>"`. 줄을 다른 방·seq 로 옮기면 열리지 않는다.
- 줄: `{"v":1,"room":"family","seq":8244,"enc":"<base64>","ct":"<base64>"}` — 방과 seq 만 평문.
- 기록(봉인 안): `{"v":1,"room","seq","created_at","device","actor","client_id","type", …}`
  - `type: "text"` → `text`(UTF-8 아니면 대체 문자 + `lossy: true`)
  - `type: "file"` → `file: {status: saved|missing|undecryptable, path?, name, mime, size, sha256?, reason?, blob?}` —
    file-v2 의 **파일 키는 남기지 않는다**.
  - `type: "invalid"` → 설명서가 깨진 `file-v2-` 메시지.
- 설계(#1094) 는 `age` 를 적었지만, 서버에 `age` 가 없고 봇 의존성은 버전 고정이라 같은 성질(오너 공개키로만 봉인,
  개인키는 호스트에 없음)의 HPKE 로 했다.

## 열기 — 오너 쪽

```bash
native-mls-bot archive-open /안전한/곳/hande-archive.secret chat/family/2026-12-*.jsonl > family-2026-12.jsonl
# stderr: "archive-open: N records, D duplicates, U unreadable lines"
```

`(방, seq)` 순서로 하나씩 출력한다. 잘린 줄·다른 키로 봉인된 줄은 `unreadable` 로 센다.

## 보안·운영 주의

- **사진은 평문이다** — 결정 D4(파일보관함 영구 보관)에 따른 것이다. 대화 본문만 봉인한다.
- 기록 호스트가 침해되면 공격자는 기록 봇의 MLS 상태로 **그 뒤** 메시지를 읽을 수 있다(지난 봉인 기록은 못 연다).
  기록 봇은 별도 시스템 사용자로 돌리고 `--rooms-dir`·`--archive-dir` 는 그 사용자만 읽게 둔다.
- **뒤처진 기록 봇은 릴레이 정리를 막는다** — 메시지에는 무조건 삭제 상한이 없어서, 멈춘 기록 봇의 커서가 그 방의
  메시지를 계속 붙든다. 세션이 계속 재시작하면(디스크 가득 참 등) `health.json`·journal `archive_failed` 로 알아챈다.
- journal 에는 `archived {room, seq, kind}` · `archive_failed {room, seq, reason}` 만 남는다(본문 없음).
- 시작 전 기록은 남지 않는다 — 새 구성원은 들어온 뒤 메시지만 받는다(#1094 D5).

## 테스트

`cargo test archive` — 봉인/열기·aad 결속·다른 키 거부, 중복 기록 정리, 잘린 줄, 상태 줄 제외, file-v1/v2 저장, 사라진·
손상된 blob, 첨부 GET 실패 시 아무것도 쓰지 않음, 이름 정리, KST 날짜 경계, 키 파일 0600·덮어쓰기 거부, 그리고 실제
MLS 2인 그룹에서 `poll_room` 이 상대 메시지(봇 답 포함)를 기록하고 아무것도 게시하지 않는지, 기록 설정 없는 기록 방이
ack 하지 않는지, steward 가 기록 설정 없이 `archive` 를 거부하는지.
