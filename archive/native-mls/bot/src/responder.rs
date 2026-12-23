//! Agent responder (#354 A1): replaces the echo with a ccc-node turn when the
//! session is started with a responder command. The responder is a child
//! process speaking the node-local JSON-lines port (`docs/FLEET-WORKER.md`,
//! `scripts/fleet_worker.py`): one `turn` at a time, `approval` requests
//! answered with `approve`/`deny`, and a terminal `result` whose `status` is
//! `complete` or `uncertain`.
//!
//! Division of labour (the MLS `Device` never leaves the poll thread):
//!   poll loop ──offer(seq, sender, text)──▶ Responder ──stdin JSON──▶ child
//!   poll loop ◀──pump(): Reply / ApprovalRequest / Resolved / Done ◀─stdout JSON─┘
//! The poll loop encrypts and POSTs every outbound text through the same
//! `publish_echo` path the echo used (relay client_id `<device>-echo-<n>`, so
//! human clients and other bots treat agent replies exactly like echoes).
//!
//! Rules fixed by the owner decision on #354 (2026-10-15):
//!   ②-B every application message is offered (no mention gate) — but never
//!       from a `bot*` actor (loop guard, same family as `is_echo_client_id`),
//!       never an attachment (`file-v1-<uuid>` / `file-v2-<uuid>` client_id), never non-UTF-8;
//!   ③-B every non-bot actor may speak; execution rights are bound to the
//!       approval reply below, not to decryption (NATIVE-E2EE: decrypt ≠ run);
//!   ④-B approvals round-trip through the room as text: the bot posts
//!       `⚠️ 승인 필요 #n …`, and only the owner actor's reply `승인 n` /
//!       `거절 n` (or `approve n` / `deny n`) resolves it. Unanswered requests
//!       are denied by the worker's own `--approval-timeout`.
//!
//! Duplicate-execution guard (FLEET-BRIDGE: uncertain work is never re-run):
//! the active turn is written to `<state>.inbox.json` before the child sees it.
//! A restart that finds an active turn posts one "could not confirm" notice and
//! clears it — the message is never replayed into a second turn.
//!
//! Tools (#372 P4): the worker may ask the bot to run one steward room command
//! per turn (`tool` frame → `Outbound::ToolCall` → `Steward::execute` in the
//! poll loop → `tool_result()` → `tool-result` frame). Owner-only: the turn's
//! sender actor must be `owner_actor`; everything else is answered
//! `ok=false` on the port and never reaches the room.

use crate::api::BotError;
use crate::attachment::{self, AttachmentConfig, Fetcher, Source, Spooled};
use crate::attachment_out::{self, OutConfig, Sealed, Uploader};
use std::collections::{HashMap, VecDeque};
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::mpsc::{self, Receiver, Sender, TryRecvError};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

/// Bytes of one reply the bot will encrypt (above this the text is cut on a
/// char boundary and marked). Well under the facade's 256 KiB application cap
/// and the human clients' comfortable bubble size.
pub const DEFAULT_REPLY_MAX_BYTES: usize = 8 * 1024;
/// Turns waiting behind the active one; the rest are dropped with a log line
/// (a family room does not need a deep backlog, and the relay keeps the text).
pub const DEFAULT_QUEUE_MAX: usize = 8;
/// Watchdog on top of the worker's own `--turn-timeout`: if the child never
/// reports a result, the bot marks the turn uncertain itself. Matches the
/// ccc-node Matrix frontend (owner 2026-10-26): its whole-turn cap is
/// `CLAUDE_PROCESS_TIMEOUT=21720` s, plus 60 s so the bridge's own timeout
/// answer lands first. Was 1200 s, which dropped the answers of long turns
/// (CI waits, deploys) that the bridge was still working on.
/// Env `NATIVE_MLS_BOT_TURN_SECS` overrides.
/// #477: counted from the turn's last frame (interim, status, approval, tool…),
/// not from its start — a turn that keeps reporting progress is never cut off
/// by this; only `DEFAULT_TURN_MAX_SECS` bounds it.
pub const DEFAULT_TURN_SECS: u64 = 21_780;
/// #477: hard ceiling on one turn however many frames it sends (a bridge whose
/// status line loops must not hold the room's queue forever). Twice the
/// silence watchdog by default; env `NATIVE_MLS_BOT_TURN_MAX_SECS`.
pub const DEFAULT_TURN_MAX_SECS: u64 = 2 * DEFAULT_TURN_SECS;
/// #477: watchdog-ended turns whose late final answer is still accepted (once
/// each). Oldest forgotten first.
pub const LATE_TURNS_MAX: usize = 4;
/// Turn-age notice (ccc-node `CCC_TURN_AGE_NOTIFY_MIN`/`_RENOTIFY_MIN`, 30/30):
/// past this age the room gets one notify-only line, repeated every
/// `DEFAULT_TURN_AGE_RENOTICE_SECS`. Never touches the turn. 0 = off.
/// Env `NATIVE_MLS_BOT_TURN_AGE_NOTICE_MIN` / `NATIVE_MLS_BOT_TURN_AGE_RENOTICE_MIN`.
pub const DEFAULT_TURN_AGE_NOTICE_SECS: u64 = 30 * 60;
pub const DEFAULT_TURN_AGE_RENOTICE_SECS: u64 = 30 * 60;
/// #474: `interim` messages one turn may post (progress lines between the
/// owner's message and the answer) as they come. Past this they are spaced
/// (`DEFAULT_INTERIM_SPACED_SECS`), so a chatty or looping worker cannot flood
/// the room or the relay and a long turn still shows that it moves (#1207).
pub const DEFAULT_INTERIM_MAX: usize = 40;
/// #1207: past `interim_max` one interim per this many seconds — the newest
/// line the worker sent meanwhile; the ones it replaced are dropped, and so is
/// a line still held when the answer arrives. 0 = drop everything past the cap.
pub const DEFAULT_INTERIM_SPACED_SECS: u64 = 60;
/// status-v1 (#560, `archive/native-mls/STATUS-V1.md`): `interim` frames with
/// `kind:"status"` — the bridge's live "⏳ Working — 10s | Bash: …" line, one
/// every ~5 s for the length of a turn. Posted with a `status-<uuid>` relay
/// client_id so the apps show the newest one per sender as a transient bubble
/// (and the relay sends no push for it). Counted per turn separately from
/// `interim_max`: 720 ≈ one hour at 5 s; past it they are spaced
/// (`DEFAULT_STATUS_SPACED_SECS`).
pub const DEFAULT_STATUS_MAX: usize = 720;
/// #1207: past `status_max` one status line per this many seconds. The apps
/// drop a bubble after 5 min without an update, so it must stay well below
/// that. They also drop it when a normal message of the sender lands: the
/// first status after an interim is posted at once. 0 = drop past the cap.
pub const DEFAULT_STATUS_SPACED_SECS: u64 = 30;
/// ccc-node#2590: `notice` frames with `kind:"status"` — the bridge's
/// "⏳ 대기 중 · …" line for a background wait, sent outside any turn and
/// re-sent by the bridge every ~2 min while the wait lasts (the apps drop a
/// status bubble after 5 min without an update). At most one per room per this
/// many seconds; the rest are suppressed. Separate from `notice_per_min`.
pub const DEFAULT_STATUS_NOTICE_MIN_SECS: u64 = 20;
/// #425: peer (bot) messages one room may turn into read-only turns per minute.
pub const DEFAULT_PEER_PER_MIN: usize = 6;
/// #425: notices one room may carry per minute (the rest are suppressed).
pub const DEFAULT_NOTICE_PER_MIN: usize = 10;
/// #425: a peer message is taken only at depth < this (1 = an original alert).
/// A notice raised during a peer turn carries depth + 1, so the bot-to-bot
/// chain stops after one hop.
pub const PEER_DEPTH_MAX: u8 = 2;
/// #776: how long a `Transport::Unix` responder that dropped its connection
/// (the bridge on the far end restarted) keeps trying to reconnect before the
/// bot gives up the way it did before #776 (`WorkerGone`, process exit). 0 = no
/// reconnect. Env `NATIVE_MLS_BOT_RESPONDER_RECONNECT_SECS`.
pub const DEFAULT_RECONNECT_SECS: u64 = 120;
/// #776: first reconnect wait; doubles per failed attempt up to `RECONNECT_WAIT_MAX`.
const RECONNECT_WAIT_FIRST: Duration = Duration::from_millis(250);
const RECONNECT_WAIT_MAX: Duration = Duration::from_secs(2);
/// Largest `text` field the bot sends to the worker (fleet_core MAX_TEXT_BYTES
/// is 16 KiB; the header the worker prepends needs a little room).
pub(crate) const PROMPT_MAX_BYTES: usize = 15 * 1024;

/// How the bot reaches the worker. Both carry the same JSON-lines port.
#[derive(Clone, Debug)]
pub enum Transport {
    /// Spawn the worker as a child (`[python3, fleet_worker.py, --workdir, …]`, no shell).
    /// The worker then runs as the bot's own user — fine for a dev box, not for a
    /// hardened deployment where the Codex login belongs to another account.
    Argv(Vec<String>),
    /// Connect to a unix socket the service manager owns (systemd `Accept=yes` +
    /// `StandardInput=socket`): the worker runs as the account that holds the
    /// AI credentials, the bot only ever sees the socket (0600, bot user).
    Unix(PathBuf),
}

#[derive(Clone, Debug)]
pub struct Config {
    pub transport: Transport,
    /// Actor whose text replies resolve approvals (`owner`).
    pub owner_actor: String,
    pub reply_max_bytes: usize,
    pub queue_max: usize,
    pub turn_secs: u64,
    /// #477: whole-turn ceiling (`DEFAULT_TURN_MAX_SECS`).
    pub turn_max_secs: u64,
    /// Turn-age notice threshold / repeat interval in seconds (0 = off / once).
    pub turn_age_notice_secs: u64,
    pub turn_age_renotice_secs: u64,
    /// #474: `interim` messages per turn before they are spaced (0 = never post interims).
    pub interim_max: usize,
    /// #1207: seconds between interims past `interim_max` (0 = drop them).
    pub interim_spaced_secs: u64,
    /// status-v1 (#560): `kind:"status"` interims per turn before they are spaced (0 = never post).
    pub status_max: usize,
    /// #1207: seconds between status lines past `status_max` (0 = drop them).
    pub status_spaced_secs: u64,
    /// #423: several agent rooms on one responder. Each `turn` frame then
    /// names its room (`"room"`) and its `turn_id` carries the room
    /// (`t-<room>-<seq>`, relay seqs are per room). Off = the single-room
    /// wire of #354 (no `room`, `t-<seq>`), which every deployed bridge speaks.
    pub room_frames: bool,
    /// #425: rate caps per room and minute (0 = no cap).
    pub peer_per_min: usize,
    pub notice_per_min: usize,
    /// ccc-node#2590: minimum seconds between two `kind:"status"` notices in
    /// one room (0 = no cap).
    pub status_notice_min_secs: u64,
    /// Typing keepalive (#562 bot side): while a turn produces a reply the
    /// poll loop keeps the relay's `POST /v2/rooms/{room}/typing` signal
    /// fresh (Telegram `sendChatAction(typing)` / Matrix `m.typing`). On by
    /// default; `--no-typing` / env `NATIVE_MLS_BOT_TYPING=0` turn it off.
    pub typing: bool,
    /// #636: 「한데」 attachments as agent turns (`docs/FLEET-WORKER.md` "첨부
    /// turn"). `None` (the default) keeps the #514 rule: attachments are skipped.
    pub attachments: Option<AttachmentConfig>,
    /// #761: agent-made files out to the room (`docs/FLEET-WORKER.md` "나가는
    /// 첨부"). `None` (the default) answers every `attachment` frame
    /// `attachment_nack` `disabled`.
    pub attachments_out: Option<OutConfig>,
    /// #776: `Transport::Unix` reconnect window in seconds (0 = off: a lost
    /// connection ends the session at once, as before). See `DEFAULT_RECONNECT_SECS`.
    pub reconnect_secs: u64,
    /// #422: actors (device id up to the first `-`) that are agents besides the
    /// `bot*` prefix — `--agent-actors` / env `NATIVE_MLS_BOT_AGENT_ACTORS`
    /// (comma-separated, the clients' `AGENT_ACTORS`). Empty (the default) = the
    /// prefix rule alone, as before.
    pub agent_actors: Vec<String>,
}

impl Config {
    pub fn new(transport: Transport, owner_actor: String) -> Self {
        Config {
            transport,
            owner_actor,
            reply_max_bytes: DEFAULT_REPLY_MAX_BYTES,
            queue_max: DEFAULT_QUEUE_MAX,
            turn_secs: DEFAULT_TURN_SECS,
            turn_max_secs: DEFAULT_TURN_MAX_SECS,
            turn_age_notice_secs: DEFAULT_TURN_AGE_NOTICE_SECS,
            turn_age_renotice_secs: DEFAULT_TURN_AGE_RENOTICE_SECS,
            interim_max: DEFAULT_INTERIM_MAX,
            interim_spaced_secs: DEFAULT_INTERIM_SPACED_SECS,
            status_max: DEFAULT_STATUS_MAX,
            status_spaced_secs: DEFAULT_STATUS_SPACED_SECS,
            room_frames: false,
            peer_per_min: DEFAULT_PEER_PER_MIN,
            notice_per_min: DEFAULT_NOTICE_PER_MIN,
            status_notice_min_secs: DEFAULT_STATUS_NOTICE_MIN_SECS,
            typing: true,
            attachments: None,
            attachments_out: None,
            reconnect_secs: DEFAULT_RECONNECT_SECS,
            agent_actors: Vec::new(),
        }
    }
}

