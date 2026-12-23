//! 릴레이와 이어 두기: 등록되기를 기다리고, 두 방에 들어가고, 온 것을 [`Event`] 로 가려낸다. 한 스레드에서 혼자 돈다.

use std::sync::Arc;

use family_mls_ios_ffi::{HttpTransport, RoomError};
use native_mls_host::api::actor_of;
use native_mls_host::policy::Member;

use crate::desktop::{Brake, Clock};
use crate::pairing::{Pairing, Registration};
use crate::rooms::{passing, reason, Item, Rooms};
use crate::store::{load_json, save_json, Store};
use crate::trust::{only_us, Owners};
use crate::words::{cover, word, Cover, Word};

/// 이만큼 릴레이를 못 본 뒤에 온 명령은 언제 보낸 것인지 알 수 없다.
const LATE_MS: u64 = 60_000;
/// 그 사이 쌓인 것을 한 바퀴에 읽는 한도(릴레이가 한 번에 주는 쪽의 수).
const CATCH_UP_PAGES: usize = 50;
/// 초대받을 준비를 해 두는 수. 방 둘에 하나씩 쓰인다.
const INVITES_READY: u32 = 2;
const RESTOCK_MS: u64 = 60 * 60 * 1000;
/// 초대를 기다리는 동안 묻는 간격.
const INVITE_WAIT_MS: u32 = 5_000;
const OWNERS: &str = "owners";

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Event {
    /// 연결 상태가 달라졌다.
    Standing(Standing),
    /// 조작 통로로 온 명령. `late` = 연결이 끊긴 사이에 쌓인 것이라 지금 화면을 보고 보낸 것이 아니다.
    Command { body: String, late: bool },
    /// 오너의 기기가 대화방에 쓴 말. `trusted` 가 아니면 멈춤만 듣는다.
    Owner { device: String, word: Word, trusted: bool },
    /// 다른 기기의 글이 와서, 앱에 그려진 허락 카드가 달라졌을 수 있다.
    Covered(Cover),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Standing {
    /// 릴레이에 닿지 않는다(까닭).
    Offline(String),
    /// 운영자가 이 기록을 릴레이에 등록해야 한다.
    Unregistered(Registration),
    /// 초대를 기다린다. 참인 방에 아직 들어가지 못했다.
    Waiting { talk: bool, control: bool },
    /// 조작 통로에 다른 기기가 있다. 비울 때까지 아무 명령도 듣지 않는다.
    Stranger,
    /// 이어졌다. `owners` = 허락을 받아들일 오너 기기, `unknown` = 대화방에 있지만 이 PC 가 모르는 오너 기기([`Link::trust_owners`]).
    Ready { owners: Vec<String>, unknown: Vec<String> },
}

pub struct Link {
    pairing: Pairing,
    rooms: Arc<Rooms>,
    store: Arc<dyn Store>,
    brake: Arc<Brake>,
    clock: Clock,
    owners: Owners,
    /// 들어가 있는 방의 명단.
    talk: Option<Vec<Member>>,
    control: Option<Vec<Member>>,
    registered: bool,
    restocked: Option<u64>,
    /// 마지막으로 두 방을 끝까지 읽은 때.
    contact: Option<u64>,
    standing: Option<Standing>,
}

impl Link {
    pub fn open(
        pairing: Pairing, transport: Arc<dyn HttpTransport>, store: Arc<dyn Store>, brake: Arc<Brake>, clock: Clock,
    ) -> Result<Link, RoomError> {
        let rooms = Rooms::open(&pairing.device, &pairing.relay, transport, store.clone(), &[&pairing.talk, &pairing.control])?;
        let owners = load_json(&*store, OWNERS)?.unwrap_or_default();
        let mut link = Link {
            pairing, rooms: Arc::new(rooms), store, brake, clock, owners, talk: None, control: None, registered: false, restocked: None,
            contact: None, standing: None,
        };
        link.talk = link.members(&link.pairing.talk);
        link.control = link.members(&link.pairing.control);
        if let Some(roster) = &link.talk {
            link.owners.recall(roster);
        }
        Ok(link)
    }

    pub fn rooms(&self) -> Arc<Rooms> {
        self.rooms.clone()
    }

    /// PC 앞의 사람이 확인했다: 지금 대화방에 있는 오너 기기들의 답을 허락으로 듣는다.
    pub fn trust_owners(&mut self) -> Result<(), RoomError> {
        let Some(roster) = &self.talk else { return Ok(()) };
        self.owners.renew(&self.pairing.owner, roster);
        save_json(&*self.store, OWNERS, &self.owners)
    }

    /// 한 바퀴: 새 것이 올 때까지 최대 `wait_ms` 기다렸다가 받는다. 연결이 끊겼거나 등록 전이면 바로 돌아온다 — 부르는 쪽이 쉬었다 부른다.
    pub fn turn(&mut self, wait_ms: u32) -> Vec<Event> {
        let mut events = Vec::new();
        let standing = self.go(wait_ms, &mut events).unwrap_or_else(|err| {
            // 끊긴 것이 아니라 거절당했다: 등록이 풀렸는지 다음 바퀴에 다시 본다.
            self.registered &= passing(&err);
            Standing::Offline(reason(&err))
        });
        if self.standing.as_ref() != Some(&standing) {
            self.standing = Some(standing.clone());
            events.insert(0, Event::Standing(standing));
        }
        events
    }

    fn go(&mut self, wait_ms: u32, events: &mut Vec<Event>) -> Result<Standing, RoomError> {
        if !self.registered {
            if let Some(record) = self.rooms.unregistered()? {
                return Ok(Standing::Unregistered(record));
            }
            self.registered = true;
        }
        let now = (self.clock)();
        if self.restocked.is_none_or(|at| now.saturating_sub(at) > RESTOCK_MS) {
            self.rooms.restock(INVITES_READY)?;
            self.restocked = Some(now);
        }
        let sides = [(self.pairing.talk.as_str(), self.talk.is_some()), (self.pairing.control.as_str(), self.control.is_some())];
        let pick = |inside: bool| -> Vec<&str> { sides.iter().filter(|side| side.1 == inside).map(|side| side.0).collect() };
        let outside = pick(false);
        if !outside.is_empty() && self.rooms.enter(&outside)? > 0 {
            self.restocked = None;
        } else {
            self.rooms.wait(&pick(true), if outside.is_empty() { wait_ms } else { wait_ms.min(INVITE_WAIT_MS) })?;
        }
        // 릴레이는 한 번에 한 쪽만 준다. 끊겼다 이어졌으면 새 것이 없을 때까지 읽어야, 그 뒤에 오는 명령이 방금 보낸 것이다. 한도까지 읽고도
        // 남았으면 다음 바퀴에 잇는다.
        let late = self.contact.is_none_or(|at| (self.clock)().saturating_sub(at) > LATE_MS);
        for _ in 0..CATCH_UP_PAGES {
            let talk = self.hear_talk(events)?;
            let control = self.hear_control(late, events)?;
            if !late || !(talk || control) {
                self.contact = Some((self.clock)());
                break;
            }
        }
        Ok(self.where_we_are())
    }

    /// 들어가 있는 방이면 명단. 쫓겨났거나 멈춘 방은 `None`.
    fn members(&self, room: &str) -> Option<Vec<Member>> {
        let roster = self.rooms.works(room).then(|| self.rooms.roster(room).ok())??;
        roster.iter().any(|m| m.id == self.pairing.device).then_some(roster)
    }

    /// 새로 온 것과, 그것을 다 반영한 명단. 도중에 끊겨도 받은 데까지는 돌려준다.
    fn hear(&self, room: &str, roster: Option<Vec<Member>>) -> (Vec<Item>, Option<Vec<Member>>, Result<bool, RoomError>) {
        let polled = self.rooms.poll(room);
        let items = self.rooms.take(room);
        let same = roster.is_some() && self.rooms.works(room) && !items.iter().any(|i| matches!(i, Item::Joined | Item::Changed(_)));
        (items, if same { roster } else { self.members(room) }, polled)
    }

    fn hear_talk(&mut self, events: &mut Vec<Event>) -> Result<bool, RoomError> {
        let roster = self.talk.take();
        let (items, roster, polled) = self.hear(&self.pairing.talk, roster);
        self.talk = roster;
        let (mut trusted, mut noted) = (Default::default(), Ok(()));
        // 이 PC 가 방 밖에 있는 동안에는 적어 둔 것을 건드리지 않는다. 다시 들어왔을 때 열쇠가 그대로인 기기만 남는다.
        if let Some(roster) = &self.talk {
            let before = self.owners.clone();
            trusted = self.owners.follow(&self.pairing.owner, &items, roster);
            if self.owners != before {
                noted = save_json(&*self.store, OWNERS, &self.owners);
            }
        }
        // 온 차례 그대로 넘긴다: 우리 카드를 다른 글로 바꿔 놓은 뒤에 온 「승인」은 그 글을 보고 한 것이다.
        for item in items {
            let Item::Text { sender: device, text, stale } = item else { continue };
            if actor_of(&device) != self.pairing.owner {
                events.push(Event::Covered(cover(&text)));
                continue;
            }
            let word = word(&text);
            if word == Word::Stop {
                self.brake.press();
            }
            if word != Word::Other {
                events.push(Event::Owner { trusted: !stale && trusted.contains(&device), device, word });
            }
        }
        // 적어 두지 못했어도 받은 것은 다 넘긴 뒤에 알린다 — 그 가운데 「멈춰」가 있을 수 있다.
        noted.and(polled)
    }

    fn hear_control(&mut self, late: bool, events: &mut Vec<Event>) -> Result<bool, RoomError> {
        let roster = self.control.take();
        let (items, roster, polled) = self.hear(&self.pairing.control, roster);
        self.control = roster;
        if self.just_us() {
            for item in items {
                if let Item::Text { sender, text: body, stale: false } = item {
                    if sender == self.pairing.hands.device {
                        events.push(Event::Command { body, late });
                    }
                }
            }
        }
        polled
    }

    fn just_us(&self) -> bool {
        let hands = &self.pairing.hands;
        self.control.as_ref().is_some_and(|roster| only_us(roster, &self.pairing.device, &hands.device, &hands.fingerprint))
    }

    fn where_we_are(&self) -> Standing {
        match (&self.talk, &self.control) {
            (Some(talk), Some(_)) if self.just_us() => {
                let owners: Vec<String> = self.owners.devices().map(String::from).collect();
                let mine = talk.iter().map(|m| m.id.clone()).filter(|id| actor_of(id) == self.pairing.owner);
                Standing::Ready { unknown: mine.filter(|id| !owners.contains(id)).collect(), owners }
            }
            (Some(_), Some(_)) => Standing::Stranger,
            (talk, control) => Standing::Waiting { talk: talk.is_none(), control: control.is_none() },
        }
    }
}
