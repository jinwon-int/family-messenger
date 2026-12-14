# 네이티브 기기 정책 v4 — 계약 (#177 §3.1·§3.2, M3a+M3b)

**상태:** 구현됨 (M3a 정책 체인·CLI, M3b 릴레이 강제, M3c 클라이언트 연동, #574 D1·D2 셀프서비스). 이 문서는
`archive/native-mls/server`의 정책 체인, 오너 CLI와 릴레이가 무엇을 보장하고 무엇을 증명하지 않는지 묶는다.
"서버는 다섯 연산을 위해 라우트를 추가하지 않는다"(#177 §3.2)는 **2026-10-29 오너 결정(#574)으로 번복**됐다:
E2(둘째 기기 승인)·E5(registrar 역할)는 릴레이의 셀프서비스 라우트로도 들어온다(아래 「셀프서비스 라우트」 절).
E1(첫 기기)·E3/E4(폐기)·registrar 전멸 복구는 여전히 운영자 CLI만의 몫이다. 운영 절차는
[`docs/NATIVE-RELAY-OPERATIONS.md`](../../../docs/NATIVE-RELAY-OPERATIONS.md) 「기기 셀프서비스 운영」.

## 파일과 저장 커널

한 릴레이 데이터 디렉터리에 정책 체인 하나:

```
<device-state>/policy-%06d.json   불변 레코드 {revision, previous_sha256, policy_sha256, policy}
<device-state>/lock               0바이트 flock 앵커 (디렉터리 내용 아님)
<device-state>/pending-<hex>      쓰기 불확정 잔재 — 존재하면 읽기 fail-closed
```

- 디렉터리: 절대경로, 0700, 소유자=euid, 경로 구성요소에 symlink 금지.
- 파일: 0600, 정규 파일, nlink=1, `O_NOFOLLOW`. 쓰기 경로는 pending 생성 → fsync →
  close → 대상 부재 확인 → `renameat` → 디렉터리 fsync (v1 `server/internal/access`
  정책 저장소와 같은 커널; 의존성 없이 미러링 — 결정 E 규칙 1).
- 체인 링크 = 직전 레코드 **원본 파일 바이트**의 sha256. 재생 기점(genesis 또는 최신 체크포인트)부터 최대 256 revision
  (2026-11-24 #421 안 B, 이전 64) — 소진 시 `ErrDevicePolicyState`로 멈추고(상태 보존), `native-devices -compact`(#421 안 A)로
  공간을 되찾는다: revision N+1에 기기 집합을 **그대로** 담은 체크포인트(`"checkpoint": true`)를 쓰고 1..N을 정책 디렉터리 옆
  `policy-archive/revisions-<first>-<last>/`로 옮긴다. 번호는 다시 시작하지 않는다(서명 증거의 `base_revision` 재사용 불가,
  `approved_by.revision` 의미 유지). 재생은 최신 체크포인트부터, 그 아래 남은 파일은 체크포인트의 `previous_sha256`으로 끝나는
  연속 prefix일 때만 허용(이동 중단 대비) — 아니면 fail-closed. 체크포인트 키는 옛 판(엄격 디코더)이 거부하므로 **모든 릴레이
  호스트를 체크포인트를 아는 판으로 바꾼 뒤에만** 컴팩션한다. 상한을 올린 판으로 **모든 릴레이 호스트(대기·복원 대상 포함)를
  바꾼 뒤에만** 체인이 64를 넘어야 한다 — 옛 판은 revision이 더 많은 디렉터리를 열지 않는다(한 방향). 경고는 상한의 3/4(192)부터.
- 디코더는 엄격(K6): unknown·duplicate·null 필드 거부, `version`은 4만.

## v4 스키마

v1 `devices` 배열과의 차이는 #177 §3.1의 그것 하나: **actor당 기기 N개(활성 상한 6 — #177 Q2의 4를 2026-12-04 6으로 올림)
+ `approved_by` 증거 객체**. v2/v3(successor·activation)는 폐기된다.

| 필드 | 값 |
|---|---|
| `device_id` | 식별자, 전역 유일, 재사용 금지(tombstone 영구) |
| `actor` | 사람 또는 봇 식별자 |
| `subject` | **필수.** CF Access 호출자 아이덴티티(`[A-Za-z0-9_.@-]{1,128}` — `devicepolicy.IsSubject`; 사람 `sub`와 서비스 토큰 `common_name`(Client-Id, `<id>.access` 형태)을 모두 담을 문자셋). 릴레이가 이 기기로 행동하는 모든 요청의 클레임 아이덴티티를 여기에 묶는다(아래 "릴레이 호출자 인증"). `-enroll-first`/`-add-device` 후보 JSON에 없으면 CLI가 이름을 대고 거부한다 |
| `signing_key` | Ed25519 공개 키 32바이트 lowercase hex |
| `fingerprint` | sha256(signing_key 원본 바이트) — 사람이 대역외로 비교하는 값 |
| `status` | `active`(\|`device_revision`=1) 또는 `revoked`(=2). 되돌리기 없음 |
| `acceptance` | `out-of-band-fingerprint`(E1) 또는 `trusted-device-fingerprint`(E2) |
| `approved_by` | 최대 1회: `{device_id, revision}` — 승인 기기 + 그 승인이 허가한 revision |
| `roles` | (#574) 역할 집합, 정렬·중복 없음. 현재 `["registrar"]` 하나. 비어 있으면 **키 자체를 쓰지 않는다**(`omitempty`) — #574 이전 레코드의 바이트·`policy_sha256`·체인 링크가 그대로다. 활성 기기에만 있고 tombstone은 비운다 |

actor당 활성 상한 4 → 6(2026-12-04): owner 4칸(iPhone·웹·Android 2대)이 다 차서 올렸다. **한 방향이다** — 어떤 actor든 활성 5번째 기기가 체인에 들어가면, 상한 4로 빌드된 릴레이·`native-devices`는 그 체인을 재생할 때 거부한다. 따라서 상한을 올린 판으로 **모든 릴레이 호스트(대기·복원 대상 포함)와 `native-devices`를 먼저 바꾼 뒤에만** 5번째 기기를 등록하고, 그 뒤로는 상한 4 시절의 롤백용 릴레이 바이너리로 되돌릴 수 없다.

전체 활성 상한 32 → 48(2026-12-14, #1054): 활성 24/32에서 쉬는 기기가 1대뿐이라 정리로는 자리를 만들 수 없어 올렸다. 경고는 상한의 3/4(36)부터. **한 방향이다** — 활성 33번째 기기가 체인에 들어가면, 상한 32로 빌드된 릴레이·`native-devices`는 그 체인을 재생할 때 거부한다. 따라서 상한을 올린 판으로 **모든 릴레이 호스트(대기·복원 대상 포함)와 `native-devices`를 먼저 바꾼 뒤에만** 33번째 활성 기기를 등록하고, 그 뒤로는 상한 32 시절의 롤백용 릴레이 바이너리로 되돌릴 수 없다.

불변식(전부 체인 재생 시 강제): active ≤48기기(전 actor 합)·기록 총 ≤96(폐기 tombstone 포함 — #421: tombstone 은 id·키 재사용 금지와 `approved_by` 해석에 남아야 하지만 active 상한에서는 뺀다; 96개 최악 기록도 64 KiB 안), actor당 active ≤6, id·키 전역 유일,
fingerprint=key 해시 일치, `trusted` acceptance에는 `approved_by` 필수, 삭제·재활성
불가, 불변 필드(id·actor·subject·key·fingerprint·acceptance) 변경 불가, `roles`는 활성
기기에서만 바뀌고 폐기 시 비워진다.

## 등록 기기(registrar) — #574 D2

같은 사람의 어느 기기든 새 기기를 승인할 수 있던 §3.2 규칙 위에, 그 사람이 **"내 기기를 등록해
주는 기기"를 지정**하는 역할을 얹는다. Matrix 크로스사이닝(자기서명키를 가진 기기가 새 기기를
서명)의 "누구나"를 명시적·이전 가능한 역할로 좁힌 것이다.

- **E1 첫 기기 = registrar.** `ApplyEnrollFirst`가 `roles:["registrar"]`를 쓴다.
- **registrar가 하나라도 있는 actor의 E2는 registrar 서명만 유효하다**(`VerifyApproval`,
  `approve-device`에 한함). 폐기 증거(`revoke-device`)는 종전대로 활성 기기 아무나 — 탈취된
  registrar가 자기 제거를 혼자 막을 수 없어야 한다.
- **registrar가 없는 actor**(#574 이전 체인 전부)는 종전 규칙 그대로이고, 그 actor의 활성 기기
  아무나 E5 한 번으로 자기 또는 형제 기기에 역할을 올려 부트스트랩한다.
- **E5 set-roles** 는 대상의 **완전한** 역할 목록(델타 아님)을 registrar가 서명한다. 대상·승인자
  모두 활성·동일 actor; 승인자=대상 허용(자기 부트스트랩, 다른 registrar가 남을 때 사퇴).
  registrar가 있는 actor는 **마지막 registrar를 비울 수 없다** — 먼저 다른 기기에 부여.
  revision 소진·기기 한도는 다른 연산과 같다.
- registrar를 **전부 잃으면**(E3/E4로 폐기) actor는 registrar-less가 되어 종전 규칙으로
  돌아가며, 운영자가 `-set-roles <id> -roles registrar`(증거 없음, 대역외 의식)로 복구한다.
- `roles`는 `approved_by`처럼 **관리 선언**이다. 지문 대조를 사람이 했다는 증명이 아니다.

## 셀프서비스 라우트 — #574 D1 (`devices.go`)

"서버는 다섯 연산을 위해 라우트를 추가하지 않는다"(#177 §3.2)를 오너 결정(2026-10-29)으로
번복한다: E2·E5의 증거는 서버가 독립 검증하는 평문 Ed25519 서명이라, DEVICE-LIFECYCLE이 우려한
"검증 불가 MLS 내부 메시지"가 아니다. 검증 코드는 CLI와 같은 `devicepolicy.Apply*`이고, 릴레이는
그 위에 **호출자 subject 바인딩**을 얹는다. 라우트는 `-access-mode required` **그리고**
`-device-state`가 있을 때만 등록된다(둘 다 없으면 404). 체인의 flock·CAS가 CLI와의 경합을 막고
요청마다 재읽기라 재시작은 없다. E1(첫 기기)·E3/E4(폐기)는 여전히 운영자 CLI다(D3는 2단계).

| 라우트 | 호출자 | 요청 | 응답 |
|---|---|---|---|
| `POST /v2/devices/candidates` | **새 기기**(JWT만 — 아직 체인에 없어 `bindDevice` 불가) | `{device_id, actor, signing_key[, subject, fingerprint]}` | 201 `{device_id, fingerprint, policy_revision, expires_at}`. 같은 id 재게시는 갱신. TTL 10분 |
| `GET /v2/devices/candidates?device=<내 기기>` | 같은 subject의 활성 기기(`bindDevice`) | — | 200 `{policy_revision, candidates:[{device_id, actor, subject, signing_key, fingerprint, created_at, expires_at}]}` — `policy_revision`이 서명할 `base_revision` |
| `POST /v2/devices/approvals` | 승인 기기의 사람(JWT) | CLI `-add-device` 입력과 동일(`AddDeviceEvidence`) | 201 `{device_id, approved_by, revision}`; 후보 행 삭제 |
| `POST /v2/devices/roles` | registrar의 사람(JWT) | `RolesEvidence` `{device_id, actor, roles, base_revision, signature[, approved_by]}` | 201 `{device_id, roles, approved_by, revision}` |

오류: 400 `bad_request`/`bad_identifier`/`bad_candidate`(정책 크기 한도에 걸렸으면 `limit`=`active_devices`·`active_per_actor`·`device_records`와
`current`=거부된 수·`max`=한도가 함께 온다 — #1054, 개수만) · 403 `subject_mismatch`(증거·후보의 subject ≠ JWT) ·
403 `device_subject_mismatch`(승인 기기·대상 기기가 호출자 소유 아님) · 403 `approval_rejected`(서명·서명자
규칙 — `detail`에 이유: registrar 아님, 마지막 registrar 등) · 403 `first_device_out_of_band`(호출자에게
활성 기기 없음) · 409 `device_exists` · 409 `stale_revision`(`revision`=현재; 재서명) · 500
`device_policy_unavailable`.

`GET /v2/me`는 기기 저장소가 있으면 `policy_revision`과 `devices:[{device_id, actor, fingerprint,
status, acceptance, roles}]`(호출자 subject의 기기 전부, 서명 키 없음)를 함께 준다. `GET /v2/lobby/welcomes`의
각 항목에 보낸 기기 `from`이 실린다 — 같은 actor의 형제 기기가 보낸 초대를 클라이언트가 자동 수락하기 위함.
후보 우편함은 `device_candidates` 테이블(공개 값만: 서명 **공개** 키·지문).

## 다섯 연산 ↔ 오너 CLI (`cmd/native-devices`)

| 연산 | CLI | 정책 변화 |
|---|---|---|
| 초기화 | `-init` | 빈 디렉터리에 revision 1(공 집합) 생성 |
| **E1 enroll-first** | `-enroll-first -input 후보` | 그 actor의 활성 기기가 0대일 때만. `active`, `out-of-band-fingerprint`, `approved_by` 없음 |
| **E2 add-device** | `-add-device -input 증거` | 새 기기 `active`, `trusted-device-fingerprint`, `approved_by={승인기기, 새 revision}` |
| **E3 revoke** | `-revoke <id> [-input 증거]` | `active`→`revoked` tombstone. 승인 증거는 선택적이며 `approved_by`가 아직 없는 기기의 tombstone에 1회 기록 |
| **E4 recover-all-lost** | `-revoke-all <actor>` | 그 actor의 모든 활성 기기를 tombstone으로. 새 방/새 그룹은 클라이언트 측(ReInit/PSK 아님) |
| **E5 set-roles** (#574) | `-set-roles <id> -roles registrar\|none [-input 증거]` | 활성 기기의 `roles`를 통째로 바꾼다. `-input`이 있으면 registrar 서명 증거(`RolesEvidence`)를 검증하고 플래그와 대조; 없으면 운영자 대역외 복구(증거 미기록) |

모든 변이는 `-expected-revision`로 현재 revision과의 정확한 CAS다. E1의 대역외 의식에서
비교할 값은 CLI 출력의 `fingerprint`다. `-inspect`와 모든 출력에 서명 키는 절대
포함되지 않는다(`roles`는 보인다). 전이 빌더(`ApplyEnrollFirst`·`ApplyAddDevice`·
`ApplySetRoles`·`SetRoles`·`Tombstone`·`FindApprover`)는 `internal/devicepolicy/apply.go`에
있고 릴레이 셀프서비스 라우트(#574 D1, `devices.go`)와 공유한다. 옛 "E5 restore-history"는 이
계약 밖의 읽기전용 아카이브 기능으로, 번호가 겹치지 않게 **E6**로 부른다.

### E5 증거 (`RolesPayloadWire`)

```
{"action":"set-roles","device_id":"<대상>","actor":"<actor>","roles":["registrar"],"base_revision":N}
```
서명 입력 = `"family-mls-v2/set-roles\0" ‖ sha256(canonical payload)` — E2/E3와 같은 도메인
분리, 다른 action. `roles`는 정렬·중복 없는 전체 목록(빈 배열 = 역할 없음, `null` 금지).
증거 파일/본문 = `{device_id, actor, roles, base_revision, signature[, approved_by]}`.

Rust 파사드 `policy_wire("sign_roles")`(#574 PR 2a, #579 — `archive/experiments/openmls-browser/src/policy.rs`,
durable lane·ios-ffi·host-core 공용)가 같은 바이트를 만든다: 입력 = UTF-8 JSON `{device_id, actor, roles, base_revision}`
(`action`은 파사드가 고정, 모르는 필드·`roles:null`·`base_revision` 0·식별자 문자집합 위반은 거부, 중복 역할은 하나로),
출력 = `u32le len ‖ canonical ‖ 64바이트 Ed25519 서명`(`sign_approval`과 같은 프레임; 클라이언트는 뒤 64바이트를
lowercase hex로 `signature`에 싣는다). 교차 검증은 세 겹이다 — ① Rust 쪽이 Go `RolesMessage` 값 2개(dev-a2/alice/base 3,
`["registrar"]`·`[]`)를 상수로 박고(`tests_v2.rs`), Go `internal/devicepolicy/roles_test.go`가 같은 두 값을 박는다;
② 고정 벡터 `archive/native-mls/tests/fixtures/ios-ffi-roles-vector.json`(합성 키, `FM_REGEN_ROLES_VECTOR=1`로 재생성)을
ios-ffi `policy_wire.rs`가 바이트 단위로 재생산하고 ③ Go `cmd/native-devices/roles_vector_test.go`가 그 벡터의 canonical·서명·
프레임을 `RolesMessage`·`ApplySetRoles`·실제 `-set-roles -input` 경로로 수락한다. 어느 쪽이 바뀌어도 테스트가 깨진다.

## 승인 증거 (B6 수정)

- canonical payload = 고정 필드 순서의 JSON(`ApprovalPayloadWire`) — Rust 파사드가
  동일 바이트를 만들어야 한다.
- 서명 입력 = `"family-mls-v2/<action>\0" ‖ sha256(canonical payload)`
  (#177 §3.6 도메인 분리; 서명자는 임의 바이트에 서명하는 oracle이 아니다).
- 승인자 = 정책에 기록된 공개 키로 식별되는 **활성·동일 actor·다른 기기**. E1로 들어온
  out-of-band 첫 기기도 활성 신뢰 기기다(대역외 의식으로 신뢰 획득 — §3.2 "활성 신뢰
  기기"의 범위). 자기 승인·타 actor 승인·폐기된 승인자는 거부.
- `approved_by.revision`은 그 승인이 허가한 정책 revision(등록이면 새 기기가 추가되는
  revision, 폐기면 tombstone revision)에 묶인다. 한 번 쓰인 `approved_by`는 불변.
- `approved_by`는 **관리 선언**이다. 사람이 실제로 지문을 비교했다는 암호학적 증명이
  아니다(`server/DEVICES.md` 원칙 유지).
- 폐기 서명(`-revoke` + `-input` 증거)은 대상에 아직 `approved_by`가 없을 때(E1 등록)
  만 받는다. E2로 등록된 기기는 등록 시 증거를 이미 썼으므로 plain revoke만 허용된다 —
  증거는 정책당 정확히 한 번 쓰인다.

## 릴레이 호출자 인증 (#177 §3 "CF Access JWT → actor", 리뷰 C1)

릴레이는 기본값 **`-access-mode required`**로 뜬다. 이 모드는 `-access-issuer`,
`-access-audience`, `-access-jwks`(로컬 파일 경로 또는 `https://` URL — CF Access는
`<issuer>/cdn-cgi/access/certs`)와 `-device-state`가 **모두** 있어야 하며 하나라도
없으면 시작을 거부한다(fail-closed). `-access-mode disabled`는 로컬 개발 전용이고 기동
로그에 큰 경고를 남긴다 — 그 모드에서는 어떤 클라이언트든 어떤 device로도 행동할 수 있다.
v2 smoke는 required 모드로 돈다(ES256 키를 만들어 JWKS 파일로 넘기고 기기별 토큰을 민팅).

- **토큰 위치**: `Cf-Access-Jwt-Assertion` 헤더. 없으면 `Authorization: Bearer <jwt>`
  (도구용 fallback). 둘 다 없거나 검증 실패 → **401 `{"error":"unauthorized"}`** — 본문에
  이유 없음, 로그에만 경로+이유. 토큰 검사는 **본문을 읽기 전에** 끝난다.
- **검증**(표준 라이브러리 `crypto/ecdsa`·`crypto/rsa`만): 헤더 `alg`는 ES256 또는
  RS256이어야 하고 `kid`로 JWKS 키를 고른다(키 종류와 alg 불일치 거부; P-256·RSA ≥2048만
  적재). `iss` 정확 일치, `aud`(문자열 또는 배열)가 설정값 포함, `exp` 필수·`nbf` 선택을
  **60초 leeway**로. 클레임 아이덴티티는 `sub`가 기본이고, 서비스 토큰(기계 레인 —
  `CF-Access-Client-Id/Secret`)은 `sub`가 비어 있고 `common_name`(Client-Id)에
  아이덴티티를 실으므로 그 값으로 폴백한다(G-M6); 둘 다 비어 있으면 그대로 401. 서명·
  `iss`·`aud`·시간 검사는 폴백과 무관하게 먼저 통과해야 한다 — `common_name`은 이미
  JWKS 검증을 지난 토큰 안에서만 신뢰한다. JWKS는 메모리에 캐시하고 모르는 `kid`가 오면
  **분당 최대 1회** 소스를 다시 읽는다(회전 대응; 재적재 실패 시 기존 키 유지).
- **아이덴티티 바인딩**: 요청이 행동한다고 주장하는 device(`events` POST의 `device`,
  `events` GET의 `?device=`, `keypackages` POST의 `device`, `keypackages` GET의
  `?consumer=` — `?device=`는 대상이지 호출자가 아니다 —, `/close`의 `?device=`,
  `GET /v2/rooms`의 `?device=`, `POST /v2/push/devices`의 `device`,
  `DELETE /v2/push/devices`의 `?device=` — #275)가
  정책상 **active이고 `subject ==` 클레임 아이덴티티(`sub`, 서비스 토큰은 폴백된
  `common_name`)**여야 한다. 모르는 device·revoked·타인의
  subject 전부 같은 **403 `{"error":"device_subject_mismatch"}`** — 어느 검사가 실패했는지
  드러내지 않는다(로그에는 device id와 이유만). 체인을 못 읽으면 500
  `device_policy_unavailable`. 트랜잭션 안의 M3b 정책 검사는 그대로 두 번째 선이다.
- **결과**: 인증이 켜지면 revoked 기기는 **GET도 403**이다(아래 M3b의 "POST-only 거부"는
  `disabled` 모드의 잔존 계약). 기기당 subject 하나·사람당 기기 N개이므로 같은 사람의
  토큰은 그 사람의 어느 active 기기로도 행동할 수 있다 — 기기 간 분리는 MLS 키가 한다.
- **`/close`**(§3.4 삭제 경로, B1): `POST /v2/rooms/{room}/close?device=<id>`. 바인딩된
  device가 그 방의 **추적 멤버**(`mls_members`)여야 한다 — 아니면 **403 `not_a_member`**,
  모르는 방은 **404 `no_such_room`**, 이미 닫힌 방을 멤버가 다시 닫으면 200(멱등).
  멤버가 하나도 시드되지 않은 방은 아무도 닫지 못한다(부트스트랩 전 방 이름 선점 DoS를
  막는 쪽을 택함; 파일 삭제는 운영자 몫). `disabled` 모드에서는 `?device=`만 요구한다.
- **앱 로그인 핸드오프**(#271 §12-C A, `applogin.go`): `GET /v2/app-login?state=<16..128 base64url>`.
  iOS 앱이 시스템 브라우저 시트(`ASWebAuthenticationSession`)로 이 주소를 열면 엣지가 평소대로
  Access 로그인을 처리하고 토큰을 주입한다; 릴레이는 위와 **같은 검증**을 통과한 토큰을 **고정**
  콜백 `hande://auth#jwt=<token>&state=<state>` 로 **302**(본문 없음, `Cache-Control: no-store`)
  한다. 리다이렉트 대상은 상수라 open redirect 가 될 수 없고, `state`는 앱이 만든 난수를 그대로
  돌려줘 앱이 자기 요청의 응답인지 확인한다(검사 순서: state 형식 400 → 토큰 401). 토큰은 fragment
  로만 간다(서버·리퍼러 로그에 남지 않음). 돌려준 토큰은 앱이 `CF_Authorization` 쿠키로 보내는
  바로 그 세션이다 — 새 권한을 만들지 않는다. **`required` 모드에서만 등록**되며 `disabled` 에서는
  404 다(돌려줄 엣지 토큰이 없다). 플래그·테이블 없음. 테스트 `applogin_test.go`.

## 릴레이 멤버십 강제 (M3b)

릴레이는 `-device-state <dir>`로 정책 체인에 붙는다. 기동 시 체인을 재생하지 못하면
**시작을 거부**하고(운영 중 손상은 쓰기 전부 500 `device_policy_unavailable` — fail-closed),
플래그가 없으면 강제 없이 구 동작을 유지하며 경고를 남긴다(`-access-mode required`는
이 플래그를 요구한다). 체인 읽기는 모든 쓰기 경로에서 커밋 트랜잭션 안에서 다시
이뤄진다(revoke와 POST의 경쟁 창을 트랜잭션으로 닫음).

- **모든 POST**(events, keypackages): 게시 device가 정책상 active여야 한다. 모르는
  device든 revoked든 **403 `device_not_allowed`**. 이 검사만으로는 GET을 막지 않는다
  (`disabled` 모드의 거부는 POST-only — 과거 로그는 읽히되 MLS 에포크가 해독 불가로
  만든다). required 모드에서는 위 아이덴티티 바인딩이 먼저 걸려 GET도 403이다.
- **application·welcome은 추적 멤버만**(리뷰 2차 G-H1, #231): 멤버십이 시드된 방에서
  추적 멤버가 아닌 active 기기(외부인, commit으로 제거된 기기)의 application/welcome
  POST는 **403 `not_a_member`**이고 아무것도 저장하지 않으며 커서를 만들지 않는다
  (판정은 K4·CAS보다 먼저 — 외부인에게 epoch 오라클 없음). 이전에는 통과시키고 게시자
  커서(0)를 만들어, 영원히 ack하지 않는 프루닝 게이트가 생겼다. 창립 commit 전에는
  구 동작(active면 게시 가능)이고, **창립 commit은 창립 목록에 없는 기기의 커서를
  삭제**한다 — 창립 전 게시자가 비멤버로 남아 게이트가 되지 않도록. `-device-state`
  없는 릴레이는 그대로다.
- **keypackage 소비·`/close`도 트랜잭션 안 재검사**(G-M3): `GET /keypackages`의
  `?consumer=`와 `/close`의 `?device=`는 핸들러 바인딩 뒤 **트랜잭션 안에서** 다시
  정책 active(403 `device_not_allowed`·500 `device_policy_unavailable`)여야 하고,
  멤버십이 시드된 방에서는 추적 멤버(403 `not_a_member`)여야 한다. 이전에는 아무
  active 기기나 모든 방의 타인 KeyPackage(기기당 4개)를 소진시켜 초대를 막을 수 있었다.
  창립 전 방은 창립자가 초대 대상의 KeyPackage를 가져와야 하므로 active면 소비 가능.
- **commit 외부 멤버 목록**: 릴레이는 MLS commit을 해석하지 않으므로, 클라이언트가
  post-commit 멤버 목록(`members: [{device, actor}...]`)을 outer JSON에 복제해 보낸다
  (§3.3). 강제 on 시 commit에 필수이고 sender가 목록에 있어야 하며 중복 device 금지 —
  구조 위반은 400. (클라이언트는 MLS 처리 후 outer와 내부 일치를 검증한다.)
- **승인 순서**: 인가는 K4 재생·CAS 읽기보다 **먼저**다. revoked/비멤버 sender는 현재
  epoch/revision을 409에서 훔쳐볼 수 없고, 허용된 sender의 바이트 동일 재시도는 그대로
  200 duplicate다.
- **부트스트랩**: 방의 첫 commit이 창립 멤버 목록을 시드한다. 시드되는 모든 device가
  정책상 active여야 하고, **인증된 sender 자신이 목록에 있어야 한다**(핸들러 400
  `commit_sender_not_listed` + 저장소 403 `commit_sender_not_member`의 이중선 — H3b).
  commit 본문 자체는 클라이언트가 검증한다(릴레이는 MLS를 해석하지 않는다, by design).
- **이후 commit**: sender는 추적 멤버여야 하고(403 `commit_sender_not_member`),
  추가되는 device는 정책상 active(403 `commit_member_not_active`)여야 한다. 그 actor가
  방 로스터에 있으면 어느 추적 멤버든 추가할 수 있다(새 기기는 기존 actor에). 로스터에
  **없는 새 actor**의 기기는 **창립 actor**(창립 commit 멤버 목록의 actor; sender
  device의 정책 actor 기준)가 보낸 commit에서만 추가된다 — 나중에 들어온 actor는 추적
  멤버여도 새 actor 추가 권한이 없다(403 `commit_actor_not_in_roster`) (#372: 두
  클라이언트 모두 창립 commit에 기기 두 개를 넣지 못해 3-actor 방이 불가능했던 문제).
  창립 actor 집합은 창립 commit 트랜잭션에서 `mls_rooms.founding_actors`(정렬·중복
  제거된 JSON 배열)에 기록되고, 열이 생기기 전에 창립된 방(NULL)은 `mls_members`에서
  `added_seq`가 최솟값인 행들의 actor로 유도해 첫 사용 시 채운다(commit 이벤트는
  프루닝되므로 이벤트 로그에서 유도하지 않는다).
- **복제 actor = 정책 actor**(G-H3): 부트스트랩이든 추가든, 새로 좌석을 받는 모든
  `members[]` 항목의 `actor`는 그 device의 정책 `actor`와 같아야 한다 — 아니면 **403
  `commit_actor_mismatch`**. 이전에는 클라이언트가 적은 actor만 로스터와 대조해서,
  멤버가 다른 사람의 기기를 로스터 actor 이름으로 끼워 넣을 수 있었고 창립 로그·
  `mls_members`가 거짓이 됐다.
- **제거된 멤버의 커서 유예(H3a)**: commit으로 제거된 device의 멤버 행은 같은
  트랜잭션에서 지워지지만 읽기 커서(`mls_cursors`)는 **지우지 않고** `removed_at`·
  `removed_seq`(제거 commit의 seq)로 표시한다. 그 커서는 (a) 그 기기가 자기 제거
  commit까지 읽어 ack하거나(`seq ≥ removed_seq`) (b) 유예
  `-removed-cursor-grace-seconds`(기본 7일)가 지날 때까지 프루닝 MIN에 계속 들어간다 —
  오프라인 중에 제거된 기기도 거기까지의 이벤트는 받을 수 있다. 추적 멤버가 아닌
  active 기기는 읽을 수는 있지만 **ack하면 403 `not_a_member`**이고 커서를 만들지
  않는다(프루닝 게이트가 되지 않음; 제거된 기기의 기존 커서는 유예 동안 ack로 전진만
  한다). 재추가되면 커서가 일반 reader로 되살아난다.
- **커서 = ack (M2, 후속 5)**: `GET /v2/rooms/{r}/events?device=&after=&limit=`는
  **커서를 움직이지 않는다** — `after`는 순수 읽기 오프셋이라, 응답이 유실돼도 같은
  `after`로 다시 받을 수 있다. 커서(application 이벤트 프루닝 게이트)는 같은 GET의
  **`?ack=<seq>`**로만 전진한다: 기기가 seq까지 **영속 처리했음**을 선언하면
  `cursor = max(현재, ack)`. `ack > last_seq`는 400 `bad_ack`, 음수·비숫자도 400
  `bad_ack`, 멤버십 추적 중 방에서 커서도 없고 추적 멤버도 아닌 기기는 403
  `not_a_member`(판정 순서: 멤버십 → 범위, 외부인에게 last_seq 오라클 없음). 응답의
  `cursor`는 요청 후의 ack 값(없으면 0). 프루닝 MIN은 ack 커서 기준이라 **읽고 ack하지
  않은 기기는 계속 보존을 막는다**. 클라이언트 규칙: 이벤트를 처리·영속한 뒤 그
  seq로 ack(브라우저 세션 저장소는 메시지마다 영속하므로 durable cursor = ack 값).
- **프루닝**: 정책을 떠난(revoke/소멸) device의 커서는 프루닝 계산에서 먼저 삭제된다.
  tombstone 기기가 application 이벤트를 영구 점유하지 않는다.

## 서버 안전성 (리뷰 1차, #177)

- **H1 JSON 깊이**: 엄격 디코더가 중첩 32 초과를 400 `json_too_deep`으로 거부한다
  (1 MiB `[[[[…` 본문도 재귀 폭주 없이 400).
- **H2 캡 전 프루닝**: events POST는 같은 트랜잭션에서 **프루닝 → 바이트 캡 측정 →
  insert** 순서다. stale application 이벤트로 가득 찬 방이 commit을 413으로 막지 않는다.
  events GET도 `?ack=`로 요청 기기의 커서가 전진하면 같은 트랜잭션에서 프루닝한다
  (ack가 보존 해제를 끌어낸다; 읽기만으로는 아님 — M2). **commit은 캡에서 면제**(리뷰
  2차 G-H2): ack하지 않는 reader가 방을 캡에 묶어 두면 그 reader를 내보내는 commit마저
  413이라 `-reset-room`밖에 남지 않았다. commit은 epoch를 올리므로 epoch 보존 창이
  개수를 묶고, welcome·application은 그대로 캡을 받는다. seq는 `mls_rooms.last_seq` 카운터에서 나온다 —
  `MAX(seq)`는 프루닝으로 비워진 테이블에서 되감길 수 있으므로 쓰지 않는다
  (구 파일은 열 때 열을 추가하고 backfill).
- **M4 한도**: POST 본문 ≤ 1 MiB(413 `body_too_large`; 방 캡은 총량에 별도 적용),
  `ReadHeaderTimeout 10s`·`ReadTimeout 30s`·`WriteTimeout 60s`·`IdleTimeout 120s`.
  events GET은 `?limit=`(기본 500, 최대 2000으로 클램프, 0 이하·비숫자는 400 `bad_limit`)
  페이지와 응답 `next_after`(스캔한 최고 seq — 필터된 Welcome 포함 — 를 다음 `?after=`로)를
  갖는다.
- **M5 keypackage 멱등성**: 같은 `(room, device, ref)`에 바이트 동일 재게시는 200
  `{"stored":0,"duplicates":n,"live":k}`(라이브 상한에 안 셈; `live`는 쓰기 뒤 미소비 개수, #380), 다른 바이트는 409
  `key_package_ref_conflict`. 소비된 ref도 정체성을 유지한다.
- **M6 SQLite**: DSN에 `_txlock=immediate`를 더해 모든 `db.Begin()`이 실제로
  BEGIN IMMEDIATE다(이전 주석은 그렇다고 했지만 deferred였다); `busy_timeout 5000` 유지.
- **L1 K4 재생 epoch**: commit의 바이트 동일 재시도(200 duplicate)는 201이 돌려준
  **post-commit epoch**를 돌려준다(저장된 epoch+1로 계산).
- **L8 식별자**: `device`, `targets[]`, `members[].device/actor`, `?device=`, `?consumer=`,
  그리고 **경로의 `{room}`과 `client_id`**(리뷰 2차 G-M2·G-H4) 전부 정책과 같은
  `[A-Za-z0-9_-]{1,64}`(`devicepolicy.IsIdentifier`). 위반은 400 `bad_identifier`(필드명만,
  값은 본문에 싣지 않음). mux가 디코딩한 경로 세그먼트를 그대로 넘기므로 방 이름
  검사 없이는 개행이 창립 로그 줄에, 유니코드 동형 문자가 선착순 방 이름 공간에 들어갔다.
- **열 형태 상한**(G-H4): 방 캡은 `bytes`만 세므로 그 밖의 저장 열은 형태로 묶는다 —
  `group_id`는 identifier 문자집합 ≤256(MLS group id 128바이트 hex), `targets` ≤32개,
  `members` ≤64개(400 `too_many_targets`/`too_many_members`). 이전에는 `client_id`·
  `group_id`가 비어 있지만 않으면 돼서 1 MiB 본문 한도 안에서 캡을 우회해 디스크를
  채울 수 있었다.
- **JWKS 재적재**(G-M5·L1): 모르는 `kid`의 재적재는 **마지막 시도 시각 기준**으로 분당
  1회(실패해도 센다 — kid는 서명 검증 전 값이라 공격자가 고른다), fetch는 verifier 락
  밖에서 돌아 아는 kid의 검증을 막지 않으며, 사용 가능한 키가 0개인 응답은 캐시를
  교체하지 않는다.
- **타이핑 표시 한도**(#562 PR A, `typing.go`): `POST /v2/rooms/{r}/typing`은 **메모리 전용**이다 —
  테이블·행·푸시(APNs)·호출별 로그가 없고 재기동하면 사라진다. 신호는 `TypingTTLSeconds`
  (기본 **6초**) 뒤 만료되고, 방당 타이핑 중인 기기는 **≤64**(`maxMembers`; 초과 기기는 조용히
  버리고 204), 같은 기기의 갱신은 마지막 수용 뒤 **1초** 안이면 무시한다(스팸해도 초당 맵
  쓰기 1회). 게이트는 keypackage 소비와 같다 — 방이 있어야 하고(404 `no_such_room`, 방을
  만들지 않음), 닫히지 않았고(410 `room_closed`), 기기가 정책 active(403 `device_not_allowed`)
  이며 시드된 방이면 추적 멤버(403 `not_a_member`); 체인 불가는 500 `device_policy_unavailable`.
  결과는 `GET …/events` 응답 `typing`(요청 기기 제외, 정렬, 절대 null 아님)에만 실리고 시드된
  방의 비멤버 reader에게는 **항상 `[]`**다. 본문 한도·엄격 JSON·식별자 규칙은 다른 POST와 같다.
  바이트 동일 재게시(200 duplicate)는 신호를 지우지 않고, 새 application 이벤트만 지운다.
- **읽음 위치는 actor 단위**(#571 B, `read.go`): `POST /v2/rooms/{r}/read` `{device, seq}` → 200 `{read_seq}`.
  릴레이는 `mls_read(room, actor, seq, updated_at)`에 **(방, actor)당 한 행**을 두고 `max(현재, seq)`로만
  올린다(줄지 않음, 재기동해도 남음) — 같은 사람의 PC가 읽으면 폰도 읽은 것이다. actor 는 요청 본문이나
  기기 ID 접두사가 아니라 **그 기기의 `mls_members.actor`**(commit 게이트가 정책 actor 와 같음을 강제한
  값, G-H3)에서 얻는다. 게이트는 typing 과 같다(404 `no_such_room` / 410 `room_closed` / 403
  `device_not_allowed` / 추적 멤버가 아니면 403 `not_a_member` — 시드 전 방은 actor 를 알 수 없어 역시
  `not_a_member`) 그리고 멤버십 판정 **뒤에** 범위 검사 400 `bad_seq`(`0..last_seq` 밖; 외부인에게
  last_seq 오라클 없음). `GET …/events` 응답 `read_seq`에 요청 기기 actor 의 값이 실린다(추적 멤버가
  아니거나 아직 아무 기기도 올리지 않았으면 0). seq 는 릴레이가 이미 아는 전체 순서라 E2EE 노출이 늘지
  않는다. 푸시(APNs)도 이 값을 본다: `application` 이벤트의 대상 선정(`pushTargets`)은 보낸 **기기**뿐
  아니라 보낸 기기와 같은 actor 의 기기(내 PC 글이 내 폰에 울리지 않게), 그리고 그 기기 actor 의
  `mls_read` 가 새 seq 이상인 기기를 뺀다. `welcome` 은 그대로다 — 같은 사람의 새 기기에 보내는
  초대가 막히면 안 된다. 시드 전 방(멤버 행 없음)은 종전대로 기기 단위다. 배지 수와 이미 뜬 알림
  제거(iOS `setBadgeCount`/`removeDeliveredNotifications`)는 후속.
- **대화방 순서는 actor 단위**(#715 room-order v1, `room_order.go`): `GET /v2/me/room-order?device=<id>` → 200
  `{rooms, revision, updated_at}`(저장된 적 없으면 `{"rooms":[],"revision":0,"updated_at":0}`) · `PUT /v2/me/room-order`
  `{device, rooms, base_revision}` → `base_revision` 이 현재 revision 과 같으면 저장하고 200 `{rooms, revision: N+1, updated_at}`,
  다르면 409 `{"error":"revision_conflict", rooms, revision, updated_at}`(현재 값 — `revision` 0 도 실린다; 클라이언트는 이것을
  채택). 릴레이는 `actor_room_order(actor PK, rooms JSON 배열, revision, updated_at)`에 **actor당 한 행**을 둔다. 방 단위가
  아니므로 actor 는 `mls_members` 가 아니라 **그 기기의 정책 체인 기록 `actor`**(`policyActor`)다 — 본문·기기 ID 접두사에서
  추측하지 않는다. 앞단은 `/read`·`/mute`·`GET /v2/devices/candidates` 와 같다: JWT(401 `unauthorized`) → `device`(400
  `device_required`/`bad_identifier`) → `bindDevice`(활성 기기 + subject = JWT subject, 아니면 모르는·폐기·남의 기기 모두 403
  `device_subject_mismatch`; 그 사이 폐기 경합은 403 `device_not_allowed`; 체인 불가 500 `device_policy_unavailable`). 본문은
  엄격 JSON, `rooms`·`base_revision` 필수(400 `rooms_required`/`base_revision_required`, 음수 400 `bad_request`), `rooms`
  ≤ **64**(400 `too_many_rooms`, `max`), 각 항목 식별자(400 `bad_identifier` `detail: rooms`), 중복 400 `duplicate_room`.
  멤버가 아닌 방 ID도 저장한다(목록은 클라이언트가 자기 방만 거른다 — 릴레이는 남의 정보를 내주지 않는다). 라우트는 인증 +
  기기 저장소가 둘 다 있을 때만 있고(없으면 404 = 옛 릴레이 → 클라이언트는 로컬 순서만), 테이블은 같은 sqlite 파일이라
  스냅샷·복원에 그대로 포함된다. `-reset-room` 은 이 행을 건드리지 않는다(없어진 방 ID 는 클라이언트가 무시).
- **사람 닉네임은 actor 단위**(#1077 nickname v1, `nickname.go`): `PUT /v2/me/nickname` `{device, nickname}` → 200
  `{actor, nickname, updated_at}` — 그 기기의 **정책 체인 기록 actor**(`policyActor`) 행에 저장하고(마지막 저장이 이긴다, revision 없음),
  `nickname: ""` 이면 지운다(클라이언트는 기본 이름 표 → actor 로 되돌아간다). `GET /v2/nicknames?device=<id>` → 200
  `{"nicknames":{<actor>:<닉네임>…},"updated_at":<최근 변경 unix>}`(아무것도 저장된 적 없으면 `{"nicknames":{},"updated_at":0}`) —
  **릴레이의 모든 actor**(가족 전체, 지운·설정 안 한 actor 는 빠짐). 기기가 모두 폐기된 actor 의 닉네임도 남는다(지난 글의 이름).
  앞단은 room-order 와 같다: JWT(401 `unauthorized`) → `device`(400 `device_required`/`bad_identifier`) → `bindDevice`(403
  `device_subject_mismatch`; 경합 폐기 403 `device_not_allowed`; 체인 불가 500 `device_policy_unavailable`) — 그래서 **남의 닉네임은
  바꿀 수 없다**. 본문은 엄격 JSON, `nickname` 필수(400 `nickname_required`, `null`·문자열 아님은 400 `bad_request`). 닉네임 규칙(클라이언트도
  같은 규칙): 앞뒤 Unicode 공백 없음, **1~20 코드포인트**, C0/C1 제어문자 · bidi 제어문자(FILE-V2 저장 이름 규칙과 같은 U+061C·U+200E·U+200F·
  U+202A–202E·U+2066–2069) · U+2028·U+2029 · 보이지 않는 문자 U+200B·U+2060·U+FEFF 금지, 글자·숫자·기호·문장부호가 하나 이상
  (변형 선택자·결합 기호만은 안 됨); ZWJ·변형 선택자를 쓰는 이모지는 허용. 위반은 400 `bad_nickname`(`detail` 에 이유).
  테이블 `actor_nickname(actor PK, nickname, updated_at)` — 지우기는 빈 `nickname` 으로 행을 남겨 `updated_at` 이 계속 앞으로 간다.
  클라이언트는 **사람에게만** 이 값을 쓴다(에이전트·알림 봇 actor 는 고정 이름 표 그대로). 메시지 보낸이는 여전히 MLS 자격 증명이고
  닉네임은 표시 이름만 바꾼다. 라우트 조건은 room-order 와 같다(인증 + 기기 저장소, 없으면 404 → 클라이언트는 기본 표만).
- **봇 닉네임은 봇 소유자가**(#1077 v1.1, `actor_owners.go`): 정책 체인으로는 봇 주인을 알 수 없다(봇 기기는 운영자 지문 확인
  `out-of-band-fingerprint` 로 등록돼 `approved_by` 가 없고, 봇의 `--owner-actor` 는 봇 로컬 설정). 그래서 주인은 **운영자 파일**
  `-actor-owners` 로 둔다: `{"version":1,"owners":{"<봇 actor>":"<주인 actor>"…}}` — 양쪽 actor 식별자, 자기 소유 금지, 주인이 다시
  소유되는 사슬 금지, 엄격 JSON, 64 KiB 이하(어기면 파일 전체 거부). 릴레이는 파일 크기·수정 시각이 바뀌면 다시 읽는다(재기동 없음).
  파일이 있으면: `PUT /v2/actors/{actor}/nickname` `{device, nickname}` → 200 `{actor:<봇>, nickname, updated_at}` — 그 기기의
  체인 actor 가 `owners[actor]` 일 때만, 아니면(다른 사람·목록에 없는 actor·봇 자신) 403 `not_owner`. 규칙·400·인증 코드는
  `PUT /v2/me/nickname` 과 같고 `actor` 경로 값이 식별자가 아니면 400 `bad_identifier`(`detail: actor`). 소유된 actor 기기의
  `PUT /v2/me/nickname` 은 403 `owned_actor`(봇은 자기 이름을 못 바꾼다). `GET /v2/nicknames` 에 `"owners":{<봇>:<주인>}` 이 붙고,
  소유된 actor 의 닉네임은 **지금 주인이 쓴 값만** 나온다(`actor_nickname.set_by`: 사람 자신 또는 봇 주인 — 봇이 목록에 오르기 전
  스스로 쓴 값·이전 주인의 값은 저장은 남고 안 나온다). 파일을 못 읽거나 규칙 위반이면 주인 경로는 500 `actor_owners_unavailable`
  (fail closed, 로그), GET 은 `owners` 를 빼고, 사람 닉네임은 그대로 동작한다. `-actor-owners` 없이 띄우면 주인 경로는 404, GET 에
  `owners` 없음. 클라이언트는 **`owners` 에 있는 actor 의 값만** 에이전트·알림 봇 이름으로 쓴다(`owners` 없는 v1 릴레이에서는 봇이
  스스로 넣은 값일 수 있으니 고정 이름 표 그대로).

### 리뷰 2차 Low 묶음 (#231 배치 f)

- **JWKS 리다이렉트**: https URL 소스의 fetch는 리다이렉트를 최대 3회 따르고 **https가
  아닌 hop은 요청 전에 거부**한다(키 집합을 평문으로 요청하지 않음). 거부된 재적재는
  캐시를 바꾸지 않는다.
- **JWT 수명 상한**: `exp`는 `now + 31일(+leeway)`를, `iat`가 있으면 `now + leeway`와
  `exp − iat ≤ 31일`를 넘을 수 없다(401 `lifetime too long` / `issued in the future`,
  사유는 로그에만). 31일은 CF Access가 발급할 수 있는 가장 긴 세션 — 이 계정의 앱은
  전부 730h 세션(2026-10-02 실측, #243 G-M6)이라 24h 기본값이면 실토큰이 전부 401이었다.
  `-access-max-lifetime-seconds`는 **조이는** 용도(기본값보다 넓힐 수 없는 것은 아니지만
  제품 상한을 넘길 이유가 없다).
- **commit/welcome 보존**: `-commit-welcome-keep-epochs`(기본 8) 밖의 commit/welcome은
  application과 같은 게이트 — **모든 known reader의 ack 커서가 지난 것만** — 로 지운다.
  오프라인 멤버가 돌아와서 자기 epoch부터 따라잡을 수 있게 하기 위해서다.
  `-commit-welcome-hard-max-epochs`(기본 256)는 커서와 무관한 백스톱: 그만큼 뒤처진
  reader는 어차피 새 Welcome이 필요하다(commit은 캡 면제라 백스톱 없이는 ack 안 하는
  reader가 영구 점유). GET 응답의 **`first_seq`**(방에 남은 최소 seq, 비면 0)로
  reader는 `after < first_seq − 1`이면 자기가 못 본 역사가 지워졌음을 안다 —
  연속인 척하지 말고 재참여해야 한다.
- **미시드 방 ack**: 커서 행이 없는 기기는 **로스터에 앉은 멤버일 때만** ack로 커서를
  만든다. 미시드 방(창립 commit 전·로스터 없음)의 정당한 reader(게시자·Welcome 대상)는
  이미 `registerCursor` 행을 가지므로, 그 밖의 기기의 ack는 멤버십 추적 중 시드된
  방이면 403 `not_a_member`, 아니면 **무시되고 `cursor: 0`**(행 없음, 프루닝 게이트
  아님). 새로 만든 커서가 0이면 전진으로 치지 않아 프루닝을 돌리지 않는다.
- **GET 페이지 바이트 예산**: 한 페이지의 `bytes` 합은 8 MiB를 넘지 않는다(`limit`
  2000 × 64 MiB 방 = base64 ~86 MiB가 60 s write timeout 안에 나가던 문제). 예산을
  넘길 행 **앞에서** 끊고 `next_after`는 끊기 전 마지막 스캔 행이라 다음 요청이 정확히
  거기서 이어진다(빠짐·중복 없음). 첫 행은 항상 돌려준다.
- **`-reset-room` 드라이런은 읽기 전용**: 도구는 `openStore`(CREATE TABLE/ALTER TABLE)를
  거치지 않고 파일을 **있는 그대로** 연다 — 드라이런은 `mode=ro`, `-yes`도 스키마
  초기화 없이 쓰기 연결만. M3 이전 파일에 없는 테이블은 0으로 센다. 드라이런 뒤
  파일 sha256이 같다(테스트).
- **`-access-mode disabled`는 loopback 전용**: `-addr`가 127.0.0.0/8·`::1`·`localhost`가
  아니면(``""``·`0.0.0.0`·`::`·LAN 주소) 기동을 거부한다. 인증 없는 릴레이가 네트워크에
  노출될 조합은 로컬 개발이 아니다.
- 테스트 공백 메움: JWKS 소스가 멈춘 동안 모르는 kid N건 동시 요청 → fetch 1회,
  아는 kid 검증은 막히지 않음, 500 뒤 전부 401, 간격 안 재fetch 없음(`-race`); ack 안
  하는 reader가 방을 캡에 묶음 → 제거 commit 수용 → 유예 뒤 커서 삭제·프루닝 → 게시
  재개·제거된 기기는 403(복구 전 과정).

멤버십은 `mls_members(room, device, actor, added_seq)`에 커밋 insert와 같은
BEGIN IMMEDIATE 트랜잭션으로 기록된다(B2/B3 규율 유지). v2 릴레이 smoke
(`native_v2_relay_smoke.py`)은 M3c에서 `-device-state` 강제 모드로 전환됐다 —
정책 체인은 실제 owner CLI(native-devices)로 만들고, E2 승인 증거는 브라우저
파사드가 서명하며, commit은 post-commit 멤버 목록을 outer JSON에 복제한다.

## 구 바이너리 거부 (검증됨)

운영 v1 정책은 v4 모양을 구조적으로 거부해야 하고, 그렇다:
`server/internal/access`의 `TestPolicyRejectsNativeV4Shape` — `version:4`, `approved_by`
필드, `trusted-device-fingerprint` acceptance, actor당 2번째 기기를 전부 `ErrConfig`
거부(엄격 디코더 미허용 키 + `config()` 버전 1–3 한정). 이 PR은 v1–v3 수용 경로를
의도적으로 건드리지 않았다. `successors.go`·`activation.go` 관리 CLI 정리는 별도 범위.

## fail-closed와 CAS

- 조작된 policy 바이트, 깨진 백링크, 위조된 다음 revision, nlink>1·symlink 상태 파일,
  남은 `pending-*`, 이물 파일 → 체인 읽기가 `ErrDevicePolicyState`로 거절하고 **어떤
  쓰기도 하지 않는다**(상태는 점검용으로 보존; 복구는 수동).
- CAS 불일치는 `ErrDevicePolicyConflict`. 직전 결과와 **바이트 동일**한 재시도만 기존
  revision을 그대로 반환한다(K4) — 체인이 더 진행됐으면 충돌이다.
- 동시 커밋에서 정확히 하나가 이긴다(`-race` 테스트).

### iOS 확장: 방 목록·푸시 (#275 L2 ②, CONTRACTS §2.3)

- **방 목록**(`GET /v2/rooms?device=`): 기기가 tracked member이거나, 커서(게시·Welcome
  타깃·ack)나 keypackage를 가진 방만, 필드 6개(`room, epoch, revision, member,
  keypackages_outstanding, closed`)만 돌려준다 — 이벤트·명단·group id·creator 없음. `member`는
  M3b가 켜진 방에서는 tracked member, 꺼진 방(tracked 명단 없음)에서는 commit으로 제거되지
  않은 커서. 닫힌 방은 `closed:true`로 남긴다. 최대 500개.
- **등록**(`POST /v2/push/devices`): 엄격 JSON, `apns_token`은 표준 base64(1~100바이트),
  `topic`은 번들 ID 문자집합(`[A-Za-z0-9.-]`, 빈 라벨 없음, ≤155). `-apns-topics`가 있으면 그
  목록만 허용(400 `topic_not_allowed`). 같은 device의 재등록은 덮어쓰기(토큰 회전), 204 멱등.
  `DELETE`는 행이 없어도 204.
- **Android 등록**(#904 G3): 같은 경로에 `apns_token` 대신 `fcm_token`(문자열, 1~4096자, 공백·제어·비ASCII
  없음)을 보낸다. 둘 중 **정확히 하나** — 둘 다 있으면 400 `push_token_conflict`, `fcm_token`이
  형식에 안 맞으면 400 `bad_fcm_token`. 이때 `topic`은 애플리케이션 id 문자집합(`[A-Za-z0-9._]`)이고
  허용 목록은 `-apns-topics`를 같이 쓴다. `fcm_token`이 없는 본문은 G3 이전과 똑같이 처리한다
  (오류 코드 포함). 행에는 `platform`(`apns`|`fcm`)이 남고, G3 이전 행은 모두 `apns`다(열 추가
  마이그레이션, 기본값 `apns`).
- **전송**: 새(중복 아님) application·welcome 이벤트가 커밋된 뒤, `s.mu`·트랜잭션 **밖**의
  goroutine에서 보낸다(POST 응답을 막지 않음). 대상 = 등록된 기기 중 발신 기기를 뺀, 그 방의
  tracked member이거나 제거되지 않은 커서를 가진 기기 중 커서 < 새 seq. commit은 보내지 않는다
  (alert 푸시는 알림을 반드시 띄우는데 명단 변경은 새 메시지가 아니다). 페이로드는
  `{"aps":{"mutable-content":1,"alert":{"loc-key":"NEW_MESSAGE"},"thread-id":"<room>"},"room":"<room>","seq":N}`
  — 평문·암호문·발신자 없음.
- **Android 전송**(#904 G3, `-fcm-service-account`): 대상 선정은 위와 같고 보낼 때만 플랫폼으로
  나눈다. FCM HTTP v1 **data-only** 메시지
  `{"message":{"token":"…","data":{"room":"<room>","seq":"N"},"android":{"priority":"HIGH","ttl":"86400s","restricted_package_name":"<topic>"}}}`
  — APNs 페이로드와 같은 정보뿐이다(알림 문구는 앱이 직접 만든다). 인증은 서비스 계정 키로 서명한
  RS256 JWT를 Google 토큰 엔드포인트에서 access token으로 바꿔 메모리에만 최대 55분 두고, 401이면
  한 번 새로 받아 다시 보낸다. FCM이 `UNREGISTERED`라고 답한 토큰은 그 토큰이 아직 현재 값일 때만
  지운다(오류 코드 없는 404·400은 지우지 않는다 — 프로젝트 id가 틀려도 등록이 사라지지 않게).
- **자격이 없는 플랫폼**: `-apns-key`가 없으면 `apns` 행을, `-fcm-service-account`가 없으면 `fcm` 행을
  저장만 하고 보내지 않는다. 한 플랫폼의 행을 다른 플랫폼 발송기로 넘기지 않는다.
- **APNs 인증**: `.p8`(PKCS#8 P-256, 리포 밖, 0600 아니면 기동 거부) → ES256 provider 토큰
  (`kid`=key id, `iss`=team id), 50분 캐시(Apple: 1시간 만료·20분 미만 재발급 스로틀), 403
  `ExpiredProviderToken`/`InvalidProviderToken`이면 다음 전송에서 재발급. 표준 라이브러리만
  (HTTP/2 `ForceAttemptHTTP2`, 리다이렉트 비추종, 10초 타임아웃, 응답 4 KiB 상한).
- **실패**: 로그만(`apns room= seq= device= status= reason=`, 토큰 값은 로그에 없음). 410
  `Unregistered`·400 `BadDeviceToken`/`DeviceTokenNotForTopic`이면 그 토큰이 **아직 현재 값일
  때만** 행을 지운다(사이에 들어온 회전을 지우지 않음). 재시도 없음.

## 증명하지 않는 것

- 릴레이가 revoke 이후 그 device의 요청을 거부하는 것 — **M3b + C1에서 증명**(위
  섹션, Go HTTP·단위 테스트), v2 smoke이 등록된 기기로 종단 재확인(required 모드:
  event·keypackage POST와 GET 전부 403 `device_subject_mismatch`, 새 에포크는 해독
  불가; 토큰 없음 401, 타인 subject 403, `/close` 비멤버 403·멤버 200·이후 410).
- CF Access 자체(실제 발급자·실제 `sub`) — smoke는 ES256 키 하나로 CF Access를
  대역한다. 검증 코드는 발급자를 모르고 JWKS·iss·aud만 안다.
- MLS `Add`/`Remove` commit과 Welcome — 클라이언트(M3c 파사드). 릴레이는 outer
  복제 목록만 검증하며 outer·내부 불일치 검증은 클라이언트 몫이다.
- v2 릴레이 smoke의 등록된 기기 전환 — M3c PR에서 완료: E1·E2 등록(두 지문 화면
  일치 확인), E2·E3 폐기 증거(브라우저 서명 → Go CLI 검증), E4 revoke-all과 대체 기기의
  새 방. 남는 것은 지문 비교 UI의 **실제 대역외 비교 수행** — 사람.
- tombstone 정리(체크포인트 뒤에도 폐기 기록은 남는다 — 기기 기록 상한은 그대로), E5 restore-history, 파일·봇(M5).
- 브라우저/실기기 동작 — 이 유닛은 순수 서버 측 Go다.
- 실제 APNs 전송(Apple 엔드포인트·실 `.p8`·실 기기 토큰) — Go 테스트는 HTTP/2 TLS 가짜
  서버로 경로·헤더·ES256 서명·페이로드 바이트·410 정리를 검사한다. 실 전송은 파이널라이저
  D 단계(#275 수용 기준). 푸시 대상 선정은 커서가 뒤처진 기기 가운데 보낸 actor 가 아니고
  actor 읽음 위치(`mls_read`)가 seq 앞인 기기다; 커서에 반영되지 않은 다른 경로의 읽음은 알 수
  없다 — 알림 중복은 NSE가 seq로 거른다.
- 쿠키 기반 CF Access 세션에서의 교차 사이트 요청(G-M8): `GET /events?ack=`·`GET
  /keypackages`는 상태를 바꾸는 GET이고 `/close`는 본문 없는 POST다. 호출자 인증은
  헤더 토큰(`Cf-Access-Jwt-Assertion`/`Bearer`) 전제이며, 브라우저 쿠키 세션으로
  릴레이를 직접 노출하는 배치는 이 계약 밖이다.

## 운영자 복구: 방 초기화 (`-reset-room`, 리뷰 H3)

방 이름은 인증된 기기 사이에서 **선착순**이다(창립 commit이 로스터를 정함). 프로토콜(라우트·방 id
규칙)은 바꾸지 않고, 이름 선점·창립 실수는 오프라인 운영자 도구로 복구한다.

- 창립 commit은 info 로그로 남는다: `room <r> founded: sender=<device> actor=<actor> seq=<n> members=<device(actor),…>` — 선점 감사.
- 릴레이는 데이터 디렉터리에 **배타 잠금**(`native-mls-v2.lock`, flock)을 수명 동안 잡는다. 같은 디렉터리로
  두 번째 릴레이나 아래 도구를 열면 `data dir is locked by another process`로 거부된다.
- 절차: 릴레이 정지 → `<v2 릴레이 바이너리(archive/native-mls/server 빌드)> -data-dir <dir> -reset-room <room>`(dry run: 테이블별 삭제 예정 행 수 출력,
  종료 코드 2) → 확인 후 `-yes`를 붙여 재실행(한 트랜잭션으로 `mls_events`·`mls_keypackages`·`mls_members`·
  `mls_cursors`·`mls_blobs`·`mls_read`·`mls_rooms`의 그 방 행만 삭제, 종료 코드 0) → 릴레이 재기동. DB 파일이 없으면 만들지 않고 거부.
- 효과: 그 방의 순서·epoch·멤버·커서를 릴레이가 완전히 잊는다 → 클라이언트는 **새 MLS 그룹**으로 다시 창립해야
  한다(옛 방 기록은 클라이언트 쪽 읽기전용 보관). 접근 플래그(`-access-*`)는 필요 없다(리스너를 열지 않음).
- DB 변경이므로 운영 노드에서는 **사전 백업 + 오너 승인** 후 실행한다.

