//! 무엇을 그냥 하고, 무엇을 오너에게 묻고, 무엇을 아예 하지 않는가.
//!
//! 이 판정은 **PC 안에서** 한다. 명령을 보내는 쪽(AI 참여 노드)이 속거나 틀려도 PC 가 다시 거른다.
//! 화면 요소의 이름으로 위험을 짐작하는 부분은 어림이다 — 그래서 모르면 묻는 쪽으로 틀리게 짰다.
//! 운영체제를 모르는 순수 함수라 리눅스에서 시험한다.

use crate::geometry::Rect;
use crate::plain::plain;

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
    /// 그 페이지의 주소 전체. 그대로인지 견줄 때만 쓴다.
    pub page: String,
    /// 글자 칸에 든 글. 비밀번호 칸이거나 읽지 못했으면 `None`.
    pub value: Option<String>,
    /// 운영체제가 이 요소에 붙인 번호. 없으면 빈 것.
    pub id: Vec<i32>,
    pub area: Option<Rect>,
}

impl Element {
    fn on_page(&self) -> bool {
        !self.sites.is_empty() || !self.page.is_empty()
    }

    fn reads_like(&self, other: &Element) -> bool {
        (&self.name, self.kind, self.password, &self.sites, &self.page) == (&other.name, other.kind, other.password, &other.sites, &other.page)
    }

    /// 허락을 물을 때 본 것과 똑같은가. 칸에 든 글까지 같아야 한다.
    pub fn unchanged(&self, before: &Element) -> bool {
        self.reads_like(before) && self.value == before.value
    }

    /// 글을 치는 사이에도 같은 칸인가. 치면 든 글이 달라지고, 이름표가 바뀌거나 칸이 아래로 늘어나기도 한다.
    pub fn same_field(&self, before: &Element) -> bool {
        if self.password != before.password || self.sites != before.sites {
            return false;
        }
        if !self.id.is_empty() && self.id == before.id {
            return true;
        }
        let stays = match (self.area, before.area) {
            (Some(a), Some(b)) => a.left == b.left && a.right == b.right && (a.top == b.top || a.bottom == b.bottom),
            (a, b) => a == b,
        };
        stays && self.reads_like(before)
    }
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
    /// 이름은 알지만, 하면 무슨 일이 일어나는지 앱마다 다르다(단축 글쇠, 단추 끌기).
    Unsure,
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
            Danger::Unsure => "무슨 일이 일어날지 미리 알 수 없습니다",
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
    /// 사람이 복사해 둔 것을 쏟아 놓거나 페이지 속을 여는 메뉴.
    Menu,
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
            Refusal::Menu => "blocked_menu",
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

/// 한 갈래의 위험한 말. `within` 은 붙여 쓴 이름 어디에 있어도, `words` 는 영어 낱말로 떨어져 있을 때, `whole` 은 이름 전체가 그것일 때 걸린다.
struct Risk {
    danger: Danger,
    within: &'static [&'static str],
    words: &'static [&'static str],
    whole: &'static [&'static str],
}

/// 돈 → 삭제 → 전송 → 동의 순서로 본다(「결제 등록」은 돈).
const RISKS: &[Risk] = &[
    Risk {
        danger: Danger::Pay,
        within: &[
            "결제", "구매", "주문하기", "주문완료", "주문확정", "바로주문", "송금", "이체", "출금", "입금", "충전", "구독", "입찰", "청약", "매수", "매도", "납부",
            "후원", "기부", "무료체험", "네이버페이", "카카오페이", "토스페이", "삼성페이", "애플페이", "페이코", "freetrial", "npay",
        ],
        words: &[
            "pay", "payment", "buy", "purchase", "order", "checkout", "transfer", "withdraw", "subscribe", "bid", "donate", "paypal", "trial", "renew", "upgrade",
            "deposit",
        ],
        whole: &["주문", "참여하기"],
    },
    Risk {
        danger: Danger::Delete,
        within: &[
            "삭제", "지우기", "제거", "비우기", "탈퇴", "해지", "초기화", "포맷", "폐기", "차단", "휴지통으로", "휴지통에", "버리기", "저장안함", "저장하지않",
            "주문취소", "예약취소", "구매취소", "철회", "don'tsave", "don’tsave", "donotsave", "clearall", "cleardata", "clearhistory", "cancelorder",
            "cancelbooking", "cancelsubscription",
        ],
        words: &[
            "delete", "remove", "erase", "uninstall", "reset", "discard", "deactivate", "unsubscribe", "trash", "revoke", "terminate", "wipe", "unfollow",
        ],
        whole: &[],
    },
    Risk {
        danger: Danger::Send,
        within: &[
            "보내기", "전송", "발송", "게시", "올리기", "등록", "제출", "신청", "접수", "예약", "통화", "전화걸기", "발행", "공유", "상신", "전달", "초대", "좋아요",
            "팔로우", "댓글달기", "댓글쓰기", "답글달기", "답글쓰기", "업로드",
        ],
        words: &["send", "post", "publish", "submit", "tweet", "upload", "book", "booking", "reserve", "share", "invite", "follow", "forward", "call"],
        whole: &["댓글", "답글", "답장", "comment", "reply", "replyall", "like", "작성완료"],
    },
    Risk {
        danger: Danger::Grant,
        within: &["동의", "허용", "승인", "설치", "실행", "로그인", "로그아웃", "인증", "서명", "가입", "수락", "업데이트", "업그레이드", "login", "logout"],
        words: &[
            "agree", "accept", "allow", "approve", "install", "run", "sign", "signin", "signup", "signout", "join", "register", "update", "authorize", "grant",
            "consent", "enroll",
        ],
        whole: &[],
    },
];

