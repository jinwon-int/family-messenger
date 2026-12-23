//! 마우스와 글쇠 넣기(SendInput). 글자는 자판 배열·한글 입력기와 상관없이 유니코드로 그대로 넣는다.

use std::thread::sleep;
use std::time::Duration;

use windows::Win32::UI::Input::KeyboardAndMouse::{
    SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, INPUT_MOUSE, KEYBDINPUT, KEYBD_EVENT_FLAGS, KEYEVENTF_EXTENDEDKEY, KEYEVENTF_KEYUP, KEYEVENTF_UNICODE,
    MOUSEEVENTF_HWHEEL, MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP, MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP, MOUSEEVENTF_RIGHTDOWN,
    MOUSEEVENTF_RIGHTUP, MOUSEEVENTF_WHEEL, MOUSEINPUT, MOUSE_EVENT_FLAGS, VIRTUAL_KEY, VK_BACK, VK_CONTROL, VK_DELETE, VK_DOWN, VK_END, VK_ESCAPE,
    VK_F1, VK_HOME, VK_LEFT, VK_MENU, VK_NEXT, VK_OEM_2, VK_OEM_4, VK_OEM_6, VK_OEM_COMMA, VK_OEM_MINUS, VK_OEM_PERIOD, VK_OEM_PLUS, VK_PRIOR,
    VK_RETURN, VK_RIGHT, VK_SHIFT, VK_SPACE, VK_TAB, VK_UP,
};
use windows::Win32::UI::WindowsAndMessaging::{SetCursorPos, WHEEL_DELTA};

use super::os_error;
use crate::desktop::{Act, DeskError, DeskResult, MouseButton};
use crate::geometry::Point;
use crate::policy::{Chord, Key};

const AFTER_MOVE: Duration = Duration::from_millis(40);
const BETWEEN_CLICKS: Duration = Duration::from_millis(60);
const BETWEEN_KEYS: Duration = Duration::from_millis(12);
const DRAG_STEPS: i32 = 20;

pub fn act(act: &Act) -> DeskResult<()> {
    match act {
        Act::Move(at) => move_to(*at),
        Act::Click { at, button, count } => {
            move_to(*at)?;
            let (down, up) = match button {
                MouseButton::Left => (MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP),
                MouseButton::Right => (MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP),
                MouseButton::Middle => (MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP),
            };
            for i in 0..*count {
                if i > 0 {
                    sleep(BETWEEN_CLICKS);
                }
                send(&[mouse(down, 0), mouse(up, 0)])?;
            }
            Ok(())
        }
        Act::Drag { from, to } => {
            move_to(*from)?;
            send(&[mouse(MOUSEEVENTF_LEFTDOWN, 0)])?;
            let mut moved = Ok(());
            for i in 1..=DRAG_STEPS {
                sleep(BETWEEN_KEYS);
                let step = |a: i32, b: i32| a + (b - a) * i / DRAG_STEPS;
                moved = move_to(Point { x: step(from.x, to.x), y: step(from.y, to.y) });
                if moved.is_err() {
                    break;
                }
            }
            // 중간에 실패해도 단추는 반드시 놓는다 — 눌린 채 남으면 PC 앞의 사람이 쓸 수 없다.
            send(&[mouse(MOUSEEVENTF_LEFTUP, 0)]).and(moved)
        }
        Act::Scroll { at, down, right } => {
            move_to(*at)?;
            if *down != 0 {
                send(&[mouse(MOUSEEVENTF_WHEEL, -down * WHEEL_DELTA as i32)])?;
            }
            if *right != 0 {
                send(&[mouse(MOUSEEVENTF_HWHEEL, right * WHEEL_DELTA as i32)])?;
            }
            Ok(())
        }
        Act::Text(text) => type_text(text),
        Act::Key(chord) => press(chord),
    }
}

/// 창 앞으로 가져오기 잠금을 푸는 Alt 한 번.
pub fn tap_alt() -> DeskResult<()> {
    send(&[key(VK_MENU, KEYBD_EVENT_FLAGS(0)), key(VK_MENU, KEYEVENTF_KEYUP)])
}

fn move_to(at: Point) -> DeskResult<()> {
    unsafe { SetCursorPos(at.x, at.y) }.map_err(os_error("mouse"))?;
    sleep(AFTER_MOVE);
    Ok(())
}

fn send(inputs: &[INPUT]) -> DeskResult<()> {
    let sent = unsafe { SendInput(inputs, size_of::<INPUT>() as i32) };
    if sent as usize == inputs.len() {
        Ok(())
    } else {
        // 관리자 권한 창이 앞에 있거나 잠금 화면이면 윈도우가 받지 않는다.
        Err(DeskError("input was blocked by Windows".into()))
    }
}

