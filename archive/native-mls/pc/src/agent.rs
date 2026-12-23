//! 두 방과 세션을 잇는다: 명령을 세션에 넘기고, 물어볼 것은 대화방에 카드로 올리고, 답을 받아 이어서 한다. 화면을 만지는 스레드에서 돈다.

use std::collections::BTreeSet;
use std::sync::Arc;
use std::time::{Duration, Instant};

use family_mls_ios_ffi::RoomError;
use native_mls_host::file_v2::new_client_id;

use crate::desktop::{Brake, Clock, Desktop, Picture};
use crate::link::{Event, Standing};
use crate::pairing::Pairing;
use crate::policy::{AppRule, Mode};
use crate::proto::{Command, ImageRef, Op, Reply, State};
use crate::rooms::{passing, reason, Rooms};
use crate::session::{Dropped, Halt, Question, Session, Step};
use crate::store::{load_json, save_json, Store};
use crate::words::{answered, card, Cover, Word};

/// 가려진 카드를 다시 올리는 간격과 한도. 노드의 봇이 글을 이어 쓰는 동안 카드로 방을 채우지 않는다.
const CARD_GAP_MS: u64 = 3_000;
const CARD_SHOWS: u32 = 4;
/// 다시 보내 보는 한도: 방금까지 이어져 있었을 때와, 이미 끊긴 것을 알 때.
const RESEND: Duration = Duration::from_secs(30);
const RESEND_OFFLINE: Duration = Duration::from_secs(3);
const NEXT_ASK: &str = "next-ask";

/// 화면에 보일 지금 상태.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Status {
    pub standing: Option<Standing>,
    /// 조작 중이면 남은 초.
    pub seconds_left: Option<u64>,
    pub halted: Option<Halt>,
    /// 오너의 허락을 기다리는 일.
    pub asking: Option<String>,
    /// 지난 조작이 끝난 까닭.
    pub ended: Option<String>,
}

struct Card {
    number: u32,
    what: String,
    text: String,
    shown: u32,
    last: u64,
    covered: bool,
}

pub struct Agent {
    pairing: Pairing,
    rooms: Arc<Rooms>,
    store: Arc<dyn Store>,
    brake: Arc<Brake>,
    clock: Clock,
    standing: Option<Standing>,
    session: Option<Session>,
    ended: Option<String>,
    card: Option<Card>,
    next_ask: u32,
    /// 다른 기기가 제 요청에 쓴 번호. 오너가 그것을 보고 한 허락이 우리 요청에 걸리지 않게 쓰지 않는다.
    taken: BTreeSet<u32>,
    /// 끊겨서 대화방에 알리지 못한 마지막 말. 다시 이어지면 알린다.
    unsent: Option<String>,
}

impl Agent {
    pub fn new(pairing: Pairing, rooms: Arc<Rooms>, store: Arc<dyn Store>, brake: Arc<Brake>, clock: Clock) -> Result<Agent, RoomError> {
        // 처음 번호는 아무 데서나 시작한다: 봇이 쓰는 작은 번호와 겹치지 않게. 다시 켤 때 건너뛰는 폭도 짐작할 수 없게 해, 꺼진 사이에 다음
        // 번호로 미리 올려 둔 다른 요청과 겹치지 않게 한다.
        let any = |below: u32| u32::from_str_radix(&random_id()[..6], 16).unwrap_or(0) % below;
        let next_ask = load_json::<u32>(&*store, NEXT_ASK)?.map_or_else(|| 1000 + any(8000), |next| next.saturating_add(any(100)));
        Ok(Agent {
            pairing, rooms, store, brake, clock, standing: None, session: None, ended: None, card: None, next_ask, taken: BTreeSet::new(),
            unsent: None,
        })
    }

    pub fn status(&self) -> Status {
        Status {
            standing: self.standing.clone(),
            seconds_left: self.session.as_ref().map(Session::seconds_left),
            halted: self.session.as_ref().and_then(Session::halted),
            asking: self.card.as_ref().map(|c| c.what.clone()),
            ended: self.ended.clone(),
        }
    }

    // ---- PC 앞의 사람이 시킨 것 ----

