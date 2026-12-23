//! 진짜 프로그램(hande-pc.exe)을 켜서 처음부터 끝까지 눌러 보는 시험. 릴레이만 메모리 릴레이이고, 이 컴퓨터 안의 HTTP 로 내놓는다.
//!
//! 1. 연결 부품 — 출입증을 붙이는가, 다른 곳으로 따라가지 않는가, 끊긴 까닭을 말하는가
//! 2. 프로그램 — 짝짓기 → 등록 → 초대 → 앱 고르기 → [시작] → 보고 누르기 → 결제 승인 → [멈춤] → 끝 → 새 출입증으로 다시 짝짓기
//!
//! 마우스와 글쇠를 실제로 움직이므로 HANDE_PC_DRIVE_THIS_DESKTOP=1 일 때만 돈다(CI 전용). 화면 그림은 HANDE_PC_SHOTS 폴더에 남긴다.

#[cfg(not(windows))]
fn main() {
    println!("windows_app: 윈도우가 아니라 건너뜀");
}

#[cfg(windows)]
fn main() {
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(String::as_str) {
        Some("--window") => target::run(&args[2..]),
        _ if std::env::var("HANDE_PC_DRIVE_THIS_DESKTOP").as_deref() == Ok("1") => play::run(),
        _ => println!("windows_app: HANDE_PC_DRIVE_THIS_DESKTOP=1 이 아니라 건너뜀"),
    }
}

#[cfg(windows)]
#[path = "../../ios-ffi/tests/support/mod.rs"]
mod relay;
#[cfg(windows)]
#[path = "support/target.rs"]
#[allow(dead_code)] // 다른 시험과 함께 쓴다
mod target;

#[cfg(windows)]
mod play {
    use std::cell::Cell;
    use std::io::{BufRead, BufReader, Read, Write};
    use std::net::{TcpListener, TcpStream};
    use std::path::{Path, PathBuf};
    use std::process::{Child, Command};
    use std::sync::{Arc, Mutex};
    use std::time::{Duration, Instant};

    use family_mls_ios_ffi::{HttpHeader, HttpResponse, HttpTransport, MlsInvite, RoomError};
    use hande_pc::desktop::{Act, Desktop, MouseButton};
    use hande_pc::geometry::Point;
    use hande_pc::node::{identity, Answer, Node, Setup};
    use hande_pc::pairing::{Pairing, Pass, Registration};
    use hande_pc::policy::Chord;
    use hande_pc::proto::{Op, Reply};
    use hande_pc::rooms::{reason, Item, Rooms};
    use hande_pc::store::Folder;
    use hande_pc::win::http::Http;
    use hande_pc::win::{use_physical_pixels, WinDesktop};
    use windows::core::{w, BOOL, PCWSTR};
    use windows::Win32::Foundation::{HWND, LPARAM, POINT, RECT, WPARAM};
    use windows::Win32::Graphics::Gdi::ClientToScreen;
    use windows::Win32::System::DataExchange::{CloseClipboard, GetClipboardData, OpenClipboard};
    use windows::Win32::UI::Controls::{LVM_GETITEMCOUNT, LVM_GETITEMSTATE, LVIS_STATEIMAGEMASK};
    use windows::Win32::UI::Input::KeyboardAndMouse::IsWindowEnabled;
    use windows::Win32::UI::WindowsAndMessaging::*;

    use super::relay::{Relay, BASE};
    use super::target::{self, App};

    const MAIN: PCWSTR = w!("HandePc");
    const BANNER: PCWSTR = w!("HandePcBanner");
    const DIALOG: PCWSTR = w!("#32770");
    const TALK: &str = "pc-talk";
    const APP: &str = "시험 창";

    fn step(title: &str) {
        println!("■ {title}");
    }

    /// 될 때까지 기다린다. 안 되면 화면에 무엇이 있었는지 남긴다.
    fn until<T>(what: &str, mut look: impl FnMut() -> Option<T>) -> T {
        let start = Instant::now();
        loop {
            if let Some(found) = look() {
                return found;
            }
            if start.elapsed() > Duration::from_secs(40) {
                for class in [MAIN, BANNER, DIALOG] {
                    if let Some(window) = find(class) {
                        println!("  {:?}", parts(window).into_iter().map(text_of).collect::<Vec<_>>());
                    }
                }
                panic!("{what}");
            }
            std::thread::sleep(Duration::from_millis(50));
        }
    }

