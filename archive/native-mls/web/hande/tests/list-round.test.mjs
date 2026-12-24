// 「A 둘레」 목록(2026-12-22, #1174) — 실제로 그려진 모양을 본다: 둘레 표지, 머리와 도구 단추, 내 차례 줄, 순서 바꾸기, 카드, 빈 목록, 방을 고르지 않은 PC.
// 가짜 DOM(_fakes.mjs)에 실제 renderShell 로 그린다. 크기 · 색은 CSS 시험(theme-parts · day-list-position · theme-tokens)이 본다.
import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { renderShell } from '../ui.js';
import { bigRing, LINE_ICON_IDS, lineIcon, lineIconSpec, ringMark, ringPoints, RING_MARKS, RING_MAX } from '../icons.js';
import { strings } from '../strings.js';
import { installFakeDom } from './_fakes.mjs';

const dom = installFakeDom();
after(() => dom.restore());

const NOW = new Date(2026, 11, 22, 17, 11).getTime();
const EMOJI = /\p{Extended_Pictographic}/u;

function draw(list = {}, { root = dom.document.createElement('div'), room = null } = {}) {
  renderShell(root, { list: { rooms: [], onSelect() {}, onOpenMenu() {}, ...list }, room });
  return root;
}
const row = (roomId, more = {}) => ({ roomId, name: roomId, state: 'joined', kind: 'person', seats: ['p', 'p'], preview: '글', time: '방금', ...more });
const ask = (text, total = 1) => ({ kind: 'ask', ask: text, question: text, total });
const one = (root, selector) => { const found = root.querySelectorAll(selector); assert.equal(found.length, 1, `${selector}: ${found.length}개`); return found[0]; };
const item = (root, roomId) => one(root, `[data-testid="room-item"][data-room-id="${roomId}"]`);
const ringOf = (node) => one(node, 'svg.ring');

// ---- 둘레 표지 ----

test('둘레의 자리: 첫 자리(나)는 맨 아래, 나머지는 같은 간격으로 고리 위에', () => {
  assert.deepEqual(ringPoints(1), [{ x: 22, y: 36 }]);
  assert.deepEqual(ringPoints(2), [{ x: 22, y: 36 }, { x: 22, y: 8 }], '둘이면 마주 앉는다');
  for (const n of [3, 4, 5]) {
    const points = ringPoints(n);
    assert.equal(points.length, n);
    assert.deepEqual(points[0], { x: 22, y: 36 });
    for (const { x, y } of points) assert.ok(Math.abs(Math.hypot(x - 22, y - 22) - 14) < 0.02, `${n}: ${x},${y}`);
    assert.equal(new Set(points.map(({ x, y }) => `${x},${y}`)).size, n, '겹치는 자리가 없다');
  }
});

test('표지: 사람은 점 하나, 에이전트는 ●와 ◆를 둘 다 두고 CSS 가 하나만 보인다 — 모두 도형이고 글자가 아니다', () => {
  const svg = ringMark({ seats: ['p', 'a', 'p'] });
  assert.equal(svg.querySelectorAll('.ring-seat.person').length, 2);
  assert.equal(svg.querySelectorAll('.ring-seat.agent.seat-circle').length, 1);
  assert.equal(svg.querySelectorAll('.ring-seat.agent.seat-diamond').length, 1);
  assert.equal(svg.textContent, '', '점이 글자로 붙으면(객체가 문자열이 되면) 화면에 보이지 않는다');
  assert.equal(svg.getAttribute('aria-hidden'), 'true', '장식 — 이름과 상태는 곁의 글자가 말한다');
  assert.equal(svg.getAttribute('data-seats'), 'pap');
  const seatNodes = svg.children.filter((node) => node.classList.contains('ring-seat'));
  assert.equal(seatNodes.length, 4, '점은 모두 svg 바로 아래에 있다');
});