    /// 고른 앱을 `minutes` 분 동안 조작하게 한다. 하지 못하면 까닭을 돌려준다. 이미 조작 중이면 그대로 둔다.
    pub fn begin(&mut self, rules: Vec<AppRule>, minutes: u32) -> Result<(), String> {
        let owners = match &self.standing {
            Some(Standing::Ready { owners, .. }) => owners.join(", "),
            _ => return Err("아직 대화방과 조작 통로에 이어지지 않았습니다".into()),
        };
        if owners.is_empty() {
            return Err("허락해 줄 오너의 기기를 아직 모릅니다. 대화방에 오너의 기기가 들어온 뒤 이 창에서 확인해 주세요".into());
        }
        if self.session.is_some() {
            return Ok(()); // 단추를 두 번 눌렀다
        }
        let session = Session::new(random_id(), rules, u64::from(minutes) * 60_000, self.clock.clone(), &[&self.pairing.relay]);
        let apps: Vec<String> = session.rules().iter().map(|r| if r.mode == Mode::View { format!("{}(보기만)", r.label) } else { r.label.clone() }).collect();
        if apps.is_empty() {
            return Err("허용할 앱을 하나 이상 골라 주세요".into());
        }
        // 오너에게 알리지 못하면 시작하지 않는다.
        self.say(&format!(
            "🖥️ PC 조작을 시작합니다({minutes}분).\n앱: {}\n멈추려면 이 방에 「멈춰」라고 써 주세요. 허락은 이 기기의 답만 듣습니다: {owners}",
            apps.join(", ")
        ))
        .map_err(|err| format!("대화방에 알리지 못해 시작하지 않았습니다: {}", reason(&err)))?;
        (self.session, self.ended) = (Some(session), None);
        Ok(())
    }

    pub fn halt(&mut self, by: Halt) {
        self.brake.handled();
        let Some(session) = &mut self.session else { return };
        let before = session.halted();
        let dropped = session.halt(by);
        let after = session.halted();
        self.card = None;
        if after != before {
            self.tell(match after {
                Some(Halt::Here) => "⏸️ PC 앞에서 멈췄습니다. PC 앞에서만 다시 시작할 수 있습니다.",
                _ => "⏸️ 멈췄습니다. 이어서 하려면 「조작 계속」이라고 써 주세요.",
            });
        }
        if let Some(dropped) = dropped {
            self.reply(dropped.reply, None);
        }
    }

    pub fn resume(&mut self, by: Halt) {
        let Some(session) = self.session.as_mut().filter(|s| s.halted().is_some()) else { return };
        let text = if session.resume(by) { "▶️ 이어서 합니다." } else { "PC 앞에서 멈춘 것이라 PC 앞에서만 다시 시작할 수 있습니다." };
        self.tell(text);
    }

    pub fn end(&mut self, why: &str) {
        self.brake.handled();
        let Some(mut session) = self.session.take() else { return };
        (self.card, self.ended) = (None, Some(why.to_string()));
        self.tell(&format!("⏹️ PC 조작을 끝냈습니다: {why}"));
        if let Some(dropped) = session.withdraw("off", "조작을 끝냈습니다") {
            self.reply(dropped.reply, None);
        }
    }

    // ---- 방에서 온 것 ----

    pub fn on(&mut self, event: Event, desk: &dyn Desktop) {
        match event {
            Event::Command { body, late } => self.command(&body, late, desk),
            Event::Owner { word: Word::Stop, .. } => self.halt(Halt::Owner),
            Event::Owner { device, word, trusted } => self.owner(&device, word, trusted, desk),
            Event::Covered(cover) => self.covered(cover),
            Event::Standing(standing) => {
                // 대화방이 없으면 물을 수도 멈출 수도 없고, 통로에 다른 기기가 있으면 그림을 보낼 수 없다.
                match &standing {
                    Standing::Waiting { .. } => self.end("이 PC가 방에서 빠졌습니다"),
                    Standing::Stranger => self.end("조작 통로에 다른 기기가 들어왔습니다"),
                    Standing::Unregistered(_) => self.end("이 PC의 등록이 풀렸습니다"),
                    Standing::Offline(_) | Standing::Ready { .. } => {}
                }
                self.standing = Some(standing);
                if let Some(text) = self.unsent.take_if(|_| matches!(self.standing, Some(Standing::Ready { .. }))) {
                    self.tell(&text);
                }
            }
        }
    }

