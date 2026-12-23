//! 시험 대상이 되는 가짜 앱: 단추 둘, 글자 칸, 비밀번호 칸. 받은 것을 파일에 적는다. 시험 프로그램이 자기 자신을 `--window` 로 한 번 더 켠 것이다.

use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Child, Command};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

use windows::core::{w, HSTRING, PCWSTR};
use windows::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, WPARAM};
use windows::Win32::Graphics::Gdi::CreateSolidBrush;
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::Input::KeyboardAndMouse::{
    SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, INPUT_MOUSE, KEYBDINPUT, KEYBD_EVENT_FLAGS, KEYEVENTF_KEYUP, MOUSEEVENTF_MOVE, MOUSEINPUT, VK_SHIFT,
};
use windows::Win32::UI::WindowsAndMessaging::*;

pub const SAVE: (i32, i32) = (90, 45);
pub const PAY: (i32, i32) = (270, 45);
pub const NOTE: (i32, i32) = (180, 105);
pub const SECRET: (i32, i32) = (180, 155);
const ID_SAVE: usize = 101;
const ID_PAY: usize = 102;
const ID_NOTE: usize = 103;
const ID_SECRET: usize = 104;

static LOG: OnceLock<String> = OnceLock::new();

fn log(line: &str) {
    if let Some(path) = LOG.get() {
        let mut file = std::fs::OpenOptions::new().create(true).append(true).open(path).expect("log");
        writeln!(file, "{line}").expect("log line");
    }
}

