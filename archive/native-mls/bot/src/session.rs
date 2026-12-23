//! M5 step 2 (#177 §7): the room session. `session <room> <device>
//! [<watch-room>]` publishes one key package, then long-polls the relay like
//! any other leaf:
//!
//! ```text
//! GET events?after=cursor&ack=acked → welcome (join) → commit (apply) →
//!   application (decrypt + echo-reply) → own events skipped
//! ```
//!
//! Contract notes carried over from the smoke references:
//! - Attribution (review H1): the bot has no pin map, so it encrypts with
//!   `client_id == device identity` and its `decrypt` rejects any sender whose
//!   AAD client_id is not the sender's own roster identity. The relay's
//!   per-device `client_id` POST field is a separate dedup key (`<device>-echo-n`).
//! - The room's first commit seeds its actor roster, so a bot actor must be in
//!   the creation commit — the harness invites it together with the other
//!   founding member; the bot itself never commits.
//! - A 409 `cas_mismatch` means the room moved under us: resynchronize on the
//!   next poll, then replay the dropped echo once at the fresh epoch. A 409
//!   `client_id_reuse` means an earlier incarnation already delivered that
//!   echo number: count it and move on (review 2 B-H2).
//! - Events before our Welcome are not ours to read. A Welcome delivered by the
//!   relay is always targeted at us (server-side filter); one that arrives
//!   after we joined, or in the watch room, is ignored — never joined, never
//!   fatal (B-H3).
//!
//! Review 2 (#231) hardening of the session loop:
//! - **Rollback guard (B-H1/B-H3)**: the facade retires a `Device` on any
//!   failed MLS operation ("never reuse uncertain state"). The bot therefore
//!   snapshots the device before every join/commit/decrypt and restores the
//!   snapshot when the operation is rejected, so one undecryptable or poison
//!   event is reported and skipped instead of silently killing the identity
//!   (and, with `--state-file`, persisting the dead state).
//! - **Persist before bytes leave (B-H2)**: an echo's ciphertext advances the
//!   sender ratchet; the new state and the echo counter reach the state file
//!   *before* the POST. A crash between persist and POST loses one echo; the
//!   old order (POST, then persist at the end of the round) could reuse a
//!   sender generation after a restart.
//! - **Ack (B-H4)**: once joined, every poll acknowledges the cursor that is
//!   on disk (or processed, without a state file) so the relay can prune.

use crate::api::{self, BotError, Client, EventPost, StoredRow};
use crate::policy;
use native_mls_host::facade_wire;
// #366 2a: the host-neutral room rules live in host-core; the bot keeps logging,
// halt markers and its state file.
use native_mls_host::room::{self, is_transient, relay_backoff, Halt, RoomSync, SendOutcome, SyncEvent};
#[cfg(test)]
use native_mls_host::room::history_gap;
#[cfg(test)]
use native_mls_host::room::RELAY_BACKOFF_MAX;
use crate::attachment;
use crate::attachment_out;
use crate::debate;
use crate::health;
use crate::mention;
use crate::reply_quote::{self, Recent};
use crate::responder::{self, Inbound, Outbound, Responder};
use crate::watch::{self, RelayWatch};
use family_mls_browser_experiment::Device;
use std::collections::VecDeque;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};
use zeroize::Zeroize;

/// Backstop so a stuck session can never hang CI: the harness normally
/// SIGTERMs the bot long before this. `NATIVE_MLS_BOT_MAX_SECS=0` disables
/// the deadline for a long-lived deployment (review 2 B-M9).
const DEFAULT_MAX_SECS: u64 = 300;
/// One round of the session loop every `POLL`: room reads, steward command,
/// responder pump, typing keepalive. With the relay watch (#755, `watch.rs`)
/// the cadence is the same; only the room reads a watch covers are skipped.
const POLL: Duration = Duration::from_millis(200);
/// The status line is looked at once per second of polling, so what a room did
/// is on stdout within a second.
const STATUS_EVERY: u32 = 5;
/// …but an unchanged line is only repeated this often. Printed every second it
/// was ~86,000 journal records a day per bot, nearly all of them the same line.
const STATUS_REPEAT: Duration = Duration::from_secs(20);
pub struct Options {
    pub base: String,
    pub room: String,
    pub device: String,
    pub watch_room: Option<String>,
    /// Caller auth for `-access-mode required` relays: every request carries
    /// the CF Access assertion from this source (see `api::Access`).
    pub access: api::Access,
    /// Persistent identity state file (`--state-file`): when present the bot
    /// resumes its MLS identity and room cursor across restarts instead of
    /// becoming a new device every run.
    pub state_file: Option<std::path::PathBuf>,
    /// Agent mode (#354 A1): when set, application messages are offered to the
    /// stdio worker instead of being echoed. `None` = the original echo bot.
    pub responder: Option<responder::Config>,
    /// #755: wait on the relay's `/v2/watch` between rounds (default); off =
    /// read every room every round (`--no-relay-watch`).
    pub relay_watch: bool,
}

/// What this device does with a room's application messages (#372 P2).
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Mode {
    /// Legacy single-room bot without a responder: reply with the plaintext.
    Echo,
    /// Offer every message to the responder worker (#354 ②-B).
    Agent,
    /// Decrypt (the ratchet must advance) and log, answer nothing — the
    /// steward's default for rooms it founds (#372 D3).
    Silent,
    /// Negative control: never joined, never answered (B-H3).
    Watch,
    /// #423: the fleet alert room — the responder's `notice` frames are
    /// posted here, room messages never become turns (decrypted and logged
    /// like `Silent`; bot-to-bot rules are #425's).
    Alert,
    /// #1171: a one-way feed room (news digests) — `notice` frames are posted as
    /// written, without the `[alert:<actor>]` header: no peer bot reads the
    /// room. Room messages never become turns, a peer bot's post included.
    Feed,
    /// #1094: keep every message (bots' included) in the archive before the
    /// room's state is flushed, answer nothing (`archive.rs`).
    Archive,
}

impl Mode {
    pub fn parse(s: &str) -> Option<Mode> {
        match s.trim() { "agent" => Some(Mode::Agent), "silent" => Some(Mode::Silent), "alert" => Some(Mode::Alert), "feed" => Some(Mode::Feed), "archive" => Some(Mode::Archive), _ => None }
    }
    fn name(self) -> &'static str {
        match self { Mode::Echo => "echo", Mode::Agent => "agent", Mode::Silent => "silent", Mode::Watch => "watch", Mode::Alert => "alert", Mode::Feed => "feed", Mode::Archive => "archive" }
    }
}

/// A commit this device POSTed and has not yet seen echoed back (#372 P2):
/// the own echo is where `merge_pending` happens; an invite then sends its
/// Welcome to `targets` at the new epoch.
///
/// #1047 A: it is on disk (`StateEnvelope::pending`) together with the group
/// state that holds the pending commit, written before the commit leaves
/// (ios-ffi `PendingInvite`, same rule): a restart between the POST and the
/// echo still merges the commit and sends the Welcome. `seq` 0 = stopped
/// before the relay answered the POST. After the merge it stays until its
/// Welcome is posted (the group then no longer holds a pending commit).
struct PendingCommit {
    seq: i64,
    welcome: Option<Vec<u8>>,
    targets: Vec<String>,
}

/// `PendingCommit` in the state file (#1047 A); the Welcome as base64.
#[derive(serde::Serialize, serde::Deserialize)]
struct PendingOnDisk {
    seq: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    welcome: Option<String>,
    targets: Vec<String>,
}

impl PendingOnDisk {
    fn of(pending: &PendingCommit) -> PendingOnDisk {
        PendingOnDisk { seq: pending.seq, welcome: pending.welcome.as_deref().map(native_mls_host::b64::encode), targets: pending.targets.clone() }
    }
    fn load(self) -> Result<PendingCommit, BotError> {
        let welcome = match self.welcome {
            Some(text) => Some(native_mls_host::b64::decode(&text).map_err(|_| BotError::Local("state file corrupt"))?),
            None => None,
        };
        Ok(PendingCommit { seq: self.seq, welcome, targets: self.targets })
    }
}

/// On-disk envelope around the facade's `export_state` snapshot (M5 후속):
/// the bot binds the snapshot to its room and device and tracks the relay
/// cursor/epoch so a restart resumes exactly where it stopped.
#[derive(serde::Serialize, serde::Deserialize)]
struct StateEnvelope {
    version: u32,
    room: String,
    device: String,
    cursor: i64,
    epoch: i64,
    joined: bool,
    /// Application echoes sent so far: the relay dedups POSTs by
    /// `<device>-echo-<n>`, so a restart must not restart that counter.
    echoes: u64,
    /// `Device::export_state` JSON (identity-bound inside).
    state: serde_json::Value,
    /// #1047 A: the own commit in flight (`PendingCommit`). Absent in files
    /// written before it; a binary before it ignores the field (and loses the
    /// Welcome on a restart, as it always did).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pending: Option<PendingOnDisk>,
}

const STATE_VERSION: u32 = 1;

/// Read the state file, if configured. Missing → fresh device. A file that
/// exists but fails to load fails the session (fail-closed): silently
/// starting a fresh identity would strand the enrollment and the group
/// membership behind it.
fn load_state(
    path: Option<&Path>, room: &str, device: &str,
) -> Result<Option<(Device, i64, i64, bool, u64)>, BotError> {
    Ok(load_state_pending(path, room, device)?.map(|(dev, cursor, epoch, joined, echoes, _)| (dev, cursor, epoch, joined, echoes)))
}

/// `load_state` plus the own commit in flight (#1047 A — the steward's rooms).
#[allow(clippy::type_complexity)]
fn load_state_pending(
    path: Option<&Path>, room: &str, device: &str,
) -> Result<Option<(Device, i64, i64, bool, u64, Option<PendingCommit>)>, BotError> {
    let Some(path) = path else { return Ok(None) };
    let mut raw = match std::fs::read(path) {
        Ok(raw) => raw,
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(_) => return Err(BotError::Local("state file unreadable")),
    };
    let env: StateEnvelope =
        serde_json::from_slice(&raw).map_err(|_| BotError::Local("state file corrupt"))?;
    if env.version != STATE_VERSION || env.room != room || env.device != device {
        return Err(BotError::Local("state file is for another version/room/device"));
    }
    let mut state = serde_json::to_vec(&env.state).map_err(|_| BotError::Local("state file corrupt"))?;
    let imported = Device::import_state(device, &state);
    // Batch g: the file bytes and the re-serialized snapshot carried the whole
    // store; wipe both now that the Device owns the only live copy. (The
    // serde_json::Value inside `env` cannot be wiped — a known limit.)
    raw.zeroize();
    state.zeroize();
    let dev = imported.map_err(|_| BotError::Local("state import rejected"))?;
    let pending = env.pending.map(PendingOnDisk::load).transpose()?;
    Ok(Some((dev, env.cursor, env.epoch, env.joined, env.echoes, pending)))
}

/// Atomic, durable write: the temp file is created 0600 from the start (no
/// umask window on the signing key — review 2 B-M1), fsynced, renamed over
/// the target, and the directory entry is fsynced so a power loss cannot
/// leave a zero-length state file for the restart to refuse.
fn persist_state(
    path: &Path, room: &str, device: &str, dev: &mut Device,
    cursor: i64, epoch: i64, joined: bool, echoes: u64,
) -> Result<(), BotError> {
    persist_state_pending(path, room, device, dev, cursor, epoch, joined, echoes, None)
}

/// `persist_state` with the own commit in flight (#1047 A, `flush`).
#[allow(clippy::too_many_arguments)]
fn persist_state_pending(
    path: &Path, room: &str, device: &str, dev: &mut Device,
    cursor: i64, epoch: i64, joined: bool, echoes: u64, pending: Option<&PendingCommit>,
) -> Result<(), BotError> {
    let mut bytes = dev.export_state(device).map_err(|_| BotError::Local("state export rejected"))?;
    let env = StateEnvelope {
        version: STATE_VERSION,
        room: room.to_string(),
        device: device.to_string(),
        cursor,
        epoch,
        joined,
        echoes,
        state: serde_json::from_slice(&bytes).map_err(|_| BotError::Local("state export json"))?,
        pending: pending.map(PendingOnDisk::of),
    };
    let mut raw = serde_json::to_vec(&env).map_err(|_| BotError::Local("state envelope json"))?;
    bytes.zeroize();
    let written = write_state_file(path, &raw);
    raw.zeroize();
    written
}

/// The atomic write itself (split out so `persist_state` can wipe its buffers
/// on every exit path).
fn write_state_file(path: &Path, raw: &[u8]) -> Result<(), BotError> {
    let tmp = path.with_extension("state.tmp");
    let _ = std::fs::remove_file(&tmp);
    let mut options = std::fs::OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(&tmp).map_err(|_| BotError::Local("state file create"))?;
    file.write_all(raw).map_err(|_| BotError::Local("state file write"))?;
    file.sync_all().map_err(|_| BotError::Local("state file fsync"))?;
    drop(file);
    std::fs::rename(&tmp, path).map_err(|_| BotError::Local("state file rename"))?;
    if let Some(dir) = path.parent() {
        let dir = if dir.as_os_str().is_empty() { Path::new(".") } else { dir };
        if let Ok(handle) = std::fs::File::open(dir) {
            let _ = handle.sync_all();
        }
    }
    Ok(())
}

struct RoomState {
    /// The host-neutral sync position (#366 2b): room · cursor · epoch ·
    /// joined · joinable · dirty · acked · ack_sent · ack_disabled · halted —
    /// read through `Deref` as `state.cursor` etc.
    sync: RoomSync,
    /// Application messages decrypted and echoed back.
    echoes: u64,
    /// Set on 409 cas_mismatch: the next poll resynchronizes, then replays
    /// these plaintexts in order (review 2 L2: more than one slot). Each
    /// entry carries its attempt count: a replay is tried once per poll —
    /// the GET that applies the winning commit refreshes the epoch between
    /// attempts — and dropped (`echo_dropped`, non-fatal) after
    /// MAX_ECHO_ATTEMPTS, so a room that keeps moving cannot livelock the
    /// session (batch f: the drain used to loop inside one poll).
    /// #703: the third field is the responder notice id the text answers
    /// (`publish_echo`'s `notice`), `None` for anything else.
    retry: VecDeque<(Vec<u8>, u32, Option<String>)>,
    /// This room's MLS device (#372 P2: one `Device` = one group, so a
    /// multi-room bot holds one per room, all sharing the identity's signer).
    device: Device,
    /// Where this room's state is persisted; `None` = memory only (the watch
    /// room, or a bot run without `--state-file`).
    state_path: Option<PathBuf>,
    mode: Mode,
    pending: Option<PendingCommit>,
    /// #728: this room's recent plaintexts (agent mode only; memory only,
    /// wiped on drop) so a ReplyQuote v2 `#seq` can be expanded for the agent.
    recent: Recent,
    /// #989: team-room discussion state (memory only).
    debate: debate::Debate,
    /// #814: the relay answers 404 `no_such_room` for a room it has shown
    /// this device before (a restore from an older snapshot drops rooms
    /// founded after it). Memory only — the next poll after a restart finds
    /// it again; the state file is kept (history, re-founding decisions).
    relay_missing: bool,
    /// #755: the highest seq the relay scanned for this device's last page
    /// (`next_after`). It lies past `cursor` when the newest rows are Welcomes
    /// for other devices, which the relay filters out; the watch offset is
    /// `max(cursor, scanned)` so such a row does not answer every watch at
    /// once. Memory only, never the sync cursor, never acked.
    scanned: i64,
}

impl std::ops::Deref for RoomState {
    type Target = RoomSync;
    fn deref(&self) -> &RoomSync { &self.sync }
}

