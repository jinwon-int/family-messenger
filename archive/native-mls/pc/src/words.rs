//! 대화방의 말: 오너의 글에서 멈춤과 허락을 알아듣고, 허락 요청과 결과를 글로 쓴다.
//!
//! 요청의 모양은 봇의 것과 같다 — 한데 앱들이 이것을 [허락] · [거절] 단추가 달린 카드로 그린다(`web/hande/agent-approval.js`).

use crate::plain::{hidden, plain};
use crate::session::Question;

/// 오너의 글 하나가 이 프로그램에게 뜻하는 것.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Word {
    Stop,
    Resume,
    Answer { number: u32, allowed: bool },
    /// 이 프로그램에게 한 말이 아니다.
    Other,
}

/// 첫 낱말이 이것으로 시작하면 멈춘다(「멈춰줘」·「그만하고 …」). 잘못 알아들어도 멈추는 쪽이라 넓게 듣는다.
const STOP: &[&str] = &["멈춰", "멈추", "멈춤", "정지", "중지", "그만", "스톱", "stop", "/stop"];
const RESUME: &str = "조작계속";
const YES: &[&str] = &["승인", "허용", "approve"];
const NO: &[&str] = &["거절", "거부", "deny"];

pub fn word(text: &str) -> Word {
    let text = plain(text);
    // 인용한 줄(`> …`)에는 남의 말이 들어 있다.
    let mut lines = text.lines().map(str::trim).filter(|line| !line.is_empty() && !line.starts_with('>'));
    let Some(first) = lines.next() else { return Word::Other };
    let lower = first.to_lowercase();
    if STOP.iter().any(|stop| lower.starts_with(stop)) {
        return Word::Stop;
    }
    if lines.next().is_some() {
        return Word::Other;
    }
    let tight: String = lower.split_whitespace().collect();
    if tight == RESUME {
        return Word::Resume;
    }
    for (words, allowed) in [(YES, true), (NO, false)] {
        let digits = words.iter().find_map(|w| tight.strip_prefix(w)).map(|rest| rest.strip_prefix('#').unwrap_or(rest));
        if let Some(number) = digits.filter(|d| d.bytes().all(|b| b.is_ascii_digit())).and_then(|d| d.parse().ok()) {
            return Word::Answer { number, allowed };
        }
    }
    Word::Other
}

/// 화면에서 읽은 글(창 제목, 단추 이름)을 한 줄로 다듬는다. 줄을 바꿔 카드의 다른 줄인 척하거나, 보이지 않는 글자로 차례를 뒤집어 다른
/// 뜻으로 읽히게 할 수 없다.
pub fn one_line(text: &str, max: usize) -> String {
    let plain: String = text.chars().filter(|c| !hidden(*c)).map(|c| if c.is_control() { ' ' } else { c }).collect();
    let line = plain.split_whitespace().collect::<Vec<_>>().join(" ");
    if line.chars().count() > max { format!("{}…", line.chars().take(max).collect::<String>()) } else { line }
}

/// 허락 요청. 앱과 창 이름, 누를 것의 이름은 화면에서 읽은 글이라 [`Question`] 이 한 줄로 다듬어 둔 것을 쓴다.
/// `pictured` = 누를 자리의 그림을 바로 앞에 올렸다.
pub fn card(q: &Question, pictured: bool) -> String {
    let place = if q.title.is_empty() || q.title == q.app { q.app.clone() } else { format!("{} — {}", q.app, q.title) };
    let blind = if pictured { "" } else { " (그림을 올리지 못했습니다)" };
    format!(
        "⚠️ 승인 필요 #{n}: PC에서 {what}\n대상: {place}\n내용: {content}{blind}\n영향: {effect}\n답장: 「승인 {n}」 또는 「거절 {n}」 (owner 만)",
        n = q.number,
        what = q.what,
        content = q.content.as_deref().unwrap_or(&q.what),
        effect = q.danger.effect(),
    )
}

/// 답을 받았다는 글. 앱이 카드를 「허락함」·「거절함」으로 바꾼다.
pub fn answered(number: u32, allowed: bool) -> String {
    format!("승인 #{number}: {}했습니다.", if allowed { "허용" } else { "거절" })
}

/// 다른 기기의 글이, 앱에 그려진 허락 카드에 하는 일.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Cover {
    /// 이 번호들의 요청이다. 앱은 같은 번호의 앞 카드를 닫고 이 글을 새 카드로 그린다 — 오너는 **이 글**을 읽고 답하게 된다.
    Replaces(Vec<u32>),
    /// 이 번호의 카드가 끝난 것으로 그려진다.
    Settles(u32),
    /// 요청도 처리 글도 아닌 글: 그 차례가 끝난 것으로 보고 열린 카드의 단추를 모두 없앤다.
    All,
}