/// 위험한 말이 들었지만 누르는 일이 아닌 말. 이름에서 빼고 나머지를 본다 — 「등록 정보 삭제」는 삭제다.
const HARMLESS: &[&str] = &[
    "등록정보", "등록일", "미등록", "실행취소", "다시실행", "공유기", "예약조회", "예약내역", "예약안내", "예약현황", "업데이트내역", "업데이트기록", "통화기록",
];

/// 링크·목록 항목은 이보다 길면 글 제목으로 보고 이름만으로 묻지 않는다. 한글 한 글자는 두 칸이다.
const LINK_LABEL_WIDTH: usize = 40;
/// 단추 이름이 이보다 길면 설명문이 섞인 것이라 앞과 끝만 본다.
const LABEL_HEAD: usize = 60;
const LABEL_TAIL: usize = 30;

fn compact(s: &str) -> String {
    plain(s).chars().filter(|c| !c.is_whitespace()).collect::<String>().to_lowercase()
}

fn width(name: &str) -> usize {
    name.chars().map(|c| if c.is_ascii() { 1 } else { 2 }).sum()
}

/// 이름에 든 위험한 말.
pub fn danger_in(name: &str) -> Option<Danger> {
    let tight = HARMLESS.iter().fold(compact(name), |left, phrase| left.replace(phrase, "·"));
    let lower = plain(name).to_lowercase();
    let word = |words: &[&str]| lower.split(|c: char| !c.is_ascii_alphanumeric()).any(|token| words.contains(&token));
    // 「댓글(3)」·「Reply 2」는 「댓글」·「Reply」다.
    let bare = tight.trim_matches(|c: char| !c.is_alphabetic());
    RISKS.iter().find(|r| r.within.iter().any(|w| tight.contains(w)) || word(r.words) || r.whole.contains(&bare)).map(|r| r.danger)
}

/// 누르면 프로그램이 도는 파일(내려받기 목록, 메일의 첨부).
const RUNNABLE: &[&str] =
    &[".exe", ".msi", ".bat", ".cmd", ".scr", ".ps1", ".vbs", ".jse", ".wsf", ".hta", ".lnk", ".reg", ".msix", ".appx", ".jar", ".iso", ".url"];

fn names_a_program(name: &str) -> bool {
    let lower = plain(name).to_lowercase();
    lower.split(|c: char| c.is_whitespace() || "\"'()[]<>「」“”,".contains(c)).any(|token| RUNNABLE.iter().any(|end| token.len() > end.len() && token.ends_with(end)))
}

/// 허락이 있어도 누르지 않는 것.
fn refused_label(place: &Place<'_>, name: &str) -> Option<Refusal> {
    let tight = compact(name);
    if tight.contains("붙여넣") || plain(name).to_lowercase().split(|c: char| !c.is_ascii_alphanumeric()).any(|token| token == "paste") {
        return Some(Refusal::Menu);
    }
    let looks_inside = ["개발자도구", "developertools", "페이지소스", "viewpagesource", "소스보기"].iter().any(|w| tight.contains(w))
        || ["검사", "검사(n)", "요소검사", "요소검사(n)", "inspect", "inspectelement"].contains(&tight.as_str());
    if place.browser() && looks_inside {
        return Some(Refusal::Menu);
    }
    // 주소 칸 아래에 뜨는 제안.
    BLOCKED_ADDRESSES.iter().any(|head| tight.starts_with(head)).then_some(Refusal::Address)
}