impl std::ops::DerefMut for RoomState {
    fn deref_mut(&mut self) -> &mut RoomSync { &mut self.sync }
}

/// Where the refusal marker lives: next to the state file.
fn refused_marker_path(state_file: &Path) -> std::path::PathBuf {
    let mut name = state_file.as_os_str().to_os_string();
    name.push(".refused");
    std::path::PathBuf::from(name)
}

/// Session-wide handles the per-event helpers need.
struct Ctx<'a> {
    client: &'a Client,
    own: &'a str,
    /// The relay's typing route (#562 bot side, `TypingRoute`); `None` = no
    /// typing signal at all (unit tests that never reach the relay).
    typing: Option<&'a TypingRoute>,
    /// #1094: where `archive` rooms write; `None` = no archive room may run.
    archive: Option<&'a crate::archive::Archive>,
}

/// Flush the room's MLS state to disk (rooms with a state path — the watch
/// room never holds group state) and mark the cursor acknowledgeable.
fn flush(ctx: &Ctx, state: &mut RoomState) -> Result<(), BotError> {
    if let Some(path) = state.state_path.clone() {
        let RoomState { sync, device, echoes, pending, .. } = state;
        persist_state_pending(&path, &sync.room, ctx.own, device, sync.cursor, sync.epoch, sync.joined, *echoes, pending.as_ref())?;
    }
    state.dirty = false;
    state.acked = state.cursor;
    Ok(())
}

/// The facade `Device` seen through host-core's [`room::MlsGroup`] (#366 2a).
/// Borrowed per call, so `RoomState` keeps holding a plain `Device`; `own` is
/// the identity its state export/import is bound to.
struct Bound<'a> {
    dev: &'a mut Device,
    own: &'a str,
    /// The room id the facade framing binds a decrypt to; `None` for the
    /// operations that never decrypt (`guarded` around join/commit/invite).
    room: Option<&'a str>,
}

impl room::MlsGroup for Bound<'_> {
    /// batch g: the pre-operation store copy is wiped when the guard drops it.
    type Snapshot = zeroize::Zeroizing<Vec<u8>>;
    fn snapshot(&self) -> Result<Self::Snapshot, ()> {
        self.dev.export_state(self.own).map(zeroize::Zeroizing::new).map_err(drop)
    }
    fn restore(&mut self, snapshot: &Self::Snapshot) -> Result<(), ()> {
        *self.dev = Device::import_state(self.own, snapshot).map_err(drop)?;
        Ok(())
    }
    fn stage_commit(&mut self, commit: &[u8]) -> Result<Vec<u8>, ()> { self.dev.stage_commit(commit).map_err(drop) }
    fn merge_staged(&mut self) -> Result<(), ()> { self.dev.merge_staged().map_err(drop) }
    fn discard_staged(&mut self) { let _ = self.dev.discard_staged(); }
    fn members(&self) -> Result<Vec<u8>, ()> { self.dev.members().map_err(drop) }
    fn join(&mut self, welcome: &[u8]) -> Result<(), ()> { self.dev.join(welcome).map_err(drop) }
    fn decrypt(&mut self, ciphertext: &[u8]) -> Result<(Vec<u8>, Vec<u8>), ()> {
        let output = self.dev.decrypt(&facade_wire::decrypt_input(self.room.ok_or(())?, ciphertext)).map_err(drop)?;
        facade_wire::decrypt_output(&output).ok_or(())
    }
    /// AAD client_id = the device identity (review H1); the relay's dedup key
    /// (`<device>-echo-<n>`) is a separate POST field.
    fn encrypt(&mut self, plaintext: &[u8]) -> Result<Vec<u8>, ()> {
        self.dev.encrypt(&facade_wire::encrypt_input(self.room.ok_or(())?, self.own, plaintext)).map_err(drop)
    }
    fn epoch(&self) -> Option<u64> { self.dev.epoch() }
}

/// Run one MLS operation with rollback (review 2 B-H1/B-H3) — host-core's
/// [`room::guarded`] over the bot's `Device`.
fn guarded<T>(
    device: &mut Device, own: &str, op: impl FnOnce(&mut Device) -> Result<T, ()>,
) -> Result<Result<T, ()>, BotError> {
    room::guarded(&mut Bound { dev: device, own, room: None }, |b| op(b.dev))
}

pub fn run(opts: Options) -> Result<(), BotError> {
    let max_secs = std::env::var("NATIVE_MLS_BOT_MAX_SECS")
        .ok()
        .and_then(|raw| raw.parse().ok())
        .unwrap_or(DEFAULT_MAX_SECS);
    let deadline = if max_secs == 0 {
        None
    } else {
        Some(
            Instant::now()
                .checked_add(Duration::from_secs(max_secs))
                .ok_or(BotError::Local("NATIVE_MLS_BOT_MAX_SECS out of range"))?,
        )
    };
    let expired = |deadline: Option<Instant>| deadline.is_some_and(|d| Instant::now() >= d);
    let client = Client::with_access(&opts.base, opts.access.clone());

    let mut restored_main: Option<(i64, i64, bool, u64)> = None;
    let mut device = match load_state(opts.state_file.as_deref(), &opts.room, &opts.device)? {
        Some((dev, cursor, epoch, joined, echoes)) => {
            restored_main = Some((cursor, epoch, joined, echoes));
            dev
        }
        None => Device::new(&opts.device)
            .map_err(|_| BotError::Local("device new: identity shape rejected"))?,
    };
    let restored = restored_main.is_some();
    let restored_joined = restored_main.is_some_and(|(_, _, joined, _)| joined);
    // A resumed device that already sits in the group needs no key package:
    // minting one per restart would hit the facade's outstanding cap (8) and
    // the relay's live cap (4) after a handful of restarts (review 2 B-M2).
    let key_package = if restored_joined {
        None
    } else {
        match device.key_package() {
            Ok(kp) => Some(kp),
            Err(_) if restored => {
                emit(&serde_json::json!({
                    "event": "key_package_skipped", "device": opts.device, "room": opts.room,
                    "reason": "outstanding key packages at the facade cap; the relay's live package stays",
                }));
                None
            }
            Err(_) => return Err(BotError::Local("key package generation")),
        }
    };
    let public_key = device
        .public_key()
        .map_err(|_| BotError::Local("public key"))?;
    // First line, before any relay write: the harness enrolls the bot actor
    // with this public key (the policy chain gates every POST). A resumed
    // device announces the same key it enrolled with, so no re-enrollment
    // happens — `restored` says which one this is.
    emit(&serde_json::json!({
        "event": "identity",
        "device": opts.device,
        "room": opts.room,
        "watch_room": opts.watch_room,
        "public_key": hex(&public_key),
        "restored": restored,
    }));
    // Persist before the key package's private material has a public
    // counterpart on the relay: a crash between publish and the first
    // snapshot must not leave a relay package no device can use. A fresh
    // device writes zeroes; a resumed-but-unjoined device that minted a new
    // package keeps its cursor/epoch and gains the package.
    if let (Some(path), Some(_)) = (opts.state_file.as_deref(), &key_package) {
        let (c, e, j, x) = restored_main.unwrap_or((0, 0, false, 0));
        persist_state(path, &opts.room, &opts.device, &mut device, c, e, j, x)?;
    }
    let mut auth_wait_announced = false;
    let key_ref = key_package.as_ref().map(|kp| api::ref_hex(kp));
    if let (Some(kp), Some(key_ref)) = (&key_package, &key_ref) {
        let stored = 'publish: loop {
            match client.post_key_packages(&opts.room, &opts.device, &[(key_ref, kp.clone())]) {
                Ok(stored) => break 'publish stored,
                // With -device-state on, every POST needs an active policy device:
                // the harness enrolls us from the `identity` line above, so the
                // first attempts may legitimately land before that. Retry. With
                // -access-mode required the identity line answers an *unknown*
                // device with the same opaque 403 device_subject_mismatch (the
                // relay refuses to reveal which of unknown/wrong-subject it was),
                // so pre-enrollment attempts surface under that code too.
                Err(BotError::Api { status: 403, code })
                    if code == "device_not_allowed" || code == "device_subject_mismatch" =>
                {
                    std::thread::sleep(POLL);
                    if expired(deadline) {
                        return Err(BotError::Local("session deadline exceeded waiting for enrollment"));
                    }
                }
                // A resumed device whose earlier package is still live on the
                // relay may run into the per-device live cap: that package
                // serves the invite, so this is not a failure.
                Err(BotError::Api { status: 409, code }) if restored && code == "key_package_limit" => {
                    emit(&serde_json::json!({
                        "event": "key_package_skipped", "device": opts.device, "room": opts.room,
                        "reason": "relay live cap reached; an earlier package of this device is still live",
                    }));
                    break 'publish 1;
                }
                // With -access-mode required, a short-lived assertion can lapse
                // while we wait for enrollment: wait for the token file to be
                // rotated (or to appear — review 2 B-M3) instead of dying.
                Err(BotError::Api { status: 401, .. } | BotError::Status { status: 401 } | BotError::AccessUnavailable(_)) => {
                    if !auth_wait_announced {
                        auth_wait_announced = true;
                        emit(&serde_json::json!({
                            "event": "auth_wait",
                            "room": opts.room,
                            "device": opts.device,
                        }));
                    }
                    std::thread::sleep(POLL);
                    if expired(deadline) {
                        return Err(BotError::Local("session deadline exceeded waiting for an access token"));
                    }
                }
                Err(err) => return Err(err),
            }
        };
        if stored != 1 {
            return Err(BotError::Local("relay stored an unexpected key package count"));
        }
    }
    emit(&serde_json::json!({
        "event": "ready",
        "device": opts.device,
        "room": opts.room,
        "watch_room": opts.watch_room,
        // Ed25519 public key hex: the harness enrolls the bot actor with it.
        "public_key": hex(&public_key),
        // null when a resumed, already-joined device published nothing.
        "key_ref": key_ref,
        "max_secs": max_secs,
        "restored": restored,
    }));
    // Agent mode: spawn the worker now (after `ready`, before the first poll).
    // A spawn failure is fatal — running as a silent echo-less bot would hide it.
    let mut agent: Option<Responder> = match &opts.responder {
        Some(config) => {
            let mut responder = Responder::spawn(config.clone(), opts.state_file.as_deref())?;
            responder.set_fetcher(blob_fetcher(&opts.base, &opts.access, &opts.device));
            responder.set_uploader(blob_uploader(&opts.base, &opts.access, &opts.device));
            emit(&serde_json::json!({
                "event": "agent_started", "room": opts.room, "device": opts.device,
                "owner_actor": config.owner_actor, "queue_max": config.queue_max,
                "turn_secs": config.turn_secs, "turn_max_secs": config.turn_max_secs, "turn_age_notice_secs": config.turn_age_notice_secs, "turn_age_renotice_secs": config.turn_age_renotice_secs, "reply_max_bytes": config.reply_max_bytes, "typing": config.typing, "agent_actors": config.agent_actors,
                "attachments_out": config.attachments_out.is_some(),
            }));
            Some(responder)
        }
        None => None,
    };

    let (c0, e0, j0, x0) = restored_main.unwrap_or((0, 0, false, 0));
    // #263: a refusal marker from an earlier run keeps the room halted — the
    // operator clears it deliberately (with a re-add), never a restart.
    let halted0 = opts.state_file.as_deref().map(refused_marker_path).filter(|p| p.exists());
    if let Some(marker) = &halted0 {
        // The marker's reason (a policy refusal code or `history_gap`, #268)
        // tells the operator which recovery applies; an unreadable marker
        // still halts.
        let reason = std::fs::read(marker)
            .ok()
            .and_then(|raw| serde_json::from_slice::<serde_json::Value>(&raw).ok())
            .and_then(|m| m.get("reason").cloned());
        emit(&serde_json::json!({
            "event": "halted", "room": opts.room, "device": opts.device,
            "marker": marker.display().to_string(), "reason": reason,
        }));
    }
    let mut rooms = vec![RoomState {
        sync: RoomSync { room: opts.room.clone(), cursor: c0, epoch: e0, joined: j0, joinable: true, dirty: false, acked: c0, ack_sent: 0, ack_disabled: false, halted: halted0.is_some(), ..RoomSync::default() },
        echoes: x0, retry: VecDeque::new(), device, state_path: opts.state_file.clone(), mode: if agent.is_some() { Mode::Agent } else { Mode::Echo }, pending: None, recent: Recent::default(), debate: debate::Debate::default(), relay_missing: false, scanned: 0,
    }];
    if let Some(watch) = &opts.watch_room {
        // The negative control: a room the bot is never invited to. It must
        // stay unjoined and silent there for the whole session.
        rooms.push(RoomState {
            sync: RoomSync { room: watch.clone(), cursor: 0, epoch: 0, joined: false, joinable: false, dirty: false, acked: 0, ack_sent: 0, ack_disabled: true, halted: false, ..RoomSync::default() },
            echoes: 0, retry: VecDeque::new(), device: Device::new(&opts.device).map_err(|_| BotError::Local("device new: identity shape rejected"))?, state_path: None, mode: Mode::Watch, pending: None, recent: Recent::default(), debate: debate::Debate::default(), relay_missing: false, scanned: 0,
        });
    }
    let typing = TypingRoute::new(&opts.base, opts.access.clone());
    let ctx = Ctx { client: &client, own: &opts.device, typing: Some(&typing), archive: None };
    let watch = relay_watch(&opts.base, &opts.access, &opts.device, opts.relay_watch);
    run_loop_watching(&ctx, &mut rooms, &mut agent, deadline, None, watch)
}

/// #755: the session's relay watch — its own thread and client (`watch.rs`),
/// or plain polling when switched off. Says so once when it starts off.
fn relay_watch(base: &str, access: &api::Access, device: &str, enabled: bool) -> RelayWatch {
    let watch = if enabled { RelayWatch::relay(base, access.clone(), device) } else { RelayWatch::off() };
    if let Some(reason) = watch.mode().reason().filter(|why| *why != "starting") {
        emit(&serde_json::json!({ "event": "relay_watch", "device": device, "mode": "poll", "reason": reason }));
    }
    watch
}

/// #755: one `relay_watch` line per mode change — `watch` (the relay answers
/// `/v2/watch`; rounds read only what it names) or `poll` with the reason
/// (`unsupported`: an older relay, asked again after `retry_ms`; `error`: the
/// request failed, retried on the relay backoff; `watcher_gone`).
fn report_watch(own: &str, shift: Option<watch::Shift>) {
    let Some(shift) = shift else { return };
    let mut event = serde_json::json!({
        "event": "relay_watch", "device": own, "mode": shift.mode.name(), "rooms": shift.rooms, "wait_ms": watch::WAIT_MS,
    });
    if let Some(reason) = shift.mode.reason() {
        event["reason"] = reason.into();
    }
    if let Some(error) = shift.error {
        event["error"] = error.into();
    }
    if let Some(retry) = shift.retry {
        event["retry_ms"] = (retry.as_millis() as u64).into();
    }
    emit(&event);
}

/// #755: work a room's next read does that no relay change announces — a
/// queued echo replay, an own commit waiting for its echo, an acknowledgement
/// that is due (`room::poll`'s own condition). Such a room is read every
/// round, watch or not.
fn needs_poll(state: &RoomState) -> bool {
    !state.retry.is_empty() || state.pending.is_some() || (state.joined && !state.ack_disabled && state.acked > state.ack_sent)
}

/// #755: the rooms one watch waits on and the seq each is read up to. A
/// halted room is never read again, so it is not waited on either.
fn watch_targets(rooms: &[RoomState]) -> Vec<(String, i64)> {
    rooms.iter().filter(|state| !state.halted).map(|state| (state.room.clone(), state.cursor.max(state.scanned).max(0))).collect()
}

