// agent-choices-v1 (family-messenger#620, archive/native-mls/AGENT-CHOICES-V1.md) — 에이전트 선택지 탭 선택.
// v2(#671, 같은 규격 §5): 에이전트가 `[답변 필요]` 머리줄로 명시한 블록을 카드로 만든다.
// §6(#671 PR D, 오너 2026-11-05): 명시 블록**만** 카드가 된다 — 머리줄 없는 끝 목록을 단서어로 추측하던 v1 판정은 없앴다.
//
// 에이전트가 명시한 `1. … 2. … 3. …` 선택지는 말풍선 아래에 선택 카드로 그린다. 보내는 것은 손으로 치는 것과
// 똑같은 텍스트다 — 카드는 줄마다 `N. 라벨`(복수 선택 #624)을 보내고, 손으로 친 `1`·`1, 3` 도 같은 답이 된다(와이어 변경 없음). 상태(open / answered / closed)는 타임라인에서 매번 계산하고 저장하지 않는다.
// 판정 규칙은 세 앱 공통 — 공유 벡터 archive/native-mls/tests/fixtures/agent-choices-vectors.json 과 같아야 한다.
// 정규식의 숫자는 ASCII [0-9] 만, 공백은 스페이스·탭·줄바꿈만(규격 §1 — JS \s 의 유니코드 공백과 다르게 보지 않게 명시).
//
// 순수 함수(DOM 없음) — node --test 로 검증한다.

import {parseBlocks, splitSkills} from './agent-markdown.js';
import {approvalLabel, approvalStatesOf} from './agent-approval.js';
import {alertCardId, alertCloses, alertReply} from './alert-refs.js';

const ITEM = /^ {0,3}([0-9]{1,2})[.)][ \t]+([^ \t\n][^\n]*)$/;
const FENCE = /^[ \t]*```/;
const BLANK = /^[ \t]*$/;
const INDENTED = /^( {2,}|\t)/;
const RECOMMENDED_PREFIX = '(권장)';   // §1.7(#876): 정리된 라벨이 이 글자로 **시작**할 때만 권장

export const MAX_ITEMS = 9;

/** 라벨: `**`·`__`·`` ` `` 를 지우고 연속 공백을 한 칸으로, 양끝 공백 제거. */
function cleanLabel(raw) {
  return raw.replaceAll('**', '').replaceAll('__', '').replaceAll('`', '').replace(/[ \t\n]+/g, ' ').replace(/^ | $/g, '');
}

const HEADERS = ['[답변 필요]', '[answer needed]'];   // v2(#671) 머리줄 — 영문은 소문자로 비교
const ONE_WORD = /(^|[^a-z0-9])one([^a-z0-9]|$)/;

/** v2 머리줄이면 모드(`one`·`many`), 아니면 null(규격 §5). */
function headerMode(line) {
  const clean = line.replaceAll('**', '').replaceAll('__', '').replaceAll('`', '');
  const lower = clean.toLowerCase();
  if (!HEADERS.some((h) => lower.includes(h))) return null;
  return clean.includes('하나만') || ONE_WORD.test(lower) ? 'one' : 'many';
}

/**
 * 권장 번호 모두(규격 §1.7, #876): §1.6 으로 정리한 라벨이 `(권장)` 으로 **시작**하는 항목 — 오름차순·중복 없음, 없으면 [].
 * 접두 `N. (권장) …` 만 권장이다. 라벨 중간·끝의 `권장`(「권장하지 않음」·「비권장」·옛 접미 `… (권장)`)과 본문의 `권장 N번` 은 보지 않는다
 * — 알약은 언제나 라벨 앞의 `(권장)` 과 같이 다닌다. 여러 항목이 권장일 수 있다.
 */
function recommendedNumbersOf(items) {
  return items.filter((it) => it.label.startsWith(RECOMMENDED_PREFIX)).map((it) => it.number);   // items 는 1..k 오름차순
}

/** 권장 번호(규격 §1.7): 권장 번호 모두의 첫 번호, 없으면 null(옛 필드 — 하위 호환). */
function recommendedOf(items) {
  return recommendedNumbersOf(items)[0] ?? null;
}

/**
 * v2(#671, 규격 §5): 에이전트가 `[답변 필요]` 머리줄로 명시한 블록 — 위치·뒤 줄 수·단서어는 보지 않는다.
 * 머리줄 = 펜스 밖, 블록 첫 항목 바로 위의 비어 있지 않은 줄. 마지막 유효 명시 블록(항목 1~9)이 결과.
 * 닫힌 블록은 뒤의 번호 줄로 무효가 되지 않는다(무효는 열린 블록만).
 */
function findExplicitBlock(lines) {
  let found = null;
  let block = null;   // {items, mode, invalid, headerAt, to, more} — to = 블록 다음 줄, more = 번호 → 이어지는 줄(화면용)
  let prev = null;    // 바로 앞의 비어 있지 않은 줄 {text, fenced, at}
  let fenced = false;
  const finish = () => {
    if (block && !block.invalid && block.mode && block.items.length <= MAX_ITEMS) found = block;
    block = null;
  };
  for (const [at, line] of lines.entries()) {
    if (FENCE.test(line)) { fenced = !fenced; finish(); prev = {text: line, fenced: true, at}; continue; }
    if (fenced) { finish(); if (!BLANK.test(line)) prev = {text: line, fenced: true, at}; continue; }
    const item = ITEM.exec(line);
    if (item) {
      const number = Number.parseInt(item[1], 10);
      const label = cleanLabel(item[2]);
      if (number === 1) {
        finish();
        block = {items: [{number, label}], mode: prev && !prev.fenced ? headerMode(prev.text) : null, invalid: false, headerAt: prev ? prev.at : -1, more: new Map()};
      } else if (block && number === block.items.at(-1).number + 1) block.items.push({number, label});
      else if (block) { block.invalid = true; finish(); }
      if (block) block.to = at + 1;
      prev = {text: line, fenced: false, at};
      continue;
    }
    if (BLANK.test(line)) continue;
    if (block && INDENTED.test(line)) {   // 이어지는 줄(라벨엔 넣지 않는다)
      const {number} = block.items.at(-1);
      block.more.set(number, [...(block.more.get(number) ?? []), line]);
      block.to = at + 1;
      continue;
    }
    finish();
    prev = {text: line, fenced: false, at};
  }
  finish();
  return found;
}

function parseExplicitChoices(lines) {
  const found = findExplicitBlock(lines);
  if (!found) return null;
  return {
    items: found.items, recommended: recommendedOf(found.items), recommendedNumbers: recommendedNumbersOf(found.items),
    mode: found.mode, explicit: true,
  };
}

/**
 * 에이전트 글 본문에서 선택지를 찾는다: 에이전트가 `[답변 필요]` 머리줄로 명시한 블록(§5)만 카드가 된다.
 * 머리줄 없는 번호 목록은 끝에 있어도 카드가 아니다(§6, #671 PR D — v1 의 단서어 추측은 쓰지 않는다).
 * @param {string} text
 * @returns {null | {items: {number: number, label: string}[], recommended: number | null, recommendedNumbers: number[], mode: 'one' | 'many', explicit: true}}
 */
export function parseChoices(text) {
  if (typeof text !== 'string' || text.length === 0) return null;
  return parseExplicitChoices(text.replace(/\r\n/g, '\n').split('\n'));
}

