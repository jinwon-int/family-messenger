//! 진짜 릴레이(Go), 진짜 등록 도구, 진짜 명령줄 도구로 하는 종단 시험. 화면만 가짜다.
//!
//! `HANDE_PC_RELAY` 에 `native-mls-relay` 와 `native-devices` 가 든 폴더를 주고 `cargo test --test real_relay -- --ignored` 로 돌린다.
//! 앞문(Cloudflare Access)의 증표는 시험용 열쇠로 서명한다. 릴레이는 운영과 같은 방식으로 요청마다 확인한다.
#![cfg(unix)]

mod support;

use std::fs;
use std::io::Write;
use std::net::TcpListener;
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use family_mls_ios_ffi::{HttpHeader, HttpResponse, HttpTransport, MlsInvite, MlsRemove, RoomError};
use hande_pc::engine::Engine;
use hande_pc::link::Standing;
use hande_pc::pairing::Pairing;
use hande_pc::rooms::{Item, Rooms};
use hande_pc::store::{private, Folder};
use native_mls_host::{b64, http};
use p256::ecdsa::{signature::Signer, Signature, SigningKey};
use serde_json::{json, Value};
use support::{rules, shop, until};

const TALK: &str = "pc-talk";
const ISSUER: &str = "https://test.cloudflareaccess.com";
const AUDIENCE: &str = "hande-pc-test";

struct House {
    dir: PathBuf,
    tools: PathBuf,
    base: String,
    relay: Child,
    revision: AtomicU32,
    key: SigningKey,
}

impl Drop for House {
    fn drop(&mut self) {
        let _ = self.relay.kill();
        let _ = self.relay.wait();
        if std::thread::panicking() {
            eprintln!("--- relay\n{}", fs::read_to_string(self.dir.join("relay.log")).unwrap_or_default());
        }
        let _ = fs::remove_dir_all(&self.dir);
    }
}

fn b64url(bytes: &[u8]) -> String {
    b64::encode(bytes).trim_end_matches('=').replace('+', "-").replace('/', "_")
}

impl House {
    fn new() -> House {
        let tools = PathBuf::from(std::env::var("HANDE_PC_RELAY").expect("HANDE_PC_RELAY = native-mls-relay 와 native-devices 가 든 폴더"));
        let dir = std::env::temp_dir().join(format!("hande-pc-relay-{}", std::process::id()));
        for folder in ["", "data", "policy"] {
            fs::create_dir_all(dir.join(folder)).unwrap();
            fs::set_permissions(dir.join(folder), fs::Permissions::from_mode(0o700)).unwrap();
        }
        let key = SigningKey::from_slice(&[7; 32]).unwrap();
        let point = key.verifying_key().to_encoded_point(false);
        let jwk = json!({ "kty": "EC", "crv": "P-256", "alg": "ES256", "use": "sig", "kid": "test", "x": b64url(point.x().unwrap()), "y": b64url(point.y().unwrap()) });
        fs::write(dir.join("jwks.json"), json!({ "keys": [jwk] }).to_string()).unwrap();

        let made = Command::new(tools.join("native-devices")).arg("-init").arg("-device-state").arg(dir.join("policy")).output().unwrap();
        assert!(made.status.success(), "{}", String::from_utf8_lossy(&made.stderr));
        let port = TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();
        let log = fs::File::create(dir.join("relay.log")).unwrap();
        let relay = Command::new(tools.join("native-mls-relay"))
            .args(["-addr", &format!("127.0.0.1:{port}"), "-access-mode", "required", "-access-issuer", ISSUER, "-access-audience", AUDIENCE])
            .arg("-access-jwks").arg(dir.join("jwks.json")).arg("-data-dir").arg(dir.join("data")).arg("-device-state").arg(dir.join("policy"))
            .stdout(Stdio::null()).stderr(log).spawn().unwrap();
        let base = format!("http://127.0.0.1:{port}");
        until("the relay", || http::request(&base, "GET", "/v2/health", None, &[]).is_ok_and(|r| r.status == 200));
        House { dir, tools, base, relay, revision: AtomicU32::new(1), key }
    }

    /// 앞문이 서비스 토큰 하나에 내주는 증표: 이름은 `sub` 가 아니라 `common_name` 에 있다.
    fn token(&self, who: &str, seconds: i64) -> String {
        let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs() as i64;
        let part = |value: Value| b64url(value.to_string().as_bytes());
        let claims = json!({ "iss": ISSUER, "aud": [AUDIENCE], "sub": "", "common_name": who, "iat": now + seconds.min(0) - 600, "exp": now + seconds });
        let text = format!("{}.{}", part(json!({ "alg": "ES256", "typ": "JWT", "kid": "test" })), part(claims));
        let signature: Signature = self.key.sign(text.as_bytes());
        format!("{text}.{}", b64url(&signature.to_bytes()))
    }

    fn door(&self, who: &str) -> Arc<Door> {
        Arc::new(Door { base: self.base.clone(), token: self.token(who, 600) })
    }

