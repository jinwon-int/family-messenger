//! Typing keepalive (#562 bot side).
//!
//! The Telegram `sendChatAction(typing)` / Matrix `m.typing` pattern: while a
//! turn produces a reply for room R the poll loop keeps the relay's memory-only
//! typing signal fresh, so the family's apps show 「공명이 타닥타닥…」. Relay
//! contract (server typing.go): `POST /v2/rooms/{room}/typing {device, clear}`
//! → 204, members only, TTL `policy.TypingTTLSeconds` (6 s), a refresh younger
//! than 1 s is ignored, and any fresh application event of this device clears
//! the signal (so a status line, interim or reply ends it until the next set).

use super::{Ctx, Mode, RoomState};
use crate::api::{self, BotError, Client};
use crate::events::emit;
use crate::responder::{Outbound, Responder};
use native_mls_host::room::is_transient;
use std::time::{Duration, Instant};

/// Re-send interval while a turn produces: under the relay's 6 s TTL so the
/// indicator never lapses between two sets, far above its 1 s refresh floor.
pub(super) const TYPING_REFRESH: Duration = Duration::from_secs(4);
/// Transient failures in a row after which a turn's keepalive goes quiet.
pub(super) const TYPING_MAX_FAILURES: u32 = 3;
/// Typing is a 6 s hint: a stuck relay may cost the poll loop at most this
/// much per call (host-core's default read timeout is 120 s).
const TYPING_CONNECT_TIMEOUT: Duration = Duration::from_secs(2);
pub(super) const TYPING_READ_TIMEOUT: Duration = Duration::from_secs(3);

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
pub(super) struct TypingRoute {
    client: Client,
    /// Rooms this device posted a fresh application event to since the last
    /// keepalive round: the relay already dropped the typing signal there.
    posted: std::cell::RefCell<Vec<String>>,
}

impl TypingRoute {
    pub(super) fn new(base: &str, access: api::Access) -> Self {
        TypingRoute { client: Client::with_transport(base, access, Box::new(TypingTransport)), posted: Default::default() }
    }

    pub(super) fn note_post(&self, room: &str) {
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
pub(super) enum TypingStep {
    /// A turn began producing in `room` (`typing_started`).
    Start { room: String, seq: i64 },
    /// `POST /typing {clear:false}`.
    Set { room: String },
    /// The turn stopped producing (`typing_stopped`). `clear`: the relay may
    /// still hold the signal (no post of ours dropped it) → `{clear:true}`.
    Stop { room: String, seq: i64, reason: &'static str, clear: bool, sent: u32, failed: u32 },
}

#[derive(Debug)]
pub(super) struct TypingTurn {
    room: String,
    seq: i64,
    /// When the last set went out; `None` = due now.
    last_set: Option<Instant>,
    /// A set was accepted and no post of ours has dropped it since.
    armed: bool,
    pub(super) sent: u32,
    pub(super) failed: u32,
    failed_in_row: u32,
    /// Gave up for the rest of this turn (a refusal, or too many failures).
    pub(super) muted: bool,
}

/// The keepalive scheduler: pure state, driven once per poll round by
/// `typing_round` with the turn that should be typing (`Responder::typing_turn`
/// resolved to a room) and the clock. One turn at a time, like the responder.
#[derive(Debug, Default)]
pub(super) struct TypingKeepalive {
    pub(super) turn: Option<TypingTurn>,
}

impl TypingKeepalive {
    pub(super) fn room(&self) -> Option<&str> {
        self.turn.as_ref().map(|t| t.room.as_str())
    }

    /// `want`: `(room, seq)` of the turn producing a reply now, `None` when
    /// nobody should type (`reason` says why the current one stopped).
    /// `posted`: rooms where a post of ours just dropped the relay's signal.
    pub(super) fn tick(&mut self, want: Option<(&str, i64)>, reason: &'static str, posted: &[String], now: Instant) -> Vec<TypingStep> {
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
    pub(super) fn record(&mut self, outcome: Result<(), &BotError>) -> bool {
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
pub(super) fn typing_want<'r>(rooms: &'r [RoomState], responder: &'r Responder) -> Result<(&'r str, i64), &'static str> {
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
pub(super) fn typing_end_kind(item: &Outbound) -> Option<&'static str> {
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
pub(super) fn typing_round(ctx: &Ctx, keepalive: &mut TypingKeepalive, want: Result<(&str, i64), &'static str>, ended: Option<&'static str>, now: Instant) {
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
