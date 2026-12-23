//! 화면과 손 — 운영체제가 해 주는 일의 목록. 판정과 순서는 [`crate::session`] 이 하고, 여기 구현은 시키는 것만 한다.
//!
//! 윈도우 구현은 `win` 모듈, 시험용 가짜는 `tests/support` 에 있다.

use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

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
    fn act(&self, act: &Act) -> DeskResult<()>;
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
