// 「A 둘레」 질문과 허락 카드(2026-12-22, #1174) — 실제로 그려진 모양을 본다: 질문 글과 선택지가 카드 한 장에 들고 말풍선에 또 나오지 않는다, 보내는 글은
// 원문 그대로다, 보내는 중 · 쓸 수 없는 방의 잠김, 답한 뒤의 말풍선과 한 줄, 내 답의 「Q301」, 알림의 질문, 입력줄 위 도크.
// 가짜 DOM(_fakes.mjs)에 실제 renderShell 로 그린다. 어느 질문이 열렸는지의 판정은 agent-choices · agent-approval · my-turn 이 본다.
import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { renderShell } from '../ui.js';
import { strings } from '../strings.js';
import { choiceLayout, choiceStatesOf, openTurns, questionAnswer, shownLabel, STALE_MS } from '../agent-choices.js';
import { approvalStatesOf } from '../agent-approval.js';
import { installFakeDom } from './_fakes.mjs';

const dom = installFakeDom();
const proto = Object.getPrototypeOf(dom.document.createElement('div'));
/** 가짜 DOM 에는 배치가 없다. 대화 칸은 0~600 이고, 카드의 자리는 말풍선 key 로 정한다(정하지 않으면 보이는 자리). */
function place(tops) {
  proto.getBoundingClientRect = function () {
    const list = this.classList.contains('timeline'), top = list ? 0 : tops[this.closest('li')?.dataset.key] ?? 0;
    return { top, bottom: top + (list ? 600 : 200) };
  };
}
place({});
after(() => { for (const name of ['getBoundingClientRect', 'scrollIntoView', 'setSelectionRange']) delete proto[name]; dom.restore(); });

