//! 무엇을 그냥 하고, 무엇을 오너에게 묻고, 무엇을 아예 하지 않는가.
//!
//! 이 판정은 **PC 안에서** 한다. 명령을 보내는 쪽(AI 참여 노드)이 속거나 틀려도 PC 가 다시 거른다.
//! 화면 요소의 이름으로 위험을 짐작하는 부분은 어림이다 — 그래서 모르면 묻는 쪽으로 틀리게 짰다.
//! 운영체제를 모르는 순수 함수라 리눅스에서 시험한다.

/// 누를 수 있는 것의 갈래. 운영체제가 알려 준 역할을 네 가지로 줄였다.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Kind {
    /// 단추·메뉴·체크 상자처럼 누르면 일이 일어나는 것.
    Button,
    /// 링크·목록 항목. 긴 글(기사 제목 등)이 이름이 될 수 있다.
    Link,
    /// 글자를 치는 칸.
    Edit,
    /// 그림처럼 누를 수 있는지 알 수 없는 것. 브라우저가 화면 요소를 알려 주지 않아 페이지 전체로만 보이는 자리도 여기 든다 —
    /// 그때는 결제 단추인지 비밀번호 칸인지 구별할 수 없으니 묻는다.
    Unknown,
    /// 빈 바탕·글·창 틀. 누르는 일이 달린 글일 수도 있다.
    #[default]
    Surface,
}

/// 화면 요소 하나에 대해 운영체제가 알려 준 것.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Element {
    pub name: String,
    pub kind: Kind,
    pub password: bool,
    /// 웹 페이지 안이면 그 페이지와, 그 페이지를 담은 바깥 페이지들의 호스트(소문자).
    pub sites: Vec<String>,
}

/// 묻는 까닭.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Danger {
    Pay,
    Send,
    Delete,
    Grant,
    /// 이름을 읽을 수 없어 무엇인지 모른다.
    Unnamed,
}

impl Danger {
    /// 허락 요청의 「영향」 줄.
    pub fn effect(self) -> &'static str {
        match self {
            Danger::Pay => "돈이 나가거나 주문이 될 수 있습니다",
            Danger::Send => "글이나 파일이 다른 사람에게 전달될 수 있습니다",
            Danger::Delete => "지워지거나 되돌릴 수 없을 수 있습니다",
            Danger::Grant => "동의·설치·로그인 상태가 바뀔 수 있습니다",
            Danger::Unnamed => "이름을 읽을 수 없어 무엇을 누르는지 모릅니다",
        }
    }
}

/// 하지 않는 까닭(허락으로도 풀리지 않는다).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    Password,
    NotText,
    Address,
    Key,
    ViewOnly,
    /// 한데 대화 화면. 이 PC 의 브라우저에 오너로 로그인해 있으면, 그것을 누르는 쪽이 오너인 척 허락하고 말할 수 있다.
    OurChat,
}

