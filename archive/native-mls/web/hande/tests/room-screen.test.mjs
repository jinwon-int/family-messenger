// 「A 둘레」 방 화면의 틀(2026-12-22, #1174) — 실제로 그려진 모양을 본다: 머리와 도구, ⋯ 메뉴, 띠, 입력줄과 그 자리의 안내, 내 마지막 말, 파일 칸.
// 가짜 DOM(_fakes.mjs)에 실제 renderShell 로 그린다. 말풍선 · 보고서 카드 · 활동 줄은 room-talk · report-card · activity-line, 질문 카드는 agent-choices 가 본다.
import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { renderShell } from '../ui.js';
import { strings } from '../strings.js';
import { installFakeDom } from './_fakes.mjs';

const dom = installFakeDom();
after(() => dom.restore());
globalThis.CSS ??= { escape: (text) => text };   // 브라우저의 CSS.escape — 여기서 쓰는 키에는 바꿀 글자가 없다

const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
/** 토큰 구간을 뺀 규칙(주석 없음). */
const rules = css.slice(css.indexOf('/* ===== 토큰 끝 ===== */')).replace(/\/\*[\s\S]*?\*\//g, '');

const c = strings.chat;
const EMOJI = /\p{Extended_Pictographic}/u;
const TS = new Date(2026, 11, 22, 16, 30).getTime();
const MEMBERS = ['owner-web-1a2b3c', 'mom-iphone-1a2b3c', 'dad-iphone-1a2b3c', 'bot-haram'];
const say = (key, body, more = {}) => ({ key, kind: 'text', seq: Number(key.slice(1)), sender: 'mom-iphone-1a2b3c', senderName: '엄마', isMe: false, isAgent: false, ts: TS, body, ...more });
const mine = (key, body, more = {}) => say(key, body, { sender: 'owner-web-1a2b3c', senderName: '', isMe: true, ...more });

function draw(room = {}, { root = null, box = null } = {}) {
  if (!root) { root = dom.document.createElement('div'); dom.document.body.replaceChildren(root); }
  renderShell(root, { list: { rooms: [], onSelect() {}, onOpenMenu() {} }, box,
    room: { roomId: 'family', name: '가족', kind: 'person', members: MEMBERS, joined: true, halted: null, draft: '', timeline: [say('k1', '안녕')], ...room } });
  return root;
}
const one = (node, selector) => { const found = node.querySelectorAll(selector); assert.equal(found.length, 1, `${selector}: ${found.length}개`); return found[0]; };
const texts = (node, selector) => node.querySelectorAll(selector).map((found) => found.textContent);
/** 같은 노드인가 — assert.equal 은 틀렸을 때 노드 전체를 비교 글로 펼치려다 멈춘다. */
const same = (a, b, message) => assert.ok(a === b, message);
const nameOf = (button) => button.getAttribute('aria-label') ?? button.textContent.trim();
/** 그 폭에서 보이는 단추(CSS 가 .wide-only · .narrow-only 를 폭으로 가른다). */
const shown = (node, width) => node.querySelectorAll('button').filter((button) => !button.classList.contains(width === 'pc' ? 'narrow-only' : 'wide-only')).map((button) => button.dataset.testid ?? nameOf(button));

// ---- 머리 ----

test('방 머리: 이름 자리 전체가 「멤버와 초대」를 여는 단추 하나 — 이름과 부제가 그 안에 있고, 읽을 때 붙지 않는다', () => {
  let opened = 0;
  const who = one(draw({ onOpenMembers: () => { opened += 1; } }), '.room-bar h2.titles > button[data-testid="open-members"]');
  assert.equal(one(who, '.room-name').textContent, '가족');
  assert.equal(one(who, '.subtitle').textContent, c.members(4));
  assert.equal(who.textContent, `가족 ${c.members(4)} ${c.membersInvite}`);
  who.click();
  assert.equal(opened, 1);
});

test('방 머리에는 상태 표지가 없고, 에이전트와 둘이 쓰는 방은 이름만 있다(#1240)', () => {
  const bar = (room) => one(draw(room), '.room-bar');
  assert.equal(bar({}).querySelectorAll('.ring').length, 0);
  const agent = bar({ kind: 'agent', name: '하람', members: MEMBERS.slice(0, 2) });
  assert.deepEqual([agent.querySelectorAll('.ring').length, agent.querySelectorAll('.subtitle').length], [0, 0]);
  assert.equal(one(agent, '[data-testid="open-members"]').textContent, `하람 ${c.membersInvite}`);
  assert.equal(one(bar({ kind: 'agent', halted: { reason: 'room_closed' } }), '.subtitle').textContent, '닫힌 방', '닫힌 방과 멈춘 방은 말한다');
});

test('방 머리의 도구: 폰은 뒤로 · 파일 · ⋯, PC 는 파일 · 멤버와 초대 · 알림 — 이름이 있고 그림 글자(이모지)를 쓰지 않는다', () => {
  const bar = one(draw({ muted: false, onOpenBox() {} }), '.room-bar');
  assert.deepEqual(shown(bar, 'phone'), [c.back, 'open-members', 'open-box', 'room-more']);
  assert.deepEqual(shown(bar, 'pc'), ['open-members', 'open-box', 'open-invite', 'room-mute']);
  for (const button of bar.querySelectorAll('button')) {
    assert.ok(nameOf(button), button.className);
    assert.equal(EMOJI.test(button.textContent), false, button.textContent);
    if (button.dataset.testid !== 'open-members') assert.equal(button.querySelectorAll('svg.ln').length, 1, nameOf(button));
  }
});

test('방 머리의 알림 단추: 켜짐과 꺼짐이 그림과 이름으로 함께 바뀌고, 알림을 정할 수 없는 방에는 없다', () => {
  let toggled = 0;
  const on = one(draw({ muted: false, onToggleMute: () => { toggled += 1; } }), '[data-testid="room-mute"]');
  assert.deepEqual([on.getAttribute('aria-pressed'), nameOf(on), on.querySelectorAll('.ln-bell').length], ['false', c.muteButton, 1]);
  on.click();
  assert.equal(toggled, 1);
  const off = one(draw({ muted: true }), '[data-testid="room-mute"]');
  assert.deepEqual([off.getAttribute('aria-pressed'), nameOf(off), off.querySelectorAll('.ln-bell-off').length], ['true', c.unmuteButton, 1]);
  assert.equal(draw({ muted: null }).querySelectorAll('[data-testid="room-mute"]').length, 0);
});

test('폰의 ⋯: PC 머리에 나와 있는 알림과 「멤버와 초대」가 메뉴에 있고, 다시 그린 뒤에도 지금 방의 일을 한다', () => {
  const seen = [];
  const root = draw({ muted: true, onToggleMute: () => seen.push('옛 알림'), onOpenMembers: () => seen.push('옛 멤버') });
  draw({ muted: true, onToggleMute: () => seen.push('알림'), onOpenMembers: () => seen.push('멤버') }, { root });
  for (const [testid, label] of [['menu-mute', c.unmuteButton], ['menu-members', c.membersInvite]]) {
    one(root, '[data-testid="room-more"]').click();
    const sheet = one(root, 'dialog.menu');
    assert.equal(one(sheet, 'h2').textContent, '가족');
    const item = one(sheet, `[data-testid="${testid}"]`);
    assert.equal(item.textContent, label);
    item.click();
    assert.equal(root.querySelectorAll('dialog.menu').length, 0, '고르면 닫힌다');
  }
  assert.deepEqual(seen, ['알림', '멤버']);
  const halted = draw({ muted: null });
  one(halted, '[data-testid="room-more"]').click();
  assert.deepEqual(shown(one(halted, '.menu-items'), 'phone'), ['menu-members']);
});

test('「파일」 단추: 파일 칸이 열려 있는지를 알리고, 칸을 열고 닫아도 포커스가 그 단추에 남는다', () => {
  const root = draw({ onOpenBox() {}, boxOpen: false });
  const button = one(root, '.room-bar [data-testid="open-box"]');
  assert.equal(button.getAttribute('aria-expanded'), 'false');
  button.focus();
  draw({ onOpenBox() {}, boxOpen: true }, { root });
  const fresh = one(root, '.room-bar [data-testid="open-box"]');
  assert.equal(fresh.getAttribute('aria-expanded'), 'true');
  same(dom.document.activeElement, fresh, '머리를 갈아 끼워도 키보드 자리를 잃지 않는다');
  assert.equal(draw({}).querySelectorAll('.room-bar [data-testid="open-box"]').length, 0, '파일 칸이 없으면 단추도 없다');
});

// ---- 띠 ----

test('띠: 연결 끊김 · 안내 · 멈춘 방이 이 순서로, 저마다 느낌표와 글로 — 멈춘 방만 바로 읽어 준다(alert)', () => {
  const root = draw({ offline: true, notice: { text: '예비 서버로 연결됐습니다', tone: 'info' }, halted: { reason: 'removed', removed: true, seq: 412, committer: 'mom-iphone-1a2b3c', at: '16:58' } });
  const strips = root.querySelectorAll('.room-strip');
  assert.deepEqual(strips.map((strip) => [strip.dataset.part, strip.getAttribute('role')]), [['banner', 'status'], ['notice', 'status'], ['gate', 'alert']]);
  for (const strip of strips) { assert.equal(strip.querySelectorAll('svg.ln-alert').length, 1); assert.ok(one(strip, '.strip-text').textContent.trim()); }
  assert.equal(one(strips[0], '.strip-text').textContent, `${strings.closed.offlineTitle} ${strings.closed.offlineBody}`);
});

test('멈춘 방의 띠: 무슨 일인지는 문장으로, 까닭 코드와 번호는 「자세히」를 눌러야 — 처음에는 접혀 있다', () => {
  const strip = one(draw({ halted: { reason: 'removed', removed: true, seq: 412, committer: 'mom-iphone-1a2b3c', at: '16:58', detail: 'hpke' } }), '[data-part="gate"]');
  assert.equal(one(strip, 'strong').textContent, strings.halt.title);
  const details = one(strip, 'details');
  assert.equal(details.open, false);
  assert.equal(one(details, 'summary').textContent, strings.halt.more);
  assert.deepEqual(texts(details, '.codes > div'), ['removed_from_room, seq 412', 'mom-iphone-1a2b3c, 16:58', 'hpke']);
  assert.equal(/seq|removed_from_room/.test(one(strip, 'p').textContent), false, '문장에는 코드를 섞지 않는다');
  assert.equal(one(draw({ joined: false }), '[data-part="gate"]').textContent, c.notJoined, '아직 참여하지 않은 방');
});

// ---- 입력줄과 그 자리 ----

test('방의 상태는 화면의 속성으로 — 입력줄을 무엇으로 바꿀지는 CSS 가 정하고, 다시 그릴 때 함께 바뀐다', () => {
  const states = (room, root = null) => ['halted', 'closed', 'consent', 'locked'].filter((name) => one(draw(room, { root }), '.room-screen').dataset[name] === 'true').join(' ');
  assert.equal(states({}), '');
  assert.equal(states({ joined: false }), 'locked');
  assert.equal(states({ halted: { reason: 'removed', removed: true } }), 'halted locked');
  assert.equal(states({ halted: { reason: 'room_closed' } }), 'halted closed locked');
  assert.equal(states({ consentRequired: true }), 'consent');
  assert.equal(states({ syncing: true }), '', '첫 동기화를 기다리는 방은 입력칸이 잠길 뿐 모양은 그대로');
  const root = draw({ halted: { reason: 'room_closed' } });
  assert.equal(states({}, root), '', '풀리면 속성도 사라진다');
  assert.match(rules, /\.room-screen\[data-locked="true"\] \.composer button \{ display: none; \}/, '멈춘 방: 점선 입력칸만');
  assert.match(rules, /\.room-screen\[data-closed="true"\] \.composer-wrap, \.room-screen\[data-consent="true"\] \.composer-wrap \{ display: none; \}/, '닫힌 방 · 동의 전: 안내가 대신한다');
});

test('닫힌 방과 AI 동의 전: 입력줄 자리에 안내가 오고, 쓰던 글이 든 작성창은 문서에 남는다', () => {
  let opened = 0;
  const closed = draw({ halted: { reason: 'room_closed' }, draft: '쓰던 글' });
  const note = one(closed, '.composer-note');
  assert.deepEqual([note.dataset.part, one(note, 'strong').textContent, one(note, 'p').textContent, note.querySelectorAll('button').length], ['closed', strings.closed.title, strings.closed.body, 0]);
  assert.equal(closed.querySelectorAll('[data-part="gate"]').length, 0, '같은 말을 띠로 또 하지 않는다');
  assert.equal(one(closed, '.composer textarea').value, '쓰던 글');
  const gate = one(draw({ consentRequired: true, onOpenConsent: () => { opened += 1; } }), '.composer-note[data-testid="consent-gate"]');
  assert.equal(one(gate, 'strong').textContent, strings.consent.title);
  one(gate, 'button.primary[data-testid="consent-open"]').click();
  assert.equal(opened, 1);
});

test('입력줄: 붙이기와 보내기는 아이콘이고 이름이 따로 있다 — 보내는 중에는 이름만 바뀌고 단추가 잠긴다', () => {
  const root = draw({});
  const form = one(root, 'form.composer');
  const [attach, send] = ['.attach', '.send'].map((selector) => one(form, selector));
  assert.equal(nameOf(attach), c.attach);
  assert.equal(attach.querySelectorAll('svg.ln-attach').length, 1);
  assert.equal(send.textContent, c.send);
  assert.equal(one(send, '.visually-hidden').textContent, c.send, '글자는 숨겨 두고 화살표만 보인다');
  assert.equal(send.querySelectorAll('svg.ln-send').length, 1);
  draw({ sending: true }, { root });
  same(one(root, 'form.composer'), form, '작성창은 갈아 끼우지 않는다(한글 조합)');
  assert.deepEqual([send.textContent, send.disabled, send.querySelectorAll('svg.ln-send').length], [c.sending, true, 1]);
});

// ---- 내 마지막 말 ----

const scrollTo = (list, top) => { list.scrollTop = top; for (const fn of list.listeners.get('scroll')) fn({ currentTarget: list }); };
/** 대화 다섯 줄, 한 줄 = 100. 내 글은 k2 와 k4. */
function talk(more = {}) {
  const root = draw({ timeline: [say('k1', '저녁에 뭐 먹을까'), mine('k2', '김치찌개 어때요'), say('k3', '좋아'), mine('k4', '7시에 갈게요'), say('k5', '그래'), say('k6', '조심히 와')], ...more });
  const list = one(root, '.timeline');
  Object.assign(list, { offsetTop: 0, scrollHeight: 2000, clientHeight: 300 });
  for (const row of list.querySelectorAll('.bubble')) Object.assign(row, { offsetTop: Number(row.dataset.key.slice(1)) * 100, offsetHeight: 100 });
  scrollTo(list, 0);
  return { root, list, bar: one(root, '.last-sent'), toggle: one(root, '[data-testid="last-sent-toggle"]') };
}

test('내 마지막 말: 내 마지막 글이 위로 다 지나갔을 때만 나온다 — 보이거나 그보다 위를 읽고 있으면 없다', () => {
  const { list, bar, toggle } = talk();
  assert.equal(bar.hidden, true);
  scrollTo(list, 499);
  assert.equal(bar.hidden, true, '아직 한 줄이 보인다');
  scrollTo(list, 500);
  assert.equal(bar.hidden, false);
  assert.deepEqual([one(toggle, '.label').textContent, one(toggle, '.text').textContent, one(toggle, '.replies').textContent], [c.lastSent.label, '7시에 갈게요', c.lastSent.replies(2)]);
  scrollTo(list, 100);
  assert.equal(bar.hidden, true, '위로 거슬러 읽을 때는 가리지 않는다');
  assert.equal(draw({ timeline: [say('k1', '안녕')] }).querySelectorAll('.last-sent').length, 0, '내가 한 말이 없는 방');
});

test('내 마지막 말: 펼치면 최근에 내가 한 말이 한 줄씩, 누르면 그 글이 띠에 가리지 않는 자리로 — 접으면 다시 규칙대로 물러난다', () => {
  const { root, list, bar, toggle } = talk();
  scrollTo(list, 500);
  toggle.click();
  assert.deepEqual([bar.dataset.collapsed, toggle.getAttribute('aria-expanded')], ['false', 'true']);
  assert.deepEqual(texts(bar, '.last-sent-item .text'), ['7시에 갈게요', '김치찌개 어때요']);
  bar.offsetHeight = 166;
  bar.querySelectorAll('[data-testid="last-sent-jump"]')[1].click();
  assert.equal(list.scrollTop, 200 - 166 - 8, '펼친 띠의 높이만큼 비켜 선다');
  assert.ok(one(root, '.bubble[data-key="k2"]').classList.contains('flash'));
  scrollTo(list, 100);
  assert.equal(bar.hidden, false, '펼쳐 둔 동안은 어디를 읽어도 남는다');
  toggle.click();
  assert.deepEqual([bar.dataset.collapsed, bar.hidden], ['true', true]);
});

test('내 마지막 말: 접힌 띠의 높이가 코드와 CSS 에서 같다(44) — 대화 위에 떠서 읽던 줄을 밀지 않는다', () => {
  const ui = readFileSync(new URL('../ui.js', import.meta.url), 'utf8');
  const px = Number(ui.match(/const LAST_SENT_PX = (\d+);/)[1]);
  assert.equal(px, 44);
  assert.match(rules, new RegExp(`\\.last-sent \\.last-sent-head \\{[^}]*min-height: ${px}px;`));
  assert.match(rules, new RegExp(`\\.timeline \\{[^}]*scroll-padding-top: ${px}px;`));
  assert.match(rules, /\.last-sent-slot \{ position: relative; z-index: 1; height: 0; \}/);
});

// ---- 파일 칸 ----

const file = (key, more = {}) => ({ roomId: 'family', key, image: false, fileName: null, size: 0, ts: null, roomName: '가족', senderName: '엄마', entry: { key, seq: 9, kind: 'attachment' }, ...more });
const boxOf = (attachments, more = {}) => ({ open: true, tab: 'attachments', attachments, filebox: { url: 'https://files.example.com/', title: strings.box.tabFilebox }, ...more });

test('파일 칸의 줄: 종류 그림 · 이름 · 「방, 보낸이, 크기」 — 긴 이름은 가운데가 줄고 끝 아홉 글자는 늘 남는다', () => {
  const opened = [];
  const long = '여행-일정표-초안-아주-긴-이름-12월판.xlsx';
  const root = draw({}, { box: boxOf([
    file('k1', { image: true, size: 1_887_437 }), file('k2', { fileName: long, roomName: '하람', senderName: '하람' }), file('k3', { fileName: '짐.txt' }),
  ], { onOpen: (item) => opened.push(item.key), onDownload() {} }) });
  const items = root.querySelectorAll('.pane-box .file-item');
  assert.deepEqual(items.map((item) => one(item, '.file-name').textContent), [strings.box.photo, long, '짐.txt']);
  assert.deepEqual(items.map((item) => one(item, '.tail').textContent), ['', '12월판.xlsx', '']);
  assert.deepEqual(items.map((item) => one(item, '.meta').textContent), ['가족, 엄마, 1.8 MB', '하람', '가족, 엄마'], '방 이름이 곧 보낸이면 한 번만, 모르는 크기는 적지 않는다');
  assert.deepEqual(items.map((item) => item.querySelectorAll('svg.ln-photo').length), [1, 0, 0]);
  items[1].click();
  assert.deepEqual(opened, ['k2']);
  assert.match(rules, /\.file-name \.head \{[^}]*text-overflow: ellipsis; \}\s*\.file-name \.tail \{ flex: none; \}/);
});

