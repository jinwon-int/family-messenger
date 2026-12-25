# archive/ — 「한데」 운영 트리 (경로 이름만 `archive/`)

**상태:** 운영 중. `native-mls/`와 `experiments/openmls-browser/`는 「한데」 운영 코드다(릴레이 · 봇 · 웹 · iOS · Android와
MLS 파사드). main 필수 체크 `native-mls`와 `native-mls-ios` · `native-mls-android`가 빌드 · 시험하고 CodeQL도 스캔한다.
운영 트리 머리말은 [native-mls/README.md](native-mls/README.md)다.

이 트리는 2026-09-21 오너 결정([이슈 #92](https://github.com/jinwon-int/family-messenger/issues/92),
[PR #168](https://github.com/jinwon-int/family-messenger/pull/168) 결정 E)에 따라
보존 태그 [`archive-frozen-20260917`](https://github.com/jinwon-int/family-messenger/tree/archive-frozen-20260917/archive)에서
복원한 뒤, 같은 날 재설계 [#177](https://github.com/jinwon-int/family-messenger/issues/177)
**M0 정리**를 거쳐 v2를 새로 만든 것이다. 그때는 Matrix가 운영 전달층이었지만, 에이전트 채팅은
[2026-10-19 결정](../docs/DECISION-2026-10-19-AGENT-CHAT-TO-HANDE.md)대로 한데로 옮겼고(전제조건 추적
[#420](https://github.com/jinwon-int/family-messenger/issues/420) 완료) 가족도 한데만 쓴다(2026-11-13 오너 확인,
[#787](https://github.com/jinwon-int/family-messenger/issues/787)). 트리를 `archive/` 밖으로 옮기는 일은
[#1047](https://github.com/jinwon-int/family-messenger/issues/1047) B-7의 다음 단계다.

## 구성

| 경로 | 내용 | 상태 |
|---|---|---|
| `native-mls/` | 한데 릴레이 `server/`(Go) · 에이전트 봇 `bot/`(Rust) · 한데 웹 `web/hande/` · iOS `ios/`(+ Rust 파사드 `ios-ffi/`) · Android `android/` · 봇과 파사드가 함께 쓰는 Rust 코어 `host-core/` · 윈도우 PC 조작 프로그램 `pc/`(만드는 중) · 스모크와 공유 벡터 `tests/` · 계약 문서 | **운영 중.** [native-mls/README.md](native-mls/README.md) |
| `experiments/openmls-browser/` | OpenMLS 0.10 MLS 파사드 크레이트(`src/`) — iOS · Android · 한데 웹이 함께 쓴다. 브라우저 워커(`web/`), 핀 빌드 스크립트 `build.sh` | **운영 중**(파사드) |

## 이력 — M0에서 제거한 것 (#177 §1.3 D1–D8)

successor 9단계 Go 서버·테이블·라우트(`native-mls/server/` 전부 — 라이브 `chat` 패키지에 의존해 단독
컴파일이 불가했고, v2 서버는 M1에서 별도 Go 모듈로 새로 만들었다 — 지금의 `native-mls/server/`), candidate/peer 미러 워커, `*-wire.js`,
의식 UI 4벌, aggregate vault, 히스토리 복구 UI(vault 스택 의존), 합성 자산 임베드 프로필, 4-신원
allowlist, 2인 고정 `LeafNodeIndex(1)`. 전부 태그 `archive-frozen-20260917`과 `docs/evidence/`에 남아 있다.

## 이력 — M2b-3c에서 제거한 것 (2026-09-26)

커스터디가 `experiments/openmls-browser/custody/` 단일 스택으로 흡수된 뒤 남은 CI 밖 잔재: `experiments/device-keystore/` 전부(password-worker·probe·세션 레코드 워커와 로컬 번들 고정 증거), 스모크 3종(`device_keystore_smoke.py`·`password_worker_smoke.py`·`session_record_smoke.py`)과 그 파일 검사, 스모크 없던 `web/native-worker.js`·합성 채팅 페이지(`chat.*`·`native.html`)와 해시 증거 3편. 설계 문서 6편은 [`docs/history/native-mls/`](../docs/history/native-mls/)에 이력으로 옮겼다.

## 퇴역 서비스

| 경로 | 내용 | 상태 |
|---|---|---|
| [`sygnal/`](sygnal/) | 웹 푸시 게이트웨이 Sygnal 배포 패키지·런북·패키지 검사 ([#787](https://github.com/jinwon-int/family-messenger/issues/787)) | **퇴역.** CI · CodeQL 밖 |

## 규칙

- CI: `.github/workflows/native-mls.yml`은 main 필수 체크다. 모든 PR · 머지 큐에서 보고하고, 바뀐 범위만 무거운 단계를 돈다(job `native-mls-browser` ≤25분 · `native-mls-relay` ≤15분 · `native-mls-bot` ≤15분).
  필수 체크 이름은 `native-mls` 하나로, 브라우저 · 릴레이 두 job이 모두 성공해야 통과하는 관문이다. 빌드 캐시는 `native-mls-cache.yml`이 main에서 채운다.
  iOS · Android는 `native-mls-ios.yml` · `native-mls-android.yml`이 경로 필터로 돈다. 옛 `mls-experiment.yml`(16 job/535분)은 되돌리지 않는다.
- CodeQL은 이 트리를 스캔한다. `.github/codeql/codeql-config.yml`의 `paths-ignore`는 퇴역한 `archive/sygnal/**` 하나뿐이다([#1047](https://github.com/jinwon-int/family-messenger/issues/1047) A-3).
- 공개 저장소다. 사람 키 · 실대화 · 운영 호스트 이름과 배포 설정은 넣지 않는다.