    fn write(&self, name: &str, text: &str) -> String {
        let path = self.dir.join(name);
        private().open(&path).unwrap().write_all(text.as_bytes()).unwrap();
        path.to_str().unwrap().into()
    }

    /// 운영자가 등록 기록을 릴레이의 기기 장부에 올린다.
    fn enroll(&self, record: &str) {
        let input = self.write("record.json", record);
        let revision = self.revision.fetch_add(1, Ordering::SeqCst).to_string();
        let mut enroll = Command::new(self.tools.join("native-devices"));
        enroll.arg("-device-state").arg(self.dir.join("policy")).args(["-enroll-first", "-expected-revision", &revision, "-input", &input]);
        let done = enroll.output().unwrap();
        assert!(done.status.success(), "{record}: {}", String::from_utf8_lossy(&done.stderr));
    }

    fn person(&self, device: &str, who: &str) -> Rooms {
        let store = Folder::open(self.dir.join(device), Folder::as_is, Folder::as_is, Duration::ZERO).unwrap();
        let rooms = Rooms::open(device, &self.base, self.door(who), Arc::new(store), &[]).unwrap();
        self.enroll(&serde_json::to_string(&rooms.unregistered().unwrap().expect("a new device")).unwrap());
        assert_eq!(rooms.unregistered().unwrap(), None);
        rooms.restock(2).unwrap();
        rooms
    }

    fn ctl(&self, args: &[&str]) -> (Value, i32) {
        let done = Command::new(env!("CARGO_BIN_EXE_hande-pc-ctl")).env("HANDE_PC_HOME", self.dir.join("ctl")).args(args).output().unwrap();
        let answer = serde_json::from_slice(&done.stdout);
        let answer = answer.unwrap_or_else(|_| panic!("{args:?}: {}{}", String::from_utf8_lossy(&done.stdout), String::from_utf8_lossy(&done.stderr)));
        (answer, done.status.code().unwrap())
    }

    fn done(&self, args: &[&str]) -> Value {
        let (answer, code) = self.ctl(args);
        assert_eq!((code, &answer["ok"]), (0, &json!(true)), "{args:?}: {answer}");
        answer
    }
}

/// PC 와 폰의 길. 앞문이 하듯 요청마다 증표를 붙인다.
struct Door {
    base: String,
    token: String,
}

impl HttpTransport for Door {
    fn send(&self, method: String, url: String, headers: Vec<HttpHeader>, body: Option<Vec<u8>>) -> Result<HttpResponse, RoomError> {
        let mut all: Vec<(&str, &str)> = headers.iter().map(|h| (h.name.as_str(), h.value.as_str())).collect();
        all.push(("Cf-Access-Jwt-Assertion", &self.token));
        let answer = http::request(&self.base, &method, url.strip_prefix(&self.base).unwrap(), body.as_deref(), &all);
        let answer = answer.map_err(|err| RoomError::Host { reason: err.to_string() })?;
        Ok(HttpResponse { status: answer.status, body: answer.body })
    }
}

/// 대화방에 새로 온 것.
fn read(person: &Rooms) -> Vec<Item> {
    person.poll(TALK).unwrap();
    person.take(TALK)
}

fn standing(engine: &Engine) -> Option<Standing> {
    engine.shown().status.standing
}

