//! 릴레이의 방들: 이 기기의 신원 하나와, 그 기기가 든 방 몇 개. 암호화와 동기화는 앱과 같은 코어가 한다.
//!
//! 받은 것은 [`Rooms::poll`] 이 온 순서대로 모으고 [`Rooms::take`] 가 내준다. 보내기는 다른 스레드에서 해도 된다.

use std::collections::BTreeMap;
use std::sync::{Arc, Mutex, MutexGuard};

use family_mls_ios_ffi::{
    HttpTransport, LobbyObserver, MlsInvite, MlsLobby, MlsLobbySlot, MlsRemove, MlsRoom, MlsWatchRoom, PendingInvite, RoomError, RoomEvent,
    RoomObserver, RoomSyncState, SendResult,
};
use native_mls_host::api::ref_hex;
use native_mls_host::policy::{parse_roster, Member};
use native_mls_host::{b64, file_v2};
use serde::{Deserialize, Serialize};

use crate::pairing::Registration;
use crate::store::{load_json, save_json, Store};
use crate::trust::actor_of;

/// 방에서 받은 것 하나.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Item {
    /// 다른 기기가 쓴 글.
    Text { sender: String, text: String },
    /// 다른 기기가 올린 첨부. `descriptor` 로 연다([`Rooms::open_file`]).
    File { sender: String, blob: String, descriptor: Vec<u8> },
    /// 이 기기가 방에 들어왔다.
    Joined,
    /// 누가 기기를 넣거나 뺐다.
    Changed(Change),
    /// 방이 멈췄다. 다시 초대받아야 움직인다.
    Stuck(String),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Change {
    pub by: String,
    pub adds: Vec<String>,
    pub removes: Vec<String>,
}

/// 잠깐 끊긴 것인가(다시 하면 될 수 있다).
pub fn passing(err: &RoomError) -> bool {
    matches!(err, RoomError::Relay { transient: true, .. })
}

/// 사람에게 보일 까닭. 코어가 겹겹이 붙인 머리말은 뗀다.
pub fn reason(err: &RoomError) -> String {
    let (RoomError::Relay { reason, .. } | RoomError::Mls { reason } | RoomError::Host { reason }) = err;
    reason.rsplit_once("host: ").map_or(reason.as_str(), |(_, said)| said).to_string()
}

pub(crate) fn host(err: impl std::fmt::Display) -> RoomError {
    RoomError::Host { reason: err.to_string() }
}

// ---- 저장 형식 ----

#[derive(Serialize, Deserialize)]
struct DeviceFile {
    state: String,
    published: Vec<String>,
}

#[derive(Serialize, Deserialize)]
struct RoomFile {
    /// 이 방에 들어온 초대의 번호. 더 새 초대가 오면 그것으로 다시 들어간다.
    entered: i64,
    state: String,
    cursor: i64,
    epoch: i64,
    joined: bool,
    joinable: bool,
    acked: i64,
    ack_sent: i64,
    ack_disabled: bool,
    halted: bool,
    sends: u64,
    invite: Option<InviteFile>,
}

#[derive(Serialize, Deserialize)]
struct InviteFile {
    commit_seq: i64,
    targets: Vec<String>,
    welcome: String,
}

const DEVICE: &str = "device";

fn room_name(room: &str) -> String {
    format!("room-{room}")
}

fn bytes_of(text: &str) -> Result<Vec<u8>, RoomError> {
    b64::decode(text).map_err(host)
}

// ---- 코어가 부르는 쪽 ----

struct DeviceSlot(Arc<dyn Store>);

impl LobbyObserver for DeviceSlot {
    fn persist(&self, slot: MlsLobbySlot) -> Result<(), RoomError> {
        let file = DeviceFile { state: b64::encode(&slot.state), published: slot.published.iter().map(|p| b64::encode(p)).collect() };
        save_json(&*self.0, DEVICE, &file)
    }
}

/// 방 하나의 저장과 받은 것 모으기. 방을 잠근 채 불리므로 여기서 방을 다시 부르지 않는다.
struct Inbox {
    store: Arc<dyn Store>,
    name: String,
    entered: i64,
    items: Mutex<Vec<Item>>,
}

