//! 프로그램의 창 둘: 상태 · 맡길 앱 · 시간을 보이는 본 창과, 조작하는 동안 화면 맨 위에 떠 있는 띠([멈춤] · [끝내기]).
//! 무슨 말과 단추를 보일지는 [`crate::screen`] 이 정한다.

use std::cell::{Cell, RefCell};
use std::ffi::OsString;
use std::os::windows::ffi::OsStringExt;
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::sync::Arc;
use std::time::{Duration, Instant};

use windows::core::{w, HSTRING, PCWSTR, PWSTR};
use windows::Win32::Foundation::{COLORREF, HANDLE, HINSTANCE, HWND, LPARAM, LRESULT, RECT, WPARAM};
use windows::Win32::Graphics::Gdi::{
    CreateFontIndirectW, CreateSolidBrush, FillRect, GetMonitorInfoW, MonitorFromWindow, RedrawWindow, SetBkMode, HBRUSH, HDC, HFONT, LOGFONTW, MONITORINFO,
    MONITOR_DEFAULTTOPRIMARY, RDW_ALLCHILDREN, RDW_ERASE, RDW_INVALIDATE, TRANSPARENT,
};
use windows::Win32::System::DataExchange::{CloseClipboard, EmptyClipboard, OpenClipboard, SetClipboardData};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Memory::{GlobalAlloc, GlobalLock, GlobalUnlock, GMEM_MOVEABLE};
use windows::Win32::System::Power::{SetThreadExecutionState, ES_CONTINUOUS, ES_DISPLAY_REQUIRED, ES_SYSTEM_REQUIRED};
use windows::Win32::UI::Controls::Dialogs::{GetOpenFileNameW, OFN_FILEMUSTEXIST, OFN_HIDEREADONLY, OFN_NOCHANGEDIR, OPENFILENAMEW};
use windows::Win32::UI::Controls::*;
use windows::Win32::UI::HiDpi::{AdjustWindowRectExForDpi, GetDpiForWindow, SystemParametersInfoForDpi};
use windows::Win32::UI::Input::KeyboardAndMouse::{EnableWindow, GetFocus};
use windows::Win32::UI::WindowsAndMessaging::*;

use super::http::Http;
use super::{hwnd, vault, windows_list, WinDesktop};
use crate::engine::{Engine, Shown};
use crate::pairing::Pairing;
use crate::rooms::reason;
use crate::screen::{choices, rules, view, Action, Choice, View, DEFAULT_MINUTES, MINUTES};
use crate::store::{load_json, save_json, Folder};

const TITLE: PCWSTR = w!("한데 PC");
const MAIN_CLASS: PCWSTR = w!("HandePc");
const BANNER_CLASS: PCWSTR = w!("HandePcBanner");
const ICON: &[u8] = include_bytes!("../../../web/hande/icons/icon-192.png");

// 적어 두는 것의 이름.
const PAIRING: &str = "pairing";
const APPS: &str = "apps";

/// 보일 것이 달라졌다(다른 스레드가 알린다).
const CHANGED: u32 = WM_APP;

// 누르거나 고를 수 있는 것의 번호. 1 은 Enter 다(IDOK).
const ACTION: usize = 101;
const LIST: usize = 102;
const TIME: usize = 103;
const BEGIN: usize = 104;
const AGAIN: usize = 105;
const HALT: usize = 106;
const END: usize = 107;

// 크기는 모두 96 dpi 에서 잰 것이다.
const MAIN_SIZE: (i32, i32) = (460, 540);
const BANNER_SIZE: (i32, i32) = (640, 36);
const COLUMNS: [i32; 2] = [310, 84];

const CALM: COLORREF = COLORREF(0x00cef4ff); // 옅은 노랑(BGR)
const STOPPED: COLORREF = COLORREF(0x00d5d5fd); // 옅은 빨강
const RESUME_AFTER: Duration = Duration::from_millis(1500);
const SS_NOPREFIX: u32 = 0x80;
const SS_ENDELLIPSIS: u32 = 0x4000;
const CF_UNICODETEXT: u32 = 13;

/// 창 안의 조각 하나와 그 자리.
struct Part {
    window: HWND,
    at: [i32; 4],
    head: bool,
}

struct Ui {
    main: HWND,
    main_parts: Vec<Part>,
    /// 본 창 안쪽의 높이.
    tall: i32,
    headline: HWND,
    detail: HWND,
    action: HWND,
    list: HWND,
    time: HWND,
    begin: HWND,
    again: HWND,
    /// 조작 중에는 감추는 것들: 목록에는 맡기지 않은 앱의 이름도 있다.
    choosing: Vec<HWND>,