const MONEY_TITLES: &[&str] = &["결제", "주문서", "주문/결제", "주문하기", "송금", "이체", "납부", "checkout", "payment"];
const MESSAGE_TITLES: &[&str] = &["채팅", "메시지", "메일", "쪽지", "댓글", "chat", "message", "mail", "inbox", "compose", "messenger"];
/// 이런 칸에 친 글은 Enter 로 남에게 간다.
const MESSAGE_FIELDS: &[&str] = &[
    "메시지", "댓글", "답글", "답장", "쪽지", "채팅", "대화", "message", "comment", "reply", "chat", "what'shappening", "what’shappening", "무슨일이일어나고",
    "무슨생각을하고", "what'sonyourmind", "what’sonyourmind",
];
const SEARCH_FIELDS: &[&str] = &["검색", "search"];
/// 남과 글을 주고받는 웹 사이트(그 아래 호스트까지).
const MESSAGE_SITES: &[&str] = &[
    "mail.google.com", "chat.google.com", "messages.google.com", "mail.naver.com", "talk.naver.com", "mail.daum.net", "mail.kakao.com", "outlook.com",
    "outlook.live.com", "outlook.office.com", "outlook.office365.com", "teams.microsoft.com", "teams.live.com", "web.whatsapp.com", "web.telegram.org",
    "discord.com", "slack.com", "messenger.com", "facebook.com", "instagram.com", "x.com", "twitter.com", "threads.net", "threads.com", "band.us",
    "linkedin.com", "reddit.com", "mail.yahoo.com",
];
/// 파일을 고르는 창. 브라우저나 대화 앱이 띄웠으면 고른 파일이 밖으로 나간다.
const FILE_PICKERS: &[&str] = &["열기", "업로드할파일선택", "파일업로드", "파일선택", "open", "fileupload", "chooseafile", "choosefiles", "openfile", "selectfile"];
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

    fn message_app(&self) -> bool {
        MESSAGE_APPS.contains(&self.exe.to_lowercase().as_str())
    }

    fn browser(&self) -> bool {
        BROWSERS.contains(&self.exe.to_lowercase().as_str())
    }

    /// 파일을 골라 밖으로 내보내는 창.
    fn hands_over_files(&self) -> bool {
        (self.browser() || self.message_app()) && FILE_PICKERS.contains(&compact(self.title).as_str())
    }

    /// 남과 글을 주고받는 자리.
    fn message(&self, el: &Element) -> bool {
        let on_site = |site: &String| MESSAGE_SITES.iter().any(|host| site.strip_suffix(host).is_some_and(|sub| sub.is_empty() || sub.ends_with('.')));
        self.message_app() || title_has(self.title, MESSAGE_TITLES) || el.sites.iter().any(on_site)
    }

    /// 이 칸에서 Enter 를 누르면 글이 남에게 갈 수 있다.
    fn sends(&self, el: &Element) -> bool {
        !title_has(&el.name, SEARCH_FIELDS) && (self.message(el) || title_has(&el.name, MESSAGE_FIELDS))
    }

    /// 브라우저의 주소 칸(페이지 밖의 글자 칸).
    fn address_bar(&self, el: &Element) -> bool {
        self.browser() && el.kind == Kind::Edit && !el.on_page() && !self.hands_over_files()
    }
}

/// 요소 하나를 누르면(왼쪽 단추, 또는 선택된 채 Enter·Space) 어떻게 되는가.
pub fn judge_press(place: &Place<'_>, target: Option<&Element>) -> Verdict {
    let Some(el) = target else { return Verdict::Ask(Danger::Unnamed) };
    let name = plain(&el.name);
    let name = name.trim();
    let long = width(name) > LINK_LABEL_WIDTH;
    if el.kind == Kind::Edit {
        return Verdict::Allow;
    }
    if name.is_empty() {
        return if el.kind == Kind::Surface { Verdict::Allow } else { Verdict::Ask(Danger::Unnamed) };
    }
    if let Some(why) = refused_label(place, name) {
        return Verdict::Refuse(why);
    }
    if names_a_program(name) {
        return Verdict::Ask(Danger::Grant);
    }
    match el.kind {
        // 웹에는 단추라고 밝히지 않고 글에 누르기만 달아 둔 단추가 많다 — 짧은 글은 단추로 보고, 긴 글과 빈 바탕만 그냥 누른다.
        Kind::Surface if long => Verdict::Allow,
        Kind::Link if long && !place.money() => Verdict::Allow,
        _ => {
            let chars: Vec<char> = name.chars().collect();
            let label: String = if chars.len() > LABEL_HEAD + LABEL_TAIL {
                chars[..LABEL_HEAD].iter().chain(&[' ']).chain(&chars[chars.len() - LABEL_TAIL..]).collect()
            } else {
                name.to_string()
            };
            match danger_in(&label) {
                Some(danger) => Verdict::Ask(danger),
                // 결제 화면에서는 「확인」·「다음」도 돈이 나가는 단추일 수 있다.
                None if place.money() => Verdict::Ask(Danger::Pay),
                None if place.hands_over_files() && el.kind == Kind::Button && !["취소", "cancel"].contains(&compact(name).as_str()) => Verdict::Ask(Danger::Send),
                None => Verdict::Allow,
            }
        }
    }
}

