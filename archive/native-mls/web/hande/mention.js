// 그룹방 호출어 지목 판정(#940 · #790) — 표시 전용(내 말풍선의 부른 이름과 「하람에게」, ui.js). DOM 없이 테스트하는 순수 로직.
//
// 그룹방에서는 오너가 이름을 부른 에이전트만 답한다(봇 `bot/src/mention.rs`). 화면이 "누가 불렸는가"를 말할 때
// 봇과 다른 답을 내지 않도록 같은 규칙을 그대로 옮겼고, 같은 공용 벡터(`tests/fixtures/mention-vectors.json`)로
// 검증한다(안드로이드 `Mention.kt` · iOS `Mention.swift` 도 같다). 클라이언트는 판정만 한다 — 답하지 않는다.
//
// 규칙: 호출어 앞에 글자·숫자가 붙지 않고, 뒤가 끝·비문자(공백·구두점·이모지)이거나 조사 최대 2개 뒤 끝·비문자.
// `대교야` · `@대교,` · `대교님은` · `대교✴️` = 지목, `인대교` · `대교통` = 아님. ASCII 는 대소문자 무시.

/** 긴 것부터 — `이랑` 이 `이` 보다, `께서` 가 `께` 보다 먼저 맞는다(봇과 같은 순서). */
const PARTICLES = [
  '께서', '에게', '한테', '이랑', '하고', '부터', '까지', '야', '아', '은', '는', '이', '가', '을', '를', '도', '님', '씨', '의',
  '랑', '와', '과', '께', '만', '요',
].map((p) => Array.from(p));

/** 호출어 뒤에 겹칠 수 있는 조사 수(`대교님은` = 님 + 은). */
const PARTICLE_CHAIN_MAX = 2;

/** Rust `char::is_alphanumeric` 과 같은 범위: Alphabetic 이거나 숫자(Nd · Nl · No). */
const ALNUM = /^[\p{Alphabetic}\p{N}]$/u;
const isAlnum = (ch) => ALNUM.test(ch);

/** 코드 포인트 배열, ASCII 대문자만 소문자로(봇 `to_ascii_lowercase`). */
function fold(text) {
  return Array.from(String(text ?? ''), (ch) => (ch >= 'A' && ch <= 'Z' ? ch.toLowerCase() : ch));
}

function startsWithAt(hay, at, needle) {
  if (at + needle.length > hay.length) return false;
  for (let i = 0; i < needle.length; i += 1) if (hay[at + i] !== needle[i]) return false;
  return true;
}

/** 호출어 바로 뒤(`at`)에서 이름이 끝나는가: 끝·비문자이거나, 조사 사슬(최대 2개) 뒤가 그렇다. */
function boundaryAfter(hay, at) {
  const atBoundary = (i) => i >= hay.length || !isAlnum(hay[i]);
  if (atBoundary(at)) return true;
  let pos = at;
  for (let n = 0; n < PARTICLE_CHAIN_MAX; n += 1) {
    const particle = PARTICLES.find((p) => startsWithAt(hay, pos, p));
    if (!particle) return false;
    pos += particle.length;
    if (atBoundary(pos)) return true;
  }
  return false;
}

/**
 * `text` 에서 호출어가 이름으로 쓰인 자리 — 앞에서부터, 겹치지 않게(같은 자리면 긴 호출어). 화면이 부른 이름에 표지를 붙일 때 쓴다.
 * 위치는 원문의 문자열 인덱스라 `text.slice(start, end)` 가 부른 이름이다. 뒤에 붙은 조사는 들지 않는다.
 * @param {string} text
 * @param {Iterable<string>} wakeWords
 * @returns {{start: number, end: number, word: string}[]} word 는 넘겨받은 호출어 그대로(대소문자를 접지 않은 것)
 */
export function mentionRanges(text, wakeWords) {
  const hay = fold(text);
  const words = Array.from(wakeWords ?? [], (word) => ({ word, needle: fold(word) }))
    .filter(({ needle }) => needle.length > 0 && needle.length <= hay.length)
    .sort((a, b) => b.needle.length - a.needle.length);
  const ranges = [];
  let start = 0;   // hay[i] 의 원문 위치 — 이모지처럼 두 칸을 쓰는 글자가 있어 i 와 다르다
  for (let i = 0; words.length > 0 && i < hay.length;) {
    const hit = words.find(({ needle }) => startsWithAt(hay, i, needle) && (i === 0 || !isAlnum(hay[i - 1])) && boundaryAfter(hay, i + needle.length));
    const next = i + (hit ? hit.needle.length : 1);
    let end = start;
    for (; i < next; i += 1) end += hay[i].length;
    if (hit) ranges.push({ start, end, word: hit.word });
    start = end;
  }
  return ranges;
}

/** `text` 가 `wakeWords`(문자열 배열) 중 하나라도 지목하는가. */
export const isMentioned = (text, wakeWords) => mentionRanges(text, wakeWords).length > 0;