test('내려받기: 그림만 있는 단추라 이름에 파일 이름이 들어가고, 받는 동안 잠기며, 실패하면 알리고 풀린다', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  t.mock.method(console, 'error', () => {});
  let fail;
  const root = draw({}, { box: boxOf([file('k1', { fileName: '짐.txt' })], { onDownload: () => new Promise((_, reject) => { fail = reject; }) }) });
  const button = one(root, '.pane-box .download');
  assert.deepEqual([nameOf(button), button.disabled], [c.downloadLabel('짐.txt'), false]);
  button.click();
  assert.deepEqual([nameOf(button), button.disabled], [c.downloading, true]);
  fail(new Error('404'));
  await new Promise((resolve) => setImmediate(resolve));
  assert.deepEqual([nameOf(button), button.disabled], [c.downloadLabel('짐.txt'), false]);
  assert.equal(one(root, '[data-testid="status"]').textContent, c.downloadFailed);
});

test('파일 칸 닫기: 폰은 왼쪽 위의 뒤로, PC 는 오른쪽 위의 ✕ — 닫으면 포커스가 칸을 연 단추로 돌아간다', () => {
  const box = boxOf([file('k1')], { onToggle() {} });
  const root = draw({ onOpenBox() {}, boxOpen: true }, { box });
  const bar = one(root, '.pane-box .appbar');
  assert.deepEqual([shown(bar, 'phone'), shown(bar, 'pc')], [[strings.box.back], ['box-close']]);
  one(root, '[data-testid="box-close"]').focus();
  draw({ onOpenBox() {}, boxOpen: false }, { root, box: { ...box, open: false } });
  assert.equal(one(root, 'main.shell').dataset.box, 'closed');
  same(dom.document.activeElement, one(root, '.room-bar [data-testid="open-box"]'), '칸을 연 단추로');
});

