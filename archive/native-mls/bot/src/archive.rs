//! #1094: the `archive` room mode — a room this device keeps and never answers.
//!
//! Every decrypted application message of an `archive` room is written to disk
//! **before** the room's state is flushed. A flush acks the relay cursor, and the
//! relay may then prune the event, so the order matters: a write that fails takes
//! the session down unflushed (`session.rs` `archive_message` returns an error the
//! round loop treats as fatal), and the restart decrypts the same message again and
//! retries. A message can therefore be written twice — readers keep one per
//! `(room, seq)` — but never zero times.
//!
//! Layout under `--archive-dir` (absolute, an existing directory, not a symlink):
//!
//! - `chat/<room>/<YYYY-MM-DD>.jsonl` — the KST day of the relay `created_at`. One
//!   line per message: `{"v":1,"room","seq","enc","ct"}`, where `enc`/`ct` are HPKE
//!   base mode (RFC 9180: DHKEM(X25519, HKDF-SHA256), HKDF-SHA256,
//!   ChaCha20-Poly1305 — MLS ciphersuite 0x0003's HPKE) to the owner's public key,
//!   info `hande-archive-v1`, aad `hande-archive-v1|<room>|<seq>`. The plaintext
//!   record never touches the disk, and the private key is never on the host.
//! - `files/<room>/<YYYY-MM>/<YYYYMMDD-HHMMSS>_<actor>_<seq>_<name>` — the decrypted
//!   file of a file-v1/file-v2 message (owner decision D4: photos are kept in the
//!   family file box, so they are stored in the clear like the rest of it).
//!
//! Status lines (`status-<uuid>`) are transient and not kept. Nothing here talks to
//! the relay: the blob GET is passed in as `fetch`, so the module is testable alone.

use std::fs::{self, File, OpenOptions};
use std::io::{Read, Seek, SeekFrom, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::{Path, PathBuf};

use native_mls_host::{b64, file_v2};
use openmls_rust_crypto::RustCrypto;
use openmls_traits::crypto::OpenMlsCrypto;
use openmls_traits::random::OpenMlsRand;
use openmls_traits::types::{HpkeAeadType, HpkeCiphertext, HpkeConfig, HpkeKdfType, HpkeKemType};
use zeroize::Zeroizing;

/// HPKE `info` and the domain of the aad.
pub const INFO: &[u8] = b"hande-archive-v1";
/// First word of the recipient (public key) file.
pub const PUBLIC_TAG: &str = "hande-archive-x25519-v1";
/// First word of the secret key file (kept off the archiving host).
pub const SECRET_TAG: &str = "hande-archive-x25519-secret-v1";
/// The owner reads days in KST (Asia/Seoul has no DST).
const KST_OFFSET_SECS: i64 = 9 * 3600;
const KEY_BYTES: usize = 32;
/// A sanitized file name stays well inside the 255-byte name limit once the
/// stamp, actor (≤ 64) and seq are prefixed.
const MAX_NAME_BYTES: usize = 120;

fn suite() -> HpkeConfig {
    HpkeConfig(HpkeKemType::DhKem25519, HpkeKdfType::HkdfSha256, HpkeAeadType::ChaCha20Poly1305)
}

fn aad(room: &str, seq: i64) -> Vec<u8> {
    format!("hande-archive-v1|{room}|{seq}").into_bytes()
}

/// What the relay blob GET gave back. `Err(_)` from the fetcher is anything else
/// (network, auth, 5xx) and is fatal for the message: the session restarts and the
/// message is archived again.
pub enum Fetched {
    Bytes(Vec<u8>),
    /// 404/410: the blob is gone for good; the message is kept without its file.
    Missing(String),
}

/// One decrypted application message, as `room::poll` handed it over.
pub struct Message<'a> {
    pub room: &'a str,
    pub seq: i64,
    pub created_at: i64,
    /// The MLS-authenticated sender device and its actor.
    pub device: &'a str,
    pub actor: &'a str,
    pub client_id: &'a str,
    pub plaintext: &'a [u8],
}

pub struct Archive {
    dir: PathBuf,
    recipient: Vec<u8>,
}

impl std::fmt::Debug for Archive {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Archive").field("dir", &self.dir).finish_non_exhaustive()
    }
}

