//! 보이는 창 목록(위에서 아래 순서)과 그 창의 실행 파일, 사람이 고를 앱의 이름.

use std::collections::HashMap;

use windows::core::{BOOL, HSTRING, PCWSTR, PWSTR};
use windows::Win32::Foundation::{CloseHandle, COLORREF, HWND, LPARAM, RECT};
use windows::Win32::Graphics::Dwm::{DwmGetWindowAttribute, DWMWA_CLOAKED, DWMWA_EXTENDED_FRAME_BOUNDS};
use windows::Win32::Graphics::Gdi::{GetMonitorInfoW, MonitorFromWindow, MONITORINFO, MONITOR_DEFAULTTOPRIMARY};
use windows::Win32::Storage::FileSystem::{GetFileVersionInfoSizeW, GetFileVersionInfoW, VerQueryValueW};
use windows::Win32::System::Threading::{
    GetCurrentProcessId, OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION,
};
use windows::Win32::UI::WindowsAndMessaging::{
    EnumChildWindows, EnumWindows, GetLayeredWindowAttributes, GetWindowDisplayAffinity, GetWindowLongPtrW, GetWindowRect, GetWindowTextW,
    GetWindowThreadProcessId, IsIconic, IsWindowVisible, GWL_EXSTYLE, LAYERED_WINDOW_ATTRIBUTES_FLAGS, LWA_ALPHA, LWA_COLORKEY, WS_EX_LAYERED,
    WS_EX_TRANSPARENT,
};

use super::{os_error, window_at};
use crate::desktop::{Body, DeskResult, Window};
use crate::geometry::{Point, Rect};
use crate::policy::exe_name;

unsafe extern "system" fn collect(hwnd: HWND, out: LPARAM) -> BOOL {
    // `out` 은 바로 아래 두 함수가 빌려준 Vec — 열거가 끝날 때까지만 쓴다.
    let list = unsafe { &mut *(out.0 as *mut Vec<HWND>) };
    list.push(hwnd);
    BOOL::from(true)
}

/// 알림·시작 메뉴처럼 윈도우가 직접 그리는 창은 매니페스트의 `disableWindowFiltering` 이 있어야 목록에 나온다. 빠지면 가리지 못한다.
pub fn visible() -> DeskResult<Vec<Window>> {
    let mut handles: Vec<HWND> = Vec::new();
    unsafe { EnumWindows(Some(collect), LPARAM(&mut handles as *mut Vec<HWND> as isize)) }.map_err(os_error("windows"))?;
    let ours = unsafe { GetCurrentProcessId() };
    let mut paths: HashMap<u32, String> = HashMap::new();
    let mut out: Vec<Window> = Vec::new();
    let mut whole = Vec::new();
    for hwnd in handles {
        if !on_screen(hwnd) {
            continue;
        }
        let Some(area) = area_of(hwnd).filter(|a| !a.is_empty()) else { continue };
        let mut pid = pid_of(hwnd);
        let mut path = paths.entry(pid).or_insert_with(|| path_of(pid)).clone();
        if exe_name(&path).eq_ignore_ascii_case("ApplicationFrameHost.exe") {
            // 스토어 앱의 바깥 틀 — 안에 든 창의 프로그램이 진짜 앱이다. 찾지 못하면 「알 수 없음」으로 둔다(가려진다).
            pid = inner_pid(hwnd, pid);
            path = if pid == 0 { String::new() } else { paths.entry(pid).or_insert_with(|| path_of(pid)).clone() };
        }
        let own = pid == ours;
        // 제 창의 제목은 묻지 않는다: 창을 돌리는 스레드가 답해야 하는데, 그 스레드는 닫히면서 이쪽이 끝나기를 기다리고 있을 수 있다.
        let title = if own { String::new() } else { title_of(hwnd) };
        let body = body_of(hwnd);
        if covers_monitor(hwnd, area) {
            if body == Body::Through {
                continue;
            }
            whole.push(out.len());
        }
        out.push(Window { id: hwnd.0 as usize as u64, path, title, area, own, body });
    }
    // 뒤에서부터 빼야 앞의 번호가 그대로다.
    for at in whole.into_iter().rev() {
        if lets_through(&out, at) {
            out.remove(at);
        }
    }
    Ok(out)
}

