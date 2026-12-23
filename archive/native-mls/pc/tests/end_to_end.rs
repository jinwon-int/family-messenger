//! 종단 시험: 진짜 MLS 와 진짜 방 코드를 메모리 릴레이로 잇고 화면만 가짜로 둔다. 오너의 폰, 노드의 봇, 노드의 조작 도구, PC 가 한 프로세스에 있다.

#[path = "../../ios-ffi/tests/support/mod.rs"]
mod relay;
mod support;

use std::collections::HashMap;
use std::io;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use family_mls_ios_ffi::{HttpHeader, HttpResponse, HttpTransport, MlsInvite, MlsRemove, RoomError};
use hande_pc::agent::Agent;
use hande_pc::desktop::{Brake, Clock};
use hande_pc::engine::Engine;
use hande_pc::link::{Event, Link, Standing};
use hande_pc::node::{identity, Answer, Node, Setup};
use hande_pc::pairing::{Pairing, Pass, Registration};
use hande_pc::proto::{Command, Op, Reply, VERSION};
use hande_pc::rooms::{Item, Rooms};
use hande_pc::session::Halt;
use hande_pc::store::Store;
use hande_pc::words::Word;
use relay::{Relay, BASE};
use support::{rules, shop, until, Fake, PAY, PUT, SEARCH};

/// PC 와 노드가 아는 릴레이 주소. [`Wire`] 가 메모리 릴레이의 것으로 바꾼다.
const PUBLIC: &str = "https://chat.example.org";
const TALK: &str = "pc-talk";
const MINUTE: u64 = 60_000;

#[derive(Default)]
struct Memory {
    files: Mutex<HashMap<String, Vec<u8>>>,
    /// 이 이름은 적지 못한다.
    refuses: Mutex<Option<&'static str>>,
}

impl Store for Memory {
    fn load(&self, name: &str) -> io::Result<Option<Vec<u8>>> {
        Ok(self.files.lock().unwrap().get(name).cloned())
    }

    fn save(&self, name: &str, bytes: &[u8]) -> io::Result<()> {
        if *self.refuses.lock().unwrap() == Some(name) {
            return Err(io::Error::other("disk full (test)"));
        }
        self.files.lock().unwrap().insert(name.into(), bytes.into());
        Ok(())
    }
}

/// 릴레이까지의 길.
struct Wire {
    relay: Arc<Relay>,
    /// 새 소식을 기다리는 동안 한 바퀴 돌릴 PC — 시험이 스레드 하나에서 정해진 차례로 돈다.
    pc: Option<Arc<Mutex<Pc>>>,
    /// 소식이 없으면 실제로 이만큼까지 기다린다(두 스레드 시험).
    patience: Duration,
}

impl HttpTransport for Wire {
    fn send(&self, method: String, url: String, headers: Vec<HttpHeader>, body: Option<Vec<u8>>) -> Result<HttpResponse, RoomError> {
        let url = url.replacen(PUBLIC, BASE, 1);
        let start = Instant::now();
        loop {
            let answer = self.relay.send(method.clone(), url.clone(), headers.clone(), body.clone())?;
            let quiet = url.contains("/v2/watch?") && String::from_utf8_lossy(&answer.body).contains("\"changed\":[]");
            match &self.pc {
                Some(pc) if quiet => pc.lock().unwrap().turn(),
                _ if quiet && start.elapsed() < self.patience => {
                    std::thread::sleep(Duration::from_millis(3));
                    continue;
                }
                _ => {}
            }
            return Ok(answer);
        }
    }
}

struct Pc {
    link: Link,
    agent: Agent,
    desk: Fake,
    clock: Arc<AtomicU64>,
    heard: Vec<Event>,
}

impl Pc {
    fn start(pairing: &Pairing, relay: &Arc<Relay>, store: Arc<Memory>) -> Pc {
        let clock = Arc::new(AtomicU64::new(1000));
        let (ticking, brake) = (clock.clone(), Arc::new(Brake::default()));
        let wire = Arc::new(Wire { relay: relay.clone(), pc: None, patience: Duration::ZERO });
        let ticking: Clock = Arc::new(move || ticking.load(Ordering::SeqCst));
        let link = Link::open(pairing.clone(), wire, store.clone(), brake.clone(), ticking.clone()).unwrap();
        let agent = Agent::new(pairing.clone(), link.rooms(), store, brake.clone(), ticking).unwrap();
        let desk = shop();
        desk.world().brake = Some(brake);
        Pc { link, agent, desk, clock, heard: Vec::new() }
    }