/// `run_loop_watching` without a relay watch: every round reads every room.
#[cfg(test)]
fn run_loop(
    ctx: &Ctx, rooms: &mut Vec<RoomState>, agent: &mut Option<Responder>, deadline: Option<Instant>,
    steward: Option<&Steward>,
) -> Result<(), BotError> {
    run_loop_watching(ctx, rooms, agent, deadline, steward, RelayWatch::off())
}

/// The polling loop shared by the single-room session and the steward
/// (#372 P2): poll every room, flush what moved, serve the command queue
/// (steward only), route the responder's output to the agent room.
fn run_loop_watching(
    ctx: &Ctx, rooms: &mut Vec<RoomState>, agent: &mut Option<Responder>, deadline: Option<Instant>,
    steward: Option<&Steward>, mut watch: RelayWatch,
) -> Result<(), BotError> {
    let mut keepalive = TypingKeepalive::default();
    let result = run_rounds(ctx, rooms, agent, deadline, steward, &mut keepalive, &mut watch);
    // Leaving with a turn still typing (deadline, a fatal relay error, the
    // worker gone): drop the signal now instead of letting the TTL run out.
    let reason = if agent.as_ref().is_some_and(|r| r.typing_turn() == Err("worker_gone")) { "worker_gone" } else { "shutdown" };
    typing_round(ctx, &mut keepalive, Err(reason), None, Instant::now());
    result
}

fn run_rounds(
    ctx: &Ctx, rooms: &mut Vec<RoomState>, agent: &mut Option<Responder>, deadline: Option<Instant>,
    steward: Option<&Steward>, keepalive: &mut TypingKeepalive, watch: &mut RelayWatch,
) -> Result<(), BotError> {
    let expired = |deadline: Option<Instant>| deadline.is_some_and(|d| Instant::now() >= d);

    let mut rounds = 0u32;
    let mut status_line = StatusLine::default();
    let mut auth_wait_announced = false;
    // #392: consecutive rounds that could not reach the relay.
    let mut unreachable = 0u32;
    // #426: the steward's `<rooms-dir>/health.json` (node-local diagnostics).
    let mut health = steward.map(|s| health::Health::open(&s.rooms_dir, ctx.own, health::unix_now()));
    loop {
        if expired(deadline) {
            return Err(BotError::Local("session deadline exceeded"));
        }
        let mut round_unreachable: Option<BotError> = None;
        let mut fatal: Option<BotError> = None;
        // #1115: rooms another member closed this round (410 `room_closed`).
        let mut closed: Vec<String> = Vec::new();
        // #755: while a relay watch covered the wait that just ended, read
        // only the rooms it named, rooms it does not carry and rooms with
        // work of their own; otherwise every room, as before (`watch.rs`).
        let sweep = watch.sweep(Instant::now());
        for state in rooms.iter_mut() {
            if !(sweep.reads(&state.room) || needs_poll(state)) {
                continue;
            }
            let before = (state.cursor, state.epoch, state.dirty);
            match poll_room(ctx, state, agent) {
                Ok(()) => {}
                // 401 = the assertion expired or was rejected, or the token
                // file is momentarily empty/unreadable mid-rotation (B-M3).
                // The file may already carry a rotated token (or will soon):
                // keep polling until the deadline instead of dying, and say
                // why once so the harness can tell an auth wait from a hang.
                Err(BotError::Api { status: 401, .. } | BotError::Status { status: 401 } | BotError::AccessUnavailable(_)) => {
                    if !auth_wait_announced {
                        auth_wait_announced = true;
                        emit(&serde_json::json!({
                            "event": "auth_wait",
                            "room": state.room,
                            "device": ctx.own,
                        }));
                    }
                    // #755: this room was not read; try again next round.
                    watch.force_full();
                }
                // #1115: another member closed this room (`room close`, #389),
                // so the relay answers 410 `room_closed` on every path from now
                // on. A steward forgets it exactly as the closer does and keeps
                // the session — its other rooms (an archive bot: every room it
                // archives) must not stop and restart with it. Without a
                // steward (the single-room session) there is nothing else to
                // keep: that still ends the session, as before.
                Err(BotError::Api { status: 410, code }) if code == "room_closed" && steward.is_some() => {
                    closed.push(state.room.clone());
                    continue;
                }
                // #392: the relay is restarting or briefly unreachable, and
                // nothing of this room moved (the page read itself failed).
                // Waiting it out keeps the session — and an agent turn in
                // flight — alive. A failure after the room moved (a Welcome
                // or echo POST mid-page) still ends the session: the restart
                // resumes from the persisted cursor and replays that step.
                Err(err) if is_transient(&err) && (state.cursor, state.epoch, state.dirty) == before => {
                    round_unreachable = Some(err);
                    break;
                }
                // Ends the session as before (this room unflushed, later
                // rooms unpolled); the health file learns a 403 first.
                Err(err) => {
                    fatal = Some(err);
                    break;
                }
            }
            // MLS state that moved this round goes to disk before the next
            // poll: a restart must resume from exactly this cursor or it
            // cannot decrypt (the group ratchets on). A persist failure takes
            // the session down — running on unpersisted state would fork the
            // identity silently. (Echo encrypts are flushed inside
            // publish_echo, before their ciphertext leaves the process.)
            if state.dirty {
                flush(ctx, state)?;
            }
        }
        if let Some(steward) = steward {
            forget_closed_rooms(&steward.rooms_dir, ctx.own, rooms, &closed);
        }
        if let Some(err) = fatal {
            if let Some(h) = health.as_mut() {
                h.record_error(&err, health::unix_now());
            }
            health_tick(&mut health, rooms);
            return Err(err);
        }
        if let Some(error) = round_unreachable {
            unreachable += 1;
            let mut wait = relay_backoff(unreachable);
            if let Some(d) = deadline {
                wait = wait.min(d.saturating_duration_since(Instant::now()));
            }
            if let Some(h) = health.as_mut() {
                h.relay_unreachable(&error, unreachable, health::unix_now());
            }
            health_tick(&mut health, rooms);
            emit(&serde_json::json!({
                "event": "relay_unreachable", "device": ctx.own, "attempt": unreachable,
                "wait_ms": wait.as_millis() as u64, "error": error.to_string(),
            }));
            // #755: the rooms after the failed one were not read.
            watch.force_full();
            std::thread::sleep(wait);
            continue;
        }
        if unreachable > 0 {
            emit(&serde_json::json!({ "event": "relay_reachable", "device": ctx.own, "after_attempts": unreachable }));
            unreachable = 0;
            if let Some(h) = health.as_mut() {
                h.relay_reachable(health::unix_now());
            }
        }
        // Steward (#372 P2): one queued operator command per round.
        if let Some(steward) = steward {
            // #755: a served command may have added a room or posted a commit;
            // the next round reads every room, as it always did.
            if steward.serve_one(ctx, rooms)? {
                watch.force_full();
            }
        }
        // Agent mode: worker output → the agent room (encrypted and posted like
        // an echo). Only one room carries agent text (legacy: rooms[0]; steward:
        // the room in `agent` mode); the others stay silent (B-H3). A dead
        // worker ends the session: the service manager restarts both halves
        // together rather than leaving a bot that reads everything and answers
        // nothing. #776: a unix-socket port that drops (the bridge restarted)
        // is retried for `reconnect_secs` first; only then is it "dead".
        // Typing keepalive: the current turn's ending line, if this round posts it.
        let mut typing_ended: Option<&'static str> = None;
        if let Some(responder) = agent.as_mut() {
            let multi = responder.room_frames();
            for (item_room, item) in responder.pump_routed()? {
                // P4: a tool call runs through the steward and answers on the
                // port; it never reaches the room. Owner-only was enforced by
                // the responder before it emitted the item.
                if let Outbound::ToolCall { tool_id, name, op, room, arg } = &item {
                    let outcome = match steward {
                        None => Err("steward_only".to_string()),
                        Some(steward) => {
                            let cmd = Command { op: op.clone(), room: room.clone(), arg: arg.clone() };
                            // #755: like a served command — read every room next round.
                            watch.force_full();
                            match steward.execute(ctx, rooms, &cmd) {
                                Ok(mut value) => { value["ok"] = serde_json::Value::Bool(true); Ok(value) }
                                Err(err) => Err(err.to_string()),
                            }
                        }
                    };
                    let mut event = serde_json::json!({
                        "event": "agent_tool", "name": name, "op": op, "room": room, "arg": arg, "ok": outcome.is_ok(),
                    });
                    // #380 P5: which pool the invite's key package came from (room | lobby).
                    if let Some(source) = outcome.as_ref().ok().and_then(|v| v.get("key_source")) {
                        event["key_source"] = source.clone();
                    }
                    emit(&event);
                    responder.tool_result(tool_id, outcome);
                    continue;
                }
                // #425: deliberately unsaid (peer turn output, notice over the cap).
                if let Outbound::Suppressed { seq, kind } = &item {
                    emit(&serde_json::json!({ "event": "agent_outbound_suppressed", "room": item_room, "seq": seq, "kind": kind }));
                    continue;
                }
                // #761: a file-v2 descriptor — its own client_id, never text;
                // the responder answers the bridge once this settles.
                if let Outbound::Attachment { post, .. } = item {
                    if post_attachment(ctx, rooms, multi, &item_room, post, responder)? {
                        // #755: 409 cas_mismatch — the room moved under us and
                        // the next pump posts it again; read it first, as the
                        // next poll always did.
                        watch.force_full();
                    }
                    continue;
                }
                // #703: a notice whose sender wants an answer (ack/nack below).
                let notice_id = match &item {
                    Outbound::Notice { id, .. } => id.clone(),
                    _ => None,
                };
                let notice_id = notice_id.as_deref();
                // #783: a dead worker ends the session before any room routing —
                // an alert-only bot has no agent room to route it to.
                if let Some(event) = worker_gone_event(rooms, multi, &item_room, &item) {
                    emit(&event);
                    return Err(BotError::Local("responder worker gone"));
                }
                // #423: the item goes to its turn's room (or a notice's own
                // room); `""` and the single-room wire keep the one agent room.
                let Some(main) = target_room(rooms, multi, &item_room, &item) else {
                    emit(&serde_json::json!({ "event": "agent_outbound_dropped", "room": item_room, "reason": "no_agent_room" }));
                    answer_notice(Some(&mut *responder), &item_room, notice_id, Err("no_agent_room"));
                    continue;
                };
                if keepalive.room() == Some(main.room.as_str()) {
                    typing_ended = typing_end_kind(&item).or(typing_ended);
                }
                match &item {
                    // Handled above (#783); kept so a WorkerGone can never fall
                    // through to the room-text arm below.
                    Outbound::WorkerGone { reason } => {
                        emit(&serde_json::json!({ "event": "agent_worker_gone", "room": main.room, "reason": reason }));
                        return Err(BotError::Local("responder worker gone"));
                    }
                    Outbound::ToolCall { .. } => {
                        // Handled above; never text for the room.
                        emit(&serde_json::json!({ "event": "agent_outbound_dropped", "room": main.room, "reason": "tool_call" }));
                    }
                    Outbound::Notice { room, .. } | Outbound::StatusNotice { room, .. } if *room != main.room => {
                        // #474: only an agent room (#423: or the alert room)
                        // carries agent text (B-H3); a notice addressed
                        // anywhere else stays unsaid.
                        emit(&serde_json::json!({ "event": "agent_outbound_dropped", "room": room, "reason": "notice_not_agent_room" }));
                        answer_notice(Some(&mut *responder), room, notice_id, Err("not_agent_room"));
                    }
                    _ => {
                        let mut text = agent_text(&item);
                        // #989: in a moderated group room the moderator's replies
                        // carry the bot-written round header; nobody else's may.
                        if let (Outbound::Reply { seq, .. }, Mode::Agent) = (&item, main.mode) {
                            if let Some(moderator) = debate::moderator_for(main.state_path.as_deref()) {
                                let own = responder::actor_of(ctx.own);
                                if moderator == own {
                                    let roster = debate::roster_for(main.state_path.as_deref());
                                    let named = debate::named_actors(debate::strip_headers(&text), &roster, own);
                                    let header = main.debate.on_moderator_reply(*seq, named.clone(), health::unix_now());
                                    text = debate::stamp(&text, header);
                                    emit(&serde_json::json!({
                                        "event": "moderator_post", "room": main.room, "seq": seq, "header": header.render(), "named": named,
                                    }));
                                } else {
                                    text = debate::strip_headers(&text).to_string();
                                }
                            }
                        }
                        if let Outbound::Notice { depth, .. } = &item {
                            text = notice_text(main.mode, responder::actor_of(ctx.own), *depth, text);
                        }
                        emit(&serde_json::json!({
                            "event": "agent_outbound", "room": main.room, "kind": agent_kind(&item), "bytes": text.len(),
                        }));
                        if !main.joined || main.halted {
                            emit(&serde_json::json!({ "event": "agent_outbound_dropped", "room": main.room, "reason": "not_joined_or_halted" }));
                            answer_notice(Some(&mut *responder), &main.room, notice_id, Err("not_joined_or_halted"));
                            continue;
                        }
                        if matches!(item, Outbound::Status { .. } | Outbound::StatusNotice { .. }) {
                            // status-v1 (#560): `status-<uuid>` client_id, never
                            // retried — a stale status line is worthless.
                            if let Err(err) = publish_status(ctx, main, text.as_bytes()) {
                                return Err(report_dropped(main, text.as_bytes(), err));
                            }
                            continue;
                        }
                        match publish_echo(ctx, main, text.as_bytes(), 0, notice_id) {
                            Ok(posted) => {
                                // #703: answered now, or by the replay that posts it.
                                if let Some(outcome) = posted.notice_outcome() {
                                    answer_notice(Some(&mut *responder), &main.room, notice_id, outcome);
                                }
                            }
                            Err(err) => {
                                // The session ends (fail closed): best effort —
                                // the port closes next and the sender re-sends.
                                answer_notice(Some(&mut *responder), &main.room, notice_id, Err("relay"));
                                return Err(report_dropped(main, text.as_bytes(), err));
                            }
                        }
                    }
                }
            }
        }
        // Typing keepalive (#562 bot side): after this round's posts, so a
        // status line or interim that just dropped the relay's signal is
        // re-armed at once and a posted reply ends it without a clear.
        if let Some(responder) = agent.as_ref().filter(|r| r.typing()) {
            typing_round(ctx, keepalive, typing_want(rooms, responder), typing_ended, Instant::now());
        }
        // #989: a moderator round that timed out gives the moderator its turn.
        if let Some(responder) = agent.as_mut() {
            let now = health::unix_now();
            for state in rooms.iter_mut().filter(|r| r.mode == Mode::Agent) {
                if let Some(due) = state.debate.due(now) {
                    moderator_turn(ctx, state, responder, due)?;
                }
            }
        }
        rounds += 1;
        if rounds % STATUS_EVERY == 0 {
            if let Some(line) = status_line.due(status(rooms, watch.mode()), Instant::now()) {
                emit(line);
            }
        }
        health_tick(&mut health, rooms);
        // #755: the wait between rounds is still `POLL` at most. A watch goes
        // out after this round's reads (its offsets are the seqs just read)
        // and its answer ends the wait early; it never lengthens it.
        report_watch(ctx.own, watch.arm(Instant::now(), || watch_targets(rooms)));
        report_watch(ctx.own, watch.wait(POLL));
    }
}