    pub fn run() {
        use_physical_pixels();
        let work = std::env::temp_dir().join(format!("hande-pc-app-{}", std::process::id()));
        std::fs::create_dir_all(&work).unwrap();
        let shots = PathBuf::from(std::env::var("HANDE_PC_SHOTS").unwrap_or_else(|_| work.join("shots").to_str().unwrap().into()));
        std::fs::create_dir_all(&shots).unwrap();
        let eyes = Eyes { desk: WinDesktop::new(Arc::default()).unwrap(), shots, count: Cell::new(0) };
        // 하나가 실패해도 다른 하나까지 본다.
        let try_out = |title: &str, part: &dyn Fn()| {
            println!("\n===== {title} =====");
            let passed = std::panic::catch_unwind(std::panic::AssertUnwindSafe(part)).is_ok();
            if !passed {
                eyes.keep(&format!("실패 {title}"));
            }
            passed
        };
        let passed = [try_out("연결 부품", &connection), try_out("프로그램", &|| program(&work, &eyes))];
        assert_eq!(passed, [true, true], "연결 부품, 프로그램");
        println!("\n모두 통과");
    }

    // ---- 이 컴퓨터 안의 HTTP ----

    #[derive(Clone, Debug)]
    struct Request {
        method: String,
        path: String,
        headers: Vec<(String, String)>,
        body: Vec<u8>,
    }

    impl Request {
        fn header(&self, name: &str) -> Option<&str> {
            self.headers.iter().find(|h| h.0.eq_ignore_ascii_case(name)).map(|h| h.1.as_str())
        }

        fn read(from: &mut BufReader<TcpStream>) -> Option<Request> {
            let mut lines = from.by_ref().lines().map_while(Result::ok).take_while(|line| !line.is_empty());
            let first = lines.next()?;
            let headers: Vec<(String, String)> = lines.filter_map(|l| l.split_once(": ").map(|(n, v)| (n.into(), v.into()))).collect();
            let (method, rest) = first.split_once(' ')?;
            let mut request = Request { method: method.into(), path: rest.split(' ').next()?.into(), headers, body: Vec::new() };
            let size = request.header("content-length").map_or(0, |v| v.parse().unwrap());
            request.body = vec![0; size];
            from.read_exact(&mut request.body).ok()?;
            Some(request)
        }
    }

    fn page(status: u16, kind: &str, body: &[u8]) -> Vec<u8> {
        let mut out = format!("HTTP/1.1 {status} X\r\nContent-Type: {kind}\r\nContent-Length: {}\r\n\r\n", body.len()).into_bytes();
        out.extend_from_slice(body);
        out
    }

    /// `answer` 가 돌려준 바이트를 그대로 보낸다. 연결은 「Connection: close」라고 쓴 답 뒤에만 끊는다.
    fn serve(answer: impl Fn(Request) -> Vec<u8> + Send + Sync + 'static) -> String {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = format!("http://{}", listener.local_addr().unwrap());
        let answer = Arc::new(answer);
        std::thread::spawn(move || {
            for stream in listener.incoming().flatten() {
                let answer = answer.clone();
                std::thread::spawn(move || {
                    let (mut from, mut to) = (BufReader::new(stream.try_clone().unwrap()), stream);
                    while let Some(request) = Request::read(&mut from) {
                        let bytes = answer(request);
                        if to.write_all(&bytes).is_err() || String::from_utf8_lossy(&bytes[..bytes.len().min(200)]).contains("Connection: close") {
                            return;
                        }
                    }
                });
            }
        });
        address
    }

    fn pairing(relay: &str, secret: &str) -> Pairing {
        let text = serde_json::json!({
            "v": 1, "relay": relay, "pass": { "id": "pc.access", "secret": secret }, "device": "botpc-study", "owner": "owner",
            "hands": { "device": "hands-1", "fingerprint": "ab".repeat(32) }, "talk": TALK, "control": "pc-control",
        });
        Pairing::read(&text.to_string()).unwrap()
    }

    // ---- 1. 연결 부품 ----

