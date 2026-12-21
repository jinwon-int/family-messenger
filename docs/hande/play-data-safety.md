# Google Play Data safety 입력표 — 한데 Android (#584)

> **2026-12-10 개정(#904 D — Android 알림)**: FCM 을 더했다. 바뀐 곳: §0 `push_devices` 행·「앱이 보내는 것」 문단, §1 「기기 또는 기타 ID」 행. **콘솔 양식의 답(수집 예/공유 아니오)은 그대로**이고 근거만 늘었다 — 알림이 든 빌드를 올릴 때 양식을 다시 열어 확인한다.

> 근거: 릴레이 `archive/native-mls/server/store.go` 의 SQLite 스키마(2026-10-29 main) · 기기 정책 체인(`cmd/native-devices`, `-device-state`) · 앱 코드(`archive/native-mls/android`). Play 정의(Data safety 도움말 10787469): **「수집」= 기기 밖으로 전송**, 단 **종단간 암호화되어 개발자도 읽을 수 없는 데이터는 수집으로 신고하지 않는다**(중간자 누구도 못 읽고 송수신자만 키를 가질 때). 한데의 메시지·첨부 내용이 여기 해당한다. 서버가 평문으로 보는 **메타데이터·식별자**는 신고한다.

## 0. 릴레이가 실제로 저장하는 것 (표 단위)

| 저장소 | 열(요약) | 서버가 읽을 수 있나 | 보관 |
|---|---|---|---|
| `mls_rooms` | 대화방 이름(사용자가 지음), group_id, epoch, revision, last_seq, 생성·종료 시각, 만든 기기(`creator`), 창립 actor 목록 | 예 | 대화방이 있는 동안(운영자 `-reset-room` 으로 삭제) |
| `mls_events` | 대화방, 순번, **발신 기기 ID**, client_id, 종류(commit/welcome/application), epoch, targets, **암호문 bytes**, sha256, 시각 | 메타데이터 예 · **bytes 는 암호문(아니오)** | application: 모든 멤버 커서가 지나면 정리, TTL **30일**(`AppEventTTLSeconds`) · commit/welcome: 최근 8 epoch(하드 상한 256) |
| `mls_blobs` + 블롭 파일 | 첨부 메타(대화방, id, 발신 기기, 크기, after_seq, 시각) + **암호화된 첨부 바이트** | 메타 예 · 내용 아니오(파일 키는 암호문 메시지 안) | TTL 의 2배 = **60일** |
| `mls_keypackages` · `mls_lobby_keypackages` | 기기 ID, MLS 공개 key package, 소비한 기기/대화방, 만료 | 예(공개키) | 7일 / 30일 또는 소비 즉시 |
| `mls_cursors` | 대화방별 기기의 읽기 커서(순번), 제거 시각 | 예 | 멤버인 동안(+ 제거 유예 7일) |
| `mls_members` | 대화방, 기기 ID, **actor(사람 이름 영문)**, 추가 순번 | 예 | 대화방이 있는 동안 |
| `mls_read` | 대화방, actor, **읽음 위치**(순번), 시각 | 예 | 대화방이 있는 동안 |
| `push_devices` | 기기 ID, **APNs 토큰**(iOS) 또는 **FCM 등록 토큰**(Android), topic(앱 식별자), platform | 예 | 등록 철회까지(Android 「이 기기 지우기」는 지우기 전에 행을 지운다). Apple·Google 이 토큰을 무효라고 답하면 즉시 삭제 |
| `device_candidates` | 기기 ID, **subject(CF Access 신원 = 이메일 형식)**, actor, 서명 공개키, 지문, 만료 | 예 | **10분** TTL |
| 기기 정책 체인(`-device-state`, 파일) | 기기 ID, actor, 서명 공개키, 지문, **subject(CF Access 신원)**, 상태(active/revoked), 역할(registrar), revision·서명 | 예 | **불변 기록**(폐기해도 revoked 로 남음) |
| 서버 로그(stdout/journal) | `auth bind device=<id>` 등 경로·기기 ID·오류 — 토큰·내용 없음 | 예 | **30일**(방침 2-1 의 운영 정책값, `release-checklist.md` 0-4) |
| 오프호스트 스냅샷 | 위 DB·정책 체인 사본(`docs/NATIVE-RELAY-OPERATIONS.md`) | 예(암호문은 여전히 암호문) | 48시간 전량 + 하루 1개 × **30일** |
| Cloudflare Access | Google 로그인 이메일·시각(Cloudflare 측 로그) | 한데 서버는 접근 안 함 | Cloudflare 정책 |

앱이 서버로 **보내는** 것: 요청마다 세션 JWT(CF Access, `sub`=신원) · 기기 ID · 위 표의 값들. 앱 권한은 `INTERNET` 과 `POST_NOTIFICATIONS`(Android 13+ 에서 한 번 묻는다 — 선택)이고, FCM 라이브러리가 `WAKE_LOCK`·`ACCESS_NETWORK_STATE`·`com.google.android.c2dm.permission.RECEIVE` 를 병합한다. 분석·광고·크래시 SDK 없음(의존성: Compose/AndroidX/OkHttp/JNA/androidx.browser + **`firebase-messaging`**).

**FCM(#904 D)으로 Google 에 가는 것** — Firebase 「Prepare for Google Play's data disclosure requirements」·「Privacy and Security in Firebase」(2026-12-10 확인):
- 기기 → Google(SDK 가 직접): **Firebase 설치 ID(FID)**(`firebase-installations` — 설치마다 하나, 사람·기기를 고유하게 식별하지 않음), 앱 버전, Firebase user agent, FCM 등록 토큰 발급에 필요한 앱 식별자. IP 주소 등 서비스 이용 정보는 Google 개인정보처리방침 적용(「Firebase Service Data」).
- 릴레이 → Google: 등록 토큰 + data 메시지 `{room, seq}`(대화방 ID·순번 — 내용·보낸 사람 없음), TTL 1일. 기기가 꺼져 있으면 Google 이 그동안 보관한다.
- **알림이 꺼진 기기**(방침 4-3 B안): 알림 권한 거절 또는 앱 알림 끔이면 토큰·FID 를 받지 않고 릴레이에 올리지 않는다. 켜져 있다가 꺼지면 릴레이 등록·FCM 토큰·FID 를 지운다.
- **보내지 않는 것**: Google Analytics SDK 없음(알림 상호작용 이벤트 없음). 전달 지표 BigQuery 내보내기는 기본 꺼짐이고 켜지 않았다(`delivery_metrics_exported_to_big_query_enabled` 미설정). 메시지 내용은 FCM 을 지나지 않는다 — 기기가 릴레이에서 암호문을 직접 받아 푼다.
- Google 은 FCM 에서 처리자(서비스 제공자)로 동작한다고 밝힌다(Firebase Data Processing and Security Terms). Play 정의상 서비스 제공자에게 넘기는 것은 「공유」가 아니지만 **「수집」에는 해당**한다(SDK 가 기기 밖으로 보내면 수집).

## 1. 양식 답안

### 개요
- 앱이 필수 사용자 데이터를 수집하거나 공유하나요? → **예**(아래 유형).
- 모든 사용자 데이터가 전송 중 암호화되나요? → **예**(TLS; 메시지는 추가로 E2EE).
- 사용자가 데이터 삭제를 요청할 방법을 제공하나요? → **예** — 앱 내 「이 기기 지우기」 + 웹 `delete-account` 페이지(운영자 처리).
- 독립 보안 검토(MASA)? → **아니오**.
- 개발자 계정 유형: 조직.

### 데이터 유형별

| Play 데이터 유형 | 수집 | 공유 | 필수/선택 | 목적 | 처리 | 근거(서버 저장 항목) |
|---|---|---|---|---|---|---|
| 개인 정보 › **이메일 주소** | 예 | 아니오 | 필수 | 앱 기능, 계정 관리 | 전송 중 암호화, 삭제 요청 가능 | CF Access `subject`(이메일 형식) — 기기 정책 체인·`device_candidates`. 로그인 자체는 Cloudflare/Google 이 처리 |
| 개인 정보 › **이름** | 예 | 아니오 | 필수 | 앱 기능 | 〃 | `actor`(운영자가 정해 준 영문 이름 — 실명일 수 있음) — `mls_members`·`mls_read`·체인. 실명이 아니면 「사용자 ID」로 바꿔도 됨(오너 판단) |
| 개인 정보 › **사용자 ID** | 예 | 아니오 | 필수 | 앱 기능, 계정 관리 | 〃 | 기기 정책 체인의 기기 기록(actor+기기 ID, 공개키·지문) |
| **기기 또는 기타 ID** | 예 | 아니오 | 필수 | 앱 기능 | 〃 | 앱이 만든 기기 ID `<actor>-android-<6 hex>`(IMEI·광고 ID 아님), APNs 토큰(iOS), **FCM 등록 토큰**(Android — 릴레이 저장), **Firebase 설치 ID**(Android — FCM SDK 가 Google 로 전송; Play 도움말이 이 유형의 예로 든다). 공유 「아니오」의 근거: Google 은 서비스 제공자(위 문단 · 방침 4-1 처리 위탁 · 4-3 국외 이전). 「필수」는 앱이 만든 기기 ID 때문이며, FCM 토큰·FID 만 보면 알림을 끄면 수집하지 않으므로 선택이다 — Google 의 표현이 「generally」로 단서가 붙어 있어 보수적으로 「공유: 예」로 답할지는 오너 판단 |
| 메시지 › **기타 인앱 메시지** | **신고 안 함** | — | — | — | — | 내용은 MLS E2EE — 서버·운영자가 읽을 수 없음(도움말 「End-to-end encryption」 면제). 단 **메타데이터**(발신 기기·순번·시각·대화방 이름·읽음 위치)는 서버가 보므로 아래 「앱 활동」으로 신고 |
| 앱 활동 › **기타 사용자 생성 콘텐츠** | 예 | 아니오 | 필수 | 앱 기능 | 〃 | 대화방 이름(사용자가 지음, 평문) · 참여 목록 · 읽음 위치 · 발신 시각(메타데이터). 오너 판단: 「앱 상호작용」으로 분류해도 됨 |
| 파일 및 문서 | **신고 안 함** | — | — | — | — | 첨부 바이트·파일 키 모두 E2EE(`mls_blobs` 메타: 크기·발신 기기만 — 위 「앱 활동」에 포함) |
| 사진·동영상 / 오디오 | 신고 안 함 | | | | | 첨부는 사용자가 고른 파일만, E2EE. 사진 라이브러리 접근 없음 |
| 위치 · 연락처 · 금융 · 건강 · 캘린더 · 웹 검색 기록 · 설치된 앱 | 아니오 | | | | | 수집·접근 없음 |
| 앱 정보 및 성능(크래시·진단) | 아니오 | | | | | SDK 없음. 서버 로그는 요청 경로·기기 ID(위 「기기 ID」) |

### 보안 관행 항목
- 전송 중 암호화: 예(TLS 1.2+; 릴레이는 Cloudflare 뒤).
- 삭제 요청 메커니즘: 예 — `https://jinwon-int.github.io/family-messenger/hande/delete-account/`(앱 설정 화면 링크 `DELETE_ACCOUNT_URL` 은 끝 `/` 없는 같은 경로 → Pages 301).
- 데이터 처리 위치/보관: 릴레이 서버 1대(운영 주체 = rnmaru.com 운영 법인; 호스트 위치는 Family Wiki 노드 문서) — 위 표의 보관 기간.

### 콘솔의 다른 선언과의 일관성
- 개인정보처리방침 URL = `https://jinwon-int.github.io/family-messenger/hande/privacy/`(앱 안 링크 `BuildConfig.PRIVACY_URL` 과 같은 페이지).
- 계정 삭제: 「앱 내 삭제 경로 제공」 예(이 기기 지우기), 「웹 삭제 요청 URL」 = 위 delete-account 주소. 체인의 폐기 기록이 남는 점은 삭제 페이지 3절에 명시(「일부 데이터 보관」 선택 → 사유: 변조 방지 보안 기록).
- 광고: 없음. 콘텐츠 등급: IARC 설문(사용자 간 소통 있음 → 「사용자 상호작용」 예, 개인정보 공유 가능 예).
- App access: 로그인 필요 — 심사용 데모 서버·Google 계정([`demo-server.md`](demo-server.md), iOS 와 공용 · 심사 노트 문안은 [`app-store-review.md`](app-store-review.md) §2).
- Apple App Privacy 라벨은 같은 §0 표에서 뽑은 [`app-store-review.md`](app-store-review.md) §1 — 두 스토어의 답이 서로 모순되지 않게 같이 고친다.

---

## English summary
Worksheet for the Google Play Data safety form, derived from the relay's actual SQLite schema and device-policy chain. Declared as collected (not shared, required, App functionality, encrypted in transit, deletion request available): email address (Cloudflare Access subject), name (operator-assigned display name), user ID and device ID (app-generated, plus the iOS APNs token or the Android FCM registration token and Firebase installation ID), and "other user-generated content" for plaintext room metadata (room names, membership, read positions, timestamps). Message and attachment content is **not** declared under Google's end-to-end-encryption rule (unreadable by the developer). No ads, analytics, crash SDKs, location, contacts, or photos access.
