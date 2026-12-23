//! Steward (#372 P2): one identity, several rooms, and the operator command queue.
//!
//! `run_steward` loads the identity file and every room under `rooms_dir`, then
//! runs the session loop of `session.rs`; the loop hands queued commands to
//! [`Steward`]. [`request`] is the CLI side of that queue.

use super::typing::TypingRoute;
use super::{
    blob_fetcher, blob_uploader, flush, guarded, hex, load_state, load_state_pending, persist_state, refused_marker_path,
    relay_watch, run_loop_watching, write_state_file, Ctx, Mode, PendingCommit, RoomState, DEFAULT_MAX_SECS, POLL,
};
use crate::api::{self, BotError, Client, EventPost};
use crate::debate;
use crate::events::emit;
use crate::health;
use crate::policy;
use crate::reply_quote::Recent;
use crate::responder::{self, Responder};
use family_mls_browser_experiment::Device;
use native_mls_host::room::RoomSync;
use std::collections::VecDeque;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};
use zeroize::Zeroize;

/// On-disk envelope around `Device::export_identity` (signer only, no group).
#[derive(serde::Serialize, serde::Deserialize)]
struct IdentityEnvelope {
    version: u32,
    device: String,
    identity: serde_json::Value,
}
const IDENTITY_VERSION: u32 = 1;

pub(super) fn write_identity(path: &Path, device: &str, dev: &Device) -> Result<(), BotError> {
    let mut bytes = dev.export_identity(device).map_err(|_| BotError::Local("identity export rejected"))?;
    let env = IdentityEnvelope {
        version: IDENTITY_VERSION, device: device.to_string(),
        identity: serde_json::from_slice(&bytes).map_err(|_| BotError::Local("identity export json"))?,
    };
    let mut raw = serde_json::to_vec(&env).map_err(|_| BotError::Local("identity envelope json"))?;
    bytes.zeroize();
    let written = write_state_file(path, &raw);
    raw.zeroize();
    written
}

/// A fresh, group-less device from the identity file (fail-closed like `load_state`).
pub(super) fn load_identity(path: &Path, device: &str) -> Result<Device, BotError> {
    let mut raw = std::fs::read(path).map_err(|_| BotError::Local("identity file unreadable"))?;
    let env: IdentityEnvelope = serde_json::from_slice(&raw).map_err(|_| BotError::Local("identity file corrupt"))?;
    if env.version != IDENTITY_VERSION || env.device != device {
        return Err(BotError::Local("identity file is for another version/device"));
    }
    let mut bytes = serde_json::to_vec(&env.identity).map_err(|_| BotError::Local("identity file corrupt"))?;
    let dev = Device::new_with_identity(device, &bytes);
    raw.zeroize();
    bytes.zeroize();
    dev.map_err(|_| BotError::Local("identity import rejected"))
}

/// #492: the signer's public key (64 hex) from the identity file — the value
/// `steward_ready` reports, computed offline (no relay, no responder). Without
/// `device` the envelope's own device names the identity.
pub fn identity_public_key(path: &Path, device: Option<&str>) -> Result<String, BotError> {
    let device = match device {
        Some(device) => device.to_string(),
        None => {
            let mut raw = std::fs::read(path).map_err(|_| BotError::Local("identity file unreadable"))?;
            let env = serde_json::from_slice::<IdentityEnvelope>(&raw).map_err(|_| BotError::Local("identity file corrupt"));
            raw.zeroize();
            env?.device
        }
    };
    let mut dev = load_identity(path, &device)?;
    let key = dev.public_key().map_err(|_| BotError::Local("public key"))?;
    Ok(hex(&key))
}