impl Refusal {
    pub fn code(self) -> &'static str {
        match self {
            Refusal::Password => "password_field",
            Refusal::NotText => "not_a_text_field",
            Refusal::Address => "blocked_address",
            Refusal::Key => "blocked_key",
            Refusal::ViewOnly => "view_only_app",
            Refusal::OurChat => "hande_itself",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Verdict {
    Allow,
    Ask(Danger),
    Refuse(Refusal),
}

// ---- 이름으로 위험 짐작하기 ----

const PAY_KO: &[&str] = &[
    "결제", "구매", "주문하기", "주문완료", "바로주문", "송금", "이체", "출금", "입금", "충전", "구독", "입찰", "청약", "매수", "매도", "납부", "후원",
    "기부",
];
const PAY_EN: &[&str] = &["pay", "payment", "buy", "purchase", "order", "checkout", "transfer", "withdraw", "subscribe", "bid", "donate"];
const SEND_KO: &[&str] = &["보내기", "전송", "발송", "게시", "올리기", "등록", "제출", "신청", "접수", "예약하기", "예약완료", "통화", "전화걸기"];
const SEND_EN: &[&str] = &["send", "post", "publish", "submit", "tweet", "upload", "book"];
const DELETE_KO: &[&str] = &["삭제", "지우기", "제거", "비우기", "탈퇴", "해지", "초기화", "포맷", "폐기", "차단"];
const DELETE_EN: &[&str] = &["delete", "remove", "erase", "uninstall", "reset", "discard", "deactivate", "unsubscribe"];
const GRANT_KO: &[&str] = &["동의", "허용", "승인", "설치", "실행", "로그인", "로그아웃", "인증", "서명"];
const GRANT_EN: &[&str] = &["agree", "accept", "allow", "approve", "install", "run", "login", "logout", "sign"];

/// 위험한 말이 들었지만 누르는 일이 아닌 이름.
const HARMLESS_KO: &[&str] = &["등록정보", "등록일", "미등록", "실행취소", "다시실행", "실행 취소", "다시 실행"];

/// 링크·목록 항목은 이보다 길면 글 제목으로 보고 이름만으로 묻지 않는다.
const LINK_LABEL_CHARS: usize = 20;
/// 단추 이름이 이보다 길면 설명문이 섞인 것이라 앞부분만 본다.
const BUTTON_LABEL_CHARS: usize = 60;

fn compact(s: &str) -> String {
    s.chars().filter(|c| !c.is_whitespace()).collect::<String>().to_lowercase()
}

fn has_word(lower: &str, words: &[&str]) -> bool {
    lower.split(|c: char| !c.is_ascii_alphanumeric()).any(|token| words.contains(&token))
}

/// 이름에 든 위험한 말. 돈 → 삭제 → 전송 → 동의 순서로 본다(「결제 등록」은 돈).
pub fn danger_in(name: &str) -> Option<Danger> {
    let tight = compact(name);
    let lower = name.to_lowercase();
    if HARMLESS_KO.iter().any(|w| tight.contains(&compact(w))) {
        return None;
    }
    let table = [
        (PAY_KO, PAY_EN, Danger::Pay),
        (DELETE_KO, DELETE_EN, Danger::Delete),
        (SEND_KO, SEND_EN, Danger::Send),
        (GRANT_KO, GRANT_EN, Danger::Grant),
    ];
    table.into_iter().find(|(ko, en, _)| ko.iter().any(|w| tight.contains(w)) || has_word(&lower, en)).map(|(_, _, danger)| danger)
}

const MONEY_TITLES: &[&str] = &["결제", "주문서", "주문/결제", "주문하기", "송금", "이체", "납부", "checkout", "payment"];
const MESSAGE_TITLES: &[&str] = &["채팅", "메시지", "메일", "쪽지", "댓글", "chat", "message", "mail", "inbox", "compose", "messenger"];
const MESSAGE_APPS: &[&str] = &[
    "kakaotalk.exe", "line.exe", "telegram.exe", "discord.exe", "slack.exe", "outlook.exe", "olk.exe", "thunderbird.exe", "ms-teams.exe", "teams.exe",
    "whatsapp.exe", "whatsapp.root.exe", "nateon.exe", "zoom.exe", "hxoutlook.exe",
];
/// 허용한 앱이라도 이런 창은 보내지도 만지지도 않는다.
const PRIVATE_TITLES: &[&str] = &["비밀번호", "password", "인증서", "보안카드", "certificate", "본인확인", "계좌비밀번호"];
const BROWSERS: &[&str] = &["chrome.exe", "msedge.exe", "firefox.exe", "whale.exe", "brave.exe", "opera.exe", "vivaldi.exe"];

fn title_has(title: &str, words: &[&str]) -> bool {
    let tight = compact(title);
    words.iter().any(|w| tight.contains(&compact(w)))
}

pub fn is_private_title(title: &str) -> bool {
    title_has(title, PRIVATE_TITLES) || is_our_chat(title)
}

/// 한데 웹(`web/hande/index.html` 의 제목)을 띄운 창. 브라우저는 제목 뒤에 제 이름이나 「외 n페이지」를 붙인다.
/// 「한데 모은 소식」처럼 문장이 이어지는 제목은 아니다.
fn is_our_chat(title: &str) -> bool {
    let Some(rest) = title.trim().strip_prefix("한데") else { return false };
    rest.is_empty() || [" -", " –", " —", " 외 ", " and "].iter().any(|next| rest.starts_with(next))
}

/// 주소에서 호스트만. 주소가 아니거나 호스트가 없으면(`file:`) 빈 글.
pub fn site_of(url: &str) -> String {
    let Some((_, rest)) = url.split_once("://") else { return String::new() };
    let authority = rest.split(['/', '?', '#']).next().unwrap_or_default();
    let host = authority.rsplit('@').next().unwrap_or_default();
    let host = match host.strip_prefix('[') {
        Some(v6) => v6.split(']').next().unwrap_or_default(),
        None => host.split(':').next().unwrap_or_default(),
    };
    host.trim_end_matches('.').to_lowercase()
}

/// 창 하나에 대해 판정이 보는 것: 실행 파일 이름(소문자)과 제목.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Place<'a> {
    pub exe: &'a str,
    pub title: &'a str,
}

impl Place<'_> {
    fn money(&self) -> bool {
        title_has(self.title, MONEY_TITLES)
    }

