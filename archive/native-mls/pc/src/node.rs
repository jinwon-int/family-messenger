//! 노드 쪽: PC 를 짝지어 조작 통로에 부르고, 명령을 보내고, 답과 그림을 받는다. 명령줄은 `src/bin/hande-pc-ctl.rs`.

use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, Instant};

use family_mls_ios_ffi::{HttpTransport, MlsInvite, MlsRemove, RoomError};
use native_mls_host::api::ref_hex;
use serde::{Deserialize, Serialize};

use crate::agent::random_id;
use crate::pairing::{Pairing, Pass, Peer, Registration, VERSION as PAIRING};
use crate::proto::{Command, Op, Reply, VERSION};
use crate::rooms::{host, passing, Item, Rooms};
use crate::store::{load_json, save_json, Store};
use crate::trust::only_us;

/// 허락을 기다리지 않는 명령의 답을 기다리는 시간. PC 는 새 소식을 바로 듣고, 가장 긴 동작(2000자 치기)도 그 안에 끝난다.
const ANSWER: Duration = Duration::from_secs(45);
const SETUP: &str = "setup";

/// PC 의 기기 이름 앞부분(actor). 앱들은 이 이름만 PC 로 알아보고 허락 카드를 그리고, 봇은 `bot` 으로 시작하는 기기의 글에 답하지 않는다.
/// 릴레이의 첫 등록은 이름마다 한 번이라 PC 마다 다른 것을 쓴다.
pub const PC_ACTORS: &[&str] = &["botpc", "botpc2", "botpc3"];

/// 이 노드의 설정과 짝지은 PC 들.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Setup {
    /// 노드에서 닿는 릴레이 주소.
    pub relay: String,
    /// 릴레이에 낼 증표(Access JWT)가 든 파일. 다른 프로그램이 갱신하므로 요청마다 다시 읽는다.
    pub jwt_file: Option<PathBuf>,
    /// 이 도구의 기기 이름.
    pub device: String,
    /// PC 들의 주인.
    pub owner: String,
    pub pcs: BTreeMap<String, Pc>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Pc {
    pub device: String,
    pub talk: String,
    pub control: String,
    /// 초대하며 확인한 PC 의 열쇠 지문.
    pub fingerprint: Option<String>,
}

impl Setup {
    pub fn load(store: &dyn Store) -> Result<Option<Setup>, RoomError> {
        load_json(store, SETUP)
    }

    pub fn save(&self, store: &dyn Store) -> Result<(), RoomError> {
        save_json(store, SETUP, self)
    }

    /// 새 PC 의 짝짓기 파일. `relay` 는 PC 에서 닿는 주소이고 `fingerprint` 는 이 도구의 열쇠 지문이다.
    pub fn pair(&mut self, name: &str, actor: &str, talk: &str, relay: &str, pass: Option<Pass>, fingerprint: &str) -> Result<Pairing, String> {
        if !PC_ACTORS.contains(&actor) {
            return Err(format!("PC의 이름 앞부분은 {} 가운데 하나입니다", PC_ACTORS.join(" · ")));
        }
        // 아직 초대하지 않은 이름은 다시 짝지어도 된다(방 이름을 잘못 적었을 때).
        if self.pcs.get(name).is_some_and(|pc| pc.fingerprint.is_some()) {
            return Err(format!("{name}: 이미 쓰고 있는 이름입니다"));
        }
        let pc = Pc { device: format!("{actor}-{name}"), talk: talk.into(), control: format!("pc-{name}-{}", &random_id()[..8]), fingerprint: None };
        let hands = Peer { device: self.device.clone(), fingerprint: fingerprint.into() };
        let (device, talk, control) = (pc.device.clone(), pc.talk.clone(), pc.control.clone());
        let pairing = Pairing { v: PAIRING, relay: relay.into(), pass, device, owner: self.owner.clone(), hands, talk, control };
        // PC 가 읽을 때와 똑같이 살핀다.
        Pairing::read(&serde_json::to_string(&pairing).map_err(|e| e.to_string())?)?;
        self.pcs.insert(name.into(), pc);
        Ok(pairing)
    }
}