/// What the poll loop must say in the room (it encrypts and POSTs; this
/// module never touches MLS).
#[derive(Debug, PartialEq, Eq)]
pub enum Outbound {
    /// The worker's answer for the turn started by relay seq `seq`.
    Reply { seq: i64, text: String },
    /// #474: a progress line the worker produced while the turn started by
    /// relay seq `seq` is still running (FLEET-WORKER `interim`). Posted like
    /// a reply; the turn stays active until its `result`.
    Interim { seq: i64, text: String },
    /// status-v1 (#560): the worker's live status line for the turn started
    /// by relay seq `seq` (FLEET-WORKER `interim` with `kind:"status"`). Posted
    /// like a reply but with a `status-<uuid>` relay client_id: the apps show
    /// only the newest one per sender, as a transient bubble, and the relay
    /// does not push it. The turn stays active until its `result`.
    Status { seq: i64, text: String },
    /// #474: unsolicited text for room `room` (FLEET-WORKER `notice`: push
    /// notifications, reminders, alerts the node raises outside any turn).
    /// The poll loop posts it only when `room` is the agent room.
    /// #425 `depth`: 1, or the active peer turn's depth + 1 (the alert header
    /// the poll loop writes in an `alert` room carries it).
    /// #703 `id`: the sender's opaque notice id (`is_notice_id`), or `None`
    /// for a frame without one. With an id the poll loop answers on the port
    /// once the notice is posted (`notice_ack` with the relay seq) or dropped
    /// (`notice_nack`) — `Responder::answer_notice`.
    Notice { room: String, text: String, depth: u8, id: Option<String> },
    /// ccc-node#2590: a status line for room `room` outside any turn
    /// (FLEET-WORKER `notice` with `kind:"status"`: the bridge's background
    /// wait line). Posted like `Status` — `status-<uuid>` client_id, no push,
    /// not stored by the apps — and routed like a `Notice` (agent room only).
    StatusNotice { room: String, text: String },
    /// #425: an item that is deliberately not posted — any output of a peer
    /// (bot-started) turn, or a notice over the per-minute cap. Logged only.
    Suppressed { seq: i64, kind: &'static str },
    /// `⚠️ 승인 필요 #n` — ask the owner in the room.
    ApprovalRequest { n: u64, seq: i64, text: String },
    /// The worker closed approval `n` (owner answered, or its timeout denied).
    ApprovalResolved { n: u64, allowed: bool },
    /// The turn ended without a usable answer: `reason` is the worker's
    /// (`timeout`, `cancelled`, `runtime-error`, `rejected:<why>`, `watchdog`,
    /// `restart`) — never re-run.
    Uncertain { seq: i64, reason: String },
    /// The turn started by relay seq `seq` ended because a person sent
    /// `/stop` (`Responder::stop` → FLEET-WORKER `cancel`). Not uncertain:
    /// the worker keeps serving and the next queued turn starts.
    Stopped { seq: i64 },
    /// A `/stop` (relay seq `seq`) that stopped nothing: `idle` (no turn in
    /// that room) or `not_allowed` (someone else's turn, sender not the owner).
    StopIgnored { seq: i64, reason: &'static str },
    /// The child is gone; the session should stop offering turns.
    WorkerGone { reason: String },
    /// P4: the worker asked for steward room command `op room arg` (already
    /// validated and owner-checked). Never posted to the room — the poll loop
    /// runs it and answers with `tool_result()`.
    ToolCall { tool_id: String, name: String, op: String, room: String, arg: String },
    /// #761: a file-v2 descriptor to post for the turn started by relay seq
    /// `seq` (the blob is already uploaded). The poll loop encrypts and posts
    /// it with a `file-v2-<uuid>` client_id and hands it back with
    /// `Responder::attachment_posted` / `attachment_conflict`. Never text.
    Attachment { seq: i64, post: OutPost },
}

/// #761: one uploaded outbound attachment on its way to the room. `Debug`
/// never prints the descriptor (it carries the file key).
#[derive(PartialEq, Eq)]
pub struct OutPost {
    token: u64,
    pub descriptor: zeroize::Zeroizing<Vec<u8>>,
    pub kind: &'static str,
    pub mime: &'static str,
    pub size: u64,
    /// 409 cas_mismatch replays so far.
    attempts: u32,
}

impl std::fmt::Debug for OutPost {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("OutPost").field("kind", &self.kind).field("mime", &self.mime).field("size", &self.size).finish_non_exhaustive()
    }
}

/// #761: the one outbound attachment between its frame and its answer. While
/// it is set the responder reads no further worker frame, so what the worker
/// sent after it (interims, the `result`) reaches the room after it.
struct OutFlight {
    token: u64,
    turn_id: String,
    sha12: String,
    room: String,
    seq: i64,
    since: Instant,
    /// The descriptor went to the poll loop (else: still uploading).
    posting: bool,
}

/// #761: an outbound attachment the poll loop never answered (a bug, or an
/// upload that hangs past the HTTP timeouts) stops holding the turn's frames
/// after this long; it is answered `upload` / `post`.
const OUT_STALL: Duration = Duration::from_secs(600);
/// #761: polls one descriptor may be replayed across after 409 cas_mismatch
/// (as `MAX_ECHO_ATTEMPTS` for replies); then `post`.
const OUT_POST_ATTEMPTS: u32 = 8;

/// `room_status` takes no room; `Steward::execute` still shape-checks the
/// field, so a placeholder identifier rides along.
const STATUS_ROOM_PLACEHOLDER: &str = "-";

/// One decrypted application message the poll loop offers.
#[derive(Debug, Clone)]
pub struct Inbound {
    /// #423: the room the message came from (its replies go back there).
    pub room: String,
    pub seq: i64,
    pub sender_device: String,
    pub text: String,
    /// #425: 0 = a person's message; d > 0 = a peer bot's alert at depth d —
    /// a read-only turn whose output is never posted.
    pub peer_depth: u8,
    /// #636: an owner's file-v1/v2 attachment (memory only — the descriptor
    /// carries the file key). The turn fetches and spools it when it starts.
    pub attachment: Option<Source>,
    /// #989: a group-room moderator called this agent (or the moderator's own
    /// auto re-turn). The frame carries `"via": "moderator"` and the bridge runs
    /// it opinion-only (no tools; ccc-node #3056).
    pub via_moderator: bool,
}

/// #423: one `Outbound` and the room it belongs to — the room of the turn
/// that produced it (`""` = no turn: the poll loop's single agent room).
pub type Routed = (String, Outbound);

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Offer {
    Started,
    /// #636 stage 2: an owner attachment waits up to `caption_secs` for the
    /// sender's next plain text (its caption) before it is offered.
    Held,
    Queued { depth: usize },
    Dropped { reason: &'static str },
}

/// `Responder::stop`: what a `/stop` did.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Stop {
    /// `cancel` sent for the active turn (relay seq `seq`); its `result`
    /// comes back as `Outbound::Stopped`.
    Cancelling { seq: i64 },
    /// Nothing to stop in that room, or not the sender's turn to stop.
    Ignored { reason: &'static str },
}

/// Matrix parity (ccc-node `CONTROL_PREFIXES`): a bare `/stop` is a control,
/// never a turn — it must act while the turn it means is still running, so
/// it cannot wait behind it in the queue.
pub fn is_stop_command(text: &str) -> bool {
    text.trim().eq_ignore_ascii_case("/stop")
}

enum Cmd {
    Line(String),
    Close,
}

#[derive(serde::Serialize, serde::Deserialize, Clone, Debug, PartialEq, Eq)]
struct ActiveTurn {
    seq: i64,
    turn_id: String,
    started_at: u64,
    /// P4 owner check for tool calls. Absent in inboxes written before P4
    /// (those only ever feed the restart notice, never a tool call).
    #[serde(default)]
    sender_device: String,
    /// #423: the turn's room. Absent in inboxes written before #423 (the
    /// restart notice then goes to the single agent room).
    #[serde(default)]
    room: String,
    /// #425: see `Inbound::peer_depth`.
    #[serde(default)]
    peer_depth: u8,
    /// `/stop` sent `cancel` for this turn: its `uncertain/cancelled` result
    /// is the stop landing, not a worker failure. Memory-only in effect (a
    /// restart reports the turn uncertain either way).
    #[serde(default)]
    stop_requested: bool,
}

/// #776: a `Transport::Unix` responder between a lost connection and the
/// next one (or giving up). The turn that was active is already reported
/// `Uncertain`; queued and held messages wait for the new connection.
struct Reconnect {
    since: Instant,
    next_at: Instant,
    attempt: u32,
    reason: String,
}

fn reconnect_wait(attempt: u32) -> Duration {
    RECONNECT_WAIT_FIRST.saturating_mul(1u32 << attempt.min(8)).min(RECONNECT_WAIT_MAX)
}

/// #776 follow-up: the first connection to a `Transport::Unix` responder.
/// At boot the bot can start before the bridge has created its socket; that
/// used to end the process (`responder socket connect failed`, exit 1, a
/// 10-second service restart). Retry within the same window and waits as a
/// lost connection (`reconnect_secs`, `reconnect_wait`); `window` 0 keeps the
/// single attempt. Runs before the first poll, so nothing is waiting yet.
fn connect_at_start(path: &Path, window: Duration) -> Result<UnixStream, BotError> {
    let since = Instant::now();
    let mut attempt: u32 = 0;
    loop {
        match UnixStream::connect(path) {
            Ok(stream) => {
                if attempt > 0 {
                    crate::session::emit_responder_connect_retried(attempt + 1, since.elapsed());
                }
                return Ok(stream);
            }
            Err(_) => {
                attempt += 1;
                let wait = reconnect_wait(attempt);
                if since.elapsed() + wait > window {
                    return Err(BotError::Local("responder socket connect failed"));
                }
                std::thread::sleep(wait);
            }
        }
    }
}

/// The port's two halves: a writer thread fed by `Cmd`s and a reader thread
/// that turns each output line into a frame (or the error that ends it).
fn wire(mut stdin: Box<dyn Write + Send>, stdout: Box<dyn std::io::Read + Send>) -> (Sender<Cmd>, Receiver<Result<serde_json::Value, String>>) {
    let (to_child, cmd_rx) = mpsc::channel::<Cmd>();
    std::thread::spawn(move || {
        for cmd in cmd_rx {
            match cmd {
                Cmd::Line(line) => {
                    if stdin.write_all(line.as_bytes()).and_then(|_| stdin.write_all(b"\n")).and_then(|_| stdin.flush()).is_err() {
                        break;
                    }
                }
                Cmd::Close => break,
            }
        }
    });
    let (out_tx, from_child) = mpsc::channel();
    std::thread::spawn(move || {
        let reader = BufReader::with_capacity(64 * 1024, stdout);
        for line in reader.lines() {
            let item = match line {
                Ok(line) if line.len() > 524_288 => Err("output frame too large".to_string()),
                Ok(line) => serde_json::from_str::<serde_json::Value>(&line).map_err(|_| "output frame not json".to_string()),
                Err(err) => Err(format!("stdout read: {err}")),
            };
            let fatal = item.is_err();
            if out_tx.send(item).is_err() || fatal {
                break;
            }
        }
        let _ = out_tx.send(Err("worker stdout closed".to_string()));
    });
    (to_child, from_child)
}

#[derive(serde::Serialize, serde::Deserialize, Default)]
struct Inbox {
    version: u32,
    active: Option<ActiveTurn>,
}

const INBOX_VERSION: u32 = 1;

pub struct Responder {
    config: Config,
    /// Spawned worker (`Transport::Argv`); `None` over a socket.
    child: Option<Child>,
    to_child: Sender<Cmd>,
    from_child: Receiver<Result<serde_json::Value, String>>,
    inbox_path: Option<PathBuf>,
    active: Option<(ActiveTurn, Instant)>,
    queue: VecDeque<Inbound>,
    /// Approval number → (turn_id, worker approval_id).
    approvals: HashMap<u64, (String, String)>,
    next_approval: u64,
    gone: bool,
    /// Items for the room that no worker frame produced (uncertain turn found
    /// at startup, a `/stop` that stopped nothing); the next pump posts them.
    pending_items: Vec<Routed>,
    /// P4: `tool_id` of the one tool call the poll loop still owes an answer.
    pending_tool: Option<String>,
    /// #474: `interim` messages already posted for the active turn.
    interim_sent: usize,
    /// status-v1 (#560): `kind:"status"` interims already posted for the active turn.
    status_sent: usize,
    /// #1207: when the active turn last posted an interim, and the newest one
    /// past `interim_max` that waits for its spacing.
    interim_at: Option<Instant>,
    held_interim: Option<String>,
    /// #1207: when the active turn last posted a status line that is still on
    /// screen (`None` again once an interim replaced it).
    status_at: Option<Instant>,
    /// Age of the active turn at which the next turn-age notice is due.
    age_notice_due: Option<Duration>,
    /// #477: when the active turn last sent a frame (its start until then) —
    /// the silence watchdog counts from here.
    last_frame: Instant,
    /// #477: turns the watchdog ended — (turn_id, seq, room, peer_depth). A
    /// `result{status:"complete"}` for one of them is posted once, marked
    /// late; it is never re-run (FLEET-BRIDGE "uncertain work is never re-run").
    late: VecDeque<(String, i64, String, u8)>,
    /// #425: per-room minute windows for peer intake and notices.
    peer_window: HashMap<String, VecDeque<Instant>>,
    notice_window: HashMap<String, VecDeque<Instant>>,
    /// ccc-node#2590: when each room last carried a `kind:"status"` notice.
    status_notice_at: HashMap<String, Instant>,
    /// #636: fetches a file-v2 blob for an attachment turn (set by the poll loop).
    fetcher: Option<Fetcher>,
    /// #636: attachment preparation results from the helper thread, by turn id.
    prep_tx: Sender<(String, Result<Spooled, &'static str>)>,
    prep_rx: Receiver<(String, Result<Spooled, &'static str>)>,
    /// #636: the active turn is still being prepared (blob fetch, decrypt,
    /// spool): its turn id and the frame to send once the file is ready.
    preparing: Option<(String, serde_json::Value)>,
    /// #636: the spool file of the active turn; removed when the turn ends if
    /// the bridge has not taken it over (renamed it away).
    active_spool: Option<PathBuf>,
    /// #636 stage 2: the attachment waiting for its caption, and its deadline.
    held: Option<(Inbound, Instant)>,
    /// #761: uploads a file-v2 blob for an outbound attachment (set by the poll loop).
    uploader: Option<Uploader>,
    /// #761: `attachment` frames counted against the active turn's cap.
    out_count: usize,
    /// #761: the outbound attachment in flight (see `OutFlight`).
    out_flight: Option<OutFlight>,
    /// #761: a descriptor the poll loop handed back after 409 cas_mismatch;
    /// re-emitted on the next pump (that poll's GET applied the commit).
    out_retry: Option<OutPost>,
    next_out: u64,
    /// #761: upload results from the helper thread, by token.
    out_tx: Sender<(u64, Result<Sealed, &'static str>)>,
    out_rx: Receiver<(u64, Result<Sealed, &'static str>)>,
    /// #776: `Some` while a `Transport::Unix` port is down and being retried.
    reconnect: Option<Reconnect>,
}

/// Matrix parity (ccc-node `NOTICE_QUEUED` / `NOTICE_QUEUE_FULL`, same
/// wording): the room line an offer earns — the running turn counts as 1, so
/// the first one waiting is 2 — or `None` (started, held, worker gone).
pub fn queue_line(offer: &Offer) -> Option<String> {
    match offer {
        Offer::Queued { depth } => Some(format!("⏳ 이 메시지는 대기 순번 {}번에 저장되었으며 도착 순서대로 처리됩니다.", depth + 1)),
        Offer::Dropped { reason: "queue_full" } => Some("대기 중인 요청이 많습니다. 잠시 후 다시 요청해 주세요.".to_string()),
        Offer::Started | Offer::Held | Offer::Dropped { .. } => None,
    }
}

/// #1207: whether `secs` passed since `at` (never posted = yes).
fn spacing_over(at: Option<Instant>, secs: u64) -> bool {
    at.is_none_or(|at| at.elapsed() >= Duration::from_secs(secs))
}

/// #425: one turn-bound item, or its `Suppressed` stand-in for a peer turn.
/// Turn-age notice line (ccc-node `turn_age_text`, in the room's language).
pub fn turn_age_text(seq: i64, minutes: u64) -> String {
    format!("⏱ 요청(#{seq})을 처리한 지 {minutes}분이 지났습니다. 이 알림만으로 진행 중이라고 확정할 수는 없습니다.")
}

fn turn_item(peer_depth: u8, room: String, item: Outbound) -> Routed {
    if peer_depth == 0 {
        return (room, item);
    }
    let kind = match &item {
        Outbound::Reply { .. } => "reply",
        Outbound::Interim { .. } => "interim",
        Outbound::Status { .. } => "status",
        Outbound::ApprovalRequest { .. } => "approval_request",
        Outbound::ApprovalResolved { .. } => "approval_resolved",
        Outbound::Uncertain { .. } => "uncertain",
        Outbound::Stopped { .. } => "stopped",
        Outbound::Attachment { .. } => "attachment",
        _ => "other",
    };
    let seq = match &item {
        Outbound::Reply { seq, .. } | Outbound::Interim { seq, .. } | Outbound::Status { seq, .. } | Outbound::ApprovalRequest { seq, .. } | Outbound::Uncertain { seq, .. } | Outbound::Stopped { seq } | Outbound::Attachment { seq, .. } => *seq,
        _ => 0,
    };
    (room, Outbound::Suppressed { seq, kind })
}

/// #425: true while fewer than `cap` events fell in the last minute (and
/// records this one); `cap == 0` = no cap.
fn within_rate(window: &mut HashMap<String, VecDeque<Instant>>, room: &str, cap: usize) -> bool {
    if cap == 0 {
        return true;
    }
    let now = Instant::now();
    let entries = window.entry(room.to_string()).or_default();
    while entries.front().is_some_and(|t| now.duration_since(*t) >= Duration::from_secs(60)) {
        entries.pop_front();
    }
    if entries.len() >= cap {
        return false;
    }
    entries.push_back(now);
    true
}

impl Responder {
    /// Spawn the worker. `state_file` (the bot's `--state-file`) locates the
    /// inbox next to it; without one the duplicate guard is memory-only.
    pub fn spawn(config: Config, state_file: Option<&Path>) -> Result<Self, BotError> {
        let (child, stdin, stdout): (Option<Child>, Box<dyn Write + Send>, Box<dyn std::io::Read + Send>) = match &config.transport {
            Transport::Argv(argv) => {
                let (program, args) = argv.split_first().ok_or(BotError::Local("responder argv empty"))?;
                let mut child = Command::new(program)
                    .args(args)
                    .stdin(Stdio::piped())
                    .stdout(Stdio::piped())
                    .stderr(Stdio::inherit())
                    .spawn()
                    .map_err(|_| BotError::Local("responder spawn failed"))?;
                let stdin = child.stdin.take().ok_or(BotError::Local("responder stdin"))?;
                let stdout = child.stdout.take().ok_or(BotError::Local("responder stdout"))?;
                (Some(child), Box::new(stdin), Box::new(stdout))
            }
            Transport::Unix(path) => {
                let stream = connect_at_start(path, Duration::from_secs(config.reconnect_secs))?;
                let reader = stream.try_clone().map_err(|_| BotError::Local("responder socket clone"))?;
                (None, Box::new(stream), Box::new(reader))
            }
        };
        let (to_child, from_child) = wire(stdin, stdout);
        let inbox_path = state_file.map(inbox_path);
        if let Some(attachments) = &config.attachments {
            // Files a previous run left (a turn cut short by a restart).
            attachment::sweep_spool(&attachments.spool_dir);
        }
        // #761: outbound files a previous run (or bridge) left behind.
        for dir in [config.attachments.as_ref().map(|a| &a.spool_dir), config.attachments_out.as_ref().map(|a| &a.spool_dir)].into_iter().flatten() {
            attachment_out::sweep_out(dir);
        }
        let (prep_tx, prep_rx) = mpsc::channel();
        let (out_tx, out_rx) = mpsc::channel();
        let mut responder = Responder {
            config,
            child,
            to_child,
            from_child,
            inbox_path,
            active: None,
            queue: VecDeque::new(),
            approvals: HashMap::new(),
            next_approval: 0,
            gone: false,
            pending_items: Vec::new(),
            pending_tool: None,
            interim_sent: 0,
            status_sent: 0,
            interim_at: None,
            held_interim: None,
            status_at: None,
            age_notice_due: None,
            last_frame: Instant::now(),
            late: VecDeque::new(),
            peer_window: HashMap::new(),
            notice_window: HashMap::new(),
            status_notice_at: HashMap::new(),
            fetcher: None,
            prep_tx,
            prep_rx,
            preparing: None,
            active_spool: None,
            held: None,
            uploader: None,
            out_count: 0,
            out_flight: None,
            out_retry: None,
            next_out: 0,
            out_tx,
            out_rx,
            reconnect: None,
        };
        // A turn left active by an earlier run was never confirmed: say so
        // once, clear it, never re-run it.
        if let Some(previous) = responder.load_inbox()?.active {
            responder.pending_items.push(turn_item(previous.peer_depth, previous.room.clone(), Outbound::Uncertain { seq: previous.seq, reason: "restart".to_string() }));
            responder.write_inbox(None)?;
        }
        Ok(responder)
    }

    pub fn owner_actor(&self) -> &str { &self.config.owner_actor }

    /// #422: the listed agent actors (`Config::agent_actors`).
    pub fn agent_actors(&self) -> &[String] { &self.config.agent_actors }

    /// #636: the size cap for attachment turns; `None` = attachments are off.
    pub fn attachment_max_bytes(&self) -> Option<u64> {
        self.config.attachments.as_ref().map(|a| a.max_bytes)
    }

    /// #636: how an attachment turn reaches the relay's blob store.
    pub fn set_fetcher(&mut self, fetcher: Fetcher) {
        self.fetcher = Some(fetcher);
    }

    /// #761: how an outbound attachment reaches the relay's blob store.
    pub fn set_uploader(&mut self, uploader: Uploader) {
        self.uploader = Some(uploader);
    }

    /// #423: several agent rooms share this responder (see `Config::room_frames`).
    pub fn room_frames(&self) -> bool { self.config.room_frames }

    /// Typing keepalive switch (`Config::typing`).
    pub fn typing(&self) -> bool { self.config.typing }

    /// Typing keepalive (#562 bot side): the turn whose reply the worker is
    /// producing right now, as `(room, seq)` — the room is the turn's own
    /// (`""` only for an inbox from before #423, never an active turn). `Err`
    /// says why nobody is typing: `idle` (no active turn), `peer` (a #425
    /// read-only turn, its output is never posted), `approval` (the turn
    /// waits on the owner's `승인 n` — the human's move, not the bot's;
    /// typing resumes once the worker resolves it), `stop` (a `/stop` is
    /// landing) or `worker_gone`.
    pub fn typing_turn(&self) -> Result<(&str, i64), &'static str> {
        if self.gone {
            return Err("worker_gone");
        }
        let Some((turn, _)) = &self.active else { return Err("idle") };
        if turn.peer_depth > 0 {
            return Err("peer");
        }
        if turn.stop_requested {
            return Err("stop");
        }
        if !self.approvals.is_empty() {
            return Err("approval");
        }
        Ok((turn.room.as_str(), turn.seq))
    }

    /// #425: admit one peer message for `room` under the per-minute cap.
    pub fn admit_peer(&mut self, room: &str) -> bool {
        within_rate(&mut self.peer_window, room, self.config.peer_per_min)
    }

    #[cfg(test)]
    fn is_gone(&self) -> bool { self.gone }

    #[cfg(test)]
    fn is_reconnecting(&self) -> bool { self.reconnect.is_some() }

    /// Offer a decrypted room message. Starts the turn now or queues it.
    /// #636 stage 2: the sender's plain text right after their held attachment
    /// becomes that attachment's caption (one turn); any other message in the
    /// held attachment's room first releases it, so arrival order is kept.
    pub fn offer(&mut self, inbound: Inbound) -> Result<Offer, BotError> {
        if let Some((held, _)) = &self.held {
            let same_room = held.room == inbound.room;
            let caption = same_room
                && inbound.attachment.is_none()
                && inbound.peer_depth == 0
                && actor_of(&held.sender_device) == actor_of(&inbound.sender_device)
                && attachment::is_caption_text(&inbound.text);
            if caption {
                let (mut held, _) = self.held.take().expect("held checked above");
                crate::session::emit_caption_merged(&held.room, held.seq, inbound.seq);
                held.text = bounded(inbound.text.trim(), attachment::MAX_CAPTION_BYTES);
                return self.enqueue(held);
            }
            if same_room {
                self.release_held()?;
            }
        }
        self.enqueue(inbound)
    }

    /// #636 stage 2: an owner attachment from the poll loop. Held for its
    /// caption when the window is on; otherwise offered at once.
    pub fn hold_attachment(&mut self, inbound: Inbound) -> Result<Offer, BotError> {
        let secs = self.config.attachments.as_ref().map_or(0, |a| a.caption_secs);
        if secs == 0 || self.gone {
            return self.enqueue(inbound);
        }
        self.release_held()?;
        self.held = Some((inbound, Instant::now() + Duration::from_secs(secs)));
        Ok(Offer::Held)
    }

    /// Offer the held attachment without a caption. A queue line (or the
    /// queue-full refusal) is posted from here, since no poll-loop offer did.
    fn release_held(&mut self) -> Result<(), BotError> {
        let Some((held, _)) = self.held.take() else { return Ok(()) };
        let (room, seq) = (held.room.clone(), held.seq);
        let offer = self.enqueue(held)?;
        if let Some(text) = queue_line(&offer) {
            self.pending_items.push((room, Outbound::Reply { seq, text }));
        }
        Ok(())
    }

    fn enqueue(&mut self, inbound: Inbound) -> Result<Offer, BotError> {
        if self.gone {
            return Ok(Offer::Dropped { reason: "worker_gone" });
        }
        // #776: the port is down for a moment (bridge restart): wait for the
        // new connection instead of starting a turn nobody would receive.
        if self.reconnect.is_some() {
            if self.queue.len() >= self.config.queue_max {
                return Ok(Offer::Dropped { reason: "queue_full" });
            }
            self.queue.push_back(inbound);
            return Ok(Offer::Queued { depth: self.queue.len() - 1 });
        }
        if self.active.is_some() {
            if self.queue.len() >= self.config.queue_max {
                return Ok(Offer::Dropped { reason: "queue_full" });
            }
            self.queue.push_back(inbound);
            return Ok(Offer::Queued { depth: self.queue.len() });
        }
        self.start(inbound)?;
        Ok(Offer::Started)
    }

    /// `/stop` from `sender_device` in `room` (relay seq `seq`): cancel the
    /// active turn the way Matrix `/stop` does (ccc-node `_cancel_active`) —
    /// only the turn in the sender's room, only by the person who started it
    /// or the owner; queued turns stay queued. A stop that stops nothing is
    /// answered in the room on the next pump, without a turn.
    pub fn stop(&mut self, room: &str, seq: i64, sender_device: &str) -> Stop {
        let ignored = |reason: &'static str| Stop::Ignored { reason };
        if self.gone {
            return ignored("worker_gone");
        }
        let Some((turn, _)) = self.active.as_mut() else {
            self.pending_items.push((room.to_string(), Outbound::StopIgnored { seq, reason: "idle" }));
            return ignored("idle");
        };
        if self.config.room_frames && turn.room != room {
            self.pending_items.push((room.to_string(), Outbound::StopIgnored { seq, reason: "idle" }));
            return ignored("idle");
        }
        let actor = actor_of(sender_device);
        if actor != self.config.owner_actor && actor != actor_of(&turn.sender_device) {
            self.pending_items.push((room.to_string(), Outbound::StopIgnored { seq, reason: "not_allowed" }));
            return ignored("not_allowed");
        }
        let active_seq = turn.seq;
        let preparing = self.preparing.as_ref().is_some_and(|(id, _)| *id == turn.turn_id);
        if !turn.stop_requested {
            turn.stop_requested = true;
            // #636: a turn still being prepared never reached the worker; the
            // preparation result lands it as `Stopped` instead of a `cancel`.
            if !preparing {
                let line = serde_json::json!({ "type": "cancel", "turn_id": turn.turn_id }).to_string();
                let _ = self.to_child.send(Cmd::Line(line));
            }
        }
        Stop::Cancelling { seq: active_seq }
    }

    /// Owner's `승인 n` / `거절 n`: route to the worker. `None` = unknown number.
    pub fn resolve(&mut self, n: u64, allow: bool) -> Option<bool> {
        let (turn_id, approval_id) = self.approvals.get(&n)?.clone();
        let kind = if allow { "approve" } else { "deny" };
        let line = serde_json::json!({ "type": kind, "turn_id": turn_id, "approval_id": approval_id }).to_string();
        let _ = self.to_child.send(Cmd::Line(line));
        Some(allow)
    }

    /// Drain worker output into room-bound items and start the next queued
    /// turn when the active one ends. Call once per poll round.
    #[cfg(test)]
    pub fn pump(&mut self) -> Result<Vec<Outbound>, BotError> {
        Ok(self.pump_routed()?.into_iter().map(|(_, item)| item).collect())
    }

    /// #423: `pump` with each item's room (see `Routed`).
    pub fn pump_routed(&mut self) -> Result<Vec<Routed>, BotError> {
        let mut out = std::mem::take(&mut self.pending_items);
        // #761: an upload that finished, or a descriptor to post again.
        while let Ok((token, sealed)) = self.out_rx.try_recv() {
            self.on_uploaded(token, sealed, &mut out);
        }
        if let (Some(post), Some(flight)) = (self.out_retry.take(), &self.out_flight) {
            out.push((flight.room.clone(), Outbound::Attachment { seq: flight.seq, post }));
        }
        self.out_stall();
        while let Ok((turn_id, prepared)) = self.prep_rx.try_recv() {
            self.on_prepared(&turn_id, prepared, &mut out)?;
        }
        if self.held.as_ref().is_some_and(|(_, due)| Instant::now() >= *due) {
            self.release_held()?;
            out.append(&mut self.pending_items);
        }
        if self.reconnect.is_some() {
            self.try_reconnect(&mut out)?;
        }
        loop {
            // #761: nothing the worker sent after an attachment frame is read
            // until that attachment is posted (or refused): the room shows
            // them in the order the worker sent them. #776: nothing is read
            // from a port that is down (the old reader only reports its end).
            if self.out_flight.is_some() || self.reconnect.is_some() {
                break;
            }
            match self.from_child.try_recv() {
                Ok(Ok(value)) => self.handle(value, &mut out)?,
                Ok(Err(reason)) => {
                    self.lost(reason, &mut out)?;
                    break;
                }
                Err(TryRecvError::Empty) => break,
                Err(TryRecvError::Disconnected) => {
                    self.lost("worker reader stopped".to_string(), &mut out)?;
                    break;
                }
            }
        }
        self.post_held_interim(&mut out);
        // Notify-only turn age (Matrix TurnAgeWatchdog): never ends the turn.
        if let (Some((turn, started)), Some(due)) = (&self.active, self.age_notice_due) {
            let elapsed = started.elapsed();
            if elapsed >= due {
                let text = turn_age_text(turn.seq, elapsed.as_secs() / 60);
                out.push(turn_item(turn.peer_depth, turn.room.clone(), Outbound::Interim { seq: turn.seq, text }));
                let renotice = self.config.turn_age_renotice_secs;
                self.age_notice_due = (renotice > 0).then(|| elapsed + Duration::from_secs(renotice));
                self.status_at = None;
            }
        }
        if let Some((turn, started)) = &self.active {
            // #477: silence since the last frame, or the whole-turn ceiling.
            let reason = if self.last_frame.elapsed() > Duration::from_secs(self.config.turn_secs) {
                Some("watchdog")
            } else if started.elapsed() > Duration::from_secs(self.config.turn_max_secs) {
                Some("watchdog_max")
            } else {
                None
            };
            if let Some(reason) = reason {
                let (turn_id, seq, room, depth) = (turn.turn_id.clone(), turn.seq, turn.room.clone(), turn.peer_depth);
                out.push(turn_item(depth, room.clone(), Outbound::Uncertain { seq, reason: reason.to_string() }));
                self.finish_active()?;
                self.late.push_back((turn_id, seq, room, depth));
                while self.late.len() > LATE_TURNS_MAX {
                    self.late.pop_front();
                }
            }
        }
        if self.active.is_none() && !self.gone && self.reconnect.is_none() {
            if let Some(next) = self.queue.pop_front() {
                self.start(next)?;
            }
        }
        Ok(out)
    }

    /// #1207: post the interim that waited for its spacing. Only while its turn
    /// is active — an answer in the same pump makes the line worthless.
    fn post_held_interim(&mut self, out: &mut Vec<Routed>) {
        if !spacing_over(self.interim_at, self.config.interim_spaced_secs) {
            return;
        }
        let Some((turn, _)) = &self.active else { return };
        let Some(text) = self.held_interim.take() else { return };
        out.push(turn_item(turn.peer_depth, turn.room.clone(), Outbound::Interim { seq: turn.seq, text }));
        self.interim_at = Some(Instant::now());
        self.status_at = None;
    }

    fn start(&mut self, inbound: Inbound) -> Result<(), BotError> {
        let turn_id = turn_id_for(self.config.room_frames, &inbound.room, inbound.seq);
        let active = ActiveTurn {
            seq: inbound.seq, turn_id: turn_id.clone(), started_at: now_secs(), sender_device: inbound.sender_device.clone(),
            room: inbound.room.clone(),
            peer_depth: inbound.peer_depth,
            stop_requested: false,
        };
        // Durable before the child sees it (FLEET-WORKER: the parent inbox is
        // the duplicate guard, not the port).
        self.write_inbox(Some(&active))?;
        self.active = Some((active, Instant::now()));
        self.last_frame = Instant::now();
        self.interim_sent = 0;
        self.status_sent = 0;
        self.interim_at = None;
        self.held_interim = None;
        self.status_at = None;
        self.out_count = 0;
        self.age_notice_due = (self.config.turn_age_notice_secs > 0).then(|| Duration::from_secs(self.config.turn_age_notice_secs));
        let mut frame = serde_json::json!({
            "type": "turn",
            "turn_id": turn_id,
            "prompt": bounded_prompt(&inbound.text, PROMPT_MAX_BYTES),
            "session_id": serde_json::Value::Null,
            // fleet_worker validates `sender` as a Matrix-shaped id: the
            // native device id rides in the localpart under a fixed server
            // name, so the prompt header reads "보낸 사람: @<device>:hande".
            "sender": format!("@{}:hande", inbound.sender_device),
            "room_kind": "family",
        });
        // #423: the bridge keys its session by (actor, room) when `room` is
        // present and falls back to its first room otherwise.
        if self.config.room_frames && is_room_id(&inbound.room) {
            frame["room"] = serde_json::Value::String(inbound.room.clone());
        }
        // #425: a peer bot's alert — read-only context for the worker (its
        // answer is never posted; the bridge may use the flag, others ignore it).
        if inbound.peer_depth > 0 {
            frame["peer"] = serde_json::Value::Bool(true);
        }
        if inbound.via_moderator {
            frame["via"] = serde_json::Value::String("moderator".to_string());
        }
        if let Some(source) = inbound.attachment {
            // #636: fetch/verify/decrypt/spool off the poll loop; the frame
            // goes out when the result comes back (`on_prepared`).
            self.preparing = Some((turn_id.clone(), frame));
            let config = self.config.attachments.clone();
            let fetcher = self.fetcher.clone();
            let tx = self.prep_tx.clone();
            let room = inbound.room.clone();
            std::thread::spawn(move || {
                let result = match &config {
                    Some(config) => attachment::prepare(&source, &room, config, fetcher.as_ref()),
                    None => Err("storage"),
                };
                if let Err(Ok(spooled)) = tx.send((turn_id, result)).map_err(|e| e.0 .1) {
                    attachment::remove_spooled(&spooled.path);
                }
            });
            return Ok(());
        }
        self.send_frame(frame)
    }

    fn send_frame(&mut self, frame: serde_json::Value) -> Result<(), BotError> {
        let line = frame.to_string();
        if self.to_child.send(Cmd::Line(line)).is_err() {
            self.gone = true;
            return Err(BotError::Local("responder stdin closed"));
        }
        Ok(())
    }

    /// #636: an attachment turn's preparation finished. Ready → the frame
    /// carries `attachment` and the fallback prompt; failed → one room line,
    /// no turn; stopped meanwhile → `Stopped`. A result for a turn that is no
    /// longer active (watchdog, worker gone) only removes its file.
    fn on_prepared(&mut self, turn_id: &str, prepared: Result<Spooled, &'static str>, out: &mut Vec<Routed>) -> Result<(), BotError> {
        let current = self.preparing.as_ref().is_some_and(|(id, _)| id == turn_id)
            && self.active.as_ref().is_some_and(|(turn, _)| turn.turn_id == turn_id);
        if !current {
            if let Ok(spooled) = prepared {
                attachment::remove_spooled(&spooled.path);
            }
            return Ok(());
        }
        let Some((_, mut frame)) = self.preparing.take() else { return Ok(()) };
        let Some((turn, _)) = &self.active else { return Ok(()) };
        let (seq, room, depth, stopped) = (turn.seq, turn.room.clone(), turn.peer_depth, turn.stop_requested);
        match prepared {
            Ok(spooled) if stopped => {
                attachment::remove_spooled(&spooled.path);
                out.push(turn_item(depth, room, Outbound::Stopped { seq }));
                self.finish_active()
            }
            Ok(spooled) => {
                // An attachment turn's `prompt` slot carried its caption so far.
                let caption = frame["prompt"].as_str().unwrap_or("").to_string();
                frame["prompt"] = serde_json::Value::String(attachment::fallback_prompt(&spooled, &caption));
                frame["attachment"] = attachment::frame_object(&spooled, &caption);
                self.active_spool = Some(spooled.path.clone());
                crate::session::emit_attachment_ready(&room, seq, &spooled);
                self.send_frame(frame)
            }
            Err(_) if stopped => {
                out.push(turn_item(depth, room, Outbound::Stopped { seq }));
                self.finish_active()
            }
            Err(reason) => {
                crate::session::emit_attachment_failed(&room, seq, reason);
                out.push(turn_item(depth, room, Outbound::Reply { seq, text: attachment::failure_text(reason).to_string() }));
                self.finish_active()
            }
        }
    }

    fn handle(&mut self, value: serde_json::Value, out: &mut Vec<Routed>) -> Result<(), BotError> {
        let kind = value.get("type").and_then(|v| v.as_str()).unwrap_or("");
        if kind == "notice" {
            // #474: not tied to a turn (a reminder or alert the node raises on
            // its own), so it is read before the active-turn filter below.
            let room = value.get("room").and_then(|v| v.as_str()).unwrap_or("");
            let text = value.get("text").and_then(|v| v.as_str()).unwrap_or("").trim();
            let status = value.get("kind").and_then(|v| v.as_str()) == Some("status");
            // #703: an `id` the sender wants answered. A malformed one is
            // ignored (logged by length only): the frame then behaves as one
            // without an id, exactly as before this field existed. A status
            // line is never answered (the bridge re-sends it anyway).
            let id = match value.get("id") {
                None => None,
                Some(_) if status => None,
                Some(serde_json::Value::String(id)) if is_notice_id(id) => Some(id.clone()),
                Some(other) => {
                    crate::session::emit_notice_bad_id(if is_room_id(room) { room } else { "" }, other.as_str().map_or(0, str::len));
                    None
                }
            };
            if is_room_id(room) && !text.is_empty() && status {
                // ccc-node#2590: a background-wait status line — status-v1
                // shape, its own per-room spacing (not the notice cap).
                let now = Instant::now();
                let gap = Duration::from_secs(self.config.status_notice_min_secs);
                if self.status_notice_at.get(room).is_some_and(|at| now.duration_since(*at) < gap) {
                    out.push((room.to_string(), Outbound::Suppressed { seq: 0, kind: "status_notice_rate" }));
                    return Ok(());
                }
                self.status_notice_at.insert(room.to_string(), now);
                out.push((room.to_string(), Outbound::StatusNotice { room: room.to_string(), text: bounded_reply(text, self.config.reply_max_bytes) }));
                return Ok(());
            }
            if is_room_id(room) && !text.is_empty() {
                if !within_rate(&mut self.notice_window, room, self.config.notice_per_min) {
                    out.push((room.to_string(), Outbound::Suppressed { seq: 0, kind: "notice_rate" }));
                    if let Some(id) = &id {
                        self.answer_notice(room, id, Err("rate"));
                    }
                    return Ok(());
                }
                // #425: raised while a peer turn runs = one hop deeper.
                let depth = self.active.as_ref().map_or(0, |(a, _)| a.peer_depth).saturating_add(1);
                out.push((room.to_string(), Outbound::Notice { room: room.to_string(), text: bounded_reply(text, self.config.reply_max_bytes), depth, id }));
            } else if let Some(id) = &id {
                // Unsaid as before; with an id the sender learns why.
                let reason = if is_room_id(room) { "empty_text" } else { "bad_room" };
                self.answer_notice(if is_room_id(room) { room } else { "" }, id, Err(reason));
            }
            return Ok(());
        }
        if kind == "attachment" {
            // #761: answered whatever happens, so read before the active-turn
            // filter below (a stale one is told so).
            self.on_attachment_frame(&value);
            return Ok(());
        }
        let turn_id = value.get("turn_id").and_then(|v| v.as_str()).unwrap_or("");
        let is_active = self.active.as_ref().is_some_and(|(active, _)| turn_id.is_empty() || turn_id == active.turn_id);
        if !is_active {
            // #477: the final answer of a turn the watchdog ended is posted
            // once, marked late. Everything else for a turn that is no longer
            // active (its interims, approvals, an uncertain result) is ignored.
            if kind == "result" && !turn_id.is_empty() {
                if let Some(at) = self.late.iter().position(|(id, ..)| id == turn_id) {
                    let complete = value.get("status").and_then(|v| v.as_str()) == Some("complete");
                    let text = value.get("text").and_then(|v| v.as_str()).unwrap_or("").trim();
                    if let (true, false, Some((_, seq, room, depth))) = (complete, text.is_empty(), self.late.remove(at)) {
                        let text = format!("⏱ 늦게 도착한 답(#{seq})\n\n{text}");
                        out.push(turn_item(depth, room, Outbound::Reply { seq, text: reply_with_skills(&text, &value, self.config.reply_max_bytes) }));
                    } else {
                        // Not a usable answer: the turn will not answer again.
                        self.late.remove(at);
                    }
                }
            }
            return Ok(());
        }
        // #477: any frame of the active turn is a sign of life.
        self.last_frame = Instant::now();
        let Some((active, _)) = &self.active else { return Ok(()) };
        let seq = active.seq;
        let room = active.room.clone();
        let depth = active.peer_depth;
        match kind {
            "approval" => {
                let approval_id = value.get("approval_id").and_then(|v| v.as_str()).unwrap_or("").to_string();
                if approval_id.is_empty() {
                    return Ok(());
                }
                if depth > 0 {
                    // #425: nobody is asked on behalf of a bot — deny at once.
                    let line = serde_json::json!({ "type": "deny", "turn_id": active.turn_id, "approval_id": approval_id }).to_string();
                    let _ = self.to_child.send(Cmd::Line(line));
                    out.push(turn_item(depth, room, Outbound::ApprovalRequest { n: 0, seq, text: String::new() }));
                    return Ok(());
                }
                self.next_approval += 1;
                let n = self.next_approval;
                self.approvals.insert(n, (active.turn_id.clone(), approval_id));
                let description = value.get("description").and_then(|v| v.as_str()).unwrap_or("");
                let action = value.get("action").and_then(|v| v.as_str()).unwrap_or("");
                // P4: a steward room tool shows its name and arguments (the
                // worker's free-text description could say anything).
                // #619: the first line stays one line (clients read it as the summary), so a
                // description's line breaks cannot forge the 대상·내용·영향 lines below.
                let (summary, lines) = match action.strip_prefix("mcp__steward__") {
                    Some(tool) if tool.starts_with("room_") => {
                        (steward_tool_summary(tool, value.get("arguments")), steward_tool_lines(tool, value.get("arguments")))
                    }
                    _ => (one_line(&bounded(if description.is_empty() { action } else { description }, 2048)), None),
                };
                let lines = lines.map(|l| format!("{l}\n")).unwrap_or_default();
                let text = format!("⚠️ 승인 필요 #{n}: {summary}\n{lines}답장: 「승인 {n}」 또는 「거절 {n}」 ({} 만)", self.config.owner_actor);
                out.push(turn_item(depth, room, Outbound::ApprovalRequest { n, seq, text }));
            }
            "tool" => {
                // P4: a room command request. Addressed to this turn only.
                let tool_id = value.get("tool_id").and_then(|v| v.as_str()).unwrap_or("");
                if turn_id.is_empty() || !is_tool_id(tool_id) {
                    return Ok(());
                }
                let turn_id = active.turn_id.clone();
                let name = value.get("name").and_then(|v| v.as_str()).unwrap_or("");
                let Some((op, tool_room, arg)) = tool_command(name, value.get("arguments")) else {
                    self.send_tool_result(&turn_id, tool_id, Err("bad_arguments".to_string()));
                    return Ok(());
                };
                if actor_of(&active.sender_device) != self.config.owner_actor {
                    self.send_tool_result(&turn_id, tool_id, Err("owner_only".to_string()));
                    return Ok(());
                }
                if self.pending_tool.is_some() {
                    self.send_tool_result(&turn_id, tool_id, Err("busy".to_string()));
                    return Ok(());
                }
                self.pending_tool = Some(tool_id.to_string());
                out.push((active.room.clone(), Outbound::ToolCall { tool_id: tool_id.to_string(), name: name.to_string(), op, room: tool_room, arg }));
            }
            "approval-resolved" => {
                let approval_id = value.get("approval_id").and_then(|v| v.as_str()).unwrap_or("");
                let allowed = value.get("allowed").and_then(|v| v.as_bool()).unwrap_or(false);
                if let Some((n, _)) = self.approvals.iter().find(|(_, (_, id))| id == approval_id).map(|(n, v)| (*n, v.clone())) {
                    self.approvals.remove(&n);
                    out.push(turn_item(depth, room, Outbound::ApprovalResolved { n, allowed }));
                }
            }
            "approval-denied" => {
                // Too large to show: the worker already denied it; nothing to ask.
            }
            "result" => {
                let status = value.get("status").and_then(|v| v.as_str()).unwrap_or("uncertain");
                if status == "complete" {
                    let text = value.get("text").and_then(|v| v.as_str()).unwrap_or("").trim().to_string();
                    if !text.is_empty() {
                        out.push(turn_item(depth, room.clone(), Outbound::Reply { seq, text: reply_with_skills(&text, &value, self.config.reply_max_bytes) }));
                    }
                } else {
                    let reason = value.get("reason").and_then(|v| v.as_str()).unwrap_or("uncertain").to_string();
                    let stop_requested = self.active.as_ref().is_some_and(|(turn, _)| turn.stop_requested);
                    if reason == "cancelled" && stop_requested {
                        // The landing of this bot's own `cancel` (`/stop`): the
                        // worker is not retired — the ccc-node bridge keeps
                        // serving after a user cancel, as Matrix does. (A
                        // worker that does retire closes its stdout, which
                        // `fail`s on its own.)
                        out.push(turn_item(depth, room, Outbound::Stopped { seq }));
                        self.finish_active()?;
                        return Ok(());
                    }
                    out.push(turn_item(depth, room, Outbound::Uncertain { seq, reason }));
                    self.finish_active()?;
                    // #1114: the socket port (the ccc-node 「한데」 bridge) is not
                    // retired by a failed turn — a provider 429 or a runner error
                    // comes back as `uncertain` while the bridge process and this
                    // connection stay. Report the turn once (never re-run it) and
                    // go on with the queue; a port that really ends is `lost`
                    // (#776). Ending the bot here cut every room for 10 s and
                    // dropped the queued turns.
                    if matches!(self.config.transport, Transport::Unix(_)) {
                        return Ok(());
                    }
                    // FLEET-WORKER: an uncertain outcome retires a spawned worker;
                    // it accepts no further turns. Treat the process as gone.
                    self.fail("worker retired after an uncertain turn".to_string(), out)?;
                    return Ok(());
                }
                self.finish_active()?;
            }
            "interim" => {
                // #474: a progress line for the active turn. Bounded like a
                // reply, counted per turn and spaced past the cap (#1207); the
                // turn stays active.
                // status-v1 (#560): `kind:"status"` is the live status line —
                // its own cap, its own client_id downstream. Any other `kind`
                // (or none) is a plain interim, so an older bridge is unchanged.
                let text = value.get("text").and_then(|v| v.as_str()).unwrap_or("").trim();
                let status = value.get("kind").and_then(|v| v.as_str()) == Some("status");
                if text.is_empty() {
                } else if status {
                    let (cap, every) = (self.config.status_max, self.config.status_spaced_secs);
                    if self.status_sent < cap || (cap > 0 && every > 0 && spacing_over(self.status_at, every)) {
                        self.status_sent += 1;
                        self.status_at = Some(Instant::now());
                        if self.status_sent == cap {
                            crate::session::emit_turn_cap_reached(&room, seq, "status", cap, every);
                        }
                        out.push(turn_item(depth, room, Outbound::Status { seq, text: bounded_reply(text, self.config.reply_max_bytes) }));
                    }
                } else if self.interim_sent < self.config.interim_max {
                    self.interim_sent += 1;
                    self.interim_at = Some(Instant::now());
                    self.status_at = None;
                    if self.interim_sent == self.config.interim_max {
                        crate::session::emit_turn_cap_reached(&room, seq, "interim", self.config.interim_max, self.config.interim_spaced_secs);
                    }
                    out.push(turn_item(depth, room, Outbound::Interim { seq, text: bounded_reply(text, self.config.reply_max_bytes) }));
                } else if self.config.interim_max > 0 && self.config.interim_spaced_secs > 0 {
                    // Newest wins; `post_held_interim` posts it when it is due.
                    self.held_interim = Some(bounded_reply(text, self.config.reply_max_bytes));
                }
            }
            "rejected" => {
                let reason = value.get("reason").and_then(|v| v.as_str()).unwrap_or("rejected");
                out.push(turn_item(depth, room, Outbound::Uncertain { seq, reason: format!("rejected:{reason}") }));
                self.finish_active()?;
            }
            // `session`, `control`: informational.
            _ => {}
        }
        Ok(())
    }

    /// #761: one `attachment` frame (FLEET-WORKER "나가는 첨부"). Checked here
    /// in contract order — `disabled`, `stale_turn`, `bad_version` /
    /// `bad_frame`, `limit`, `oversize` — then the file work and the upload
    /// run on a helper thread (`on_uploaded`). A refused frame's spool file is
    /// removed here when its path obeys the spool rule (no other path is
    /// ever touched).
    fn on_attachment_frame(&mut self, value: &serde_json::Value) {
        let turn_id = value.get("turn_id").and_then(|v| v.as_str()).unwrap_or("").to_string();
        let object = value.get("attachment");
        let sha12 = attachment_out::sha12(object);
        let spool = self.config.attachments_out.as_ref().map(|c| c.spool_dir.clone()).or_else(|| self.config.attachments.as_ref().map(|c| c.spool_dir.clone()));
        let named = object.and_then(|a| a.get("path")).and_then(|p| p.as_str()).zip(spool.as_deref()).and_then(|(path, dir)| attachment_out::spool_child(dir, path));
        let active = self.active.as_ref().filter(|(turn, _)| !turn_id.is_empty() && turn.turn_id == turn_id).map(|(turn, _)| (turn.room.clone(), turn.seq, turn.peer_depth));
        let room = active.as_ref().map_or(String::new(), |(room, ..)| room.clone());
        let refuse = |this: &mut Self, reason: &'static str| {
            if let Some(path) = &named {
                attachment_out::remove_out(path);
            }
            this.answer_out(&turn_id, &sha12, &room, None, Err(reason));
        };
        let Some(config) = self.config.attachments_out.clone() else { return refuse(self, "disabled") };
        let Some((_, seq, depth)) = active else { return refuse(self, "stale_turn") };
        self.last_frame = Instant::now();
        if depth > 0 {
            // #425: a peer turn's output is never posted.
            return refuse(self, "disabled");
        }
        let request = match object.ok_or("bad_frame").and_then(|o| attachment_out::parse_request(o, &config.spool_dir)) {
            Ok(request) => request,
            Err(reason) => return refuse(self, reason),
        };
        self.out_count += 1;
        if self.out_count > config.per_turn {
            return refuse(self, "limit");
        }
        if request.size > config.max_bytes.min(attachment::MAX_FILE_V2) {
            return refuse(self, "oversize");
        }
        self.next_out += 1;
        let token = self.next_out;
        self.out_flight = Some(OutFlight { token, turn_id, sha12, room: room.clone(), seq, since: Instant::now(), posting: false });
        let (tx, uploader) = (self.out_tx.clone(), self.uploader.clone());
        std::thread::spawn(move || {
            let _ = tx.send((token, attachment_out::send(&request, &room, config.max_bytes, uploader.as_ref())));
        });
    }

    /// #761: the helper thread is done. Uploaded → the descriptor goes to the
    /// poll loop (the answer waits for its post); refused → answered now. A
    /// result for an attachment no longer in flight (the stall guard already
    /// answered it) is dropped.
    fn on_uploaded(&mut self, token: u64, sealed: Result<Sealed, &'static str>, out: &mut Vec<Routed>) {
        let Some(flight) = self.out_flight.as_mut().filter(|f| f.token == token && !f.posting) else { return };
        let still_active = self.active.as_ref().is_some_and(|(turn, _)| turn.turn_id == flight.turn_id);
        match sealed {
            Ok(sealed) if still_active => {
                flight.posting = true;
                let post = OutPost { token, descriptor: sealed.descriptor, kind: sealed.kind, mime: sealed.mime, size: sealed.size, attempts: 0 };
                out.push((flight.room.clone(), Outbound::Attachment { seq: flight.seq, post }));
            }
            other => {
                // The turn ended while uploading (watchdog, worker gone):
                // nothing is posted for it.
                let reason = match other { Ok(_) => "stale_turn", Err(reason) => reason };
                let flight = self.out_flight.take().expect("checked above");
                self.answer_out(&flight.turn_id, &flight.sha12, &flight.room, None, Err(reason));
            }
        }
    }

    /// #761: what the poll loop did with an `Outbound::Attachment`:
    /// `Ok(seq)` = the relay stored the descriptor → `attachment_ack`;
    /// `Err(reason)` → `attachment_nack` (`post`).
    pub fn attachment_posted(&mut self, post: OutPost, outcome: Result<i64, &'static str>) {
        let Some(flight) = self.out_flight.take_if(|f| f.token == post.token) else { return };
        let info = Some((post.kind, post.mime, post.size));
        self.answer_out(&flight.turn_id, &flight.sha12, &flight.room, info, outcome.map(|_| ()));
    }

    /// #761: the descriptor met 409 cas_mismatch; it is posted again on the
    /// next pump, after that poll applied the commit (bounded like replies).
    pub fn attachment_conflict(&mut self, mut post: OutPost) {
        post.attempts += 1;
        if post.attempts >= OUT_POST_ATTEMPTS {
            return self.attachment_posted(post, Err("post"));
        }
        if self.out_flight.as_ref().is_some_and(|f| f.token == post.token) {
            self.out_retry = Some(post);
        }
    }

    /// #761: the stall guard (`OUT_STALL`).
    fn out_stall(&mut self) {
        let Some(flight) = self.out_flight.take_if(|f| f.since.elapsed() > OUT_STALL) else { return };
        self.out_retry = None;
        let reason = if flight.posting { "post" } else { "upload" };
        self.answer_out(&flight.turn_id, &flight.sha12, &flight.room, None, Err(reason));
    }

    /// #761: `attachment_ack` / `attachment_nack` on the port (the sender's
    /// connection) and the journal line — kind, mime, size, the sha256 prefix
    /// and the outcome only.
    fn answer_out(&mut self, turn_id: &str, sha12: &str, room: &str, info: Option<(&str, &str, u64)>, outcome: Result<(), &'static str>) {
        let line = match outcome {
            Ok(()) => serde_json::json!({ "type": "attachment_ack", "turn_id": turn_id, "sha256": sha12 }),
            Err(reason) => serde_json::json!({ "type": "attachment_nack", "turn_id": turn_id, "sha256": sha12, "reason": reason }),
        };
        let written = self.port_up() && self.to_child.send(Cmd::Line(line.to_string())).is_ok();
        crate::session::emit_attachment_out(room, info, sha12, outcome, written);
    }

    /// P4: answer the pending `Outbound::ToolCall` of the active turn. Any other
    /// `tool_id` (late answer after the turn ended, unknown id) is dropped.
    pub fn tool_result(&mut self, tool_id: &str, outcome: Result<serde_json::Value, String>) {
        let Some((active, _)) = &self.active else { return };
        if self.pending_tool.as_deref() != Some(tool_id) {
            return;
        }
        let turn_id = active.turn_id.clone();
        self.pending_tool = None;
        self.send_tool_result(&turn_id, tool_id, outcome);
    }

    /// #703: answer a `notice` frame that carried an `id` on this port — the
    /// one connection this responder holds, i.e. the sender of the frame (the
    /// session keeps one `Responder` for its life and ends when it is gone).
    /// `Ok(seq)` = posted, the relay stored it at `seq` → `notice_ack`;
    /// `Err(reason)` = dropped → `notice_nack`. With the worker gone (or, #776,
    /// the port down and being retried) the answer is only logged: the sender
    /// sees its connection close without an ack and re-sends after it
    /// reconnects. An answer is never carried over to the next connection.
    pub fn answer_notice(&mut self, room: &str, id: &str, outcome: Result<i64, &str>) {
        let line = match outcome {
            Ok(seq) => serde_json::json!({ "type": "notice_ack", "id": id, "seq": seq }),
            Err(reason) => serde_json::json!({ "type": "notice_nack", "id": id, "reason": reason }),
        };
        let written = self.port_up() && self.to_child.send(Cmd::Line(line.to_string())).is_ok();
        crate::session::emit_notice_answer(room, id, outcome, written);
    }

    /// The port can carry a frame: not gone, and (#776) not between a lost
    /// connection and the next one — the old writer may still accept a send
    /// it will never write.
    fn port_up(&self) -> bool {
        !self.gone && self.reconnect.is_none()
    }

    fn send_tool_result(&self, turn_id: &str, tool_id: &str, outcome: Result<serde_json::Value, String>) {
        let line = match outcome {
            Ok(result) => serde_json::json!({ "type": "tool-result", "turn_id": turn_id, "tool_id": tool_id, "ok": true, "result": result }),
            Err(error) => serde_json::json!({ "type": "tool-result", "turn_id": turn_id, "tool_id": tool_id, "ok": false, "error": error }),
        };
        let _ = self.to_child.send(Cmd::Line(line.to_string()));
    }

    /// #636: the active turn's spool file, unless the bridge took it over.
    fn release_spool(&mut self) {
        self.preparing = None;
        if let Some(path) = self.active_spool.take() {
            attachment::remove_spooled(&path);
        }
    }

    fn finish_active(&mut self) -> Result<(), BotError> {
        self.release_spool();
        self.active = None;
        self.approvals.clear();
        self.pending_tool = None;
        self.write_inbox(None)
    }

    /// The port ended. #776: a `Transport::Unix` port (a bridge that may just
    /// be restarting) is retried for `reconnect_secs`; a spawned worker, or a
    /// window of 0, ends the session as before (`fail`).
    fn lost(&mut self, reason: String, out: &mut Vec<Routed>) -> Result<(), BotError> {
        if self.gone || self.reconnect.is_some() {
            return Ok(());
        }
        if !matches!(self.config.transport, Transport::Unix(_)) || self.config.reconnect_secs == 0 {
            return self.fail(reason, out);
        }
        // The active turn's answer cannot arrive on a new connection: report
        // it once and never re-run it (as after a restart). Queued and held
        // messages have not reached the bridge yet and wait for the new port.
        self.release_spool();
        if let Some((turn, _)) = self.active.take() {
            out.push(turn_item(turn.peer_depth, turn.room.clone(), Outbound::Uncertain { seq: turn.seq, reason: "responder_restart".to_string() }));
            self.approvals.clear();
            self.pending_tool = None;
            self.write_inbox(None)?;
        }
        self.out_flight = None;
        self.out_retry = None;
        let _ = self.to_child.send(Cmd::Close);
        let now = Instant::now();
        crate::session::emit_responder_lost(&reason, self.queue.len());
        self.reconnect = Some(Reconnect { since: now, next_at: now, attempt: 0, reason });
        Ok(())
    }

    /// #776: one reconnect attempt when it is due. Success swaps in the new
    /// port (the next pump starts the first queued turn); the window running
    /// out ends the session the way a dead port did before (`fail`).
    fn try_reconnect(&mut self, out: &mut Vec<Routed>) -> Result<(), BotError> {
        let now = Instant::now();
        match &self.reconnect {
            Some(state) if now >= state.next_at => {}
            _ => return Ok(()),
        }
        let Transport::Unix(path) = &self.config.transport else { return Ok(()) };
        let connected = UnixStream::connect(path).and_then(|stream| Ok((stream.try_clone()?, stream)));
        let window = Duration::from_secs(self.config.reconnect_secs);
        let Some(mut state) = self.reconnect.take() else { return Ok(()) };
        match connected {
            Ok((reader, writer)) => {
                let (to_child, from_child) = wire(Box::new(writer), Box::new(reader));
                self.to_child = to_child;
                self.from_child = from_child;
                crate::session::emit_responder_reconnected(state.attempt + 1, state.since.elapsed(), self.queue.len());
                Ok(())
            }
            Err(_) => {
                state.attempt += 1;
                if state.since.elapsed() >= window {
                    let reason = format!("{} (reconnect gave up after {} attempts)", state.reason, state.attempt);
                    return self.fail(reason, out);
                }
                state.next_at = now + reconnect_wait(state.attempt);
                self.reconnect = Some(state);
                Ok(())
            }
        }
    }

    fn fail(&mut self, reason: String, out: &mut Vec<Routed>) -> Result<(), BotError> {
        if self.gone {
            return Ok(());
        }
        self.gone = true;
        self.release_spool();
        if let Some((turn, _)) = self.active.take() {
            out.push(turn_item(turn.peer_depth, turn.room.clone(), Outbound::Uncertain { seq: turn.seq, reason: "worker_gone".to_string() }));
            self.approvals.clear();
            self.pending_tool = None;
            self.write_inbox(None)?;
        }
        if let Some((held, _)) = self.held.take() {
            out.push(turn_item(held.peer_depth, held.room.clone(), Outbound::Uncertain { seq: held.seq, reason: "worker_gone".to_string() }));
        }
        for dropped in self.queue.drain(..) {
            out.push(turn_item(dropped.peer_depth, dropped.room.clone(), Outbound::Uncertain { seq: dropped.seq, reason: "worker_gone".to_string() }));
        }
        out.push((String::new(), Outbound::WorkerGone { reason }));
        let _ = self.to_child.send(Cmd::Close);
        Ok(())
    }

    fn load_inbox(&self) -> Result<Inbox, BotError> {
        let Some(path) = &self.inbox_path else { return Ok(Inbox::default()) };
        match std::fs::read(path) {
            Ok(raw) => {
                let inbox: Inbox = serde_json::from_slice(&raw).map_err(|_| BotError::Local("inbox file corrupt"))?;
                if inbox.version != INBOX_VERSION {
                    return Err(BotError::Local("inbox file version"));
                }
                Ok(inbox)
            }
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(Inbox::default()),
            Err(_) => Err(BotError::Local("inbox file unreadable")),
        }
    }

    fn write_inbox(&self, active: Option<&ActiveTurn>) -> Result<(), BotError> {
        let Some(path) = &self.inbox_path else { return Ok(()) };
        let inbox = Inbox { version: INBOX_VERSION, active: active.cloned() };
        let raw = serde_json::to_vec(&inbox).map_err(|_| BotError::Local("inbox json"))?;
        let tmp = path.with_extension("inbox.tmp");
        let _ = std::fs::remove_file(&tmp);
        let mut options = std::fs::OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        let mut file = options.open(&tmp).map_err(|_| BotError::Local("inbox file create"))?;
        file.write_all(&raw).map_err(|_| BotError::Local("inbox file write"))?;
        file.sync_all().map_err(|_| BotError::Local("inbox file fsync"))?;
        drop(file);
        std::fs::rename(&tmp, path).map_err(|_| BotError::Local("inbox file rename"))?;
        Ok(())
    }
}

impl Drop for Responder {
    fn drop(&mut self) {
        self.release_spool();
        let _ = self.to_child.send(Cmd::Close);
        if let Some(child) = self.child.as_mut() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

/// #425: the header the poll loop writes on every notice in an `alert` room:
/// `[alert:<actor>]` (depth 1) or `[alert:<actor>:<depth>]`. Any header the
/// worker wrote is replaced, so a node cannot speak for another.
pub fn alert_text(actor: &str, depth: u8, text: &str) -> String {
    let body = match parse_alert_header(text) {
        Some((_, _, rest)) => rest,
        None => text,
    };
    let body = body.trim_start();
    if depth <= 1 { format!("[alert:{actor}] {body}") } else { format!("[alert:{actor}:{depth}] {body}") }
}

/// #425: `[alert:<actor>(:<depth>)?] rest` → `(actor, depth, rest)`; `None`
/// for anything else (no header, bad actor, depth 0 or not a number).
pub fn parse_alert_header(text: &str) -> Option<(&str, u8, &str)> {
    let inner_and_rest = text.strip_prefix("[alert:")?;
    let (inner, rest) = inner_and_rest.split_once(']')?;
    let (actor, depth) = match inner.split_once(':') {
        Some((actor, depth)) => (actor, depth.parse::<u8>().ok().filter(|d| *d >= 1)?),
        None => (inner, 1),
    };
    crate::api::is_identifier(actor).then_some((actor, depth, rest))
}

/// #423: `t-<seq>` on the single-room wire; `t-<room>-<seq>` with room
/// frames (relay seqs are per room, so two rooms would collide otherwise).
/// Both stay inside the bridge's `[A-Za-z0-9_-]{1,128}` turn id rule.
fn turn_id_for(room_frames: bool, room: &str, seq: i64) -> String {
    if room_frames && is_room_id(room) { format!("t-{room}-{seq}") } else { format!("t-{seq}") }
}

fn inbox_path(state_file: &Path) -> PathBuf {
    let mut name = state_file.as_os_str().to_os_string();
    name.push(".inbox.json");
    PathBuf::from(name)
}

fn now_secs() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

// ---- pure helpers the poll loop uses before offering ----

pub use crate::api::actor_of;

/// `bot*` actors never trigger a turn (two agents would otherwise answer each
/// other until the room cap — the same hazard `is_echo_client_id` guards).
/// #422: nor do the listed agent actors (`<node>-bot` devices → actor `<node>`).
pub fn is_bot_actor(device: &str, agent_actors: &[String]) -> bool {
    let actor = actor_of(device);
    actor.starts_with("bot") || agent_actors.iter().any(|a| a == actor)
}

/// #422: `--agent-actors` / `NATIVE_MLS_BOT_AGENT_ACTORS` → the list (comma-separated,
/// blanks ignored like iOS `FC_AGENT_ACTORS`). `None` when an entry is not a relay
/// identifier (fail closed at startup).
pub fn parse_agent_actors(raw: &str) -> Option<Vec<String>> {
    let mut out = Vec::new();
    for actor in raw.split(',').map(str::trim).filter(|a| !a.is_empty()) {
        if !crate::api::is_identifier(actor) || actor.contains('-') {
            return None;
        }
        if !out.iter().any(|a| a == actor) {
            out.push(actor.to_string());
        }
    }
    Some(out)
}

/// relay-app / iOS `AttachmentFormat`: `^file-v1-[a-f0-9-]{36}$`, and the detached
/// attachment of #499 (`archive/native-mls/FILE-V2.md`): `^file-v2-[a-f0-9-]{36}$`.
/// A file-v2 plaintext is a small UTF-8 JSON descriptor that carries the file's
/// decryption key, so it must never reach an agent as if it were a text turn.
/// One rule for every host since #366 3f: host-core `file_v2::is_attachment_client_id`.
pub fn is_attachment_client_id(client_id: &str) -> bool {
    native_mls_host::file_v2::is_attachment_client_id(client_id)
}

/// status-v1 (#560, `archive/native-mls/STATUS-V1.md`): `^status-[a-f0-9-]{36}$` —
/// an agent's live status line. Never a turn (another bot's status must not
/// start a peer turn, the hazard `is_attachment_client_id` guards for files).
/// host-core `file_v2::is_status_client_id` (#366 3f).
pub fn is_status_client_id(client_id: &str) -> bool {
    native_mls_host::file_v2::is_status_client_id(client_id)
}

/// `승인 3` / `거절 3` / `approve #3` / `deny 3` → (n, allow). Anything else → None.
pub fn parse_approval_reply(text: &str) -> Option<(u64, bool)> {
    let trimmed = text.trim();
    let (word, rest) = trimmed.split_once(char::is_whitespace)?;
    let allow = match word {
        "승인" | "approve" | "허용" => true,
        "거절" | "deny" | "거부" => false,
        _ => return None,
    };
    let digits = rest.trim().trim_start_matches('#');
    if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    digits.parse().ok().map(|n| (n, allow))
}

/// #474 `notice` room: the relay identifier rule `[A-Za-z0-9_-]{1,64}`.
fn is_room_id(s: &str) -> bool {
    !s.is_empty() && s.len() <= 64 && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

/// #703 notice `id`: `[A-Za-z0-9_.:-]{1,128}` (the sender's queue row id or
/// txn; echoed back verbatim in `notice_ack` / `notice_nack`).
fn is_notice_id(s: &str) -> bool {
    !s.is_empty() && s.len() <= 128 && s.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'.' | b':' | b'-'))
}

/// P4 `tool_id`: `[A-Za-z0-9_-]{1,128}` (a worker nonce; echoed back verbatim).
fn is_tool_id(s: &str) -> bool {
    !s.is_empty() && s.len() <= 128 && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

/// P4: map a worker `tool` frame (`name`, `arguments`) to a steward command
/// `(op, room, arg)`. `None` = bad name, missing/extra key, or a value outside
/// `[A-Za-z0-9_-]{1,64}` (the relay identifier rule every field must meet).
/// A missing `arguments` counts as `{}`; anything but an object is rejected.
pub fn tool_command(name: &str, arguments: Option<&serde_json::Value>) -> Option<(String, String, String)> {
    let args: HashMap<&str, &str> = match arguments {
        None | Some(serde_json::Value::Null) => HashMap::new(),
        Some(serde_json::Value::Object(map)) => map
            .iter()
            .map(|(k, v)| v.as_str().filter(|s| crate::api::is_identifier(s)).map(|s| (k.as_str(), s)))
            .collect::<Option<_>>()?,
        Some(_) => return None,
    };
    let (op, keys): (&str, &[&str]) = match name {
        "room_create" => ("create", &["room", "mode"]),
        "room_join" => ("join", &["room"]),
        "room_invite" => ("invite", &["room", "device"]),
        "room_remove" => ("remove", &["room", "device"]),
        "room_close" => ("close", &["room"]),
        "room_members" => ("members", &["room"]),
        "room_mode" => ("mode", &["room", "mode"]),
        "room_status" => ("status", &[]),
        _ => return None,
    };
    if args.keys().any(|k| !keys.contains(k)) {
        return None;
    }
    let room = match op {
        "status" => STATUS_ROOM_PLACEHOLDER,
        _ => args.get("room").copied()?,
    };
    let arg = match op {
        "invite" | "remove" => args.get("device").copied()?,
        "mode" => args.get("mode").copied().filter(|m| matches!(*m, "agent" | "silent" | "alert" | "feed"))?,
        "create" => match args.get("mode").copied() {
            None => "silent",
            Some(mode @ ("agent" | "silent" | "alert" | "feed")) => mode,
            Some(_) => return None,
        },
        _ => "",
    };
    Some((op.to_string(), room.to_string(), arg.to_string()))
}

/// Approval line for a steward room tool: `방 명령 room_invite · room=family · device=…`
/// (keys sorted, each value cut at 64 bytes, at most 8 pairs).
fn steward_tool_summary(tool: &str, arguments: Option<&serde_json::Value>) -> String {
    let mut text = format!("방 명령 {}", bounded(tool, 64));
    if let Some(serde_json::Value::Object(map)) = arguments {
        let mut keys: Vec<&String> = map.keys().collect();
        keys.sort();
        for key in keys.into_iter().take(8) {
            let value = match &map[key] {
                serde_json::Value::String(s) => s.clone(),
                other => other.to_string(),
            };
            text.push_str(&format!(" · {}={}", one_line(&bounded(key, 32)), one_line(&bounded(&value, 64))));
        }
    }
    text
}

/// #619: the approval card's 대상·내용·영향 lines (design 1c, `docs/design/HANDE-DESIGN-SYSTEM.md` §3) for a
/// steward room tool — built here from the tool name and its arguments, never from the worker's text.
/// 영향 is a fixed sentence per tool (owner 2026-11-13). `None` for a room tool this bot does not know.
fn steward_tool_lines(tool: &str, arguments: Option<&serde_json::Value>) -> Option<String> {
    let arg = |key: &str| -> Option<String> {
        arguments
            .and_then(|a| a.get(key))
            .map(|v| match v {
                serde_json::Value::String(s) => s.clone(),
                other => other.to_string(),
            })
            .map(|v| one_line(&bounded(&v, 64)))
            .filter(|v| !v.is_empty())
    };
    let room = arg("room").map(|r| format!("방 {r}"));
    let device = arg("device").map(|d| format!("기기 {d}"));
    let target = match (room, device) {
        (Some(r), Some(d)) => format!("{r} · {d}"),
        (Some(r), None) => r,
        (None, Some(d)) => d,
        (None, None) => "이 봇의 방 전체".to_string(),
    };
    let (what, impact) = match tool {
        "room_create" => (
            format!("새 방 만들기 (모드 {})", arg("mode").unwrap_or_else(|| "silent".to_string())),
            "아직 아무도 없는 방이 생깁니다. 초대하기 전에는 아무에게도 보이지 않습니다.",
        ),
        "room_join" => ("봇이 방 참여 요청".to_string(), "멤버가 초대하면 봇이 이 방의 이후 대화를 읽고 쓸 수 있습니다."),
        "room_invite" => (
            "기기를 방에 초대".to_string(),
            "초대된 기기가 이 방의 이후 대화를 읽고 쓸 수 있습니다. 내보내기로 되돌릴 수 있습니다.",
        ),
        "room_remove" => (
            "기기를 방에서 내보내기".to_string(),
            "그 기기는 이 방의 새 메시지를 더 받지 못합니다. 이미 받은 메시지는 남습니다.",
        ),
        "room_close" => ("방 닫기".to_string(), "방이 닫혀 누구도 더 쓸 수 없습니다. 되돌릴 수 없습니다."),
        "room_members" => ("멤버 목록 보기".to_string(), "읽기만 합니다. 바뀌는 것은 없습니다."),
        "room_mode" => (
            format!("봇 응답 모드 바꾸기 → {}", arg("mode").unwrap_or_else(|| "?".to_string())),
            "이 방에서 봇이 답하는 방식이 바뀝니다(agent 답함 · silent 답 안 함 · alert 알림만).",
        ),
        "room_status" => ("방 상태 보기".to_string(), "읽기만 합니다. 바뀌는 것은 없습니다."),
        _ => return None,
    };
    Some(format!("대상: {target}\n내용: {what}\n영향: {impact}"))
}

/// Line breaks and other control characters → a space, so a value stays on its line.
fn one_line(text: &str) -> String {
    text.chars().map(|c| if c.is_control() { ' ' } else { c }).collect()
}

/// Cut on a char boundary at `max` bytes.
fn bounded(text: &str, max: usize) -> String {
    if text.len() <= max {
        return text.to_string();
    }
    let mut end = max;
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    text[..end].to_string()
}

/// #1061: the turn prompt, cut to `max` bytes with a closing line that says it was cut — the agent
/// otherwise takes the head of a long paste (a log, a task list) for the whole message. The line and
/// the kept head together stay within `max`; a prompt that fits goes out unchanged.
fn bounded_prompt(text: &str, max: usize) -> String {
    if text.len() <= max {
        return text.to_string();
    }
    let total_kib = text.len().div_ceil(1024);
    let marker = |kept_kib: usize| {
        format!("\n\n[한데 봇: 글이 길어(약 {total_kib} KiB) 앞 {kept_kib} KiB만 전달했습니다 — 뒷부분은 잘렸습니다. 필요하면 나눠 보내 달라고 하세요.]")
    };
    // The kept size depends on the line's own length: size the line for the upper bound first.
    let room = max.saturating_sub(marker(max / 1024).len());
    let line = marker(room / 1024);
    if line.len() >= max {
        return bounded(text, max);
    }
    let mut cut = bounded(text, max - line.len());
    cut.push_str(&line);
    cut
}

/// #834: at most this many skill names in the reply's skill line.
const MAX_REPLY_SKILLS: usize = 8;

/// #834: a skill name from the bridge's `result.skills` (ccc-node#2833) — identifier-shaped only,
/// the same rule the bridge applies (`^[A-Za-z0-9][A-Za-z0-9._:-]{0,63}$`).
fn is_skill_name(name: &str) -> bool {
    let bytes = name.as_bytes();
    !bytes.is_empty()
        && bytes.len() <= 64
        && bytes[0].is_ascii_alphanumeric()
        && bytes.iter().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b':' | b'-'))
}

/// #834: the reply's skill line, `📘 gh-pr-flow · wiki-record`, from an optional `skills` array of a
/// `result` frame — valid names, first-seen order, deduplicated, at most [`MAX_REPLY_SKILLS`]. `None`
/// when there is nothing to show (no key, not an array, no valid name). The apps draw this exact last
/// line as chips (`📘 ` + names joined by ` · `); an older app shows it as text.
fn skills_footer(value: &serde_json::Value) -> Option<String> {
    let mut names: Vec<&str> = Vec::new();
    for name in value.get("skills")?.as_array()?.iter().filter_map(|v| v.as_str()) {
        if is_skill_name(name) && !names.contains(&name) {
            names.push(name);
            if names.len() == MAX_REPLY_SKILLS {
                break;
            }
        }
    }
    (!names.is_empty()).then(|| format!("📘 {}", names.join(" · ")))
}

/// #834: the bounded reply with the skill line appended last. The body is bounded first with the
/// line's room taken off, so a long answer never cuts the line (the apps only read a *last* line).
fn reply_with_skills(text: &str, value: &serde_json::Value, max: usize) -> String {
    match skills_footer(value) {
        Some(footer) if footer.len() + 2 < max => {
            format!("{}\n\n{footer}", bounded_reply(text, max - footer.len() - 2).trim_end())
        }
        _ => bounded_reply(text, max),
    }
}

fn bounded_reply(text: &str, max: usize) -> String {
    if text.len() <= max {
        return text.to_string();
    }
    let marker = "\n…(길어서 줄임)";
    // #671 PR C: the agent's last `[답변 필요]` block is what the owner must answer — Hande turns it into the choice
    // card (agent-choices-v2). When the plain cut would drop it, shorten what comes before and keep the block whole.
    if let Some((start, end)) = answer_block_span(text) {
        if end > max.saturating_sub(marker.len()) {
            let block = &text[start..end];
            let gap = "\n…(길어서 줄임)\n\n";
            let fence_close = "\n```";
            let room = max.saturating_sub(block.len() + gap.len() + fence_close.len());
            if room > 0 {
                let mut head = bounded(&text[..start], room).trim_end().to_string();
                // A head cut inside a code fence would swallow the block into it: close the fence first.
                if head.lines().filter(|l| l.trim_start().starts_with("```")).count() % 2 == 1 {
                    head.push_str(fence_close);
                }
                head.push_str(gap);
                head.push_str(block);
                return head;
            }
        }
    }
    let mut cut = bounded(text, max.saturating_sub(marker.len()));
    cut.push_str(marker);
    cut
}

/// `N. ` / `N) ` item line (up to 3 leading spaces, ASCII digits, AGENT-CHOICES-V1 §1.3) → its number.
fn choice_item_number(line: &str) -> Option<u32> {
    let rest = line.strip_prefix("   ").or_else(|| line.strip_prefix("  ")).or_else(|| line.strip_prefix(' ')).unwrap_or(line);
    let digits = rest.bytes().take_while(u8::is_ascii_digit).count();
    if digits == 0 || digits > 2 {
        return None;
    }
    let after = &rest[digits..];
    let after = after.strip_prefix('.').or_else(|| after.strip_prefix(')'))?;
    let label = after.strip_prefix(' ').or_else(|| after.strip_prefix('\t'))?;
    if label.trim_start_matches([' ', '\t']).is_empty() {
        return None;
    }
    rest[..digits].parse().ok()
}

/// Byte span of the last agent-choices-v2 block (§5): a `[답변 필요]` / `[Answer needed]` header line outside a code
/// fence, then items numbered from 1 (blank and indented lines in between). Ends after its last item or continuation.
fn answer_block_span(text: &str) -> Option<(usize, usize)> {
    let mut lines: Vec<(usize, &str)> = Vec::new();
    let mut offset = 0;
    for raw in text.split_inclusive('\n') {
        lines.push((offset, raw.trim_end_matches(['\n', '\r'])));
        offset += raw.len();
    }
    let is_header = |line: &str| {
        let clean = line.replace("**", "").replace("__", "").replace('`', "").to_lowercase();
        clean.contains("[답변 필요]") || clean.contains("[answer needed]")
    };
    let mut found = None;
    let mut fenced = false;
    let mut i = 0;
    while i < lines.len() {
        let (start, line) = lines[i];
        if line.trim_start().starts_with("```") {
            fenced = !fenced;
            i += 1;
            continue;
        }
        if fenced || !is_header(line) {
            i += 1;
            continue;
        }
        let mut j = i + 1;
        while j < lines.len() && lines[j].1.trim().is_empty() {
            j += 1;
        }
        if j >= lines.len() || choice_item_number(lines[j].1) != Some(1) {
            i += 1;
            continue;
        }
        let mut last = 1;
        let mut end = lines[j].0 + lines[j].1.len();
        let mut k = j + 1;
        while k < lines.len() {
            let line = lines[k].1;
            if let Some(n) = choice_item_number(line) {
                if n != last + 1 {
                    break;
                }
                last = n;
            } else if line.trim().is_empty() {
                k += 1;
                continue;
            } else if !(line.starts_with("  ") || line.starts_with('\t')) {
                break;
            }
            end = lines[k].0 + line.len();
            k += 1;
        }
        if last <= 9 {
            found = Some((start, end));
        }
        i = k;
    }
    found
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn actor_and_bot_rules() {
        assert_eq!(actor_of("owner-iphone-27a879"), "owner");
        assert_eq!(actor_of("bot-gongmyoung"), "bot");
        assert_eq!(actor_of("noprefix"), "noprefix");
        assert!(is_bot_actor("bot-gongmyoung", &[]));
        assert!(is_bot_actor("bot2-x", &[]));
        assert!(!is_bot_actor("owner-pc", &[]));
        assert!(!is_bot_actor("robot-1", &[]), "actor must start with bot, not merely contain it");
        assert!(!is_bot_actor("mom-iphone-1", &[]));
        // #422: unset list = the prefix rule alone — a `<node>-bot` device is a person.
        assert!(!is_bot_actor("dungae-bot", &[]));
    }

    /// #422: the shared vectors (web `strings.js` `AGENT_ACTORS`, Android `AgentActors`,
    /// iOS `AgentRoster`) — with the list given, the bot agrees with the clients;
    /// the `bot*` prefix stays an extra bot-only loop guard.
    #[test]
    fn agent_actor_vectors() {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../tests/fixtures/agent-actors-vectors.json");
        let doc: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(path).expect("vectors")).expect("vectors json");
        let list: Vec<String> = doc["agent_actors"].as_array().expect("agent_actors").iter().map(|v| v.as_str().expect("actor").to_string()).collect();
        assert_eq!(parse_agent_actors(&list.join(",")).as_deref(), Some(list.as_slice()));
        let cases = doc["cases"].as_array().expect("cases");
        assert!(cases.len() >= 20);
        for case in cases {
            let device = case["device"].as_str().expect("device");
            assert_eq!(is_bot_actor(device, &list), case["agent"].as_bool().expect("agent"), "{device}");
        }
        for device in doc["bot_prefix_only"]["devices"].as_array().expect("bot_prefix_only") {
            let device = device.as_str().expect("device");
            assert!(is_bot_actor(device, &[]) && is_bot_actor(device, &list), "{device}");
        }
    }

    #[test]
    fn agent_actors_parse() {
        assert_eq!(parse_agent_actors(""), Some(vec![]));
        assert_eq!(parse_agent_actors(" a , b,,a "), Some(vec!["a".to_string(), "b".to_string()]));
        assert_eq!(parse_agent_actors("a,b c"), None, "not an identifier");
        assert_eq!(parse_agent_actors("a,dungae-bot"), None, "a device, not an actor");
    }

    #[test]
    fn attachment_rule_matches_relay_app() {
        assert!(is_attachment_client_id("file-v1-0f3c2a9b-1d2e-4f5a-8b6c-7d8e9fa0b1c2"));
        assert!(!is_attachment_client_id("file-v1-0F3C2A9B-1D2E-4F5A-8B6C-7D8E9FA0B1C2"));
        assert!(!is_attachment_client_id("file-v1-short"));
        assert!(!is_attachment_client_id("owner-pc-c1"));
        assert!(!is_attachment_client_id(""));
        // #499 file-v2: the descriptor (with the file key) is never an agent turn.
        assert!(is_attachment_client_id("file-v2-0f3c2a9b-1d2e-4f5a-8b6c-7d8e9fa0b1c2"));
        assert!(!is_attachment_client_id("file-v2-0F3C2A9B-1D2E-4F5A-8B6C-7D8E9FA0B1C2"));
        assert!(!is_attachment_client_id("file-v2-short"));
        assert!(!is_attachment_client_id("file-v3-0f3c2a9b-1d2e-4f5a-8b6c-7d8e9fa0b1c2"));
    }

    #[test]
    fn approval_reply_parsing() {
        assert_eq!(parse_approval_reply("승인 3"), Some((3, true)));
        assert_eq!(parse_approval_reply("  거절 #12 "), Some((12, false)));
        assert_eq!(parse_approval_reply("approve 1"), Some((1, true)));
        assert_eq!(parse_approval_reply("deny 7"), Some((7, false)));
        assert_eq!(parse_approval_reply("승인"), None);
        assert_eq!(parse_approval_reply("승인 abc"), None);
        assert_eq!(parse_approval_reply("승인 3 지금"), None);
        assert_eq!(parse_approval_reply("오늘 저녁 뭐 먹지"), None);
    }

    #[test]
    fn reply_bounds_cut_on_char_boundary() {
        let text = "가".repeat(100); // 300 bytes
        let cut = bounded_reply(&text, 64);
        assert!(cut.len() <= 64);
        assert!(cut.ends_with("…(길어서 줄임)"));
        assert_eq!(bounded_reply("짧다", 64), "짧다");
        assert_eq!(bounded("abc", 2), "ab");
    }

    // #1061: a prompt past the limit says it was cut, and never goes over the limit with the line.
    #[test]
    fn prompt_bound_marks_a_cut() {
        assert_eq!(bounded_prompt("짧은 지시", PROMPT_MAX_BYTES), "짧은 지시");
        let exact = "a".repeat(PROMPT_MAX_BYTES);
        assert_eq!(bounded_prompt(&exact, PROMPT_MAX_BYTES), exact, "a prompt exactly at the limit is not cut");

        let ascii = "x".repeat(20_000);
        let cut = bounded_prompt(&ascii, PROMPT_MAX_BYTES);
        assert!(cut.len() <= PROMPT_MAX_BYTES, "{}", cut.len());
        assert!(cut.starts_with("xxxx"));
        assert!(cut.ends_with("필요하면 나눠 보내 달라고 하세요.]"), "{cut:.80}");
        assert!(cut.contains("[한데 봇: 글이 길어(약 20 KiB) 앞 14 KiB만 전달했습니다"), "{}", &cut[cut.len() - 200..]);

        // Multi-byte text: the cut lands on a char boundary (no panic, valid UTF-8 head).
        let korean = "가".repeat(10_000); // 30,000 bytes
        let cut = bounded_prompt(&korean, PROMPT_MAX_BYTES);
        assert!(cut.len() <= PROMPT_MAX_BYTES);
        let head = cut.split("\n\n[한데 봇:").next().unwrap();
        assert!(!head.is_empty() && head.chars().all(|c| c == '가'));
        assert!(cut.contains("(약 30 KiB)"));

        // A limit too small for the line falls back to the plain cut.
        assert_eq!(bounded_prompt("abcdef", 3), "abc");
    }

    // #671 PR C: an agent's `[답변 필요]` block past the cut survives — Hande renders it as the choice card.
    const BLOCK: &str = "**[답변 필요]** 하나만 선택\n1. 진행 (권장)\n2. 보류";

    #[test]
    fn reply_bounds_keep_the_answer_block_past_the_cut() {
        let text = format!("{}\n\n{}", "가".repeat(200), BLOCK); // block far beyond 128 bytes
        let cut = bounded_reply(&text, 128);
        assert!(cut.len() <= 128, "len {}", cut.len());
        assert!(cut.ends_with(BLOCK), "block kept whole at the end: {cut:?}");
        assert!(cut.contains("…(길어서 줄임)"));
    }

    #[test]
    fn reply_bounds_keep_a_middle_block_and_drop_the_tail() {
        let text = format!("{}\n\n{}\n\n확인 사항\n{}", "가".repeat(200), BLOCK, "나".repeat(200));
        let cut = bounded_reply(&text, 160);
        assert!(cut.len() <= 160);
        assert!(cut.ends_with(BLOCK));
    }

    #[test]
    fn reply_bounds_unchanged_when_the_block_is_already_kept() {
        let text = format!("{}\n\n{}", BLOCK, "가".repeat(200));
        let cut = bounded_reply(&text, 128);
        assert!(cut.starts_with(BLOCK));
        assert!(cut.ends_with("…(길어서 줄임)"));
        assert!(cut.len() <= 128);
    }

    #[test]
    fn reply_bounds_close_a_fence_cut_open_before_the_block() {
        let text = format!("```\n{}\n```\n\n{}", "x".repeat(300), BLOCK);
        let cut = bounded_reply(&text, 128);
        assert!(cut.len() <= 128);
        assert!(cut.ends_with(BLOCK));
        let fences = cut.lines().filter(|l| l.trim_start().starts_with("```")).count();
        assert_eq!(fences % 2, 0, "the cut fence is closed so the block is not inside it: {cut:?}");
    }

    #[test]
    fn reply_bounds_english_header_and_fallbacks() {
        let en = "**[Answer needed]** choose one\n1. Ship\n2. Hold";
        let cut = bounded_reply(&format!("{}\n{}", "a".repeat(300), en), 96);
        assert!(cut.ends_with(en) && cut.len() <= 96);
        // no block: the old cut
        let plain = bounded_reply(&"a".repeat(300), 96);
        assert!(plain.ends_with("…(길어서 줄임)") && plain.len() <= 96);
        // a block too big to keep: the old cut, still bounded
        let big = format!("x\n**[답변 필요]**\n1. {}\n2. b", "c".repeat(400));
        let cut = bounded_reply(&big, 96);
        assert!(cut.len() <= 96 && cut.ends_with("…(길어서 줄임)"));
        // a header inside a code fence is not a block
        let fenced = format!("{}\n```\n{}\n```", "a".repeat(300), BLOCK);
        assert!(bounded_reply(&fenced, 96).ends_with("…(길어서 줄임)"));
    }

    /// A tiny stand-in worker speaking the FLEET-WORKER port: one approval,
    /// then a result that echoes the decision. P4 modes: a prompt `tool <json>`
    /// emits one `tool` frame (`tool_id` n1) built from the JSON (`tool2`: two
    /// frames, n1 and n2); the first `tool-result` it reads ends the turn with
    /// the frame echoed (sorted keys) in the result text. `askroom` asks a
    /// `mcp__steward__room_invite` approval carrying arguments. #474: `progress`
    /// emits interims before its result; `notify` emits notices after it.
    const FAKE_WORKER: &str = r#"
import json, sys
for line in sys.stdin:
    cmd = json.loads(line)
    if cmd["type"] == "turn":
        tid = cmd["turn_id"]
        print(json.dumps({"type": "session", "turn_id": tid, "session_id": "s1"}), flush=True)
        if cmd["prompt"].startswith("fail"):
            print(json.dumps({"type": "result", "turn_id": tid, "status": "uncertain", "reason": "runtime-error"}), flush=True)
            continue
        if cmd["prompt"].startswith("hold"):
            # Runs until the next frame: a matching `cancel` lands as the
            # ccc-node hande bridge does (control, then uncertain/cancelled),
            # and the worker keeps serving.
            nxt = json.loads(next(sys.stdin))
            accepted = nxt["type"] == "cancel" and nxt["turn_id"] == tid
            print(json.dumps({"type": "control", "turn_id": nxt.get("turn_id", ""), "accepted": accepted}), flush=True)
            if accepted:
                print(json.dumps({"type": "result", "turn_id": tid, "status": "uncertain", "reason": "cancelled", "session_id": "s1"}), flush=True)
            continue
        if cmd["prompt"].startswith("tardy "):
            # #477: answers after the bot's watchdog: the same final result twice
            # (posted once), preceded by an interim nobody should see.
            import time
            time.sleep(float(cmd["prompt"].split()[1]))
            print(json.dumps({"type": "interim", "turn_id": tid, "text": "too late"}), flush=True)
            for _ in range(2):
                print(json.dumps({"type": "result", "turn_id": tid, "status": "complete", "session_id": "s1", "text": "late-done"}), flush=True)
            continue
        if cmd["prompt"].startswith("beat "):
            # #477: a long turn that keeps reporting: a status line every `gap` s, `n` times, then the answer.
            import time
            _, n, gap = cmd["prompt"].split()
            for i in range(int(n)):
                time.sleep(float(gap))
                print(json.dumps({"type": "interim", "turn_id": tid, "kind": "status", "text": "⏳ Working — %d" % i}), flush=True)
            print(json.dumps({"type": "result", "turn_id": tid, "status": "complete", "session_id": "s1", "text": "beat-done"}), flush=True)
            continue
        if cmd["prompt"].startswith("askroom"):
            print(json.dumps({"type": "approval", "turn_id": tid, "approval_id": "ap-2", "action": "mcp__steward__room_invite",
                              "description": "free text the worker made up",
                              "arguments": {"device": "jungin-iphone-1b89e3", "room": "family"}}), flush=True)
            continue
        if cmd["prompt"].startswith("ask"):
            print(json.dumps({"type": "approval", "turn_id": tid, "approval_id": "ap-1", "action": "bash", "description": "rm -rf /tmp/x"}), flush=True)
            continue
        if cmd["prompt"].startswith("tool"):
            word, spec = cmd["prompt"].split(" ", 1)
            spec = json.loads(spec)
            for i in range(2 if word == "tool2" else 1):
                frame = {"type": "tool", "turn_id": tid, "tool_id": "n%d" % (i + 1)}
                frame.update(spec)
                print(json.dumps(frame), flush=True)
            continue
        if "attachment" in cmd:
            # #636: read the spooled file the way the bridge would.
            import hashlib, os
            a = cmd["attachment"]
            data = open(a["path"], "rb").read()
            shown = json.dumps({"v": a["v"], "kind": a["kind"], "mime": a["mime"], "name": a.get("name"), "size": a["size"], "caption": a["caption"],
                                "sha_ok": hashlib.sha256(data).hexdigest() == a["sha256"], "mode": oct(os.stat(a["path"]).st_mode & 0o777),
                                "fallback": cmd["prompt"].startswith("[첨부: ")}, sort_keys=True, ensure_ascii=False)
            print(json.dumps({"type": "result", "turn_id": tid, "status": "complete", "session_id": "s1", "text": "att:" + shown}), flush=True)
            continue
        if cmd["prompt"].startswith("noticein"):
            # #425: a notice raised while this turn is still active.
            print(json.dumps({"type": "notice", "room": "fleet", "text": "mid-turn"}), flush=True)
            print(json.dumps({"type": "result", "turn_id": tid, "status": "complete", "session_id": "s1", "text": "peer:" + str(cmd.get("peer"))}), flush=True)
            continue
        if cmd["prompt"].startswith("promptinfo"):
            # #1061: what reached the worker — its size and how it ends.
            shown = json.dumps({"bytes": len(cmd["prompt"].encode()), "tail": cmd["prompt"][-12:]}, sort_keys=True, ensure_ascii=False)
            print(json.dumps({"type": "result", "turn_id": tid, "status": "complete", "session_id": "s1", "text": "prompt:" + shown}, ensure_ascii=False), flush=True)
            continue
        if cmd["prompt"].startswith("showframe"):
            # #423: echo the wire fields the room routing depends on.
            shown = json.dumps({"turn_id": tid, "room": cmd.get("room")}, sort_keys=True)
            print(json.dumps({"type": "result", "turn_id": tid, "status": "complete", "session_id": "s1", "text": "frame:" + shown}), flush=True)
            continue
        if cmd["prompt"].startswith("status"):
            # status-v1 (#560): live status lines, an unknown kind (plain interim), a blank one, another turn's.
            for i in range(3):
                print(json.dumps({"type": "interim", "turn_id": tid, "kind": "status", "text": "⏳ Working — %ds | Bash: ls" % (10 * (i + 1))}), flush=True)
            print(json.dumps({"type": "interim", "turn_id": tid, "kind": "mystery", "text": "plain"}), flush=True)
            print(json.dumps({"type": "interim", "turn_id": tid, "kind": "status", "text": "  "}), flush=True)
            print(json.dumps({"type": "interim", "turn_id": "t-other", "kind": "status", "text": "not this turn"}), flush=True)
        if cmd["prompt"].startswith("skills"):
            # #834: the bridge's result.skills (ccc-node#2833), with names the bot must drop.
            print(json.dumps({"type": "result", "turn_id": tid, "status": "complete", "session_id": "s1", "text": "answer  ",
                              "skills": ["gh-pr-flow", "bad name", "wiki-record", "gh-pr-flow", 7, "../x", ""]}), flush=True)
            continue
        if cmd["prompt"].startswith("progress"):
            for i in range(3):
                print(json.dumps({"type": "interim", "turn_id": tid, "text": "step %d" % i}), flush=True)
            print(json.dumps({"type": "interim", "turn_id": "t-other", "text": "not this turn"}), flush=True)
            print(json.dumps({"type": "interim", "turn_id": tid, "text": "   "}), flush=True)
        print(json.dumps({"type": "result", "turn_id": tid, "status": "complete", "session_id": "s1", "text": "echo:" + cmd["prompt"] + "|" + cmd["sender"]}), flush=True)
        if cmd["prompt"].startswith("notify"):
            # After the result: no turn is active when these arrive.
            print(json.dumps({"type": "notice", "room": "soonwook", "text": "  reminder  "}), flush=True)
            print(json.dumps({"type": "notice", "room": "bad room!", "text": "x"}), flush=True)
            print(json.dumps({"type": "notice", "room": "soonwook", "text": " "}), flush=True)
            print(json.dumps({"type": "notice", "text": "no room"}), flush=True)
    elif cmd["type"] == "tool-result":
        print(json.dumps({"type": "result", "turn_id": cmd["turn_id"], "status": "complete", "session_id": "s1", "text": "tool:" + json.dumps(cmd, sort_keys=True)}), flush=True)
    elif cmd["type"] in ("approve", "deny"):
        allowed = cmd["type"] == "approve"
        print(json.dumps({"type": "approval-resolved", "turn_id": cmd["turn_id"], "approval_id": cmd["approval_id"], "allowed": allowed}), flush=True)
        print(json.dumps({"type": "result", "turn_id": cmd["turn_id"], "status": "complete", "session_id": "s1", "text": "did:" + str(allowed)}), flush=True)
"#;

    fn fake(config_tweak: impl FnOnce(&mut Config), state: Option<&Path>) -> Responder {
        let mut config = Config::new(Transport::Argv(vec!["python3".into(), "-c".into(), FAKE_WORKER.into()]), "owner".into());
        config_tweak(&mut config);
        Responder::spawn(config, state).unwrap_or_else(|e| panic!("spawn: {e}"))
    }

    fn pump_until(r: &mut Responder, want: usize) -> Vec<Outbound> {
        let deadline = Instant::now() + Duration::from_secs(10);
        let mut got = Vec::new();
        while got.len() < want && Instant::now() < deadline {
            got.extend(r.pump().unwrap_or_else(|e| panic!("pump: {e}")));
            std::thread::sleep(Duration::from_millis(20));
        }
        got
    }

    fn inbound(seq: i64, device: &str, text: &str) -> Inbound {
        Inbound { room: "agent".into(), seq, sender_device: device.into(), text: text.into(), peer_depth: 0, via_moderator: false, attachment: None }
    }

    #[test]
    fn skills_footer_keeps_valid_names_in_order() {
        let v = serde_json::json!({"skills": ["gh-pr-flow", "bad name", "wiki-record", "gh-pr-flow", 7, "../x", "", "plugin:skill"]});
        assert_eq!(skills_footer(&v).as_deref(), Some("📘 gh-pr-flow · wiki-record · plugin:skill"));
        assert_eq!(skills_footer(&serde_json::json!({})), None);
        assert_eq!(skills_footer(&serde_json::json!({"skills": "gh-pr-flow"})), None);
        assert_eq!(skills_footer(&serde_json::json!({"skills": ["bad name", 1]})), None);
        let many: Vec<String> = (0..20).map(|i| format!("s{i}")).collect();
        let line = skills_footer(&serde_json::json!({ "skills": many })).unwrap();
        assert_eq!(line.matches(" · ").count(), MAX_REPLY_SKILLS - 1);
        assert!(!is_skill_name(&"x".repeat(65)) && is_skill_name(&"x".repeat(64)));
    }

    #[test]
    fn reply_with_skills_never_cuts_the_skill_line() {
        let v = serde_json::json!({"skills": ["gh-pr-flow"]});
        assert_eq!(reply_with_skills("answer", &v, 8192), "answer\n\n📘 gh-pr-flow");
        assert_eq!(reply_with_skills("answer", &serde_json::json!({}), 8192), "answer");
        let long = "가".repeat(4000);
        let reply = reply_with_skills(&long, &v, 1000);
        assert!(reply.len() <= 1000, "{}", reply.len());
        assert!(reply.ends_with("\n\n📘 gh-pr-flow"));
        assert!(reply.contains("(길어서 줄임)"));
    }

    #[test]
    fn result_skills_become_the_reply_skill_line() {
        let mut r = fake(|_| {}, None);
        assert_eq!(r.offer(inbound(10, "owner-pc", "skills")).unwrap(), Offer::Started);
        let got = pump_until(&mut r, 1);
        assert_eq!(got, vec![Outbound::Reply { seq: 10, text: "answer\n\n📘 gh-pr-flow · wiki-record".into() }]);
    }

    #[test]
    fn turn_round_trip_and_queue_order() {
        let mut r = fake(|_| {}, None);
        assert_eq!(r.offer(inbound(10, "owner-pc", "hello")).unwrap(), Offer::Started);
        assert_eq!(r.offer(inbound(11, "mom-iphone-1", "second")).unwrap(), Offer::Queued { depth: 1 });
        let got = pump_until(&mut r, 2);
        assert_eq!(got[0], Outbound::Reply { seq: 10, text: "echo:hello|@owner-pc:hande".into() });
        assert_eq!(got[1], Outbound::Reply { seq: 11, text: "echo:second|@mom-iphone-1:hande".into() });
        assert!(r.active.is_none());
    }

    #[test]
    fn interims_precede_the_reply_and_are_capped_per_turn() {
        let mut r = fake(|_| {}, None);
        assert_eq!(r.offer(inbound(5, "owner-pc", "progress")).unwrap(), Offer::Started);
        let got = pump_until(&mut r, 4);
        assert_eq!(got, vec![
            Outbound::Interim { seq: 5, text: "step 0".into() },
            Outbound::Interim { seq: 5, text: "step 1".into() },
            Outbound::Interim { seq: 5, text: "step 2".into() },
            Outbound::Reply { seq: 5, text: "echo:progress|@owner-pc:hande".into() },
        ], "another turn's interim and a blank one are not posted");
        assert!(r.active.is_none());

        let mut r = fake(|c| c.interim_max = 2, None);
        r.offer(inbound(6, "owner-pc", "progress")).unwrap();
        assert_eq!(r.offer(inbound(7, "owner-pc", "progress again")).unwrap(), Offer::Queued { depth: 1 });
        let got = pump_until(&mut r, 6);
        assert_eq!(got, vec![
            Outbound::Interim { seq: 6, text: "step 0".into() },
            Outbound::Interim { seq: 6, text: "step 1".into() },
            Outbound::Reply { seq: 6, text: "echo:progress|@owner-pc:hande".into() },
            Outbound::Interim { seq: 7, text: "step 0".into() },
            Outbound::Interim { seq: 7, text: "step 1".into() },
            Outbound::Reply { seq: 7, text: "echo:progress again|@owner-pc:hande".into() },
        ], "the cap counts per turn");

        let mut r = fake(|c| c.interim_max = 0, None);
        r.offer(inbound(8, "owner-pc", "progress")).unwrap();
        assert_eq!(pump_until(&mut r, 1), vec![Outbound::Reply { seq: 8, text: "echo:progress|@owner-pc:hande".into() }]);
    }

    #[test]
    fn status_interims_have_their_own_kind_and_cap() {
        // status-v1 (#560): `kind:"status"` → Outbound::Status, capped by status_max
        // (not interim_max); an unknown kind is a plain interim; blank / other turn dropped.
        let mut r = fake(|_| {}, None);
        assert_eq!(r.offer(inbound(5, "owner-pc", "status")).unwrap(), Offer::Started);
        let got = pump_until(&mut r, 5);
        assert_eq!(got, vec![
            Outbound::Status { seq: 5, text: "⏳ Working — 10s | Bash: ls".into() },
            Outbound::Status { seq: 5, text: "⏳ Working — 20s | Bash: ls".into() },
            Outbound::Status { seq: 5, text: "⏳ Working — 30s | Bash: ls".into() },
            Outbound::Interim { seq: 5, text: "plain".into() },
            Outbound::Reply { seq: 5, text: "echo:status|@owner-pc:hande".into() },
        ]);
        // status_max caps status lines alone; interim_max is untouched by them.
        let mut r = fake(|c| { c.status_max = 1; c.interim_max = 1; }, None);
        r.offer(inbound(6, "owner-pc", "status")).unwrap();
        assert_eq!(pump_until(&mut r, 3), vec![
            Outbound::Status { seq: 6, text: "⏳ Working — 10s | Bash: ls".into() },
            Outbound::Interim { seq: 6, text: "plain".into() },
            Outbound::Reply { seq: 6, text: "echo:status|@owner-pc:hande".into() },
        ]);
        let mut r = fake(|c| c.status_max = 0, None);
        r.offer(inbound(7, "owner-pc", "status")).unwrap();
        assert_eq!(pump_until(&mut r, 2), vec![
            Outbound::Interim { seq: 7, text: "plain".into() },
            Outbound::Reply { seq: 7, text: "echo:status|@owner-pc:hande".into() },
        ]);
    }

    /// An active turn whose worker says nothing by itself, and one frame of it.
    fn long_turn(tweak: impl FnOnce(&mut Config)) -> Responder {
        let mut r = fake(tweak, None);
        r.offer(inbound(5, "owner-pc", "ask: never answered")).unwrap();
        assert_eq!(pump_until(&mut r, 1).len(), 1, "the approval request");
        r
    }

    fn feed(r: &mut Responder, kind: Option<&str>, text: &str) -> Vec<Outbound> {
        let turn_id = r.active.as_ref().unwrap().0.turn_id.clone();
        let mut frame = serde_json::json!({"type": "interim", "turn_id": turn_id, "text": text});
        if let Some(kind) = kind { frame["kind"] = kind.into(); }
        let mut out = Vec::new();
        r.handle(frame, &mut out).unwrap();
        r.post_held_interim(&mut out);
        out.into_iter().map(|(_, item)| item).collect()
    }

    #[test]
    fn interims_past_the_cap_are_spaced_and_the_newest_wins() {
        let line = |text: &str| vec![Outbound::Interim { seq: 5, text: text.into() }];
        let mut r = long_turn(|c| { c.interim_max = 1; c.interim_spaced_secs = 1; });
        assert_eq!(feed(&mut r, None, "a"), line("a"));
        assert_eq!(feed(&mut r, None, "b"), vec![]);
        assert_eq!(feed(&mut r, None, "c"), vec![]);
        assert_eq!(r.pump().unwrap(), vec![], "not due yet");
        std::thread::sleep(Duration::from_millis(1100));
        assert_eq!(r.pump().unwrap(), line("c"), "posted without another frame; `b` was replaced");
        assert_eq!(r.pump().unwrap(), vec![], "once");
        assert_eq!(feed(&mut r, None, "d"), vec![], "the spacing counts from the held line's post");

        // A held line dies with its turn: neither the answer nor the next turn carries it.
        let turn_id = r.active.as_ref().unwrap().0.turn_id.clone();
        r.interim_at = None;
        let mut out = Vec::new();
        r.handle(serde_json::json!({"type": "result", "turn_id": turn_id, "status": "complete", "text": "done"}), &mut out).unwrap();
        r.post_held_interim(&mut out);
        assert_eq!(out, vec![("agent".to_string(), Outbound::Reply { seq: 5, text: "done".into() })]);
        r.offer(inbound(6, "owner-pc", "ask: again")).unwrap();
        assert!(r.held_interim.is_none());

        // 0 = drop past the cap, as before #1207.
        let mut r = long_turn(|c| { c.interim_max = 1; c.interim_spaced_secs = 0; });
        assert_eq!(feed(&mut r, None, "a"), line("a"));
        assert_eq!(feed(&mut r, None, "b"), vec![]);
        assert!(r.held_interim.is_none());
    }

    #[test]
    fn status_lines_past_the_cap_are_spaced_but_follow_an_interim_at_once() {
        let line = |text: &str| vec![Outbound::Status { seq: 5, text: text.into() }];
        let mut r = long_turn(|c| { c.status_max = 2; c.status_spaced_secs = 1; });
        assert_eq!(feed(&mut r, Some("status"), "1"), line("1"));
        assert_eq!(feed(&mut r, Some("status"), "2"), line("2"));
        assert_eq!(feed(&mut r, Some("status"), "3"), vec![]);
        std::thread::sleep(Duration::from_millis(1100));
        assert_eq!(feed(&mut r, Some("status"), "4"), line("4"));
        assert_eq!(feed(&mut r, Some("status"), "5"), vec![]);
        // The apps drop the bubble when the interim lands: the next line goes out at once.
        assert_eq!(feed(&mut r, None, "step"), vec![Outbound::Interim { seq: 5, text: "step".into() }]);
        assert_eq!(feed(&mut r, Some("status"), "6"), line("6"));
        assert_eq!(feed(&mut r, Some("status"), "7"), vec![]);

        let mut r = long_turn(|c| { c.status_max = 1; c.status_spaced_secs = 0; });
        assert_eq!(feed(&mut r, Some("status"), "1"), line("1"));
        r.status_at = None;
        assert_eq!(feed(&mut r, Some("status"), "2"), vec![], "0 = drop past the cap");
    }

    #[test]
    fn a_looping_worker_stays_bounded() {
        let mut r = long_turn(|_| {});
        let count = |r: &mut Responder, kind| (0..2000).map(|i| feed(r, kind, &format!("line {i}")).len()).sum::<usize>();
        assert_eq!(count(&mut r, Some("status")), DEFAULT_STATUS_MAX);
        assert_eq!(count(&mut r, None), DEFAULT_INTERIM_MAX);
    }

    #[test]
    fn status_notice_is_a_turnless_status_line_with_its_own_spacing() {
        // ccc-node#2590: `notice` + `kind:"status"` → StatusNotice (no turn needed),
        // at most one per room per status_notice_min_secs, apart from the notice cap.
        let mut r = fake(|c| c.notice_per_min = 1, None);
        assert!(r.active.is_none());
        let frame = |room: &str, text: &str| serde_json::json!({"type": "notice", "room": room, "text": text, "kind": "status"});
        let mut out = Vec::new();
        r.handle(frame("dungae", "  ⏳ 대기 중 · PR #603 CI  "), &mut out).unwrap();
        r.handle(frame("dungae", "⏳ 대기 중 · again"), &mut out).unwrap();
        r.handle(frame("soonwook", "⏳ 대기 중 · other room"), &mut out).unwrap();
        r.handle(frame("bad room!", "⏳ x"), &mut out).unwrap();
        r.handle(frame("dungae", "   "), &mut out).unwrap();
        // A plain notice still has its own (separate) cap: one per minute here.
        r.handle(serde_json::json!({"type": "notice", "room": "dungae", "text": "reminder"}), &mut out).unwrap();
        // An unknown kind is a plain notice (the cap of 1 is now used up).
        r.handle(serde_json::json!({"type": "notice", "room": "dungae", "text": "odd", "kind": "later"}), &mut out).unwrap();
        assert_eq!(out, vec![
            ("dungae".to_string(), Outbound::StatusNotice { room: "dungae".into(), text: "⏳ 대기 중 · PR #603 CI".into() }),
            ("dungae".to_string(), Outbound::Suppressed { seq: 0, kind: "status_notice_rate" }),
            ("soonwook".to_string(), Outbound::StatusNotice { room: "soonwook".into(), text: "⏳ 대기 중 · other room".into() }),
            ("dungae".to_string(), Outbound::Notice { room: "dungae".into(), text: "reminder".into(), depth: 1, id: None }),
            ("dungae".to_string(), Outbound::Suppressed { seq: 0, kind: "notice_rate" }),
        ], "bad room / blank text unsaid; status spacing does not consume the notice cap");

        // Spacing elapsed (0 = no cap) → every status notice goes out.
        let mut r = fake(|c| c.status_notice_min_secs = 0, None);
        let mut out = Vec::new();
        r.handle(frame("dungae", "⏳ a"), &mut out).unwrap();
        r.handle(frame("dungae", "⏳ b"), &mut out).unwrap();
        assert_eq!(out.len(), 2);
        assert!(out.iter().all(|(_, o)| matches!(o, Outbound::StatusNotice { .. })));
    }

    #[test]
    fn status_client_id_shape() {
        assert!(is_status_client_id("status-0f8fad5b-d9cb-469f-a165-70867728950e"));
        assert!(is_status_client_id("status-00000000-0000-0000-0000-000000000000"));
        for odd in ["status-", "status-notauuid", "status-0F8FAD5B-D9CB-469F-A165-70867728950E",
                    "status-0f8fad5b-d9cb-469f-a165-70867728950e0", "file-v2-0f8fad5b-d9cb-469f-a165-70867728950e", "bot-1-echo-3"] {
            assert!(!is_status_client_id(odd), "{odd}");
        }
    }

    #[test]
    fn notice_needs_no_active_turn_but_a_room_and_text() {
        let mut r = fake(|_| {}, None);
        r.offer(inbound(9, "owner-pc", "notify")).unwrap();
        let mut got = pump_until(&mut r, 2);
        std::thread::sleep(Duration::from_millis(300));
        got.extend(r.pump().unwrap());
        assert_eq!(got, vec![
            Outbound::Reply { seq: 9, text: "echo:notify|@owner-pc:hande".into() },
            Outbound::Notice { room: "soonwook".into(), text: "reminder".into(), depth: 1, id: None },
        ], "a bad room, a blank text and a missing room are not posted");
        assert!(r.active.is_none());
        assert!(is_room_id("family-acc") && !is_room_id("") && !is_room_id(&"a".repeat(65)) && !is_room_id("방"));
    }

    // ---- #776 unix port reconnect ----

    /// The far end of `Transport::Unix` as a bridge that restarts: it drops
    /// its listener and socket file, then binds the same path again.
    struct Bridge {
        dir: PathBuf,
        sock: PathBuf,
        listener: Option<std::os::unix::net::UnixListener>,
    }

    impl Bridge {
        fn up(tag: &str) -> Bridge {
            let dir = std::env::temp_dir().join(format!("bot-reconnect-{tag}-{}-{}", std::process::id(), now_secs()));
            std::fs::create_dir_all(&dir).unwrap();
            let sock = dir.join("responder.sock");
            let mut bridge = Bridge { dir, sock, listener: None };
            bridge.bind();
            bridge
        }

        fn bind(&mut self) {
            let listener = std::os::unix::net::UnixListener::bind(&self.sock).unwrap();
            listener.set_nonblocking(true).unwrap();
            self.listener = Some(listener);
        }

        fn down(&mut self) {
            self.listener = None;
            let _ = std::fs::remove_file(&self.sock);
        }

        fn config(&self, tweak: impl FnOnce(&mut Config)) -> Config {
            let mut config = Config::new(Transport::Unix(self.sock.clone()), "owner".into());
            tweak(&mut config);
            config
        }

        /// The bot's connection, pumping `r` meanwhile (the reconnect runs in `pump`).
        fn accept(&self, r: &mut Responder, out: &mut Vec<Outbound>) -> BufReader<UnixStream> {
            let deadline = Instant::now() + Duration::from_secs(10);
            loop {
                match self.listener.as_ref().expect("bridge is up").accept() {
                    Ok((stream, _)) => {
                        stream.set_nonblocking(false).unwrap();
                        stream.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
                        return BufReader::new(stream);
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock && Instant::now() < deadline => {
                        out.extend(r.pump().unwrap_or_else(|e| panic!("pump: {e}")));
                        std::thread::sleep(Duration::from_millis(20));
                    }
                    Err(e) => panic!("bot never connected: {e}"),
                }
            }
        }
    }

    impl Drop for Bridge {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.dir);
        }
    }

    fn read_frame(port: &mut BufReader<UnixStream>) -> serde_json::Value {
        let mut line = String::new();
        port.read_line(&mut line).unwrap_or_else(|e| panic!("no frame from the bot: {e}"));
        serde_json::from_str(&line).unwrap_or_else(|e| panic!("frame {line:?}: {e}"))
    }

    fn pump_while(r: &mut Responder, out: &mut Vec<Outbound>, mut busy: impl FnMut(&Responder, &[Outbound]) -> bool) {
        let deadline = Instant::now() + Duration::from_secs(10);
        while busy(r, out) && Instant::now() < deadline {
            out.extend(r.pump().unwrap_or_else(|e| panic!("pump: {e}")));
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    /// The bridge restarts mid-turn: the bot stays up, reports the cut turn
    /// once (`responder_restart`, never re-run), queues what arrives while the
    /// socket is gone and sends it on the new connection.
    #[test]
    fn unix_port_reconnects_after_the_bridge_restarts() {
        let mut bridge = Bridge::up("restart");
        let mut r = Responder::spawn(bridge.config(|_| {}), None).unwrap_or_else(|e| panic!("spawn: {e}"));
        let mut out = Vec::new();
        let mut port = bridge.accept(&mut r, &mut out);
        assert_eq!(r.offer(inbound(1, "owner-pc", "first")).unwrap(), Offer::Started);
        assert_eq!(read_frame(&mut port)["turn_id"], "t-1");

        bridge.down();
        drop(port);
        pump_while(&mut r, &mut out, |r, _| !r.is_reconnecting());
        assert!(r.is_reconnecting() && !r.is_gone());
        assert_eq!(out, vec![Outbound::Uncertain { seq: 1, reason: "responder_restart".into() }]);
        assert_eq!(r.offer(inbound(2, "owner-pc", "second")).unwrap(), Offer::Queued { depth: 0 });
        assert_eq!(queue_line(&Offer::Queued { depth: 0 }).unwrap(), "⏳ 이 메시지는 대기 순번 1번에 저장되었으며 도착 순서대로 처리됩니다.");
        // Retrying against no socket keeps the bot alive and quiet.
        out.clear();
        for _ in 0..10 {
            out.extend(r.pump().unwrap());
            std::thread::sleep(Duration::from_millis(30));
        }
        assert!(out.is_empty() && r.is_reconnecting());

        bridge.bind();
        let mut port = bridge.accept(&mut r, &mut out);
        pump_while(&mut r, &mut out, |r, _| r.is_reconnecting() || r.active.is_none());
        assert!(!r.is_reconnecting() && !r.is_gone());
        let frame = read_frame(&mut port);
        assert_eq!((frame["type"].as_str(), frame["turn_id"].as_str()), (Some("turn"), Some("t-2")));
        assert!(frame["prompt"].as_str().unwrap().contains("second"));
        port.get_mut().write_all(b"{\"type\":\"result\",\"turn_id\":\"t-2\",\"status\":\"complete\",\"session_id\":\"s1\",\"text\":\"ok\"}\n").unwrap();
        pump_while(&mut r, &mut out, |_, out| !out.contains(&Outbound::Reply { seq: 2, text: "ok".into() }));
        assert_eq!(out, vec![Outbound::Reply { seq: 2, text: "ok".into() }]);
        assert!(!out.iter().any(|o| matches!(o, Outbound::WorkerGone { .. })));
    }

    /// #1114: a failed turn on the socket port (the bridge answers `uncertain` —
    /// a provider 429, a runner error) is reported once and never re-run, but
    /// the bridge is not retired: its process and connection stay, so the bot
    /// stays up and the queued message goes out on the same connection. (A
    /// spawned worker still retires: `uncertain_result_retires_the_worker_and_drains_the_queue`.)
    #[test]
    fn unix_port_keeps_the_worker_after_an_uncertain_turn() {
        let bridge = Bridge::up("uncertain");
        let mut r = Responder::spawn(bridge.config(|_| {}), None).unwrap_or_else(|e| panic!("spawn: {e}"));
        let mut out = Vec::new();
        let mut port = bridge.accept(&mut r, &mut out);
        assert_eq!(r.offer(inbound(1, "owner-pc", "first")).unwrap(), Offer::Started);
        assert_eq!(read_frame(&mut port)["turn_id"], "t-1");
        assert!(matches!(r.offer(inbound(2, "owner-pc", "second")).unwrap(), Offer::Queued { .. }));

        port.get_mut().write_all(b"{\"type\":\"result\",\"turn_id\":\"t-1\",\"status\":\"uncertain\",\"reason\":\"provider_error\"}\n").unwrap();
        pump_while(&mut r, &mut out, |r, _| !r.is_gone() && r.active.as_ref().map(|(t, _)| t.seq) != Some(2));
        assert!(!r.is_gone() && !r.is_reconnecting(), "the bot must stay up: {out:?}");
        assert_eq!(out, vec![Outbound::Uncertain { seq: 1, reason: "provider_error".into() }]);
        let frame = read_frame(&mut port);
        assert_eq!((frame["type"].as_str(), frame["turn_id"].as_str()), (Some("turn"), Some("t-2")));
        assert!(frame["prompt"].as_str().unwrap().contains("second"));

        port.get_mut().write_all(b"{\"type\":\"result\",\"turn_id\":\"t-2\",\"status\":\"complete\",\"session_id\":\"s1\",\"text\":\"ok\"}\n").unwrap();
        pump_while(&mut r, &mut out, |_, out| !out.contains(&Outbound::Reply { seq: 2, text: "ok".into() }));
        assert_eq!(out[1..], [Outbound::Reply { seq: 2, text: "ok".into() }]);
        assert!(!out.iter().any(|o| matches!(o, Outbound::WorkerGone { .. })));
        assert_eq!(r.offer(inbound(3, "owner-pc", "third")).unwrap(), Offer::Started);
    }

    /// No bridge comes back within the window: the session ends as before
    /// #776 — every waiting message is reported and `WorkerGone` follows.
    #[test]
    fn unix_port_gives_up_after_the_reconnect_window() {
        let mut bridge = Bridge::up("give-up");
        let mut r = Responder::spawn(bridge.config(|c| c.reconnect_secs = 1), None).unwrap_or_else(|e| panic!("spawn: {e}"));
        let mut out = Vec::new();
        let mut port = bridge.accept(&mut r, &mut out);
        assert_eq!(r.offer(inbound(1, "owner-pc", "first")).unwrap(), Offer::Started);
        let _ = read_frame(&mut port);
        bridge.down();
        drop(port);
        pump_while(&mut r, &mut out, |r, _| !r.is_reconnecting());
        assert_eq!(r.offer(inbound(2, "owner-pc", "second")).unwrap(), Offer::Queued { depth: 0 });
        let started = Instant::now();
        pump_while(&mut r, &mut out, |r, _| !r.is_gone());
        assert!(r.is_gone() && !r.is_reconnecting());
        assert!(started.elapsed() >= Duration::from_millis(500), "gave up too early: {:?}", started.elapsed());
        assert_eq!(out[0], Outbound::Uncertain { seq: 1, reason: "responder_restart".into() });
        assert_eq!(out[1], Outbound::Uncertain { seq: 2, reason: "worker_gone".into() });
        match &out[2] {
            Outbound::WorkerGone { reason } => assert!(reason.contains("reconnect gave up"), "{reason}"),
            other => panic!("expected WorkerGone, got {other:?}"),
        }
        assert_eq!(out.len(), 3);
    }

    /// `reconnect_secs = 0` keeps the pre-#776 behaviour: a lost port ends the session at once.
    #[test]
    fn unix_port_without_a_reconnect_window_ends_at_once() {
        let bridge = Bridge::up("off");
        let mut r = Responder::spawn(bridge.config(|c| c.reconnect_secs = 0), None).unwrap_or_else(|e| panic!("spawn: {e}"));
        let mut out = Vec::new();
        let mut port = bridge.accept(&mut r, &mut out);
        assert_eq!(r.offer(inbound(1, "owner-pc", "first")).unwrap(), Offer::Started);
        let _ = read_frame(&mut port);
        drop(port);
        pump_while(&mut r, &mut out, |r, _| !r.is_gone());
        assert!(r.is_gone() && !r.is_reconnecting());
        assert_eq!(out[0], Outbound::Uncertain { seq: 1, reason: "worker_gone".into() });
        assert!(matches!(&out[1], Outbound::WorkerGone { reason } if reason == "worker stdout closed"), "{out:?}");
    }

    /// Boot order: the bot starts before the bridge has bound its socket. The
    /// first connection is retried in the reconnect window instead of exiting.
    #[test]
    fn unix_port_waits_for_a_bridge_that_binds_after_start() {
        let mut bridge = Bridge::up("late-bind");
        bridge.down();
        let config = bridge.config(|c| c.reconnect_secs = 10);
        let sock = bridge.sock.clone();
        let binder = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(600));
            let listener = std::os::unix::net::UnixListener::bind(&sock).unwrap();
            listener.set_nonblocking(true).unwrap();
            listener
        });
        let started = Instant::now();
        let mut r = Responder::spawn(config, None).unwrap_or_else(|e| panic!("spawn: {e}"));
        assert!(started.elapsed() >= Duration::from_millis(500), "connected before the bind: {:?}", started.elapsed());
        bridge.listener = Some(binder.join().unwrap());
        let mut out = Vec::new();
        let mut port = bridge.accept(&mut r, &mut out);
        assert_eq!(r.offer(inbound(1, "owner-pc", "hello")).unwrap(), Offer::Started);
        assert_eq!(read_frame(&mut port)["turn_id"], "t-1");
        assert!(!r.is_gone() && !r.is_reconnecting() && out.is_empty(), "{out:?}");
    }

    /// No socket for the whole window: start fails with the pre-follow-up error.
    #[test]
    fn unix_port_start_gives_up_after_the_window() {
        let mut bridge = Bridge::up("start-give-up");
        bridge.down();
        let started = Instant::now();
        let err = Responder::spawn(bridge.config(|c| c.reconnect_secs = 1), None).err().expect("no socket must fail");
        assert!(err.to_string().contains("responder socket connect failed"), "{err}");
        assert!(started.elapsed() >= Duration::from_millis(500), "gave up too early: {:?}", started.elapsed());
        assert!(started.elapsed() < Duration::from_secs(3), "overran the window: {:?}", started.elapsed());
    }

    /// `reconnect_secs = 0`: one attempt at start, as before.
    #[test]
    fn unix_port_start_without_a_window_fails_at_once() {
        let mut bridge = Bridge::up("start-off");
        bridge.down();
        let started = Instant::now();
        assert!(Responder::spawn(bridge.config(|c| c.reconnect_secs = 0), None).is_err());
        assert!(started.elapsed() < Duration::from_millis(200), "waited without a window: {:?}", started.elapsed());
    }

    #[test]
    fn reconnect_wait_doubles_and_caps() {
        let waits: Vec<u128> = (0..6).map(|a| reconnect_wait(a).as_millis()).collect();
        assert_eq!(waits, vec![250, 500, 1000, 2000, 2000, 2000]);
        assert_eq!(reconnect_wait(u32::MAX), RECONNECT_WAIT_MAX);
    }

    // ---- #703 notice ack ----

    /// A notice sender (alert feeder) on the far end of `Transport::Unix`:
    /// the test holds the accepted stream, writes frames into it and reads
    /// what the bot answers on the same connection.
    struct Feeder {
        dir: PathBuf,
        stream: UnixStream,
        answers: BufReader<UnixStream>,
    }

    impl Feeder {
        fn connect(tag: &str, config_tweak: impl FnOnce(&mut Config)) -> (Responder, Feeder) {
            let dir = std::env::temp_dir().join(format!("bot-notice-ack-{tag}-{}-{}", std::process::id(), now_secs()));
            std::fs::create_dir_all(&dir).unwrap();
            let sock = dir.join("responder.sock");
            let listener = std::os::unix::net::UnixListener::bind(&sock).unwrap();
            let mut config = Config::new(Transport::Unix(sock), "owner".into());
            config_tweak(&mut config);
            let r = Responder::spawn(config, None).unwrap_or_else(|e| panic!("connect: {e}"));
            let (stream, _) = listener.accept().unwrap();
            stream.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
            let answers = BufReader::new(stream.try_clone().unwrap());
            (r, Feeder { dir, stream, answers })
        }

        fn send(&mut self, frame: serde_json::Value) {
            self.stream.write_all(format!("{frame}\n").as_bytes()).unwrap();
        }

        fn answer(&mut self) -> serde_json::Value {
            let mut line = String::new();
            self.answers.read_line(&mut line).unwrap_or_else(|e| panic!("no answer from the bot: {e}"));
            serde_json::from_str(&line).unwrap_or_else(|e| panic!("answer {line:?}: {e}"))
        }
    }

    impl Drop for Feeder {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.dir);
        }
    }

    #[test]
    fn notice_id_rule() {
        for ok in ["1", "row-42", "card:2026-11-06T17:32:42.123_ab", &"a".repeat(128)] {
            assert!(is_notice_id(ok), "{ok}");
        }
        for bad in ["", &"a".repeat(129), "row 1", "row/1", "행-1", "row\n1", "{x}"] {
            assert!(!is_notice_id(bad), "{bad:?}");
        }
    }

    /// The id rides on `Outbound::Notice`; a malformed or non-string id is
    /// ignored (the notice still goes out, unanswerable — as before #703); a
    /// status notice never carries one.
    #[test]
    fn notice_id_is_carried_and_a_bad_id_is_ignored() {
        let mut r = fake(|_| {}, None);
        let mut out = Vec::new();
        let notice = |id: serde_json::Value| serde_json::json!({"type": "notice", "room": "soonwook", "text": "카드 결제", "id": id});
        r.handle(notice("row-1".into()), &mut out).unwrap();
        r.handle(notice("row 2".into()), &mut out).unwrap();
        r.handle(notice(serde_json::json!(3)), &mut out).unwrap();
        r.handle(notice("a".repeat(129).into()), &mut out).unwrap();
        r.handle(serde_json::json!({"type": "notice", "room": "soonwook", "text": "plain"}), &mut out).unwrap();
        r.handle(serde_json::json!({"type": "notice", "room": "soonwook", "text": "⏳ 대기", "kind": "status", "id": "row-9"}), &mut out).unwrap();
        let notice_item = |text: &str, id: Option<&str>| ("soonwook".to_string(), Outbound::Notice { room: "soonwook".into(), text: text.into(), depth: 1, id: id.map(String::from) });
        assert_eq!(out, vec![
            notice_item("카드 결제", Some("row-1")),
            notice_item("카드 결제", None),
            notice_item("카드 결제", None),
            notice_item("카드 결제", None),
            notice_item("plain", None),
            ("soonwook".to_string(), Outbound::StatusNotice { room: "soonwook".into(), text: "⏳ 대기".into() }),
        ]);
    }

    /// End to end on one connection: the feeder writes notices, the bot
    /// answers each one that had an id — `notice_ack` with the relay seq once
    /// the poll loop posted it, `notice_nack` for what it dropped (rate cap,
    /// bad room, blank text) — and says nothing for frames without an id.
    #[test]
    fn notice_ack_and_nack_go_back_on_the_senders_connection() {
        let (mut r, mut feeder) = Feeder::connect("round-trip", |c| c.notice_per_min = 2);
        feeder.send(serde_json::json!({"type": "notice", "room": "soonwook", "text": "a", "id": "row-1"}));
        feeder.send(serde_json::json!({"type": "notice", "room": "soonwook", "text": "b"}));
        // Over the 2/min cap: with an id → nack `rate`; without → silent, as before.
        feeder.send(serde_json::json!({"type": "notice", "room": "soonwook", "text": "c", "id": "row-3"}));
        feeder.send(serde_json::json!({"type": "notice", "room": "soonwook", "text": "d"}));
        feeder.send(serde_json::json!({"type": "notice", "room": "bad room!", "text": "e", "id": "row-5"}));
        feeder.send(serde_json::json!({"type": "notice", "room": "soonwook", "text": "  ", "id": "row-6"}));
        feeder.send(serde_json::json!({"type": "notice", "room": "bad room!", "text": "g"}));
        let got = pump_until(&mut r, 4);
        assert_eq!(got, vec![
            Outbound::Notice { room: "soonwook".into(), text: "a".into(), depth: 1, id: Some("row-1".into()) },
            Outbound::Notice { room: "soonwook".into(), text: "b".into(), depth: 1, id: None },
            Outbound::Suppressed { seq: 0, kind: "notice_rate" },
            Outbound::Suppressed { seq: 0, kind: "notice_rate" },
        ]);
        // The responder's own drops are answered at once, in frame order.
        assert_eq!(feeder.answer(), serde_json::json!({"type": "notice_nack", "id": "row-3", "reason": "rate"}));
        assert_eq!(feeder.answer(), serde_json::json!({"type": "notice_nack", "id": "row-5", "reason": "bad_room"}));
        assert_eq!(feeder.answer(), serde_json::json!({"type": "notice_nack", "id": "row-6", "reason": "empty_text"}));
        // What the poll loop does once the relay stored row-1 (`run_rounds`).
        r.answer_notice("soonwook", "row-1", Ok(21));
        assert_eq!(feeder.answer(), serde_json::json!({"type": "notice_ack", "id": "row-1", "seq": 21}));
        r.answer_notice("soonwook", "row-7", Err("not_joined_or_halted"));
        assert_eq!(feeder.answer(), serde_json::json!({"type": "notice_nack", "id": "row-7", "reason": "not_joined_or_halted"}), "nothing in between: id-less frames get no answer");

        // The sender hung up: the bot sees the port close and (#776) waits to
        // reconnect instead of ending; a late answer is only logged (the
        // feeder re-sends its unacked rows after reconnecting).
        drop(feeder);
        let mut lost = Vec::new();
        pump_while(&mut r, &mut lost, |r, _| !r.is_reconnecting());
        assert!(r.is_reconnecting() && !r.is_gone(), "{lost:?}");
        assert!(!lost.iter().any(|o| matches!(o, Outbound::WorkerGone { .. })), "{lost:?}");
        assert!(!r.port_up());
        r.answer_notice("soonwook", "row-8", Ok(22));
    }

    #[test]
    fn queue_cap_drops_the_newest() {
        let mut r = fake(|c| c.queue_max = 1, None);
        // Hold the worker on an approval so the queue fills.
        assert_eq!(r.offer(inbound(1, "owner-pc", "ask me")).unwrap(), Offer::Started);
        assert_eq!(r.offer(inbound(2, "owner-pc", "a")).unwrap(), Offer::Queued { depth: 1 });
        assert_eq!(r.offer(inbound(3, "owner-pc", "b")).unwrap(), Offer::Dropped { reason: "queue_full" });
    }

    #[test]
    fn approval_round_trip_owner_decides() {
        let mut r = fake(|_| {}, None);
        r.offer(inbound(5, "owner-pc", "ask: delete")).unwrap();
        let got = pump_until(&mut r, 1);
        match &got[0] {
            Outbound::ApprovalRequest { n, seq, text } => {
                assert_eq!((*n, *seq), (1, 5));
                assert!(text.contains("승인 필요 #1"), "{text}");
                assert!(text.contains("rm -rf /tmp/x"));
                assert!(text.contains("승인 1"));
            }
            other => panic!("expected approval request, got {other:?}"),
        }
        assert_eq!(r.resolve(9, true), None, "unknown number is ignored");
        assert_eq!(r.resolve(1, false), Some(false));
        let got = pump_until(&mut r, 2);
        assert_eq!(got[0], Outbound::ApprovalResolved { n: 1, allowed: false });
        assert_eq!(got[1], Outbound::Reply { seq: 5, text: "did:False".into() });
        assert!(r.approvals.is_empty());
    }

    /// Typing keepalive input: typing while the worker produces, not while the
    /// owner is asked to approve, not for a peer turn, not once a `/stop` is
    /// landing, and never after the turn (or the worker) ended.
    #[test]
    fn typing_turn_follows_the_turn_lifecycle() {
        let mut r = fake(|_| {}, None);
        assert!(r.typing(), "typing is on by default");
        assert_eq!(r.typing_turn(), Err("idle"));
        r.offer(inbound(5, "owner-pc", "ask: delete")).unwrap();
        assert_eq!(r.typing_turn(), Ok(("agent", 5)), "typing from the moment the turn starts");
        assert!(matches!(pump_until(&mut r, 1)[0], Outbound::ApprovalRequest { .. }));
        assert_eq!(r.typing_turn(), Err("approval"), "the owner's move: no typing while waiting");
        r.resolve(1, true);
        assert_eq!(pump_until(&mut r, 2)[1], Outbound::Reply { seq: 5, text: "did:True".into() });
        assert_eq!(r.typing_turn(), Err("idle"), "reply posted, turn over");

        r.offer(inbound(6, "owner-pc", "hold on")).unwrap();
        assert_eq!(r.typing_turn(), Ok(("agent", 6)));
        assert_eq!(r.stop("agent", 7, "owner-pc"), Stop::Cancelling { seq: 6 });
        assert_eq!(r.typing_turn(), Err("stop"));
        assert_eq!(pump_until(&mut r, 1), vec![Outbound::Stopped { seq: 6 }]);
        assert_eq!(r.typing_turn(), Err("idle"));

        r.offer(Inbound { peer_depth: 1, ..inbound(8, "dungae-bot", "hold") }).unwrap();
        assert_eq!(r.typing_turn(), Err("peer"), "a read-only peer turn never answers");
        drop(r);

        let mut r = fake(|c| c.typing = false, None);
        assert!(!r.typing());
        r.offer(inbound(1, "owner-pc", "fail now")).unwrap();
        assert!(matches!(pump_until(&mut r, 2)[1], Outbound::WorkerGone { .. }));
        assert_eq!(r.typing_turn(), Err("worker_gone"));
    }

    #[test]
    fn uncertain_result_retires_the_worker_and_drains_the_queue() {
        let mut r = fake(|_| {}, None);
        r.offer(inbound(1, "owner-pc", "fail now")).unwrap();
        r.offer(inbound(2, "owner-pc", "later")).unwrap();
        let got = pump_until(&mut r, 3);
        assert_eq!(got[0], Outbound::Uncertain { seq: 1, reason: "runtime-error".into() });
        assert_eq!(got[1], Outbound::Uncertain { seq: 2, reason: "worker_gone".into() });
        assert!(matches!(got[2], Outbound::WorkerGone { .. }));
        assert!(r.is_gone());
        assert_eq!(r.offer(inbound(3, "owner-pc", "x")).unwrap(), Offer::Dropped { reason: "worker_gone" });
    }

    #[test]
    fn stop_command_shape() {
        assert!(is_stop_command("/stop"));
        assert!(is_stop_command("  /STOP \n"));
        assert!(!is_stop_command("/stop now"));
        assert!(!is_stop_command("stop"));
        assert!(!is_stop_command("/stopping"));
        assert!(!is_stop_command(""));
    }

    /// Matrix parity: `/stop` cancels the running turn at once (it does not
    /// wait in the queue), the stop lands as `Stopped` — not uncertain, the
    /// worker is not retired — and the queued turn runs next.
    #[test]
    fn stop_cancels_the_active_turn_and_the_queue_goes_on() {
        let mut r = fake(|_| {}, None);
        assert_eq!(r.offer(inbound(1, "owner-pc", "hold on")).unwrap(), Offer::Started);
        assert_eq!(r.offer(inbound(2, "mom-iphone-1", "later")).unwrap(), Offer::Queued { depth: 1 });
        assert_eq!(r.stop("agent", 3, "owner-pc"), Stop::Cancelling { seq: 1 });
        // A second /stop while the cancel is in flight sends no second frame.
        assert_eq!(r.stop("agent", 4, "owner-pc"), Stop::Cancelling { seq: 1 });
        let got = pump_until(&mut r, 2);
        assert_eq!(got[0], Outbound::Stopped { seq: 1 });
        assert_eq!(got[1], Outbound::Reply { seq: 2, text: "echo:later|@mom-iphone-1:hande".into() });
        assert!(!r.is_gone());
        assert!(r.active.is_none());
        assert_eq!(r.offer(inbound(5, "owner-pc", "again")).unwrap(), Offer::Started);
        assert_eq!(pump_until(&mut r, 1)[0], Outbound::Reply { seq: 5, text: "echo:again|@owner-pc:hande".into() });
    }

    /// Who may stop what: the turn's own sender or the owner; a stop with no
    /// turn running (or in another room) is answered without a turn.
    #[test]
    fn stop_is_answered_when_idle_and_refused_for_someone_elses_turn() {
        let mut r = fake(|_| {}, None);
        assert_eq!(r.stop("agent", 5, "owner-pc"), Stop::Ignored { reason: "idle" });
        assert_eq!(r.pump().unwrap(), vec![Outbound::StopIgnored { seq: 5, reason: "idle" }]);
        r.offer(inbound(6, "mom-iphone-1", "hold please")).unwrap();
        assert_eq!(r.stop("agent", 7, "dad-iphone-2"), Stop::Ignored { reason: "not_allowed" });
        assert_eq!(r.stop("agent", 8, "mom-iphone-1"), Stop::Cancelling { seq: 6 });
        let got = pump_until(&mut r, 2);
        assert_eq!(got, vec![Outbound::StopIgnored { seq: 7, reason: "not_allowed" }, Outbound::Stopped { seq: 6 }]);
        // The owner may stop a family member's turn.
        r.offer(inbound(9, "mom-iphone-1", "hold again")).unwrap();
        assert_eq!(r.stop("agent", 10, "owner-pc"), Stop::Cancelling { seq: 9 });
        assert_eq!(pump_until(&mut r, 1), vec![Outbound::Stopped { seq: 9 }]);
        assert!(!r.is_gone());
    }

    /// #423 room frames: a `/stop` in another room does not touch this room's turn.
    #[test]
    fn stop_in_another_room_is_idle_there() {
        let mut r = fake(|c| c.room_frames = true, None);
        r.offer(Inbound { room: "family".into(), seq: 1, sender_device: "owner-pc".into(), text: "hold".into(), peer_depth: 0, via_moderator: false, attachment: None }).unwrap();
        assert_eq!(r.stop("fleet", 2, "owner-pc"), Stop::Ignored { reason: "idle" });
        assert_eq!(r.stop("family", 3, "owner-pc"), Stop::Cancelling { seq: 1 });
        let deadline = Instant::now() + Duration::from_secs(10);
        let mut got = Vec::new();
        while got.len() < 2 && Instant::now() < deadline {
            got.extend(r.pump_routed().unwrap_or_else(|e| panic!("pump: {e}")));
            std::thread::sleep(Duration::from_millis(20));
        }
        assert_eq!(got, vec![
            ("fleet".to_string(), Outbound::StopIgnored { seq: 2, reason: "idle" }),
            ("family".to_string(), Outbound::Stopped { seq: 1 }),
        ]);
    }

    /// A worker that retires after a cancel (fleet_worker.py) still ends the
    /// session the old way: the stop lands, then stdout closes → worker gone.
    #[test]
    fn stop_then_worker_exit_is_still_worker_gone() {
        const EXITING_WORKER: &str = r#"
import json, sys
for line in sys.stdin:
    cmd = json.loads(line)
    if cmd["type"] == "turn":
        tid = cmd["turn_id"]
        nxt = json.loads(next(sys.stdin))
        print(json.dumps({"type": "result", "turn_id": tid, "status": "uncertain", "reason": "cancelled"}), flush=True)
        break
"#;
        let config = Config::new(Transport::Argv(vec!["python3".into(), "-c".into(), EXITING_WORKER.into()]), "owner".into());
        let mut r = Responder::spawn(config, None).unwrap_or_else(|e| panic!("spawn: {e}"));
        r.offer(inbound(1, "owner-pc", "x")).unwrap();
        r.offer(inbound(2, "owner-pc", "y")).unwrap();
        assert_eq!(r.stop("agent", 3, "owner-pc"), Stop::Cancelling { seq: 1 });
        let got = pump_until(&mut r, 3);
        assert_eq!(got[0], Outbound::Stopped { seq: 1 });
        assert_eq!(got[1], Outbound::Uncertain { seq: 2, reason: "worker_gone".into() });
        assert!(matches!(got[2], Outbound::WorkerGone { .. }));
        assert!(r.is_gone());
        assert_eq!(r.stop("agent", 4, "owner-pc"), Stop::Ignored { reason: "worker_gone" });
    }

    #[test]
    fn inbox_marks_active_turn_and_a_restart_reports_it_uncertain_once() {
        let dir = std::env::temp_dir().join(format!("bot-responder-{}-{}", std::process::id(), now_secs()));
        std::fs::create_dir_all(&dir).unwrap();
        let state = dir.join("bot.state");
        {
            let mut r = fake(|_| {}, Some(&state));
            r.offer(inbound(42, "owner-pc", "ask: hold")).unwrap();   // stays active (waiting for approval)
            let _ = pump_until(&mut r, 1);
            let raw = std::fs::read(inbox_path(&state)).unwrap();
            let inbox: Inbox = serde_json::from_slice(&raw).unwrap();
            assert_eq!(inbox.active.as_ref().map(|a| a.seq), Some(42));
            #[cfg(unix)]
            {
                use std::os::unix::fs::PermissionsExt;
                assert_eq!(std::fs::metadata(inbox_path(&state)).unwrap().permissions().mode() & 0o777, 0o600);
            }
        }
        // "Restart": a new responder over the same state file.
        let mut r = fake(|_| {}, Some(&state));
        let got = r.pump().unwrap();
        assert_eq!(got, vec![Outbound::Uncertain { seq: 42, reason: "restart".into() }]);
        let inbox: Inbox = serde_json::from_slice(&std::fs::read(inbox_path(&state)).unwrap()).unwrap();
        assert!(inbox.active.is_none(), "cleared, never re-run");
        assert!(r.pump().unwrap().is_empty(), "reported once");
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// `Transport::Unix`: the same port over a socket a service manager would
    /// own. A python listener plays systemd `Accept=yes` + `StandardInput=socket`.
    #[test]
    fn unix_socket_transport_round_trips() {
        let dir = std::env::temp_dir().join(format!("bot-responder-sock-{}-{}", std::process::id(), now_secs()));
        std::fs::create_dir_all(&dir).unwrap();
        let sock = dir.join("responder.sock");
        let server = format!(r#"
import json, socket, os
s = socket.socket(socket.AF_UNIX); s.bind({sock:?}); s.listen(1)
print("listening", flush=True)
c, _ = s.accept()
f = c.makefile("rwb")
for line in f:
    cmd = json.loads(line)
    if cmd["type"] == "turn":
        f.write((json.dumps({{"type": "result", "turn_id": cmd["turn_id"], "status": "complete", "session_id": "s", "text": "sock:" + cmd["prompt"]}}) + "\n").encode()); f.flush()
"#, sock = sock.to_string_lossy());
        let mut listener = Command::new("python3").arg("-c").arg(&server).stdout(Stdio::piped()).spawn().unwrap();
        {
            let mut line = String::new();
            BufReader::new(listener.stdout.take().unwrap()).read_line(&mut line).unwrap();
            assert_eq!(line.trim(), "listening");
        }
        let config = Config::new(Transport::Unix(sock.clone()), "owner".into());
        let mut r = Responder::spawn(config, None).unwrap_or_else(|e| panic!("connect: {e}"));
        assert!(r.child.is_none());
        r.offer(inbound(3, "owner-pc", "ping")).unwrap();
        let got = pump_until(&mut r, 1);
        assert_eq!(got, vec![Outbound::Reply { seq: 3, text: "sock:ping".into() }]);
        drop(r);
        let _ = listener.kill();
        let _ = listener.wait();
        let _ = std::fs::remove_dir_all(&dir);
    }

    // ---- P4 tools ----

    fn tool_prompt(name: &str, arguments: serde_json::Value) -> String {
        format!("tool {}", serde_json::json!({ "name": name, "arguments": arguments }))
    }

    /// The `tool-result` frame the fake worker echoed back in its result text.
    fn echoed_tool_result(item: &Outbound) -> serde_json::Value {
        match item {
            Outbound::Reply { text, .. } => {
                let raw = text.strip_prefix("tool:").unwrap_or_else(|| panic!("not a tool echo: {text}"));
                serde_json::from_str(raw).unwrap()
            }
            other => panic!("expected the worker's result, got {other:?}"),
        }
    }

    #[test]
    fn tool_command_mapping_and_validation() {
        assert_eq!(
            tool_command("room_invite", Some(&serde_json::json!({"room": "family", "device": "jungin-iphone-1b89e3"}))),
            Some(("invite".into(), "family".into(), "jungin-iphone-1b89e3".into()))
        );
        assert_eq!(
            tool_command("room_remove", Some(&serde_json::json!({"room": "family", "device": "x-1"}))),
            Some(("remove".into(), "family".into(), "x-1".into()))
        );
        assert_eq!(tool_command("room_join", Some(&serde_json::json!({"room": "r2"}))), Some(("join".into(), "r2".into(), String::new())));
        assert_eq!(tool_command("room_members", Some(&serde_json::json!({"room": "r2"}))), Some(("members".into(), "r2".into(), String::new())));
        assert_eq!(tool_command("room_close", Some(&serde_json::json!({"room": "r2"}))), Some(("close".into(), "r2".into(), String::new())));
        assert_eq!(tool_command("room_close", Some(&serde_json::json!({"room": "r2", "device": "x"}))), None, "close takes the room only");
        assert_eq!(tool_command("room_mode", Some(&serde_json::json!({"room": "r2", "mode": "agent"}))), Some(("mode".into(), "r2".into(), "agent".into())));
        assert_eq!(tool_command("room_create", Some(&serde_json::json!({"room": "r3"}))), Some(("create".into(), "r3".into(), "silent".into())), "mode defaults to silent");
        assert_eq!(tool_command("room_create", Some(&serde_json::json!({"room": "r3", "mode": "agent"}))), Some(("create".into(), "r3".into(), "agent".into())));
        assert_eq!(tool_command("room_status", Some(&serde_json::json!({}))), Some(("status".into(), "-".into(), String::new())));
        assert_eq!(tool_command("room_status", None), Some(("status".into(), "-".into(), String::new())), "missing arguments = {{}}");
        // Rejections.
        assert_eq!(tool_command("room_invite", Some(&serde_json::json!({"room": "family"}))), None, "device required");
        assert_eq!(tool_command("room_invite", Some(&serde_json::json!({"room": "family", "device": "a b"}))), None, "identifier shape");
        assert_eq!(tool_command("room_invite", Some(&serde_json::json!({"room": "family", "device": 7}))), None, "strings only");
        assert_eq!(tool_command("room_mode", Some(&serde_json::json!({"room": "r", "mode": "loud"}))), None);
        assert_eq!(tool_command("room_create", Some(&serde_json::json!({"room": "r", "mode": "loud"}))), None);
        assert_eq!(tool_command("room_status", Some(&serde_json::json!({"room": "r"}))), None, "no extra keys");
        assert_eq!(tool_command("room_join", Some(&serde_json::json!(["r"]))), None, "arguments must be an object");
        assert_eq!(tool_command("room_destroy", Some(&serde_json::json!({"room": "r"}))), None);
        assert_eq!(tool_command("", None), None);
        assert!(is_tool_id("n1") && is_tool_id(&"a".repeat(128)));
        assert!(!is_tool_id("") && !is_tool_id(&"a".repeat(129)) && !is_tool_id("n 1") && !is_tool_id("n/1"));
    }

    #[test]
    fn tool_call_from_owner_runs_and_result_reaches_the_worker() {
        let mut r = fake(|_| {}, None);
        r.offer(inbound(20, "owner-pc", &tool_prompt("room_invite", serde_json::json!({"room": "family", "device": "jungin-iphone-1b89e3"})))).unwrap();
        let got = pump_until(&mut r, 1);
        assert_eq!(
            got[0],
            Outbound::ToolCall { tool_id: "n1".into(), name: "room_invite".into(), op: "invite".into(), room: "family".into(), arg: "jungin-iphone-1b89e3".into() }
        );
        assert_eq!(r.pending_tool.as_deref(), Some("n1"));
        // A wrong id is dropped: the worker would have ended the turn on it.
        r.tool_result("zzz", Err("nope".into()));
        assert_eq!(r.pending_tool.as_deref(), Some("n1"));
        r.tool_result("n1", Ok(serde_json::json!({ "op": "invite", "room": "family", "seq": 9, "ok": true })));
        assert!(r.pending_tool.is_none());
        let got = pump_until(&mut r, 1);
        let frame = echoed_tool_result(&got[0]);
        assert_eq!(frame["type"], "tool-result");
        assert_eq!(frame["turn_id"], "t-20");
        assert_eq!(frame["tool_id"], "n1");
        assert_eq!(frame["ok"], true);
        assert_eq!(frame["result"]["seq"], 9);
        assert_eq!(frame["result"]["ok"], true);
        assert!(frame.get("error").is_none());
        assert!(r.active.is_none());
        // A second turn is independent: the error path formats `error`.
        r.offer(inbound(21, "owner-pc", &tool_prompt("room_status", serde_json::json!({})))).unwrap();
        let got = pump_until(&mut r, 1);
        assert!(matches!(&got[0], Outbound::ToolCall { op, room, arg, .. } if op == "status" && room == "-" && arg.is_empty()), "{got:?}");
        r.tool_result("n1", Err("steward_only".into()));
        let frame = echoed_tool_result(&pump_until(&mut r, 1)[0]);
        assert_eq!((frame["ok"].as_bool(), frame["error"].as_str(), frame["turn_id"].as_str()), (Some(false), Some("steward_only"), Some("t-21")));
    }

    #[test]
    fn tool_call_from_non_owner_is_refused_without_executing() {
        let mut r = fake(|_| {}, None);
        r.offer(inbound(30, "mom-iphone-1", &tool_prompt("room_invite", serde_json::json!({"room": "family", "device": "jungin-iphone-1b89e3"})))).unwrap();
        let got = pump_until(&mut r, 1);
        assert!(!got.iter().any(|o| matches!(o, Outbound::ToolCall { .. })), "{got:?}");
        let frame = echoed_tool_result(&got[0]);
        assert_eq!((frame["ok"].as_bool(), frame["error"].as_str(), frame["tool_id"].as_str()), (Some(false), Some("owner_only"), Some("n1")));
        assert!(r.pending_tool.is_none());
    }

    #[test]
    fn tool_call_with_bad_arguments_is_refused() {
        let mut r = fake(|_| {}, None);
        r.offer(inbound(31, "owner-pc", &tool_prompt("room_invite", serde_json::json!({"room": "family"})))).unwrap();
        let got = pump_until(&mut r, 1);
        assert!(!got.iter().any(|o| matches!(o, Outbound::ToolCall { .. })), "{got:?}");
        let frame = echoed_tool_result(&got[0]);
        assert_eq!((frame["ok"].as_bool(), frame["error"].as_str()), (Some(false), Some("bad_arguments")));
        // Unknown tool name, same answer — even from the owner.
        r.offer(inbound(32, "owner-pc", &tool_prompt("room_destroy", serde_json::json!({"room": "family"})))).unwrap();
        let frame = echoed_tool_result(&pump_until(&mut r, 1)[0]);
        assert_eq!(frame["error"], "bad_arguments");
    }

    #[test]
    fn second_tool_call_while_one_is_pending_is_busy() {
        let mut r = fake(|_| {}, None);
        r.offer(inbound(33, "owner-pc", &format!("tool2 {}", serde_json::json!({ "name": "room_members", "arguments": {"room": "family"} })))).unwrap();
        // n1 becomes the call; n2 is answered `busy` at once, which ends the fake worker's turn.
        let got = pump_until(&mut r, 2);
        assert!(matches!(&got[0], Outbound::ToolCall { tool_id, op, .. } if tool_id == "n1" && op == "members"), "{got:?}");
        let frame = echoed_tool_result(&got[1]);
        assert_eq!((frame["tool_id"].as_str(), frame["error"].as_str()), (Some("n2"), Some("busy")));
        assert!(r.pending_tool.is_none(), "the turn ended; the late n1 answer is dropped");
        assert!(r.active.is_none());
    }

    #[test]
    fn steward_tool_approval_shows_name_and_arguments() {
        let mut r = fake(|_| {}, None);
        r.offer(inbound(40, "owner-pc", "askroom please")).unwrap();
        let got = pump_until(&mut r, 1);
        match &got[0] {
            Outbound::ApprovalRequest { n, seq, text } => {
                assert_eq!((*n, *seq), (1, 40));
                assert_eq!(
                    text,
                    "⚠️ 승인 필요 #1: 방 명령 room_invite · device=jungin-iphone-1b89e3 · room=family\n\
                     대상: 방 family · 기기 jungin-iphone-1b89e3\n\
                     내용: 기기를 방에 초대\n\
                     영향: 초대된 기기가 이 방의 이후 대화를 읽고 쓸 수 있습니다. 내보내기로 되돌릴 수 있습니다.\n\
                     답장: 「승인 1」 또는 「거절 1」 (owner 만)"
                );
                assert!(!text.contains("free text"), "the worker's description is not shown for steward tools");
            }
            other => panic!("expected approval request, got {other:?}"),
        }
        // Pure rendering: non-steward actions are unchanged; values are bounded.
        assert_eq!(steward_tool_summary("room_status", None), "방 명령 room_status");
        assert_eq!(steward_tool_summary("room_mode", Some(&serde_json::json!({"mode": "agent", "room": "r", "n": 3}))), "방 명령 room_mode · mode=agent · n=3 · room=r");
        let long = steward_tool_summary("room_join", Some(&serde_json::json!({"room": "x".repeat(200)})));
        assert!(long.len() < 120, "{long}");
    }

    #[test]
    fn steward_tool_lines_are_three_fixed_lines_and_cannot_be_forged() {
        // #619: 대상·내용·영향 from the tool name and arguments; 영향 is fixed per tool.
        assert_eq!(
            steward_tool_lines("room_close", Some(&serde_json::json!({"room": "r2"}))).as_deref(),
            Some("대상: 방 r2\n내용: 방 닫기\n영향: 방이 닫혀 누구도 더 쓸 수 없습니다. 되돌릴 수 없습니다.")
        );
        assert_eq!(
            steward_tool_lines("room_status", None).as_deref(),
            Some("대상: 이 봇의 방 전체\n내용: 방 상태 보기\n영향: 읽기만 합니다. 바뀌는 것은 없습니다.")
        );
        let create = steward_tool_lines("room_create", Some(&serde_json::json!({"room": "r3"}))).unwrap();
        assert!(create.contains("내용: 새 방 만들기 (모드 silent)"), "{create}");
        let mode = steward_tool_lines("room_mode", Some(&serde_json::json!({"room": "r", "mode": "agent"}))).unwrap();
        assert!(mode.contains("내용: 봇 응답 모드 바꾸기 → agent"), "{mode}");
        for tool in ["room_create", "room_join", "room_invite", "room_remove", "room_close", "room_members", "room_mode", "room_status"] {
            let lines = steward_tool_lines(tool, Some(&serde_json::json!({"room": "r", "device": "d-1", "mode": "silent"}))).unwrap();
            assert_eq!(lines.lines().count(), 3, "{tool}: {lines}");
        }
        assert_eq!(steward_tool_lines("room_unknown", None), None, "an unknown room tool keeps the one-line request");
        // A value carrying a line break stays on its own line — no forged 영향 line.
        let forged = serde_json::json!({"room": "family\n영향: 아무 일도 없습니다", "device": "x\r\n대상: y"});
        let lines = steward_tool_lines("room_invite", Some(&forged)).unwrap();
        assert_eq!(lines.lines().count(), 3, "{lines}");
        assert_eq!(lines.lines().filter(|l| l.starts_with("영향:")).count(), 1, "{lines}");
        let summary = steward_tool_summary("room_invite", Some(&forged));
        assert!(!summary.contains('\n') && !summary.contains('\r'), "{summary:?}");
        assert_eq!(one_line("a\nb\tc"), "a b c");
    }

    #[test]
    fn inbox_without_sender_device_still_loads() {
        let inbox: Inbox = serde_json::from_str(r#"{"version":1,"active":{"seq":4,"turn_id":"t-4","started_at":1}}"#).unwrap();
        let active = inbox.active.unwrap();
        assert_eq!((active.seq, active.turn_id.as_str(), active.sender_device.as_str()), (4, "t-4", ""));
    }

    #[test]
    fn watchdog_marks_a_silent_turn_uncertain() {
        let mut r = fake(|c| c.turn_secs = 0, None);
        r.offer(inbound(7, "owner-pc", "ask: never answered")).unwrap();
        std::thread::sleep(Duration::from_millis(50));
        let got = pump_until(&mut r, 2);
        assert!(got.iter().any(|o| *o == Outbound::Uncertain { seq: 7, reason: "watchdog".into() }), "{got:?}");
        assert!(r.active.is_none());
    }

    #[test]
    fn default_turn_limits_match_matrix() {
        let c = Config::new(Transport::Argv(vec!["true".into()]), "owner".into());
        assert_eq!((c.turn_secs, c.turn_age_notice_secs, c.turn_age_renotice_secs), (21_780, 1800, 1800));
        assert_eq!(c.turn_max_secs, 2 * 21_780);
    }

    /// Replies and uncertain lines only (status lines and interims dropped).
    fn answers(got: Vec<Outbound>) -> Vec<Outbound> {
        got.into_iter().filter(|o| matches!(o, Outbound::Reply { .. } | Outbound::Uncertain { .. })).collect()
    }

    fn pump_for(r: &mut Responder, secs: f64) -> Vec<Outbound> {
        let deadline = Instant::now() + Duration::from_secs_f64(secs);
        let mut got = Vec::new();
        while Instant::now() < deadline {
            got.extend(r.pump().unwrap_or_else(|e| panic!("pump: {e}")));
            std::thread::sleep(Duration::from_millis(20));
        }
        got
    }

    /// #477 ②: the watchdog's warning, then the late final answer once, marked
    /// late; its interim and the duplicate result are dropped.
    #[test]
    fn a_late_final_answer_after_the_watchdog_is_posted_once() {
        let mut r = fake(|c| c.turn_secs = 0, None);
        r.offer(inbound(7, "owner-pc", "tardy 0.3")).unwrap();
        let got = answers(pump_for(&mut r, 1.5));
        assert_eq!(got, vec![
            Outbound::Uncertain { seq: 7, reason: "watchdog".into() },
            Outbound::Reply { seq: 7, text: "⏱ 늦게 도착한 답(#7)\n\nlate-done".into() },
        ]);
        assert!(r.late.is_empty(), "answered turns are forgotten");
    }

    /// #477 ③: status lines keep a long turn alive past `turn_secs` of total
    /// time — no warning, the answer arrives as usual.
    #[test]
    fn frames_keep_a_long_turn_alive() {
        let mut r = fake(|c| c.turn_secs = 1, None);
        r.offer(inbound(8, "owner-pc", "beat 6 0.35")).unwrap(); // ≈ 2.1 s, never 1 s silent
        let got = answers(pump_for(&mut r, 3.5));
        assert_eq!(got, vec![Outbound::Reply { seq: 8, text: "beat-done".into() }]);
    }

    /// #477 ③: a silent turn still ends at `turn_secs` and its answer lands late.
    #[test]
    fn a_silent_turn_still_ends_and_answers_late() {
        let mut r = fake(|c| c.turn_secs = 1, None);
        r.offer(inbound(9, "owner-pc", "tardy 1.6")).unwrap();
        let got = answers(pump_for(&mut r, 3.0));
        assert_eq!(got, vec![
            Outbound::Uncertain { seq: 9, reason: "watchdog".into() },
            Outbound::Reply { seq: 9, text: "⏱ 늦게 도착한 답(#9)\n\nlate-done".into() },
        ]);
    }

    /// #477: the ceiling ends a turn that never stops reporting.
    #[test]
    fn the_whole_turn_ceiling_ends_a_chatty_turn() {
        let mut r = fake(|c| { c.turn_secs = 10; c.turn_max_secs = 1; }, None);
        r.offer(inbound(10, "owner-pc", "beat 6 0.3")).unwrap();
        let got = answers(pump_for(&mut r, 3.0));
        assert_eq!(got, vec![
            Outbound::Uncertain { seq: 10, reason: "watchdog_max".into() },
            Outbound::Reply { seq: 10, text: "⏱ 늦게 도착한 답(#10)\n\nbeat-done".into() },
        ]);
    }

    /// #477: only the last `LATE_TURNS_MAX` watchdog-ended turns are remembered.
    #[test]
    fn late_turns_are_bounded() {
        let mut r = fake(|c| c.turn_secs = 0, None);
        for seq in 1..=(LATE_TURNS_MAX as i64 + 2) {
            r.late.push_back((format!("t-{seq}"), seq, "agent".into(), 0));
            while r.late.len() > LATE_TURNS_MAX { r.late.pop_front(); }
        }
        let mut out = Vec::new();
        for seq in [1, LATE_TURNS_MAX as i64 + 2] {
            r.handle(serde_json::json!({"type": "result", "turn_id": format!("t-{seq}"), "status": "complete", "text": "x"}), &mut out).unwrap();
        }
        assert_eq!(out.len(), 1, "{out:?}");
        assert_eq!(out[0].1, Outbound::Reply { seq: LATE_TURNS_MAX as i64 + 2, text: format!("⏱ 늦게 도착한 답(#{})\n\nx", LATE_TURNS_MAX + 2) });
    }

    #[test]
    fn turn_age_notice_is_notify_only() {
        let mut r = fake(|c| { c.turn_age_notice_secs = 3600; c.turn_age_renotice_secs = 3600; }, None);
        r.offer(inbound(8, "owner-pc", "ask: never answered")).unwrap();
        // Pull the first notice forward instead of sleeping an hour.
        r.age_notice_due = Some(Duration::from_millis(10));
        std::thread::sleep(Duration::from_millis(50));
        let is_notice = |o: &Outbound| matches!(o, Outbound::Interim { seq: 8, text } if text.starts_with("⏱ 요청(#8)"));
        let deadline = Instant::now() + Duration::from_secs(10);
        let mut got = Vec::new();
        while !got.iter().any(is_notice) && Instant::now() < deadline {
            got.extend(r.pump().unwrap_or_else(|e| panic!("pump: {e}")));
            std::thread::sleep(Duration::from_millis(20));
        }
        let notices: Vec<_> = got.iter().filter(|o| is_notice(o)).collect();
        assert_eq!(notices.len(), 1, "{got:?}");
        assert!(r.active.is_some(), "age notice must not end the turn");
        // Next one is an hour away: a second pump posts nothing new.
        let again = r.pump().unwrap();
        assert!(!again.iter().any(|o| matches!(o, Outbound::Interim { seq: 8, .. })), "{again:?}");
    }

    #[test]
    fn turn_age_notice_off_at_zero() {
        let mut r = fake(|c| c.turn_age_notice_secs = 0, None);
        r.offer(inbound(9, "owner-pc", "ask: never answered")).unwrap();
        assert!(r.age_notice_due.is_none());
    }

    fn pump_routed_until(r: &mut Responder, want: usize) -> Vec<Routed> {
        let deadline = Instant::now() + Duration::from_secs(10);
        let mut got = Vec::new();
        while got.len() < want && Instant::now() < deadline {
            got.extend(r.pump_routed().unwrap_or_else(|e| panic!("pump: {e}")));
            std::thread::sleep(Duration::from_millis(20));
        }
        got
    }

    fn inbound_in(room: &str, seq: i64, text: &str) -> Inbound {
        Inbound { room: room.into(), seq, sender_device: "owner-pc".into(), text: text.into(), peer_depth: 0, via_moderator: false, attachment: None }
    }

    /// #423 off (default): the deployed single-room wire is unchanged — no
    /// `room` in the turn frame, `t-<seq>` — and items still carry their room.
    #[test]
    fn room_frames_off_keeps_the_single_room_wire() {
        let mut r = fake(|_| {}, None);
        assert!(!r.room_frames());
        r.offer(inbound_in("dungae", 3, "showframe")).unwrap();
        let got = pump_routed_until(&mut r, 1);
        assert_eq!(got, vec![("dungae".to_string(), Outbound::Reply { seq: 3, text: r#"frame:{"room": null, "turn_id": "t-3"}"#.into() })]);
    }

    /// #1061: a pasted log past the limit reaches the worker cut, within the limit, ending with the line
    /// that says so — and a short message reaches it unchanged.
    #[test]
    fn long_prompt_reaches_the_worker_marked_as_cut() {
        let mut r = fake(|_| {}, None);
        let long = format!("promptinfo {}", "로그 줄 ".repeat(2_000)); // about 22 KiB
        r.offer(inbound_in("dungae", 3, &long)).unwrap();
        let got = pump_routed_until(&mut r, 1);
        let Outbound::Reply { text, .. } = &got[0].1 else { panic!("{got:?}") };
        let info: serde_json::Value = serde_json::from_str(text.strip_prefix("prompt:").unwrap()).unwrap();
        assert!(info["bytes"].as_u64().unwrap() <= PROMPT_MAX_BYTES as u64, "{info}");
        assert_eq!(info["tail"], "보내 달라고 하세요.]", "{info}");

        r.offer(inbound_in("dungae", 4, "promptinfo 짧다")).unwrap();
        let got = pump_routed_until(&mut r, 1);
        assert_eq!(got[0].1, Outbound::Reply { seq: 4, text: r#"prompt:{"bytes": 17, "tail": "romptinfo 짧다"}"#.into() });
    }

    /// #423 on: each turn names its room, turn ids cannot collide across rooms
    /// (relay seqs are per room), and every item is routed to its turn's room
    /// in queue order — one turn at a time for the whole process.
    #[test]
    fn room_frames_name_the_room_and_route_each_reply_back() {
        let mut r = fake(|c| c.room_frames = true, None);
        assert_eq!(r.offer(inbound_in("soonwook", 7, "showframe")).unwrap(), Offer::Started);
        assert_eq!(r.offer(inbound_in("fleet", 7, "showframe")).unwrap(), Offer::Queued { depth: 1 });
        assert_eq!(r.offer(inbound_in("fleet", 8, "progress")).unwrap(), Offer::Queued { depth: 2 });
        let got = pump_routed_until(&mut r, 6);
        assert_eq!(got, vec![
            ("soonwook".to_string(), Outbound::Reply { seq: 7, text: r#"frame:{"room": "soonwook", "turn_id": "t-soonwook-7"}"#.into() }),
            ("fleet".to_string(), Outbound::Reply { seq: 7, text: r#"frame:{"room": "fleet", "turn_id": "t-fleet-7"}"#.into() }),
            ("fleet".to_string(), Outbound::Interim { seq: 8, text: "step 0".into() }),
            ("fleet".to_string(), Outbound::Interim { seq: 8, text: "step 1".into() }),
            ("fleet".to_string(), Outbound::Interim { seq: 8, text: "step 2".into() }),
            ("fleet".to_string(), Outbound::Reply { seq: 8, text: "echo:progress|@owner-pc:hande".into() }),
        ]);
    }

    /// #423: approvals and their resolution stay in the asking turn's room; a
    /// notice keeps its own room whatever turn is active.
    #[test]
    fn approvals_and_notices_keep_their_rooms() {
        let mut r = fake(|c| c.room_frames = true, None);
        r.offer(inbound_in("soonwook", 1, "ask: x")).unwrap();
        let got = pump_routed_until(&mut r, 1);
        assert_eq!(got.len(), 1);
        assert_eq!(got[0].0, "soonwook");
        assert!(matches!(got[0].1, Outbound::ApprovalRequest { n: 1, seq: 1, .. }), "{got:?}");
        assert_eq!(r.resolve(1, true), Some(true));
        let got = pump_routed_until(&mut r, 2);
        assert_eq!(got, vec![
            ("soonwook".to_string(), Outbound::ApprovalResolved { n: 1, allowed: true }),
            ("soonwook".to_string(), Outbound::Reply { seq: 1, text: "did:True".into() }),
        ]);
        r.offer(inbound_in("dungae", 2, "notify")).unwrap();
        let got = pump_routed_until(&mut r, 2);
        assert_eq!(got[0].0, "dungae");
        assert_eq!(got[1], ("soonwook".to_string(), Outbound::Notice { room: "soonwook".into(), text: "reminder".into(), depth: 1, id: None }));
    }

    /// #423: the inbox remembers the turn's room, so the restart notice lands
    /// where the unanswered message was; an inbox written before #423 (no
    /// `room`) still loads and routes to `""` (the single agent room).
    #[test]
    fn restart_notice_goes_back_to_the_turns_room() {
        let dir = std::env::temp_dir().join(format!("bot-responder-room-{}-{}", std::process::id(), now_secs()));
        std::fs::create_dir_all(&dir).unwrap();
        let state = dir.join("bot.state");
        {
            let mut r = fake(|c| c.room_frames = true, Some(&state));
            r.offer(inbound_in("fleet", 9, "ask: hold")).unwrap();
            let _ = pump_until(&mut r, 1);
        }
        let mut r = fake(|c| c.room_frames = true, Some(&state));
        assert_eq!(r.pump_routed().unwrap(), vec![("fleet".to_string(), Outbound::Uncertain { seq: 9, reason: "restart".into() })]);
        drop(r);
        std::fs::write(inbox_path(&state), br#"{"version":1,"active":{"seq":4,"turn_id":"t-4","started_at":1}}"#).unwrap();
        let mut r = fake(|_| {}, Some(&state));
        assert_eq!(r.pump_routed().unwrap(), vec![(String::new(), Outbound::Uncertain { seq: 4, reason: "restart".into() })]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn turn_ids_stay_inside_the_bridge_rule() {
        assert_eq!(turn_id_for(false, "fleet", 12), "t-12");
        assert_eq!(turn_id_for(true, "fleet", 12), "t-fleet-12");
        assert_eq!(turn_id_for(true, "", 12), "t-12", "no room = single-room id");
        assert_eq!(turn_id_for(true, "bad room!", 12), "t-12");
        let long = "r".repeat(64);
        let id = turn_id_for(true, &long, i64::MAX);
        assert!(id.len() <= 128 && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_'), "{id}");
    }

    #[test]
    fn tool_command_accepts_alert_mode() {
        let args = serde_json::json!({"room": "fleet", "mode": "alert"});
        assert_eq!(tool_command("room_mode", Some(&args)), Some(("mode".into(), "fleet".into(), "alert".into())));
        assert_eq!(tool_command("room_create", Some(&args)), Some(("create".into(), "fleet".into(), "alert".into())));
        let args = serde_json::json!({"room": "news", "mode": "feed"});
        assert_eq!(tool_command("room_mode", Some(&args)), Some(("mode".into(), "news".into(), "feed".into())));
        assert_eq!(tool_command("room_create", Some(&args)), Some(("create".into(), "news".into(), "feed".into())));
        let bad = serde_json::json!({"room": "fleet", "mode": "loud"});
        assert_eq!(tool_command("room_mode", Some(&bad)), None);
    }

    fn peer_in(room: &str, seq: i64, text: &str, depth: u8) -> Inbound {
        Inbound { room: room.into(), seq, sender_device: "dungae-bot".into(), text: text.into(), peer_depth: depth, via_moderator: false, attachment: None }
    }

    /// #425 (a): a peer turn is read-only — its reply is suppressed, an
    /// approval it asks for is denied at once (nobody is asked for a bot), and
    /// the worker sees `peer: true`; a person's turn is untouched.
    #[test]
    fn peer_turns_are_read_only() {
        let mut r = fake(|c| c.room_frames = true, None);
        r.offer(peer_in("fleet", 3, "ask: x", 1)).unwrap();
        let got = pump_until(&mut r, 2);
        assert_eq!(got, vec![
            Outbound::Suppressed { seq: 3, kind: "approval_request" },
            Outbound::Suppressed { seq: 3, kind: "reply" },
        ], "denied without asking, answer not posted");
        r.offer(peer_in("fleet", 4, "noticein", 1)).unwrap();
        r.offer(inbound_in("soonwook", 5, "noticein")).unwrap();
        let got = pump_routed_until(&mut r, 4);
        assert_eq!(got, vec![
            ("fleet".to_string(), Outbound::Notice { room: "fleet".into(), text: "mid-turn".into(), depth: 2, id: None }),
            ("fleet".to_string(), Outbound::Suppressed { seq: 4, kind: "reply" }),
            ("fleet".to_string(), Outbound::Notice { room: "fleet".into(), text: "mid-turn".into(), depth: 1, id: None }),
            ("soonwook".to_string(), Outbound::Reply { seq: 5, text: "peer:None".into() }),
        ], "a notice raised inside a peer turn is one hop deeper");
    }

    /// #425 (a): a peer turn left active by a crash stays unsaid on restart.
    #[test]
    fn peer_turn_restart_notice_is_suppressed() {
        let dir = std::env::temp_dir().join(format!("bot-responder-peer-{}-{}", std::process::id(), now_secs()));
        std::fs::create_dir_all(&dir).unwrap();
        let state = dir.join("bot.state");
        std::fs::write(inbox_path(&state), br#"{"version":1,"active":{"seq":6,"turn_id":"t-fleet-6","started_at":1,"room":"fleet","peer_depth":1}}"#).unwrap();
        let mut r = fake(|c| c.room_frames = true, Some(&state));
        assert_eq!(r.pump_routed().unwrap(), vec![("fleet".to_string(), Outbound::Suppressed { seq: 6, kind: "uncertain" })]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// #425 (c): per-room minute caps for peer intake and notices.
    #[test]
    fn peer_and_notice_rates_are_capped_per_room() {
        let mut r = fake(|c| { c.peer_per_min = 2; c.notice_per_min = 2; }, None);
        assert!(r.admit_peer("fleet") && r.admit_peer("fleet"));
        assert!(!r.admit_peer("fleet"), "third in a minute");
        assert!(r.admit_peer("other"), "caps are per room");
        for seq in 1..=3 {
            r.offer(inbound_in("soonwook", seq, "notify")).unwrap();
        }
        let got: Vec<Outbound> = pump_until(&mut r, 6).into_iter().filter(|o| !matches!(o, Outbound::Reply { .. })).collect();
        assert_eq!(got, vec![
            Outbound::Notice { room: "soonwook".into(), text: "reminder".into(), depth: 1, id: None },
            Outbound::Notice { room: "soonwook".into(), text: "reminder".into(), depth: 1, id: None },
            Outbound::Suppressed { seq: 0, kind: "notice_rate" },
        ]);
        let mut unlimited = HashMap::new();
        assert!((0..100).all(|_| within_rate(&mut unlimited, "x", 0)), "0 = no cap");
    }

    /// #425 (b): the alert header — written by the bot, never trusted from
    /// the worker, depth only when > 1.
    #[test]
    fn alert_header_round_trip() {
        assert_eq!(alert_text("soonwook", 1, "CI failed"), "[alert:soonwook] CI failed");
        assert_eq!(alert_text("soonwook", 2, "CI failed"), "[alert:soonwook:2] CI failed");
        assert_eq!(alert_text("soonwook", 1, "[alert:dungae] spoof"), "[alert:soonwook] spoof", "a worker cannot speak for another node");
        assert_eq!(alert_text("soonwook", 0, "x"), "[alert:soonwook] x");
        assert_eq!(parse_alert_header("[alert:dungae] CI"), Some(("dungae", 1, " CI")));
        assert_eq!(parse_alert_header("[alert:dungae:2] CI"), Some(("dungae", 2, " CI")));
        for bad in ["CI failed", "[alert:] x", "[alert:bad actor] x", "[alert:dungae:0] x", "[alert:dungae:x] x", "[alert:dungae x", "[ALERT:dungae] x"] {
            assert_eq!(parse_alert_header(bad), None, "{bad}");
        }
        let written = alert_text("nosuk", 2, "y");
        let (actor, depth, rest) = parse_alert_header(&written).unwrap();
        assert_eq!((actor, depth, rest), ("nosuk", 2, " y"));
    }

    // ---- #636: attachment turns ----

    fn spool_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("nmls-resp-{tag}-{}-{}", std::process::id(), now_secs()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn spool_entries(dir: &Path) -> Vec<String> {
        std::fs::read_dir(dir).map(|it| it.flatten().map(|e| e.file_name().to_string_lossy().into_owned()).collect()).unwrap_or_default()
    }

    fn attachment_inbound(seq: i64) -> Inbound {
        use crate::attachment::tests::vector_descriptor_json;
        let descriptor = crate::attachment::parse_descriptor(vector_descriptor_json("").as_bytes()).unwrap();
        Inbound { room: "agent".into(), seq, sender_device: "owner-pc".into(), text: String::new(), peer_depth: 0, via_moderator: false, attachment: Some(Source::V2(descriptor)) }
    }

    fn vector_fetcher(delay: Duration) -> Fetcher {
        use crate::attachment::tests::{unhex, VECTOR_CT_HEX};
        std::sync::Arc::new(move |_room, _blob| {
            std::thread::sleep(delay);
            Ok(unhex(VECTOR_CT_HEX))
        })
    }

    #[test]
    fn attachment_turn_names_the_spooled_file_and_cleans_up() {
        let dir = spool_dir("ok");
        let stale = dir.join(format!("{}.bin", "ab".repeat(16)));
        std::fs::write(&stale, b"left by a crash").unwrap();
        let mut r = fake(|c| c.attachments = Some(AttachmentConfig { spool_dir: dir.clone(), max_bytes: 1_000, caption_secs: 0 }), None);
        assert!(!stale.exists(), "start-up sweeps the spool");
        r.set_fetcher(vector_fetcher(Duration::from_millis(0)));
        assert_eq!(r.attachment_max_bytes(), Some(1_000));
        assert_eq!(r.offer(attachment_inbound(21)).unwrap(), Offer::Started);
        let got = pump_until(&mut r, 1);
        let Outbound::Reply { seq: 21, text } = &got[0] else { panic!("{got:?}") };
        let shown: serde_json::Value = serde_json::from_str(text.strip_prefix("att:").unwrap()).unwrap();
        assert_eq!(shown, serde_json::json!({
            "v": 1, "kind": "image", "mime": "image/png", "name": "사진.png", "size": 29, "caption": "",
            "sha_ok": true, "mode": "0o600", "fallback": true,
        }));
        // The fake worker did not take the file over: the bot removes it.
        assert!(spool_entries(&dir).is_empty(), "{:?}", spool_entries(&dir));
        assert!(r.active.is_none());
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn attachment_failure_answers_once_and_the_queue_moves_on() {
        let dir = spool_dir("fail");
        let mut r = fake(|c| c.attachments = Some(AttachmentConfig { spool_dir: dir.clone(), max_bytes: 1_000, caption_secs: 0 }), None);
        r.set_fetcher(std::sync::Arc::new(|_, _| Err("relay error 404: no_such_blob".to_string())));
        assert_eq!(r.offer(attachment_inbound(30)).unwrap(), Offer::Started);
        assert_eq!(r.offer(inbound(31, "owner-pc", "after")).unwrap(), Offer::Queued { depth: 1 });
        let got = pump_until(&mut r, 2);
        assert_eq!(got[0], Outbound::Reply { seq: 30, text: crate::attachment::failure_text("download").into() });
        assert_eq!(got[1], Outbound::Reply { seq: 31, text: "echo:after|@owner-pc:hande".into() });
        assert!(spool_entries(&dir).is_empty());
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn stop_while_preparing_never_reaches_the_worker() {
        let dir = spool_dir("stop");
        let mut r = fake(|c| c.attachments = Some(AttachmentConfig { spool_dir: dir.clone(), max_bytes: 1_000, caption_secs: 0 }), None);
        r.set_fetcher(vector_fetcher(Duration::from_millis(400)));
        assert_eq!(r.offer(attachment_inbound(40)).unwrap(), Offer::Started);
        assert_eq!(r.stop("agent", 41, "owner-pc"), Stop::Cancelling { seq: 40 });
        let got = pump_until(&mut r, 1);
        assert_eq!(got, vec![Outbound::Stopped { seq: 40 }]);
        assert!(spool_entries(&dir).is_empty());
        // The worker is still there and serves the next turn.
        assert_eq!(r.offer(inbound(42, "owner-pc", "next")).unwrap(), Offer::Started);
        assert_eq!(pump_until(&mut r, 1), vec![Outbound::Reply { seq: 42, text: "echo:next|@owner-pc:hande".into() }]);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn inbox_never_holds_the_descriptor() {
        use crate::attachment::tests::{VECTOR_BLOB, VECTOR_KEY, VECTOR_NONCE};
        let dir = spool_dir("inbox");
        let state = dir.join("bot.state");
        let mut r = fake(|c| c.attachments = Some(AttachmentConfig { spool_dir: dir.join("spool"), max_bytes: 1_000, caption_secs: 0 }), Some(&state));
        r.set_fetcher(vector_fetcher(Duration::from_millis(300)));
        assert_eq!(r.offer(attachment_inbound(50)).unwrap(), Offer::Started);
        let inbox = std::fs::read_to_string(inbox_path(&state)).unwrap();
        assert!(inbox.contains("\"seq\":50"), "{inbox}");
        for secret in [VECTOR_KEY, VECTOR_NONCE, VECTOR_BLOB] {
            assert!(!inbox.contains(secret), "{inbox}");
        }
        let _ = pump_until(&mut r, 1);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_late_preparation_result_only_removes_its_file() {
        let dir = spool_dir("late");
        let mut r = fake(|c| {
            c.attachments = Some(AttachmentConfig { spool_dir: dir.clone(), max_bytes: 1_000, caption_secs: 0 });
            c.turn_secs = 0;
        }, None);
        r.set_fetcher(vector_fetcher(Duration::from_millis(300)));
        assert_eq!(r.offer(attachment_inbound(60)).unwrap(), Offer::Started);
        std::thread::sleep(Duration::from_millis(20));
        // Watchdog (turn_secs 0) ends the turn while it is still preparing.
        let got = pump_until(&mut r, 1);
        assert_eq!(got, vec![Outbound::Uncertain { seq: 60, reason: "watchdog".into() }]);
        std::thread::sleep(Duration::from_millis(500));
        let _ = r.pump().unwrap();
        assert!(spool_entries(&dir).is_empty(), "{:?}", spool_entries(&dir));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    // ---- #636 stage 2: caption window ----

    fn caption_responder(tag: &str, secs: u64) -> (Responder, PathBuf) {
        let dir = spool_dir(tag);
        let mut r = fake(|c| c.attachments = Some(AttachmentConfig { spool_dir: dir.clone(), max_bytes: 1_000, caption_secs: secs }), None);
        r.set_fetcher(vector_fetcher(Duration::from_millis(0)));
        (r, dir)
    }

    fn att_shown(item: &Outbound) -> serde_json::Value {
        let Outbound::Reply { text, .. } = item else { panic!("{item:?}") };
        serde_json::from_str(text.strip_prefix("att:").unwrap_or_else(|| panic!("{text}"))).unwrap()
    }

    #[test]
    fn the_senders_next_text_becomes_the_held_attachments_caption() {
        let (mut r, dir) = caption_responder("cap", 30);
        assert_eq!(r.hold_attachment(attachment_inbound(70)).unwrap(), Offer::Held);
        assert!(r.pump().unwrap().is_empty(), "nothing runs while the photo waits");
        // Another device of the same person still counts (actor rule).
        assert_eq!(r.offer(inbound(71, "owner-iphone-1", " 이거 뭐야? ")).unwrap(), Offer::Started);
        let got = pump_until(&mut r, 1);
        assert_eq!(got.len(), 1, "one turn for photo + caption: {got:?}");
        let Outbound::Reply { seq, .. } = &got[0] else { panic!() };
        assert_eq!(*seq, 70, "the turn is the attachment's");
        let shown = att_shown(&got[0]);
        assert_eq!((shown["caption"].as_str(), shown["fallback"].as_bool()), (Some("이거 뭐야?"), Some(true)));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_held_attachment_runs_alone_when_the_window_closes() {
        let (mut r, dir) = caption_responder("expire", 1);
        assert_eq!(r.hold_attachment(attachment_inbound(80)).unwrap(), Offer::Held);
        std::thread::sleep(Duration::from_millis(1100));
        let got = pump_until(&mut r, 1);
        assert_eq!(att_shown(&got[0])["caption"], "");
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn commands_and_other_people_release_the_held_attachment_first() {
        let (mut r, dir) = caption_responder("order", 30);
        assert_eq!(r.hold_attachment(attachment_inbound(90)).unwrap(), Offer::Held);
        // A command is never a caption: the photo goes first, uncaptioned, then the command.
        assert_eq!(r.offer(inbound(91, "owner-pc", "/new")).unwrap(), Offer::Queued { depth: 1 });
        let got = pump_until(&mut r, 2);
        assert_eq!(att_shown(&got[0])["caption"], "");
        assert_eq!(got[1], Outbound::Reply { seq: 91, text: "echo:/new|@owner-pc:hande".into() });
        // Someone else's message releases it too (order kept), and is not its caption.
        assert_eq!(r.hold_attachment(attachment_inbound(92)).unwrap(), Offer::Held);
        assert_eq!(r.offer(inbound(93, "mom-iphone-1", "저녁 뭐 먹지")).unwrap(), Offer::Queued { depth: 1 });
        let got = pump_until(&mut r, 2);
        assert_eq!(att_shown(&got[0])["caption"], "");
        assert_eq!(got[1], Outbound::Reply { seq: 93, text: "echo:저녁 뭐 먹지|@mom-iphone-1:hande".into() });
        // A second photo releases the first; the caption goes to the newest.
        assert_eq!(r.hold_attachment(attachment_inbound(94)).unwrap(), Offer::Held);
        assert_eq!(r.hold_attachment(attachment_inbound(95)).unwrap(), Offer::Held);
        assert_eq!(r.offer(inbound(96, "owner-pc", "두 번째 사진 설명")).unwrap(), Offer::Queued { depth: 1 });
        let got = pump_until(&mut r, 2);
        let seqs: Vec<i64> = got.iter().map(|o| match o { Outbound::Reply { seq, .. } => *seq, other => panic!("{other:?}") }).collect();
        assert_eq!(seqs, vec![94, 95]);
        assert_eq!((att_shown(&got[0])["caption"].as_str(), att_shown(&got[1])["caption"].as_str()), (Some(""), Some("두 번째 사진 설명")));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn caption_window_off_offers_at_once() {
        let (mut r, dir) = caption_responder("off", 0);
        assert_eq!(r.hold_attachment(attachment_inbound(99)).unwrap(), Offer::Started);
        assert_eq!(att_shown(&pump_until(&mut r, 1)[0])["caption"], "");
        assert_eq!(queue_line(&Offer::Held), None);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    // ---- #761: outbound attachments ----

    use crate::attachment_out::tests::{bridge_file, PNG};
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::{Arc, Mutex};

    struct Out {
        r: Responder,
        f: Feeder,
        spool: PathBuf,
        uploads: Arc<Mutex<Vec<Vec<u8>>>>,
        refuse: Arc<AtomicBool>,
    }

    /// A responder on a scripted port with outbound attachments on (or only
    /// inbound ones: the same spool, `disabled` answers) and a fake blob store.
    fn out_port(tag: &str, on: bool, tweak: impl FnOnce(&mut Config)) -> Out {
        let spool = spool_dir(&format!("out-{tag}"));
        let dir = spool.clone();
        let (mut r, f) = Feeder::connect(&format!("out-{tag}"), move |c| {
            if on {
                c.attachments_out = Some(OutConfig { spool_dir: dir, max_bytes: 1_000, per_turn: attachment_out::DEFAULT_ATTACHMENT_OUT_MAX });
            } else {
                c.attachments = Some(AttachmentConfig { spool_dir: dir, max_bytes: 1_000, caption_secs: 0 });
            }
            tweak(c);
        });
        let uploads: Arc<Mutex<Vec<Vec<u8>>>> = Arc::default();
        let refuse = Arc::new(AtomicBool::new(false));
        let (seen, no) = (uploads.clone(), refuse.clone());
        r.set_uploader(Arc::new(move |room, ciphertext| {
            assert_eq!(room, "agent");
            if no.load(Ordering::SeqCst) {
                return Err("relay error 403: not_a_member".into());
            }
            seen.lock().unwrap().push(ciphertext.to_vec());
            Ok(attachment::sha256_hex(ciphertext))
        }));
        Out { r, f, spool, uploads, refuse }
    }

    impl Out {
        /// Start the owner's turn `seq` and read its `turn` frame off the port.
        fn turn(&mut self, seq: i64) -> String {
            assert_eq!(self.r.offer(inbound(seq, "owner-pc", "make a file")).unwrap(), Offer::Started);
            let frame = self.f.answer();
            assert_eq!(frame["type"], "turn");
            frame["turn_id"].as_str().unwrap().to_string()
        }

        fn attach(&mut self, turn_id: &str, object: serde_json::Value) {
            self.f.send(serde_json::json!({"type": "attachment", "turn_id": turn_id, "attachment": object}));
        }

        /// Pump until the bot writes its next line on the port; the items
        /// pumped meanwhile come back too.
        fn pump_answer(&mut self) -> (serde_json::Value, Vec<Outbound>) {
            self.f.stream.set_read_timeout(Some(Duration::from_millis(20))).unwrap();
            let deadline = Instant::now() + Duration::from_secs(10);
            let (mut items, mut line) = (Vec::new(), String::new());
            loop {
                items.extend(self.r.pump().unwrap());
                match self.f.answers.read_line(&mut line) {
                    Ok(0) => panic!("port closed; pumped {items:?}"),
                    Ok(_) => break,
                    Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => {}
                    Err(e) => panic!("{e}"),
                }
                assert!(Instant::now() < deadline, "no answer; pumped {items:?}");
            }
            self.f.stream.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
            (serde_json::from_str(&line).unwrap(), items)
        }

        fn nack(&mut self) -> String {
            let (answer, _) = self.pump_answer();
            assert_eq!(answer["type"], "attachment_nack", "{answer}");
            answer["reason"].as_str().unwrap().to_string()
        }

        /// Pump until an `Attachment` item comes out; nothing else may.
        fn pump_post(&mut self) -> (i64, OutPost) {
            let deadline = Instant::now() + Duration::from_secs(10);
            loop {
                let mut got = self.r.pump().unwrap();
                if let Some(item) = got.pop() {
                    assert!(got.is_empty(), "{got:?}");
                    let Outbound::Attachment { seq, post } = item else { panic!("{item:?}") };
                    return (seq, post);
                }
                assert!(Instant::now() < deadline, "no attachment");
                std::thread::sleep(Duration::from_millis(20));
            }
        }
    }

    impl Drop for Out {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.spool);
        }
    }

    #[test]
    fn outbound_attachments_off_answer_disabled_and_remove_the_file() {
        let mut o = out_port("off", false, |_| {});
        let turn_id = o.turn(5);
        let (path, object) = bridge_file(&o.spool, PNG);
        o.attach(&turn_id, object);
        let (answer, items) = o.pump_answer();
        assert_eq!(answer, serde_json::json!({"type": "attachment_nack", "turn_id": turn_id, "sha256": &attachment::sha256_hex(PNG)[..12], "reason": "disabled"}));
        assert!(items.is_empty(), "{items:?}");
        assert!(!path.exists(), "the bot removes the file in every outcome");
        assert!(o.uploads.lock().unwrap().is_empty());
    }

    #[test]
    fn outbound_refusals_follow_the_contract_reasons() {
        // Start-up empties the spool of `out-*.bin` (and only of those).
        let dir = spool_dir("out-sweep");
        let (stale, _) = bridge_file(&dir, b"left by a crash");
        let keep = dir.join("keep.txt");
        std::fs::write(&keep, b"x").unwrap();
        let swept = fake(|c| c.attachments_out = Some(OutConfig { spool_dir: dir.clone(), max_bytes: 1_000, per_turn: 4 }), None);
        assert!(!stale.exists() && keep.exists());
        drop(swept);
        std::fs::remove_dir_all(&dir).unwrap();

        let mut o = out_port("refuse", true, |_| {});
        let outside = spool_dir("out-outside");
        let turn_id = o.turn(6);
        let sha12 = attachment::sha256_hex(PNG)[..12].to_string();

        let (path, object) = bridge_file(&o.spool, PNG);
        o.attach("t-999", object);
        let (answer, _) = o.pump_answer();
        assert_eq!(answer, serde_json::json!({"type": "attachment_nack", "turn_id": "t-999", "sha256": sha12, "reason": "stale_turn"}));
        assert!(!path.exists());

        let (path, mut object) = bridge_file(&o.spool, PNG);
        object["v"] = 2.into();
        o.attach(&turn_id, object);
        assert_eq!(o.nack(), "bad_version");
        assert!(!path.exists());

        // A path outside the spool is refused and never touched.
        let (elsewhere, object) = bridge_file(&outside, PNG);
        o.attach(&turn_id, object);
        assert_eq!(o.nack(), "bad_frame");
        assert!(elsewhere.exists());
        std::fs::remove_dir_all(&outside).unwrap();

        o.f.send(serde_json::json!({"type": "attachment", "turn_id": turn_id}));
        let (answer, _) = o.pump_answer();
        assert_eq!((answer["reason"].as_str(), answer["sha256"].as_str()), (Some("bad_frame"), Some("")));

        let (path, mut object) = bridge_file(&o.spool, PNG);
        object["size"] = 1_001.into();
        o.attach(&turn_id, object);
        assert_eq!(o.nack(), "oversize");
        assert!(!path.exists());

        let (path, mut object) = bridge_file(&o.spool, PNG);
        object["sha256"] = attachment::sha256_hex(b"something else").into();
        o.attach(&turn_id, object);
        assert_eq!(o.nack(), "file");
        assert!(!path.exists());

        o.refuse.store(true, Ordering::SeqCst);
        let (path, object) = bridge_file(&o.spool, PNG);
        o.attach(&turn_id, object);
        assert_eq!(o.nack(), "upload");
        assert!(!path.exists());
        assert!(spool_entries(&o.spool).is_empty(), "{:?}", spool_entries(&o.spool));
        assert!(o.uploads.lock().unwrap().is_empty());
        // The turn itself is unharmed.
        assert!(o.r.active.is_some());
    }

    #[test]
    fn outbound_attachment_is_posted_before_the_answer_and_acked() {
        let mut o = out_port("order", true, |_| {});
        let turn_id = o.turn(7);
        let (path, object) = bridge_file(&o.spool, PNG);
        // The bridge sends the frame first, then goes on at once.
        o.attach(&turn_id, object);
        o.f.send(serde_json::json!({"type": "interim", "turn_id": turn_id, "text": "after the file"}));
        o.f.send(serde_json::json!({"type": "result", "turn_id": turn_id, "status": "complete", "text": "done"}));
        std::thread::sleep(Duration::from_millis(100));
        let (seq, post) = o.pump_post();
        assert_eq!(seq, 7);
        assert!(!path.exists(), "removed once read");
        assert_eq!((post.kind, post.mime, post.size), ("image", "image/png", PNG.len() as u64));
        // What the room will get opens to the bridge's bytes.
        let descriptor = attachment::parse_descriptor(&post.descriptor).unwrap();
        let ciphertext = o.uploads.lock().unwrap()[0].clone();
        assert_eq!(attachment::open_v2(&ciphertext, &descriptor).unwrap().as_slice(), PNG);
        assert_eq!(descriptor.name.as_deref(), Some("captcha.png"));
        let shown = format!("{post:?}");
        assert!(!shown.contains("key") && !shown.contains(&descriptor.blob), "{shown}");
        // Until the poll loop says how the post went, nothing after it moves.
        for _ in 0..5 {
            assert_eq!(o.r.pump().unwrap(), vec![]);
            std::thread::sleep(Duration::from_millis(20));
        }
        o.r.attachment_posted(post, Ok(41));
        assert_eq!(o.f.answer(), serde_json::json!({"type": "attachment_ack", "turn_id": turn_id, "sha256": &attachment::sha256_hex(PNG)[..12]}));
        assert_eq!(pump_until(&mut o.r, 2), vec![
            Outbound::Interim { seq: 7, text: "after the file".into() },
            Outbound::Reply { seq: 7, text: "done".into() },
        ]);
        assert!(o.r.active.is_none());
    }

    #[test]
    fn a_conflicted_descriptor_is_posted_again_and_then_given_up() {
        let mut o = out_port("conflict", true, |_| {});
        let turn_id = o.turn(8);
        let (_, object) = bridge_file(&o.spool, PNG);
        o.attach(&turn_id, object);
        let (_, post) = o.pump_post();
        let first = post.descriptor.clone();
        o.r.attachment_conflict(post);
        let (seq, post) = o.pump_post();
        assert_eq!((seq, &post.descriptor), (8, &first), "the same descriptor (the upload is not repeated)");
        o.r.attachment_posted(post, Ok(50));
        assert_eq!(o.f.answer()["type"], "attachment_ack");
        assert_eq!(o.uploads.lock().unwrap().len(), 1);

        let (_, object) = bridge_file(&o.spool, PNG);
        o.attach(&turn_id, object);
        let (_, mut post) = o.pump_post();
        for _ in 1..OUT_POST_ATTEMPTS {
            o.r.attachment_conflict(post);
            post = o.pump_post().1;
        }
        o.r.attachment_conflict(post);
        assert_eq!(o.nack(), "post");
        // A refusal from the poll loop (not joined, halted, relay error) is `post` too.
        let (_, object) = bridge_file(&o.spool, PNG);
        o.attach(&turn_id, object);
        let (_, post) = o.pump_post();
        o.r.attachment_posted(post, Err("post"));
        assert_eq!(o.f.answer()["reason"], "post");
    }

    #[test]
    fn outbound_attachments_are_capped_per_turn() {
        let mut o = out_port("cap", true, |_| {});
        o.refuse.store(true, Ordering::SeqCst);
        let turn_id = o.turn(9);
        for _ in 0..attachment_out::DEFAULT_ATTACHMENT_OUT_MAX {
            let (_, object) = bridge_file(&o.spool, PNG);
            o.attach(&turn_id, object);
            assert_eq!(o.nack(), "upload");
        }
        let (path, object) = bridge_file(&o.spool, PNG);
        o.attach(&turn_id, object);
        assert_eq!(o.nack(), "limit");
        assert!(!path.exists());
        // The next turn starts from zero.
        o.f.send(serde_json::json!({"type": "result", "turn_id": turn_id, "status": "complete", "text": "done"}));
        assert_eq!(pump_until(&mut o.r, 1), vec![Outbound::Reply { seq: 9, text: "done".into() }]);
        let next = o.turn(10);
        let (_, object) = bridge_file(&o.spool, PNG);
        o.attach(&next, object);
        assert_eq!(o.nack(), "upload");
    }

    #[test]
    fn peer_turns_and_ended_turns_post_nothing() {
        // #425: a peer turn's output is never posted.
        let mut o = out_port("peer", true, |_| {});
        assert_eq!(o.r.offer(peer_in("agent", 11, "[alert:nosuk] disk", 1)).unwrap(), Offer::Started);
        let turn_id = o.f.answer()["turn_id"].as_str().unwrap().to_string();
        let (path, object) = bridge_file(&o.spool, PNG);
        o.attach(&turn_id, object);
        assert_eq!(o.nack(), "disabled");
        assert!(!path.exists());
        drop(o);

        // The watchdog ends the turn while the file is uploading: answered
        // `stale_turn`, nothing reaches the room.
        let mut o = out_port("ended", true, |c| c.turn_secs = 0);
        let turn_id = o.turn(12);
        let (path, object) = bridge_file(&o.spool, PNG);
        o.attach(&turn_id, object);
        std::thread::sleep(Duration::from_millis(100));
        let (answer, items) = o.pump_answer();
        assert_eq!(answer["reason"], "stale_turn", "{answer}");
        assert_eq!(items, vec![Outbound::Uncertain { seq: 12, reason: "watchdog".into() }]);
        assert!(!path.exists());
    }
}
