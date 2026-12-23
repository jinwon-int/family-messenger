//! 짝짓기 파일: 노드의 조작 도구가 만들어 주고, 이 PC 가 한 번 읽어 간직한다. 어디에 연결해 누구의 말을 들을지가 여기 다 들어 있다.

use native_mls_host::api::{self, ref_hex};
use native_mls_host::file_v2::is_lower_hex;
use serde::{Deserialize, Serialize};

pub const VERSION: u8 = 1;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Pairing {
    pub v: u8,
    /// 릴레이 주소. 한데 웹도 여기 있으므로, 이 PC 는 이 주소의 페이지를 조작하지 않는다.
    pub relay: String,
    /// 릴레이 앞문을 여는 출입증(이 PC 전용).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pass: Option<Pass>,
    /// 이 PC 의 기기 이름.
    pub device: String,
    /// 멈추고 허락할 사람. 기기 이름의 첫 `-` 앞과 같다.
    pub owner: String,
    /// 명령을 보낼 기기.
    pub hands: Peer,
    /// 오너와 이야기하는 방.
    pub talk: String,
    /// 명령과 그림이 오가는 방.
    pub control: String,
}

/// Cloudflare Access 서비스 토큰.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Pass {
    pub id: String,
    pub secret: String,
}

impl std::fmt::Debug for Pass {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Pass(…)")
    }
}

/// 상대 기기의 이름과 열쇠 지문(서명 공개키의 sha256).
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Peer {
    pub device: String,
    pub fingerprint: String,
}

/// 릴레이에 등록할 때 운영자가 쓰는 공개 기록. 비밀은 없다. 등록 도구(`native-devices -enroll-first`)는 모르는 칸이 있으면 거부한다.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Registration {
    pub device_id: String,
    pub actor: String,
    pub subject: String,
    /// 서명 공개키 32바이트의 16진수.
    pub signing_key: String,
}

impl Registration {
    /// 열쇠 지문. 공개키의 모양이 틀렸으면 없다.
    pub fn fingerprint(&self) -> Option<String> {
        let byte = |at: usize| u8::from_str_radix(self.signing_key.get(at..at + 2)?, 16).ok();
        let key: Option<Vec<u8>> = is_lower_hex(&self.signing_key, 64).then(|| (0..64).step_by(2).map(byte).collect())?;
        key.map(|key| ref_hex(&key))
    }
}

impl Pairing {
    pub fn read(text: &str) -> Result<Pairing, String> {
        let mut p: Pairing = serde_json::from_str(text.trim_start_matches('\u{feff}')).map_err(|_| "짝짓기 파일이 아닙니다".to_string())?;
        if p.v != VERSION {
            return Err("이 프로그램과 판이 다른 짝짓기 파일입니다".into());
        }
        let names = [&p.device, &p.owner, &p.hands.device, &p.talk, &p.control];
        if names.iter().any(|n| !api::is_identifier(n)) || p.talk == p.control || p.owner.contains('-') || !is_lower_hex(&p.hands.fingerprint, 64) {
            return Err("짝짓기 파일의 내용이 맞지 않습니다".into());
        }
        if !relay_is_safe(&p.relay) {
            return Err("릴레이 주소는 https 여야 합니다".into());
        }
        // 요청 머리말에 그대로 들어가는 값이다.
        let clean = |text: &str| !text.is_empty() && text.bytes().all(|b| b.is_ascii_graphic());
        if p.pass.as_ref().is_some_and(|pass| !clean(&pass.id) || !clean(&pass.secret)) {
            return Err("출입증의 모양이 맞지 않습니다".into());
        }
        p.relay.truncate(p.relay.trim_end_matches('/').len());
        Ok(p)
    }
}

/// 출입증과 글이 지나는 길: https 이거나 이 컴퓨터 안.
fn relay_is_safe(relay: &str) -> bool {
    let host = crate::policy::site_of(relay);
    let plain = relay.trim_end_matches('/').splitn(4, '/').count() == 3 && !relay.contains(['@', '?', '#', ' ']);
    plain && !host.is_empty() && (relay.starts_with("https://") || (relay.starts_with("http://") && matches!(host.as_str(), "127.0.0.1" | "::1" | "localhost")))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample() -> serde_json::Value {
        serde_json::json!({
            "v": 1, "relay": "https://chat.example.org", "pass": { "id": "a.access", "secret": "s" }, "device": "botpc-study", "owner": "owner",
            "hands": { "device": "hands-1", "fingerprint": "ab".repeat(32) }, "talk": "pc-talk", "control": "pc-control",
        })
    }

    #[test]
    fn a_pairing_file_is_read_whole_or_not_at_all() {
        let good = Pairing::read(&format!("\u{feff}{}", sample())).unwrap();
        assert_eq!((good.device.as_str(), good.owner.as_str()), ("botpc-study", "owner"));
        assert!(!format!("{good:?}").contains("access"), "the pass never shows up in a log");
        for (field, bad) in [
            ("v", serde_json::json!(2)),
            ("relay", serde_json::json!("http://chat.example.org")),
            ("relay", serde_json::json!("https://chat.example.org/path/x")),
            ("relay", serde_json::json!("https://user@chat.example.org")),
            ("device", serde_json::json!("bot study")),
            ("owner", serde_json::json!("owner-phone")),
            ("control", serde_json::json!("pc-talk")),
            ("hands", serde_json::json!({ "device": "hands-1", "fingerprint": "AB".repeat(32) })),
            ("pass", serde_json::json!({ "id": "a.access", "secret": "s\r\nHost: x" })),
            ("extra", serde_json::json!(true)),
        ] {
            let mut file = sample();
            file[field] = bad.clone();
            assert!(Pairing::read(&file.to_string()).is_err(), "{field} = {bad}");
        }
        let mut local = sample();
        local["relay"] = serde_json::json!("http://127.0.0.1:8080/");
        local.as_object_mut().unwrap().remove("pass");
        let local = Pairing::read(&local.to_string()).unwrap();
        assert_eq!((local.relay.as_str(), local.pass), ("http://127.0.0.1:8080", None), "the machine itself, for tests");
    }
}