test('불씨: 에이전트와 둘이 쓰는 방은 상태 그림 하나만 크게, 사람들이 있는 방은 점을 두고 가운데에 작게', () => {
  assert.deepEqual(RING_MARKS, ['answer', 'work', 'unread', 'wait', 'read']);
  const shapes = new Set();
  for (const mark of RING_MARKS) {
    const svg = ringMark({ kind: 'agent', seats: ['p', 'a'], mark });
    assert.equal(svg.getAttribute('data-mark'), mark);
    const drawing = one(svg, '.mark');
    assert.ok(drawing.classList.contains(`mark-${mark}`) && !drawing.classList.contains('mark-small'), mark);
    assert.equal(svg.querySelectorAll('.ring-seat').length + svg.querySelectorAll('.ring-line').length, 0, `${mark}: 점과 고리는 없다`);
    assert.equal(svg.querySelectorAll('.ring-turn').length, mark === 'answer' ? 1 : 0, '원의 바탕을 칠하는 것은 답변 필요뿐이다');
    shapes.add(drawing.children.map((path) => path.getAttribute('d')).join('|'));
  }
  assert.equal(shapes.size, RING_MARKS.length, '색이 없어도 모양으로 갈린다');
  assert.equal(ringMark({ kind: 'agent' }).getAttribute('data-mark'), 'read', '상태를 보이지 않는 곳은 읽은 모습');
  for (const mark of ['work', 'unread', 'wait']) {
    const svg = ringMark({ seats: ['p', 'p', 'a'], mark });
    assert.equal(svg.getAttribute('data-seats'), 'ppa', mark);
    assert.ok(one(svg, '.mark').classList.contains('mark-small'), mark);
  }
  assert.equal(ringMark({ seats: ['p', 'p', 'a'], mark: 'read' }).querySelectorAll('.mark').length, 0, '다 읽은 방은 점만');
  const turn = ringMark({ seats: ['p', 'p', 'a'], mark: 'answer' });
  assert.equal(turn.querySelectorAll('.ring-seat').length, 0, '답변 필요는 어느 방이든 같은 그림이다');
  assert.equal(turn.querySelectorAll('.ring-turn').length, 1);
});

test('초대 대기는 점 없음 · 멈춘 방과 닫힌 방에는 그림이 없다(에이전트 방이어도) · 알림만 오는 방은 종', () => {
  const pending = ringMark({ seats: ['p', 'a'], mark: 'unread', state: 'pending' });
  assert.equal(pending.querySelectorAll('.ring-seat').length + pending.querySelectorAll('.mark').length, 0);
  for (const kind of ['person', 'agent']) {
    const out = ringMark({ kind, seats: ['p', 'a'], mark: 'answer', state: 'out' });
    assert.equal(out.querySelectorAll('.mark').length + out.querySelectorAll('.ring-turn').length, 0, kind);
    assert.equal(out.querySelectorAll('.ring-seat.person').length, 1, '누가 있던 방인지는 그대로 보인다(속이 빈 점)');
  }
  const service = ringMark({ kind: 'service', seats: ['p', 'a'], mark: 'unread' });
  assert.equal(service.querySelectorAll('.ring-bell').length, 1);
  assert.equal(service.querySelectorAll('.ring-seat').length + service.querySelectorAll('.ring-line').length + service.querySelectorAll('.mark').length, 0);
  assert.equal(ringMark({ seats: Array(9).fill('p') }).querySelectorAll('.ring-seat').length, RING_MAX, '많아도 다섯');
});

test('알림만 오는 방의 종은 새 글이나 답할 것이 있을 때만 불색이다(#1244)', () => {
  const lit = (options) => ringMark({ kind: 'service', ...options }).querySelectorAll('.ring-bell.lit').length === 1;
  for (const mark of ['answer', 'unread']) assert.equal(lit({ mark }), true, mark);
  for (const mark of ['work', 'wait', 'read', null]) assert.equal(lit({ mark }), false, String(mark));
  for (const state of ['pending', 'out']) assert.equal(lit({ mark: 'unread', state }), false, state);
  assert.match(readFileSync(new URL('../styles.css', import.meta.url), 'utf8'), /\.ring-bell\.lit \{ stroke: var\(--flame\); \}/);
});