/// 화면 전체에 걸쳐 있지만 비어 있는 창인가(한글 입력기나 그림 문자 판을 띄울 자리로 윈도우가 깔아 두는 것). 그 창 위의 어디를 짚어도 그 창이
/// 아니고, 한 곳에서라도 뒤에 있는 창이 짚이면 그렇다. 그냥 다른 창에 다 가려진 창은 뒤의 것이 짚이지 않는다.
fn lets_through(list: &[Window], at: usize) -> bool {
    const ACROSS: i32 = 16;
    const DOWN: i32 = 9;
    let area = list[at].area;
    let mut behind = false;
    for (i, j) in (0..ACROSS).flat_map(|i| (0..DOWN).map(move |j| (i, j))) {
        let p = Point { x: area.left + area.width() * (2 * i + 1) / (2 * ACROSS), y: area.top + area.height() * (2 * j + 1) / (2 * DOWN) };
        match window_at(p) {
            Some(hit) if hit == list[at].id => return false,
            Some(hit) => behind |= list[at + 1..].iter().any(|w| w.id == hit),
            None => {}
        }
    }
    behind
}

/// 지금 열려 있는 앱: 실행 파일의 경로와 사람이 알아볼 이름.
pub fn open_apps() -> Vec<(String, String)> {
    let windows = visible().unwrap_or_default().into_iter().filter(|w| !w.own && !w.title.trim().is_empty());
    windows.map(|w| (name_of(&w), w.path)).map(|(name, path)| (path, name)).collect()
}

/// 실행 파일에 적힌 이름. 없거나 파일 이름뿐이면 창 제목의 끝(「제목 없음 - 메모장」의 「메모장」).
fn name_of(window: &Window) -> String {
    let named = described(&window.path).filter(|name| !name.trim().is_empty() && !name.to_lowercase().ends_with(".exe"));
    named.unwrap_or_else(|| window.title.rsplit(" - ").next().unwrap_or_default().to_string())
}

/// 실행 파일의 판 정보에 있는 「파일 설명」. 작업 관리자가 보이는 이름과 같다.
fn described(path: &str) -> Option<String> {
    let path = HSTRING::from(path);
    let size = unsafe { GetFileVersionInfoSizeW(&path, None) };
    let mut block = vec![0u8; size as usize];
    unsafe { GetFileVersionInfoW(&path, None, size, block.as_mut_ptr().cast()) }.ok()?;
    // 돌려받는 것은 `block` 안을 가리키는 주소와 길이다.
    let value = |name: &str| -> Option<(*const u16, usize)> {
        let (mut at, mut len) = (std::ptr::null_mut(), 0u32);
        let found = unsafe { VerQueryValueW(block.as_ptr().cast(), &HSTRING::from(name), &mut at, &mut len) }.as_bool();
        (found && !at.is_null() && len > 0).then_some((at.cast_const().cast(), len as usize))
    };
    let (language, _) = value(r"\VarFileInfo\Translation").filter(|(_, bytes)| *bytes >= 4)?;
    let (language, page) = unsafe { (language.read_unaligned(), language.add(1).read_unaligned()) };
    let (text, _) = value(&format!(r"\StringFileInfo\{language:04x}{page:04x}\FileDescription"))?;
    unsafe { PCWSTR(text).to_string() }.ok()
}

/// 정말 화면에 그려지는 창인가. 숨은 스토어 앱 창(cloaked)은 뺀다.
fn on_screen(hwnd: HWND) -> bool {
    if !unsafe { IsWindowVisible(hwnd) }.as_bool() || unsafe { IsIconic(hwnd) }.as_bool() {
        return false;
    }
    let mut cloaked = 0u32;
    let asked = unsafe { DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, (&mut cloaked as *mut u32).cast(), size_of::<u32>() as u32) };
    !(asked.is_ok() && cloaked != 0)
}