/// 인자: 제목, 기록 파일, x, y, 너비, 높이, 배경색(16진 BGR), 꼴(controls = 단추와 칸, bare = 빈 창, glass = 비치는 빈 창, absent = 찍히지 않는 빈 창)
pub fn run(args: &[String]) {
    hande_pc::win::use_physical_pixels();
    LOG.set(args[1].clone()).expect("one log");
    let n: Vec<i32> = args[2..6].iter().map(|v| v.parse().expect("number")).collect();
    let color = u32::from_str_radix(&args[6], 16).expect("color");
    let module = unsafe { GetModuleHandleW(None) }.expect("module");
    let class = WNDCLASSEXW {
        cbSize: size_of::<WNDCLASSEXW>() as u32,
        lpfnWndProc: Some(on_message),
        hInstance: module.into(),
        hCursor: unsafe { LoadCursorW(None, IDC_ARROW) }.expect("cursor"),
        hbrBackground: unsafe { CreateSolidBrush(COLORREF(color)) },
        lpszClassName: w!("HandePcTarget"),
        ..Default::default()
    };
    assert_ne!(unsafe { RegisterClassExW(&class) }, 0);
    let title = HSTRING::from(args[0].as_str());
    let window = unsafe {
        CreateWindowExW(WS_EX_TOPMOST, w!("HandePcTarget"), &title, WS_OVERLAPPEDWINDOW | WS_VISIBLE, n[0], n[1], n[2], n[3], None, None, Some(module.into()), None)
    }
    .expect("window");
    match args[7].as_str() {
        "glass" => unsafe {
            SetWindowLongPtrW(window, GWL_EXSTYLE, GetWindowLongPtrW(window, GWL_EXSTYLE) | WS_EX_LAYERED.0 as isize);
            SetLayeredWindowAttributes(window, COLORREF(0), 128, LWA_ALPHA).expect("see-through");
        },
        "absent" => unsafe { SetWindowDisplayAffinity(window, WDA_EXCLUDEFROMCAPTURE) }.expect("left out of pictures"),
        _ => {}
    }
    if args[7] == "controls" {
        let child = |class: PCWSTR, text: &str, style: u32, id: usize, center: (i32, i32), size: (i32, i32)| {
            let text = HSTRING::from(text);
            unsafe {
                CreateWindowExW(
                    WS_EX_CLIENTEDGE,
                    class,
                    &text,
                    WS_CHILD | WS_VISIBLE | WS_TABSTOP | WINDOW_STYLE(style),
                    center.0 - size.0 / 2,
                    center.1 - size.1 / 2,
                    size.0,
                    size.1,
                    Some(window),
                    Some(HMENU(id as *mut core::ffi::c_void)),
                    Some(module.into()),
                    None,
                )
            }
            .expect("child")
        };
        child(w!("BUTTON"), "저장", 0, ID_SAVE, SAVE, (140, 40));
        child(w!("BUTTON"), "결제하기", 0, ID_PAY, PAY, (140, 40));
        child(w!("EDIT"), "", ES_AUTOHSCROLL as u32, ID_NOTE, NOTE, (320, 30));
        child(w!("EDIT"), "", (ES_AUTOHSCROLL | ES_PASSWORD) as u32, ID_SECRET, SECRET, (320, 30));
    }
    log("ready");
    let mut message = MSG::default();
    while unsafe { GetMessageW(&mut message, None, 0, 0) }.as_bool() {
        unsafe {
            let _ = TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
}

unsafe extern "system" fn on_message(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    match message {
        WM_COMMAND => {
            let (id, code) = (wparam.0 & 0xffff, (wparam.0 >> 16) as u32);
            match (id, code) {
                (ID_SAVE, BN_CLICKED) => log("click:save"),
                (ID_PAY, BN_CLICKED) => log("click:pay"),
                (ID_NOTE, EN_CHANGE) => log(&format!("note:{}", text_of(HWND(lparam.0 as *mut core::ffi::c_void)))),
                (ID_SECRET, EN_CHANGE) => log(&format!("secret:{}", text_of(HWND(lparam.0 as *mut core::ffi::c_void)))),
                _ => {}
            }
            LRESULT(0)
        }
        WM_DESTROY => {
            unsafe { PostQuitMessage(0) };
            LRESULT(0)
        }
        _ => unsafe { DefWindowProcW(window, message, wparam, lparam) },
    }
}

fn text_of(edit: HWND) -> String {
    let mut text = [0u16; 512];
    let len = unsafe { GetWindowTextW(edit, &mut text) }.max(0) as usize;
    String::from_utf16_lossy(&text[..len])
}

/// 다른 프로그램이 마우스를 움직이거나(`mouse`) 글쇠를 몇 번 누른다(`keys`) — 시험 대상에게는 「사람이 만졌다」와 같다.
pub fn poke(what: &str) {
    if what == "keys" {
        for _ in 0..8 {
            let key = |flags| INPUT { r#type: INPUT_KEYBOARD, Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: VK_SHIFT, dwFlags: flags, ..Default::default() } } };
            assert_eq!(unsafe { SendInput(&[key(KEYBD_EVENT_FLAGS(0)), key(KEYEVENTF_KEYUP)], size_of::<INPUT>() as i32) }, 2);
            std::thread::sleep(Duration::from_millis(70));
        }
        return;
    }
    let nudge = INPUT { r#type: INPUT_MOUSE, Anonymous: INPUT_0 { mi: MOUSEINPUT { dx: 3, dy: 3, dwFlags: MOUSEEVENTF_MOVE, ..Default::default() } } };
    assert_eq!(unsafe { SendInput(&[nudge], size_of::<INPUT>() as i32) }, 1);
}

/// 켜 둔 가짜 앱.
pub struct App {
    child: Child,
    log: PathBuf,
}

impl App {
    pub fn start(exe: &Path, title: &str, log: PathBuf, at: [i32; 4], color: &str, shape: &str) -> App {
        let mut command = Command::new(exe);
        command.args(["--window", title, log.to_str().unwrap()]);
        command.args(at.map(|v| v.to_string()));
        command.args([color, shape]);
        let app = App { child: command.spawn().expect("start target"), log };
        app.wait_for("ready");
        std::thread::sleep(Duration::from_millis(500));
        app
    }

    pub fn lines(&self) -> Vec<String> {
        std::fs::read_to_string(&self.log).unwrap_or_default().lines().map(str::to_string).collect()
    }

    pub fn wait_for(&self, line: &str) {
        let start = Instant::now();
        while !self.lines().iter().any(|l| l == line) {
            assert!(start.elapsed() < Duration::from_secs(15), "no {line:?} in {:?}", self.lines());
            std::thread::sleep(Duration::from_millis(50));
        }
    }

    pub fn wait_count(&self, line: &str, count: usize) {
        let start = Instant::now();
        while self.count(line) < count {
            assert!(start.elapsed() < Duration::from_secs(5), "{line:?} fewer than {count} times in {:?}", self.lines());
            std::thread::sleep(Duration::from_millis(50));
        }
        assert_eq!(self.count(line), count, "{line:?}");
    }

    pub fn count(&self, line: &str) -> usize {
        self.lines().iter().filter(|l| *l == line).count()
    }
}

impl Drop for App {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}