test('큰 둘레 그림: 220 은 여섯 자리와 불, 작게 그릴 때(빈 목록)는 둘레 여백을 잘라 고리를 크게 보인다', () => {
  const big = bigRing();
  assert.equal(big.getAttribute('viewBox'), '0 0 220 220');
  assert.equal(big.querySelectorAll('.ring-seat.person').length, 4);
  assert.equal(big.querySelectorAll('.ring-seat.seat-circle').length, 2);
  assert.equal(big.querySelectorAll('.ring-fire').length, 1);
  assert.equal(big.textContent, '');
  const small = bigRing({ seats: ['p'], lit: false, dashed: true, size: 132 });
  assert.equal(small.getAttribute('viewBox'), '10 10 200 200');
  assert.ok(small.classList.contains('dashed'));
  assert.equal(small.querySelectorAll('.ring-seat').length, 1);
  assert.equal(small.querySelectorAll('.ring-fire').length, 0);
});

test('선 아이콘 한 벌: 24 격자 · 장식 · 색 없음(currentColor 는 CSS), 모르는 이름은 던진다', () => {
  assert.deepEqual([...LINE_ICON_IDS], ['order', 'bell', 'bell-off', 'files', 'menu', 'close', 'alert', 'next', 'up', 'down', 'grip',
    'back', 'more', 'members', 'attach', 'send', 'photo', 'doc', 'download', 'book', 'copy', 'share', 'link', 'join', 'plus', 'sync']);
  for (const id of LINE_ICON_IDS) {
    const svg = lineIcon(id, { size: 18 });
    assert.ok(svg.classList.contains('ln') && svg.classList.contains(`ln-${id}`), id);
    assert.equal(svg.getAttribute('viewBox'), '0 0 24 24');
    assert.equal(svg.getAttribute('width'), '18');
    assert.equal(svg.getAttribute('aria-hidden'), 'true');
    assert.equal(svg.children.length, lineIconSpec(id).paths.length);
    assert.ok(svg.children.length >= 1);
    for (const node of [svg, ...svg.children]) for (const name of ['fill', 'stroke', 'style']) assert.equal(node.getAttribute(name), null, `${id}: ${name}`);
  }
  for (const id of ['gear', '', 'toString']) assert.throws(() => lineIcon(id), /unknown line icon/, id);
});

// ---- 방 줄 ----

test('방 줄: 표지의 그림과 오른쪽 상태 글자는 늘 같은 상태다', () => {
  const root = draw({ rooms: [
    row('ask', { kind: 'agent', seats: ['p', 'a'], answer: ask('어느 쪽으로 할까요?', 2) }),
    row('new', { seats: ['p', 'p', 'a'], unread: true, time: '09:12' }),
    row('busy', { kind: 'agent', seats: ['p', 'a'], unread: true, working: '⏳ Working — 10s | Bash: ls' }),
    row('wait', { kind: 'agent', seats: ['p', 'a'], working: '⏳ 대기 중 · PR #1 CI' }),
    row('quiet', {}),
    row('pend', { state: 'pending', preview: strings.rooms.pendingPreview, unread: true }),
    row('halt', { state: 'halted', unread: true, answer: ask('?') }),
    row('bell', { kind: 'service', unread: true }),
  ] });
  const seen = Object.fromEntries(root.querySelectorAll('[data-testid="room-item"]').map((node) => {
    const ring = ringOf(node);
    return [node.dataset.roomId, [ring.getAttribute('data-seats'), ring.getAttribute('data-mark'), node.querySelector('[data-testid="room-status"]')?.dataset.status]];
  }));
  assert.deepEqual(seen, {
    ask: [null, 'answer', 'answer'], new: ['ppa', 'unread', 'unread'],
    busy: [null, 'work', 'working'], wait: [null, 'wait', 'waiting'], quiet: ['pp', 'read', 'time'],
    pend: [null, null, 'state'], halt: ['pp', null, 'state'], bell: [null, null, 'unread'],
  });
  assert.equal(item(root, 'ask').querySelector('.answer-pill').textContent, '답변 필요 2');
  assert.equal(item(root, 'ask').querySelector('.preview').textContent, '어느 쪽으로 할까요?', '설명이 아니라 질문 글');
  assert.equal(item(root, 'new').querySelector('[data-testid="room-status"]').textContent, '새 글09:12');
  assert.match(item(root, 'busy').textContent, new RegExp(strings.rooms.unreadLabel), '작업 중이 앞서도 새 글은 화면 읽기에 알린다');
  for (const node of root.querySelectorAll('[data-testid="room-item"]')) assert.doesNotMatch(node.textContent, EMOJI, node.dataset.roomId);
});