/// #426: refresh `health.json` (written on a change or the heartbeat only).
/// Best effort — a failed write is logged once and never ends the session.
fn health_tick(health: &mut Option<health::Health>, rooms: &[RoomState]) {
    let Some(h) = health.as_mut() else { return };
    let view: Vec<_> = rooms
        .iter()
        .map(|s| health::RoomHealth {
            room: s.room.clone(), joined: s.joined, mode: s.mode.name(), halted: s.halted,
            relay_missing: s.relay_missing, relay_diverged: s.diverged.clone(), pending: s.pending.is_some(), cursor: s.cursor, epoch: s.epoch,
            marker: if s.halted { s.state_path.as_deref().map(refused_marker_path) } else { None },
        })
        .collect();
    if let Err(err) = h.observe(&view, health::unix_now(), Instant::now()) {
        if h.announce_failure() {
            emit(&serde_json::json!({ "event": "health_write_failed", "path": h.path().display().to_string(), "error": err.to_string() }));
        }
    }
}

/// #783: the `agent_worker_gone` event when `item` is a dead worker, else None.
/// A dead worker ends the session whatever the room modes are; the event names
/// the agent room when there is one and `null` otherwise. Routed through
/// `target_room` first, an alert-only bot (no agent room) dropped it as
/// `no_agent_room` and kept running with a dead responder, so the service
/// manager never restarted it onto the new feeder socket.
fn worker_gone_event(rooms: &mut [RoomState], multi: bool, item_room: &str, item: &Outbound) -> Option<serde_json::Value> {
    let Outbound::WorkerGone { reason } = item else { return None };
    let room = target_room(rooms, multi, item_room, item).map(|r| r.room.clone());
    Some(serde_json::json!({ "event": "agent_worker_gone", "room": room, "reason": reason }))
}

/// #423: the room one responder item is posted to.
///
/// Single-room wire (`multi` off): always the one agent room — exactly the
/// #354/#474 behaviour (a notice for another room is then dropped by the
/// caller). With room frames: a notice goes to its own room when that room
/// is in `agent`, `alert` or `feed` mode; a turn's item goes to the turn's room while
/// it is still in `agent` mode (switched to silent mid-turn = unsaid); an item
/// with no room (`WorkerGone`, inbox from before #423) to the first agent room.
fn target_room<'r>(rooms: &'r mut [RoomState], multi: bool, item_room: &str, item: &Outbound) -> Option<&'r mut RoomState> {
    if !multi || item_room.is_empty() {
        return rooms.iter_mut().find(|r| r.mode == Mode::Agent);
    }
    let notice = matches!(item, Outbound::Notice { .. });
    rooms.iter_mut().find(|r| r.room == item_room && (r.mode == Mode::Agent || (notice && matches!(r.mode, Mode::Alert | Mode::Feed))))
}

/// What a `notice` looks like in its room. #425: in the alert room every one
/// carries this node's own header (and the hop depth). #1171: in a feed room it
/// is posted as written — minus a header the worker wrote itself, so a node
/// cannot speak for another there either.
fn notice_text(mode: Mode, actor: &str, depth: u8, text: String) -> String {
    match mode {
        Mode::Alert => responder::alert_text(actor, depth, &text),
        Mode::Feed => match responder::parse_alert_header(&text) {
            Some((_, _, rest)) => rest.trim_start().to_string(),
            None => text,
        },
        _ => text,
    }
}

/// Room text for one worker item (Korean, plain — the family reads this).
fn agent_text(item: &Outbound) -> String {
    match item {
        Outbound::Reply { text, .. } => text.clone(),
        Outbound::Interim { text, .. } => text.clone(),
        Outbound::Status { text, .. } => text.clone(),
        Outbound::StatusNotice { text, .. } => text.clone(),
        Outbound::Notice { text, .. } => text.clone(),
        Outbound::ApprovalRequest { text, .. } => text.clone(),
        Outbound::ApprovalResolved { n, allowed } => {
            if *allowed { format!("승인 #{n}: 허용했습니다.") } else { format!("승인 #{n}: 거절했습니다.") }
        }
        Outbound::Uncertain { seq, reason } => {
            format!("⚠️ 요청(#{seq})을 끝까지 확인하지 못했습니다({reason}). 다시 말씀해 주세요 — 같은 요청을 자동으로 다시 실행하지는 않습니다.")
        }
        Outbound::Stopped { seq } => format!("⏹️ 요청(#{seq})을 중단했습니다."),
        Outbound::StopIgnored { reason: "not_allowed", .. } => "ℹ️ 다른 사람의 요청은 오너만 중단할 수 있습니다.".to_string(),
        Outbound::StopIgnored { .. } => "ℹ️ 중단할 요청이 없습니다.".to_string(),
        Outbound::WorkerGone { reason } => format!("⚠️ 응답기가 멈췄습니다({reason})."),
        // Never posted (P4): the poll loop answers it on the port.
        Outbound::ToolCall { .. } => String::new(),
        // #761: posted by `post_attachment`, never as text.
        Outbound::Attachment { .. } => String::new(),
        // Never posted (#425): the poll loop logs it.
        Outbound::Suppressed { .. } => String::new(),
    }
}

fn agent_kind(item: &Outbound) -> &'static str {
    match item {
        Outbound::Reply { .. } => "reply",
        Outbound::Interim { .. } => "interim",
        Outbound::Status { .. } | Outbound::StatusNotice { .. } => "status",
        Outbound::Notice { .. } => "notice",
        Outbound::ApprovalRequest { .. } => "approval_request",
        Outbound::ApprovalResolved { .. } => "approval_resolved",
        Outbound::Uncertain { .. } => "uncertain",
        Outbound::Stopped { .. } => "stopped",
        Outbound::StopIgnored { .. } => "stop_ignored",
        Outbound::WorkerGone { .. } => "worker_gone",
        Outbound::ToolCall { .. } => "tool_call",
        Outbound::Suppressed { .. } => "suppressed",
        Outbound::Attachment { .. } => "attachment",
    }
}

fn poll_room(ctx: &Ctx, state: &mut RoomState, agent: &mut Option<Responder>) -> Result<(), BotError> {
    // #366 2b: the sync state machine (ack · GET · gap · welcome/commit/
    // application in page order) is host-core's `room::poll`; `BotRoom` is the
    // bot's side of it — logging, halt markers, echo/agent/silent, own commits
    // and the echo replay queue.
    let before = state.diverged.clone();
    let mut host = BotRoom { ctx, state: &mut *state, agent, scanned: 0 };
    let polled = room::poll(&mut host, ctx.own);
    let scanned = host.scanned;
    note_divergence(ctx.own, state, &before);
    polled?;
    // #755: only a page that was processed to its end moves the watch offset.
    state.scanned = state.scanned.max(scanned);
    Ok(())
}

/// #813 phase 1: log a room's relay divergence when it appears or changes
/// reason, and when it clears. host-core decides (`RoomSync::diverged`: S1
/// `epoch_regressed` — the relay's room epoch below this device's MLS epoch;
/// S3 `not_a_member` — a 403 while the group still lists this device); the
/// bot only reports it — `status` · `room status` · `health.json` and these
/// lines. Nothing halts and nothing is repaired: the operator re-founds the
/// room (`room create` + `room invite`, docs/NATIVE-RELAY-OPERATIONS.md).
fn note_divergence(own: &str, state: &RoomState, before: &Option<room::RelayDiverged>) {
    match (&state.diverged, before) {
        (Some(now), before) if before.as_ref().map(|b| b.reason) != Some(now.reason) => {
            let mut line = health::diverged_json(&state.diverged);
            line["event"] = "relay_diverged".into();
            line["room"] = state.room.clone().into();
            line["device"] = own.into();
            emit(&line);
        }
        (None, Some(_)) => emit(&serde_json::json!({ "event": "relay_realigned", "room": state.room, "device": own })),
        _ => {}
    }
}

/// #814: track whether the relay still has a room this device already saw
/// there. host-core's `poll` treats 404 `no_such_room` as "not founded yet"
/// and moves on — right for a room `create`d here whose first invite is not
/// posted (joined, cursor 0, epoch 0), wrong for a room the relay has shown
/// before. Such a room is marked `relay_missing` (logged once per
/// transition, shown in `status` · `room status` · `health.json`) and keeps
/// being polled like any other: a 404 is one cheap answer per round and the
/// other rooms are untouched. Connection failures and 5xx never reach this
/// arm — they stay `relay_unreachable` (#392). A later page clears it.
fn note_relay_presence(own: &str, state: &mut RoomState, page: &Result<api::EventsResponse, BotError>) {
    match page {
        Err(BotError::Api { status: 404, code }) if code == "no_such_room" => {
            let seen_on_relay = state.joined && (state.cursor > 0 || state.epoch > 0);
            if seen_on_relay && !state.relay_missing {
                state.relay_missing = true;
                emit(&serde_json::json!({
                    "event": "relay_missing", "room": state.room, "device": own,
                    "cursor": state.cursor, "epoch": state.epoch, "error": "no_such_room",
                }));
            }
        }
        Ok(_) if state.relay_missing => {
            state.relay_missing = false;
            emit(&serde_json::json!({ "event": "relay_present", "room": state.room, "device": own }));
        }
        _ => {}
    }
}

/// One room of this bot as a `room::RoomHost` (#366 2b).
struct BotRoom<'s, 'c> {
    ctx: &'s Ctx<'c>,
    state: &'s mut RoomState,
    agent: &'s mut Option<Responder>,
    /// #755: `next_after` of the page this poll fetched (0 = none).
    scanned: i64,
}

impl room::RoomAccess for BotRoom<'_, '_> {
    type Group<'g> = Bound<'g> where Self: 'g;
    fn sync(&mut self) -> &mut RoomSync { &mut self.state.sync }
    fn group(&mut self) -> Bound<'_> { bound(self.ctx, self.state) }
}

/// The room's `Device` lent to host-core for one operation, framing bound to the room.
fn bound<'a>(ctx: &'a Ctx, state: &'a mut RoomState) -> Bound<'a> {
    let state = &mut *state;
    Bound { dev: &mut state.device, own: ctx.own, room: Some(&state.sync.room) }
}

impl room::RoomHost for BotRoom<'_, '_> {
    fn fetch(&mut self, room: &str, after: i64, ack: Option<i64>) -> Result<api::EventsResponse, BotError> {
        let page = self.ctx.client.get_events(room, self.ctx.own, after, ack);
        note_relay_presence(self.ctx.own, self.state, &page);
        if let Ok(page) = &page {
            self.scanned = page.next_after;
        }
        page
    }

    fn report(&mut self, event: SyncEvent<'_>) {
        let room = &self.state.room;
        emit(&match event {
            SyncEvent::AckRefused { ack, status, code } => serde_json::json!({
                "event": "ack_refused", "room": room, "ack": ack, "status": status, "error": code,
            }),
            SyncEvent::Joined { epoch, seq } => serde_json::json!({
                "event": "joined", "room": room, "epoch": epoch, "seq": seq,
            }),
            SyncEvent::WelcomeIgnored { seq, joined } => serde_json::json!({
                "event": "welcome_ignored", "room": room, "seq": seq, "joined": joined,
            }),
            // A poison event (undecryptable Welcome/commit): the device was
            // rolled back, the cursor moves past it and the state file records that.
            SyncEvent::Rejected { seq, kind, bytes } => serde_json::json!({
                "event": "rejected", "room": room, "seq": seq, "kind": kind, "bytes": bytes,
            }),
            SyncEvent::CommitApplied { ev, report, members, outer_checked } => serde_json::json!({
                "event": "commit_applied", "room": room, "seq": ev.seq,
                "committer": ev.device, "epoch": ev.epoch + 1,
                "adds": report.adds.iter().map(|m| m.id.as_str()).collect::<Vec<_>>(),
                "removes": report.removes.iter().map(|m| m.id.as_str()).collect::<Vec<_>>(),
                "members": members, "outer_checked": outer_checked,
            }),
            SyncEvent::Application { ev, sender, bytes } => serde_json::json!({
                "event": "application", "room": room, "seq": ev.seq,
                "from": String::from_utf8_lossy(sender), "bytes": bytes,
                "client_id": ev.client_id,
            }),
            // Undecryptable (forged, wrong epoch, pre-join leftover): the
            // device was rolled back to its pre-decrypt state; reported and
            // skipped — a single failure must not take the session down.
            SyncEvent::Undecryptable { seq, bytes } => serde_json::json!({
                "event": "undecryptable", "room": room, "seq": seq, "bytes": bytes,
            }),
        });
    }

    fn halt(&mut self, halt: Halt<'_>) -> Result<(), BotError> {
        match halt {
            Halt::Refused { ev, refusal } => refuse(self.ctx, self.state, ev, refusal),
            Halt::Gap { first_seq, relay_epoch, from, to } => gap(self.ctx, self.state, first_seq, relay_epoch, from, to),
        }
    }

    fn application(&mut self, ev: &StoredRow, sender: Vec<u8>, plaintext: Vec<u8>) -> Result<(), BotError> {
        echo(self.ctx, self.state, ev, &sender, &plaintext, self.agent)
    }

    /// Own echo. MLS never processes its own messages; a commit this device
    /// POSTed (#372 P2 invite/remove) merges here, and an invite then sends its
    /// Welcome at the new epoch.
    fn own_event(&mut self, ev: &StoredRow) -> Result<(), BotError> {
        if ev.kind == "commit" {
            if let Some(pending) = self.state.pending.take() {
                own_commit_echo(self.ctx, self.state, ev, pending)?;
            }
        }
        Ok(())
    }

    /// Replay only what was queued before this poll: an entry the relay
    /// refuses again goes back on the queue for the *next* poll (whose GET
    /// applies the commit that moved the epoch), never for this one.
    fn after_page(&mut self) -> Result<(), BotError> {
        let state = &mut *self.state;
        // #1047 A: an own commit on record that the group no longer holds
        // pending. Its echo is behind the cursor → it merged and a restart cut
        // the Welcome off: send it now. Otherwise it never reached the relay
        // and a foreign commit took the epoch (OpenMLS drops the own pending
        // commit on that merge): its Welcome must not go out.
        if let Some(seq) = state.pending.as_ref().filter(|_| !state.device.has_pending()).map(|p| p.seq) {
            if seq > 0 && state.cursor >= seq {
                send_welcome(self.ctx, state, seq);
            } else if let Some(dropped) = state.pending.take() {
                state.dirty = true;
                emit(&serde_json::json!({
                    "event": "own_commit_dropped", "room": state.room, "seq": seq, "targets": dropped.targets,
                }));
            }
        }
        let due = std::mem::take(&mut state.retry);
        for (plaintext, attempts, notice) in due {
            let notice = notice.as_deref();
            if attempts >= MAX_ECHO_ATTEMPTS {
                let err = BotError::Local("echo replay attempts exhausted");
                report_dropped(state, &plaintext, err);
                answer_notice(self.agent.as_mut(), &state.room, notice, Err("conflict"));
                continue;
            }
            match publish_echo(self.ctx, state, &plaintext, attempts, notice) {
                Ok(posted) => {
                    if let Some(outcome) = posted.notice_outcome() {
                        answer_notice(self.agent.as_mut(), &state.room, notice, outcome);
                    }
                }
                Err(err) => {
                    // Fatal for the session: best effort, the port closes next.
                    answer_notice(self.agent.as_mut(), &state.room, notice, Err("relay"));
                    return Err(report_dropped(state, &plaintext, err));
                }
            }
        }
        Ok(())
    }
}

/// How many polls one echo may be replayed across after cas_mismatch before
/// it is dropped as `echo_dropped` (non-fatal).
const MAX_ECHO_ATTEMPTS: u32 = 8;