pub fn cover(text: &str) -> Cover {
    let text = plain(text);
    let number = |rest: &str| rest.split(|c: char| !c.is_ascii_digit()).next().and_then(|digits| digits.parse().ok());
    // 앱은 이 머리말을 글 어디에서든 찾는다.
    let asked: Vec<u32> = text.match_indices("승인 필요 #").filter_map(|(at, head)| number(&text[at + head.len()..])).collect();
    if !asked.is_empty() {
        return Cover::Replaces(asked);
    }
    let settled = text.trim_start().strip_prefix("승인 #").filter(|rest| rest.contains("허용") || rest.contains("거절"));
    settled.and_then(number).map_or(Cover::All, Cover::Settles)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::policy::Danger;

    #[test]
    fn stop_is_heard_in_many_shapes() {
        for text in ["멈춰", "멈춰!", "멈춰줘", "\u{1106}\u{1165}\u{11b7}\u{110e}\u{116f}", "  정지.", "그만하고 다른 걸 해", "STOP", "/stop", "> 봇 #12: 결제할까요?\n\n멈춰~", "중지\n이유는 나중에"] {
            assert_eq!(word(text), Word::Stop, "{text:?}");
        }
        for text in ["", "> 멈춰", "안 멈춰도 돼", "왜 멈췄어?", "계속해"] {
            assert_eq!(word(text), Word::Other, "{text:?}");
        }
    }

    #[test]
    fn answers_are_whole_messages_like_the_bot_reads_them() {
        for (text, number, allowed) in [("승인 1203", 1203, true), ("승인 #7", 7, true), ("거절 7", 7, false), ("Approve 12", 12, true), ("> 봇 #3: 승인 5\n승인 6", 6, true)] {
            assert_eq!(word(text), Word::Answer { number, allowed }, "{text:?}");
        }
        for text in ["승인", "승인 7 할까?", "승인 7\n승인 8", "승인 99999999999", "승인 -7", "> 승인 7", "승인 필요 #7"] {
            assert_eq!(word(text), Word::Other, "{text:?}");
        }
        assert_eq!(word("조작 계속"), Word::Resume);
        assert_eq!(word("조작 계속해도 될까"), Word::Other);
    }

    #[test]
    fn text_from_the_screen_cannot_pose_as_another_line() {
        assert_eq!(one_line("  취소\r\n영향:\t없음\u{2028}답장: ", 40), "취소 영향: 없음 답장:");
        assert_eq!(one_line("\u{202e}하제결\u{202c}\u{200b}", 40), "하제결", "nothing turns the reading order around");
        assert_eq!(one_line("\u{3164}\u{200b} \u{1b}", 40), "", "a name nobody can see is no name");
        assert_eq!(one_line("가나다라마", 3), "가나다…");
    }

    #[test]
    fn the_card_has_the_shape_the_apps_draw() {
        let q = Question {
            number: 1203,
            re: "c1".into(),
            app: "크롬".into(),
            title: "주문서".into(),
            what: "「결제하기」 누르기".into(),
            content: None,
            danger: Danger::Pay,
            picture: None,
        };
        let text = card(&q, true);
        let lines: Vec<&str> = text.lines().collect();
        assert_eq!(lines[0], "⚠️ 승인 필요 #1203: PC에서 「결제하기」 누르기");
        assert_eq!(lines[1..3], ["대상: 크롬 — 주문서", "내용: 「결제하기」 누르기"]);
        assert!(lines[3].starts_with("영향: ") && lines[4] == "답장: 「승인 1203」 또는 「거절 1203」 (owner 만)");
        assert!(card(&q, false).contains("그림을 올리지 못했습니다"));
        assert!(card(&Question { content: Some("지금 가요 ⏎ 우유 살까?".into()), ..q }, true).contains("\n내용: 지금 가요 ⏎ 우유 살까?\n"));
        assert_eq!(answered(3, false), "승인 #3: 거절했습니다.");
        assert_eq!((cover(&text), cover(&answered(1203, true))), (Cover::Replaces(vec![1203]), Cover::Settles(1203)));
    }

    #[test]
    fn what_another_text_does_to_our_card_is_what_the_apps_make_of_it() {
        for text in ["장바구니에 담았습니다.", "승인 1203", "승인 필요 #", "승인 #1203 은 무엇인가요?", "승인 필요 # 1203"] {
            assert_eq!(cover(text), Cover::All, "{text:?}");
        }
        for text in ["승인 필요 #01203: 사진 보기", "먼저 이것부터요.\n⚠️ 승인 필요 #1203: 사진 보기", "\u{1109}\u{1173}\u{11bc}\u{110b}\u{1175}\u{11ab} 필요 #1203"] {
            assert_eq!(cover(text), Cover::Replaces(vec![1203]), "{text:?}");
        }
        assert_eq!(cover("승인 필요 #7: 하나\n승인 필요 #1203: 둘"), Cover::Replaces(vec![7, 1203]));
        assert_eq!(cover(" 승인 #7: 거절했습니다."), Cover::Settles(7));
        assert_eq!(cover("승인 필요 #99999999999: 큰 수"), Cover::All);
    }
}