test('방의 종류는 표지가 아니라 숨긴 글로도 있다 · 명단을 모르는 방도 그려진다 · 알림 끔은 종 아이콘과 글', () => {
  const root = draw({ rooms: [row('a', { kind: 'agent', seats: undefined }), row('s', { kind: 'service' }), row('m', { muted: true })] });
  assert.match(item(root, 'a').textContent, /^에이전트 방/);
  assert.match(item(root, 's').textContent, /^알림만 오는 방/);
  assert.equal(ringOf(item(root, 'a')).querySelectorAll('.mark').length, 1, '에이전트 방은 명단을 받기 전에도 상태 그림을 그린다');
  const halted = draw({ rooms: [row('a', { kind: 'agent', seats: undefined, state: 'halted' })] });
  assert.equal(ringOf(item(halted, 'a')).getAttribute('data-seats'), 'pa', '명단을 받기 전의 에이전트 방 = 나와 에이전트');
  const muted = one(item(root, 'm'), '[data-testid="room-muted"]');
  assert.equal(muted.textContent, strings.rooms.mutedLabel);
  assert.equal(muted.querySelectorAll('svg.ln-bell-off').length, 1);
});

// ---- 머리 ----

test('머리: 순서 바꾸기 · 알림함 · 파일 · 메뉴 순서, 모두 선 아이콘과 이름이 있고 이모지가 없다', () => {
  const root = draw({ rooms: [row('a'), row('b')], onOpenBox() {}, onOpenNotify() {}, onMoveRoom() {}, onToggleOrderEdit() {} });
  const tools = one(root, '.pane-list > .appbar .tools').children;
  assert.deepEqual(tools.map((node) => node.dataset.testid), ['order-toggle', 'open-notify', 'open-box', 'open-menu']);
  for (const node of tools) {
    assert.ok(node.getAttribute('aria-label'), node.dataset.testid);
    assert.equal(node.querySelectorAll('svg.ln').length, 1, node.dataset.testid);
    assert.equal(node.textContent, '', node.dataset.testid);
  }
  // 방이 하나뿐이면 바꿀 순서가 없다.
  assert.equal(draw({ rooms: [row('a')], onMoveRoom() {}, onToggleOrderEdit() {} }).querySelectorAll('[data-testid="order-toggle"]').length, 0);
});

test('알림함 단추: 받은 것이 있으면 점 하나, 수는 이름에만', () => {
  const bell = (list) => one(draw({ onOpenNotify() {}, ...list }), '[data-testid="open-notify"]');
  const quiet = bell({});
  assert.equal(quiet.getAttribute('aria-label'), '알림함');
  assert.equal(quiet.querySelectorAll('.bell-badge').length, 0);
  const busy = bell({ invites: [{ room: 'book' }], notes: [{ key: 'n', text: '초대했습니다' }] });
  assert.equal(busy.getAttribute('aria-label'), '알림함, 2건');
  assert.equal(busy.querySelectorAll('.bell-badge').length, 1);
  assert.equal(busy.textContent, '', '점에는 숫자가 없다');
});