// ---- 질문 글(규격 §7.3, 2026-12-22 「A 둘레」) — 화면에 보일 글. 카드 판정과 보내는 글에는 쓰지 않는다 ----

const HEADER_WORDS = /\[(?:답변 필요|answer needed)\]|여러 개 선택 가능|여러 개 선택|하나만 선택|하나만|여러 개|(?:choose|pick) one|one only/gi;
const HEADER_LEAD = /^[ \t#>*_·:,—–-]+/;                                             // 머리 낱말을 뺀 자리에 남는 구분 기호
const HEADER_TAIL = /[ \t*_·:,—–-]+$/;
const COUNT_ONLY = /^[0-9]+개$/;                                                     // 「하나만 선택 · 3개」의 개수
const ASKS = /(?:[?？]|까요|나요|가요)$/;                                        // 묻는 문장
const REQUESTS = /(?:세요|십시오|바랍니다|부탁드립니다|부탁합니다|부탁드려요)$/;       // 해 달라는 문장
const SENTENCE_END = /([.!?。？！][)\]」』”"']*)[ \t]+/g;
const RAW_SENTENCE_END = /[.!?。？！][)\]」』”"'*_`]*(?=[ \t\n])/g;                  // 같은 자리를 서식 기호가 남은 원문에서 찾는다
const LINK = /!?\[([^\]\n]*)\]\([^()\s]*\)/g;

const plainOf = (text) => cleanLabel(text.replace(LINK, '$1'));

/** 글에서 질문 문장 하나: 묻는 문장이 먼저, 없으면 해 달라는 문장. 없으면 null. 문장은 마침표 뒤의 공백에서만 나눈다(판 번호 `0.1.0` 을 자르지 않게). */
function askingSentence(text) {
  const sentences = plainOf(text).replace(SENTENCE_END, '$1\n').split('\n').map((t) => t.trim()).filter(Boolean);
  const bare = (t) => t.replace(/[.!。！)\]」』”"' \t]+$/, '');
  return sentences.find((t) => ASKS.test(bare(t))) ?? sentences.find((t) => REQUESTS.test(bare(t))) ?? null;
}

/** 문장을 나누면 굵게 · 코드 · 링크 기호의 짝이 갈라질 수 있다 — 그런 조각은 기호를 걷은 글로 보인다. */
const paired = (text) => ['**', '__', '`'].every((mark) => text.split(mark).length % 2 === 1) && text.split('[').length === text.split(']').length;
const tidy = (text) => (paired(text) ? text.trim() : plainOf(text));

/** 글 한 덩이 → 앞 글 · 질문(main) · 뒤 글. 질문 문장이 없으면 null, 원문에서 그 자리를 못 찾으면(링크 글자 안에서 문장이 나뉘는 글) 나누지 않는다. */
function splitQuestion(text) {
  const question = askingSentence(text);
  if (question === null) return null;
  let from = 0, parts = [{text, main: false}];
  for (const end of [...Array.from(text.matchAll(RAW_SENTENCE_END), (m) => m.index + m[0].length), text.length]) {
    if (plainOf(text.slice(from, end)).trim() === question) {
      parts = [{text: text.slice(0, from), main: false}, {text: text.slice(from, end), main: true}, {text: text.slice(end), main: false}];
      break;
    }
    from = end;
  }
  return {question, parts};
}

const joinLines = (lines) => lines.join('\n').replace(/^(?:[ \t]*\n)+|[ \t\n]+$/g, '');

/**
 * 선택지가 든 글을 카드 한 장에 나눠 담을 조각으로(「질문 글과 선택지를 카드 한 장에 합친다. 말풍선에 선택지를 또 쓰지 않는다」). 카드 머리가 대신하는
 * 머리줄 「[답변 필요] 하나만 선택 · 3개」 말고는 글을 버리지 않는다. 선택지가 없으면 null.
 *   question 질문 문장(기호를 걷은 글): ① 머리줄에 같이 적은 문장 ② 머리줄 바로 위 문단의 문장. 없으면 null
 *   above    질문 문단 위의 글 — 보고서면 호출 쪽이 카드 밖에 따로 그린다
 *   parts    질문 문단과 머리줄에 덧붙은 글 `{text, main}` — main 이 굵게 보일 질문이다
 *   more     번호 → 그 선택지 아래에 들여쓴 글(라벨에는 들지 않는다)
 *   below    선택지 아래의 글
 *   rest     머리줄과 선택지를 뺀 글(알림 카드의 본문) · plain 머리줄만 뺀 글(답한 뒤의 보통 말풍선)
 */
export function choiceLayout(source) {
  if (typeof source !== 'string') return null;
  const lines = source.replace(/\r\n/g, '\n').split('\n');
  const found = findExplicitBlock(lines);
  if (!found) return null;
  const {headerAt, to} = found;
  const header = lines[headerAt].replace(HEADER_WORDS, ' ').replace(/\([ \t]*\)/g, ' ').replace(HEADER_LEAD, '');
  const note = [tidy(header.replace(HEADER_TAIL, ''))].filter((text) => text !== '' && !COUNT_ONLY.test(text));
  let from = headerAt;   // 여기부터 머리줄까지가 질문 문단이다
  let split = splitQuestion(header);
  let parts = split?.parts.map((part) => ({...part, text: part.text.replace(HEADER_LEAD, '').replace(HEADER_TAIL, '')})) ?? null;
  if (!split) {
    const above = parseBlocks(lines.slice(0, headerAt).join('\n')).at(-1);
    split = above?.type === 'paragraph' ? splitQuestion(above.text) : null;
    if (split) {
      let end = headerAt;
      while (BLANK.test(lines[end - 1])) end -= 1;
      from = end - above.text.split('\n').length;
    }
    parts = [...(split?.parts ?? []), ...note.map((text) => ({text, main: false}))];
  }
  return {
    question: split?.question ?? null,
    above: joinLines(lines.slice(0, from)),
    parts: parts.map(({text, main}) => ({text: tidy(text), main})).filter((part) => part.text !== ''),
    more: new Map([...found.more].map(([number, extra]) => [number, joinLines(extra)])),
    below: joinLines(lines.slice(to)),
    rest: joinLines([...lines.slice(0, headerAt), ...note, ...lines.slice(to)]),
    plain: joinLines([...lines.slice(0, headerAt), ...note, ...lines.slice(headerAt + 1)]),
  };
}

const asking = new WeakMap();   // entry → {body, text}: 재렌더마다 같은 글을 다시 훑지 않게
/** 선택 카드가 든 글의 질문 문장, 없으면 null. */
function choiceQuestionOf(entry) {
  if (!entry || typeof entry.body !== 'string') return null;
  const hit = asking.get(entry);
  if (hit && hit.body === entry.body) return hit.text;
  const text = choiceLayout(entry.body)?.question ?? null;
  asking.set(entry, {body: entry.body, text});
  return text;
}

/** 화면에 보일 선택지 글: 앞의 「(권장)」은 알약이 대신한다. 보내는 글은 라벨 그대로다. */
export const shownLabel = (label) => (label.startsWith(RECOMMENDED_PREFIX) ? label.slice(RECOMMENDED_PREFIX.length).trim() || EMPTY_LABEL : label);

