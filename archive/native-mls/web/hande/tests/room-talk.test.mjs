// 「A 둘레」 대화 글(2026-12-22, #1174) — 실제로 그려진 모양을 본다: 이름줄과 이어 쓴 글, 시각 자리와 전송 상태, 부른 에이전트, 말풍선 안의 칩 · 링크 카드,
// 파일과 불러오지 못한 첨부, 보고서의 제목 · 접힌 한 줄, 서식 글의 표와 목록. 가짜 DOM(_fakes.mjs)에 실제 renderShell 로 그린다.
// 보고서 카드의 판정 · 단추 · 공유는 report-card, 질문과 허락 카드는 agent-choices · agent-approval, 방의 틀은 room-screen 이 본다.
import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { renderShell } from '../ui.js';
import { strings, humanSize } from '../strings.js';
import { installFakeDom } from './_fakes.mjs';

const dom = installFakeDom();
after(() => dom.restore());

const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
const rules = css.slice(css.indexOf('/* ===== 토큰 끝 ===== */')).replace(/\/\*[\s\S]*?\*\//g, '');

const c = strings.chat;
const EMOJI = /\p{Extended_Pictographic}/u;
const AGENTS = [{ name: '하람✴️', words: ['하람', 'haram'] }, { name: '누리✳️', words: ['누리', 'nuri'] }];
const at = (hour, minute, day = 22) => new Date(2026, 11, day, hour, minute).getTime();
const WHO = {
  me: { sender: 'owner-web-1a2b3c', senderName: '', isMe: true, isAgent: false },
  mom: { sender: 'mom-iphone-1a2b3c', senderName: '엄마', isMe: false, isAgent: false },
  dad: { sender: 'dad-iphone-1a2b3c', senderName: '아빠', isMe: false, isAgent: false },
  haram: { sender: 'haram-mac', senderName: '하람✴️', isMe: false, isAgent: true },
};
const say = (key, who, body, more = {}) => ({ key, kind: 'text', seq: 1, ts: at(16, 30), body, ...WHO[who], ...more });
const file = (key, who, more = {}) => ({ ...say(key, who, ''), kind: 'attachment', size: 318_000, image: null, ...more });

/**
 * 방 하나를 새 root 에 그리고 key → 말풍선 li 를 찾는 함수를 준다. 문서에 붙이지 않는다 — 링크 카드는 붙은 말풍선만 릴레이에 묻는다(watchPreview).
 * 그 방에서 부를 수 있는 에이전트는 room.agents 로 넘긴다.
 */
function draw(timeline, room = {}) {
  const root = dom.document.createElement('div');
  renderShell(root, { list: { rooms: [], onSelect() {}, onOpenMenu() {} },
    room: { roomId: 'family', name: '가족', kind: 'person', members: [], joined: true, halted: null, draft: '', timeline, onOpenAttachment() {}, onRetryPreview() {}, onRetrySend() {}, onDiscardSend() {}, ...room } });
  const find = (key) => { const row = root.querySelector(`li.bubble[data-key="${key}"]`); assert.ok(row, `말풍선 ${key}`); return row; };
  find.root = root;
  return find;
}
const one = (node, selector) => { const found = node.querySelectorAll(selector); assert.equal(found.length, 1, `${selector}: ${found.length}개`); return found[0]; };
const none = (node, selector) => assert.equal(node.querySelectorAll(selector).length, 0, selector);
const same = (a, b, message) => assert.ok(a === b, message);   // assert.equal 은 틀렸을 때 노드 전체를 펼치려다 멈춘다
/** 자식들의 첫 클래스(없으면 태그). */
const parts = (node) => node.children.map((child) => child.classList.contains('retry-send') ? 'retry-send' : child.classList.contains('discard-send') ? 'discard-send' : child.className.split(' ')[0] || child.tagName.toLowerCase());
const joined = (find, ...keys) => keys.map((key) => find(key).classList.contains('joined'));

// ---- 이름줄과 이어 쓴 글 ----

test('말풍선 한 줄: 이름줄 → 말풍선과 그 옆의 시각. 내 글에는 이름줄이 없다', () => {
  const find = draw([say('k1', 'mom', '안녕'), say('k2', 'me', '네')]);
  assert.deepEqual(parts(find('k1')), ['who', 'bubble-line']);
  assert.deepEqual(parts(one(find('k1'), '.bubble-line')), ['body', 'foot']);
  assert.equal(one(find('k1'), '.who').textContent, '엄마');
  assert.equal(one(find('k1'), '.bubble-line .foot').textContent, '16:30');
  assert.deepEqual(parts(find('k2')), ['bubble-line']);
  assert.equal(find('k2').dataset.me, 'true');
});

test('이어 쓴 글: 같은 사람이 10분 안에 또 쓰면 붙여 그린다 — 이름은 화면에서만 숨고 남아 있다', () => {
  const find = draw([
    say('k1', 'mom', '하나', { ts: at(16, 0) }),
    say('k2', 'mom', '둘', { ts: at(16, 10) }),            // 딱 10분
    say('k3', 'mom', '셋', { ts: at(16, 21) }),            // 11분
    say('k4', 'dad', '넷', { ts: at(16, 22) }),            // 다른 사람
    say('k5', 'me', '다섯', { ts: at(16, 23) }),
    say('k6', 'me', '여섯', { ts: at(16, 24), sender: 'owner-iphone-1a2b3c' }),   // 내 다른 기기
  ]);
  assert.deepEqual(joined(find, 'k1', 'k2', 'k3', 'k4', 'k5', 'k6'), [false, true, false, false, false, true]);
  assert.equal(one(find('k2'), '.who').textContent, '엄마', '화면 낭독기는 누구 글인지 듣는다');
  assert.match(rules, /\.bubble\.joined \.who \{[^}]*clip-path: inset\(50%\);/);
});

test('이어 쓴 글: 날짜줄 · 안내 줄 · 보고서 · 보내지 못한 글이 끼면 끊긴다', () => {
  const report = '## 정리\n\n- 하나\n- 둘';
  const find = draw([
    say('k1', 'mom', '밤', { ts: at(23, 58, 21) }), say('k2', 'mom', '새벽', { ts: at(0, 1) }),   // 날짜가 바뀜
    { ...say('s1', 'mom', '엄마가 아빠를 초대했어요', { ts: at(0, 2) }), kind: 'system' }, say('k3', 'mom', '안내 뒤', { ts: at(0, 3) }),
    say('k4', 'haram', report, { ts: at(9, 0) }), say('k5', 'haram', '보고서 뒤', { ts: at(9, 1) }), say('k6', 'haram', report, { ts: at(9, 2) }),
    say('k7', 'me', '못 보낸 글', { ts: at(9, 3), state: 'failed' }), say('k8', 'me', '그다음', { ts: at(9, 4) }),
  ]);
  assert.deepEqual(joined(find, 'k2', 'k3', 'k5', 'k6', 'k8'), [false, false, false, false, false]);
});

// ---- 시각 자리와 전송 상태 ----

test('시각 자리: 보내는 중이면 그 말만, 보내지 못했으면 말풍선 아래에 그 말 · 시각 · 다시 보내기 · 삭제', () => {
  const find = draw([say('k1', 'me', '가는 중', { state: 'sending' }), say('k2', 'me', '실패', { state: 'failed' }), say('k3', 'mom', '다시', { replay: true })]);
  assert.equal(one(find('k1'), '.bubble-line .foot').textContent, c.sendState.sending);
  none(find('k1'), '.time');
  assert.deepEqual(parts(find('k2')), ['bubble-line', 'foot', 'retry-send', 'discard-send']);
  none(find('k2'), '.bubble-line .foot');
  assert.equal(one(find('k2'), '.foot').textContent, `${c.sendState.failed} 16:30`, '두 말이 붙지 않는다');
  assert.equal(one(find('k3'), '.foot').textContent, `${c.replay} · 16:30`);
});

test('CSS 전송 상태: 못 읽는 글과 못 보낸 글은 점선, 보내는 중은 속이 빈 말풍선 — 투명도로 흐리지 않는다', () => {
  assert.match(rules, /\.bubble\.kind-undecryptable \.body \{[^}]*color: var\(--disabled-fg\); border: var\(--line-w\) dashed var\(--line-strong\);/);
  assert.match(rules, /\.bubble\[data-me="true"\]\.failed \.body \{[^}]*border: var\(--card-line-w\) dashed var\(--warn\);/);
  assert.match(rules, /\.bubble\[data-me="true"\]\.sending \.body \{ background: transparent;/);
  for (const [, selector, body] of rules.matchAll(/^\s*([^{}\n]*\.bubble[^{}\n]*)\{([^}]*)\}/gm)) assert.doesNotMatch(body, /(?:^|[\s;])opacity:/, selector.trim());
});

// ---- 부른 에이전트 ----

test('부른 에이전트: 여럿이 쓰는 방에서 내 글이 부른 이름에 표지가 붙고, 말풍선 아래에 「…에게」', () => {
  const find = draw([say('k1', 'me', '하람은 순서를 정리하고, 누리야 사다리 찾아 줘. 하람!')], { agents: AGENTS });
  assert.deepEqual(find('k1').querySelectorAll('.mention').map((node) => node.textContent), ['하람', '누리', '하람'], '조사는 표지 밖');
  assert.equal(one(find('k1'), '.body').textContent, '하람은 순서를 정리하고, 누리야 사다리 찾아 줘. 하람!');
  assert.deepEqual(parts(find('k1')), ['bubble-line', 'called']);
  assert.equal(one(find('k1'), '[data-testid=called]').textContent, c.calledTo('하람✴️, 누리✳️'));
});

test('부른 에이전트: 남의 글 · 부르지 않은 글 · 개인방에는 표지가 없다', () => {
  const find = draw([say('k1', 'mom', '하람, 봐 줘'), say('k2', 'me', '하람산에 갔다 왔어')], { agents: AGENTS });
  for (const key of ['k1', 'k2']) { none(find(key), '.mention'); none(find(key), '.called'); }
  const direct = draw([say('k1', 'me', '하람, 봐 줘')], { agents: [] });
  none(direct('k1'), '.mention');
  none(direct('k1'), '.called');
});

test('부른 에이전트: 서식 글에서도 붙고, 링크와 코드 안의 이름에는 붙지 않는다', () => {
  const find = draw([say('k1', 'me', '**하람** 이거 봐 줘\n\n- `하람` 코드\n- https://haram.example.com')], { agents: AGENTS });
  assert.deepEqual(find('k1').querySelectorAll('.mention').map((node) => node.textContent), ['하람']);
  none(find('k1'), 'code .mention');
  none(find('k1'), 'a .mention');
});

test('app.js 가 이 방에서 부를 수 있는 에이전트를 방 화면에 넘긴다', () => {
  assert.match(readFileSync(new URL('../app.js', import.meta.url), 'utf8'), /agents: callableAgents\(S\.roster\)/);
});

// ---- 상자는 한 겹 ----

test('스킬 칩과 링크 카드는 말풍선 안 맨 아래에 들어간다 — 칩은 책 그림과 이름', () => {
  const find = draw([say('k1', 'haram', '확인했습니다.\n\n📘 code-review · tdd'), say('k2', 'mom', '여기 어때 https://x.com/example/status/1234567890')]);
  const body = one(find('k1'), '.body');
  same(body.lastElementChild, one(find('k1'), '.skill-chips'), '칩은 본문의 마지막');
  const chips = body.querySelectorAll('.skill-chip');
  assert.deepEqual(chips.map((chip) => chip.textContent), ['code-review', 'tdd']);
  for (const chip of chips) one(chip, 'svg.ln-book');
  same(one(find('k2'), '.body').lastElementChild, one(find('k2'), '.link-preview'), '카드 자리는 본문의 마지막');
});

// ---- 첨부 ----

test('파일 줄: 종이 그림 · 이름 · 크기 · 내려받기 — 그림 글자(이모지)를 쓰지 않고, 이름이 없으면 「파일」', () => {
  const got = [];
  const find = draw([file('f1', 'dad', { fileName: '짐-목록.xlsx' }), file('f2', 'dad')], { onOpenAttachment: (entry) => { got.push(entry.key); return new Promise(() => {}); } });   // 받는 중에 멈춘다 — 저장까지 가면 10초 타이머가 남는다
  const body = one(find('f1'), '.body.file');
  assert.deepEqual(parts(body), ['icon-box', 'file-texts', 'icon']);
  one(body, '.icon-box svg.ln-doc');
  assert.equal(one(body, '.file-label').textContent, '짐-목록.xlsx');
  assert.equal(one(body, '.meta').textContent, humanSize(318_000));
  assert.equal(EMOJI.test(find('f1').textContent), false);
  one(body, 'button.download').click();
  assert.deepEqual(got, ['f1']);
  assert.equal(one(find('f2'), '.file-label').textContent, c.fileUnnamed);
});

test('PDF 줄: 「열기」 링크 하나가 줄 전체를 맡고(새 탭), 내려받기는 그 위에 남는다', () => {
  const find = draw([file('f1', 'dad', { fileName: '확인서.pdf', pdf: { url: 'blob:x' } }), file('f2', 'dad', { pdf: { url: 'blob:y' } })]);
  const link = one(find('f1'), '.body.file.pdf a.pdf-open');
  assert.deepEqual(['href', 'target', 'rel', 'aria-label'].map((name) => link.getAttribute(name)), ['blob:x', '_blank', 'noopener', c.fileOpenLabel('확인서.pdf')]);
  assert.equal(link.textContent, c.fileOpen);
  one(find('f1'), 'button.download');
  assert.equal(one(find('f2'), '.file-label').textContent, c.pdfUnnamed);
  assert.match(rules, /\.body\.file \.pdf-open::after \{ content: ""; position: absolute; inset: 0;/);
  assert.match(rules, /\.body\.file button \{[^}]*position: relative; z-index: 1; \}/, '내려받기가 링크 밑에 깔리지 않는다');
});

test('불러오지 못한 첨부: 사진인 줄 알면 「사진을 불러오지 못했습니다」와 다시 불러오기만, 아니면 이름과 내려받기가 남는다', () => {
  const again = [];
  const lost = { previewFailed: true };
  const find = draw([
    file('p1', 'mom', { ...lost, dims: { w: 1200, h: 800 } }), file('p2', 'mom', { ...lost, fileName: '바다.HEIC' }),
    file('f1', 'mom', { ...lost, fileName: '확인서.pdf' }), file('f2', 'mom', lost), file('b1', 'mom', { ...lost, previewBusy: true }),
  ], { onRetryPreview: (entry) => again.push(entry.key) });
  for (const key of ['p1', 'p2']) {
    const body = one(find(key), '.body.file.lost-photo');
    assert.deepEqual(parts(body), ['ln', 'file-texts', 'ghost'], '상자 없는 사진 그림 · 글 · 단추 하나');
    one(body, 'svg.ln-photo');
    assert.equal(one(body, '.file-label').textContent, c.photoFailed);
    none(body, '.download');
  }
  assert.deepEqual(['.file-label', '.meta'].map((part) => one(find('f1'), part).textContent), ['확인서.pdf', `${c.previewFailed} · ${humanSize(318_000)}`]);
  assert.deepEqual(['.file-label', '.meta'].map((part) => one(find('f2'), part).textContent), [c.previewFailed, humanSize(318_000)]);
  for (const key of ['f1', 'f2']) one(find(key), '.body.lost-file button.download');
  const retry = one(find('p1'), '[data-testid=retry-preview]');
  assert.equal(retry.textContent, c.previewRetry);
  retry.click();
  assert.deepEqual(again, ['p1']);
  const busy = one(find('b1'), '[data-testid=retry-preview]');
  assert.deepEqual([busy.disabled, busy.textContent], [true, c.previewRetrying]);
});

test('CSS 첨부: 사진은 상자 없이 330(폰 270) · 폰에서 불러오지 못한 파일의 단추는 아랫줄로 내려가 이름이 꺾이지 않는다', () => {
  assert.match(rules, /\.bubble \.body\.media \{ padding: 0; border: 0; background: none; \}/);
  assert.match(rules, /@media not all and \(min-width: 900px\) \{\s*\.bubble \.body\.media \.media-open, \.bubble \.body\.media \.media-placeholder \{ max-width: 270px; \}/);
  assert.match(rules, /\.body\.file\.lost-file \{ flex-wrap: wrap; \}\s*\.lost-file \.file-texts \{ flex: 1 1 calc\(100% - 104px\); \}\s*\.lost-file \.retry-preview \{ order: 1;/);
});

// ---- 보고서 ----

test('보고서의 제목: 제목으로 시작하면 카드 머리로 올라가고 본문에서는 빠진다. 접힌 한 줄은 그 제목과 시각', () => {
  const find = draw([say('r1', 'haram', '# **가계부** 정리\n\n두 가지를 끝냈습니다.\n\n## 남은 일\n\n- 하나')]);
  const row = find('r1'), title = one(row, '.report-head .report-title');
  assert.equal(title.textContent, '가계부 정리');
  assert.equal(title.getAttribute('role'), 'heading');
  one(title, 'strong');
  none(row, '.report-kind');
  const body = one(row, '.report-body');
  assert.ok(!body.textContent.includes('가계부 정리'), '같은 제목을 두 번 읽지 않는다');
  assert.ok(body.textContent.includes('남은 일'), '아래 제목은 본문에');
  assert.equal(one(row, '.report-summary').textContent, '가계부 정리');
  assert.equal(one(row, '.report-time').textContent, '16:30');
});

test('CSS 접힌 보고서: 종이 · 제목 · 시각 · 펼치기 · 공유만 보이고, 공유 말고는 줄 전체가 「펼치기」로 눌린다', () => {
  assert.match(rules, /\.report-head > \.ln, \.report-summary, \.report-time \{ display: none; \}/, '펼친 카드에는 한 줄이 없다');
  assert.match(rules, /\.bubble\.collapsed \.report-head > \.ln, \.bubble\.collapsed \.report-summary, \.bubble\.collapsed \.report-time \{ display: block; \}/);
  assert.match(rules, /\.bubble\.collapsed \.report-title, \.bubble\.collapsed \.report-kind, \.bubble\.collapsed \.report-actions button:not\(\.report-toggle, \.report-share\), \.bubble\.collapsed \.foot \{ display: none; \}/);
  assert.match(rules, /\.bubble\.collapsed \.report-toggle::after \{ content: ""; position: absolute; inset:/);
  assert.match(rules, /\.bubble\.collapsed \.report-share \{ position: relative; z-index: 1;/, '줄을 덮는 「펼치기」보다 위라야 눌린다');
});

test('허락을 묻는 글은 길어도 보고서 카드로 싸지 않는다 — 카드가 두 겹이 된다', () => {
  const body = `## 허락\n\n${Array.from({ length: 14 }, (_, i) => `줄 ${i + 1}`).join('\n')}`;
  const request = { number: 7, title: '파일 옮기기', target: '', content: '', effect: '' };
  const choices = new Map([['a1', { state: 'approval', approval: request, approvalState: 'open', id: 'x', sending: false, disabled: false }]]);
  const row = draw([say('a1', 'haram', body), say('a2', 'haram', body)], { choices });
  assert.deepEqual([row('a1').classList.contains('report'), row('a2').classList.contains('report')], [false, true]);
  none(row('a1'), '.report-card');
});

// ---- 서식 글 ----

test('서식 글의 목록: 번호는 글자로, 글머리표는 점으로 그린다(복사할 글자는 남는다)', () => {
  const find = draw([say('k1', 'haram', '- 하나\n- 둘\n\n1. 먼저\n2. 다음')]);
  assert.deepEqual(find('k1').querySelectorAll('.md-marker').map((node) => [node.textContent, node.classList.contains('num')]), [['•', false], ['•', false], ['1.', true], ['2.', true]]);
  assert.match(rules, /\.body\.md \.md-marker:not\(\.num\) \{[^}]*width: 5px;[^}]*overflow: hidden; text-indent: 1em;/);
  assert.match(rules, /\.body\.md \.md-marker:not\(\.num\)::before \{[^}]*background: currentColor; \}/, '내 말풍선에서도 글자색을 따른다');
});

test('서식 글의 표: 네 칸이 넘으면 칸마다 폭을 지키고 표만 옆으로 밀린다', () => {
  const table = (n) => [`| ${Array.from({ length: n }, (_, i) => `칸${i + 1}`).join(' | ')} |`, `|${'---|'.repeat(n)}`, `| ${Array.from({ length: n }, () => '값').join(' | ')} |`].join('\n');
  const find = draw([say('t4', 'haram', table(4)), say('t5', 'haram', table(5))]);
  const [small, wide] = ['t4', 't5'].map((key) => one(find(key), '.md-table'));
  assert.equal(small.classList.contains('wide'), false);
  assert.ok(wide.classList.contains('wide'));
  assert.match(wide.getAttribute('style'), /--cols: 5\b/);
  assert.match(rules, /\.body\.md \.wide table \{ min-width: calc\(var\(--cols\) \* 116px\); \}/);
});

// ---- 말풍선의 모양 ----

test('CSS 말풍선: 말한 쪽 모서리만 작고, 표나 코드가 들면 시각이 아래로 간다', () => {
  assert.match(rules, /\.bubble \.body \{[^}]*border-radius: var\(--bubble-tail\) var\(--bubble-radius\) var\(--bubble-radius\);/);
  assert.match(rules, /\.bubble\[data-me="true"\] \.body \{[^}]*border-radius: var\(--bubble-radius\) var\(--bubble-radius\) var\(--bubble-tail\); \}/);
  assert.match(rules, /\.bubble-line:has\(\.md-table, \.md-code\),[^{]*\{ flex-direction: column;/);
});

test('CSS 내 말풍선 안의 카드 · 단추 · 포커스 선은 말풍선 글자색을 따른다 — 테마마다 면 색이 달라 고정 색은 묻힌다', () => {
  const inside = '\\.bubble\\[data-me="true"\\] \\.body:not\\(\\.media\\) ';
  assert.match(rules, new RegExp(`${inside}:is\\([^{]*\\.link-card-site, \\.link-card-desc, \\.icon-box, \\.meta, [^{]*button\\) \\{ color: inherit; border-color: currentColor; \\}`));
  assert.match(rules, new RegExp(`${inside}:is\\(\\.link-card, \\.icon-box\\) \\{ background: color-mix\\(in srgb, currentColor 12%, transparent\\); \\}`));
  assert.match(rules, new RegExp(`${inside}:is\\(a, button\\):focus-visible \\{ outline-color: currentColor; \\}`));
});

test('CSS 누르는 크기: 대화 속 단추는 폰 44, PC 는 34 이상', () => {
  const wide = rules.slice(rules.indexOf('.bubble .retry-send, .bubble .discard-send { min-height: 34px; }') - 60);
  assert.match(rules, /\.bubble \.retry-send, \.bubble \.discard-send \{ min-height: var\(--touch\); \}/);
  assert.match(rules, /\.report-actions \.tool \{ min-height: var\(--touch\);/);
  assert.match(rules, /\.report-body summary \{[^}]*min-height: var\(--touch\);/);
  assert.match(rules, /\.body\.file \.retry-preview \{ min-height: var\(--touch\); \}/);
  assert.match(wide, /^[^@]*@media \(min-width: 900px\) \{\s*\.bubble \.retry-send, \.bubble \.discard-send \{ min-height: 34px; \}/);
});