    banner: HWND,
    banner_parts: Vec<Part>,
    says: HWND,
    halt: HWND,

    paper: HBRUSH,
    calm: HBRUSH,
    stopped: HBRUSH,

    home: PathBuf,
    vault: Folder,
    paired: Cell<bool>,
    engine: RefCell<Option<Engine>>,
    /// 엔진을 켜지 못한 까닭.
    trouble: RefCell<Option<String>>,
    choices: RefCell<Vec<Choice>>,
    view: RefCell<View>,
    /// 목록을 채우는 중이라 바뀐 표시를 사람이 누른 것으로 세지 않는다.
    filling: Cell<bool>,
    restart: Cell<bool>,
    /// 단추의 글이 [계속] 으로 바뀐 때.
    halted_at: Cell<Option<Instant>>,
}

thread_local!(static UI: RefCell<Option<Rc<Ui>>> = const { RefCell::new(None) });

/// 창을 띄우고 닫힐 때까지 돈다. `file` = 프로그램에 끌어다 놓은 짝짓기 파일.
pub fn run(file: Option<PathBuf>) {
    std::panic::set_hook(Box::new(|what| alert(None, &format!("프로그램에 문제가 생겨 멈췄습니다.\n\n{what}"), MB_ICONERROR)));
    super::use_physical_pixels();
    let Some(home) = std::env::var_os("LOCALAPPDATA").map(|dir| PathBuf::from(dir).join("hande-pc")) else {
        return alert(None, "자료를 둘 폴더를 찾지 못했습니다(LOCALAPPDATA).", MB_ICONERROR);
    };
    let vault = loop {
        if let Some(first) = unsafe { FindWindowW(MAIN_CLASS, None) }.ok().filter(|w| unsafe { IsWindowVisible(*w) }.as_bool()) {
            let _ = unsafe { ShowWindow(first, SW_RESTORE) };
            let _ = unsafe { SetForegroundWindow(first) };
            return;
        }
        match Folder::open(home.clone(), vault::lock, vault::unlock, Duration::from_millis(500)) {
            Ok(vault) => break vault,
            // 먼저 켠 것이 아직 뜨는 중이거나, 오너에게 끝났다고 알리며 닫히는 중이다.
            Err(err) if err.kind() == std::io::ErrorKind::WouldBlock => continue,
            Err(err) => return alert(None, &format!("자료를 둘 폴더를 열지 못했습니다: {err}"), MB_ICONERROR),
        }
    };

    let ui = match Ui::build(home, vault) {
        Ok(ui) => Rc::new(ui),
        Err(err) => return alert(None, &format!("창을 만들지 못했습니다: {err}"), MB_ICONERROR),
    };
    UI.set(Some(ui.clone()));
    ui.open(file);

    let mut message = MSG::default();
    while unsafe { GetMessageW(&mut message, None, 0, 0) }.as_bool() {
        let handled = [ui.main, ui.banner].iter().any(|w| unsafe { IsDialogMessageW(*w, &message) }.as_bool());
        if !handled {
            let _ = unsafe { TranslateMessage(&message) };
            unsafe { DispatchMessageW(&message) };
        }
    }
    if ui.restart.get() {
        let _ = std::env::current_exe().and_then(|me| std::process::Command::new(me).spawn());
    }
}

unsafe extern "system" fn on_message(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    let ui = UI.with_borrow(Clone::clone);
    let answer = ui.and_then(|ui| ui.on(window, message, wparam, lparam));
    answer.unwrap_or_else(|| unsafe { DefWindowProcW(window, message, wparam, lparam) })
}