impl Archive {
    /// `dir` must be an absolute, existing directory (not a symlink); the
    /// recipient file holds one line `hande-archive-x25519-v1 <base64 32 bytes>`.
    pub fn open(dir: &Path, recipient_file: &Path) -> Result<Archive, String> {
        if !dir.is_absolute() {
            return Err("--archive-dir must be an absolute path".into());
        }
        match fs::symlink_metadata(dir) {
            Ok(meta) if meta.is_dir() => {}
            Ok(_) => return Err("--archive-dir must be a directory, not a symlink or file".into()),
            Err(e) => return Err(format!("--archive-dir: {e}")),
        }
        let text = fs::read_to_string(recipient_file).map_err(|e| format!("--archive-recipient-file: {e}"))?;
        let recipient = parse_key_line(&text, PUBLIC_TAG)?.to_vec();
        // A key that HPKE cannot seal to fails here, at start, not on the first message.
        seal(&recipient, "selftest", 0, b"{}")?;
        Ok(Archive { dir: dir.to_path_buf(), recipient })
    }

    /// Archive one message durably; returns the journal kind (`text`, `file`,
    /// `file_missing`, `file_undecryptable`, `invalid`, `status_skipped`).
    pub fn record(&self, msg: &Message, fetch: &dyn Fn(&str) -> Result<Fetched, String>) -> Result<&'static str, String> {
        let mut rec = serde_json::json!({
            "v": 1, "room": msg.room, "seq": msg.seq, "created_at": msg.created_at,
            "device": msg.device, "actor": msg.actor, "client_id": msg.client_id,
        });
        let kind = match file_v2::classify(msg.client_id, msg.plaintext) {
            file_v2::Classified::Status => return Ok("status_skipped"),
            file_v2::Classified::Text => {
                rec["type"] = "text".into();
                match std::str::from_utf8(msg.plaintext) {
                    Ok(text) => rec["text"] = text.into(),
                    Err(_) => {
                        rec["text"] = String::from_utf8_lossy(msg.plaintext).into_owned().into();
                        rec["lossy"] = true.into();
                    }
                }
                "text"
            }
            file_v2::Classified::FileV1 => {
                let mime = file_v2::sniff_mime(msg.plaintext);
                let path = self.write_file(msg, None, mime, msg.plaintext)?;
                rec["type"] = "file".into();
                rec["file"] = saved(&path, None, mime, msg.plaintext);
                "file"
            }
            file_v2::Classified::FileV2 { .. } => {
                // classify() parsed it already; the key stays in this scope only.
                let d = file_v2::parse_descriptor(msg.plaintext).map_err(|e| format!("descriptor: {e}"))?;
                rec["type"] = "file".into();
                let unsaved = |status: &str, reason: &str| {
                    serde_json::json!({ "status": status, "reason": reason, "name": d.name, "mime": d.mime, "size": d.size, "blob": d.blob })
                };
                match fetch(&d.blob)? {
                    Fetched::Missing(reason) => {
                        rec["file"] = unsaved("missing", &reason);
                        "file_missing"
                    }
                    Fetched::Bytes(ciphertext) => match file_v2::open(&ciphertext, &d) {
                        Ok(plain) => {
                            let mime = d.mime.clone().unwrap_or_else(|| file_v2::sniff_mime(&plain).to_string());
                            let path = self.write_file(msg, d.name.as_deref(), &mime, &plain)?;
                            rec["file"] = saved(&path, d.name.as_deref(), &mime, &plain);
                            "file"
                        }
                        Err(reason) => {
                            rec["file"] = unsaved("undecryptable", reason);
                            "file_undecryptable"
                        }
                    },
                }
            }
            file_v2::Classified::Undecryptable => {
                rec["type"] = "invalid".into();
                "invalid"
            }
        };
        let record = Zeroizing::new(rec.to_string());
        let line = seal(&self.recipient, msg.room, msg.seq, record.as_bytes())?;
        append_line(&self.chat_path(msg.room, msg.created_at), &line)?;
        Ok(kind)
    }

    fn chat_path(&self, room: &str, created_at: i64) -> PathBuf {
        let t = Kst::of(created_at);
        self.dir.join("chat").join(room).join(format!("{:04}-{:02}-{:02}.jsonl", t.year, t.month, t.day))
    }

    /// Writes the decrypted file next to a `.part` and renames it into place, so a
    /// name under `files/` is always complete. The name is deterministic per
    /// `(room, seq)`: a replay after a crash finds the file and keeps it.
    fn write_file(&self, msg: &Message, name: Option<&str>, mime: &str, bytes: &[u8]) -> Result<String, String> {
        let t = Kst::of(msg.created_at);
        let rel_dir = PathBuf::from("files").join(msg.room).join(format!("{:04}-{:02}", t.year, t.month));
        let dir = self.dir.join(&rel_dir);
        make_dirs(&dir)?;
        let file_name = format!(
            "{:04}{:02}{:02}-{:02}{:02}{:02}_{}_{}_{}",
            t.year, t.month, t.day, t.hour, t.minute, t.second, safe_actor(msg.actor), msg.seq, safe_name(name, mime)
        );
        let rel = rel_dir.join(&file_name).to_string_lossy().into_owned();
        let target = dir.join(&file_name);
        match fs::symlink_metadata(&target) {
            Ok(meta) if meta.is_file() && meta.len() == bytes.len() as u64 => return Ok(rel),
            Ok(_) => return Err(format!("archive file exists with other content: {rel}")),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
            Err(e) => return Err(format!("archive file {rel}: {e}")),
        }
        let part = dir.join(format!(".{file_name}.part"));
        // A crash mid-write leaves a stale part; it is ours to replace.
        let _ = fs::remove_file(&part);
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .custom_flags(libc::O_NOFOLLOW)
            .open(&part)
            .map_err(|e| format!("archive file {rel}: {e}"))?;
        file.write_all(bytes).and_then(|()| file.sync_all()).map_err(|e| format!("archive file {rel}: {e}"))?;
        drop(file);
        fs::rename(&part, &target).map_err(|e| format!("archive file {rel}: {e}"))?;
        sync_dir(&dir)?;
        Ok(rel)
    }
}