/** 답한 뒤에 보일 선택지 글(결과 줄 · 내가 고른 답): 「(권장)」과 서식 기호를 빼고, `[글](주소)`는 글만 남긴다. */
export const plainLabel = (label) => plainOf(shownLabel(label));

/**
 * 「내 차례」 하나를 화면에서 한 줄로 부르는 글(규격 §7.3): 「하나만 선택 · 3개」 같은 설명이 아니라 **질문 글**이다.
 *   직접 답변 → 질문 · 허락 요청 → 요청 글(`label`, 없으면 '') · 선택 카드 → 질문 문장, 글에 질문 문장이 없으면 대표 선택지(권장이 먼저, 「(권장)」은 뺀다).
 * @param {{kind?: string, index?: number, ask?: string, label?: string}|null} turn [openTurns] 의 하나
 * @param {{body: string}[]} [entries] 그 방의 글
 */
export function turnQuestion(turn, entries = []) {
  if (!turn) return '';
  if (typeof turn.ask === 'string') return turn.ask;
  const label = typeof turn.label === 'string' ? turn.label : '';
  if (turn.kind === 'approval') return label;
  return choiceQuestionOf(entries?.[turn.index]) ?? shownLabel(label);
}

/** 질문 카드가 보낸 답의 인용 머리(규격 §9.2 · §10.3). 다른 글에 단 답장의 번호는 질문 번호가 아니다. */
export const QUESTION_QUOTE = /^> [^\r\n]*: \[(?:답변 필요|직접 답변)\]/;
/**
 * 질문에 답한 글 → 화면에 보일 `{seq, body, picks}`, 아니면 null. picks = 고른 선택지 글(`N. (권장) 라벨` → 라벨)이나 「답변 안 함」 — 손으로 쓴 답이면 null 이고 body 를 보인다.
 * 번호가 없는 옛 인용은 질문 글이 거기에만 있으므로 null(글 그대로 보인다).
 */
export function questionAnswer(text) {
  if (typeof text !== 'string' || !QUESTION_QUOTE.test(text)) return null;
  const {seq, body} = quoteRef(text);
  if (seq === null || body.trim() === '') return null;
  if (isDismissReply(body)) return {seq, body, picks: [DISMISS_TEXT]};
  const items = body.replace(/\r\n/g, '\n').split('\n').filter((line) => !BLANK.test(line)).map((line) => ITEM.exec(line));
  return {seq, body, picks: items.every(Boolean) ? items.map((item) => shownLabel(cleanLabel(item[2]))) : null};
}

const isDigit = (ch) => ch >= '0' && ch <= '9';   // ASCII 만 — 전각 `１` 은 숫자가 아니다
const isGap = (ch) => ch === ' ' || ch === '\t';
const SEPARATORS = ['->', ',', '，', '、', '/', '+', '→'];   // 두 글자 `->` 를 먼저 본다

/**
 * 답 판정 A. 번호 나열(규격 §2 「답 판정」, #624) — 정규식 대신 차례로 읽는다.
 *   1. 양끝 스페이스·탭·\r·\n 제거 → 끝이 `.` 이면 하나만 지우고 오른쪽 공백 다시 제거 → 빈 글이면 null.
 *   2. 번호: ASCII 숫자 1~2자(3자 이상 null). 뒤에 (스페이스·탭* +) `번` 이 있을 때만 거기까지 소비.
 *   3. 끝이면 끝. 아니면 구분자: 공백* + (, ， 、 / + → ->)? + 공백* — 한 글자도 못 먹었거나 뒤가 끝이면 null. 2로.
 *   4. 모든 번호 ∈ 1..count, 결과는 오름차순·중복 제거.
 * @returns {number[] | null}
 */
function numberListReply(text, count) {
  let s = text.replace(/^[ \t\r\n]+|[ \t\r\n]+$/g, '');
  if (s.endsWith('.')) s = s.slice(0, -1).replace(/[ \t\r\n]+$/, '');
  if (s.length === 0) return null;
  const numbers = [];
  let i = 0;
  for (;;) {
    // 2. 번호
    let j = i;
    while (j < s.length && isDigit(s[j])) j++;
    if (j === i || j - i > 2) return null;
    numbers.push(Number.parseInt(s.slice(i, j), 10));
    i = j;
    let k = i;
    while (k < s.length && isGap(s[k])) k++;
    if (s[k] === '번') i = k + 1;   // `번` 이 없으면 공백은 구분자 몫으로 남긴다
    // 3. 끝 또는 구분자
    if (i === s.length) break;
    const from = i;
    while (i < s.length && isGap(s[i])) i++;
    const sep = SEPARATORS.find((m) => s.startsWith(m, i));
    if (sep) i += sep.length;
    while (i < s.length && isGap(s[i])) i++;
    if (i === from || i === s.length) return null;
  }
  // 4. 범위·정렬·중복 제거
  if (numbers.some((n) => n < 1 || n > count)) return null;
  return [...new Set(numbers)].sort((a, b) => a - b);
}

/**
 * 답 판정 B. 줄 형식: 공백뿐인 줄을 버리고 남은 줄이 모두 §1 항목 줄이어야 한다(라벨 글은 비교하지 않는다).
 * 번호가 모두 1..count → 오름차순·중복 제거.
 */
function lineFormReply(text, count) {
  const lines = text.replace(/\r\n/g, '\n').split('\n').filter((line) => !BLANK.test(line));
  if (lines.length === 0) return null;
  const numbers = [];
  for (const line of lines) {
    const item = ITEM.exec(line);
    if (!item) return null;
    numbers.push(Number.parseInt(item[1], 10));
  }
  if (numbers.some((n) => n < 1 || n > count)) return null;
  return [...new Set(numbers)].sort((a, b) => a - b);
}

/**
 * 내 답이 고른 번호 목록인가(규격 §2 「답 판정」): A. 번호 나열(`1`·`1, 3`)을 먼저, null 이면 B. 줄 형식(`1. 라벨` 줄들).
 * @returns {number[] | null} 오름차순·중복 없는 번호 목록
 */
export function choiceReply(text, count) {
  if (typeof text !== 'string') return null;
  return numberListReply(text, count) ?? lineFormReply(text, count);
}

/**
 * 고른 번호 + 행 하나 탭 → 새 선택(오름차순, #671 PR B, 규격 §5.1).
 *   many: 그 번호를 켜고 끈다(#624). one: 그 번호 하나로 바꾼다 — 이미 그것만 골랐으면 비운다.
 * @param {number[]} selected
 * @param {number} number
 * @param {'one'|'many'} [mode]
 * @returns {number[]}
 */
export function choiceToggle(selected, number, mode = 'many') {
  const current = [...new Set(Array.from(selected ?? [], Number))];
  if (mode === 'one') return current.length === 1 && current[0] === number ? [] : [number];
  const next = current.includes(number) ? current.filter((n) => n !== number) : [...current, number];
  return next.sort((a, b) => a - b);
}

/**
 * 내 답 → 고른 번호(규격 §2 「답 판정」 + §5.1): `one` 선택지에 번호가 둘 이상이면 답이 아니다(null → closed).
 * @param {null | {items: unknown[], mode?: 'one'|'many'}} choices parseChoices 결과
 * @param {string} text 바로 다음 내 글
 * @returns {number[] | null}
 */
