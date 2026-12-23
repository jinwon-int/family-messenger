use super::*;
use super::steward::{load_identity, load_room, rooms_on_disk, write_identity};
use super::typing::{TypingStep, TYPING_MAX_FAILURES, TYPING_READ_TIMEOUT, TYPING_REFRESH};
use room::MlsGroup as _;

#[test]
fn an_unchanged_status_line_is_repeated_only_now_and_then() {
    let line = |cursor: i64| serde_json::json!({ "event": "status", "rooms": [{ "room": "r", "cursor": cursor }] });
    let start = Instant::now();
    let at = |secs: u64| start + Duration::from_secs(secs);
    let mut status = StatusLine::default();
    assert_eq!(status.due(line(1), at(0)), Some(&line(1)), "the first line is printed at once");
    assert_eq!(status.due(line(1), at(1)), None);
    assert_eq!(status.due(line(2), at(2)), Some(&line(2)), "a change is printed at once");
    assert_eq!(status.due(line(2), at(21)), None, "the repeat counts from the last printed line");
    assert_eq!(status.due(line(2), at(22)), Some(&line(2)));
}

/// A bare test `Device` on either side of the exchange, through the bot's
/// own adapter ([`Bound`]).
fn encrypt_frame(dev: &mut Device, room: &str, own: &str, plaintext: &[u8]) -> Result<Vec<u8>, ()> {
    Bound { dev, own, room: Some(room) }.encrypt(plaintext)
}
fn decrypt_frame(dev: &mut Device, room: &str, ciphertext: &[u8]) -> Result<(Vec<u8>, Vec<u8>), ()> {
    Bound { dev, own: "", room: Some(room) }.decrypt(ciphertext)
}

/// Scratch state file path, unique per test in this process.
fn state_path(tag: &str) -> std::path::PathBuf {
    std::env::temp_dir().join(format!(
        "bot-session-test-{}-{}.state", std::process::id(), tag,
    ))
}

/// persist → load must restore the same identity and the exact
/// cursor/epoch/joined triple the envelope was written with.
#[test]
fn state_envelope_round_trips() {
    let path = state_path("roundtrip");
    let mut dev = Device::new("bot-1").unwrap_or_else(|_| panic!("device new"));
    let key_before = match dev.public_key() { Ok(key) => key, Err(_) => panic!("public key") };
    persist_state(&path, "family", "bot-1", &mut dev, 5, 3, true, 7).unwrap();
    let (mut restored, cursor, epoch, joined, echoes) =
        match load_state(Some(&path), "family", "bot-1") {
            Ok(Some(tuple)) => tuple,
            _ => panic!("state file must restore"),
        };
    // The echo counter rides along: the relay dedups by `<device>-echo-n`.
    assert_eq!((cursor, epoch, joined, echoes), (5, 3, true, 7));
    // Same identity: the public key that enrolled the bot survives.
    let key_after = match restored.public_key() { Ok(key) => key, Err(_) => panic!("public key") };
    assert_eq!(key_after, key_before);
    let _ = std::fs::remove_file(&path);
}

/// The envelope is bound to one room and one device: anything else must
/// fail closed, never silently start a fresh device.
#[test]
fn state_rejects_foreign_room_device_and_version() {
    let path = state_path("binding");
    let mut dev = Device::new("bot-1").unwrap_or_else(|_| panic!("device new"));
    persist_state(&path, "family", "bot-1", &mut dev, 1, 1, false, 0).unwrap();
    for (room, device) in [("other", "bot-1"), ("family", "bot-2")] {
        assert!(
            matches!(
                load_state(Some(&path), room, device),
                Err(BotError::Local("state file is for another version/room/device")),
            ),
            "state for {room}/{device} must be rejected",
        );
    }
    // Wrong envelope version: a downgrade/upgrade on disk is a hard stop.
    let mut env: serde_json::Value =
        serde_json::from_slice(&std::fs::read(&path).unwrap()).unwrap();
    env["version"] = serde_json::json!(999);
    std::fs::write(&path, serde_json::to_vec(&env).unwrap()).unwrap();
    assert!(
        matches!(
            load_state(Some(&path), "family", "bot-1"),
            Err(BotError::Local("state file is for another version/room/device")),
        ),
        "wrong envelope version must be rejected",
    );
    let _ = std::fs::remove_file(&path);
}