fn saved(path: &str, name: Option<&str>, mime: &str, bytes: &[u8]) -> serde_json::Value {
    serde_json::json!({
        "status": "saved", "path": path, "name": name, "mime": mime,
        "size": bytes.len(), "sha256": file_v2::sha256_hex(bytes),
    })
}

/// One sealed chat line.
pub fn seal(recipient: &[u8], room: &str, seq: i64, record: &[u8]) -> Result<String, String> {
    let sealed = RustCrypto::default()
        .hpke_seal(suite(), recipient, INFO, &aad(room, seq), record)
        .map_err(|e| format!("hpke seal: {e:?}"))?;
    let line = serde_json::json!({
        "v": 1, "room": room, "seq": seq,
        "enc": b64::encode(sealed.kem_output.as_slice()),
        "ct": b64::encode(sealed.ciphertext.as_slice()),
    });
    Ok(line.to_string())
}

/// Opens one sealed chat line: `(room, seq, record JSON)`. The aad binds the
/// outer room and seq, and the record must repeat them.
pub fn open_line(secret: &[u8], line: &str) -> Result<(String, i64, Zeroizing<String>), &'static str> {
    let outer: serde_json::Value = serde_json::from_str(line).map_err(|_| "not json")?;
    if outer.get("v").and_then(|v| v.as_u64()) != Some(1) {
        return Err("unknown version");
    }
    let room = outer.get("room").and_then(|v| v.as_str()).ok_or("no room")?;
    let seq = outer.get("seq").and_then(|v| v.as_i64()).ok_or("no seq")?;
    let enc = b64::decode(outer.get("enc").and_then(|v| v.as_str()).ok_or("no enc")?)?;
    let ct = b64::decode(outer.get("ct").and_then(|v| v.as_str()).ok_or("no ct")?)?;
    let input = HpkeCiphertext { kem_output: enc.into(), ciphertext: ct.into() };
    let plain = Zeroizing::new(
        RustCrypto::default().hpke_open(suite(), &input, secret, INFO, &aad(room, seq)).map_err(|_| "hpke open failed")?,
    );
    let record = Zeroizing::new(String::from_utf8(plain.to_vec()).map_err(|_| "record is not utf-8")?);
    let inner: serde_json::Value = serde_json::from_str(&record).map_err(|_| "record is not json")?;
    if inner.get("room").and_then(|v| v.as_str()) != Some(room) || inner.get("seq").and_then(|v| v.as_i64()) != Some(seq) {
        return Err("record does not match its line");
    }
    Ok((room.to_string(), seq, record))
}

