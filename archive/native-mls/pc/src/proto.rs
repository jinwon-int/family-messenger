//! 조작 통로의 말: 노드의 조작 도구가 보내는 [`Command`] 와 PC 의 [`Reply`]. MLS 글 하나 = JSON 하나.
//!
//! 화면 그림은 같은 방의 file-v2 첨부로 먼저 가고, 답장의 `image` 가 그 blob 을 가리킨다.
//! 모든 명령은 PC 가 정한 세션 번호(`sid`)를 달아야 한다 — PC 가 꺼져 있던 동안 쌓인 명령은 새 세션에서 모두 무효다.

use serde::{Deserialize, Serialize};

use crate::desktop::MouseButton;

pub const VERSION: u8 = 1;

/// 노드 → PC.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Command {
    pub v: u8,
    pub id: String,
    /// `hello` 만 비워 보낼 수 있다.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sid: Option<String>,
    #[serde(rename = "do")]
    pub op: Op,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
pub enum Op {
    /// 상태와 세션 번호를 묻는다.
    Hello {},
    /// 화면을 찍는다. `edge` = 그림의 긴 변(기본 [`DEFAULT_EDGE`]).
    Look {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        edge: Option<u32>,
    },
    /// 좌표는 모두 `shot` 그림 위의 픽셀.
    Click {
        shot: String,
        x: i32,
        y: i32,
        #[serde(default)]
        button: MouseButton,
        #[serde(default = "one")]
        count: u8,
    },
    Move { shot: String, x: i32, y: i32 },
    Drag { shot: String, x: i32, y: i32, to_x: i32, to_y: i32 },
    Scroll {
        shot: String,
        x: i32,
        y: i32,
        #[serde(default)]
        down: i32,
        #[serde(default)]
        right: i32,
    },
    Type { text: String },
    Key { keys: String },
    /// 허용한 앱을 연다(`app` = `hello` 가 알려 준 이름).
    Open { app: String },
    /// 허용한 창을 앞으로 가져온다(`window` = `look` 이 알려 준 번호).
    Focus { window: u64 },
    Wait { ms: u32 },
    /// 기다리는 허락 요청을 거둔다.
    Cancel {},
}

fn one() -> u8 {
    1
}

pub const DEFAULT_EDGE: u32 = 1568;
pub const MIN_EDGE: u32 = 320;
pub const MAX_EDGE: u32 = 2560;

/// PC → 노드.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Reply {
    pub v: u8,
    /// 답하는 명령의 `id`.
    pub re: String,
    pub ok: bool,
    /// 실패 코드(영문 고정). `asking` 은 끝난 답이 아니다 — 오너의 답 뒤에 같은 `re` 로 한 번 더 온다.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub note: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ask: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub state: Option<State>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub shot: Option<Shot>,
}

/// `hello` 의 답.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct State {
    /// `ready` · `stopped` · `off`(PC 앞에서 아직 허용하지 않았다).
    pub phase: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sid: Option<String>,
    /// 허용이 끝날 때까지 남은 초.
    pub seconds_left: u64,
    pub apps: Vec<AppInfo>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct AppInfo {
    pub app: String,
    pub view_only: bool,
}

/// 찍은 화면 한 장. 허용하지 않은 창은 `hidden_windows` 수로만 알린다(이름·제목은 보내지 않는다).
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Shot {
    pub id: String,
    pub width: u32,
    pub height: u32,
    pub windows: Vec<WindowInfo>,
    pub hidden_windows: u32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub image: Option<ImageRef>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct WindowInfo {
    pub window: u64,
    pub app: String,
    pub title: String,
    pub front: bool,
    /// 그림 위의 자리 `[왼쪽, 위, 오른쪽, 아래]`.
    pub area: [i32; 4],
}

/// 같은 방에 먼저 올린 file-v2 첨부.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ImageRef {
    pub blob: String,
    pub mime: String,
}

impl Reply {
    pub fn done(re: &str) -> Reply {
        Reply { v: VERSION, re: re.into(), ok: true, ..Reply::default() }
    }

    pub fn failed(re: &str, code: &str, note: impl Into<String>) -> Reply {
        let note = note.into();
        Reply { v: VERSION, re: re.into(), ok: false, error: Some(code.into()), note: (!note.is_empty()).then_some(note), ..Reply::default() }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(json: &str) -> Result<Command, serde_json::Error> {
        serde_json::from_str(json)
    }

    #[test]
    fn commands_round_trip_with_defaults() {
        let click = parse(r#"{"v":1,"id":"c1","sid":"s","do":{"op":"click","shot":"a","x":10,"y":20}}"#).unwrap();
        assert_eq!(click.op, Op::Click { shot: "a".into(), x: 10, y: 20, button: MouseButton::Left, count: 1 });
        assert_eq!(parse(&serde_json::to_string(&click).unwrap()).unwrap(), click);
        assert_eq!(parse(r#"{"v":1,"id":"h","do":{"op":"hello"}}"#).unwrap().op, Op::Hello {});
        assert_eq!(parse(r#"{"v":1,"id":"l","sid":"s","do":{"op":"look"}}"#).unwrap().op, Op::Look { edge: None });
    }

    #[test]
    fn unknown_operations_and_fields_are_refused() {
        for bad in [
            r#"{"v":1,"id":"x","sid":"s","do":{"op":"shell","text":"dir"}}"#,
            r#"{"v":1,"id":"x","sid":"s","do":{"op":"type","text":"a","force":true}}"#,
            r#"{"v":1,"id":"x","sid":"s","admin":true,"do":{"op":"look"}}"#,
            r#"{"v":1,"sid":"s","do":{"op":"look"}}"#,
        ] {
            assert!(parse(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn a_reply_carries_only_what_it_has() {
        assert_eq!(serde_json::to_string(&Reply::done("c1")).unwrap(), r#"{"v":1,"re":"c1","ok":true}"#);
        assert_eq!(
            serde_json::to_string(&Reply::failed("c1", "stale_shot", "")).unwrap(),
            r#"{"v":1,"re":"c1","ok":false,"error":"stale_shot"}"#
        );
    }
}
