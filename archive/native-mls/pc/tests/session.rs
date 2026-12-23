//! 세션 규칙 시험: 무엇이 보이고, 무엇이 눌리고, 무엇을 묻고, 언제 멈추는가. 가짜 화면이라 어디서나 돈다.

mod support;

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::Duration;

use hande_pc::desktop::{Body, MouseButton, Picture};
use hande_pc::geometry::{Rect, MARK, MASK};
use hande_pc::policy::{AppRule, Danger, Element, Kind, Mode};
use hande_pc::proto::{Command, Op, Reply, Shot, VERSION};
use hande_pc::session::{Dropped, Halt, Question, Session, Step, ASK_TTL_MS};
use support::{app, part, Fake};

const SHOP: &str = r"C:\Apps\shop.exe";
const CHAT: &str = r"C:\Apps\chat.exe";
const DIARY: &str = r"C:\Apps\diary.exe";
const PHOTOS: &str = r"C:\Apps\photos.exe";
const HOUR: u64 = 60 * 60 * 1000;

const BLUE: [u8; 4] = [200, 0, 0, 255];
const RED: [u8; 4] = [0, 0, 200, 255];
const GREEN: [u8; 4] = [0, 200, 0, 255];

/// 왼쪽에 허용한 가게(1), 오른쪽 아래에 허용하지 않은 일기장(2)이 겹쳐 있다. 사진첩(3)은 보기만, 대화 앱(4)은 허용했지만 닫혀 있다.
struct Bench {
    desk: Fake,
    session: Session,
    commands: u32,
    next: u32,
    clock: Arc<AtomicU64>,
}

impl Bench {
    fn new() -> Bench {
        let desk = Fake::default();
        {
            let mut w = desk.world();
            let mut shop = app(1, SHOP, "가게", Rect::new(0, 0, 400, 300), BLUE);
            shop.parts = vec![
                (Rect::new(10, 10, 90, 40), part("담기", Kind::Button)),
                (Rect::new(100, 10, 190, 40), part("결제하기", Kind::Button)),
                (Rect::new(10, 60, 390, 90), part("검색", Kind::Edit)),
                (Rect::new(10, 100, 390, 130), Element { password: true, ..part("비밀번호", Kind::Edit) }),
            ];
            w.apps = vec![app(2, DIARY, "비밀 일기", Rect::new(300, 200, 700, 500), RED), shop];
            w.front = Some(1);
        }
        let rule = |label: &str, path: &str, mode| AppRule { label: label.into(), path: path.into(), mode };
        let rules = vec![rule("가게", SHOP, Mode::Use), rule("사진첩", PHOTOS, Mode::View), rule("대화", CHAT, Mode::Use)];
        let clock = Arc::new(AtomicU64::new(1000));
        let ticking = clock.clone();
        let session = Session::new("s1".into(), rules, HOUR, Arc::new(move || ticking.load(Ordering::SeqCst)), &["https://chat.example.org/"]);
        Bench { desk, session, commands: 0, next: 5, clock }
    }

    fn pass_time(&self, ms: u64) {
        self.clock.fetch_add(ms, Ordering::SeqCst);
    }

    fn run(&mut self, op: Op) -> Step {
        self.commands += 1;
        let cmd = Command { v: VERSION, id: format!("c{}", self.commands), sid: Some("s1".into()), op };
        let step = self.session.run(&cmd, &self.desk, self.next);
        if let Step::Ask(q) = &step {
            self.next = q.number + 1;
        }
        step
    }

    fn ok(&mut self, op: Op) -> Shot {
        match self.run(op.clone()) {
            Step::Done(reply, Some(_)) if reply.ok => reply.shot.expect("a picture"),
            other => panic!("{op:?}: {other:?}"),
        }
    }

    fn fails(&mut self, op: Op) -> String {
        match self.run(op.clone()) {
            Step::Done(Reply { ok: false, error: Some(code), .. }, None) => code,
            other => panic!("{op:?}: {other:?}"),
        }
    }

    fn asks(&mut self, op: Op) -> Question {
        match self.run(op.clone()) {
            Step::Ask(q) => q,
            other => panic!("{op:?}: {other:?}"),
        }
    }

    fn answer(&mut self, number: u32, allowed: bool) -> Option<(Reply, Option<Picture>)> {
        self.session.answer(number, allowed, &self.desk)
    }

    /// 허락한 뒤의 결과 코드(`None` = 했다).
    fn approve(&mut self, number: u32) -> Option<String> {
        let (reply, picture) = self.answer(number, true).expect("the pending question");
        assert_eq!(reply.ok, picture.is_some());
        reply.error
    }

    /// 새로 보고 그 자리를 누르는 명령.
    fn click(&mut self, x: i32, y: i32) -> Op {
        let shot = self.ok(Op::Look { edge: None }).id;
        Op::Click { shot, x, y, button: Default::default(), count: 1 }
    }

