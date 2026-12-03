//! #940 / #790: the group room's "answer only when named" policy.
//!
//! A room's call words live in `<room>.wake` next to the room state (one word
//! per line, `#` comments and blanks ignored) — the same operator-file shape as
//! #425's `<room>.peers`. No file (or no valid word) = the room keeps the
//! personal-room behaviour; a file with words = only the owner's messages that
//! name this agent become turns.
//!
//! Naming rule (shared vectors `tests/fixtures/mention-vectors.json`): a call
//! word counts where it is not glued to a preceding letter or digit and is
//! followed by the end, a non-alphanumeric character (space, punctuation, an
//! emoji marker like `✴️`) or up to two Korean particles that themselves end
//! there — `대교야`, `@대교,`, `대교님은` name 대교; `인대교`, `대교통` do not.
//! ASCII letters compare case-insensitively (`Daegyo` = `daegyo`).

/// Longest first so `이랑` wins over `이`, `께서` over `께`.
const PARTICLES: &[&str] = &[
    "께서", "에게", "한테", "이랑", "하고", "부터", "까지", "야", "아", "은", "는", "이", "가", "을", "를", "도", "님", "씨", "의",
    "랑", "와", "과", "께", "만", "요",
];

/// How many particles may stack after a call word (`대교님은` = 님 + 은).
const PARTICLE_CHAIN_MAX: usize = 2;

/// One call word: 1–32 characters, no whitespace.
const WAKE_CHARS_MAX: usize = 32;

/// Parse a `<room>.wake` body. Invalid lines (whitespace inside, too long) are
/// dropped, duplicates kept once, order preserved.
pub fn parse_wake_words(raw: &str) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for line in raw.lines().map(str::trim) {
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let chars = line.chars().count();
        if chars > WAKE_CHARS_MAX || line.chars().any(char::is_whitespace) {
            continue;
        }
        if !out.iter().any(|w| w == line) {
            out.push(line.to_string());
        }
    }
    out
}

fn fold(s: &str) -> Vec<char> {
    s.chars().map(|c| c.to_ascii_lowercase()).collect()
}

/// Whether the text after a call word ends the name: the end or a
/// non-alphanumeric character right away, or after a chain of at most
/// `PARTICLE_CHAIN_MAX` particles.
fn boundary_after(rest: &[char]) -> bool {
    let at_boundary = |s: &[char]| s.first().map_or(true, |c| !c.is_alphanumeric());
    if at_boundary(rest) {
        return true;
    }
    let mut pos = 0;
    for _ in 0..PARTICLE_CHAIN_MAX {
        let Some(len) = PARTICLES.iter().map(|p| p.chars().collect::<Vec<_>>()).find(|p| rest[pos..].starts_with(p)).map(|p| p.len()) else {
            return false;
        };
        pos += len;
        if at_boundary(&rest[pos..]) {
            return true;
        }
    }
    false
}

/// Whether `text` names any of `wake_words` (rule above).
pub fn is_mentioned(text: &str, wake_words: &[String]) -> bool {
    let hay = fold(text);
    wake_words.iter().any(|word| {
        let needle = fold(word);
        if needle.is_empty() || needle.len() > hay.len() {
            return false;
        }
        (0..=hay.len() - needle.len()).any(|i| {
            hay[i..i + needle.len()] == needle[..]
                && (i == 0 || !hay[i - 1].is_alphanumeric())
                && boundary_after(&hay[i + needle.len()..])
        })
    })
}

/// A `/stop` in a group room must name the agent too (a bare `/stop` would
/// make every idle agent post its "nothing running" line): the stop token is a
/// whitespace-separated word of a message that already passed `is_mentioned`.
pub fn has_stop_token(text: &str) -> bool {
    text.split_whitespace().any(|w| w.eq_ignore_ascii_case("/stop"))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The shared vectors — clients that later mark "named" messages must agree.
    #[test]
    fn mention_vectors() {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../tests/fixtures/mention-vectors.json");
        let doc: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(path).expect("vectors")).expect("vectors json");
        let raw = doc["wake_file"].as_str().expect("wake_file");
        let words = parse_wake_words(raw);
        let expected: Vec<String> = doc["wake_words"].as_array().expect("wake_words").iter().map(|v| v.as_str().expect("word").to_string()).collect();
        assert_eq!(words, expected, "wake file parse");
        let cases = doc["cases"].as_array().expect("cases");
        assert!(cases.len() >= 10);
        for case in cases {
            let text = case["text"].as_str().expect("text");
            assert_eq!(is_mentioned(text, &words), case["mentioned"].as_bool().expect("mentioned"), "{text:?} — {}", case["why"]);
        }
    }

    #[test]
    fn empty_list_names_nobody() {
        assert!(!is_mentioned("대교야", &[]));
        assert!(!is_mentioned("", &["대교".to_string()]));
    }

    #[test]
    fn stop_token() {
        assert!(has_stop_token("대교 /stop"));
        assert!(has_stop_token("/STOP 대교야"));
        assert!(!has_stop_token("대교 /stopping"));
        assert!(!has_stop_token("대교 멈춰"));
    }
}