/// One-shot migration (#372 P1→P2): split the signer out of an existing
/// single-room `--state-file` into `--identity-file`. The room state file is
/// left untouched (it still resumes that room); the identity file lets the
/// same device found or join further rooms.
pub fn extract_identity(state_file: &Path, room: &str, device: &str, identity_file: &Path) -> Result<(), BotError> {
    let (mut dev, cursor, epoch, joined, _) = load_state(Some(state_file), room, device)?
        .ok_or(BotError::Local("state file not found"))?;
    if identity_file.exists() {
        return Err(BotError::Local("identity file already exists; refusing to overwrite"));
    }
    write_identity(identity_file, device, &dev)?;
    // Prove the split: the identity file yields the same signer, without a group.
    let mut check = load_identity(identity_file, device)?;
    let (a, b) = (dev.public_key().map_err(|_| BotError::Local("public key"))?, check.public_key().map_err(|_| BotError::Local("public key"))?);
    if a != b {
        return Err(BotError::Local("identity file does not reproduce the signer"));
    }
    emit(&serde_json::json!({
        "event": "identity_extracted", "device": device, "room": room, "public_key": hex(&a),
        "identity_file": identity_file.display().to_string(), "cursor": cursor, "epoch": epoch, "joined": joined,
    }));
    Ok(())
}

/// Steward mode (#372 P2): one identity, N rooms under `rooms_dir`
/// (`<room>.state`, optional `<room>.mode`), commands via `cmd/`.
pub struct StewardOptions {
    pub base: String,
    pub device: String,
    pub access: api::Access,
    pub identity_file: PathBuf,
    pub rooms_dir: PathBuf,
    pub responder: Option<responder::Config>,
    /// #755: see [`super::Options::relay_watch`].
    pub relay_watch: bool,
    /// #1094: `--archive-dir` + `--archive-recipient-file`. Set = this steward
    /// joins rooms in `archive` mode; unset = no room may be in that mode.
    pub archive: Option<crate::archive::Archive>,
}

pub struct Steward {
    pub(super) device: String,
    pub(super) rooms_dir: PathBuf,
    pub(super) identity_file: PathBuf,
    /// #423: the responder speaks room frames, so any number of rooms may be
    /// in `agent` mode. Off = at most one (the single-room wire).
    pub(super) multi_agent: bool,
}

fn room_state_path(dir: &Path, room: &str) -> PathBuf { dir.join(format!("{room}.state")) }
fn room_mode_path(dir: &Path, room: &str) -> PathBuf { dir.join(format!("{room}.mode")) }

/// #389 · #1115: forget a room on this bot — the files `room close` removes
/// (state, mode, refusal marker, `.state.tmp`). A file that is already gone is
/// fine; any other removal failure is an error.
fn forget_room_files(dir: &Path, room: &str) -> Result<(), BotError> {
    let state_path = room_state_path(dir, room);
    for path in [refused_marker_path(&state_path), room_mode_path(dir, room),
                 state_path.with_extension("state.tmp"), state_path] {
        match std::fs::remove_file(&path) {
            Ok(()) => {}
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => {}
            Err(_) => return Err(BotError::Local("room file remove")),
        }
    }
    Ok(())
}

/// #1115: drop the rooms another member closed (410 `room_closed`) from this
/// steward: forget their files and take them out of the session, once each.
/// A file that cannot be removed is reported, not fatal — the room still
/// leaves this session, and a restart meets the 410 again and retries.
pub(super) fn forget_closed_rooms(dir: &Path, own: &str, rooms: &mut Vec<RoomState>, closed: &[String]) {
    if closed.is_empty() {
        return;
    }
    for room in closed {
        match forget_room_files(dir, room) {
            Ok(()) => emit(&serde_json::json!({ "event": "room_closed_forgotten", "room": room, "device": own })),
            Err(err) => emit(&serde_json::json!({
                "event": "room_closed_forget_failed", "room": room, "device": own, "error": err.to_string(),
            })),
        }
    }
    rooms.retain(|r| !closed.contains(&r.room));
}

fn read_mode(dir: &Path, room: &str) -> Mode {
    std::fs::read_to_string(room_mode_path(dir, room)).ok().and_then(|s| Mode::parse(&s)).unwrap_or(Mode::Silent)
}

/// Rooms known on disk: every `<room>.state` whose stem is a relay identifier.
pub(super) fn rooms_on_disk(dir: &Path) -> Result<Vec<String>, BotError> {
    let mut out = Vec::new();
    for entry in std::fs::read_dir(dir).map_err(|_| BotError::Local("rooms dir unreadable"))? {
        let entry = entry.map_err(|_| BotError::Local("rooms dir unreadable"))?;
        let name = entry.file_name().to_string_lossy().into_owned();
        if let Some(room) = name.strip_suffix(".state") {
            if api::is_identifier(room) { out.push(room.to_string()); }
        }
    }
    out.sort();
    Ok(out)
}