fn mouse(flags: MOUSE_EVENT_FLAGS, data: i32) -> INPUT {
    INPUT { r#type: INPUT_MOUSE, Anonymous: INPUT_0 { mi: MOUSEINPUT { mouseData: data as u32, dwFlags: flags, ..Default::default() } } }
}

fn key(vk: VIRTUAL_KEY, flags: KEYBD_EVENT_FLAGS) -> INPUT {
    INPUT { r#type: INPUT_KEYBOARD, Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: vk, dwFlags: flags, ..Default::default() } } }
}

fn unicode(unit: u16, flags: KEYBD_EVENT_FLAGS) -> INPUT {
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 { ki: KEYBDINPUT { wScan: unit, dwFlags: KEYBD_EVENT_FLAGS(KEYEVENTF_UNICODE.0 | flags.0), ..Default::default() } },
    }
}

fn type_text(text: &str) -> DeskResult<()> {
    // 줄바꿈은 어떤 꼴이든 Enter 한 번.
    for c in text.replace("\r\n", "\n").replace('\r', "\n").chars() {
        match c {
            '\n' => press(&Chord::plain(Key::Enter))?,
            '\t' => press(&Chord::plain(Key::Tab))?,
            c => {
                let mut units = [0u16; 2];
                for unit in c.encode_utf16(&mut units) {
                    send(&[unicode(*unit, KEYBD_EVENT_FLAGS(0)), unicode(*unit, KEYEVENTF_KEYUP)])?;
                }
            }
        }
        sleep(BETWEEN_KEYS);
    }
    Ok(())
}

fn press(chord: &Chord) -> DeskResult<()> {
    let (vk, extended) = virtual_key(chord.key);
    let flag = |up: bool| {
        let mut bits = if extended { KEYEVENTF_EXTENDEDKEY.0 } else { 0 };
        if up {
            bits |= KEYEVENTF_KEYUP.0;
        }
        KEYBD_EVENT_FLAGS(bits)
    };
    let held: Vec<VIRTUAL_KEY> =
        [(chord.ctrl, VK_CONTROL), (chord.shift, VK_SHIFT), (chord.alt, VK_MENU)].into_iter().filter(|(on, _)| *on).map(|(_, vk)| vk).collect();
    // 한 번에 넣는다: 도중에 실패해 Ctrl 이 눌린 채 남는 일이 없게.
    let mut inputs: Vec<INPUT> = held.iter().map(|vk| key(*vk, KEYBD_EVENT_FLAGS(0))).collect();
    inputs.push(key(vk, flag(false)));
    inputs.push(key(vk, flag(true)));
    inputs.extend(held.iter().rev().map(|vk| key(*vk, KEYEVENTF_KEYUP)));
    let sent = send(&inputs);
    if sent.is_err() {
        let release: Vec<INPUT> = held.iter().rev().map(|vk| key(*vk, KEYEVENTF_KEYUP)).collect();
        let _ = send(&release);
    }
    sent
}

/// 가상 글쇠와 「확장 글쇠」 여부(화살표·Delete 등은 숫자판과 구별하려고 표시한다).
fn virtual_key(key: Key) -> (VIRTUAL_KEY, bool) {
    match key {
        Key::Enter => (VK_RETURN, false),
        Key::Tab => (VK_TAB, false),
        Key::Escape => (VK_ESCAPE, false),
        Key::Backspace => (VK_BACK, false),
        Key::Space => (VK_SPACE, false),
        Key::Delete => (VK_DELETE, true),
        Key::Up => (VK_UP, true),
        Key::Down => (VK_DOWN, true),
        Key::Left => (VK_LEFT, true),
        Key::Right => (VK_RIGHT, true),
        Key::Home => (VK_HOME, true),
        Key::End => (VK_END, true),
        Key::PageUp => (VK_PRIOR, true),
        Key::PageDown => (VK_NEXT, true),
        Key::F(n) => (VIRTUAL_KEY(VK_F1.0 + (n.clamp(1, 12) - 1) as u16), false),
        Key::Char(c) => (
            match c {
                '+' | '=' => VK_OEM_PLUS,
                '-' => VK_OEM_MINUS,
                '[' => VK_OEM_4,
                ']' => VK_OEM_6,
                '/' => VK_OEM_2,
                '.' => VK_OEM_PERIOD,
                ',' => VK_OEM_COMMA,
                // 영문자·숫자의 가상 글쇠 값은 대문자 ASCII 와 같다.
                other => VIRTUAL_KEY(other.to_ascii_uppercase() as u16),
            },
            false,
        ),
    }
}