    fn message(&self) -> bool {
        MESSAGE_APPS.contains(&self.exe.to_lowercase().as_str()) || title_has(self.title, MESSAGE_TITLES)
    }

    fn browser(&self) -> bool {
        BROWSERS.contains(&self.exe.to_lowercase().as_str())
    }
}

/// 요소 하나를 누르면(왼쪽 단추, 또는 선택된 채 Enter·Space) 어떻게 되는가.
pub fn judge_press(place: &Place<'_>, target: Option<&Element>) -> Verdict {
    let Some(el) = target else { return Verdict::Ask(Danger::Unnamed) };
    let name = el.name.trim();
    let chars = name.chars().count();
    match el.kind {
        Kind::Edit => Verdict::Allow,
        // 웹에는 단추라고 밝히지 않고 글에 누르기만 달아 둔 단추가 많다 — 짧은 글은 단추로 보고, 긴 글과 빈 바탕만 그냥 누른다.
        Kind::Surface if name.is_empty() || chars > LINK_LABEL_CHARS => Verdict::Allow,
        Kind::Button | Kind::Link | Kind::Unknown if name.is_empty() => Verdict::Ask(Danger::Unnamed),
        Kind::Link if chars > LINK_LABEL_CHARS && !place.money() => Verdict::Allow,
        Kind::Button | Kind::Link | Kind::Unknown | Kind::Surface => {
            let label: String = name.chars().take(BUTTON_LABEL_CHARS).collect();
            match danger_in(&label) {
                Some(danger) => Verdict::Ask(danger),
                // 결제 화면에서는 「확인」·「다음」도 돈이 나가는 단추일 수 있다.
                None if place.money() => Verdict::Ask(Danger::Pay),
                None => Verdict::Allow,
            }
        }
    }
}

/// 끌어다 놓을 때. 다른 창에 놓으면 파일이나 글이 그 앱으로 넘어간다(대화창에 놓으면 보내진다).
pub fn judge_drag(from: &Place<'_>, to: &Place<'_>, same_window: bool) -> Verdict {
    if from.money() || to.money() {
        Verdict::Ask(Danger::Pay) // 「밀어서 결제」
    } else if !same_window {
        Verdict::Ask(Danger::Send)
    } else {
        Verdict::Allow
    }
}

/// 주소 칸에 치면 화면을 거치지 않고 일을 벌이거나 비밀 화면을 여는 머리말.
const BLOCKED_ADDRESSES: &[&str] = &["javascript:", "data:", "file:", "view-source:", "chrome:", "edge:", "about:", "ms-settings:", "shell:", "\\\\"];

/// 글자를 칠 때. `text` 안의 줄바꿈은 Enter 와 같으므로 [`judge_key`] 의 판정을 함께 받는다.
pub fn judge_type(place: &Place<'_>, focus: Option<&Element>, text: &str) -> Verdict {
    let Some(el) = focus else { return Verdict::Ask(Danger::Unnamed) };
    if el.password {
        return Verdict::Refuse(Refusal::Password);
    }
    if matches!(el.kind, Kind::Button | Kind::Link) {
        return Verdict::Refuse(Refusal::NotText);
    }
    let start = text.trim_start().to_lowercase();
    if BLOCKED_ADDRESSES.iter().any(|p| start.starts_with(p)) {
        return Verdict::Refuse(Refusal::Address);
    }
    if el.kind == Kind::Unknown {
        return Verdict::Ask(Danger::Unnamed);
    }
    if text.contains('\n') || text.contains('\r') {
        return judge_key(place, focus, &Chord::plain(Key::Enter));
    }
    Verdict::Allow
}

