//! 윈도우 구현. 조작할 화면: 캡처(GDI), 그림 압축(WIC), 창 목록(Win32), 화면 요소 이름(UI Automation), 입력(SendInput).
//! 프로그램 자신: 창([`window`]), 릴레이 연결([`http`]), 적어 두는 것의 자물쇠([`vault`]).
//!
//! 화면을 만지는 쪽은 시키는 것만 한다 — 해도 되는지는 [`crate::session`] 이 먼저 거른다. 관리자 권한을 요구하지 않으므로
//! 관리자 권한 창과 권한 확인 화면은 윈도우가 막아 준다(보이지도 눌리지도 않는다).

#[allow(non_upper_case_globals)] // UIA 상수 이름은 윈도우가 정한 그대로다
mod element;
pub mod http;
mod input;
mod picture;
pub mod vault;
pub mod window;
mod windows_list;

use std::cell::RefCell;
use std::sync::Arc;
use std::time::Duration;

use windows::core::HSTRING;
use windows::Win32::Foundation::{HWND, POINT};
use windows::Win32::Graphics::Gdi::{GetMonitorInfoW, MonitorFromPoint, MonitorFromWindow, MONITORINFO, MONITOR_DEFAULTTOPRIMARY};
use windows::Win32::Graphics::Imaging::{CLSID_WICImagingFactory, IWICImagingFactory};
use windows::Win32::System::Com::{CoCreateInstance, CoInitializeEx, CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED};
use windows::Win32::System::DataExchange::GetClipboardSequenceNumber;
use windows::Win32::System::SystemInformation::GetTickCount;
use windows::Win32::UI::HiDpi::{SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2};
use windows::Win32::UI::Input::KeyboardAndMouse::{GetLastInputInfo, LASTINPUTINFO};
use windows::Win32::UI::Shell::ShellExecuteW;
use windows::Win32::UI::WindowsAndMessaging::{
    GetAncestor, GetCursorPos, GetForegroundWindow, IsIconic, SetForegroundWindow, ShowWindowAsync, WindowFromPoint, GA_ROOT, SW_RESTORE, SW_SHOWNORMAL,
};

use crate::desktop::{Act, Brake, DeskError, DeskResult, Desktop, Picture, Touch, Window};
use crate::geometry::{Pixels, Point, Rect};
use crate::policy::Element;

pub(crate) fn os_error(what: &str) -> impl Fn(windows::core::Error) -> DeskError + '_ {
    move |e| DeskError(format!("{what}: 0x{:08X}", e.code().0))
}

pub(crate) fn hwnd(id: u64) -> HWND {
    HWND(id as usize as *mut core::ffi::c_void)
}

pub(crate) fn id_of(hwnd: HWND) -> Option<u64> {
    if hwnd.0.is_null() { None } else { Some(hwnd.0 as usize as u64) }
}

/// 좌표를 화면의 실제 픽셀로 받는다. 창을 하나라도 만들기 전, 프로그램 맨 처음에 한 번 부른다.
pub fn use_physical_pixels() {
    // 매니페스트(`hande-pc.manifest`)가 이미 정했으면 실패한다 — 그대로 둔다. 매니페스트 없이 만든 시험 프로그램을 위한 것이다.
    let _ = unsafe { SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) };
}

/// 한 스레드에서 만들고 쓴다(COM 객체를 든다).
pub struct WinDesktop {
    imaging: IWICImagingFactory,
    reader: element::Reader,
    brake: Arc<Brake>,
    touch: RefCell<Touch>,
}

impl WinDesktop {
    pub fn new(brake: Arc<Brake>) -> DeskResult<WinDesktop> {
        // 같은 스레드에서 두 번째부터는 S_FALSE, 다른 방식으로 시작돼 있으면 RPC_E_CHANGED_MODE — 둘 다 쓸 수 있다.
        let _ = unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) };
        let imaging = unsafe { CoCreateInstance(&CLSID_WICImagingFactory, None, CLSCTX_INPROC_SERVER) }.map_err(os_error("imaging"))?;
        Ok(WinDesktop {
            imaging,
            reader: element::Reader::new()?,
            brake,
            touch: RefCell::default(),
        })
    }

    fn hand<'a>(&'a self, may: &'a dyn Fn() -> bool) -> input::Hand<'a> {
        input::Hand { touch: &self.touch, may }
    }
}

