# 한데 기록 운영 꾸러미 (#1094 작업 분해 3·4·6번)

기록 봇(`native-mls-bot` steward 의 `archive` 모드, [ARCHIVE.md](../../archive/native-mls/bot/ARCHIVE.md))이 남긴 기록을
오너 결정(2026-12-16)대로 옮기고 지킨다: **사진은 파일보관함에 영구**, **대화는 봉인한 채 Drive 에 2년**.

| 유닛 | 설치 호스트 | 주기 | 하는 일 |
|---|---|---|---|
| `hande-archive-bot` | 기록 호스트(파일보관함 호스트) | 상주 | 기록 봇(steward, `archive` 모드). 받은 메시지를 ack 전에 `<archive-dir>` 에 남긴다 |
| `hande-archive-jwt-refresh` | 기록 호스트 | 12시간 | 기록 봇 레인의 CF Access JWT(730h)를 서비스 토큰으로 받는다 |
| `hande-archive-place` | 기록 호스트(파일보관함 호스트) | 10분 | `<archive-dir>/files/` → 파일보관함 `한데/<방>/<YYYY-MM>/`. 추가만, 덮어쓰기 없음. 로컬 봉인 대화 730일 정리(선택) |
| `hande-archive-watch` | 기록 호스트 | 5분 | 기록 봇 멈춤(`archive_down`)·지연(`archive_lag`)·회복(`archive_recovered`) 알림 |
| `hande-archive-drive` | rclone·오너 Drive remote 가 있는 노드 | 매일 05:47 KST | `<archive-dir>/chat/` → Drive `일/한데기록/`. 복사·대조가 통과해야만 730일 지난 파일 삭제 |

파일보관함 → Drive 는 이 꾸러미가 아니라 기존 매일 증분 사본(05:17 KST, Wiki 서서 RUNBOOK ND-4334)이 실어 간다.
그래서 사진은 Drive `일/파일보관함/한데/` 에, 봉인 대화는 Drive `일/한데기록/` 에 놓인다.

## 기록 봇 설치 (작업 분해 3번)

각 단계는 별도 승인이다. **배포 전 결정 두 가지**: D6(봉인 개인키를 둘 곳 두 군데 — 잃으면 대화 기록을 영영 못 연다)와
기록 봇의 토큰 방식(아래 3).

1. **키 — 오너 쪽, 기록 호스트 밖에서.** `native-mls-bot archive-keygen <secret-out>` (새 파일 0600, 있으면 거부).
   stdout 의 한 줄(`hande-archive-x25519-v1 <base64>`)만 기록 호스트 `/etc/hande-archive/recipient`(root 0644 — 봇 사용자가 읽는다)에 둔다.
   비밀 파일은 D6 의 두 곳에만 둔다. 값은 Wiki·이슈·채팅에 쓰지 않는다(위치만).
2. **바이너리·사용자·폴더.** main `d9b67b34` 이후를 [AGENT.md 의 빌드 절차](../../archive/native-mls/bot/AGENT.md)대로
   `cargo build --release --locked --bin native-mls-bot` → `/opt/hande-archive-bot/bin/native-mls-bot`(sha256 을 기록).
   노드 봇(`/opt/native-relay-bot`)과 바이너리를 나눠, 한쪽 교체가 다른 쪽을 건드리지 않게 한다.
   ```bash
   useradd --system --home-dir /var/lib/hande-archive-bot --shell /usr/sbin/nologin --user-group hande-archive
   install -d -m 0700 -o hande-archive -g hande-archive /var/lib/hande-archive-bot /var/lib/hande-archive-bot/bot \
       /var/lib/hande-archive-bot/rooms /var/lib/hande-archive
   install -m 0755 deploy/hande-archive/hande-archive-jwt-refresh.sh /opt/hande-archive-bot/bin/
   ```
3. **토큰.** `ARCHIVE_TOKEN_ENV`(root 0600, `CF_ACCESS_CLIENT_ID`/`CF_ACCESS_CLIENT_SECRET`). 두 갈래 — 어느 쪽이든 승인:
   - 기록 봇 전용 서비스 토큰을 새로 발급(권장: 노드 봇과 자격을 나눔, 비밀값 생성이므로 신선한 승인).
   - 기록 호스트 노드 봇의 토큰을 같이 쓴다 — 한 subject(`common_name`)에 기기 둘을 묶어도 되는지 **확인 필요**
     (`archive/native-mls/server/DEVICES-V4.md` `subject`).
   `hande-archive-jwt-refresh.{service,timer}` 설치 → `systemctl start hande-archive-jwt-refresh.service` 한 번 →
   `/var/lib/hande-archive-bot/bot/{jwt,common_name}` 이 생겼는지(값은 보지 않고 크기만) → 타이머 `enable --now`.
