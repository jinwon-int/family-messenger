# 한데 기록 운영 꾸러미 (#1094 작업 분해 4·6번)

기록 봇(`native-mls-bot` steward 의 `archive` 모드, [ARCHIVE.md](../../archive/native-mls/bot/ARCHIVE.md))이 남긴 기록을
오너 결정(2026-12-16)대로 옮기고 지킨다: **사진은 파일보관함에 영구**, **대화는 봉인한 채 Drive 에 2년**.

| 유닛 | 설치 호스트 | 주기 | 하는 일 |
|---|---|---|---|
| `hande-archive-place` | 기록 호스트(파일보관함 호스트) | 10분 | `<archive-dir>/files/` → 파일보관함 `한데/<방>/<YYYY-MM>/`. 추가만, 덮어쓰기 없음. 로컬 봉인 대화 730일 정리(선택) |
| `hande-archive-watch` | 기록 호스트 | 5분 | 기록 봇 멈춤(`archive_down`)·지연(`archive_lag`)·회복(`archive_recovered`) 알림 |
| `hande-archive-drive` | rclone·오너 Drive remote 가 있는 노드 | 매일 05:47 KST | `<archive-dir>/chat/` → Drive `일/한데기록/`. 복사·대조가 통과해야만 730일 지난 파일 삭제 |

파일보관함 → Drive 는 이 꾸러미가 아니라 기존 매일 증분 사본(05:17 KST, Wiki 서서 RUNBOOK ND-4334)이 실어 간다.
그래서 사진은 Drive `일/파일보관함/한데/` 에, 봉인 대화는 Drive `일/한데기록/` 에 놓인다.

## 순서와 승인

이 꾸러미는 **기록 봇이 돌고 난 뒤**에 설치한다(작업 분해 3번: 키 생성 → 기록 봇 기기 등록·서비스). 각 단계는 별도 승인이다.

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
