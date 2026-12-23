//! 시험용 가짜 화면: 색칠한 창 몇 개와 그 안의 단추·칸. 받은 입력을 글로 적어 둔다. 시계는 `sleep` 만큼만 간다.
#![allow(dead_code)] // 시험 파일마다 쓰는 부분이 다르다

use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use hande_pc::desktop::{Act, Body, Brake, DeskError, DeskResult, Desktop, Picture, Window};
use hande_pc::geometry::{Pixels, Point, Rect};
use hande_pc::policy::{AppRule, Element, Kind, Mode};

pub const SCREEN: Rect = Rect::new(0, 0, 800, 600);

pub struct App {
    pub window: Window,
    pub color: [u8; 4],
    /// 창 안의 요소와 그 자리(화면 좌표).
    pub parts: Vec<(Rect, Element)>,
}

type Effect = Box<dyn FnOnce(&mut World) + Send>;

#[derive(Default)]
pub struct World {
    /// 위에서 아래 순서. 맨 앞 창은 `front`.
    pub apps: Vec<App>,
    pub front: Option<u64>,
    /// 창들 위에 그려진 작은 것(금액의 숫자, 시계).
    pub ink: Vec<(Rect, [u8; 4])>,
    pub focus: Option<Element>,
    pub idle: Option<Duration>,
    /// 사람이 손을 떼지 않는다.
    pub keeps_moving: bool,
    pub clipboard: u32,
    /// 고른 글이 있는가(없으면 복사해도 클립보드가 그대로다).
    pub selected: bool,
    pub interrupted: bool,
    /// 진짜 멈춤 신호(두 스레드로 돌리는 시험).
    pub brake: Option<Arc<Brake>>,
    pub refuses_focus: bool,
    /// 받은 입력.
    pub log: Vec<String>,
    /// 보낸(가린 뒤의) 마지막 화면.
    pub sent: Option<Pixels>,
    pub slept: Duration,
    /// 입력 하나에 실제로 걸리는 시간.
    pub act_takes: Duration,
    /// n 번째 입력 바로 뒤에 일어날 일.
    pub after_act: Option<(usize, Effect)>,
    /// 화면을 찍는 바로 그 순간에 일어날 일.
    pub on_capture: Option<Effect>,
    /// 요소를 읽는 동안 일어날 일.
    pub on_read: Option<Effect>,
    /// 처음 쉬는 동안 일어날 일.
    pub on_sleep: Option<Effect>,
    /// 마우스를 얹었을 때 일어날 일.
    pub on_hover: Option<Effect>,
    /// 마우스 단추를 누르기 바로 앞(판정이 다 끝난 뒤)에 일어날 일.
    pub before_press: Option<Effect>,
}

/// 복사본은 같은 화면을 본다.
#[derive(Clone, Default)]
pub struct Fake(Arc<Mutex<World>>);

impl Fake {
    pub fn world(&self) -> MutexGuard<'_, World> {
        self.0.lock().unwrap()
    }

    pub fn log(&self) -> Vec<String> {
        self.world().log.clone()
    }

    pub fn sent_pixel(&self, x: u32, y: u32) -> [u8; 4] {
        self.world().sent.as_ref().expect("a picture").pixel(x, y).expect("on screen")
    }

    fn happen(&self, take: impl FnOnce(&mut World) -> Option<Effect>) {
        let effect = take(&mut self.world());
        if let Some(effect) = effect {
            effect(&mut self.world());
        }
    }
}

pub fn app(id: u64, path: &str, title: &str, area: Rect, color: [u8; 4]) -> App {
    App { window: Window { id, path: path.into(), title: title.into(), area, own: false, body: Body::Solid }, color, parts: Vec::new() }
}

pub fn part(name: &str, kind: Kind) -> Element {
    Element { name: name.into(), kind, ..Element::default() }
}

impl World {
    pub fn app(&mut self, id: u64) -> &mut App {
        self.apps.iter_mut().find(|a| a.window.id == id).expect("window")
    }

    /// 창을 맨 앞으로.
    pub fn raise(&mut self, id: u64) {
        let at = self.apps.iter().position(|a| a.window.id == id).expect("window");
        let app = self.apps.remove(at);
        self.apps.insert(0, app);
        self.front = Some(id);
    }

    fn top(&self, at: Point) -> Option<&App> {
        self.apps.iter().find(|a| a.window.area.contains(at))
    }

    fn element(&self, at: Point) -> Option<Element> {
        let app = self.top(at)?;
        Some(app.parts.iter().find(|(r, _)| r.contains(at)).map(|(_, e)| e.clone()).unwrap_or_default())
    }
}

impl Desktop for Fake {
    fn screen(&self) -> DeskResult<Rect> {
        Ok(SCREEN)
    }

    fn windows(&self) -> DeskResult<Vec<Window>> {
        Ok(self.world().apps.iter().map(|a| a.window.clone()).collect())
    }

    fn foreground(&self) -> Option<u64> {
        self.world().front
    }

    fn window_at(&self, at: Point) -> Option<u64> {
        self.world().top(at).map(|a| a.window.id)
    }