export function choiceAnswer(choices, text) {
  if (!choices) return null;
  const numbers = choiceReply(text, choices.items.length);
  if (numbers === null) return null;
  return choices.mode === 'one' && numbers.length > 1 ? null : numbers;
}

export const EMPTY_LABEL = '(내용 없음)';

/**
 * 보낼 글(규격 §2 compose): 고른 번호 → 오름차순·중복 제거 후 줄마다 `N. 라벨` 을 `\n` 으로 잇는다.
 * labels 는 choices.items 의 라벨(§1.6 정리된 라벨, 번호 n → labels[n-1]). 빈 라벨은 `N. (내용 없음)`.
 * 이 글은 답 판정 B 로 다시 같은 번호 집합이 된다(왕복).
 */
export function composeChoice(numbers, labels) {
  return [...new Set(Array.from(numbers ?? [], Number))].sort((a, b) => a - b)
    .map((n) => { const label = labels?.[n - 1]; return `${n}. ${typeof label === 'string' && label !== '' ? label : EMPTY_LABEL}`; })
    .join('\n');
}

const parsed = new WeakMap();   // entry → {body, choices}: 재렌더마다 같은 글을 다시 훑지 않게
function choicesOf(entry) {
  const hit = parsed.get(entry);
  if (hit && hit.body === entry.body) return hit.choices;
  const choices = parseChoices(entry.body);
  parsed.set(entry, {body: entry.body, choices});
  return choices;
}

/** 상태 판정에 세는 「저장된 메시지」 — 시스템 줄은 뺀다(status-v1 임시 줄은 entries 밖이라 애초에 없다). */
// 규격 §2 「저장된 메시지(텍스트·첨부)」 — 시스템 줄·복호화 실패 줄은 건너뛴다(iOS AgentChoices.cards 와 같다).
const isStoredMessage = (e) => e != null && (e.kind === 'text' || e.kind === 'attachment');

// ---- §9 답할 때까지 열림 · 「답변 안 함」(#1009) — 공유 벡터 `dismiss`·`stickyState`·`stickyRoomList`·`stickyRoomListAsk` ----

/** §9.5 시작 시점: 질문 글의 시각이 이 값 이상이면 §9, 그 전이면 옛 §2(바로 다음 글만 본다). 2026-12-10 00:00 KST. */
export const STICKY_SINCE_MS = Date.UTC(2026, 11, 9, 15, 0, 0);

/** 「답변 안 함」 한 줄(§9.2). 손으로 친 이 글도 같은 판정이다. 버튼은 앞에 질문 인용 줄을 붙여 보낸다([composeDismiss]). */
export const DISMISS_TEXT = '답변 안 함';

const QUOTE_LINE = /^[ \t]*>/;   // 인용 줄: 왼쪽 스페이스·탭 뒤 `>` 로 시작

/**
 * [답변 안 함] 버튼이 보내는 글(§9.2 「보낼 글」, 공유 벡터 `dismissCompose`): 어느 질문을 닫는지 인용 줄로 싣고 다음 줄에 `답변 안 함`.
 *   선택 카드  → `> [답변 필요] 하나만 선택 · 3개\n답변 안 함`(`many` 는 「여러 개 선택」)
 *   직접 답변  → `> [직접 답변] <질문 한 줄>\n답변 안 함`
 * 선택지 **라벨은 싣지 않는다** — 승인 문구가 든 항목이 내 글에 실리면 그 항목을 고른 것으로 읽힐 수 있다. 방에 열린 질문은 가장 최근
 * 하나뿐이라(§9.1) 종류·개수만으로 그 질문을 가리킨다. 질문을 모르면(null) `답변 안 함` 한 줄만.
 * @param {null | {kind: 'choice', mode?: 'one'|'many', count: number} | {kind: 'ask', ask: string}} question
 */
export function composeDismiss(question) {
  if (question?.kind === 'choice') {
    return `> [답변 필요] ${question.mode === 'many' ? '여러 개 선택' : '하나만 선택'} · ${question.count}개\n${DISMISS_TEXT}`;
  }
  if (question?.kind === 'ask') {
    const ask = String(question.ask ?? '').replace(/[ \t\r\n]+/g, ' ').replace(/^ | $/g, '');
    return ask === '' ? DISMISS_TEXT : `> [직접 답변] ${ask}\n${DISMISS_TEXT}`;
  }
  return DISMISS_TEXT;
}

/**
 * 내 글이 「답변 안 함」인가(§9.2, 공유 벡터 `dismiss`): 먼저 글 **앞**의 인용 줄(`>` 로 시작)과 공백뿐인 줄을 뗀다(버튼이 붙인 질문 인용).
 * 남은 글의 양끝 스페이스·탭·`\r`·`\n` 을 지우고, 끝의 `.` 하나를 떼고, 스페이스·탭을 모두 지운 글이 `답변안함` 이거나 영문 소문자로
 * `noanswer` 일 때만. 인용 줄만 있는 글·줄바꿈이 든 글·말이 더 붙은 글·뒤에 인용이 붙은 글은 아니다.
 */
export function isDismissReply(text) {
  if (typeof text !== 'string') return false;
  const lines = text.replace(/\r\n/g, '\n').split('\n');
  let start = 0;
  while (start < lines.length && (QUOTE_LINE.test(lines[start]) || BLANK.test(lines[start]))) start++;
  let t = lines.slice(start).join('\n').replace(/^[ \t\r\n]+|[ \t\r\n]+$/g, '');
  if (t.endsWith('.')) t = t.slice(0, -1);
  t = t.replace(/[ \t]/g, '');
  return t === '답변안함' || t.toLowerCase() === 'noanswer';
}

/** 시각을 모르는 글(옛 저장분·벡터)은 §9 로 본다 — 시각이 있고 시작 시점보다 앞설 때만 옛 규칙이다. */
const isSticky = (entry) => !(typeof entry.ts === 'number' && entry.ts < STICKY_SINCE_MS);

const isAskerText = (e) => e != null && e.kind === 'text' && Boolean(e.isAgent || e.isService);

const asked = new WeakMap();   // entry → {body, text}: 재렌더마다 같은 글을 다시 훑지 않게
/** 에이전트·알림 봇 글의 첫 「직접 답변」 줄(§8) 한 줄, 없으면 null. 스킬 줄(#834)은 떼고 본다. */
function askOf(entry) {
  if (!isAskerText(entry) || entry.isMe) return null;
  const hit = asked.get(entry);
  if (hit && hit.body === entry.body) return hit.text;
  const block = parseBlocks(splitSkills(entry.body).body).find((b) => b.type === 'ask');
  const text = block ? block.text.replace(/[ \t\n]+/g, ' ').replace(/^ | $/g, '') || null : null;
  asked.set(entry, {body: entry.body, text});
  return text;
}

const MAYBE_QUESTION = /답변|answer/i;   // 머리줄 `[답변 필요]`·표시 `[직접 답변]`(영문 포함)에 반드시 드는 글자 — 없으면 훑지 않는다
const questions = new WeakMap();   // entry → {body, yes}: 방 목록이 방마다 타임라인을 거슬러 훑으므로 글마다 한 번만 판정한다
/** 「질문」 = 에이전트·알림 봇의 텍스트 글 가운데 선택 카드(§5) 또는 「직접 답변」 줄(§8)이 든 글. 새 질문은 앞 질문을 대신한다(§9.1). */
function isQuestion(e) {
  if (!isAskerText(e)) return false;
  const hit = questions.get(e);
  if (hit && hit.body === e.body) return hit.yes;
  const yes = typeof e.body === 'string' && MAYBE_QUESTION.test(e.body) && (choicesOf(e) !== null || askOf(e) !== null);
  questions.set(e, {body: e.body, yes});
  return yes;
}