impl Inbox {
    fn push(&self, item: Item) {
        lock(&self.items).push(item);
    }
}

impl RoomObserver for Inbox {
    fn persist(&self, state: Vec<u8>, sync: RoomSyncState) -> Result<(), RoomError> {
        let invite = sync.pending_invite.map(|p| InviteFile { commit_seq: p.commit_seq, targets: p.targets, welcome: b64::encode(&p.welcome) });
        let RoomSyncState { cursor, epoch, joined, joinable, acked, ack_sent, ack_disabled, halted, sends, .. } = sync;
        let state = b64::encode(&state);
        let file = RoomFile { entered: self.entered, state, cursor, epoch, joined, joinable, acked, ack_sent, ack_disabled, halted, sends, invite };
        save_json(&*self.store, &self.name, &file)
    }

    fn event(&self, event: RoomEvent) {
        match event {
            RoomEvent::Joined { .. } => self.push(Item::Joined),
            RoomEvent::CommitApplied { committer, adds, removes, .. } => self.push(Item::Changed(Change { by: committer, adds, removes })),
            _ => {}
        }
    }

    fn application(&self, _seq: i64, sender: String, client_id: String, plaintext: Vec<u8>, _created_at: i64) -> Result<(), RoomError> {
        if file_v2::is_client_id(&client_id) {
            if let Ok(parsed) = file_v2::parse_descriptor(&plaintext) {
                self.push(Item::File { sender, blob: parsed.blob, descriptor: plaintext });
            }
        } else if !file_v2::is_attachment_client_id(&client_id) && !file_v2::is_status_client_id(&client_id) {
            if let Ok(text) = String::from_utf8(plaintext) {
                self.push(Item::Text { sender, text });
            }
        }
        Ok(())
    }

    fn halted(&self, reason: String, _detail: String, _sync: RoomSyncState) -> Result<(), RoomError> {
        self.push(Item::Stuck(reason));
        Ok(())
    }
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

// ---- 방들 ----

struct Room {
    core: Arc<MlsRoom>,
    inbox: Arc<Inbox>,
}

pub struct Rooms {
    device: String,
    base: String,
    transport: Arc<dyn HttpTransport>,
    store: Arc<dyn Store>,
    lobby: Arc<MlsLobby>,
    rooms: Mutex<BTreeMap<String, Arc<Room>>>,
}

impl Rooms {
    /// 저장해 둔 신원과 방들로 시작한다. 처음이면 새 신원을 만든다.
    pub fn open(device: &str, base: &str, transport: Arc<dyn HttpTransport>, store: Arc<dyn Store>, rooms: &[&str]) -> Result<Rooms, RoomError> {
        let slot = Arc::new(DeviceSlot(store.clone()));
        let (id, url) = (device.to_string(), base.to_string());
        let lobby = match load_json::<DeviceFile>(&*store, DEVICE)? {
            Some(file) => {
                let published = file.published.iter().map(|p| bytes_of(p)).collect::<Result<_, _>>()?;
                MlsLobby::import(id, MlsLobbySlot { state: bytes_of(&file.state)?, published }, url, transport.clone(), slot)?
            }
            None => MlsLobby::new(id, url, transport.clone(), slot)?,
        };
        let this = Rooms { device: device.into(), base: base.into(), transport, store, lobby, rooms: Mutex::default() };
        for room in rooms {
            this.restore(room)?;
        }
        Ok(this)
    }

    fn restore(&self, room: &str) -> Result<(), RoomError> {
        let Some(file) = load_json::<RoomFile>(&*self.store, &room_name(room))? else { return Ok(()) };
        let pending_invite = match file.invite {
            Some(i) => Some(PendingInvite { commit_seq: i.commit_seq, targets: i.targets, welcome: bytes_of(&i.welcome)? }),
            None => None,
        };
        let sync = RoomSyncState {
            room: room.into(), cursor: file.cursor, epoch: file.epoch, joined: file.joined, joinable: file.joinable, acked: file.acked,
            ack_sent: file.ack_sent, ack_disabled: file.ack_disabled, halted: file.halted, sends: file.sends, pending_invite,
        };
        let inbox = self.inbox(room, file.entered);
        let core = MlsRoom::import(self.device.clone(), room.into(), bytes_of(&file.state)?, sync, self.base.clone(), self.transport.clone(), inbox.clone())?;
        lock(&self.rooms).insert(room.into(), Arc::new(Room { core, inbox }));
        Ok(())
    }