    fn log(&self) -> Vec<String> {
        self.desk.log()
    }
}

const PUT: (i32, i32) = (50, 25);
const PAY: (i32, i32) = (150, 25);
const SEARCH: (i32, i32) = (200, 75);
const SECRET: (i32, i32) = (200, 115);

fn typed(text: &str) -> Op {
    Op::Type { text: text.into() }
}

fn keys(keys: &str) -> Op {
    Op::Key { keys: keys.into() }
}

// ---- 보기 ----

#[test]
fn only_the_visible_part_of_allowed_windows_leaves_the_pc() {
    let mut b = Bench::new();
    let shot = b.ok(Op::Look { edge: None });
    assert_eq!((shot.windows.len(), shot.hidden_windows), (1, 1));
    assert_eq!((shot.windows[0].app.as_str(), shot.windows[0].title.as_str(), shot.windows[0].front), ("가게", "가게", true));
    assert!(!format!("{shot:?}").contains("일기"), "a hidden window is only counted: {shot:?}");
    assert_eq!(b.desk.sent_pixel(50, 50), BLUE);
    assert_eq!(b.desk.sent_pixel(350, 250), MASK, "where the diary covers the shop");
    assert_eq!(b.desk.sent_pixel(600, 400), MASK, "the diary itself");
    assert_eq!(b.desk.sent_pixel(790, 10), MASK, "the desktop");
}

#[test]
fn a_window_that_moves_while_the_picture_is_taken_stays_hidden() {
    let mut b = Bench::new();
    // 배치를 읽은 바로 뒤, 찍는 순간 일기장이 왼쪽 위로 옮겨 왔다.
    b.desk.world().on_capture = Some(Box::new(|w| w.app(2).window.area = Rect::new(0, 0, 200, 200)));
    b.ok(Op::Look { edge: None });
    let sent = b.desk.world().sent.clone().unwrap();
    assert!(!sent.data.chunks_exact(4).any(|p| p == RED), "not one pixel of the diary");
    assert_eq!(b.desk.sent_pixel(250, 50), BLUE, "the rest of the shop still shows");
}

#[test]
fn a_window_that_just_closed_leaves_no_trace() {
    let mut b = Bench::new();
    // 일기장이 목록에서 막 빠졌지만 화면에는 아직 사라지는 모습이 남아 있다.
    b.desk.world().on_sleep = Some(Box::new(|w| {
        w.app(1).color = RED;
        w.apps.retain(|a| a.window.id != 2);
    }));
    b.ok(Op::Look { edge: None });
    assert_eq!(b.desk.sent_pixel(350, 250), MASK, "where the diary was a moment ago");
}

#[test]
fn a_title_that_turns_private_while_the_picture_is_taken_hides_it() {
    let mut b = Bench::new();
    b.desk.world().on_capture = Some(Box::new(|w| w.app(1).window.title = "비밀번호 관리자".into()));
    b.ok(Op::Look { edge: None });
    assert_eq!(b.desk.sent_pixel(50, 50), MASK);
}

#[test]
fn a_see_through_window_shows_only_over_what_may_be_seen() {
    let mut b = Bench::new();
    {
        let mut w = b.desk.world();
        // 가게와 일기장 위에 걸친, 뒤가 비치는 대화 창.
        let mut chat = app(4, CHAT, "대화", Rect::new(100, 150, 600, 250), GREEN);
        chat.window.body = Body::Clear;
        w.apps.insert(0, chat);
    }
    b.ok(Op::Look { edge: None });
    assert_eq!(b.desk.sent_pixel(150, 200), GREEN, "over the shop");
    assert_eq!(b.desk.sent_pixel(500, 220), MASK, "the diary would shine through");
    // 허용하지 않은 앱의 비치는 창은 가린다.
    b.desk.world().app(4).window.path = DIARY.into();
    b.ok(Op::Look { edge: None });
    assert_eq!(b.desk.sent_pixel(150, 200), MASK);
}

#[test]
fn a_private_title_hides_even_an_allowed_app() {
    let mut b = Bench::new();
    b.desk.world().app(1).window.title = "비밀번호 관리자".into();
    let shot = b.ok(Op::Look { edge: None });
    assert_eq!((shot.windows.len(), shot.hidden_windows), (0, 2));
    assert_eq!(b.desk.sent_pixel(50, 50), MASK);
    let op = Op::Click { shot: shot.id, x: PUT.0, y: PUT.1, button: Default::default(), count: 1 };
    assert_eq!(b.fails(op), "app_not_allowed");
}

// 이 PC 의 브라우저에 오너로 로그인해 둔 한데가 있으면, 그것을 누르는 쪽은 오너인 척 허락하고 말할 수 있다.