    fn connection() {
        let seen: Arc<Mutex<Vec<Request>>> = Arc::default();
        let log = seen.clone();
        let base = serve(move |request| {
            log.lock().unwrap().push(request.clone());
            match request.path.as_str() {
                "/v2/big" => page(200, "application/octet-stream", &[7; 3_000_000]),
                "/v2/cookie" => b"HTTP/1.1 200 OK\r\nSet-Cookie: who=me; Path=/\r\nContent-Length: 2\r\n\r\n{}".to_vec(),
                "/v2/moved" => b"HTTP/1.1 302 Found\r\nLocation: /v2/elsewhere\r\nContent-Length: 0\r\n\r\n".to_vec(),
                "/v2/login" => page(403, "text/html", b"<html>Sign in"),
                "/v2/refused" => page(403, "application/json", b"{\"error\":\"not_a_member\"}"),
                "/v2/missing" => page(404, "application/json", b"{\"error\":\"no_such_blob\"}"),
                "/v2/down" => page(530, "text/html", b"<html>error 1033"),
                "/v2/short" => b"HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: 100\r\n\r\n{\"half\":".to_vec(),
                "/v2/pieces" => b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\n{\"a\r\n4\r\n\":1}\r\n0\r\n\r\n".to_vec(),
                "/v2/fewer" => b"HTTP/1.1 200 OK\r\nConnection: close\r\nTransfer-Encoding: chunked\r\n\r\n3\r\n{\"a\r\n4\r\n\":".to_vec(),
                "/v2/echo" => page(200, "application/octet-stream", &request.body),
                _ => page(200, "application/json", b"{\"ok\":true}"),
            }
        });
        let http = Http::new(&pairing(&base, "synthetic")).unwrap();
        let send = |http: &Http, method: &str, url: String, headers: &[(&str, &str)], body: Option<&[u8]>| {
            let headers = headers.iter().map(|(n, v)| HttpHeader { name: n.to_string(), value: v.to_string() }).collect();
            http.send(method.into(), url, headers, body.map(<[u8]>::to_vec))
        };
        let get = |path: &str| send(&http, "GET", format!("{base}{path}"), &[], None);
        let last = || seen.lock().unwrap().last().cloned().unwrap();
        let why = |answer: Result<HttpResponse, RoomError>| reason(&answer.expect_err("a failure"));

        step("출입증을 붙이고, 주고받은 것이 그대로다");
        let answer = get("/v2/me?a=1&b=x%2Cy").unwrap();
        assert_eq!((answer.status, answer.body.as_slice()), (200, &b"{\"ok\":true}"[..]));
        let asked = last();
        assert_eq!((asked.method.as_str(), asked.path.as_str()), ("GET", "/v2/me?a=1&b=x%2Cy"));
        assert_eq!((asked.header("cf-access-client-id"), asked.header("cf-access-client-secret")), (Some("pc.access"), Some("synthetic")));
        assert_eq!(get("/v2/big").unwrap().body, [7; 3_000_000]);
        assert_eq!(get("/v2/pieces").unwrap().body, b"{\"a\":1}");
        let bytes: Vec<u8> = (0..2_000_000u32).map(|i| i as u8).collect();
        let answer = send(&http, "POST", format!("{base}/v2/echo"), &[("Content-Type", "application/octet-stream")], Some(&bytes)).unwrap();
        assert!(answer.body == bytes && last().header("content-type") == Some("application/octet-stream"));
        assert_eq!(send(&http, "POST", format!("{base}/v2/echo"), &[], Some(b"{}")).unwrap().body, b"{}");
        assert_eq!(last().header("content-type"), Some("application/json"));

        step("쿠키를 간직하지 않고, 다른 곳으로 따라가지 않는다");
        get("/v2/cookie").unwrap();
        get("/v2/me").unwrap();
        assert_eq!(last().header("cookie"), None);
        let text = why(get("/v2/moved"));
        assert!(text.contains("출입증") && last().path == "/v2/moved", "{text}");
        let before = seen.lock().unwrap().len();
        for url in [format!("{base}1/v2/me"), "https://example.org/v2/me".into(), base.clone()] {
            assert!(why(send(&http, "GET", url, &[], None)).contains("짝짓기한 곳이 아닌"));
        }
        assert_eq!(seen.lock().unwrap().len(), before, "nothing was sent");

        step("릴레이의 거절은 그대로 넘기고, 앞문이 쓴 것은 까닭으로 바꾼다");
        assert_eq!(get("/v2/refused").unwrap().status, 403);
        assert_eq!(get("/v2/missing").unwrap().status, 404);
        assert!(why(get("/v2/login")).contains("출입증"));
        assert!(why(get("/v2/down")).contains("530"));

        step("끊긴 까닭을 말한다");
        println!("  도중에 끊김: {}", why(get("/v2/short")));
        println!("  길이를 적지 않은 것이 끊김: {}", why(get("/v2/fewer")));
        let nobody = TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap();
        let nobody = format!("http://{nobody}");
        let text = why(send(&Http::new(&pairing(&nobody, "s")).unwrap(), "GET", format!("{nobody}/v2/me"), &[], None));
        assert!(text.contains("닿지 않습니다"), "{text}");
        let plain = base.replace("http://", "https://");
        let text = why(send(&Http::new(&pairing(&plain, "s")).unwrap(), "GET", format!("{plain}/v2/me"), &[], None));
        assert!(text.contains("안전한 연결") || text.contains("닿지 않습니다"), "{text}");
        println!("  암호화하지 않는 서버: {text}");

        // 실제로는 https 로만 연결한다. 이 러너가 늘 닿는 곳에서 TLS 가 되는지 본다.
        step("https");
        let site = "https://github.com";
        let mut open = pairing(site, "s");
        open.pass = None;
        let answer = send(&Http::new(&open).unwrap(), "GET", format!("{site}/robots.txt"), &[], None).unwrap();
        assert!(answer.status == 200 && String::from_utf8_lossy(&answer.body).to_lowercase().contains("user-agent"), "{}", answer.status);
    }

    // ---- 창을 보고 누르기 ----

    struct Eyes {
        desk: WinDesktop,
        shots: PathBuf,
        count: Cell<u32>,
    }

    impl Eyes {
        /// 화면 그대로 한 장.
        fn keep(&self, name: &str) {
            // 창이 다 그려질 때까지.
            std::thread::sleep(Duration::from_millis(400));
            let pixels = self.desk.capture(self.desk.screen().unwrap()).unwrap();
            self.save(name, &self.desk.encode(&pixels, pixels.width, pixels.height).unwrap().bytes);
        }

        fn save(&self, name: &str, picture: &[u8]) {
            self.count.set(self.count.get() + 1);
            let end = if picture.starts_with(b"\x89PNG") { "png" } else { "jpg" };
            std::fs::write(self.shots.join(format!("프로그램-{:02}-{name}.{end}", self.count.get())), picture).unwrap();
        }

        fn click(&self, x: i32, y: i32) {
            self.desk.act(&Act::Click { at: Point { x, y }, button: MouseButton::Left, count: 1 }, &|| true).unwrap();
        }

        /// 사람이 하듯 마우스로 가운데를 누른다.
        fn press(&self, part: HWND) {
            let area = area_of(part);
            self.click((area.left + area.right) / 2, (area.top + area.bottom) / 2);
        }

        /// 그 글자의 단추가 눌릴 수 있게 되면 누른다.
        fn press_button(&self, class: PCWSTR, label: &str) {
            let button = until(&format!("[{label}]"), || {
                parts(find(class)?).into_iter().find(|p| text_of(*p) == label && unsafe { IsWindowEnabled(*p) }.as_bool())
            });
            self.press(button);
        }

        /// `text` 가 쓰인 알림 상자가 뜨면 `at` 번째 단추를 누른다.
        fn answer_box(&self, text: &str, at: usize) {
            let dialog = until(text, || find(DIALOG).filter(|d| parts(*d).into_iter().any(|p| text_of(p).contains(text))));
            self.keep("알림");
            let buttons: Vec<HWND> = parts(dialog).into_iter().filter(|p| class_of(*p) == "Button").collect();
            self.press(buttons[at]);
            until("the box closes", || (!unsafe { IsWindowVisible(dialog) }.as_bool()).then_some(()));
        }

        /// 그 창에 `text` 가 나타날 때까지.
        fn reads(&self, class: PCWSTR, text: &str) {
            until(&format!("{text:?} on the window"), || parts(find(class)?).into_iter().any(|p| text_of(p).contains(text)).then_some(()));
        }
    }

    fn find(class: PCWSTR) -> Option<HWND> {
        unsafe { FindWindowW(class, None) }.ok().filter(|w| unsafe { IsWindowVisible(*w) }.as_bool())
    }

    unsafe extern "system" fn collect(window: HWND, out: LPARAM) -> BOOL {
        // `out` 은 바로 아래 함수가 빌려준 Vec 이다.
        unsafe { &mut *(out.0 as *mut Vec<HWND>) }.push(window);
        BOOL::from(true)
    }

    /// 보이는 조각들.
    fn parts(window: HWND) -> Vec<HWND> {
        let mut all: Vec<HWND> = Vec::new();
        let _ = unsafe { EnumChildWindows(Some(window), Some(collect), LPARAM(&mut all as *mut Vec<HWND> as isize)) };
        all.retain(|p| unsafe { IsWindowVisible(*p) }.as_bool());
        all
    }

    fn text_of(window: HWND) -> String {
        let mut text = [0u16; 1024];
        let len = unsafe { SendMessageW(window, WM_GETTEXT, Some(WPARAM(text.len())), Some(LPARAM(text.as_mut_ptr() as isize))) }.0;
        String::from_utf16_lossy(&text[..(len as usize).min(text.len())])
    }

    fn class_of(window: HWND) -> String {
        let mut text = [0u16; 64];
        let len = unsafe { GetClassNameW(window, &mut text) };
        String::from_utf16_lossy(&text[..len as usize])
    }

    fn area_of(window: HWND) -> RECT {
        let mut area = RECT::default();
        unsafe { GetWindowRect(window, &mut area) }.unwrap();
        area
    }

    fn clipboard_text() -> String {
        unsafe {
            OpenClipboard(None).unwrap();
            let text = PCWSTR(GetClipboardData(13).unwrap().0.cast()).to_string().unwrap();
            CloseClipboard().unwrap();
            text
        }
    }

    // ---- 2. 프로그램 ----

    /// 메모리 릴레이는 기다려 주지 않는다. 새 소식을 묻는 것만 진짜처럼 붙들어 둔다.
    struct Patient(Arc<Relay>, Duration);

    impl HttpTransport for Patient {
        fn send(&self, method: String, url: String, headers: Vec<HttpHeader>, body: Option<Vec<u8>>) -> Result<HttpResponse, RoomError> {
            let start = Instant::now();
            loop {
                let answer = self.0.send(method.clone(), url.clone(), headers.clone(), body.clone())?;
                let quiet = url.contains("/v2/watch?") && String::from_utf8_lossy(&answer.body).contains("\"changed\":[]");
                if !quiet || start.elapsed() > self.1 {
                    return Ok(answer);
                }
                std::thread::sleep(Duration::from_millis(10));
            }
        }
    }

    fn person(relay: &Arc<Relay>, dir: PathBuf, device: &str) -> Rooms {
        let store = Folder::open(dir, Folder::as_is, Folder::as_is, Duration::ZERO).unwrap();
        let rooms = Rooms::open(device, BASE, relay.clone(), Arc::new(store), &[]).unwrap();
        enroll(relay, &rooms.unregistered().unwrap().expect("a new device"));
        rooms.restock(4).unwrap();
        rooms
    }

    fn enroll(relay: &Relay, record: &Registration) {
        relay.enroll(&record.device_id, &record.fingerprint().unwrap(), &[]);
    }

    fn bring(by: &Rooms, room: &str, device: &str) {
        by.poll(room).unwrap();
        assert!(matches!(by.invite(room, device).unwrap(), MlsInvite::Invited { .. }), "{device} into {room}");
    }

    /// 대화방에 `text` 가 올 때까지 읽고, 그때까지 온 것을 돌려준다.
    fn hears(phone: &Rooms, text: &str) -> Vec<Item> {
        let mut heard = Vec::new();
        until(&format!("{text:?} in the talk room"), || {
            phone.poll(TALK).unwrap();
            heard.extend(phone.take(TALK));
            heard.iter().any(|i| matches!(i, Item::Text { sender, text: said, .. } if sender == "botpc-study" && said.contains(text))).then_some(())
        });
        heard
    }

    fn say(phone: &Rooms, text: &str) {
        phone.poll(TALK).unwrap();
        phone.say(TALK, text).unwrap();
    }

    fn start(data: &Path, file: Option<&Path>) -> Child {
        // CI 는 설치할 파일을 그대로 준다.
        let exe = std::env::var("HANDE_PC_EXE").unwrap_or_else(|_| env!("CARGO_BIN_EXE_hande-pc").into());
        Command::new(exe).env("LOCALAPPDATA", data).args(file).spawn().unwrap()
    }

    /// 창이 뜨면 가짜 앱과 겹치지 않는 자리로 옮긴다.
    fn opened() -> HWND {
        let window = until("the window", || find(MAIN));
        unsafe { SetWindowPos(window, None, 530, 60, 0, 0, SWP_NOSIZE | SWP_NOZORDER) }.unwrap();
        let _ = unsafe { SetForegroundWindow(window) };
        window
    }

    /// 창의 X.
    fn close(window: HWND) {
        unsafe { PostMessageW(Some(window), WM_CLOSE, WPARAM(0), LPARAM(0)) }.unwrap();
    }

    fn ended(program: &mut Child) {
        let status = until("the program ends", || program.try_wait().unwrap());
        assert!(status.success(), "{status}");
    }

    /// 목록에서 표시된 줄의 수.
    fn ticked(list: HWND) -> usize {
        let ask = |message, w: usize, l: isize| unsafe { SendMessageW(list, message, Some(WPARAM(w)), Some(LPARAM(l))) }.0;
        (0..ask(LVM_GETITEMCOUNT, 0, 0)).filter(|row| ask(LVM_GETITEMSTATE, *row as usize, LVIS_STATEIMAGEMASK.0 as isize) >> 12 == 2).count()
    }

    /// 노드가 보내는 명령. 답이 올 때까지 기다린다.
    fn run_op(node: &mut Node, op: Op) -> (Reply, Option<Vec<u8>>) {
        match node.run(op.clone(), Duration::from_secs(5)) {
            Ok(Answer::Done(reply, picture)) => (reply, picture),
            other => panic!("{op:?}: {other:?}"),
        }
    }

    /// 마지막 그림에서 가짜 앱의 그 자리를 누르는 명령.
    fn click_app(node: &mut Node, eyes: &Eyes, at: (i32, i32)) -> Op {
        let (reply, _) = run_op(node, Op::Look { edge: None });
        let shot = reply.shot.clone().unwrap_or_else(|| panic!("{reply:?}"));
        let window = shot.windows.iter().find(|w| w.app == APP).unwrap_or_else(|| panic!("{:?}", shot.windows)).window;
        let mut p = POINT { x: at.0, y: at.1 };
        assert!(unsafe { ClientToScreen(HWND(window as usize as *mut _), &mut p) }.as_bool());
        let screen = eyes.desk.screen().unwrap();
        let scale = |v: i32, from: i32, to: u32| (v as i64 * to as i64 / from as i64) as i32;
        let (x, y) = (scale(p.x - screen.left, screen.width(), shot.width), scale(p.y - screen.top, screen.height(), shot.height));
        Op::Click { shot: shot.id, x, y, button: MouseButton::Left, count: 1 }
    }

    fn program(work: &Path, eyes: &Eyes) {
        // 릴레이와 앞문. 앞문은 출입증이 맞지 않으면 로그인 페이지로 돌린다.
        let relay = Relay::new(Arc::default());
        let secret = Arc::new(Mutex::new("first-synthetic-secret".to_string()));
        let (behind, right) = (Patient(relay.clone(), Duration::from_secs(20)), secret.clone());
        let base = serve(move |request| {
            if request.header("cf-access-client-secret") != Some(right.lock().unwrap().as_str()) {
                return b"HTTP/1.1 302 Found\r\nLocation: https://example.org/login\r\nContent-Length: 0\r\n\r\n".to_vec();
            }
            let kind = request.headers.iter().filter(|h| h.0.eq_ignore_ascii_case("content-type"));
            let headers = kind.map(|h| HttpHeader { name: "Content-Type".into(), value: h.1.clone() }).collect();
            let body = (!request.body.is_empty()).then_some(request.body);
            let answer = behind.send(request.method, format!("{BASE}{}", request.path), headers, body).unwrap();
            page(answer.status, "application/json", &answer.body)
        });

        // 오너의 폰, 노드의 봇과 조작 도구.
        let (phone, bot) = (person(&relay, work.join("phone"), "owner-phone"), person(&relay, work.join("bot"), "node-bot"));
        bot.found(TALK).unwrap();
        bring(&bot, TALK, "owner-phone");
        assert_eq!(phone.enter(&[TALK]).unwrap(), 1);
        let store = Arc::new(Folder::open(work.join("hands"), Folder::as_is, Folder::as_is, Duration::ZERO).unwrap());
        let wire: Arc<Patient> = Arc::new(Patient(relay.clone(), Duration::from_secs(1)));
        let mut setup = Setup { relay: BASE.into(), jwt_file: None, device: "hands-1".into(), owner: "owner".into(), pcs: Default::default() };
        let (fingerprint, record) = identity(&setup, wire.clone(), store.clone()).unwrap();
        enroll(&relay, &record.expect("not registered yet"));
        let pass = Pass { id: "pc.access".into(), secret: secret.lock().unwrap().clone() };
        let mut pairing = setup.pair("study", "botpc", TALK, &base, Some(pass), &fingerprint).unwrap();
        let file = work.join("짝짓기.json");
        std::fs::write(&file, serde_json::to_string(&pairing).unwrap()).unwrap();
        let data = work.join("자료");

        let me = std::env::current_exe().unwrap();
        let (shop, other) = (work.join("shop.exe"), work.join("other.exe"));
        std::fs::copy(&me, &shop).unwrap();
        std::fs::copy(&me, &other).unwrap();
        let app = App::start(&shop, APP, work.join("shop.log"), [20, 120, 400, 260], "ffffff", "controls");
        let _other = App::start(&other, "맡기지 않은 창", work.join("other.log"), [20, 420, 400, 200], "ffe0c0", "bare");

        step("짝짓기 파일을 골라 연다");
        let mut child = start(&data, None);
        opened();
        eyes.reads(MAIN, "짝짓기가 필요합니다");
        eyes.keep("처음");
        eyes.press_button(MAIN, "짝짓기 파일 열기");
        until("the file dialog", || find(DIALOG));
        std::thread::sleep(Duration::from_millis(1500));
        eyes.keep("파일 고르기");
        eyes.desk.act(&Act::Text(file.to_str().unwrap().into()), &|| true).unwrap();
        eyes.desk.act(&Act::Key(Chord::parse("enter").unwrap()), &|| true).unwrap();
        eyes.answer_box("출입증이 있어", 0);
        until("the pairing file is gone", || (!file.exists()).then_some(()));

        step("등록 기록을 복사해 보낸다");
        eyes.reads(MAIN, "이 PC를 등록해야 합니다");
        eyes.keep("등록");
        eyes.press_button(MAIN, "등록 기록 복사");
        eyes.answer_box("복사했습니다", 0);
        let record: Registration = serde_json::from_str(&clipboard_text()).unwrap();
        assert_eq!(record.device_id, "botpc-study");
        enroll(&relay, &record);

        step("두 방에 초대받는다");
        eyes.reads(MAIN, "초대를 기다립니다");
        let node = Node::open(&setup, "study", wire.clone(), store.clone()).unwrap();
        setup.pcs.get_mut("study").unwrap().fingerprint = Some(node.invite(&record).unwrap());
        drop(node);
        let mut node = Node::open(&setup, "study", wire, store).unwrap();
        bring(&bot, TALK, "botpc-study");
        eyes.reads(MAIN, "시작할 수 있습니다");
        eyes.reads(MAIN, "owner-phone");

        step("앱을 고르고 시작한다");
        let window = opened();
        let list = parts(window).into_iter().find(|p| class_of(*p) == "SysListView32").unwrap();
        let area = area_of(list);
        assert_eq!(ticked(list), 0, "nothing is given until someone picks it");
        let named = |y: &i32| eyes.desk.element_at(Point { x: area.left + 80, y: *y }).is_some_and(|e| e.name.contains(APP));
        let row = (area.top..area.bottom).step_by(6).find(named).expect("the app is in the list");
        eyes.click(area.left + 12, row + 6);
        until("the tick", || (ticked(list) == 1).then_some(()));
        eyes.keep("앱 고르기");
        eyes.press_button(MAIN, "시작");
        eyes.reads(BANNER, "조작하는 중");
        let heard = hears(&phone, "PC 조작을 시작합니다(30분)");
        assert!(format!("{heard:?}").contains(&format!("앱: {APP}")) && !format!("{heard:?}").contains("맡기지 않은"), "{heard:?}");
        assert!(unsafe { IsIconic(window) }.as_bool(), "out of the way while it works");
        eyes.keep("조작 중");

        step("모니터가 바뀌어 화면 밖에 남은 띠는 돌아온다");
        let banner = find(BANNER).unwrap();
        let screen = eyes.desk.screen().unwrap();
        unsafe { SetWindowPos(banner, None, screen.right + 200, screen.bottom + 50, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE) }.unwrap();
        unsafe { PostMessageW(Some(banner), WM_DISPLAYCHANGE, WPARAM(32), LPARAM(0)) }.unwrap();
        until("every button of the banner is on the screen", || {
            let inside = |p: HWND| { let a = area_of(p); a.left >= screen.left && a.right <= screen.right && a.top >= screen.top && a.bottom <= screen.bottom };
            parts(banner).into_iter().all(inside).then_some(())
        });

        step("보고 누른다");
        // 방금 마우스를 만진 것은 사람이다 — 자리를 비울 때까지 손대지 않는다.
        std::thread::sleep(Duration::from_millis(10_500));
        let (reply, picture) = run_op(&mut node, Op::Look { edge: None });
        assert!(reply.ok && picture.as_ref().is_some_and(|p| p.len() > 1000), "{reply:?}");
        assert!(!format!("{reply:?}").contains("맡기지 않은"), "{reply:?}");
        eyes.save("노드가 받은 그림", &picture.unwrap());
        let save = click_app(&mut node, eyes, target::SAVE);
        let (reply, _) = run_op(&mut node, save);
        assert!(reply.ok, "{reply:?}");
        app.wait_for("click:save");

        step("결제는 폰의 답을 기다린다");
        let pay = click_app(&mut node, eyes, target::PAY);
        let number = match node.run(pay, Duration::from_secs(3)) {
            Ok(Answer::Asking(Reply { ask: Some(number), .. })) => number,
            other => panic!("{other:?}"),
        };
        eyes.reads(BANNER, "오너의 허락을 기다리는 중: 「결제하기」 누르기");
        eyes.keep("허락을 기다림");
        let heard = hears(&phone, &format!("승인 필요 #{number}"));
        let shown = heard.iter().find_map(|i| if let Item::File { descriptor, .. } = i { Some(descriptor.clone()) } else { None });
        let shown = phone.open_file(TALK, shown.expect("a picture of what is about to be pressed")).unwrap();
        eyes.save("오너가 받은 그림", &shown);
        assert_eq!(app.count("click:pay"), 0);
        say(&phone, &format!("승인 {number}"));
        app.wait_for("click:pay");
        let answer = node.result(Duration::from_secs(10));
        assert!(matches!(answer, Ok(Some(Answer::Done(Reply { ok: true, .. }, _)))), "{answer:?}");

        step("띠의 [멈춤]과 [계속]");
        let button = parts(find(BANNER).unwrap()).into_iter().find(|p| text_of(*p) == "멈춤").unwrap();
        eyes.press(button);
        eyes.press(button); // 급하면 두 번 누른다
        eyes.reads(BANNER, "멈췄습니다");
        std::thread::sleep(Duration::from_millis(2000));
        eyes.reads(BANNER, "멈췄습니다");
        eyes.keep("멈춤");
        hears(&phone, "PC 앞에서 멈췄습니다");
        assert_eq!(run_op(&mut node, Op::Look { edge: None }).0.error.as_deref(), Some("stopped"));
        say(&phone, "조작 계속");
        hears(&phone, "PC 앞에서만 다시 시작할 수 있습니다");
        eyes.press_button(BANNER, "계속");
        hears(&phone, "이어서 합니다");
        let (reply, _) = run_op(&mut node, Op::Look { edge: None });
        assert!(reply.ok, "{reply:?}");

        step("오너가 대화방에서 멈추고 잇는다");
        say(&phone, "멈춰");
        eyes.reads(BANNER, "오너가 멈췄습니다");
        say(&phone, "조작 계속");
        eyes.reads(BANNER, "조작하는 중");

        step("한 번 더 켜면 있던 창이 나오고, 조작 중에는 앱 목록을 보이지 않는다");
        ended(&mut start(&data, None));
        let window = until("the window is back", || find(MAIN).filter(|w| !unsafe { IsIconic(*w) }.as_bool()));
        eyes.reads(MAIN, "조작 중입니다");
        assert!(parts(window).into_iter().all(|p| class_of(p) != "SysListView32"));
        eyes.keep("조작 중의 본 창");

        step("끝낸다");
        eyes.press_button(BANNER, "끝내기");
        hears(&phone, "PC 조작을 끝냈습니다: PC 앞에서 끝냈습니다");
        until("the banner is gone", || find(BANNER).is_none().then_some(()));
        eyes.reads(MAIN, "시작할 수 있습니다");
        eyes.reads(MAIN, "지난 조작은 끝났습니다: PC 앞에서 끝냈습니다.");
        eyes.keep("끝난 뒤의 본 창");
        assert_eq!(run_op(&mut node, Op::Look { edge: None }).0.error.as_deref(), Some("off"));

        step("조작 중에 창을 닫으면 끝났다고 알리고 끝난다");
        eyes.press_button(MAIN, "시작");
        hears(&phone, "PC 조작을 시작합니다");
        close(find(MAIN).unwrap());
        hears(&phone, "PC 조작을 끝냈습니다");
        ended(&mut child);

        step("적어 둔 것에 비밀이 그대로 보이지 않는다");
        let mut files = 0;
        let mut folders = vec![data.join("hande-pc")];
        while let Some(folder) = folders.pop() {
            for entry in std::fs::read_dir(folder).unwrap() {
                let path = entry.unwrap().path();
                if path.is_dir() {
                    folders.push(path);
                } else if path.file_name().unwrap() != "lock" {
                    files += 1;
                    let text = String::from_utf8_lossy(&std::fs::read(&path).unwrap()).to_string();
                    assert!(!["secret", "owner", "botpc-study", APP].iter().any(|word| text.contains(word)), "{path:?}");
                }
            }
        }
        println!("  파일 {files}개");
        assert!(files >= 6);

        step("출입증이 끊기면 까닭을 말한다");
        *secret.lock().unwrap() = "second-synthetic-secret".into();
        let mut child = start(&data, None);
        opened();
        eyes.reads(MAIN, "출입증을 받지 않습니다");
        eyes.keep("출입증이 끊김");
        close(find(MAIN).unwrap());
        ended(&mut child);

        step("새 짝짓기 파일을 끌어다 놓으면 이어진다");
        pairing.pass.as_mut().unwrap().secret = secret.lock().unwrap().clone();
        std::fs::write(&file, serde_json::to_string(&pairing).unwrap()).unwrap();
        let mut child = start(&data, Some(&file));
        eyes.answer_box("이미 짝지은 PC", 0);
        eyes.answer_box("출입증이 있어", 1);
        assert!(file.exists(), "kept, as asked");
        ended(&mut child);
        // 새로 켜진 프로그램은 같은 기기이고, 믿을 오너의 기기와 고른 앱을 기억한다.
        let window = opened();
        eyes.reads(MAIN, "시작할 수 있습니다");
        eyes.reads(MAIN, "owner-phone");
        let list = parts(window).into_iter().find(|p| class_of(*p) == "SysListView32").unwrap();
        assert_eq!(ticked(list), 1);
        eyes.keep("다시 짝지음");
        close(window);
        until("the program ends", || find(MAIN).is_none().then_some(()));
    }
}