/// A commit this device refuses to merge (#263): loud, durable, and final for
/// this room. The marker next to the state file keeps a restart halted; the
/// operator clears it and re-adds the device (the discarded epoch cannot be
/// re-staged — the handshake step was consumed). Without a state file the
/// halt lives for this process only.
fn refuse(ctx: &Ctx, state: &mut RoomState, ev: &StoredRow, refusal: policy::Refusal) -> Result<(), BotError> {
    state.halted = true;
    state.dirty = true;
    emit(&serde_json::json!({
        "event": "commit_refused", "room": state.room, "seq": ev.seq, "committer": ev.device,
        "epoch": ev.epoch, "reason": refusal.reason, "detail": refusal.detail,
    }));
    write_halt_marker(ctx, state, &serde_json::json!({
        "room": state.room, "device": ctx.own, "seq": ev.seq, "committer": ev.device,
        "epoch": ev.epoch, "reason": refusal.reason, "detail": refusal.detail,
    }))
}

/// A pruned history gap (#268): loud, durable and final for this room, like
/// a refused commit — the same marker keeps a restart halted until the
/// operator clears it and re-adds the device. The cursor stays where it was:
/// nothing of the page was processed.
fn gap(ctx: &Ctx, state: &mut RoomState, first_seq: i64, relay_epoch: i64, from: i64, to: i64) -> Result<(), BotError> {
    state.halted = true;
    emit(&serde_json::json!({
        "event": "history_gap", "room": state.room, "after": state.cursor, "first_seq": first_seq,
        "missing_from": from, "missing_to": to, "epoch": state.epoch, "relay_epoch": relay_epoch,
    }));
    write_halt_marker(ctx, state, &serde_json::json!({
        "room": state.room, "device": ctx.own, "reason": "history_gap", "after": state.cursor,
        "first_seq": first_seq, "epoch": state.epoch, "relay_epoch": relay_epoch,
    }))
}

/// Only rooms with a state path: without one the halt lives for this process.
fn write_halt_marker(_ctx: &Ctx, state: &RoomState, marker: &serde_json::Value) -> Result<(), BotError> {
    if let Some(path) = &state.state_path {
        let raw = serde_json::to_vec_pretty(marker).map_err(|_| BotError::Local("halt marker json"))?;
        write_state_file(&refused_marker_path(path), &raw)?;
    }
    Ok(())
}

/// What this room does with one decrypted application message (#366 2b:
/// `room::poll` decrypted it and logged `application`): skip another bot's
/// echo, offer it to the agent, stay silent, or reply with the identical plaintext.
fn echo(ctx: &Ctx, state: &mut RoomState, ev: &StoredRow, sender: &[u8], plaintext: &[u8], agent: &mut Option<Responder>) -> Result<(), BotError> {
    // #1094: before the bot-echo skip below — agents' answers are part of the record.
    if state.mode == Mode::Archive {
        return archive_message(ctx, state, ev, sender, plaintext);
    }
    remember(state, ev, sender, plaintext);
    if state.debate.own_actor.is_empty() {
        state.debate.own_actor = responder::actor_of(ctx.own).to_string();
    }
    // Another bot's echo (relay client_id `<device>-echo-<n>`) is read but not
    // echoed back: two bots in one room would otherwise ping-pong until the
    // room cap (review 2 B-M5).
    if is_echo_client_id(&ev.client_id) {
        // #989: in a moderated group room the moderator's bot may call this
        // agent; and the moderator's own bot notes the answers it waits for.
        if state.mode == Mode::Agent {
            if let (Some(responder), Some(moderator)) = (agent.as_mut(), debate::moderator_for(state.state_path.as_deref())) {
                let own_actor = responder::actor_of(ctx.own).to_string();
                let sender_device = String::from_utf8_lossy(sender).into_owned();
                let sender_actor = responder::actor_of(&sender_device).to_string();
                if own_actor == moderator && sender_actor != own_actor {
                    if let Some(due) = state.debate.on_answer(&sender_actor) {
                        persist_before_turn(ctx, state)?;
                        moderator_turn(ctx, state, responder, due)?;
                    }
                } else if sender_actor == moderator && own_actor != moderator {
                    persist_before_turn(ctx, state)?;
                    if let Some(text) = route_moderated(state, ev, &sender_device, plaintext, responder)? {
                        post_queue_notice(ctx, state, &text);
                    }
                    return Ok(());
                }
            }
        }
        // #425: in the fleet alert room a listed peer bot's alert becomes a
        // read-only turn (never answered); everywhere else bot output stays
        // unread as before.
        if state.mode == Mode::Alert {
            if let Some(responder) = agent.as_mut() {
                persist_before_turn(ctx, state)?;
                return route_peer(state, ev, sender, plaintext, responder);
            }
        }
        emit(&serde_json::json!({
            "event": "echo_skipped", "room": state.room, "seq": ev.seq, "client_id": ev.client_id,
        }));
        return Ok(());
    }
    // Agent mode (#354): the agent room's messages go to the worker; the watch
    // room (never joined) cannot reach here. Nothing is echoed in this mode.
    // A silent room (#372 D3) decrypts — the ratchet must advance — and stops.
    match state.mode {
        Mode::Agent => match agent.as_mut() {
            Some(responder) => {
                persist_before_turn(ctx, state)?;
                if let Some(text) = route_to_agent(state, ev, sender, plaintext, responder)? {
                    post_queue_notice(ctx, state, &text);
                }
                Ok(())
            }
            None => {
                emit(&serde_json::json!({ "event": "agent_skipped", "room": state.room, "seq": ev.seq, "reason": "no_responder" }));
                Ok(())
            }
        },
        Mode::Silent | Mode::Watch | Mode::Alert | Mode::Feed | Mode::Archive => Ok(()),
        Mode::Echo => match publish_echo(ctx, state, plaintext, 0, None) {
            Ok(_) => Ok(()),
            Err(err) => Err(report_dropped(state, plaintext, err)),
        },
    }
}

/// #1094: an `archive` room's message goes to disk before this room is flushed
/// (the flush acks the cursor). Every failure is returned as a non-transient,
/// non-auth error so `run_rounds` ends the session with this room unflushed and
/// the restart archives the message again — a 401 or a relay hiccup while the
/// blob is fetched must not let the cursor move past an unarchived message.
fn archive_message(ctx: &Ctx, state: &RoomState, ev: &StoredRow, sender: &[u8], plaintext: &[u8]) -> Result<(), BotError> {
    let archive = ctx.archive.ok_or(BotError::Local("archive mode needs --archive-dir and --archive-recipient-file"))?;
    let device = String::from_utf8_lossy(sender).into_owned();
    let fetch = |blob: &str| -> Result<crate::archive::Fetched, String> {
        match ctx.client.get_blob(&state.room, ctx.own, blob) {
            Ok(bytes) => Ok(crate::archive::Fetched::Bytes(bytes)),
            Err(BotError::Api { status: status @ (404 | 410), code }) => Ok(crate::archive::Fetched::Missing(format!("relay error {status}: {code}"))),
            Err(err) => Err(format!("blob fetch: {err}")),
        }
    };
    let message = crate::archive::Message {
        room: &state.room, seq: ev.seq, created_at: ev.created_at, device: &device,
        actor: responder::actor_of(&device), client_id: &ev.client_id, plaintext,
    };
    match archive.record(&message, &fetch) {
        Ok(kind) => {
            emit(&serde_json::json!({ "event": "archived", "room": state.room, "seq": ev.seq, "kind": kind }));
            Ok(())
        }
        Err(reason) => {
            emit(&serde_json::json!({ "event": "archive_failed", "room": state.room, "seq": ev.seq, "reason": reason }));
            Err(BotError::Detail(format!("archive {} seq {}: {reason}", state.room, ev.seq)))
        }
    }
}

/// #728: keep an agent room's decrypted text (any sender, bots included) so a
/// later reply quoting its seq can be expanded. Attachments and status lines
/// are never kept — they are not expanded.
fn remember(state: &mut RoomState, ev: &StoredRow, sender: &[u8], plaintext: &[u8]) {
    if state.mode != Mode::Agent || responder::is_attachment_client_id(&ev.client_id) || responder::is_status_client_id(&ev.client_id) {
        return;
    }
    if let Ok(text) = std::str::from_utf8(plaintext) {
        state.recent.record(ev.seq, &String::from_utf8_lossy(sender), text);
    }
}

/// A message may become a turn next (`route_to_agent` / `route_peer` write the
/// inbox and hand it to the worker): the cursor that already covers it, and
/// the ratchet step its decrypt took, reach disk first. Otherwise a crash
/// between the hand-off and the round-end flush restarts from the older
/// cursor: the inbox retires the turn as "not confirmed" and the re-read
/// message is offered again — the turn runs twice although the room was told
/// it would not (AGENT.md 중복 실행 금지). Same rule as the echo path
/// (`publish_echo`, review 2 B-H2): state on disk before anything leaves.
fn persist_before_turn(ctx: &Ctx, state: &mut RoomState) -> Result<(), BotError> {
    if state.dirty {
        flush(ctx, state)?;
    }
    Ok(())
}

/// Agent mode: decide whether one decrypted message becomes a turn, an
/// approval reply, or nothing (②-B all messages; ③-B all non-bot actors;
/// ④-B owner-only approval replies). Pure routing — no MLS here: the room
/// line a queued or refused message earns (`queue_notice`) is returned for
/// the caller to post.
fn route_to_agent(state: &mut RoomState, ev: &StoredRow, sender: &[u8], plaintext: &[u8], agent: &mut Responder) -> Result<Option<String>, BotError> {
    let sender_device = String::from_utf8_lossy(sender).into_owned();
    let skipped = |reason: &str| {
        emit(&serde_json::json!({
            "event": "agent_skipped", "room": state.room, "seq": ev.seq, "from": sender_device, "reason": reason,
        }));
    };
    if responder::is_bot_actor(&sender_device, agent.agent_actors()) {
        skipped("bot_actor");
        return Ok(None);
    }
    // #940 / #790: a group room (call words in `<room>.wake`) takes only the
    // owner's messages that name this agent; everything else stays silent.
    let wake_words = room_wake_words(state);
    if !wake_words.is_empty() {
        return route_mention(state, ev, &sender_device, plaintext, agent, &wake_words);
    }
    if responder::is_attachment_client_id(&ev.client_id) {
        return route_attachment(state, ev, &sender_device, plaintext, agent);
    }
    if responder::is_status_client_id(&ev.client_id) {
        // status-v1 (#560): another agent's live status line — never a turn.
        skipped("status");
        return Ok(None);
    }
    let text = match std::str::from_utf8(plaintext) {
        Ok(text) if !text.trim().is_empty() => text.to_string(),
        _ => {
            skipped("non_utf8_or_empty");
            return Ok(None);
        }
    };
    if responder::actor_of(&sender_device) == agent.owner_actor() {
        if let Some((n, allow)) = responder::parse_approval_reply(&text) {
            let known = agent.resolve(n, allow).is_some();
            emit(&serde_json::json!({
                "event": "agent_approval_reply", "room": state.room, "seq": ev.seq, "n": n, "allow": allow, "known": known,
            }));
            return Ok(None);
        }
    }
    // `/stop` is a control, not a turn (Matrix parity): it acts on the turn
    // running now instead of waiting behind it in the queue.
    if responder::is_stop_command(&text) {
        let outcome = agent.stop(&state.room, ev.seq, &sender_device);
        emit(&serde_json::json!({
            "event": "agent_stop", "room": state.room, "seq": ev.seq, "from": sender_device, "outcome": format!("{outcome:?}"),
        }));
        return Ok(None);
    }
    offer_text(state, ev, &sender_device, text, agent, None)
}

/// The last step of a text turn, shared by the personal room and the group
/// room (#940): expand a reply quote, hand the text to the worker, log the
/// offer, and return the queue line the room should get.
fn offer_text(state: &mut RoomState, ev: &StoredRow, sender_device: &str, text: String, agent: &mut Responder, policy: Option<&str>) -> Result<Option<String>, BotError> {
    offer_text_with(state, ev, sender_device, text, agent, policy, None, false)
}

/// What a group-room turn carries in front of its message: the room note
/// (#940 D3), the room transcript without `exclude_seq` (#989), then the
/// moderator brief if any.
struct GroupContext {
    exclude_seq: i64,
    brief: Option<String>,
}

/// `offer_text` plus #989: `context` (the room note and the group-room
/// transcript, sized to what the message leaves of the prompt) goes in front
/// of the message after any reply quote was expanded, and `via_moderator`
/// marks a turn the bridge must run opinion-only. A personal room passes no
/// context and its text goes out as sent.
#[allow(clippy::too_many_arguments)]
fn offer_text_with(
    state: &mut RoomState, ev: &StoredRow, sender_device: &str, text: String, agent: &mut Responder,
    policy: Option<&str>, context: Option<GroupContext>, via_moderator: bool,
) -> Result<Option<String>, BotError> {
    // #728: a ReplyQuote v2 head (`> 이름 #seq: 요약`) becomes the whole
    // original when this room still holds it; otherwise the text as sent.
    let (text, reply_quote) = match reply_quote::expand(&text, &state.recent, responder::PROMPT_MAX_BYTES) {
        reply_quote::Expansion::NotReply => (text, serde_json::Value::Null),
        reply_quote::Expansion::Miss { seq } => (text, serde_json::json!({ "seq": seq, "outcome": "miss" })),
        reply_quote::Expansion::Hit { seq, text } => (text, serde_json::json!({ "seq": seq, "outcome": "expanded" })),
    };
    // The message is never what gets cut: the transcript takes what is left.
    let text = match context {
        Some(c) => debate::group_prompt(&state.room, &state.recent, c.exclude_seq, c.brief.as_deref(), &text, responder::PROMPT_MAX_BYTES),
        None => text,
    };
    let offer = agent.offer(Inbound { room: state.room.clone(), seq: ev.seq, sender_device: sender_device.to_string(), text, peer_depth: 0, via_moderator, attachment: None })?;
    let mut event = serde_json::json!({
        "event": "agent_offer", "room": state.room, "seq": ev.seq, "from": sender_device, "outcome": format!("{offer:?}"),
    });
    if !reply_quote.is_null() {
        event["reply_quote"] = reply_quote;
    }
    if let Some(policy) = policy {
        event["policy"] = serde_json::Value::from(policy);
    }
    emit(&event);
    Ok(queue_notice(&offer))
}

/// #940 / #790 group room, stage 1: only the owner actor's text that names
/// this agent becomes a turn. Approval replies are not taken here (D4 —
/// approvals stay in the personal room, and one "승인 n" would otherwise
/// reach every agent in the room), attachments wait for a later stage, and
/// `/stop` counts only when the same message names this agent. Bots never
/// reach this point (`route_to_agent` skipped them first).
fn route_mention(state: &mut RoomState, ev: &StoredRow, sender_device: &str, plaintext: &[u8], agent: &mut Responder, wake_words: &[String]) -> Result<Option<String>, BotError> {
    let skipped = |reason: &str| {
        emit(&serde_json::json!({
            "event": "agent_skipped", "room": state.room, "seq": ev.seq, "from": sender_device, "reason": reason, "policy": "mention",
        }));
    };
    if responder::actor_of(sender_device) != agent.owner_actor() {
        skipped("not_owner");
        return Ok(None);
    }
    if responder::is_attachment_client_id(&ev.client_id) {
        skipped("attachment");
        return Ok(None);
    }
    if responder::is_status_client_id(&ev.client_id) {
        skipped("status");
        return Ok(None);
    }
    let text = match std::str::from_utf8(plaintext) {
        Ok(text) if !text.trim().is_empty() => text.to_string(),
        _ => {
            skipped("non_utf8_or_empty");
            return Ok(None);
        }
    };
    if responder::parse_approval_reply(&text).is_some() {
        skipped("approval_not_here");
        return Ok(None);
    }
    let moderator = debate::moderator_for(state.state_path.as_deref());
    if !mention::is_mentioned(&text, wake_words) {
        // #989: in a moderated room the owner's nameless `/stop` stops the
        // whole discussion — every agent's running turn and the moderator's round.
        if moderator.is_some() && mention::has_stop_token(&text) {
            state.debate.cancel();
            let outcome = agent.stop(&state.room, ev.seq, sender_device);
            emit(&serde_json::json!({
                "event": "agent_stop", "room": state.room, "seq": ev.seq, "from": sender_device, "outcome": format!("{outcome:?}"), "policy": "room_stop",
            }));
            return Ok(None);
        }
        skipped("no_mention");
        return Ok(None);
    }
    if mention::has_stop_token(&text) {
        let outcome = agent.stop(&state.room, ev.seq, sender_device);
        emit(&serde_json::json!({
            "event": "agent_stop", "room": state.room, "seq": ev.seq, "from": sender_device, "outcome": format!("{outcome:?}"), "policy": "mention",
        }));
        return Ok(None);
    }
    let mut brief = None;
    if moderator.is_some() && moderator.as_deref() == Some(state.debate.own_actor.as_str()) {
        // The owner called the moderator: a new topic. Its first turn carries
        // the moderator brief (who it may call) after the fenced transcript.
        state.debate.new_topic();
        brief = debate::moderator_brief(&debate::roster_for(state.state_path.as_deref()), &state.debate.own_actor);
    }
    let context = Some(GroupContext { exclude_seq: ev.seq, brief });
    offer_text_with(state, ev, sender_device, text, agent, Some("mention"), context, false)
}