#[test]
fn our_own_chat_is_hidden_and_never_touched() {
    let mut b = Bench::new();
    let press = b.click(PUT.0, PUT.1);
    b.desk.world().app(1).window.title = "한데 - Chrome".into();
    b.desk.world().focus = Some(part("메시지", Kind::Edit));
    for op in [press, typed("승인 5"), keys("enter"), Op::Focus { window: 1 }] {
        assert_eq!(b.fails(op.clone()), "app_not_allowed", "{op:?}");
    }
    assert_eq!(b.ok(Op::Look { edge: None }).hidden_windows, 2);
    assert_eq!(b.desk.sent_pixel(50, 50), MASK);
    assert!(b.log().is_empty());
}

#[test]
fn our_own_chat_beside_another_page_is_never_touched() {
    let mut b = Bench::new();
    let on = |sites: &[&str], name: &str, kind| Element { sites: sites.iter().map(|s| s.to_string()).collect(), ..part(name, kind) };
    let ours = ["chat.example.org"];
    {
        // 창 하나에 두 페이지: 제목은 왼쪽 페이지의 것이라 창은 보인다.
        let mut w = b.desk.world();
        w.app(1).window.title = "오늘의 소식 - Chrome".into();
        w.app(1).parts = vec![
            (Rect::new(10, 10, 90, 40), on(&["news.example.com"], "더 보기", Kind::Button)),
            (Rect::new(100, 10, 190, 40), on(&ours, "보내기", Kind::Button)),
            (Rect::new(200, 10, 290, 40), on(&["inner.example.com", ours[0]], "펼치기", Kind::Button)),
        ];
    }
    let shot = b.ok(Op::Look { edge: None }).id;
    let at = |x: i32, button| Op::Click { shot: shot.clone(), x, y: 25, button, count: 1 };
    for op in [
        at(150, MouseButton::Left),
        at(150, MouseButton::Right),
        at(250, MouseButton::Left),
        Op::Drag { shot: shot.clone(), x: 50, y: 25, to_x: 150, to_y: 25 },
        Op::Drag { shot: shot.clone(), x: 150, y: 25, to_x: 50, to_y: 25 },
    ] {
        assert_eq!(b.fails(op.clone()), "hande_itself", "{op:?}");
    }
    b.desk.world().focus = Some(on(&ours, "메시지", Kind::Edit));
    for op in [typed("승인 5"), keys("enter"), keys("tab")] {
        assert_eq!(b.fails(op.clone()), "hande_itself", "{op:?}");
    }
    assert!(b.log().is_empty());
    b.ok(at(50, MouseButton::Left));
    assert_eq!(b.log(), ["click 더 보기 x1"], "the page beside it works as usual");
}

#[test]
fn coordinates_follow_the_scaled_picture() {
    let mut b = Bench::new();
    let shot = b.ok(Op::Look { edge: Some(400) });
    assert_eq!((shot.width, shot.height), (400, 300));
    assert_eq!(shot.windows[0].area, [0, 0, 200, 150]);
    b.ok(Op::Click { shot: shot.id, x: PUT.0 / 2, y: PUT.1 / 2, button: Default::default(), count: 1 });
    assert_eq!(b.log(), ["click 담기 x1"]);
}

// ---- 누르기 ----

#[test]
fn a_plain_button_is_pressed_and_answered_with_a_new_picture() {
    let mut b = Bench::new();
    let op = b.click(PUT.0, PUT.1);
    let shot = b.ok(op.clone());
    assert_eq!((shot.id.as_str(), b.log()), ("2", vec!["click 담기 x1".to_string()]));
    assert_eq!(b.fails(op), "stale_shot", "coordinates belong to the picture they were picked on");
}

#[test]
fn covered_foreign_and_own_windows_are_not_pressed() {
    let mut b = Bench::new();
    let foreign = b.click(600, 400);
    assert_eq!(b.fails(foreign), "app_not_allowed");
    let bare = b.click(790, 10);
    assert_eq!(b.fails(bare), "app_not_allowed", "the desktop");
    let op = b.click(PUT.0, PUT.1);
    b.desk.world().apps.insert(0, app(9, DIARY, "알림", Rect::new(0, 0, 200, 60), GREEN));
    assert_eq!(b.fails(op.clone()), "screen_changed", "something slid over it after the picture");
    let mut w = b.desk.world();
    w.app(9).window.own = true;
    drop(w);
    assert_eq!(b.fails(op), "own_window", "our own stop button is not for the AI to press");
    assert!(b.log().is_empty());
}

#[test]
fn a_window_that_appears_while_reading_the_button_stops_the_press() {
    let mut b = Bench::new();
    let op = b.click(PUT.0, PUT.1);
    b.desk.world().on_read = Some(Box::new(|w| w.apps.insert(0, app(9, DIARY, "알림", Rect::new(0, 0, 200, 60), GREEN))));
    assert_eq!(b.fails(op), "screen_changed");
    assert!(b.log().is_empty());
}