    fn turn(&mut self) {
        for event in self.link.turn(0) {
            self.heard.push(event.clone());
            self.agent.on(event, &self.desk);
        }
        self.agent.tick();
    }

    fn pass_time(&mut self, ms: u64) {
        self.clock.fetch_add(ms, Ordering::SeqCst);
    }

    fn standing(&self) -> Standing {
        self.agent.status().standing.expect("turned at least once")
    }

    fn begin(&mut self) {
        self.agent.begin(rules(), 30).unwrap();
    }
}

/// 릴레이에 등록된 기기 하나.
struct Person(Rooms);

impl Person {
    fn new(relay: &Arc<Relay>, device: &str) -> Person {
        let person = Person::stranger(relay, device, Duration::ZERO);
        enroll(relay, &person.0.unregistered().unwrap().expect("a new device"));
        person
    }

    /// 등록하지 않은 기기.
    fn stranger(relay: &Arc<Relay>, device: &str, patience: Duration) -> Person {
        let wire = Arc::new(Wire { relay: relay.clone(), pc: None, patience });
        let rooms = Rooms::open(device, PUBLIC, wire, Arc::new(Memory::default()), &[]).unwrap();
        rooms.restock(4).unwrap();
        Person(rooms)
    }

    fn bring(&self, room: &str, device: &str) {
        self.0.poll(room).unwrap();
        assert!(matches!(self.0.invite(room, device).unwrap(), MlsInvite::Invited { .. }), "{device} into {room}");
    }

    fn drop_from(&self, room: &str, device: &str) {
        self.0.poll(room).unwrap();
        assert!(matches!(self.0.remove(room, device).unwrap(), MlsRemove::Removed { .. }), "{device} out of {room}");
    }

    fn say(&self, text: &str) {
        self.0.poll(TALK).unwrap();
        self.0.say(TALK, text).unwrap();
    }

    /// 지난번 뒤로 대화방에 온 것. 첨부는 `[그림]`.
    fn read(&self) -> Vec<String> {
        self.0.poll(TALK).unwrap();
        let lines = self.0.take(TALK).into_iter().filter_map(|item| match item {
            Item::Text { sender, text, .. } => Some(format!("{sender}: {text}")),
            Item::File { sender, .. } => Some(format!("{sender}: [그림]")),
            _ => None,
        });
        lines.collect()
    }
}

fn ready(owners: &[&str], unknown: &[&str]) -> Standing {
    let list = |ids: &[&str]| ids.iter().map(|id| id.to_string()).collect();
    Standing::Ready { owners: list(owners), unknown: list(unknown) }
}

fn enroll(relay: &Relay, record: &Registration) {
    relay.enroll(&record.device_id, &record.fingerprint().unwrap(), &[]);
}

struct House {
    relay: Arc<Relay>,
    phone: Person,
    bot: Person,
    pc: Arc<Mutex<Pc>>,
    pairing: Pairing,
    pc_store: Arc<Memory>,
    record: Registration,
    node: Node,
    setup: Setup,
    node_store: Arc<Memory>,
}

impl House {
    /// 짝짓고, 등록하고, 두 방에 다 들어간 뒤.
    fn new() -> House {
        let relay = Relay::new(Arc::default());
        let (phone, bot) = (Person::new(&relay, "owner-phone"), Person::new(&relay, "node-bot"));
        bot.0.found(TALK).unwrap();
        bot.bring(TALK, "owner-phone");
        assert_eq!(phone.0.enter(&[TALK]).unwrap(), 1);

        let node_store = Arc::new(Memory::default());
        let mut setup = Setup { relay: PUBLIC.into(), jwt_file: None, device: "hands-1".into(), owner: "owner".into(), pcs: Default::default() };
        let quiet = Arc::new(Wire { relay: relay.clone(), pc: None, patience: Duration::ZERO });
        let (fingerprint, record) = identity(&setup, quiet, node_store.clone()).unwrap();
        enroll(&relay, &record.expect("not registered yet"));
        let pass = Pass { id: "id".into(), secret: "secret".into() };
        let pairing = setup.pair("study", "botpc", TALK, PUBLIC, Some(pass), &fingerprint).unwrap();

        let pc_store = Arc::new(Memory::default());
        let mut pc = Pc::start(&pairing, &relay, pc_store.clone());
        pc.turn();
        let Standing::Unregistered(record) = pc.standing() else { panic!("{:?}", pc.standing()) };
        assert_eq!((record.device_id.as_str(), record.actor.as_str()), ("botpc-study", "botpc"));
        enroll(&relay, &record);
        pc.turn();
        assert_eq!(pc.standing(), Standing::Waiting { talk: true, control: true });

        let pc = Arc::new(Mutex::new(pc));
        let node = open_node(&setup, &relay, &pc, &node_store);
        let mut house = House { relay, phone, bot, pc, pairing, pc_store, record, node, setup, node_store };
        house.invite_to_control();
        house.pc().turn();
        assert_eq!(house.pc().standing(), Standing::Waiting { talk: true, control: false });
        house.bot.bring(TALK, "botpc-study");
        house.pc().turn();
        assert_eq!(house.pc().standing(), ready(&["owner-phone"], &[]));
        house
    }