/** 옛 §2: M 뒤에 글이 없으면 open, 바로 다음 글이 내 답이면 answered, 그 밖은 closed. 시작 시점 전의 글에만 쓴다(§9.5). */
function legacyChoiceState(entries, index, isMine) {
  const entry = entries[index];
  let next = null, at = -1;
  for (let j = index + 1; j < entries.length; j++) if (isStoredMessage(entries[j])) { next = entries[j]; at = j; break; }
  // 뒤에 남의 글·첨부가 있으면 무조건 closed — 선택지를 훑을 필요도 없다.
  if (next && !(next.kind === 'text' && isMine(next))) return null;
  const choices = choicesOf(entry);
  if (!choices) return null;
  if (!next) return {state: 'open', choices};
  const numbers = choiceAnswer(choices, next.body);   // one 모드에서 번호 여럿 → null(closed, #671 PR B)
  if (numbers === null) return null;
  return {state: 'answered', numbers, labels: numbers.map((n) => choices.items[n - 1].label), choices, by: at};
}

/**
 * 타임라인 entries[index] 의 선택지 상태(규격 §10.4 — §10 시작 시점 전 에이전트 질문은 §9.1, 더 전은 옛 §2).
 *   null                                   — 에이전트 텍스트가 아니거나 선택지가 없거나 `closed`·`superseded`(카드 없음)
 *   {state: 'open', choices}               — 아직 답하지 않았다 → 선택 카드
 *   {state: 'answered', numbers, labels, choices, by} — 답으로 판정한 내 글(entries[by]) → 한 줄 「✓ N번 선택 — 라벨」
 *   {state: 'dismissed', choices, by}      — 「답변 안 함」(entries[by]) → 한 줄 「답변 안 함」
 * @param {{key:string, kind:string, body:string, isAgent:boolean, isService?:boolean, isMe:boolean, ts?:number, seq?:number, sender?:string}[]} entries app.js R.entries
 * @param {number} index
 * @param {(entry) => boolean} [isMine] 「내 것」 판정 — 기본은 app.js 가 계산해 둔 entry.isMe(같은 사람의 다른 기기 포함)
 */
export function choiceState(entries, index, isMine = (e) => Boolean(e?.isMe)) {
  const entry = entries?.[index];
  if (!isAskerText(entry)) return null;
  if (!inMulti(entry)) return stickyChoiceState(entries, index, isMine);
  return multiChoiceState(entry, simulate(entries, isMine).get(index));
}

/** §10 결과 한 줄 → choiceState 꼴. */
function multiChoiceState(entry, rec) {
  const choices = choicesOf(entry);
  if (!choices || !rec) return null;
  if (rec.state === 'open') return {state: 'open', choices};
  if (rec.state === 'answered') return {state: 'answered', numbers: rec.numbers, labels: rec.numbers.map((n) => choices.items[n - 1].label), choices, by: rec.by};
  if (rec.state === 'dismissed') return {state: 'dismissed', choices, by: rec.by};
  return null;   // closed · superseded
}

/**
 * 방 타임라인의 모든 선택 카드 상태를 한 번에(app.js 가 paint 마다 부른다 — 글마다 choiceState 를 부르면 §10 훑기가 글 수만큼 돈다).
 * @returns {Map<number, ReturnType<typeof choiceState>>} entries 색인 → 상태(null 인 글은 넣지 않는다)
 */
export function choiceStatesOf(entries, isMine = (e) => Boolean(e?.isMe)) {
  const out = new Map();
  if (!Array.isArray(entries)) return out;
  const sim = simulate(entries, isMine);
  entries.forEach((e, i) => {
    if (!isAskerText(e)) return;
    const st = inMulti(e) ? multiChoiceState(e, sim.get(i)) : stickyChoiceState(entries, i, isMine);
    if (st) out.set(i, st);
  });
  return out;
}

/** §9.1(시작 시점 전은 옛 §2) — §10 시작 시점 전의 에이전트 질문, §9.5 전의 알림 봇 질문. */
function stickyChoiceState(entries, index, isMine) {
  const entry = entries[index];
  if (!isSticky(entry)) return legacyChoiceState(entries, index, isMine);
  const choices = choicesOf(entry);
  if (!choices) return null;
  for (let j = index + 1; j < entries.length; j++) {
    const e = entries[j];
    if (!isStoredMessage(e)) continue;
    if (isQuestion(e)) return null;                      // 새 질문이 대신한다
    if (e.kind !== 'text' || !isMine(e)) continue;       // 에이전트의 일반 글·남의 글·첨부는 닫지 않는다
    if (isDismissReply(e.body)) return {state: 'dismissed', choices, by: j};
    const numbers = choiceAnswer(choices, e.body);       // 내 다른 글(답이 아닌 글)도 닫지 않는다
    if (numbers !== null) return {state: 'answered', numbers, labels: numbers.map((n) => choices.items[n - 1].label), choices, by: j};
  }
  return {state: 'open', choices};
}

/** 「직접 답변」 질문 entries[index] 가 아직 열려 있는가(§9.3): 새 질문이 오거나 내 글(텍스트·첨부)이 오면 닫힌다. */
function askOpen(entries, index, isMine = (e) => Boolean(e?.isMe)) {
  const sticky = isSticky(entries[index]);
  for (let j = index + 1; j < entries.length; j++) {
    const e = entries[j];
    if (!isStoredMessage(e)) continue;
    if (!sticky) return false;                           // 옛 규칙: 뒤에 저장 글이 하나라도 있으면 닫힘
    if (isQuestion(e) || isMine(e)) return false;
  }
  return true;
}

/** 방의 가장 최근 질문 글의 위치(없으면 -1). §9 에서는 열린 질문이 여기에만 생긴다(§9.1). */
function latestQuestion(entries) {
  for (let i = entries.length - 1; i >= 0; i--) {
    const e = entries[i];
    if (!isStoredMessage(e)) continue;
    if (isQuestion(e)) return i;
    // 시작 시점 전의 글(§9.5)은 마지막 글일 때만 열릴 수 있다 — 질문이 아닌 옛 글을 만나면 그 앞은 더 훑지 않는다.
    if (!isSticky(e)) return -1;
  }
  return -1;
}

/** §7 요약: 대표 항목 = 첫 권장 번호(recommendedNumbers), 없으면 1번. */
function choiceSummary(choices) {
  const {items, mode, recommendedNumbers} = choices;
  const number = recommendedNumbers?.[0] ?? items[0].number;
  const item = items.find((it) => it.number === number) ?? items[0];
  return {mode, count: items.length, number: item.number, label: item.label};
}

