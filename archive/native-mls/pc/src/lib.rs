//! 한데 대화방에서 시켜 윈도우 PC 를 조작하는 프로그램의 몸통.
//!
//! - [`policy`] — 그냥 할 일 · 물어볼 일 · 하지 않을 일
//! - [`geometry`] — 허용하지 않은 창 가리기, 그림 위 좌표 ↔ 화면 좌표
//! - [`session`] — 명령 하나를 거르고 묻고 시키고 화면으로 답하기
//! - [`proto`] — 노드의 조작 도구와 주고받는 말
//! - [`desktop`] — 운영체제가 해 주는 일의 목록(윈도우 구현은 `win`)
//! - [`rooms`] · [`pages`] · [`store`] — 릴레이의 방들과, 열쇠를 두는 곳
//! - [`pairing`] · [`trust`] · [`words`] — 어디에 연결해 누구의 말을 듣고, 그 말을 어떻게 알아듣는가([`plain`] 으로 다듬어서)
//! - [`link`] — 연결을 이어 두고 온 것을 가려내기
//! - [`agent`] · [`engine`] — 명령 · 허락 · 멈춤을 세션과 잇고, 두 스레드로 돌리기
//! - [`screen`] — 창에 보일 글과 단추, 맡길 앱 목록(그리는 것은 `win`)
//! - [`node`] — 반대쪽: 노드의 조작 도구

pub mod agent;
pub mod desktop;
pub mod engine;
pub mod geometry;
pub mod link;
pub mod node;
pub mod pages;
pub mod pairing;
pub mod plain;
pub mod policy;
pub mod proto;
pub mod rooms;
pub mod screen;
pub mod session;
pub mod store;
pub mod trust;
pub mod words;
#[cfg(windows)]
pub mod win;