#[test]
fn a_view_only_app_is_seen_but_not_touched() {
    let mut b = Bench::new();
    b.desk.world().apps.push(app(3, PHOTOS, "가족사진", Rect::new(0, 300, 300, 600), GREEN));
    let shot = b.ok(Op::Look { edge: None });
    assert_eq!(shot.windows.len(), 2);
    assert_eq!(b.desk.sent_pixel(100, 400), GREEN);
    let op = b.click(100, 400);
    assert_eq!(b.fails(op), "view_only_app");
}

#[test]
fn someone_at_the_pc_comes_first() {
    let mut b = Bench::new();
    let op = b.click(PUT.0, PUT.1);
    b.desk.world().idle = Some(Duration::from_secs(3));
    assert_eq!(b.fails(op.clone()), "user_active");
    assert_eq!(b.fails(typed("우유")), "user_active");
    b.ok(Op::Look { edge: None }); // 보는 것은 된다
    b.desk.world().idle = Some(Duration::from_secs(11));
    let op = b.click(PUT.0, PUT.1);
    b.ok(op);
}

#[test]
fn dragging_into_another_app_asks() {
    let mut b = Bench::new();
    b.desk.world().apps.push(app(4, CHAT, "엄마", Rect::new(0, 300, 300, 600), GREEN));
    b.desk.world().app(1).parts.push((Rect::new(10, 140, 90, 170), part("사진 1", Kind::Link)));
    let shot = b.ok(Op::Look { edge: None }).id;
    let shot = b.ok(Op::Drag { shot, x: 50, y: 150, to_x: 250, to_y: 150 }).id;
    let q = b.asks(Op::Drag { shot, x: 50, y: 150, to_x: 100, to_y: 400 });
    assert_eq!((q.what.as_str(), q.danger), ("「사진 1」 끌어다 놓기", Danger::Send));
    b.desk.world().apps.retain(|a| a.window.id != 4);
    assert_eq!(b.approve(q.number).as_deref(), Some("screen_changed"), "the place to drop it is gone");
    assert_eq!(b.log().iter().filter(|l| l.starts_with("drag")).count(), 1);
}

#[test]
fn a_drag_on_the_spot_is_a_click_in_disguise() {
    let mut b = Bench::new();
    let shot = b.ok(Op::Look { edge: None }).id;
    let q = b.asks(Op::Drag { shot, x: PAY.0, y: PAY.1, to_x: PAY.0 + 1, to_y: PAY.1 });
    assert_eq!(q.danger, Danger::Pay);
    // 놓을 자리에 있던 것이 바뀌었다.
    b.answer(q.number, false).unwrap();
    b.desk.world().app(1).parts.push((Rect::new(10, 140, 90, 170), part("사진 1", Kind::Link)));
    b.desk.world().app(1).parts.push((Rect::new(200, 140, 290, 170), part("보낼 사진 등록", Kind::Link)));
    let shot = b.ok(Op::Look { edge: None }).id;
    let q = b.asks(Op::Drag { shot, x: 50, y: 150, to_x: 250, to_y: 150 });
    b.desk.world().app(1).parts.last_mut().unwrap().1.name = "모두 등록".into();
    assert_eq!(b.approve(q.number).as_deref(), Some("screen_changed"));
    assert!(b.log().is_empty());
}

#[test]
fn the_last_look_is_right_before_the_press() {
    type Change = fn(&mut support::World);
    let cases: [(&str, Change); 4] = [
        ("stopped", |w| w.interrupted = true),
        ("user_active", |w| w.idle = Some(Duration::from_millis(10))),
        ("screen_changed", |w| w.apps.insert(0, app(9, DIARY, "알림", Rect::new(0, 0, 200, 60), GREEN))),
        ("expired", |_| {}),
    ];
    for (code, change) in cases {
        let mut b = Bench::new();
        let op = b.click(PUT.0, PUT.1);
        let clock = b.clock.clone();
        b.desk.world().before_press = Some(Box::new(move |w| {
            change(w);
            if code == "expired" {
                clock.fetch_add(HOUR, Ordering::SeqCst);
            }
        }));
        assert_eq!(b.fails(op), code);
        assert!(b.log().is_empty(), "{code}");
    }
}

#[test]
fn a_button_is_judged_by_what_it_says_under_the_mouse() {
    let mut b = Bench::new();
    let op = b.click(PUT.0, PUT.1);
    b.desk.world().on_hover = Some(Box::new(|w| w.app(1).parts[0].1.name = "바로 구매".into()));
    assert_eq!(b.asks(op).danger, Danger::Pay);
}

// ---- 허락 ----