/**
 * 방의 열린 「내 차례」 목록(규격 §10.6 — 오래된 것 먼저). 방 목록 「답변 필요 N」·미리보기(가장 오래된 것)·도크·직접 답변 카드가 함께 쓴다.
 *   {kind: 'choice', key, index, seq, multi, mode, count, number, label, stale} — 열린 선택 카드
 *   {kind: 'ask', key, index, seq, multi, ask, stale}                           — 열린 직접 답변
 *   {kind: 'approval', key, index, seq, multi, number, label, stale}             — 열린 허락 요청(#1058 · #954 4번, agent-approval.js)
 * `multi` = §10 질문(번호로 답한다 — §10.3). 시작 시점 전의 질문(§9)이 열려 있으면 그것 하나뿐이다(§10.2). 허락 요청은 늘 false.
 * 허락 요청은 질문이 아니다 — 질문 규칙(§9 · §10)과 따로 [approvalStatesOf] 의 `open` 만 더한다(답장 `승인 n`/`거절 n` 을 보내거나 처리 글·
 * 에이전트의 다른 글이 오면 닫힌다). 공유 벡터 `agent-approval-vectors.json` `turns`.
 * `stale` = 질문 시각과 now 의 차가 7일 이상(§10.6, 자동으로 닫지 않는다). 시각을 모르면 false.
 * @param {{key:string, kind:string, body:string, isAgent:boolean, isService?:boolean, isMe:boolean, ts?:number, seq?:number, sender?:string}[]} entries
 * @param {number} [now] 밀리초
 */
export function openTurns(entries, now = Date.now(), isMine = (e) => Boolean(e?.isMe)) {
  if (!Array.isArray(entries)) return [];
  const turns = [];
  const stale = (e) => typeof e.ts === 'number' && typeof now === 'number' && now - e.ts >= STALE_MS;
  const push = (index, q, multi) => {
    const e = entries[index];
    const base = {key: e.key, index, seq: seqOf(e), multi};
    turns.push(q.kind === 'choice' ? {kind: 'choice', ...base, ...choiceSummary(q.choices), stale: stale(e)} : {kind: 'ask', ...base, ask: q.ask, stale: stale(e)});
  };
  for (const [index, rec] of simulate(entries, isMine)) if (rec.state === 'open') push(index, questionOf(entries[index]), true);
  // §9 질문: 가장 최근 질문이 §10 밖이고 열려 있으면 — 그 뒤에 질문이 없으므로 §10 의 열린 질문과 함께 있을 수 없다.
  const at = latestQuestion(entries);
  if (at >= 0 && !inMulti(entries[at])) {
    const st = stickyChoiceState(entries, at, isMine);
    if (st?.state === 'open') push(at, {kind: 'choice', choices: st.choices}, false);
    else if (!st || st.state !== 'answered' && st.state !== 'dismissed') {
      const ask = askOf(entries[at]);
      if (ask !== null && askOpen(entries, at, isMine)) push(at, {kind: 'ask', ask}, false);
    }
  }
  // #1058 · #954 4번: 열린 허락 요청도 「내 차례」 — 방 목록 「답변 필요」·도크가 함께 본다.
  for (const [index, st] of approvalStatesOf(entries)) {
    if (st.state !== 'open') continue;
    const e = entries[index];
    turns.push({kind: 'approval', key: e.key, index, seq: seqOf(e), multi: false, number: st.request.number, label: approvalLabel(st.request), stale: stale(e)});
  }
  return turns.sort((a, b) => a.index - b.index);
}

/**
 * 방 목록 「답변 필요」(#870, 규격 §7 · §9.4 · §10.6 — 공유 벡터 `stickyRoomList`): 가장 오래된 열린 차례가 선택 카드면 그 요약, 아니면 null.
 * @returns {null | {mode, count, number, label}}
 */
export function roomAnswerNeeded(entries) {
  const turn = openTurns(entries)[0];
  return turn?.kind === 'choice' ? {mode: turn.mode, count: turn.count, number: turn.number, label: turn.label} : null;
}

/**
 * 방 목록 「답변 필요」 — 직접 답변(§7.1 · §9.3 · §10.6, 공유 벡터 `stickyRoomListAsk`): 가장 오래된 열린 차례가 직접 답변이면 `{ask}`, 아니면 null.
 * @returns {null | {ask: string}}
 */
export function roomAskNeeded(entries) {
  const turn = openTurns(entries)[0];
  if (!turn) return null;
  if (turn.kind === 'ask') return {ask: turn.ask};
  // §9 질문은 같은 글의 카드와 따로 본다(§7.1 — 카드가 먼저인 것은 호출 쪽 순서). §10 은 카드가 있는 글이면 카드 질문 하나다.
  if (!turn.multi) {
    const ask = askOf(entries[turn.index]);
    if (ask !== null && askOpen(entries, turn.index)) return {ask};
  }
  return null;
}

/**
 * 방의 열린 「내 차례」 하나 — 가장 오래된 것(§10.6). 없으면 null. 목록 전체는 [openTurns].
 *   {kind: 'choice', key, mode, count, number, label} · {kind: 'ask', key, ask} · {kind: 'approval', key, number, label}
 */
export function openTurn(entries) {
  const turn = openTurns(entries)[0];
  if (!turn) return null;
  if (turn.kind === 'approval') return {kind: 'approval', key: turn.key, number: turn.number, label: turn.label};
  return turn.kind === 'choice'
    ? {kind: 'choice', key: turn.key, mode: turn.mode, count: turn.count, number: turn.number, label: turn.label}
    : {kind: 'ask', key: turn.key, ask: turn.ask};
}

// ---- §10 질문 관리번호 · 여러 질문 열림(#1039) — 공유 벡터 `multiState`·`multiRoomList`·`quoteRef`·`quoteCompose`·`supersede` ----

/**
 * §10.7 시작 시점: 에이전트 질문 글의 시각이 이 값 이상이면 §10. 시각을 모르는 글은 §10.
 * 2026-12-13 00:00 KST 로 확정(오너 결정 2026-12-12, 규격·벡터 `multiSince` 와 같다). 이 시각보다 앞에 배포하면 새 규칙이 이 시각부터 켜진다.
 */
export const MULTI_SINCE_MS = Date.UTC(2026, 11, 12, 15, 0, 0);
/** §11 시작 시점: 이 시각 이후의 플릿 알림 카드는 알림 번호마다 따로 열린다. 2026-12-30 00:00 KST. */
export const ALERT_SINCE_MS = Date.UTC(2026, 11, 29, 15, 0, 0);
/** §10.6 「오래됨」 문턱 — 7일. 자동으로 닫지 않는다. */
export const STALE_MS = 7 * 24 * 60 * 60 * 1000;
/** §10.3 요약 상한 — 답장 인용(#728) 요약과 같다. 글자(코드 포인트) 단위. */
export const QUOTE_SNIPPET_LIMIT = 200;

const seqOf = (e) => (Number.isSafeInteger(e?.seq) && e.seq > 0 ? e.seq : null);
const isMultiEra = (e) => !(typeof e.ts === 'number' && e.ts < MULTI_SINCE_MS);
/** §10 훑기에 드는 질문 글인가(§10.2): 시작 시점 이후 에이전트 질문 + 알림 봇 질문(§9.5 전 알림은 옛 §2 그대로). */
function inMulti(e) {
  if (!isAskerText(e) || e.isMe) return false;
  return e.isService ? isSticky(e) : isMultiEra(e);
}

/** §11 카드의 알림 번호: 시작 시점 이후 알림 봇 글의 ok/hold 블록. 아니면 null(하나 열림 질문). */
function alertIdOf(e) {
  if (!e.isService || typeof e.ts === 'number' && e.ts < ALERT_SINCE_MS) return null;
  return choicesOf(e) ? alertCardId(e.body) : null;
}

