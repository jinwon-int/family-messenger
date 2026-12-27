# android — 「한데」 Android 호스트 (#338 · #366 3b·3c · B1)

> **상태: B1 — 앱 골격(Compose).** Rust 코어(`MlsRoom`·`MlsLobby`, [`../HOST-CONTRACT.md`](../HOST-CONTRACT.md))를 Kotlin 에서 쓰는 **호스트 어댑터**(`host/`),
> 그것이 봇·Rust 테스트와 같은 규칙으로 도는지 확인하는 **JVM 왕복 테스트**, 그리고 **앱 모듈**(`app/`: 처음 설정 → 등록 대기 → 대화방 목록/대화)이 있다.
> 바인딩·`.so` 는 [`../ios-ffi`](../ios-ffi/README.md) `build-android.sh` 가 만든다(크레이트 개명은 #338 §2 결정 뒤). 패키지 `com.seoyoon_family.hande`, minSdk 26(G0), **targetSdk 36**(#584 Play 신규 앱 요건 — 아래 「Google Play 출시」).

| 경로 | 역할 |
|---|---|
| `app/` | **앱 모듈(B1)**. `core/DeviceHub`(단일 작성자: `MlsLobby` 시드 → 방은 전부 `MlsRoom.adopt`, 전면 4 s poll(릴레이가 `/v2/watch` 를 알면 바뀐 방만 poll · 전 방 훑기는 60 s 안전망 — `core/WatchPlan`, #766 E), 로비 보충, Welcome 받아들이기, 등록 JSON, #574 셀프서비스 틱) · `core/SelfService`(#574 순수 판정 — 웹 `self-service.js` 1:1: `canApprove`·`isSibling`·`candidatesFor`·`rolesActions`·`enrollModeFrom`·형제 초대 대기열) · `core/EnvelopeSealer`(봉투 봉인, #1135 — 방 상태 · 로비 슬롯 · 세션 값은 메모리의 데이터 키로 소프트웨어 AES-GCM(v2 `0x02`), 데이터 키 32 바이트만 `core/KeystoreSealer`(Android Keystore AES-GCM 비수출 키, StrongBox 우선)가 감싼다. 옛 v1(Keystore 직접 봉인)은 읽고 시작 때 v2 로 바꾼다 — `FileRoomStore`/`FileLobbyStore` 의 `seal`/`open` 훅; Jetpack Security 미사용, 의존 0) · `core/Settings`(릴레이 주소·서버 이름·이름·봉인된 세션 값·진행 중 로그인 state·형제 초대 대기열·「무시」한 후보(#574 후속) · `wipe`) · `core/ServerDiscovery`(#584 서버 탐색 — 순수: `normalizeBase`·`candidates`·`parseWellKnown`·`compareVersions`·주입 `fetch` 의 `discover`; 전송은 `OkHttpTransport.get`) · `core/MessageDb`+`core/MessageSchema`(정식 저장소 — SQLite, iOS 동결 DDL v1 공유, B2) · `core/AppLogin`+`core/LoginLauncher`(가족 로그인, B2; `subjectOf` = JWT `sub`) · `core/Unread`(안 읽음 판정 — 웹 `read-seq.js`·iOS `Unread` 와 같은 규칙, #571 후속) · `core/HardwareKeys`·`core/AgentChoiceKeys`(#833 하드웨어 키보드 단축키 판정 — 아래 「하드웨어 키보드 단축키」) · `ui/Screens`(설정(서버 찾기) · 등록(운영자/형제 승인 모드) · 로그인 · 목록(제목 아래 서버 이름 · 안 읽음 배지 · 새 기기 승인 카드) · 대화 · 내 기기 · **설정**(#584 Play: 앱 버전·서버·기기 ID · 개인정보처리방침·계정 및 데이터 삭제 링크(`BuildConfig.PRIVACY_URL`/`DELETE_ACCOUNT_URL`) · 「이 기기 지우기」 = `DeviceHub.wipeDevice`)). 전송은 `host/JdkHttpTransport`(OkHttp 는 보류 — 의존 0 으로 충분, 필요 시 같은 trait 로 교체) |
| `settings.gradle.kts` · `build.gradle.kts` · `gradle/libs.versions.toml` | Gradle(wrapper jar 는 커밋하지 않는다 — CI 가 Gradle 8.11.1 을 핀으로 설치). 버전 핀은 toml. `app/build.gradle.kts` 가 `-PversionCode`/`-PversionName`·업로드 키 서명·정책 링크 `BuildConfig` 를 읽는다(「Google Play 출시」) |
| `app/debug.keystore` | **디버그 서명키(PKCS12, 표준 공개 자격 `androiddebugkey`/`android`)** — 커밋해서 CI 디버그 APK 서명을 고정한다. 없으면 러너마다 새 키라 실기기 `adb install -r` 이 `INSTALL_FAILED_UPDATE_INCOMPATIBLE` 로 거부된다(2026-10-20 공융, 재설치 3회 무효). **릴리스 서명에는 절대 쓰지 않는다** — release 는 업로드 키가 없으면 미서명이고(`signingConfig = null`), CI 번들 job 이 release 서명자 ≠ 이 키를 검사한다. CI 가 디버그 APK 서명자 지문을 이 키와 대조한다 |
| `host/src/main/kotlin/.../host/JdkHttpTransport.kt` | `HttpTransport` — `HttpURLConnection`(Android 에도 있음). 응답이 있으면 상태코드 그대로, 연결 실패만 throw(→ transient). 앱은 OkHttp 로 바꿔도 같은 규칙 |
| `host/src/main/kotlin/.../host/FileRoomStore.kt` | `RoomObserver` — 원자 영속(tmp → fsync → rename → 디렉터리 fsync) · 정지 마커 · 이벤트/메시지 싱크 · `load()` → `MlsRoom.import`. `seal`/`open` 훅에 Keystore 봉인(EncryptedFile 상당)을 끼운다. `<room>.sync` 는 `Properties`(선택 키 — #574 후속의 대기 Welcome `pendingCommitSeq`·`pendingTargets`·`pendingWelcome` 포함, 형식 번호 없음) |
| `host/src/main/kotlin/.../host/FileLobbyStore.kt` | `LobbyObserver`(3c) — 로비 슬롯(시드 + 로비 key package 비밀 + 게시 장부) 한 파일 원자 영속 · `load()` → `MlsLobby.import`. 같은 `seal`/`open` 훅 |
| `host/src/test/kotlin/.../host/InMemoryRelay.kt` | 테스트 전용 in-memory 릴레이(`ios-ffi/tests/support/mod.rs` 의 Relay 와 같은 규칙: events(`read_seq`) + 로비(`from` 포함 welcomes)·방 목록·닫기·푸시·읽음 위치 `POST /read` + #574 `/v2/me`·후보 우편함·승인·역할 — 체인 대역은 revision CAS·registrar 규칙만) |
| `host/src/test/kotlin/.../host/RoomRoundtrip.kt` | `main` 하나로 9 시나리오: 두 기기 왕복 · 409 재전송 · 영속 뒤 `import` 이어 받기 · 전송 실패 transient + 잘린 이력 정지(재시작 뒤 유지) · **로비**(보충 → steward 가 로비 키를 소비 → **그 사이의 보충이 비밀을 남김(#616)** → 초대 → `welcomes` → `MlsRoom.adopt` → 방 목록 → 닫기 410 → 푸시 등록 → 회수) · **읽음 위치**(#571 후속: `poll` 이 actor 단위 `read_seq` 를 실어 옴 · `markRead` 가 `POST /read` · 옛 릴레이 404 무시) · **셀프서비스**(#574: 후보 게시 → 등록 기기 승인(지문 불일치 거부 · 409 재서명) → 역할 부여/해제(마지막 registrar 보호) → `MlsRoom.invite`(로비 키 소비 → commit → echo → Welcome `from`) → adopt → **대기 Welcome 영속**(#574 후속: Welcome POST 끊김 → `<room>.sync` 왕복 → `import` 한 방의 다음 `poll` 이 올림) → 옛 릴레이) · ⑧ **file-v2 함수**(#366 3d) · ⑨ **file-v2 보내기·열기**(#366 C: `sendFileV2` → blob 업로드 → `file-v2-<uuid>` 게시 → 상대가 분류·`openFileV2` · 변조 거부 · 409 재전송도 file-v2 id). JUnit 의존 0 |
| `scripts/jvm-roundtrip.sh` | kotlinc 로 바인딩+어댑터+테스트를 jar 로 → JNA 로 호스트 `.so` 실행 |
| `app/src/androidTest/.../scenes/` · `scripts/shoot-scenes.sh` | 앱 화면을 장면마다 PNG 로 찍는다(#1174) — 아래 「디자인」 |

## 실행 (Linux, Gradle·Android SDK 불필요)

```bash
# 1) 호스트 cdylib(dev, uniffi 메타데이터 포함) + Kotlin 바인딩
cd ../ios-ffi && cargo +1.94.1 build --locked --features cli
target/debug/uniffi-bindgen generate --library target/debug/libfamily_mls_ios_ffi.so --language kotlin --out-dir out/android/kotlin --no-format
# 2) JDK 17 · kotlinc 2.1.20 · jna 5.17.0 (CI 는 sha256 핀으로 받는다 — native-mls-android.yml)
KOTLINC=/path/kotlinc/bin/kotlinc JNA_JAR=/path/jna-5.17.0.jar BINDINGS_DIR=out/android/kotlin FFI_LIB_DIR=target/debug \
  ../android/scripts/jvm-roundtrip.sh      # 마지막 줄 ROUNDTRIP PASS
```

CI: `.github/workflows/native-mls-android.yml` — job 1 `android-ffi`: 3 ABI `.so`(16 KB 페이지 정렬 검증 포함) + JVM 왕복(ubuntu, ≤20분) → job 2 `android-app`: 아티팩트로 `gradle :app:assembleDebug`(JDK 17 · Gradle 8.11.1 · 러너 내장 SDK), APK 에 3 ABI `.so` + `libjnidispatch.so` 포함 확인, 디버그 APK 아티팩트 → job 3 `android-bundle`(#584): `:app:bundleRelease` → `app-release.aab`(업로드 키 secret 이 있으면 서명, 없으면 미서명 + 알림) 아티팩트 `hande-android-bundle-<sha>`(14일). 따로 `android-scenes`: 에뮬레이터에서 화면을 장면마다 찍어 `hande-android-scenes` 로 올린다(아래 「디자인」).

```bash
# 앱 빌드(로컬, Android SDK + JDK 17 + Gradle 8.11.1): 먼저 ../ios-ffi/build-android.sh
cd ../android && gradle :app:assembleDebug            # 또는 -PhandeFfiOut=<build-android.sh --out 경로>
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

## 앱 흐름(B1)
1. **처음 설정**: 서버 주소(**도메인만**, #584 PR 3) · 이름(영문 소문자, 한 번 정하면 고정 → 기기 ID `<이름>-android-<6 hex>`) · 세션 값(운영자용, 선택).
   **서버 탐색**(`core/ServerDiscovery`, 릴레이 `server/wellknown.go` 의 문서 — Matrix `.well-known/matrix/client` 방식): 「서버 찾기」(또는 「확인」) 가
   `https://<도메인>/.well-known/hande` → `https://hande.<도메인>/.well-known/hande` 순서로 문서(`version` 1 · `relay.base_url` https · `name` · `min_app.android`)를 찾고,
   둘 다 없으면 입력값을 릴레이 base URL 로 그대로 쓴다(옛 길 — `https://…` 를 직접 적어도 된다). 그 뒤 `GET <base>/v2/health` 가 `{"ok":true}` 면 확정,
   302/401/403(CF Access 엣지가 가림)이면 「릴레이가 로그인 뒤에 있음」으로 역시 확정(저장 뒤 가족 로그인), 그 밖은 오류. `min_app.android` 가 앱 `versionName` 보다
   높으면 「앱이 오래됨」으로 막는다(느슨한 semver). 찾은 서버 이름·주소를 카드로 보여 준 뒤 저장(`Settings.relayUrl`·`serverName`); 서버 이름은 설정 화면 「서버」 줄에
   (없으면 릴레이 호스트) — 대화방 목록 머리는 웹·iOS 와 같게 워드마크만이다(연결하는 동안에만 그 아래에 「연결 중입니다…」). 입력 정규화: 스킴 없으면 `https://`, 호스트 소문자, 끝 `/` 제거, http 는 localhost/127.0.0.1 만. 전송은 `OkHttpTransport.get`(토큰 없음·리다이렉트 무추적·16 KiB 상한).
2. **등록 대기**: 릴레이가 403 `device_subject_mismatch` 면 지문·등록 JSON(`actor`·`device_id`·`fingerprint`·`signing_key`·`subject`, iOS 와 같은 키) 을 보여 준다 → 운영자 CLI(`-enroll-first`/`-add-device`). `subject` 는 세션 JWT 의 `sub`(`AppLogin.subjectOf`, iOS PR #347 과 같은 출처; 없으면 `/v2/me` 의 subject, 그것도 없으면 빈값). 401·엣지 302 면 **가족 로그인**(B2: 「Google 계정으로 로그인」 → Custom Tabs → `hande://auth#jwt` 콜백; 세션 값 붙여넣기는 운영자용).
   **셀프서비스(#574 PR 4, 웹 `app.js enrollTick` 와 같은 순서)**: 403 인 동안 틱마다 `MlsLobby.postCandidate()`(`POST /v2/devices/candidates`, subject 없는 strict JSON) — 201 이면 「다른 기기에서 승인해 주세요」 + 큰 지문(4자 묶음) + 만료 시각(만료 5분 전에 다시 올린다); 409 `device_exists` 면 「지우고 새로 시작」(설정의 「이 기기 지우기」와 같은 확인·동작 → 처음 설정, 새 기기 ID); 403 `first_device_out_of_band`·봉투 없는 404(옛 릴레이) 면 오늘의 운영자 JSON 화면. 3틱마다 `probe`(로비 상태) 가 200 이 되면 — 형제 기기가 승인했다 — 「이 기기가 등록되었습니다」 와 함께 대화방 목록으로.
3. **대화방 목록**: 로비 키 게시(`MlsLobby.replenish(8)`)는 허브가 주기적으로 · 방 참여 뒤에 스스로 한다(떠 있던 「참여 요청」 버튼은 #1137 에서 없앴다). 운영자(steward 봇)가 초대하면 `welcomes()` 에 방이 뜨고 `MlsRoom.adopt(seq - 1)` → `poll` 이 join → 목록에 나타난다. 하단에 기기 ID · 로비 키 n/8 · 키 보관 위치(StrongBox/TEE). 같은 사람의 다른 기기가 보낸 Welcome(`from` 이 `/v2/me` 의 같은 actor 활성 기기, `SelfService.isSibling`)도 같은 길로 자동 수락한다(이 앱에는 초대 카드가 없어 모든 Welcome 을 받는다 — 형제 기기면 알림에 그 사실을 적는다).
   **새 기기 승인(#574 E2)**: 내 기록이 활성이고 (registrar 이거나 내 actor 에 registrar 가 없으면 — `SelfService.canApprove`) 15초마다(첫 틱은 바로, #766 E — 초대 Welcome·빠진 방 재탐색과 같은 주기) `MlsLobby.listCandidates()` → 내 actor 의 후보를 목록 위 카드로(지문 4자 묶음·만료). 「지문 맞춰 보기」 → 「승인」 = 새 기기 화면의 지문과 눈으로 견준 뒤 → `MlsLobby.approve(candidate, policyRevision)`(코어가 `policy_fingerprint` 로 지문을 다시 계산해 다르면 거부 → `sign_approval` → `POST /v2/devices/approvals`); 409 `stale_revision` 이면 릴레이가 준 revision 으로 한 번 다시, 403 이면 `detail` 을 카드에, 400 `bad_candidate` 에 `refusal.limit`(정책 크기 한도, #1054)이 있으면 어느 한도인지 말하는 `Strings.candidateLimit` 문구를. 201 이면 `/v2/me` 를 새로 읽고 **형제 기기 초대 대기열**(`Settings.siblingQueue`, TTL = **마지막 진행부터 24시간**, #616)에 내가 참여한(명단에 그 기기가 없는) 방을 적는다 → 틱마다 `SelfService.siblingInviteTurn`: 형제 기기의 로비 키 잔량(`GET /v2/lobby/status?device=`)만큼만 `MlsRoom.invite(target)`(로비 키 소비 → `invite_with_commit` → commit → echo → Welcome), 잔량 0 이면 시도 없이 1분 뒤 다시 묻는다. `NoKeyPackage`(잔량 수치가 낡음 → 이번 차례 중단)·`Pending`·`Raced` 는 다음 틱에 다시, 그 밖은 포기·알림. **빠진 방 재탐색**(#616 D1~D3, 설정 「빠진 방 다시 찾기」 기본 켜짐): 최소 6시간마다 내 다른 활성 기기가 빠진 방(엔진 `members` 명단, epoch 캐시)을 같은 대기열에 넣는다 — commit 으로 내보낸 방(`excluded_rooms`)은 건너뛰고 그 필드가 없는 옛 릴레이면 그 기기는 건너뛴다(fail-closed), 방마다 내 기기 중 ID 최소가 바로·나머지는 30분 뒤에도 빠져 있을 때만, 재탐색 항목의 포기·실패는 알리지 않는다(iOS #744·웹 #742 와 같은 규칙). `Posted`(echo 가 아직)·Welcome POST 실패의 대기 Welcome 은 코어가 `<room>.sync` 에 영속해 두어 재시작 뒤에도 다음 `poll` 이 올린다(버려지면 `WelcomeDropped` → 대기열에 되돌림). 「새 기기 승인」 카드의 「무시」는 `Settings.dismissedCandidates` 에 남아 후보 TTL(10분) 동안 프로세스를 넘어 숨긴다.
   **내 기기(#574 E5)**: 설정 → 「내 기기」 → `/v2/me` 의 내 기기 전부(이 기기 먼저 · 활성/폐기 · 「승인 담당」 표시 · 지문). 허용될 때만(`SelfService.rolesActions` — 서버 `VerifyRoles` 와 같은 규칙: 대상 활성·같은 actor, 마지막 registrar 는 해제 불가) 「승인 담당으로 지정」/「승인 담당 해제」 → `MlsLobby.setRoles(deviceId, actor, 완전한 역할 목록, policyRevision)` → `POST /v2/devices/roles`; 409 면 `/v2/me` 를 다시 읽고 한 번 다시 서명.
4. **대화**: 텍스트 송수신(`send` → `Sent | Queued`) — 누르는 즉시 「보내는 중…」 말풍선(#837, `core/OutgoingBubbles`): 받으면 이력 행, `Queued`(409)는 다음 poll 이 다시 보낼 때까지 「보내는 중」, 실패하면 「보내지 못함」 + 다시 보내기(메모리에만 — 재시작 뒤 남지 않음). 첨부(#366 C): 말풍선은 파일 줄(이름 · 크기, `core/AttachmentLabel`) — 누르면 `DeviceHub.openAttachment`(v1 = 저장된 바이트, file-v2 = `MlsRoom.openFileV2`, 허브 mutex 밖)로 열어 이미지는 화면 안 뷰어(공유·다른 앱으로 열기), 그 밖은 다른 앱으로(`ui/AttachmentIo` — FileProvider `<패키지>.files`, cache `attachments/`, 허브 시작 때 비움 — `core/AttachmentTemp`). 사진 썸네일(#698 C2): 보이는 행만 `DeviceHub.attachmentPreview`(이력만 — v1 은 내용 판별, file-v2 는 ≤ 20 MiB · MIME 힌트가 없거나 `image/` 일 때만 받아 봄 · w/h 힌트로 자리 선확보) → `openAttachment` 바이트의 내용 판별이 `image` 면 긴 변 360dp × density 로 디코드(API 28+ `ImageDecoder`, 26~27 `BitmapFactory` + `inSampleSize`) → **메모리 LRU 만**(`core/AttachmentThumbs`, 디스크에 쓰지 않음 — FILE-V2 §4-2; 크기 규칙 `core/ThumbnailSizing`), 누르면 같은 뷰어. 작성창 📎 = `OpenDocument` → `AttachmentIo.readPicked`(≤ 50 MiB) → `DeviceHub.sendAttachment`(`MlsRoom.sendFileV2`) → 내 이력 `file-v2` 행(attachment = 설명자). 순수 규칙(이름·확장자·크기)은 `core/AttachmentFiles`(`AttachmentFilesTest`). file-v2(#499) 설명자는 `FileV2.kt` 가 공용 Rust 코어(`fileV2Check`·`fileV2Classify`, #366 3e)로 엄격 검증해 같은 자리 표시로 두고, 설명자(파일 키)는 글로 저장·표시하지 않는다(`FILE-V2.md` §6). **에이전트 말풍선의 서식 글**(#887 1단계): `core/AgentMarkdown`(웹 `agent-markdown.js` 의 `parseBlocks`·`inlineSpans`·`hasMarkdown` 을 옮긴 순수 Kotlin — 상한도 같은 값(글 100,000자 · 표 8열 60행), 공유 벡터 `../tests/fixtures/agent-markdown-vectors.json` 을 웹과 같이 읽는 `AgentMarkdownTest`)가 글을 블록으로 나누고 `ui/AgentMarkdownView` 가 제목 · 문단 · 목록 · 인용 · 구분선 · 코드 블록(고정폭, 넘치면 가로 스크롤)과 줄 안 굵게·기울임·취소선·코드·링크를 그린다. 에이전트 글에만 적용하고 서식이 없거나 상한을 넘으면 종전 평문 그대로. 받은 글은 글자로만 그린다(이미지 문법은 글자 그대로, 링크는 `TextLinks.agentUrl` 이 받아 주는 http(s) 주소만). 선택지 카드·복사는 원문 기준 그대로. 줄 안 판정은 웹의 정규식과 같은 규칙을 글 길이에 비례하는 스캐너로 옮겼다(닫히지 않는 기호가 가득한 글에서 화면 스레드를 붙잡지 않게). 넘치는 코드 블록 위의 가로 끌기는 그 블록의 스크롤이고 「밀어서 답장」은 말풍선의 다른 자리에서 받는다. **밀어서 목록으로**(오너 2026-12-27, iOS 와 같은 규칙): 대화 칸 왼쪽 3/5 안에서 오른쪽으로 80dp 이상 밀고 손을 떼면 목록으로 나간다(`core/BackSwipe` · `ui/WideBackSwipe`). 시스템 뒤로가기(가장자리 제스처 · 버튼)는 그대로다. 옆으로 밀려 있던 표·코드를 되돌리는 끌기와 작성창 위의 끌기는 나가지 않고, 가로 2단에서는 끈다. **표**(#887 2단계)는 네 칸까지 자리 안에서 칸마다 줄을 바꾸고, 다섯 칸부터는 표만 가로로 스크롤한다(칸 폭은 `core/TableColumns` — iOS 와 같은 규칙, JVM 테스트). 세로줄 없이 줄 사이의 선만 긋는다(열 8 · 행 60 상한과 넘친 행의 `…` 행은 웹과 같다). 제목 · 표 · 코드가 있거나 12줄이 넘는 글은 말풍선이 아니라 대화 폭 전체의 보고서 카드다(`AgentMarkdown.isReport` · `ui/AgentReportCard`, 코드 블록은 접힌 채로 시작한다). **스킬 칩**(#887 3단계): 답 끝의 스킬 줄(`📘 a · b` — 봇이 브리지 `result.skills` 로 붙임, #834)은 `core/AgentSkills.split`(웹 `splitSkills` 와 같은 규칙: 빈 줄 바로 뒤의 마지막 줄 · 이름 1~8개 · 식별자 모양만, 공유 벡터의 `skills` 를 웹과 같이 읽는 `AgentSkillsTest`)이 본문에서 떼고, `ui/AgentSkillChips` 가 말풍선과 보고서 안 맨 아래에 알약으로 그린다(여러 줄로 넘어감). 규칙에 안 맞으면 글 그대로 둔다. **꾹 누르기 메뉴**(iOS `MessageCopyMenu` 와 같은 항목·순서): 말풍선을 길게 누르면 「답장」(보낼 수 있는 방에서만) · 「복사」(「복사했습니다」 — Android 13+ 에서도 직접 알린다, 시스템 복사 알림이 없는 기기가 있어서 #894) · 「선택해서 복사」(읽기 전용 글 창에서 일부만) · 「공유」(시스템 공유 시트, 글만)가 말풍선에 붙어 뜬다(`ui/MessageMenu`). 대상 글은 `core/MessageCopy`(첨부·복호화 실패·빈 글은 메뉴 없음, 답장 글은 인용 머리를 뺀 내 글 — `MessageCopyTest`)이고 키보드 선택 모드도 같은 규칙을 쓴다. 메뉴를 연 손가락을 떼도 링크는 열리지 않는다.
5. **안 읽음·읽음 위치 공유**(#571 후속, 웹 `RELAY-APP.md` 8 과 같은 규칙): 목록의 「새 글」배지 = 마지막 글이 남의 글(actor 기준)이고 `max(Settings.readSeq, MlsRoom.readSeq())` 보다 뒤(`core/Unread`). 방을 열 때·보는 중 마지막 seq 가 움직일 때 `DeviceHub.markRead` 가 로컬 값을 적고 `MlsRoom.markRead(seq)` → `POST /v2/rooms/{room}/read` 로 올린다(릴레이가 **actor 단위**로 보관 → PC 웹에서 읽으면 폰 배지도 다음 poll 에 꺼진다). 로컬 값은 `Settings`(SharedPreferences, 줄어들지 않음) — `messages.db` 는 iOS 와 동결 DDL 을 공유하므로 열을 더하지 않는다. 실패(옛 릴레이 404·410·403·전송)는 로그만.
6. **시작 — 저장된 방·대화 먼저**(#766 B): 저장된 신원(로비 슬롯)과 방이 있으면 `boot` 가 그것을 읽은 직후, 릴레이 응답 전에 저장된 목록·대화를 보인다(`Phase.Stored` — 판정은 `core/StoredFirst`, `StoredFirstTest`). 그동안 제목 자리에 「연결 중입니다…」가 보이고, 세션이 필요한 것(보내기·첨부·선택지 답·참여 요청·읽음 올리기·링크 미리보기·file-v2 받기·방 순서 올리기·방 poll·로비 쪽 일)은 하지 않는다. `probe` 가 성공하면 `Ready`(그 뒤는 전과 같은 틱), 일시 실패면 저장된 화면을 둔 채 전처럼 3틱마다 다시, 401·403 이면 로그인·등록 화면으로 넘어간다. 처음 실행·방 없음은 전과 같이 `probe` 를 기다린다(「불을 피우는 중…」). 닫힌 방(`room_closed`)은 `messages.db` 의 `halted_reason` 에 적어 두어 이때도 목록과 「내 차례」에 나오지 않는다. logcat 에 `boot: first screen <ms> ms (stored|network)` 한 줄(이름과 ms 만).

정식 아이콘(E)은 범위 밖(Google 로그인·정식 저장소는 B2 에서, 알림은 D 에서 들어왔다 — 아래 「B2 결정」·「알림」).

## 하드웨어 키보드 단축키 — iOS·웹 한데와 같게(#833)

iOS [`../ios/README.md`](../ios/README.md) 「하드웨어 키보드 단축키」 표(웹 한데 휴대폰 세로 = 단일 pane 규칙)를 그대로 옮겼다. 판정은 순수 Kotlin
`core/HardwareKeys`·`core/AgentChoiceKeys`(android.* 없음 — JVM 테스트 `HardwareKeysTest`·`AgentChoiceKeysTest`, 후자는 공유 벡터
`tests/fixtures/agent-choices-vectors.json` `keys`), Compose 연결은 `ui/HardwareKeyInput.kt` + `ui/Screens.kt`(대화방·목록). iOS ⌘ 는 **Ctrl**(웹과 같음), ⌥ 는 Alt.

| 키 | 어디서 | 동작 |
|---|---|---|
| Enter / Shift+Enter | 작성창 | 전송 / 커서 자리에 줄바꿈. 한글 조합 중 Enter 는 조합 글자까지 보낸다. 화면 키보드(IME 가 보낸 키, `FLAG_SOFT_KEYBOARD`)의 Enter 는 늘 줄바꿈 |
| PageUp / PageDown | 대화방(작성 중이어도) | 이전·다음 대화방(목록 순서, 끝에서는 그대로 · 초안은 방별 보존) |
| PageUp / PageDown | 대화 목록 | 표시 행을 한 칸씩(열지 않음 — 면 색 + 3dp 포커스 테두리 + 왼쪽 6dp 띠) — 표시가 없으면 방금 나온 방에서 출발. 순서 모드에서는 움직이지 않음 |
| Enter | 대화 목록 | 표시된 행 열기 |
| Home | 대화방 | 대화 목록으로 |
| Esc · End | 작성창 | 대화 읽기(작성창에서 나옴 — IME 조합 글자는 확정한 뒤) |
| ↑ / ↓ | 대화 읽기 | 위·아래 스크롤 — 설정 「화면」 「↑/↓ 키 이동」(작게 1/6 · **보통 1/3(기본)** · 크게 2/3 · 말풍선 하나씩), 맨 아래에서 ↓ = 최신 글 |
| Enter | 대화 읽기 | 작성창으로(최신 글로 내려간다) |
| Esc · End | 대화 읽기 | **선택 모드**: 말풍선 하나에 점선 테두리(처음은 마지막 말풍선) |
| ↑ / ↓ | 선택 모드 | 테두리를 위·아래 말풍선으로(복사할 글이 있는 말풍선만 — 첨부 제외, 끝에서 멈춤) |
| Enter | 선택 모드 | 「선택해서 복사」 창 — 읽기 전용 글 칸에 커서가 들어가 Shift+방향키로 블록을 잡고 Ctrl+C 로 복사(「복사했습니다」), 「전체 복사」, Esc·「닫기」로 닫기(선택 모드 유지) |
| Ctrl+C | 선택 모드 | 말풍선 글 전체 복사(「복사했습니다」) |
| Esc · End | 선택 모드 | 대화 읽기로 (PageUp/PageDown/Home 은 쓰지 않음 — 웹 캐럿 모드와 같음) |
| Ctrl+V | 대화 읽기 · 선택 모드 | 작성창으로 가서 커서 자리에 붙여넣기(작성창 안의 Ctrl+V 는 입력칸 기본) |
| Alt+1~9 · Alt+Enter | 대화방(open 선택지 카드, #629) | 그 번호 체크 토글 · 체크가 하나 이상이면 보내기(IME 조합 중이면 쓰지 않음) |

수정키(Ctrl·Alt·Meta·Shift)가 붙은 키는 편집 동작이라 가로채지 않는다(예외: 작성창 Shift+Enter · 선택 모드 Ctrl+C · 대화 읽기·선택 모드 Ctrl+V · 선택지 Alt+숫자/Enter).
End 는 세 상황 모두에서 Esc 와 같다(#831). 누르고 있어 반복되는 키는 스크롤·테두리 이동·방 넘기기·줄바꿈만 다시 하고, 나머지는 한 번만 한다.

구현 메모:
- 키는 대화방 뿌리의 `onPreInterceptKeyBeforeSoftKeyboard`(IME **앞** — 한글 조합 중 Esc·End·Home·PageUp/Down·Enter 가 IME 에 먹히지 않게, #722 교훈)와
  `onPreviewKeyEvent`(IME 뒤 — 작성창 밖 모드만, 앞에서 처리한 키는 오지 않는다)에서 받는다. 작성창 모드는 IME 앞에서만 판정하므로 화면 키보드가 보낸 키는 입력칸 기본 동작 그대로다. 모드 = 작성창 포커스(작성창) · 타임라인 포커스(대화 읽기, 방을 열면 여기) · 키로 고른 말풍선(선택 모드).
  작성창을 떠날 때(Esc·End·Home·PageUp/Down) `TextFieldValue` 의 조합 구간을 확정한 뒤 옮긴다 — 글은 이미 방별 초안(`SaveableStateHolder`)에 들어 있다.
- 처리한 키는 KeyDown 과 KeyUp 을 함께 먹는다(`HeldKeys`) — 처리한 Esc 가 시스템 「뒤로」 대체 키가 되어 앱을 뒤로 보내지 않게. 처리하지 않는 상황(대화 목록 등)의 Esc 는 앱이 손대지 않고 기기 기본 동작에 맡긴다 — Esc 를 「뒤로」로 바꾸는지는 기기 키 설정(`Generic.kcm` 의 `key ESCAPE`)에 달렸다. 고7(Onyx Go Color 7 Gen II)은 `base: none` 이라 목록 Esc 가 아무 동작도 하지 않는다(#833 실측, 일부러 그대로 둠).
- 창(「선택해서 복사」·사진 뷰어)과 다른 화면(파일 고르기)은 따로 창이라 대화방 키가 닿지 않는다.
- iOS 에만 있는 것: 두 길 중복 거르기(`KeyDeduper`)·입력칸이 스스로 넣은 줄바꿈 판정(`insertedNewline`) — Compose 는 키를 한 길로 준다. iOS 「⌘↩ 도 전송」은 판정 표 밖의 SwiftUI 단축키라 옮기지 않았다(Ctrl+Enter 는 가로채지 않음).
- 실기기(블루투스 키보드) 확인 — 고7 + Keychron K3 Max · Gboard(#833, 2026-11-22): 한글 조합 중 작성창 Esc 가 IME 앞에서 잡힘(조합 글자 보존) · 화면 키보드 Enter 는 줄바꿈 · 목록 Esc 는 기기 기본 동작(고7 무동작).
  남은 것: 삼성 키보드 조합 중 키, 처리한 Esc 가 「뒤로」로 새지 않는지(Esc 를 「뒤로」로 바꾸는 기기에서만 확인 가능).

## 의존성 (#177 원칙 5)

| 항목 | 핀 | 라이선스 | 왜 |
|---|---|---|---|
| OkHttp | `4.12.0` | Apache-2.0 | 앱 릴레이 전송(#338 §2 RelayClient). `host/JdkHttpTransport`(HttpURLConnection)는 실기기에서 CF Access/HTTP2 엣지에 멈춤(공융 build fa4f286) → OkHttp(HTTP/2·`callTimeout`·리다이렉트 무추적). okio 는 전이 의존 |
| `com.google.firebase:firebase-messaging` (#904 D) | `24.1.0` | Apache-2.0 | FCM data 메시지 수신·등록 토큰. BoM·`google-services` 플러그인 없이 이 한 줄 — 전이 의존: `firebase-common`·`firebase-installations`·`firebase-datatransport`·`transport-*`·`play-services-base/basement/tasks` 등(모두 Apache-2.0 또는 Android SDK 약관의 Play 서비스 클라이언트). 24.1.0 인 이유: Kotlin 핀 2.1.20 이 읽을 수 있는 계열 — 최신 26.x 는 Kotlin·AGP 핀을 올릴 때 함께 본다. Google Play 서비스가 없는 기기에서는 토큰을 받지 못해 푸시 없이 돈다 |
| `androidx.browser:browser` | `1.8.0` | Apache-2.0 | 가족 로그인(B2) Chrome Custom Tabs — Google 은 WebView 로그인을 막고 Custom Tabs(브라우저 본체)는 허용. 제공자가 없으면 `ACTION_VIEW` 폴백 |
| `kotlin-test-junit` (test 전용) | `2.1.20` (JUnit `4.13.2` 전이) | Apache-2.0 / EPL-1.0 | `AppLogin`·`Unread`·`FileV2`·`SelfService`·`ServerDiscovery` 순수 로직 JVM 단위 테스트(CI `:app:testDebugUnitTest`). 앱 APK 에는 들어가지 않는다 |
| `jna` jar (test 전용, #366 3e) | `5.17.0`(앱 aar 와 같은 버전) | Apache-2.0 / LGPL-2.1 | 단위 테스트가 uniffi 바인딩을 JVM 에서 부를 때 데스크톱 `libjnidispatch` 가 필요(aar 에는 Android 용만). 호스트 cdylib 은 `<ffiOut>/host`(`ios-ffi/build-android.sh` 2b) — `jna.library.path`. 앱 APK·AAB 에는 들어가지 않는다 |
| JNA | `5.17.0` | Apache-2.0 / LGPL-2.1 (이중) | uniffi Kotlin 바인딩의 런타임 요구(#338 §5 예고). 앱은 `jna@aar`(libjnidispatch.so 포함), JVM 테스트는 jar 직접 |
| Kotlin 컴파일러 · KGP · Compose 컴파일러 플러그인 | `2.1.20` | Apache-2.0 | 앱 빌드·테스트 빌드 |
| Android Gradle Plugin | `8.10.1` | Apache-2.0 | **API 36 을 지원하는 첫 안정 계열**(8.7–8.9 는 최대 API 35; AGP 8.10.0 릴리스 노트: 최소 Gradle 8.11.1 · Build Tools 35.0.0 · JDK 17). kotlinlang 호환표에서 KGP 2.1.20 의 「완전 지원」 AGP 상한은 8.7.2 이지만 같은 표가 「AGP 는 최신까지 사용 가능(경고 가능)」이라 명시 — Kotlin 핀(kotlinc sha256·compose 컴파일러)을 흔들지 않으려고 KGP 는 그대로 둔다(#584). AGP 8.11+ 는 Gradle 8.13 이 필요해 CI 핀까지 바꿔야 하므로 보류 |
| Gradle | `8.11.1` | Apache-2.0 | 빌드 도구(CI 가 설치, wrapper jar 미커밋). AGP 8.10.x 의 최소 버전과 같다 |
| Compose BOM | `2024.12.01` | Apache-2.0 | `compose-ui` · `material3` 버전 묶음 |
| `androidx.activity:activity-compose` | `1.9.3` | Apache-2.0 | `setContent` |
| `androidx.lifecycle:lifecycle-runtime-compose` | `2.8.7` | Apache-2.0 | `collectAsStateWithLifecycle` |
| `androidx.core:core-ktx` | `1.15.0` | Apache-2.0 | 플랫폼 확장 |
| `kotlinx-coroutines-android` | `1.9.0` | Apache-2.0 | 허브 poll 루프·IO 디스패처 |

## 알림 (FCM, #904 D)

릴레이는 새 글이 오면 FCM **data-only** 메시지 `{room, seq}` 만 보낸다(#904 G3 — 본문·보낸 사람 없음). 앱이 깨어나 그 방을 받아 복호화하고 **기기에서** 알림을 만든다.

| 조각 | 하는 일 |
|---|---|
| `push/PushSetup` | Firebase 를 `BuildConfig.FCM_*` 로 직접 초기화(`google-services.json`·Gradle 플러그인 없음). 설정이 없는 빌드는 푸시가 꺼진 채 전과 똑같이 돈다. 자동 토큰 발급은 끄고, 기기가 준비 단계(릴레이에 등록됨)가 된 뒤 허브가 청할 때만 토큰을 받는다 |
| `core/PushRegistration` (순수) | 토큰을 `POST /v2/push/devices {"device","fcm_token","topic"}` 로 올린다 — 같은 (릴레이·기기·토큰)은 한 번, 7일마다 다시, 400 은 6시간 쉼, 일시 실패는 1분 뒤. 로컬에는 토큰 원문이 아니라 지문만 둔다. 「이 기기 지우기」 전에 `DELETE` |
| `push/HandeMessagingService` | data 메시지 수신 → `DeviceHub.awaitPush`(루프를 시작하고 그 seq 가 저장소에 오기를 15초까지 기다림) → `PushNotifier` |
| `core/PushWake` (순수) | `{room, seq}` 해석과 알릴 내용 판정: 읽지 않은 남의 글 중 가장 새 것(보낸 사람 + 본문) · 내 글·읽은 글이면 알리지 않음 · 받지 못했거나 복호화 실패면 「새 메시지」 |
| `push/PushNotifier` | 채널 「새 메시지 알림」, 방마다 알림 하나. 화면이 앞에 있으면 띄우지 않고, 앞으로 나오면 떠 있던 알림을 걷는다 |

- **빌드 설정**(비밀 아님 — `google-services.json` 의 값, 레포에는 두지 않는다): Gradle 속성 또는 환경 변수 `HANDE_FCM_PROJECT_ID`(project_id) · `HANDE_FCM_APP_ID`(mobilesdk_app_id) · `HANDE_FCM_API_KEY`(api_key.current_key) · `HANDE_FCM_SENDER_ID`(project_number). 넷 다 없으면 푸시 꺼짐, 일부만 있으면 설정 단계에서 멈춘다. CI 기본 빌드에는 없다.
- **릴레이 쪽**: `-fcm-service-account`(서비스 계정 키 — 비밀, 릴레이 호스트에만)가 있어야 실제로 보낸다. `-apns-topics` 허용 목록을 쓰면 `com.seoyoon_family.hande` 를 넣는다. G3 이전 릴레이는 `fcm_token` 을 400 으로 거절한다(앱은 6시간 뒤 다시 해 본다).
- **알려진 한계**: 알림을 눌러도 그 방이 바로 열리지는 않는다(앱이 열린다). 초대(Welcome)로 온 깨움은 방이 아직 없어 「새 메시지」로 뜬다. 방별 알림 끄기(음소거)는 릴레이가 대상에서 빼 준다. Google Play 서비스가 없는 기기(BOOX 등)는 토큰이 없어 알림이 오지 않는다(#338 비목표). 제조사 절전이 앱을 강제로 멈춘 상태면 FCM 이 깨우지 못할 수 있다 — 실기기 수용 시험(#338 §4 D)에서 확인한다.

## 디자인 — 「A 둘레」(2026-12-22, #1174)

모든 화면이 이 모양이다. 토큰의 정본은 [`docs/design/hande-tokens.json`](../../../docs/design/hande-tokens.json), 규칙은
[`HANDE-DESIGN-SYSTEM.md`](../../../docs/design/HANDE-DESIGN-SYSTEM.md) 맨 위의 「A 둘레」다.

- **색과 선**: `ui/theme/HandeTheme.kt`의 `HandeColors.Night`(밤, 기본) · `Day`(낮불 = e-ink · 강한 햇빛) · `Sun`(볕 = 밝은 곳 일반). 색 55개의 이름과 값은 정본 그대로이고, 웹 시험
  `web/hande/tests/app-tokens.test.mjs`가 색 · 선 굵기 · 반지름을 하나씩 대조한다. 화면은 `LocalHandeColors`의 역할 이름만 쓰고 색 값을 직접 적지 않는다(같은 시험이 막는다).
- **누르는 것**: 단추와 누르는 반응은 `ui/theme/HandeButtons.kt`다. 누르는 동안 면만 바뀌고 번지는 움직임이 없어 e-ink에 잔상이 남지 않는다. 꺼진 단추는 흐리게 하지 않고 점선 테두리와
  `disabledFg` 글자로 그린다.
- **대화방**: 뼈대와 동작(스크롤 · 키 · 방별 초안)은 `ui/Screens.kt`의 `RoomScreen`이고, 그리는 조각은 `ui/RoomHeader.kt`(머리와 띠) · `MessageRow.kt`(글 하나) · `RoomBubbles.kt`(말풍선의 면과 색) ·
  `Composer.kt`(입력줄) · `AgentReportCard.kt` · `AgentMarkdownView.kt`(보고서와 표) · `TurnCards.kt`(질문과 허락 카드) · `TurnDock.kt`(입력줄 위의 도크) · `AttachmentBubble.kt` · `LinkPreviewCard.kt`다.
  글마다 말풍선 · 보고서 · 카드 가운데 무엇으로 그릴지는 `core/MessageShape.kt`가 정한다(JVM 시험). 말풍선 안의 글자색과 안쪽 면은 놓인 면에 따라 `BubbleInk`가 한 벌로 준다.
- **시트**: 설정 · 내 기기 · 새 기기 승인 · 되돌릴 수 없는 일의 확인 · 글 선택은 보던 화면 위에 겹친다. 틀과 움직임은 `ui/SheetFrame.kt`(`HandeSheet`), 줄 · 카드 · 입력칸 같은 조각은
  `SheetKit.kt`, 내용은 `SettingsSheet.kt` · `DevicesSheet.kt` · `ConfirmSheet.kt` · `SelectTextSheet.kt`다. 시트마다 창(Dialog)이 하나라 뒤로 가기는 위에서부터 하나씩 닫고, 알림 한 줄은
  맨 위 시트에만 뜬다. 창을 화면 끝까지 펴는 설정은 `DialogWindow.kt`의 `SheetWindow`에 까닭과 함께 있다.
- **시작 화면**: 서버 → 이름 → 로그인 → 등록, 그리고 여는 중 · 열지 못함은 `ui/StartScreens.kt`다. 틀(단계 막대 · 제목과 한 줄 · 본문 · 맨 아래 단추)은 하나이고 줄 · 카드 · 입력칸은 `SheetKit.kt`의 것이다.
- **글자**(`HandeTheme.kt`의 `HandeTypography`): 자간은 모두 0이고 줄은 낱말 사이에서만 바꾼다(웹 `word-break: keep-all`, iOS와 같다). 이 줄바꿈을 모르는 옛 Android에서는 글자 사이에서도 바뀐다.
- **선 아이콘**: `ui/theme/HandeLineIcon.kt`. 모양은 웹 `icons.js`의 path 그대로이고 위 시험이 대조한다.
- **Material 3**: 글자 · 메뉴 · 화면 틀(`Scaffold`) · 목록의 알림줄 · 사진과 PDF 보기의 글자 단추는 M3 것을 쓰고, 색은 `HandeTheme`이 `colorScheme`으로 이어 준다.
- **앱이 뜨기 전의 창 바탕**(`res/values/styles.xml`)은 밤의 `bg`다. 정본에서 바뀌면 위 시험이 실패한다.
- **테마 고르기**: 설정 「화면」 → `Settings.theme`(`day` · `sun` · `auto`, 없으면 밤). 낮불 · 볕이면 `MainActivity`가 시스템 막대의 아이콘을 어둡게 바꾼다.

**장면 촬영** — 화면을 고치면 찍어 본다. 장면은 `app/src/androidTest/…/scenes/ShotScenes.kt`(지어낸 대화 · 이름, 서버에 붙지 않음)에 있고 57개다. 폰 크기 51개와 긴 화면 4개를 테마 셋으로,
그중 20개를 큰 글자로, 6개를 태블릿 크기로 찍는다. PR마다 CI 작업 `android-scenes`가 찍어 산출물 `hande-android-scenes`로 올린다. 시각 · 움직임 · 자판 · 상태 표시줄을 고정하므로 같은 코드면 같은 그림이 나온다.
PR 없이 찍을 때는 Actions에서 직접 돌리되 `bundle`을 끈다(켜면 출시용 번들까지 만든다).

```bash
# 켜 둔 에뮬레이터(Play 스토어가 없는 이미지)에서 직접 찍기. 먼저 위의 앱 빌드처럼 .so 를 만들어 둔다.
gradle :app:assembleDebug :app:assembleDebugAndroidTest
scripts/shoot-scenes.sh <그림을 둘 빈 폴더>
```

### 앞선 기록 — 디자인 1차 ~ 3차 (2026-10-31)

> 그때의 기록이다. 색 이름과 값, `HandeKit.kt`의 M3 단추 · 입력칸, `HandeIcons.kt` · `core/IconPaths`(2026-12-23에 지움), 화면마다 깔리던 「잉걸불」 배경처럼 지금과 다른 것은 위가 맞다.

**1차** — 색·타이포·반경의 정본은 [`docs/design/hande-tokens.json`](../../../docs/design/hande-tokens.json)(화면 규칙·용어표는 [`HANDE-DESIGN-SYSTEM.md`](../../../docs/design/HANDE-DESIGN-SYSTEM.md)) — `app/src/main/kotlin/.../ui/theme/HandeTheme.kt` 의 `HandeColors.Night`/`Day` 가 그 hex 값을 그대로 가지며(iOS `Hande.*`·웹 `styles.css` `:root` 와 같은 값), `HandeTheme` 가 `LocalHandeColors` 와 M3 `colorScheme`/`Typography`/`Shapes` 매핑을 함께 제공한다. **밤이 기본·고정**(시스템 라이트 모드를 따르지 않음), **낮불**(e-ink·밝은 곳)은 설정 → 「화면」에서 고르고 `Settings.theme`(`"day"`, 없으면 밤)에 남는다 — `MainActivity` 가 모드에 맞춰 `enableEdgeToEdge` 시스템 바 아이콘 색도 바꾼다. 화면의 말은 2026-12-22 부터 쉬운 말이다(대화방 · 에이전트 · 승인 담당 · 보내지 못함 — 정본은 웹 `strings.js`, 시험은 `StringsTest.plainTerminology`; 아래 2차-A · 3차-A 절의 「…」 에는 그때의 문구가 남아 있다). 화면: 목록 = 대화방(불 세기 불꽃 벡터 · 좌석 점 · 안 읽음 주황 점 · 닫힌 방 장작; 에이전트 배지는 오너 결정 #613/#540 으로 없음) · 대화 = 말풍선(면/불/파랑) + 알약 입력창. 에이전트 판정은 `core/AgentActors`(웹 `strings.js` `AGENT_ACTORS`·`agentNames` 와 같은 목록, JVM 테스트). 새 의존성 없음(아이콘은 `PathParser` 벡터, 글꼴은 시스템 — Pretendard 는 2차).

**2차-A(2026-10-31, `HANDE-DESIGN-SYSTEM.md` §A1~A6, iOS 전 화면의 Material 3 판)** — 공용 조각은 `ui/theme/HandeKit.kt`(진행 막대 · 입력 칸 · `HandeCard` · 「자세히」 접힘 · 주/보조/위험/크림 버튼 · 토스트), 지문 행은 `core/FingerprintRows`(64 hex → 「xxxx xxxx」 8행, iOS `FingerprintRows.make` 와 같은 규칙, JVM 테스트). 화면(`ui/Screens.kt`): **온보딩 4단계**(① 서버 찾기 — 워드마크·「회원가입이 없습니다」 선언 카드·모노 주소 칸·찾은 서버 카드 → ② 이름 → ③ 가족 로그인 — 크림 면 「Google 계정으로 로그인」 + 접힌 「직접 입력(운영자용)」 → ④ 이 기기 등록 — 지문 1열 8행 + 「운영자/다른 기기의 승인을 기다리는 중 · HH:mm까지」 + 「등록 정보 공유」; 기술값 403 은 화면에서 뺌) · **목록 빈 상태**(꺼진 장작 그림 + 「아직 피운 모닥불이 없습니다」) · **꺼진 자리**(입력창 자리를 장작 아이콘 안내 상자로 교체, 지난 말풍선 60%). Android 에 데이터가 없는 것(알림함·순서 편집·오프닝·로그아웃·서버 바꾸기·전송 상태 3종·타닥타닥·기기 폐기)은 넣지 않았다.

**3차-A(2026-10-31, Android Material 3 관용구 + Compose 인계 노트)** — 같은 토큰·문구·게이트에 Android 관용구만 입혔다: 투명 `TopAppBar`(64dp · 제목 왼쪽 · 뒤로/닫기는 `IconButton`) · 입력 칸 = M3 `OutlinedTextField`(`HandeOutlinedField`: 56dp · 반경 14 · 떠 있는 라벨 · 포커스 2dp 크림 · 오류 = `isError` + `supportingText` 주의 글자색) · 버튼 = M3 `Button`/`OutlinedButton`/`TextButton`(알약 = M3 기본 모양 · 높이 48 · 색은 `ButtonDefaults.*Colors` + `BorderStroke` 로 토큰; 위험 = Outlined + error 색, 크림 = `Button(containerColor = ink)` 52dp) · 목록 머리 = 큰 워드마크 + 설정 아이콘(TopAppBar 아님), **`ExtendedFloatingActionButton`**(56 · 반경 16 · 오른쪽 아래) — iOS 「불 피우기」의 짝이지만 Android 에는 방 만들기가 없어 기존 동작 **「참여 요청」**(로비 키 게시)을 단다(의도된 차이) · 설정 「화면」 = `SingleChoiceSegmentedButtonRow`(40dp, 선택 = ✓ + 불 22%) · 「이 기기 지우기」 확인 = **`AlertDialog`**(반경 28 `shapes.extraLarge` · `surfaceContainerHigh` · TextButton 「취소」/「지우기」 — 바텀시트 없음) · 등록되면 목록 + M3 **Snackbar** 「등록됐어요 — 불 곁으로 오세요」(허브의 `enrolledNow` 알림을 Snackbar 로 보인다) · 「등록 정보 공유」 = OutlinedButton + share · 정책 링크 행 = open_in_new → Custom Tabs. **ColorScheme 매핑**(디자이너 A4 질문에 「예」): `primary` = 불 · `secondary` = 사람(크림/먹) · `tertiary` = 에이전트 · `primaryContainer` = 잉걸불 #5A2C12 · `surface` = bgTop 그대로 두되 **`surfaceContainer` #202433(white 7% 합성) · `surfaceContainerHigh` #1C2136**(낮불 둘 다 흰색)으로 M3 Card/Dialog/Snackbar 가 배경에 묻히지 않게 · `outline`/`outlineVariant` = #FFBF78 40%/14%(낮불 먹) · `error`/`onError` = warn/불 위 글자(낮불 종이). Typography: displaySmall 32/600 · titleLarge 22/600 · bodyLarge 17/400(행간 24) · labelLarge 15/500 · bodySmall 13/400 + `HandeType.fingerprint`(모노 19 자간 .06em); Shapes small 10 · medium 16 · large 24 · extraLarge 28. **아이콘**(`ui/theme/HandeIcons.kt`): 2차-B 고유 세트 14종(불 세기 3 · 꺼진 자리 · 불지기 · 지문 · 기기 4 · 자리 · 초대 벨 · 순서 · 덮어 두기)을 `docs/design/icons/ui/*.svg` 의 `d` 그대로(`core/IconPaths`, JVM 테스트) `ImageVector.Builder` 로 만든다 — 역할색 채움은 토큰, `tint = Color.Unspecified` 로 그린다; Material Symbols 짝(뒤로·닫기·설정·더하기·보내기·공유·복사·열기)도 같은 방식의 선 글리프라 아이콘 라이브러리 의존 없음. **2차-B 낮불 세부**: 비활성은 투명도 대신 종이 면 + 회색 #8A8178 선·글자(원문 점선 — M3 `BorderStroke` 는 점선을 못 그려 실선 1.5) · 꺼진 자리 = 점선 1.5 회색 테두리 + 회색 글자(흐림 없음) · 안 읽음 = 먹 알약 「새 글」 + 이름 800 · 승인 표시 = 먹 채움 + 종이 ✓, 표시 행 #EFE9DC + 굵게 · 경고 상자 2px + 네모 표지 · 세그먼트 선택 = 먹 면 + 종이 글자 · 링크 = 밑줄 600 · 토스트/Snackbar = 먹 면 + 종이 글자. 눌림 색(`HandeColors.pressed`)은 M3 리플이 대신하고, 전송 상태 말풍선은 `MessageUi` 에 상태가 없어 그리지 않는다.

## B2 결정 — 메시지 저장소 · 가족 로그인 (2026-10-20)

**저장소 = 프레임워크 SQLite(`core/MessageDb`, `SQLiteOpenHelper`) + iOS 동결 DDL v1 공유.** #338 §2 의 Room·"Rust 우선 검토(rusqlite)" 는 채택하지 않았다:
- Room 은 KSP 플러그인 + annotation processor + 런타임 3 의존이 붙는다. 표는 2개(`rooms`·`messages`)고 쿼리는 4종 — iOS `FileSQLiteStore` 가 sqlite3 C API 로 **의존 0** 을 지킨 것과 같은 선택이 맞다(#177 원칙 5).
- rusqlite 는 메시지 저장을 코어로 옮기는 뜻인데 HOST-CONTRACT §1 이 메시지 저장·표시를 **호스트 몫** 으로 두었고 iOS 가 이미 Swift 에서 구현했다. 코어에 넣어도 공유되는 코드가 없고, 3 ABI 에 SQLite 를 추가로 컴파일해 `.so` 가 커진다.
- 스키마는 iOS `MessageRecord.swift` 의 DDL v1 을 **글자 그대로**(`core/MessageSchema.kt`) — 두 플랫폼의 `messages.db` 모양이 같다. CI `scripts/check-ddl-sync.sh` 가 드리프트를 막는다. Android 는 `rooms`·`messages` 만 쓴다(`outbox`·`cursors` 는 Rust 코어가 `<room>.sync` 에 가진다 — 빈 표로 둔다).
- 보호: 앱 전용 디렉터리(Android 파일 기반 암호화) + `allowBackup=false`. 살아 있는 SQLite 파일은 통째로 봉인할 수 없다 → #338 §2 "SQLCipher 불요 — 파일 레벨 암호화", iOS `messages.db` 의 Data Protection 과 같은 수준. **MLS 상태·로비 슬롯·세션 값은 그대로 Keystore 봉인**(`FileRoomStore`/`FileLobbyStore`/`Settings`).
- 이관: 첫 실행 때 B1 임시 저장(`<room>.messages`, 봉인 JSONL)을 `messages.db` 로 옮기고 파일을 지운다(`MessageDb.migrateLegacy`). 시각은 알 수 없어 옮긴 순간.
- 읽기(#1024): 화면은 방마다 **최근 글 창**만 읽는다(`core/MessageWindow` — 처음 100개, 대화 맨 위 「이전 글 더 보기」로 100개씩 넓힘 · 넓힌 방은 한 번에 하나). 방 목록은 틱 · 읽음 · 보내기마다 모든 방에 대해 다시 만들어지므로, 방의 글 전부를 읽으면 글이 쌓인 기기에서 자바 힙 한도를 넘는다(OutOfMemoryError). 마지막 seq 와 보낸 이 목록(방 표지 · 자리 점)은 SQL 로 따로 구하고, 바뀌지 않은 방은 다시 읽지 않는다(`MessageDb.tail` 의 방별 캐시 — 그 방에 글이 들어올 때 버린다). 한계: 가장 최근 질문이 창 밖이면 목록의 「답변 필요」에서 빠지고, `#번호` 알림 이동 · 사진 넘기기는 읽어 온 글 안에서만 된다.
- 내 글 판정은 읽을 때 actor 비교(`MessageSchema.isMine`) — 같은 사람의 다른 기기 글도 내 글(오너 결정 2026-10-20, iOS `isMine` 과 동일).
- `received_at` 은 복호화한 순간이다. 코어 `RoomObserver.application` 이 릴레이 `created_at` 을 주지 않는다 — iOS #405 와 맞추려면 FFI 에 시각 필드를 더한다(C 단계 후보).

**가족 로그인 = iOS §12-C A 와 같은 프로토콜.** `core/AppLogin`(순수 로직, iOS `AppLogin.swift` 1:1 — `makeState`·`loginUrl`·`tokenFromCallback`·`formFields`·`isJwtShaped`, JVM 테스트 10) + `core/LoginLauncher`(Custom Tabs) + `MainActivity`(`singleTask`, `hande://auth` intent-filter → `onNewIntent` → `DeviceHub.completeLogin`). 릴레이 `server/applogin.go` 의 고정 콜백 `hande://auth#jwt=…&state=…` 를 그대로 받는다 — 릴레이 변경 없음. `state` 는 `Settings.pendingLoginState`(공개 난수)에 두어 브라우저가 열린 동안 프로세스가 죽어도 검증한다. 세션 값 붙여넣기는 운영자용으로 접어 둔다(iOS LoginView 와 같은 구성).
- 알려진 한계(iOS 와 같음): 커스텀 스킴은 다른 앱도 등록할 수 있다. 토큰은 fragment·state 검증으로 보호되지만, 더 강하게 하려면 App Links(`https://` 콜백 + `assetlinks.json`)로 바꾼다 — 릴레이 `appLoginCallback` 과 함께 바꾸는 조정 변경(E 단계 후보).

## 기기 수준 호출(3c) — `MlsLobby`

방 밖의 일은 기기 하나에 하나인 `MlsLobby`([`../HOST-CONTRACT.md` §2b](../HOST-CONTRACT.md)) 가 맡는다: 로비 key package 보충(`replenish(8)` — 시작·포그라운드·방 참여 뒤; 아직 참여하지 않은 Welcome 이 쓸 수 있는 소비분의 비밀은 지우지 않는다, #616), 로비 Welcome 발견(`welcomes()` → `MlsRoom.adopt(identity, room, lobby.seedState(), seq - 1, …)`; 아는 방이어도 Welcome 을 지나가고 참여하지 못했으면 지금의 로비 상태로 한 번 더(Welcome 하나에 한 번 — 해 본 seq 는 설정 `welcome_retried` 에 저장) — `core/WelcomeAdopt`, #616), 방 목록(`rooms()`), 푸시 등록(`registerPush(token, "com.seoyoon_family.familychat")`), 회수(`withdraw()`). **방은 전부 `MlsRoom.adopt(…, lobby.seedState(), 0, …)` 로 만든다** — 그래야 서명키가 하나다(`MlsRoom(identity, …)` 생성자는 새 키를 만드는 테스트 대역용). 영속은 `FileLobbyStore`.

## 기기 셀프서비스(#574 PR 4) — 후속 반영 · 남은 것
- **대기 Welcome 영속**(#574 후속): `MlsRoom.invite` 의 Welcome(commit 은 올렸는데 echo 가 같은 페이지에 없던 `Posted`, 또는 Welcome POST 가 끊긴 경우)은 코어가 `RoomSyncState.pendingInvite{commitSeq, targets, welcome}` 로 **commit 게시 전에** 영속한다 — `FileRoomStore` 는 `<room>.sync` 에 선택 키 세 개(`pendingCommitSeq`·`pendingTargets`·`pendingWelcome` base64)로 적는다(키가 선택적이라 형식 번호 없음·옛 파일 호환; Welcome 은 릴레이에 평문으로 올라가는 와이어 바이트라 `state` 처럼 봉인하지 않는다). 재시작한 `poll` 이 echo 를 merge 하면 올리고, commit 이 merge 없이 사라졌으면(릴레이에 닿지 않은 commit 을 외부 commit 이 지움·merge 거부) `WelcomeDropped` 로 버린다 → 허브가 그 대상을 초대 대기열에 되돌린다(`requeueSiblingInvite`). 게이트: `ios-ffi/tests/room_host.rs`(세 국면) · JVM 왕복 ⑦.
- **「무시」 영속**(#574 후속): 무시한 후보는 `Settings.dismissedCandidates`(`SelfService.encodeDismissals`, 줄마다 `deviceId|createdAt`)에 적어 프로세스가 다시 떠도 숨긴다. 키는 기기 ID(새 기기는 5분마다 같은 ID 로 재게시하고 릴레이가 `created_at` 을 갱신하므로), 항목은 무시한 후보의 `created_at` + 후보 TTL(10분)에 만료 — 그 뒤 같은 ID 가 또 올라오면 다시 보인다. JVM 테스트 `SelfServiceTest.dismissalsPersistByDeviceIdAndExpireWithTheCandidateTtl`.
- **409 `device_exists` 뒤 「지우고 새로 시작」**(#574 후속): 등록 대기 화면의 ID_TAKEN 상태에 버튼 — 설정 화면의 「이 기기 지우기」(#584, iOS §9-5 상당)와 같은 확인 시트(`WipeSheet`)·같은 `DeviceHub.wipeDevice` → 처음 설정, 새 기기 ID.
- **등록 전 「이름 다시 입력」**(#1031 B, 웹 #1021·#1023 · iOS 와 같은 판정): 이 기기 ID 가 체인에 오른 적이 없다고 `/v2/me` 로 확인될 때만(`SelfService.canRechooseActor` — revision 이 있고 내 기기 목록이 비지 않고 이 기기 기록이 없고 ID_TAKEN 이 아님, 등록 틱마다 `HubUi.rechoose`) 일반 등록 대기 화면에 링크 → `RechooseSheet` → `DeviceHub.rechooseActor`: `/v2/me` 를 다시 받아 판정, 맞으면 「이 기기 지우기」와 같은 로컬 정리(`discardDeviceLocked`)에 설정은 기기에 묶인 값만 지운다(`Settings.forgetDevice` — 서버·봉인된 세션 값·화면 설정은 `RechoosePrefs.KEEP` 으로 남기고 Keystore 봉인 키도 남긴다) → 처음 설정의 ② 이름부터(서버는 그대로), 이름을 고르면 새 ID 로 다시 시작. 체인에 오른 기기·409·옛 릴레이에서는 링크가 없다. JVM 테스트 `SelfServiceTest.canRechooseActorOnlyWhenTheChainHasNoRecordOfThisDevice` · `RechoosePrefsTest`.
- 승인 화면의 지문 비교는 사람의 눈(두 화면을 나란히) — QR 교차 확인은 범위 밖.

## Google Play 출시 (#584 — 조직 계정, 오너 결정 2026-10-29)

코드 쪽 준비는 이 절의 ①~⑤(PR 「Play 출시 준비」). 콘솔·정책·심사 준비(데모 서버·App access·콘텐츠 등급·D-U-N-S 재사용)는 #584 PR 4.

### ① SDK 36 · Android 16 동작 변경
- `compileSdk`/`targetSdk` **36**(신규 앱 요건; 기존 앱은 2026-08-31 이후 35+). AGP `8.10.1`(API 36 지원 첫 안정 계열, 최소 Gradle 8.11.1 = CI 핀 그대로, Build Tools 35.0.0 — 러너 내장). KGP 2.1.20 유지(의존성 표의 이유).
- **edge-to-edge 강제**(35 에서 선택 해제 가능했던 것이 36 에서 불가): 목록과 대화는 Material3 `Scaffold`(인셋 처리)이고, `adjustResize` 가 더는 키보드에 맞춰 줄이지 않으므로 대화에 `imePadding` 을 넣었다. 시작 화면(처음 설정·로그인·등록·여는 중·오류)은 시스템 막대와 키보드를 함께 비키는 `safeDrawingPadding`.
- **predictive back 기본 켜짐**(`enableOnBackInvokedCallback` 기본 true): 떠 있는 시트를 위에서부터 하나씩, 그다음 대화를 닫는다(전에는 어느 화면에서든 뒤로가기 = 앱 종료).
- **16 KB 페이지**(targetSdk 35+ 앱, 2025-11-01 이후 제출): 64비트 `.so` 의 LOAD 정렬 16 KB. `../ios-ffi/build-android.sh` 가 `-Wl,-z,max-page-size=16384` 를 명시하고 `llvm-readelf` 로 검증(`build-report.txt` 의 `16 KB page alignment: ok`, CI 수용 기준). JNA 의 `libjnidispatch.so`(5.17.0 aar, sha256 `4dbeffff…cf38`)도 arm64-v8a·x86_64·armeabi-v7a 모두 LOAD Align 0x4000(2026-10-29 `readelf` 확인) — CI 번들 job 이 AAB 안의 64비트 `.so` 전부를 다시 검사한다. 압축 없이 패키징(`useLegacyPackaging = false`).
- 대형 화면 방향·크기 제한 무시(36): 이 앱은 방향을 고정하지 않아 해당 없음. 권한은 `INTERNET` 과 `POST_NOTIFICATIONS`(#904 D — Android 13+ 에서 한 번 묻는다)이고, FCM 라이브러리가 매니페스트 병합으로 `WAKE_LOCK`·`ACCESS_NETWORK_STATE`·`com.google.android.c2dm.permission.RECEIVE` 를 더한다. 개인정보처리방침(`docs/hande/privacy.md`, 2026-12-17 시행 개정)과 Play 「데이터 보안」 입력표(`docs/hande/play-data-safety.md`)에 알림·FCM 을 반영했다 — 알림이 든 빌드를 올릴 때 콘솔 양식을 다시 열어 확인한다.

### ② 릴리스 서명 — 업로드 키(Play App Signing)
- `app/build.gradle.kts` 의 release `signingConfig` 는 네 값(Gradle 속성 `-P` 또는 환경 변수)이 **전부** 있을 때만 만들어진다: `HANDE_UPLOAD_KEYSTORE`(키스토어 경로) · `HANDE_UPLOAD_KEYSTORE_PASSWORD` · `HANDE_UPLOAD_KEY_ALIAS` · `HANDE_UPLOAD_KEY_PASSWORD`. 전부 없으면 **미서명** 번들(빌드는 성공 — Play Console 이 거부), 일부만 있으면 설정 오류로 멈춘다. 디버그 키스토어 경로를 주면 거부한다. release 는 어떤 경우에도 `app/debug.keystore` 로 서명하지 않는다.
- 업로드 키 만들기(오너, 레포 밖 — 비밀 저장 위치만 Wiki 에 적는다). 키스토어는 PKCS12, 유효기간 ≥ 25년(Play 요건 2033-10-22 이후 만료):
  ```bash
  keytool -genkeypair -v -storetype PKCS12 -keystore hande-upload.keystore -alias hande-upload \
    -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=hande upload, O=<법인명>, C=KR"
  base64 -w0 hande-upload.keystore > hande-upload.keystore.b64     # → GitHub secret HANDE_UPLOAD_KEYSTORE_B64
  keytool -list -v -keystore hande-upload.keystore | grep SHA256    # 지문(비밀 아님) — Play Console 「업로드 키 인증서」와 대조
  ```
  위 `SHA256:` 지문(공개값)을 저장소 **variable `HANDE_UPLOAD_CERT_SHA256`** 에 넣는다(`AA:BB:…` 그대로 또는 소문자 hex) — CI 번들 job 이 AAB 서명자를 이 값과 정확히 비교한다(④). **순서: variable 먼저, secrets 4개는 그다음** — secrets 만 있고 variable 이 없으면 번들 job 이 실패한다. PKCS12 는 키 비밀번호가 저장소 비밀번호와 같다(`HANDE_UPLOAD_KEY_PASSWORD` = `HANDE_UPLOAD_KEYSTORE_PASSWORD` 와 같은 값).
  Play App Signing 에서 **앱 서명 키는 Google 이 생성·보관**(기본) 하고 이 키는 업로드 전용이다. 업로드 키를 잃으면 Play Console 에서 재설정 요청(새 키 인증서 업로드).
- `isMinifyEnabled = false` 유지: uniffi 바인딩이 JNA 로 심벌을 이름으로 찾고 JNA 자체가 리플렉션 기반이라 R8 keep 규칙을 실기기에서 검증하기 전에는 켜지 않는다(규칙 초안은 `app/build.gradle.kts` 주석).

### ③ 버전 관리
- `versionCode` = `-PversionCode=`(기본 1), `versionName` = `-PversionName=`(기본 `0.1.0`). CI 번들 job 은 **`versionCode = github.run_number`**(이 워크플로가 유일한 출처라 단조 증가; 디버그 APK job 은 기본값이라 실기기 `adb install -r` 호환이 그대로다) 와 `workflow_dispatch` 입력 `version_name`(비우면 Gradle 기본). Play 에 올릴 번들은 **`workflow_dispatch` 로 `version_name` 을 적어 만든다**(예: `0.2.0`); PR 의 자동 번들(`0.1.0 (run_number)`)은 검증용.
- `versionName` 은 릴레이 `/.well-known/hande` 의 `min_app.android` 와 비교된다(#584 PR 3) — 서버가 최소 버전을 올리면 그보다 낮은 앱은 「앱이 오래됨」. 설정 화면에 `앱 버전 <name> (<code>)` 가 보인다.

### ④ CI — `android-bundle` job
- 입력: job 1 의 FFI 아티팩트. 비밀 `HANDE_UPLOAD_KEYSTORE_B64`(base64 키스토어) 가 있으면 러너 `$RUNNER_TEMP` 에 0600 으로 풀고(값은 찍지 않는다) `HANDE_UPLOAD_KEYSTORE_PASSWORD`·`HANDE_UPLOAD_KEY_ALIAS`·`HANDE_UPLOAD_KEY_PASSWORD` 와 함께 Gradle 에 넘긴다. 없으면(포크 PR 포함) `::notice` 와 함께 미서명 번들.
- 검증(bundletool 없이): `app-release.aab` 존재 · `base/lib/{arm64-v8a,armeabi-v7a,x86_64}/libfamily_mls_ios_ffi.so` 3개 · `libjnidispatch.so` · 서명했으면 `jarsigner -verify`(종료 코드 0 + `jar verified` · 「서명 밖 항목」 경고 없음) + 서명자 SHA-256 ≠ `DEBUG_SIGNER_SHA256` + 서명자 SHA-256 = variable `HANDE_UPLOAD_CERT_SHA256`, 미서명이면 `META-INF/*.{RSA,SF}` 없음. 아티팩트 `hande-android-bundle-<sha>`(14일).
  - `-strict` 를 쓰지 않는 이유: Play 업로드 키는 자체 서명 인증서가 정상인데 strict 는 「PKIX 경로 없음·자체 서명」을 오류로 올려, 서명이 유효해도 `jar verified, with signer errors.` 로 끝난다(#584 코멘트 2026-10-30). 신뢰 체인 대신 **지문 고정**으로 신원을 확인한다 — 엉뚱한 키로 서명된 번들은 지문 불일치로 실패한다.
- 변수(repo **variables**): `HANDE_UPLOAD_CERT_SHA256` — 업로드 인증서 SHA-256 지문(공개값). **서명 번들에는 필수**(없으면 번들 job 실패), 미서명 번들에서는 읽지 않는다. 업로드 키를 바꾸면 함께 바꾼다. (선택) `HANDE_PRIVACY_URL`·`HANDE_DELETE_URL` — 정책 페이지 주소를 바꿀 때(기본은 아래 ⑤).

### ⑤ 앱 안 정책 링크 · 계정 삭제(Play 정책)
- 설정 화면(목록·등록 대기·로그인·오류 화면의 「설정」) 과 처음 설정 화면에 **개인정보처리방침**·**계정 및 데이터 삭제** 링크. 주소는 `BuildConfig.PRIVACY_URL`/`DELETE_ACCOUNT_URL` — 기본 `https://jinwon-int.github.io/family-messenger/hande/privacy` · `…/hande/delete-account`(https 만). 게시는 `.github/workflows/pages.yml`(#584 PR 4: main 의 `docs/hande/**` 변경 → pandoc → `_site/hande/<이름>/index.html` → GitHub Pages, Source = GitHub Actions)이 `https://jinwon-int.github.io/family-messenger/hande/privacy/` · `…/hande/delete-account/`(끝 `/`) 에 올린다 — 기본값의 끝 `/` 없는 경로는 Pages 가 **301** 로 `…/privacy/` 에 보내므로 같은 페이지가 열린다(스토어 콘솔에는 끝 `/` 붙은 정식 주소). **Pages 는 저장소 설정에서 켜야 한다**(`gh api repos/jinwon-int/family-messenger/pages` → 404, 2026-10-29; 오너 항목 `docs/hande/release-checklist.md` 0-1). 주소를 바꾸면 변수 `HANDE_PRIVACY_URL`/`HANDE_DELETE_URL` 과 콘솔 값을 함께. 문서: [`docs/hande/privacy.md`](../../../docs/hande/privacy.md) · [`docs/hande/delete-account.md`](../../../docs/hande/delete-account.md) · Data safety 입력표 [`docs/hande/play-data-safety.md`](../../../docs/hande/play-data-safety.md) · 심사 준비 [`docs/hande/app-store-review.md`](../../../docs/hande/app-store-review.md) · 데모 서버 [`docs/hande/demo-server.md`](../../../docs/hande/demo-server.md) · 체크리스트 [`docs/hande/release-checklist.md`](../../../docs/hande/release-checklist.md).
- **계정 삭제 경로(정직한 정의)**: 한데의 「계정」 = 가족 운영자가 허용한 Google 계정(CF Access 신원 `subject`) + 릴레이 기기 정책 체인의 기기 기록. 앱이 지울 수 있는 것은 **이 기기의 자료**(설정 → 「이 기기 지우기」 → 확인: `files/mls` 봉인 상태·로비 슬롯 · `messages.db` · SharedPreferences(세션 값·기기 ID 접미) · Keystore 봉인 키 → 처음 설정, 새 기기 ID). 서버 쪽 기기 기록 폐기(E3 `revoke`)·대화방 데이터 삭제·Access 허용 목록 제외는 앱 권한 밖이라 **웹 링크의 절차로 운영자에게 요청**한다 — 앱 안 문구와 문서가 같은 말을 한다.

### 체크리스트 (코드 밖 — 오너·PR 4)
1. Play Console 조직 계정($25) — D-U-N-S 는 Apple 가입 때 번호 재사용, 결제 프로필 법인명·주소를 D&B 와 일치.
2. 업로드 키 생성(②) → variable `HANDE_UPLOAD_CERT_SHA256`(공개 지문) → GitHub secrets 4개(`HANDE_UPLOAD_KEYSTORE_B64`·`HANDE_UPLOAD_KEYSTORE_PASSWORD`·`HANDE_UPLOAD_KEY_ALIAS`·`HANDE_UPLOAD_KEY_PASSWORD`) → `workflow_dispatch`(version_name) → 서명된 `app-release.aab` 아티팩트 → 내부 테스트 트랙 업로드 → Play App Signing 등록.
3. 정책 페이지 게시: 오너가 Settings → Pages → Source **GitHub Actions** 를 켜면 `pages.yml` 이 `docs/hande` 를 올린다 → 콘솔 「개인정보처리방침 URL」·「계정 삭제 URL」 에 `…/hande/privacy/`·`…/hande/delete-account/`(다른 호스트로 바꾸면 변수 `HANDE_PRIVACY_URL`/`HANDE_DELETE_URL` 도 함께).
4. App content: Data safety(`play-data-safety.md`) · 콘텐츠 등급(IARC) · 광고 없음 · App access(심사용 데모 서버·계정 — `docs/hande/demo-server.md`, iOS 와 공용) · 건강/금융 해당 없음 · 뉴스 앱 아님. 전체 순서·역할은 `docs/hande/release-checklist.md` B절.
5. 내부 테스트 → (조직 계정이라 비공개 테스트 12명×14일 면제) → production 신청.

## 다음
C(UI: 방 목록·대화 다듬기·첨부 ≤256 KiB·정지 표시) · D(FCM — 코드는 들어왔다(위 「알림」), 남은 것: 릴레이 배포·서비스 계정·빌드에 Firebase 설정 넣기·실기기 수용 시험) · E(Play 내부 테스트 트랙 — 위 체크리스트).
