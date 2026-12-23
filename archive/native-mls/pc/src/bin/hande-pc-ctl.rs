//! 노드의 조작 도구 `hande-pc-ctl`. 대화방의 AI 가 이 명령으로 짝지은 PC 의 화면을 보고, 누르고, 친다. 쓰는 법은 `CTL.md`.

use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::str::FromStr;
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use family_mls_ios_ffi::{HttpHeader, HttpResponse, HttpTransport, RoomError};
use hande_pc::desktop::MouseButton;
use hande_pc::node::{identity, Answer, Node, Setup, PC_ACTORS};
use hande_pc::pairing::Pass;
use hande_pc::proto::{Op, Reply};
use hande_pc::store::{private, Folder, Store};
use native_mls_host::http;
use serde_json::{json, Value};

const MANUAL: &str = include_str!("../../CTL.md");
/// 같은 폴더를 쓰는 다른 명령이 끝나기를 기다리는 시간.
const TURN: Duration = Duration::from_secs(10);
const PATIENCE: u64 = 100;
const PICTURES_KEPT: usize = 20;

fn main() -> ExitCode {
    let mut words = std::env::args().skip(1).peekable();
    if words.peek().is_none_or(|word| matches!(word.as_str(), "help" | "--help" | "-h")) {
        print!("{MANUAL}");
        return ExitCode::SUCCESS;
    }
    let code = match Args::read(words).and_then(run) {
        Ok((answer, code)) => {
            println!("{answer}");
            code
        }
        Err(Failure::Usage(why)) => {
            eprintln!("{why}\n쓰는 법: hande-pc-ctl help");
            2
        }
        Err(Failure::Failed(code, note)) => {
            println!("{}", json!({ "ok": false, "error": code, "note": note }));
            1
        }
    };
    ExitCode::from(code)
}

enum Failure {
    Usage(String),
    Failed(&'static str, String),
}

impl From<RoomError> for Failure {
    fn from(err: RoomError) -> Failure {
        let code = if matches!(err, RoomError::Relay { .. }) { "relay" } else { "tool" };
        Failure::Failed(code, err.to_string())
    }
}

fn usage<T>(why: impl Into<String>) -> Result<T, Failure> {
    Err(Failure::Usage(why.into()))
}

fn at(path: &Path) -> impl Fn(std::io::Error) -> Failure + '_ {
    move |err| Failure::Failed("tool", format!("{}: {err}", path.display()))
}

/// 낱말들과 `--이름 값` 들. `--` 뒤는 모두 낱말이다.
#[derive(Default)]
struct Args {
    words: Vec<String>,
    flags: BTreeMap<String, String>,
}

impl Args {
    fn read(mut raw: impl Iterator<Item = String>) -> Result<Args, Failure> {
        let mut args = Args::default();
        while let Some(word) = raw.next() {
            match word.strip_prefix("--") {
                Some("") => args.words.extend(raw.by_ref()),
                Some(name) => {
                    let Some(value) = raw.next() else { return usage(format!("--{name} 뒤에 값이 없습니다")) };
                    args.flags.insert(name.into(), value);
                }
                None => args.words.push(word),
            }
        }
        Ok(args)
    }

    fn flag(&mut self, name: &str) -> Option<String> {
        self.flags.remove(name)
    }

    fn need(&mut self, name: &str) -> Result<String, Failure> {
        self.flag(name).map_or_else(|| usage(format!("--{name} 이 필요합니다")), Ok)
    }

    fn number<T: FromStr>(&mut self, name: &str) -> Result<Option<T>, Failure> {
        self.flag(name).map(|text| number(&text)).transpose()
    }

    /// 명령 뒤의 낱말이 꼭 `N` 개이고 모르는 옵션이 없어야 한다.
    fn done<const N: usize>(self) -> Result<[String; N], Failure> {
        if let Some(name) = self.flags.keys().next() {
            return usage(format!("모르는 옵션입니다: --{name}"));
        }
        let given = self.words.len();
        self.words.try_into().or_else(|_| usage(format!("값 {N}개가 필요한데 {given}개를 받았습니다")))
    }
}