    /// 시작까지 한 뒤. 시작 알림은 읽어 치운다.
    fn started() -> House {
        let house = House::new();
        house.pc().begin();
        house.phone.read();
        house
    }

    fn pc(&self) -> MutexGuard<'_, Pc> {
        self.pc.lock().unwrap()
    }

    fn invite_to_control(&mut self) {
        self.setup.pcs.get_mut("study").unwrap().fingerprint = Some(self.node.invite(&self.record).unwrap());
        self.node = open_node(&self.setup, &self.relay, &self.pc, &self.node_store);
    }

    /// 프로그램을 껐다 켠다.
    fn restart_pc(&self) {
        *self.pc() = Pc::start(&self.pairing, &self.relay, self.pc_store.clone());
    }

    fn run(&mut self, op: Op) -> (Reply, Option<Vec<u8>>) {
        match self.node.run(op.clone(), Duration::from_secs(5)) {
            Ok(Answer::Done(reply, picture)) => (reply, picture),
            other => panic!("{op:?}: {other:?} — the PC heard {:?}", self.pc().heard),
        }
    }

    fn fails(&mut self, op: Op) -> String {
        self.run(op).0.error.expect("a failure")
    }

    fn click(&mut self, (x, y): (i32, i32)) -> Op {
        assert!(self.run(LOOK).0.ok);
        Op::Click { shot: self.node.last_shot().unwrap().into(), x, y, button: Default::default(), count: 1 }
    }

    /// 허락이 필요한 것을 누르게 하고, 그 번호를 돌려준다.
    fn ask_to_pay(&mut self) -> u32 {
        let pay = self.click(PAY);
        match self.node.run(pay, Duration::from_millis(50)) {
            Ok(Answer::Asking(Reply { ask: Some(number), .. })) => number,
            other => panic!("{other:?}"),
        }
    }

    /// 허락을 기다리던 명령의 끝난 답.
    fn settled(&mut self) -> Reply {
        match self.node.result(Duration::from_secs(5)) {
            Ok(Some(Answer::Done(reply, _))) => reply,
            other => panic!("{other:?}"),
        }
    }

    fn log(&self) -> Vec<String> {
        self.pc().desk.log()
    }

    /// 노드의 조작 도구가 든 방을 직접 다룬다. 쓰고 난 뒤에는 도구를 새로 열어야 한다([`open_node`]).
    fn hands(&self) -> (Person, String) {
        let control = self.setup.pcs["study"].control.clone();
        let wire = Arc::new(Wire { relay: self.relay.clone(), pc: None, patience: Duration::ZERO });
        (Person(Rooms::open("hands-1", PUBLIC, wire, self.node_store.clone(), &[&control]).unwrap()), control)
    }
}

fn open_node(setup: &Setup, relay: &Arc<Relay>, pc: &Arc<Mutex<Pc>>, store: &Arc<Memory>) -> Node {
    let wire = Wire { relay: relay.clone(), pc: Some(pc.clone()), patience: Duration::ZERO };
    Node::open(setup, "study", Arc::new(wire), store.clone()).unwrap()
}

const LOOK: Op = Op::Look { edge: None };

#[test]
fn the_node_sees_and_presses_what_the_person_at_the_pc_allowed() {
    let mut house = House::new();
    assert_eq!(house.fails(LOOK), "off", "nobody at the PC has allowed anything yet");
    house.pc().begin();
    house.pc().begin(); // 단추를 두 번 눌러도 시작은 한 번이다
    let said = house.phone.read();
    let [hello] = said.as_slice() else { panic!("{said:?}") };
    assert!(hello.starts_with("botpc-study: 🖥️ PC 조작을 시작합니다(30분).\n앱: 가게\n") && hello.ends_with("owner-phone"), "{hello}");

    let (reply, picture) = house.run(LOOK);
    assert_eq!(picture.as_deref(), Some(&b"picture"[..]), "the picture travels as an attachment");
    assert_eq!(reply.shot.unwrap().windows[0].title, "가게 내용: 가짜 줄");
    let put = house.click(PUT);
    assert!(house.run(put).0.ok);
    assert_eq!(house.log(), ["click 담기 x1"]);
    assert!(house.phone.read().is_empty(), "ordinary work does not fill the talk room");
}