/// A fresh key pair: `(secret, public)`, 32 bytes each.
pub fn keygen() -> Result<(Zeroizing<Vec<u8>>, Vec<u8>), String> {
    let crypto = RustCrypto::default();
    let ikm = Zeroizing::new(crypto.random_vec(KEY_BYTES).map_err(|e| format!("random: {e:?}"))?);
    let pair = crypto.derive_hpke_keypair(suite(), &ikm).map_err(|e| format!("derive: {e:?}"))?;
    Ok((Zeroizing::new(pair.private.to_vec()), pair.public))
}

/// `archive-keygen <secret-out>`: writes the secret file (new, 0600) and returns
/// the recipient line for the archiving host.
pub fn keygen_to(secret_out: &Path) -> Result<String, String> {
    let (secret, public) = keygen()?;
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW)
        .open(secret_out)
        .map_err(|e| format!("{}: {e}", secret_out.display()))?;
    let text = Zeroizing::new(format!("{SECRET_TAG} {}\n", b64::encode(&secret)));
    file.write_all(text.as_bytes()).and_then(|()| file.sync_all()).map_err(|e| format!("{}: {e}", secret_out.display()))?;
    Ok(format!("{PUBLIC_TAG} {}", b64::encode(&public)))
}

/// `archive-open <secret-file> <file>...`: every readable record once per
/// `(room, seq)`, in `(room, seq)` order, plus counts for stderr.
pub struct Opened {
    pub records: std::collections::BTreeMap<(String, i64), Zeroizing<String>>,
    pub duplicates: usize,
    pub unreadable: usize,
}

pub fn open_files(secret_file: &Path, files: &[PathBuf]) -> Result<Opened, String> {
    let text = Zeroizing::new(fs::read_to_string(secret_file).map_err(|e| format!("{}: {e}", secret_file.display()))?);
    let secret = parse_key_line(&text, SECRET_TAG)?;
    let mut opened = Opened { records: Default::default(), duplicates: 0, unreadable: 0 };
    for path in files {
        let body = fs::read_to_string(path).map_err(|e| format!("{}: {e}", path.display()))?;
        for line in body.lines().filter(|l| !l.trim().is_empty()) {
            match open_line(&secret, line) {
                Ok((room, seq, record)) => {
                    if opened.records.insert((room, seq), record).is_some() {
                        opened.duplicates += 1;
                    }
                }
                // A crash can cut the last line of a day; that message was
                // written again after the restart.
                Err(_) => opened.unreadable += 1,
            }
        }
    }
    Ok(opened)
}

fn parse_key_line(text: &str, tag: &str) -> Result<Zeroizing<Vec<u8>>, String> {
    let mut words = text.split_whitespace();
    match (words.next(), words.next(), words.next()) {
        (Some(t), Some(value), None) if t == tag => {
            let key = Zeroizing::new(b64::decode(value).map_err(|_| format!("{tag}: bad base64"))?);
            if key.len() != KEY_BYTES {
                return Err(format!("{tag}: key must be {KEY_BYTES} bytes"));
            }
            Ok(key)
        }
        _ => Err(format!("expected one line `{tag} <base64>`")),
    }
}

/// Appends one line and fsyncs it. A line a crash cut short is closed with a
/// newline first, so it stays one unreadable line instead of corrupting the next.
fn append_line(path: &Path, line: &str) -> Result<(), String> {
    let dir = path.parent().ok_or("archive path has no parent")?;
    make_dirs(dir)?;
    let shown = path.display();
    let mut file = OpenOptions::new()
        .read(true)
        .append(true)
        .create(true)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW)
        .open(path)
        .map_err(|e| format!("archive {shown}: {e}"))?;
    let len = file.metadata().map_err(|e| format!("archive {shown}: {e}"))?.len();
    let mut out = Vec::with_capacity(line.len() + 2);
    if len > 0 {
        let mut last = [0u8; 1];
        file.seek(SeekFrom::Start(len - 1)).and_then(|_| file.read_exact(&mut last)).map_err(|e| format!("archive {shown}: {e}"))?;
        if last[0] != b'\n' {
            out.push(b'\n');
        }
    }
    out.extend_from_slice(line.as_bytes());
    out.push(b'\n');
    file.write_all(&out).and_then(|()| file.sync_data()).map_err(|e| format!("archive {shown}: {e}"))?;
    if len == 0 {
        sync_dir(dir)?;
    }
    Ok(())
}