fn number<T: FromStr>(text: &str) -> Result<T, Failure> {
    text.parse().or_else(|_| usage(format!("수가 아닙니다: {text}")))
}

fn run(mut args: Args) -> Result<(Value, u8), Failure> {
    if args.words.is_empty() {
        return usage("명령이 없습니다");
    }
    let command = args.words.remove(0);
    let home = match args.flag("home").or_else(|| std::env::var("HANDE_PC_HOME").ok()) {
        Some(home) => PathBuf::from(home),
        None => PathBuf::from(std::env::var("HOME").unwrap_or_default()).join(".local/state/hande-pc"),
    };
    let store: Arc<dyn Store> = match Folder::open(home.clone(), Folder::as_is, Folder::as_is, TURN) {
        Ok(folder) => Arc::new(folder),
        Err(err) if err.kind() == std::io::ErrorKind::WouldBlock => return Err(Failure::Failed("busy", "다른 명령이 아직 끝나지 않았습니다".into())),
        Err(err) => return Err(at(&home)(err)),
    };
    if command == "init" {
        return init(args, store).map(|answer| (answer, 0));
    }
    let Some(setup) = Setup::load(&*store)? else { return Err(Failure::Failed("tool", "아직 준비하지 않았습니다(init)".into())) };
    match command.as_str() {
        "me" => me(&setup, store).map(|answer| (answer, 0)),
        "pair" => pair(args, setup, store).map(|answer| (answer, 0)),
        "invite" => invite(args, setup, store).map(|answer| (answer, 0)),
        _ => operate(&command, args, &setup, store, &home),
    }
}

// ---- 준비 ----

fn init(mut args: Args, store: Arc<dyn Store>) -> Result<Value, Failure> {
    if Setup::load(&*store)?.is_some() {
        return Err(Failure::Failed("tool", "이미 준비했습니다. 등록 기록은 me 로 다시 볼 수 있습니다".into()));
    }
    let setup = Setup {
        relay: args.need("relay")?,
        jwt_file: args.flag("jwt-file").map(PathBuf::from),
        device: args.need("device")?,
        owner: args.need("owner")?,
        pcs: BTreeMap::new(),
    };
    let [] = args.done()?;
    setup.save(&*store)?;
    me(&setup, store)
}

/// 이 도구가 릴레이에 등록됐는가. 아니면 운영자가 등록할 기록을 낸다(비밀은 없다).
fn me(setup: &Setup, store: Arc<dyn Store>) -> Result<Value, Failure> {
    let (fingerprint, record) = identity(setup, wire(setup), store)?;
    let pcs: BTreeMap<_, _> = setup.pcs.iter().map(|(name, pc)| (name, json!({ "invited": pc.fingerprint.is_some(), "talk": pc.talk }))).collect();
    Ok(json!({ "ok": true, "device": setup.device, "fingerprint": fingerprint, "registered": record.is_none(), "register": record, "pcs": pcs }))
}

fn pair(mut args: Args, mut setup: Setup, store: Arc<dyn Store>) -> Result<Value, Failure> {
    let (talk, relay, out) = (args.need("talk")?, args.need("pc-relay")?, PathBuf::from(args.need("out")?));
    let pass = args.flag("pass-env").map(|path| read_pass(Path::new(&path))).transpose()?;
    let actor = args.flag("actor").unwrap_or_else(|| PC_ACTORS[0].into());
    let [name] = args.done()?;
    let (fingerprint, _) = identity(&setup, wire(&setup), store.clone())?;
    let pairing = setup.pair(&name, &actor, &talk, &relay, pass, &fingerprint).map_err(|why| Failure::Failed("tool", why))?;
    // 출입증이 든 파일이다. 있던 파일은 덮어쓰지 않는다.
    let text = serde_json::to_vec_pretty(&pairing).map_err(|err| Failure::Failed("tool", err.to_string()))?;
    private().create_new(true).open(&out).and_then(|mut file| file.write_all(&text)).map_err(at(&out))?;
    setup.save(&*store)?;
    Ok(json!({ "ok": true, "file": out, "device": pairing.device, "next": "이 파일을 PC 에서 열고, PC 가 보여 주는 등록 기록을 릴레이에 등록한 뒤 invite 하세요. 옮긴 뒤에는 파일을 지우세요" }))
}

