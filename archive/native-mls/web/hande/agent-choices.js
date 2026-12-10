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
function parseExplicitChoices(lines) {
  let found = null;
  let block = null;   // {items, mode, invalid}
  let prev = null;    // 바로 앞의 비어 있지 않은 줄 {text, fenced}
  let fenced = false;
  const finish = () => {
    if (block && !block.invalid && block.mode && block.items.length <= MAX_ITEMS) found = block;
    block = null;
  };
  for (const line of lines) {
    if (FENCE.test(line)) { fenced = !fenced; finish(); prev = {text: line, fenced: true}; continue; }
    if (fenced) { finish(); if (!BLANK.test(line)) prev = {text: line, fenced: true}; continue; }
    const item = ITEM.exec(line);
    if (item) {
      const number = Number.parseInt(item[1], 10);
      const label = cleanLabel(item[2]);
      if (number === 1) {
        finish();
        block = {items: [{number, label}], mode: prev && !prev.fenced ? headerMode(prev.text) : null, invalid: false};
      } else if (block && number === block.items.at(-1).number + 1) block.items.push({number, label});
      else if (block) { block.invalid = true; finish(); }
      prev = {text: line, fenced: false};
      continue;
    }
    if (BLANK.test(line)) continue;
    if (block && INDENTED.test(line)) continue;   // 이어지는 줄(라벨엔 넣지 않는다)
    finish();
    prev = {text: line, fenced: false};
  }
  finish();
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
 * 타임라인 entries[index] 의 선택지 상태(규격 §9.1 — 시작 시점 전의 글은 옛 §2).
 *   null                                   — 에이전트 텍스트가 아니거나 선택지가 없거나 `closed`(새 질문이 대신함 · 카드 없음)
 *   {state: 'open', choices}               — 아직 답하지 않았다 → 선택 카드. 뒤에 에이전트의 일반 글·내 다른 글·남의 글·첨부가 와도 열려 있다.
 *   {state: 'answered', numbers, labels, choices, by} — 뒤의 내 글 가운데 처음 답 판정에 맞은 글(entries[by])
 *                                          → 한 줄 「✓ N번 선택 — 라벨」 / 「✓ 1, 3번 선택 — 라벨1 · 라벨3」
 *   {state: 'dismissed', choices, by}      — 뒤의 내 글이 「답변 안 함」(entries[by]) → 한 줄 「답변 안 함」
 * 답과 「답변 안 함」 가운데 먼저 온 것이 이긴다.
 * @param {{key:string, kind:string, body:string, isAgent:boolean, isService?:boolean, isMe:boolean, ts?:number}[]} entries app.js R.entries
 * @param {number} index
 * @param {(entry) => boolean} [isMine] 「내 것」 판정 — 기본은 app.js 가 계산해 둔 entry.isMe(같은 사람의 다른 기기 포함)
 */
export function choiceState(entries, index, isMine = (e) => Boolean(e?.isMe)) {
  const entry = entries?.[index];
  // §6.1: 에이전트 글 + 알림 전용 서비스 봇 글(플릿 알림 ok/hold). 명시 블록만 카드라 다른 알림 봇에는 영향 없다.
  if (!isAskerText(entry)) return null;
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

/** 방의 가장 최근 질문 글의 위치(없으면 -1). 열린 질문은 여기에만 생기므로 방당 많아야 하나다(§9.1). */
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

/**
 * 방 목록 「답변 필요」(#870, 규격 §7 · §9.4 — 공유 벡터 `stickyRoomList`): 방의 가장 최근 질문의 카드가 `open` 이면 그 요약.
 * 열린 카드는 방당 최대 1개다. 오너가 답하거나(카드·손으로 친 번호) 「답변 안 함」을 보내거나 새 질문이 오면 null 이 된다.
 *   null                                       — 답할 카드가 없다
 *   {mode, count, number, label}               — 대표 항목 = 첫 권장 번호(recommendedNumbers), 없으면 1번
 * @param {{kind:string, body:string, isAgent:boolean, isService?:boolean, isMe:boolean, ts?:number}[]} entries app.js R.entries
 */
export function roomAnswerNeeded(entries) {
  if (!Array.isArray(entries)) return null;
  const at = latestQuestion(entries);
  if (at < 0) return null;
  const st = choiceState(entries, at);
  if (!st || st.state !== 'open') return null;
  const {items, mode, recommendedNumbers} = st.choices;
  const number = recommendedNumbers?.[0] ?? items[0].number;
  const item = items.find((it) => it.number === number) ?? items[0];
  return {mode, count: items.length, number: item.number, label: item.label};
}

/**
 * 방 목록 「답변 필요」 — 직접 답변(§7.1 · §9.3, 4차-3 결정 4 · #954, 공유 벡터 `stickyRoomListAsk`): 방의 가장 최근 질문 글에
 * 「직접 답변」 줄(§8)이 있고 아직 열려 있으면 `{ask: 첫 질문 한 줄}`, 아니면 null. 열린 카드(§7 `roomAnswerNeeded`)가 앞선다 — 호출 쪽이
 * 카드를 먼저 본다. 내 글(텍스트·첨부 — 「답변 안 함」 포함)이 오거나 새 질문이 오면 null 이 된다. 스킬 줄(#834)은 떼고 본다.
 * @param {{kind:string, body:string, isAgent:boolean, isService?:boolean, isMe:boolean, ts?:number}[]} entries
 * @returns {null | {ask: string}}
 */
export function roomAskNeeded(entries) {
  if (!Array.isArray(entries)) return null;
  const at = latestQuestion(entries);
  if (at < 0) return null;
  const text = askOf(entries[at]);
  return text !== null && askOpen(entries, at) ? {ask: text} : null;
}

/**
 * 방의 열린 「내 차례」 하나(리디자인 4차 1b · #954 조각 ④) — 카드·도크가 함께 쓴다. 새 판정은 없다: 열린 카드(§7 `roomAnswerNeeded`)가
 * 먼저, 없으면 직접 답변(§7.1 `roomAskNeeded`). 둘 다 가장 최근 질문 글에만 생기므로 방당 많아야 하나다(§9.1).
 *   null                                                   — 내 차례가 없다
 *   {kind: 'choice', key, mode, count, number, label}       — 열린 선택 카드(대표 항목 = 첫 권장, 없으면 1번)
 *   {kind: 'ask', key, ask}                                 — 직접 답변 줄(첫 질문 한 줄)
 * `key` 는 그 질문 글의 키다 — 마지막 글이 아닐 수 있다(§9).
 * @param {{key:string, kind:string, body:string, isAgent:boolean, isService?:boolean, isMe:boolean, ts?:number}[]} entries
 */
export function openTurn(entries) {
  if (!Array.isArray(entries)) return null;
  const at = latestQuestion(entries);
  if (at < 0) return null;
  const answer = roomAnswerNeeded(entries);
  if (answer) return {kind: 'choice', key: entries[at].key, ...answer};
  const ask = roomAskNeeded(entries);
  return ask ? {kind: 'ask', key: entries[at].key, ask: ask.ask} : null;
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
