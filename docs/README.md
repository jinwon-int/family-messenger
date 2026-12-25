# 문서 색인

> **「한데」 운영 트리 위치**: `archive/native-mls/`와 `archive/experiments/openmls-browser/`는 결정 E(2026-09-21)로 main에 복원된 뒤 「한데」 운영 코드(릴레이 · 봇 · 웹 · iOS · Android)가 됐다. 경로 이름만 `archive/`이고 보관 코드가 아니다 — main 필수 체크 `native-mls`와 `native-mls-ios` · `native-mls-android`가 빌드 · 시험하고 CodeQL도 스캔한다. 머리말은 [archive/native-mls/README.md](../archive/native-mls/README.md), 트리를 `archive/` 밖으로 옮기는 일은 [#1047](https://github.com/jinwon-int/family-messenger/issues/1047) B-7 다음 단계다. 퇴역 Synapse 스택은 태그 [`archive-frozen-20260917`](https://github.com/jinwon-int/family-messenger/tree/archive-frozen-20260917/archive/synapse-stack)에만 있다.

`docs/`의 모든 파일을 한 줄씩 적는다. 상태는 **현행**(지금 따르는 문서), **이력**(결정 과정·수용 기준으로
보존, 일부 내용은 대체됨), **보관**(네이티브 MLS 트랙의 단계별 합성 증거·기록)이다.
로드맵 이슈 [#92](https://github.com/jinwon-int/family-messenger/issues/92)는 2026-11-24 「대체됨」으로 닫혔다. 지금 추적하는 곳은
그 마지막 코멘트에 있다(iOS #271 · Android #338 · 공용 Rust 코어 #366 · 남은 측정 #520).
문서끼리 어긋나면 날짜가 늦은 결정 문서를 따른다.

## 먼저 볼 것

- [DECISION-2026-10-19-AGENT-CHAT-TO-HANDE.md](DECISION-2026-10-19-AGENT-CHAT-TO-HANDE.md) — 에이전트 채팅(오너↔플릿 노드)을 Matrix에서 「한데」로 옮기는 단계형 컷오버: 설계 한도 5개(H1~H5)·잃는 기능·0~4단계 게이트·오너 확정 항목. 가족 Matrix는 범위 밖, 폴백 = 서서 Telegram, 전제조건 추적 #420. 컷오버는 끝났고(#420 완료) 가족도 한데로 옮겼다(#787) — **이력**(2026-10-19 오너 확정, 실행 완료)
- [DECISION-2026-09-21-MATRIX-PLUS-NATIVE-E2EE.md](DECISION-2026-09-21-MATRIX-PLUS-NATIVE-E2EE.md) — 결정 E: Matrix는 운영 전달층으로 유지, 독자 E2EE는 병행 개발. 이 결정으로 `archive/` 트리가 main에 복원됐다. 「Matrix 유지」는 한데 전환(2026-10-19 결정 · #787)으로 대체됨 — **이력**
- [DECISION-2026-09-13-MATRIX-CRYPTO-STACK.md](DECISION-2026-09-13-MATRIX-CRYPTO-STACK.md) — 결정 D: 운영 전달·암호화는 Matrix 스택(단일 바이너리 홈서버 + `matrix-sdk-crypto`), 화면·AI 층은 직접. 대안 비교·대가·홈서버 평가 결과(Tuwunel 1.9.1 확정)·코드 처분표. 개발 동결 문장은 결정 E가, 운영 전달층 문장은 한데 전환(2026-10-19 결정 · #787)이 대체 — **이력**
- [이슈 #92](https://github.com/jinwon-int/family-messenger/issues/92) — 결정 D 로드맵 진행 추적과 결정에 이른 대화 기록. 2026-11-24 「대체됨」으로 닫힘 — **이력**
- [ROADMAP.md](ROADMAP.md) — Matrix 제품 순서 0~4단계와 KPI, 5단계 독자 E2EE 병행. 결정 D · #92 기준이라 한데 전환 뒤로는 갱신되지 않음 — **이력**
- [VISION.md](VISION.md) — 제품 비전, 원칙 6개, 첫 버전 수용 기준(결정 D·E로 변경 없음) — **현행**
- [THREAT-MODEL.md](THREAT-MODEL.md) — 「한데」가 지키는 것 · 믿는 상대 · 막는 장치 · 지키지 못하는 한계와, 무엇을 막고 무엇을 오너에게 물을지의 기준. 보안 제보 창구는 [SECURITY.md](../SECURITY.md) — **현행**

## 운영·의존성

- [OPERATIONS.md](OPERATIONS.md) — Tuwunel 운영면 기준 설치 신원·계정 발급(`scripts/admin.py create`)·저장공간 경보·백업/복원 참조·첫 운영 전 완료 기준. Synapse 시대 절차는 `archive/synapse-stack/` 보관. 가족 · 에이전트 모두 Matrix를 쓰지 않으며 홈서버 퇴역 일정은 미정(#787) — **현행**(남은 홈서버 한정)
- [DEPENDENCIES-AND-RESOURCES.md](DEPENDENCIES-AND-RESOURCES.md) — 구성요소별 직접·간접 의존성, 고정 홈서버 핀·툴체인, 서버 프로세스 수, 자원 실측 기록(`scripts/resource_report.py`로 재생성) — **현행**
- [history/native-mls/](history/native-mls/) — 삭제된 독자 E2EE 실험(device-keystore 커스터디 프로브·native 전달 워커·합성 채팅 UI)의 설계 문서. #177 M2b-3c에서 코드 삭제 후 옮김 — **이력**
- [BENCHMARK.md](BENCHMARK.md) — 2026-09-08 오픈소스 비교와 Matrix 채택 근거. 보관된 Synapse 구성(`archive/synapse-stack/`)을 설명하는 역사적 기록 — **이력**
- [TUWUNEL-DEPLOY.md](TUWUNEL-DEPLOY.md) — 단일 바이너리 홈서버 Tuwunel 배포 런북: 고정 핀 바이너리 확보·설정·터널 ingress·첫 관리자와 검증 체크리스트·백업/복원 요약. 실제 배포는 별도 승인 후. Matrix 미사용(#787) — **현행**(남은 홈서버 한정)
- [TUWUNEL-OPERATIONS.md](TUWUNEL-OPERATIONS.md) — Tuwunel 운영 기준: 보안 기본값, `scripts/admin.py` 계정 관리, `scripts/tuwunel_backup.py` 백업과 `scripts/tuwunel_restore_drill.py` 복원 드릴. Matrix 미사용(#787) — **현행**(남은 홈서버 한정)
- [NATIVE-RELAY-OPERATIONS.md](NATIVE-RELAY-OPERATIONS.md) — 한데 릴레이(native-relay) 오프호스트 스냅샷(`scripts/native_relay_snapshot.py`, 5분 타이머, APNs 키 제외, 첨부 파일은 수신 호스트 `blobs/` 미러로)·복원/드릴(`scripts/native_relay_restore.py`, `--bump-seq` c1 근거)·펜스(`native_relay_fence.py`, DNS TXT 단일 작성자)·반자동 전환(`native_relay_cutover.py`)·전환 뒤 방 재생성 — #440 0·1단계 — **현행**
- [archive/sygnal/](../archive/sygnal/) — 퇴역한 웹 푸시 게이트웨이 Sygnal의 배포 패키지·런북(`docs/SYGNAL-DEPLOY.md`)·패키지 검사. 2026-11-13 운영 중지, 2026-11-20 관찰 PASS 뒤 옮김([#787](https://github.com/jinwon-int/family-messenger/issues/787)) — **이력**

## 에이전트 연결부

Python Matrix 연결부(`scripts/fleet_core.py`·`fleet_matrix*.py`·`fleet_remote.py`·`fleet_worker.py`)와
그 문서(FLEET-CORE·FLEET-MATRIX·FLEET-REMOTE·MATRIX-DEVICE-REPIN)는 사용처가 없어 제거했다(#404, git 이력 참조).

- [FLEET-WORKER.md](FLEET-WORKER.md) — 봇 ↔ 응답기 상주 JSON 포트 명세. ccc-node 「한데」 브리지와 Rust `native-responder`가 말한다 — **현행**
- [FLEET-BRIDGE.md](FLEET-BRIDGE.md) — 전체 플릿의 Matrix 참여 설계(노드별 신원·운영자 권한·승인/취소·불확실 작업). 구현은 제거됨 — **이력**

## 네이티브 트랙 설계 — 설계 당시 기록. 지금은 이 트랙이 「한데」로 운영 중이고 수용 기준은 유효

- [OWN-SYSTEM.md](OWN-SYSTEM.md) — 2026-09-08 "직접 만드는 가족 메신저" 방향과 구현 계약. 운영 전달·암호화 문장은 결정 D로 대체됨 — **이력**
- [NATIVE-E2EE.md](NATIVE-E2EE.md) — OpenMLS 기반 네이티브 E2EE 타당성·통합. 운영 투입은 「한데」로 이뤄졌다(2026-10-19 결정 · #420). 위협 모델·수용 기준은 한데의 인수검사 기준 — **현행**(수용 기준) / 운영 투입 경로 서술은 **이력**
- [DEVICE-KEY-CUSTODY.md](DEVICE-KEY-CUSTODY.md) — 기기 키 보관·복구 후보 설계(passkey 보호 아카이브 검토). 네이티브 트랙 전제이며 사람 사용 활성화 아님 — **이력**
- [DEVICE-LIFECYCLE.md](DEVICE-LIFECYCLE.md) — 분실·교체 기기 자격·successor 절차 설계. 참조하는 서버 코드는 `archive/native-mls/`에 있음 — **이력**

## evidence/ — 측정·평가 원본

- [evidence/homeserver-eval-20260913.md](evidence/homeserver-eval-20260913.md) — 결정 D 0단계 홈서버 격리 평가 전문(Tuwunel 1.9.1 vs continuwuity 26.8.1, 항목 a~h) — **이력**
- [evidence/e2ee-feasibility-20260909.json](evidence/e2ee-feasibility-20260909.json) — `family.e2ee.feasibility.v1`: OpenMLS 버전·설계 전용 타당성 기록(암호 의존성 미설치 상태) — **이력**
- `evidence/server/` — PR #90에서 `server/*-evidence.json`을 옮긴 네이티브 MLS 단계별 합성 증거. 어떤 단계도 사람 사용을 활성화하지 않음 — 모두 **보관**
  - [evidence/server/preparation-evidence.json](evidence/server/preparation-evidence.json) — 네이티브 E2EE 준비 단계 증거
  - [evidence/server/encrypted-ui-evidence.json](evidence/server/encrypted-ui-evidence.json) — 암호화 채팅 UI 합성 검증
  - [evidence/server/history-ui-evidence.json](evidence/server/history-ui-evidence.json) — 이력 UI 합성 검증
  - [evidence/server/history-v5-evidence.json](evidence/server/history-v5-evidence.json) — 이력 v5 저장 형식 검증
  - [evidence/server/vault-ui-evidence.json](evidence/server/vault-ui-evidence.json) — 키 보관(vault) UI 합성 검증
  - [evidence/server/aggregate-ui-evidence.json](evidence/server/aggregate-ui-evidence.json) — 통합 UI 합성 검증
  - [evidence/server/aggregate-history-ui-evidence.json](evidence/server/aggregate-history-ui-evidence.json) — 통합 이력 UI 합성 검증
  - [evidence/server/successor-evidence.json](evidence/server/successor-evidence.json) — successor(기기 교체) 기본 단계 증거
  - [evidence/server/successor-reservation-evidence.json](evidence/server/successor-reservation-evidence.json) — successor 예약 단계 증거
  - [evidence/server/successor-context-evidence.json](evidence/server/successor-context-evidence.json) — successor 서명 컨텍스트 preflight 증거
  - [evidence/server/successor-custody-evidence.json](evidence/server/successor-custody-evidence.json) — successor custody 단계 증거

새 문서를 추가하거나 상태가 바뀌면 이 색인의 해당 줄을 같은 PR에서 고친다.