/// 노드의 봇이 쓰는 것과 같은 모양의 서비스 토큰 파일.
fn read_pass(path: &Path) -> Result<Pass, Failure> {
    let text = std::fs::read_to_string(path).map_err(at(path))?;
    let find = |name: &str| {
        let value = text.lines().find_map(|line| line.trim().strip_prefix(name)?.strip_prefix('=')).map(|v| v.trim().trim_matches(['"', '\'']).to_string());
        value.filter(|v| !v.is_empty()).ok_or_else(|| Failure::Failed("tool", format!("{}: {name} 이 없습니다", path.display())))
    };
    Ok(Pass { id: find("CF_ACCESS_CLIENT_ID")?, secret: find("CF_ACCESS_CLIENT_SECRET")? })
}

fn invite(args: Args, mut setup: Setup, store: Arc<dyn Store>) -> Result<Value, Failure> {
    let [name, record] = args.done()?;
    let path = Path::new(&record);
    let text = std::fs::read_to_string(path).map_err(at(path))?;
    let record = serde_json::from_str(&text).map_err(|_| Failure::Failed("tool", format!("{}: 등록 기록이 아닙니다", path.display())))?;
    let fingerprint = Node::open(&setup, &name, wire(&setup), store.clone())?.invite(&record)?;
    let pc = setup.pcs.get_mut(&name).expect("opened above");
    pc.fingerprint = Some(fingerprint);
    let next = format!("대화방 {} 에 오너의 기기를 먼저 넣고, 마지막에 {} 를 초대하세요", pc.talk, pc.device);
    setup.save(&*store)?;
    Ok(json!({ "ok": true, "next": next }))
}

// ---- 조작 ----

fn operate(command: &str, mut args: Args, setup: &Setup, store: Arc<dyn Store>, home: &Path) -> Result<(Value, u8), Failure> {
    let name = match (args.flag("pc"), setup.pcs.len()) {
        (Some(name), _) => name,
        (None, 1) => setup.pcs.keys().next().cloned().unwrap_or_default(),
        (None, _) => return usage(format!("--pc 로 PC 를 골라 주세요: {}", setup.pcs.keys().cloned().collect::<Vec<_>>().join(", "))),
    };
    let patience = Duration::from_secs(args.number("patience")?.unwrap_or(PATIENCE));
    let given = args.flag("shot");
    let mut node = Node::open(setup, &name, wire(setup), store)?;
    if command == "result" {
        let [] = args.done()?;
        let Some(answer) = node.result(patience)? else { return Err(Failure::Failed("nothing_waiting", "기다리는 명령이 없습니다".into())) };
        return show(answer, &name, home);
    }
    let seen = || given.clone().or_else(|| node.last_shot().map(String::from)).ok_or_else(|| Failure::Failed("stale_shot", "먼저 look 으로 화면을 보세요".into()));
    let op = match command {
        "status" => none(args, Op::Hello {})?,
        "look" => {
            let edge = args.number("edge")?;
            none(args, Op::Look { edge })?
        }
        "cancel" => none(args, Op::Cancel {})?,
        "click" => {
            let button = match args.flag("button").as_deref() {
                None | Some("left") => MouseButton::Left,
                Some("right") => MouseButton::Right,
                Some("middle") => MouseButton::Middle,
                Some(other) => return usage(format!("--button 은 left · right · middle 가운데 하나입니다: {other}")),
            };
            let count = args.number("count")?.unwrap_or(1);
            let [x, y] = args.done()?;
            Op::Click { shot: seen()?, x: number(&x)?, y: number(&y)?, button, count }
        }
        "move" => {
            let [x, y] = args.done()?;
            Op::Move { shot: seen()?, x: number(&x)?, y: number(&y)? }
        }
        "drag" => {
            let [x, y, to_x, to_y] = args.done()?;
            Op::Drag { shot: seen()?, x: number(&x)?, y: number(&y)?, to_x: number(&to_x)?, to_y: number(&to_y)? }
        }
        "scroll" => {
            let (down, right) = (args.number("down")?.unwrap_or(0), args.number("right")?.unwrap_or(0));
            let [x, y] = args.done()?;
            Op::Scroll { shot: seen()?, x: number(&x)?, y: number(&y)?, down, right }
        }
        "type" => {
            let [mut text] = args.done()?;
            if text == "-" {
                text.clear();
                std::io::stdin().read_to_string(&mut text).map_err(at(Path::new("-")))?;
                // 여러 줄 입력의 마지막 줄바꿈은 셸이 붙인 것이다. 그대로 치면 Enter 가 된다.
                text.truncate(text.strip_suffix('\n').map_or(text.len(), |t| t.strip_suffix('\r').unwrap_or(t).len()));
            }
            Op::Type { text }
        }
        "key" => {
            let [keys] = args.done()?;
            Op::Key { keys }
        }
        "open" => {
            let [app] = args.done()?;
            Op::Open { app }
        }
        "focus" => {
            let [window] = args.done()?;
            Op::Focus { window: number(&window)? }
        }
        "wait" => {
            let [ms] = args.done()?;
            Op::Wait { ms: number(&ms)? }
        }
        other => return usage(format!("모르는 명령입니다: {other}")),
    };
    show(node.run(op, patience)?, &name, home)
}