pub(super) fn load_room(dir: &Path, room: &str, device: &str) -> Result<RoomState, BotError> {
    let path = room_state_path(dir, room);
    let (dev, cursor, epoch, joined, echoes, pending) = load_state_pending(Some(&path), room, device)?
        .ok_or(BotError::Local("room state file vanished"))?;
    let halted = refused_marker_path(&path).exists();
    Ok(RoomState {
        sync: RoomSync { room: room.to_string(), cursor, epoch, joined, joinable: true, dirty: false, acked: cursor, ack_sent: 0, ack_disabled: false, halted, ..RoomSync::default() },
        echoes, retry: VecDeque::new(), device: dev, state_path: Some(path), mode: read_mode(dir, room), pending, recent: Recent::default(), debate: debate::Debate::default(), relay_missing: false, scanned: 0,
    })
}

pub fn run_steward(opts: StewardOptions) -> Result<(), BotError> {
    let max_secs = std::env::var("NATIVE_MLS_BOT_MAX_SECS").ok().and_then(|raw| raw.parse().ok()).unwrap_or(DEFAULT_MAX_SECS);
    let deadline = if max_secs == 0 { None } else {
        Some(Instant::now().checked_add(Duration::from_secs(max_secs)).ok_or(BotError::Local("NATIVE_MLS_BOT_MAX_SECS out of range"))?)
    };
    let client = Client::with_access(&opts.base, opts.access.clone());
    let typing = TypingRoute::new(&opts.base, opts.access.clone());
    let ctx = Ctx { client: &client, own: &opts.device, typing: Some(&typing), archive: opts.archive.as_ref() };
    std::fs::create_dir_all(opts.rooms_dir.join("cmd")).map_err(|_| BotError::Local("rooms dir create"))?;
    std::fs::create_dir_all(opts.rooms_dir.join("out")).map_err(|_| BotError::Local("rooms dir create"))?;
    // The identity must load before anything else: a steward that cannot
    // reproduce its signer must not touch any room.
    // #492: the same function as `identity-public-key`, so the two cannot drift.
    let public_key = identity_public_key(&opts.identity_file, Some(&opts.device))?;
    let mut rooms = Vec::new();
    for room in rooms_on_disk(&opts.rooms_dir)? {
        rooms.push(load_room(&opts.rooms_dir, &room, &opts.device)?);
    }
    // #1094: an archive room without an archive would decrypt and ack unkept.
    if opts.archive.is_none() && rooms.iter().any(|r| r.mode == Mode::Archive) {
        return Err(BotError::Local("a room is in archive mode; start with --archive-dir and --archive-recipient-file"));
    }
    let multi_agent = opts.responder.as_ref().is_some_and(|c| c.room_frames);
    let agent_rooms = rooms.iter().filter(|r| r.mode == Mode::Agent).count();
    if agent_rooms > 1 && !multi_agent {
        return Err(BotError::Local("more than one room in agent mode; the responder serves exactly one (start with --room-frames for several)"));
    }
    emit(&serde_json::json!({
        "event": "steward_ready", "device": opts.device, "public_key": public_key,
        "rooms": rooms.iter().map(|r| serde_json::json!({"room": r.room, "joined": r.joined, "mode": r.mode.name(), "halted": r.halted})).collect::<Vec<_>>(),
        "max_secs": max_secs,
    }));
    let mut agent: Option<Responder> = match &opts.responder {
        Some(config) => {
            let mut responder = Responder::spawn(config.clone(), Some(&opts.rooms_dir.join("responder.state")))?;
            responder.set_fetcher(blob_fetcher(&opts.base, &opts.access, &opts.device));
            responder.set_uploader(blob_uploader(&opts.base, &opts.access, &opts.device));
            emit(&serde_json::json!({
                "event": "agent_started", "device": opts.device, "owner_actor": config.owner_actor,
                "agent_room": rooms.iter().find(|r| r.mode == Mode::Agent).map(|r| r.room.clone()),
                "agent_rooms": rooms.iter().filter(|r| r.mode == Mode::Agent).map(|r| r.room.clone()).collect::<Vec<_>>(),
                "room_frames": config.room_frames, "typing": config.typing, "agent_actors": config.agent_actors,
                "attachments": config.attachments.as_ref().map(|a| serde_json::json!({"spool_dir": a.spool_dir.to_string_lossy(), "max_bytes": a.max_bytes})),
                "attachments_out": config.attachments_out.as_ref().map(|a| serde_json::json!({"spool_dir": a.spool_dir.to_string_lossy(), "max_bytes": a.max_bytes, "per_turn": a.per_turn})),
            }));
            Some(responder)
        }
        None => None,
    };
    let steward = Steward { device: opts.device.clone(), rooms_dir: opts.rooms_dir.clone(), identity_file: opts.identity_file.clone(), multi_agent };
    let watch = relay_watch(&opts.base, &opts.access, &opts.device, opts.relay_watch);
    run_loop_watching(&ctx, &mut rooms, &mut agent, deadline, Some(&steward), watch)
}