impl Ui {
    fn build(home: PathBuf, vault: Folder) -> windows::core::Result<Ui> {
        let module: HINSTANCE = unsafe { GetModuleHandleW(None) }?.into();
        let kinds = INITCOMMONCONTROLSEX { dwSize: size_of::<INITCOMMONCONTROLSEX>() as u32, dwICC: ICC_LISTVIEW_CLASSES | ICC_STANDARD_CLASSES };
        let _ = unsafe { InitCommonControlsEx(&kinds) };
        let icon = |size| unsafe { CreateIconFromResourceEx(ICON, true, 0x0003_0000, size, size, LR_DEFAULTCOLOR) }.unwrap_or_default();
        for class in [MAIN_CLASS, BANNER_CLASS] {
            let class = WNDCLASSEXW {
                cbSize: size_of::<WNDCLASSEXW>() as u32,
                lpfnWndProc: Some(on_message),
                hInstance: module,
                hIcon: icon(64),
                hIconSm: icon(32),
                hCursor: unsafe { LoadCursorW(None, IDC_ARROW) }?,
                hbrBackground: unsafe { CreateSolidBrush(COLORREF(0x00ff_ffff)) },
                lpszClassName: class,
                ..Default::default()
            };
            unsafe { RegisterClassExW(&class) };
        }

        let main_style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | WS_CLIPCHILDREN;
        let top = |class, extra, style| unsafe {
            CreateWindowExW(extra, class, TITLE, style, CW_USEDEFAULT, CW_USEDEFAULT, 0, 0, None, None, Some(module), None)
        };
        let main = top(MAIN_CLASS, WS_EX_CONTROLPARENT, main_style)?;
        let banner = top(BANNER_CLASS, WS_EX_TOPMOST | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_CONTROLPARENT, WS_POPUP | WS_BORDER | WS_CLIPCHILDREN)?;

        let (mut main_parts, mut banner_parts) = (Vec::new(), Vec::new());
        let make = |parts: &mut Vec<Part>, parent, class, text: &str, style: u32, id: usize, at| {
            let style = WS_CHILD | WS_VISIBLE | WINDOW_STYLE(style);
            let window = unsafe {
                CreateWindowExW(WINDOW_EX_STYLE(0), class, &HSTRING::from(text), style, 0, 0, 0, 0, Some(parent), Some(HMENU(id as *mut _)), Some(module), None)
            }?;
            parts.push(Part { window, at, head: false });
            Ok::<HWND, windows::core::Error>(window)
        };
        let press = WS_TABSTOP.0;
        // 작은 화면이면 목록을 줄여 맨 아래 단추까지 화면 안에 남긴다. 40 은 제목 줄과 테두리다.
        let (area, dpi) = (work_area(main), unsafe { GetDpiForWindow(main) } as i32);
        let short = (MAIN_SIZE.1 + 40 - (area.bottom - area.top) * 96 / dpi).clamp(0, 140);
        let mut on_main = |class, text: &str, style, id, at| make(&mut main_parts, main, class, text, style, id, at);
        let headline = on_main(WC_STATICW, "", SS_NOPREFIX, 0, [20, 16, 420, 30])?;
        let detail = on_main(WC_STATICW, "", SS_NOPREFIX, 0, [20, 50, 420, 78])?;
        let action = on_main(WC_BUTTONW, "", press, ACTION, [20, 134, 190, 32])?;
        let list_style = press | WS_BORDER.0 | LVS_REPORT | LVS_SINGLESEL | LVS_SHOWSELALWAYS | LVS_NOSORTHEADER;
        let list = on_main(WC_LISTVIEWW, "맡길 앱", list_style, LIST, [20, 180, 420, 212 - short])?;
        let hint = on_main(
            WC_STATICW,
            "지금 열려 있는 앱이 보입니다. 맡길 앱에 표시하세요.\n오른쪽 글을 누르면 「조작」과 「보기만」이 바뀝니다.",
            SS_NOPREFIX, 0, [20, 398 - short, 420, 38],
        )?;
        let how_long = on_main(WC_STATICW, "맡길 시간", SS_NOPREFIX, 0, [20, 453 - short, 70, 22])?;
        let time = on_main(WC_COMBOBOXW, "", press | CBS_DROPDOWNLIST as u32, TIME, [92, 449 - short, 110, 200])?;
        let begin = on_main(WC_BUTTONW, "시작", press, BEGIN, [310, 446 - short, 130, 34])?;
        let again = on_main(WC_BUTTONW, "다른 짝짓기 파일 열기", press, AGAIN, [20, 496 - short, 190, 28])?;
        let mut on_banner = |class, text: &str, style, id, at| make(&mut banner_parts, banner, class, text, style, id, at);
        let says = on_banner(WC_STATICW, "", SS_NOPREFIX | SS_ENDELLIPSIS, 0, [14, 8, 440, 20])?;
        let halt = on_banner(WC_BUTTONW, "멈춤", press, HALT, [462, 4, 82, 27])?;
        on_banner(WC_BUTTONW, "끝내기", press, END, [550, 4, 82, 27])?;
        main_parts[0].head = true;

        for minutes in MINUTES {
            send_text(time, CB_ADDSTRING, 0, &if minutes % 60 == 0 { format!("{}시간", minutes / 60) } else { format!("{minutes}분") });
        }
        let usual = MINUTES.iter().position(|m| *m == DEFAULT_MINUTES).unwrap_or(0);
        send(time, CB_SETCURSEL, usual, 0);
        let _ = unsafe { SetWindowTheme(list, w!("Explorer"), None) };
        send(list, LVM_SETEXTENDEDLISTVIEWSTYLE, 0, (LVS_EX_CHECKBOXES | LVS_EX_FULLROWSELECT | LVS_EX_DOUBLEBUFFER) as isize);
        for (i, title) in ["앱", "맡길 일"].iter().enumerate() {
            let mut title = wide(title);
            let column = LVCOLUMNW { mask: LVCF_TEXT, pszText: PWSTR(title.as_mut_ptr()), ..Default::default() };
            send(list, LVM_INSERTCOLUMNW, i, &column as *const LVCOLUMNW as isize);
        }

        let before = load_json::<Vec<Choice>>(&vault, APPS).ok().flatten().unwrap_or_default();
        Ok(Ui {
            main, main_parts, tall: MAIN_SIZE.1 - short, headline, detail, action, list, time, begin, again, choosing: vec![list, hint, how_long, time],
            banner, banner_parts, says, halt,
            paper: unsafe { CreateSolidBrush(COLORREF(0x00ff_ffff)) },
            calm: unsafe { CreateSolidBrush(CALM) },
            stopped: unsafe { CreateSolidBrush(STOPPED) },
            home, vault, paired: Cell::new(false), engine: RefCell::default(), trouble: RefCell::default(), choices: RefCell::new(before),
            view: RefCell::default(), filling: Cell::new(false), restart: Cell::new(false), halted_at: Cell::new(None),
        })
    }