/// Missing file → fresh device; corrupt file → session error, not a
/// fresh start (fail-closed).
#[test]
fn state_missing_is_fresh_and_corrupt_fails() {
    let missing = state_path("missing");
    assert!(matches!(load_state(Some(&missing), "family", "bot-1"), Ok(None)));
    let path = state_path("corrupt");
    std::fs::write(&path, b"{not json").unwrap();
    assert!(
        matches!(
            load_state(Some(&path), "family", "bot-1"),
            Err(BotError::Local("state file corrupt")),
        ),
        "corrupt state must fail closed",
    );
    // Even valid JSON with the wrong shape (e.g. a truncated envelope)
    // must fail, not panic.
    std::fs::write(&path, br#"{"version":1}"#).unwrap();
    assert!(
        load_state(Some(&path), "family", "bot-1").is_err(),
        "truncated envelope must fail, not panic",
    );
    let _ = std::fs::remove_file(&path);
}

/// The snapshot is atomic (tmp + rename): a completed persist leaves the
/// real file 0600 and no torn `.tmp` behind.
#[cfg(unix)]
#[test]
fn persist_is_atomic_and_private() {
    use std::os::unix::fs::PermissionsExt;
    let path = state_path("atomic");
    let mut dev = Device::new("bot-1").unwrap_or_else(|_| panic!("device new"));
    persist_state(&path, "family", "bot-1", &mut dev, 2, 1, false, 0).unwrap();
    let mode = std::fs::metadata(&path).unwrap().permissions().mode();
    assert_eq!(mode & 0o777, 0o600);
    let tmp = path.with_extension("state.tmp");
    assert!(!tmp.exists());
    let _ = std::fs::remove_file(&path);
}

/// Rollback guard (review 2 B-H1): a rejected operation must leave the
/// device usable, not retired.
#[test]
fn guarded_rolls_back_a_rejected_operation() {
    let mut dev = Device::new("bot-1").unwrap_or_else(|_| panic!("device new"));
    // No group yet: decrypting garbage is rejected and would retire the
    // device without the guard.
    let outcome = guarded(&mut dev, "bot-1", |d| d.decrypt(b"garbage").map_err(drop).map(drop))
        .unwrap_or_else(|e| panic!("guard: {e}"));
    assert!(outcome.is_err(), "garbage must be rejected");
    // Still alive: a key package can be minted afterwards.
    assert!(dev.key_package().is_ok(), "device must not be retired after a guarded rejection");
}

/// Echo dedup keys of other bots are recognised so two bots never
/// ping-pong (B-M5); ordinary client ids are not.
#[test]
fn echo_client_ids_are_recognised() {
    assert!(is_echo_client_id("bot-1-echo-3"));
    assert!(is_echo_client_id("x-echo-10"));
    assert!(!is_echo_client_id("a-1-7-text"));
    assert!(!is_echo_client_id("-echo-1"));
    assert!(!is_echo_client_id("bot-echo-"));
    assert!(!is_echo_client_id("bot-echo-x1"));
}

/// Agent mode routing (#354): bot actors and attachments never become
/// turns, the owner's approval reply is routed (not a turn), and a plain
/// family message comes back as the worker's reply.
#[test]
fn route_attachment_is_owner_only_and_checked_before_fetching() {
    use crate::attachment::tests::{unhex, vector_descriptor_json, VECTOR_CT_HEX};
    const ATT_WORKER: &str = r#"
import json, sys
for line in sys.stdin:
    cmd = json.loads(line)
    if cmd["type"] == "turn":
        a = cmd.get("attachment") or {}
        print(json.dumps({"type": "result", "turn_id": cmd["turn_id"], "status": "complete", "session_id": "s", "text": "got:" + str(a.get("kind")) + ":" + str(a.get("size"))}), flush=True)
"#;
    let spool = std::env::temp_dir().join(format!("nmls-route-{}", std::process::id()));
    let mut config = responder::Config::new(responder::Transport::Argv(vec!["python3".into(), "-c".into(), ATT_WORKER.into()]), "owner".into());
    config.attachments = Some(attachment::AttachmentConfig { spool_dir: spool.clone(), max_bytes: 1_000, caption_secs: 0 });
    let mut agent = Responder::spawn(config, None).unwrap_or_else(|e| panic!("spawn: {e}"));
    agent.set_fetcher(std::sync::Arc::new(|_, _| Ok(unhex(VECTOR_CT_HEX))));
    let mut state = joined_room("family", 4);
    let row = |seq: i64, device: &str, client_id: &str| StoredRow {
        seq, device: device.into(), client_id: client_id.into(), kind: "application".into(), epoch: 2,
        bytes: Vec::new(), sha256: String::new(), created_at: 0,
    };
    let v2 = "file-v2-0f3c2a9b-1d2e-4f5a-8b6c-7d8e9fa0b1c2";
    let descriptor = vector_descriptor_json("");
    // Not the owner → the #514 skip, nothing offered.
    assert_eq!(route_to_agent(&mut state, &row(5, "mom-iphone-1", v2), b"mom-iphone-1", descriptor.as_bytes(), &mut agent).unwrap(), None);
    // Broken descriptor → never a turn, never text.
    assert_eq!(route_to_agent(&mut state, &row(6, "owner-pc", v2), b"owner-pc", br#"{"v":2}"#, &mut agent).unwrap(), None);
    // Over the cap → one room line, nothing fetched.
    let big = descriptor.replace(r#""size":29"#, r#""size":1001"#);
    assert_eq!(
        route_to_agent(&mut state, &row(7, "owner-pc", v2), b"owner-pc", big.as_bytes(), &mut agent).unwrap().as_deref(),
        Some(attachment::failure_text("oversize")),
    );
    // The owner's photo → a turn naming the spooled file.
    assert_eq!(route_to_agent(&mut state, &row(8, "owner-pc", v2), b"owner-pc", descriptor.as_bytes(), &mut agent).unwrap(), None);
    let deadline = Instant::now() + Duration::from_secs(10);
    let mut got = Vec::new();
    while got.is_empty() && Instant::now() < deadline {
        got.extend(agent.pump().unwrap_or_else(|e| panic!("pump: {e}")));
        std::thread::sleep(Duration::from_millis(20));
    }
    assert_eq!(got, vec![Outbound::Reply { seq: 8, text: "got:image:29".into() }]);
    let _ = std::fs::remove_dir_all(&spool);
}

#[test]
fn route_attachment_stays_skipped_when_attachments_are_off() {
    let config = responder::Config::new(responder::Transport::Argv(vec!["python3".into(), "-c".into(), "import sys\nfor _ in sys.stdin: pass".into()]), "owner".into());
    let mut agent = Responder::spawn(config, None).unwrap_or_else(|e| panic!("spawn: {e}"));
    assert_eq!(agent.attachment_max_bytes(), None);
    let mut state = joined_room("family", 4);
    let row = StoredRow {
        seq: 3, device: "owner-pc".into(), client_id: "file-v1-0f3c2a9b-1d2e-4f5a-8b6c-7d8e9fa0b1c2".into(), kind: "application".into(), epoch: 2,
        bytes: Vec::new(), sha256: String::new(), created_at: 0,
    };
    assert_eq!(route_to_agent(&mut state, &row, b"owner-pc", b"\xff\xd8\xff", &mut agent).unwrap(), None);
    std::thread::sleep(Duration::from_millis(100));
    assert!(agent.pump().unwrap().is_empty(), "no turn started");
}

/// #728: an agent room keeps its texts (not attachments or status lines,
/// not in other modes) and a v2 reply to one reaches the worker expanded.
#[test]
fn a_reply_quote_reaches_the_agent_with_the_whole_original() {
    const ECHO_WORKER: &str = r#"
import json, sys
for line in sys.stdin:
    cmd = json.loads(line)
    if cmd["type"] == "turn":
        print(json.dumps({"type": "result", "turn_id": cmd["turn_id"], "status": "complete", "session_id": "s", "text": "답:" + cmd["prompt"]}), flush=True)
"#;
    let row = |seq: i64, device: &str, client_id: &str| StoredRow {
        seq, device: device.into(), client_id: client_id.into(), kind: "application".into(), epoch: 2,
        bytes: Vec::new(), sha256: String::new(), created_at: 0,
    };
    // Not an agent room: nothing kept.
    let mut echo_room = joined_room("family", 4);
    remember(&mut echo_room, &row(5, "gongmyung-bot", "gongmyung-bot-echo-1"), b"gongmyung-bot", "원문".as_bytes());
    assert_eq!(echo_room.recent.get(5), None);

    let mut state = room_in("family", Mode::Agent);
    let original = format!("어제 정리한 내용입니다.\n{}\n끝.", "- 항목\n".repeat(40));
    remember(&mut state, &row(5, "gongmyung-bot", "gongmyung-bot-echo-1"), b"gongmyung-bot", original.as_bytes());
    remember(&mut state, &row(6, "owner-pc", "file-v1-0f3c2a9b-1d2e-4f5a-8b6c-7d8e9fa0b1c2"), b"owner-pc", b"\xff\xd8");
    remember(&mut state, &row(7, "gongmyung-bot", "status-0f3c2a9b-1d2e-4f5a-8b6c-7d8e9fa0b1c2"), b"gongmyung-bot", "⏳ Working".as_bytes());
    assert!(state.recent.get(5).is_some());
    assert_eq!(state.recent.get(6), None, "attachment not kept");
    assert_eq!(state.recent.get(7), None, "status line not kept");

    let config = responder::Config::new(responder::Transport::Argv(vec!["python3".into(), "-c".into(), ECHO_WORKER.into()]), "owner".into());
    let mut agent = Responder::spawn(config, None).unwrap_or_else(|e| panic!("spawn: {e}"));
    let reply = "> 공명✴️ #5: 어제 정리한 내용입니다. - 항목 …\n\n세 번째 항목 자세히";
    route_to_agent(&mut state, &row(8, "owner-pc", "owner-pc-c8"), b"owner-pc", reply.as_bytes(), &mut agent).unwrap();
    let deadline = Instant::now() + Duration::from_secs(10);
    let mut got = Vec::new();
    while got.is_empty() && Instant::now() < deadline {
        got.extend(agent.pump().unwrap_or_else(|e| panic!("pump: {e}")));
        std::thread::sleep(Duration::from_millis(20));
    }
    let want = format!("답:[답장 대상 #5 · 공명✴️]\n{}\n\n세 번째 항목 자세히", original.trim_end());
    assert_eq!(got, vec![Outbound::Reply { seq: 8, text: want }]);
}

#[test]
fn route_to_agent_filters_and_answers() {
    const ECHO_WORKER: &str = r#"
import json, sys
for line in sys.stdin:
    cmd = json.loads(line)
    if cmd["type"] == "turn":
        print(json.dumps({"type": "result", "turn_id": cmd["turn_id"], "status": "complete", "session_id": "s", "text": "답:" + cmd["prompt"]}), flush=True)
"#;
    let config = responder::Config::new(responder::Transport::Argv(vec!["python3".into(), "-c".into(), ECHO_WORKER.into()]), "owner".into());
    let mut agent = Responder::spawn(config, None).unwrap_or_else(|e| panic!("spawn: {e}"));
    let mut state = joined_room("family", 4);
    let row = |seq: i64, device: &str, client_id: &str| StoredRow {
        seq, device: device.into(), client_id: client_id.into(), kind: "application".into(), epoch: 2,
        bytes: Vec::new(), sha256: String::new(), created_at: 0,
    };
    // 1. bot actor → skipped. 2. attachment → skipped. 3. owner approval reply → routed, unknown number.
    route_to_agent(&mut state, &row(5, "bot-other", "bot-other-echo-1x"), b"bot-other", b"hi", &mut agent).unwrap();
    route_to_agent(&mut state, &row(6, "owner-pc", "file-v1-0f3c2a9b-1d2e-4f5a-8b6c-7d8e9fa0b1c2"), b"owner-pc", b"\xff\xd8", &mut agent).unwrap();
    route_to_agent(&mut state, &row(7, "owner-pc", "owner-pc-c7"), b"owner-pc", "승인 1".as_bytes(), &mut agent).unwrap();
    route_to_agent(&mut state, &row(8, "mom-iphone-1", "mom-iphone-1-c8"), b"mom-iphone-1", "저녁 뭐 먹지".as_bytes(), &mut agent).unwrap();
    let deadline = Instant::now() + Duration::from_secs(10);
    let mut got = Vec::new();
    while got.is_empty() && Instant::now() < deadline {
        got.extend(agent.pump().unwrap_or_else(|e| panic!("pump: {e}")));
        std::thread::sleep(Duration::from_millis(20));
    }
    assert_eq!(got, vec![Outbound::Reply { seq: 8, text: "답:저녁 뭐 먹지".into() }], "only the family message became a turn");
    // 4. `/stop` with nothing running → answered in the room, never a turn.
    route_to_agent(&mut state, &row(9, "mom-iphone-1", "mom-iphone-1-c9"), b"mom-iphone-1", b" /Stop ", &mut agent).unwrap();
    let deadline = Instant::now() + Duration::from_secs(10);
    let mut got = Vec::new();
    while got.is_empty() && Instant::now() < deadline {
        got.extend(agent.pump().unwrap_or_else(|e| panic!("pump: {e}")));
        std::thread::sleep(Duration::from_millis(20));
    }
    assert_eq!(got, vec![Outbound::StopIgnored { seq: 9, reason: "idle" }]);
    assert_eq!(agent_text(&Outbound::Stopped { seq: 9 }), "⏹️ 요청(#9)을 중단했습니다.");
    assert_eq!(agent_text(&Outbound::StopIgnored { seq: 9, reason: "idle" }), "ℹ️ 중단할 요청이 없습니다.");
    assert_eq!(agent_text(&Outbound::StopIgnored { seq: 9, reason: "not_allowed" }), "ℹ️ 다른 사람의 요청은 오너만 중단할 수 있습니다.");
    assert_eq!(agent_kind(&Outbound::Stopped { seq: 1 }), "stopped");
    assert_eq!(agent_kind(&Outbound::StopIgnored { seq: 1, reason: "idle" }), "stop_ignored");
    assert_eq!(agent_text(&Outbound::ApprovalResolved { n: 2, allowed: true }), "승인 #2: 허용했습니다.");
    assert!(agent_text(&Outbound::Uncertain { seq: 9, reason: "watchdog".into() }).contains("#9"));
    assert_eq!(agent_kind(&Outbound::Reply { seq: 1, text: String::new() }), "reply");
    assert_eq!(agent_kind(&Outbound::Interim { seq: 1, text: String::new() }), "interim");
    assert_eq!(agent_text(&Outbound::Notice { room: "r".into(), text: "⏰".into(), depth: 1, id: None }), "⏰");
    assert_eq!(agent_kind(&Outbound::Notice { room: "r".into(), text: String::new(), depth: 1, id: None }), "notice");
    // ccc-node#2590: a turnless status line is journaled and posted as a status.
    assert_eq!(agent_kind(&Outbound::StatusNotice { room: "r".into(), text: String::new() }), "status");
    assert_eq!(agent_text(&Outbound::StatusNotice { room: "r".into(), text: "⏳ 대기 중".into() }), "⏳ 대기 중");
    // P4: a tool call is never room text.
    let call = Outbound::ToolCall { tool_id: "n1".into(), name: "room_status".into(), op: "status".into(), room: "-".into(), arg: String::new() };
    assert_eq!(agent_kind(&call), "tool_call");
    assert_eq!(agent_text(&call), "");
}

/// #422: a room with two listed agents `a`, `b` and the owner. Agent `a`
/// (device `a-bot`) turns only the owner's message: `b-bot` and its own
/// `a-bot` are skipped as `bot_actor`. Without the list (default) the same
/// `b-bot` message is a turn, as before.
#[test]
fn agent_actors_are_never_turns() {
    const ECHO_WORKER: &str = r#"
import json, sys
for line in sys.stdin:
    cmd = json.loads(line)
    if cmd["type"] == "turn":
        print(json.dumps({"type": "result", "turn_id": cmd["turn_id"], "status": "complete", "session_id": "s", "text": "답:" + cmd["prompt"]}), flush=True)
"#;
    let row = |seq: i64, device: &str| StoredRow {
        seq, device: device.into(), client_id: format!("{device}-c{seq}"), kind: "application".into(), epoch: 2,
        bytes: Vec::new(), sha256: String::new(), created_at: 0,
    };
    let drain = |agent: &mut Responder, secs: u64| {
        let deadline = Instant::now() + Duration::from_secs(secs);
        let mut got = Vec::new();
        while got.is_empty() && Instant::now() < deadline {
            got.extend(agent.pump().unwrap_or_else(|e| panic!("pump: {e}")));
            std::thread::sleep(Duration::from_millis(20));
        }
        got
    };
    let worker = || responder::Transport::Argv(vec!["python3".into(), "-c".into(), ECHO_WORKER.into()]);
    let mut config = responder::Config::new(worker(), "owner".into());
    config.agent_actors = responder::parse_agent_actors("a,b").expect("list");
    let mut agent = Responder::spawn(config, None).unwrap_or_else(|e| panic!("spawn: {e}"));
    let mut state = joined_room("pilot", 4);
    for (seq, device, text) in [(5, "b-bot", "b 의 답"), (6, "a-bot", "a 의 답"), (7, "owner-iphone-1", "안녕")] {
        assert_eq!(route_to_agent(&mut state, &row(seq, device), device.as_bytes(), text.as_bytes(), &mut agent).unwrap(), None);
    }
    assert_eq!(drain(&mut agent, 10), vec![Outbound::Reply { seq: 7, text: "답:안녕".into() }], "only the owner message became a turn");
    assert!(drain(&mut agent, 2).is_empty(), "no turn for b-bot / a-bot");

    let mut plain = Responder::spawn(responder::Config::new(worker(), "owner".into()), None).unwrap_or_else(|e| panic!("spawn: {e}"));
    let mut state = joined_room("pilot", 4);
    route_to_agent(&mut state, &row(5, "b-bot"), b"b-bot", "b 의 답".as_bytes(), &mut plain).unwrap();
    assert_eq!(drain(&mut plain, 10), vec![Outbound::Reply { seq: 5, text: "답:b 의 답".into() }], "env unset: unchanged");
}

/// #940 / #790: a group room (`<room>.wake` present) turns only the owner's
/// messages that name this agent; bots, family, unnamed messages, approval
/// replies and a bare `/stop` stay silent. A named `/stop` reaches the
/// stop control, and removing the file restores the personal-room rule.
#[test]
fn group_room_answers_only_when_named() {
    const ECHO_WORKER: &str = r#"
import json, sys
for line in sys.stdin:
    cmd = json.loads(line)
    if cmd["type"] == "turn":
        print(json.dumps({"type": "result", "turn_id": cmd["turn_id"], "status": "complete", "session_id": "s", "text": "답:" + cmd["prompt"]}), flush=True)
"#;
    let row = |seq: i64, device: &str| StoredRow {
        seq, device: device.into(), client_id: format!("{device}-c{seq}"), kind: "application".into(), epoch: 2,
        bytes: Vec::new(), sha256: String::new(), created_at: 0,
    };
    let drain = |agent: &mut Responder, secs: u64| {
        let deadline = Instant::now() + Duration::from_secs(secs);
        let mut got = Vec::new();
        while got.is_empty() && Instant::now() < deadline {
            got.extend(agent.pump().unwrap_or_else(|e| panic!("pump: {e}")));
            std::thread::sleep(Duration::from_millis(20));
        }
        got
    };
    let mut config = responder::Config::new(responder::Transport::Argv(vec!["python3".into(), "-c".into(), ECHO_WORKER.into()]), "owner".into());
    config.agent_actors = responder::parse_agent_actors("daegyo,soonwook").expect("list");
    let mut agent = Responder::spawn(config, None).unwrap_or_else(|e| panic!("spawn: {e}"));
    let dir = temp_dir("wake");
    let mut state = joined_room_at("agents", 4, Some(dir.join("agents.state")));
    state.mode = Mode::Agent;
    std::fs::write(dir.join("agents.wake"), "# 대교 그룹방\n대교\n").expect("wake file");
    let send = |state: &mut RoomState, seq: i64, device: &str, text: &str, agent: &mut Responder| {
        assert_eq!(route_to_agent(state, &row(seq, device), device.as_bytes(), text.as_bytes(), agent).unwrap(), None, "seq {seq}");
    };

    for (seq, device, text) in [
        (5, "owner-iphone-1", "이거 다들 봐줘"),
        (6, "owner-iphone-1", "순욱 이거 봐줘"),
        (7, "mom-iphone-1", "대교야 안녕"),
        (8, "soonwook-bot", "대교 의견에 반론합니다"),
        (9, "owner-iphone-1", "승인 1"),
        (10, "owner-iphone-1", "/stop"),
    ] {
        send(&mut state, seq, device, text, &mut agent);
    }
    assert!(drain(&mut agent, 2).is_empty(), "unnamed, other agent, family, bot, approval, bare /stop: no turn");

    send(&mut state, 11, "owner-iphone-1", "대교야 이거 봐줘", &mut agent);
    // #940 D3: a group-room turn opens with the room note (nothing to quote yet, so no transcript).
    let note = debate::room_note("agents");
    assert_eq!(
        drain(&mut agent, 10),
        vec![Outbound::Reply { seq: 11, text: format!("답:{note}\n\n[지금 받은 메시지]\n대교야 이거 봐줘") }],
        "named by the owner"
    );
    send(&mut state, 12, "owner-pc", "대교, 순욱 둘 다 의견 줘", &mut agent);
    assert_eq!(
        drain(&mut agent, 10),
        vec![Outbound::Reply { seq: 12, text: format!("답:{note}\n\n[지금 받은 메시지]\n대교, 순욱 둘 다 의견 줘") }],
        "named among others, any owner device"
    );

    send(&mut state, 13, "owner-iphone-1", "대교 /stop", &mut agent);
    assert_eq!(drain(&mut agent, 5), vec![Outbound::StopIgnored { seq: 13, reason: "idle" }], "a named /stop reaches the stop control");

    std::fs::remove_file(dir.join("agents.wake")).expect("rm wake");
    send(&mut state, 14, "mom-iphone-1", "이름 없이", &mut agent);
    assert_eq!(drain(&mut agent, 10), vec![Outbound::Reply { seq: 14, text: "답:이름 없이".into() }], "no wake file: personal-room rule again, and no room note");
    let _ = std::fs::remove_dir_all(&dir);
}

/// #989: in a moderated group room only the moderator bot's stamped call
/// that names this agent becomes a turn — marked `via: moderator`, with the
/// room transcript in front. No header, `[mod:end]`, a round past the cap,
/// or no name stay unread; the owner's nameless `/stop` stops the room.
#[test]
fn moderated_room_takes_only_the_moderators_stamped_call() {
    const VIA_WORKER: &str = r#"
import json, sys
for line in sys.stdin:
    cmd = json.loads(line)
    if cmd["type"] == "turn":
        tag = "via:" + cmd["via"] + "|" if cmd.get("via") else ""
        print(json.dumps({"type": "result", "turn_id": cmd["turn_id"], "status": "complete", "session_id": "s", "text": tag + cmd["prompt"]}), flush=True)
"#;
    let row = |seq: i64, device: &str| StoredRow {
        seq, device: device.into(), client_id: format!("{device}-echo-{seq}"), kind: "application".into(), epoch: 2,
        bytes: Vec::new(), sha256: String::new(), created_at: 0,
    };
    let drain = |agent: &mut Responder, secs: u64| {
        let deadline = Instant::now() + Duration::from_secs(secs);
        let mut got = Vec::new();
        while got.is_empty() && Instant::now() < deadline {
            got.extend(agent.pump().unwrap_or_else(|e| panic!("pump: {e}")));
            std::thread::sleep(Duration::from_millis(20));
        }
        got
    };
    let config = responder::Config::new(responder::Transport::Argv(vec!["python3".into(), "-c".into(), VIA_WORKER.into()]), "owner".into());
    let mut agent = Responder::spawn(config, None).unwrap_or_else(|e| panic!("spawn: {e}"));
    let dir = temp_dir("moderated");
    let mut state = joined_room_at("team1", 4, Some(dir.join("team1.state")));
    state.mode = Mode::Agent;
    std::fs::write(dir.join("team1.wake"), "소교\nsogyo\n").expect("wake");
    std::fs::write(dir.join("team1.moderator"), "seoseo\n").expect("moderator");

    for (seq, text) in [
        (5, "소교, 의견 주세요"),            // no header
        (6, "[mod:end] 소교 고마워요"),      // topic over
        (7, "[mod:r4] 소교 한 번 더"),       // past the round cap
        (8, "[mod:r1] 노숙 의견 주세요"),    // not named
    ] {
        assert_eq!(route_moderated(&mut state, &row(seq, "seoseo-bot"), "seoseo-bot", text.as_bytes(), &mut agent).unwrap(), None, "seq {seq}");
    }
    assert!(drain(&mut agent, 2).is_empty(), "no header / end / cap / no name: no turn");

    state.recent.record(1, "owner-iphone-1", "주제: 배포 순서");
    state.recent.record(2, "nosuk-bot", "저는 A안");
    route_moderated(&mut state, &row(9, "seoseo-bot"), "seoseo-bot", "[mod:r1] 소교, 의견 주세요".as_bytes(), &mut agent).unwrap();
    let got = drain(&mut agent, 10);
    let Some(Outbound::Reply { seq: 9, text }) = got.first() else { panic!("one reply: {got:?}") };
    assert!(text.starts_with(&format!("via:moderator|{}\n\n[그룹방 최근 대화", debate::room_note("team1"))), "note, then the transcript: {text}");
    assert!(text.contains("#2 nosuk: 저는 A안"), "{text}");
    assert!(text.ends_with("[지금 받은 메시지]\n[사회자 질문]\n소교, 의견 주세요"), "{text}");

    // The owner's nameless /stop is a room stop here (a named turn is not needed).
    let stop = row(10, "owner-iphone-1");
    assert_eq!(route_to_agent(&mut state, &StoredRow { client_id: "owner-iphone-1-c10".into(), ..stop }, b"owner-iphone-1", b"/stop", &mut agent).unwrap(), None);
    assert_eq!(drain(&mut agent, 5), vec![Outbound::StopIgnored { seq: 10, reason: "idle" }], "room stop reaches the stop control");

    std::fs::remove_file(dir.join("team1.moderator")).expect("rm moderator");
    assert_eq!(route_to_agent(&mut state, &StoredRow { client_id: "owner-iphone-1-c11".into(), ..row(11, "owner-iphone-1") }, b"owner-iphone-1", b"/stop", &mut agent).unwrap(), None);
    assert!(drain(&mut agent, 2).is_empty(), "no moderator file: a bare /stop stays silent as before");
    let _ = std::fs::remove_dir_all(&dir);
}

/// Matrix parity: while a turn runs, each later message is answered with
/// its place in line (running turn = 1, so the first waiting one is 2),
/// a message the full queue refuses is told to try again, and controls
/// (`/stop`, approval replies) or a started turn get no queue line.
#[test]
fn route_to_agent_tells_a_waiting_message_its_place() {
    // A worker that never answers keeps the first turn running.
    const HOLD_WORKER: &str = "import sys\nfor line in sys.stdin:\n    pass\n";
    let mut config = responder::Config::new(responder::Transport::Argv(vec!["python3".into(), "-c".into(), HOLD_WORKER.into()]), "owner".into());
    config.queue_max = 2;
    let mut agent = Responder::spawn(config, None).unwrap_or_else(|e| panic!("spawn: {e}"));
    let mut state = joined_room("family", 4);
    let row = |seq: i64, device: &str| StoredRow {
        seq, device: device.into(), client_id: format!("{device}-c{seq}"), kind: "application".into(), epoch: 2,
        bytes: Vec::new(), sha256: String::new(), created_at: 0,
    };
    let mut say = |seq: i64, device: &str, text: &str| {
        route_to_agent(&mut state, &row(seq, device), device.as_bytes(), text.as_bytes(), &mut agent).unwrap_or_else(|e| panic!("route: {e}"))
    };
    assert_eq!(say(5, "owner-pc", "첫 작업"), None, "a started turn gets no queue line");
    assert_eq!(say(6, "mom-iphone-1", "두 번째").as_deref(), Some("⏳ 이 메시지는 대기 순번 2번에 저장되었으며 도착 순서대로 처리됩니다."));
    assert_eq!(say(7, "owner-pc", "승인 1"), None, "an approval reply is not queued");
    assert_eq!(say(8, "owner-pc", "/stop"), None, "/stop acts on the running turn, it does not wait");
    assert_eq!(say(9, "owner-pc", "세 번째").as_deref(), Some("⏳ 이 메시지는 대기 순번 3번에 저장되었으며 도착 순서대로 처리됩니다."));
    assert_eq!(say(10, "owner-pc", "네 번째").as_deref(), Some("대기 중인 요청이 많습니다. 잠시 후 다시 요청해 주세요."), "queue_max 2 is full");
    assert_eq!(queue_notice(&responder::Offer::Started), None);
    assert_eq!(queue_notice(&responder::Offer::Dropped { reason: "worker_gone" }), None, "a retired worker already says WorkerGone");
}

/// #268: only a joined device below `first_seq - 1` has lost history.
#[test]
fn history_gap_rule() {
    assert_eq!(history_gap(true, 4, 10), Some((5, 9)));
    assert_eq!(history_gap(true, 4, 6), Some((5, 5)));
    // Contiguous: the next seq is the oldest one held.
    assert_eq!(history_gap(true, 4, 5), None);
    assert_eq!(history_gap(true, 4, 1), None);
    // Empty room or a relay without the field.
    assert_eq!(history_gap(true, 4, 0), None);
    // Not joined: pre-Welcome history was never ours.
    assert_eq!(history_gap(false, 0, 10), None);
    assert_eq!(history_gap(true, i64::MAX, 10), None);
}

/// Canned relay: answers each accepted connection with the next body
/// (HTTP 200) and records the request lines, then stops listening.
fn canned_relay(bodies: Vec<String>) -> (String, std::thread::JoinHandle<Vec<String>>) {
    canned_relay_with_status(bodies.into_iter().map(|b| (200, b)).collect())
}

/// `canned_relay` with an explicit status per reply (404 for "no key package").
fn canned_relay_with_status(replies: Vec<(u16, String)>) -> (String, std::thread::JoinHandle<Vec<String>>) {
    let (base, raw) = canned_relay_raw(replies);
    let handle = std::thread::spawn(move || {
        raw.join().expect("canned relay").iter().map(|text| text.lines().next().unwrap_or_default().to_string()).collect()
    });
    (base, handle)
}

/// `canned_relay_with_status` that records each whole request (request
/// line, headers and body) instead of only its first line.
fn canned_relay_raw(replies: Vec<(u16, String)>) -> (String, std::thread::JoinHandle<Vec<String>>) {
    use std::io::{Read, Write as _};
    let listener = std::net::TcpListener::bind(("127.0.0.1", 0)).expect("bind");
    let base = format!("http://127.0.0.1:{}", listener.local_addr().expect("addr").port());
    let handle = std::thread::spawn(move || {
        let mut seen = Vec::new();
        for (status, body) in replies {
            let (mut stream, _) = listener.accept().expect("accept");
            let mut raw = Vec::new();
            let mut buf = [0u8; 1024];
            while !raw.windows(4).any(|w| w == b"\r\n\r\n") {
                let n = stream.read(&mut buf).expect("read request");
                assert!(n > 0, "eof before header terminator");
                raw.extend_from_slice(&buf[..n]);
            }
            // Drain the body (Content-Length) so a POST is not reset mid-send.
            let header_end = raw.windows(4).position(|w| w == b"\r\n\r\n").unwrap() + 4;
            let head = String::from_utf8_lossy(&raw[..header_end]).to_string();
            let length: usize = head.lines().find_map(|l| l.to_ascii_lowercase().strip_prefix("content-length:").map(|v| v.trim().parse().unwrap_or(0))).unwrap_or(0);
            while raw.len() < header_end + length {
                let n = stream.read(&mut buf).expect("read body");
                assert!(n > 0, "eof before body end");
                raw.extend_from_slice(&buf[..n]);
            }
            seen.push(String::from_utf8_lossy(&raw).to_string());
            let reason = if status == 200 { "OK" } else { "Not Found" };
            let resp = format!("HTTP/1.1 {status} {reason}\r\nContent-Length: {}\r\n\r\n{body}", body.len());
            stream.write_all(resp.as_bytes()).expect("write response");
        }
        seen
    });
    (base, handle)
}

fn joined_room(room: &str, cursor: i64) -> RoomState {
    joined_room_at(room, cursor, None)
}
fn joined_room_at(room: &str, cursor: i64, state_path: Option<PathBuf>) -> RoomState {
    RoomState {
        sync: RoomSync { room: room.into(), cursor, epoch: 2, joined: true, joinable: true, dirty: false, acked: cursor, ack_sent: cursor, ack_disabled: false, halted: false, ..RoomSync::default() },
        echoes: 3, retry: VecDeque::new(), device: Device::new("bot-1").unwrap_or_else(|_| panic!("device new")), state_path, mode: Mode::Echo, pending: None, recent: Recent::default(), debate: debate::Debate::default(), relay_missing: false, scanned: 0,
    }
}

/// #268 end to end through `poll_room`: a page whose `first_seq` lies past
/// the cursor halts the room before any event moves the cursor, writes the
/// durable marker with reason `history_gap`, and the next poll never
/// touches the relay. A contiguous page (`first_seq == cursor + 1`) does
/// not halt.
/// #366 2c: the send path through host-core keeps the bot's 409 handling —
/// cas_mismatch queues the plaintext for the next poll (attempt 1), a reused
/// dedup key is skipped, and the echo counter is persisted before each POST.
#[test]
fn publish_echo_queues_a_conflict_and_skips_a_reused_key() {
    let (base, server) = canned_relay_with_status(vec![
        (409, r#"{"error":"cas_mismatch"}"#.to_string()),
        (409, r#"{"error":"client_id_reuse"}"#.to_string()),
        (200, r#"{"seq":21,"epoch":2,"revision":1,"duplicate":false}"#.to_string()),
    ]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let path = state_path("send-2c");
    let mut state = joined_room_at("family", 4, Some(path.clone()));
    state.device.create().expect("a one-member group to encrypt in");
    publish_echo(&ctx, &mut state, b"hello", 0, None).unwrap_or_else(|e| panic!("conflict: {e}"));
    assert_eq!(state.retry.len(), 1, "cas_mismatch queues the plaintext");
    assert_eq!(state.retry[0], (b"hello".to_vec(), 1, None));
    publish_echo(&ctx, &mut state, b"again", 0, None).unwrap_or_else(|e| panic!("reuse: {e}"));
    assert_eq!(state.retry.len(), 1, "client_id_reuse is not replayed");
    publish_echo(&ctx, &mut state, b"third", 0, None).unwrap_or_else(|e| panic!("sent: {e}"));
    assert_eq!(state.echoes, 6, "three dedup keys reserved after 3 earlier echoes");
    assert!(!state.dirty, "persisted before each POST");
    let on_disk: serde_json::Value = serde_json::from_slice(&std::fs::read(&path).expect("state file")).expect("json");
    assert_eq!(on_disk["echoes"], 6);
    let seen = server.join().expect("relay");
    assert_eq!(seen.len(), 3);
    assert!(seen.iter().all(|line| line.starts_with("POST /v2/rooms/family/events")), "{seen:?}");
    let _ = std::fs::remove_file(&path);
}

#[test]
fn poll_room_halts_on_history_gap() {
    let event = r#"{"seq":12,"device":"owner","client_id":"owner-1","kind":"application","epoch":5,"bytes":"Z2FyYmFnZQ==","sha256":"00","created_at":1}"#;
    let gap_page = format!(r#"{{"epoch":5,"revision":1,"events":[{event}],"first_seq":10}}"#);
    let ok_page = r#"{"epoch":2,"revision":1,"events":[],"first_seq":5}"#.to_string();
    let (base, server) = canned_relay(vec![ok_page, gap_page]);
    let client = Client::with_access(&base, api::Access::None);
    let path = state_path("gap");
    let marker = refused_marker_path(&path);
    let _ = std::fs::remove_file(&marker);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };

    // Contiguous history: no halt.
    let mut contiguous = joined_room_at("family", 4, Some(path.clone()));
    poll_room(&ctx, &mut contiguous, &mut None).unwrap_or_else(|e| panic!("contiguous poll: {e}"));
    assert!(!contiguous.halted, "first_seq == cursor + 1 is contiguous");
    assert!(!marker.exists());

    // Pruned gap 5..=9: halt, cursor untouched, marker durable.
    let mut state = joined_room_at("family", 4, Some(path.clone()));
    poll_room(&ctx, &mut state, &mut None).unwrap_or_else(|e| panic!("gap poll: {e}"));
    assert!(state.halted, "a pruned gap must halt the room");
    assert_eq!(state.cursor, 4, "no event of the gap page may move the cursor");
    assert_eq!(state.epoch, 2, "the device epoch stays where it was");
    let written: serde_json::Value =
        serde_json::from_slice(&std::fs::read(&marker).expect("marker written")).expect("marker json");
    assert_eq!(written["reason"], "history_gap");
    assert_eq!(written["after"], 4);
    assert_eq!(written["first_seq"], 10);

    // Halted: the next poll is a no-op (the canned relay has stopped
    // listening, so any request would fail).
    let seen = server.join().expect("server thread");
    poll_room(&ctx, &mut state, &mut None).unwrap_or_else(|e| panic!("halted poll: {e}"));
    assert_eq!(seen.len(), 2);
    assert!(seen.iter().all(|line| line.starts_with("GET /v2/rooms/family/events?device=bot-1&after=4")), "{seen:?}");
    let _ = std::fs::remove_file(&marker);
}

/// #814: a room the relay showed this device before and now answers 404
/// `no_such_room` for (a restore from an older snapshot) is marked
/// `relay_missing` — not halted, not an error, so the other rooms keep
/// their round. A room `create`d here and not founded yet (cursor 0,
/// epoch 0) and an unjoined room are not marked; a 5xx neither sets nor
/// clears the mark; the next page clears it.
#[test]
fn poll_room_marks_a_room_the_relay_lost() {
    let missing = || (404u16, r#"{"error":"no_such_room"}"#.to_string());
    let (base, server) = canned_relay_with_status(vec![
        missing(),                                          // seen room: lost
        missing(),                                          // still lost (logged once)
        (503, r#"{"error":"unavailable"}"#.into()),         // relay briefly failing
        (200, r#"{"epoch":2,"revision":1,"events":[],"first_seq":1}"#.into()), // back
        missing(),                                          // created here, not founded
        missing(),                                          // `room join`, not invited yet
    ]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };

    let mut lost = joined_room("rx", 7);
    poll_room(&ctx, &mut lost, &mut None).unwrap_or_else(|e| panic!("404 poll: {e}"));
    assert!(lost.relay_missing, "a joined room the relay showed before");
    assert!(!lost.halted, "reported, not halted");
    assert_eq!((lost.cursor, lost.epoch, lost.dirty), (7, 2, false), "nothing moved, nothing to persist");
    poll_room(&ctx, &mut lost, &mut None).unwrap_or_else(|e| panic!("second 404 poll: {e}"));
    assert!(lost.relay_missing);
    let err = poll_room(&ctx, &mut lost, &mut None).expect_err("a 503 is a relay error");
    assert!(!matches!(err, BotError::Api { status: 404, .. }), "{err}");
    assert!(lost.relay_missing, "a 5xx neither sets nor clears the mark");
    poll_room(&ctx, &mut lost, &mut None).unwrap_or_else(|e| panic!("page poll: {e}"));
    assert!(!lost.relay_missing, "a page clears it");

    let mut created = joined_room("fresh", 0);
    created.epoch = 0;
    poll_room(&ctx, &mut created, &mut None).unwrap_or_else(|e| panic!("unfounded poll: {e}"));
    assert!(!created.relay_missing, "`room create` before its first invite is not a lost room");

    let mut waiting = joined_room("asked", 3);
    waiting.joined = false;
    poll_room(&ctx, &mut waiting, &mut None).unwrap_or_else(|e| panic!("unjoined poll: {e}"));
    assert!(!waiting.relay_missing, "an unjoined room has no relay room of its own to lose");

    let seen = server.join().expect("server thread");
    assert_eq!(seen.len(), 6, "{seen:?}");
}

/// #813 through `poll_room` with a real device: its group is at epoch 1
/// (its own invite merged on the echo) and the relay answers epoch 0 — it
/// lost that commit. The room is reported `relay_diverged`
/// (epoch_regressed, 0, 1), not halted; a page back at epoch 1 clears it.
/// A 403 `not_a_member` on a reply arms S3 and the next page — the group
/// still lists the bot — confirms it.
#[test]
fn poll_room_reports_a_relay_behind_the_group() {
    let page = |epoch: i64| (200u16, format!(r#"{{"epoch":{epoch},"revision":1,"events":[],"first_seq":1}}"#));
    let (base, server) = canned_relay_with_status(vec![page(0), page(1), (403, r#"{"error":"not_a_member"}"#.into()), page(1)]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let mut state = joined_room("family", 3);
    state.device.create().expect("group");
    let mut peer = Device::new("owner-pc").expect("peer");
    state.device.invite_with_commit(&peer.key_package().expect("key package")).expect("invite");
    state.device.merge_pending().expect("merged on its echo");
    state.epoch = 1;

    poll_room(&ctx, &mut state, &mut None).unwrap_or_else(|e| panic!("restored relay: {e}"));
    let behind = room::RelayDiverged { reason: room::DivergedReason::EpochRegressed, relay_epoch: 0, local_epoch: 1 };
    assert_eq!(state.diverged, Some(behind));
    assert!(!state.halted, "reported, not halted");
    assert_eq!(health::diverged_json(&state.diverged), serde_json::json!({"reason": "epoch_regressed", "relay_epoch": 0, "local_epoch": 1}));
    poll_room(&ctx, &mut state, &mut None).unwrap_or_else(|e| panic!("in step: {e}"));
    assert_eq!(state.diverged, None, "a relay at the group's epoch clears it");
    assert_eq!(health::diverged_json(&state.diverged), serde_json::Value::Null);

    let err = publish_echo(&ctx, &mut state, b"hi", 0, None).expect_err("a 403 stays the caller's");
    assert!(matches!(err, BotError::Api { status: 403, .. }), "{err}");
    assert!(state.refused_member && state.diverged.is_none(), "the next page decides");
    poll_room(&ctx, &mut state, &mut None).unwrap_or_else(|e| panic!("after the 403: {e}"));
    assert_eq!(state.diverged, Some(room::RelayDiverged { reason: room::DivergedReason::NotAMember, relay_epoch: 1, local_epoch: 1 }));
    assert_eq!(server.join().expect("relay").len(), 4);
}

/// #392: transport-level failures are transient, contract errors are not;
/// the backoff doubles from 0.5 s and stops at 30 s.
#[test]
fn transient_relay_errors_and_backoff() {
    use native_mls_host::http::HttpError;
    let reset = std::io::Error::from(std::io::ErrorKind::ConnectionReset);
    assert!(is_transient(&BotError::Http(HttpError::Io(reset))));
    assert!(is_transient(&BotError::Http(HttpError::BadResponse("eof"))));
    assert!(is_transient(&BotError::Status { status: 503 }));
    assert!(is_transient(&BotError::Api { status: 502, code: "bad_gateway".into() }));
    assert!(!is_transient(&BotError::Http(HttpError::BadUrl)), "a bad base URL never heals");
    assert!(!is_transient(&BotError::Api { status: 500, code: "internal".into() }));
    assert!(!is_transient(&BotError::Api { status: 403, code: "device_not_allowed".into() }));
    assert!(!is_transient(&BotError::Local("state export rejected")));
    let waits: Vec<u64> = (1..=8).map(|n| relay_backoff(n).as_millis() as u64).collect();
    assert_eq!(waits, vec![500, 1_000, 2_000, 4_000, 8_000, 16_000, 30_000, 30_000]);
    assert_eq!(relay_backoff(u32::MAX), RELAY_BACKOFF_MAX);
}

/// Relay restart mid-reply (순욱 #7577, 2026-11-03): the POST of an agent
/// reply hit 503/502 while the relay restarted. The bot must re-send the
/// byte-identical request (same client_id, same ciphertext — the relay's
/// byte-equal replay is a 200 duplicate) instead of ending the session,
/// and reserve only one dedup key for it.
#[test]
fn publish_echo_resends_the_same_post_through_a_relay_restart() {
    let (base, server) = canned_relay_raw(vec![
        (503, "unavailable".to_string()),
        (502, "bad gateway".to_string()),
        (200, r#"{"seq":21,"epoch":2,"revision":1,"duplicate":false}"#.to_string()),
    ]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let path = state_path("send-restart");
    let mut state = joined_room_at("family", 4, Some(path.clone()));
    state.device.create().expect("a one-member group to encrypt in");
    publish_echo(&ctx, &mut state, b"reply", 0, None).unwrap_or_else(|e| panic!("a relay restart must not end the send: {e}"));
    assert_eq!(state.echoes, 4, "one dedup key for the reply, not one per attempt");
    assert!(state.retry.is_empty(), "delivered, nothing queued");
    let seen = server.join().expect("server thread");
    assert_eq!(seen.len(), 3, "two retries then the 200");
    let body = |raw: &String| raw.split_once("\r\n\r\n").map(|(_, b)| b.to_string()).unwrap_or_default();
    assert!(seen.iter().all(|r| r.starts_with("POST /v2/rooms/family/events")), "{seen:?}");
    assert!(body(&seen[0]).contains("bot-1-echo-4"), "{}", body(&seen[0]));
    assert!(seen.iter().all(|r| body(r) == body(&seen[0])), "every attempt is the byte-identical POST");
    let _ = std::fs::remove_file(&path);
}

/// The retry is bounded: once `retries` transient failures are spent the
/// last error comes back (the session then ends and restarts, as before),
/// and a non-transient answer is never retried.
#[test]
fn post_event_retrying_is_bounded_and_skips_non_transient_errors() {
    let (base, server) = canned_relay_raw(vec![
        (503, "unavailable".to_string()),
        (503, "unavailable".to_string()),
        (409, r#"{"error":"cas_mismatch"}"#.to_string()),
    ]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let post = EventPost {
        device: "bot-1", client_id: "bot-1-echo-9", kind: "application", epoch: 2, revision: None,
        group_id: "family", targets: Vec::new(), members: Vec::new(), bytes: b"ct".to_vec(),
    };
    let err = post_event_retrying(&ctx, "family", &post, 1).expect_err("retries exhausted");
    assert!(is_transient(&err), "the last transient error is returned: {err}");
    let err = post_event_retrying(&ctx, "family", &post, 5).expect_err("409 is final");
    assert_eq!(api::error_code(&err), Some("cas_mismatch"), "{err}");
    assert_eq!(server.join().expect("server thread").len(), 3, "2 attempts, then 1 — the 409 is not retried");
}

/// #392 through `run_loop`: a 503 while the relay restarts, then a normal
/// page, then connection refused (the canned relay stops listening) — the
/// loop survives all of it and ends only on its deadline.
#[test]
fn run_loop_waits_out_an_unreachable_relay() {
    let page = r#"{"epoch":2,"revision":1,"events":[],"first_seq":5}"#.to_string();
    let (base, server) = canned_relay_with_status(vec![(503, "unavailable".into()), (200, page)]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let mut rooms = vec![joined_room("family", 4)];
    let started = Instant::now();
    let err = run_loop(&ctx, &mut rooms, &mut None, Some(Instant::now() + Duration::from_millis(2500)), None)
        .expect_err("only the deadline ends the loop");
    assert!(err.to_string().contains("deadline"), "a transient relay error must not end the session: {err}");
    assert!(started.elapsed() >= Duration::from_millis(2400), "the loop ran until the deadline");
    let seen = server.join().expect("server thread");
    assert_eq!(seen.len(), 2, "{seen:?}");
    assert!(seen.iter().all(|l| l.starts_with("GET /v2/rooms/family/events?device=bot-1&after=4")), "{seen:?}");
    assert_eq!(rooms[0].cursor, 4, "nothing moved");
}

/// #755: a relay that serves requests concurrently — the canned one is
/// strictly sequential, and a watch stays open while other requests go on.
/// One room (`family`); rows come from the test or from a stored POST.
#[derive(Clone)]
struct WatchRelay {
    base: String,
    shared: std::sync::Arc<(std::sync::Mutex<WatchRelayState>, std::sync::Condvar)>,
}

struct WatchRelayState {
    /// (seq, device, returned to the bot). A row that is not returned is
    /// still scanned (`next_after`), like a Welcome for another device.
    rows: Vec<(i64, String, bool)>,
    /// Request lines with their arrival time.
    seen: Vec<(Instant, String)>,
    /// `GET /v2/watch`: 200 = wait for a row past the offset, anything
    /// else = that status at once with a plain body.
    watch_status: u16,
    /// Statuses for the next POSTs (then 200).
    post_statuses: VecDeque<u16>,
}

impl WatchRelay {
    fn start(last_seq: i64, watch_status: u16, post_statuses: &[u16]) -> WatchRelay {
        let listener = std::net::TcpListener::bind(("127.0.0.1", 0)).expect("bind");
        let base = format!("http://127.0.0.1:{}", listener.local_addr().expect("addr").port());
        let state = WatchRelayState {
            rows: vec![(last_seq, "bot-1".into(), true)], seen: Vec::new(), watch_status,
            post_statuses: post_statuses.iter().copied().collect(),
        };
        let relay = WatchRelay { base, shared: std::sync::Arc::new((std::sync::Mutex::new(state), std::sync::Condvar::new())) };
        let serving = relay.clone();
        // Detached: the listener lives until the test process ends.
        std::thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                let relay = serving.clone();
                std::thread::spawn(move || relay.serve(stream));
            }
        });
        relay
    }

    /// Append rows in one step: `(device, returned to the bot)`.
    fn push(&self, rows: &[(&str, bool)]) -> i64 {
        let (lock, changed) = &*self.shared;
        let mut state = lock.lock().expect("relay state");
        for (device, visible) in rows {
            let seq = state.rows.last().map_or(0, |r| r.0) + 1;
            state.rows.push((seq, device.to_string(), *visible));
        }
        changed.notify_all();
        state.rows.last().map_or(0, |r| r.0)
    }

    fn seen(&self, prefix: &str) -> Vec<(Instant, String)> {
        self.shared.0.lock().expect("relay state").seen.iter().filter(|(_, line)| line.starts_with(prefix)).cloned().collect()
    }

    fn serve(&self, mut stream: std::net::TcpStream) {
        use std::io::Read;
        let mut raw = Vec::new();
        let mut buf = [0u8; 4096];
        let header_end = loop {
            if let Some(at) = raw.windows(4).position(|w| w == b"\r\n\r\n") { break at + 4; }
            match stream.read(&mut buf) { Ok(n) if n > 0 => raw.extend_from_slice(&buf[..n]), _ => return }
        };
        let head = String::from_utf8_lossy(&raw[..header_end]).to_string();
        let length: usize = head.lines().find_map(|l| l.to_ascii_lowercase().strip_prefix("content-length:").map(|v| v.trim().parse().unwrap_or(0))).unwrap_or(0);
        while raw.len() < header_end + length {
            match stream.read(&mut buf) { Ok(n) if n > 0 => raw.extend_from_slice(&buf[..n]), _ => return }
        }
        let line = head.lines().next().unwrap_or_default().to_string();
        let number_after = |key: &str| -> i64 {
            line.split(key).nth(1).map(|rest| rest.chars().take_while(char::is_ascii_digit).collect::<String>()).and_then(|n| n.parse().ok()).unwrap_or(0)
        };
        let (lock, changed) = &*self.shared;
        let mut state = lock.lock().expect("relay state");
        state.seen.push((Instant::now(), line.clone()));
        let (status, body) = if line.starts_with("GET /v2/watch") {
            if state.watch_status != 200 {
                (state.watch_status, "nothing here".to_string())
            } else {
                let after = number_after("room=family:");
                let until = Instant::now() + Duration::from_secs(4);
                while state.rows.last().is_some_and(|r| r.0 <= after) && Instant::now() < until {
                    state = changed.wait_timeout(state, until.saturating_duration_since(Instant::now())).expect("relay wait").0;
                }
                let moved = state.rows.last().is_some_and(|r| r.0 > after);
                (200, if moved { r#"{"changed":["family"]}"#.to_string() } else { r#"{"changed":[]}"#.to_string() })
            }
        } else if line.starts_with("GET /v2/rooms/family/events") {
            let after = number_after("after=");
            let events: Vec<String> = state.rows.iter().filter(|r| r.0 > after && r.2).map(|(seq, device, _)| {
                format!(r#"{{"seq":{seq},"device":"{device}","client_id":"c-{seq}","kind":"application","epoch":2,"bytes":"AQID","sha256":"00","created_at":1}}"#)
            }).collect();
            let next_after = state.rows.last().map_or(after, |r| r.0.max(after));
            (200, format!(r#"{{"epoch":2,"revision":1,"events":[{}],"next_after":{next_after},"first_seq":1}}"#, events.join(",")))
        } else if line.starts_with("POST /v2/rooms/family/events") {
            match state.post_statuses.pop_front().unwrap_or(200) {
                200 => {
                    let seq = state.rows.last().map_or(0, |r| r.0) + 1;
                    state.rows.push((seq, "bot-1".into(), true));
                    changed.notify_all();
                    (200, format!(r#"{{"seq":{seq},"epoch":2,"revision":1,"duplicate":false}}"#))
                }
                status => (status, r#"{"error":"cas_mismatch"}"#.to_string()),
            }
        } else {
            (404, r#"{"error":"not_found"}"#.to_string())
        };
        drop(state);
        let _ = stream.write_all(format!("HTTP/1.1 {status} X\r\nContent-Length: {}\r\n\r\n{body}", body.len()).as_bytes());
    }
}

/// #755: with the relay watch, an idle room costs one read (the first
/// round) instead of one every 200 ms, a new row is read as soon as the
/// watch answers, and the next watch waits past a row the relay scanned
/// but did not return (a Welcome for another device) instead of being
/// answered at once for ever.
#[test]
fn relay_watch_reads_a_room_when_it_changes_not_every_round() {
    let relay = WatchRelay::start(4, 200, &[]);
    let client = Client::with_access(&relay.base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let mut rooms = vec![joined_room("family", 4)];
    let pusher = {
        let relay = relay.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(1300));
            relay.push(&[("bot-1", true), ("owner", false)]);
            Instant::now()
        })
    };
    let watch = relay_watch(&relay.base, &api::Access::None, "bot-1", true);
    let err = run_loop_watching(&ctx, &mut rooms, &mut None, Some(Instant::now() + Duration::from_millis(2500)), None, watch)
        .expect_err("only the deadline ends the loop");
    assert!(err.to_string().contains("deadline"), "{err}");
    let pushed = pusher.join().expect("pusher");
    assert_eq!((rooms[0].cursor, rooms[0].scanned), (5, 6), "row 5 was read, row 6 only scanned");
    let reads = relay.seen("GET /v2/rooms/family/events");
    // Plain polling reads about 12 times in 2.5 s.
    assert!((2..=4).contains(&reads.len()), "first round + the change: {reads:?}");
    assert_eq!(reads[0].1, "GET /v2/rooms/family/events?device=bot-1&after=4 HTTP/1.1");
    let read = reads.iter().find(|(at, _)| *at >= pushed).expect("a read after the row");
    assert!(read.0.duration_since(pushed) < Duration::from_secs(1), "read when the watch answered: {:?}", read.0.duration_since(pushed));
    let watches: Vec<String> = relay.seen("GET /v2/watch").into_iter().map(|(_, line)| line).collect();
    assert_eq!(watches[0], "GET /v2/watch?device=bot-1&wait=12000&room=family:4 HTTP/1.1", "{watches:?}");
    assert!(watches.last().is_some_and(|line| line.contains("room=family:6")), "the offset is past the scanned row: {watches:?}");
    assert!(!watches.iter().any(|line| line.contains("room=family:5")), "{watches:?}");
    assert!(watches.len() <= 4, "one request at a time, a second apart at least: {watches:?}");
}

/// #755 fallback: a relay without `/v2/watch` (plain 404) is asked once and
/// polled as before; a watch that fails (500) is polled as before too and
/// retried on the backoff. Either way a new row is still found.
#[test]
fn relay_watch_falls_back_to_polling_on_an_old_relay_or_an_error() {
    for (status, most_watches) in [(404u16, 1usize), (500, 2)] {
        let relay = WatchRelay::start(4, status, &[]);
        let client = Client::with_access(&relay.base, api::Access::None);
        let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
        let mut rooms = vec![joined_room("family", 4)];
        let pusher = {
            let relay = relay.clone();
            std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(600));
                relay.push(&[("bot-1", true)]);
            })
        };
        let watch = relay_watch(&relay.base, &api::Access::None, "bot-1", true);
        let err = run_loop_watching(&ctx, &mut rooms, &mut None, Some(Instant::now() + Duration::from_millis(1500)), None, watch)
            .expect_err("only the deadline ends the loop");
        assert!(err.to_string().contains("deadline"), "{status}: {err}");
        pusher.join().expect("pusher");
        assert_eq!(rooms[0].cursor, 5, "{status}: found by polling");
        let reads = relay.seen("GET /v2/rooms/family/events").len();
        assert!(reads >= 4, "{status}: every round reads the room again ({reads})");
        let watches = relay.seen("GET /v2/watch").len();
        assert!((1..=most_watches).contains(&watches), "{status}: {watches} watch requests");
    }
}

/// #755 off switch: no watch request at all, every round reads the room.
#[test]
fn relay_watch_off_is_plain_polling() {
    let relay = WatchRelay::start(4, 200, &[]);
    let client = Client::with_access(&relay.base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let mut rooms = vec![joined_room("family", 4)];
    let watch = relay_watch(&relay.base, &api::Access::None, "bot-1", false);
    assert_eq!(watch.mode(), watch::Mode::Poll("disabled"));
    let err = run_loop_watching(&ctx, &mut rooms, &mut None, Some(Instant::now() + Duration::from_millis(1000)), None, watch)
        .expect_err("only the deadline ends the loop");
    assert!(err.to_string().contains("deadline"), "{err}");
    assert!(relay.seen("GET /v2/watch").is_empty());
    assert!(relay.seen("GET /v2/rooms/family/events").len() >= 3);
}

/// #755, the constraint: while a watch is held open by a quiet relay, the
/// responder's output still leaves within a round — the loop never waits
/// on the watch — and work only the next read can do (the replay after a
/// 409 cas_mismatch) happens on the next round although the watch named
/// nothing.
#[test]
fn relay_watch_does_not_delay_the_responder_or_a_queued_replay() {
    use std::io::{BufRead, BufReader};
    let relay = WatchRelay::start(4, 200, &[409]);
    let client = Client::with_access(&relay.base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let dir = temp_dir("watch-responder");
    let sock = dir.join("responder.sock");
    let listener = std::os::unix::net::UnixListener::bind(&sock).expect("bind");
    let mut config = responder::Config::new(responder::Transport::Unix(sock), "owner".into());
    config.typing = false;
    let mut agent = Some(Responder::spawn(config, None).unwrap_or_else(|e| panic!("connect: {e}")));
    let (mut feeder, _) = listener.accept().expect("accept");
    let mut answers = BufReader::new(feeder.try_clone().expect("clone"));
    let writer = std::thread::spawn(move || {
        // The loop is idle by now: first round done, a watch in flight.
        std::thread::sleep(Duration::from_millis(700));
        let frame = serde_json::json!({"type": "notice", "room": "family", "text": "카드 결제", "id": "row-1"});
        feeder.write_all(format!("{frame}\n").as_bytes()).expect("feeder write");
        Instant::now()
    });
    let mut state = joined_room_at("family", 4, Some(dir.join("family.state")));
    state.device.create().expect("a one-member group to encrypt in");
    state.mode = Mode::Agent;
    let mut rooms = vec![state];
    let watch = relay_watch(&relay.base, &api::Access::None, "bot-1", true);
    let err = run_loop_watching(&ctx, &mut rooms, &mut agent, Some(Instant::now() + Duration::from_millis(2500)), None, watch)
        .expect_err("the deadline ends the loop");
    assert!(err.to_string().contains("deadline"), "{err}");
    let written = writer.join().expect("writer");
    let posts = relay.seen("POST /v2/rooms/family/events");
    assert_eq!(posts.len(), 2, "the 409 and its replay: {posts:?}");
    let (first, replay) = (posts[0].0, posts[1].0);
    // Nominal: within one 200 ms round each. The watch waits 12 s.
    assert!(first.saturating_duration_since(written) < Duration::from_secs(1), "notice → POST took {:?}", first.saturating_duration_since(written));
    assert!(replay.duration_since(first) < Duration::from_secs(1), "409 → replay took {:?}", replay.duration_since(first));
    assert!(rooms[0].retry.is_empty(), "the replay posted it");
    assert_eq!(rooms[0].cursor, 5, "the stored reply's own row was read when the watch answered");
    let watches = relay.seen("GET /v2/watch");
    assert!(watches.first().is_some_and(|(at, _)| *at < written), "a watch was in flight when the notice came: {watches:?}");
    answers.get_ref().set_read_timeout(Some(Duration::from_millis(500))).expect("timeout");
    let mut line = String::new();
    answers.read_line(&mut line).expect("answer");
    assert_eq!(serde_json::from_str::<serde_json::Value>(&line).expect("answer json"), serde_json::json!({"type": "notice_ack", "id": "row-1", "seq": 5}));
    let _ = std::fs::remove_dir_all(&dir);
}

/// #755: what makes a room be read without a relay change, and what a
/// watch waits on.
#[test]
fn needs_poll_and_watch_targets() {
    let mut room = joined_room("family", 4);
    assert!(!needs_poll(&room), "idle: acked == ack_sent, nothing queued");
    room.retry.push_back((b"again".to_vec(), 1, None));
    assert!(needs_poll(&room), "a queued replay");
    room.retry.clear();
    room.pending = Some(PendingCommit { seq: 5, welcome: None, targets: Vec::new() });
    assert!(needs_poll(&room), "an own commit waiting for its echo");
    room.pending = None;
    room.acked = 5;
    assert!(needs_poll(&room), "an ack is due");
    room.ack_disabled = true;
    assert!(!needs_poll(&room), "the relay refused this device's acks");
    room.ack_disabled = false;
    room.joined = false;
    assert!(!needs_poll(&room), "no ack before joining");

    let mut ahead = joined_room("ahead", 4);
    ahead.scanned = 9;
    let mut behind = joined_room("behind", 7);
    behind.scanned = 3;
    let mut halted = joined_room("halted", 2);
    halted.halted = true;
    assert_eq!(
        watch_targets(&[ahead, behind, halted, joined_room("fresh", 0)]),
        vec![("ahead".to_string(), 9), ("behind".to_string(), 7), ("fresh".to_string(), 0)],
    );
}

/// #755: `scanned` follows the page's `next_after` once the page was
/// processed; a page without the field (an older relay) and a failed read
/// leave it alone, and the cursor is never moved by it.
#[test]
fn poll_room_tracks_the_scanned_seq() {
    let scanned_page = r#"{"epoch":2,"revision":1,"events":[],"next_after":6,"first_seq":1}"#.to_string();
    let old_page = r#"{"epoch":2,"revision":1,"events":[],"first_seq":1}"#.to_string();
    let (base, server) = canned_relay_with_status(vec![(200, scanned_page), (200, old_page), (503, "unavailable".into())]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let mut room = joined_room("family", 4);
    poll_room(&ctx, &mut room, &mut None).unwrap_or_else(|e| panic!("scanned page: {e}"));
    assert_eq!((room.cursor, room.scanned), (4, 6));
    poll_room(&ctx, &mut room, &mut None).unwrap_or_else(|e| panic!("old page: {e}"));
    assert_eq!((room.cursor, room.scanned), (4, 6), "0 = no field, never a step back");
    poll_room(&ctx, &mut room, &mut None).expect_err("503");
    assert_eq!((room.cursor, room.scanned), (4, 6));
    assert_eq!(server.join().expect("server thread").len(), 3);
    assert_eq!(watch_targets(std::slice::from_ref(&room)), vec![("family".to_string(), 6)]);
}

/// #426 through `run_loop` (steward): 503 → page → connection refused (the
/// canned relay stops listening). `health.json` follows each transition
/// and still names the room; the session itself behaves exactly as #392.
#[test]
fn steward_health_file_follows_relay_transitions() {
    let dir = temp_dir("health-relay");
    let page = r#"{"epoch":2,"revision":1,"events":[],"first_seq":5}"#.to_string();
    let (base, server) = canned_relay_with_status(vec![(503, "unavailable".into()), (200, page)]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let steward = Steward { device: "bot-1".into(), rooms_dir: dir.clone(), identity_file: dir.join("identity.json"), multi_agent: false };
    let mut rooms = vec![joined_room("family", 4)];
    let err = run_loop(&ctx, &mut rooms, &mut None, Some(Instant::now() + Duration::from_millis(2500)), Some(&steward))
        .expect_err("only the deadline ends the loop");
    assert!(err.to_string().contains("deadline"), "{err}");
    assert_eq!(server.join().expect("server thread").len(), 2);
    let v: serde_json::Value = serde_json::from_slice(&std::fs::read(dir.join("health.json")).expect("health.json")).expect("json");
    assert_eq!((v["version"].as_u64(), v["device"].as_str()), (Some(1), Some("bot-1")));
    // 503 (gateway) → up → refused: two outages, the second still open.
    assert_eq!(v["relay"]["state"], "unreachable", "{v}");
    assert_eq!(v["relay"]["last_error_class"], "refused", "{v}");
    assert_eq!(v["relay"]["outages"], 2, "{v}");
    assert!(v["relay"]["attempts"].as_u64() >= Some(1), "{v}");
    assert_eq!(v["access"]["last_403"], serde_json::Value::Null);
    assert_eq!(v["rooms"][0]["room"], "family");
    assert_eq!((v["rooms"][0]["joined"].as_bool(), v["rooms"][0]["halted"].as_bool()), (Some(true), Some(false)));
    assert!(!dir.join("health.json.tmp").exists());
    let _ = std::fs::remove_dir_all(&dir);
}

/// #426: a 403 still ends the session (the service manager restarts it),
/// but `health.json` records it first.
#[test]
fn steward_health_file_records_the_403_that_ends_the_session() {
    let dir = temp_dir("health-403");
    let (base, server) = canned_relay_with_status(vec![(403, r#"{"error":"device_not_allowed"}"#.into())]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let steward = Steward { device: "bot-1".into(), rooms_dir: dir.clone(), identity_file: dir.join("identity.json"), multi_agent: false };
    let mut rooms = vec![joined_room("family", 4)];
    let err = run_loop(&ctx, &mut rooms, &mut None, Some(Instant::now() + Duration::from_secs(5)), Some(&steward))
        .expect_err("a 403 is fatal");
    assert_eq!(api::error_code(&err), Some("device_not_allowed"), "{err}");
    server.join().expect("server thread");
    let v: serde_json::Value = serde_json::from_slice(&std::fs::read(dir.join("health.json")).expect("health.json")).expect("json");
    assert_eq!(v["access"]["last_403"]["code"], "device_not_allowed", "{v}");
    assert_eq!(v["relay"]["state"], "up", "a 403 is an answer, not an outage: {v}");
    let _ = std::fs::remove_dir_all(&dir);
}

/// #1115 through `run_loop` (steward): another member closed `gone` (`room
/// close`, so every path answers 410 `room_closed`). The steward forgets
/// that room — the files `room close` removes, nothing else — and keeps
/// reading `family`; only the deadline ends the session, not the 410.
#[test]
fn steward_forgets_a_room_another_member_closed_and_keeps_the_others() {
    let dir = temp_dir("room-closed");
    let forgotten = ["gone.state", "gone.mode", "gone.state.refused", "gone.state.tmp"];
    for f in forgotten {
        std::fs::write(dir.join(f), b"x").expect("seed room file");
    }
    std::fs::write(dir.join("gone.wake"), b"call words").expect("seed wake file");
    let page = r#"{"epoch":2,"revision":1,"events":[],"first_seq":5}"#.to_string();
    let (base, server) = canned_relay_with_status(vec![
        (410, r#"{"error":"room_closed"}"#.into()), // round 1: gone
        (200, page.clone()),                         // round 1: family
        (200, page),                                 // round 2: family only
    ]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let steward = Steward { device: "bot-1".into(), rooms_dir: dir.clone(), identity_file: dir.join("identity.json"), multi_agent: false };
    let mut rooms = vec![joined_room_at("gone", 4, Some(dir.join("gone.state"))), joined_room("family", 4)];
    let err = run_loop(&ctx, &mut rooms, &mut None, Some(Instant::now() + Duration::from_millis(2500)), Some(&steward))
        .expect_err("only the deadline ends the loop");
    assert!(err.to_string().contains("deadline"), "a 410 room_closed is not fatal for a steward: {err}");
    let seen = server.join().expect("server thread");
    assert_eq!(seen.len(), 3, "gone read once, family every round: {seen:?}");
    assert!(seen[0].contains("gone"), "{}", seen[0]);
    assert!(seen[1].contains("family") && seen[2].contains("family"), "{seen:?}");
    assert_eq!(rooms.iter().map(|r| r.room.as_str()).collect::<Vec<_>>(), vec!["family"], "gone left the session");
    for f in forgotten {
        assert!(!dir.join(f).exists(), "{f} removed as `room close` would");
    }
    assert!(dir.join("gone.wake").exists(), "files `room close` keeps are kept");
    let _ = std::fs::remove_dir_all(&dir);
}

/// #1115: the single-room session (no steward) has no other room to keep
/// alive, so a 410 `room_closed` still ends it, as before.
#[test]
fn single_room_session_still_ends_on_room_closed() {
    let (base, server) = canned_relay_with_status(vec![(410, r#"{"error":"room_closed"}"#.into())]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let mut rooms = vec![joined_room("family", 4)];
    let err = run_loop(&ctx, &mut rooms, &mut None, Some(Instant::now() + Duration::from_secs(5)), None)
        .expect_err("a 410 ends a single-room session");
    assert_eq!(api::error_code(&err), Some("room_closed"), "{err}");
    server.join().expect("server thread");
}

/// #703 through `run_loop`: notices a sender (alert feeder) writes on the
/// responder socket are posted to the agent room and answered on that
/// same connection — `notice_ack` with the seq the relay stored it at
/// (also when the first POST hit a 409 cas_mismatch and the next poll's
/// replay stored it), `notice_nack` for one the loop does not post; a
/// notice without an id is posted exactly as before and never answered.
#[test]
fn run_loop_acks_a_posted_notice_on_the_senders_connection() {
    use std::io::{BufRead, BufReader};
    let page = r#"{"epoch":2,"revision":1,"events":[],"first_seq":5}"#.to_string();
    let stored = |seq: i64| format!(r#"{{"seq":{seq},"epoch":2,"revision":1,"duplicate":false}}"#);
    let (base, server) = canned_relay_with_status(vec![
        (200, page.clone()),                              // round 1: poll
        (200, stored(21)),                                // row-1
        (200, stored(22)),                                // the id-less notice
        (409, r#"{"error":"cas_mismatch"}"#.to_string()), // row-3: queued for the replay
        (200, page),                                      // round 2: poll
        (200, stored(23)),                                // row-3, replayed
    ]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let dir = temp_dir("notice-ack");
    let sock = dir.join("responder.sock");
    let listener = std::os::unix::net::UnixListener::bind(&sock).expect("bind");
    let mut config = responder::Config::new(responder::Transport::Unix(sock), "owner".into());
    config.typing = false;
    let mut agent = Some(Responder::spawn(config, None).unwrap_or_else(|e| panic!("connect: {e}")));
    let (mut feeder, _) = listener.accept().expect("accept");
    for frame in [
        serde_json::json!({"type": "notice", "room": "soonwook", "text": "카드 결제 1", "id": "row-1"}),
        serde_json::json!({"type": "notice", "room": "soonwook", "text": "no id"}),
        // Single-room wire: a notice for another room stays unsaid.
        serde_json::json!({"type": "notice", "room": "elsewhere", "text": "x", "id": "row-2"}),
        serde_json::json!({"type": "notice", "room": "soonwook", "text": "카드 결제 3", "id": "row-3"}),
    ] {
        feeder.write_all(format!("{frame}\n").as_bytes()).expect("feeder write");
    }
    std::thread::sleep(Duration::from_millis(300)); // all four reach the pump in round 1
    let mut state = joined_room_at("soonwook", 4, Some(dir.join("soonwook.state")));
    state.device.create().expect("a one-member group to encrypt in");
    state.mode = Mode::Agent;
    let mut rooms = vec![state];
    let err = run_loop(&ctx, &mut rooms, &mut agent, Some(Instant::now() + Duration::from_millis(2500)), None)
        .expect_err("the deadline ends the loop");
    assert!(err.to_string().contains("deadline"), "{err}");
    let seen = server.join().expect("relay");
    assert_eq!(seen.len(), 6, "{seen:?}");
    assert!(seen[0].starts_with("GET /v2/rooms/soonwook/events") && seen[4].starts_with("GET /v2/rooms/soonwook/events"), "{seen:?}");
    assert!([1, 2, 3, 5].iter().all(|&i| seen[i].starts_with("POST /v2/rooms/soonwook/events")), "{seen:?}");
    assert!(rooms[0].retry.is_empty(), "the replay posted row-3");

    feeder.set_read_timeout(Some(Duration::from_millis(500))).expect("timeout");
    let mut answers = BufReader::new(feeder);
    let mut read = || {
        let mut line = String::new();
        answers.read_line(&mut line).ok().filter(|n| *n > 0).map(|_| serde_json::from_str::<serde_json::Value>(&line).expect("answer json"))
    };
    assert_eq!(read(), Some(serde_json::json!({"type": "notice_ack", "id": "row-1", "seq": 21})));
    assert_eq!(read(), Some(serde_json::json!({"type": "notice_nack", "id": "row-2", "reason": "not_agent_room"})));
    assert_eq!(read(), Some(serde_json::json!({"type": "notice_ack", "id": "row-3", "seq": 23})));
    assert_eq!(read(), None, "nothing for the id-less notice");
    drop(agent);
    let _ = std::fs::remove_dir_all(&dir);
}

/// #761 end to end through `run_loop`: the worker sends an `attachment`
/// frame and, at once, its `result`. The poll loop posts the descriptor
/// with a `file-v2-<uuid>` client_id first, the answer after it (the next
/// round), and the bridge gets `attachment_ack` on its connection.
#[test]
fn run_loop_posts_an_outbound_attachment_before_the_answer() {
    use crate::attachment_out::tests::{bridge_file, PNG};
    use std::io::{BufRead, BufReader};
    let page = r#"{"epoch":2,"revision":1,"events":[],"first_seq":5}"#.to_string();
    let stored = |seq: i64| format!(r#"{{"seq":{seq},"epoch":2,"revision":1,"duplicate":false}}"#);
    let (base, server) = canned_relay_raw(vec![
        (200, page.clone()), // round 1: poll (the frame starts the upload)
        (200, page.clone()), // round 2: poll
        (200, stored(21)),   // the descriptor
        (200, page),         // round 3: poll
        (200, stored(22)),   // the answer
    ]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let dir = temp_dir("attachment-out");
    let spool = dir.join("spool");
    std::fs::create_dir_all(&spool).expect("spool");
    let sock = dir.join("responder.sock");
    let listener = std::os::unix::net::UnixListener::bind(&sock).expect("bind");
    let mut config = responder::Config::new(responder::Transport::Unix(sock), "owner".into());
    config.typing = false;
    config.attachments_out = Some(attachment_out::OutConfig { spool_dir: spool.clone(), max_bytes: 1_000, per_turn: 4 });
    let mut responder = Responder::spawn(config, None).unwrap_or_else(|e| panic!("connect: {e}"));
    let uploads: std::sync::Arc<std::sync::Mutex<Vec<Vec<u8>>>> = Default::default();
    let seen_uploads = uploads.clone();
    responder.set_uploader(std::sync::Arc::new(move |room: &str, ciphertext: &[u8]| {
        assert_eq!(room, "soonwook");
        seen_uploads.lock().unwrap().push(ciphertext.to_vec());
        Ok(attachment::sha256_hex(ciphertext))
    }));
    let (mut feeder, _) = listener.accept().expect("accept");
    let offer = responder
        .offer(Inbound { room: "soonwook".into(), seq: 5, sender_device: "owner-pc".into(), text: "사진 만들어 줘".into(), peer_depth: 0, via_moderator: false, attachment: None })
        .expect("offer");
    assert_eq!(offer, responder::Offer::Started);
    let mut agent = Some(responder);
    let (path, object) = bridge_file(&spool, PNG);
    for frame in [
        serde_json::json!({"type": "attachment", "turn_id": "t-5", "attachment": object}),
        serde_json::json!({"type": "result", "turn_id": "t-5", "status": "complete", "session_id": "s1", "text": "다 됐어요"}),
    ] {
        feeder.write_all(format!("{frame}\n").as_bytes()).expect("feeder write");
    }
    std::thread::sleep(Duration::from_millis(300)); // both frames reach the pump in round 1
    let mut state = joined_room_at("soonwook", 4, Some(dir.join("soonwook.state")));
    state.device.create().expect("a one-member group to encrypt in");
    state.mode = Mode::Agent;
    let mut rooms = vec![state];
    let err = run_loop(&ctx, &mut rooms, &mut agent, Some(Instant::now() + Duration::from_millis(2500)), None)
        .expect_err("the deadline ends the loop");
    assert!(err.to_string().contains("deadline"), "{err}");
    let seen = server.join().expect("relay");
    assert_eq!(seen.len(), 5, "{seen:?}");
    let first_line = |i: usize| seen[i].lines().next().unwrap_or_default().to_string();
    assert!([0, 1, 3].iter().all(|&i| first_line(i).starts_with("GET /v2/rooms/soonwook/events")), "{seen:?}");
    assert!(first_line(2).starts_with("POST /v2/rooms/soonwook/events") && seen[2].contains(r#""client_id":"file-v2-"#), "{}", seen[2]);
    assert!(first_line(4).starts_with("POST /v2/rooms/soonwook/events") && seen[4].contains(r#""client_id":"bot-1-echo-"#), "{}", seen[4]);
    assert_eq!(uploads.lock().unwrap().len(), 1);
    assert!(!path.exists(), "the spool file is gone");

    feeder.set_read_timeout(Some(Duration::from_millis(500))).expect("timeout");
    let mut answers = BufReader::new(feeder);
    let mut read = || {
        let mut line = String::new();
        answers.read_line(&mut line).ok().filter(|n| *n > 0).map(|_| serde_json::from_str::<serde_json::Value>(&line).expect("answer json"))
    };
    assert_eq!(read().map(|turn| turn["type"].clone()), Some(serde_json::json!("turn")));
    assert_eq!(read(), Some(serde_json::json!({"type": "attachment_ack", "turn_id": "t-5", "sha256": &attachment::sha256_hex(PNG)[..12]})));
    assert_eq!(read(), None);
    drop(agent);
    let _ = std::fs::remove_dir_all(&dir);
}

fn temp_dir(tag: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("native-mls-bot-{tag}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(dir.join("cmd")).expect("mkdir cmd");
    std::fs::create_dir_all(dir.join("out")).expect("mkdir out");
    dir
}

/// #372 P1→P2: the signer leaves a single-room state file as an identity
/// file; the identity reproduces the key without the group; overwrite and a
/// foreign device are refused.
#[test]
fn identity_file_splits_a_room_state_and_refuses_overwrite() {
    let dir = temp_dir("identity");
    let state = dir.join("family.state");
    let identity = dir.join("identity.json");
    let mut dev = Device::new("bot-1").unwrap_or_else(|_| panic!("device new"));
    dev.create().expect("create");
    let key = dev.public_key().expect("public key");
    persist_state(&state, "family", "bot-1", &mut dev, 3, 1, true, 0).expect("persist");
    extract_identity(&state, "family", "bot-1", &identity).expect("extract");
    let mut again = load_identity(&identity, "bot-1").expect("load identity");
    assert_eq!(again.public_key().expect("key"), key);
    again.create().expect("the identity carries no group, so a new one can be founded");
    assert!(extract_identity(&state, "family", "bot-1", &identity).is_err(), "no overwrite");
    assert!(load_identity(&identity, "bot-2").is_err(), "foreign device refused");
    // The room state still resumes as before.
    let (resumed, cursor, epoch, joined, _) = load_state(Some(&state), "family", "bot-1").expect("load").expect("present");
    assert_eq!((cursor, epoch, joined), (3, 1, true));
    drop(resumed);
    let _ = std::fs::remove_dir_all(&dir);
}

/// #492: `identity-public-key` reads the signer's key offline — with the
/// device named or taken from the envelope; a foreign device or a missing
/// file fails closed.
#[test]
fn identity_public_key_matches_the_signer() {
    let dir = temp_dir("identity-pubkey");
    let identity = dir.join("identity.json");
    let mut dev = Device::new("bot-1").unwrap_or_else(|_| panic!("device new"));
    let key = hex(&dev.public_key().expect("public key"));
    write_identity(&identity, "bot-1", &dev).expect("write identity");
    assert_eq!(key.len(), 64);
    assert_eq!(identity_public_key(&identity, Some("bot-1")).expect("named"), key);
    assert_eq!(identity_public_key(&identity, None).expect("from envelope"), key);
    assert!(identity_public_key(&identity, Some("bot-2")).is_err(), "foreign device refused");
    assert!(identity_public_key(&dir.join("missing.json"), None).is_err(), "missing file");
    let _ = std::fs::remove_dir_all(&dir);
}

/// #372 P2 end to end without a relay beyond canned replies: the steward
/// founds `family`, invites a real peer device from its published key
/// package (consume → commit POST with the post-commit roster), merges on
/// its own commit echo and sends the Welcome; the peer joins and decrypts.
/// Then the roster shows both, mode changes are exclusive, and remove
/// posts a bare commit.
#[test]
fn steward_founds_a_room_invites_a_peer_and_removes_it() {
    let dir = temp_dir("steward");
    let identity = dir.join("identity.json");
    write_identity(&identity, "bot-1", &Device::new("bot-1").unwrap_or_else(|_| panic!("device new"))).expect("identity");
    let mut peer = Device::new("owner-pc").unwrap_or_else(|_| panic!("peer"));
    let kp = peer.key_package().expect("peer key package");
    let kp_body = serde_json::json!({"ref": api::ref_hex(&kp), "bytes": crate::b64::encode(&kp), "expires_at": 0}).to_string();
    let (base, server) = canned_relay(vec![
        kp_body,
        r#"{"seq":1,"epoch":0,"revision":1,"duplicate":false}"#.into(),   // invite commit
        r#"{"seq":2,"epoch":1,"revision":2,"duplicate":false}"#.into(),   // welcome
        r#"{"seq":3,"epoch":1,"revision":3,"duplicate":false}"#.into(),   // remove commit
    ]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let steward = Steward { device: "bot-1".into(), rooms_dir: dir.clone(), identity_file: identity.clone(), multi_agent: false };
    let mut rooms = Vec::new();

    let out = steward.execute(&ctx, &mut rooms, &Command { op: "create".into(), room: "family".into(), arg: String::new() }).expect("create");
    assert_eq!(out["mode"], "silent", "D3: silent by default");
    assert!(rooms[0].joined && rooms[0].mode == Mode::Silent && dir.join("family.state").exists());
    assert_eq!(std::fs::read_to_string(dir.join("family.mode")).expect("mode file"), "silent");
    assert!(steward.execute(&ctx, &mut rooms, &Command { op: "create".into(), room: "family".into(), arg: String::new() }).is_err(), "no double create");

    let out = steward.execute(&ctx, &mut rooms, &Command { op: "invite".into(), room: "family".into(), arg: "owner-pc".into() }).expect("invite");
    assert_eq!(out["seq"], 1);
    assert_eq!(out["key_source"], "room", "#380 P5: a room-scoped package wins; the lobby is never asked (see request count below)");
    let members: Vec<String> = out["members"].as_array().expect("members").iter().map(|v| v.as_str().unwrap().to_string()).collect();
    assert_eq!(members, vec!["bot-1".to_string(), "owner-pc".to_string()]);
    assert!(rooms[0].pending.is_some());
    assert!(steward.execute(&ctx, &mut rooms, &Command { op: "invite".into(), room: "family".into(), arg: "owner-pc".into() }).is_err(), "one pending commit at a time");

    // The relay echoes our commit at seq 1: merge, epoch 0 → 1, Welcome goes out to the target.
    let echo = StoredRow { seq: 1, device: "bot-1".into(), client_id: "bot-1-invite-0".into(), kind: "commit".into(), epoch: 0,
        bytes: Vec::new(), sha256: String::new(), created_at: 0 };
    let pending = rooms[0].pending.take().expect("pending");
    let welcome = pending.welcome.clone().expect("invite carries a welcome");
    own_commit_echo(&ctx, &mut rooms[0], &echo, pending).expect("own commit echo");
    assert_eq!(rooms[0].epoch, 1);
    assert!(rooms[0].pending.is_none());

    peer.join(&welcome).expect("peer joins from the welcome");
    let ct = encrypt_frame(&mut rooms[0].device, "family", "bot-1", b"hello family").expect("encrypt");
    let (sender, plaintext) = decrypt_frame(&mut peer, "family", &ct).expect("peer decrypts");
    assert_eq!((sender.as_slice(), plaintext.as_slice()), (&b"bot-1"[..], &b"hello family"[..]));

    let out = steward.execute(&ctx, &mut rooms, &Command { op: "members".into(), room: "family".into(), arg: String::new() }).expect("members");
    let ids: Vec<&str> = out["members"].as_array().expect("list").iter().map(|m| m["device"].as_str().unwrap()).collect();
    assert_eq!(ids, vec!["bot-1", "owner-pc"]);

    // Mode: one agent room at a time.
    steward.execute(&ctx, &mut rooms, &Command { op: "mode".into(), room: "family".into(), arg: "agent".into() }).expect("mode agent");
    assert_eq!(rooms[0].mode, Mode::Agent);
    assert!(steward.execute(&ctx, &mut rooms, &Command { op: "create".into(), room: "two".into(), arg: "agent".into() }).is_err(), "second agent room refused");
    steward.execute(&ctx, &mut rooms, &Command { op: "mode".into(), room: "family".into(), arg: "silent".into() }).expect("mode silent");
    assert!(steward.execute(&ctx, &mut rooms, &Command { op: "mode".into(), room: "family".into(), arg: "loud".into() }).is_err());

    // Remove: bare commit, pending until echoed.
    let out = steward.execute(&ctx, &mut rooms, &Command { op: "remove".into(), room: "family".into(), arg: "owner-pc".into() }).expect("remove");
    assert_eq!(out["seq"], 3);
    assert_eq!(out["members"].as_array().expect("members").len(), 1);
    assert!(rooms[0].pending.as_ref().is_some_and(|p| p.welcome.is_none()));
    assert!(steward.execute(&ctx, &mut rooms, &Command { op: "remove".into(), room: "family".into(), arg: "nobody".into() }).is_err());

    let seen = server.join().expect("server thread");
    assert_eq!(seen.len(), 4, "{seen:?}");
    assert!(seen[0].starts_with("GET /v2/rooms/family/keypackages?device=owner-pc&consumer=bot-1"), "{}", seen[0]);
    assert!(seen[1].starts_with("POST /v2/rooms/family/events"), "{}", seen[1]);
    assert!(seen[2].starts_with("POST /v2/rooms/family/events"), "{}", seen[2]);
    assert!(seen[3].starts_with("POST /v2/rooms/family/events"), "{}", seen[3]);
    let _ = std::fs::remove_dir_all(&dir);
}

/// #380 P5: a device without a room-scoped package is invited from its
/// lobby package (room consume 404 → lobby consume → commit POST,
/// `key_source: lobby`); when the lobby is empty too the error names
/// both pools and nothing is posted.
#[test]
fn steward_invite_falls_back_to_the_lobby_key_package() {
    let dir = temp_dir("steward-lobby");
    let identity = dir.join("identity.json");
    write_identity(&identity, "bot-1", &Device::new("bot-1").unwrap_or_else(|_| panic!("device new"))).expect("identity");
    let mut peer = Device::new("owner-pc").unwrap_or_else(|_| panic!("peer"));
    let kp = peer.key_package().expect("peer key package");
    let kp_body = serde_json::json!({"ref": api::ref_hex(&kp), "bytes": crate::b64::encode(&kp), "expires_at": 0}).to_string();
    let none = r#"{"error":"no_live_key_package"}"#.to_string();
    let (base, server) = canned_relay_with_status(vec![
        (404, none.clone()),                                                    // family: room consume — nothing
        (200, kp_body),                                                         // family: lobby consume
        (200, r#"{"seq":1,"epoch":0,"revision":1,"duplicate":false}"#.into()),  // family: invite commit
        (404, none.clone()),                                                    // two: room consume — nothing
        (404, none),                                                            // two: lobby consume — nothing
    ]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let steward = Steward { device: "bot-1".into(), rooms_dir: dir.clone(), identity_file: identity.clone(), multi_agent: false };
    let mut rooms = Vec::new();

    steward.execute(&ctx, &mut rooms, &Command { op: "create".into(), room: "family".into(), arg: String::new() }).expect("create family");
    let out = steward.execute(&ctx, &mut rooms, &Command { op: "invite".into(), room: "family".into(), arg: "owner-pc".into() }).expect("invite via lobby");
    assert_eq!(out["key_source"], "lobby");
    assert_eq!(out["seq"], 1);
    assert_eq!(out["target"], "owner-pc");
    let members: Vec<String> = out["members"].as_array().expect("members").iter().map(|v| v.as_str().unwrap().to_string()).collect();
    assert_eq!(members, vec!["bot-1".to_string(), "owner-pc".to_string()]);
    assert!(rooms[0].pending.as_ref().is_some_and(|p| p.welcome.is_some() && p.targets == vec!["owner-pc".to_string()]));

    // Both pools empty: the error names the lobby, no commit is posted, no pending.
    steward.execute(&ctx, &mut rooms, &Command { op: "create".into(), room: "two".into(), arg: String::new() }).expect("create two");
    let err = steward.execute(&ctx, &mut rooms, &Command { op: "invite".into(), room: "two".into(), arg: "owner-pc".into() }).expect_err("no package anywhere");
    let text = err.to_string();
    assert!(text.contains("no key package for owner-pc in room two or in the lobby"), "{text}");
    assert!(text.contains("로비 키"), "{text}");
    assert!(rooms[1].pending.is_none());

    let seen = server.join().expect("server thread");
    assert_eq!(seen.len(), 5, "{seen:?}");
    assert_eq!(seen[0], "GET /v2/rooms/family/keypackages?device=owner-pc&consumer=bot-1 HTTP/1.1");
    assert_eq!(seen[1], "GET /v2/lobby/keypackages?device=owner-pc&consumer=bot-1&room=family HTTP/1.1");
    assert!(seen[2].starts_with("POST /v2/rooms/family/events"), "{}", seen[2]);
    assert_eq!(seen[3], "GET /v2/rooms/two/keypackages?device=owner-pc&consumer=bot-1 HTTP/1.1");
    assert_eq!(seen[4], "GET /v2/lobby/keypackages?device=owner-pc&consumer=bot-1&room=two HTTP/1.1");
    let _ = std::fs::remove_dir_all(&dir);
}

/// #1047 A: the steward is restarted after its invite commit was POSTed
/// and before it read the relay's echo of it. The new process has only the
/// files; on the echo it must still merge its own commit (or its group
/// stays an epoch behind the room for good) and send the Welcome — the
/// invite consumed the target's key package, so a lost Welcome strands it.
#[test]
fn steward_invite_survives_a_restart_before_its_commit_echo() {
    let dir = temp_dir("steward-restart");
    let identity = dir.join("identity.json");
    write_identity(&identity, "bot-1", &Device::new("bot-1").unwrap_or_else(|_| panic!("device new"))).expect("identity");
    let mut peer = Device::new("owner-pc").unwrap_or_else(|_| panic!("peer"));
    let kp = peer.key_package().expect("peer key package");
    let kp_body = serde_json::json!({"ref": api::ref_hex(&kp), "bytes": crate::b64::encode(&kp), "expires_at": 0}).to_string();
    let echo = r#"{"seq":1,"device":"bot-1","client_id":"bot-1-invite-0","kind":"commit","epoch":0,"bytes":"AQID","sha256":"00","created_at":1}"#;
    let (base, server) = canned_relay_raw(vec![
        (200, kp_body),
        (200, r#"{"seq":1,"epoch":0,"revision":1,"duplicate":false}"#.into()),            // invite commit
        (200, format!(r#"{{"epoch":1,"revision":1,"events":[{echo}],"first_seq":1}}"#)),  // first poll after the restart
        (200, r#"{"seq":2,"epoch":1,"revision":2,"duplicate":false}"#.into()),            // welcome
    ]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let steward = Steward { device: "bot-1".into(), rooms_dir: dir.clone(), identity_file: identity.clone(), multi_agent: false };
    let mut rooms = Vec::new();
    steward.execute(&ctx, &mut rooms, &Command { op: "create".into(), room: "family".into(), arg: String::new() }).expect("create");
    let out = steward.execute(&ctx, &mut rooms, &Command { op: "invite".into(), room: "family".into(), arg: "owner-pc".into() }).expect("invite");
    assert_eq!(out["seq"], 1);
    assert_eq!(rooms[0].device.epoch(), Some(0), "pending until the echo");

    // The process dies here (deploy, crash, a fatal error in another room's
    // poll); the next one resumes from the files alone.
    drop(rooms);
    let mut rooms = vec![load_room(&dir, "family", "bot-1").expect("room state reloads")];
    poll_room(&ctx, &mut rooms[0], &mut None).unwrap_or_else(|e| panic!("poll after the restart: {e}"));
    assert_eq!(rooms[0].device.epoch(), Some(1), "the restarted steward merges its own commit on the echo");
    assert!(rooms[0].pending.is_none(), "nothing left pending once the Welcome is out");

    let seen = server.join().expect("server thread");
    assert_eq!(seen.len(), 4, "{seen:?}");
    let post = &seen[3];
    assert!(post.starts_with("POST /v2/rooms/family/events"), "{post}");
    let body: serde_json::Value = serde_json::from_str(&post[post.find("\r\n\r\n").expect("body") + 4..]).expect("json body");
    assert_eq!(body["kind"], "welcome");
    assert_eq!(body["targets"], serde_json::json!(["owner-pc"]));
    let welcome = crate::b64::decode(body["bytes"].as_str().expect("bytes")).expect("b64");
    peer.join(&welcome).expect("the invited device joins from the Welcome");
    let ct = encrypt_frame(&mut rooms[0].device, "family", "bot-1", b"after the restart").expect("encrypt");
    let (sender, plaintext) = decrypt_frame(&mut peer, "family", &ct).expect("peer decrypts");
    assert_eq!((sender.as_slice(), plaintext.as_slice()), (&b"bot-1"[..], &b"after the restart"[..]));
    let _ = std::fs::remove_dir_all(&dir);
}

/// #1047 A, the other restart points of an invite, each from the files
/// alone: (a) before the relay answered the POST (`seq` 0 on disk) — the
/// first own commit echo is the pending one; (b) after the merge was
/// flushed and before the Welcome went out — the next page sends it; (c)
/// the pending commit is gone without its echo (a foreign commit took the
/// epoch) — its Welcome is dropped, never sent; (d) a refused POST leaves
/// nothing pending on disk.
#[test]
fn steward_pending_commit_on_disk_covers_each_restart_point() {
    let dir = temp_dir("steward-restart-points");
    let identity = dir.join("identity.json");
    write_identity(&identity, "bot-1", &Device::new("bot-1").unwrap_or_else(|_| panic!("device new"))).expect("identity");
    let mut peers: Vec<Device> = (0..4).map(|_| Device::new("owner-pc").unwrap_or_else(|_| panic!("peer"))).collect();
    let kp_body = |peer: &mut Device| {
        let kp = peer.key_package().expect("peer key package");
        serde_json::json!({"ref": api::ref_hex(&kp), "bytes": crate::b64::encode(&kp), "expires_at": 0}).to_string()
    };
    let commit = || (200u16, r#"{"seq":1,"epoch":0,"revision":1,"duplicate":false}"#.to_string());
    let welcome = || (200u16, r#"{"seq":2,"epoch":1,"revision":2,"duplicate":false}"#.to_string());
    let echo = r#"{"seq":1,"device":"bot-1","client_id":"bot-1-invite-0","kind":"commit","epoch":0,"bytes":"AQID","sha256":"00","created_at":1}"#;
    let (base, server) = canned_relay_raw(vec![
        (200, kp_body(&mut peers[0])), commit(),                                          // a: invite
        (200, format!(r#"{{"epoch":1,"revision":1,"events":[{echo}],"first_seq":1}}"#)),  // a: echo after the restart
        welcome(),                                                                        // a: welcome
        (200, kp_body(&mut peers[1])), commit(),                                          // b: invite
        (200, r#"{"epoch":1,"revision":1,"events":[],"first_seq":1}"#.into()),            // b: page after the restart
        welcome(),                                                                        // b: welcome
        (200, kp_body(&mut peers[2])), commit(),                                          // c: invite
        (200, r#"{"epoch":1,"revision":1,"events":[],"first_seq":1}"#.into()),            // c: page after the restart
        (200, kp_body(&mut peers[3])),                                                    // d: invite
        (409, r#"{"error":"cas_mismatch"}"#.into()),                                      // d: commit refused
    ]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let steward = Steward { device: "bot-1".into(), rooms_dir: dir.clone(), identity_file: identity.clone(), multi_agent: false };
    let mut rooms = Vec::new();
    for room in ["a", "b", "c", "d"] {
        steward.execute(&ctx, &mut rooms, &Command { op: "create".into(), room: room.into(), arg: String::new() }).expect("create");
    }
    let invite = |rooms: &mut Vec<RoomState>, room: &str| {
        steward.execute(&ctx, rooms, &Command { op: "invite".into(), room: room.into(), arg: "owner-pc".into() })
    };

    // (a) The disk as the POST left it: pending commit, Welcome, seq 0.
    invite(&mut rooms, "a").expect("invite a");
    rooms[0].pending.as_mut().expect("pending").seq = 0;
    flush(&ctx, &mut rooms[0]).expect("flush");
    rooms[0] = load_room(&dir, "a", "bot-1").expect("reload a");
    assert!(rooms[0].pending.as_ref().is_some_and(|p| p.seq == 0 && p.welcome.is_some()) && rooms[0].device.has_pending());
    poll_room(&ctx, &mut rooms[0], &mut None).unwrap_or_else(|e| panic!("poll a: {e}"));
    assert_eq!(rooms[0].device.epoch(), Some(1), "(a) merged on the first own commit echo");
    assert!(rooms[0].pending.is_none());

    // (b) The disk as the merge left it: merged group, Welcome still to send.
    invite(&mut rooms, "b").expect("invite b");
    rooms[1].device.merge_pending().expect("merge");
    (rooms[1].sync.cursor, rooms[1].sync.epoch) = (1, 1);
    flush(&ctx, &mut rooms[1]).expect("flush");
    rooms[1] = load_room(&dir, "b", "bot-1").expect("reload b");
    assert!(rooms[1].pending.as_ref().is_some_and(|p| p.seq == 1) && !rooms[1].device.has_pending());
    poll_room(&ctx, &mut rooms[1], &mut None).unwrap_or_else(|e| panic!("poll b: {e}"));
    assert!(rooms[1].pending.is_none() && rooms[1].dirty, "(b) sent, and the record leaves the file at the round's flush");
    flush(&ctx, &mut rooms[1]).expect("flush");
    assert!(load_room(&dir, "b", "bot-1").expect("reload b").pending.is_none());

    // (c) The group no longer holds the commit and its echo never came.
    invite(&mut rooms, "c").expect("invite c");
    rooms[2].device.clear_pending().expect("a foreign commit took the epoch");
    rooms[2].pending.as_mut().expect("pending").seq = 0;
    flush(&ctx, &mut rooms[2]).expect("flush");
    rooms[2] = load_room(&dir, "c", "bot-1").expect("reload c");
    poll_room(&ctx, &mut rooms[2], &mut None).unwrap_or_else(|e| panic!("poll c: {e}"));
    assert!(rooms[2].pending.is_none() && rooms[2].dirty, "(c) dropped");
    assert_eq!(rooms[2].device.epoch(), Some(0));

    // (d) A refused POST: nothing pending, in memory or on disk.
    assert!(invite(&mut rooms, "d").is_err());
    assert!(rooms[3].pending.is_none() && !rooms[3].device.has_pending());
    let reloaded = load_room(&dir, "d", "bot-1").expect("reload d");
    assert!(reloaded.pending.is_none() && !reloaded.device.has_pending());

    let seen = server.join().expect("server thread");
    assert_eq!(seen.len(), 13, "(c) sent no Welcome: {seen:?}");
    let welcome_of = |raw: &str| {
        let body: serde_json::Value = serde_json::from_str(&raw[raw.find("\r\n\r\n").expect("body") + 4..]).expect("json body");
        assert_eq!((body["kind"].as_str(), body["epoch"].as_i64()), (Some("welcome"), Some(1)), "{body}");
        crate::b64::decode(body["bytes"].as_str().expect("bytes")).expect("b64")
    };
    for (peer, raw, room) in [(0, &seen[3], 0), (1, &seen[7], 1)] {
        peers[peer].join(&welcome_of(raw)).expect("the invited device joins");
        let name = rooms[room].room.clone();
        let ct = encrypt_frame(&mut rooms[room].device, &name, "bot-1", b"hi").expect("encrypt");
        assert_eq!(decrypt_frame(&mut peers[peer], &name, &ct).expect("peer decrypts").1, b"hi".to_vec());
    }
    let _ = std::fs::remove_dir_all(&dir);
}

/// #389: `close` tombstones the relay room and forgets it locally (state,
/// mode, refusal marker, in-memory entry). The agent room is refused
/// without touching the relay; a room the relay never saw (404
/// `no_such_room`) and one this steward was removed from (403
/// `not_a_member`) are forgotten locally only; an unknown room is an error.
#[test]
fn steward_close_tombstones_the_relay_room_and_forgets_it() {
    let dir = temp_dir("steward-close");
    let identity = dir.join("identity.json");
    write_identity(&identity, "bot-1", &Device::new("bot-1").unwrap_or_else(|_| panic!("device new"))).expect("identity");
    let (base, server) = canned_relay_with_status(vec![
        (200, r#"{"closed":true}"#.into()),                 // family: closed
        (404, r#"{"error":"no_such_room"}"#.into()),        // two: founded, never invited
        (403, r#"{"error":"not_a_member"}"#.into()),        // three: removed from it
    ]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let steward = Steward { device: "bot-1".into(), rooms_dir: dir.clone(), identity_file: identity.clone(), multi_agent: false };
    let mut rooms = Vec::new();
    for room in ["family", "two", "three"] {
        steward.execute(&ctx, &mut rooms, &Command { op: "create".into(), room: room.into(), arg: String::new() }).expect("create");
    }
    // A stale refusal marker goes with the room.
    std::fs::write(refused_marker_path(&dir.join("family.state")), b"{}").expect("marker");

    let out = steward.execute(&ctx, &mut rooms, &Command { op: "close".into(), room: "family".into(), arg: String::new() }).expect("close family");
    assert_eq!((out["op"].as_str(), out["relay"].as_str()), (Some("close"), Some("closed")));
    for file in ["family.state", "family.mode", "family.state.refused"] {
        assert!(!dir.join(file).exists(), "{file} must be gone");
    }
    assert_eq!(rooms.iter().map(|r| r.room.as_str()).collect::<Vec<_>>(), vec!["two", "three"]);
    assert!(rooms_on_disk(&dir).expect("scan").iter().all(|r| r != "family"), "a restart must not resurrect it");

    // The agent room is refused before any request.
    steward.execute(&ctx, &mut rooms, &Command { op: "mode".into(), room: "two".into(), arg: "agent".into() }).expect("mode agent");
    assert!(steward.execute(&ctx, &mut rooms, &Command { op: "close".into(), room: "two".into(), arg: String::new() }).is_err());
    assert!(dir.join("two.state").exists());
    steward.execute(&ctx, &mut rooms, &Command { op: "mode".into(), room: "two".into(), arg: "silent".into() }).expect("mode silent");

    let out = steward.execute(&ctx, &mut rooms, &Command { op: "close".into(), room: "two".into(), arg: String::new() }).expect("close two");
    assert_eq!(out["relay"], "absent");
    let out = steward.execute(&ctx, &mut rooms, &Command { op: "close".into(), room: "three".into(), arg: String::new() }).expect("close three");
    assert_eq!(out["relay"], "not_member");
    assert!(rooms.is_empty());
    assert!(steward.execute(&ctx, &mut rooms, &Command { op: "close".into(), room: "family".into(), arg: String::new() }).is_err(), "unknown room");

    let seen = server.join().expect("server thread");
    assert_eq!(seen, vec![
        "POST /v2/rooms/family/close?device=bot-1 HTTP/1.1".to_string(),
        "POST /v2/rooms/two/close?device=bot-1 HTTP/1.1".to_string(),
        "POST /v2/rooms/three/close?device=bot-1 HTTP/1.1".to_string(),
    ]);
    let _ = std::fs::remove_dir_all(&dir);
}

/// #372 P4: a worker `tool` frame runs through `run_loop` → `Steward::execute`
/// and the `tool-result` reaches the worker (recorded to a file). Without a
/// steward (legacy single-room session) the answer is `steward_only`.
#[test]
fn run_loop_executes_tool_calls_through_the_steward() {
    const TOOL_WORKER: &str = r#"
import json, os, sys
out = sys.argv[1]
for line in sys.stdin:
    cmd = json.loads(line)
    if cmd["type"] == "turn":
        name, room = cmd["prompt"].split(" ")
        args = {} if name == "room_status" else {"room": room}
        print(json.dumps({"type": "tool", "turn_id": cmd["turn_id"], "tool_id": "n1", "name": name, "arguments": args}), flush=True)
    elif cmd["type"] == "tool-result":
        with open(out + ".tmp", "w") as f:
            json.dump(cmd, f)
        os.replace(out + ".tmp", out)
        print(json.dumps({"type": "result", "turn_id": cmd["turn_id"], "status": "complete", "session_id": "s", "text": "done"}), flush=True)
"#;
    let dir = temp_dir("p4-tool");
    let identity = dir.join("identity.json");
    write_identity(&identity, "bot-1", &Device::new("bot-1").unwrap_or_else(|_| panic!("device new"))).expect("identity");
    let steward = Steward { device: "bot-1".into(), rooms_dir: dir.clone(), identity_file: identity, multi_agent: false };
    let (base, _server) = canned_relay(Vec::new());
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let spawn = |record: &Path| {
        let argv = vec!["python3".into(), "-c".into(), TOOL_WORKER.into(), record.to_string_lossy().into_owned()];
        Responder::spawn(responder::Config::new(responder::Transport::Argv(argv), "owner".into()), None).unwrap_or_else(|e| panic!("spawn: {e}"))
    };
    let read_record = |record: &Path| -> serde_json::Value {
        let deadline = Instant::now() + Duration::from_secs(10);
        while !record.exists() && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(20));
        }
        serde_json::from_slice(&std::fs::read(record).expect("worker recorded the tool-result")).expect("record json")
    };

    // Steward present: the owner's turn asks room_create p4 → executed.
    let record = dir.join("tool-result-1.json");
    let mut agent = Some(spawn(&record));
    agent.as_mut().unwrap().offer(Inbound { room: "agent".into(), seq: 1, sender_device: "owner-pc".into(), text: "room_create p4".into(), peer_depth: 0, via_moderator: false, attachment: None }).expect("offer");
    let mut rooms = Vec::new();
    // The loop ends on the deadline — or earlier, once it polls the new room
    // against the canned relay (which answers nothing); either way the tool
    // ran in the round before.
    run_loop(&ctx, &mut rooms, &mut agent, Some(Instant::now() + Duration::from_millis(1500)), Some(&steward)).expect_err("the loop ends with an error");
    let frame = read_record(&record);
    assert_eq!((frame["type"].as_str(), frame["tool_id"].as_str(), frame["turn_id"].as_str(), frame["ok"].as_bool()), (Some("tool-result"), Some("n1"), Some("t-1"), Some(true)));
    assert_eq!((frame["result"]["op"].as_str(), frame["result"]["room"].as_str(), frame["result"]["mode"].as_str(), frame["result"]["ok"].as_bool()), (Some("create"), Some("p4"), Some("silent"), Some(true)));
    assert!(rooms.iter().any(|r| r.room == "p4" && r.joined && r.mode == Mode::Silent), "the room exists in the loop's state");
    assert!(dir.join("p4.state").exists() && std::fs::read_to_string(dir.join("p4.mode")).expect("mode").trim() == "silent");
    drop(agent);

    // No steward (legacy session): refused on the port, nothing executed.
    let record = dir.join("tool-result-2.json");
    let mut agent = Some(spawn(&record));
    agent.as_mut().unwrap().offer(Inbound { room: "agent".into(), seq: 2, sender_device: "owner-pc".into(), text: "room_create p5".into(), peer_depth: 0, via_moderator: false, attachment: None }).expect("offer");
    let mut rooms = Vec::new();
    let err = run_loop(&ctx, &mut rooms, &mut agent, Some(Instant::now() + Duration::from_millis(1500)), None).expect_err("deadline ends the loop");
    assert!(err.to_string().contains("deadline"), "{err}");
    let frame = read_record(&record);
    assert_eq!((frame["ok"].as_bool(), frame["error"].as_str(), frame["turn_id"].as_str()), (Some(false), Some("steward_only"), Some("t-2")));
    assert!(rooms.is_empty() && !dir.join("p5.state").exists());
    drop(agent);
    let _ = std::fs::remove_dir_all(&dir);
}

/// The file queue: `request` writes `cmd/<id>.json`, `serve_one` answers in
/// `out/<id>.json` and removes the request; a malformed request is answered
/// with `bad_command`; a missing queue fails fast.
#[test]
fn command_queue_round_trips_and_rejects_garbage() {
    let dir = temp_dir("queue");
    let identity = dir.join("identity.json");
    write_identity(&identity, "bot-1", &Device::new("bot-1").unwrap_or_else(|_| panic!("device new"))).expect("identity");
    let steward = Steward { device: "bot-1".into(), rooms_dir: dir.clone(), identity_file: identity, multi_agent: false };
    let (base, _server) = canned_relay(Vec::new());
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let mut rooms = Vec::new();

    std::fs::write(dir.join("cmd").join("0-garbage.json"), b"{not json").expect("write");
    steward.serve_one(&ctx, &mut rooms).expect("serve garbage");
    let answered: serde_json::Value = serde_json::from_slice(&std::fs::read(dir.join("out").join("0-garbage.json")).expect("out")).expect("json");
    assert_eq!(answered["ok"], false);
    assert_eq!(answered["error"], "bad_command");
    assert!(!dir.join("cmd").join("0-garbage.json").exists());
    std::fs::remove_file(dir.join("out").join("0-garbage.json")).expect("consume the garbage outcome");

    let requester = {
        let dir = dir.clone();
        std::thread::spawn(move || request(&dir, &Command { op: "status".into(), room: "family".into(), arg: String::new() }, Duration::from_secs(5)))
    };
    let deadline = Instant::now() + Duration::from_secs(5);
    while Instant::now() < deadline && !requester.is_finished() {
        steward.serve_one(&ctx, &mut rooms).expect("serve");
        std::thread::sleep(Duration::from_millis(20));
    }
    let outcome = requester.join().expect("thread").expect("status outcome");
    assert_eq!(outcome["ok"], true);
    assert_eq!(outcome["rooms"].as_array().expect("rooms").len(), 0);
    assert!(std::fs::read_dir(dir.join("out")).expect("out dir").next().is_none(), "the requester removes its outcome");
    assert!(request(&dir.join("nope"), &Command { op: "status".into(), room: "family".into(), arg: String::new() }, Duration::from_millis(10)).is_err());
    let _ = std::fs::remove_dir_all(&dir);
}

fn room_in(room: &str, mode: Mode) -> RoomState {
    let mut state = joined_room(room, 1);
    state.mode = mode;
    state
}

/// #423 routing table: single-room wire = the one agent room whatever the
/// item says; room frames = the turn's own agent room, a notice also to
/// an `alert` room, nothing to a silent room or an unknown one.
#[test]
fn target_room_routes_by_the_items_room() {
    let mut rooms = vec![room_in("soonwook", Mode::Agent), room_in("fleet", Mode::Alert), room_in("family", Mode::Silent), room_in("dungae", Mode::Agent)];
    let reply = Outbound::Reply { seq: 1, text: "x".into() };
    let notice = |room: &str| Outbound::Notice { room: room.into(), text: "n".into(), depth: 1, id: None };
    let pick = |rooms: &mut Vec<RoomState>, multi: bool, room: &str, item: &Outbound| target_room(rooms, multi, room, item).map(|r| r.room.clone());
    // Off: always the first agent room (the caller drops a notice for another room).
    assert_eq!(pick(&mut rooms, false, "dungae", &reply).as_deref(), Some("soonwook"));
    assert_eq!(pick(&mut rooms, false, "fleet", &notice("fleet")).as_deref(), Some("soonwook"));
    // On.
    assert_eq!(pick(&mut rooms, true, "dungae", &reply).as_deref(), Some("dungae"));
    assert_eq!(pick(&mut rooms, true, "", &reply).as_deref(), Some("soonwook"), "pre-#423 inbox / WorkerGone");
    assert_eq!(pick(&mut rooms, true, "fleet", &reply), None, "turn items never go to the alert room");
    assert_eq!(pick(&mut rooms, true, "fleet", &notice("fleet")).as_deref(), Some("fleet"));
    assert_eq!(pick(&mut rooms, true, "family", &notice("family")), None, "silent room stays silent");
    assert_eq!(pick(&mut rooms, true, "family", &reply), None, "switched to silent mid-turn = unsaid");
    assert_eq!(pick(&mut rooms, true, "nowhere", &notice("nowhere")), None);
    // ccc-node#2590: a status notice goes to its own agent room only — never the alert room.
    let status = |room: &str| Outbound::StatusNotice { room: room.into(), text: "⏳".into() };
    assert_eq!(pick(&mut rooms, true, "dungae", &status("dungae")).as_deref(), Some("dungae"));
    assert_eq!(pick(&mut rooms, true, "fleet", &status("fleet")), None, "no wait line in the alert room");
    assert_eq!(pick(&mut rooms, true, "family", &status("family")), None);
    // #1171: a feed room takes notices only.
    rooms.push(room_in("news", Mode::Feed));
    assert_eq!(pick(&mut rooms, true, "news", &notice("news")).as_deref(), Some("news"));
    assert_eq!(pick(&mut rooms, true, "news", &reply), None);
    assert_eq!(pick(&mut rooms, true, "news", &status("news")), None);
}

/// #1171: a feed post starts with its own first line (so `## …` is a
/// heading), the alert room keeps its header, and neither lets a worker
/// write another node's header.
#[test]
fn notice_text_heads_alerts_only() {
    let text = |mode, t: &str| notice_text(mode, "soonwook", 1, t.to_string());
    assert_eq!(text(Mode::Feed, "## News 12/22\n\n1. a"), "## News 12/22\n\n1. a");
    assert_eq!(text(Mode::Feed, "[alert:dungae] ## News"), "## News");
    assert_eq!(text(Mode::Feed, "[alerts] today"), "[alerts] today");
    assert_eq!(text(Mode::Alert, "disk 91%"), "[alert:soonwook] disk 91%");
    assert_eq!(text(Mode::Alert, "[alert:dungae] spoof"), "[alert:soonwook] spoof");
    assert_eq!(text(Mode::Agent, "[alert:dungae] quoted"), "[alert:dungae] quoted");
}

/// #783: a dead worker ends the session even on an alert-only bot (the
/// Termux `hande-insta-bot`: one `alert` room, no agent room). Routed
/// through `target_room`, it was dropped as `no_agent_room` and the bot
/// kept a dead responder instead of exiting for its supervisor.
#[test]
fn worker_gone_ends_the_session_without_an_agent_room() {
    let gone = Outbound::WorkerGone { reason: "worker stdout closed".into() };
    let mut alert_only = vec![room_in("insta-news", Mode::Alert)];
    for multi in [false, true] {
        assert!(target_room(&mut alert_only, multi, "", &gone).is_none(), "the old path: no_agent_room");
        let event = worker_gone_event(&mut alert_only, multi, "", &gone).expect("a dead worker always ends the session");
        assert_eq!(event["event"], "agent_worker_gone");
        assert_eq!(event["room"], serde_json::Value::Null);
        assert_eq!(event["reason"], "worker stdout closed");
    }
    // With an agent room the event still names it, as before.
    let mut mixed = vec![room_in("fleet", Mode::Alert), room_in("soonwook", Mode::Agent)];
    assert_eq!(worker_gone_event(&mut mixed, true, "", &gone).unwrap()["room"], "soonwook");
    // Every other item is routed as before, never session-ending.
    let notice = Outbound::Notice { room: "insta-news".into(), text: "n".into(), depth: 1, id: None };
    let reply = Outbound::Reply { seq: 1, text: "x".into() };
    assert!(worker_gone_event(&mut alert_only, true, "insta-news", &notice).is_none());
    assert!(worker_gone_event(&mut mixed, true, "soonwook", &reply).is_none());
}

fn archive_for_test(tag: &str) -> (crate::archive::Archive, PathBuf, PathBuf) {
    let dir = temp_dir(tag);
    let secret = dir.join("owner.secret");
    let recipient = dir.join("archive.recipient");
    std::fs::write(&recipient, crate::archive::keygen_to(&secret).expect("keygen") + "\n").expect("recipient");
    let root = dir.join("archive");
    std::fs::create_dir(&root).expect("archive dir");
    (crate::archive::Archive::open(&root, &recipient).expect("archive"), root, secret)
}

/// The bot founds the group; the owner's device joins on the Welcome
/// (`invite_with_commit` = `u32 LE commit_len ‖ commit ‖ welcome`).
fn group_with_owner(room: &str) -> (RoomState, Device) {
    let mut state = joined_room(room, 0);
    state.device.create().expect("group");
    let mut peer = Device::new("owner-pc").expect("peer");
    let framed = state.device.invite_with_commit(&peer.key_package().expect("key package")).expect("invite");
    let commit_len = u32::from_le_bytes(framed[..4].try_into().expect("length")) as usize;
    state.device.merge_pending().expect("merged on its echo");
    peer.join(&framed[4 + commit_len..]).expect("peer joins");
    state.epoch = 1;
    (state, peer)
}

fn application_page(events: &[(i64, &str, &[u8])]) -> String {
    let events: Vec<serde_json::Value> = events.iter().map(|(seq, client_id, bytes)| serde_json::json!({
        "seq": seq, "device": "owner-pc", "client_id": client_id, "kind": "application", "epoch": 1,
        "bytes": crate::b64::encode(bytes), "sha256": "", "created_at": 1_797_398_458,
    })).collect();
    serde_json::json!({ "epoch": 1, "revision": 1, "events": events, "first_seq": 1 }).to_string()
}

#[test]
fn archive_mode_parses_and_names() {
    assert_eq!(Mode::parse("archive\n"), Some(Mode::Archive));
    assert_eq!(Mode::Archive.name(), "archive");
}

/// #1094 end to end through `poll_room`: a real peer's messages are
/// decrypted and sealed to the owner's key before `poll_room` returns (so
/// before `run_rounds` flushes and acks) — an echo-form client id (another
/// bot's answer) included — and nothing is posted back.
#[test]
fn archive_room_keeps_every_message_and_answers_nothing() {
    let (archive, root, secret) = archive_for_test("archive-room");
    let (mut state, mut peer) = group_with_owner("family");
    state.mode = Mode::Archive;
    let first = encrypt_frame(&mut peer, "family", "owner-pc", "저녁 7시에 봐요".as_bytes()).expect("encrypt");
    let second = encrypt_frame(&mut peer, "family", "owner-pc", b"an agent's answer").expect("encrypt");
    let (base, server) = canned_relay(vec![application_page(&[(1, "owner-pc-a1", &first), (2, "owner-pc-echo-1", &second)])]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: Some(&archive) };
    poll_room(&ctx, &mut state, &mut None).unwrap_or_else(|e| panic!("archive poll: {e}"));
    assert_eq!(state.cursor, 2);
    let seen = server.join().expect("relay");
    assert_eq!(seen.len(), 1, "{seen:?}");
    assert!(seen[0].starts_with("GET /v2/rooms/family/events"), "nothing posted: {seen:?}");
    let opened = crate::archive::open_files(&secret, &[root.join("chat/family/2026-12-16.jsonl")]).expect("open");
    let text = |seq: i64| serde_json::from_str::<serde_json::Value>(&opened.records[&("family".to_string(), seq)]).expect("record")["text"].clone();
    assert_eq!(text(1), "저녁 7시에 봐요");
    assert_eq!(text(2), "an agent's answer");
}

/// An archive room with no archive configured must not let the cursor move:
/// the error is neither transient nor an auth wait, so `run_rounds` ends
/// the session with the room unflushed.
#[test]
fn archive_room_without_an_archive_fails_closed() {
    let (mut state, mut peer) = group_with_owner("family");
    state.mode = Mode::Archive;
    let ct = encrypt_frame(&mut peer, "family", "owner-pc", b"kept or nothing").expect("encrypt");
    let (base, server) = canned_relay(vec![application_page(&[(1, "owner-pc-a1", &ct)])]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let err = poll_room(&ctx, &mut state, &mut None).expect_err("no archive, no ack");
    assert!(!room::is_transient(&err), "{err}");
    assert!(!matches!(err, BotError::Api { status: 401, .. } | BotError::Status { status: 401 } | BotError::AccessUnavailable(_)), "{err}");
    assert_eq!(state.acked, 0);
    server.join().expect("relay");
}

/// A blob the relay no longer has (404) is kept as `missing`; any other
/// fetch failure — a 5xx, a 401 mid-rotation — fails the message fatally,
/// never as the 401 the round loop would wait out and flush past.
#[test]
fn archive_blob_fetch_keeps_a_gone_blob_and_fails_on_anything_else() {
    let (archive, root, secret) = archive_for_test("archive-blob");
    let sealed = native_mls_host::file_v2::seal(b"\x89PNG\r\n\x1a\n body", "image/png", None).expect("seal");
    let (base, server) = canned_relay_with_status(vec![
        (404, r#"{"error":"no_such_blob"}"#.into()),
        (503, r#"{"error":"unavailable"}"#.into()),
        (401, r#"{"error":"unauthorized"}"#.into()),
    ]);
    let client = Client::with_access(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: Some(&archive) };
    let mut state = room_in("family", Mode::Archive);
    let row = |seq: i64| StoredRow { seq, device: "owner-pc".into(), client_id: native_mls_host::file_v2::new_client_id(), kind: "application".into(),
        epoch: 2, bytes: Vec::new(), sha256: String::new(), created_at: 1_797_398_458 };
    echo(&ctx, &mut state, &row(5), b"owner-pc", &sealed.descriptor, &mut None).expect("a gone blob is kept as missing");
    for seq in [6, 7] {
        let err = echo(&ctx, &mut state, &row(seq), b"owner-pc", &sealed.descriptor, &mut None).expect_err("fatal");
        assert!(matches!(err, BotError::Detail(_)), "{err}");
    }
    let seen = server.join().expect("relay");
    assert!(seen.iter().all(|l| l.starts_with("GET /v2/rooms/family/blobs/")), "{seen:?}");
    let opened = crate::archive::open_files(&secret, &[root.join("chat/family/2026-12-16.jsonl")]).expect("open");
    assert_eq!(opened.records.len(), 1);
    let record: serde_json::Value = serde_json::from_str(&opened.records[&("family".to_string(), 5)]).expect("record");
    assert_eq!(record["file"]["status"], "missing");
}

/// The steward refuses `archive` rooms without an archive, and accepts the
/// mode once one is configured.
#[test]
fn steward_archive_mode_needs_an_archive() {
    let dir = temp_dir("steward-archive");
    let identity = dir.join("identity.json");
    write_identity(&identity, "bot-1", &Device::new("bot-1").unwrap_or_else(|_| panic!("device new"))).expect("identity");
    let client = Client::with_access("http://127.0.0.1:9", api::Access::None);
    let steward = Steward { device: "bot-1".into(), rooms_dir: dir.clone(), identity_file: identity, multi_agent: false };
    let mut rooms = Vec::new();
    let cmd = |op: &str, arg: &str| Command { op: op.into(), room: "family".into(), arg: arg.into() };
    let bare = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    assert!(steward.execute(&bare, &mut rooms, &cmd("create", "archive")).is_err());
    steward.execute(&bare, &mut rooms, &cmd("create", "")).expect("silent create");
    assert!(steward.execute(&bare, &mut rooms, &cmd("mode", "archive")).is_err());
    let (archive, _, _) = archive_for_test("steward-archive-keys");
    let kept = Ctx { client: &client, own: "bot-1", typing: None, archive: Some(&archive) };
    steward.execute(&kept, &mut rooms, &cmd("mode", "archive")).expect("mode archive");
    assert_eq!(rooms[0].mode, Mode::Archive);
    assert_eq!(std::fs::read_to_string(dir.join("family.mode")).expect("mode file"), "archive");
    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn alert_mode_parses_and_names() {
    assert_eq!(Mode::parse("alert"), Some(Mode::Alert));
    assert_eq!(Mode::Alert.name(), "alert");
    assert_eq!(Mode::parse("feed\n"), Some(Mode::Feed));
    assert_eq!(Mode::Feed.name(), "feed");
    assert_eq!(Mode::parse(" agent\n"), Some(Mode::Agent));
    assert_eq!(Mode::parse("loud"), None);
}

/// A turn leaves the process only after the cursor covering its message is
/// on disk (agent room and alert-room peer turn alike). Before, the cursor
/// waited for the round-end flush: a SIGKILL in between restarted from the
/// older cursor, the inbox retired the turn as "not confirmed", and the
/// re-read message ran as a turn a second time (seen on a real relay by
/// `native_mls_bot_rooms_smoke.py` step h).
#[test]
fn turn_cursor_is_durable_before_the_worker_sees_it() {
    // A worker that never answers: the turn stays in flight, like a crash.
    let mut config = responder::Config::new(
        responder::Transport::Argv(vec!["python3".into(), "-c".into(), "import sys\nfor _ in sys.stdin: pass\n".into()]),
        "owner".into(),
    );
    config.room_frames = true;
    let client = Client::with_access("http://127.0.0.1:9", api::Access::None); // never called
    let ctx = Ctx { client: &client, own: "bot-1", typing: None, archive: None };
    let dir = temp_dir("turn-durable");
    for (room, mode, device, client_id, text) in [
        ("family", Mode::Agent, "owner-iphone-1", "owner-iphone-1-7", "run the report"),
        ("fleet", Mode::Alert, "peer-bot", "peer-bot-echo-3", "[alert:peer] disk 91%"),
    ] {
        std::fs::write(dir.join(format!("{room}.peers")), "peer\n").expect("peers file");
        let mut agent = Some(Responder::spawn(config.clone(), None).unwrap_or_else(|e| panic!("spawn: {e}")));
        let path = dir.join(format!("{room}.state"));
        let mut state = joined_room_at(room, 4, Some(path.clone()));
        state.device.create().expect("a group to persist");
        state.mode = mode;
        // What room::poll did before calling the host: cursor = seq, and the
        // decrypt dirtied the state.
        state.sync.cursor = 5;
        state.sync.dirty = true;
        let row = StoredRow {
            seq: 5, device: device.into(), client_id: client_id.into(), kind: "application".into(), epoch: 2,
            bytes: Vec::new(), sha256: String::new(), created_at: 0,
        };
        echo(&ctx, &mut state, &row, device.as_bytes(), text.as_bytes(), &mut agent).unwrap_or_else(|e| panic!("{room}: {e}"));
        let (_, cursor, ..) = load_state(Some(&path), room, "bot-1")
            .unwrap_or_else(|e| panic!("{room}: load {e}"))
            .unwrap_or_else(|| panic!("{room}: no state on disk when the turn left"));
        assert_eq!(cursor, 5, "{room}: the offered message's seq is durable");
        assert!(!state.dirty, "{room}: flushed");
    }
}

/// #425 intake rules in the alert room: only a listed peer, only with its
/// own header, only below the depth cap, only under the rate cap; the
/// turn is read-only. Outside the alert room bot output stays unread.
#[test]
fn route_peer_admits_only_listed_original_alerts() {
    const PEER_WORKER: &str = r#"
import json, sys
for line in sys.stdin:
    cmd = json.loads(line)
    if cmd["type"] == "turn":
        print(json.dumps({"type": "result", "turn_id": cmd["turn_id"], "status": "complete", "session_id": "s", "text": "seen:" + cmd["prompt"] + "|" + str(cmd.get("peer"))}), flush=True)
"#;
    let mut config = responder::Config::new(responder::Transport::Argv(vec!["python3".into(), "-c".into(), PEER_WORKER.into()]), "owner".into());
    config.room_frames = true;
    config.peer_per_min = 2;
    let mut agent = Responder::spawn(config, None).unwrap_or_else(|e| panic!("spawn: {e}"));
    let dir = temp_dir("peers");
    let mut state = joined_room_at("fleet", 4, Some(dir.join("fleet.state")));
    state.mode = Mode::Alert;
    let row = |seq: i64, device: &str| StoredRow {
        seq, device: device.into(), client_id: format!("{device}-echo-{seq}"), kind: "application".into(), epoch: 2,
        bytes: Vec::new(), sha256: String::new(), created_at: 0,
    };
    let mut offered = Vec::new();
    let mut peer = |state: &mut RoomState, seq: i64, device: &str, text: &str, agent: &mut Responder| {
        route_peer(state, &row(seq, device), device.as_bytes(), text.as_bytes(), agent).unwrap();
        offered.push(seq);
    };
    // No peers file yet: nobody is a peer.
    peer(&mut state, 5, "dungae-bot", "[alert:dungae] CI red", &mut agent);
    std::fs::write(dir.join("fleet.peers"), "# fleet agents\ndungae\n\nnosuk\nbad actor\n").unwrap();
    peer(&mut state, 6, "gwakga-bot", "[alert:gwakga] not listed", &mut agent);
    peer(&mut state, 7, "dungae-bot", "[alert:nosuk] spoofed header", &mut agent);
    peer(&mut state, 8, "dungae-bot", "no header", &mut agent);
    peer(&mut state, 9, "dungae-bot", "[alert:dungae:2] a reaction to a reaction", &mut agent);
    peer(&mut state, 10, "dungae-bot", "[alert:dungae] CI red", &mut agent);     // admitted
    peer(&mut state, 11, "nosuk-bot", "[alert:nosuk] disk 91%", &mut agent);     // admitted
    peer(&mut state, 12, "nosuk-bot", "[alert:nosuk] disk 92%", &mut agent);     // over 2/min
    assert_eq!(offered.len(), 8);
    let deadline = Instant::now() + Duration::from_secs(10);
    let mut got = Vec::new();
    while got.len() < 2 && Instant::now() < deadline {
        got.extend(agent.pump_routed().unwrap_or_else(|e| panic!("pump: {e}")));
        std::thread::sleep(Duration::from_millis(20));
    }
    assert_eq!(got, vec![
        ("fleet".to_string(), Outbound::Suppressed { seq: 10, kind: "reply" }),
        ("fleet".to_string(), Outbound::Suppressed { seq: 11, kind: "reply" }),
    ], "exactly the two admitted alerts became turns, and neither is answered");
    assert_eq!(room_peers(&state), vec!["dungae".to_string(), "nosuk".to_string()]);
    let _ = std::fs::remove_dir_all(&dir);
}

/// Typing keepalive scheduler (#562 bot side): set at once when a turn
/// starts producing, refresh every TYPING_REFRESH (< the relay's 6 s TTL,
/// >= its 1 s floor), re-arm at once after a post of ours dropped the
/// signal, stop with the reason, clear only when the relay may still hold it.
#[test]
fn typing_keepalive_cadence_and_stop_reasons() {
    assert!(TYPING_REFRESH < Duration::from_secs(6) && TYPING_REFRESH >= Duration::from_secs(1));
    let t0 = Instant::now();
    let at = |ms: u64| t0 + Duration::from_millis(ms);
    let fam = || "family".to_string();
    let posted_family = vec![fam()];
    let mut k = TypingKeepalive::default();
    assert_eq!(k.tick(None, "turn_end", &[], at(0)), vec![], "idle: nothing");

    // Start → immediate set; nothing until the refresh is due.
    assert_eq!(k.tick(Some(("family", 5)), "turn_end", &[], at(0)), vec![
        TypingStep::Start { room: fam(), seq: 5 }, TypingStep::Set { room: fam() },
    ]);
    assert!(!k.record(Ok(())));
    assert_eq!(k.tick(Some(("family", 5)), "turn_end", &[], at(200)), vec![]);
    assert_eq!(k.tick(Some(("family", 5)), "turn_end", &[], at(3_999)), vec![]);
    assert_eq!(k.tick(Some(("family", 5)), "turn_end", &[], at(4_000)), vec![TypingStep::Set { room: fam() }]);
    k.record(Ok(()));
    // A status line / interim of ours dropped the signal: re-armed this round.
    assert_eq!(k.tick(Some(("family", 5)), "turn_end", &posted_family, at(4_200)), vec![TypingStep::Set { room: fam() }]);
    k.record(Ok(()));
    // A post in another room changes nothing here.
    assert_eq!(k.tick(Some(("family", 5)), "turn_end", &["work".to_string()], at(4_400)), vec![]);

    // Waiting on the owner's approval: stop, and clear (no post dropped it).
    assert_eq!(k.tick(None, "approval", &[], at(5_000)), vec![
        TypingStep::Stop { room: fam(), seq: 5, reason: "approval", clear: true, sent: 3, failed: 0 },
    ]);
    assert_eq!(k.room(), None);
    // Approved, the worker goes on: typing resumes for the same turn.
    assert_eq!(k.tick(Some(("family", 5)), "turn_end", &[], at(9_000)), vec![
        TypingStep::Start { room: fam(), seq: 5 }, TypingStep::Set { room: fam() },
    ]);
    k.record(Ok(()));
    // The reply was posted (the relay cleared the signal itself): no clear.
    assert_eq!(k.tick(None, "reply", &posted_family, at(9_200)), vec![
        TypingStep::Stop { room: fam(), seq: 5, reason: "reply", clear: false, sent: 1, failed: 0 },
    ]);

    // One turn ends and the next (another room) starts in the same round.
    k.tick(Some(("family", 6)), "turn_end", &[], at(10_000));
    k.record(Ok(()));
    assert_eq!(k.tick(Some(("work", 7)), "turn_end", &[], at(10_200)), vec![
        TypingStep::Stop { room: fam(), seq: 6, reason: "turn_end", clear: true, sent: 1, failed: 0 },
        TypingStep::Start { room: "work".into(), seq: 7 },
        TypingStep::Set { room: "work".into() },
    ]);

    // A refusal (403 not_a_member, or an old relay's bare 404) mutes the
    // turn at once and is reported once; nothing to clear at the end.
    assert!(k.record(Err(&BotError::Api { status: 403, code: "not_a_member".into() })), "first failure is the one logged");
    assert_eq!(k.tick(Some(("work", 7)), "turn_end", &[], at(20_000)), vec![], "muted: no retry storm");
    assert_eq!(k.tick(None, "stop", &[], at(20_200)), vec![
        TypingStep::Stop { room: "work".into(), seq: 7, reason: "stop", clear: false, sent: 0, failed: 1 },
    ]);

    // Transient failures keep the cadence, TYPING_MAX_FAILURES in a row mute.
    k.tick(Some(("family", 8)), "turn_end", &[], at(30_000));
    assert!(k.record(Err(&BotError::Status { status: 503 })));
    for n in 1..TYPING_MAX_FAILURES {
        let steps = k.tick(Some(("family", 8)), "turn_end", &[], at(30_000 + 4_000 * u64::from(n)));
        assert_eq!(steps, vec![TypingStep::Set { room: fam() }], "transient #{n}: retried on the cadence only");
        assert!(!k.record(Err(&BotError::Status { status: 503 })), "logged once per turn");
    }
    assert_eq!(k.tick(Some(("family", 8)), "turn_end", &[], at(60_000)), vec![], "muted after {TYPING_MAX_FAILURES}");
}

/// The wire: `POST /v2/rooms/<room>/typing {"device","clear"}` with the CF
/// Access assertion; `typing_round` sets, refreshes, clears on a stop that
/// no post covered, and stays quiet once the relay refuses.
#[test]
fn typing_round_speaks_the_relay_route() {
    let empty = || (204u16, String::new());
    let (base, server) = canned_relay_raw(vec![
        empty(), empty(), empty(),
        (403, r#"{"error":"not_a_member"}"#.to_string()),
    ]);
    let client = Client::with_access(&base, api::Access::None);
    let route = TypingRoute::new(&base, api::Access::Static("jwt-abc".into()));
    let ctx = Ctx { client: &client, own: "bot-1", typing: Some(&route), archive: None };
    let t0 = Instant::now();
    let at = |ms: u64| t0 + Duration::from_millis(ms);
    let mut k = TypingKeepalive::default();
    typing_round(&ctx, &mut k, Ok(("family", 5)), None, at(0));        // set
    typing_round(&ctx, &mut k, Ok(("family", 5)), None, at(1_000));    // —
    typing_round(&ctx, &mut k, Ok(("family", 5)), None, at(4_000));    // refresh
    typing_round(&ctx, &mut k, Err("stop"), None, at(4_500));          // clear
    typing_round(&ctx, &mut k, Ok(("family", 6)), None, at(5_000));    // set → 403, muted
    assert!(k.turn.as_ref().is_some_and(|t| t.muted), "the relay's refusal mutes the turn");
    typing_round(&ctx, &mut k, Ok(("family", 6)), None, at(9_000));    // —
    route.note_post("family");
    typing_round(&ctx, &mut k, Err("idle"), Some("reply"), at(9_200)); // nothing to clear
    assert_eq!(k.room(), None);
    let seen = server.join().expect("relay");
    assert_eq!(seen.len(), 4, "{seen:?}");
    let body = |req: &str| req.split("\r\n\r\n").nth(1).unwrap_or_default().to_string();
    for (req, clear) in seen.iter().zip([false, false, true, false]) {
        assert!(req.starts_with("POST /v2/rooms/family/typing HTTP/1.1\r\n"), "{req}");
        assert!(req.contains("Cf-Access-Jwt-Assertion: jwt-abc\r\n"), "{req}");
        assert_eq!(body(req), format!(r#"{{"device":"bot-1","clear":{clear}}}"#));
    }
}

/// A relay that accepts and then says nothing costs the poll loop the
/// typing read timeout, never host-core's 120 s default (#1047 B-4).
#[test]
fn typing_round_gives_up_on_a_silent_relay() {
    let silent = std::net::TcpListener::bind(("127.0.0.1", 0)).expect("bind");
    let base = format!("http://127.0.0.1:{}", silent.local_addr().expect("addr").port());
    let client = Client::with_access(&base, api::Access::None);
    let route = TypingRoute::new(&base, api::Access::None);
    let ctx = Ctx { client: &client, own: "bot-1", typing: Some(&route), archive: None };
    let mut k = TypingKeepalive::default();
    let started = Instant::now();
    typing_round(&ctx, &mut k, Ok(("family", 5)), None, started);
    let took = started.elapsed();
    assert!(took >= TYPING_READ_TIMEOUT && took < Duration::from_secs(10), "{took:?}");
    assert_eq!(k.turn.map(|t| (t.sent, t.failed, t.muted)), Some((0, 1, false)), "transient: the cadence goes on");
}

/// The typing room is the turn's agent room, only while it is joined, open
/// and still in agent mode; the responder's own reasons pass through.
#[test]
fn typing_want_follows_the_agent_room() {
    let mut config = responder::Config::new(responder::Transport::Argv(vec!["python3".into(), "-c".into(), "import sys\nfor _ in sys.stdin: pass\n".into()]), "owner".into());
    config.room_frames = true;
    let mut agent = Responder::spawn(config, None).unwrap_or_else(|e| panic!("spawn: {e}"));
    let mut rooms = vec![room_in("fleet", Mode::Alert), room_in("family", Mode::Agent)];
    for r in rooms.iter_mut() { r.sync.joined = true; }
    assert_eq!(typing_want(&rooms, &agent), Err("idle"));
    agent.offer(Inbound { room: "family".into(), seq: 5, sender_device: "owner-pc".into(), text: "work".into(), peer_depth: 0, via_moderator: false, attachment: None }).expect("offer");
    assert_eq!(typing_want(&rooms, &agent), Ok(("family", 5)));
    rooms[1].sync.halted = true;
    assert_eq!(typing_want(&rooms, &agent), Err("room_unavailable"));
    rooms[1].sync.halted = false;
    rooms[1].mode = Mode::Silent;
    assert_eq!(typing_want(&rooms, &agent), Err("room_unavailable"), "switched to silent mid-turn: its reply stays unsaid");
    assert_eq!(typing_end_kind(&Outbound::Reply { seq: 5, text: String::new() }), Some("reply"));
    assert_eq!(typing_end_kind(&Outbound::Status { seq: 5, text: String::new() }), None, "a status line does not end the turn");
}