#[test]
fn a_risky_button_waits_for_the_owner() {
    let mut b = Bench::new();
    let op = b.click(PAY.0, PAY.1);
    let q = b.asks(op);
    assert_eq!((q.number, q.re.as_str(), q.app.as_str(), q.title.as_str()), (5, "c2", "가게", "가게"));
    assert_eq!((q.what.as_str(), q.danger), ("「결제하기」 누르기", Danger::Pay));
    assert_eq!(b.fails(typed("x")), "waiting_approval", "nothing else is done meanwhile");
    b.ok(Op::Look { edge: None }); // 보는 것은 된다
    assert!(b.answer(4, true).is_none(), "an old number answers nothing");
    assert!(b.log().is_empty());
    assert_eq!(b.approve(5), None);
    assert_eq!(b.log(), ["click 결제하기 x1"]);
    assert!(b.answer(5, true).is_none(), "one approval, one press");
}

#[test]
fn a_question_shows_the_spot_and_nothing_more() {
    let mut b = Bench::new();
    let op = b.click(PAY.0, PAY.1);
    let q = b.asks(op);
    let picture = q.picture.expect("the spot to be pressed");
    assert_eq!((picture.width, picture.height), (800, 500));
    assert_eq!(b.desk.sent_pixel(150, 25), BLUE, "what is inside the ring");
    assert_eq!(b.desk.sent_pixel(150 + 23, 25), MARK);
    assert_eq!(b.desk.sent_pixel(350, 250), MASK, "the diary stays out of this picture too");
    b.answer(q.number, false).unwrap();

    b.desk.world().focus = Some(part("결제하기", Kind::Button));
    let q = b.asks(keys("enter"));
    let picture = q.picture.expect("the window the key goes to");
    assert_eq!((picture.width, picture.height), (400, 300));
}

#[test]
fn denied_late_and_withdrawn_requests_do_nothing() {
    let mut b = Bench::new();
    let op = b.click(PAY.0, PAY.1);
    let q = b.asks(op);
    let (reply, _) = b.answer(q.number, false).unwrap();
    assert_eq!((reply.re.as_str(), reply.error.as_deref()), ("c2", Some("denied")));

    let op = b.click(PAY.0, PAY.1);
    let q = b.asks(op);
    assert!(b.session.tick().is_none());
    b.pass_time(ASK_TTL_MS);
    let Some(Dropped { number, reply }) = b.session.tick() else { panic!("it should have run out") };
    assert_eq!((number, reply.error.as_deref()), (q.number, Some("ask_expired")));
    assert!(b.answer(q.number, true).is_none());

    let op = b.click(PAY.0, PAY.1);
    let q = b.asks(op);
    match b.run(Op::Cancel {}) {
        Step::Canceled(Dropped { number, reply }, own) => {
            assert_eq!((number, reply.re.as_str(), reply.error.as_deref()), (q.number, q.re.as_str(), Some("canceled")));
            assert!(own.ok);
        }
        other => panic!("{other:?}"),
    }
    assert!(matches!(b.run(Op::Cancel {}), Step::Done(Reply { ok: true, .. }, None)), "nothing left to withdraw");
    assert!(b.log().is_empty());
}

#[test]
fn an_approval_is_for_what_was_asked() {
    let mut b = Bench::new();
    let op = b.click(PAY.0, PAY.1);
    let q = b.asks(op);
    b.desk.world().app(1).parts[1].1.name = "정기 결제 시작".into();
    assert_eq!(b.approve(q.number).as_deref(), Some("screen_changed"), "another button stands there now");

    b.desk.world().app(1).parts[1].1.name = "결제하기".into();
    let op = b.click(PAY.0, PAY.1);
    let q = b.asks(op);
    b.desk.world().app(1).window.title = "비밀번호 확인".into();
    assert_eq!(b.approve(q.number).as_deref(), Some("screen_changed"), "the window turned private");
    assert!(!b.log().iter().any(|l| l.starts_with("click")));
}

#[test]
fn an_approval_does_not_carry_over_to_another_page() {
    type Change = fn(&mut support::World);
    let cases: [(&str, bool, Change); 6] = [
        ("another product in the title", false, |w| w.app(1).window.title = "금 열 돈".into()),
        ("another picture around the button", false, |w| w.app(1).color = GREEN),
        ("another address", false, |w| w.app(1).parts[1].1.page = "https://shop.example.com/2".into()),
        ("a new message arrived elsewhere", true, |w| w.app(1).window.title = "(3) 가게".into()),
        ("an advertisement moved", true, |w| w.apps.insert(0, app(8, SHOP, "가게", Rect::new(0, 200, 60, 260), GREEN))),
        ("nothing", true, |_| {}),
    ];
    for (what, pressed, change) in cases {
        let mut b = Bench::new();
        // 돈이 나가는 단추는 더 촘촘히 견준다(아래).
        b.desk.world().app(1).parts[1].1.name = "보내기".into();
        b.desk.world().app(1).parts[1].1.page = "https://shop.example.com/1".into();
        let op = b.click(PAY.0, PAY.1);
        let q = b.asks(op);
        change(&mut b.desk.world());
        assert_eq!(b.approve(q.number).is_none(), pressed, "{what}");
        assert_eq!(!b.log().is_empty(), pressed, "{what}");
    }
}