    fn inbox(&self, room: &str, entered: i64) -> Arc<Inbox> {
        Arc::new(Inbox { store: self.store.clone(), name: room_name(room), entered, items: Mutex::default() })
    }

    fn room(&self, room: &str) -> Result<Arc<Room>, RoomError> {
        lock(&self.rooms).get(room).cloned().ok_or_else(|| host("아직 이 방에 들어가지 않았습니다"))
    }

    pub fn public_key(&self) -> Result<Vec<u8>, RoomError> {
        self.lobby.public_key()
    }

    /// 릴레이가 이 기기를 아는가. 모르면 운영자가 등록할 공개 기록을 돌려준다.
    pub fn unregistered(&self) -> Result<Option<Registration>, RoomError> {
        let me = self.lobby.me()?;
        let key = self.public_key()?;
        let (device_id, fingerprint) = (self.device.clone(), ref_hex(&key));
        if me.devices.iter().any(|d| d.device_id == device_id && d.status == "active" && d.fingerprint == fingerprint) {
            return Ok(None);
        }
        let signing_key = key.iter().map(|b| format!("{b:02x}")).collect();
        Ok(Some(Registration { actor: actor_of(&device_id).into(), device_id, subject: me.subject, signing_key }))
    }

    /// 초대받을 준비를 `count` 개까지 채운다.
    pub fn restock(&self, count: u32) -> Result<(), RoomError> {
        self.lobby.replenish(count).map(drop)
    }

    /// 들어왔고, 멈추지도 릴레이와 어긋나지도 않은 방인가. 아니면 다시 초대받아야 한다. 쫓겨난 것은 명단으로 안다([`Rooms::roster`]).
    pub fn works(&self, room: &str) -> bool {
        let state = self.room(room).and_then(|r| Ok((r.core.sync_state()?, r.core.relay_diverged()?)));
        state.is_ok_and(|(sync, diverged)| sync.joined && !sync.halted && diverged.is_none())
    }

    /// 새 방을 만든다. 첫 초대 때 릴레이에 생긴다.
    pub fn found(&self, room: &str) -> Result<(), RoomError> {
        self.adopt(room, 0)?.core.dispatch("create".into(), Vec::new()).map(drop).map_err(host)
    }

    /// 로비의 신원으로 방을 시작한다. `MlsRoom::adopt` 와 같지만, 전에 이 방에서 쓴 글 번호를 잇는다. 번호가 1 부터 다시 시작하면
    /// 릴레이가 새 글을 「이미 받은 번호」라며 받지 않는다(방·기기·번호가 같은 글은 하나뿐이다).
    fn adopt(&self, room: &str, entered: i64) -> Result<Arc<Room>, RoomError> {
        let sends = match self.room(room) {
            Ok(before) => before.core.sync_state()?.sends,
            Err(_) => 0,
        };
        let (seed, after) = (self.lobby.seed_state()?, (entered - 1).max(0));
        let sync = RoomSyncState {
            room: room.into(), cursor: after, epoch: 0, joined: false, joinable: true, acked: after, ack_sent: after, ack_disabled: false,
            halted: false, sends, pending_invite: None,
        };
        let inbox = self.inbox(room, entered);
        inbox.persist(seed.clone(), sync.clone())?;
        let core = MlsRoom::import(self.device.clone(), room.into(), seed, sync, self.base.clone(), self.transport.clone(), inbox.clone())?;
        let made = Arc::new(Room { core, inbox });
        lock(&self.rooms).insert(room.into(), made.clone());
        Ok(made)
    }

