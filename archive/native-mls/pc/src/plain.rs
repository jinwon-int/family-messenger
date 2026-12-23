//! 글자를 눈에 보이는 대로 다듬는다: 똑같이 읽히는 글이 다른 글자로 적혀 규칙을 비껴가지 않게.

/// 자리도 모양도 없거나 읽는 차례를 뒤집는 글자.
pub fn hidden(c: char) -> bool {
    matches!(c, '\u{ad}' | '\u{34f}' | '\u{61c}' | '\u{115f}' | '\u{1160}' | '\u{17b4}' | '\u{17b5}' | '\u{180b}'..='\u{180f}' | '\u{200b}'..='\u{200f}'
        | '\u{202a}'..='\u{202e}' | '\u{2060}'..='\u{206f}' | '\u{3164}' | '\u{fe00}'..='\u{fe0f}' | '\u{feff}' | '\u{ffa0}' | '\u{fff9}'..='\u{fffb}'
        | '\u{e0000}'..='\u{e0fff}')
}

/// 보이지 않는 글자를 빼고, 전각 글자는 반각으로, 풀어 쓴 한글은 모아 쓴 글자로 바꾼다.
pub fn plain(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for c in text.chars().filter(|c| !hidden(*c)) {
        let c = match c {
            '\u{3000}' => ' ',
            '\u{ff01}'..='\u{ff5e}' => char::from_u32(c as u32 - 0xfee0).unwrap_or(c),
            _ => c,
        };
        match out.chars().next_back().and_then(|before| joined(before, c)) {
            Some(whole) => {
                out.pop();
                out.push(whole);
            }
            None => out.push(c),
        }
    }
    out
}

/// 첫소리에 가운뎃소리를, 받침 없는 글자에 받침을 붙인다(유니코드 표준 3.12).
fn joined(before: char, next: char) -> Option<char> {
    let (a, b) = (u32::from(before), u32::from(next));
    match (a, b) {
        (0x1100..=0x1112, 0x1161..=0x1175) => char::from_u32(0xac00 + ((a - 0x1100) * 21 + (b - 0x1161)) * 28),
        (0xac00..=0xd7a3, 0x11a8..=0x11c2) if (a - 0xac00).is_multiple_of(28) => char::from_u32(a + (b - 0x11a7)),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn letters_that_look_the_same_become_the_same() {
        for (written, read) in [
            ("\u{1100}\u{1167}\u{11af}\u{110c}\u{1166}", "결제"), // 맥에서 온 글은 풀어 쓰기도 한다
            ("결\u{ad}제\u{200b}하기", "결제하기"),
            ("Ｐａｙ\u{3000}＃７", "Pay #7"),
            ("가\u{11c2}\u{11a8}", "갛\u{11a8}"),
            ("\u{202e}하기\u{202c}", "하기"),
            ("ㅎㅏ 삭제!", "ㅎㅏ 삭제!"),
        ] {
            assert_eq!(plain(written), read, "{written:?}");
        }
    }
}
