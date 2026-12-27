# 한데(코드명 FamilyChat) iOS (독자 E2EE) — 앱 트리 (#271)

| 디렉터리 | 역할 | 소유 |
|---|---|---|
| `FamilyMLSCore/` | 순수 Swift 계약 층(프로토콜·와이어 타입·참조 구현·계약 테스트). Linux `swift test` | 계약: CONTRACTS.md PR · 구현: L1(`Store/File*`) · L3(`Relay/URLSession*`, `Sync/`, `Policy/`) |
| `FamilyChat/` | 앱 타깃: `AppModel` 상태기계(starting→needsServer→needsActor→needsLogin→needsEnrollment→ready⇄halted), 화면(§9), `FfiEngine`(xcframework 어댑터) | 파이널라이저 |
| `FamilyChatTests/` | 시뮬레이터 XCTest: 상태기계(가짜 엔진) + Rust 파사드 2기기 E2EE 왕복 + 장면 촬영(`SceneShotsTests` · `Scenes/`, CI `scenes` 줄이 PNG를 산출물로 올린다) | 파이널라이저 |
| `project.yml` | XcodeGen 정의(생성물 커밋 금지) | 파이널라이저 |

```bash
../ios-ffi/build-xcframework.sh
brew install xcodegen && xcodegen generate
xcodebuild -project FamilyChat.xcodeproj -scheme FamilyChat \
  -destination 'platform=iOS Simulator,name=<iPhone>' CODE_SIGNING_ALLOWED=NO test
```