#[test]
fn a_payment_approved_for_one_price_is_not_made_for_another() {
    let mut b = Bench::new();
    let digit = |x: i32| (Rect::new(x, 60, x + 2, 72), GREEN);
    b.desk.world().ink = vec![digit(200)];
    let op = b.click(PAY.0, PAY.1);
    let q = b.asks(op);
    b.desk.world().ink = vec![digit(205)];
    assert_eq!(b.approve(q.number).as_deref(), Some("screen_changed"), "one digit of the price is another");

    // 가린 자리와 같은 회색으로 쓴 글자도 글자다.
    let op = b.click(PAY.0, PAY.1);
    let q = b.asks(op);
    b.desk.world().ink.push((Rect::new(230, 60, 232, 72), [0x80, 0x80, 0x80, 0xff]));
    assert_eq!(b.approve(q.number).as_deref(), Some("screen_changed"), "a grey digit is a digit");
    b.desk.world().ink.pop();

    // 묻기 전부터 돌던 시계는 계속 돌아도 된다.
    b.desk.world().on_sleep = None;
    let op = b.click(PAY.0, PAY.1);
    b.desk.world().on_sleep = Some(Box::new(move |w| w.ink = vec![digit(205), digit(300)]));
    b.desk.world().ink = vec![digit(205)];
    let q = b.asks(op);
    b.desk.world().ink = vec![digit(205), digit(300)];
    assert_eq!(b.approve(q.number), None);
}

#[test]
fn the_owner_reads_all_that_would_be_sent() {
    let mut b = Bench::new();
    b.desk.world().app(1).window.title = "채팅".into();
    let message = |value: &str| Element { value: Some(value.into()), ..part("메시지", Kind::Edit) };
    b.desk.world().focus = Some(message(""));
    let long = format!("{}\n그리고 계좌는 1234 입니다\n", "안녕하세요 ".repeat(30));
    let q = b.asks(typed(&long));
    assert!(q.what.contains("모두") && !q.what.contains("계좌"), "{}", q.what);
    assert!(q.content.unwrap().ends_with("⏎ 그리고 계좌는 1234 입니다"));
    b.answer(q.number, false).unwrap();
    // 미리 쳐 두고 Enter 만 따로 눌러도 칸에 든 글이 보인다. 그 뒤에 글이 바뀌면 보내지 않는다.
    b.desk.world().focus = Some(message("돈 좀 보내 줘"));
    let q = b.asks(keys("enter"));
    assert_eq!(q.content.as_deref(), Some("돈 좀 보내 줘"));
    b.desk.world().focus = Some(message("돈 좀 많이 보내 줘"));
    assert_eq!(b.approve(q.number).as_deref(), Some("screen_changed"));
    assert!(b.log().is_empty());
}

#[test]
fn approving_on_this_very_pc_works() {
    let mut b = Bench::new();
    let op = b.click(PAY.0, PAY.1);
    let q = b.asks(op);
    // 오너가 같은 PC 의 브라우저(허용하지 않은 창)를 앞에 띄워 방금 눌렀다.
    {
        let mut w = b.desk.world();
        w.apps.insert(0, app(9, DIARY, "한데", Rect::new(0, 0, 800, 600), GREEN));
        w.front = Some(9);
        w.idle = Some(Duration::ZERO);
    }
    assert_eq!(b.approve(q.number), None);
    assert_eq!(b.log(), ["focus 1", "click 결제하기 x1"], "it waited for the hands to leave, then went back to the shop");
    assert!(b.desk.world().slept >= Duration::from_secs(2));
}

#[test]
fn an_approval_does_not_fight_over_the_mouse() {
    let mut b = Bench::new();
    let op = b.click(PAY.0, PAY.1);
    let q = b.asks(op);
    b.desk.world().keeps_moving = true;
    assert_eq!(b.approve(q.number).as_deref(), Some("user_active"));
    assert!(b.log().is_empty());
}

// ---- 치기 ----

#[test]
fn text_goes_into_the_chosen_field_only() {
    let mut b = Bench::new();
    assert_eq!(b.asks(typed("우유")).danger, Danger::Unnamed, "no field chosen yet");
    b.run(Op::Cancel {});
    let op = b.click(SEARCH.0, SEARCH.1);
    b.ok(op);
    b.ok(typed("우유 2개\r\n"));
    assert_eq!(b.log(), ["click 검색 x1", "text 우유 2개\n"]);
    let op = b.click(SECRET.0, SECRET.1);
    b.ok(op);
    assert_eq!(b.fails(typed("hunter2")), "password_field");
    assert_eq!(b.fails(typed(&"가".repeat(2001))), "bad_command");
    assert_eq!(b.fails(typed("a\u{8}")), "bad_command", "control characters are keys in disguise");
    assert_eq!(b.fails(typed("a\tb")), "bad_command", "a tab moves on to another field");
}