/// One operator command (written by the CLI into `cmd/<id>.json`).
#[derive(serde::Deserialize, serde::Serialize, Clone, Debug)]
pub struct Command {
    pub op: String,
    pub room: String,
    #[serde(default)]
    pub arg: String,
}

impl Steward {
    /// Serve the oldest queued command, if any; its outcome lands in
    /// `out/<id>.json` and the request file is removed. `Ok(true)` = one was
    /// served.
    pub(super) fn serve_one(&self, ctx: &Ctx, rooms: &mut Vec<RoomState>) -> Result<bool, BotError> {
        let cmd_dir = self.rooms_dir.join("cmd");
        let mut names: Vec<String> = match std::fs::read_dir(&cmd_dir) {
            Ok(entries) => entries.filter_map(|e| e.ok()).map(|e| e.file_name().to_string_lossy().into_owned())
                .filter(|n| n.ends_with(".json")).collect(),
            Err(_) => return Ok(false),
        };
        if names.is_empty() { return Ok(false); }
        names.sort();
        let name = names.remove(0);
        let path = cmd_dir.join(&name);
        let outcome = match std::fs::read(&path).ok().and_then(|raw| serde_json::from_slice::<Command>(&raw).ok()) {
            None => serde_json::json!({ "ok": false, "error": "bad_command" }),
            Some(cmd) => match self.execute(ctx, rooms, &cmd) {
                Ok(value) => { let mut v = value; v["ok"] = serde_json::Value::Bool(true); v }
                Err(err) => serde_json::json!({ "ok": false, "error": err.to_string(), "op": cmd.op, "room": cmd.room }),
            },
        };
        emit(&serde_json::json!({ "event": "steward_command", "id": name, "outcome": outcome }));
        let raw = serde_json::to_vec(&outcome).map_err(|_| BotError::Local("outcome json"))?;
        write_state_file(&self.rooms_dir.join("out").join(&name), &raw)?;
        let _ = std::fs::remove_file(&path);
        Ok(true)
    }