/// 마우스 왼쪽·가운데 단추로 `count` 번.
pub fn judge_click(place: &Place<'_>, target: Option<&Element>, count: u8) -> Verdict {
    match judge_press(place, target) {
        // 파일을 두 번 누르면 [열기] 와 같다.
        Verdict::Allow if count > 1 && place.hands_over_files() && target.is_some_and(|e| e.kind != Kind::Edit) => Verdict::Ask(Danger::Send),
        verdict => verdict,
    }
}

/// 끌어다 놓을 때. 끌기는 눌렀다 떼는 것이라, 제자리에서 끌면 누른 것과 같다. 다른 창에 놓으면 파일이나 글이 그 앱으로 넘어간다.
pub fn judge_drag(from: (&Place<'_>, Option<&Element>), to: (&Place<'_>, Option<&Element>), same_window: bool) -> Verdict {
    if from.0.money() || to.0.money() {
        return Verdict::Ask(Danger::Pay); // 「밀어서 결제」
    }
    let press = judge_press(from.0, from.1);
    if matches!(press, Verdict::Refuse(_)) {
        return press;
    }
    if !same_window {
        return Verdict::Ask(Danger::Send);
    }
    let Some(end) = to.1 else { return Verdict::Ask(Danger::Unnamed) };
    if press != Verdict::Allow {
        return press;
    }
    if from.1.is_some_and(|e| e.kind == Kind::Button) {
        return Verdict::Ask(Danger::Unsure);
    }
    match danger_in(&end.name).filter(|_| end.kind != Kind::Edit && width(&end.name) <= LINK_LABEL_WIDTH) {
        Some(danger) => Verdict::Ask(danger), // 휴지통에 놓기
        None => Verdict::Allow,
    }
}

/// 열면 화면을 거치지 않고 일을 벌이거나, 비밀 화면이나 PC 안의 파일을 여는 머리말.
const BLOCKED_ADDRESSES: &[&str] =
    &["javascript:", "data:", "file:", "view-source:", "chrome:", "edge:", "about:", "whale:", "brave:", "opera:", "vivaldi:", "ms-settings:", "shell:", "blob:", "\\\\"];
/// 주소가 아니라 찾을 말에 붙이는 것.
const SEARCH_OPERATORS: &[&str] = &["site", "inurl", "intitle", "intext", "filetype", "related", "define", "cache"];

/// 주소 칸에 이것이 든 채 Enter 를 누르면 열지 않을 곳으로 가는가.
fn blocked_address(value: &str) -> bool {
    let tight = compact(value);
    if BLOCKED_ADDRESSES.iter().any(|head| tight.starts_with(head)) || tight.starts_with("//") {
        return true;
    }
    let (web, rest) = match tight.split_once("://") {
        Some(("http" | "https", rest)) => (true, rest),
        _ => (false, tight.as_str()),
    };
    if !web {
        // 다른 앱을 부르는 주소(`mailto:x`)와 드라이브(`c:\`). 찾을 말의 쌍점 뒤에는 대개 띄어 쓴다.
        let written = plain(value).trim().to_lowercase();
        if let Some((scheme, after)) = written.split_once(':') {
            let named = scheme.starts_with(|c: char| c.is_ascii_lowercase()) && scheme.chars().all(|c| c.is_ascii_alphanumeric() || "+.-".contains(c));
            let port = after.starts_with(|c: char| c.is_ascii_digit());
            if named && port && !scheme.contains('.') {
                return true; // `nas:5000`
            }
            if named && !port && !after.is_empty() && !after.starts_with(char::is_whitespace) && !SEARCH_OPERATORS.contains(&scheme) {
                return true;
            }
        }
        // 띄어 쓴 것은 주소가 아니라 찾을 말이다.
        if written.contains(char::is_whitespace) {
            return false;
        }
    }
    let host = site_of(&format!("http://{rest}"));
    let numbers: Vec<&str> = host.split('.').collect();
    let numeric = numbers.iter().all(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()));
    // 점 없는 이름(`http://router`)과 줄여 적은 숫자 주소(`http://2130706433`)도 집 안의 것이다.
    let odd = web && (!host.contains('.') || (numeric && numbers.len() < 4) || host.starts_with("0x"));
    host == "localhost" || host.ends_with(".localhost") || host.ends_with(".local") || odd || private_ip(&host)
}