fn none(args: Args, op: Op) -> Result<Op, Failure> {
    let [] = args.done()?;
    Ok(op)
}

/// AI 가 읽을 답: 쓸모 있는 것만 남기고, 그림은 파일로 둔다.
fn show(answer: Answer, name: &str, home: &Path) -> Result<(Value, u8), Failure> {
    let (reply, picture, code) = match answer {
        Answer::Done(reply, picture) => (reply, picture, None),
        Answer::Asking(reply) => (reply, None, Some(3)),
        Answer::Silent => return Ok((json!({ "ok": false, "error": "no_answer", "note": "PC 가 답하지 않습니다. 꺼져 있거나 인터넷이 끊겼을 수 있습니다. result 로 더 기다릴 수 있습니다" }), 3)),
    };
    let code = code.unwrap_or(if reply.ok { 0 } else { 1 });
    let file = picture.map(|bytes| keep_picture(&home.join("pictures"), name, &reply, &bytes)).transpose()?;
    let mut answer = serde_json::to_value(&reply).map_err(|err| Failure::Failed("tool", err.to_string()))?;
    for (part, noise) in [("", "v"), ("", "re"), ("/shot", "image"), ("/state", "sid")] {
        if let Some(object) = answer.pointer_mut(part).and_then(Value::as_object_mut) {
            object.remove(noise);
        }
    }
    if let Some(file) = file {
        answer["picture"] = json!(file);
    }
    Ok((answer, code))
}

/// 화면 그림은 이 사용자만 들어갈 수 있는 폴더에 두고, 최근 것만 남긴다.
fn keep_picture(folder: &Path, name: &str, reply: &Reply, bytes: &[u8]) -> Result<PathBuf, Failure> {
    std::fs::create_dir_all(folder).map_err(at(folder))?;
    let mime = reply.shot.as_ref().and_then(|s| s.image.as_ref()).map_or("", |i| i.mime.as_str());
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_millis();
    let path = folder.join(format!("{now}-{name}.{}", if mime == "image/png" { "png" } else { "jpg" }));
    std::fs::write(&path, bytes).map_err(at(&path))?;
    let mut all: Vec<PathBuf> = std::fs::read_dir(folder).map_err(at(folder))?.filter_map(|entry| Some(entry.ok()?.path())).collect();
    all.sort();
    for old in all.iter().take(all.len().saturating_sub(PICTURES_KEPT)) {
        let _ = std::fs::remove_file(old);
    }
    Ok(path)
}

// ---- 릴레이까지 ----

/// 노드에서 릴레이로 곧바로 가는 길(사설망의 http).
struct Wire {
    base: String,
    jwt_file: Option<PathBuf>,
}

fn wire(setup: &Setup) -> Arc<dyn HttpTransport> {
    Arc::new(Wire { base: setup.relay.trim_end_matches('/').to_string(), jwt_file: setup.jwt_file.clone() })
}