/// 명령 사이에 기억할 것. 명령줄 도구는 명령마다 새로 뜬다.
#[derive(Default, Serialize, Deserialize)]
struct Memory {
    sid: Option<String>,
    /// PC 가 마지막으로 보낸 그림.
    shot: Option<String>,
    /// 답을 기다리다 만 명령.
    waiting: Option<String>,
    /// 다른 명령을 기다리는 사이에 온, 그 명령의 끝난 답.
    missed: Option<Reply>,
}

#[derive(Debug)]
pub enum Answer {
    Done(Reply, Option<Vec<u8>>),
    /// 오너의 허락을 아직 기다린다.
    Asking(Reply),
    Silent,
}

pub struct Node {
    pc: Pc,
    me: String,
    rooms: Rooms,
    store: Arc<dyn Store>,
    name: String,
    memory: Memory,
    /// 받은 그림 가운데 아직 답이 가리키지 않은 것: blob → 설명자.
    files: BTreeMap<String, Vec<u8>>,
    /// 받은 답: 명령의 번호 → 답과 그림.
    heard: BTreeMap<String, (Reply, Option<Vec<u8>>)>,
}

impl Node {
    /// `name` PC 의 통로를 연다.
    pub fn open(setup: &Setup, name: &str, transport: Arc<dyn HttpTransport>, store: Arc<dyn Store>) -> Result<Node, RoomError> {
        let pc = setup.pcs.get(name).cloned().ok_or_else(|| host(format!("{name}: 짝지은 PC가 아닙니다")))?;
        let rooms = Rooms::open(&setup.device, &setup.relay, transport, store.clone(), &[&pc.control])?;
        let name = format!("memory-{name}");
        let memory = load_json(&*store, &name)?.unwrap_or_default();
        Ok(Node { pc, me: setup.device.clone(), rooms, store, name, memory, files: BTreeMap::new(), heard: BTreeMap::new() })
    }

    /// 등록된 PC 를 통로에 부르고 그 열쇠 지문을 돌려준다. 이미 와 있으면 뺐다가 다시 부른다(멈춘 PC 를 되살릴 때). 릴레이가 다른 열쇠를
    /// 내주면 물린다.
    pub fn invite(&self, pc: &Registration) -> Result<String, RoomError> {
        let fingerprint = pc.fingerprint().filter(|_| pc.device_id == self.pc.device);
        let fingerprint = fingerprint.ok_or_else(|| host(format!("{} 의 등록 기록이 아닙니다", self.pc.device)))?;
        let room = &self.pc.control;
        if !self.rooms.works(room) {
            self.rooms.found(room)?;
        }
        self.rooms.poll(room)?;
        if self.rooms.roster(room)?.iter().any(|m| m.id == pc.device_id) {
            self.remove()?;
        }
        self.settle(|| match self.rooms.invite(room, &pc.device_id)? {
            MlsInvite::Invited { .. } => Ok(true),
            MlsInvite::NoKeyPackage => Err(host("PC가 아직 초대받을 준비를 하지 않았습니다. 등록한 뒤 프로그램을 켜 두어야 합니다")),
            MlsInvite::Posted { .. } | MlsInvite::Pending | MlsInvite::Raced => Ok(self.just_us(&fingerprint)),
        })?;
        if self.just_us(&fingerprint) {
            return Ok(fingerprint);
        }
        self.remove()?;
        Err(host("릴레이가 등록 기록과 다른 열쇠를 내주어 초대를 물렸습니다"))
    }

    fn remove(&self) -> Result<(), RoomError> {
        self.settle(|| Ok(matches!(self.rooms.remove(&self.pc.control, &self.pc.device)?, MlsRemove::Removed { .. } | MlsRemove::NotMember)))
    }