/// 글쇠 하나(또는 묶음)를 누를 때.
pub fn judge_key(place: &Place<'_>, focus: Option<&Element>, chord: &Chord) -> Verdict {
    if chord.blocked() || (place.browser() && chord.opens_devtools()) {
        return Verdict::Refuse(Refusal::Key);
    }
    let in_text = focus.is_some_and(|e| e.kind == Kind::Edit);
    match chord.key {
        // 글자 칸에서 묶음 없이 누르는 글자 글쇠는 `type` 과 같다.
        Key::Char(_) | Key::Space if !chord.ctrl && !chord.alt && in_text => {
            if focus.is_some_and(|e| e.password) { Verdict::Refuse(Refusal::Password) } else { Verdict::Allow }
        }
        // Ctrl+Enter 는 메일·댓글에서 대개 「보내기」다.
        Key::Enter if chord.ctrl => Verdict::Ask(if place.money() { Danger::Pay } else { Danger::Send }),
        Key::Enter if focus.is_some_and(|e| e.kind == Kind::Edit || e.kind == Kind::Surface) => {
            if place.money() {
                Verdict::Ask(Danger::Pay)
            } else if place.message() {
                Verdict::Ask(Danger::Send)
            } else {
                Verdict::Allow
            }
        }
        Key::Enter | Key::Space => judge_press(place, focus),
        Key::Delete if !in_text => Verdict::Ask(Danger::Delete),
        _ => Verdict::Allow,
    }
}

// ---- 글쇠 ----

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Key {
    Enter,
    Tab,
    Escape,
    Backspace,
    Delete,
    Space,
    Up,
    Down,
    Left,
    Right,
    Home,
    End,
    PageUp,
    PageDown,
    F(u8),
    /// 영문 소문자·숫자·`+ - = [ ] / . ,`.
    Char(char),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Chord {
    pub ctrl: bool,
    pub shift: bool,
    pub alt: bool,
    pub key: Key,
}

impl Chord {
    pub const fn plain(key: Key) -> Chord {
        Chord { ctrl: false, shift: false, alt: false, key }
    }

    /// `ctrl+shift+t` 같은 글을 읽는다. 윈도우 글쇠는 이름 자체가 없다 — 시작 메뉴·실행 창·화면 잠금을 열 수 없다.
    pub fn parse(text: &str) -> Option<Chord> {
        let lower = text.trim().to_lowercase();
        // `ctrl++`: 마지막 글자가 더하기 글쇠.
        let (mods, key) = match lower.strip_suffix("++") {
            Some(rest) => (rest.to_string(), "+".to_string()),
            None if lower == "+" => (String::new(), "+".to_string()),
            None => match lower.rsplit_once('+') {
                Some((mods, key)) => (mods.to_string(), key.to_string()),
                None => (String::new(), lower.clone()),
            },
        };
        let mut chord = Chord::plain(Key::parse(key.trim())?);
        for part in mods.split('+').map(str::trim).filter(|p| !p.is_empty()) {
            match part {
                "ctrl" | "control" => chord.ctrl = true,
                "shift" => chord.shift = true,
                "alt" => chord.alt = true,
                _ => return None,
            }
        }
        Some(chord)
    }

    /// 다른 앱으로 넘어가거나 시스템 화면을 여는 묶음.
    fn blocked(&self) -> bool {
        (self.ctrl && self.alt) || (self.alt && matches!(self.key, Key::Tab | Key::Escape)) || (self.ctrl && self.key == Key::Escape)
    }

    fn opens_devtools(&self) -> bool {
        self.key == Key::F(12) || (self.ctrl && self.shift && matches!(self.key, Key::Char('i' | 'j' | 'c' | 'k')))
    }

    /// 클립보드에서 붙여 넣는 묶음인가 — 사람이 복사해 둔 것을 쏟아 놓지 않도록 부르는 쪽이 따로 확인한다.
    pub fn pastes(&self) -> bool {
        self.ctrl && self.key == Key::Char('v')
    }

    pub fn copies(&self) -> bool {
        self.ctrl && matches!(self.key, Key::Char('c' | 'x'))
    }
}

impl Key {
    fn parse(name: &str) -> Option<Key> {
        Some(match name {
            "enter" | "return" => Key::Enter,
            "tab" => Key::Tab,
            "esc" | "escape" => Key::Escape,
            "backspace" => Key::Backspace,
            "delete" | "del" => Key::Delete,
            "space" => Key::Space,
            "up" => Key::Up,
            "down" => Key::Down,
            "left" => Key::Left,
            "right" => Key::Right,
            "home" => Key::Home,
            "end" => Key::End,
            "pageup" => Key::PageUp,
            "pagedown" => Key::PageDown,
            _ => {
                if let Some(n) = name.strip_prefix('f').and_then(|n| n.parse::<u8>().ok()) {
                    return (1..=12).contains(&n).then_some(Key::F(n));
                }
                let mut chars = name.chars();
                match (chars.next(), chars.next()) {
                    (Some(c), None) if c.is_ascii_lowercase() || c.is_ascii_digit() || "+-=[]/.,".contains(c) => Key::Char(c),
                    _ => return None,
                }
            }
        })
    }
}

// ---- 허용한 앱 ----

/// 앱을 어디까지 맡기는가.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    /// 보고 만진다(위험한 것은 묻는다).
    Use,
    /// 화면만 본다.
    View,
}

