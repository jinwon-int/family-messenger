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
        decrypt_frame(self.dev, self.room.ok_or(())?, ciphertext)
    }
    /// AAD client_id = the device identity (review H1); the relay's dedup key
    /// (`<device>-echo-<n>`) is a separate POST field.
    fn encrypt(&mut self, plaintext: &[u8]) -> Result<Vec<u8>, ()> {
        encrypt_frame(self.dev, self.room.ok_or(())?, self.own, plaintext)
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

/// `POST /v2/rooms/{room}/typing` body — typing.go `typingPost`, the same
/// `{device, clear}` the web client (`room.js` `typing()`) sends.
#[derive(serde::Serialize)]
struct TypingPost<'a> {
    device: &'a str,
    clear: bool,
}

/// The relay's typing route. host-core's `Client` has no typing call (and
/// its request helper is private), so the bot speaks this one route itself
/// over the same HTTP client and the same CF Access header as every other
/// request.
struct TypingRoute {
    base: String,
    access: api::Access,
    /// Rooms this device posted a fresh application event to since the last
    /// keepalive round: the relay already dropped the typing signal there.
    posted: std::cell::RefCell<Vec<String>>,
}

impl TypingRoute {
    fn new(base: &str, access: api::Access) -> Self {
        TypingRoute { base: base.trim_end_matches('/').to_string(), access, posted: Default::default() }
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

    /// One `POST /typing` as `device`; `clear` drops the signal instead of
    /// (re)arming it. Errors come back like host-core's envelope.
    fn post(&self, room: &str, device: &str, clear: bool) -> Result<(), BotError> {
        let token = access_token(&self.access)?;
        let mut headers: Vec<(&str, &str)> = Vec::new();
        if let Some(token) = token.as_deref() {
            headers.push(("Cf-Access-Jwt-Assertion", token));
        }
        let body = serde_json::to_vec(&TypingPost { device, clear })?;
        // 짧은 타임아웃: typing 은 6초짜리 힌트라 멈춘 릴레이가 폴 루프를 120초 붙잡으면 안 된다.
        let resp = native_mls_host::http::request_with_timeouts(
            &self.base, "POST", &format!("/v2/rooms/{room}/typing"), Some(&body), &headers,
            TYPING_CONNECT_TIMEOUT, TYPING_READ_TIMEOUT,
        )?;
        if (200..300).contains(&resp.status) {
            return Ok(());
        }
        let code = serde_json::from_slice::<serde_json::Value>(&resp.body)
            .ok()
            .and_then(|v| v.get("error").and_then(|e| e.as_str()).map(str::to_string));
        Err(match code {
            Some(code) => BotError::Api { status: resp.status, code },
            None => BotError::Status { status: resp.status },
        })
    }
}

/// host-core `Access::token` (private there): the CF Access assertion, the
/// file source re-read per request.
fn access_token(access: &api::Access) -> Result<Option<String>, BotError> {
    match access {
        api::Access::None => Ok(None),
        api::Access::Static(raw) if raw.trim().is_empty() => Err(BotError::Local("access token (env) is empty")),
        api::Access::Static(raw) => Ok(Some(raw.trim().to_string())),
        api::Access::File(path) => {
            let raw = std::fs::read_to_string(path).map_err(|_| BotError::AccessUnavailable("access token file unreadable"))?;
            match raw.trim() {
                "" => Err(BotError::AccessUnavailable("access token file is empty")),
                token => Ok(Some(token.to_string())),
            }
        }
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
                let outcome = route.post(&room, ctx.own, false);
                if keepalive.record(outcome.as_ref().map(|_| ())) {
                    if let Err(err) = &outcome {
                        emit(&serde_json::json!({ "event": "typing_failed", "room": room, "error": err.to_string() }));
                    }
                }
            }
            TypingStep::Stop { room, seq, reason, clear, sent, failed } => {
                // Best-effort: a lost clear lapses on the relay's TTL anyway.
                let cleared = clear && route.post(&room, ctx.own, true).is_ok();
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

// ---- framing (§3.6 u32 LE identity prefixes; DECRYPT_FORMAT 2) ----

fn push_identity(out: &mut Vec<u8>, part: &[u8]) {
    out.extend_from_slice(&(part.len() as u32).to_le_bytes());
    out.extend_from_slice(part);
}

fn read_identity(bytes: &[u8], at: &mut usize) -> Option<Vec<u8>> {
    let end = at.checked_add(4)?;
    if bytes.len() < end { return None; }
    let len = u32::from_le_bytes(bytes[*at..end].try_into().ok()?) as usize;
    *at = end.checked_add(len)?;
    if bytes.len() < *at { return None; }
    Some(bytes[end..*at].to_vec())
}

/// encrypt input: `u32 LE room_len ‖ room ‖ u32 LE client_len ‖ client ‖ plaintext`.
fn encrypt_frame(device: &mut Device, room: &str, client_id: &str, plaintext: &[u8]) -> Result<Vec<u8>, ()> {
    let mut input = Vec::with_capacity(8 + room.len() + client_id.len() + plaintext.len());
    push_identity(&mut input, room.as_bytes());
    push_identity(&mut input, client_id.as_bytes());
    input.extend_from_slice(plaintext);
    device.encrypt(&input).map_err(drop)
}

/// decrypt input: `u32 LE room_len ‖ room ‖ ciphertext`.
fn decrypt_frame(device: &mut Device, room: &str, ciphertext: &[u8]) -> Result<(Vec<u8>, Vec<u8>), ()> {
    let mut input = Vec::with_capacity(4 + room.len() + ciphertext.len());
    push_identity(&mut input, room.as_bytes());
    input.extend_from_slice(ciphertext);
    let out = device.decrypt(&input).map_err(drop)?;
    // DECRYPT_FORMAT 2: `u32 LE device_len ‖ device ‖ u32 LE client_id_len ‖
    // client_id ‖ plaintext`; the facade already enforced client_id == device.
    let mut at = 0;
    let sender = read_identity(&out, &mut at).ok_or(())?;
    let _client = read_identity(&out, &mut at).ok_or(())?;
    Ok((sender, out[at..].to_vec()))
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
mod tests {
    use super::*;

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

    /// Framing helpers must round-trip the §3.6 shapes the facade parses.
    #[test]
    fn identity_frames_round_trip() {
        let mut input = Vec::new();
        push_identity(&mut input, b"family");
        push_identity(&mut input, b"bot-1");
        input.extend_from_slice(b"payload");
        let mut at = 0;
        assert_eq!(read_identity(&input, &mut at).unwrap(), b"family");
        assert_eq!(read_identity(&input, &mut at).unwrap(), b"bot-1");
        assert_eq!(&input[at..], b"payload");
        // Truncated lengths are rejected, not panics.
        assert_eq!(read_identity(&input[..6], &mut 0), None);
        assert_eq!(read_identity(&input[..9], &mut 0), None);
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

    /// Identity frames reject length overflow instead of panicking (L1-style
    /// arithmetic on untrusted lengths).
    #[test]
    fn read_identity_rejects_overflowing_length() {
        let mut input = Vec::new();
        input.extend_from_slice(&u32::MAX.to_le_bytes());
        input.extend_from_slice(b"xx");
        assert_eq!(read_identity(&input, &mut 0), None);
        assert_eq!(read_identity(&input, &mut usize::MAX), None);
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
}

