//! Command line and environment of the bot. `parse_cli` only decides values: it reads no
//! file, opens no socket and gets the environment as a function, so tests can pass their own.
//! A flag may stand anywhere and beats its environment variable; a blank variable counts as
//! unset. The usage text in `main.rs` lists the commands.

use crate::{api, attachment, attachment_out, responder};
use std::path::PathBuf;

#[derive(Debug)]
pub struct Cli {
    pub access: api::Access,
    pub state_file: Option<PathBuf>,
    pub identity_file: Option<PathBuf>,
    pub archive_dir: Option<PathBuf>,
    pub archive_recipient: Option<PathBuf>,
    pub rooms_dir: Option<PathBuf>,
    pub responder: Option<responder::Config>,
    pub relay_watch: bool,
    /// What is left once the flags are taken out: the subcommand and its arguments.
    pub args: Vec<String>,
}

type Env<'a> = &'a dyn Fn(&str) -> Option<String>;

/// The error is the line `main` prints after `native-mls-bot: `.
pub fn parse_cli(mut args: Vec<String>, env: Env) -> Result<Cli, String> {
    // Caller auth (relay -access-mode required, review C1): CLI flag wins,
    // then the token-file env, then a static token env. Without any of them
    // the bot only works against -access-mode disabled relays (local dev).
    let access = match flag_or_env(&mut args, "--access-jwt-file", env, "NATIVE_MLS_BOT_ACCESS_JWT_FILE") {
        Some(path) => api::Access::File(PathBuf::from(path)),
        None => set(env, "NATIVE_MLS_BOT_ACCESS_JWT").map_or(api::Access::None, api::Access::Static),
    };
    // Persistent identity (M5 후속): `--state-file <path>`.
    let state_file = take_flag(&mut args, "--state-file").map(PathBuf::from);
    // Steward (#372 P2): `--identity-file <path>` (signer only) + `--rooms-dir <dir>`
    // (one `<room>.state` per room, `cmd/`+`out/` command queue).
    let identity_file = flag_or_env(&mut args, "--identity-file", env, "NATIVE_MLS_BOT_IDENTITY_FILE").map(PathBuf::from);
    // #1094: the steward keeps `archive` rooms in `--archive-dir <abs dir>`, sealed to
    // `--archive-recipient-file <path>` (see `archive.rs`). Both or neither.
    let archive_dir = flag_or_env(&mut args, "--archive-dir", env, "NATIVE_MLS_BOT_ARCHIVE_DIR").map(PathBuf::from);
    let archive_recipient =
        flag_or_env(&mut args, "--archive-recipient-file", env, "NATIVE_MLS_BOT_ARCHIVE_RECIPIENT_FILE").map(PathBuf::from);
    let rooms_dir = flag_or_env(&mut args, "--rooms-dir", env, "NATIVE_MLS_BOT_ROOMS_DIR").map(PathBuf::from);
    let transport = Transport {
        // Agent mode (#354 A1): `--responder-argv-json '["python3","…/fleet_worker.py",…]'`
        // replaces the echo with a ccc-node turn per message.
        argv_json: flag_or_env(&mut args, "--responder-argv-json", env, "NATIVE_MLS_BOT_RESPONDER_ARGV_JSON"),
        // `--responder-unix <socket>`: connect to a service-manager-owned socket
        // instead of spawning (the worker then runs as the account holding the AI
        // credentials — see AGENT.md). Mutually exclusive.
        unix: flag_or_env(&mut args, "--responder-unix", env, "NATIVE_MLS_BOT_RESPONDER_UNIX"),
        // The actor whose `승인 n`/`거절 n` replies resolve approvals.
        owner_actor: flag_or_env(&mut args, "--owner-actor", env, "NATIVE_MLS_BOT_OWNER_ACTOR").unwrap_or_else(|| "owner".to_string()),
    };
    // #423: several agent rooms on one responder; every turn frame names its
    // room. Needs a bridge that accepts `room` (ccc-node hande transport); off
    // = the single-room wire.
    let room_frames = take_switch(&mut args, "--room-frames") || env_is(env, "NATIVE_MLS_BOT_ROOM_FRAMES", "1");
    // Typing keepalive (#562 bot side): on by default in agent mode — the bot
    // keeps POST /typing fresh while a turn produces a reply.
    let typing = !(take_switch(&mut args, "--no-typing") || env_is(env, "NATIVE_MLS_BOT_TYPING", "0"));
    // Relay watch (#755): on by default — between rounds the bot waits on the
    // relay's GET /v2/watch and reads only the rooms it names (an older relay
    // or an error falls back to plain polling by itself).
    let relay_watch = !(take_switch(&mut args, "--no-relay-watch") || env_is(env, "NATIVE_MLS_BOT_RELAY_WATCH", "0"));
    // #422: actors that are agents besides the `bot*` prefix (the clients'
    // AGENT_ACTORS); their messages never become turns. Unset = the prefix rule alone.
    let agent_actors = take_flag(&mut args, "--agent-actors").or_else(|| env("NATIVE_MLS_BOT_AGENT_ACTORS")).unwrap_or_default();
    let agent_actors = responder::parse_agent_actors(&agent_actors)
        .ok_or("--agent-actors / NATIVE_MLS_BOT_AGENT_ACTORS must be comma-separated actors matching [A-Za-z0-9_]{1,64}")?;
    let mut responder = transport.config()?;
    let (attachments, attachments_out) = attachments(env)?;
    if let Some(config) = &mut responder {
        config.room_frames = room_frames;
        config.typing = typing;
        config.agent_actors = agent_actors;
        config.attachments = attachments;
        config.attachments_out = attachments_out;
        apply_limits(config, env);
    }
    // Review 2 L: every room/device/consumer argument must already be a relay
    // identifier — nothing that needs encoding is ever interpolated into a path.
    validate_identifiers(&args).map_err(|e| e.to_string())?;
    Ok(Cli { access, state_file, identity_file, archive_dir, archive_recipient, rooms_dir, responder, relay_watch, args })
}