/// #989: a message from this group room's moderator bot. It becomes a turn
/// (run opinion-only by the bridge) only when it carries the round header the
/// moderator's bot stamped (`[mod:r<N>]`, N ≤ `MAX_ROUNDS`), names this agent,
/// and this room is still under its hourly cap. Everything else stays unread.
fn route_moderated(state: &mut RoomState, ev: &StoredRow, sender_device: &str, plaintext: &[u8], agent: &mut Responder) -> Result<Option<String>, BotError> {
    let room = state.room.clone();
    let skipped = |reason: &str| {
        emit(&serde_json::json!({
            "event": "agent_skipped", "room": room, "seq": ev.seq, "from": sender_device, "reason": reason, "policy": "moderator",
        }));
    };
    let wake_words = room_wake_words(state);
    if wake_words.is_empty() {
        skipped("not_group_room");
        return Ok(None);
    }
    let text = match std::str::from_utf8(plaintext) {
        Ok(text) if !text.trim().is_empty() => text,
        _ => {
            skipped("non_utf8_or_empty");
            return Ok(None);
        }
    };
    match debate::parse_header(text) {
        Some(debate::Header::Round(n)) if n <= debate::MAX_ROUNDS => {}
        Some(debate::Header::End) => {
            skipped("mod_end");
            return Ok(None);
        }
        Some(debate::Header::Round(_)) => {
            skipped("mod_round_cap");
            return Ok(None);
        }
        None => {
            skipped("mod_header");
            return Ok(None);
        }
    }
    let body = debate::strip_headers(text).to_string();
    if !mention::is_mentioned(&body, &wake_words) {
        skipped("no_mention");
        return Ok(None);
    }
    if !state.debate.admit(health::unix_now()) {
        skipped("moderator_rate");
        return Ok(None);
    }
    let context = Some(GroupContext { exclude_seq: ev.seq, brief: None });
    offer_text_with(state, ev, sender_device, format!("[사회자 질문]\n{body}"), agent, Some("moderator"), context, true)
}

/// #989: the moderator's own bot gives the moderator its next turn once the
/// agents it called have answered (or the round timed out). Opinion-only like
/// any moderator turn; the reply it produces is stamped by the post path.
fn moderator_turn(ctx: &Ctx, state: &mut RoomState, agent: &mut Responder, due: debate::Due) -> Result<(), BotError> {
    let mut text = debate::moderator_prompt(due);
    if let Some(context) = debate::context_for(&state.recent, 0, None, text.len(), responder::PROMPT_MAX_BYTES) {
        text = format!("{context}\n\n{text}");
    }
    let seq = state.cursor;
    let offer = agent.offer(Inbound { room: state.room.clone(), seq, sender_device: ctx.own.to_string(), text, peer_depth: 0, via_moderator: true, attachment: None })?;
    emit(&serde_json::json!({
        "event": "moderator_turn", "room": state.room, "seq": seq, "due": format!("{due:?}"), "outcome": format!("{offer:?}"),
    }));
    if let Some(line) = queue_notice(&offer) {
        post_queue_notice(ctx, state, &line);
    }
    Ok(())
}

/// #636: an attachment becomes a turn only with attachments on and only from
/// the owner actor (stage 1 decision); anything else keeps the #514 skip. The
/// descriptor is checked here (an invalid one is an unopenable message, never
/// text) and an oversize file is refused before anything is fetched.
fn route_attachment(state: &mut RoomState, ev: &StoredRow, sender_device: &str, plaintext: &[u8], agent: &mut Responder) -> Result<Option<String>, BotError> {
    let skipped = |reason: &str| {
        emit(&serde_json::json!({
            "event": "agent_skipped", "room": state.room, "seq": ev.seq, "from": sender_device, "reason": reason,
        }));
    };
    let Some(max_bytes) = agent.attachment_max_bytes() else {
        skipped("attachment");
        return Ok(None);
    };
    if responder::actor_of(sender_device) != agent.owner_actor() {
        skipped("attachment");
        return Ok(None);
    }
    let source = if ev.client_id.starts_with("file-v2-") {
        match attachment::parse_descriptor(plaintext) {
            Ok(descriptor) => attachment::Source::V2(descriptor),
            Err(_) => {
                skipped("attachment_invalid");
                return Ok(None);
            }
        }
    } else if plaintext.is_empty() {
        skipped("attachment_invalid");
        return Ok(None);
    } else {
        attachment::Source::V1(zeroize::Zeroizing::new(plaintext.to_vec()))
    };
    if source.size() > max_bytes {
        skipped("attachment_oversize");
        return Ok(Some(attachment::failure_text("oversize").to_string()));
    }
    let size = source.size();
    // Stage 2: held for the sender's next plain text (its caption) when the
    // window is on; `responder::offer` merges it.
    let offer = agent.hold_attachment(Inbound {
        room: state.room.clone(), seq: ev.seq, sender_device: sender_device.to_string(), text: String::new(), peer_depth: 0,
        via_moderator: false,
        attachment: Some(source),
    })?;
    emit(&serde_json::json!({
        "event": "agent_offer", "room": state.room, "seq": ev.seq, "from": sender_device, "outcome": format!("{offer:?}"),
        "attachment": {"size": size},
    }));
    Ok(queue_notice(&offer))
}

/// #636: the relay blob GET for attachment turns, run on the responder's
/// helper thread (its own `Client`: same base, same caller-auth source).
fn blob_fetcher(base: &str, access: &api::Access, device: &str) -> attachment::Fetcher {
    let (base, access, device) = (base.to_string(), access.clone(), device.to_string());
    std::sync::Arc::new(move |room: &str, blob: &str| {
        Client::with_access(&base, access.clone()).get_blob(room, &device, blob).map_err(|e| e.to_string())
    })
}

/// #761: the relay blob POST for outbound attachments, run on the
/// responder's helper thread (its own `Client`: same base, same caller auth).
fn blob_uploader(base: &str, access: &api::Access, device: &str) -> attachment_out::Uploader {
    let (base, access, device) = (base.to_string(), access.clone(), device.to_string());
    std::sync::Arc::new(move |room: &str, ciphertext: &[u8]| {
        Client::with_access(&base, access.clone()).post_blob(room, &device, ciphertext).map_err(|e| e.to_string())
    })
}

/// #761 journal (`agent_outbound` `kind=attachment`): the bot's own kind,
/// mime and size when known, the plaintext sha256 prefix and the outcome —
/// never the key, nonce, descriptor, blob id, path or name. `written =
/// false`: the port was gone, the bridge never got the answer.
pub(crate) fn emit_attachment_out(room: &str, info: Option<(&str, &str, u64)>, sha12: &str, outcome: Result<(), &str>, written: bool) {
    let mut event = serde_json::json!({
        "event": "agent_outbound", "room": room, "kind": "attachment", "sha256": sha12,
        "outcome": if outcome.is_ok() { "posted" } else { "refused" }, "answered": written,
    });
    if let Some((kind, mime, size)) = info {
        event["attachment"] = serde_json::json!({ "kind": kind, "mime": mime, "size": size });
    }
    if let Err(reason) = outcome {
        event["reason"] = reason.into();
    }
    emit(&event);
}

/// #636 journal: never the key, nonce or blob id — kind, size, sha256 prefix.
pub(crate) fn emit_attachment_ready(room: &str, seq: i64, spooled: &attachment::Spooled) {
    emit(&serde_json::json!({
        "event": "agent_attachment", "room": room, "seq": seq, "outcome": "ready",
        "kind": spooled.kind, "mime": spooled.mime, "size": spooled.size, "sha256": &spooled.sha256[..12],
    }));
}

pub(crate) fn emit_caption_merged(room: &str, attachment_seq: i64, caption_seq: i64) {
    emit(&serde_json::json!({ "event": "agent_caption", "room": room, "seq": attachment_seq, "caption_seq": caption_seq }));
}

/// #1207: a turn used up its `interim` or `status` cap; from here on such
/// lines go out at most every `then_every_secs` (0 = not at all).
pub(crate) fn emit_turn_cap_reached(room: &str, seq: i64, kind: &str, cap: usize, then_every_secs: u64) {
    emit(&serde_json::json!({ "event": "agent_turn_cap_reached", "room": room, "seq": seq, "kind": kind, "cap": cap, "then_every_secs": then_every_secs }));
}

/// #776: the unix-socket port to the responder dropped; the bot keeps
/// running and retries (`agent_responder_reconnected` or, when the window
/// runs out, `agent_worker_gone`). `queued` = messages waiting for the port.
pub(crate) fn emit_responder_lost(reason: &str, queued: usize) {
    emit(&serde_json::json!({ "event": "agent_responder_lost", "reason": reason, "queued": queued }));
}

/// #776 follow-up: the responder socket was missing at start (the bridge was
/// still coming up) and a later attempt connected. `attempts` counts all tries.
pub(crate) fn emit_responder_connect_retried(attempts: u32, after: Duration) {
    emit(&serde_json::json!({ "event": "agent_responder_connect_retried", "attempts": attempts, "after_ms": after.as_millis() as u64 }));
}

pub(crate) fn emit_responder_reconnected(attempts: u32, after: Duration, queued: usize) {
    emit(&serde_json::json!({ "event": "agent_responder_reconnected", "attempts": attempts, "after_ms": after.as_millis() as u64, "queued": queued }));
}

/// #703 journal: the sender's id and the outcome — never the notice text.
/// `written = false`: the port was gone, nobody got the answer.
pub(crate) fn emit_notice_answer(room: &str, id: &str, outcome: Result<i64, &str>, written: bool) {
    let mut event = match (outcome, written) {
        (Ok(seq), true) => serde_json::json!({ "event": "notice_acked", "seq": seq }),
        (Err(reason), true) => serde_json::json!({ "event": "notice_nacked", "reason": reason }),
        (Ok(seq), false) => serde_json::json!({ "event": "notice_answer_lost", "answer": "ack", "seq": seq }),
        (Err(reason), false) => serde_json::json!({ "event": "notice_answer_lost", "answer": "nack", "reason": reason }),
    };
    event["room"] = room.into();
    event["id"] = id.into();
    emit(&event);
}

/// #703: a notice `id` that is not `[A-Za-z0-9_.:-]{1,128}` — ignored (the
/// frame is handled as one without an id); logged by length only.
pub(crate) fn emit_notice_bad_id(room: &str, bytes: usize) {
    emit(&serde_json::json!({ "event": "notice_bad_id", "room": room, "bytes": bytes }));
}

pub(crate) fn emit_attachment_failed(room: &str, seq: i64, reason: &str) {
    emit(&serde_json::json!({ "event": "agent_attachment", "room": room, "seq": seq, "outcome": "failed", "reason": reason }));
}

/// Matrix parity (ccc-node `NOTICE_QUEUED` / `NOTICE_QUEUE_FULL`, same
/// wording): a message that arrives while a turn runs is told where it waits
/// — the running turn counts as 1, so the first one waiting is 2 — and one
/// the full queue refuses is told to try again. Nothing for a started turn
/// or a retired worker (that one already gets `WorkerGone`).
fn queue_notice(offer: &responder::Offer) -> Option<String> {
    responder::queue_line(offer)
}

/// Post one `queue_notice` line in the agent room the message came from.
/// The message itself is already safe in the responder queue, so a send that
/// fails is logged and the session goes on: a lost courtesy line must not
/// restart the bot (which would drop the in-memory queue it describes).
fn post_queue_notice(ctx: &Ctx, state: &mut RoomState, text: &str) {
    emit(&serde_json::json!({
        "event": "agent_outbound", "room": state.room, "kind": "queue_notice", "bytes": text.len(),
    }));
    if !state.joined || state.halted {
        emit(&serde_json::json!({ "event": "agent_outbound_dropped", "room": state.room, "reason": "not_joined_or_halted" }));
        return;
    }
    if let Err(err) = publish_echo(ctx, state, text.as_bytes(), 0, None) {
        emit(&serde_json::json!({
            "event": "agent_outbound_dropped", "room": state.room, "reason": "queue_notice_send_failed", "error": err.to_string(),
        }));
    }
}

/// #425: `<room>.peers` next to the room state — one actor per line (`#`
/// comments, blanks ignored). Missing file = no peers (bot output unread).
/// Read on every peer message so an operator edit takes effect at once.
fn room_peers(state: &RoomState) -> Vec<String> {
    let Some(path) = state.state_path.as_ref().map(|p| p.with_extension("peers")) else { return Vec::new() };
    std::fs::read_to_string(path)
        .map(|raw| raw.lines().map(str::trim).filter(|l| !l.is_empty() && !l.starts_with('#') && api::is_identifier(l)).map(String::from).collect())
        .unwrap_or_default()
}

/// #940 / #790: `<room>.wake` next to the room state — this agent's call
/// words for a group room (`mention::parse_wake_words`). Missing file or no
/// valid word = the room keeps the personal-room behaviour. Read on every
/// message, like `.peers`, so an operator edit takes effect at once.
fn room_wake_words(state: &RoomState) -> Vec<String> {
    let Some(path) = state.state_path.as_ref().map(|p| p.with_extension("wake")) else { return Vec::new() };
    std::fs::read_to_string(path).map(|raw| mention::parse_wake_words(&raw)).unwrap_or_default()
}

/// #425 (owner decision ④-A): a bot message in the alert room becomes a turn
/// only when its actor is listed in `<room>.peers`, its alert header names
/// that same actor at depth < `PEER_DEPTH_MAX`, and the room's per-minute
/// peer cap has room. The turn is read-only: everything it produces is
/// `Suppressed` (no reply, approvals denied), so bots never answer bots.
fn route_peer(state: &mut RoomState, ev: &StoredRow, sender: &[u8], plaintext: &[u8], agent: &mut Responder) -> Result<(), BotError> {
    let sender_device = String::from_utf8_lossy(sender).into_owned();
    let actor = responder::actor_of(&sender_device).to_string();
    let skipped = |reason: &str| {
        emit(&serde_json::json!({
            "event": "peer_skipped", "room": state.room, "seq": ev.seq, "from": sender_device, "reason": reason,
        }));
    };
    if !room_peers(state).iter().any(|p| *p == actor) {
        skipped("not_a_peer");
        return Ok(());
    }
    let Ok(text) = std::str::from_utf8(plaintext) else {
        skipped("non_utf8");
        return Ok(());
    };
    let depth = match responder::parse_alert_header(text) {
        Some((claimed, depth, _)) if claimed == actor => depth,
        Some(_) => {
            skipped("header_actor_mismatch");
            return Ok(());
        }
        None => {
            skipped("no_alert_header");
            return Ok(());
        }
    };
    if depth >= responder::PEER_DEPTH_MAX {
        skipped("depth");
        return Ok(());
    }
    if !agent.admit_peer(&state.room) {
        skipped("rate");
        return Ok(());
    }
    let offer = agent.offer(Inbound { room: state.room.clone(), seq: ev.seq, sender_device: sender_device.clone(), text: text.to_string(), peer_depth: depth, via_moderator: false, attachment: None })?;
    emit(&serde_json::json!({
        "event": "peer_offer", "room": state.room, "seq": ev.seq, "from": sender_device, "depth": depth, "outcome": format!("{offer:?}"),
    }));
    Ok(())
}