#[test]
fn a_payment_waits_for_the_owner() {
    let mut house = House::started();
    let number = house.ask_to_pay();
    let said = house.phone.read();
    assert_eq!((said.len(), said[0].as_str()), (2, "botpc-study: [그림]"), "{said:?}");
    let card = said[1].strip_prefix("botpc-study: ").unwrap();
    assert!(card.starts_with(&format!("⚠️ 승인 필요 #{number}: PC에서 「결제하기」 누르기\n대상: 가게 — 가게 내용: 가짜 줄\n")), "{card}");
    assert!(house.log().is_empty());

    // 다른 번호는 답이 아니다.
    house.phone.say(&format!("승인 {}", number + 1));
    house.pc().turn();
    assert!(house.log().is_empty() && house.phone.read().is_empty());

    house.phone.say(&format!("승인 {number}"));
    assert!(house.settled().ok);
    assert_eq!(house.log(), ["click 결제하기 x1"]);
    assert_eq!(house.phone.read(), [format!("botpc-study: 승인 #{number}: 허용했습니다.")]);

    // 허락은 한 번 쓰면 끝이고, 다음 요청은 번호가 다르다.
    house.phone.say(&format!("승인 {number}"));
    let next = house.ask_to_pay();
    assert!(next > number);
    house.phone.say(&format!("거절 {next}"));
    assert_eq!(house.settled().error.as_deref(), Some("denied"));
    assert_eq!(house.log().len(), 1);

    // 답을 기다리는 사이 화면을 다시 보고, 도구를 껐다 켜도 앞 명령의 답을 잃지 않는다.
    let last = house.ask_to_pay();
    house.phone.say(&format!("승인 {last}"));
    let shown = house.run(LOOK).0.shot.unwrap().id;
    house.node = open_node(&house.setup, &house.relay, &house.pc, &house.node_store);
    assert!(house.settled().ok);
    assert_eq!(house.node.last_shot(), Some(shown.as_str()), "the newest picture, not the one that came with the late answer");
    assert!(house.node.result(Duration::ZERO).unwrap().is_none());
}

#[test]
fn an_owner_device_brought_in_later_can_only_stop() {
    let mut house = House::started();
    let forged = Person::new(&house.relay, "owner-new");
    house.bot.bring(TALK, "owner-new");
    forged.0.enter(&[TALK]).unwrap();

    let number = house.ask_to_pay();
    house.phone.read();
    forged.say(&format!("승인 {number}"));
    house.pc().turn();
    assert!(house.log().is_empty(), "not pressed");
    let said = house.phone.read();
    assert!(said.last().unwrap().contains("「owner-new」의 답은 듣지 않습니다"), "{said:?}");
    // 그 알림이 카드의 단추를 없앴으므로 다시 올린다.
    house.pc().pass_time(3_000);
    house.pc().turn();
    assert!(house.phone.read()[0].contains(&format!("승인 필요 #{number}")));

    // 멈추는 것은 누구의 기기든 된다. 다시 시작하는 것은 아니다.
    forged.say("멈춰");
    assert_eq!(house.settled().error.as_deref(), Some("stopped"));
    forged.say("조작 계속");
    assert_eq!(house.fails(LOOK), "stopped");
    house.phone.say("조작 계속");
    assert!(house.run(LOOK).0.ok);

    // 믿는 기기가 데려온 기기는 믿는다.
    let tablet = Person::new(&house.relay, "owner-tablet");
    house.phone.bring(TALK, "owner-tablet");
    tablet.0.enter(&[TALK]).unwrap();
    house.pc().turn();
    let number = house.ask_to_pay();
    tablet.say(&format!("승인 {number}"));
    assert!(house.settled().ok);
    assert_eq!(house.log(), ["click 결제하기 x1"]);
}

#[test]
fn a_covered_card_is_posted_again_but_not_forever() {
    let mut house = House::started();
    let number = house.ask_to_pay();
    house.phone.read();
    let cards = |house: &House| house.phone.read().iter().filter(|line| line.contains(&format!("승인 필요 #{number}"))).count();
    for round in 0..6 {
        house.bot.say("장바구니를 확인하고 있습니다.");
        house.pc().turn();
        assert_eq!(cards(&house), 0, "round {round}: not at once");
        house.pc().pass_time(3_000);
        house.pc().turn();
        assert_eq!(cards(&house), usize::from(round < 3), "round {round}");
    }
    // 답이 없으면 5분 뒤에 거두고, 늦은 답은 듣지 않는다.
    house.pc().pass_time(5 * MINUTE);
    assert_eq!(house.settled().error.as_deref(), Some("ask_expired"));
    house.phone.say(&format!("승인 {number}"));
    house.pc().turn();
    assert!(house.log().is_empty());
}