struct Transport {
    argv_json: Option<String>,
    unix: Option<String>,
    owner_actor: String,
}

impl Transport {
    fn config(self) -> Result<Option<responder::Config>, &'static str> {
        let owner_ok = api::require_identifier("owner actor must match [A-Za-z0-9_-]{1,64}", &self.owner_actor).is_ok();
        let transport = match (self.argv_json, self.unix) {
            (None, None) => return Ok(None),
            (Some(_), Some(_)) => return Err("give either --responder-argv-json or --responder-unix, not both"),
            (Some(json), None) => match serde_json::from_str::<Vec<String>>(&json) {
                Ok(argv) if !argv.is_empty() && owner_ok => responder::Transport::Argv(argv),
                _ => return Err("--responder-argv-json must be a non-empty JSON string array and --owner-actor an identifier"),
            },
            (None, Some(path)) if owner_ok => responder::Transport::Unix(PathBuf::from(path)),
            (None, Some(_)) => return Err("--owner-actor must be an identifier"),
        };
        Ok(Some(responder::Config::new(transport, self.owner_actor)))
    }
}

/// #636: 「한데」 attachments as agent turns (docs/FLEET-WORKER.md "첨부 turn").
/// Off unless NATIVE_MLS_BOT_AGENT_ATTACHMENTS=1; then NATIVE_MLS_BOT_ATTACHMENT_SPOOL
/// (absolute, the bridge's `attachment_spool_dir`) is required and
/// NATIVE_MLS_BOT_ATTACHMENT_MAX_BYTES caps the file (default 10,000,000, ≤ 50 MiB).
/// #761: NATIVE_MLS_BOT_AGENT_ATTACHMENTS_OUT=1 (default off) — the agent's files
/// out to the room (docs/FLEET-WORKER.md "나가는 첨부"). Same spool and cap.
fn attachments(env: Env) -> Result<(Option<attachment::AttachmentConfig>, Option<attachment_out::OutConfig>), &'static str> {
    let on_in = env_is(env, "NATIVE_MLS_BOT_AGENT_ATTACHMENTS", "1");
    let on_out = env_is(env, "NATIVE_MLS_BOT_AGENT_ATTACHMENTS_OUT", "1");
    if !on_in && !on_out {
        return Ok((None, None));
    }
    let spool_dir = env("NATIVE_MLS_BOT_ATTACHMENT_SPOOL").map(|v| PathBuf::from(v.trim())).filter(|p| p.is_absolute()).ok_or(
        "NATIVE_MLS_BOT_AGENT_ATTACHMENTS=1 / NATIVE_MLS_BOT_AGENT_ATTACHMENTS_OUT=1 need an absolute NATIVE_MLS_BOT_ATTACHMENT_SPOOL",
    )?;
    let max_bytes = env_u64(env, "NATIVE_MLS_BOT_ATTACHMENT_MAX_BYTES")
        .filter(|v| *v > 0)
        .unwrap_or(attachment::DEFAULT_MAX_BYTES)
        .min(attachment::MAX_FILE_V2);
    // Stage 2 caption window: NATIVE_MLS_BOT_ATTACHMENT_CAPTION_SECS (default 10, 0 = off, ≤ 120).
    let caption_secs =
        env_u64(env, "NATIVE_MLS_BOT_ATTACHMENT_CAPTION_SECS").unwrap_or(attachment::DEFAULT_CAPTION_SECS).min(attachment::MAX_CAPTION_SECS);
    let out = on_out.then(|| attachment_out::OutConfig {
        spool_dir: spool_dir.clone(),
        max_bytes,
        per_turn: attachment_out::DEFAULT_ATTACHMENT_OUT_MAX,
    });
    Ok((on_in.then_some(attachment::AttachmentConfig { spool_dir, max_bytes, caption_secs }), out))
}