/// `<something>-echo-<digits>`: the dedup key shape every bot echo carries.
fn is_echo_client_id(client_id: &str) -> bool {
    match client_id.rsplit_once("-echo-") {
        Some((prefix, digits)) => !prefix.is_empty() && !digits.is_empty() && digits.bytes().all(|b| b.is_ascii_digit()),
        None => false,
    }
}

/// One room of this bot as a `room::SendHost` (#366 2c): the dedup key is
/// `<device>-echo-<n>` from the persisted counter, `persist` is the state-file
/// flush, `post` is the relay client.
struct BotSender<'s, 'c> {
    ctx: &'s Ctx<'c>,
    state: &'s mut RoomState,
}

impl room::RoomAccess for BotSender<'_, '_> {
    type Group<'g> = Bound<'g> where Self: 'g;
    fn sync(&mut self) -> &mut RoomSync { &mut self.state.sync }
    fn group(&mut self) -> Bound<'_> { bound(self.ctx, self.state) }
}

impl room::SendHost for BotSender<'_, '_> {
    fn reserve_client_id(&mut self) -> String {
        self.state.echoes += 1;
        format!("{}-echo-{}", self.ctx.own, self.state.echoes)
    }
    fn persist(&mut self) -> Result<(), BotError> { flush(self.ctx, self.state) }
    fn post(&mut self, room: &str, post: &EventPost<'_>) -> Result<api::EventResponse, BotError> {
        post_application(self.ctx, room, post)
    }
}

/// Encrypt and POST one reply (host-core `room::send_application`, #366 2c):
/// the ratchet step and the echo counter reach disk before the ciphertext
/// leaves (review 2 B-H2). A 409 cas_mismatch queues the plaintext for the
/// next poll (replayed once at the fresh epoch); a 409 client_id_reuse means an
/// earlier incarnation already delivered it.
///
/// #703 `notice`: the id of the responder notice this text is (`None` for
/// anything else). It rides along into the replay queue on a conflict, so
/// the replay that finally posts it can still answer the sender.
fn publish_echo(ctx: &Ctx, state: &mut RoomState, plaintext: &[u8], attempts: u32, notice: Option<&str>) -> Result<Posted, BotError> {
    let before = state.diverged.clone();
    let outcome = room::send_application(&mut BotSender { ctx, state }, ctx.own, plaintext);
    note_divergence(ctx.own, state, &before);
    Ok(match outcome? {
        SendOutcome::Sent { client_id, response } => {
            // #728: the bot's own replies can be quoted too (relay ack seq).
            if state.mode == Mode::Agent {
                if let Ok(text) = std::str::from_utf8(plaintext) {
                    state.recent.record(response.seq, ctx.own, text);
                }
            }
            emit(&serde_json::json!({
                "event": "echo", "room": state.room, "bytes": plaintext.len(),
                "seq": response.seq, "epoch": response.epoch, "client_id": client_id, "duplicate": response.duplicate,
            }));
            Posted::Seq(response.seq)
        }
        SendOutcome::Conflict { client_id, error } => {
            state.retry.push_back((plaintext.to_vec(), attempts + 1, notice.map(str::to_string)));
            emit(&serde_json::json!({
                "event": "echo_conflict", "room": state.room, "client_id": client_id,
                "attempt": attempts + 1, "error": error.to_string(),
            }));
            Posted::Queued
        }
        SendOutcome::AlreadyDelivered { client_id, error } => {
            emit(&serde_json::json!({
                "event": "echo_client_id_reuse", "room": state.room, "client_id": client_id,
                "error": error.to_string(),
            }));
            Posted::Reused
        }
    })
}

/// What one `publish_echo` did with the text (#703: how a notice with an id
/// is answered).
#[derive(Debug, PartialEq, Eq)]
enum Posted {
    /// Stored at this relay seq (for a byte-equal replay: the original's).
    Seq(i64),
    /// 409 cas_mismatch: queued for the next poll's replay (`after_page`).
    Queued,
    /// 409 client_id_reuse: the dedup key was spent by an earlier
    /// incarnation, so this text was not stored under it; not replayed.
    Reused,
}

impl Posted {
    /// #703: the notice answer this outcome settles, or `None` while the
    /// text waits in the replay queue.
    fn notice_outcome(&self) -> Option<Result<i64, &'static str>> {
        match self {
            Posted::Seq(seq) => Some(Ok(*seq)),
            Posted::Queued => None,
            Posted::Reused => Some(Err("client_id_reuse")),
        }
    }
}

/// #703: tell the sender of a notice with an id what became of it (no-op
/// without an id or a responder).
fn answer_notice(agent: Option<&mut Responder>, room: &str, id: Option<&str>, outcome: Result<i64, &'static str>) {
    if let (Some(agent), Some(id)) = (agent, id) {
        agent.answer_notice(room, id, outcome);
    }
}

fn report_dropped(state: &RoomState, plaintext: &[u8], err: BotError) -> BotError {
    emit(&serde_json::json!({
        "event": "echo_dropped", "room": state.room, "bytes": plaintext.len(), "error": err.to_string(),
    }));
    err
}

/// status-v1 (#560): the bot's room as a `room::SendHost` whose dedup key is a
/// fresh `status-<uuid>` instead of the echo counter — the apps classify the
/// message by that prefix (transient bubble) and the relay sends no push for
/// it. The echo counter is untouched, so replies keep their `<device>-echo-<n>`.
struct StatusSender<'s, 'c> {
    ctx: &'s Ctx<'c>,
    state: &'s mut RoomState,
}

impl room::RoomAccess for StatusSender<'_, '_> {
    type Group<'g> = Bound<'g> where Self: 'g;
    fn sync(&mut self) -> &mut RoomSync { &mut self.state.sync }
    fn group(&mut self) -> Bound<'_> { bound(self.ctx, self.state) }
}

impl room::SendHost for StatusSender<'_, '_> {
    fn reserve_client_id(&mut self) -> String { status_client_id() }
    fn persist(&mut self) -> Result<(), BotError> { flush(self.ctx, self.state) }
    fn post(&mut self, room: &str, post: &EventPost<'_>) -> Result<api::EventResponse, BotError> {
        post_application(self.ctx, room, post)
    }
}

/// POST one encrypted application event (echo, reply, status line). A fresh
/// row makes the relay drop this device's typing signal in the room
/// (server.go `s.typing.clear` after storeEvent, #562) — the typing keepalive
/// learns it here and re-arms on its next round if the turn goes on.
fn post_application(ctx: &Ctx, room: &str, post: &EventPost<'_>) -> Result<api::EventResponse, BotError> {
    let response = post_event_retrying(ctx, room, post, SEND_RETRIES)?;
    if !response.duplicate {
        if let Some(typing) = ctx.typing {
            typing.note_post(room);
        }
    }
    Ok(response)
}

/// Transient-failure retries for one application POST: `relay_backoff`
/// 0.5 s … 30 s, so seven retries wait ~61 s in total — long enough to
/// ride out a relay restart (a binary swap is ~1 s, a swap whose health
/// probe fails restarts twice within ~30 s).
const SEND_RETRIES: u32 = 7;

/// POST one application event, waiting out a relay that is restarting.
///
/// A connection reset/refused or a gateway 502–504 while the relay restarts
/// used to end the whole session mid-turn: the restart then posted
/// `⚠️ 요청(#n)을 끝까지 확인하지 못했습니다(restart)` and the worker's reply was
/// lost. The ciphertext, epoch and client_id were fixed and persisted before
/// the first attempt (host-core `send_application`), so the retry re-sends
/// the *same* bytes under the *same* dedup key: if the first attempt did land
/// before the reset, the relay answers the byte-equal replay as a 200
/// duplicate (store.go K4, ahead of CAS) and nothing is posted twice.
/// Non-transient errors (409 cas_mismatch / client_id_reuse, 4xx policy) are
/// returned at once, as before; after `retries` the last transient error is
/// returned and the session ends as before (fail closed).
fn post_event_retrying(ctx: &Ctx, room: &str, post: &EventPost<'_>, retries: u32) -> Result<api::EventResponse, BotError> {
    let mut attempt = 0u32;
    loop {
        match ctx.client.post_event(room, post) {
            Err(err) if is_transient(&err) && attempt < retries => {
                attempt += 1;
                let wait = relay_backoff(attempt);
                emit(&serde_json::json!({
                    "event": "send_retry", "room": room, "client_id": post.client_id, "attempt": attempt,
                    "wait_ms": wait.as_millis() as u64, "error": err.to_string(),
                }));
                std::thread::sleep(wait);
            }
            other => return other,
        }
    }
}

/// `status-<uuid v4 shape, lowercase>` from the OS random source; on a host
/// without `/dev/urandom` the fallback mixes the clock and a process counter
/// (uniqueness per (room, device) is all the relay's dedup key needs).
fn status_client_id() -> String {
    uuid_client_id("status")
}

/// `<prefix>-<uuid v4 shape, lowercase>` (status-v1 `status-…`, FILE-V2 §1
/// `file-v2-…`).
fn uuid_client_id(prefix: &str) -> String {
    let mut bytes = [0u8; 16];
    let filled = std::fs::File::open("/dev/urandom")
        .and_then(|mut f| { use std::io::Read; f.read_exact(&mut bytes) })
        .is_ok();
    if !filled {
        use std::sync::atomic::{AtomicU64, Ordering};
        static COUNTER: AtomicU64 = AtomicU64::new(0);
        let nanos = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_nanos() as u64).unwrap_or(0);
        let n = COUNTER.fetch_add(1, Ordering::Relaxed);
        bytes[..8].copy_from_slice(&nanos.to_le_bytes());
        bytes[8..].copy_from_slice(&n.to_le_bytes());
    }
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    let hex: String = bytes.iter().map(|b| format!("{b:02x}")).collect();
    format!("{prefix}-{}-{}-{}-{}-{}", &hex[0..8], &hex[8..12], &hex[12..16], &hex[16..20], &hex[20..32])
}

/// #761: the bot's room as a `room::SendHost` for a file-v2 descriptor —
/// FILE-V2 §1 `client_id = file-v2-<uuid>` (the apps then read the plaintext
/// as a descriptor, never as text). The echo counter is untouched.
struct FileSender<'s, 'c> {
    ctx: &'s Ctx<'c>,
    state: &'s mut RoomState,
}

impl room::RoomAccess for FileSender<'_, '_> {
    type Group<'g> = Bound<'g> where Self: 'g;
    fn sync(&mut self) -> &mut RoomSync { &mut self.state.sync }
    fn group(&mut self) -> Bound<'_> { bound(self.ctx, self.state) }
}

impl room::SendHost for FileSender<'_, '_> {
    fn reserve_client_id(&mut self) -> String { uuid_client_id("file-v2") }
    fn persist(&mut self) -> Result<(), BotError> { flush(self.ctx, self.state) }
    fn post(&mut self, room: &str, post: &EventPost<'_>) -> Result<api::EventResponse, BotError> {
        post_application(self.ctx, room, post)
    }
}

/// #761: post one outbound attachment's descriptor (FILE-V2 §3 step 3; the
/// blob is already uploaded) to the turn's agent room and tell the responder
/// how it went. Not joined / halted / no agent room → `post` refusal. A 409
/// cas_mismatch goes back to the responder, which offers it again on the next
/// pump (after this poll's GET applied the commit) — `Ok(true)`, so the
/// caller makes sure that GET happens (#755). Any other relay error ends the
/// session, as for a reply (fail closed).
fn post_attachment(ctx: &Ctx, rooms: &mut [RoomState], multi: bool, item_room: &str, post: responder::OutPost, agent: &mut Responder) -> Result<bool, BotError> {
    let main = if !multi || item_room.is_empty() {
        rooms.iter_mut().find(|r| r.mode == Mode::Agent)
    } else {
        rooms.iter_mut().find(|r| r.room == item_room && r.mode == Mode::Agent)
    };
    let Some(main) = main.filter(|r| r.joined && !r.halted) else {
        emit(&serde_json::json!({ "event": "agent_outbound_dropped", "room": item_room, "reason": "attachment_no_room" }));
        agent.attachment_posted(post, Err("post"));
        return Ok(false);
    };
    let outcome = room::send_application(&mut FileSender { ctx, state: main }, ctx.own, &post.descriptor);
    match outcome {
        Ok(SendOutcome::Sent { client_id, response }) => {
            emit(&serde_json::json!({
                "event": "attachment_posted", "room": main.room, "seq": response.seq, "epoch": response.epoch,
                "client_id": client_id, "duplicate": response.duplicate,
            }));
            agent.attachment_posted(post, Ok(response.seq));
        }
        Ok(SendOutcome::Conflict { client_id, error }) => {
            emit(&serde_json::json!({ "event": "attachment_conflict", "room": main.room, "client_id": client_id, "error": error.to_string() }));
            agent.attachment_conflict(post);
            return Ok(true);
        }
        Ok(SendOutcome::AlreadyDelivered { client_id, error }) => {
            // A fresh uuid is never reused; refuse rather than guess.
            emit(&serde_json::json!({ "event": "attachment_dropped", "room": main.room, "client_id": client_id, "error": error.to_string() }));
            agent.attachment_posted(post, Err("post"));
        }
        Err(err) => {
            emit(&serde_json::json!({ "event": "attachment_dropped", "room": main.room, "error": err.to_string() }));
            agent.attachment_posted(post, Err("post"));
            return Err(err);
        }
    }
    Ok(false)
}

/// Encrypt and POST one status line (status-v1, #560) — `publish_echo` with a
/// `status-<uuid>` dedup key and **no retry**: a 409 cas_mismatch means the
/// epoch moved under it, and by the time a retry could run the line is stale
/// (the next heartbeat replaces it anyway). Logged, never requeued.
fn publish_status(ctx: &Ctx, state: &mut RoomState, plaintext: &[u8]) -> Result<(), BotError> {
    let outcome = room::send_application(&mut StatusSender { ctx, state }, ctx.own, plaintext)?;
    match outcome {
        SendOutcome::Sent { client_id, response } => emit(&serde_json::json!({
            "event": "status_posted", "room": state.room, "bytes": plaintext.len(),
            "seq": response.seq, "epoch": response.epoch, "client_id": client_id, "duplicate": response.duplicate,
        })),
        SendOutcome::Conflict { client_id, error } => emit(&serde_json::json!({
            "event": "status_dropped", "room": state.room, "client_id": client_id, "reason": "cas_mismatch", "error": error.to_string(),
        })),
        SendOutcome::AlreadyDelivered { client_id, error } => emit(&serde_json::json!({
            "event": "status_dropped", "room": state.room, "client_id": client_id, "reason": "client_id_reuse", "error": error.to_string(),
        })),
    }
    Ok(())
}