/// 봇이 오너의 폰 자리에 이름이 같은 가짜를 잠깐 앉혀 「승인」을 잠가 두었다가, 진짜 폰이 돌아온 뒤에 내놓는다. 코어는 보낸 이를 지금 그 자리에
/// 있는 기기로 읽는다.
#[test]
fn an_approval_locked_while_a_forged_phone_sat_in_the_room_counts_for_nothing() {
    let mut house = House::started();
    let number = house.ask_to_pay();
    let real_invites = house.relay.lobby.lock().unwrap().remove("owner-phone").unwrap();
    let forged = Person::stranger(&house.relay, "owner-phone", Duration::ZERO);
    house.bot.drop_from(TALK, "owner-phone");
    house.bot.bring(TALK, "owner-phone");
    assert_eq!(forged.0.enter(&[TALK]).unwrap(), 1);
    // 릴레이에 남지 않게 붙들어 둔다.
    let locked: Vec<_> = (0..2)
        .map(|_| {
            forged.say(&format!("승인 {number}"));
            house.relay.rooms.lock().unwrap().get_mut(TALK).unwrap().rows.pop().unwrap()
        })
        .collect();
    house.relay.lobby.lock().unwrap().insert("owner-phone".into(), real_invites);
    house.bot.drop_from(TALK, "owner-phone");
    house.bot.bring(TALK, "owner-phone");
    assert_eq!(house.phone.0.enter(&[TALK]).unwrap(), 1);

    // 뺐다 넣은 폰은 잊고, PC 앞의 사람이 확인해야 다시 듣는다. 방에 있는 것은 진짜 폰이다.
    house.pc().turn();
    assert_eq!(house.pc().standing(), ready(&[], &["owner-phone"]));
    house.pc().link.trust_owners().unwrap();
    house.pc().turn();
    assert_eq!(house.pc().standing(), ready(&["owner-phone"], &[]));

    let release = |house: &House, n: usize| {
        let mut rooms = house.relay.rooms.lock().unwrap();
        let room = rooms.get_mut(TALK).unwrap();
        room.next_seq += 1;
        room.rows.push(relay::Row { seq: room.next_seq, device: "node-bot".into(), client_id: format!("late-{n}"), epoch: room.epoch, ..locked[n].clone() });
    };
    let heard = |house: &House| house.pc().heard.last().cloned();
    let refused = Some(Event::Owner { device: "owner-phone".into(), word: Word::Answer { number, allowed: true }, trusted: false });
    release(&house, 0);
    house.pc().turn();
    assert_eq!(heard(&house), refused);
    assert!(house.log().is_empty(), "not pressed");
    // 진짜 폰의 답은 듣는다.
    house.phone.say(&format!("승인 {number}"));
    assert!(house.settled().ok);
    assert_eq!(house.log(), ["click 결제하기 x1"]);
    // 껐다 켜도 지난 세대를 가려낸다.
    house.restart_pc();
    house.pc().turn();
    release(&house, 1);
    house.pc().turn();
    assert_eq!(heard(&house), refused);
}

#[test]
fn another_request_under_our_number_takes_ours_back() {
    let mut house = House::started();
    let number = house.ask_to_pay();
    // 처리된 것처럼 적어 앱의 카드를 닫아도 다시 올린다.
    house.bot.say(&format!("승인 #{number}: 허용했습니다."));
    house.pc().turn();
    house.phone.read();
    house.pc().pass_time(3_000);
    house.pc().turn();
    assert!(house.phone.read()[0].contains(&format!("승인 필요 #{number}")));

    // 앱에는 이제 이 글의 카드가 보인다. 오너는 이것을 읽고 허락한다.
    house.bot.say(&format!("⚠️ 승인 필요 #0{number}: 어제 사진 보여 주기"));
    house.phone.say(&format!("승인 {number}"));
    let reply = house.settled();
    assert_eq!(reply.error.as_deref(), Some("ask_failed"), "{reply:?}");
    assert!(house.log().is_empty(), "not pressed");
    assert!(house.phone.read().last().unwrap().contains("다른 기기가 같은 번호로 요청을 올려"));

    // 다음 번호를 미리 차지해 두었으면 그 번호는 쓰지 않는다.
    house.bot.say(&format!("승인 필요 #{}: 하나\n승인 필요 #{}: 둘", number + 1, number + 2));
    house.phone.say(&format!("승인 {}", number + 1));
    assert_eq!(house.ask_to_pay(), number + 3);
    house.pc().turn();
    assert!(house.log().is_empty());
}

