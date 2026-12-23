//! 조작 세션 — 명령 하나를 받아 거르고, 필요하면 묻고, 시키고, 화면으로 답한다.
//!
//! 시각(`now`, 밀리초)과 운영체제([`Desktop`])는 밖에서 받는다: 시험이 결정적이고 리눅스에서도 돈다.
//! 거르는 순서 — 세션 번호 → 허용 시간 → 멈춤 → 사람이 만지는 중 → 방금 본 그림인가 → 그 자리의 창이 그대로인가 → 허용한 앱인가 →
//! 하지 않는 일인가 → 물어볼 일인가. 하나라도 걸리면 아무것도 누르지 않는다.

use std::time::Duration;

use crate::desktop::{Act, DeskError, Desktop, MouseButton, Picture, Window};
use crate::geometry::{around, fit, visible_regions, Pixels, Point, Rect, View};
use crate::policy::{self, AppRule, Chord, Danger, Element, Mode, Place, Refusal, Verdict};
use crate::proto::{AppInfo, Command, Op, Reply, Shot, State, WindowInfo, DEFAULT_EDGE, MAX_EDGE, MIN_EDGE, VERSION};
use crate::words::one_line;

/// 사람이 마우스·글쇠를 만진 뒤 이만큼은 손대지 않는다.
pub const HUMAN_QUIET: Duration = Duration::from_secs(10);
/// 허락 요청이 유효한 시간.
pub const ASK_TTL_MS: u64 = 5 * 60 * 1000;
/// 허락은 바로 이 PC 의 브라우저에서 눌렀을 수도 있다: 손을 뗐다고 볼 시간과, 그것을 기다리는 한도.
const HANDS_OFF: Duration = Duration::from_secs(2);
const HANDS_OFF_LIMIT: Duration = Duration::from_secs(15);
const HANDS_OFF_STEP: Duration = Duration::from_millis(250);
/// 한 번에 칠 수 있는 글자 수.
pub const MAX_TEXT_CHARS: usize = 2000;
const MAX_WAIT_MS: u32 = 5000;
const SETTLE: Duration = Duration::from_millis(500);
const SETTLE_OPEN: Duration = Duration::from_millis(2000);
const SETTLE_COPY: Duration = Duration::from_millis(150);
/// 허락 요청에 붙일 그림: 누를 자리 둘레의 크기(화면 픽셀)와, 자리를 모를 때 보낼 창 그림의 긴 변.
const SPOT: (i32, i32) = (800, 500);
const SPOT_EDGE: u32 = 1024;

/// 누가 멈췄는가. PC 앞의 사람이 멈춘 것은 대화방에서 풀 수 없다.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Halt {
    Owner,
    Here,
}

/// 마지막으로 보낸 그림과 그때의 창 배치. 좌표는 이 그림 위에서만 뜻이 있다.
struct Seen {
    id: String,
    view: View,
    windows: Vec<Window>,
}

/// 실제로 할 일.
#[derive(Clone, Debug, PartialEq, Eq)]
enum Deed {
    Act(Act),
    Open(String),
    Focus(u64),
}

/// 판정할 때 본 대상. 누르기 직전과 허락이 온 뒤에 그대로인지 다시 견준다.
#[derive(Clone, Debug, PartialEq, Eq)]
struct Target {
    window: u64,
    /// 없으면 글자가 들어갈 칸(맨 앞 창의 선택된 칸)이 대상이다.
    at: Option<Point>,
    element: Option<Element>,
    /// 끌어다 놓을 자리와 그 창.
    drop: Option<(Point, u64)>,
}

impl Target {
    fn window(window: u64) -> Target {
        Target { window, at: None, element: None, drop: None }
    }

    /// 창이 그 자리에 그대로 있는가. 싸게 확인할 수 있어 동작 바로 앞에서도 부른다.
    fn in_place(&self, desk: &dyn Desktop) -> bool {
        let here = match self.at {
            Some(at) => desk.window_at(at),
            None => desk.foreground(),
        };
        here == Some(self.window) && self.drop.is_none_or(|(at, window)| desk.window_at(at) == Some(window))
    }
}

