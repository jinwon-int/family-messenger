# file-v2 — 분리 첨부 와이어 형식 (정본, #499)

첨부 파일 바이트를 MLS 경로 밖으로 빼는 형식이다. 파일은 보내는 기기가 파일마다 새 키로 암호화해 릴레이 **blob 저장소**
(`README.md` 「첨부 blob 저장소」, #505)에 올리고, MLS application 메시지에는 그 blob을 열 **설명자(descriptor)** 만 담는다.
Matrix의 "Sending encrypted attachments"와 같은 구조다. 웹·iOS·안드로이드·봇은 이 문서를 정본으로 따른다.

이전 형식 `file-v1`(첨부 1개 = MLS 메시지 1개, 평문 = 원본 파일 바이트, ≤ 5 MiB, `RELAY-APP.md` 「첨부」)은 v2 송신
전환 뒤에도 수신을 유지했다. **2026-12-03 00:00 KST부터 릴레이가 새 `file-v1-` 게시를 410 `file_v1_retired`로 거절한다**
(#499 결정 6, `README.md`·`server/file_v1.go`). 이미 저장된 v1 행은 계속 내려가며, 기기에 있는 v1 첨부도 계속 보인다.

## 1. MLS 메시지

- 종류: MLS **application** 메시지.
- 바깥(릴레이 행) `client_id`: `file-v2-<uuid>` — 정규식 `^file-v2-[a-f0-9-]{36}$`(소문자 uuid). v1과 같이 **표시 힌트일 뿐**
  인증 정보가 아니다(MLS AAD의 client_id는 여전히 기기 ID).
- 평문: UTF-8 **JSON 객체** 하나, 전체 **≤ 4 KiB**(4096바이트).

### 설명자 키 (정확히 이 집합 — 모르는 키가 하나라도 있으면 거부)

| 키 | 필수 | 형식 |
|---|---|---|
| `v` | ✓ | 숫자 `2` |
| `blob` | ✓ | 소문자 hex 64자 = **암호문**의 sha256 = 릴레이 blob id |
| `size` | ✓ | 정수, **평문** 바이트 수, 1 ~ 52,428,800(50 MiB) |
| `key` | ✓ | base64url(패딩 없음, 정규형) — 32바이트 AES-256 키 |
| `nonce` | ✓ | base64url(패딩 없음, 정규형) — 12바이트(96비트) GCM nonce |
| `mime` |  | 문자열 ≤ 100, `type/subtype`(영숫자와 `!#$&^_.+-`) — **표시 힌트**, 수신자는 신뢰하지 않음 |
| `name` |  | 문자열 1~255자, 제어 문자 없음 — **표시 힌트**, 저장 이름으로 쓸 때 마지막 경로 조각만 |
| `w`, `h` |  | 정수 1 ~ 20000 (이미지 크기 힌트 — **표시 방향** 픽셀, EXIF 회전 반영. 웹·iOS 송신이 사진에 채운다(#647). 수신자는 디코드 전 자리 크기로만 쓰고, 디코드한 비와 다르면 실제 사진을 따른다) |

base64url 정규형: RFC 4648 §5 알파벳, `=` 패딩 없음, 다시 인코딩하면 같은 문자열(끝 비트가 0). 키·nonce의 디코딩 길이가
정확히 32·12가 아니면 거부한다. 같은 키의 중복은 JSON 파서 규칙을 따르므로 송신자는 만들지 않는다.

예시:
```json
{"v":2,"blob":"9f…(64 hex)","size":2481920,"key":"q1w2…(43자)","nonce":"a1b2…(16자)","mime":"image/jpeg","name":"사진.jpg","w":4032,"h":3024}
```

## 2. 암호

- **AES-256-GCM**, 파일마다 **새 무작위 키(32 B)와 nonce(12 B)** — 키·nonce를 다른 파일에 다시 쓰지 않는다.
- AAD = UTF-8 문자열 `hande-file-v2`.
- 암호문 = GCM 출력(평문 ‖ 16바이트 태그) → 암호문 길이 = `size + 16`.
- `blob` = sha256(암호문)의 소문자 hex. 릴레이도 같은 값을 id로 돌려준다(내용 주소).

## 3. 송신 (3단계 — 웹·iOS 기본 켜짐)

1. 파일 바이트(1 ~ 50 MiB) → 새 키·nonce로 암호화.
2. `POST /v2/rooms/{room}/blobs?device=<나>` 본문 = 암호문 원시 바이트 → 201(새로 저장) 또는 200(이미 있음),
   응답 `id`가 계산한 `blob`과 같은지 확인.
3. 설명자 JSON을 평문으로 MLS application 메시지 게시(`client_id = file-v2-<새 uuid>`).

업로드는 방이 이미 있고 보내는 기기가 구성원일 때만 된다(릴레이 게이트). 업로드 뒤 메시지 게시가 실패하면 같은 암호문·같은
설명자로 다시 게시한다(업로드는 멱등).

## 4. 수신

1. MLS 메시지를 해독 → `client_id`가 `file-v2-`면 평문을 설명자로 **엄격 검증**. 실패하면 "열 수 없는 메시지"로 표시하고
   **절대 텍스트로 보이지 않는다**. MLS 처리(ack)는 정상 진행.
2. 기기 이력에는 **설명자만** 보관한다(파일 바이트는 보관하지 않음 — 다시 볼 때 다시 받는다).
3. 화면에 보이거나 사용자가 열 때(지연):
   `GET /v2/rooms/{room}/blobs/{blob}?device=<나>` → 암호문 길이 = `size + 16` → sha256 = `blob` → GCM 복호화(AAD 포함) →
   평문 길이 = `size`. 하나라도 어긋나면 "첨부를 열 수 없음"(재시도 가능) — 타임라인은 계속 동작한다.
4. 표시: 미리보기 여부와 MIME은 **내용(매직 바이트)으로만** 정한다(v1과 같음). `mime`·`name`은 힌트이며 MIME으로 쓰지 않는다.
   - `name`은 표시 이름과 저장·공유 파일 이름으로만 쓴다: 마지막 경로 조각 · 앞뒤 공백 제거 · 제어 문자와 양방향 제어 문자(확장자 위장) 없음 ·
     점으로 시작하지 않음. 맞지 않으면 이름 없이 다룬다(웹 `safeFileName` · 안드로이드 `AttachmentFiles.safeName` · iOS `AttachmentFormat.safeFileName`).
   - 이름이 있으면 받는 쪽 파일 줄 · PDF 카드에 보인다(#1140): 웹 `📄 이름 · PDF · 크기`·`📎 이름 · 크기`, iOS `attachmentPDFSize(_:name:)`·`attachmentFile`,
     안드로이드 `FileV2.bubbleText`(받을 때 · 보낼 때) · `FileV2.relabel`(그 전에 자리 표시로 저장된 행을 읽을 때). 이름이 없으면 종류 · 크기만.
   - iOS(#851)는 내용으로 종류를 아는 파일의 저장 이름 확장자를 내용에 맞춘다 — 어긋나면 내용의 확장자를 덧붙인다(`계약서.html` + PDF 내용 →
     `계약서.html.pdf`). 앱 안 미리보기(QuickLook)가 파일 이름으로 종류를 정하기 때문이다. 내용으로 종류를 모르면(그냥 ZIP · 알 수 없는 바이트) 보낸 이름 그대로.
   - 동영상: iOS 송신은 이름을 `동영상.mp4`(QuickTime 이면 `동영상.mov`)로 싣는다(`AttachmentFormat.sendName`) — 웹은 동영상을 내용으로 가리지 않아 이름이 없으면
     `.bin` 으로 저장한다. `w`·`h` 는 싣지 않는다(웹이 크기 힌트가 있는 첨부를 사진으로 본다). iOS 수신은 `ftyp` 상자로 가려 첫 화면 카드로 보이고 누르면 재생한다.
   - pptx·docx·xlsx는 ZIP 컨테이너라 앞머리만으로는 ZIP이다. iOS는 ZIP 중앙 디렉터리의 항목 이름(`[Content_Types].xml` + 최상위 `ppt/`·`word/`·`xl/` 중 하나)만
     읽어 가린다(압축 해제·XML 파싱 없음, `AttachmentFormat.officeMime`). 이름 힌트가 없는 첨부(iOS가 보낸 것 · v1)도 제 확장자로 저장된다.

릴레이 응답: 403 `not_a_member`(구성원 아님·제거됨), 404 `no_such_blob`(보존 기간 지남), 410 `room_closed`.

## 5. 보안 성질

- 릴레이는 키를 보지 않는다 — blob 단독으로는 불투명한 암호문. 릴레이가 아는 것은 v1과 같은 크기·시각·게시 기기뿐.
- 키는 MLS 메시지 안에만 있어 MLS의 기밀성·전방 비밀성을 따른다. 방에서 제거된 기기는 이후 설명자를 해독하지 못하고,
  blob GET도 구성원 검사로 막힌다.
- `blob`(sha256) 결속과 GCM 태그로 blob 바꿔치기·변조를 탐지한다. AAD로 다른 용도의 GCM 암호문과 섞이지 않는다.
- MLS 경로에 실리는 것은 설명자(≤ 4 KiB)뿐이라 장부·동기화·NSE 부담이 파일 크기와 무관하다(#371·#495·#496의 원인 제거).

## 6. 구현 위치

- 웹(한데): `archive/experiments/openmls-browser/web/file-v2.js`(설명자·base64url·암복호화·안전한 파일명, 순수 함수),
  `archive/native-mls/web/hande/room.js`(수신·이력·지연 로드), `relay.js`(`blob()`), 이력 `history-store.js` 종류 `file-v2`.
  송신(3단계): `archive/native-mls/web/hande/file-v2-outbox.js`(업로드 → 설명자 MLS 암호화 → 보관 → 게시, 재시도는 같은 바이트만,
  보관은 MLS 암호문뿐), `relay.js`(`postBlob()`), `room.js` `sendAttachment`. 스위치 `SEND_FILE_V2`(기본 켜짐 — 모든 기기의 v2 수신
  확인 뒤 오너 승인으로 켰다, 끄면 v1). 시험용 한 브라우저만: localStorage `hande:file-v2-send` = `"1"`.
- 릴레이: `archive/native-mls/server/blobs.go`.
- 안드로이드: `archive/native-mls/android/app/src/main/kotlin/com/seoyoon_family/hande/core/FileV2.kt`(설명자 엄격 검증·수신 분류 — #366 3e 부터 공용 Rust 코어
  `fileV2Check`·`fileV2Classify` 를 부르는 얇은 층, 테스트 `FileV2Test.kt`·`FileV2VectorsTest.kt`). 정상 설명자 → 이력 kind `file-v2`(본문 = 「📎 첨부(n B)」 자리 표시, attachment 칸 = 설명자), 잘못된 설명자 →
  `undecryptable`(평문 버림). 열기·보내기(#366 C): 말풍선을 누르면 `MlsRoom.openFileV2`(blob 받기·검증·복호 — 코어)로 열어 이미지는 화면 안 뷰어, 그 밖은 다른 앱으로(FileProvider, cache `attachments/` 임시 파일 — 이력에는 설명자만), 작성창 📎 = 시스템 파일 선택 → `MlsRoom.sendFileV2`(≤ 50 MiB) → 내 이력 `file-v2` 행. 웹보다 엄격한 점: 중복 키·앞머리 BOM·짝 없는 서로게이트 거부(iOS·봇과 같음).
- 공용 Rust 코어(#366 3d): `archive/native-mls/host-core/src/file_v2.rs` — 설명자 검증·수신 분류·열기·봉인·내용 판별·저장 이름.
  봇은 이 모듈을 부르고, Android 는 `ios-ffi` 의 `fileV2Check`·`fileV2Classify`·`fileV2Open`·`fileV2Seal`·`fileV2Sniff`·
  `fileV2DisplayName` 으로 같은 코드를 부른다(앱 `FileV2.kt` 는 #366 3e 부터 `fileV2Check`·`fileV2Classify` 를 쓴다). 판정은 iOS 와 같다: 중복 키·앞머리 BOM·짝 없는
  서로게이트 거부, `2.0`·`29e0` 같은 정수 표기는 정수(웹 `Number.isSafeInteger` 와 같음).
- **적합성 벡터**: `archive/native-mls/tests/fixtures/file-v2-vectors.json` — host-core(`cargo test`) · ios-ffi(`tests/file_v2_ffi.rs`) ·
  웹(`web/hande/tests/file-v2-vectors.test.mjs`) · Android(`FileV2VectorsTest.kt`)가 같은 파일을 돈다. 일부러 다른 곳은 항목의
  `lenient` 에 적는다(웹: 중복 키·BOM·짝 없는 서로게이트를 받음). Android 는 코어를 부르므로 차이가 없다.
- 봇: 기본은 `file-v2-` 첨부를 에이전트 턴으로 넘기지 않음(#514, `responder.rs`). `NATIVE_MLS_BOT_AGENT_ATTACHMENTS=1`
  이면(#636) 오너 발신 첨부를 봇이 직접 받아 §4 순서로 검증·복호(host-core `file_v2`, `bot/src/attachment.rs`, host-core `Client::get_blob`)하고
  평문 파일 **경로**만 에이전트 turn 에 넘긴다 — 설명자·키·blob id 는 봇 밖으로 나가지 않는다(`docs/FLEET-WORKER.md` "첨부 turn").
- iOS: `archive/native-mls/ios/FamilyMLSCore/Sources/FamilyMLSCore/Sync/FileV2Format.swift`(설명자 엄격 검증, 테스트
  `FileV2FormatTests.swift`), 분류는 `RoomSyncEngine.storeApplication`(앱·NSE 공용). 정상 → `MessageRecord.Kind.fileV2`(저장 값
  `file-v2`, body = mime 힌트, attachment 칸 = 설명자), 잘못됨·비정규 client_id → `.undecryptable`(사유 `file_v2_descriptor`).
  NSE 알림은 「사진」/「파일」 문구만. 웹보다 엄격한 점: 중복 키·앞머리 BOM·짝 없는 서로게이트 거부.
  열기(#499 ②): `RelayTransport.getBlob`(`URLSessionRelayTransport`, Accept octet-stream) → `FileV2Format.open`(CryptoKit:
  길이 → sha256 → AES-GCM(AAD) → 크기) → `AppModel.fileV2Bytes`. 말풍선(`AttachmentBubble`)은 복호화한 바이트를 **sniff 한 MIME**
  의 표시용 행으로 미리보기·공유 파일을 만들고(설명자·키는 넘기지 않음), 실패하면 「첨부를 열 수 없음 — 눌러서 다시 받기」.
  파일 바이트는 이력에 저장하지 않는다(미리보기 캐시·임시 공유 파일만, v1과 같은 보호 등급). 교차 벡터: `FileV2OpenTests`(웹 `encryptFile` 산출).
  송신(3단계): `FileV2Format.seal`(CryptoKit, 새 키·nonce) → `RelayTransport.postBlob`(응답 id = sha256 확인) →
  `FileV2Format.encodeDescriptor`(정규 키 순서 — 웹 `encodeDescriptor`와 같은 바이트) → `RoomSyncEngine.send(fileV2:)`(client_id `file-v2-<uuid>`).
  `AppModel.sendAttachment`는 `Dependencies.sendFileV2`(기본 `FileV2Format.sendDefault` = 켜짐)일 때 v2, 끄면 v1. 내 기록은 `.fileV2`(설명자만).