test('동기화 줄: 머리에 하나, office 용으로 목록 맨 아래에 하나 — 같은 글이고, 바뀌어도 칸은 그대로 두고 그 줄만 바꾼다', () => {
  const root = draw({ rooms: [row('a')], sync: { lastSyncAt: NOW }, deviceLabel: 'owner-web-1a2b3c' });
  const pane = one(root, '.pane-list');
  const lines = () => [one(root, '.sync-line'), one(root, '.sync-foot')].map((node) => [node.textContent, node.getAttribute('role'), node.classList.contains('danger')]);
  assert.deepEqual(lines(), [[strings.sync.synced(NOW), 'status', false], [strings.sync.synced(NOW), 'status', false]]);
  draw({ rooms: [row('a')], sync: { offlineSince: NOW }, deviceLabel: 'owner-web-1a2b3c' }, { root });
  assert.deepEqual(lines(), [[strings.sync.offline(NOW), 'status', true], [strings.sync.offline(NOW), 'status', true]]);
  assert.equal(one(root, '.pane-list'), pane, '스크롤과 포커스가 있는 칸을 갈아 끼우지 않는다');
  const label = one(root, '[data-testid="device-label"]');
  assert.equal(label.textContent, 'owner-web-1a2b3c');
  assert.ok(label.parentNode.classList.contains('visually-hidden'), '기기 ID 는 화면이 아니라 화면 읽기와 시험이 읽는다');
});

// ---- 내 차례 줄 ----

test('내 차례 줄: 답을 기다리는 방마다 한 줄, 목록 순서 그대로, 누르면 그 방으로 — 목록의 방 순서는 건드리지 않는다', () => {
  const opened = [];
  const rooms = [row('가람', {}), row('하람', { answer: ask('?') }), row('나래', { unread: true }), row('누리', { answer: { kind: 'approval', number: 3, label: '', total: 1 } })];
  const root = draw({ rooms, onSelect: (id) => opened.push(id) });
  const nav = one(root, '[data-testid="turn-rooms"]');
  assert.equal(nav.getAttribute('aria-label'), strings.rooms.turnTitle);
  const lines = nav.querySelectorAll('.turn-room');
  assert.deepEqual(lines.map((node) => node.dataset.roomId), ['하람', '누리']);
  assert.equal(lines[0].querySelector('.turn-pill').textContent, '내 차례');
  assert.equal(lines[0].querySelector('.turn-text').textContent, '하람이 답을 기다립니다');
  assert.equal(lines[1].querySelector('.turn-text').textContent, '누리가 답을 기다립니다');
  lines[1].click();
  assert.deepEqual(opened, ['누리']);
  assert.deepEqual(root.querySelectorAll('ul.rooms > li').map((node) => node.dataset.key), rooms.map((room) => room.roomId));
  // 답하면 그 줄만 빠지고, 다 답하면 묶음이 없다.
  draw({ rooms: [rooms[0], row('하람'), rooms[2], rooms[3]] }, { root });
  assert.deepEqual(root.querySelectorAll('.turn-room').map((node) => node.dataset.roomId), ['누리']);
  draw({ rooms: [rooms[0], row('하람'), rooms[2], row('누리')] }, { root });
  assert.equal(root.querySelectorAll('[data-testid="turn-rooms"]').length, 0);
});

