//! Native MLS bot (M5, #177 §7 Q3 답 1): a Rust process that speaks MLS through
//! the browser facade and the v2 relay like any other leaf.
//!
//! `health`/`publish`/`consume` prove the /v2 wire shapes (M5 step 1);
//! `session <room> <device> [<watch-room> --watch]` runs the room loop —
//! publish a key package, join on the Welcome, apply commits, and echo every
//! application message back (see `session.rs`).

/// Relay client, HTTP, base64 and commit policy live in the shared host crate (#366) so the
/// Android app runs the same code; the bot keeps its historical name for the error type.
mod api {
    pub use native_mls_host::api::RelayError as BotError;
    pub use native_mls_host::api::*;
}
use native_mls_host::policy;
/// `session.rs` tests (#380 P5 lobby fixtures) reach base64 as `crate::b64`; keep that path
/// without pulling an unused import into the release build.
#[cfg(test)]
use native_mls_host::b64;
mod archive;
mod attachment;
mod attachment_out;
mod cli;
mod debate;
mod events;
mod health;
mod mention;
mod reply_quote;
mod responder;
mod session;
mod watch;

use family_mls_browser_experiment::Device;
use std::process::ExitCode;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let cli::Cli { access, state_file, identity_file, archive_dir, archive_recipient, rooms_dir, responder, relay_watch, args } =
        match cli::parse_cli(args, &|name| std::env::var(name).ok()) {
            Ok(cli) => cli,
            Err(e) => {
                eprintln!("native-mls-bot: {e}");
                return ExitCode::FAILURE;
            }
        };
    let result = match args.as_slice() {
        [base, cmd] if cmd == "health" => cmd_health(base, &access),
        // #372 P2 — steward: one identity, many rooms, operator commands via the queue.
        [base, cmd, device] if cmd == "steward" => match (identity_file.clone(), rooms_dir.clone()) {
            (Some(identity_file), Some(rooms_dir)) => api::require_identifier("device must match [A-Za-z0-9_-]{1,64}", device)
                .and_then(|()| open_archive(archive_dir.as_deref(), archive_recipient.as_deref()))
                .and_then(|archive| session::run_steward(session::StewardOptions {
                    base: base.to_string(), device: device.to_string(), access: access.clone(),
                    identity_file, rooms_dir, responder: responder.clone(), relay_watch, archive,
                })),
            _ => Err(api::BotError::Local("steward needs --identity-file and --rooms-dir")),
        },
        // One-shot migration: split the signer out of a single-room state file.
        [cmd, room, device] if cmd == "extract-identity" => match (state_file.clone(), identity_file.clone()) {
            (Some(state_file), Some(identity_file)) => api::require_identifier("room must match [A-Za-z0-9_-]{1,64}", room)
                .and_then(|()| api::require_identifier("device must match [A-Za-z0-9_-]{1,64}", device))
                .and_then(|()| session::extract_identity(&state_file, room, device, &identity_file)),
            _ => Err(api::BotError::Local("extract-identity needs --state-file and --identity-file")),
        },
        // #492: print the signer's public key (the `steward_ready` value) offline,
        // for the enrollment candidate — no relay, no responder, no journal.
        [cmd, rest @ ..] if cmd == "identity-public-key" && rest.len() <= 1 => match identity_file.clone() {
            Some(identity_file) => {
                let device = rest.first().map(String::as_str);
                device.map_or(Ok(()), |d| api::require_identifier("device must match [A-Za-z0-9_-]{1,64}", d))
                    .and_then(|()| session::identity_public_key(&identity_file, device))
                    .map(|key| println!("{key}"))
            }
            None => Err(api::BotError::Local("identity-public-key needs --identity-file")),
        },
        // #1094, owner side (never on the archiving host): a key pair, the secret
        // file written new 0600, the recipient line printed for the host.
        [cmd, secret_out] if cmd == "archive-keygen" => archive::keygen_to(std::path::Path::new(secret_out))
            .map(|line| println!("{line}"))
            .map_err(api::BotError::Detail),
        // Every readable record once per (room, seq), as JSON lines on stdout.
        [cmd, secret_file, files @ ..] if cmd == "archive-open" && !files.is_empty() => {
            let files: Vec<std::path::PathBuf> = files.iter().map(std::path::PathBuf::from).collect();
            archive::open_files(std::path::Path::new(secret_file), &files).map_err(api::BotError::Detail).map(|opened| {
                for record in opened.records.values() {
                    println!("{}", record.as_str());
                }
                eprintln!("archive-open: {} records, {} duplicates, {} unreadable lines", opened.records.len(), opened.duplicates, opened.unreadable);
            })
        }
        // Operator commands against a running steward (same --rooms-dir).
        [cmd, op, room, rest @ ..] if cmd == "room" && rest.len() <= 1 => match rooms_dir.clone() {
            Some(rooms_dir) => {
                let arg = rest.first().cloned().unwrap_or_default();
                let command = session::Command { op: op.to_string(), room: room.to_string(), arg };
                session::request(&rooms_dir, &command, std::time::Duration::from_secs(90)).and_then(|outcome| {
                    println!("{outcome}");
                    if outcome.get("ok").and_then(|v| v.as_bool()) == Some(true) { Ok(()) } else { Err(api::BotError::Local("command failed")) }
                })
            }
            None => Err(api::BotError::Local("room commands need --rooms-dir")),
        },
        [base, cmd, room, device] if cmd == "publish" => cmd_publish(base, room, device, &access),
        [base, cmd, room, device, consumer] if cmd == "consume" => cmd_consume(base, room, device, consumer, &access),
        [base, cmd, room, device] if cmd == "session" => {
            session::run(session::Options {
                base: base.to_string(),
                room: room.to_string(),
                device: device.to_string(),
                watch_room: None,
                access: access.clone(),
                state_file: state_file.clone(),
                responder: responder.clone(),
                relay_watch,
            })
        }
        [base, cmd, room, device, watch_room, extra] if cmd == "session" && extra == "--watch" => {
            session::run(session::Options {
                base: base.to_string(),
                room: room.to_string(),
                device: device.to_string(),
                watch_room: Some(watch_room.to_string()),
                access: access.clone(),
                state_file: state_file.clone(),
                responder: responder.clone(),
                relay_watch,
            })
        }
        _ => {
            eprintln!("usage: native-mls-bot <base-url> health");
            eprintln!("       native-mls-bot <base-url> steward <device> --identity-file <path> --rooms-dir <dir>   (#372 P2)");
            eprintln!("       native-mls-bot extract-identity <room> <device> --state-file <path> --identity-file <path>");
            eprintln!("       native-mls-bot identity-public-key [<device>] --identity-file <path>   (#492: 64 hex, = steward_ready public_key)");
            eprintln!("       native-mls-bot room <create|join|invite|remove|close|members|mode|status> <room> [<device>|agent|silent|alert|feed|archive] --rooms-dir <dir>");
            eprintln!("       native-mls-bot archive-keygen <secret-out>                       (#1094: owner side; prints the recipient line)");
            eprintln!("       native-mls-bot archive-open <secret-file> <chat-file>...          (#1094: owner side; records as JSON lines)");
            eprintln!("       native-mls-bot <base-url> publish <room> <device>");
            eprintln!("       native-mls-bot <base-url> consume <room> <device> <consumer>");
            eprintln!("       native-mls-bot <base-url> session <room> <device> [<watch-room> --watch]");
            eprintln!("caller auth (--access-jwt-file <path>, any position; env NATIVE_MLS_BOT_ACCESS_JWT_FILE");
            eprintln!("or NATIVE_MLS_BOT_ACCESS_JWT): every request carries the CF Access assertion; the file is");
            eprintln!("re-read per request so an external refresher can rotate short-lived tokens");
            eprintln!("persistent identity (--state-file <path>, any position): the bot resumes its MLS");
            eprintln!("identity, room cursor and joined state across restarts; the file is rewritten");
            eprintln!("atomically whenever the group state moves (and before every echo leaves the process)");
            eprintln!("NATIVE_MLS_BOT_MAX_SECS=<secs> bounds the session (default 300; 0 = no deadline)");
            eprintln!("agent mode (--responder-argv-json <json array> | --responder-unix <socket>; env NATIVE_MLS_BOT_RESPONDER_ARGV_JSON |");
            eprintln!("NATIVE_MLS_BOT_RESPONDER_UNIX): every");
            eprintln!("application message becomes one turn of the stdio worker (docs/FLEET-WORKER.md) instead of an echo;");
            eprintln!("--owner-actor <actor> (env NATIVE_MLS_BOT_OWNER_ACTOR, default owner) answers approvals with 승인 n / 거절 n");
            eprintln!("--room-frames (env NATIVE_MLS_BOT_ROOM_FRAMES=1, #423): several agent rooms on one responder; each turn names its room");
            eprintln!("--agent-actors <a,b,…> (env NATIVE_MLS_BOT_AGENT_ACTORS, #422): actors that are agents besides bot*; never a turn");
            eprintln!("--no-typing (env NATIVE_MLS_BOT_TYPING=0): do not send the relay typing signal while a turn produces a reply (default on)");
            eprintln!("--no-relay-watch (env NATIVE_MLS_BOT_RELAY_WATCH=0, #755): read every room every round instead of waiting on the");
            eprintln!("relay's GET /v2/watch between rounds (default on; an older relay or an error falls back to polling by itself)");
            eprintln!("env NATIVE_MLS_BOT_AGENT_ATTACHMENTS=1 (#636): the owner's photos/files become turns — the bot decrypts them into");
            eprintln!("NATIVE_MLS_BOT_ATTACHMENT_SPOOL (absolute; the bridge's attachment_spool_dir) and names the file in the turn frame;");
            eprintln!("NATIVE_MLS_BOT_ATTACHMENT_MAX_BYTES caps the file (default 10000000); NATIVE_MLS_BOT_ATTACHMENT_CAPTION_SECS (default 10, 0 = off)");
            eprintln!("holds the photo for the sender's next plain text, sent along as its caption (one turn)");
            eprintln!("env NATIVE_MLS_BOT_AGENT_ATTACHMENTS_OUT=1 (#761): the worker's `attachment` frames (files in the same spool)");
            eprintln!("are encrypted, uploaded and posted to the room as file-v2 attachments; answered attachment_ack / attachment_nack");
            return ExitCode::FAILURE;
        }
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("native-mls-bot: {e}");
            ExitCode::FAILURE
        }
    }
}