/// Turn limits (defaults match the ccc-node Matrix frontend); a value that is
/// not a number leaves the default.
fn apply_limits(config: &mut responder::Config, env: Env) {
    // The silence watchdog; the whole-turn ceiling (#477) is twice it unless set.
    if let Some(v) = env_u64(env, "NATIVE_MLS_BOT_TURN_SECS").filter(|v| *v > 0) {
        config.turn_secs = v;
        config.turn_max_secs = v.saturating_mul(2);
    }
    if let Some(v) = env_u64(env, "NATIVE_MLS_BOT_TURN_MAX_SECS").filter(|v| *v > 0) {
        config.turn_max_secs = v;
    }
    config.turn_max_secs = config.turn_max_secs.max(config.turn_secs);
    // Notify-only age line, 0 = off.
    if let Some(v) = env_u64(env, "NATIVE_MLS_BOT_TURN_AGE_NOTICE_MIN") {
        config.turn_age_notice_secs = v.saturating_mul(60);
    }
    if let Some(v) = env_u64(env, "NATIVE_MLS_BOT_TURN_AGE_RENOTICE_MIN") {
        config.turn_age_renotice_secs = v.saturating_mul(60);
    }
    // #776: --responder-unix reconnect window after the bridge drops the
    // socket (default 120 s, 0 = end the session at once as before).
    if let Some(v) = env_u64(env, "NATIVE_MLS_BOT_RESPONDER_RECONNECT_SECS") {
        config.reconnect_secs = v;
    }
}