/// 걸러 낸 결과: 할 일, 대상, 오너에게 보일 앱 이름과 창 제목, 판정.
struct Plan {
    deed: Deed,
    target: Target,
    app: String,
    title: String,
    verdict: Verdict,
}

struct Pending {
    number: u32,
    re: String,
    deed: Deed,
    target: Target,
    deadline: u64,
}

/// 오너에게 물어볼 것. 글로 옮기는 것은 부르는 쪽이 한다.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Question {
    pub number: u32,
    pub re: String,
    pub app: String,
    pub title: String,
    pub what: String,
    pub danger: Danger,
    /// 누를 자리(글쇠면 그 창)의 그림. 찍지 못했으면 없다.
    pub picture: Option<Picture>,
}

/// 답을 받지 못하고 거둔 허락 요청: 대화방에 알릴 번호와, 그 명령에 줄 끝난 답.
#[derive(Debug, PartialEq, Eq)]
pub struct Dropped {
    pub number: u32,
    pub reply: Reply,
}

impl Dropped {
    fn new(p: Pending, code: &str, note: &str) -> Dropped {
        Dropped { number: p.number, reply: Reply::failed(&p.re, code, note) }
    }
}

/// 명령 하나의 결과.
#[derive(Debug, PartialEq, Eq)]
pub enum Step {
    Done(Reply, Option<Picture>),
    Ask(Question),
    /// `cancel` 이 거둔 요청과 `cancel` 자신의 답.
    Canceled(Dropped, Reply),
}