/// #1094: both archive settings or neither; a set pair must open (absolute
/// directory, a recipient HPKE can seal to) before the steward touches a room.
fn open_archive(dir: Option<&std::path::Path>, recipient: Option<&std::path::Path>) -> Result<Option<archive::Archive>, api::BotError> {
    match (dir, recipient) {
        (None, None) => Ok(None),
        (Some(dir), Some(recipient)) => archive::Archive::open(dir, recipient).map(Some).map_err(api::BotError::Detail),
        _ => Err(api::BotError::Local("give both --archive-dir and --archive-recipient-file, or neither")),
    }
}

fn cmd_health(base: &str, access: &api::Access) -> Result<(), api::BotError> {
    if api::Client::with_access(base, access.clone()).health()? {
        println!("health ok ({base})");
        Ok(())
    } else {
        Err(api::BotError::Local("health 200 but ok=false"))
    }
}

/// Publish one fresh key package for `device` (ref = sha256 hex).
fn cmd_publish(base: &str, room: &str, device: &str, access: &api::Access) -> Result<(), api::BotError> {
    let mut device_handle =
        Device::new(device).map_err(|_| api::BotError::Local("device new: identity shape rejected"))?;
    let key_package = device_handle
        .key_package()
        .map_err(|_| api::BotError::Local("key package generation"))?;
    let key_ref = api::ref_hex(&key_package);
    let stored = api::Client::with_access(base, access.clone()).post_key_packages(
        room,
        device,
        &[(key_ref.as_str(), key_package)],
    )?;
    println!("published 1 key package for {device} in {room} (ref {key_ref}, stored {stored})");
    Ok(())
}

/// Consume `device`'s live key package as `consumer`.
fn cmd_consume(base: &str, room: &str, device: &str, consumer: &str, access: &api::Access) -> Result<(), api::BotError> {
    match api::Client::with_access(base, access.clone()).consume_key_package(room, device, consumer)? {
        Some(pkg) => {
            // The bot's own convention: refs are sha256 hex of the package, so
            // consume must return the exact bytes that were published.
            if api::ref_hex(&pkg.bytes) != pkg.key_ref {
                return Err(api::BotError::Local("consumed key package bytes do not match its sha256 ref"));
            }
            println!("consumed ref {} ({} bytes, expires_at {}) — sha256 matches ref",
                pkg.key_ref, pkg.bytes.len(), pkg.expires_at);
            Ok(())
        }
        None => {
            println!("no live key package for {device} in {room}");
            Ok(())
        }
    }
}