    pub(super) fn execute(&self, ctx: &Ctx, rooms: &mut Vec<RoomState>, cmd: &Command) -> Result<serde_json::Value, BotError> {
        api::require_identifier("room must match [A-Za-z0-9_-]{1,64}", &cmd.room)?;
        let idx = rooms.iter().position(|r| r.room == cmd.room);
        match cmd.op.as_str() {
            // Found a group locally; the relay room appears with the first commit (invite).
            "create" => {
                if idx.is_some() { return Err(BotError::Local("room already known to this steward")); }
                let mut dev = load_identity(&self.identity_file, &self.device)?;
                dev.create().map_err(|_| BotError::Local("group create rejected"))?;
                let path = room_state_path(&self.rooms_dir, &cmd.room);
                let mode = Mode::parse(&cmd.arg).unwrap_or(Mode::Silent);
                if mode == Mode::Archive && ctx.archive.is_none() {
                    return Err(BotError::Local("archive mode needs --archive-dir and --archive-recipient-file"));
                }
                if mode == Mode::Agent && !self.multi_agent && rooms.iter().any(|r| r.mode == Mode::Agent) {
                    return Err(BotError::Local("another room is already in agent mode"));
                }
                persist_state(&path, &cmd.room, &self.device, &mut dev, 0, 0, true, 0)?;
                std::fs::write(room_mode_path(&self.rooms_dir, &cmd.room), mode.name()).map_err(|_| BotError::Local("mode file write"))?;
                rooms.push(RoomState {
                    sync: RoomSync { room: cmd.room.clone(), cursor: 0, epoch: 0, joined: true, joinable: true, dirty: false, acked: 0, ack_sent: 0, ack_disabled: false, halted: false, ..RoomSync::default() },
                    echoes: 0, retry: VecDeque::new(), device: dev, state_path: Some(path), mode, pending: None, recent: Recent::default(), debate: debate::Debate::default(), relay_missing: false, scanned: 0,
                });
                Ok(serde_json::json!({ "op": "create", "room": cmd.room, "mode": mode.name(), "epoch": 0 }))
            }
            // Publish a key package so a member can invite this device; joins on the Welcome.
            "join" => {
                if idx.is_some() { return Err(BotError::Local("room already known to this steward")); }
                let mut dev = load_identity(&self.identity_file, &self.device)?;
                let kp = dev.key_package().map_err(|_| BotError::Local("key package generation"))?;
                let key_ref = api::ref_hex(&kp);
                let path = room_state_path(&self.rooms_dir, &cmd.room);
                persist_state(&path, &cmd.room, &self.device, &mut dev, 0, 0, false, 0)?;
                let stored = ctx.client.post_key_packages(&cmd.room, &self.device, &[(key_ref.as_str(), kp)])?;
                // #1094: an archive steward keeps a room from its first message on.
                let mode = if ctx.archive.is_some() { Mode::Archive } else { Mode::Silent };
                std::fs::write(room_mode_path(&self.rooms_dir, &cmd.room), mode.name()).map_err(|_| BotError::Local("mode file write"))?;
                rooms.push(RoomState {
                    sync: RoomSync { room: cmd.room.clone(), cursor: 0, epoch: 0, joined: false, joinable: true, dirty: false, acked: 0, ack_sent: 0, ack_disabled: false, halted: false, ..RoomSync::default() },
                    echoes: 0, retry: VecDeque::new(), device: dev, state_path: Some(path), mode, pending: None, recent: Recent::default(), debate: debate::Debate::default(), relay_missing: false, scanned: 0,
                });
                Ok(serde_json::json!({ "op": "join", "room": cmd.room, "key_ref": key_ref, "stored": stored, "mode": mode.name() }))
            }
            "invite" | "remove" => {
                let state = idx.map(|i| &mut rooms[i]).ok_or(BotError::Local("unknown room; create or join it first"))?;
                api::require_identifier("target must match [A-Za-z0-9_-]{1,64}", &cmd.arg)?;
                if !state.joined { return Err(BotError::Local("not a member of this room yet")); }
                if state.halted { return Err(BotError::Local("room is halted")); }
                if state.pending.is_some() { return Err(BotError::Local("an own commit is still pending; try again after it echoes")); }
                let own = ctx.own.to_string();
                let mut key_source = serde_json::Value::Null;
                let (commit, welcome) = if cmd.op == "invite" {
                    // #380 P5: a room-scoped package first (bots `room join`,
                    // iOS 「참여 요청」); otherwise the device's room-independent
                    // lobby package the app tops up on launch.
                    let pkg = match ctx.client.consume_key_package(&cmd.room, &cmd.arg, &own)? {
                        Some(pkg) => { key_source = "room".into(); pkg }
                        None => match ctx.client.consume_lobby_key_package(&cmd.room, &cmd.arg, &own)? {
                            Some(pkg) => { key_source = "lobby".into(); pkg }
                            None => return Err(BotError::Detail(format!(
                                "no key package for {} in room {} or in the lobby (앱을 한 번 열어 로비 키를 보충하세요)", cmd.arg, cmd.room
                            ))),
                        },
                    };
                    if api::ref_hex(&pkg.bytes) != pkg.key_ref {
                        return Err(BotError::Local("consumed key package bytes do not match its sha256 ref"));
                    }
                    let framed = match guarded(&mut state.device, &own, |d| d.invite_with_commit(&pkg.bytes).map_err(drop))? {
                        Ok(f) => f, Err(()) => return Err(BotError::Local("invite rejected by the facade")),
                    };
                    if framed.len() < 4 { return Err(BotError::Local("invite frame too short")); }
                    let n = u32::from_le_bytes(framed[0..4].try_into().map_err(|_| BotError::Local("invite frame"))?) as usize;
                    if framed.len() < 4 + n { return Err(BotError::Local("invite frame length")); }
                    (framed[4..4 + n].to_vec(), Some(framed[4 + n..].to_vec()))
                } else {
                    let roster = state.device.members().ok().and_then(|f| policy::parse_roster(&f))
                        .ok_or(BotError::Local("roster unavailable"))?;
                    let key = roster.iter().find(|m| m.id == cmd.arg).map(|m| m.key.clone())
                        .ok_or(BotError::Local("target is not a member of this room"))?;
                    let commit = match guarded(&mut state.device, &own, |d| d.remove_member_pending(&key).map_err(drop))? {
                        Ok(c) => c, Err(()) => return Err(BotError::Local("remove rejected by the facade")),
                    };
                    (commit, None)
                };
                let expected = state.device.members_after_pending().ok().and_then(|f| policy::parse_roster(&f))
                    .ok_or(BotError::Local("post-commit roster unavailable"))?;
                let members: Vec<api::MemberWire> = expected.iter()
                    .map(|m| api::MemberWire { device: &m.id, actor: responder::actor_of(&m.id) }).collect();
                let client_id = format!("{}-{}-{}", own, cmd.op, now_millis());
                let post = EventPost {
                    device: &own, client_id: &client_id, kind: "commit", epoch: state.epoch, revision: None,
                    group_id: &cmd.room, targets: Vec::new(), members, bytes: commit,
                };
                // #1047 A: the pending commit (in the group state) and its
                // Welcome reach disk before the commit leaves — a restart
                // anywhere after the POST merges it on the echo and still
                // sends the Welcome (ios-ffi `invite`, persist-before-bytes-leave).
                state.pending = Some(PendingCommit { seq: 0, welcome, targets: vec![cmd.arg.clone()] });
                if let Err(err) = flush(ctx, state) {
                    state.pending = None;
                    let _ = state.device.clear_pending();
                    return Err(err);
                }
                match ctx.client.post_event(&cmd.room, &post) {
                    Ok(resp) => {
                        if let Some(pending) = state.pending.as_mut() {
                            pending.seq = resp.seq;
                        }
                        flush(ctx, state)?;
                        let mut out = serde_json::json!({
                            "op": cmd.op, "room": cmd.room, "target": cmd.arg, "seq": resp.seq, "epoch": resp.epoch,
                            "members": expected.iter().map(|m| m.id.clone()).collect::<Vec<_>>(),
                            "note": "pending until the relay echoes the commit; the Welcome follows",
                        });
                        if !key_source.is_null() { out["key_source"] = key_source; }
                        Ok(out)
                    }
                    Err(err) => {
                        // Not on the relay: drop the commit and its Welcome, on disk too.
                        let _ = state.device.clear_pending();
                        state.pending = None;
                        flush(ctx, state)?;
                        Err(err)
                    }
                }
            }
            "members" => {
                let state = idx.map(|i| &rooms[i]).ok_or(BotError::Local("unknown room"))?;
                let roster = state.device.members().ok().and_then(|f| policy::parse_roster(&f)).unwrap_or_default();
                Ok(serde_json::json!({
                    "op": "members", "room": cmd.room, "joined": state.joined, "epoch": state.epoch, "cursor": state.cursor,
                    "mode": state.mode.name(), "halted": state.halted, "pending": state.pending.is_some(),
                    "members": roster.iter().map(|m| serde_json::json!({"device": m.id, "key": hex(&m.key)})).collect::<Vec<_>>(),
                }))
            }
            "mode" => {
                let mode = Mode::parse(&cmd.arg).ok_or(BotError::Local("mode must be agent, silent, alert or archive"))?;
                if mode == Mode::Archive && ctx.archive.is_none() {
                    return Err(BotError::Local("archive mode needs --archive-dir and --archive-recipient-file"));
                }
                let i = idx.ok_or(BotError::Local("unknown room"))?;
                if mode == Mode::Agent && !self.multi_agent && rooms.iter().enumerate().any(|(j, r)| j != i && r.mode == Mode::Agent) {
                    return Err(BotError::Local("another room is already in agent mode"));
                }
                std::fs::write(room_mode_path(&self.rooms_dir, &cmd.room), mode.name()).map_err(|_| BotError::Local("mode file write"))?;
                rooms[i].mode = mode;
                Ok(serde_json::json!({ "op": "mode", "room": cmd.room, "mode": mode.name() }))
            }
            // #389: tombstone the relay room (every member then reads 410 →
            // `room_closed`) and forget it here (state, mode, refusal marker).
            // The agent room and a room with an own commit in flight are
            // refused. A room this steward never joined, or one it was removed
            // from (403 `not_a_member`), is only forgotten locally; a room the
            // relay never saw (founded, never invited: 404) likewise.
            "close" => {
                let i = idx.ok_or(BotError::Local("unknown room"))?;
                if rooms[i].mode == Mode::Agent { return Err(BotError::Local("room is in agent mode; switch it to silent first")); }
                if rooms[i].pending.is_some() { return Err(BotError::Local("an own commit is still pending; try again after it echoes")); }
                let relay = if !rooms[i].joined {
                    "not_member"
                } else {
                    match ctx.client.close_room(&cmd.room, ctx.own) {
                        Ok(true) => "closed",
                        Ok(false) => "absent",
                        Err(api::RelayError::Api { status: 403, code }) if code == "not_a_member" => "not_member",
                        Err(err) => return Err(err),
                    }
                };
                forget_room_files(&self.rooms_dir, &cmd.room)?;
                rooms.remove(i);
                Ok(serde_json::json!({ "op": "close", "room": cmd.room, "relay": relay }))
            }
            "status" => Ok(serde_json::json!({
                "op": "status", "device": self.device,
                "rooms": rooms.iter().map(|r| serde_json::json!({
                    "room": r.room, "joined": r.joined, "mode": r.mode.name(), "epoch": r.epoch, "cursor": r.cursor,
                    "halted": r.halted, "relay_missing": r.relay_missing, "relay_diverged": health::diverged_json(&r.diverged),
                    "pending": r.pending.is_some(),
                })).collect::<Vec<_>>(),
            })),
            _ => Err(BotError::Local("unknown op (create|join|invite|remove|close|members|mode|status)")),
        }
    }
}

