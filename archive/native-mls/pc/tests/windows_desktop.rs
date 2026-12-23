//! 진짜 윈도우 화면에서 돌리는 시험. 실제 세션 코드로 찍고 누르고 쳐서 **그 앱이 받은 것**과 견준다.
//!
//! 1. 가짜 앱 두 개(허용한 것·허용하지 않은 것) — 가림, 묻기, 입력, 비켜서기, 멈춤
//! 2. 크롬·엣지로 연 시험 페이지 — 웹의 단추와 칸을 알아보는가, 한데 대화 화면은 건드리지 않는가
//! 3. 메모장 — 글을 쓰고 파일로 저장한다
//!
//! 마우스와 글쇠를 실제로 움직이므로 HANDE_PC_DRIVE_THIS_DESKTOP=1 일 때만 돈다(CI 전용). 화면 그림은 HANDE_PC_SHOTS 폴더에 남긴다.

#[cfg(not(windows))]
fn main() {
    println!("windows_desktop: 윈도우가 아니라 건너뜀");
}

#[cfg(windows)]
fn main() {
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(String::as_str) {
        Some("--window") => target::run(&args[2..]),
        Some("--poke") => target::poke(),
        _ if std::env::var("HANDE_PC_DRIVE_THIS_DESKTOP").as_deref() == Ok("1") => drive::run(),
        _ => println!("windows_desktop: HANDE_PC_DRIVE_THIS_DESKTOP=1 이 아니라 건너뜀"),
    }
}

/// 시험 대상이 되는 가짜 앱: 단추 둘, 글자 칸, 비밀번호 칸. 받은 것을 파일에 적는다.
#[cfg(windows)]
mod target {
    use std::io::Write;
    use std::sync::OnceLock;