    fn capture(&self, area: Rect) -> DeskResult<Pixels> {
        self.happen(|w| w.on_capture.take());
        let mut out = Pixels::new(area.width() as u32, area.height() as u32, [9, 9, 9, 9]);
        let w = self.world();
        for (place, color) in w.apps.iter().rev().map(|a| (a.window.area, a.color)).chain(w.ink.iter().copied()) {
            let Some(hit) = place.intersect(&area) else { continue };
            for y in hit.top..hit.bottom {
                for x in hit.left..hit.right {
                    let at = (y as usize * out.width as usize + x as usize) * 4;
                    out.data[at..at + 4].copy_from_slice(&color);
                }
            }
        }
        Ok(out)
    }

    fn encode(&self, pixels: &Pixels, width: u32, height: u32) -> DeskResult<Picture> {
        self.world().sent = Some(pixels.clone());
        Ok(Picture { bytes: b"picture".to_vec(), mime: "image/png", width, height })
    }

    fn element_at(&self, at: Point) -> Option<Element> {
        let found = self.world().element(at);
        self.happen(|w| w.on_read.take());
        found
    }

    fn focused(&self) -> Option<Element> {
        self.world().focus.clone()
    }

    fn hover(&self, _: Point) -> DeskResult<()> {
        self.happen(|w| w.on_hover.take());
        Ok(())
    }

    fn act(&self, act: &Act, may: &dyn Fn() -> bool) -> DeskResult<()> {
        std::thread::sleep(self.world().act_takes);
        if matches!(act, Act::Click { .. } | Act::Drag { .. }) {
            self.happen(|w| w.before_press.take());
            if !may() {
                return Ok(());
            }
        }
        let mut w = self.world();
        let name = |w: &World, at: Point| w.element(at).map(|e| e.name).unwrap_or_default();
        match act {
            Act::Click { at, count, .. } => {
                let line = format!("click {} x{count}", name(&w, *at));
                w.log.push(line);
                let hit = w.top(*at).map(|a| a.window.id);
                if let Some(id) = hit {
                    w.focus = w.element(*at);
                    w.front = Some(id);
                }
            }
            Act::Text(text) => {
                if let Some(value) = w.focus.as_mut().and_then(|f| f.value.as_mut()) {
                    value.push_str(text);
                }
                match w.log.last_mut().filter(|l| l.starts_with("text ")) {
                    Some(line) => line.push_str(text),
                    None => w.log.push(format!("text {text}")),
                }
            }
            Act::Key(chord) => {
                w.log.push(format!("key {:?}", chord.key));
                if chord.copies() && w.selected {
                    w.clipboard += 1;
                }
            }
            Act::Drag { from, to } => {
                let line = format!("drag {} to {},{}", name(&w, *from), to.x, to.y);
                w.log.push(line);
            }
            Act::Scroll { down, right, .. } => w.log.push(format!("scroll {down} {right}")),
            Act::Move(at) => w.log.push(format!("move {},{}", at.x, at.y)),
        }
        match w.after_act.take() {
            Some((1, effect)) => effect(&mut w),
            Some((n, effect)) => w.after_act = Some((n - 1, effect)),
            None => {}
        }
        Ok(())
    }

    fn open(&self, path: &str) -> DeskResult<()> {
        self.world().log.push(format!("open {path}"));
        Ok(())
    }

    fn focus(&self, window: u64) -> DeskResult<()> {
        let mut w = self.world();
        if w.refuses_focus || !w.apps.iter().any(|a| a.window.id == window) {
            return Err(DeskError("focus".into()));
        }
        w.log.push(format!("focus {window}"));
        w.raise(window);
        Ok(())
    }

    fn human_idle(&self) -> Option<Duration> {
        let w = self.world();
        if w.keeps_moving { Some(Duration::from_millis(100)) } else { w.idle }
    }

    fn clipboard_version(&self) -> u32 {
        self.world().clipboard
    }

    fn interrupted(&self) -> bool {
        let w = self.world();
        w.interrupted || w.brake.as_ref().is_some_and(|b| b.is_on())
    }

    fn sleep(&self, time: Duration) {
        self.happen(|w| w.on_sleep.take());
        let mut w = self.world();
        w.slept += time;
        w.idle = w.idle.map(|i| i + time);
    }
}

// ---- 종단 시험이 함께 쓰는 가게 ----

const SHOP: &str = r"C:\Apps\shop.exe";
/// 가게 창의 [담기], [결제하기], 검색 칸.
pub const PUT: (i32, i32) = (50, 25);
pub const PAY: (i32, i32) = (150, 25);
pub const SEARCH: (i32, i32) = (200, 75);

pub fn rules() -> Vec<AppRule> {
    vec![AppRule { label: "가게".into(), path: SHOP.into(), mode: Mode::Use }]
}

pub fn shop() -> Fake {
    let desk = Fake::default();
    {
        let mut world = desk.world();
        let mut shop = app(1, SHOP, "가게\n내용: 가짜 줄", Rect::new(0, 0, 400, 300), [200, 0, 0, 255]);
        shop.parts = vec![
            (Rect::new(10, 10, 90, 40), part("담기", Kind::Button)),
            (Rect::new(100, 10, 190, 40), part("결제하기", Kind::Button)),
            (Rect::new(10, 60, 390, 90), part("검색", Kind::Edit)),
        ];
        world.apps = vec![shop];
        world.front = Some(1);
    }
    desk
}

/// 다른 스레드나 프로세스가 해낼 때까지 기다린다.
pub fn until(what: &str, mut done: impl FnMut() -> bool) {
    let start = Instant::now();
    while !done() {
        assert!(start.elapsed() < Duration::from_secs(20), "{what}");
        std::thread::sleep(Duration::from_millis(5));
    }
}