    /// 방이 먼저 바뀌었거나 앞의 변경이 아직 돌아오지 않았으면 다시 읽고 해 본다.
    fn settle(&self, step: impl Fn() -> Result<bool, RoomError>) -> Result<(), RoomError> {
        for _ in 0..5 {
            if step()? {
                return Ok(());
            }
            self.rooms.wait(&[&self.pc.control], 1000)?;
            self.rooms.poll(&self.pc.control)?;
        }
        Err(host("조작 통로의 명단을 바꾸지 못했습니다. 잠시 뒤 다시 해 주세요"))
    }

    fn just_us(&self, fingerprint: &str) -> bool {
        self.rooms.roster(&self.pc.control).is_ok_and(|roster| only_us(&roster, &self.me, &self.pc.device, fingerprint))
    }

    // ---- 명령 ----

    /// 마지막으로 본 그림의 번호. 좌표는 그 그림 위에서만 뜻이 있다.
    pub fn last_shot(&self) -> Option<&str> {
        self.memory.shot.as_deref()
    }

    /// 답을 기다리다 만 명령의 답. 그런 명령이 없으면 `None`.
    pub fn result(&mut self, patience: Duration) -> Result<Option<Answer>, RoomError> {
        if let Some(reply) = self.memory.missed.clone() {
            self.settled(&reply.re)?;
            return Ok(Some(Answer::Done(reply, None)));
        }
        let Some(id) = self.memory.waiting.clone() else { return Ok(None) };
        self.wait_for(&id, patience).map(Some)
    }

    /// 명령 하나를 보내고 답을 기다린다. 오너의 허락이 필요하면 `patience` 까지 기다린다.
    pub fn run(&mut self, op: Op, patience: Duration) -> Result<Answer, RoomError> {
        let look = matches!(op, Op::Look { .. });
        if op != (Op::Hello {}) && self.memory.sid.is_none() {
            if let other @ (Answer::Asking(_) | Answer::Silent) = self.send_and_wait(Op::Hello {}, patience)? {
                return Ok(other);
            }
        }
        let answer = self.send_and_wait(op.clone(), patience)?;
        let stale = matches!(&answer, Answer::Done(reply, _) if reply.error.as_deref() == Some("stale_session"));
        if stale {
            // PC 가 새로 시작했다. 보기는 이어서 하고, 누르고 치는 것은 새 화면을 본 뒤에 다시 고르게 한다.
            self.send_and_wait(Op::Hello {}, patience)?;
            if look {
                return self.send_and_wait(op, patience);
            }
        }
        Ok(answer)
    }

    fn send_and_wait(&mut self, op: Op, patience: Duration) -> Result<Answer, RoomError> {
        let id = self.send(op)?;
        self.wait_for(&id, patience)
    }

    /// 명령을 보내고 그 번호를 돌려준다.
    pub fn send(&mut self, op: Op) -> Result<String, RoomError> {
        self.rooms.poll(&self.pc.control)?;
        let trusted = self.pc.fingerprint.as_deref().is_some_and(|key| self.just_us(key));
        if !trusted {
            return Err(host("조작 통로에 PC가 없거나 다른 기기가 있습니다. 다시 초대해야 합니다"));
        }
        let id = random_id()[..8].to_string();
        let sid = self.memory.sid.clone().filter(|_| op != Op::Hello {});
        let text = serde_json::to_string(&Command { v: VERSION, id: id.clone(), sid, op }).map_err(host)?;
        self.rooms.say(&self.pc.control, &text)?;
        Ok(id)
    }

