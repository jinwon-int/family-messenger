//! 스파이크 A 호스트 게이트 (#271 §12-A): 봇 `tests/native_facade_link.rs` 의 두 시나리오를
//! **FFI 객체(`MlsDevice::dispatch`)** 를 통해 반복한다. 이 테스트가 깨지면 "브라우저·봇·iOS 가 한 파사드"라는
//! 전제가 깨진 것이다. 프레이밍 규칙은 봇 테스트와 글자 그대로 같다.
use family_mls_ios_ffi::{decrypt_format, methods, MlsDevice, MlsError};

fn ok<T>(result: Result<T, MlsError>, what: &str) -> T {
    match result {
        Ok(value) => value,
        Err(err) => panic!("ffi rejected: {what}: {err}"),
    }
}

/// `encrypt`: `u32le len ‖ room ‖ u32le len ‖ client_id ‖ plaintext`.
fn frame(room: &str, client_id: &str, plaintext: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    out.extend_from_slice(&(room.len() as u32).to_le_bytes());
    out.extend_from_slice(room.as_bytes());
    out.extend_from_slice(&(client_id.len() as u32).to_le_bytes());
    out.extend_from_slice(client_id.as_bytes());
    out.extend_from_slice(plaintext);
    out
}

/// `decrypt` 입력: `u32le len ‖ room ‖ ciphertext`.
fn frame_room(room: &str, ciphertext: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    out.extend_from_slice(&(room.len() as u32).to_le_bytes());
    out.extend_from_slice(room.as_bytes());
    out.extend_from_slice(ciphertext);
    out
}

/// `decrypt` 출력(`DECRYPT_FORMAT` 2): `u32le len ‖ sender_device ‖ u32le len ‖ client_id ‖ plaintext`.
fn frame_decrypt(sender_device: &str, client_id: &str, plaintext: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    out.extend_from_slice(&(sender_device.len() as u32).to_le_bytes());
    out.extend_from_slice(sender_device.as_bytes());
    out.extend_from_slice(&(client_id.len() as u32).to_le_bytes());
    out.extend_from_slice(client_id.as_bytes());
    out.extend_from_slice(plaintext);
    out
}

fn call(device: &MlsDevice, method: &str, input: &[u8]) -> Result<Vec<u8>, MlsError> {
    device.dispatch(method.to_owned(), input.to_vec())
}

#[test]
fn two_devices_roundtrip_through_the_ffi_object() {
    assert_eq!(decrypt_format(), 2, "host parser pins decrypt framing 2");
    assert!(methods().iter().any(|m| m == "stage_commit"), "durable-lane commit staging is exposed");

    let owner = ok(MlsDevice::new("owner-iphone".into()), "owner new");
    let peer = ok(MlsDevice::new("owner-pc".into()), "peer new");

    let peer_kp = ok(call(&peer, "key_package", &[]), "peer key package");
    assert_eq!(ok(peer.key_packages_outstanding(), "outstanding"), 1);
    ok(call(&owner, "create", &[]), "owner creates group");
    let welcome = ok(call(&owner, "invite", &peer_kp), "owner invites peer");
    ok(call(&peer, "join", &welcome), "peer joins");

    let to_peer = ok(call(&owner, "encrypt", &frame("room-a", "owner-iphone", b"hello pc")), "owner encrypt");
    let got = ok(call(&peer, "decrypt", &frame_room("room-a", &to_peer)), "peer decrypt");
    assert_eq!(got, frame_decrypt("owner-iphone", "owner-iphone", b"hello pc"));

    let to_owner = ok(call(&peer, "encrypt", &frame("room-a", "owner-pc", b"hello iphone")), "peer encrypt");
    let got = ok(call(&owner, "decrypt", &frame_room("room-a", &to_owner)), "owner decrypt");
    assert_eq!(got, frame_decrypt("owner-pc", "owner-pc", b"hello iphone"));
}

#[test]
fn export_import_resumes_identity_and_rejects_foreign_identity() {
    let owner = ok(MlsDevice::new("owner-iphone".into()), "owner new");
    let peer = ok(MlsDevice::new("owner-pc".into()), "peer new");
    let peer_kp = ok(call(&peer, "key_package", &[]), "peer key package");
    ok(call(&owner, "create", &[]), "create");
    let welcome = ok(call(&owner, "invite", &peer_kp), "invite");
    ok(call(&peer, "join", &welcome), "join");
    let before = ok(call(&owner, "encrypt", &frame("room-a", "owner-iphone", b"before")), "encrypt before");
    ok(call(&peer, "decrypt", &frame_room("room-a", &before)), "decrypt before");

    // 프로세스 종료(NSE/앱 교대) — 살아남는 것은 export_state 바이트뿐.
    let exported = ok(peer.export_state(), "export");
    assert!(MlsDevice::import_state("owner-pc-2".into(), exported.clone()).is_err(), "foreign identity rejected");
    let resumed = ok(MlsDevice::import_state("owner-pc".into(), exported), "import");
    assert_eq!(ok(resumed.public_key(), "pk"), ok(peer.public_key(), "pk"), "restart must not mint a new identity");
    assert_eq!(ok(resumed.fingerprint(), "fp").len(), 64, "fingerprint is sha256 hex");
    assert_eq!(ok(resumed.fingerprint(), "fp"), ok(peer.fingerprint(), "fp"));

    let after = ok(call(&owner, "encrypt", &frame("room-a", "owner-iphone", b"after restart")), "encrypt after");
    let got = ok(call(&resumed, "decrypt", &frame_room("room-a", &after)), "resumed decrypt");
    assert_eq!(got, frame_decrypt("owner-iphone", "owner-iphone", b"after restart"));
    let echo = ok(call(&resumed, "encrypt", &frame("room-a", "owner-pc", b"after restart")), "resumed encrypt");
    let got = ok(call(&owner, "decrypt", &frame_room("room-a", &echo)), "owner decrypt echo");
    assert_eq!(got, frame_decrypt("owner-pc", "owner-pc", b"after restart"));
}