fn make_dirs(dir: &Path) -> Result<(), String> {
    fs::DirBuilder::new().recursive(true).mode(0o700).create(dir).map_err(|e| format!("archive dir {}: {e}", dir.display()))
}

fn sync_dir(dir: &Path) -> Result<(), String> {
    File::open(dir).and_then(|d| d.sync_all()).map_err(|e| format!("archive dir {}: {e}", dir.display()))
}

/// Actors are relay identifiers already; anything else is replaced, never trusted.
fn safe_actor(actor: &str) -> String {
    let cleaned: String = actor.chars().take(64).map(|c| if c.is_ascii_alphanumeric() || c == '-' || c == '_' { c } else { '_' }).collect();
    if cleaned.is_empty() { "unknown".into() } else { cleaned }
}

/// The sender's file name, reduced to letters (any script), digits, `.`, `-`, `_`,
/// without a leading dot or bidi controls, cut to `MAX_NAME_BYTES` keeping a short
/// extension; `file.<ext>` when there is none.
fn safe_name(name: Option<&str>, mime: &str) -> String {
    let fallback = || format!("file.{}", extension_for(mime));
    let Some(name) = file_v2::display_name(name) else { return fallback() };
    let cleaned: String = name
        .chars()
        .map(|c| if c.is_alphanumeric() || c == '.' || c == '-' || c == '_' { c } else { '_' })
        .collect();
    let cleaned = cleaned.trim_start_matches('.').to_string();
    if !cleaned.chars().any(char::is_alphanumeric) {
        return fallback();
    }
    if cleaned.len() <= MAX_NAME_BYTES {
        return cleaned;
    }
    let ext = cleaned.rfind('.').map(|i| &cleaned[i..]).filter(|e| e.len() <= 10).unwrap_or("");
    let mut stem = &cleaned[..cleaned.len() - ext.len()];
    let mut cut = MAX_NAME_BYTES - ext.len();
    while !stem.is_char_boundary(cut.min(stem.len())) {
        cut -= 1;
    }
    stem = &stem[..cut.min(stem.len())];
    format!("{stem}{ext}")
}

fn extension_for(mime: &str) -> &'static str {
    match mime {
        "image/jpeg" => "jpg",
        "image/png" => "png",
        "image/gif" => "gif",
        "image/webp" => "webp",
        "image/heic" => "heic",
        "image/heif" => "heif",
        "video/mp4" => "mp4",
        "video/quicktime" => "mov",
        "application/pdf" => "pdf",
        "text/plain" => "txt",
        _ => "bin",
    }
}

/// A relay `created_at` (unix seconds) as a KST civil time.
#[derive(Debug, PartialEq, Eq)]
struct Kst {
    year: i64,
    month: u32,
    day: u32,
    hour: u32,
    minute: u32,
    second: u32,
}

impl Kst {
    fn of(created_at: i64) -> Kst {
        let t = created_at.saturating_add(KST_OFFSET_SECS);
        let (days, secs) = (t.div_euclid(86_400), t.rem_euclid(86_400));
        // Days since 1970-01-01 to a proleptic Gregorian date (H. Hinnant, civil_from_days).
        let z = days + 719_468;
        let era = z.div_euclid(146_097);
        let doe = z.rem_euclid(146_097);
        let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
        let mp = (5 * doy + 2) / 153;
        let day = (doy - (153 * mp + 2) / 5 + 1) as u32;
        let month = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
        let year = yoe + era * 400 + i64::from(month <= 2);
        Kst { year, month, day, hour: (secs / 3600) as u32, minute: (secs % 3600 / 60) as u32, second: (secs % 60) as u32 }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("archive-test-{tag}-{}-{}", std::process::id(), file_v2::new_client_id()));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    /// A key pair on disk: the archive gets the recipient, the test keeps the secret file.
    fn archive_with_keys(tag: &str) -> (Archive, PathBuf, PathBuf) {
        let dir = temp_dir(tag);
        let secret_file = dir.join("owner.secret");
        let recipient_line = keygen_to(&secret_file).unwrap();
        let recipient_file = dir.join("archive.recipient");
        fs::write(&recipient_file, format!("{recipient_line}\n")).unwrap();
        let root = dir.join("root");
        fs::create_dir(&root).unwrap();
        (Archive::open(&root, &recipient_file).unwrap(), root, secret_file)
    }