디자인 「A 둘레」(2026-12-22, #1174 — 모든 화면이 이 모양이다): 토큰 정본 `docs/design/hande-tokens.json` ·
규칙 `docs/design/HANDE-DESIGN-SYSTEM.md`. `Views/Theme.swift` — `HandePalette.night/.day/.sun`(밤 = 기본, 낮불 = e-ink·강한 햇빛, 볕 = 밝은 곳 일반,
설정 「화면」, `UserDefaults` `hande.theme`). 색 55개의 이름과 값은 정본 그대로이고, 웹 시험 `web/hande/tests/app-tokens.test.mjs` 가 하나씩 대조한다.
뷰는 `@Environment(\.hande)` 로 받고 색 값을 직접 적지 않는다. 단추의 기본 · 눌림 · 꺼짐은 `HandePalette.buttonFace`(주 · 보내기 · 둘째 · 위험)에 있다.
사람과 에이전트는 `SeatDot`(사람 ● / 에이전트 ● · 낮불 ◆)이 가른다. 선 아이콘은 `Views/HandeLineIcon.swift`, 방 앞의 둘레 표지 「불씨」(에이전트의 지금 상태, #1233)는 `Views/RoomRingMark.swift` 다
(path 는 웹 `icons.js` 그대로이고 위 시험이 대조한다. Core `SVGPathData` 가 호 `A/a` · 매끈한 3차 `S/s` 를 베지어로 읽는다).
용어는 2026-12-22 부터 쉬운 말이다(대화방 · 에이전트 · 새 대화방 · 입력 중 · 새 메시지 — 정본은 웹 `strings.js`). 모닥불 말은 오프닝 · 빈 목록 · 온보딩에만 남는다.

새 기기 셀프서비스(#574 PR 3, 2026-10-29): 등록 대기 화면이 후보를 릴레이 우편함에 올리고(`AppModel.enrollment`), 같은 계정의 다른 기기가
🔔 알림 → 「새 기기 승인」에서 지문을 비교해 승인하면(`sign_approval`, `Views/DevicesView.swift`) 그 기기가 참여한 대화방에 자동 초대된다
(형제 기기가 보낸 로비 Welcome 은 가족 기기도 자동 수락). 설정 → 「내 기기」가 체인의 내 기기와 승인 담당(registrar) 지정/해제(`sign_roles`)를
보인다. 판정은 `FamilyMLSCore/Sync/SelfService.swift`(웹 `self-service.js` 와 동일), 와이어는 CONTRACTS.md §2.3.

이름을 잘못 넣었을 때(#1031 B, 웹 #1021·#1023과 같은 설계): 「이 기기 지우기」는 이름(actor)을 남기고 새 기기 ID 만 만든다(`wipeDevice` ②).
그래서 등록 대기 화면에 **「이름 다시 입력」**을 둔다 — 이 기기 ID 가 체인에 오른 적이 없다고 `/v2/me` 로 확인될 때만(`SelfService.canRechooseActor`:
`devices` 가 있고 이 기기 기록이 없고 409 `idTaken` 이 아님). 누르면 확인 창 → `/v2/me` 를 다시 받아 판정 → 「이 기기 지우기」와 같은 정리에 더해
이름까지 지우고 이름 화면으로(`AppModel.rechooseActor`). 로그인 세션은 남겨 이름을 고르면 바로 등록 화면이 된다. 체인에 오른 기기·폐기·409·
`devices` 를 주지 않는 옛 릴레이에서는 링크가 없다.

## 온보딩 — 서버 선택(#584 PR 2, 2026-10-29)

한데 iOS 는 App Store 공개 앱을 전제로 한다(Element 의 홈서버 선택과 같은 구조). 릴레이 주소는 더 이상 빌드 시점 상수가 아니다.

1. **첫 화면 `ServerSelectView`**(`AppModel.Phase.needsServer`): 도메인(`example.com`)이나 https 주소를 입력 → 「서버 찾기」 →
   `https://<host>/.well-known/hande` → `https://hande.<host>/.well-known/hande` → (없으면) 입력 주소를 릴레이로 → `GET /v2/health` 확인
   (`FamilyMLSCore/Relay/ServerDiscovery.swift`, CONTRACTS.md §2.5) → 서버 이름·주소 확인 → 「이 서버로 계속」 → 기존 흐름(사용자 이름 → Google 로그인 → 등록).
   웹 설정 화면의 `hande://server?url=…` 링크를 붙여넣거나 열어도 된다. QR 스캔은 카메라 권한(`NSCameraUsageDescription`)이 아직 없어 후속.
   오류: 못 찾음 · 릴레이 응답 없음 · 앱이 너무 오래됨(`min_app.ios`) · http 거부.
2. **저장**: 선택은 App Group UserDefaults `hande.server`(JSON) — NSE 도 같은 값을 읽는다(`ServerStore.resolve`, App Group → Info.plist 폴백).
3. **서버별 네임스페이스 `ServerScope`**(`Sync/ServerScope.swift`): 서버마다 `servers/<id>/` 디렉터리(MLS 상태·messages.db), 기기 ID·사용자 이름·푸시 기록·읽음 위치·방 순서의 defaults 키, Keychain 자격증명 account 가 따로다 — 서버를 바꿔도 데이터가 섞이지 않는다. 봉인 키만 공용(파일 보호 키).
4. **설정 → 서버**: 현재 서버(이름·주소·찾은 방법) + 「서버 바꾸기」 — 로그아웃(푸시 DELETE·이 스코프의 자격증명 삭제) 뒤 서버 선택 화면. 이 서버의 로컬 데이터는 그 스코프에 남고, 새 서버는 빈 스코프(새 기기)로 시작한다. 로그인·이름 화면에도 「다른 서버 선택」이 있다.
5. **`FC_RELAY_URL` 은 기본값**(project.yml): 값이 있으면(가족 TestFlight — 릴리스 워크플로가 `vars.FC_RELAY_URL` 로 채운다) 저장된 선택이 없을 때 그 서버를 그대로 쓰고(첫 화면 생략, `discoveredVia: .buildDefault`) 서버 선택 화면에 미리 채운다. **App Store 빌드는 비워 둔다** — `native-mls-ios-release.yml` 의 `workflow_dispatch` 입력 **`distribution`**(PR 4): `testflight-family`(기본, `vars.FC_RELAY_URL` 을 넣는 지금까지의 가족 빌드) / `appstore-public`(`FC_RELAY_URL=""` 로 archive → Info.plist `FamilyChatRelayURL` 빈 문자열 → `Bundle.familyChatValue` 가 nil → `ServerStore.resolve(.unset, defaultURL: nil)` = nil → 첫 화면이 서버 선택). 서명·버전·업로드·environment `testflight` 승인은 같고, 아카이브 검증 단계가 앱·NSE Info.plist 의 `FamilyChatRelayURL` 이 배포 종류와 맞는지(공개 = 빈 값)와 Privacy manifest 두 개가 번들 루트에 있는지 확인한다.
6. **옛 설치 이관**(`Sync/LegacyScopeMigration.swift`): 업데이트 뒤 첫 실행에 저장된 선택이 없고 기본값이 있으면 스코프 없는 자리의 `mls/`·`messages.db*`·기기 ID·사용자 이름·푸시 기록·읽음 위치·방 순서·Keychain `v1` 자격증명을 기본 서버 스코프로 한 번 옮기고 `hande.server` 에 기본 서버를 적는다. 가족 기기는 화면 변화 없이 그대로 이어진다(재로그인 불필요). 그 사이 NSE 가 먼저 깨면 스코프 디렉터리가 없어 대체 알림만 보인다(앱을 한 번 열면 끝).

테스트: `FamilyMLSCoreTests/ServerDiscoveryTests`(순수, Linux) · `FamilyChatTests/ServerScopeTests`(저장·스코프·이관, Linux 스모크에도 복사) ·
`AppModelTests`(needsServer / 기본값 / 탐색·선택 / 서버 바꾸기 / reopen).

## App Store 준비(#584 PR 4, 2026-10-29) — Privacy manifest · 온보딩 문구 · 정책 링크

App Store Connect 쪽 답(App Privacy·심사 노트·수출 규정)은 [`docs/hande/app-store-review.md`](../../../docs/hande/app-store-review.md), 체크리스트는 [`release-checklist.md`](../../../docs/hande/release-checklist.md)(A-2·A-7·A-8 가 이 절).

1. **Privacy manifest** — `FamilyChat/PrivacyInfo.xcprivacy`(앱)·`FamilyChatNSE/PrivacyInfo.xcprivacy`(알림 확장)·`FamilyChatShare/PrivacyInfo.xcprivacy`(공유 확장, #643 → #669 2단계부터 NSE 와 같은 선언 — 직접 송신, 아래 「공유 확장」). 세 파일은 각 타깃의 소스 그룹 안에 있어 xcodegen 이 Resources 로 넣는다(알 수 없는 확장자의 기본 build phase; 별도 항목으로 또 적으면 중복). `NSPrivacyTracking = false`, 추적 도메인 없음.
   - **수집 유형**(앱): `app-store-review.md` §1-1 표 그대로 — Email Address(CF Access subject) · Name(actor) · User ID(체인의 기기 기록) · Device ID(앱이 만든 기기 ID + APNs 토큰) · Other User Content(대화방 이름·참여 목록·읽음 위치·발신 시각), 모두 Linked=예 · Tracking=아니오 · App Functionality. 메시지 내용(Emails or Text Messages)은 E2EE 라 신고하지 않는다(§1-1 ⓐ 오너 결정; 보수적으로 가려면 두 파일과 ASC 라벨을 함께 바꾼다). NSE 는 릴레이에서 읽기만 하므로 그 요청이 싣는 User ID · Device ID 만.
   - **Required Reason API** — 코드 grep(2026-10-29, Swift 앱·NSE·FamilyMLSCore 소스 + 정적 링크되는 Rust 크레이트)으로 확인한 범주만 적는다. 바꾸면 `FamilyChatTests/PrivacyManifestTests` 의 기대값도 함께.

     | 범주 | 사유 | 근거(코드) |
     |---|---|---|
     | `NSPrivacyAccessedAPICategoryUserDefaults` | `CA92.1`(앱 전용 `.standard`) + `1C8F.1`(앱·NSE 가 공유하는 App Group suite) | `Sync/SharedStorage.swift`(`UserDefaults(suiteName:)`·`.standard` 1회 이관) · `Sync/ServerStore.swift`(`hande.server`) · `Sync/ServerScope.swift`(`ScopedDefaults`) · `Sync/LocalPrefs.swift` · `Engine/DeviceIdentity.swift` · `Push/PushRegistrar.swift`(`UserDefaultsPushRecordStore`) · Core `Sync/SelfService.swift`(`UserDefaultsSiblingQueueStore`) |
     | `NSPrivacyAccessedAPICategoryFileTimestamp` | `C617.1`(앱 컨테이너·App Group 컨테이너 안 파일의 메타데이터) | Swift 소스에는 없다(`FileManager.attributesOfItem` 은 Core 테스트에만). 정적 링크되는 Rust 라이브러리 `FamilyMLS.xcframework` 가 `stat`/`fstat` 를 참조한다 — `host-core/src/api.rs` `Access::File` 의 `std::fs::read_to_string`(iOS 는 `Access::Static/None` 만 만들지만 같은 함수에 컴파일된다)과 Rust std 의 panic 백트레이스 심볼화(dSYM `File::metadata`). 접근 대상은 전부 앱 컨테이너 안 |
     | 시스템 부팅 시각(`systemUptime`·`mach_absolute_time`) · 디스크 공간(`volumeAvailableCapacity*`) · 활성 키보드(`activeInputModes`) | 선언하지 않음 | grep 결과 없음(Rust std 의 `Instant` 는 `clock_gettime` 을 쓰고 호스트 크레이트는 `Instant` 를 쓰지 않는다) |

   ASC 는 업로드 뒤 바이너리의 심볼을 보고 빠진 범주를 **ITMS-91053** 메일로 알린다 — 메일이 오면 그 범주를 표·두 파일·테스트에 추가한다(릴리스 워크플로의 아카이브 검증 단계는 두 파일이 번들 루트에 있는지만 본다).
2. **App Store 빌드 입력** — 「온보딩 — 서버 선택」 5(`distribution` 입력).
3. **온보딩 문구(가이드라인 4.2 대비, `Strings+Onboarding.swift`)** — 서버 찾기 화면의 제목 밑에 「한데에는 회원가입이 없습니다. 가족 운영자가 등록해 줍니다.」(`serverDeclaration`), 맨 아래에 안내서(`PolicyLinks.site` = `https://jinwon-int.github.io/family-messenger/hande/`)·개인정보처리방침 링크; 이름 칸은 「운영자가 정해 준 영문 이름」, 로그인 화면은 「운영자가 허용해 둔 Google 계정으로 들어갑니다.」라고 먼저 말한다. 대화방 목록 빈 상태(`Strings.emptyRoomsHint`·`invitesInBellPlain`)는 이미 있다.
4. **설정 정책 링크(`Strings+Policy.swift`·`SettingsView`)** — 「정보」 칸: 「개인정보처리방침」 → `…/hande/privacy/`, 「데이터 삭제 안내」 → `…/hande/delete-account/`(SwiftUI `Link` = Safari), 「버전」(`CFBundleShortVersionString (CFBundleVersion)`). 「이 기기 지우기」(앱 내 삭제 경로)는 「기기」 칸의 맨 끝 줄이다. 주소를 바꾸면 Android `BuildConfig`/repo variables·스토어 콘솔을 함께.
5. **테스트** — `FamilyChatTests/PrivacyManifestTests`(두 매니페스트를 `#filePath` 기준 저장소 경로에서 읽어 수집 유형·API 범주·사유를 정확히 비교, 호스트 앱에서 돌 때는 번들 루트·`PlugIns/FamilyChatNSE.appex` 에 복사됐는지, 정책 URL 정본). Linux 스모크 복사 목록에는 넣지 않는다(복사하면 상대 경로가 깨진다) — macOS `native-mls-ios.yml` ios-build 가 돌린다.

뼈대 단계(2026-10-05)에서 앱은 InMemory 스토어를 쓰고 네트워크가 없다. L1·L3 머지 후 `AppModel.Dependencies.live()` 의
의존성만 파일 스토어·릴레이 동기화로 바뀐다. 푸시/NSE(§12-D)·첨부·QR 등록(§12-E)은 통합 단계.

## 동영상 보내기(오너 요청 2026-12-27)
작성창 「+」 → 「사진·동영상 보내기」. 보관함 선택 창에 동영상이 길이와 함께 섞여 나오고, 사진과 같이 여러 개를 고른 순서대로 보낸다(`PhotoBatch`).
- **보내기 전에 언제나 바꾼다**(`Views/VideoPreparer.swift`): H.264 `.mp4`, 720p 부터. iPhone 원본(HEVC `.mov`)은 웹·안드로이드에서 안 열릴 수 있고 크다.
  50 MiB 를 넘으면 화질을 한 단계씩 낮추고, 가장 낮은 화질로도 넘으면 보내지 않고 알린다(뒤를 잘라 보내지 않는다). 위치 등 개인 정보 표식은 뺀다.
- 변환하는 동안 앱을 떠나면 iOS 가 변환을 끊는다 — 화면 꺼짐만 막아 두고, 끊기면 「동영상을 준비하지 못했습니다」.
- 받은 동영상은 첫 화면 카드(`videoCard`)로 보이고, 누르면 QuickLook 이 재생한다(무음 스위치가 켜져 있어도 소리가 난다).
- 「파일 보내기」와 공유 시트로 보낸 동영상은 바꾸지 않고 원본 그대로 간다.
- 범위 밖: 앱 안에서 동영상 찍기(마이크 권한이 새로 필요하다) · 보내기 전에 자르기.

## 공유 확장 — 공유 시트의 「한데」(#643 1단계 · #669 2단계)
사진·Safari·파일 앱·메모의 「공유」에 한데가 뜬다(타깃 `FamilyChatShare`, Bundle ID `…hande.share`, 앱 번들 `PlugIns/`). 받는 종류: 글·웹 링크 1·
이미지·동영상·파일 각 10(첨부 합계 10, 파일 1개 ≤ `FileV2Format.maxFileBytes`).
1. **먼저 맡긴다**(D-A3 크래시 안전): 받은 내용과 고른 방을 App Group `share-outbox/<id>/` 에 쓴다(Core `ShareHandoffStore.commit` — staging 에 쓰고
   디렉터리째 rename, `item.json` 이 완성 표시). 여기서 확장이 죽어도 앱이 보낸다.
2. **그 다음 직접 보낸다**(#669, #664 결정 D-A1·A4·A5 — `ShareDirectEnvironment`·`ShareDirectSender`·Core `ShareDirectSend`): 확장은 NSE 와 **같은 조립**
   (App Group 의 MLS 상태·messages.db, flock 단일 작성자, `_identity` 시드, 기기 ID·자격증명은 읽기만, `ownPending` = 같은 DB)으로 `RoomSyncEngine` 을 열어
   조각(글 → 파일 순)을 보낸다. **문턱(D-A4, P3 #664 2026-12-01 묶음 상향 — Core 상수 한 곳)**: 파일당 ≤ 8 MiB · 묶음 ≤ 48 MiB, 첫 부적격 조각부터는 그 뒤 전부 앱에(순서 보존).
   조각이 처리되면 `sent-<조각>` 표시(sent/queued/refused)를 디렉터리에 남기고, 보내는 동안 `sending.json` 임대(120 s)를 둬 앱이 같은 맡김을 건드리지 않게 한다.
   - `.sent` → 표시 · `.queued`(릴레이에 닿지 않음) → 표시하고 **맡기지 않는다**(outbox 가 같은 바이트를 쥐고 있어 앱 `flushOutbox` 가 보내고 #665 재료로 기록),
     알림 「연결되면 한데가 보냅니다」 · 영구 거절(413 등) → 그 조각만 refused 로 닫고 다음 조각, 화면에 사유(수치 없음) · 참여 전·정지·등록 대기·락 대기 초과·
     409 재시도 소진·네트워크(동기화 단계)·401·읽기 실패 → **멈추고 그 조각부터 앱에**(ratchet 전이거나 이미 reconciled — 중복 없음).
   - 조립이 안 되면(App Group 없음·로그인 전·기기 ID 없음·스코프 미생성·이 기기가 모르는 방) 1단계처럼 맡기기만.
   - 다 보냈으면 맡김을 지우고 닫는다. 남은 조각이 있으면 로컬 알림 「누르면 한데에서 보냅니다」(잠금화면용 일반 문구, userInfo `room`·`hande.share`).
   - 실기기 측정(P2 → P3): `os_log` subsystem `com.seoyoon-family.hande.share` category `direct-send` 에 조각 수·바이트·`phys_footprint`(MB) 전/후를 남긴다(Console).
     같은 값에 **최고치**(`footprint_mb_peak`, 프로세스가 살아온 동안의 `ledger_phys_footprint_peak`)·**한도**(`limit_mb`)·**걸린 초**를 더한 기록을
     App Group 파일 `share-direct-send.json`(최근 20건, `ShareDirectDiagnostics`)에도 남기고, 앱의 🔔 → 「진단 기록 복사」가 `share direct-send:`
     구획으로 붙인다 — Mac 없이 읽는다(#664). 봉인 **전에** 시작 표시를 먼저 쓰므로, 확장이 송신 도중 메모리 한도로 죽으면 결과 없는 줄이
     `did-not-finish`(임대 120초 안은 `in-progress`)로 남는다. 기록에는 개수·바이트·MB·초·빌드 번호·멈춤 사유 토큰만 있다(글·파일 이름·방·기기 없음).
3. **앱이 나머지를 보낸다**: `AppModel.deliverPendingShares()` — 시작(bootstrap 뒤)·전면 복귀·공유 알림 탭에서, 지금 서버 스코프의 맡김(임대 안인 것은 건너뜀)을
   생성 순으로 claim(`item.json` → `claimed.json` rename, 한 번만; **표시된 조각은 빼고** 받는다) → 화면·단축어와 같은 `send(room:text:)`·`sendAttachment(room:data:)`
   → 지움 → 그 방을 연다. 준비 전이면 남기고, 이 기기에 없는 방이면 버리고 알린다. 지난 실행이 보내다 남긴 claim 은 다시 보내지 않고 지운다. 24시간 지난 맡김은 지운다.
4. **방 고르기 목록**: 앱이 방 목록이 바뀔 때마다 App Group 서버 스코프 defaults `hande.shareTargets` 에 목록 화면 순서(정지된 방 제외)로 써 둔다
   (방 순서 `LocalPrefs` 는 앱 전용 standard 라 확장이 못 읽는다). 확장은 NSE 와 같은 `ServerStore.resolve`·`ServerScope` 로 스코프를 정하고 `roomLabel` 로 보인다.
   공유 시트 맨 윗줄 대화 추천은 #666(`INSendMessageIntent` 기부, 확장은 `extensionContext.intent` 로 방 미리 선택).
5. **서명**: 릴리스 워크플로가 `…hande.share` 프로필을 만들고(asc_profiles.py) 아카이브 검증에서 버전·기본 서버·매니페스트를 앱과 맞춘다.
   **선행 조건(운영자)**: Apple Developer 에 App ID `com.seoyoon-family.hande.share` 를 등록하고 App Groups 를 켜 앱과 같은 그룹을 지정한다 — 미등록이면
   `asc_profiles.py` 가 `bundle id not registered` 로 멈춘다.
6. **범위 밖(후속)**: D-A4 문턱 상향(P3, 측정 뒤) · 동영상 직접 송신 · 스트리밍 봉인 · 파일 이름 보존(첨부 와이어에 이름 필드 없음).
테스트: Core `ShareHandoffTests`·`ShareDirectSendTests`(Linux) · `OutgoingTests`(맡김 전달, Linux 스모크 + macOS) · `PrivacyManifestTests`(세 번째 매니페스트 = NSE 와 같은 선언).

## 하드웨어 키보드 단축키 — 웹 한데와 같게(2026-10-31)

웹 한데 `web/hande/README.md` 단축키 표의 **휴대폰 세로(단일 pane)** 줄과 같다. 판정은 Core `HardwareKeys`(Linux `swift test`),
키는 SwiftUI `.keyboardShortcut` 과 GameController(`HardwareKeyRouter`) 두 길로 받아 한 번만 처리한다 — 작성창(UITextView)이
PageUp/PageDown·Esc 를 먼저 써 버려 SwiftUI 단축키만으로는 Home 외에 닿지 않았다(오너 보고 2026-10-31).

| 키 | 어디서 | 동작 |
|---|---|---|
| Enter / Shift+Enter | 작성창 | 전송 / 커서 자리에 줄바꿈(커서 유지) · ⌘↩ 도 전송. 작성창은 UITextView(`ComposerTextView`)라 입력칸이 `pressesBegan` 에서 Return 을 직접 받는다 — SwiftUI TextField 는 하드웨어 Return 에 커서를 놓았다(오너 실기기 70·73·75). 한글 조합 중 Return 은 조합을 확정하고 보낸다. 화면 키보드는 늘 줄바꿈 |
| PageUp / PageDown | 대화방(작성 중이어도) | 이전·다음 대화방(초안은 방별 보존) |
| PageUp / PageDown | 대화 목록 | 표시 행을 한 칸씩(열지 않음, 테두리) — 표시가 없으면 방금 나온 방에서 출발. 순서 모드에서는 움직이지 않음 |
| Enter | 대화 목록 | 표시된 행 열기 |
| Home | 대화방 | 대화 목록으로 |
| Esc · End | 작성창 | 대화 읽기(작성창에서 나옴) |
| ↑ / ↓ | 대화 읽기 | 말풍선 하나씩 위·아래(웹은 60px — SwiftUI 에 픽셀 스크롤 명령이 없어 행 단위) |
| Enter | 대화 읽기 | 작성창으로 |
| Esc · End | 대화 읽기 | **선택 모드**(웹 캐럿 모드): 말풍선 하나에 점선 테두리 |
| ↑ / ↓ | 선택 모드 | 테두리를 위·아래 말풍선으로(복사할 글이 있는 말풍선만) |
| Enter | 선택 모드 | 「선택해서 복사」 창 — 글에 커서가 들어가 Shift+방향키로 블록을 잡고 ⌘C 로 복사(「복사했습니다」), Esc 로 닫기(선택 모드 유지). 키보드로 연 창의 글 칸은 「편집 가능하지만 바뀌지 않는」 UITextView(`KeyboardSelectableTextView`) — iOS 는 편집 불가 칸에서 하드웨어 키보드 커서·블록 선택을 하지 않는다(오너 실기기 0.1.0 (77)) |
| ⌘C | 선택 모드 | 말풍선 글 전체 복사(「복사했습니다」) |
| Esc · End | 선택 모드 | 대화 읽기로 (PageUp/PageDown/Home 은 쓰지 않음 — 웹 캐럿 모드와 같음) |
| ⌘V | 대화 읽기 · 선택 모드 | 작성창으로 가서 커서 자리에 붙여넣기(작성창 안의 ⌘V 는 입력칸 기본) |

수정키(⌘·⌥·⌃·Shift)가 붙은 키는 편집 동작이라 가로채지 않는다(예외: 작성창 Shift+Enter · 선택 모드 ⌘C · 대화 읽기·선택 모드 ⌘V).
⌘V 는 클립보드를 앱이 읽으므로 다른 앱에서 복사한 글이면 iOS 「붙여넣기 허용」 알림이 뜰 수 있다.

진단: 키 처리마다 진단 기록에 `key …` 한 줄(길·키·수정키·상태·판정·차단 여부·입력칸 활성·길이 — 글 내용 없음). 실기기에서 안 되면
알림함(🔔) 「기록 복사」로 보내면 된다. 웹 캐럿 모드는 대화 내용 안에서
글자 단위로 고르지만, iOS 말풍선은 SwiftUI 글이라 커서를 둘 수 없어 「말풍선 고르기 → 선택 창에서 글자 고르기」 두 단계로 옮겼다.
창(초대·복사·사진·파일·알림함·참여 요청·새 대화방)이 떠 있으면 대화방 키를 쓰지 않는다.

## 시작 — 저장된 방·대화로 먼저 그리기 + 첫 화면 계측(#836, #766 B·I 의 iOS 판)

1. **저장분 먼저**(`AppModel.openStoredFirst`): 저장된 세션(Keychain)과 저장된 방이 있는 차가운 시작은 방 목록 응답(첫 바퀴)을 기다리지 않고
   `bootstrap` 끝에서 저장된 방 목록·대화를 연다 — 화면은 #654 의 대체 경로와 같다(방 목록 + 「연결 중입니다…」, 저장된 ⛔ 정지는 정지 화면).
   첫 바퀴(`refreshLocked`)는 종전 순서·종전 코드 그대로 `runForeground` 가 곧바로 뒤에서 돌고, 그 결과가 상태를 정한다: 성공 → 「연결 중」이
   내려가고 목록·대화가 제자리에서 맞춰진다 · 403 → 등록 화면 · 401 → 로그인 화면 · 닿지 않음 → 「연결 중」 그대로. 첫 바퀴 뒤의 상태는 #654 경로와 같다.
   - 저장된 방이 없으면(새 기기) · 로그인 화면을 거쳐 로그인했으면: 종전처럼 첫 바퀴까지 오프닝(`.checking`, 8초 상한).
   - 첫 바퀴 전의 보내기는 막지 않는다(웹·Android 는 막았다): 송신은 `serial` 에서 그 바퀴 뒤에(#599 양보) 돌고, 닿지 않으면 종전 대기열
     (「연결되면 보냅니다」·outbox). 읽음 위치·입력중·방 순서 왕복은 「연결 중」 동안 하지 않는다(기존 `reconnecting` 조건).
     단축어 송신·공유 맡김 전달은 종전처럼 첫 바퀴를 먼저 돈다(`awaitingFirstRound`).
2. **계측**(Core `Sync/StartupTiming.swift`, Linux 테스트 `StartupTimingTests`): 모델을 만든 순간(앱 시작)부터 첫 화면까지 구간별 ms 를 진단 기록에
   한 줄, 「진단 기록 복사」 머리에도 같은 줄. 이름과 ms 만(방·기기·주소 없음). 구간 합 = 총합.
   ```
   startup: first screen 412 ms (stored) — launch 300 · identity 95 · rooms 17
   startup: first sync 1180 ms (ready)
   startup: first screen 1650 ms (network) — launch 300 · identity 95 · rooms 17 · listing 410 · sync 828
   ```
   구간: `launch`(모델 생성 → `bootstrap`, 첫 장면·잠금화면 미리보기 설정 읽기) · `identity`(신원 슬롯·지문) · `rooms`(저장된 방·보내지 못한 글·저장된 세션)
   · `listing`(방 목록 응답) · `sync`(방 동기화·내보내기) · `rest`(남은 시간). 괄호: `stored`(응답 전에 저장분으로) · `network`(응답 뒤) ·
   `timeout`·`offline`·`error`(#654 대체 경로) · `login`·`enroll`·`server`·`actor`·`fatal`(그 화면). `first sync` 줄은 첫 화면을 첫 바퀴 전에
   그렸을 때만 — 그 바퀴가 끝난 시각과 결과(ready · halted · enroll · login · offline · error). 변경 전 실행의 `network` 총합과 견준다.

## 글 파싱 캐시 — 같은 글은 한 번만(#1029, #766 G)

대화방 화면은 글자 입력·동기화 바퀴마다 타임라인 행(기본 창 120행)을 다시 계산하고, 행은 그때마다 같은 글을 다시 파싱했다.
Core `Agent/TextMemo.swift` 가 글 → 결과를 기억한다(순수 함수만: 글이 같으면 결과가 같다). 화면 구조·스크롤 로직은 그대로다.

- 적용: `AgentMarkdown.parse`(`blocks`) · `isReport`(`report`) · `hasMarkdown`(`markdown`) · `AgentSkills.split`(`skills`) ·
  `AgentApproval.request`(`approval`) · `resolution`(`resolution`) · 화면의 `InlineMarkdown.segments`(`inline` — 에이전트 글과
  사람 말풍선의 서식 글 공용. 둘이 같은 링크 규칙이 된 #1033 부터).
- 열쇠 = 글의 UTF-8 바이트(정준 등가 NFC/NFD 를 같은 글로 보지 않는다 — 결과가 바이트를 따른다).
- 한도: 캐시마다 두 세대, 세대당 1,024건 또는 열쇠 1 MiB. 넘으면 오래 안 쓴 세대를 버린다(최근에 쓴 글은 남는다).
- 계측: 「진단 기록 복사」 머리에 한 줄. 숫자와 캐시 이름만(글 내용 없음).
  ```
  text-cache: hit 12840 · miss 310 · saved≈2150 ms · spent 96 ms — blocks 3100/80 · report 3200/78 · inline 4100/120
  ```
  `hit` = 기억해 둔 결과를 돌려준 횟수(= 같은 글을 다시 계산하려던 횟수), `miss` = 새로 계산한 횟수, `saved` = hit 마다 그 글의 첫 계산
  시간을 더한 값(추정), `spent` = 새로 계산하는 데 쓴 시간, 뒤는 캐시별 `hit/miss`. 앱을 켠 뒤의 누적이다.

## 보고서 카드는 접힌 채로(오너 2026-12-24)

에이전트의 긴 답과 플릿 알림 보고서는 어느 방에서나 접힌 한 줄로 온다(Core `MessageShape.startsFolded`). 웹 · Android 도 같다.

- 접힌 줄을 누르면 펼쳐지고, 오른쪽 「공유」는 펼치지 않고 바로 시스템 공유 시트를 연다. 담는 글은 펼친 카드의 「공유」와 같다.
- 질문이 든 보고서도 접힌다 — 질문 카드는 그 아래에 남는다. 답을 기다리는 **알림**만 글이 곧 질문이라 답할 때까지 펼쳐 둔다.
- 펼치면 그 글의 첫머리를 칸 위에 맞춘다(`RoomView.showReportTop`) — 바닥 기준 스크롤이 늘어난 만큼 위로 밀어 제목이 화면 밖으로 나가지 않게.
- 바꾼 카드는 방 화면이 열려 있는 동안 그대로다(저장 안 함 — 다시 들어오면 접힌 채).
- 방 열기 속도: 측정(#1029, run 48692669386 · 48696115224, 시뮬레이터 Debug 비율)에서 방 열기 시간은 펼친 보고서 카드에 놓인 글의 양을 따랐고,
  접힌 카드는 펼친 카드의 약 1/6 이었다. 그때 정한 「마지막 3개만 펼침」 규칙(#1032)은 이 규칙으로 바뀌었다.