/** 질문 글의 종류: 선택 카드가 있으면 카드(§7.1 카드가 먼저), 아니면 직접 답변, 둘 다 없으면 null. */
function questionOf(e) {
  if (!isAskerText(e) || e.isMe) return null;
  const choices = choicesOf(e);
  if (choices) return {kind: 'choice', choices};
  const ask = askOf(e);
  return ask !== null ? {kind: 'ask', ask} : null;
}

const trimSpaces = (s) => s.replace(/^[ \t]+|[ \t]+$/g, '');

// 답장 인용(§10.3)에서 줄바꿈으로 보는 글자 일곱: LF · CR · VT · FF · NEL · LS · PS — iOS `Character.isNewline` · Android `ReplyQuote.LINE_BREAKS` · 봇 `is_newline` 과 같다.
// 머리는 한 줄이어야 해서, 이 가운데 하나라도 머리에 남으면 받는 쪽이 답장으로 읽지 못한다. 머리 양끝과 빈 본문의 공백은 탭 + 유니코드 Zs.
const LINE_BREAKS = '\\n\\r\\v\\f\\u0085\\u2028\\u2029';
const LINE_BREAK = new RegExp(`[${LINE_BREAKS}]`);
const BLANK_REPLY = new RegExp(`^[\\t\\p{Zs}${LINE_BREAKS}]*$`, 'u');
const ASK_GAPS = new RegExp(`[ \\t${LINE_BREAKS}]+`, 'g');
const HEAD_SPACE = /[\t\p{Zs}]/u;

/** 머리 양끝의 공백을 뗀다. `공백+$` 정규식은 공백이 길게 이어진 글에서 길이의 제곱으로 느려져 양끝만 훑는다(Zs 글자는 모두 UTF-16 한 단위). */
function trimHead(s) {
  let from = 0;
  let to = s.length;
  while (from < to && HEAD_SPACE.test(s[from])) from++;
  while (to > from && HEAD_SPACE.test(s[to - 1])) to--;
  return s.slice(from, to);
}

/**
 * 답이 가리키는 질문(§10.3, 공유 벡터 `quoteRef` · `reply-quote-vectors.json`): 답장 인용 v2(#728 — iOS·Android `ReplyQuote.parse`, 봇 `reply_quote::parse` 와 같은 판정)
 * 머리의 `#seq`, 그리고 글 앞의 인용 줄·공백뿐인 줄을 뗀 본문. 번호가 없으면 seq null.
 * @returns {{seq: number|null, body: string}}
 */
export function quoteRef(text) {
  if (typeof text !== 'string') return {seq: null, body: ''};
  let seq = null;
  if (text.startsWith('> ')) {
    const rest = text.slice(2);
    const gap = rest.indexOf('\n\n');
    if (gap >= 0) {
      const head = rest.slice(0, gap);
      const quote = trimHead(head);
      if (!LINE_BREAK.test(head) && quote !== '' && !BLANK_REPLY.test(rest.slice(gap + 2))) {
        const colon = quote.indexOf(': ');
        const label = colon >= 0 ? quote.slice(0, colon) : '';
        const hash = label.lastIndexOf('#');
        if (hash >= 0 && (hash === 0 || label[hash - 1] === ' ')) {
          const digits = label.slice(hash + 1);
          if (/^[0-9]{1,18}$/.test(digits) && BigInt(digits) > 0n) seq = Number(digits);
        }
      }
    }
  }
  const lines = text.replace(/\r\n/g, '\n').split('\n');
  let start = 0;
  while (start < lines.length && (QUOTE_LINE.test(lines[start]) || BLANK.test(lines[start]))) start++;
  return {seq, body: lines.slice(start).join('\n')};
}

/**
 * 카드가 보내는 글(§10.3, 공유 벡터 `quoteCompose`): `> 이름 #seq: 요약` + 빈 줄 + 본문. 요약에 선택지 라벨은 싣지 않는다(§9.2).
 * seq 를 모르면 지금 글 그대로 — 답은 본문만, 「답변 안 함」은 §9.2 옛 꼴([composeDismiss]).
 * @param {{name?: string, seq?: number|null, question: {kind: 'choice', mode?: 'one'|'many', count: number} | {kind: 'ask', ask: string}, body: string}} input
 */
export function composeQuoted({name, seq, question, body}) {
  const text = String(body ?? '');
  if (!(Number.isSafeInteger(seq) && seq > 0)) return text.trim() === DISMISS_TEXT ? composeDismiss(question) : text;
  let summary;
  if (question?.kind === 'ask') {
    let ask = String(question.ask ?? '').replace(ASK_GAPS, ' ').replace(/^ | $/g, '');
    const chars = [...ask];
    if (chars.length > QUOTE_SNIPPET_LIMIT) ask = `${trimSpaces(chars.slice(0, QUOTE_SNIPPET_LIMIT).join(''))}…`;
    summary = `[직접 답변] ${ask}`;
  } else {
    summary = `[답변 필요] ${question?.mode === 'many' ? '여러 개 선택' : '하나만 선택'} · ${question?.count}개`;
  }
  const n = typeof name === 'string' ? trimSpaces(name) : '';
  const label = n !== '' && !n.includes(': ') && !LINE_BREAK.test(n) ? `${n} #${seq}` : `#${seq}`;
  return `> ${label}: ${summary}\n\n${text}`;
}

const SUPERSEDE = /^대체[ \t]*:(.*)$/;
/**
 * 「대체」 줄(§10.5, 공유 벡터 `supersede`): 펜스 밖 줄의 `**`·`__` 를 지우고 양끝 공백을 뺀 글이 `대체:` 로 시작하고, 쉼표로 나눈 토큰이 모두
 * `Q<숫자>`(1~18자, 0보다 큼) 또는 `직전` 이면 대체 줄. 여러 줄은 합친다.
 * @returns {null | {seqs: number[], previous: boolean}}
 */
export function supersedeOf(text) {
  if (typeof text !== 'string' || !text.includes('대체')) return null;
  const seqs = new Set();
  let previous = false, hit = false, fence = false;
  for (const raw of text.replace(/\r\n/g, '\n').split('\n')) {
    if (FENCE.test(raw)) { fence = !fence; continue; }
    if (fence) continue;
    const m = SUPERSEDE.exec(trimSpaces(raw.replaceAll('**', '').replaceAll('__', '')));
    if (!m) continue;
    const found = [];
    let prev = false, ok = true;
    for (const token of m[1].split(',').map(trimSpaces)) {
      const q = /^Q([0-9]{1,18})$/.exec(token);
      if (q && BigInt(q[1]) > 0n) found.push(Number(q[1]));
      else if (token === '직전') prev = true;
      else { ok = false; break; }
    }
    if (!ok) continue;
    hit = true;
    found.forEach((n) => seqs.add(n));
    previous ||= prev;
  }
  return hit ? {seqs: [...seqs].sort((a, b) => a - b), previous} : null;
}

/**
 * §10.4: 방 타임라인을 한 번 훑어 §10 질문마다 상태를 정한다(공유 벡터 `multiState`).
 * @returns {Map<number, {state: 'open'|'answered'|'dismissed'|'superseded'|'closed', numbers?: number[], by?: number}>} 색인 → 상태(글 순서)
 */