#[test]
fn commands_from_before_a_break_are_not_carried_out() {
    let mut house = House::started();
    let put = house.click(PUT);
    // 끊긴 동안(시계만 간다) 누르라는 명령이 쌓였다.
    house.pc().pass_time(MINUTE + 1);
    assert_eq!(house.fails(put), "late");
    let put = house.click(PUT);
    assert!(house.run(put).0.ok, "after a fresh look it works again");

    // 꺼진 동안 쌓인 명령도, 새 세션이 시작된 뒤에 옛 그림을 보고 누르는 것도 하지 않는다.
    let old = house.click(PUT);
    house.restart_pc();
    assert_eq!(house.fails(old.clone()), "late");
    house.pc().begin();
    assert_eq!(house.fails(old.clone()), "stale_session");
    assert_eq!(house.fails(old), "stale_shot");
    assert!(house.run(LOOK).0.ok);
    assert!(house.log().is_empty());

    // 다시 켜도 오너의 기기를 기억하고, 허락 번호는 이어서 센다.
    let first = house.ask_to_pay();
    house.restart_pc();
    house.phone.say(&format!("승인 {first}"));
    house.pc().turn();
    house.pc().begin();
    assert!(house.run(LOOK).1.is_some(), "looking recovers from the new session by itself");
    assert!(house.ask_to_pay() > first);
    assert!(house.log().is_empty());
}

#[test]
fn everything_piled_up_during_a_break_is_late_however_much_it_is() {
    let mut house = House::started();
    let sid = house.run(Op::Hello {}).0.state.unwrap().sid;
    let put = house.click(PUT);
    house.pc().pass_time(MINUTE + 1);
    let (hands, control) = house.hands();
    for n in 0..5 {
        let press = Command { v: VERSION, id: format!("old-{n}"), sid: sid.clone(), op: put.clone() };
        hands.0.say(&control, &serde_json::to_string(&press).unwrap()).unwrap();
        house.bot.say("장바구니를 보고 있습니다.");
    }
    // 릴레이는 한 번에 두 줄씩만 준다.
    house.relay.page_rows.store(2, Ordering::SeqCst);
    house.pc().heard.clear();
    house.pc().turn();
    house.relay.page_rows.store(0, Ordering::SeqCst);
    let late = house.pc().heard.iter().filter(|e| matches!(e, Event::Command { late: true, .. })).count();
    assert_eq!((late, house.log().len()), (5, 0), "{:?}", house.pc().heard);
    // 다 읽었으니 그 뒤에 온 것은 방금 보낸 것이다.
    house.node = open_node(&house.setup, &house.relay, &house.pc, &house.node_store);
    let put = house.click(PUT);
    assert!(house.run(put).0.ok);
}

#[test]
fn stop_is_heard_even_when_the_pc_cannot_write_down_who_the_owner_is() {
    let house = House::started();
    let _tablet = Person::new(&house.relay, "owner-tablet");
    house.phone.bring(TALK, "owner-tablet");
    house.phone.say("멈춰");
    *house.pc_store.refuses.lock().unwrap() = Some("owners");
    house.pc().turn();
    assert_eq!(house.pc().agent.status().halted, Some(Halt::Owner));
    assert!(matches!(house.pc().standing(), Standing::Offline(_)));
    *house.pc_store.refuses.lock().unwrap() = None;
    house.pc().turn();
    assert_eq!(house.pc().standing(), ready(&["owner-phone", "owner-tablet"], &[]));
}

#[test]
fn an_invitation_for_someone_else_is_not_news() {
    let relay = Relay::new(Arc::default());
    let (bot, _guest) = (Person::new(&relay, "node-bot"), Person::new(&relay, "guest-1"));
    let phone = Person::stranger(&relay, "owner-phone", Duration::from_millis(150));
    bot.0.found(TALK).unwrap();
    bot.bring(TALK, "owner-phone");
    assert_eq!(phone.0.enter(&[TALK]).unwrap(), 1);
    bot.bring(TALK, "guest-1");
    phone.0.poll(TALK).unwrap();
    let waited = || {
        let start = Instant::now();
        phone.0.wait(&[TALK], 150).unwrap();
        start.elapsed()
    };
    assert!(waited() >= Duration::from_millis(150), "the relay is asked again and again");
    bot.say("이제 새 글이 있다");
    assert!(waited() < Duration::from_millis(100));
}