struct Fail(&'static str, String);

impl From<DeskError> for Fail {
    fn from(e: DeskError) -> Fail {
        Fail("desktop_failed", e.0)
    }
}

fn fail<T>(code: &'static str, note: &str) -> Result<T, Fail> {
    Err(Fail(code, note.to_string()))
}

pub struct Session {
    sid: String,
    rules: Vec<AppRule>,
    until: u64,
    halted: Option<Halt>,
    seen: Option<Seen>,
    pending: Option<Pending>,
    /// 우리가 복사한 뒤의 클립보드 번호. 다르면 사람이 복사해 둔 것이라 붙여 넣지 않는다.
    copied: Option<u32>,
    /// 한데 대화 화면이 있는 호스트들. 그 페이지 안은 허락이 있어도 만지지 않는다.
    our_sites: Vec<String>,
    shots: u64,
    next_ask: u32,
}

impl Session {
    /// `next_ask` = 다음 허락 번호. 재시작 뒤에도 이어 세어야 옛 「승인 3」이 새 3번에 걸리지 않는다.
    /// `our_chat` = 한데 대화 화면이 있는 웹 주소들.
    pub fn new(sid: String, rules: Vec<AppRule>, until: u64, next_ask: u32, our_chat: &[&str]) -> Session {
        let rules = rules.into_iter().filter(|r| !policy::never_allowed(&r.path)).collect();
        let our_sites = our_chat.iter().map(|url| policy::site_of(url)).filter(|site| !site.is_empty()).collect();
        Session { sid, rules, until, halted: None, seen: None, pending: None, copied: None, our_sites, shots: 0, next_ask: next_ask.max(1) }
    }

    pub fn next_ask(&self) -> u32 {
        self.next_ask
    }

    pub fn halted(&self) -> Option<Halt> {
        self.halted
    }

    pub fn expired(&self, now: u64) -> bool {
        now >= self.until
    }

    pub fn until(&self) -> u64 {
        self.until
    }

    pub fn rules(&self) -> &[AppRule] {
        &self.rules
    }

    pub fn state(&self, now: u64) -> State {
        let live = !self.expired(now);
        State {
            phase: if !live { "off" } else if self.halted.is_some() { "stopped" } else { "ready" }.into(),
            sid: live.then(|| self.sid.clone()),
            seconds_left: self.until.saturating_sub(now) / 1000,
            apps: self.rules.iter().map(|r| AppInfo { app: r.label.clone(), view_only: r.mode == Mode::View }).collect(),
        }
    }

    /// 멈춘다. 기다리던 허락 요청은 거둔다.
    pub fn halt(&mut self, by: Halt) -> Option<Dropped> {
        // 먼저 온 「PC 앞에서 멈춤」을 대화방의 멈춤이 덮어 약하게 만들지 않는다.
        if self.halted != Some(Halt::Here) {
            self.halted = Some(by);
        }
        self.withdraw("stopped", "멈췄습니다")
    }

    /// 기다리던 허락 요청을 거둔다.
    pub fn withdraw(&mut self, code: &str, note: &str) -> Option<Dropped> {
        self.pending.take().map(|p| Dropped::new(p, code, note))
    }

    /// 다시 시작한다. 대화방에서는 대화방에서 멈춘 것만 풀 수 있다.
    pub fn resume(&mut self, by: Halt) -> bool {
        match (self.halted, by) {
            (None, _) => true,
            (Some(Halt::Here), Halt::Owner) => false,
            _ => {
                self.halted = None;
                // 멈춘 사이 화면이 바뀌었을 수 있다 — 다시 보고 나서 누르게 한다.
                self.seen = None;
                true
            }
        }
    }

    /// 답이 없거나 허용 시간이 끝난 허락 요청을 거둔다.
    pub fn tick(&mut self, now: u64) -> Option<Dropped> {
        let over = self.expired(now);
        if !over && self.pending.as_ref().is_none_or(|p| now < p.deadline) {
            return None;
        }
        if over { self.withdraw("expired", EXPIRED) } else { self.withdraw("ask_expired", "답이 없어 취소했습니다") }
    }

    pub fn run(&mut self, cmd: &Command, desk: &dyn Desktop, now: u64) -> Step {
        match self.step(cmd, desk, now) {
            Ok(step) => step,
            Err(Fail(code, note)) => Step::Done(Reply::failed(&cmd.id, code, note), None),
        }
    }

    fn step(&mut self, cmd: &Command, desk: &dyn Desktop, now: u64) -> Result<Step, Fail> {
        if cmd.v != VERSION {
            return fail("unsupported_version", "");
        }
        if cmd.op == (Op::Hello {}) {
            return Ok(Step::Done(Reply { state: Some(self.state(now)), ..Reply::done(&cmd.id) }, None));
        }
        if cmd.sid.as_deref() != Some(self.sid.as_str()) {
            return fail("stale_session", "세션이 바뀌었습니다. hello 부터 다시 하세요");
        }
        self.admit(now, desk)?;
        let Plan { deed, target, app, title, verdict } = match &cmd.op {
            Op::Look { edge } => return self.look(&cmd.id, *edge, desk),
            Op::Cancel {} => {
                let done = Reply::done(&cmd.id);
                return Ok(match self.withdraw("canceled", "요청을 거뒀습니다") {
                    Some(dropped) => Step::Canceled(dropped, done),
                    None => Step::Done(done, None),
                });
            }
            _ if self.pending.is_some() => return fail("waiting_approval", "앞의 허락 요청에 답이 오지 않았습니다"),
            Op::Wait { ms } => {
                desk.sleep(Duration::from_millis((*ms).min(MAX_WAIT_MS) as u64));
                return self.look(&cmd.id, None, desk);
            }
            op => self.plan(op, desk)?,
        };
        match verdict {
            Verdict::Refuse(why) => fail(why.code(), refusal_note(why)),
            Verdict::Allow => self.perform(&cmd.id, &deed, &target, desk),
            Verdict::Ask(danger) => {
                let number = self.next_ask;
                self.next_ask = self.next_ask.checked_add(1).unwrap_or(1);
                let what = describe(&deed, target.element.as_ref());
                let picture = self.spot(&target, desk);
                self.pending = Some(Pending { number, re: cmd.id.clone(), deed, target, deadline: now + ASK_TTL_MS });
                Ok(Step::Ask(Question { number, re: cmd.id.clone(), app, title: one_line(&title, 60), what, danger, picture }))
            }
        }
    }

    /// 오너의 답. 기다리던 번호가 아니면 `None`.
    pub fn answer(&mut self, number: u32, allowed: bool, desk: &dyn Desktop, now: u64) -> Option<(Reply, Option<Picture>)> {
        if self.pending.as_ref().map(|p| p.number) != Some(number) {
            return None;
        }
        let p = self.pending.take()?;
        let result = if !allowed {
            fail("denied", "오너가 거절했습니다")
        } else if now >= p.deadline {
            fail("ask_expired", "답이 늦어 취소했습니다")
        } else {
            self.admit(now, desk).and_then(|()| self.return_to(&p.target, desk)).and_then(|()| self.perform(&p.re, &p.deed, &p.target, desk))
        };
        Some(match result {
            Ok(Step::Done(reply, picture)) => (reply, picture),
            Ok(_) => (Reply::failed(&p.re, "desktop_failed", ""), None),
            Err(Fail(code, note)) => (Reply::failed(&p.re, code, note), None),
        })
    }

    fn admit(&self, now: u64, desk: &dyn Desktop) -> Result<(), Fail> {
        if self.expired(now) {
            return fail("expired", EXPIRED);
        }
        // 멈춤이 방금 눌려 아직 `halt` 로 넘어오지 않았다.
        uninterrupted(desk)?;
        match self.halted {
            Some(Halt::Owner) => fail("stopped", "대화방에서 멈췄습니다"),
            Some(Halt::Here) => fail("stopped", "PC 앞에서 멈췄습니다. PC 앞에서만 다시 시작할 수 있습니다"),
            None => Ok(()),
        }
    }

    /// 허락을 받은 일의 대상으로 돌아간다. 물어볼 때와 조금이라도 다르면 하지 않는다.
    fn return_to(&self, target: &Target, desk: &dyn Desktop) -> Result<(), Fail> {
        let mut waited = Duration::ZERO;
        while desk.human_idle().is_some_and(|idle| idle < HANDS_OFF) {
            if waited >= HANDS_OFF_LIMIT {
                return fail("user_active", "허락은 받았지만 사람이 PC 를 계속 쓰고 있어 하지 않았습니다");
            }
            uninterrupted(desk)?;
            desk.sleep(HANDS_OFF_STEP);
            waited += HANDS_OFF_STEP;
        }
        let changed = || fail("screen_changed", "묻는 사이 화면이 바뀌어 하지 않았습니다");
        if !target.in_place(desk) {
            // 허락을 누른 대화방 창이 앞에 와 있을 수 있다 — 대상 창을 다시 앞으로 가져와 본다.
            if desk.focus(target.window).is_err() {
                return changed();
            }
            desk.sleep(SETTLE);
        }
        let element = target.at.map_or_else(|| desk.focused(), |at| desk.element_at(at));
        let allowed = desk.windows()?.iter().any(|w| w.id == target.window && self.shows(w));
        if target.in_place(desk) && element == target.element && allowed { Ok(()) } else { changed() }
    }

    // ---- 보기 ----

    fn shows(&self, w: &Window) -> bool {
        !w.own && !policy::is_private_title(&w.title) && policy::rule_for(&self.rules, &w.path).is_some()
    }

    /// 지금 화면에서 보내도 되는 것만 남긴 그림, 그 자리, 그때의 창들.
    fn visible(&self, desk: &dyn Desktop) -> Result<(Rect, Pixels, Vec<Window>), Fail> {
        let area = desk.screen()?;
        let before = desk.windows()?;
        let pixels = desk.capture(area)?;
        // 찍는 사이 창이 움직였으면 앞뒤 배치에서 모두 보이는 자리만 남긴다.
        let after = desk.windows()?;
        let regions = |list: &[Window]| {
            let stack: Vec<(Rect, bool)> = list.iter().filter(|w| !w.own).map(|w| (w.area, self.shows(w))).collect();
            visible_regions(area, &stack)
        };
        let masked = pixels.keep_only(area, &regions(&before)).keep_only(area, &regions(&after));
        Ok((area, masked, after))
    }

    /// 허락 요청에 붙일 그림. `look` 과 같은 규칙으로 가린 화면에서 오린다.
    fn spot(&self, target: &Target, desk: &dyn Desktop) -> Option<Picture> {
        let (area, masked, windows) = self.visible(desk).ok()?;
        let part = match target.at {
            Some(at) => around(at, area, SPOT.0, SPOT.1),
            None => windows.iter().find(|w| w.id == target.window)?.area.intersect(&area)?,
        };
        let mut picture = masked.crop(area, part);
        if let Some(at) = target.at {
            picture.ring(at.x - part.left, at.y - part.top);
        }
        let (width, height) = fit(picture.width, picture.height, SPOT_EDGE);
        desk.encode(&picture, width, height).ok()
    }

    fn look(&mut self, re: &str, edge: Option<u32>, desk: &dyn Desktop) -> Result<Step, Fail> {
        uninterrupted(desk)?;
        let (area, masked, after) = self.visible(desk)?;
        let (width, height) = fit(masked.width, masked.height, edge.unwrap_or(DEFAULT_EDGE).clamp(MIN_EDGE, MAX_EDGE));
        let picture = desk.encode(&masked, width, height)?;
        self.shots += 1;
        let id = self.shots.to_string();
        let front = desk.foreground();
        let here: Vec<&Window> = after.iter().filter(|w| !w.own && w.area.intersect(&area).is_some()).collect();
        let shown: Vec<WindowInfo> = here
            .iter()
            .filter(|w| self.shows(w))
            .map(|w| WindowInfo {
                window: w.id,
                app: policy::rule_for(&self.rules, &w.path).map(|r| r.label.clone()).unwrap_or_default(),
                title: one_line(&w.title, 200),
                front: front == Some(w.id),
                area: on_image(&w.area, &area, width, height),
            })
            .collect();
        let shot = Shot { id: id.clone(), width, height, hidden_windows: (here.len() - shown.len()) as u32, windows: shown, image: None };
        self.seen = Some(Seen { id, view: View { area, width, height }, windows: after });
        Ok(Step::Done(Reply { shot: Some(shot), ..Reply::done(re) }, Some(picture)))
    }

    // ---- 만지기 ----

    fn plan(&self, op: &Op, desk: &dyn Desktop) -> Result<Plan, Fail> {
        if desk.human_idle().is_some_and(|idle| idle < HUMAN_QUIET) {
            return fail("user_active", "지금 사람이 PC 를 쓰고 있습니다. 잠시 뒤 다시 하세요");
        }
        match op {
            Op::Click { shot, x, y, button, count } => {
                if !(1..=3).contains(count) {
                    return fail("bad_command", "count 는 1~3");
                }
                let at = self.locate(shot, *x, *y)?;
                let (window, label) = self.touchable(at, desk)?;
                let element = desk.element_at(at);
                let verdict = match button {
                    _ if self.in_our_chat(element.as_ref()) => Verdict::Refuse(Refusal::OurChat),
                    MouseButton::Right => Verdict::Allow,
                    _ => policy::judge_press(&place(&window), element.as_ref()),
                };
                let deed = Deed::Act(Act::Click { at, button: *button, count: *count });
                let target = Target { at: Some(at), element, ..Target::window(window.id) };
                Ok(Plan { deed, target, app: label, title: window.title, verdict })
            }
            Op::Move { shot, x, y } => {
                let at = self.locate(shot, *x, *y)?;
                self.pointing(at, Deed::Act(Act::Move(at)), desk)
            }
            Op::Scroll { shot, x, y, down, right } => {
                let at = self.locate(shot, *x, *y)?;
                self.pointing(at, Deed::Act(Act::Scroll { at, down: (*down).clamp(-30, 30), right: (*right).clamp(-30, 30) }), desk)
            }
            Op::Drag { shot, x, y, to_x, to_y } => {
                let from = self.locate(shot, *x, *y)?;
                let to = self.locate(shot, *to_x, *to_y)?;
                let (window, label) = self.touchable(from, desk)?;
                let (end, _) = self.touchable(to, desk)?;
                let element = desk.element_at(from);
                let verdict = if self.in_our_chat(element.as_ref()) || self.in_our_chat(desk.element_at(to).as_ref()) {
                    Verdict::Refuse(Refusal::OurChat)
                } else {
                    policy::judge_drag(&place(&window), &place(&end), window.id == end.id)
                };
                let target = Target { at: Some(from), element, drop: Some((to, end.id)), ..Target::window(window.id) };
                Ok(Plan { deed: Deed::Act(Act::Drag { from, to }), target, app: label, title: window.title, verdict })
            }
            Op::Type { text } => {
                if text.is_empty() || text.chars().count() > MAX_TEXT_CHARS {
                    return fail("bad_command", "글은 1~2000자");
                }
                if text.chars().any(|c| c.is_control() && !matches!(c, '\n' | '\r' | '\t')) {
                    return fail("bad_command", "보이지 않는 제어 문자는 칠 수 없습니다");
                }
                self.writing(Deed::Act(Act::Text(text.clone())), desk, |place, focus| policy::judge_type(place, focus, text))
            }
            Op::Key { keys } => {
                let Some(chord) = Chord::parse(keys) else { return fail("bad_command", "모르는 글쇠입니다") };
                if chord.pastes() && self.copied != Some(desk.clipboard_version()) {
                    return fail("clipboard_not_ours", "사람이 복사해 둔 것이라 붙여 넣지 않습니다. type 을 쓰세요");
                }
                self.writing(Deed::Act(Act::Key(chord)), desk, |place, focus| policy::judge_key(place, focus, &chord))
            }
            Op::Open { app } => {
                let wanted = app.trim().to_lowercase();
                let rule = self.rules.iter().find(|r| r.label.to_lowercase() == wanted || policy::exe_name(&r.path).to_lowercase() == wanted);
                let Some(rule) = rule else { return fail("app_not_allowed", "허용한 앱이 아닙니다") };
                let deed = Deed::Open(rule.path.clone());
                Ok(Plan { deed, target: Target::window(0), app: rule.label.clone(), title: String::new(), verdict: Verdict::Allow })
            }
            Op::Focus { window } => {
                let windows = desk.windows()?;
                let Some(w) = windows.iter().find(|w| w.id == *window && self.shows(w)) else {
                    return fail("app_not_allowed", "허용한 창이 아니거나 닫혔습니다");
                };
                let title = w.title.clone();
                Ok(Plan { deed: Deed::Focus(w.id), target: Target::window(w.id), app: String::new(), title, verdict: Verdict::Allow })
            }
            Op::Hello {} | Op::Look { .. } | Op::Wait { .. } | Op::Cancel {} => fail("bad_command", ""),
        }
    }

    /// 그림 위의 좌표 → 화면의 점. 마지막으로 보낸 그림에서만.
    fn locate(&self, shot: &str, x: i32, y: i32) -> Result<Point, Fail> {
        let Some(seen) = self.seen.as_ref().filter(|s| s.id == shot) else {
            return fail("stale_shot", "마지막 그림이 아닙니다. look 으로 다시 보세요");
        };
        match seen.view.to_screen(x, y) {
            Some(at) => Ok(at),
            None => fail("bad_command", "그림 밖의 좌표입니다"),
        }
    }

    /// 그 점의 창이 그림을 찍었을 때와 같고, 만져도 되는 앱인가.
    fn touchable(&self, at: Point, desk: &dyn Desktop) -> Result<(Window, String), Fail> {
        let then = self.seen.as_ref().and_then(|s| s.windows.iter().find(|w| !w.own && w.area.contains(at)));
        let now = desk.window_at(at);
        let windows = desk.windows()?;
        let current = windows.into_iter().find(|w| Some(w.id) == now);
        if current.as_ref().is_some_and(|w| w.own) {
            return fail("own_window", "이 프로그램의 창은 누를 수 없습니다");
        }
        if then.map(|w| w.id) != now {
            return fail("screen_changed", "그 자리에 다른 창이 있습니다. look 으로 다시 보세요");
        }
        self.usable(current)
    }

    fn usable(&self, window: Option<Window>) -> Result<(Window, String), Fail> {
        let Some(window) = window.filter(|w| self.shows(w)) else {
            return fail("app_not_allowed", "허용하지 않은 앱이거나 가린 창입니다");
        };
        match policy::rule_for(&self.rules, &window.path) {
            Some(rule) if rule.mode == Mode::Use => Ok((window, rule.label.clone())),
            _ => fail(Refusal::ViewOnly.code(), refusal_note(Refusal::ViewOnly)),
        }
    }

    /// 창 제목으로는 앞에 나온 탭만 안다 — 한 창을 둘로 나눠 띄운 한데 화면은 페이지의 주소로 가려낸다.
    fn in_our_chat(&self, element: Option<&Element>) -> bool {
        element.is_some_and(|e| e.sites.iter().any(|site| self.our_sites.contains(site)))
    }

    fn pointing(&self, at: Point, deed: Deed, desk: &dyn Desktop) -> Result<Plan, Fail> {
        let (window, app) = self.touchable(at, desk)?;
        Ok(Plan { deed, target: Target { at: Some(at), ..Target::window(window.id) }, app, title: window.title, verdict: Verdict::Allow })
    }

    fn writing(&self, deed: Deed, desk: &dyn Desktop, judge: impl Fn(&Place<'_>, Option<&Element>) -> Verdict) -> Result<Plan, Fail> {
        let front = desk.foreground();
        // 새 창이 뜨는 짧은 사이에는 앞에 나온 창이 없거나 아직 그려지지 않았다. 허용하지 않은 앱과는 다른 일이다.
        let Some(window) = desk.windows()?.into_iter().find(|w| Some(w.id) == front) else {
            return fail("screen_changed", "앞에 나온 창이 없습니다. look 으로 다시 보세요");
        };
        let (window, app) = self.usable(Some(window))?;
        let element = desk.focused();
        let verdict = if self.in_our_chat(element.as_ref()) { Verdict::Refuse(Refusal::OurChat) } else { judge(&place(&window), element.as_ref()) };
        Ok(Plan { deed, target: Target { element, ..Target::window(window.id) }, app, title: window.title, verdict })
    }

    fn perform(&mut self, re: &str, deed: &Deed, target: &Target, desk: &dyn Desktop) -> Result<Step, Fail> {
        match deed {
            Deed::Act(Act::Text(text)) => {
                write(text, target, desk)?;
                desk.sleep(SETTLE);
            }
            Deed::Act(act) => {
                uninterrupted(desk)?;
                // 요소를 읽는 데 몇 초가 걸리기도 한다 — 그 사이 알림이 끼어들었으면 누르지 않는다.
                if !target.in_place(desk) {
                    return fail("screen_changed", "누르기 직전에 다른 창이 나타났습니다. look 으로 다시 보세요");
                }
                let clipboard = desk.clipboard_version();
                desk.act(act)?;
                if matches!(act, Act::Key(chord) if chord.copies()) {
                    desk.sleep(SETTLE_COPY);
                    // 고른 것이 없으면 복사해도 클립보드가 그대로다 — 거기 든 것은 여전히 사람의 것이다.
                    let now = desk.clipboard_version();
                    if now != clipboard {
                        self.copied = Some(now);
                    }
                }
                desk.sleep(SETTLE);
            }
            Deed::Open(path) => {
                desk.open(path)?;
                desk.sleep(SETTLE_OPEN);
            }
            Deed::Focus(window) => {
                desk.focus(*window)?;
                desk.sleep(SETTLE);
            }
        }
        // 한 일의 결과를 바로 보여 준다 — 다음 좌표는 이 그림 위에서 고른다.
        self.look(re, None, desk)
    }
}

const EXPIRED: &str = "허용 시간이 끝났습니다. PC 앞에서 다시 허용해야 합니다";

fn uninterrupted(desk: &dyn Desktop) -> Result<(), Fail> {
    if desk.interrupted() { fail("stopped", "멈췄습니다. 바로 앞의 동작은 이미 했을 수 있습니다") } else { Ok(()) }
}

/// 한 글자씩 친다. 치는 사이 다른 창이 앞으로 나오거나 사람이 만지거나 멈춤이 눌리면, 나머지를 엉뚱한 곳에 쏟지 않고 그만둔다.
fn write(text: &str, target: &Target, desk: &dyn Desktop) -> Result<(), Fail> {
    let idle = desk.human_idle();
    for (typed, c) in text.replace("\r\n", "\n").replace('\r', "\n").chars().enumerate() {
        let touched = match (idle, desk.human_idle()) {
            (_, None) => false,
            (None, Some(_)) => true,
            (Some(before), Some(now)) => now < before,
        };
        let why = if desk.interrupted() {
            Some(("stopped", "멈췄습니다"))
        } else if touched {
            Some(("user_active", "사람이 PC 를 만져서 그만뒀습니다"))
        } else if !target.in_place(desk) {
            Some(("screen_changed", "다른 창이 앞으로 나와서 그만뒀습니다"))
        } else {
            None
        };
        if let Some((code, why)) = why {
            return fail(code, &format!("{typed}자까지 치고 {why}"));
        }
        desk.act(&Act::Text(c.to_string()))?;
    }
    Ok(())
}

fn place(window: &Window) -> Place<'_> {
    Place { exe: policy::exe_name(&window.path), title: &window.title }
}

fn on_image(rect: &Rect, area: &Rect, width: u32, height: u32) -> [i32; 4] {
    let Some(hit) = rect.intersect(area) else { return [0; 4] };
    let x = |v: i32| ((v - area.left) as i64 * width as i64 / area.width().max(1) as i64) as i32;
    let y = |v: i32| ((v - area.top) as i64 * height as i64 / area.height().max(1) as i64) as i32;
    [x(hit.left), y(hit.top), x(hit.right), y(hit.bottom)]
}

fn refusal_note(why: Refusal) -> &'static str {
    match why {
        Refusal::Password => "비밀번호 칸에는 입력하지 않습니다. 사람이 직접 쳐야 합니다",
        Refusal::NotText => "글자 칸이 선택돼 있지 않습니다. 먼저 칸을 누르세요",
        Refusal::Address => "이 주소는 열지 않습니다",
        Refusal::Key => "이 글쇠는 쓰지 않습니다",
        Refusal::ViewOnly => "보기만 허용한 앱입니다",
        Refusal::OurChat => "한데 대화 화면은 조작하지 않습니다",
    }
}