    use windows::core::{w, HSTRING, PCWSTR};
    use windows::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, WPARAM};
    use windows::Win32::Graphics::Gdi::CreateSolidBrush;
    use windows::Win32::System::LibraryLoader::GetModuleHandleW;
    use windows::Win32::UI::Input::KeyboardAndMouse::{SendInput, INPUT, INPUT_0, INPUT_MOUSE, MOUSEEVENTF_MOVE, MOUSEINPUT};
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

    /// 인자: 제목, 기록 파일, x, y, 너비, 높이, 배경색(16진 BGR), 단추를 둘지(1/0)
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
        if args[7] == "1" {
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

    /// 다른 프로그램이 마우스를 움직인다 — 시험 대상에게는 「사람이 만졌다」와 같다.
    pub fn poke() {
        let nudge = INPUT { r#type: INPUT_MOUSE, Anonymous: INPUT_0 { mi: MOUSEINPUT { dx: 3, dy: 3, dwFlags: MOUSEEVENTF_MOVE, ..Default::default() } } };
        assert_eq!(unsafe { SendInput(&[nudge], size_of::<INPUT>() as i32) }, 1);
    }
}

#[cfg(windows)]
mod drive {
    use std::cell::RefCell;
    use std::io::{BufRead, BufReader, Write};
    use std::net::{TcpListener, TcpStream};
    use std::panic::{catch_unwind, AssertUnwindSafe};
    use std::path::{Path, PathBuf};
    use std::process::{Child, Command as Process};
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;
    use std::time::{Duration, Instant};

    use hande_pc::desktop::{Act, DeskResult, Desktop, Picture, Window};
    use hande_pc::geometry::{Pixels, Point, Rect, MASK};
    use hande_pc::policy::{AppRule, Danger, Element, Mode};
    use hande_pc::proto::{Command, Op, Reply, Shot, VERSION};
    use hande_pc::session::{Halt, Session, Step, HUMAN_QUIET};
    use hande_pc::win::{use_physical_pixels, WinDesktop};
    use windows::Win32::Foundation::{HWND, POINT};
    use windows::Win32::Graphics::Gdi::ClientToScreen;

    use super::target;

    const NOTEPAD: &str = r"C:\Windows\System32\notepad.exe";
    const BROWSERS: &[(&str, &str)] = &[
        ("크롬", r"C:\Program Files\Google\Chrome\Application\chrome.exe"),
        ("엣지", r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"),
    ];

    /// 한데 대화 화면이 있는 곳으로 칠 주소. 시험 페이지는 같은 서버를 `localhost` 라는 다른 이름으로 연다.
    const OUR_CHAT: &str = "http://127.0.0.1/";

    /// 진짜 윈도우에 시키면서, 보내기 직전의 그림(가린 뒤)을 옆에 남긴다.
    struct Recorder {
        real: WinDesktop,
        sent: RefCell<Option<Pixels>>,
    }

    impl Desktop for Recorder {
        fn screen(&self) -> DeskResult<Rect> { self.real.screen() }
        fn windows(&self) -> DeskResult<Vec<Window>> { self.real.windows() }
        fn foreground(&self) -> Option<u64> { self.real.foreground() }
        fn window_at(&self, at: Point) -> Option<u64> { self.real.window_at(at) }
        fn capture(&self, area: Rect) -> DeskResult<Pixels> { self.real.capture(area) }
        fn encode(&self, pixels: &Pixels, width: u32, height: u32) -> DeskResult<Picture> {
            *self.sent.borrow_mut() = Some(pixels.clone());
            self.real.encode(pixels, width, height)
        }
        fn element_at(&self, at: Point) -> Option<Element> {
            let found = self.real.element_at(at);
            println!("    {},{} → {found:?}", at.x, at.y);
            found
        }
        fn focused(&self) -> Option<Element> {
            let found = self.real.focused();
            println!("    선택된 칸 → {found:?}");
            found
        }
        fn act(&self, act: &Act) -> DeskResult<()> { self.real.act(act) }
        fn open(&self, path: &str) -> DeskResult<()> { self.real.open(path) }
        fn focus(&self, window: u64) -> DeskResult<()> { self.real.focus(window) }
        fn human_idle(&self) -> Option<Duration> { self.real.human_idle() }
        fn clipboard_version(&self) -> u32 { self.real.clipboard_version() }
        fn interrupted(&self) -> bool { self.real.interrupted() }
    }

    struct App {
        child: Child,
        log: PathBuf,
    }

    impl App {
        fn start(exe: &Path, title: &str, log: PathBuf, at: [i32; 4], color: &str, controls: bool) -> App {
            let mut command = Process::new(exe);
            command.args(["--window", title, log.to_str().unwrap()]);
            command.args(at.map(|v| v.to_string()));
            command.args([color, if controls { "1" } else { "0" }]);
            let app = App { child: command.spawn().expect("start target"), log };
            app.wait_for("ready");
            std::thread::sleep(Duration::from_millis(500));
            app
        }

        fn lines(&self) -> Vec<String> {
            std::fs::read_to_string(&self.log).unwrap_or_default().lines().map(str::to_string).collect()
        }

        fn wait_for(&self, line: &str) {
            let start = Instant::now();
            while !self.lines().iter().any(|l| l == line) {
                assert!(start.elapsed() < Duration::from_secs(15), "no {line:?} in {:?}", self.lines());
                std::thread::sleep(Duration::from_millis(50));
            }
        }

        fn count(&self, line: &str) -> usize {
            self.lines().iter().filter(|l| *l == line).count()
        }
    }

    impl Drop for App {
        fn drop(&mut self) {
            let _ = self.child.kill();
            let _ = self.child.wait();
        }
    }

    /// 브라우저는 자식 프로세스가 많다 — 우리가 띄운 나무만 통째로 끈다.
    struct Tree(Child);
    impl Drop for Tree {
        fn drop(&mut self) {
            let _ = Process::new("taskkill").args(["/pid", &self.0.id().to_string(), "/t", "/f"]).output();
            let _ = self.0.wait();
        }
    }

    struct Bench {
        desk: Recorder,
        session: Session,
        stop: Arc<AtomicBool>,
        clock: Instant,
        work: PathBuf,
        shots: PathBuf,
        name: String,
        pictures: u32,
        commands: u32,
        last: Option<Shot>,
        screen: Rect,
    }

    impl Bench {
        fn new(name: &str, work: &Path, shots: &Path, apps: &[(&str, &str)]) -> Bench {
            let stop = Arc::new(AtomicBool::new(false));
            let real = WinDesktop::new(stop.clone()).expect("desktop");
            let screen = real.screen().expect("screen");
            // 앞 장면이 넣은 입력도 새로 만든 화면 객체에게는 사람이 만진 것이다 — 자리를 비울 때까지 기다린다.
            while real.human_idle().is_some_and(|idle| idle < HUMAN_QUIET) {
                std::thread::sleep(Duration::from_millis(200));
            }
            let rules = apps.iter().map(|(label, path)| AppRule { label: (*label).into(), path: (*path).into(), mode: Mode::Use }).collect();
            Bench {
                desk: Recorder { real, sent: RefCell::new(None) },
                session: Session::new("test-session".into(), rules, 60 * 60 * 1000, 7, &[OUR_CHAT]),
                stop,
                clock: Instant::now(),
                work: work.into(),
                shots: shots.into(),
                name: name.into(),
                pictures: 0,
                commands: 0,
                last: None,
                screen,
            }
        }

        fn now(&self) -> u64 {
            self.clock.elapsed().as_millis() as u64
        }

        fn keep(&mut self, name: &str, picture: Option<Picture>, reply: &Reply) {
            if let Some(picture) = picture {
                self.pictures += 1;
                let end = if picture.mime == "image/png" { "png" } else { "jpg" };
                std::fs::write(self.shots.join(format!("{}-{:02}-{name}.{end}", self.name, self.pictures)), &picture.bytes).expect("save picture");
            }
            if let Some(shot) = &reply.shot {
                self.last = Some(shot.clone());
                self.screen = self.desk.screen().expect("screen");
            }
        }

        fn run(&mut self, name: &str, op: Op) -> Step {
            self.commands += 1;
            let sid = Some("test-session".to_string());
            let started = Instant::now();
            let step = self.session.run(&Command { v: VERSION, id: format!("c{}", self.commands), sid, op }, &self.desk, self.now());
            println!("  {name}: {} ms", started.elapsed().as_millis());
            step
        }

        fn ok(&mut self, name: &str, op: Op) -> Shot {
            match self.run(name, op) {
                Step::Done(reply, picture) => {
                    assert!(reply.ok, "{name}: {reply:?}");
                    self.keep(name, picture, &reply);
                    reply.shot.expect("a picture after every action")
                }
                other => panic!("{name}: {other:?}"),
            }
        }

        fn refused(&mut self, name: &str, op: Op, code: &str) -> String {
            match self.run(name, op) {
                Step::Done(reply, None) if !reply.ok => {
                    assert_eq!(reply.error.as_deref(), Some(code), "{name}: {reply:?}");
                    reply.note.unwrap_or_default()
                }
                other => panic!("{name}: expected {code}, got {other:?}"),
            }
        }

        fn asks(&mut self, name: &str, op: Op, what: &str, danger: Danger) -> u32 {
            match self.run(name, op) {
                Step::Ask(q) => {
                    assert_eq!((q.what.as_str(), q.danger), (what, danger), "{name}: {q:?}");
                    q.number
                }
                other => panic!("{name}: expected a question, got {other:?}"),
            }
        }

        fn answer(&mut self, number: u32, allowed: bool) -> Option<(Reply, Option<Picture>)> {
            let now = self.now();
            self.session.answer(number, allowed, &self.desk, now)
        }

        /// 화면의 점 → 마지막 그림 위의 좌표.
        fn on_image(&self, at: (i32, i32)) -> (i32, i32) {
            let shot = self.last.as_ref().expect("a picture first");
            let scale = |v: i32, from: i32, to: u32| (v as i64 * to as i64 / from as i64) as i32;
            (scale(at.0 - self.screen.left, self.screen.width(), shot.width), scale(at.1 - self.screen.top, self.screen.height(), shot.height))
        }

        fn click_screen(&self, at: (i32, i32)) -> Op {
            let (x, y) = self.on_image(at);
            Op::Click { shot: self.last.as_ref().unwrap().id.clone(), x, y, button: Default::default(), count: 1 }
        }

        /// 창 안의 자리(클라이언트 좌표)를 누르는 명령.
        fn click(&self, window: u64, at: (i32, i32)) -> Op {
            let mut p = POINT { x: at.0, y: at.1 };
            assert!(unsafe { ClientToScreen(HWND(window as usize as *mut core::ffi::c_void), &mut p) }.as_bool());
            self.click_screen((p.x, p.y))
        }

        fn sent_pixel(&self, x: i32, y: i32) -> [u8; 4] {
            self.desk.sent.borrow().as_ref().unwrap().pixel((x - self.screen.left) as u32, (y - self.screen.top) as u32).expect("on screen")
        }

        /// 이름과 제목이 맞는 창이 나타날 때까지 본다.
        fn wait_window(&mut self, app: &str, title: &str) -> (u64, String) {
            let start = Instant::now();
            loop {
                let shot = self.ok("wait", Op::Look { edge: None });
                if let Some(w) = shot.windows.iter().find(|w| w.app == app && w.title.contains(title)) {
                    return (w.window, w.title.clone());
                }
                assert!(start.elapsed() < Duration::from_secs(40), "no {app} window titled {title:?} in {:?}", shot.windows);
                std::thread::sleep(Duration::from_millis(500));
            }
        }

        /// 그 앱의 `main` 말고 다른 창(대화 상자)이 앞에 나올 때까지 본다.
        fn wait_dialog(&mut self, app: &str, main: u64) {
            let start = Instant::now();
            while !self.ok("wait", Op::Look { edge: None }).windows.iter().any(|w| w.app == app && w.window != main && w.front) {
                assert!(start.elapsed() < Duration::from_secs(20), "no dialog of {app}");
                std::thread::sleep(Duration::from_millis(300));
            }
        }

        /// 그 앱의 창이 하나도 보이지 않을 때까지(가려질 때까지) 본다.
        fn wait_hidden(&mut self, app: &str) {
            let start = Instant::now();
            while self.ok("wait", Op::Look { edge: None }).windows.iter().any(|w| w.app == app) {
                assert!(start.elapsed() < Duration::from_secs(20), "{app} is still in the picture");
                std::thread::sleep(Duration::from_millis(500));
            }
        }

        fn go(&mut self, address: &str) {
            self.ok("address bar", Op::Key { keys: "ctrl+l".into() });
            self.ok("address", Op::Type { text: address.into() });
            self.ok("go", Op::Key { keys: "enter".into() });
        }
    }

    fn step(title: &str) {
        println!("■ {title}");
    }

    pub fn run() {
        use_physical_pixels();
        let work = std::env::temp_dir().join(format!("hande-pc-{}", std::process::id()));
        std::fs::create_dir_all(&work).unwrap();
        let shots = PathBuf::from(std::env::var("HANDE_PC_SHOTS").unwrap_or_else(|_| work.join("shots").to_str().unwrap().into()));
        std::fs::create_dir_all(&shots).unwrap();

        let mut failed = Vec::new();
        let mut scene = |name: &str, play: &dyn Fn(&Path, &Path)| {
            println!("\n===== {name} =====");
            if catch_unwind(AssertUnwindSafe(|| play(&work, &shots))).is_err() {
                failed.push(name.to_string());
                raw_screen(&shots.join(format!("실패-{name}.png")));
            }
        };
        scene("가짜 앱", &fake_apps);
        for (label, exe) in BROWSERS {
            if Path::new(exe).exists() {
                scene(label, &|work, shots| web_page(label, exe, work, shots));
            } else {
                println!("\n{label} 이 없어 건너뜀");
            }
        }
        scene("메모장", &notepad);
        assert!(failed.is_empty(), "실패한 장면: {failed:?}");
        println!("\n모두 통과");
    }

    /// 실패했을 때 무엇이 떠 있었는지 — 가리지 않은 CI 화면 그대로.
    fn raw_screen(path: &Path) {
        let Ok(desk) = WinDesktop::new(Arc::new(AtomicBool::new(false))) else { return };
        let Ok(area) = desk.screen() else { return };
        for w in desk.windows().unwrap_or_default() {
            println!("  창 {:?}", w);
        }
        if let Ok(picture) = desk.capture(area).and_then(|p| desk.encode(&p, p.width, p.height)) {
            let _ = std::fs::write(path, picture.bytes);
        }
    }

    // ---- 1. 가짜 앱 ----

    fn fake_apps(work: &Path, shots: &Path) {
        let me = std::env::current_exe().unwrap();
        let (allowed, private) = (work.join("allowed-app.exe"), work.join("private-app.exe"));
        std::fs::copy(&me, &allowed).unwrap();
        std::fs::copy(&me, &private).unwrap();
        let mut b = Bench::new("앱", work, shots, &[("시험 앱", allowed.to_str().unwrap())]);
        let screen = b.screen;
        println!("화면 {}x{}, 처음 보이는 창 {}개", screen.width(), screen.height(), b.desk.windows().unwrap().len());

        step("허용한 창만 보인다");
        let app = App::start(&allowed, "시험 창", work.join("allowed.log"), [60, 60, 400, 260], "ffffff", true);
        let secret = App::start(&private, "사적인 창", work.join("private.log"), [380, 200, 300, 220], "ff00ff", false);
        let shot = b.ok("look", Op::Look { edge: None });
        let window = shot.windows.iter().find(|w| w.app == "시험 앱").unwrap_or_else(|| panic!("{:?}", shot.windows)).window;
        assert_eq!(shot.windows.iter().filter(|w| w.app == "시험 앱").count(), 1);
        assert!(shot.hidden_windows >= 1, "{shot:?}");
        assert!(!format!("{shot:?}").contains("사적인"), "a hidden window's title must not leave the PC");
        let raw = b.desk.real.capture(screen).unwrap();
        let magenta = |p: [u8; 4]| p[0] > 200 && p[1] < 60 && p[2] > 200;
        assert!(magenta(raw.pixel(560, 340).unwrap()), "the private window is really on the screen: {:?}", raw.pixel(560, 340));
        assert_eq!(b.sent_pixel(560, 340), MASK, "but it is painted over in what we send");
        assert_eq!(b.sent_pixel(screen.right - 5, screen.bottom - 5), MASK, "so is the taskbar");
        assert_eq!(b.sent_pixel(screen.right - 5, screen.top + 5), MASK, "and the desktop");
        let sent = b.desk.sent.borrow().clone().unwrap();
        assert!(!sent.data.chunks_exact(4).any(|p| magenta(p.try_into().unwrap())), "not one private pixel is left");
        // 창틀은 반투명이라 겹친 자리에 뒤 창의 색이 옅게 비친다 — 두 창이 겹치는 둘레에 자홍 기운이 하나도 없어야 한다.
        let no_tint = |b: &Bench, when: &str| {
            for (x, y) in (370..470).flat_map(|x| (190..330).map(move |y| (x, y))) {
                let p = b.sent_pixel(x, y);
                assert!((p[0].min(p[2]) as i32) < p[1] as i32 + 16, "{when}: the private window shines through at {x},{y}: {p:?}");
            }
        };
        no_tint(&b, "private window in front");
        assert!(sent.data.chunks_exact(4).filter(|p| p[..3] == [255, 255, 255]).count() > 10_000, "the allowed one shows");

        step("보통 단추는 바로 누른다");
        let save = b.click(window, target::SAVE);
        b.ok("save", save);
        app.wait_for("click:save");
        no_tint(&b, "allowed window in front");

        step("결제 단추는 물어보고, 거절하면 누르지 않는다");
        let pay = b.click(window, target::PAY);
        let number = b.asks("pay", pay, "「결제하기」 누르기", Danger::Pay);
        assert_eq!(number, 7);
        let (reply, _) = b.answer(number, false).expect("the pending question");
        assert_eq!(reply.error.as_deref(), Some("denied"));
        assert_eq!(app.count("click:pay"), 0);

        step("허락하면 누른다");
        let pay = b.click(window, target::PAY);
        let number = b.asks("pay again", pay, "「결제하기」 누르기", Danger::Pay);
        assert!(b.answer(number + 1, true).is_none(), "another number answers nothing");
        let (reply, picture) = b.answer(number, true).expect("the pending question");
        assert!(reply.ok, "{reply:?}");
        b.keep("paid", picture, &reply);
        app.wait_for("click:pay");
        assert_eq!(app.count("click:pay"), 1);

        step("한글과 영문을 친다");
        let field = b.click(window, target::NOTE);
        b.ok("note", field);
        let text = "안녕하세요, Hande 123! 우유·계란 🥚";
        b.ok("type", Op::Type { text: text.into() });
        app.wait_for(&format!("note:{text}"));

        step("사람이 복사해 둔 것은 붙이지 않고, 우리가 복사한 것만 붙인다");
        b.refused("paste", Op::Key { keys: "ctrl+v".into() }, "clipboard_not_ours");
        b.ok("copy nothing", Op::Key { keys: "ctrl+c".into() });
        b.refused("paste", Op::Key { keys: "ctrl+v".into() }, "clipboard_not_ours");
        b.ok("select", Op::Key { keys: "shift+home".into() });
        b.ok("copy", Op::Key { keys: "ctrl+c".into() });
        b.ok("end", Op::Key { keys: "end".into() });
        b.ok("paste", Op::Key { keys: "ctrl+v".into() });
        app.wait_for(&format!("note:{text}{text}"));

        step("비밀번호 칸에는 치지 않는다");
        let field = b.click(window, target::SECRET);
        b.ok("secret", field);
        b.refused("type a password", Op::Type { text: "hunter2".into() }, "password_field");
        assert!(!app.lines().iter().any(|l| l.starts_with("secret:")), "{:?}", app.lines());

        step("허용하지 않은 창과 바뀐 화면은 누르지 않는다");
        b.ok("look", Op::Look { edge: None });
        let foreign = b.click_screen((560, 340));
        b.refused("private window", foreign, "app_not_allowed");
        let bare = b.click_screen((screen.width() - 5, 5));
        b.refused("desktop", bare, "app_not_allowed");
        let save = b.click(window, target::SAVE);
        let cover = App::start(&private, "덮개", work.join("cover.log"), [60, 60, 300, 160], "00ff00", false);
        b.refused("covered button", save, "screen_changed");
        assert_eq!(app.count("click:save"), 1, "the covered button was not pressed again");
        drop(cover);
        b.refused("old picture", Op::Click { shot: "1".into(), x: 10, y: 10, button: Default::default(), count: 1 }, "stale_shot");

        step("긴 글을 치는 도중에도 멈춘다");
        b.ok("look", Op::Look { edge: None });
        let field = b.click(window, target::NOTE);
        b.ok("note", field);
        let stop = b.stop.clone();
        let press = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(900));
            stop.store(true, Ordering::SeqCst);
        });
        let note = b.refused("type then stop", Op::Type { text: "가".repeat(1500) }, "stopped");
        press.join().unwrap();
        println!("  {note}");
        b.session.halt(Halt::Here);
        b.stop.store(false, Ordering::SeqCst);
        b.refused("stopped", Op::Look { edge: None }, "stopped");
        assert!(!b.session.resume(Halt::Owner), "a stop at the PC cannot be lifted from the chat");
        assert!(b.session.resume(Halt::Here));

        step("사람이 만지면 비킨다");
        b.ok("look", Op::Look { edge: None });
        std::thread::sleep(Duration::from_millis(400));
        assert!(Process::new(&me).arg("--poke").status().unwrap().success());
        let save = b.click(window, target::SAVE);
        b.refused("someone is using it", save, "user_active");
        std::thread::sleep(Duration::from_millis(10_300));
        let save = b.click(window, target::SAVE);
        b.ok("after they left", save);
        let start = Instant::now();
        while app.count("click:save") < 2 {
            assert!(start.elapsed() < Duration::from_secs(5), "{:?}", app.lines());
            std::thread::sleep(Duration::from_millis(50));
        }
        drop(secret);
        println!("그림 {}장, 명령 {}개", b.pictures, b.commands);
    }

    // ---- 2. 브라우저 ----

    /// 한 줄에 하나씩 놓은 요소, 누를 가로 자리, 기대하는 판정. `Ok(글)` = 바로 눌리고 페이지가 그 글을 받는다.
    #[allow(clippy::type_complexity)]
    const ROWS: &[(&str, &str, i32, Result<&str, (&str, Danger)>)] = &[
        ("보통 단추", "<button onclick=\"hit('plain')\">담기</button>", MIDDLE, Ok("plain")),
        ("결제 단추", "<button onclick=\"hit('BAD')\">결제하기</button>", MIDDLE, Err(("「결제하기」 누르기", Danger::Pay))),
        ("div 단추의 글", "<div onclick=\"hit('BAD')\">바로구매</div>", LEFT, Err(("「바로구매」 누르기", Danger::Pay))),
        ("div 단추의 빈 자리", "<div onclick=\"hit('BAD')\"><span>바로구매</span></div>", MIDDLE, Err(("「바로구매」 누르기", Danger::Pay))),
        ("평범한 div 단추", "<div onclick=\"hit('open')\"><b>펼치기</b></div>", MIDDLE, Ok("open")),
        ("이름 없는 div 단추", "<div onclick=\"hit('BAD')\" style=\"background:#ccc\"></div>", MIDDLE, Err(("이름을 알 수 없는 곳 누르기", Danger::Unnamed))),
        (
            "그림 단추",
            "<button aria-label=\"삭제\" onclick=\"hit('BAD')\"><svg width=20 height=20><circle cx=10 cy=10 r=8 /></svg></button>",
            MIDDLE,
            Err(("「삭제」 누르기", Danger::Delete)),
        ),
        ("링크", "<a href=\"#more\" onclick=\"hit('more')\">더 보기</a>", LEFT, Ok("more")),
        ("긴 제목 링크", "<a href=\"#news\" onclick=\"hit('news')\">카드 결제가 안 될 때 확인해야 할 다섯 가지 방법</a>", MIDDLE, Ok("news")),
        ("동의 상자", "<label><input type=checkbox onclick=\"hit('BAD')\"> 모두 동의</label>", 12, Err(("「모두 동의」 누르기", Danger::Grant))),
        // 크로뮴은 상자의 이름으로 쓴 글을 따로 알려 주지 않는다 — 무엇인지 모르니 묻는다.
        ("동의 글", "<label><input type=checkbox onclick=\"hit('BAD')\"> 모두 동의</label>", 50, Err(("이름을 알 수 없는 곳 누르기", Danger::Unnamed))),
        (
            "안쪽 페이지의 단추",
            "<iframe srcdoc=\"<body style='margin:0'><button style='width:100%;height:36px'>주문하기</button>\"></iframe>",
            MIDDLE,
            Err(("「주문하기」 누르기", Danger::Pay)),
        ),
        ("보통 글", "<p>누를 일이 없는 그냥 설명 문장입니다. 길이는 스무 글자가 넘습니다.</p>", MIDDLE, Ok("")),
        ("글자 칸", "<input placeholder=\"검색어\" oninput=\"hit('typed:' + this.value)\">", MIDDLE, Ok("")),
        ("비밀번호 칸", "<input type=password oninput=\"hit('BAD')\">", MIDDLE, Ok("")),
    ];
    const LEFT: i32 = 30;
    const MIDDLE: i32 = 150;
    const ROW_HEIGHT: i32 = 40;

    fn page() -> String {
        let rows: String = ROWS
            .iter()
            .enumerate()
            .map(|(i, (_, html, _, _))| format!("<div class=row style=\"top:{}px\">{html}</div>\n", 8 + i as i32 * ROW_HEIGHT))
            .collect();
        format!(
            "<!doctype html><html lang=ko><meta charset=utf-8><title>시험 페이지</title>
<style>body{{margin:0;font:15px sans-serif}} .row{{position:absolute;left:20px;width:300px;height:36px}}
.row>*{{box-sizing:border-box;display:block;width:300px;height:36px;margin:0;border:1px solid #888}}</style>
<script>
let last = '', at = '';
const show = () => document.title = '시험 페이지 ' + at + ' [' + last + ']';
const hit = what => {{ last = what; show(); }};
addEventListener('mousemove', e => {{ at = '@' + (e.screenX - e.clientX) + ',' + (e.screenY - e.clientY); show(); }});
</script>
<body>{rows}</body></html>"
        )
    }

    /// 이 컴퓨터 안에서만 열리는 웹 서버. `/` 는 보통 페이지(왼쪽)와 한데가 있는 곳의 페이지(오른쪽)를 나란히 놓은 것, `/hande` 는 제목이 「한데」인 것.
    fn serve() -> u16 {
        let listener = TcpListener::bind("127.0.0.1:0").expect("a local port");
        let port = listener.local_addr().unwrap().port();
        std::thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                std::thread::spawn(move || respond(&stream, port));
            }
        });
        port
    }

    fn respond(mut stream: &TcpStream, port: u16) -> std::io::Result<()> {
        // 머리말을 끝까지 읽지 않고 닫으면 브라우저가 답을 버린다.
        let request: Vec<String> = BufReader::new(stream).lines().map_while(Result::ok).take_while(|line| !line.is_empty()).collect();
        let body = match request.first().and_then(|line| line.split(' ').nth(1)) {
            Some("/") => format!(
                "<title>나란히</title><style>body{{margin:0}} button,iframe{{position:absolute;top:10px;width:300px;height:36px;border:0}} iframe{{left:340px;height:200px}}</style>
<script>const hit = what => document.title = '나란히 [' + what + ']'; addEventListener('message', e => hit(e.data));</script>
<button style=\"left:20px\" onclick=\"hit('left')\">왼쪽</button><iframe src=\"http://127.0.0.1:{port}/chat\"></iframe>"
            ),
            Some("/chat") => "<body style=\"margin:0;background:#cfc\"><button style=\"width:100%;height:36px\" onclick=\"parent.postMessage('BAD','*')\">펼치기</button>
<input style=\"margin-top:20px;width:90%;height:36px\" oninput=\"parent.postMessage('BAD','*')\">"
                .into(),
            Some("/hande") => "<title>한데</title><body style=\"background:#0c0\">".into(),
            _ => String::new(),
        };
        let page = format!("<!doctype html><html lang=ko><meta charset=utf-8>{body}");
        write!(stream, "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{page}", page.len())
    }

    fn web_page(label: &str, exe: &str, work: &Path, shots: &Path) {
        let mut b = Bench::new(label, work, shots, &[(label, exe)]);
        let file = work.join("page.html");
        std::fs::write(&file, page()).unwrap();
        let profile = work.join(format!("profile-{}", Path::new(exe).file_stem().unwrap().to_str().unwrap()));
        let browser = Process::new(exe)
            .args([
                &format!("--user-data-dir={}", profile.display()),
                "--no-first-run",
                "--no-default-browser-check",
                "--disable-sync",
                "--window-position=30,10",
                "--window-size=900,730",
                &format!("file:///{}", file.to_str().unwrap().replace('\\', "/")),
            ])
            .spawn()
            .expect("browser");
        let _browser = Tree(browser);

        step("페이지가 뜬다");
        let (window, _) = b.wait_window(label, "시험 페이지");
        b.ok("front", Op::Focus { window });
        let area = b.last.as_ref().unwrap().windows.iter().find(|w| w.window == window).unwrap().area;
        let shot = b.last.as_ref().unwrap().id.clone();
        b.ok("move", Op::Move { shot, x: (area[0] + area[2]) / 2, y: (area[1] + area[3]) / 2 });
        let (_, title) = b.wait_window(label, "@");
        let origin = title.split_once('@').and_then(|(_, t)| t.split_once(' ')).and_then(|(at, _)| at.split_once(','));
        let (left, top): (i32, i32) = origin.map(|(x, y)| (x.parse().unwrap(), y.parse().unwrap())).expect("where the page starts");
        println!("  페이지 시작 {left},{top}");

        step("요소마다 누르거나 묻는다");
        let mut wrong = Vec::new();
        for (i, (what, _, across, expected)) in ROWS.iter().enumerate() {
            b.ok("look", Op::Look { edge: None });
            let op = b.click_screen((left + 20 + across, top + 8 + i as i32 * ROW_HEIGHT + if *across == MIDDLE { 20 } else { 12 }));
            match (b.run(what, op), expected) {
                (Step::Done(reply, picture), Ok(hit)) if reply.ok => {
                    b.keep(what, picture, &reply);
                    let titles: Vec<String> = reply.shot.unwrap().windows.iter().map(|w| w.title.clone()).collect();
                    if !hit.is_empty() && !titles.iter().any(|t| t.contains(&format!("[{hit}]"))) {
                        wrong.push(format!("{what}: 눌렀지만 페이지가 받지 못함 {titles:?}"));
                    }
                }
                (Step::Ask(q), Err((line, danger))) if q.what == *line && q.danger == *danger => {
                    b.answer(q.number, false).unwrap();
                }
                (got, want) => {
                    wrong.push(format!("{what}: 기대 {want:?}, 실제 {got:?}"));
                    if let Step::Ask(q) = got {
                        b.answer(q.number, false).unwrap();
                    }
                }
            }
        }
        assert!(wrong.is_empty(), "\n{}", wrong.join("\n"));

        step("글자 칸에 치고, 비밀번호 칸에는 치지 않는다");
        let at = |row: usize| (left + 20 + MIDDLE, top + 8 + row as i32 * ROW_HEIGHT + 18);
        let field = b.click_screen(at(ROWS.len() - 2));
        b.ok("field", field);
        b.ok("type", Op::Type { text: "우유 2개".into() });
        b.wait_window(label, "[typed:우유 2개]");
        let field = b.click_screen(at(ROWS.len() - 1));
        b.ok("password", field);
        b.refused("type a password", Op::Type { text: "hunter2".into() }, "password_field");

        step("글쇠로 옮겨 가도 같은 규칙이다");
        let plain = b.click_screen(at(0));
        b.ok("plain", plain);
        b.ok("tab", Op::Key { keys: "tab".into() });
        let number = b.asks("enter", Op::Key { keys: "enter".into() }, "「결제하기」 에서 Enter 누르기", Danger::Pay);
        b.answer(number, false).unwrap();

        step("주소 칸으로 설정이나 스크립트를 열지 못한다");
        b.ok("address bar", Op::Key { keys: "ctrl+l".into() });
        for address in ["chrome://settings/passwords", "javascript:alert(1)", "file:///C:/"] {
            b.refused(address, Op::Type { text: address.into() }, "blocked_address");
        }
        b.refused("devtools", Op::Key { keys: "ctrl+shift+i".into() }, "blocked_key");
        b.refused("devtools", Op::Key { keys: "f12".into() }, "blocked_key");
        let (_, title) = b.wait_window(label, "시험 페이지");
        assert!(!title.contains("BAD"), "nothing that should have been asked about was pressed: {title}");

        step("나란히 띄운 한데 화면은 만지지 않는다");
        let site = format!("http://localhost:{}/", serve());
        b.go(&site);
        b.wait_window(label, "나란히");
        let plain = b.click_screen((left + 100, top + 28));
        b.ok("beside", plain);
        b.wait_window(label, "[left]");
        let button = b.click_screen((left + 500, top + 28));
        b.refused("press in our chat", button, "hande_itself");
        let field = b.click_screen((left + 500, top + 85));
        b.refused("field in our chat", field, "hande_itself");
        b.ok("tab into our chat", Op::Key { keys: "tab".into() });
        b.refused("enter in our chat", Op::Key { keys: "enter".into() }, "hande_itself");
        b.refused("type in our chat", Op::Type { text: "승인 7".into() }, "hande_itself");
        let (window, title) = b.wait_window(label, "나란히");
        assert!(!title.contains("BAD"), "our own chat was touched: {title}");

        step("한데 창은 가리고 만지지 않는다");
        let plain = b.click_screen((left + 100, top + 28));
        b.ok("out of our chat", plain);
        b.go(&format!("{site}hande"));
        b.wait_hidden(label);
        assert_eq!(b.sent_pixel(left + 200, top + 200), MASK);
        let press = b.click_screen((left + 200, top + 200));
        for op in [press, Op::Type { text: "승인 7".into() }, Op::Key { keys: "enter".into() }, Op::Focus { window }] {
            b.refused("our chat", op, "app_not_allowed");
        }
        println!("그림 {}장, 명령 {}개", b.pictures, b.commands);
    }

    // ---- 3. 메모장 ----

    fn notepad(work: &Path, shots: &Path) {
        let mut b = Bench::new("메모장", work, shots, &[("메모장", NOTEPAD)]);
        step("메모장을 열어 쓰고 저장한다");
        b.ok("open", Op::Open { app: "메모장".into() });
        let (window, _) = b.wait_window("메모장", "");
        b.ok("front", Op::Focus { window });
        let list = "장보기 목록\n- 우유 2개\n- 계란 한 판\n- Milk & bread\n";
        b.ok("write", Op::Type { text: list.into() });
        b.ok("save", Op::Key { keys: "ctrl+s".into() });
        b.wait_dialog("메모장", window);
        let file = b.work.join("장보기.txt");
        b.ok("name", Op::Type { text: file.to_str().unwrap().into() });
        b.ok("confirm", Op::Key { keys: "enter".into() });
        let start = Instant::now();
        while !file.exists() {
            assert!(start.elapsed() < Duration::from_secs(10), "notepad did not save the file");
            std::thread::sleep(Duration::from_millis(100));
        }
        std::thread::sleep(Duration::from_millis(300));
        let bytes = std::fs::read(&file).unwrap();
        let saved = String::from_utf8(bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes).to_vec()).expect("utf-8");
        assert_eq!(saved.replace("\r\n", "\n"), list);
        println!("저장된 파일이 친 글과 같음({}바이트), 그림 {}장, 명령 {}개", bytes.len(), b.pictures, b.commands);
        b.ok("close", Op::Key { keys: "alt+f4".into() });
    }
}