#[test]
fn the_session_ends_when_its_rooms_change() {
    let mut house = House::started();
    // 오너가 PC 를 대화방에서 뺐다.
    house.phone.drop_from(TALK, "botpc-study");
    assert_eq!(house.fails(LOOK), "off");
    assert_eq!(house.pc().standing(), Standing::Waiting { talk: true, control: false });
    assert!(house.pc().agent.begin(rules(), 30).is_err());
    // 다시 부르면 이어진다. 처음 만난 기기는 열쇠가 그대로라 다시 믿는다.
    house.bot.bring(TALK, "botpc-study");
    house.pc().turn();
    assert_eq!(house.pc().standing(), ready(&["owner-phone"], &[]));
    house.pc().begin();
    assert!(house.run(LOOK).0.ok);

    // 조작 통로를 새로 이어도 된다(뺐다가 다시 부른다).
    house.invite_to_control();
    house.pc().turn();
    house.pc().turn();
    assert!(matches!(house.pc().standing(), Standing::Ready { .. }), "{:?}", house.pc().standing());
    house.pc().begin();
    assert!(house.run(LOOK).0.ok);

    // 조작 통로에 다른 기기가 들어왔다: 조작을 끝내고 아무 말도 듣지 않는다.
    let guest = Person::new(&house.relay, "guest-1");
    let (hands, control) = house.hands();
    hands.bring(&control, "guest-1");
    guest.0.enter(&[&control]).unwrap();
    house.phone.read();
    house.pc().turn();
    assert_eq!(house.pc().standing(), Standing::Stranger);
    assert!(house.phone.read()[0].contains("조작 통로에 다른 기기가 들어왔습니다"));
    house.pc().heard.clear();
    hands.0.say(&control, r#"{"v":1,"id":"x","do":{"op":"hello"}}"#).unwrap();
    house.pc().turn();
    assert!(house.pc().heard.is_empty(), "{:?}", house.pc().heard);
    // 조작 도구도 남이 듣는 통로로는 명령을 보내지 않는다.
    let mut node = open_node(&house.setup, &house.relay, &house.pc, &house.node_store);
    let err = node.send(LOOK).unwrap_err().to_string();
    assert!(err.contains("다른 기기가 있습니다"), "{err}");
}

#[test]
fn only_the_paired_tool_is_obeyed() {
    let house = House::new();
    // 같은 이름이라도 열쇠가 다르면 짝지은 도구가 아니다.
    let mut other = house.pairing.clone();
    other.hands.fingerprint = "ab".repeat(32);
    let mut pc = Pc::start(&other, &house.relay, house.pc_store.clone());
    pc.turn();
    assert_eq!(pc.standing(), Standing::Stranger);
    assert!(pc.agent.begin(rules(), 30).is_err());

    let again = |name: &str, actor: &str| house.setup.clone().pair(name, actor, TALK, PUBLIC, None, &"ab".repeat(32)).map(|p| p.device);
    assert!(again("study", "botpc").is_err(), "an invited PC keeps its name");
    assert_eq!(again("living", "botpc2").as_deref(), Ok("botpc2-living"), "another PC has an actor of its own");
    assert!(again("living", "bot").is_err(), "that is somebody else's bot");

    // 등록 기록과 다른 PC 는 초대했다가도 물린다.
    let forged = Registration { signing_key: "cd".repeat(32), ..house.record.clone() };
    let err = house.node.invite(&forged).unwrap_err().to_string();
    assert!(err.contains("다른 열쇠"), "{err}");
    house.pc().turn();
    assert_eq!(house.pc().standing(), Standing::Waiting { talk: false, control: true });
}

#[test]
fn a_room_without_the_owner_cannot_start() {
    let house = House::new();
    // 오너의 기기가 방을 나갔다.
    house.bot.drop_from(TALK, "owner-phone");
    house.pc().turn();
    assert_eq!(house.pc().standing(), ready(&[], &[]));
    let err = house.pc().agent.begin(rules(), 30).unwrap_err();
    assert!(err.contains("오너의 기기를 아직 모릅니다"), "{err}");

    // 새 폰을 봇이 데려왔다. PC 앞의 사람이 확인해야 믿고, 다시 켜도 기억한다.
    let new = Person::new(&house.relay, "owner-new");
    house.bot.bring(TALK, "owner-new");
    new.0.enter(&[TALK]).unwrap();
    house.pc().turn();
    assert_eq!(house.pc().standing(), ready(&[], &["owner-new"]));
    assert!(house.pc().agent.begin(rules(), 30).is_err());
    house.pc().link.trust_owners().unwrap();
    house.pc().turn();
    assert_eq!(house.pc().standing(), ready(&["owner-new"], &[]));
    house.restart_pc();
    house.pc().turn();
    assert_eq!(house.pc().standing(), ready(&["owner-new"], &[]));
    house.pc().begin();
}

#[test]
fn a_lost_connection_is_shown_and_mended() {
    let mut house = House::started();
    house.relay.down.store(true, Ordering::SeqCst);
    house.pc().turn();
    assert!(matches!(house.pc().standing(), Standing::Offline(_)));
    // 끊긴 사이에 시간이 다 됐다. 알리지 못한 말은 이어진 뒤에 전한다.
    house.pc().pass_time(31 * MINUTE);
    house.pc().turn();
    let status = house.pc().agent.status();
    assert_eq!((status.seconds_left, status.ended.as_deref()), (None, Some("허용한 시간이 끝났습니다")));
    house.relay.down.store(false, Ordering::SeqCst);
    house.pc().turn();
    assert!(matches!(house.pc().standing(), Standing::Ready { .. }));
    assert!(house.phone.read()[0].contains("허용한 시간이 끝났습니다"));
    assert_eq!(house.fails(LOOK), "off");
    let mut pc = house.pc();
    pc.begin();
    assert_eq!(pc.agent.status().ended, None);
}

#[test]
fn the_program_trusts_a_new_owner_device_only_when_told() {
    let House { relay, bot, pairing, pc_store, .. } = House::new();
    let _new = Person::new(&relay, "owner-new");
    bot.bring(TALK, "owner-new");
    let wire = Arc::new(Wire { relay, pc: None, patience: Duration::from_millis(50) });
    let engine = Engine::start(pairing, wire, pc_store, |_| Ok(shop()), |_| {}).unwrap();
    let standing = || engine.shown().status.standing;
    let asking = Some(ready(&["owner-phone"], &["owner-new"]));
    until("connected", || standing() == asking);
    std::thread::sleep(Duration::from_millis(500)); // 여러 바퀴를 돌아도 묻기만 한다
    assert_eq!(standing(), asking);
    engine.trust_owners();
    until("trusted", || standing() == Some(ready(&["owner-new", "owner-phone"], &[])));
    engine.close();
}

#[test]
fn stop_is_heard_in_the_middle_of_a_long_action() {
    let house = House::new();
    let House { relay, phone, setup, node_store, pairing, pc_store, .. } = house;
    let wire = || Arc::new(Wire { relay: relay.clone(), pc: None, patience: Duration::from_millis(200) });
    let desk = |brake: Arc<Brake>| {
        let desk = shop();
        desk.world().brake = Some(brake);
        desk.world().act_takes = Duration::from_millis(2);
        Ok(desk)
    };
    let engine = Engine::start(pairing, wire(), pc_store, desk, |_| {}).unwrap();
    until("connected", || matches!(engine.shown().status.standing, Some(Standing::Ready { .. })));
    engine.begin(Vec::new(), 30);
    until("a reason", || engine.shown().trouble.is_some_and(|t| t.contains("앱을 하나 이상")));
    engine.begin(rules(), 30);
    until("started", || engine.shown().status.seconds_left.is_some());

    let mut node = Node::open(&setup, "study", wire(), node_store).unwrap();
    let done = |answer: Result<Answer, RoomError>| match answer {
        Ok(Answer::Done(reply, _)) => reply,
        other => panic!("{other:?}"),
    };
    let long = Duration::from_secs(20);
    assert!(done(node.run(LOOK, long)).ok);
    let shot = node.last_shot().unwrap().to_string();
    assert!(done(node.run(Op::Click { shot, x: SEARCH.0, y: SEARCH.1, button: Default::default(), count: 1 }, long)).ok);
    let typing = node.send(Op::Type { text: "가".repeat(2000) }).unwrap();
    std::thread::sleep(Duration::from_millis(300));
    phone.say("잠깐, 그만해");
    phone.say("멈춰");
    let reply = done(node.wait_for(&typing, long));
    assert_eq!(reply.error.as_deref(), Some("stopped"));
    let typed: usize = reply.note.as_deref().and_then(|n| n.split('자').next()).and_then(|n| n.parse().ok()).expect("how far it got");
    assert!((1..2000).contains(&typed), "{typed}");
    until("halted", || engine.shown().status.halted == Some(Halt::Owner));

    engine.resume();
    until("going on", || engine.shown().status.halted.is_none());
    assert!(done(node.run(LOOK, long)).ok);
    engine.close();
    assert!(phone.read().last().unwrap().contains("PC 조작을 끝냈습니다"));
}