#[test]
#[ignore = "진짜 릴레이가 필요하다(HANDE_PC_RELAY)"]
fn from_pairing_to_a_payment_over_the_real_relay() {
    let house = House::new();
    let (phone, bot) = (house.person("owner-phone", "phone.access"), house.person("node-bot", "node.access"));
    bot.found(TALK).unwrap();
    assert!(matches!(bot.invite(TALK, "owner-phone").unwrap(), MlsInvite::Invited { .. }));
    assert_eq!(phone.enter(&[TALK]).unwrap(), 1);

    // 노드의 도구를 만들고 등록한다. 증표는 노드의 봇과 같은 것을 쓴다.
    let jwt = house.write("jwt", &house.token("node.access", 600));
    let made = house.done(&["init", "--relay", &house.base, "--jwt-file", &jwt, "--device", "hands-1", "--owner", "owner"]);
    assert_eq!(made["registered"], json!(false));
    house.enroll(&made["register"].to_string());
    assert_eq!(house.done(&["me"])["registered"], json!(true));

    // 짝짓는다.
    let pass = house.write("pass.env", "CF_ACCESS_CLIENT_ID=pc.access\nCF_ACCESS_CLIENT_SECRET=\"synthetic\"\n");
    let file = house.dir.join("pairing.json").to_str().unwrap().to_string();
    let pair = ["pair", "study", "--talk", TALK, "--pc-relay", &house.base, "--pass-env", &pass, "--out", &file];
    house.done(&pair);
    assert_eq!(fs::metadata(&file).unwrap().permissions().mode() & 0o777, 0o600);
    let (refused, code) = house.ctl(&pair);
    assert_eq!((code, &refused["error"]), (1, &json!("tool")), "an existing file is not overwritten: {refused}");
    let pairing = Pairing::read(&fs::read_to_string(&file).unwrap()).unwrap();
    assert_eq!(pairing.pass.as_ref().map(|p| (p.id.as_str(), p.secret.as_str())), Some(("pc.access", "synthetic")));

    // PC 를 켜고, 등록하고, 두 방에 넣는다.
    let desk = shop();
    let (screen, store) = (desk.clone(), Folder::open(house.dir.join("pc"), Folder::as_is, Folder::as_is, Duration::ZERO).unwrap());
    let engine = Engine::start(pairing, house.door("pc.access"), Arc::new(store), move |_| Ok(screen), |_| {}).unwrap();
    until("a registration", || matches!(standing(&engine), Some(Standing::Unregistered(_))));
    let Some(Standing::Unregistered(record)) = standing(&engine) else { unreachable!() };
    assert_eq!(record.subject, "pc.access");
    let record = serde_json::to_string(&record).unwrap();
    house.enroll(&record);
    until("ready to be invited", || standing(&engine) == Some(Standing::Waiting { talk: true, control: true }));
    let record = house.write("pc-record.json", &record);
    house.done(&["invite", "study", &record]);
    until("the control channel", || standing(&engine) == Some(Standing::Waiting { talk: true, control: false }));
    let ready = Some(Standing::Ready { owners: vec!["owner-phone".into()], unknown: Vec::new() });
    let bring_in = || {
        read(&phone);
        assert!(matches!(phone.invite(TALK, "botpc-study").unwrap(), MlsInvite::Invited { .. }));
        until("the talk room", || standing(&engine) == ready);
    };
    bring_in();

    // PC 앞의 사람이 시작하기 전에는 아무것도 하지 않는다.
    assert_eq!(house.done(&["status"])["state"]["phase"], json!("off"));
    let (refused, code) = house.ctl(&["look"]);
    assert_eq!((code, &refused["error"]), (1, &json!("off")));
    let begin = || {
        engine.begin(rules(), 30);
        until("started", || engine.shown().status.seconds_left.is_some());
    };
    begin();
    assert_eq!(house.done(&["status"])["state"]["apps"][0]["app"], json!("가게"));

    // 보고, 누른다.
    let look = house.done(&["look"]);
    assert_eq!(fs::read(look["picture"].as_str().unwrap()).unwrap(), b"picture");
    assert_eq!((&look["shot"]["width"], look["shot"].get("image")), (&json!(800), None), "{look}");
    house.done(&["click", "50", "25"]);
    assert_eq!(desk.log(), ["click 담기 x1"]);

    // 결제는 폰의 답을 기다린다.
    let (asked, code) = house.ctl(&["click", "150", "25", "--patience", "1"]);
    assert_eq!((code, &asked["error"]), (3, &json!("asking")), "{asked}");
    let number = asked["ask"].as_u64().unwrap();
    let said = read(&phone);
    let [Item::Text { .. }, Item::File { descriptor, .. }, Item::Text { text, .. }] = &said[..] else { panic!("{said:?}") };
    assert_eq!(phone.open_file(TALK, descriptor.clone()).unwrap(), b"picture", "what is about to be pressed");
    assert!(text.starts_with(&format!("⚠️ 승인 필요 #{number}: PC에서 「결제하기」 누르기")), "{text}");
    phone.say(TALK, &format!("승인 {number}")).unwrap();
    assert!(house.done(&["result"])["picture"].is_string());
    assert_eq!(desk.log().last().unwrap(), "click 결제하기 x1");
    assert_eq!(house.ctl(&["result"]).0["error"], json!("nothing_waiting"));

    // 방에서 뺐다가 다시 부른 PC 의 글도 릴레이가 받는다.
    read(&phone);
    assert!(matches!(phone.remove(TALK, "botpc-study").unwrap(), MlsRemove::Removed { .. }));
    until("out of the room", || matches!(standing(&engine), Some(Standing::Waiting { talk: true, .. })));
    bring_in();
    begin();
    let said = read(&phone);
    assert!(said.iter().any(|i| matches!(i, Item::Text { sender, text, .. } if sender == "botpc-study" && text.contains("조작을 시작합니다"))), "{said:?}");
    assert_eq!(house.done(&["status"])["state"]["phase"], json!("ready"));

    // 멈추면 아무것도 하지 않는다.
    phone.say(TALK, "멈춰").unwrap();
    until("halted", || engine.shown().status.halted.is_some());
    assert_eq!(house.ctl(&["look"]).0["error"], json!("stopped"));

    // 증표가 다하면 까닭을 말하고, 새 증표를 두면 바로 이어진다.
    house.write("jwt", &house.token("node.access", -3600));
    let (refused, code) = house.ctl(&["status"]);
    assert_eq!((code, &refused["error"]), (1, &json!("relay")), "{refused}");
    house.write("jwt", &house.token("node.access", 600));
    house.done(&["status"]);
    engine.close();
    assert!(read(&phone).iter().any(|i| matches!(i, Item::Text { text, .. } if text.contains("PC 조작을 끝냈습니다"))));
}