/// PC 앞의 사람이 고른 앱 하나.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AppRule {
    /// 사람이 읽는 이름.
    pub label: String,
    /// 실행 파일 전체 경로.
    pub path: String,
    pub mode: Mode,
}

/// 허용 목록에 넣을 수 없는 프로그램: 명령창·시스템 도구·비밀번호 보관함·파일 탐색기.
const NEVER: &[&str] = &[
    "cmd.exe", "powershell.exe", "powershell_ise.exe", "pwsh.exe", "windowsterminal.exe", "wt.exe", "conhost.exe", "openconsole.exe", "wsl.exe", "bash.exe",
    "mshta.exe", "wscript.exe", "cscript.exe", "regedit.exe", "mmc.exe", "taskmgr.exe", "msconfig.exe", "msiexec.exe", "rundll32.exe", "control.exe",
    "systemsettings.exe", "explorer.exe", "1password.exe", "keepass.exe", "keepassxc.exe", "bitwarden.exe", "lastpass.exe", "credentialuibroker.exe",
    "consent.exe", "logonui.exe", "hande-pc.exe",
];

pub fn exe_name(path: &str) -> &str {
    path.rsplit(['\\', '/']).next().unwrap_or(path)
}

pub fn never_allowed(path: &str) -> bool {
    NEVER.contains(&exe_name(path).to_lowercase().as_str())
}

/// 대화 · 메일 앱인가. 남의 글이 오가는 곳이라 처음에는 보기만 권한다.
pub fn is_message_app(path: &str) -> bool {
    MESSAGE_APPS.contains(&exe_name(path).to_lowercase().as_str())
}

pub fn same_app(a: &str, b: &str) -> bool {
    app_key(a) == app_key(b)
}

/// 같은 앱인지 견주는 값. 스토어 앱은 경로에 버전이 들어 업데이트마다 바뀌므로 버전만 뺀다.
/// `…\WindowsApps\이름_버전_구조__게시자\…\앱.exe` → `이름__게시자\앱.exe`
fn app_key(path: &str) -> String {
    let lower = path.replace('/', "\\").to_lowercase();
    if let Some((_, inside)) = lower.split_once("\\windowsapps\\") {
        if let Some((package, _)) = inside.split_once('\\') {
            if let (Some((name, _)), Some((_, publisher))) = (package.split_once('_'), package.rsplit_once("__")) {
                return format!("{name}__{publisher}\\{}", exe_name(&lower));
            }
        }
    }
    lower
}

/// 이 창의 앱에 걸린 규칙. 없으면 가리고 만지지 않는다.
pub fn rule_for<'a>(rules: &'a [AppRule], path: &str) -> Option<&'a AppRule> {
    if path.is_empty() || never_allowed(path) {
        return None;
    }
    let key = app_key(path);
    rules.iter().find(|r| app_key(&r.path) == key)
}

#[cfg(test)]
mod tests {
    use super::*;

    const NOTE: Place<'_> = Place { exe: "notepad.exe", title: "제목 없음 - 메모장" };
    const SHOP: Place<'_> = Place { exe: "chrome.exe", title: "주문/결제 - 어느 가게 - Chrome" };
    const NEWS: Place<'_> = Place { exe: "chrome.exe", title: "오늘의 소식 - Chrome" };
    const TALK: Place<'_> = Place { exe: "KakaoTalk.exe", title: "엄마" };