/// 오너가 읽을 한 줄: 무엇을 하려는가.
fn describe(deed: &Deed, element: Option<&Element>) -> String {
    let name = element.map(|e| one_line(&e.name, 40).replace(['「', '」'], "'")).filter(|n| !n.is_empty());
    let on = name.as_deref().map_or("이름을 알 수 없는 곳".to_string(), |n| format!("「{n}」"));
    match deed {
        Deed::Act(Act::Click { count, .. }) if *count > 1 => format!("{on} 두 번 누르기"),
        Deed::Act(Act::Click { .. }) => format!("{on} 누르기"),
        Deed::Act(Act::Drag { .. }) => format!("{on} 끌어다 놓기"),
        // 글쇠 판정이 섞인 글(줄바꿈 = Enter)만 묻는다.
        Deed::Act(Act::Text(text)) if text.contains(['\n', '\r']) => format!("{on} 에 “{}” 쓰고 Enter", one_line(text, 80)),
        Deed::Act(Act::Text(text)) => format!("{on} 에 “{}” 쓰기", one_line(text, 80)),
        Deed::Act(Act::Key(chord)) => format!("{on} 에서 {} 누르기", chord_name(chord)),
        _ => on,
    }
}

fn chord_name(chord: &Chord) -> String {
    let mut name = String::new();
    for (held, label) in [(chord.ctrl, "Ctrl+"), (chord.shift, "Shift+"), (chord.alt, "Alt+")] {
        if held {
            name.push_str(label);
        }
    }
    match chord.key {
        policy::Key::Char(c) => name.push(c.to_ascii_uppercase()),
        policy::Key::F(n) => name.push_str(&format!("F{n}")),
        other => name.push_str(&format!("{other:?}")),
    }
    name
}