    fn message<'a>(seq: i64, client_id: &'a str, plaintext: &'a [u8]) -> Message<'a> {
        Message { room: "family", seq, created_at: 1_797_398_458, device: "owner-web-1", actor: "owner", client_id, plaintext }
    }

    fn no_fetch(_: &str) -> Result<Fetched, String> {
        panic!("no blob expected")
    }

    fn day_file(root: &Path) -> PathBuf {
        root.join("chat/family/2026-12-16.jsonl")
    }

    #[test]
    fn kst_days_and_boundaries() {
        assert_eq!(Kst::of(0), Kst { year: 1970, month: 1, day: 1, hour: 9, minute: 0, second: 0 });
        assert_eq!(Kst::of(1_797_398_458), Kst { year: 2026, month: 12, day: 16, hour: 14, minute: 20, second: 58 });
        assert_eq!(Kst::of(1_798_729_199), Kst { year: 2026, month: 12, day: 31, hour: 23, minute: 59, second: 59 });
        assert_eq!(Kst::of(1_798_729_200), Kst { year: 2027, month: 1, day: 1, hour: 0, minute: 0, second: 0 });
        assert_eq!(Kst::of(1_835_364_600), Kst { year: 2028, month: 2, day: 29, hour: 0, minute: 30, second: 0 });
    }

    #[test]
    fn text_is_sealed_and_never_stored_in_the_clear() {
        let (archive, root, secret_file) = archive_with_keys("text");
        let text = "오늘 저녁 7시에 만나요 — plain marker 7f3a";
        assert_eq!(archive.record(&message(41, "web-1-abc", text.as_bytes()), &no_fetch).unwrap(), "text");
        let body = fs::read_to_string(day_file(&root)).unwrap();
        assert_eq!(body.lines().count(), 1);
        assert!(!body.contains("plain marker"), "plaintext reached the disk");
        assert!(!body.contains("오늘"), "plaintext reached the disk");
        let opened = open_files(&secret_file, &[day_file(&root)]).unwrap();
        let record: serde_json::Value = serde_json::from_str(&opened.records[&("family".to_string(), 41)]).unwrap();
        assert_eq!(record["text"], text);
        assert_eq!(record["actor"], "owner");
        assert_eq!(record["created_at"], 1_797_398_458);
        assert_eq!(record["type"], "text");
    }

    #[test]
    fn replay_writes_twice_and_open_keeps_one() {
        let (archive, root, secret_file) = archive_with_keys("replay");
        for _ in 0..2 {
            archive.record(&message(7, "web-1-abc", b"same message"), &no_fetch).unwrap();
        }
        archive.record(&message(8, "web-1-abd", b"next"), &no_fetch).unwrap();
        let opened = open_files(&secret_file, &[day_file(&root)]).unwrap();
        assert_eq!(opened.records.len(), 2);
        assert_eq!(opened.duplicates, 1);
        assert_eq!(opened.unreadable, 0);
    }

    #[test]
    fn a_cut_last_line_stays_one_unreadable_line() {
        let (archive, root, secret_file) = archive_with_keys("cut");
        archive.record(&message(1, "web-1-a", b"first"), &no_fetch).unwrap();
        // A crash mid-append leaves half a line without its newline.
        let mut file = OpenOptions::new().append(true).open(day_file(&root)).unwrap();
        file.write_all(b"{\"v\":1,\"room\":\"family\",\"seq\":2,\"enc\":\"AAA").unwrap();
        drop(file);
        archive.record(&message(2, "web-1-b", b"second, written again"), &no_fetch).unwrap();
        let opened = open_files(&secret_file, &[day_file(&root)]).unwrap();
        assert_eq!(opened.records.len(), 2);
        assert_eq!(opened.unreadable, 1);
    }