    /// 시간이 지나 생기는 일. 자주 부른다.
    pub fn tick(&mut self) {
        let Some(session) = &mut self.session else { return };
        if session.expired() {
            return self.end("허용한 시간이 끝났습니다");
        }
        if let Some(dropped) = session.tick() {
            self.dropped(dropped);
        }
        let now = (self.clock)();
        if let Some(card) = self.card.as_mut().filter(|c| c.covered && c.shown < CARD_SHOWS && now >= c.last + CARD_GAP_MS) {
            (card.covered, card.shown, card.last) = (false, card.shown + 1, now);
            let text = card.text.clone();
            self.tell(&text);
        }
    }

    /// 앱에 그려진 우리 카드가 다른 기기의 글 때문에 달라졌다.
    fn covered(&mut self, cover: Cover) {
        let ours = self.card.as_ref().map(|card| card.number);
        match cover {
            Cover::Replaces(numbers) => {
                // 이제 이 번호의 「승인」은 우리 요청이 아니라 그 글을 보고 한 것일 수 있다.
                let swapped = ours.is_some_and(|n| numbers.contains(&n));
                // 이미 지난 번호는 다시 쓰지 않으니 적어 둘 것도 없다.
                self.taken.extend(numbers.into_iter().filter(|n| *n >= self.next_ask));
                let dropped = self.session.as_mut().filter(|_| swapped).and_then(|s| s.withdraw("ask_failed", "다른 기기가 같은 번호로 요청을 올려 거뒀습니다"));
                dropped.into_iter().for_each(|d| self.dropped(d));
            }
            Cover::Settles(number) if ours != Some(number) => {}
            Cover::Settles(_) | Cover::All => {
                if let Some(card) = &mut self.card {
                    card.covered = true;
                }
            }
        }
    }

    fn command(&mut self, body: &str, late: bool, desk: &dyn Desktop) {
        let Ok(cmd) = serde_json::from_str::<Command>(body) else {
            let value = serde_json::from_str::<serde_json::Value>(body).unwrap_or_default();
            if let Some(id) = value["id"].as_str() {
                self.reply(Reply::failed(id, "bad_command", "모르는 명령입니다"), None);
            }
            return;
        };
        let hello = cmd.op == Op::Hello {};
        let Some(session) = self.session.as_mut().filter(|_| hello || !late) else {
            let reply = match (hello, late) {
                (true, _) => Reply { state: Some(State { phase: "off".into(), sid: None, seconds_left: 0, apps: Vec::new() }), ..Reply::done(&cmd.id) },
                (false, true) => Reply::failed(&cmd.id, "late", "연결이 끊긴 사이에 온 명령이라 하지 않았습니다. look 으로 다시 보세요"),
                (false, false) => Reply::failed(&cmd.id, "off", "조작을 허용하지 않았습니다. PC 앞에서 시작해야 합니다"),
            };
            return self.reply(reply, None);
        };
        while self.taken.contains(&self.next_ask) {
            self.next_ask = self.next_ask.wrapping_add(1).max(1);
        }
        match session.run(&cmd, desk, self.next_ask) {
            Step::Done(reply, picture) => self.reply(reply, picture),
            Step::Ask(question) => self.ask(question),
            Step::Canceled(dropped, reply) => {
                self.dropped(dropped);
                self.reply(reply, None);
            }
        }
    }

    /// 누를 자리의 그림과 카드를 대화방에 올리고, 노드에는 기다린다고 알린다.
    fn ask(&mut self, question: Question) {
        let number = question.number;
        // 번호를 먼저 적어 둔다: 다시 켠 뒤에 옛 「승인」이 새 요청에 걸리지 않게.
        self.next_ask = number.wrapping_add(1).max(1);
        let saved = save_json(&*self.store, NEXT_ASK, &self.next_ask);
        let pictured = question.picture.as_ref().is_some_and(|p| self.upload(&self.pairing.talk, p, &format!("요청 {number}")).is_ok());
        let text = card(&question, pictured);
        if let Err(err) = saved.and_then(|()| self.say(&text)) {
            let dropped = self.session.as_mut().and_then(|s| s.withdraw("ask_failed", &format!("허락을 물어보지 못했습니다: {err}")));
            return dropped.into_iter().for_each(|d| self.reply(d.reply, None));
        }
        self.reply(Reply { ask: Some(number), ..Reply::failed(&question.re, "asking", format!("오너에게 물었습니다: {}", question.what)) }, None);
        self.card = Some(Card { number, what: question.what, text, shown: 1, last: (self.clock)(), covered: false });
    }