fn body_of(hwnd: HWND) -> Body {
    let style = unsafe { GetWindowLongPtrW(hwnd, GWL_EXSTYLE) } as u32;
    if style & WS_EX_LAYERED.0 != 0 {
        if style & WS_EX_TRANSPARENT.0 != 0 {
            return Body::Through;
        }
        let (mut color, mut alpha, mut flags) = (COLORREF(0), 0u8, LAYERED_WINDOW_ATTRIBUTES_FLAGS(0));
        // 점마다 비치는 정도가 다른 창은 답하지 않는다.
        let asked = unsafe { GetLayeredWindowAttributes(hwnd, Some(&mut color), Some(&mut alpha), Some(&mut flags)) };
        if asked.is_err() || flags.0 & LWA_COLORKEY.0 != 0 || (flags.0 & LWA_ALPHA.0 != 0 && alpha < u8::MAX) {
            return Body::Clear;
        }
    }
    // 화면을 찍지 못하게 해 둔 창(은행·동영상)은 찍으면 검거나, 뒤 창이 대신 찍힌다.
    let mut affinity = 0u32;
    let asked = unsafe { GetWindowDisplayAffinity(hwnd, &mut affinity) };
    if asked.is_ok() && affinity != 0 { Body::Clear } else { Body::Solid }
}

/// 누르면 통과하는 덮개(게임 표시, 필기 도구)가 화면 전체에 걸쳐 있으면 없는 것으로 친다 — 넣으면 화면 전체를 덮은 것으로 계산돼 아무것도
/// 보이지 않는다.
fn covers_monitor(hwnd: HWND, area: Rect) -> bool {
    let mut info = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
    let known = unsafe { GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY), &mut info) }.as_bool();
    let m = info.rcMonitor;
    known && area.left <= m.left && area.top <= m.top && area.right >= m.right && area.bottom >= m.bottom
}

/// 그림자를 뺀 실제 테두리. DWM 이 모르면 창 사각형.
fn area_of(hwnd: HWND) -> Option<Rect> {
    let mut r = RECT::default();
    let framed = unsafe { DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, (&mut r as *mut RECT).cast(), size_of::<RECT>() as u32) };
    if framed.is_err() {
        unsafe { GetWindowRect(hwnd, &mut r) }.ok()?;
    }
    Some(Rect::new(r.left, r.top, r.right, r.bottom))
}

fn title_of(hwnd: HWND) -> String {
    let mut text = [0u16; 512];
    let len = unsafe { GetWindowTextW(hwnd, &mut text) }.max(0) as usize;
    String::from_utf16_lossy(&text[..len.min(text.len())])
}

fn pid_of(hwnd: HWND) -> u32 {
    let mut pid = 0u32;
    unsafe { GetWindowThreadProcessId(hwnd, Some(&mut pid)) };
    pid
}

fn inner_pid(hwnd: HWND, outer: u32) -> u32 {
    let mut children: Vec<HWND> = Vec::new();
    let _ = unsafe { EnumChildWindows(Some(hwnd), Some(collect), LPARAM(&mut children as *mut Vec<HWND> as isize)) };
    children.into_iter().map(pid_of).find(|pid| *pid != 0 && *pid != outer).unwrap_or(0)
}

fn path_of(pid: u32) -> String {
    let Ok(process) = (unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) }) else { return String::new() };
    let mut text = [0u16; 1024];
    let mut len = text.len() as u32;
    let read = unsafe { QueryFullProcessImageNameW(process, PROCESS_NAME_WIN32, PWSTR(text.as_mut_ptr()), &mut len) };
    let _ = unsafe { CloseHandle(process) };
    if read.is_ok() { String::from_utf16_lossy(&text[..(len as usize).min(text.len())]) } else { String::new() }
}