fn now_millis() -> u128 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis()).unwrap_or(0)
}

/// CLI side of the queue: write `cmd/<id>.json`, wait for `out/<id>.json`.
pub fn request(rooms_dir: &Path, cmd: &Command, wait: Duration) -> Result<serde_json::Value, BotError> {
    let cmd_dir = rooms_dir.join("cmd");
    let out_dir = rooms_dir.join("out");
    if !cmd_dir.is_dir() || !out_dir.is_dir() {
        return Err(BotError::Local("rooms dir has no cmd/out queue — is the steward running with this --rooms-dir?"));
    }
    let id = format!("{}-{}.json", now_millis(), std::process::id());
    let raw = serde_json::to_vec(cmd).map_err(|_| BotError::Local("command json"))?;
    write_state_file(&cmd_dir.join(&id), &raw)?;
    let deadline = Instant::now() + wait;
    let out = out_dir.join(&id);
    loop {
        if let Ok(raw) = std::fs::read(&out) {
            let value: serde_json::Value = serde_json::from_slice(&raw).map_err(|_| BotError::Local("outcome json"))?;
            let _ = std::fs::remove_file(&out);
            return Ok(value);
        }
        if Instant::now() >= deadline {
            let _ = std::fs::remove_file(cmd_dir.join(&id));
            return Err(BotError::Local("timed out waiting for the steward (is it running?)"));
        }
        std::thread::sleep(POLL);
    }
}