#[test]
fn a_tab_inside_the_text_is_not_typed() {
    let mut b = Bench::new();
    b.desk.world().focus = Some(part("검색", Kind::Edit));
    assert_eq!(b.fails(typed("우유\t결제")), "bad_command");
    assert!(b.log().is_empty());
}

#[test]
fn typing_stops_when_the_page_moves_on_to_another_field() {
    let field = |name: &str, left: i32| Element { area: Some(Rect::new(left, 0, left + 50, 20)), ..part(name, Kind::Edit) };
    for (next, typed_in) in [(field("카드 번호", 60), 4), (Element { password: true, ..field("카드 번호", 0) }, 4), (part("보내기", Kind::Button), 4)] {
        let mut b = Bench::new();
        b.desk.world().focus = Some(field("카드 번호", 0));
        b.desk.world().after_act = Some((typed_in, Box::new(move |w| w.focus = Some(next))));
        assert_eq!(b.fails(typed("1234567812345678")), "screen_changed");
        assert_eq!(b.log(), ["text 1234"]);
    }
}

#[test]
fn an_address_is_judged_whole_before_it_opens() {
    let mut b = Bench::new();
    let chrome = r"C:\Apps\chrome.exe";
    let rules = vec![AppRule { label: "크롬".into(), path: chrome.into(), mode: Mode::Use }];
    b.session = Session::new("s1".into(), rules, HOUR, Arc::new(|| 0), &[]);
    b.desk.world().app(1).window.path = chrome.into();
    let bar = |value: &str| Some(Element { value: Some(value.into()), ..part("주소창 및 검색창", Kind::Edit) });
    // 나누어 친 주소.
    b.desk.world().focus = bar("javascript");
    assert_eq!(b.fails(typed(":alert(1)\n")), "blocked_address");
    assert_eq!(b.log(), ["text :alert(1)"], "typed but not opened");
    b.desk.world().focus = bar("chrome://settings");
    assert_eq!(b.fails(keys("enter")), "blocked_address");
    b.desk.world().focus = bar("");
    b.ok(typed("example.com\n"));
}

#[test]
fn keys_wait_for_a_window_that_is_still_opening() {
    let mut b = Bench::new();
    // 저장 창이 뜨는 사이: 앞에 나온 창이 없거나, 아직 목록에 없는 창이다.
    for front in [None, Some(77)] {
        b.desk.world().front = front;
        assert_eq!(b.fails(Op::Type { text: "이름.txt".into() }), "screen_changed", "{front:?}");
    }
    assert!(b.desk.log().is_empty());
}

#[test]
fn typing_stops_when_another_window_takes_the_keyboard() {
    let mut b = Bench::new();
    let op = b.click(SEARCH.0, SEARCH.1);
    b.ok(op);
    b.desk.world().after_act = Some((3, Box::new(|w| w.front = Some(2))));
    match b.run(typed("안녕하세요\n")) {
        Step::Done(reply, None) => {
            assert_eq!(reply.error.as_deref(), Some("screen_changed"));
            assert!(reply.note.unwrap().starts_with("3자까지"), "the caller learns how much went in");
        }
        other => panic!("{other:?}"),
    }
    assert_eq!(b.log().last().unwrap(), "text 안녕하", "nothing spilled into the diary");
}

#[test]
fn typing_stops_when_someone_touches_the_pc_or_presses_stop() {
    let mut b = Bench::new();
    let op = b.click(SEARCH.0, SEARCH.1);
    b.ok(op.clone());
    b.desk.world().after_act = Some((2, Box::new(|w| w.idle = Some(Duration::ZERO))));
    assert_eq!(b.fails(typed("안녕하세요")), "user_active");
    assert_eq!(b.log().last().unwrap(), "text 안녕");
    {
        let mut w = b.desk.world();
        w.idle = None;
        w.log.clear();
        w.after_act = Some((1, Box::new(|w| w.interrupted = true)));
    }
    assert_eq!(b.fails(typed("안녕하세요")), "stopped");
    assert_eq!(b.log(), ["text 안"]);
    assert_eq!(b.fails(Op::Look { edge: None }), "stopped", "and nothing is seen or done until it is handled");
}