test('아래 한 줄: 「작업 중」 「대기 중」이면 하는 일도 마지막 글도 그 글자와 같은 색(#1242, #1248)', () => {
  const line = (more) => { const texts = one(draw({ rooms: [row('a', { kind: 'agent', preview: '마지막 글', ...more })] }), '[data-testid="room-item"]').querySelectorAll('.preview'); assert.equal(texts.length, 1); return [texts[0].textContent, texts[0].classList.contains('doing')]; };
  assert.deepEqual(line({ working: '⏳ Working — 10s | Bash: ls' }), ['Bash: ls', true]);
  assert.deepEqual(line({ working: '⏳ 대기 중 · PR #1 CI', unread: true }), ['PR #1 CI', true]);
  assert.deepEqual(line({ working: '⏳ Working — 10s' }), ['마지막 글', true]);
  assert.deepEqual(line({ working: '⏳ 대기 중' }), ['마지막 글', true]);
  assert.deepEqual(line({ working: '⏳ 대기 중', unread: true }), ['마지막 글', false], '이름 줄 끝이 「새 글」이다');
  assert.deepEqual(line({ lastAgent: true, lastAt: Date.now(), unread: true }), ['마지막 글', true], '말하는 중에도 「작업 중」이다(#1233)');
  assert.deepEqual(line({ unread: true }), ['마지막 글', false]);
  assert.deepEqual(line({}), ['마지막 글', false]);
  assert.equal(line({ working: '⏳ Working — 10s | Bash: ls', answer: ask('?') })[1], false, '답변 필요가 먼저다');
  assert.equal(line({ working: '⏳ Working — 10s | Bash: ls', state: 'halted' })[1], false);
});

// ---- 순서 바꾸기 ----

test('순서 바꾸기: 손잡이 · 표지 · 이름과 위아래 단추만 남고, 내 차례 줄과 상태는 없다', () => {
  const moved = [];
  const toggled = [];
  const root = draw({
    rooms: [row('a', { answer: ask('?') }), row('b', { unread: true }), row('c')], orderEditing: true,
    onMoveRoom: (...args) => moved.push(args), onToggleOrderEdit: () => toggled.push(true),
  });
  assert.equal(root.querySelectorAll('[data-testid="turn-rooms"]').length, 0);
  assert.equal(root.querySelectorAll('ul.rooms .mark').length, 0, '곁에 상태 글자가 없으므로 그림으로도 보이지 않는다');
  assert.equal(root.querySelectorAll('[data-testid="room-status"]').length + root.querySelectorAll('.preview').length, 0);
  const items = root.querySelectorAll('ul.rooms > li.reorderable');
  assert.equal(items.length, 3);
  for (const li of items) {
    const box = one(li, '[data-testid="room-item"]');
    assert.equal(box.tagName, 'DIV', '바꾸는 동안에는 눌러도 방이 열리지 않는다');
    assert.equal(box.querySelectorAll('svg.ln-grip').length, 1);
    assert.equal(ringOf(box).getAttribute('width'), '36');
  }
  const button = (li, way) => one(li, `.order-${way}`);
  assert.deepEqual(items.map((li) => [button(li, 'up').disabled, button(li, 'down').disabled]), [[true, false], [false, false], [false, true]], '끝에 닿은 단추는 꺼진다');
  assert.equal(button(items[1], 'up').getAttribute('aria-label'), strings.rooms.moveUp('b'));
  button(items[1], 'up').click();
  button(items[1], 'down').click();
  assert.deepEqual(moved, [['b', 0, 'up'], ['b', 2, 'down']]);
  const done = one(root, '[data-testid="order-toggle"]');
  assert.deepEqual([done.textContent, done.getAttribute('aria-label'), done.getAttribute('aria-pressed')], ['완료', '순서 바꾸기 완료', 'true']);
  done.click();
  assert.deepEqual(toggled, [true]);
});

// ---- 카드 ----