test('파일 칸의 자리: 폰은 화면 전체, 900 부터는 대화 위 오른쪽에 덮고, 1280 부터는 세 번째 열(320)', () => {
  assert.match(css, /--box-width: 320px;/);
  assert.match(rules, /main\.shell\[data-box="open"\] \.pane-list, main\.shell\[data-box="open"\] \.pane-room \{ display: none; \}/);
  assert.match(rules, /@media \(min-width: 900px\) \{[^@]*\.pane-box \{ position: absolute; top: 0; right: 0; bottom: 0; z-index: 3; width: var\(--box-width\);/);
  assert.match(rules, /@media \(min-width: 1280px\) \{\s*\.pane-box \{ position: static; flex: 0 0 var\(--box-width\); \}/);
});

// ---- 폭 ----

test('누르는 크기: 폰의 도구 단추는 44, PC 는 40 — 폭에 따라 하나만 보이는 단추의 경계는 900', () => {
  assert.match(css, /--touch: 44px;/);
  assert.match(rules, /\.appbar \.tool \{ min-height: var\(--touch\); \}\s*\.appbar \.tool\.icon \{ width: var\(--touch\); \}/);
  assert.match(rules, /\.wide-only \{ display: none; \}\s*@media \(min-width: 900px\) \{\s*\.wide-only \{ display: inline-flex; \}\s*\.narrow-only \{ display: none; \}\s*\.appbar \.tool \{ min-height: 40px; \}\s*\.appbar \.tool\.icon \{ width: 40px; \}/);
  assert.match(rules, /button\.tool \{ border: 0;/, '선 자리가 없어야 글자 단추의 폭이 시안과 같다');
});

test('대화 글과 입력줄은 같은 가운데 한 열(760) — 스크롤바 자리만큼 글이 안으로 들어가지 않는다', () => {
  assert.match(css, /--chat-width: 760px;/);
  assert.match(rules, /\.composer-wrap \{ padding: 14px max\(24px, var\(--chat-side\)\) /);
  assert.match(rules, /@supports \(width: 1cqw\) \{\s*\.timeline-wrap \{ container-type: inline-size; \}\s*\.timeline > \* \{ --col: calc\(max\(24px, \(100cqw - var\(--chat-width\)\) \/ 2\) - \(100cqw - 100%\) \/ 2\); \}/);
  assert.match(rules, /\.timeline > \* \{ --col: max\(0px, var\(--chat-side\)\); flex: none; margin-inline: var\(--col\); \}/);
  assert.match(rules, /\.timeline > :first-child \{ margin-top: auto; \}/, '글이 적으면 입력줄 쪽에 붙는다');
});
