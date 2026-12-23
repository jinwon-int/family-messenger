//! 한데 PC: 이 PC 를 한데 대화방에서 시켜 조작하게 한다. 쓰는 법과 규칙은 README.md.
#![cfg_attr(windows, windows_subsystem = "windows")]

#[cfg(windows)]
fn main() {
    hande_pc::win::window::run(std::env::args_os().nth(1).map(Into::into));
}

#[cfg(not(windows))]
fn main() {
    eprintln!("윈도우에서만 돕니다");
}