#[test]
fn only_what_this_program_copied_is_pasted() {
    let mut b = Bench::new();
    let op = b.click(SEARCH.0, SEARCH.1);
    b.ok(op);
    b.desk.world().clipboard = 40; // 사람이 복사해 둔 것
    assert_eq!(b.fails(keys("ctrl+v")), "clipboard_not_ours");
    b.ok(keys("ctrl+c"));
    assert_eq!(b.fails(keys("ctrl+v")), "clipboard_not_ours", "nothing was selected, so nothing was copied");
    b.desk.world().selected = true;
    b.ok(keys("ctrl+c"));
    b.ok(keys("ctrl+v"));
    b.desk.world().clipboard = 50; // 그 뒤 사람이 다시 복사했다
    assert_eq!(b.fails(keys("ctrl+v")), "clipboard_not_ours");
    assert_eq!(b.fails(keys("alt+tab")), "blocked_key");
    assert_eq!(b.fails(keys("win+r")), "bad_command");
}

// ---- 앱 ----

#[test]
fn only_listed_apps_open_and_come_forward() {
    let mut b = Bench::new();
    b.ok(Op::Open { app: "대화".into() });
    b.ok(Op::Open { app: "SHOP.exe".into() });
    assert_eq!(b.log(), [format!("open {CHAT}"), format!("open {SHOP}")]);
    for name in ["일기장", "cmd", r"C:\Apps\diary.exe", ""] {
        assert_eq!(b.fails(Op::Open { app: name.into() }), "app_not_allowed", "{name}");
    }
    b.ok(Op::Focus { window: 1 });
    assert_eq!(b.fails(Op::Focus { window: 2 }), "app_not_allowed");
    assert_eq!(b.fails(Op::Focus { window: 77 }), "app_not_allowed");
}

#[test]
fn a_shell_cannot_be_listed() {
    let shell = AppRule { label: "명령창".into(), path: r"C:\Windows\System32\cmd.exe".into(), mode: Mode::Use };
    assert!(Session::new("s".into(), vec![shell], HOUR, Arc::new(|| 0), &[]).rules().is_empty());
}

// ---- 세션 · 멈춤 · 시간 ----

#[test]
fn commands_queued_for_an_earlier_session_are_void() {
    let mut b = Bench::new();
    for sid in [None, Some("s0".to_string())] {
        let cmd = Command { v: VERSION, id: "old".into(), sid, op: Op::Look { edge: None } };
        let Step::Done(reply, None) = b.session.run(&cmd, &b.desk, 1) else { panic!() };
        assert_eq!(reply.error.as_deref(), Some("stale_session"));
    }
    let hello = Command { v: VERSION, id: "h".into(), sid: None, op: Op::Hello {} };
    let Step::Done(reply, None) = b.session.run(&hello, &b.desk, 1) else { panic!() };
    let state = reply.state.unwrap();
    assert_eq!((state.phase.as_str(), state.sid.as_deref(), state.seconds_left), ("ready", Some("s1"), 3600));
    assert_eq!(state.apps.iter().map(|a| (a.app.as_str(), a.view_only)).collect::<Vec<_>>(), [("가게", false), ("사진첩", true), ("대화", false)]);
    let next = Command { v: 2, id: "n".into(), sid: None, op: Op::Hello {} };
    let Step::Done(reply, None) = b.session.run(&next, &b.desk, 1) else { panic!() };
    assert_eq!(reply.error.as_deref(), Some("unsupported_version"));
}

#[test]
fn a_stop_at_the_pc_outranks_the_chat() {
    let mut b = Bench::new();
    let op = b.click(PAY.0, PAY.1);
    let q = b.asks(op.clone());
    let dropped = b.session.halt(Halt::Here).expect("the open request falls with it");
    assert_eq!((dropped.number, dropped.reply.error.as_deref()), (q.number, Some("stopped")));
    assert_eq!(b.fails(Op::Look { edge: None }), "stopped", "not even a picture");
    assert_eq!(b.session.state().phase, "stopped");
    b.session.halt(Halt::Owner);
    assert!(!b.session.resume(Halt::Owner), "the chat cannot lift a stop made at the PC");
    assert!(b.session.resume(Halt::Here));
    assert_eq!(b.fails(op), "stale_shot", "look again before touching anything");
    b.session.halt(Halt::Owner);
    assert!(b.session.resume(Halt::Owner));
    assert!(b.answer(q.number, true).is_none());
    assert!(b.log().is_empty());
}

#[test]
fn the_time_allowed_at_the_pc_is_the_end() {
    let mut b = Bench::new();
    let op = b.click(PAY.0, PAY.1);
    let q = b.asks(op);
    b.pass_time(HOUR);
    let dropped = b.session.tick().expect("the request ends with the time");
    assert_eq!((dropped.number, dropped.reply.error.as_deref()), (q.number, Some("expired")));
    assert_eq!(b.fails(Op::Look { edge: None }), "expired");
    let state = b.session.state();
    assert_eq!((state.phase.as_str(), state.sid, state.seconds_left), ("off", None, 0));
}