// ---- typing keepalive (#562 bot side) ----
//
// The Telegram `sendChatAction(typing)` / Matrix `m.typing` pattern: while a
// turn produces a reply for room R the poll loop keeps the relay's memory-only
// typing signal fresh, so the family's apps show 「공명이 타닥타닥…」. Relay
// contract (server typing.go): `POST /v2/rooms/{room}/typing {device, clear}`
// → 204, members only, TTL `policy.TypingTTLSeconds` (6 s), a refresh younger
// than 1 s is ignored, and any fresh application event of this device clears
// the signal (so a status line, interim or reply ends it until the next set).

/// Re-send interval while a turn produces: under the relay's 6 s TTL so the
/// indicator never lapses between two sets, far above its 1 s refresh floor.
const TYPING_REFRESH: Duration = Duration::from_secs(4);
/// Transient failures in a row after which a turn's keepalive goes quiet.
const TYPING_MAX_FAILURES: u32 = 3;
/// Typing is a 6 s hint: a stuck relay may cost the poll loop at most this
/// much per call (host-core's default read timeout is 120 s).
const TYPING_CONNECT_TIMEOUT: Duration = Duration::from_secs(2);
const TYPING_READ_TIMEOUT: Duration = Duration::from_secs(3);

/// host-core's HTTP client with the typing timeouts.
struct TypingTransport;

impl api::Transport for TypingTransport {
    fn send(
        &self, base: &str, method: &str, path_qs: &str, body: Option<&[u8]>, extra_headers: &[(&str, &str)],
    ) -> api::Result<native_mls_host::http::Response> {
        Ok(native_mls_host::http::request_with_timeouts(
            base, method, path_qs, body, extra_headers, TYPING_CONNECT_TIMEOUT, TYPING_READ_TIMEOUT,
        )?)
    }
}

/// The relay's typing route: a host-core `Client` of its own, because typing
/// needs [`TypingTransport`]'s timeouts.
struct TypingRoute {
    client: Client,
    /// Rooms this device posted a fresh application event to since the last
    /// keepalive round: the relay already dropped the typing signal there.
    posted: std::cell::RefCell<Vec<String>>,
}

impl TypingRoute {
    fn new(base: &str, access: api::Access) -> Self {
        TypingRoute { client: Client::with_transport(base, access, Box::new(TypingTransport)), posted: Default::default() }
    }

    fn note_post(&self, room: &str) {
        let mut posted = self.posted.borrow_mut();
        if !posted.iter().any(|r| r == room) {
            posted.push(room.to_string());
        }
    }

    fn take_posted(&self) -> Vec<String> {
        std::mem::take(&mut *self.posted.borrow_mut())
    }
}

/// What one keepalive round does, in order.
#[derive(Debug, Clone, PartialEq, Eq)]
enum TypingStep {
    /// A turn began producing in `room` (`typing_started`).
    Start { room: String, seq: i64 },
    /// `POST /typing {clear:false}`.
    Set { room: String },
    /// The turn stopped producing (`typing_stopped`). `clear`: the relay may
    /// still hold the signal (no post of ours dropped it) → `{clear:true}`.
    Stop { room: String, seq: i64, reason: &'static str, clear: bool, sent: u32, failed: u32 },
}

#[derive(Debug)]
struct TypingTurn {
    room: String,
    seq: i64,
    /// When the last set went out; `None` = due now.
    last_set: Option<Instant>,
    /// A set was accepted and no post of ours has dropped it since.
    armed: bool,
    sent: u32,
    failed: u32,
    failed_in_row: u32,
    /// Gave up for the rest of this turn (a refusal, or too many failures).
    muted: bool,
}

/// The keepalive scheduler: pure state, driven once per poll round by
/// `typing_round` with the turn that should be typing (`Responder::typing_turn`
/// resolved to a room) and the clock. One turn at a time, like the responder.
#[derive(Debug, Default)]
struct TypingKeepalive {
    turn: Option<TypingTurn>,
}

impl TypingKeepalive {
    fn room(&self) -> Option<&str> {
        self.turn.as_ref().map(|t| t.room.as_str())
    }

    /// `want`: `(room, seq)` of the turn producing a reply now, `None` when
    /// nobody should type (`reason` says why the current one stopped).
    /// `posted`: rooms where a post of ours just dropped the relay's signal.
    fn tick(&mut self, want: Option<(&str, i64)>, reason: &'static str, posted: &[String], now: Instant) -> Vec<TypingStep> {
        let mut steps = Vec::new();
        if let Some(turn) = self.turn.as_mut() {
            if posted.iter().any(|r| *r == turn.room) {
                turn.armed = false;
                turn.last_set = None;
            }
        }
        let same = match (&self.turn, want) {
            (Some(t), Some((room, seq))) => t.room == room && t.seq == seq,
            (None, None) => true,
            _ => false,
        };
        if !same {
            if let Some(t) = self.turn.take() {
                steps.push(TypingStep::Stop { room: t.room, seq: t.seq, reason, clear: t.armed, sent: t.sent, failed: t.failed });
            }
            if let Some((room, seq)) = want {
                self.turn = Some(TypingTurn {
                    room: room.to_string(), seq, last_set: None, armed: false, sent: 0, failed: 0, failed_in_row: 0, muted: false,
                });
                steps.push(TypingStep::Start { room: room.to_string(), seq });
            }
        }
        if let Some(t) = self.turn.as_mut() {
            if !t.muted && t.last_set.is_none_or(|at| now.saturating_duration_since(at) >= TYPING_REFRESH) {
                t.last_set = Some(now);
                steps.push(TypingStep::Set { room: t.room.clone() });
            }
        }
        steps
    }

    /// The outcome of the `Set` just sent. A refusal (anything but a
    /// transient relay error: 404 not a member / no route on an old relay,
    /// 403, 401 …) or `TYPING_MAX_FAILURES` transient ones in a row mute the
    /// rest of the turn — no retry storm. `true` = the turn's first failure,
    /// the one line worth logging.
    fn record(&mut self, outcome: Result<(), &BotError>) -> bool {
        let Some(t) = self.turn.as_mut() else { return false };
        match outcome {
            Ok(()) => {
                t.armed = true;
                t.sent += 1;
                t.failed_in_row = 0;
                false
            }
            Err(err) => {
                t.failed += 1;
                t.failed_in_row += 1;
                if !is_transient(err) || t.failed_in_row >= TYPING_MAX_FAILURES {
                    t.muted = true;
                }
                t.failed == 1
            }
        }
    }
}

/// The room a turn's typing signal belongs to — the room its reply goes to
/// (`target_room`'s rule), only while that room is joined, open and still in
/// agent mode.
fn typing_want<'r>(rooms: &'r [RoomState], responder: &'r Responder) -> Result<(&'r str, i64), &'static str> {
    let (room, seq) = responder.typing_turn()?;
    let target = if !responder.room_frames() || room.is_empty() {
        rooms.iter().find(|r| r.mode == Mode::Agent)
    } else {
        rooms.iter().find(|r| r.room == room && r.mode == Mode::Agent)
    };
    match target {
        Some(r) if r.joined && !r.halted => Ok((r.room.as_str(), seq)),
        _ => Err("room_unavailable"),
    }
}

/// The kind of a turn-ending item, as a `typing_stopped` reason.
fn typing_end_kind(item: &Outbound) -> Option<&'static str> {
    match item {
        Outbound::Reply { .. } => Some("reply"),
        Outbound::Uncertain { .. } => Some("uncertain"),
        Outbound::Stopped { .. } => Some("stopped"),
        _ => None,
    }
}

/// One keepalive round: run the scheduler and send what it asks. Every
/// relay answer is best-effort — logged once per turn (`typing_failed`, the
/// error code only, never text), never fatal, never retried early.
/// `ended`: this round posted the current turn's reply/uncertain/stopped line.
fn typing_round(ctx: &Ctx, keepalive: &mut TypingKeepalive, want: Result<(&str, i64), &'static str>, ended: Option<&'static str>, now: Instant) {
    let Some(route) = ctx.typing else { return };
    let posted = route.take_posted();
    let reason = ended.unwrap_or(match want {
        Err(why) if why != "idle" => why,
        _ => "turn_end",
    });
    for step in keepalive.tick(want.ok(), reason, &posted, now) {
        match step {
            TypingStep::Start { room, seq } => emit(&serde_json::json!({ "event": "typing_started", "room": room, "seq": seq })),
            TypingStep::Set { room } => {
                let outcome = route.client.post_typing(&room, ctx.own, false);
                if keepalive.record(outcome.as_ref().map(|_| ())) {
                    if let Err(err) = &outcome {
                        emit(&serde_json::json!({ "event": "typing_failed", "room": room, "error": err.to_string() }));
                    }
                }
            }
            TypingStep::Stop { room, seq, reason, clear, sent, failed } => {
                // Best-effort: a lost clear lapses on the relay's TTL anyway.
                let cleared = clear && route.client.post_typing(&room, ctx.own, true).is_ok();
                emit(&serde_json::json!({
                    "event": "typing_stopped", "room": room, "seq": seq, "reason": reason, "sent": sent, "failed": failed, "cleared": cleared,
                }));
            }
        }
    }
}


// ---- #372 P2: own commits, identity file, steward (multi-room + command queue) ----

/// The relay echoed a commit this device POSTed: merge it, move the epoch,
/// and (for an invite) send the Welcome to its targets at the new epoch.
fn own_commit_echo(ctx: &Ctx, state: &mut RoomState, ev: &StoredRow, pending: PendingCommit) -> Result<(), BotError> {
    // #1047 A: seq 0 = a restart cut the POST's answer off; the first own
    // commit past the persisted cursor is the one the group holds pending.
    if ev.seq != pending.seq && !(pending.seq == 0 && state.device.has_pending()) {
        // Not the commit we are waiting for (a duplicate-detected replay or an
        // older own commit): keep waiting.
        state.pending = Some(pending);
        return Ok(());
    }
    match guarded(&mut state.device, ctx.own, |d| d.merge_pending().map_err(drop))? {
        Ok(()) => {}
        Err(()) => {
            emit(&serde_json::json!({ "event": "own_commit_merge_rejected", "room": state.room, "seq": ev.seq }));
            state.dirty = true;   // #1047 A: the dropped pending commit leaves the state file too
            return Ok(());
        }
    }
    state.epoch = ev.epoch + 1;
    state.dirty = true;
    emit(&serde_json::json!({ "event": "own_commit_merged", "room": state.room, "seq": ev.seq, "epoch": state.epoch }));
    // The merged group state must be on disk before any Welcome derived from
    // it reaches a peer (same rule as echo encrypts) — and, until it is
    // posted, the Welcome with it (#1047 A: `after_page` sends it after a
    // restart in between).
    if pending.welcome.is_some() {
        state.pending = Some(PendingCommit { seq: ev.seq, ..pending });
    }
    flush(ctx, state)?;
    send_welcome(ctx, state, ev.seq);
    Ok(())
}

/// Post a merged invite's Welcome (`state.pending`) to its targets at the
/// current epoch and forget it — sent or failed (logged, as before #1047 A).
/// The client id is the commit's seq, so a repeat after a restart is the
/// relay's duplicate, not a second Welcome.
fn send_welcome(ctx: &Ctx, state: &mut RoomState, seq: i64) {
    let Some(pending) = state.pending.take() else { return };
    state.dirty = true;
    let Some(welcome) = pending.welcome else { return };
    let client_id = format!("{}-welcome-{}", ctx.own, seq);
    let post = EventPost {
        device: ctx.own, client_id: &client_id, kind: "welcome", epoch: state.epoch, revision: None,
        group_id: &state.room, targets: pending.targets.clone(), members: Vec::new(), bytes: welcome,
    };
    match ctx.client.post_event(&state.room, &post) {
        Ok(resp) => emit(&serde_json::json!({
            "event": "welcome_sent", "room": state.room, "seq": resp.seq, "targets": pending.targets, "epoch": state.epoch,
        })),
        Err(err) => emit(&serde_json::json!({
            "event": "welcome_failed", "room": state.room, "targets": pending.targets, "error": err.to_string(),
        })),
    }
}

/// On-disk envelope around `Device::export_identity` (signer only, no group).
#[derive(serde::Serialize, serde::Deserialize)]
struct IdentityEnvelope {
    version: u32,
    device: String,
    identity: serde_json::Value,
}
const IDENTITY_VERSION: u32 = 1;

fn write_identity(path: &Path, device: &str, dev: &Device) -> Result<(), BotError> {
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
fn load_identity(path: &Path, device: &str) -> Result<Device, BotError> {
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
    /// #755: see [`Options::relay_watch`].
    pub relay_watch: bool,
    /// #1094: `--archive-dir` + `--archive-recipient-file`. Set = this steward
    /// joins rooms in `archive` mode; unset = no room may be in that mode.
    pub archive: Option<crate::archive::Archive>,
}

pub struct Steward {
    device: String,
    rooms_dir: PathBuf,
    identity_file: PathBuf,
    /// #423: the responder speaks room frames, so any number of rooms may be
    /// in `agent` mode. Off = at most one (the single-room wire).
    multi_agent: bool,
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
fn forget_closed_rooms(dir: &Path, own: &str, rooms: &mut Vec<RoomState>, closed: &[String]) {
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
fn rooms_on_disk(dir: &Path) -> Result<Vec<String>, BotError> {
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

fn load_room(dir: &Path, room: &str, device: &str) -> Result<RoomState, BotError> {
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
    fn serve_one(&self, ctx: &Ctx, rooms: &mut Vec<RoomState>) -> Result<bool, BotError> {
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

    fn execute(&self, ctx: &Ctx, rooms: &mut Vec<RoomState>, cmd: &Command) -> Result<serde_json::Value, BotError> {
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

// ---- output ----

fn emit(value: &serde_json::Value) {
    let mut out = std::io::stdout().lock();
    let _ = serde_json::to_writer(&mut out, value);
    let _ = out.write_all(b"\n");
    let _ = out.flush();
}

/// The last status line printed, and when.
#[derive(Default)]
struct StatusLine(Option<(serde_json::Value, Instant)>);

impl StatusLine {
    /// `line` if it should be printed now: at once when it says something new,
    /// otherwise every [`STATUS_REPEAT`] (still alive, still the same).
    fn due(&mut self, line: serde_json::Value, now: Instant) -> Option<&serde_json::Value> {
        if let Some((last, at)) = &self.0 {
            if *last == line && now.duration_since(*at) < STATUS_REPEAT { return None; }
        }
        Some(&self.0.insert((line, now)).0)
    }
}

fn status(rooms: &[RoomState], relay_watch: watch::Mode) -> serde_json::Value {
    let rooms: Vec<_> = rooms
        .iter()
        .map(|state| {
            serde_json::json!({
                "room": state.room, "joined": state.joined, "echoes": state.echoes,
                "cursor": state.cursor, "epoch": state.epoch, "acked": state.ack_sent,
                "halted": state.halted, "relay_missing": state.relay_missing, "relay_diverged": health::diverged_json(&state.diverged),
                "mode": state.mode.name(), "pending": state.pending.is_some(),
            })
        })
        .collect();
    // #423 (④ input): one GET per room per full round — the polling cost grows
    // with the room count, so say it. #755: `relay_watch` = `watch` while the
    // relay watch stands in for those reads (a full round is then the 60 s
    // safety net), `poll` while every round is a full one, `starting` until
    // the first watch answers.
    serde_json::json!({ "event": "status", "rooms": rooms, "polls_per_round": rooms.len(), "relay_watch": relay_watch.label() })
}

fn hex(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for byte in bytes { out.push_str(&format!("{byte:02x}")); }
    out
}

/// Keep `b64` linked: the wire module owns it; this module reads none of its
/// output today. (The relay's base64-string bytes arrive decoded via serde.)
#[cfg(test)]
mod tests;