/// 이 PC 와 집 안 망의 주소. 공유기나 NAS 의 관리 화면이 열린다.
fn private_ip(host: &str) -> bool {
    let parts: Option<Vec<u8>> = host.split('.').map(|n| n.parse().ok()).collect();
    match parts.as_deref() {
        Some([127, _, ..]) => true,
        Some([a, b, _, _]) => matches!((a, b), (0 | 10, _) | (192, 168) | (169, 254) | (172, 16..=31) | (100, 64..=127)),
        _ => false,
    }
}

/// 글자를 칠 때. `text` 안의 줄바꿈은 Enter 와 같으므로 [`judge_key`] 의 판정을 함께 받는다.
pub fn judge_type(place: &Place<'_>, focus: Option<&Element>, text: &str) -> Verdict {
    let Some(el) = focus else { return Verdict::Ask(Danger::Unnamed) };
    if el.password {
        return Verdict::Refuse(Refusal::Password);
    }
    if matches!(el.kind, Kind::Button | Kind::Link) {
        return Verdict::Refuse(Refusal::NotText);
    }
    let start = compact(text);
    if BLOCKED_ADDRESSES.iter().any(|head| start.starts_with(head)) || (place.address_bar(el) && blocked_address(text)) {
        return Verdict::Refuse(Refusal::Address);
    }
    if el.kind == Kind::Unknown {
        return Verdict::Ask(Danger::Unnamed);
    }
    // 칸이 아닌 곳에 치는 글자는 하나하나가 단축 글쇠다(메일의 `#` = 삭제).
    if el.kind == Kind::Surface && (el.on_page() || place.message(el)) {
        return Verdict::Ask(Danger::Unsure);
    }
    if text.contains(['\n', '\r']) {
        return judge_enter(place, el);
    }
    Verdict::Allow
}

/// 글자 칸이나 그려 만든 칸에서 Enter. 주소 칸은 누르기 바로 앞에 든 글로 다시 본다([`address_may_open`]).
fn judge_enter(place: &Place<'_>, el: &Element) -> Verdict {
    if place.money() {
        Verdict::Ask(Danger::Pay)
    } else if place.sends(el) || place.hands_over_files() {
        Verdict::Ask(Danger::Send)
    } else if el.kind == Kind::Surface {
        judge_press(place, Some(el))
    } else {
        Verdict::Allow
    }
}

/// 이 칸에서 바로 지금 Enter 를 눌러도 되는가. 나누어 치거나 붙여 넣은 주소도 여기서 걸린다.
pub fn address_may_open(place: &Place<'_>, focus: Option<&Element>) -> Verdict {
    match focus.filter(|el| place.address_bar(el)) {
        None => Verdict::Allow,
        Some(Element { value: None, .. }) => Verdict::Ask(Danger::Unsure),
        Some(Element { value: Some(value), .. }) if blocked_address(value) => Verdict::Refuse(Refusal::Address),
        Some(_) => Verdict::Allow,
    }
}