    /// 처음 한 번: 자리를 잡아 보이고, 짝지은 PC 면 바로 잇는다.
    fn open(&self, file: Option<PathBuf>) {
        let dpi = unsafe { GetDpiForWindow(self.main) } as i32;
        let mut size = RECT { left: 0, top: 0, right: MAIN_SIZE.0 * dpi / 96, bottom: self.tall * dpi / 96 };
        let style = WINDOW_STYLE(unsafe { GetWindowLongPtrW(self.main, GWL_STYLE) } as u32);
        let _ = unsafe { AdjustWindowRectExForDpi(&mut size, style, false, WS_EX_CONTROLPARENT, dpi as u32) };
        let area = work_area(self.main);
        let (width, height) = (size.right - size.left, size.bottom - size.top);
        let at = (area.left + (area.right - area.left - width) / 2, area.top + (area.bottom - area.top - height) / 2);
        let _ = unsafe { SetWindowPos(self.main, None, at.0, at.1.max(area.top), width, height, SWP_NOZORDER) };
        self.arrange(self.main, &self.main_parts, unsafe { GetDpiForWindow(self.main) } as i32);
        let list = choices(&self.choices.borrow(), &windows_list::open_apps());
        self.choices.replace(list);
        self.fill();

        match load_json::<Pairing>(&self.vault, PAIRING) {
            Ok(Some(pairing)) => self.connect(pairing),
            Ok(None) => self.render(),
            Err(_) => {
                self.trouble.replace(Some("적어 둔 짝짓기를 읽을 수 없습니다. 짝짓기 파일을 다시 열어 주세요.".into()));
                self.render();
            }
        }
        let _ = unsafe { ShowWindow(self.main, SW_SHOWNORMAL) };
        if let Some(file) = file {
            self.adopt(&file);
        }
    }

    /// 띠를 `beside` 창이 있는 화면의 위 가운데(또는 `at`)에, 그 화면의 배율로 놓는다. 단추가 화면 밖에 있으면 멈출 수 없다.
    fn place_banner(&self, beside: HWND, at: Option<(i32, i32)>) {
        let area = work_area(beside);
        if at.is_none() {
            // 배율은 창이 그 화면에 올라간 뒤에야 바뀐다.
            let _ = unsafe { SetWindowPos(self.banner, None, area.left, area.top, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE) };
        }
        // 세워 둔 모니터처럼 좁으면 줄여서라도 단추를 다 넣는다.
        let dpi = (unsafe { GetDpiForWindow(self.banner) } as i32).min((area.right - area.left) * 96 / BANNER_SIZE.0);
        let (width, height) = (BANNER_SIZE.0 * dpi / 96, BANNER_SIZE.1 * dpi / 96);
        let (x, y) = at.unwrap_or((area.left + (area.right - area.left - width) / 2, area.top));
        let (x, y) = (x.min(area.right - width).max(area.left), y.min(area.bottom - height).max(area.top));
        let _ = unsafe { SetWindowPos(self.banner, Some(HWND_TOPMOST), x, y, width, height, SWP_NOACTIVATE) };
        self.arrange(self.banner, &self.banner_parts, dpi);
    }