    fn owner(&mut self, device: &str, word: Word, trusted: bool, desk: &dyn Desktop) {
        let Some(session) = &mut self.session else { return };
        let ours = match word {
            Word::Answer { number, .. } => self.card.as_ref().is_some_and(|c| c.number == number),
            Word::Resume => session.halted().is_some(),
            Word::Stop | Word::Other => false,
        };
        if !ours {
            return;
        }
        if !trusted {
            // 이 알림이 카드를 가리므로 다시 올린다.
            if let Some(card) = &mut self.card {
                card.covered = true;
            }
            return self.tell(&format!("「{device}」의 답은 듣지 않습니다. 시작할 때 알린 기기에서 답해 주세요."));
        }
        match word {
            Word::Answer { number, allowed } => {
                self.card = None;
                self.tell(&answered(number, allowed));
                let Some((reply, picture)) = self.session.as_mut().and_then(|s| s.answer(number, allowed, desk)) else { return };
                if allowed && !reply.ok {
                    self.tell(&format!("허락은 받았지만 하지 않았습니다: {}", reply.note.as_deref().unwrap_or("까닭을 알 수 없습니다")));
                }
                self.reply(reply, picture);
            }
            _ => self.resume(Halt::Owner),
        }
    }

    /// 답을 받지 못하고 거둔 요청을 양쪽에 알린다.
    fn dropped(&mut self, dropped: Dropped) {
        self.card = None;
        self.tell(&format!("요청 #{}: {}.", dropped.number, dropped.reply.note.as_deref().unwrap_or("거뒀습니다")));
        self.reply(dropped.reply, None);
    }

    // ---- 보내기 ----

    fn say(&self, text: &str) -> Result<(), RoomError> {
        self.resend(|| self.rooms.say(&self.pairing.talk, text))
    }

    /// 알리지 못해도 할 일은 이어 간다.
    fn tell(&mut self, text: &str) {
        self.unsent = self.say(text).is_err().then(|| text.to_string());
    }

    fn upload(&self, room: &str, picture: &Picture, name: &str) -> Result<String, RoomError> {
        let extension = if picture.mime == "image/png" { "png" } else { "jpg" };
        self.resend(|| self.rooms.send_file(room, picture.bytes.clone(), picture.mime, &format!("{name}.{extension}")))
    }

    /// 노드에 답한다. 그림을 먼저 올리고 답이 그것을 가리킨다.
    fn reply(&self, mut reply: Reply, picture: Option<Picture>) {
        if let (Some(shot), Some(picture)) = (&mut reply.shot, picture) {
            match self.upload(&self.pairing.control, &picture, "screen") {
                Ok(blob) => shot.image = Some(ImageRef { blob, mime: picture.mime.into() }),
                Err(err) => reply.note = Some(format!("했지만 그림을 보내지 못했습니다: {err}")),
            }
        }
        if let Ok(text) = serde_json::to_string(&reply) {
            let _ = self.resend(|| self.rooms.say(&self.pairing.control, &text));
        }
    }

    /// 잠깐 끊긴 것이면 조금씩 쉬며 다시 보낸다.
    fn resend<T>(&self, send: impl Fn() -> Result<T, RoomError>) -> Result<T, RoomError> {
        let limit = if matches!(self.standing, Some(Standing::Offline(_))) { RESEND_OFFLINE } else { RESEND };
        let start = Instant::now();
        let mut pause = Duration::from_millis(500);
        loop {
            match send() {
                Err(err) if passing(&err) && start.elapsed() < limit => std::thread::sleep(pause),
                result => return result,
            }
            pause = (pause * 2).min(Duration::from_secs(5));
        }
    }
}

/// 짐작할 수 없는 새 이름.
pub(crate) fn random_id() -> String {
    new_client_id().trim_start_matches("file-v2-").to_string()
}
