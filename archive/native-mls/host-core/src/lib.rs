//! Host-neutral pieces of the native-mls v2 client (#366), moved unchanged out of
//! `native-mls-bot` so every Rust host — the bot today, the Android app (#338) next —
//! runs one implementation instead of a port per host.
//!
//! - [`api`]: typed client and wire types for the v2 relay (`archive/native-mls/server`).
//! - [`http`]: minimal HTTP/1.1 over `TcpStream` (plain HTTP; the bot reaches the relay over the
//!   tailnet). A TLS transport for hosts on the public internet is not here yet.
//! - [`b64`]: standard-alphabet base64 for the relay's byte fields.
//! - [`policy`]: client-side commit policy (#263), run against
//!   `archive/native-mls/tests/fixtures/commit-policy-vectors.json` like `web/commit-policy.js`.
//! - [`room`]: how a room's events are applied (#366 slice 2a) — rollback guard, two-step
//!   commit application, pruned-history gap, relay retry rules.
//! - [`facade_wire`]: the bytes a host passes to and gets from the facade's `encrypt` / `decrypt`.
//!
//! - [`file_v2`]: file-v2 detached attachments (#366 slice 3d, `FILE-V2.md`) — descriptor
//!   validation and message classification, AES-256-GCM open/seal, content sniffing, run against
//!   `archive/native-mls/tests/fixtures/file-v2-vectors.json` like the web and Android code.
//!
//! - [`self_service`]: device self-service decisions (#574, #366 slice 3g) — who may approve,
//!   sign roles, or be treated as a sibling; run against
//!   `archive/native-mls/tests/fixtures/self-service-vectors.json` like the web and Android code.
//! - [`sibling_queue`]: sibling-invite queue and missing-room rescan rules (#616, #366 slice 3h-a),
//!   run against `archive/native-mls/tests/fixtures/sibling-queue-vectors.json` like the web and
//!   Android code.
//!
//! This crate does not link the MLS facade: hosts pass it framed bytes and reports, and adapt
//! their group object to [`room::MlsGroup`].
pub mod api;
pub mod b64;
pub mod facade_wire;
pub mod file_v2;
pub mod http;
pub mod policy;
pub mod room;
pub mod self_service;
pub mod sibling_queue;