    /// 글자와 조각을 배율에 맞춘다.
    fn arrange(&self, window: HWND, parts: &[Part], dpi: i32) {
        let (body, head) = fonts(dpi as u32);
        let scaled = |v: i32| v * dpi / 96;
        for part in parts {
            let [x, y, width, height] = part.at.map(scaled);
            let _ = unsafe { SetWindowPos(part.window, None, x, y, width, height, SWP_NOZORDER | SWP_NOACTIVATE) };
            // 배율이 다른 화면으로 옮길 때마다 글꼴 둘이 새로 생긴다. 몇 번뿐이라 옛것은 끝날 때까지 둔다.
            send(part.window, WM_SETFONT, if part.head { head } else { body }.0 as usize, 1);
        }
        if window == self.main {
            for (i, width) in COLUMNS.iter().enumerate() {
                send(self.list, LVM_SETCOLUMNWIDTH, i, scaled(*width) as isize);
            }
        }
    }

    // ---- 창이 받는 것 ----

    fn on(&self, window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> Option<LRESULT> {
        match message {
            CHANGED => self.render(),
            WM_COMMAND => {
                self.pressed(wparam.0 & 0xffff, (wparam.0 >> 16) as u32);
                self.render(); // 누른 것이 바로 보이게
            }
            WM_NOTIFY => self.listed(lparam),
            WM_ACTIVATE if window == self.main && wparam.0 & 0xffff != 0 => {
                self.look_for_apps();
                return None;
            }
            WM_CTLCOLORSTATIC | WM_CTLCOLORBTN => {
                unsafe { SetBkMode(HDC(wparam.0 as *mut _), TRANSPARENT) };
                return Some(LRESULT(self.brush(window).0 as isize));
            }
            WM_ERASEBKGND if window == self.banner => {
                let mut area = RECT::default();
                let _ = unsafe { GetClientRect(window, &mut area) };
                unsafe { FillRect(HDC(wparam.0 as *mut _), &area, self.brush(window)) };
                return Some(LRESULT(1));
            }
            // 띠는 아무 데나 잡고 옮길 수 있고, 눌러도 쓰던 창이 앞에 남는다.
            WM_NCHITTEST if window == self.banner => return Some(LRESULT(HTCAPTION as isize)),
            WM_MOUSEACTIVATE if window == self.banner => return Some(LRESULT(MA_NOACTIVATE as isize)),
            WM_DPICHANGED if window == self.banner => {
                let to = unsafe { &*(lparam.0 as *const RECT) };
                self.place_banner(self.banner, Some((to.left, to.top)));
            }
            // 모니터를 떼거나 해상도를 바꿨다.
            WM_DISPLAYCHANGE if window == self.banner => {
                let now = area_of(self.banner);
                self.place_banner(self.banner, Some((now.left, now.top)));
            }
            WM_DPICHANGED => {
                let to = unsafe { &*(lparam.0 as *const RECT) };
                let _ = unsafe {
                    SetWindowPos(window, None, to.left, to.top, to.right - to.left, to.bottom - to.top, SWP_NOZORDER | SWP_NOACTIVATE)
                };
                self.arrange(window, &self.main_parts, unsafe { GetDpiForWindow(window) } as i32);
            }
            WM_CLOSE => self.close(),
            WM_ENDSESSION if wparam.0 != 0 => self.stop(),
            WM_DESTROY if window == self.main => unsafe { PostQuitMessage(0) },
            _ => return None,
        }
        Some(LRESULT(0))
    }

    fn brush(&self, window: HWND) -> HBRUSH {
        match &self.view.borrow().banner {
            _ if window == self.main => self.paper,
            Some(banner) if banner.halted => self.stopped,
            _ => self.calm,
        }
    }

    fn pressed(&self, id: usize, code: u32) {
        if id == IDOK.0 as usize {
            // Enter: 목록에 있으면 그 줄의 「맡길 일」을 바꾼다.
            let row = send(self.list, LVM_GETNEXTITEM, usize::MAX, LVNI_FOCUSED as isize);
            if unsafe { GetFocus() } == self.list && row >= 0 {
                self.switch(row as usize);
            }
            return;
        }
        if code != BN_CLICKED {
            return;
        }
        let banner = self.view.borrow().banner.clone();
        let engine = self.engine.borrow();
        match (id, banner, &*engine) {
            (ACTION, ..) => {
                drop(engine);
                self.act();
            }
            (AGAIN, ..) => {
                drop(engine);
                self.ask_for_file();
            }
            (BEGIN, None, Some(engine)) => {
                let picked = self.choices.borrow();
                let _ = save_json(&self.vault, APPS, &*picked);
                let at = send(self.time, CB_GETCURSEL, 0, 0) as usize;
                engine.begin(rules(&picked), MINUTES.get(at).copied().unwrap_or(DEFAULT_MINUTES));
            }
            (BEGIN | END, Some(_), Some(engine)) => engine.end(),
            // [멈춤] 을 두 번 누른 것이 [계속] 이 되지 않게, 단추의 글이 막 바뀐 동안은 듣지 않는다.
            (HALT, Some(banner), Some(engine)) if banner.halted => {
                if self.halted_at.get().is_none_or(|at| at.elapsed() >= RESUME_AFTER) {
                    engine.resume();
                }
            }
            (HALT, Some(banner), Some(engine)) if !banner.stopping => engine.halt(),
            _ => {}
        }
    }

    /// 상태 글 아래의 단추.
    fn act(&self) {
        let action = self.view.borrow().action.clone();
        match action {
            Some(Action::OpenPairing) => self.ask_for_file(),
            Some(Action::CopyRecord(record)) => {
                let text = serde_json::to_string(&record).unwrap_or_default();
                if copy(self.main, &text) {
                    alert(Some(self.main), "등록 기록을 복사했습니다. 한데를 운영하는 분에게 붙여 넣어 보내 주세요.", MB_ICONINFORMATION);
                } else {
                    alert(Some(self.main), "복사하지 못했습니다. 다시 눌러 주세요.", MB_ICONWARNING);
                }
            }
            Some(Action::TrustOwners) => {
                if let Some(engine) = &*self.engine.borrow() {
                    engine.trust_owners();
                }
            }
            None => {}
        }
    }

    // ---- 짝짓기와 연결 ----

    fn ask_for_file(&self) {
        let mut path = [0u16; 2048];
        let mut ask = OPENFILENAMEW {
            lStructSize: size_of::<OPENFILENAMEW>() as u32,
            hwndOwner: self.main,
            lpstrFilter: w!("짝짓기 파일\0*.json\0모든 파일\0*.*\0"),
            lpstrFile: PWSTR(path.as_mut_ptr()),
            nMaxFile: path.len() as u32,
            Flags: OFN_FILEMUSTEXIST | OFN_HIDEREADONLY | OFN_NOCHANGEDIR,
            ..Default::default()
        };
        if unsafe { GetOpenFileNameW(&mut ask) }.as_bool() {
            let end = path.iter().position(|c| *c == 0).unwrap_or(path.len());
            self.adopt(Path::new(&OsString::from_wide(&path[..end])));
        }
    }

    fn adopt(&self, file: &Path) {
        let read = std::fs::read_to_string(file).map_err(|err| format!("파일을 읽지 못했습니다: {err}")).and_then(|text| Pairing::read(&text));
        let pairing = match read {
            Ok(pairing) => pairing,
            Err(why) => return alert(Some(self.main), &why, MB_ICONWARNING),
        };
        let before = self.paired.get();
        if before && !confirm(self.main, "이미 짝지은 PC입니다. 이 파일의 짝짓기로 바꿀까요?") {
            return;
        }
        if let Err(err) = save_json(&self.vault, PAIRING, &pairing) {
            return alert(Some(self.main), &format!("짝짓기를 적어 두지 못했습니다: {}", reason(&err)), MB_ICONERROR);
        }
        let question = format!(
            "짝짓기를 적어 두었습니다.\n\n이 파일에는 릴레이에 들어가는 출입증이 있어 남겨 두면 위험합니다. 파일을 지울까요?\n{}",
            file.display()
        );
        if confirm(self.main, &question) {
            if let Err(err) = std::fs::remove_file(file) {
                alert(Some(self.main), &format!("파일을 지우지 못했습니다. 직접 지워 주세요: {err}"), MB_ICONWARNING);
            }
        }
        if before {
            // 옛 연결은 기다리던 것이 돌아와야 끝난다. 새로 켜는 편이 빠르고 확실하다.
            self.restart.set(true);
            let _ = unsafe { DestroyWindow(self.main) };
        } else {
            self.connect(pairing);
        }
    }

    fn connect(&self, pairing: Pairing) {
        self.paired.set(true);
        match self.start(pairing) {
            Ok(engine) => {
                self.engine.replace(Some(engine));
                self.trouble.replace(None);
            }
            Err(why) => {
                self.trouble.replace(Some(why));
            }
        }
        self.render();
    }

    fn start(&self, pairing: Pairing) -> Result<Engine, String> {
        let dir = self.home.join(format!("device-{}", pairing.device));
        let store = Folder::open(dir, vault::lock, vault::unlock, Duration::from_secs(5)).map_err(|err| format!("열쇠를 둔 폴더를 열지 못했습니다: {err}"))?;
        let http = Http::new(&pairing).map_err(|err| reason(&err))?;
        let main = self.main.0 as usize as u64;
        let changed = move |_: &Shown| {
            let _ = unsafe { PostMessageW(Some(hwnd(main)), CHANGED, WPARAM(0), LPARAM(0)) };
        };
        Engine::start(pairing, Arc::new(http), Arc::new(store), WinDesktop::new, changed).map_err(|err| reason(&err))
    }

    /// 조작 중이었으면 끝내고 오너에게 알릴 때까지 기다린다.
    fn stop(&self) {
        let engine = self.engine.take();
        if let Some(engine) = engine {
            engine.close();
        }
    }

    fn close(&self) {
        for window in [self.main, self.banner] {
            let _ = unsafe { ShowWindow(window, SW_HIDE) };
        }
        self.stop();
        let _ = unsafe { DestroyWindow(self.main) };
    }

    // ---- 보이기 ----

    fn render(&self) {
        let shown = match &*self.engine.borrow() {
            Some(engine) => engine.shown(),
            None => Shown { trouble: self.trouble.borrow().clone(), ..Shown::default() },
        };
        let next = view(self.paired.get(), &shown);
        let before = self.view.replace(next.clone());
        if before == next {
            return;
        }
        set_text(self.headline, &before.headline, &next.headline);
        set_text(self.detail, &before.detail, &next.detail);
        let label = |view: &View| view.action.as_ref().map_or("", Action::label);
        set_text(self.action, label(&before), label(&next));
        show(self.action, next.action.is_some());
        let running = next.banner.is_some();
        self.choosing.iter().for_each(|part| show(*part, !running));
        show(self.again, !running && self.paired.get());
        set_text(self.begin, "", if running { "끝내기" } else { "시작" });
        let _ = unsafe { EnableWindow(self.begin, running || next.can_begin) };

        if let Some(banner) = &next.banner {
            if banner.halted && !before.banner.as_ref().is_some_and(|b| b.halted) {
                self.halted_at.set(Some(Instant::now()));
            }
            set_text(self.says, "", &banner.text);
            set_text(self.halt, "", if banner.halted { "계속" } else { "멈춤" });
            let _ = unsafe { RedrawWindow(Some(self.banner), None, None, RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN) };
        }
        match (before.banner.is_some(), running) {
            (false, true) => {
                unsafe { SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED) };
                self.place_banner(self.main, None);
                let _ = unsafe { ShowWindow(self.main, SW_MINIMIZE) };
                let _ = unsafe { ShowWindow(self.banner, SW_SHOWNOACTIVATE) };
            }
            (true, false) => {
                unsafe { SetThreadExecutionState(ES_CONTINUOUS) };
                let _ = unsafe { ShowWindow(self.banner, SW_HIDE) };
                let _ = unsafe { ShowWindow(self.main, SW_SHOWNOACTIVATE) };
            }
            _ => {}
        }
    }

