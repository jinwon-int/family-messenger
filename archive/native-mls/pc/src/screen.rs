//! 창에 보일 것: 연결과 조작의 상태를 사람이 읽을 글과 누를 단추로 옮기고, 맡길 앱의 목록을 꾸린다. 그리는 것은 `win::window`.

use serde::{Deserialize, Serialize};

use crate::engine::Shown;
use crate::link::Standing;
use crate::pairing::Registration;
use crate::policy::{exe_name, is_message_app, never_allowed, same_app, AppRule, Mode};
use crate::session::Halt;

/// 고를 수 있는 시간(분).
pub const MINUTES: &[u32] = &[15, 30, 60, 120];
pub const DEFAULT_MINUTES: u32 = 30;

/// 상태 글 아래의 단추.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Action {
    OpenPairing,
    CopyRecord(Registration),
    TrustOwners,
}

impl Action {
    pub fn label(&self) -> &'static str {
        match self {
            Action::OpenPairing => "짝짓기 파일 열기",
            Action::CopyRecord(_) => "등록 기록 복사",
            Action::TrustOwners => "오너의 기기가 맞습니다",
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct View {
    pub headline: String,
    pub detail: String,
    pub action: Option<Action>,
    pub can_begin: bool,
    /// 조작 중이면 화면 맨 위에 띄울 띠.
    pub banner: Option<Banner>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Banner {
    pub text: String,
    /// 멈춰 있다: [멈춤] 대신 [계속].
    pub halted: bool,
    /// [멈춤] 이나 [끝내기] 를 눌렀고 아직 멈추는 중이다.
    pub stopping: bool,
}

pub fn view(paired: bool, shown: &Shown) -> View {
    let mut view = if paired { connected(shown) } else { unpaired() };
    if let Some(trouble) = &shown.trouble {
        if shown.status.standing.is_none() {
            view.headline = "시작할 수 없습니다".into();
        }
        view.detail = trouble.clone();
    }
    view
}

fn unpaired() -> View {
    View {
        headline: "짝짓기가 필요합니다".into(),
        detail: "한데를 운영하는 분에게 받은 짝짓기 파일을 열어 주세요.".into(),
        action: Some(Action::OpenPairing),
        ..View::default()
    }
}

fn connected(shown: &Shown) -> View {
    let status = &shown.status;
    if let Some(seconds) = status.seconds_left {
        return running(shown, seconds);
    }
    let say = |headline: &str, detail: String| View { headline: headline.into(), detail, ..View::default() };
    match &status.standing {
        None => say("연결하는 중입니다", String::new()),
        Some(Standing::Offline(why)) => say("연결되지 않았습니다", format!("{why}\n계속 다시 연결해 봅니다.")),
        Some(Standing::Unregistered(record)) => View {
            action: Some(Action::CopyRecord(record.clone())),
            ..say(
                "이 PC를 등록해야 합니다",
                "아래 단추로 등록 기록을 복사해 한데를 운영하는 분에게 보내 주세요. 비밀은 들어 있지 않습니다. 등록이 끝나면 저절로 넘어갑니다.".into(),
            )
        },
        Some(Standing::Waiting { talk, control }) => {
            let rooms: Vec<&str> = [(*talk, "대화방"), (*control, "조작 통로")].into_iter().filter(|r| r.0).map(|r| r.1).collect();
            say("초대를 기다립니다", format!("등록이 끝났습니다. 아직 들어가지 못한 방: {}", rooms.join(", ")))
        }
        Some(Standing::Stranger) => {
            say("모르는 기기가 들어와 있습니다", "조작 통로에 다른 기기가 있습니다. 그 기기가 나갈 때까지 아무 명령도 듣지 않습니다.".into())
        }
        Some(Standing::Ready { owners, unknown }) => ready(owners, unknown, status.ended.as_deref()),
    }
}

fn ready(owners: &[String], unknown: &[String], ended: Option<&str>) -> View {
    let mut detail = Vec::new();
    if !owners.is_empty() {
        detail.push(ended.map_or("맡길 앱과 시간을 고르고 [시작]을 누르세요.".to_string(), |why| format!("지난 조작은 끝났습니다: {why}.")));
        detail.push(format!("허락해 줄 오너의 기기: {}", owners.join(", ")));
    }
    if !unknown.is_empty() {
        detail.push(format!("대화방에 처음 보는 오너 기기가 있습니다: {}. 오너의 것이 맞으면 아래 단추를 누르세요.", unknown.join(", ")));
    }
    if detail.is_empty() {
        detail.push("대화방에 오너의 기기가 들어와야 허락을 받을 수 있습니다.".to_string());
    }
    View {
        headline: if owners.is_empty() { "오너의 기기를 기다립니다" } else { "시작할 수 있습니다" }.into(),
        detail: detail.join("\n"),
        action: (!unknown.is_empty()).then_some(Action::TrustOwners),
        can_begin: !owners.is_empty(),
        banner: None,
    }
}

fn running(shown: &Shown, seconds: u64) -> View {
    let status = &shown.status;
    let left = format!("{}분 남음", seconds.div_ceil(60));
    let (headline, detail, banner) = match (status.halted, &status.asking, &status.standing) {
        (None, ..) if shown.stopping => ("멈추는 중입니다", "하던 동작을 끊고 대화방에 알리고 있습니다.", "멈추는 중".to_string()),
        (Some(Halt::Here), ..) => ("멈췄습니다", "[계속]을 누르면 이어서 합니다.", "멈췄습니다".to_string()),
        (Some(Halt::Owner), ..) => {
            ("오너가 멈췄습니다", "오너가 대화방에 「조작 계속」이라고 쓰거나, 여기서 [계속]을 누르면 이어서 합니다.", "오너가 멈췄습니다".to_string())
        }
        (None, _, Some(Standing::Offline(_))) => ("조작 중입니다", "연결이 끊겨 다시 연결하고 있습니다.", "연결이 끊겨 다시 연결하는 중".to_string()),
        (None, Some(what), _) => ("조작 중입니다", "오너의 허락을 기다리고 있습니다.", format!("오너의 허락을 기다리는 중: {what}")),
        (None, None, _) => {
            ("조작 중입니다", "맡긴 앱만 보고 만집니다. 마우스나 키보드를 만지면 잠시 비켜섭니다.", "한데가 이 PC를 조작하는 중".to_string())
        }
    };
    View {
        headline: format!("{headline} · {left}"),
        detail: detail.into(),
        action: None,
        can_begin: false,
        banner: Some(Banner { text: format!("{banner} · {left}"), halted: status.halted.is_some(), stopping: shown.stopping }),
    }
}

// ---- 맡길 앱 ----

/// 목록의 한 줄. 고른 것은 적어 두었다가 다음에 다시 보여 준다.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Choice {
    pub label: String,
    pub path: String,
    pub chosen: bool,
    pub view_only: bool,
}

impl Choice {
    pub fn mode_label(&self) -> &'static str {
        if self.view_only { "보기만" } else { "조작" }
    }
}

/// 지금 열려 있는 앱(`(경로, 이름)`)과 전에 고른 앱으로 목록을 만든다. 맡길 수 없는 앱은 넣지 않는다.
pub fn choices(before: &[Choice], open: &[(String, String)]) -> Vec<Choice> {
    let mut list: Vec<Choice> = Vec::new();
    for (path, label) in open.iter().filter(|(path, _)| !path.is_empty() && !never_allowed(path)) {
        if list.iter().any(|c| same_app(&c.path, path)) {
            continue;
        }
        let label = if label.trim().is_empty() { exe_name(path).to_string() } else { label.trim().to_string() };
        let known = before.iter().find(|c| same_app(&c.path, path));
        list.push(Choice {
            label,
            path: path.clone(),
            chosen: known.is_some_and(|c| c.chosen),
            view_only: known.map_or_else(|| is_message_app(path), |c| c.view_only),
        });
    }
    let closed: Vec<Choice> = before.iter().filter(|c| c.chosen && !list.iter().any(|l| same_app(&l.path, &c.path))).cloned().collect();
    list.extend(closed);
    // 이름이 같은 앱이 둘이면 실행 파일 이름을 붙인다: AI 도 사람도 이름으로 가려 부른다.
    let names: Vec<String> = list.iter().map(|c| c.label.to_lowercase()).collect();
    for choice in &mut list {
        if names.iter().filter(|name| **name == choice.label.to_lowercase()).count() > 1 {
            choice.label = format!("{} ({})", choice.label, exe_name(&choice.path));
        }
    }
    list.sort_by_key(|c| c.label.to_lowercase());
    list
}

pub fn rules(choices: &[Choice]) -> Vec<AppRule> {
    let mode = |c: &Choice| if c.view_only { Mode::View } else { Mode::Use };
    choices.iter().filter(|c| c.chosen).map(|c| AppRule { label: c.label.clone(), path: c.path.clone(), mode: mode(c) }).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::agent::Status;

    fn at(standing: Standing) -> Shown {
        Shown { status: Status { standing: Some(standing), ..Status::default() }, ..Shown::default() }
    }

    fn ready_with(owners: &[&str], unknown: &[&str]) -> Shown {
        let list = |ids: &[&str]| ids.iter().map(|s| s.to_string()).collect();
        at(Standing::Ready { owners: list(owners), unknown: list(unknown) })
    }

    #[test]
    fn each_step_of_setting_up_says_what_to_do_next() {
        assert_eq!(view(false, &Shown::default()).action, Some(Action::OpenPairing));
        let record = Registration { device_id: "botpc-study".into(), actor: "botpc".into(), subject: "s".into(), signing_key: "ab".repeat(32) };
        assert_eq!(view(true, &at(Standing::Unregistered(record.clone()))).action, Some(Action::CopyRecord(record)));
        let waiting = view(true, &at(Standing::Waiting { talk: true, control: false }));
        assert!(waiting.detail.contains("대화방") && !waiting.detail.contains("조작 통로"), "{waiting:?}");
        let ready = view(true, &ready_with(&["owner-phone"], &[]));
        assert!(ready.can_begin && ready.action.is_none() && ready.banner.is_none() && ready.detail.contains("owner-phone"));
        let mut over = ready_with(&["owner-phone"], &[]);
        over.status.ended = Some("허용한 시간이 끝났습니다".into());
        assert!(view(true, &over).can_begin && view(true, &over).detail.contains("지난 조작은 끝났습니다: 허용한 시간이 끝났습니다."));
        for standing in [Standing::Offline("x".into()), Standing::Stranger, Standing::Waiting { talk: true, control: true }] {
            assert!(!view(true, &at(standing)).can_begin);
        }
    }

    #[test]
    fn a_new_owner_device_is_trusted_only_after_someone_says_so() {
        let first = view(true, &ready_with(&[], &["owner-phone"]));
        assert!(!first.can_begin && first.action == Some(Action::TrustOwners) && first.detail.contains("owner-phone"), "{first:?}");
        let later = view(true, &ready_with(&["owner-phone"], &["owner-tablet"]));
        assert!(later.can_begin && later.action == Some(Action::TrustOwners), "the known device is enough to begin: {later:?}");
        assert!(!view(true, &ready_with(&[], &[])).can_begin);
    }

    #[test]
    fn the_banner_is_up_exactly_while_the_pc_is_operated() {
        let mut shown = ready_with(&["owner-phone"], &[]);
        shown.status.seconds_left = Some(61);
        let banner = |shown: &Shown| view(true, shown).banner.expect("a banner");
        assert_eq!(banner(&shown), Banner { text: "한데가 이 PC를 조작하는 중 · 2분 남음".into(), halted: false, stopping: false });
        shown.stopping = true;
        assert!(banner(&shown).text.starts_with("멈추는 중") && banner(&shown).stopping, "the press shows at once");
        shown.stopping = false;
        shown.status.asking = Some("「결제하기」 누르기".into());
        assert!(banner(&shown).text.contains("허락을 기다리는 중: 「결제하기」 누르기"));
        shown.status.standing = Some(Standing::Offline("x".into()));
        assert!(banner(&shown).text.contains("연결이 끊겨"), "still up when the connection drops");
        for by in [Halt::Here, Halt::Owner] {
            shown.status.halted = Some(by);
            assert!(banner(&shown).halted && banner(&shown).text.contains("멈췄습니다"));
        }
        assert!(!view(true, &shown).can_begin);
    }

    #[test]
    fn what_went_wrong_is_shown() {
        let mut shown = ready_with(&["owner-phone"], &[]);
        shown.trouble = Some("허용할 앱을 하나 이상 골라 주세요".into());
        let after = view(true, &shown);
        assert!(after.can_begin && after.detail == "허용할 앱을 하나 이상 골라 주세요");
        let dead = view(true, &Shown { trouble: Some("화면을 쓸 수 없습니다: x".into()), ..Shown::default() });
        assert_eq!((dead.headline.as_str(), dead.can_begin), ("시작할 수 없습니다", false));
    }

    #[test]
    fn the_app_list_remembers_choices_and_leaves_out_what_cannot_be_given() {
        let app = |path: &str, label: &str| (path.to_string(), label.to_string());
        let open = [
            app(r"C:\Program Files\Google\Chrome\Application\chrome.exe", "Google Chrome"),
            app(r"C:\Program Files\Google\Chrome\Application\chrome.exe", "Google Chrome"),
            app(r"C:\Windows\explorer.exe", "Windows 탐색기"),
            app(r"C:\Program Files\Kakao\KakaoTalk\KakaoTalk.exe", "KakaoTalk"),
            app("", "이름 없는 창"),
        ];
        let mut list = choices(&[], &open);
        assert_eq!(list.iter().map(|c| (c.label.as_str(), c.chosen, c.view_only)).collect::<Vec<_>>(), [("Google Chrome", false, false), ("KakaoTalk", false, true)]);
        assert!(rules(&list).is_empty(), "nothing is given until someone picks it");

        // 고른 것은 앱을 닫아도 남고, 고르지 않은 것은 닫으면 사라진다. 스토어 앱은 판이 바뀌어도 같은 앱이다.
        list[0].chosen = true;
        list.push(Choice { label: "메모장".into(), path: r"C:\Program Files\WindowsApps\Microsoft.WindowsNotepad_11.1_x64__abc\Notepad\Notepad.exe".into(), chosen: true, view_only: true });
        let newer = r"C:\Program Files\WindowsApps\Microsoft.WindowsNotepad_11.2_x64__abc\Notepad\Notepad.exe";
        let list = choices(&list, &[app(newer, "메모장")]);
        assert_eq!(list.iter().map(|c| (c.label.as_str(), c.chosen, c.view_only)).collect::<Vec<_>>(), [("Google Chrome", true, false), ("메모장", true, true)]);
        assert_eq!(rules(&list)[1], AppRule { label: "메모장".into(), path: newer.into(), mode: Mode::View });

        let twins = choices(&[], &[app(r"C:\a\one.exe", "도구"), app(r"C:\b\two.exe", "도구")]);
        assert_eq!(twins.iter().map(|c| c.label.as_str()).collect::<Vec<_>>(), ["도구 (one.exe)", "도구 (two.exe)"]);
    }
}