4. **신원.** steward 는 신원 파일을 *읽기만* 하므로 노드 봇 설치와 같은 방법으로 한 번 만든다(`install-node-bot.sh` 228~245줄):
   ```bash
   B=/opt/hande-archive-bot/bin/native-mls-bot S=/var/lib/hande-archive-bot/bot
   runuser -u hande-archive -- env NATIVE_MLS_BOT_MAX_SECS=8 $B "$ARCHIVE_RELAY_URL" session archive "$ARCHIVE_DEVICE" \
       --state-file $S/boot.state --access-jwt-file $S/jwt || true      # 등록 전이라 403 이 정상, 상태 파일만 남으면 된다
   runuser -u hande-archive -- $B extract-identity archive "$ARCHIVE_DEVICE" --state-file $S/boot.state --identity-file $S/identity.json
   shred -u $S/boot.state
   runuser -u hande-archive -- $B identity-public-key "$ARCHIVE_DEVICE" --identity-file $S/identity.json   # 등록 후보의 signing_key
   ```
5. **기기 등록 — 릴레이 운영자, 승인.** `archive` actor 의 첫 기기라 E1: 후보 JSON
   `{actor: "archive", device_id: "$ARCHIVE_DEVICE", signing_key: <4의 값>, subject: <common_name>}` 으로
   `native-devices -enroll-first -input <후보>`(`archive/native-mls/server/DEVICES-V4.md` E1). 활성 기기 수가 하나 는다(#1054).
6. **봇 시작.** `hande-archive-bot.service` 설치 → `systemd-analyze verify` → `enable --now`. journal `steward_ready`,
   `/var/lib/hande-archive-bot/rooms/health.json` 의 `relay.state=up` 을 본다. 이 유닛은 `--archive-dir`·
   `--archive-recipient-file` 을 주므로 기록 설정이 빠지면 시작하지 않는다.
7. **방 초대 — 한 방부터, 방마다 승인.** 기록 steward 에서 `room join <방> --rooms-dir /var/lib/hande-archive-bot/rooms`
   (키 패키지 게시, 모드는 처음부터 `archive`) → 그 방 구성원이 기록 기기를 초대(노드 봇 steward 의 `room invite <방> <기기>`
   또는 앱). 첫 방은 에이전트 방 하나로 시험해 `chat/<방>/<날짜>.jsonl` 한 줄과 `archive-open`(오너 쪽)으로 열리는지 본다.
   **가족방 4개(`family`·`family-card`·`community-news`·`insta-news`)는 정인 동의 뒤.** 들어오기 전 메시지는 받지 못한다(D5).

되돌리기: `systemctl disable --now hande-archive-bot hande-archive-jwt-refresh.timer` → 각 방에서 구성원이 기록 기기를 `room remove` →
릴레이 운영자가 기기 `-revoke`. 이미 남긴 기록(`/var/lib/hande-archive`)은 지우지 않는다.

## 배치·Drive·감시 설치 (작업 분해 4·6번)

기록 봇이 돈 뒤에 설치한다. 각 단계는 별도 승인이다.

1. 체크아웃: 두 호스트의 `/opt/family-messenger` 를 이 꾸러미가 든 main 으로 맞춘다(`git merge --ff-only`).
   Drive 노드에 체크아웃이 없으면 `scripts/hande_archive_drive.py` 와 `scripts/push_spool.py` 만 같은 경로에 둔다.
2. `/etc/hande-archive/archive.env` 를 `archive.env.example` 에서 만든다(root 0600). **줄 끝 주석을 쓰지 않는다**
   (systemd 환경 파일은 그 글자까지 값으로 읽는다). `FILEBOX_DIR`·`FILEBOX_OWNER` 는 실제 파일보관함 폴더와
   인접 폴더의 소유자로 맞춘다.
3. 기록 호스트: `hande-archive-place.{service,timer}`, `hande-archive-watch.{service,timer}` 를 `/etc/systemd/system/` 에 두고
   `systemd-analyze verify` → `daemon-reload` → 먼저 `systemctl start hande-archive-place.service` 를 한 번 돌려 요약을 본 뒤
   `enable --now` 두 타이머.
   - 처음에는 `python3 /opt/family-messenger/scripts/hande_archive_place.py … --dry-run` 으로 건수만 본다.
4. Drive 노드: `hande-archive-drive.{service,timer}`. 첫 실행은 손으로(`systemctl start`) 하고 `history.tsv` 와
   Drive 폴더를 확인한 뒤 타이머를 켠다. `DRIVE_SSH` 의 ssh 별칭이 기록 호스트로 이어져야 한다(파일보관함 사본과 같은 방식).

## 안전장치

- **배치**: 같은 이름이 이미 있으면 크기가 같을 때만 「이미 배치됨」, 다르면 충돌로 세고 exit 1 — 덮어쓰지 않는다.
  복사는 `.이름.part` → fsync → 소유자·모드 → `link`(이름이 그새 생겼으면 실패) → part 삭제 → 폴더 fsync.
  심링크는 어느 쪽도 따라가지 않고, 봇이 쓰는 이름 모양(`<방 id>/<YYYY-MM>/<점으로 시작하지 않는 이름>`)만 받는다.
- **로컬 대화 정리**: 파일 이름의 KST 날짜 기준, `--chat-keep-days` 는 0(끔) 또는 730 이상만.
- **Drive 정리**: `copy` 와 `check --one-way --size-only` 가 둘 다 0 이어야만 `delete --min-age <N>d` · `rmdirs --leave-root`.
  `--dest` 가 remote 최상위(`gdrive-own:`·`gdrive-own:/`)면 거부, `--keep-days` 30 미만 거부. 알림 글에는 remote 이름·경로를 넣지 않는다.
- **오늘 파일 제외**(#1126): `copy`·`check` 는 실행 시작 시각의 KST 날짜 파일(`<오늘>.jsonl`)을 뺀다. 보관 봇이 그 파일에
  계속 덧붙여서, 올리는 도중에 커지면 실행이 실패하기 때문이다. 그 날 파일은 다음 날 아침 실행에서 다 찬 채로 올라간다.
  예전처럼 오늘 파일까지 올리려면 `--include-today`.
- **감시**: 본문·첨부 내용은 읽지 않는다. 릴레이 DB 는 `mode=ro` 로만 열고, 방 id·나이·횟수만 알림에 쓴다.
  `journal` 의 `archive_failed` 는 개수만 센다.

## 감시 판정 (`hande_archive_watch.py`)

| 판정 | 조건 |
|---|---|
| `archive_down` | 서비스가 active 아님 · 지난 실행보다 `NRestarts` 증가 · `archive_failed` 로그 · `health.json` 없음/`--stale-minutes`(10) 넘게 안 바뀜 · `archive` 방 `halted` |
| `archive_lag` | 기록 안 된 가장 오래된 메시지(그 기기의 커서 뒤, 없으면 가입 뒤)가 `--lag-minutes`(120)보다 오래됨 · 릴레이 unreachable 이 그만큼 계속됨 |
| `archive_recovered` | 나쁜 상태 뒤 정상 3회 연속 |

3회 연속이면 확정(`--threshold`), 나쁜 상태는 6시간마다 다시 알림(`--realert-hours`). 설치 직후 첫 정상은 조용하다.
기록 봇이 오래 멈추면 그 방의 메시지는 릴레이에 계속 쌓이고(정리 상한 없음), 첨부는 60일이면 지워진다 — 이 알림을 오래 두지 않는다.

## 되돌리기

- 타이머만 끄면 된다: `systemctl disable --now hande-archive-{place,watch}.timer` / `hande-archive-drive.timer`.
- 배치·Drive 복사는 추가만 했으므로 지울 것이 없다. Drive 에서 지운 파일은 Drive 휴지통에 30일 남는다.
- 감시 상태 파일: `/var/lib/hande-archive-watch/state.json`(지우면 다음 실행이 처음처럼 조용히 시작).

## 검사

`python3 -m unittest tests.test_hande_archive_ops -v` — 배치(복사·모드·멱등·충돌 보존·이름 거르기·심링크 폴더 거부·dry-run·
날짜 기준 정리와 730일 하한), Drive(순서·복사/대조 실패 시 삭제 없음·삭제 실패 보고·remote 최상위와 짧은 보존 거부·알림 글),
감시(멈춤·지연 판정, 릴레이 DB 지연 계산, 연속 재시작 → 알림 1건 → 회복, 설치 직후 조용함), 이 꾸러미의 유닛·스크립트 짝.