    /// `wanted` 가운데 새로 초대받은 방에 들어가고, 들어간 방의 수를 돌려준다. 전에 있던 방이라도 더 새 초대가 있으면(뺐다가 다시
    /// 넣었다) 그것으로 다시 들어간다. 다른 방의 초대는 건드리지 않는다. 들어간 뒤의 `Joined` 는 다음 [`Rooms::take`] 에 있다.
    pub fn enter(&self, wanted: &[&str]) -> Result<usize, RoomError> {
        let mut entered = 0;
        for welcome in self.lobby.welcomes()? {
            let known = self.room(&welcome.room).map_or(0, |r| r.inbox.entered);
            if wanted.contains(&welcome.room.as_str()) && welcome.seq > known {
                self.adopt(&welcome.room, welcome.seq)?;
                entered += 1;
            }
        }
        Ok(entered)
    }

    /// `rooms` 가운데 하나에 새 것이 생길 때까지 최대 `wait_ms` 기다린다.
    pub fn wait(&self, rooms: &[&str], wait_ms: u32) -> Result<(), RoomError> {
        let mut rows = Vec::new();
        for name in rooms {
            rows.push(MlsWatchRoom { room: name.to_string(), after: self.room(name)?.core.sync_state()?.cursor });
        }
        if !rows.is_empty() {
            let news = self.lobby.watch(rows, wait_ms)?;
            if news.supported && (news.refused.is_empty() || !news.changed.is_empty()) {
                return Ok(());
            }
        }
        // 아직 방이 없거나, 릴레이가 기다려 주지 않았다(옛 판, 쫓겨난 방) — 쉬지 않고 묻지 않도록 조금 멈춘다.
        std::thread::sleep(std::time::Duration::from_millis(wait_ms.min(2000) as u64));
        Ok(())
    }

    /// 새 것을 받는다. 도중에 끊겨도 그때까지 받은 것은 [`Rooms::take`] 에 남는다. 아직 들어가지 않은 방이면 아무것도 하지 않는다.
    pub fn poll(&self, room: &str) -> Result<(), RoomError> {
        self.room(room).map_or(Ok(()), |r| r.core.poll())
    }

    pub fn take(&self, room: &str) -> Vec<Item> {
        self.room(room).map(|r| std::mem::take(&mut *lock(&r.inbox.items))).unwrap_or_default()
    }

    /// 지금 방에 든 기기와 그 서명 공개키.
    pub fn roster(&self, room: &str) -> Result<Vec<Member>, RoomError> {
        let framed = self.room(room)?.core.dispatch("members".into(), Vec::new()).map_err(host)?;
        parse_roster(&framed).ok_or_else(|| host("명단을 읽을 수 없습니다"))
    }

    pub fn invite(&self, room: &str, device: &str) -> Result<MlsInvite, RoomError> {
        self.room(room)?.core.invite(device.into())
    }

    pub fn remove(&self, room: &str, device: &str) -> Result<MlsRemove, RoomError> {
        self.room(room)?.core.remove(device.into())
    }

    /// 글을 보낸다. 번호가 겹쳐 릴레이가 받지 않으면 다음 번호로 다시 보낸다 — 이때 릴레이에 있는 것은 이 글이 아니다.
    pub fn say(&self, room: &str, text: &str) -> Result<(), RoomError> {
        let room = self.room(room)?;
        for _ in 0..8 {
            if !matches!(room.core.send(text.as_bytes().to_vec())?, SendResult::AlreadyDelivered { .. }) {
                return Ok(());
            }
        }
        Err(host("릴레이가 글을 받지 않습니다(글 번호가 겹칩니다)"))
    }

    /// 파일을 올리고 그 blob 이름을 돌려준다.
    pub fn send_file(&self, room: &str, bytes: Vec<u8>, mime: &str, name: &str) -> Result<String, RoomError> {
        self.room(room)?.core.send_file_v2(bytes, Some(mime.into()), Some(name.into())).map(|sent| sent.blob)
    }

    pub fn open_file(&self, room: &str, descriptor: Vec<u8>) -> Result<Vec<u8>, RoomError> {
        self.room(room)?.core.open_file_v2(descriptor)
    }
}
