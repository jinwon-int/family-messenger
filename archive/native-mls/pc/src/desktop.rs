//! 화면과 손 — 운영체제가 해 주는 일의 목록. 판정과 순서는 [`crate::session`] 이 하고, 여기 구현은 시키는 것만 한다.
//!
//! 윈도우 구현은 `win` 모듈, 시험용 가짜는 `tests/support` 에 있다.

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime};

use crate::geometry::{Pixels, Point, Rect};
use crate::policy::{Chord, Element};

/// 화면에 보이는 맨 위 단계 창 하나.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Window {
    pub id: u64,
    /// 실행 파일 전체 경로. 알 수 없으면 빈 글(그러면 어떤 규칙에도 맞지 않는다).
    pub path: String,
    pub title: String,
    pub area: Rect,
    /// 이 프로그램 자신의 창(조작 중 띠·설정).
    pub own: bool,
    pub body: Body,
}

/// 창이 뒤를 가리는가.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Body {
    #[default]
    Solid,
    /// 뒤가 비치거나 찍히지 않는다: 그 자리를 찍으면 뒤 창의 모습이 섞인다.
    Clear,
    /// 비치면서, 누르면 뒤 창이 받는다.
    Through,
}

/// 보낼 그림 한 장.
#[derive(Clone, PartialEq, Eq)]
pub struct Picture {
    pub bytes: Vec<u8>,
    pub mime: &'static str,
    pub width: u32,
    pub height: u32,
}

impl std::fmt::Debug for Picture {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "Picture({} {}x{} {} bytes)", self.mime, self.width, self.height, self.bytes.len())
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MouseButton {
    #[default]
    Left,
    Right,
    Middle,
}

/// 손이 하는 일. 좌표는 화면의 물리 픽셀.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Act {
    Move(Point),
    Click { at: Point, button: MouseButton, count: u8 },
    Drag { from: Point, to: Point },
    /// 양수 `down` 은 아래로, 양수 `right` 는 오른쪽으로(휠 눈금 수).
    Scroll { at: Point, down: i32, right: i32 },
    Text(String),
    Key(Chord),
}

/// 운영체제가 해 주지 못한 일. 글은 명령을 보낸 쪽에 그대로 보인다 — 창 제목·화면 내용은 넣지 않는다.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeskError(pub String);

impl std::fmt::Display for DeskError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

impl std::error::Error for DeskError {}

pub type DeskResult<T> = Result<T, DeskError>;

/// 지난 시간(밀리초)을 알려 주는 것.
pub type Clock = Arc<dyn Fn() -> u64 + Send + Sync>;

/// 지금부터 잰다. PC 가 잠든 시간을 세지 않는 시계도 있어, 벽시계와 견주어 더 많이 간 쪽을 믿는다.
pub fn start_clock() -> Clock {
    let (steady, wall) = (Instant::now(), SystemTime::now());
    Arc::new(move || steady.elapsed().max(wall.elapsed().unwrap_or_default()).as_millis() as u64)
}

/// 멈춤 신호. 누른 수가 처리한 수보다 많으면 하던 동작을 그 자리에서 끊는다. 켜고 끄는 값 하나로 두지 않은 까닭은, 「계속」을 처리하는
/// 바로 그 사이에 또 눌린 멈춤을 지우지 않으려는 것이다.
#[derive(Debug, Default)]
pub struct Brake {
    pressed: AtomicU64,
    handled: AtomicU64,
}

impl Brake {
    pub fn press(&self) {
        self.pressed.fetch_add(1, Ordering::SeqCst);
    }

    /// 누른 것 하나를 세션이 받아 멈춘 상태로 옮겼다(또는 멈출 것이 없었다).
    pub fn handled(&self) {
        // 누르지도 않은 것을 세어 두면 다음 멈춤이 먹지 않는다.
        if self.is_on() {
            self.handled.fetch_add(1, Ordering::SeqCst);
        }
    }

    pub fn is_on(&self) -> bool {
        self.pressed.load(Ordering::SeqCst) > self.handled.load(Ordering::SeqCst)
    }
}

/// 우리 입력의 시각이 조금 늦게 적히기도 한다. 이보다 늦은 것은 사람의 것이다.
const OWN_INPUT_SLACK_MS: i32 = 20;

/// 사람이 마지막으로 언제 만졌는가. 시각은 한 시계로 잰 밀리초이고 49일마다 0 으로 돌아온다 — 차이로만 견준다.
#[derive(Debug, Default)]
pub struct Touch {
    /// 우리가 마지막으로 넣은 입력에 찍힌 시각.
    ours: Option<u32>,
    /// 우리가 두었거나 마지막으로 본 마우스의 자리.
    cursor: Option<Point>,
    human: Option<u32>,
}

impl Touch {
    /// 우리가 방금 넣은 입력에 이 시각이 찍혔다. 마우스 자리는 건드리지 않는다 — 글을 치는 동안 마우스가 움직였으면 사람이다.
    pub fn injected(&mut self, stamp: u32) {
        self.ours = Some(stamp);
    }

    /// 우리가 마우스를 여기에 두었다.
    pub fn placed(&mut self, at: Point) {
        self.cursor = Some(at);
    }