/// 글쇠 하나(또는 묶음)를 누를 때. 앱마다 뜻이 다른 묶음(Alt+S = 보내기, Ctrl+D = 삭제)은 묻는다 — 뜻이 널리 같은 것만 그냥 누른다.
pub fn judge_key(place: &Place<'_>, focus: Option<&Element>, chord: &Chord) -> Verdict {
    const UNSURE: Verdict = Verdict::Ask(Danger::Unsure);
    if chord.blocked() || (place.browser() && chord.opens_devtools()) {
        return Verdict::Refuse(Refusal::Key);
    }
    let bare = !chord.ctrl && !chord.alt;
    let types = bare && matches!(chord.key, Key::Char(_) | Key::Space);
    if (types || chord.pastes()) && focus.is_some_and(|e| e.password) {
        return Verdict::Refuse(Refusal::Password);
    }
    let in_text = focus.is_some_and(|e| e.kind == Kind::Edit);
    // 스스로 그려 만든 글자 칸.
    let drawn = focus.is_some_and(|e| e.kind == Kind::Surface && !e.on_page() && !place.message(e));
    match chord.key {
        // Ctrl+Enter 는 메일·댓글에서 대개 「보내기」다.
        Key::Enter if chord.ctrl => Verdict::Ask(if place.money() { Danger::Pay } else { Danger::Send }),
        Key::Enter => match focus {
            Some(el) if matches!(el.kind, Kind::Edit | Kind::Surface) => match address_may_open(place, focus) {
                Verdict::Allow => judge_enter(place, el),
                refused => refused,
            },
            _ => judge_press(place, focus),
        },
        Key::Char(_) | Key::Space if types && (in_text || drawn) => Verdict::Allow,
        Key::Space if bare => judge_press(place, focus),
        Key::Backspace if !chord.alt && (in_text || drawn) => Verdict::Allow,
        Key::Delete if !chord.alt && !(chord.ctrl && chord.shift) && in_text => Verdict::Allow,
        Key::Delete => Verdict::Ask(Danger::Delete),
        // 브라우저의 앞으로·뒤로.
        Key::Left | Key::Right if chord.alt && place.browser() => Verdict::Allow,
        Key::Tab | Key::Escape | Key::Up | Key::Down | Key::Left | Key::Right | Key::Home | Key::End | Key::PageUp | Key::PageDown if !chord.alt => Verdict::Allow,
        Key::F(3 | 5 | 6 | 11) if place.browser() && bare => Verdict::Allow,
        Key::Char(c) if chord.ctrl && !chord.alt => {
            let common = if chord.shift { "tvz".contains(c) } else { "acxvzyfsbitwnlrp0123456789+-=[]".contains(c) };
            if common { Verdict::Allow } else { UNSURE }
        }
        _ => UNSURE,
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
        self.key == Key::F(12)
            || (self.ctrl && self.shift && matches!(self.key, Key::Char('i' | 'j' | 'c' | 'k')))
            || (self.ctrl && self.key == Key::Char('u')) // 페이지 소스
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
        let field = Element { sites: vec!["shop.example.com".into()], ..el(Kind::Edit, "받는 분") };
        assert_eq!(judge_key(&SHOP, Some(&field), &Chord::plain(Key::Enter)), Verdict::Ask(Danger::Pay));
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
    fn dragging_is_judged_like_the_press_it_begins_with() {
        let (blank, file, edit) = (el(Kind::Surface, ""), el(Kind::Link, "사진 1"), el(Kind::Edit, "내용"));
        let drag = |from: &Place<'_>, a: &Element, to: &Place<'_>, b: &Element| judge_drag((from, Some(a)), (to, Some(b)), from == to);
        assert_eq!(drag(&NOTE, &edit, &NOTE, &edit), Verdict::Allow, "selecting text");
        assert_eq!(drag(&NEWS, &blank, &NEWS, &blank), Verdict::Allow);
        assert_eq!(drag(&NEWS, &file, &NEWS, &blank), Verdict::Allow, "rearranging a list");
        assert_eq!(drag(&NOTE, &edit, &TALK, &edit), Verdict::Ask(Danger::Send));
        assert_eq!(drag(&SHOP, &blank, &SHOP, &blank), Verdict::Ask(Danger::Pay), "slide to pay");
        let pay = el(Kind::Button, "결제하기");
        assert_eq!(drag(&NEWS, &pay, &NEWS, &pay), Verdict::Ask(Danger::Pay), "a drag that goes nowhere is a click");
        assert_eq!(drag(&NEWS, &el(Kind::Button, "밀어서 열기"), &NEWS, &blank), Verdict::Ask(Danger::Unsure));
        assert_eq!(drag(&NEWS, &file, &NEWS, &el(Kind::Link, "삭제한 항목")), Verdict::Ask(Danger::Delete), "into the bin");
        assert_eq!(judge_drag((&NEWS, None), (&NEWS, Some(&blank)), true), Verdict::Ask(Danger::Unnamed));
        assert_eq!(judge_drag((&NEWS, Some(&blank)), (&NEWS, None), true), Verdict::Ask(Danger::Unnamed));
    }

    #[test]
    fn labels_that_used_to_slip_through_ask() {
        assert_eq!(danger_in("결\u{200b}제\u{00ad}하기"), Some(Danger::Pay), "invisible letters in between");
        for (name, danger) in [
            ("댓글 (3)", Danger::Send),
            ("Reply", Danger::Send),
            ("발행", Danger::Send),
            ("공유", Danger::Send),
            ("Complete booking", Danger::Send),
            ("예약 확인", Danger::Send),
            ("휴지통으로 이동", Danger::Delete),
            ("등록 정보 삭제", Danger::Delete),
            ("Don’t save", Danger::Delete),
            ("Move to trash", Danger::Delete),
            ("회원 가입", Danger::Grant),
            ("Log in", Danger::Grant),
            ("setup-1.2.exe 열기", Danger::Grant),
            ("7일 무료 체험 시작", Danger::Pay),
            ("Start free trial", Danger::Pay),
            ("결\u{ad}제\u{200b}하기", Danger::Pay),
            ("ＰＡＹ", Danger::Pay),
            ("\u{1100}\u{1167}\u{11af}\u{110c}\u{1166}", Danger::Pay),
        ] {
            assert_eq!(judge_press(&NEWS, Some(&el(Kind::Button, name))), Verdict::Ask(danger), "{name}");
        }
        let long = format!("{} 결제하기", "이 단추를 누르면 다음 화면으로 넘어갑니다. ".repeat(6));
        assert_eq!(judge_press(&NEWS, Some(&el(Kind::Button, &long))), Verdict::Ask(Danger::Pay), "what a long label ends with");
        for name in ["공유기 설정", "예약 내역", "댓글 많은 순", "example.com", "Orders", "Like new"] {
            assert_eq!(judge_press(&NEWS, Some(&el(Kind::Button, name))), Verdict::Allow, "{name}");
        }
        // 브라우저가 띄운 「열기」 창에서 고른 파일은 사이트로 간다.
        let picker = Place { exe: "chrome.exe", title: "열기" };
        assert_eq!(judge_press(&picker, Some(&el(Kind::Button, "열기(O)"))), Verdict::Ask(Danger::Send));
        assert_eq!(judge_press(&picker, Some(&el(Kind::Button, "취소"))), Verdict::Allow);
        let file = el(Kind::Link, "통장 사본");
        assert_eq!((judge_click(&picker, Some(&file), 1), judge_click(&picker, Some(&file), 2)), (Verdict::Allow, Verdict::Ask(Danger::Send)));
        assert_eq!(judge_key(&picker, Some(&el(Kind::Edit, "파일 이름")), &Chord::plain(Key::Enter)), Verdict::Ask(Danger::Send));
        assert_eq!(judge_press(&Place { exe: "notepad.exe", title: "열기" }, Some(&el(Kind::Button, "열기(O)"))), Verdict::Allow);
    }

    #[test]
    fn menus_that_paste_or_look_inside_are_not_pressed() {
        for name in ["붙여넣기(P)", "일반 텍스트로 붙여넣기", "Paste", "검사(N)", "개발자 도구", "페이지 소스 보기", "javascript:alert(1)"] {
            assert!(matches!(judge_press(&NEWS, Some(&el(Kind::Button, name))), Verdict::Refuse(_)), "{name}");
        }
        assert_eq!(judge_press(&NOTE, Some(&el(Kind::Button, "검사"))), Verdict::Allow, "a spelling check elsewhere");
        assert_eq!(judge_press(&NEWS, Some(&el(Kind::Button, "검사 결과"))), Verdict::Allow);
    }

    #[test]
    fn enter_asks_where_it_sends() {
        let field = el(Kind::Edit, "메시지 입력");
        let enter = Chord::plain(Key::Enter);
        assert_eq!(judge_key(&TALK, Some(&field), &enter), Verdict::Ask(Danger::Send));
        assert_eq!(judge_type(&TALK, Some(&field), "지금 가요\n"), Verdict::Ask(Danger::Send), "a newline is Enter");
        assert_eq!(judge_type(&TALK, Some(&field), "지금 가요"), Verdict::Allow, "writing without sending");
        let paper = el(Kind::Edit, "텍스트 편집기");
        assert_eq!(judge_key(&NOTE, Some(&paper), &enter), Verdict::Allow);
        assert_eq!(judge_type(&NOTE, Some(&paper), "우유\n계란\n"), Verdict::Allow);
        assert_eq!(judge_key(&NEWS, Some(&el(Kind::Button, "구독하기")), &enter), Verdict::Ask(Danger::Pay), "a focused button");
        assert_eq!(judge_key(&NEWS, Some(&el(Kind::Button, "구독하기")), &Chord::plain(Key::Space)), Verdict::Ask(Danger::Pay));
        assert_eq!(judge_key(&NEWS, None, &enter), Verdict::Ask(Danger::Unnamed));
        assert_eq!(judge_key(&NOTE, Some(&field), &Chord::parse("ctrl+enter").unwrap()), Verdict::Ask(Danger::Send), "the usual send chord");
        // 웹 메신저는 제목이나 칸의 이름만으로는 다 알 수 없다.
        let page = Place { exe: "chrome.exe", title: "엄마 - Chrome" };
        let on = |site: &str, name: &str| Element { sites: vec![site.into()], ..el(Kind::Edit, name) };
        assert_eq!(judge_key(&page, Some(&on("app.slack.com", "")), &enter), Verdict::Ask(Danger::Send));
        assert_eq!(judge_key(&page, Some(&on("notslack.com", "")), &enter), Verdict::Allow);
        assert_eq!(judge_key(&page, Some(&on("blog.example.com", "댓글을 남겨 보세요")), &enter), Verdict::Ask(Danger::Send));
        assert_eq!(judge_key(&page, Some(&on("app.slack.com", "Search")), &enter), Verdict::Allow);
    }

    #[test]
    fn password_fields_are_never_typed_into() {
        let secret = Element { name: "비밀번호".into(), kind: Kind::Edit, password: true, ..Element::default() };
        assert_eq!(judge_type(&NEWS, Some(&secret), "hunter2"), Verdict::Refuse(Refusal::Password));
        let one = Chord::parse("a").unwrap();
        assert_eq!(judge_key(&NEWS, Some(&secret), &one), Verdict::Refuse(Refusal::Password), "nor letter by letter");
        assert_eq!(judge_key(&NEWS, Some(&secret), &Chord::parse("ctrl+v").unwrap()), Verdict::Refuse(Refusal::Password), "nor pasted into");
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
        let page = Element { sites: vec!["docs.example.com".into()], ..el(Kind::Surface, "") };
        assert_eq!(judge_type(&NEWS, Some(&page), "#"), Verdict::Ask(Danger::Unsure), "letters on a page are its shortcuts");
    }

    #[test]
    fn enter_in_the_address_bar_looks_at_what_is_in_it() {
        let bar = |value: Option<&str>| Element { value: value.map(String::from), ..el(Kind::Edit, "주소창 및 검색창") };
        let enter = |value| judge_key(&NEWS, Some(&bar(value)), &Chord::plain(Key::Enter));
        for bad in [
            "javascript:alert(1)", "ｊavascript:x", "view-source:https://example.com", "mailto:a@example.com", "search-ms:query=x", r"C:\Users", "c:/", r"\\nas\photos",
            "localhost:8080", "nas:5000", "http://router/", "http://127.0.0.1", "127.1", "192.168.0.1", "http://user@10.0.0.1:80/x", "172.20.1.1/login", "http://[::1]/",
            "http://2130706433/", "https://0x7f.1/", "printer.local",
        ] {
            assert_eq!(enter(Some(bad)), Verdict::Refuse(Refusal::Address), "{bad}");
        }
        for fine in ["example.com", "https://example.com:8443/a?b=c:d", "example.com:8443", "내일 날씨", "site:example.com 요금", "뜻: 영어로", "2026", "10", "172.217.1.1", ""] {
            assert_eq!(enter(Some(fine)), Verdict::Allow, "{fine}");
        }
        assert_eq!(enter(None), Verdict::Ask(Danger::Unsure), "it could not be read");
    }

    #[test]
    fn only_chords_that_mean_the_same_everywhere_are_free() {
        let field = el(Kind::Edit, "");
        let page = Element { sites: vec!["mail.example.com".into()], ..el(Kind::Surface, "") };
        for keys in ["ctrl+a", "ctrl+c", "ctrl+z", "ctrl+shift+z", "ctrl+f", "ctrl+s", "ctrl++", "tab", "shift+tab", "escape", "pagedown", "backspace", "x"] {
            assert_eq!(judge_key(&NOTE, Some(&field), &Chord::parse(keys).unwrap()), Verdict::Allow, "{keys}");
        }
        for keys in ["alt+s", "alt+f4", "alt+space", "ctrl+d", "ctrl+o", "ctrl+shift+s", "f8", "f2", "ctrl+space"] {
            assert_eq!(judge_key(&NOTE, Some(&field), &Chord::parse(keys).unwrap()), Verdict::Ask(Danger::Unsure), "{keys}");
        }
        for (keys, verdict) in [
            ("alt+left", Verdict::Allow),
            ("f5", Verdict::Allow),
            ("e", Verdict::Ask(Danger::Unsure)),
            ("backspace", Verdict::Ask(Danger::Unsure)),
            ("ctrl+shift+delete", Verdict::Ask(Danger::Delete)),
            ("ctrl+u", Verdict::Refuse(Refusal::Key)),
        ] {
            assert_eq!(judge_key(&NEWS, Some(&page), &Chord::parse(keys).unwrap()), verdict, "{keys}");
        }
    }

    #[test]
    fn a_field_is_the_same_while_it_fills_and_not_when_the_next_one_takes_over() {
        let field = Element { area: Some(Rect::new(0, 0, 100, 20)), value: Some("".into()), ..el(Kind::Edit, "카드 번호") };
        let filled = Element { value: Some("12".into()), area: Some(Rect::new(0, 0, 100, 40)), ..field.clone() };
        assert!(filled.same_field(&field) && !filled.unchanged(&field));
        let next = Element { area: Some(Rect::new(110, 0, 210, 20)), ..field.clone() };
        assert!(!next.same_field(&field), "the same name in another place");
        let renamed = Element { id: vec![1], name: "지우기".into(), ..field.clone() };
        assert!(renamed.same_field(&Element { id: vec![1], ..field.clone() }) && !renamed.same_field(&field));
        assert!(!Element { id: vec![1], password: true, ..field.clone() }.same_field(&Element { id: vec![1], ..field }));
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
        assert_eq!(judge_key(&NOTE, Some(&el(Kind::Edit, "")), &console), Verdict::Ask(Danger::Unsure), "only browsers have one");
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