/// #1006: `epoch()` 는 이 기기 MLS 그룹의 epoch 를 그대로 내준다 — 그룹이 없으면 None, commit merge·Welcome join 이 올리고,
/// application 암복호는 그대로 두며, export/import 를 건너도 같고, 거부된 연산 뒤에도 같다. iOS `RoomSyncEngine` 의
/// 어긋남 판정(#813 S1·#942 S4)이 이 값을 릴레이 epoch 와 견준다.
#[test]
fn epoch_follows_the_group_and_survives_restart_and_rollback() {
    let owner = ok(MlsDevice::new("owner-iphone".into()), "owner new");
    let peer = ok(MlsDevice::new("owner-pc".into()), "peer new");
    assert_eq!(ok(owner.epoch(), "epoch"), None, "no group yet");
    assert_eq!(ok(peer.epoch(), "epoch"), None, "no group yet");

    let peer_kp = ok(call(&peer, "key_package", &[]), "peer key package");
    assert_eq!(ok(peer.epoch(), "epoch"), None, "a key package is not a group");
    ok(call(&owner, "create", &[]), "create");
    assert_eq!(ok(owner.epoch(), "epoch"), Some(0), "a new group starts at epoch 0");

    let welcome = ok(call(&owner, "invite", &peer_kp), "invite");
    assert_eq!(ok(owner.epoch(), "epoch"), Some(1), "the merged add commit moved the group");
    ok(call(&peer, "join", &welcome), "join");
    assert_eq!(ok(peer.epoch(), "epoch"), Some(1), "a Welcome joins at the epoch after its commit");

    let ct = ok(call(&owner, "encrypt", &frame("room-a", "owner-iphone", b"hi")), "encrypt");
    ok(call(&peer, "decrypt", &frame_room("room-a", &ct)), "decrypt");
    assert_eq!(ok(owner.epoch(), "epoch"), Some(1), "application messages do not move the epoch");
    assert_eq!(ok(peer.epoch(), "epoch"), Some(1), "application messages do not move the epoch");

    // 프로세스 교대(App↔NSE): 살아남는 것은 export_state 바이트뿐 — epoch 는 그 안에 있다.
    let resumed = ok(MlsDevice::import_state("owner-pc".into(), ok(peer.export_state(), "export")), "import");
    assert_eq!(ok(resumed.epoch(), "epoch"), Some(1), "restart keeps the group epoch");

    // 거부된 연산은 스냅샷으로 되돌아간다 — epoch 도 그대로다(퇴역한 기기의 None 이 새어 나오지 않는다).
    call(&peer, "decrypt", &frame_room("room-a", b"not a ciphertext")).expect_err("garbage must be rejected");
    assert_eq!(ok(peer.epoch(), "epoch"), Some(1), "a rejected operation leaves the epoch alone");
    // 읽기 전용: epoch() 는 상태를 바꾸지 않는다.
    let before = ok(peer.export_state(), "export before");
    let _ = ok(peer.epoch(), "epoch");
    assert_eq!(ok(peer.export_state(), "export after"), before, "epoch() is a pure read");
}

#[test]
fn rejected_operation_rolls_back_to_the_snapshot() {
    let owner = ok(MlsDevice::new("owner-iphone".into()), "owner new");
    ok(call(&owner, "create", &[]), "create");
    let fp = ok(owner.fingerprint(), "fp");
    // 잘못된 Welcome 바이트로 join → 파사드 거부 → 기기는 스냅샷으로 복원되어 계속 쓸 수 있어야 한다.
    let err = call(&owner, "join", b"not a welcome").expect_err("garbage welcome must be rejected");
    assert!(matches!(err, MlsError::Rejected { .. }), "facade rejection surfaces as Rejected: {err}");
    assert_eq!(ok(owner.fingerprint(), "fp after rollback"), fp, "identity survives a rejected op");
    let kp = ok(call(&owner, "key_package", &[]), "device still usable after rollback");
    assert!(!kp.is_empty());
    // 기기 지문은 dispatch 가 아니라 `fingerprint()` — dispatch 목록 밖 이름은 Invalid(호스트 전제 위반).
    let unknown = call(&owner, "fingerprint", &[]).expect_err("fingerprint is not a dispatch method");
    assert!(matches!(unknown, MlsError::Invalid { .. }));
}
