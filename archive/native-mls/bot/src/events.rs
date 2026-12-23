//! The bot's output: one JSON line per event on stdout (the journal the fleet reads).
//!
//! `session.rs` and `responder.rs` both write here, so the responder does not
//! depend on the session (#1047 B-4). Lines carry ids, kinds, sizes and
//! outcomes, never message text or keys. The `emit_*` helpers are the events
//! the responder reports; the session builds its own values for [`emit`].

use crate::attachment;
use std::io::Write;
use std::time::Duration;

pub(crate) fn emit(value: &serde_json::Value) {
    let mut out = std::io::stdout().lock();
    let _ = serde_json::to_writer(&mut out, value);
    let _ = out.write_all(b"\n");
    let _ = out.flush();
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