    pub fn wait_for(&mut self, id: &str, patience: Duration) -> Result<Answer, RoomError> {
        let start = Instant::now();
        let mut asking = None;
        loop {
            // 도중에 끊겼어도 그때까지 받은 답은 쓴다.
            let heard = self.hear();
            match self.heard.remove(id) {
                Some((reply, _)) if is_asking(&reply) => asking = Some(reply),
                Some((reply, picture)) => {
                    self.settled(id)?;
                    return Ok(Answer::Done(reply, picture));
                }
                None => heard.or_else(|err| if passing(&err) { Ok(()) } else { Err(err) })?,
            }
            let left = if asking.is_some() { patience } else { patience.min(ANSWER) }.saturating_sub(start.elapsed());
            if left.is_zero() {
                // 허락을 기다리는 명령은 하나뿐이다. 그것을 기다리는 사이 답이 없던 다른 명령이 자리를 뺏지 않는다.
                self.remember(|m| m.waiting = m.waiting.take().filter(|_| asking.is_none()).or(Some(id.to_string())))?;
                return Ok(asking.map_or(Answer::Silent, Answer::Asking));
            }
            match self.rooms.wait(&[&self.pc.control], left.as_millis().min(20_000) as u32) {
                Err(err) if passing(&err) => std::thread::sleep(left.min(Duration::from_secs(1))),
                waited => waited?,
            }
        }
    }

    fn remember(&mut self, change: impl FnOnce(&mut Memory)) -> Result<(), RoomError> {
        change(&mut self.memory);
        save_json(&*self.store, &self.name, &self.memory)
    }

    /// `id` 의 끝난 답을 건넸다.
    fn settled(&mut self, id: &str) -> Result<(), RoomError> {
        self.remember(|m| {
            m.waiting.take_if(|waiting| waiting == id);
            m.missed.take_if(|reply| reply.re == id);
        })
    }

    /// 통로에 새로 온 답을 받아 둔다. 그림은 답보다 먼저 온다.
    fn hear(&mut self) -> Result<(), RoomError> {
        let polled = self.rooms.poll(&self.pc.control);
        for item in self.rooms.take(&self.pc.control) {
            match item {
                Item::File { sender, blob, descriptor } if sender == self.pc.device => drop(self.files.insert(blob, descriptor)),
                Item::Text { sender, text, stale: false } if sender == self.pc.device => {
                    if let Ok(reply) = serde_json::from_str::<Reply>(&text) {
                        self.keep(reply)?;
                    }
                }
                _ => {}
            }
        }
        polled.map(drop)
    }

    fn keep(&mut self, mut reply: Reply) -> Result<(), RoomError> {
        let mut picture = None;
        if let Some(image) = reply.shot.as_ref().and_then(|s| s.image.as_ref()) {
            let descriptor = self.files.remove(&image.blob).ok_or_else(|| host("PC가 올린 그림이 오지 않았습니다"));
            match descriptor.and_then(|d| self.rooms.open_file(&self.pc.control, d)) {
                Ok(bytes) => picture = Some(bytes),
                Err(err) => reply.note = Some(format!("그림을 받지 못했습니다: {err}")),
            }
        }
        // 세션과 마지막 그림은 누구의 답이든 나중에 온 것이 맞다.
        self.remember(|m| {
            if let Some(state) = &reply.state {
                m.waiting.take_if(|_| m.sid != state.sid);
                m.sid = state.sid.clone();
            }
            if let Some(shot) = &reply.shot {
                m.shot = Some(shot.id.clone());
            }
            if m.waiting.as_ref() == Some(&reply.re) && !is_asking(&reply) {
                m.missed = Some(reply.clone());
            }
        })?;
        self.heard.insert(reply.re.clone(), (reply, picture));
        Ok(())
    }
}

/// 끝난 답이 아니라 「오너에게 물었다」는 소식인가.
fn is_asking(reply: &Reply) -> bool {
    reply.error.as_deref() == Some("asking")
}

/// 이 도구의 열쇠 지문과, 아직 등록되지 않았으면 운영자가 등록할 기록.
pub fn identity(setup: &Setup, transport: Arc<dyn HttpTransport>, store: Arc<dyn Store>) -> Result<(String, Option<Registration>), RoomError> {
    let rooms = Rooms::open(&setup.device, &setup.relay, transport, store, &[])?;
    Ok((ref_hex(&rooms.public_key()?), rooms.unregistered()?))
}