    /// 사람이 마지막으로 만진 뒤 지난 시간. `last` 는 누구의 것이든 마지막 입력의 시각이다.
    pub fn idle(&mut self, now: u32, last: Option<u32>, cursor: Option<Point>) -> Option<Duration> {
        let moved = matches!((self.cursor, cursor), (Some(left), Some(at)) if left != at);
        self.cursor = cursor;
        let ours = |at: u32| self.ours.is_some_and(|mine| at.wrapping_sub(mine) as i32 <= OWN_INPUT_SLACK_MS);
        match last {
            Some(at) if !ours(at) => self.human = Some(at),
            // 우리 입력 사이에 끼어든 움직임은 「마지막 입력」 시각에 남지 않는다. 마우스가 우리가 둔 자리에 없으면 사람이 옮긴 것이다.
            _ if moved => self.human = Some(now),
            _ => {}
        }
        // 재는 사이에 들어온 입력은 `now` 보다 늦다.
        self.human.map(|at| Duration::from_millis((now.wrapping_sub(at) as i32).max(0) as u64))
    }
}

pub trait Desktop {
    /// 찍을 모니터의 자리(맨 앞 창이 있는 모니터, 없으면 주 모니터).
    fn screen(&self) -> DeskResult<Rect>;
    /// 보이는 창들, 위에서 아래 순서.
    fn windows(&self) -> DeskResult<Vec<Window>>;
    /// 글자가 들어갈 맨 앞 창.
    fn foreground(&self) -> Option<u64>;
    /// 그 점을 누르면 받을 맨 위 단계 창.
    fn window_at(&self, at: Point) -> Option<u64>;
    fn capture(&self, area: Rect) -> DeskResult<Pixels>;
    fn encode(&self, pixels: &Pixels, width: u32, height: u32) -> DeskResult<Picture>;
    /// 그 점에 있는 것. 읽지 못하면 `None` — 부르는 쪽이 묻는다.
    fn element_at(&self, at: Point) -> Option<Element>;
    /// 글자가 들어갈 칸.
    fn focused(&self) -> Option<Element>;
    /// 마우스를 그 점에 얹고, 화면이 따라 바뀔 시간을 준다(얹으면 단추의 이름이 바뀌거나 메뉴가 펴지기도 한다).
    fn hover(&self, at: Point) -> DeskResult<()>;
    /// 한다. 마우스 단추나 글쇠를 누르기 바로 앞, 여러 번 누르는 사이, 끄는 도중마다 `may` 에 묻고, 거짓이면 거기서 그만둔다(누른 단추는 놓는다).
    /// 그만둔 까닭은 `may` 를 준 쪽이 안다.
    fn act(&self, act: &Act, may: &dyn Fn() -> bool) -> DeskResult<()>;
    fn open(&self, path: &str) -> DeskResult<()>;
    fn focus(&self, window: u64) -> DeskResult<()>;
    /// PC 앞의 사람이 마지막으로 마우스·글쇠를 만진 뒤 지난 시간. 이 프로그램이 넣은 입력은 세지 않는다. 만진 적이 없으면 `None`.
    fn human_idle(&self) -> Option<Duration>;
    /// 클립보드가 바뀔 때마다 달라지는 값.
    fn clipboard_version(&self) -> u32;
    /// 멈춤이 눌렸는가. 하던 동작을 도중에 끊으려고 본다 — 멈춘 상태를 기억하고 푸는 것은 [`crate::session::Session::halt`] 다.
    fn interrupted(&self) -> bool {
        false
    }
    fn sleep(&self, time: Duration) {
        std::thread::sleep(time);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_person_is_told_apart_from_our_own_input() {
        let at = |x| Some(Point { x, y: 0 });
        let ms = |idle: Option<Duration>| idle.map(|t| t.as_millis());
        let mut touch = Touch::default();
        assert_eq!(touch.idle(1_000, None, at(1)), None);
        // 그 뒤에 마우스를 옮기고 자리를 비웠다. 한참 뒤에 물어도 방금 만진 것이 아니다.
        assert_eq!(ms(touch.idle(61_000, Some(1_500), at(50))), Some(59_500));
        touch.placed(Point { x: 80, y: 0 });
        touch.injected(62_000);
        assert_eq!(ms(touch.idle(62_100, Some(62_010), at(80))), Some(60_600), "what we did ourselves does not count");
        touch.injected(62_105);
        assert_eq!(ms(touch.idle(62_110, Some(62_105), at(81))), Some(0), "someone moved the mouse while we were typing");
        touch.injected(65_000);
        assert_eq!(ms(touch.idle(65_050, Some(65_040), at(81))), Some(10), "a key pressed right between two of ours");
        assert_eq!(ms(touch.idle(70_000, Some(69_000), at(81))), Some(1_000));
        assert_eq!(ms(touch.idle(70_000, Some(70_016), at(81))), Some(0), "an input that came in while we were asking");
        // 시계가 한 바퀴 돌았다.
        touch.injected(u32::MAX - 2_000);
        assert_eq!(ms(touch.idle(500, Some(u32::MAX - 999), at(81))), Some(1_500));
    }
}