    // ---- 맡길 앱 목록 ----

    /// 이 창을 볼 때마다 지금 열린 앱으로 고친다.
    fn look_for_apps(&self) {
        let next = choices(&self.choices.borrow(), &windows_list::open_apps());
        if *self.choices.borrow() != next {
            self.choices.replace(next);
            self.fill();
        }
    }

    fn fill(&self) {
        self.filling.set(true);
        send(self.list, LVM_DELETEALLITEMS, 0, 0);
        for (row, choice) in self.choices.borrow().iter().enumerate() {
            let mut label = wide(&choice.label);
            let item = LVITEMW { mask: LVIF_TEXT, iItem: row as i32, pszText: PWSTR(label.as_mut_ptr()), ..Default::default() };
            send(self.list, LVM_INSERTITEMW, 0, &item as *const LVITEMW as isize);
            self.show_mode(row, choice);
            // 표시 그림의 번호: 1 = 비었다, 2 = 표시했다.
            let state = LIST_VIEW_ITEM_STATE_FLAGS(if choice.chosen { 2 << 12 } else { 1 << 12 });
            let item = LVITEMW { stateMask: LVIS_STATEIMAGEMASK, state, ..Default::default() };
            send(self.list, LVM_SETITEMSTATE, row, &item as *const LVITEMW as isize);
        }
        self.filling.set(false);
    }

