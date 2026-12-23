//! 한데 대화방에서 시켜 윈도우 PC 를 조작하는 프로그램의 몸통.
//!
//! - [`policy`] — 그냥 할 일 · 물어볼 일 · 하지 않을 일
//! - [`geometry`] — 허용하지 않은 창 가리기, 그림 위 좌표 ↔ 화면 좌표
//! - [`session`] — 명령 하나를 거르고 묻고 시키고 화면으로 답하기
//! - [`proto`] — 노드의 조작 도구와 주고받는 말
//! - [`desktop`] — 운영체제가 해 주는 일의 목록(윈도우 구현은 `win`)

pub mod desktop;
pub mod geometry;
pub mod policy;
pub mod proto;
pub mod session;
#[cfg(windows)]
pub mod win;