test('새 기기와 초대: 같은 모양의 카드(제목 · 한 줄 · 단추 둘), 실패한 초대만 느낌표 — 새 기기가 초대보다 위', () => {
  const root = draw({
    candidates: [{ deviceId: 'owner-android-7b8c9d', actor: 'owner', fingerprint: 'ab'.repeat(32), createdAt: NOW, expiresAt: NOW + 600_000 }],
    invites: [{ room: 'book', name: '책 모임' }, { room: 'walk', name: '산책', failed: { tries: 2 } }, { room: 'trip', name: '나들이', busy: true }],
  });
  assert.deepEqual(root.querySelectorAll('.pane-list > section').map((node) => node.dataset.testid ?? node.getAttribute('aria-label')), ['candidate-section', strings.lobby.inviteSectionTitle]);
  const cards = root.querySelectorAll('.pane-list .notice-card');
  assert.equal(cards.length, 4);
  for (const card of cards) {
    assert.equal(card.querySelectorAll('.body-line').length, 1);
    const actions = card.querySelectorAll('.actions button').map((node) => [node.classList.contains('primary'), node.classList.contains('secondary')]);
    const state = card.dataset.state;
    assert.deepEqual(actions, state === 'busy' ? [] : state === 'failed' ? [[false, true], [false, true]] : [[true, false], [false, true]], state ?? 'candidate');
    assert.equal(card.querySelectorAll('svg.ln-alert').length, state === 'failed' ? 1 : 0);
  }
  assert.equal(cards[3].querySelectorAll('.thinking-line').length, 1, '수락하는 동안에는 단추 자리에 하는 중 줄');
});

test('안내 띠: 글과 닫기 단추, 위험한 안내만 바로 읽힌다', () => {
  let closed = 0;
  const root = draw({ notice: { text: '연결이 끊겼습니다', tone: 'danger', onClose: () => { closed += 1; } } });
  const strip = one(root, '.list-notice');
  assert.equal(strip.getAttribute('role'), 'alert');
  assert.equal(strip.textContent, '연결이 끊겼습니다');
  const close = one(strip, 'button');
  assert.equal(close.getAttribute('aria-label'), strings.close);
  assert.equal(close.querySelectorAll('svg.ln-close').length, 1);
  close.click();
  assert.equal(closed, 1);
  assert.equal(one(draw({ notice: { text: '초대했습니다' } }), '.list-notice').getAttribute('role'), 'status');
});

// ---- 비었을 때 ----

test('빈 목록: 점선 고리에 내 자리 하나, 「불 피우기」는 둘째 단추로 새 대화방을 연다(핸들러가 없으면 단추도 없다)', () => {
  let opened = 0;
  const root = draw({ onOpenCreate: () => { opened += 1; } });
  const empty = one(root, '.campfire-empty');
  assert.ok(ringOf(empty).classList.contains('dashed'));
  assert.equal(one(empty, '.empty-title').textContent, '아직 피운 모닥불이 없습니다');
  const button = one(empty, '[data-testid="empty-create"]');
  assert.deepEqual([button.textContent, button.classList.contains('secondary')], ['불 피우기', true]);
  button.click();
  assert.equal(opened, 1);
  assert.equal(root.querySelectorAll('[data-testid="create-room"]').length, 0, '메뉴의 「새 대화방」과 이름이 겹치지 않는다');
  assert.equal(root.querySelectorAll('ul.rooms').length, 0);
  assert.equal(draw().querySelectorAll('[data-testid="empty-create"]').length, 0);
});

test('방을 고르지 않은 PC: 둘레 그림과 한 줄. 방이 하나도 없으면 비워 두고(왼쪽이 안내한다), 첫 방이 생기면 그때 나온다', () => {
  const root = draw();
  assert.equal(one(root, '.pane-empty').childNodes.length, 0);
  draw({ rooms: [row('a')] }, { root });
  const pane = one(root, '.pane-empty');
  assert.equal(pane.textContent, '왼쪽 목록에서 모닥불을 고르세요.');
  assert.equal(ringOf(pane).getAttribute('width'), '220');
  draw({ rooms: [] }, { root });
  assert.equal(one(root, '.pane-empty').childNodes.length, 0);
});