    #[test]
    fn a_line_moved_to_another_seq_or_key_does_not_open() {
        let (archive, root, secret_file) = archive_with_keys("aad");
        archive.record(&message(5, "web-1-a", b"bound to seq 5"), &no_fetch).unwrap();
        let line = fs::read_to_string(day_file(&root)).unwrap();
        let moved = line.trim().replace("\"seq\":5", "\"seq\":6");
        let secret = parse_key_line(&fs::read_to_string(&secret_file).unwrap(), SECRET_TAG).unwrap();
        assert!(open_line(&secret, line.trim()).is_ok());
        assert_eq!(open_line(&secret, &moved).unwrap_err(), "hpke open failed");
        let (other_secret, _) = keygen().unwrap();
        assert_eq!(open_line(&other_secret, line.trim()).unwrap_err(), "hpke open failed");
    }

    #[test]
    fn status_lines_are_not_kept() {
        let (archive, root, _) = archive_with_keys("status");
        let id = format!("{}{}", file_v2::STATUS_PREFIX, "0f3c2a9b-1d2e-4f5a-8b6c-7d8e9fa0b1c2");
        assert_eq!(archive.record(&message(3, &id, b"working..."), &no_fetch).unwrap(), "status_skipped");
        assert!(!day_file(&root).exists());
    }

    fn record_of(secret_file: &Path, root: &Path, seq: i64) -> serde_json::Value {
        let opened = open_files(secret_file, &[day_file(root)]).unwrap();
        serde_json::from_str(&opened.records[&("family".to_string(), seq)]).unwrap()
    }

    #[test]
    fn file_v2_is_fetched_decrypted_and_stored() {
        let (archive, root, secret_file) = archive_with_keys("v2");
        let photo = b"\xff\xd8\xff\xe0 a tiny jpeg body".to_vec();
        let sealed = file_v2::seal(&photo, "image/jpeg", Some("가족 사진 1.jpg")).unwrap();
        let client_id = file_v2::new_client_id();
        let fetch = |asked: &str| -> Result<Fetched, String> {
            assert_eq!(asked, sealed.blob);
            Ok(Fetched::Bytes(sealed.ciphertext.clone()))
        };
        for _ in 0..2 {
            // The second call is the replay after a crash: same name, file kept.
            assert_eq!(archive.record(&message(9, &client_id, &sealed.descriptor), &fetch).unwrap(), "file");
        }
        let stored = root.join("files/family/2026-12/20261216-142058_owner_9_가족_사진_1.jpg");
        assert_eq!(fs::read(&stored).unwrap(), photo);
        let parts = fs::read_dir(stored.parent().unwrap()).unwrap().filter(|e| e.as_ref().unwrap().file_name().to_string_lossy().ends_with(".part")).count();
        assert_eq!(parts, 0);
        let record = record_of(&secret_file, &root, 9);
        assert_eq!(record["type"], "file");
        assert_eq!(record["file"]["status"], "saved");
        assert_eq!(record["file"]["path"], "files/family/2026-12/20261216-142058_owner_9_가족_사진_1.jpg");
        assert_eq!(record["file"]["sha256"], file_v2::sha256_hex(&photo));
        assert!(record["file"].get("key").is_none(), "the file key is not archived");
        let line = fs::read_to_string(day_file(&root)).unwrap();
        assert!(!line.contains(&sealed.blob), "the chat line shows no blob id in the clear");
    }

    #[test]
    fn missing_or_corrupt_blobs_keep_the_message_without_its_file() {
        let (archive, root, secret_file) = archive_with_keys("missing");
        let sealed = file_v2::seal(b"\x89PNG\r\n\x1a\n body", "image/png", None).unwrap();
        let gone = |_: &str| -> Result<Fetched, String> { Ok(Fetched::Missing("relay error 404: no_such_blob".into())) };
        let id_a = file_v2::new_client_id();
        assert_eq!(archive.record(&message(10, &id_a, &sealed.descriptor), &gone).unwrap(), "file_missing");
        let mut tampered = sealed.ciphertext.clone();
        tampered[0] ^= 1;
        let corrupt = |_: &str| -> Result<Fetched, String> { Ok(Fetched::Bytes(tampered.clone())) };
        let id_b = file_v2::new_client_id();
        assert_eq!(archive.record(&message(11, &id_b, &sealed.descriptor), &corrupt).unwrap(), "file_undecryptable");
        assert_eq!(record_of(&secret_file, &root, 10)["file"]["status"], "missing");
        assert_eq!(record_of(&secret_file, &root, 11)["file"]["status"], "undecryptable");
        assert!(!root.join("files").exists(), "nothing was stored for either");
    }