impl HttpTransport for Wire {
    fn send(&self, method: String, url: String, headers: Vec<HttpHeader>, body: Option<Vec<u8>>) -> Result<HttpResponse, RoomError> {
        let broken = |reason: String| RoomError::Host { reason };
        let path = url.strip_prefix(&self.base).ok_or_else(|| broken("다른 서버로 가는 요청입니다".into()))?;
        let token = match &self.jwt_file {
            Some(file) => Some(std::fs::read_to_string(file).map_err(|err| broken(format!("{}: {err}", file.display())))?),
            None => None,
        };
        let mut all: Vec<(&str, &str)> = headers.iter().map(|h| (h.name.as_str(), h.value.as_str())).collect();
        all.extend(token.as_deref().map(|token| ("Cf-Access-Jwt-Assertion", token.trim())));
        let answer = http::request(&self.base, &method, path, body.as_deref(), &all).map_err(|err| broken(err.to_string()))?;
        Ok(HttpResponse { status: answer.status, body: answer.body })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(line: &[&str]) -> Args {
        Args::read(line.iter().map(|word| word.to_string())).unwrap_or_else(|_| panic!("{line:?}"))
    }

    #[test]
    fn words_and_options_are_told_apart() {
        let mut scroll = args(&["scroll", "10", "20", "--down", "-5"]);
        assert!(matches!(scroll.number::<i32>("down"), Ok(Some(-5))));
        assert!(matches!(scroll.number::<i32>("right"), Ok(None)));
        assert!(scroll.done::<3>().is_ok_and(|words| words == ["scroll", "10", "20"]));
        assert_eq!(args(&["type", "--", "--force", "a b"]).words, ["type", "--force", "a b"], "nothing after -- is an option");
    }

    #[test]
    fn a_mistyped_command_is_refused_before_anything_is_sent() {
        assert!(matches!(Args::read(["look", "--edge"].map(String::from).into_iter()), Err(Failure::Usage(_))));
        assert!(matches!(args(&["click", "1"]).done::<3>(), Err(Failure::Usage(_))));
        assert!(matches!(args(&["1", "2", "--cuont", "2"]).done::<2>(), Err(Failure::Usage(why)) if why.contains("cuont")));
        assert!(matches!(args(&["--edge", "wide"]).number::<u32>("edge"), Err(Failure::Usage(_))));
    }

    #[test]
    fn the_pass_is_read_the_way_the_bots_write_it() {
        let file = std::env::temp_dir().join(format!("hande-pc-pass-{}", std::process::id()));
        let read = |text: &str| {
            std::fs::write(&file, text).unwrap();
            read_pass(&file)
        };
        let pass = read("# door\r\nCF_ACCESS_CLIENT_ID=abc.access\r\nCF_ACCESS_CLIENT_SECRET=\"s=1\"\r\n");
        assert!(matches!(pass, Ok(Pass { id, secret }) if id == "abc.access" && secret == "s=1"));
        assert!(matches!(read("CF_ACCESS_CLIENT_ID=abc\nCF_ACCESS_CLIENT_SECRET=\n"), Err(Failure::Failed(_, note)) if note.contains("CF_ACCESS_CLIENT_SECRET")));
        std::fs::remove_file(&file).unwrap();
    }

    /// AI 는 이 표를 보고 다음 일을 정한다. 이름이 바뀐 코드가 표에 남아 있으면 안 된다.
    #[test]
    fn the_manual_explains_only_codes_that_exist() {
        let sources = [include_str!("../session.rs"), include_str!("../agent.rs"), include_str!("../policy.rs"), include_str!("hande-pc-ctl.rs")];
        let table = MANUAL.lines().skip_while(|line| !line.starts_with("| `error` |")).skip(2).take_while(|line| line.starts_with('|'));
        let codes: Vec<&str> = table.flat_map(|line| line.split('|').nth(1).unwrap().split('`').skip(1).step_by(2)).collect();
        assert!(codes.len() > 15, "{codes:?}");
        for code in codes {
            assert!(sources.iter().any(|source| source.contains(&format!("\"{code}\""))), "{code}");
        }
    }
}