    fn show_mode(&self, row: usize, choice: &Choice) {
        let mut text = wide(choice.mode_label());
        let item = LVITEMW { iSubItem: 1, pszText: PWSTR(text.as_mut_ptr()), ..Default::default() };
        send(self.list, LVM_SETITEMTEXTW, row, &item as *const LVITEMW as isize);
    }

    fn switch(&self, row: usize) {
        let changed = self.choices.borrow_mut().get_mut(row).map(|choice| {
            choice.view_only = !choice.view_only;
            choice.clone()
        });
        if let Some(choice) = changed {
            self.show_mode(row, &choice);
        }
    }

    fn listed(&self, lparam: LPARAM) {
        // 목록만 알림을 보낸다. 무슨 알림인지 보고 그 모양으로 읽는다.
        let head = unsafe { &*(lparam.0 as *const NMHDR) };
        if head.hwndFrom != self.list {
            return;
        }
        match head.code {
            NM_CLICK => {
                let hit = unsafe { &*(lparam.0 as *const NMITEMACTIVATE) };
                if hit.iItem >= 0 && hit.iSubItem == 1 {
                    self.switch(hit.iItem as usize);
                }
            }
            LVN_ITEMCHANGED if !self.filling.get() => {
                let item = unsafe { &*(lparam.0 as *const NMLISTVIEW) };
                let (was, now) = ((item.uOldState >> 12) & 0xf, (item.uNewState >> 12) & 0xf);
                if now != 0 && now != was {
                    if let Some(choice) = self.choices.borrow_mut().get_mut(item.iItem as usize) {
                        choice.chosen = now == 2;
                    }
                }
            }
            _ => {}
        }
    }
}