    fn el(kind: Kind, name: &str) -> Element {
        Element { name: name.into(), kind, ..Element::default() }
    }

    #[test]
    fn risky_buttons_ask_and_plain_ones_do_not() {
        for (name, danger) in [
            ("결제하기", Danger::Pay),
            ("바로 구매", Danger::Pay),
            ("Place your order", Danger::Pay),
            ("보내기", Danger::Send),
            ("댓글 등록", Danger::Send),
            ("Send", Danger::Send),
            ("삭제(D)", Danger::Delete),
            ("휴지통 비우기", Danger::Delete),
            ("모두 동의", Danger::Grant),
            ("Install now", Danger::Grant),
        ] {
            assert_eq!(judge_press(&NEWS, Some(&el(Kind::Button, name))), Verdict::Ask(danger), "{name}");
        }
        for name in ["확인", "다음", "저장", "파일", "Display settings", "Border", "등록 정보", "실행 취소", "Signal"] {
            assert_eq!(judge_press(&NEWS, Some(&el(Kind::Button, name))), Verdict::Allow, "{name}");
        }
    }

    #[test]
    fn unnamed_or_unreadable_targets_ask() {
        assert_eq!(judge_press(&NEWS, None), Verdict::Ask(Danger::Unnamed));
        for kind in [Kind::Button, Kind::Link, Kind::Unknown] {
            assert_eq!(judge_press(&NEWS, Some(&el(kind, "  "))), Verdict::Ask(Danger::Unnamed), "{kind:?}");
        }
        assert_eq!(judge_press(&NEWS, Some(&el(Kind::Surface, ""))), Verdict::Allow, "blank space");
        assert_eq!(judge_press(&NEWS, Some(&el(Kind::Edit, ""))), Verdict::Allow, "focusing a field");
    }

    #[test]
    fn every_button_on_a_payment_page_asks() {
        for name in ["확인", "다음", "쿠폰 적용"] {
            assert_eq!(judge_press(&SHOP, Some(&el(Kind::Button, name))), Verdict::Ask(Danger::Pay), "{name}");
        }
        assert_eq!(judge_key(&SHOP, Some(&el(Kind::Edit, "받는 분")), &Chord::plain(Key::Enter)), Verdict::Ask(Danger::Pay));
    }

    #[test]
    fn a_long_headline_with_a_risky_word_is_just_a_link() {
        let headline = el(Kind::Link, "카드 결제가 안 될 때 확인해야 할 다섯 가지 방법");
        assert_eq!(judge_press(&NEWS, Some(&headline)), Verdict::Allow);
        assert_eq!(judge_press(&SHOP, Some(&headline)), Verdict::Ask(Danger::Pay), "but not on a payment page");
        assert_eq!(judge_press(&NEWS, Some(&el(Kind::Link, "바로 결제"))), Verdict::Ask(Danger::Pay));
    }

    #[test]
    fn short_text_that_may_be_a_button_is_judged_like_one() {
        assert_eq!(judge_press(&NEWS, Some(&el(Kind::Surface, "바로 구매"))), Verdict::Ask(Danger::Pay), "a div with a click handler");
        assert_eq!(judge_press(&NEWS, Some(&el(Kind::Surface, "더 보기"))), Verdict::Allow);
        assert_eq!(judge_press(&NEWS, Some(&el(Kind::Surface, "이 상품은 주문 뒤 이틀 안에 보내 드리며 결제는 카드로 합니다"))), Verdict::Allow, "a paragraph");
        assert_eq!(judge_press(&SHOP, Some(&el(Kind::Surface, "다음"))), Verdict::Ask(Danger::Pay), "anything on a payment page");
    }

    #[test]
    fn dropping_into_another_window_asks() {
        assert_eq!(judge_drag(&NOTE, &NOTE, true), Verdict::Allow);
        assert_eq!(judge_drag(&NOTE, &TALK, false), Verdict::Ask(Danger::Send));
        assert_eq!(judge_drag(&SHOP, &SHOP, true), Verdict::Ask(Danger::Pay), "slide to pay");
    }