/// 누구의 것이든 마지막 입력에 찍힌 시각.
fn last_input() -> Option<u32> {
    let mut info = LASTINPUTINFO { cbSize: size_of::<LASTINPUTINFO>() as u32, dwTime: 0 };
    unsafe { GetLastInputInfo(&mut info) }.as_bool().then_some(info.dwTime)
}

fn idle(touch: &RefCell<Touch>) -> Option<Duration> {
    let last = last_input();
    touch.borrow_mut().idle(unsafe { GetTickCount() }, last, cursor())
}

fn window_at(at: Point) -> Option<u64> {
    let hit = unsafe { WindowFromPoint(POINT { x: at.x, y: at.y }) };
    if hit.0.is_null() { None } else { id_of(unsafe { GetAncestor(hit, GA_ROOT) }) }
}

fn cursor() -> Option<Point> {
    let mut at = POINT::default();
    unsafe { GetCursorPos(&mut at) }.ok().map(|()| Point { x: at.x, y: at.y })
}

impl Desktop for WinDesktop {
    fn screen(&self) -> DeskResult<Rect> {
        let front = unsafe { GetForegroundWindow() };
        let monitor = if front.0.is_null() {
            unsafe { MonitorFromPoint(POINT { x: 0, y: 0 }, MONITOR_DEFAULTTOPRIMARY) }
        } else {
            unsafe { MonitorFromWindow(front, MONITOR_DEFAULTTOPRIMARY) }
        };
        let mut info = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
        if !unsafe { GetMonitorInfoW(monitor, &mut info) }.as_bool() {
            return Err(DeskError("monitor".into()));
        }
        let r = info.rcMonitor;
        Ok(Rect::new(r.left, r.top, r.right, r.bottom))
    }

    fn windows(&self) -> DeskResult<Vec<Window>> {
        windows_list::visible()
    }

    fn foreground(&self) -> Option<u64> {
        let front = unsafe { GetForegroundWindow() };
        id_of(unsafe { GetAncestor(front, GA_ROOT) })
    }

    fn window_at(&self, at: Point) -> Option<u64> {
        window_at(at)
    }

    fn capture(&self, area: Rect) -> DeskResult<Pixels> {
        picture::capture(area)
    }

    fn encode(&self, pixels: &Pixels, width: u32, height: u32) -> DeskResult<Picture> {
        picture::encode(&self.imaging, pixels, width, height)
    }

    fn element_at(&self, at: Point) -> Option<Element> {
        self.reader.at(at)
    }

    fn focused(&self) -> Option<Element> {
        self.reader.focused()
    }

    fn hover(&self, at: Point) -> DeskResult<()> {
        self.hand(&|| true).hover(at)
    }

    fn act(&self, act: &Act, may: &dyn Fn() -> bool) -> DeskResult<()> {
        self.hand(may).act(act)
    }

    fn open(&self, path: &str) -> DeskResult<()> {
        let result = unsafe {
            ShellExecuteW(None, &HSTRING::from("open"), &HSTRING::from(path), None, None, SW_SHOWNORMAL)
        };
        // 32 보다 크면 성공(ShellExecute 의 약속).
        if result.0 as usize > 32 { Ok(()) } else { Err(DeskError(format!("open: {}", result.0 as usize))) }
    }

    fn focus(&self, window: u64) -> DeskResult<()> {
        let target = hwnd(window);
        if unsafe { IsIconic(target) }.as_bool() {
            // 답하지 않는 앱을 기다리지 않는다.
            let _ = unsafe { ShowWindowAsync(target, SW_RESTORE) };
        }
        for attempt in 0..2 {
            let _ = unsafe { SetForegroundWindow(target) };
            for _ in 0..10 {
                if self.foreground() == Some(window) {
                    return Ok(());
                }
                self.sleep(Duration::from_millis(30));
            }
            if attempt == 0 {
                // 윈도우는 뒤에 있는 프로그램이 창을 앞으로 가져오는 것을 막는다. Alt 를 한 번 눌렀다 떼면 그 잠금이 풀린다.
                self.hand(&|| true).tap_alt()?;
            }
        }
        Err(DeskError("focus".into()))
    }

    fn human_idle(&self) -> Option<Duration> {
        idle(&self.touch)
    }

    fn clipboard_version(&self) -> u32 {
        unsafe { GetClipboardSequenceNumber() }
    }

    fn interrupted(&self) -> bool {
        self.brake.is_on()
    }
}