// ---- 윈도우에 시키는 작은 일 ----

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}

fn send(window: HWND, message: u32, wparam: usize, lparam: isize) -> isize {
    unsafe { SendMessageW(window, message, Some(WPARAM(wparam)), Some(LPARAM(lparam))) }.0
}

fn send_text(window: HWND, message: u32, wparam: usize, text: &str) {
    send(window, message, wparam, wide(text).as_ptr() as isize);
}

fn set_text(window: HWND, before: &str, now: &str) {
    if before != now {
        let _ = unsafe { SetWindowTextW(window, &HSTRING::from(now)) };
    }
}

fn show(window: HWND, visible: bool) {
    let _ = unsafe { ShowWindow(window, if visible { SW_SHOWNOACTIVATE } else { SW_HIDE }) };
}

fn alert(owner: Option<HWND>, text: &str, icon: MESSAGEBOX_STYLE) {
    unsafe { MessageBoxW(owner, &HSTRING::from(text), TITLE, MB_OK | icon) };
}

fn confirm(owner: HWND, question: &str) -> bool {
    unsafe { MessageBoxW(Some(owner), &HSTRING::from(question), TITLE, MB_YESNO | MB_ICONQUESTION) == IDYES }
}

fn work_area(window: HWND) -> RECT {
    let mut info = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
    let _ = unsafe { GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTOPRIMARY), &mut info) };
    info.rcWork
}

fn area_of(window: HWND) -> RECT {
    let mut area = RECT::default();
    let _ = unsafe { GetWindowRect(window, &mut area) };
    area
}

/// 윈도우가 쓰는 글꼴과, 제목에 쓸 더 크고 굵은 것.
fn fonts(dpi: u32) -> (HFONT, HFONT) {
    let mut metrics = NONCLIENTMETRICSW { cbSize: size_of::<NONCLIENTMETRICSW>() as u32, ..Default::default() };
    let into = Some((&mut metrics as *mut NONCLIENTMETRICSW).cast());
    let _ = unsafe { SystemParametersInfoForDpi(SPI_GETNONCLIENTMETRICS.0, size_of::<NONCLIENTMETRICSW>() as u32, into, 0, dpi) };
    let body = metrics.lfMessageFont;
    let head = LOGFONTW { lfHeight: body.lfHeight * 3 / 2, lfWeight: 600, ..body };
    unsafe { (CreateFontIndirectW(&body), CreateFontIndirectW(&head)) }
}

fn copy(owner: HWND, text: &str) -> bool {
    let text = wide(text);
    let put = || -> windows::core::Result<()> {
        unsafe {
            OpenClipboard(Some(owner))?;
            let done = (|| {
                EmptyClipboard()?;
                let memory = GlobalAlloc(GMEM_MOVEABLE, size_of_val(text.as_slice()))?;
                let at = GlobalLock(memory).cast::<u16>();
                if at.is_null() {
                    return Err(windows::core::Error::from_thread());
                }
                at.copy_from_nonoverlapping(text.as_ptr(), text.len());
                let _ = GlobalUnlock(memory);
                // 여기서부터 그 자리는 클립보드의 것이다.
                SetClipboardData(CF_UNICODETEXT, Some(HANDLE(memory.0))).map(drop)
            })();
            let _ = CloseClipboard();
            done
        }
    };
    put().is_ok()
}