    #[test]
    fn enter_asks_where_it_sends() {
        let field = el(Kind::Edit, "메시지 입력");
        let enter = Chord::plain(Key::Enter);
        assert_eq!(judge_key(&TALK, Some(&field), &enter), Verdict::Ask(Danger::Send));
        assert_eq!(judge_type(&TALK, Some(&field), "지금 가요\n"), Verdict::Ask(Danger::Send), "a newline is Enter");
        assert_eq!(judge_type(&TALK, Some(&field), "지금 가요"), Verdict::Allow, "writing without sending");
        assert_eq!(judge_key(&NOTE, Some(&field), &enter), Verdict::Allow);
        assert_eq!(judge_type(&NOTE, Some(&field), "우유\n계란\n"), Verdict::Allow);
        assert_eq!(judge_key(&NEWS, Some(&el(Kind::Button, "구독하기")), &enter), Verdict::Ask(Danger::Pay), "a focused button");
        assert_eq!(judge_key(&NEWS, Some(&el(Kind::Button, "구독하기")), &Chord::plain(Key::Space)), Verdict::Ask(Danger::Pay));
        assert_eq!(judge_key(&NEWS, None, &enter), Verdict::Ask(Danger::Unnamed));
        assert_eq!(judge_key(&NOTE, Some(&field), &Chord::parse("ctrl+enter").unwrap()), Verdict::Ask(Danger::Send), "the usual send chord");
    }

    #[test]
    fn password_fields_are_never_typed_into() {
        let secret = Element { name: "비밀번호".into(), kind: Kind::Edit, password: true, ..Element::default() };
        assert_eq!(judge_type(&NEWS, Some(&secret), "hunter2"), Verdict::Refuse(Refusal::Password));
        let one = Chord::parse("a").unwrap();
        assert_eq!(judge_key(&NEWS, Some(&secret), &one), Verdict::Refuse(Refusal::Password), "nor letter by letter");
        assert_eq!(judge_press(&NEWS, Some(&secret)), Verdict::Allow, "clicking it is fine — a person types the rest");
    }

    #[test]
    fn typing_needs_a_text_field_and_an_ordinary_address() {
        assert_eq!(judge_type(&NEWS, Some(&el(Kind::Button, "검색")), "x"), Verdict::Refuse(Refusal::NotText));
        assert_eq!(judge_type(&NEWS, None, "x"), Verdict::Ask(Danger::Unnamed));
        assert_eq!(judge_type(&NEWS, Some(&el(Kind::Surface, "")), "x"), Verdict::Allow, "custom-drawn editors");
        assert_eq!(judge_type(&NEWS, Some(&el(Kind::Unknown, "")), "x"), Verdict::Ask(Danger::Unnamed), "a page that hides its fields");
        let bar = el(Kind::Edit, "주소창");
        for text in ["javascript:alert(1)", "  JavaScript:x", "chrome://password-manager", "file:///C:/Users", "\\\\server\\share"] {
            assert_eq!(judge_type(&NEWS, Some(&bar), text), Verdict::Refuse(Refusal::Address), "{text}");
        }
        assert_eq!(judge_type(&NEWS, Some(&bar), "example.com\n"), Verdict::Allow);
    }

    #[test]
    fn delete_asks_outside_a_text_field() {
        let delete = Chord::plain(Key::Delete);
        assert_eq!(judge_key(&NEWS, Some(&el(Kind::Edit, "")), &delete), Verdict::Allow);
        assert_eq!(judge_key(&NEWS, Some(&el(Kind::Link, "사진 1")), &delete), Verdict::Ask(Danger::Delete));
        assert_eq!(judge_key(&NEWS, None, &delete), Verdict::Ask(Danger::Delete));
    }