    #[test]
    fn a_failing_fetch_fails_the_record_and_writes_nothing() {
        let (archive, root, _) = archive_with_keys("fetchfail");
        let sealed = file_v2::seal(b"\x89PNG\r\n\x1a\n body", "image/png", None).unwrap();
        let down = |_: &str| -> Result<Fetched, String> { Err("relay status 503".into()) };
        let id = file_v2::new_client_id();
        assert_eq!(archive.record(&message(12, &id, &sealed.descriptor), &down).unwrap_err(), "relay status 503");
        assert!(!day_file(&root).exists(), "no line before the file is safe");
    }

    #[test]
    fn file_v1_is_stored_from_the_plaintext() {
        let (archive, root, secret_file) = archive_with_keys("v1");
        let id = format!("{}{}", file_v2::FILE_V1_PREFIX, "0f3c2a9b-1d2e-4f5a-8b6c-7d8e9fa0b1c2");
        let png = b"\x89PNG\r\n\x1a\n v1 body";
        assert_eq!(archive.record(&message(13, &id, png), &no_fetch).unwrap(), "file");
        assert_eq!(fs::read(root.join("files/family/2026-12/20261216-142058_owner_13_file.png")).unwrap(), png);
        assert_eq!(record_of(&secret_file, &root, 13)["file"]["mime"], "image/png");
    }

    #[test]
    fn names_are_sanitized_and_bounded() {
        assert_eq!(safe_name(Some("가족 사진 1.jpg"), "image/jpeg"), "가족_사진_1.jpg");
        assert_eq!(safe_name(Some("../../etc/passwd"), "text/plain"), "_.._etc_passwd");
        assert_eq!(safe_name(Some(".hidden"), "image/png"), "hidden");
        assert_eq!(safe_name(None, "image/png"), "file.png");
        assert_eq!(safe_name(Some("///"), "video/mp4"), "file.mp4");
        assert_eq!(safe_name(Some("a\u{202e}gnp.exe"), "image/png"), "file.png");
        let long = format!("{}.jpeg", "가".repeat(100));
        let cut = safe_name(Some(&long), "image/jpeg");
        assert!(cut.len() <= MAX_NAME_BYTES, "{}", cut.len());
        assert!(cut.ends_with(".jpeg"));
        assert_eq!(safe_actor("owner"), "owner");
        assert_eq!(safe_actor("a/b"), "a_b");
    }

    #[test]
    fn open_rejects_relative_dirs_symlinks_and_bad_keys() {
        let dir = temp_dir("open");
        let recipient = dir.join("r");
        fs::write(&recipient, format!("{PUBLIC_TAG} {}\n", b64::encode(&[7u8; 32]))).unwrap();
        assert!(Archive::open(Path::new("relative"), &recipient).is_err());
        let link = dir.join("link");
        std::os::unix::fs::symlink(&dir, &link).unwrap();
        assert!(Archive::open(&link, &recipient).is_err());
        fs::write(&recipient, "hande-archive-x25519-v1 AAAA\n").unwrap();
        assert!(Archive::open(&dir, &recipient).unwrap_err().contains("32 bytes"));
        fs::write(&recipient, format!("{SECRET_TAG} {}\n", b64::encode(&[7u8; 32]))).unwrap();
        assert!(Archive::open(&dir, &recipient).is_err(), "a secret file is not a recipient");
    }

    #[test]
    fn keygen_refuses_to_overwrite_and_writes_0600() {
        use std::os::unix::fs::PermissionsExt;
        let dir = temp_dir("keygen");
        let out = dir.join("owner.secret");
        let line = keygen_to(&out).unwrap();
        assert!(line.starts_with(PUBLIC_TAG));
        assert_eq!(fs::metadata(&out).unwrap().permissions().mode() & 0o777, 0o600);
        assert!(keygen_to(&out).is_err());
    }
}