/// The positional identifiers of each subcommand (`publish <room> <device>`,
/// `consume <room> <device> <consumer>`, `session <room> <device> [<watch>]`)
/// must match the relay's `[A-Za-z0-9_-]{1,64}` rule.
fn validate_identifiers(args: &[String]) -> Result<(), api::BotError> {
    let names: &[(&'static str, usize)] = match args.get(1).map(String::as_str) {
        Some("publish") => &[
            ("room must match [A-Za-z0-9_-]{1,64}", 2),
            ("device must match [A-Za-z0-9_-]{1,64}", 3),
        ],
        Some("consume") => &[
            ("room must match [A-Za-z0-9_-]{1,64}", 2),
            ("device must match [A-Za-z0-9_-]{1,64}", 3),
            ("consumer must match [A-Za-z0-9_-]{1,64}", 4),
        ],
        Some("session") => &[
            ("room must match [A-Za-z0-9_-]{1,64}", 2),
            ("device must match [A-Za-z0-9_-]{1,64}", 3),
            ("watch-room must match [A-Za-z0-9_-]{1,64}", 4),
        ],
        _ => &[],
    };
    for (what, at) in names {
        if let Some(value) = args.get(*at) {
            if value == "--watch" {
                continue;
            }
            api::require_identifier(what, value)?;
        }
    }
    Ok(())
}

/// The variable's value as it is, unless it is unset or blank.
fn set(env: Env, name: &str) -> Option<String> {
    env(name).filter(|v| !v.trim().is_empty())
}

fn env_is(env: Env, name: &str, value: &str) -> bool {
    env(name).is_some_and(|v| v.trim() == value)
}

fn env_u64(env: Env, name: &str) -> Option<u64> {
    env(name).and_then(|v| v.trim().parse().ok())
}

fn flag_or_env(args: &mut Vec<String>, flag: &str, env: Env, name: &str) -> Option<String> {
    take_flag(args, flag).or_else(|| set(env, name))
}

/// Take every `--flag <value>` / `--flag=<value>` out of `args`; the first value counts.
/// A flag at the very end has no value: it stays in `args`.
fn take_flag(args: &mut Vec<String>, name: &str) -> Option<String> {
    let value = extract_flag(args, name)?;
    *args = strip_flag(args, name);
    Some(value)
}

fn take_switch(args: &mut Vec<String>, name: &str) -> bool {
    let before = args.len();
    args.retain(|a| a != name);
    args.len() != before
}

fn extract_flag(args: &[String], name: &str) -> Option<String> {
    for i in 0..args.len() {
        if args[i] == name {
            return args.get(i + 1).map(|p| p.trim().to_string());
        }
        if let Some(value) = args[i].strip_prefix(&format!("{name}=")) {
            return Some(value.trim().to_string());
        }
    }
    None
}

fn strip_flag(args: &[String], name: &str) -> Vec<String> {
    let mut out = Vec::with_capacity(args.len());
    let mut skip_next = false;
    for arg in args {
        if skip_next {
            skip_next = false;
            continue;
        }
        if arg == name {
            skip_next = true;
            continue;
        }
        if arg.starts_with(&format!("{name}=")) {
            continue;
        }
        out.push(arg.clone());
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(args: &[&str], env: &[(&str, &str)]) -> Result<Cli, String> {
        let get = |name: &str| env.iter().find(|(n, _)| *n == name).map(|(_, v)| v.to_string());
        parse_cli(args.iter().map(|a| a.to_string()).collect(), &get)
    }

    #[test]
    fn nothing_set_is_the_plain_echo_bot() {
        let cli = parse(&["http://r", "session", "room", "bot-1"], &[]).unwrap();
        assert!(matches!(cli.access, api::Access::None));
        assert!(cli.responder.is_none() && cli.relay_watch);
        assert_eq!([&cli.state_file, &cli.identity_file, &cli.archive_dir, &cli.archive_recipient, &cli.rooms_dir], [&None; 5]);
        assert_eq!(cli.args, ["http://r", "session", "room", "bot-1"]);
        assert!(parse(&[], &[]).unwrap().args.is_empty());
    }

    /// (flag, its variable or "", the field it fills)
    type PathFlag = (&'static str, &'static str, fn(&Cli) -> Option<&PathBuf>);
    const PATHS: [PathFlag; 6] = [
        ("--access-jwt-file", "NATIVE_MLS_BOT_ACCESS_JWT_FILE", |c| match &c.access {
            api::Access::File(path) => Some(path),
            _ => None,
        }),
        ("--state-file", "", |c| c.state_file.as_ref()),
        ("--identity-file", "NATIVE_MLS_BOT_IDENTITY_FILE", |c| c.identity_file.as_ref()),
        ("--archive-dir", "NATIVE_MLS_BOT_ARCHIVE_DIR", |c| c.archive_dir.as_ref()),
        ("--archive-recipient-file", "NATIVE_MLS_BOT_ARCHIVE_RECIPIENT_FILE", |c| c.archive_recipient.as_ref()),
        ("--rooms-dir", "NATIVE_MLS_BOT_ROOMS_DIR", |c| c.rooms_dir.as_ref()),
    ];

    #[test]
    fn path_flags_stand_anywhere_and_beat_the_environment() {
        for (flag, var, _) in PATHS {
            let joined = format!("{flag}= /flag ");
            let set = [(var, "/env")];
            for (args, env, want) in [
                (vec!["u", "health", flag, "/flag"], &set[..], Some("/flag")),
                (vec![flag, " /flag ", "u", "health"], &[], Some("/flag")),
                (vec!["u", &joined, "health"], &set, Some("/flag")),
                (vec!["u", "health", flag, "/flag", flag, "/second"], &[], Some("/flag")),
                (vec!["u", "health"], &set, Some("/env")),
                (vec!["u", "health"], &[(var, " /env ")], Some(" /env ")),
                (vec!["u", "health"], &[(var, "  ")], None),
            ] {
                let want = if var.is_empty() && want.is_some_and(|w| w.contains("env")) { None } else { want };
                let cli = parse(&args, env).unwrap();
                assert_eq!(cli.args, ["u", "health"], "{args:?}");
                for (other, _, field) in PATHS {
                    let want = if other == flag { want.map(PathBuf::from) } else { None };
                    assert_eq!(field(&cli), want.as_ref(), "{other} for {args:?} {env:?}");
                }
            }
            // No value: the flag is not taken, the variable still counts.
            let cli = parse(&["u", "health", flag], &set).unwrap();
            assert_eq!(cli.args, ["u", "health", flag]);
        }
    }

    #[test]
    fn a_token_file_beats_a_static_token() {
        let token = ("NATIVE_MLS_BOT_ACCESS_JWT", "t0ken");
        let access = |env: &[(&str, &str)]| parse(&["u", "health"], env).unwrap().access;
        assert!(matches!(access(&[token]), api::Access::Static(t) if t == "t0ken"));
        assert!(matches!(access(&[token, ("NATIVE_MLS_BOT_ACCESS_JWT_FILE", "/f")]), api::Access::File(_)));
        assert!(matches!(access(&[token, ("NATIVE_MLS_BOT_ACCESS_JWT_FILE", " ")]), api::Access::Static(_)));
        assert!(matches!(access(&[("NATIVE_MLS_BOT_ACCESS_JWT", " ")]), api::Access::None));
    }

    #[test]
    fn relay_watch_is_on_unless_turned_off() {
        for (args, env, want, left) in [
            (&["u", "health"][..], &[][..], true, 2),
            (&["--no-relay-watch", "u", "health"], &[], false, 2),
            (&["u", "health"], &[("NATIVE_MLS_BOT_RELAY_WATCH", " 0 ")], false, 2),
            (&["u", "health"], &[("NATIVE_MLS_BOT_RELAY_WATCH", "no")], true, 2),
            (&["u", "health", "--no-relay-watch"], &[("NATIVE_MLS_BOT_RELAY_WATCH", "1")], false, 2),
        ] {
            let cli = parse(args, env).unwrap();
            assert_eq!((cli.relay_watch, cli.args.len()), (want, left), "{args:?} {env:?}");
        }
    }

    #[test]
    fn responder_settings() {
        const SPOOL: (&str, &str) = ("NATIVE_MLS_BOT_ATTACHMENT_SPOOL", " /spool ");
        const IN: (&str, &str) = ("NATIVE_MLS_BOT_AGENT_ATTACHMENTS", "1");
        const OUT: (&str, &str) = ("NATIVE_MLS_BOT_AGENT_ATTACHMENTS_OUT", " 1 ");
        let files = |max_bytes, caption_secs| Some(attachment::AttachmentConfig { spool_dir: "/spool".into(), max_bytes, caption_secs });
        let files_out = |max_bytes| Some(attachment_out::OutConfig { spool_dir: "/spool".into(), max_bytes, per_turn: attachment_out::DEFAULT_ATTACHMENT_OUT_MAX });
        type Edit<'a> = &'a dyn Fn(&mut responder::Config);
        let cases: &[(&[&str], &[(&str, &str)], Edit)] = &[
            (&[], &[], &|_| ()),
            (&["--owner-actor", "kim"], &[("NATIVE_MLS_BOT_OWNER_ACTOR", "lee")], &|c| c.owner_actor = "kim".into()),
            (&[], &[("NATIVE_MLS_BOT_OWNER_ACTOR", "lee")], &|c| c.owner_actor = "lee".into()),
            (&["--room-frames"], &[], &|c| c.room_frames = true),
            (&[], &[("NATIVE_MLS_BOT_ROOM_FRAMES", " 1 ")], &|c| c.room_frames = true),
            (&[], &[("NATIVE_MLS_BOT_ROOM_FRAMES", "true")], &|_| ()),
            (&["--no-typing"], &[], &|c| c.typing = false),
            (&[], &[("NATIVE_MLS_BOT_TYPING", "0")], &|c| c.typing = false),
            (&[], &[("NATIVE_MLS_BOT_TYPING", "off")], &|_| ()),
            (&["--agent-actors=a, b,a"], &[("NATIVE_MLS_BOT_AGENT_ACTORS", "c")], &|c| c.agent_actors = vec!["a".into(), "b".into()]),
            (&[], &[("NATIVE_MLS_BOT_AGENT_ACTORS", "c")], &|c| c.agent_actors = vec!["c".into()]),
            (&[], &[("NATIVE_MLS_BOT_TURN_SECS", " 7 ")], &|c| (c.turn_secs, c.turn_max_secs) = (7, 14)),
            (&[], &[("NATIVE_MLS_BOT_TURN_SECS", "7"), ("NATIVE_MLS_BOT_TURN_MAX_SECS", "9")], &|c| (c.turn_secs, c.turn_max_secs) = (7, 9)),
            (&[], &[("NATIVE_MLS_BOT_TURN_SECS", "7"), ("NATIVE_MLS_BOT_TURN_MAX_SECS", "3")], &|c| (c.turn_secs, c.turn_max_secs) = (7, 7)),
            (&[], &[("NATIVE_MLS_BOT_TURN_SECS", "0"), ("NATIVE_MLS_BOT_TURN_MAX_SECS", "0")], &|_| ()),
            (&[], &[("NATIVE_MLS_BOT_TURN_SECS", "7s"), ("NATIVE_MLS_BOT_TURN_MAX_SECS", "-1")], &|_| ()),
            (&[], &[("NATIVE_MLS_BOT_TURN_AGE_NOTICE_MIN", "2")], &|c| c.turn_age_notice_secs = 120),
            (&[], &[("NATIVE_MLS_BOT_TURN_AGE_NOTICE_MIN", "0")], &|c| c.turn_age_notice_secs = 0),
            (&[], &[("NATIVE_MLS_BOT_TURN_AGE_RENOTICE_MIN", "3")], &|c| c.turn_age_renotice_secs = 180),
            (&[], &[("NATIVE_MLS_BOT_RESPONDER_RECONNECT_SECS", "0")], &|c| c.reconnect_secs = 0),
            (&[], &[SPOOL], &|_| ()),
            (&[], &[SPOOL, IN], &|c| c.attachments = files(10_000_000, 10)),
            (&[], &[SPOOL, OUT], &|c| c.attachments_out = files_out(10_000_000)),
            (&[], &[SPOOL, IN, OUT, ("NATIVE_MLS_BOT_ATTACHMENT_MAX_BYTES", "5"), ("NATIVE_MLS_BOT_ATTACHMENT_CAPTION_SECS", "0")],
                &|c| (c.attachments, c.attachments_out) = (files(5, 0), files_out(5))),
            (&[], &[SPOOL, IN, ("NATIVE_MLS_BOT_ATTACHMENT_MAX_BYTES", "0"), ("NATIVE_MLS_BOT_ATTACHMENT_CAPTION_SECS", "999")],
                &|c| c.attachments = files(10_000_000, 120)),
            (&[], &[SPOOL, IN, ("NATIVE_MLS_BOT_ATTACHMENT_MAX_BYTES", "99999999999")], &|c| c.attachments = files(attachment::MAX_FILE_V2, 10)),
        ];
        for (args, env, edit) in cases {
            let mut want = responder::Config::new(responder::Transport::Unix("/s".into()), "owner".into());
            edit(&mut want);
            let args = [&["u", "steward", "bot-1", "--responder-unix", "/s"], *args].concat();
            let cli = parse(&args, env).unwrap();
            assert_eq!(format!("{:?}", cli.responder.unwrap()), format!("{want:?}"), "{args:?} {env:?}");
            assert_eq!(cli.args, ["u", "steward", "bot-1"]);
        }
    }

    #[test]
    fn responder_transport() {
        let transport = |args: &[&str], env: &[(&str, &str)]| format!("{:?}", parse(args, env).unwrap().responder.unwrap().transport);
        let argv = r#"Argv(["python3", "w.py"])"#;
        let json = r#"["python3","w.py"]"#;
        assert_eq!(transport(&["--responder-argv-json", json], &[]), argv);
        assert_eq!(transport(&[], &[("NATIVE_MLS_BOT_RESPONDER_ARGV_JSON", json)]), argv);
        assert_eq!(transport(&[], &[("NATIVE_MLS_BOT_RESPONDER_UNIX", "/s"), ("NATIVE_MLS_BOT_RESPONDER_ARGV_JSON", " ")]), r#"Unix("/s")"#);
    }

    #[test]
    fn refusals() {
        const ACTORS: &str = "--agent-actors / NATIVE_MLS_BOT_AGENT_ACTORS must be comma-separated actors matching [A-Za-z0-9_]{1,64}";
        const BOTH: &str = "give either --responder-argv-json or --responder-unix, not both";
        const ARGV: &str = "--responder-argv-json must be a non-empty JSON string array and --owner-actor an identifier";
        const SPOOL: &str = "NATIVE_MLS_BOT_AGENT_ATTACHMENTS=1 / NATIVE_MLS_BOT_AGENT_ATTACHMENTS_OUT=1 need an absolute NATIVE_MLS_BOT_ATTACHMENT_SPOOL";
        let id = |what: &str| format!("local error: {what} must match [A-Za-z0-9_-]{{1,64}}");
        let cases: &[(&[&str], &[(&str, &str)], &str)] = &[
            (&["--agent-actors", "a-b"], &[], ACTORS),
            (&[], &[("NATIVE_MLS_BOT_AGENT_ACTORS", "a b")], ACTORS),
            (&["--responder-argv-json", "[\"w\"]", "--responder-unix", "/s"], &[], BOTH),
            (&["--responder-unix", "/s"], &[("NATIVE_MLS_BOT_RESPONDER_ARGV_JSON", "[\"w\"]")], BOTH),
            (&["--responder-argv-json", "[]"], &[], ARGV),
            (&["--responder-argv-json", "w.py"], &[], ARGV),
            (&["--responder-argv-json", "[\"w\"]", "--owner-actor", "a b"], &[], ARGV),
            (&["--responder-unix", "/s", "--owner-actor", "a b"], &[], "--owner-actor must be an identifier"),
            (&[], &[("NATIVE_MLS_BOT_AGENT_ATTACHMENTS", "1")], SPOOL),
            (&[], &[("NATIVE_MLS_BOT_AGENT_ATTACHMENTS_OUT", "1"), ("NATIVE_MLS_BOT_ATTACHMENT_SPOOL", "spool")], SPOOL),
            (&["u", "publish", "a/b", "d"], &[], &id("room")),
            (&["u", "publish", "r", "a/b"], &[], &id("device")),
            (&["u", "consume", "r", "d", "a/b"], &[], &id("consumer")),
            (&["u", "session", "r", "d", "a/b", "--watch"], &[], &id("watch-room")),
            // Two mistakes: the first check reports.
            (&["u", "publish", "a/b", "d", "--agent-actors", "a-b", "--responder-argv-json", "[]"], &[("NATIVE_MLS_BOT_AGENT_ATTACHMENTS", "1")], ACTORS),
            (&["u", "publish", "a/b", "d", "--responder-argv-json", "[]"], &[("NATIVE_MLS_BOT_AGENT_ATTACHMENTS", "1")], ARGV),
            (&["u", "publish", "a/b", "d"], &[("NATIVE_MLS_BOT_AGENT_ATTACHMENTS", "1")], SPOOL),
        ];
        for (args, env, want) in cases {
            assert_eq!(parse(args, env).err().as_deref(), Some(*want), "{args:?} {env:?}");
        }
        // Without a responder a bad owner actor is nobody's problem.
        assert!(parse(&["u", "health", "--owner-actor", "a b"], &[]).is_ok());
    }
}