    #[test]
    fn chords_parse_and_system_ones_are_refused() {
        assert_eq!(Chord::parse("Ctrl+Shift+T"), Some(Chord { ctrl: true, shift: true, alt: false, key: Key::Char('t') }));
        assert_eq!(Chord::parse("ctrl++"), Some(Chord { ctrl: true, shift: false, alt: false, key: Key::Char('+') }));
        assert_eq!(Chord::parse("+"), Some(Chord::plain(Key::Char('+'))));
        assert_eq!(Chord::parse("F5"), Some(Chord::plain(Key::F(5))));
        for bad in ["", "win+r", "meta+l", "f13", "f0", "ctrl+", "hyper+a", "가"] {
            assert_eq!(Chord::parse(bad), None, "{bad}");
        }
        for system in ["alt+tab", "alt+shift+tab", "ctrl+esc", "ctrl+shift+esc", "ctrl+alt+delete", "alt+esc"] {
            let chord = Chord::parse(system).unwrap();
            assert_eq!(judge_key(&NOTE, Some(&el(Kind::Edit, "")), &chord), Verdict::Refuse(Refusal::Key), "{system}");
        }
        let console = Chord::parse("ctrl+shift+j").unwrap();
        assert_eq!(judge_key(&NEWS, Some(&el(Kind::Edit, "")), &console), Verdict::Refuse(Refusal::Key));
        assert_eq!(judge_key(&NOTE, Some(&el(Kind::Edit, "")), &console), Verdict::Allow, "only browsers have one");
        assert!(Chord::parse("ctrl+v").unwrap().pastes() && Chord::parse("ctrl+x").unwrap().copies());
    }

    #[test]
    fn apps_match_by_path_and_store_apps_across_updates() {
        let rules = vec![
            AppRule { label: "메모장".into(), path: r"C:\Windows\System32\notepad.exe".into(), mode: Mode::Use },
            AppRule {
                label: "계산기".into(),
                path: r"C:\Program Files\WindowsApps\Microsoft.WindowsCalculator_11.2_x64__8wekyb3d8bbwe\CalculatorApp.exe".into(),
                mode: Mode::View,
            },
            AppRule { label: "명령창".into(), path: r"C:\Windows\System32\cmd.exe".into(), mode: Mode::Use },
        ];
        assert_eq!(rule_for(&rules, r"c:\windows\system32\NOTEPAD.EXE").map(|r| r.label.as_str()), Some("메모장"));
        assert!(rule_for(&rules, r"C:\Users\a\Downloads\notepad.exe").is_none(), "same name, other place");
        let newer = r"C:\Program Files\WindowsApps\Microsoft.WindowsCalculator_12.0.1_x64__8wekyb3d8bbwe\CalculatorApp.exe";
        assert_eq!(rule_for(&rules, newer).map(|r| r.mode), Some(Mode::View));
        let impostor = r"C:\Program Files\WindowsApps\Microsoft.WindowsCalculator_12.0.1_x64__other\CalculatorApp.exe";
        assert!(rule_for(&rules, impostor).is_none(), "another publisher");
        assert!(rule_for(&rules, r"C:\Windows\System32\cmd.exe").is_none(), "a shell stays refused even when listed");
        assert!(rule_for(&rules, "").is_none());
    }

    #[test]
    fn secret_windows_are_private_whatever_the_app() {
        for title in ["Google 비밀번호 관리자 - Chrome", "Password Manager", "공동 인증서 선택", "보안 카드 입력"] {
            assert!(is_private_title(title), "{title}");
        }
        assert!(!is_private_title("장보기 목록 - 메모장"));
    }

    #[test]
    fn our_own_chat_is_private_in_every_browser() {
        // 웹의 제목이 바뀌면 이 규칙도 함께 바뀌어야 한다.
        let page = include_str!("../../web/hande/index.html");
        let title = page.split_once("<title>").and_then(|(_, t)| t.split_once("</title>")).map(|(t, _)| t).expect("a title");
        for suffix in ["", " - Chrome", " - Google Chrome", " — Mozilla Firefox", " 외 페이지 2개 - 개인 - Microsoft\u{200b} Edge", " and 2 more pages - Personal - Microsoft Edge"] {
            assert!(is_private_title(&format!("{title}{suffix}")), "{title}{suffix}");
        }
        for other in ["한데 모은 오늘의 소식 - Chrome", "한데서 자는 고양이 - Chrome", "추운 한데 - Chrome"] {
            assert!(!is_private_title(other), "{other}");
        }
    }

    #[test]
    fn a_site_is_the_host_of_an_address() {
        for (url, site) in [
            ("https://Chat.Example.org/?x=https://other.test/", "chat.example.org"),
            ("https://user:pw@chat.example.org:8443/a", "chat.example.org"),
            ("https://chat.example.org.", "chat.example.org"),
            ("https://other.test#@chat.example.org", "other.test"),
            ("http://[::1]:80/", "::1"),
            ("file:///C:/page.html", ""),
            ("about:blank", ""),
            ("", ""),
        ] {
            assert_eq!(site_of(url), site, "{url}");
        }
    }
}