function simulate(entries, isMine) {
  const out = new Map();
  const open = [];   // {index, seq, sender, single, alert, kind, choices?, ask?}
  const finish = (q, rec) => { out.set(q.index, rec); open.splice(open.indexOf(q), 1); };
  for (let j = 0; j < entries.length; j++) {
    const e = entries[j];
    if (!isStoredMessage(e)) continue;
    const mine = isMine(e);
    // 1. 「대체」 — 같은 보낸 사람(에이전트)의 열린 질문만
    if (!mine && e.kind === 'text' && e.isAgent && !e.isService && open.length > 0) {
      const sup = supersedeOf(e.body);
      if (sup) {
        const own = open.filter((q) => !q.single && q.sender === (e.sender ?? ''));
        const targets = new Set(own.filter((q) => q.seq !== null && sup.seqs.includes(q.seq)));
        if (sup.previous && own.length > 0) targets.add(own[own.length - 1]);
        for (const q of targets) finish(q, {state: 'superseded', by: j});
      }
    }
    // §11: 알림 봇의 회신 접수 글 · 「해결된 알림」 줄 — 같은 봇의 그 알림 카드만
    if (!mine && e.kind === 'text' && e.isService && open.some((q) => q.alert !== null)) {
      for (const {id, number} of alertCloses(e.body)) {
        const q = open.find((x) => x.alert === id && x.sender === (e.sender ?? ''));
        if (q) finish(q, number === null ? {state: 'closed', by: j} : {state: 'answered', numbers: [number], by: j});
      }
    }
    // 2. 새 질문 — 하나 열림 질문과 같은 알림의 앞 카드(§11)는 닫히고, §10 질문이면 목록 끝에
    if (!mine && isQuestion(e)) {
      const alert = alertIdOf(e), sender = e.sender ?? '';
      for (const q of open.filter((x) => x.single || alert !== null && x.alert === alert && x.sender === sender)) finish(q, {state: 'closed', by: j});
      if (inMulti(e)) open.push({index: j, seq: seqOf(e), sender, single: Boolean(e.isService) && alert === null, alert, ...questionOf(e)});
      continue;
    }
    // 3. 내 글 — 가리킨 번호의 질문, 번호가 없으면 가장 최근에 열린 질문
    if (!mine || open.length === 0) continue;
    let target, body = '';
    // 알림 카드는 번호가 든 답(아래)이나 「답변 안 함」만 받는다 — 릴레이가 `1` 을 회신으로 읽지 않는다(§11)
    const plain = open.filter((q) => q.alert === null).pop();
    if (e.kind === 'text') {
      const ref = quoteRef(e.body);
      body = ref.body;
      const reply = alertReply(body);
      const alert = reply && open.find((q) => q.alert === reply.id);
      if (alert) { finish(alert, {state: 'answered', numbers: [reply.number], by: j}); continue; }
      const dismiss = isDismissReply(e.body);
      target = ref.seq !== null ? open.find((q) => q.seq === ref.seq) : dismiss ? open[open.length - 1] : plain;
      if (target && dismiss) { finish(target, {state: 'dismissed', by: j}); continue; }
    } else {
      target = plain;
    }
    if (!target || target.alert !== null) continue;
    if (target.kind === 'ask') { finish(target, {state: 'answered', by: j}); continue; }
    if (e.kind !== 'text') continue;
    const numbers = choiceAnswer(target.choices, body);   // 맞지 않으면 다른 질문으로 넘기지 않는다
    if (numbers !== null) finish(target, {state: 'answered', numbers, by: j});
  }
  for (const q of open) out.set(q.index, {state: 'open'});
  return new Map([...out].sort((a, b) => a[0] - b[0]));
}

/**
 * §10 질문마다 상태(공유 벡터 `multiState` 의 expected 꼴): `[{index, state, numbers?, by?}]` 글 순서. §10 밖의 질문(시작 시점 전)은 넣지 않는다.
 */
export function questionStates(entries, isMine = (e) => Boolean(e?.isMe)) {
  if (!Array.isArray(entries)) return [];
  return [...simulate(entries, isMine)].map(([index, rec]) => ({index, ...rec}));
}

/**
 * 열린 §10 질문 목록(공유 벡터 `multiRoomList` 의 expected 꼴, 오래된 것 먼저): `{seq, kind: 'choice', mode, count, number, label, stale}` · `{seq, kind: 'ask', ask, stale}`.
 * 화면은 [openTurns](§9 질문 포함, key·index 포함)를 쓴다.
 */
export function roomQuestions(entries, now = Date.now(), isMine = (e) => Boolean(e?.isMe)) {
  return openTurns(entries, now, isMine).filter((t) => t.multi).map(({key, index, multi, ...rest}) => rest);
}

// ---- 키보드 단축키(#629, 규격 §3.1) — 공유 벡터 `keys` ----

/**
 * 웹 KeyboardEvent → 판정 입력. 숫자는 `event.code`(Digit1~9·Numpad1~9)로 본다 — Mac ⌥+1 의 `event.key` 는 `¡` 다.
 * Enter 는 `event.key === 'Enter'`(Numpad Enter 포함). IME 조합 = isComposing 또는 keyCode 229.
 * @param {{code?: string, key?: string, altKey?: boolean, ctrlKey?: boolean, metaKey?: boolean, shiftKey?: boolean, isComposing?: boolean, keyCode?: number}} event
 * @returns {{key: 'digit'|'enter'|'other', digit: number|null, alt: boolean, ctrl: boolean, meta: boolean, shift: boolean, composing: boolean}}
 */
export function choiceKeyInput(event = {}) {
  const match = /^(?:Digit|Numpad)([1-9])$/.exec(event.code ?? '');
  const key = match ? 'digit' : event.key === 'Enter' ? 'enter' : 'other';
  return {
    key, digit: match ? Number(match[1]) : null,
    alt: Boolean(event.altKey), ctrl: Boolean(event.ctrlKey), meta: Boolean(event.metaKey), shift: Boolean(event.shiftKey),
    composing: Boolean(event.isComposing) || event.keyCode === 229,
  };
}

/**
 * 열린 선택지 카드에 대한 단축키 판정(규격 §3.1). Alt 만(Ctrl·⌘·Shift 없이), 조합 중이 아니고, 카드가 활성일 때만:
 *   Alt+N(1..k) → {action:'toggle', number:N} · Alt+Enter(체크 ≥1) → {action:'send'} · 그 밖 → null(가로채지 않음).
 * @param {{key: string, digit?: number|null, alt?: boolean, ctrl?: boolean, meta?: boolean, shift?: boolean, composing?: boolean}} input
 * @param {null | {count: number, selected: number[], enabled: boolean}} card 방의 open 카드(없으면 null)
 * @returns {null | {action: 'toggle', number: number} | {action: 'send'}}
 */
export function choiceKeyAction(input, card) {
  if (!input || !card || !card.enabled) return null;
  if (!input.alt || input.ctrl || input.meta || input.shift || input.composing) return null;
  if (input.key === 'digit') {
    const n = input.digit;
    return Number.isInteger(n) && n >= 1 && n <= 9 && n <= card.count ? {action: 'toggle', number: n} : null;
  }
  if (input.key === 'enter') return (card.selected?.length ?? 0) > 0 ? {action: 'send'} : null;
  return null;
}