const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
const rules = css.slice(css.indexOf('/* ===== 토큰 끝 ===== */')).replace(/\/\*[\s\S]*?\*\//g, '');

const c = strings.choices, a = strings.approval;
const NOW = new Date(2026, 11, 22, 18, 0).getTime();
const DEVICE = 'owner-web-1a2b3c';
const WHO = {
  me: { sender: DEVICE, senderName: '나', isMe: true, isAgent: false },
  phone: { sender: 'owner-iphone-1a2b3c', senderName: '나', isMe: true, isAgent: false },
  haram: { sender: 'haram-mac', senderName: '하람✴️', isMe: false, isAgent: true },
  alert: { sender: 'fleet-bot', senderName: '🔔 서버 알림', isMe: false, isAgent: false, isService: true },
  market: { sender: 'bunjang-bot', senderName: '⚡ 중고 알림', isMe: false, isAgent: false, isService: true },
};
/** seq 301 부터 1분 간격. 마지막 자리에 바꿀 값(ts · seq)을 준다. */
const talk = (...lines) => lines.map(([who, body, more = {}], i) => ({ key: `k${301 + i}`, kind: 'text', seq: 301 + i, ts: NOW - (lines.length - i) * 60_000, body, ...WHO[who], ...more }));

/** app.js choiceStates 와 같은 순서로 만든 카드 상태(판정은 진짜 함수). id 는 방 + 글이라 고른 답의 기억이 방마다 따로다. */
function statesOf(room, entries, { sending = false, disabled = false } = {}) {
  const out = new Map(), turns = openTurns(entries, NOW), id = (key) => `${room} ${key}`;
  const multi = new Set(turns.filter((t) => t.multi).map((t) => t.key));
  for (const [i, st] of choiceStatesOf(entries)) {
    if (!st) continue;
    const e = entries[i];
    out.set(e.key, { ...st, id: id(e.key), sending, disabled, multi: multi.has(e.key), seq: e.seq, elsewhere: st.by === undefined ? false : entries[st.by].sender !== DEVICE });
  }
  for (const [i, st] of approvalStatesOf(entries)) out.set(entries[i].key, { state: 'approval', approval: st.request, approvalState: st.state, allowed: st.allowed, id: id(entries[i].key), sending, disabled });
  for (const t of turns) if (t.kind === 'ask' && !out.has(t.key)) out.set(t.key, { state: 'ask', ask: t.ask, id: id(t.key), disabled, multi: t.multi, seq: t.seq });
  return out;
}

/** 방 하나를 문서에 붙여 그리고(잠긴 카드가 풀리는지 보려면 붙어 있어야 한다) key → 말풍선 li 를 찾는 함수를 준다. apart = 붙이지 않는다(링크 카드가 릴레이에 묻지 않게). */
let rooms = 0;
function draw(t, timeline, { sending, disabled, apart = false, ...room } = {}) {
  const root = dom.document.createElement('div'), roomId = `room-${rooms += 1}`;
  if (!apart) dom.document.body.append(root);
  t.after(() => root.remove());
  const show = (now = { sending, disabled }) => renderShell(root, { list: { rooms: [], onSelect() {}, onOpenMenu() {} },
    room: { roomId, name: '하람✴️', kind: 'agent', members: [], joined: true, halted: null, draft: '', timeline,
      choices: statesOf(roomId, timeline, now), turns: openTurns(timeline, NOW), onOpenAttachment() {}, onRetryPreview() {}, ...room } });
  show();
  const find = (key) => { const row = root.querySelector(`li.bubble[data-key="${key}"]`); assert.ok(row, `말풍선 ${key}`); return row; };
  return Object.assign(find, { root, show });
}
const one = (node, selector) => { const found = node.querySelectorAll(selector); assert.equal(found.length, 1, `${selector}: ${found.length}개`); return found[0]; };
const none = (node, selector) => assert.equal(node.querySelectorAll(selector).length, 0, selector);
const same = (x, y, message) => assert.ok(x === y, message);   // assert.equal 은 틀렸을 때 노드 전체를 펼치려다 멈춘다
const texts = (node, selector) => node.querySelectorAll(selector).map((found) => found.textContent);
const parts = (node) => node.children.map((child) => child.className.split(' ')[0]);
const testid = (node, id) => one(node, `[data-testid=${id}]`);
const settled = () => new Promise((done) => setImmediate(done));

const ONE = '로고 시안 세 개를 만들었습니다. **어느 것으로 할까요?** 나머지는 지웁니다.\n\n**[답변 필요]** 하나만 선택\n1. (권장) 둥근 로고\n2. 네모난 로고\n3. 지금 그대로';
const MANY = '오늘 할 일을 골라 주세요.\n\n**[답변 필요]** 여러 개 선택 가능\n1. (권장) 사진 정리\n2. 가계부 적기\n3. 장보기 목록';
const ASK = '예약을 찾았습니다.\n\n**[직접 답변]** 도착 시각을 알려 주세요.\n\n모르면 저녁으로 적어 둡니다.';
const APPROVAL = '⚠️ 승인 필요 #11: 새 기기를 가족 방에 초대\n대상: 방 가족 · 기기 example-tablet\n내용: 태블릿 한 대를 더합니다\n영향: 이 방의 새 글을 읽을 수 있습니다\n답장: 「승인 11」 또는 「거절 11」 (owner 만)';
const LONG = '# 주간 정리\n\n이번 주에 한 일입니다.\n\n| 일 | 상태 |\n|---|---|\n| 사진 | 끝 |\n';

// ---- 글을 카드 조각으로 나누기(agent-choices.js) ----

test('choiceLayout: 질문 문단 · 그 위의 글 · 선택지에 딸린 글 · 아래 글로 나누고, 질문 문장만 main 이다', () => {
  const layout = choiceLayout(`먼저 알릴 것이 있습니다.\n\n${ONE}\n   배경은 투명합니다.\n\n내일 아침에 바꿉니다.`);
  assert.equal(layout.question, '어느 것으로 할까요?');
  assert.equal(layout.above, '먼저 알릴 것이 있습니다.');
  assert.deepEqual(layout.parts, [{ text: '로고 시안 세 개를 만들었습니다.', main: false }, { text: '**어느 것으로 할까요?**', main: true }, { text: '나머지는 지웁니다.', main: false }]);
  assert.equal(layout.more.get(3), '   배경은 투명합니다.');
  assert.equal(layout.below, '내일 아침에 바꿉니다.');
  assert.ok(!layout.rest.includes('둥근 로고') && layout.rest.includes('먼저 알릴 것') && layout.rest.endsWith('내일 아침에 바꿉니다.'), 'rest = 머리줄과 선택지를 뺀 글');
  assert.ok(layout.plain.includes('1. (권장) 둥근 로고') && !layout.plain.includes('답변 필요'), 'plain = 머리줄만 뺀 글');
});

test('choiceLayout: 머리줄에 같이 적은 질문 · 질문 문장이 없는 글 · 머리줄의 덧붙임도 잃지 않는다. 선택지가 없으면 null', () => {
  const inline = choiceLayout('시안입니다.\n\n**[답변 필요]** 어느 색으로 할까요? (하나만 선택)\n1. 파랑\n2. 초록');
  assert.equal(inline.question, '어느 색으로 할까요?');
  assert.deepEqual([inline.above, inline.parts.filter((part) => part.main).map((part) => part.text)], ['시안입니다.', ['어느 색으로 할까요?']]);
  const quiet = choiceLayout('파일 두 개를 옮겼습니다.\n\n**[답변 필요]** 하나만 선택\n1. 지우기\n2. 두기');
  assert.deepEqual([quiet.question, quiet.above, quiet.parts], [null, '파일 두 개를 옮겼습니다.', []]);
  const noted = choiceLayout('색을 골라 주세요.\n\n**[답변 필요]** 하나만 선택 · 오늘 저녁까지\n1. 파랑\n2. 초록');
  assert.ok(noted.parts.some((part) => !part.main && part.text.includes('오늘 저녁까지')), '종류와 개수가 아닌 덧붙임은 남는다');
  assert.equal(choiceLayout('그냥 글\n1. 하나\n2. 둘'), null);
  assert.equal(choiceLayout(null), null);
});

test('shownLabel: 화면에서만 앞의 「(권장)」을 뺀다 — 뒤에 붙은 말과 다른 괄호는 그대로', () => {
  assert.deepEqual(['(권장) 둥근 로고', '네모난 로고', '로고 (권장)', '(권장)'].map(shownLabel), ['둥근 로고', '네모난 로고', '로고 (권장)', '(내용 없음)']);
});

test('questionAnswer: 번호 붙은 질문 인용만 답으로 읽는다 — 고른 답 · 답변 안 함 · 손으로 쓴 답', () => {
  const quote = '> 하람✴️ #301: [답변 필요] 하나만 선택 · 3개\n\n';
  assert.deepEqual(questionAnswer(`${quote}1. (권장) 둥근 로고`), { seq: 301, body: '1. (권장) 둥근 로고', picks: ['둥근 로고'] });
  assert.deepEqual(questionAnswer(`${quote}1. (권장) 사진 정리\n3. 장보기 목록`).picks, ['사진 정리', '장보기 목록']);
  assert.deepEqual(questionAnswer(`${quote}답변 안 함`).picks, ['답변 안 함']);
  assert.equal(questionAnswer(`${quote}둘 다 별로예요`).picks, null);
  assert.equal(questionAnswer(`${quote}둘 다 별로예요`).body, '둘 다 별로예요');
  assert.equal(questionAnswer('> [직접 답변] 도착 시각을 알려 주세요.\n저녁 7시요'), null, '번호 없는 옛 인용은 글 그대로');
  assert.equal(questionAnswer('> 하람✴️ #301: 시안을 올렸습니다\n\n1. 좋아요'), null, '질문이 아닌 글에 단 답장');
  assert.equal(questionAnswer(quote), null, '인용뿐인 글');
});

test('카드에 담을 글과 답을 읽는 법은 앱과 같다 — 공유 벡터 agent-question-card-vectors.json', () => {
  const vectors = JSON.parse(readFileSync(new URL('../../../tests/fixtures/agent-question-card-vectors.json', import.meta.url), 'utf8'));
  assert.ok(vectors.layout.length >= 32 && vectors.answer.length >= 21);
  for (const v of vectors.layout) {
    const got = choiceLayout(v.text);
    assert.deepEqual(got && { ...got, more: Object.fromEntries(got.more) }, v.expected, v.name);
  }
  for (const v of vectors.answer) assert.deepEqual(questionAnswer(v.text), v.expected, v.name);
});

// ---- 선택 카드 ----

test('질문은 카드 한 장: 말풍선 없이 이름 → 카드 → 시각, 카드는 머리 → 질문 → 선택지 → 단추. 머리줄 글자는 보이지 않는다', (t) => {
  const row = draw(t, talk(['haram', ONE]))('k301');
  assert.deepEqual(parts(row), ['who', 'choices', 'foot']);
  none(row, '.bubble-line');
  const card = one(row, '.turn-card');
  assert.deepEqual(parts(card), ['turn-head', 'turn-body', 'choice-list', 'choice-actions']);
  assert.deepEqual(one(card, '.turn-head').children.map((node) => node.textContent), [c.turn, c.kindOne, 'Q301']);
  assert.deepEqual(texts(card, '.turn-question'), ['어느 것으로 할까요?']);
  assert.deepEqual(texts(card, '.turn-body .md-p'), ['로고 시안 세 개를 만들었습니다.', '나머지는 지웁니다.']);
  assert.ok(!row.textContent.includes('답변 필요'), '머리줄은 카드 머리가 대신한다');
  for (const label of ['둥근 로고', '네모난 로고', '지금 그대로']) assert.equal(row.textContent.split(label).length, 2, `${label}: 한 번만 보인다`);
  assert.equal(card.getAttribute('aria-label'), 'Q301 하나만 선택');
});

test('「(권장)」은 글자가 아니라 알약이고, 보내는 라벨은 원문 그대로다', async (t) => {
  const sent = [];
  const row = draw(t, talk(['haram', ONE]), { onChoose: (...args) => { sent.push(args); return true; } })('k301');
  const [first, second] = row.querySelectorAll('.choice-row');
  assert.equal(one(first, '.choice-label').textContent, '둥근 로고');
  assert.equal(one(first, '.choice-recommended').textContent, c.recommended);
  assert.equal(first.getAttribute('aria-label'), c.row(1, '둥근 로고', true), '화면 낭독기는 권장인지 듣는다');
  none(second, '.choice-recommended');
  first.click();
  testid(row, 'choice-send').click();
  await settled();
  assert.deepEqual(sent, [[[1], ['(권장) 둥근 로고', '네모난 로고', '지금 그대로'], { kind: 'choice', mode: 'one', count: 3, seq: 301, name: '하람✴️', multi: true }]]);
});

test('보내기 단추: 고르기 전에는 꺼진 「고른 뒤 보내기」, 고르면 「이 답 보내기」, 여러 개면 개수', (t) => {
  const single = draw(t, talk(['haram', ONE]))('k301'), send = testid(single, 'choice-send');
  assert.deepEqual([send.textContent, send.disabled], [c.sendIdle, true]);
  const rows = single.querySelectorAll('.choice-row');
  rows[0].click(); rows[1].click();
  assert.deepEqual(rows.map((node) => node.getAttribute('aria-checked')), ['false', 'true', 'false'], '하나만: 바꿔 고른다');
  assert.deepEqual([send.textContent, send.disabled], [c.sendPicked(1), false]);
  const many = draw(t, talk(['haram', MANY]))('k301');
  assert.equal(one(many, '.turn-kind').textContent, c.kindMany);
  many.querySelectorAll('.choice-row').slice(0, 2).forEach((node) => node.click());
  assert.equal(testid(many, 'choice-send').textContent, '2개 보내기');
});

test('보내는 동안: 카드 전체가 잠기고 고른 답은 남는다. 실패하면 고른 채로 풀린다', async (t) => {
  let finish;
  const row = draw(t, talk(['haram', ONE]), { onChoose: () => new Promise((done) => { finish = done; }) })('k301');
  const rows = row.querySelectorAll('.choice-row'), send = testid(row, 'choice-send'), skip = testid(row, 'turn-dismiss');
  rows[1].click(); send.click();
  assert.deepEqual([send.textContent, send.disabled, skip.disabled, ...rows.map((node) => node.disabled)], [c.sending, true, true, true, true, true]);
  assert.equal(rows[1].getAttribute('aria-checked'), 'true');
  assert.equal(one(row, '.turn-card').dataset.sending, 'true');
  finish(false);
  await settled();
  assert.deepEqual([send.textContent, send.disabled, skip.disabled, rows[0].disabled], [c.sendPicked(1), false, false, false]);
  assert.equal(rows[1].getAttribute('aria-checked'), 'true');
});

test('카드가 다시 만들어져도(보내는 중 · 방 상태가 바뀜) 고른 답이 남는다. 다른 방의 카드에는 옮겨 가지 않는다', (t) => {
  const find = draw(t, talk(['haram', ONE])), before = one(find('k301'), '.turn-card');
  find('k301').querySelectorAll('.choice-row')[2].click();
  find.show({ disabled: true });
  assert.ok(one(find('k301'), '.turn-card') !== before, '잠긴 카드로 바뀌었다');
  const picks = (node) => node.querySelectorAll('.choice-row').map((row) => row.getAttribute('aria-checked'));
  assert.deepEqual(picks(find('k301')), ['false', 'false', 'true']);
  assert.deepEqual(picks(draw(t, talk(['haram', ONE]))('k301')), ['false', 'false', 'false']);
});

test('쓸 수 없는 방에서는 질문 · 직접 답변 · 허락 카드의 모든 단추가 꺼진다', (t) => {
  for (const body of [ONE, ASK, APPROVAL]) {
    const buttons = one(draw(t, talk(['haram', body]), { disabled: true })('k301'), '.turn-card').querySelectorAll('button');
    assert.ok(buttons.length >= 2);
    assert.ok(buttons.every((node) => node.disabled), body.slice(0, 20));
  }
});

test('선택지에 딸린 줄과 라벨 속 링크는 그 줄 바로 아래에 둔다 — 단추 안의 링크는 누를 수 없다. 선택지 아래의 글도 카드 안에 남는다', (t) => {
  const body = '숙소를 골라 주세요.\n\n**[답변 필요]** 하나만 선택\n1. [바다 쪽 숙소](https://example.com/sea)\n   바다까지 걸어서 5분입니다.\n2. 산 쪽 숙소\n\n내일까지 정하면 됩니다.';
  const list = one(draw(t, talk(['haram', body]))('k301'), '.choice-list');
  assert.deepEqual(parts(list), ['choice-row', 'turn-body', 'choice-row']);
  none(list, '.choice-row a');
  assert.equal(one(list, '.choice-more a').getAttribute('href'), 'https://example.com/sea');
  assert.ok(one(list, '.choice-more').textContent.includes('바다까지 걸어서 5분입니다.'));
  assert.deepEqual(parts(list.parentNode), ['turn-head', 'turn-body', 'choice-list', 'turn-body', 'choice-actions']);
  assert.equal(list.nextSibling.textContent, '내일까지 정하면 됩니다.');
});

test('머리줄 말고는 글을 잃지 않는다 — 질문 문장이 없어도, 머리줄에 질문을 같이 적어도, 앞뒤로 글이 많아도', (t) => {
  const bodies = [
    ['파일 두 개를 옮겼습니다.\n\n**[답변 필요]** 하나만 선택\n1. 지우기\n2. 두기', '파일 두 개를 옮겼습니다.', '지우기', '두기'],
    ['시안입니다.\n\n**[답변 필요]** 어느 색으로 할까요? (하나만 선택)\n1. 파랑\n2. 초록', '시안입니다.', '어느 색으로 할까요?', '파랑', '초록'],
    ['**[답변 필요]** 하나만 선택 · 오늘 저녁까지\n1. 파랑\n2. 초록', '오늘 저녁까지', '파랑', '초록'],
    ['첫 문단입니다.\n\n- 가\n- 나\n\n무엇부터 할까요?\n\n**[답변 필요]** 여러 개 선택 가능\n1. 하나\n2. 둘\n\n끝 문단입니다.', '첫 문단입니다.', '가', '나', '무엇부터 할까요?', '하나', '둘', '끝 문단입니다.'],
  ];
  for (const [body, ...said] of bodies) {
    const row = draw(t, talk(['haram', body]))('k301');
    none(row, '.bubble-line');
    const shown = one(row, '.turn-card').textContent;
    let from = 0;
    for (const words of said) { const at = shown.indexOf(words, from); assert.ok(at >= 0, `「${words}」이 차례대로 보인다`); from = at + words.length; }
  }
});

test('스킬 칩과 링크 카드도 질문 카드 안 맨 아래와 질문 글 다음에 들어간다', (t) => {
  const card = one(draw(t, talk(['haram', `${ONE}\n\n📘 code-review · tdd`]))('k301'), '.turn-card');
  same(card.lastElementChild, one(card, '.skill-chips'));
  assert.ok(!card.textContent.includes('📘'));
  const offer = '새 매물이 올라왔습니다. https://x.com/example/status/1234567890\n\n**[답변 필요]** 하나만 선택\n1. 저장\n2. 넘기기';
  const seen = one(draw(t, talk(['market', offer]), { apart: true })('k301'), '.turn-card');
  assert.equal(one(seen, '.turn-kind').textContent, c.alertKind);
  assert.deepEqual(parts(seen), ['turn-head', 'turn-body', 'link-preview', 'choice-list', 'choice-actions']);
});

// ---- 직접 답변 카드 ----

test('직접 답변: 글이 모두 카드 안에 있고 질문만 굵다. 「답 쓰기」는 질문을 인용해 입력줄로, 「답변 안 함」은 그 질문을 닫는다', async (t) => {
  proto.setSelectionRange = function (...range) { this.range = range; };
  const asked = [], closed = [];
  const find = draw(t, talk(['haram', ASK]), { onQuote: (question) => { asked.push(question); return '> 인용\n\n'; }, onDismiss: (question) => { closed.push(question); return false; } });
  const row = find('k301'), card = testid(row, 'ask-card');
  assert.deepEqual(parts(row), ['who', 'turn-card', 'foot']);
  assert.deepEqual(one(card, '.turn-head').children.map((node) => node.textContent), [c.turn, c.askKind, 'Q301']);
  assert.deepEqual(texts(card, '.turn-question'), ['도착 시각을 알려 주세요.']);
  assert.deepEqual(texts(card, '.turn-body .md-p'), ['예약을 찾았습니다.', '모르면 저녁으로 적어 둡니다.']);
  testid(card, 'ask-write').click();
  const box = one(find.root, '.composer textarea');
  assert.deepEqual([asked, box.value, box.range], [[{ ask: '도착 시각을 알려 주세요.', seq: 301, name: '하람✴️', multi: true }], '> 인용\n\n', [6, 6]]);
  same(dom.document.activeElement, box, '커서는 입력줄에');
  const skip = testid(card, 'turn-dismiss');
  skip.click();
  assert.deepEqual([skip.disabled, testid(card, 'ask-write').disabled], [true, true]);
  await settled();
  assert.deepEqual([closed[0].kind, closed[0].ask, closed[0].seq, skip.disabled], ['ask', '도착 시각을 알려 주세요.', 301, false], '실패하면 다시 누를 수 있다');
});

// ---- 보고서에 든 질문 ----

test('보고서에 든 질문: 글은 보고서 카드에, 질문과 선택지는 그 아래 질문 카드에 — 서로 겹치지 않고, 접어도 질문은 남는다', (t) => {
  const row = draw(t, talk(['haram', `${LONG}\n${ONE}`]))('k301');
  assert.deepEqual(parts(row), ['who', 'report-card', 'choices', 'foot']);
  const [report, card] = [one(row, '.report-card'), one(row, '.turn-card')];
  assert.ok(report.textContent.includes('이번 주에 한 일입니다.'));
  assert.ok(!card.textContent.includes('이번 주에 한 일입니다.'));
  for (const gone of ['어느 것으로 할까요?', '둥근 로고', '답변 필요']) assert.ok(!one(report, '.report-body').textContent.includes(gone), gone);
  assert.deepEqual(texts(card, '.turn-question'), ['어느 것으로 할까요?']);
  assert.match(rules, /^\.bubble\.collapsed \.report-card \.body, /m, '접으면 보고서 안의 글만 숨는다');
});

test('보고서에 든 직접 답변: 질문 줄은 카드로만 — 보고서에는 나머지 글이 남는다', (t) => {
  const row = draw(t, talk(['haram', `${LONG}\n**[직접 답변]** 다음 주에 뺄 일이 있나요?\n\n고맙습니다.`]))('k301');
  assert.deepEqual(texts(testid(row, 'ask-card'), '.turn-body'), ['다음 주에 뺄 일이 있나요?']);
  const report = one(row, '.report-body').textContent;
  assert.deepEqual([report.includes('뺄 일이'), report.includes('고맙습니다.')], [false, true]);
});

// ---- 답한 뒤 ----

test('답한 뒤: 보통 말풍선으로 돌아가고 시각 다음에 고른 답 한 줄 — 머리줄과 「(권장)」 글자는 없다', (t) => {
  const find = draw(t, talk(['haram', ONE], ['me', '> 하람✴️ #301: [답변 필요] 하나만 선택 · 3개\n\n1. (권장) 둥근 로고']));
  const row = find('k301');
  none(row, '.turn-card');
  assert.deepEqual(parts(row), ['who', 'bubble-line', 'choices-done']);
  const body = one(row, '.bubble-line .body').textContent;
  assert.deepEqual([body.includes('네모난 로고'), body.includes('답변 필요')], [true, false], '무엇 가운데 골랐는지는 남는다');
  assert.equal(testid(row, 'choice-answered').textContent, c.answered([1], ['둥근 로고']));
  none(row, '[data-testid=choice-elsewhere]');
  const report = draw(t, talk(['haram', `${LONG}\n${ONE}`], ['me', '2']))('k301');
  assert.deepEqual(parts(report), ['who', 'report-card', 'foot', 'choices-done'], '보고서도 시각이 먼저다');
  const mine = one(find('k302'), '.body');
  assert.deepEqual([one(mine, '.answer-to').textContent, texts(mine, '.answer-pick')], ['Q301', ['둥근 로고']]);
  assert.equal(mine.textContent, 'Q301둥근 로고', '인용 줄과 번호는 보이지 않는다');
});

test('답한 뒤: 링크가 든 선택지는 글만 보인다 — 결과 줄과 내가 고른 답 모두', (t) => {
  const option = '(권장) [사진 정리](https://example.com/a) **먼저**';
  const find = draw(t, talk(['haram', `무엇을 할까요?\n\n**[답변 필요]** 하나만 선택\n1. ${option}\n2. 나중에`], ['me', `> 하람✴️ #301: [답변 필요] 하나만 선택 · 2개\n\n1. ${option}`]));
  assert.equal(testid(find('k301'), 'choice-answered').textContent, c.answered([1], ['사진 정리 먼저']));
  assert.deepEqual(texts(find('k302'), '.answer-pick'), ['사진 정리 먼저']);
});

test('답한 뒤: 「답변 안 함」 · 내 다른 기기에서 답함 · 손으로 쓴 답', (t) => {
  const quote = '> 하람✴️ #301: [답변 필요] 하나만 선택 · 3개\n\n';
  const closed = draw(t, talk(['haram', ONE], ['phone', `${quote}답변 안 함`]));
  assert.equal(testid(closed('k301'), 'choice-dismissed').textContent, c.dismissed);
  assert.equal(testid(closed('k301'), 'choice-elsewhere').textContent, c.elsewhere);
  assert.deepEqual(texts(closed('k302'), '.answer-pick'), [c.dismiss]);
  const typed = draw(t, talk(['haram', ONE], ['me', `${quote}**둘 다** 별로예요\n\n- 더 크게`]))('k302');
  assert.equal(one(typed, '.answer-to').textContent, 'Q301');
  none(typed, '.answer-pick');
  assert.equal(one(typed, '.body strong').textContent, '둘 다', '손으로 쓴 답의 서식은 그대로');
  assert.ok(!typed.textContent.includes('[답변 필요]'));
});

// ---- 허락 카드 ----

test('허락 요청: 제목과 대상 · 내용 · 영향 세 줄을 늘 보인다. 요청 글은 말풍선에 또 나오지 않는다', (t) => {
  const row = draw(t, talk(['haram', APPROVAL]))('k301'), card = one(row, '.approval-card');
  assert.deepEqual(parts(row), ['who', 'turn-card', 'foot']);
  assert.deepEqual(parts(card), ['turn-head', 'approval-title', 'approval-lines', 'turn-actions']);
  assert.deepEqual(one(card, '.turn-head').children.map((node) => node.textContent), [c.turn, a.kind, '#11']);
  assert.deepEqual(texts(card, '.approval-row'), ['대상 방 가족 · 기기 example-tablet', '내용 태블릿 한 대를 더합니다', '영향 이 방의 새 글을 읽을 수 있습니다']);
  assert.equal(one(card, '.approval-title').textContent, '새 기기를 가족 방에 초대');
  const plain = draw(t, talk(['haram', '⚠️ 승인 필요 #12: 메일 보내기\n답장: 「승인 12」 또는 「거절 12」 (owner 만)']))('k301');
  none(plain, '.approval-lines');
  assert.equal(one(plain, '.approval-title').textContent, '메일 보내기');
});

test('허락 · 거절: 누른 단추만 「보내는 중…」이 되고 둘 다 잠긴다. 실패하면 풀린다', async (t) => {
  const sent = [];
  const row = draw(t, talk(['haram', APPROVAL]), { onApprove: (...args) => { sent.push(args); return Promise.resolve(false); } })('k301');
  const allow = testid(row, 'approval-allow'), deny = testid(row, 'approval-deny');
  for (const [button, other, say, otherSay, allowed] of [[allow, deny, a.allow, a.deny, true], [deny, allow, a.deny, a.allow, false]]) {
    button.click();
    assert.deepEqual([button.textContent, other.textContent, button.disabled, other.disabled], [c.sending, otherSay, true, true]);
    other.click();   // 잠긴 동안은 듣지 않는다
    await settled();
    assert.deepEqual([button.textContent, button.disabled, sent.splice(0)], [say, false, [[11, allowed]]]);
  }
});

test('허락에 답한 뒤: 테두리와 단추가 없는 말풍선. 봇의 처리 글이 오기 전에는 「처리 기다리는 중」이다', (t) => {
  const steps = [
    [['me', '승인 11'], a.sending, 'answered'],
    [['haram', '승인 #11: 허용했습니다.'], a.allowed, 'allowed'],
    [['haram', '승인 #11: 거절했습니다.'], a.denied, 'denied'],
  ];
  for (const [next, line, state] of steps) {
    const row = draw(t, talk(['haram', APPROVAL], next))('k301');
    none(row, '.turn-card'); none(row, '.turn-actions');
    const record = testid(one(row, '.bubble-line'), 'approval-card');
    assert.deepEqual([record.dataset.approval, record.dataset.turn, testid(record, 'approval-status').textContent], [state, 'done', `${line} #11`]);
    assert.equal(texts(record, '.approval-row').length, 3, '무엇을 허락했는지 남는다');
  }
});

test('「승인 11」이라고 답한 내 글: 무엇에 답했는지와 고른 답. 그 요청을 모르면 글 그대로', (t) => {
  const mine = one(draw(t, talk(['haram', APPROVAL], ['me', '승인 11']))('k302'), '.body');
  assert.deepEqual([one(mine, '.answer-to').textContent, texts(mine, '.answer-pick')], ['#11 새 기기를 가족 방에 초대', [a.allow]]);
  const alone = draw(t, talk(['haram', '안녕하세요'], ['me', '승인 11']))('k302');
  none(alone, '.answer-to');
  assert.equal(one(alone, '.body').textContent, '승인 11');
});

// ---- 알림의 질문 ----

test('알림의 질문: 알림 글까지 카드 한 장이고 종류는 「알림 확인」. 답하면 보통 알림 카드로 돌아간다', (t) => {
  const alert = '[거실 서버] #k3m9x2 저장 공간 85%\n사진 폴더가 큽니다.\n\n**[답변 필요]** 하나만 선택\n1. (권장) ok k3m9x2\n2. hold k3m9x2';
  const row = draw(t, talk(['alert', alert]))('k301'), card = one(row, '.turn-card');
  assert.deepEqual(parts(row), ['who', 'choices', 'foot']);
  assert.deepEqual(parts(card), ['turn-head', 'report-card', 'choice-list', 'choice-actions']);
  assert.equal(card.dataset.asker, 'service');
  assert.equal(one(card, '.turn-kind').textContent, c.alertKind);
  assert.equal(one(card, '.report-card .body').textContent, '[거실 서버] #k3m9x2 저장 공간 85%\n사진 폴더가 큽니다.');
  assert.deepEqual(texts(card, '.choice-label'), ['ok k3m9x2', 'hold k3m9x2']);
  const done = draw(t, talk(['alert', alert], ['me', '> 🔔 서버 알림 #301: [답변 필요] 하나만 선택 · 2개\n\n1. (권장) ok k3m9x2']))('k301');
  none(done, '.turn-card');
  assert.equal(done.querySelectorAll('.report-card').length, 1);
});

// ---- 입력줄 위 도크 ----

test('도크: 답할 카드가 화면 밖일 때만 나온다. 글은 목록의 미리보기와 같은 질문이고, 하나뿐이면 번호를 붙이지 않는다', (t) => {
  place({ k301: 700 });
  const find = draw(t, talk(['haram', ONE]));
  const dock = testid(find.root, 'turn-dock');
  assert.equal(dock.hidden, false);
  assert.deepEqual([texts(dock, '.turn-pill'), texts(dock, '.turn-dock-text'), texts(dock, '.turn-dock-jump')], [[c.turn], ['어느 것으로 할까요?'], [c.dockJump]]);
  none(dock, '.turn-dock-mark');
  place({ k301: 300 });
  find.show();
  assert.equal(dock.hidden, true, '카드가 보이면 숨는다');
});

test('도크: 열린 질문이 여럿이면 줄마다 번호, 7일이 지나면 「오래됨」. 보이는 카드의 줄은 숨긴다', (t) => {
  place({ k301: -900, k302: -500, k303: 200 });
  const dock = testid(draw(t, talk(['haram', ONE, { ts: NOW - STALE_MS }], ['haram', ASK], ['haram', MANY])).root, 'turn-dock');
  const rows = dock.querySelectorAll('.turn-dock-row');
  assert.deepEqual(rows.map((row) => row.hidden), [false, false, true]);
  assert.deepEqual(rows.map((row) => texts(row, '.turn-dock-mark span')), [['Q301', c.stale], ['Q302'], ['Q303']]);
  assert.deepEqual(texts(dock, '.turn-dock-text'), ['어느 것으로 할까요?', '도착 시각을 알려 주세요.', '오늘 할 일을 골라 주세요.']);
});

test('도크: 화면 밖 차례는 오래된 것 셋까지만 보이고 나머지는 「외 N건」', (t) => {
  const keys = ['k301', 'k302', 'k303', 'k304', 'k305'];
  place(Object.fromEntries(keys.map((key) => [key, -900])));
  const find = draw(t, talk(...keys.map(() => ['haram', ONE])));
  const dock = testid(find.root, 'turn-dock');
  const shown = () => dock.querySelectorAll('.turn-dock-row').map((row) => !row.hidden);
  const more = testid(dock, 'turn-dock-more');
  assert.deepEqual([shown(), more.hidden, more.textContent], [[true, true, true, false, false], false, c.dockMore(2)]);
  place({ k301: 300, k302: 300, k303: -900, k304: -900, k305: -900 });
  find.show();
  assert.deepEqual([shown(), more.hidden], [[false, false, true, true, true], true]);
});

test('도크의 「질문으로 가기」: 카드를 보이고 첫 선택지 · 답 쓰기 · 허락에 포커스를 둔다', (t) => {
  const moved = [];
  proto.scrollIntoView = function (how) { moved.push([this.closest('li').dataset.key, how.block]); };
  for (const [body, first, line] of [[ONE, '.choice-row', '어느 것으로 할까요?'], [ASK, '.turn-action', '도착 시각을 알려 주세요.'], [APPROVAL, '.approval-allow', '태블릿 한 대를 더합니다']]) {
    place({ k301: 900 });
    const find = draw(t, talk(['haram', body]));
    const dock = testid(find.root, 'turn-dock');
    assert.equal(one(dock, '.turn-dock-text').textContent, line);
    one(dock, '.turn-dock-jump').click();
    assert.deepEqual(moved.splice(0), [['k301', 'center']]);
    same(dom.document.activeElement, find('k301').querySelector(first), line);
  }
});

// ---- 모양 ----

test('CSS 꺼진 카드: 흐리게 하지 않고 점선과 꺼진 글자로 — 고른 답은 그대로 보인다', () => {
  const card = [...rules.matchAll(/^\s*([^{}\n]*\.(?:turn|choice|approval)[\w-]*[^{}\n]*)\{([^}]*)\}/gm)];
  assert.ok(card.length > 30);
  for (const [, selector, body] of card) assert.doesNotMatch(body, /(?:^|[\s;])opacity:/, selector.trim());
  assert.match(rules, /\.turn-card \.turn-action:disabled, [^{]*\.turn-card \.turn-skip:disabled \{ background: transparent; color: var\(--disabled-fg\); border-color: var\(--line-strong\); \}/);
  assert.match(rules, /\nbutton:disabled, [^{]*\{[^}]*border: var\(--line-w\) dashed var\(--line-strong\);/, '점선은 모든 단추의 공통 규칙');
  assert.match(rules, /\.turn-card \.choice-row:disabled:not\(\[aria-checked="true"\]\) \{ color: var\(--disabled-fg\); \}/);
});

test('CSS 고르는 칸: 하나만이면 동그라미, 여러 개면 네모 — 색이 아니라 모양으로도 가른다', () => {
  assert.match(rules, /\.turn-card \.choice-check \{[^}]*width: 22px; height: 22px;[^}]*border-radius: 5px;/);
  assert.match(rules, /\.turn-card\[data-mode="one"\] \.choice-check \{ border-radius: 50%; \}/);
  assert.match(rules, /\.turn-card\[data-mode="one"\] \.choice-row\[aria-checked="true"\] \.choice-check \{ box-shadow: inset 0 0 0 4px var\(--pick-face\); \}/);
  assert.match(rules, /\.turn-card \.choice-row \{[^}]*min-height: 48px;/);
});

test('CSS 도크: 「질문으로 가기」는 폰에서 공통 단추 높이(44)를 줄이지 않는다', () => {
  const at = rules.indexOf('.turn-dock .turn-dock-jump {');
  assert.doesNotMatch(rules.slice(at, rules.indexOf('}', at)), /min-height/);
  assert.match(rules, /@media \(min-width: 900px\) \{\s*\.turn-dock > \.turn-pill \{ margin-top: 8px; \}\s*\.turn-dock \.turn-dock-jump \{ min-height: 40px; \}/);
});

test('질문이 든 보고서는 접힌 채로 오고 질문 카드는 그 아래에 그대로 — 알림의 질문은 글이 곧 질문이라 답할 때까지 펼쳐 둔다(오너 2026-12-24)', (t) => {
  const report = ['haram', `## 정리 결과\n\n세 가지를 끝냈습니다.\n\n이어서 할까요?\n\n[답변 필요] 하나만 선택\n1. 네\n2. 아니요`];
  const row = draw(t, talk(report))('k301');
  assert.ok(row.classList.contains('collapsed'));
  assert.equal(row.querySelectorAll('.turn-card').length, 1);
  assert.equal(row.querySelectorAll('.report-card .turn-card').length, 0, '질문 카드는 접히는 보고서 밖에 있다');
  const alert = ['alert', '[거실 서버] #a1b2c3 디스크 92%\n일주일 안에 가득 찹니다.\n\n[답변 필요] 하나만 선택\n1. ok a1b2c3\n2. hold a1b2c3'];
  assert.ok(!draw(t, talk(alert))('k301').classList.contains('collapsed'));
  const done = draw(t, talk(alert, ['me', '답변 안 함']).map((entry) => ({ ...entry, key: `done-${entry.key}` })))('done-k301');
  assert.ok(done.classList.contains('collapsed'), '질문이 끝난 알림은 접힌다');
});
