// 용어 정리(2026-12-22 오너, #1174) — 상황에 따라 달라지는 글이 화면에 맞게 나오는가. 가짜 DOM(_fakes.mjs)에 실제 renderShell · 시트로 그려 본다.
// 글 자체의 규칙(옛 말 · 모닥불 말 · 줄표)은 strings.test.mjs 몫이다.
import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import { openDevicesSheet, renderShell, roomSubtitle } from '../ui.js';
import { formatTime, humanSize, strings } from '../strings.js';
import { installFakeDom } from './_fakes.mjs';

const dom = installFakeDom();
after(() => dom.restore());

const UNTIL = new Date(2026, 11, 22, 17, 11).getTime();
const AGENT = 'gongmyoung-vps2';
const ME = 'owner-web-1a2b3c';

/** 목록과 (있으면) 방 하나를 그린다. root 는 document 에 붙이지 않는다 — 링크 미리보기가 네트워크로 나가지 않게. */
function draw({ list = {}, room = null, root = dom.document.createElement('div') } = {}) {
  renderShell(root, {
    list: { rooms: [], onSelect() {}, onOpenMenu() {}, ...list },
    room: room && { roomId: 'r1', name: '방', joined: true, members: [], timeline: [], ...room },
  });
  return root;
}
const texts = (root, selector) => root.querySelectorAll(selector).map((node) => node.textContent);
const roomRow = (roomId) => ({ roomId, name: roomId, state: 'joined', preview: '글', time: '' });

test('방 머리 부제: 닫힌 방 · 멈춘 방이 먼저, 그다음 방의 종류, 여럿이 쓰는 방은 사람 수', () => {
  const members = [ME, 'owner-iphone-4d5e6f', 'mom-iphone-7a8b9c'];
  assert.equal(roomSubtitle({ halted: { reason: 'room_closed' }, kind: 'agent', members }), '닫힌 방');
  assert.equal(roomSubtitle({ halted: { reason: 'epoch_mismatch' }, kind: 'agent', members }), '멈춘 방');
  assert.equal(roomSubtitle({ kind: 'service', members }), '알림만 오는 방');
  assert.equal(roomSubtitle({ kind: 'agent', members }), null, '에이전트와 둘이 쓰는 방은 이름만');
  assert.equal(roomSubtitle({ kind: 'person', members }), '멤버 2', '같은 사람의 PC 와 폰은 한 명');
  const root = draw({ room: { kind: 'service', members: [ME, AGENT] } });
  assert.deepEqual(texts(root, '.room-screen .subtitle'), ['알림만 오는 방']);
});

test('초대 카드: 제목에 방 이름, 둘째 줄은 누가 했는지 — 자동 수락이 안 됐으면 다시 해도 된다는 말', () => {
  const root = draw({ list: { invites: [{ room: 'book', name: '책 모임' }, { room: 'walk', name: '산책', failed: { tries: 2 } }] } });
  const [fresh, failed] = root.querySelectorAll('[data-testid="lobby-invite"]');
  assert.equal(fresh.querySelector('.body-line').textContent, '「책 모임」에 초대받았습니다');
  assert.equal(fresh.querySelector('.hint').textContent, '운영자가 이 기기를 초대했습니다.');
  assert.equal(failed.querySelector('.body-line').textContent, '「산책」에 들어가지 못했습니다');
  assert.equal(failed.querySelector('.plain-fail').textContent, '자동 수락이 두 번 안 됐습니다. 다시 해도 괜찮습니다.');
});

test('새 기기 카드: 누구의 무엇인지와 승인할 수 있는 시각', () => {
  const candidate = { deviceId: 'owner-android-7b8c9d', actor: 'owner', fingerprint: 'ab'.repeat(32), createdAt: UNTIL - 600_000, expiresAt: UNTIL };
  const root = draw({ list: { candidates: [candidate] } });
  const card = root.querySelector('[data-testid="device-candidate"]');
  assert.match(card.querySelector('.hint').textContent, new RegExp(`의 안드로이드\\. ${formatTime(UNTIL)}까지 승인할 수 있습니다\\.$`));
  // 카드에는 사람 말만 둔다. 어느 기기인지는 속성에 있고, 화면에서는 누르면 열리는 비교 시트가 기기 ID 와 지문을 보인다.
  assert.equal(card.getAttribute('data-device'), candidate.deviceId);
  assert.ok(!card.textContent.includes(candidate.deviceId), card.textContent);
  assert.equal(card.querySelector('[data-testid="candidate-approve"]').textContent, '지문 맞춰 보기');
});

test('빈 목록: 받은 초대가 있으면 위의 카드를 가리키고, 없으면 운영자 안내', () => {
  const hint = (root) => root.querySelector('.campfire-empty .hint').textContent;
  assert.equal(hint(draw()), strings.empty.roomsHint);
  assert.equal(hint(draw({ list: { invites: [{ room: 'book', name: '책 모임' }] } })), '위의 초대를 수락하면 여기에 자리가 생겨요.');
});

test('순서 바꾸기 안내: 서버에 맞추는지에 따라 다르고, 편집하는 동안 바뀌면 안내도 바뀐다', () => {
  const list = { rooms: [roomRow('a'), roomRow('b')], orderEditing: true, onMoveRoom() {}, onToggleOrderEdit() {} };
  const root = draw({ list: { ...list, orderSynced: true } });
  assert.deepEqual(texts(root, '.order-hint'), [strings.rooms.orderHint(true)]);
  draw({ root, list: { ...list, orderSynced: false } });
  assert.deepEqual(texts(root, '.order-hint'), [strings.rooms.orderHint(false)]);
  assert.notEqual(strings.rooms.orderHint(true), strings.rooms.orderHint(false));
});

test('에이전트 이름줄: 보이는 글은 이름뿐, 종류는 화면을 읽어 주는 기기에만 말한다', () => {
  const entry = { key: 'k1', kind: 'text', seq: 1, sender: AGENT, senderName: '공명', isAgent: true, isMe: false, ts: UNTIL, body: '네.' };
  const root = draw({ room: { timeline: [entry, { ...entry, key: 'k2', sender: 'mom-iphone-7a8b9c', senderName: '엄마', isAgent: false }] } });
  const [agent, person] = root.querySelectorAll('li.bubble');
  assert.ok(agent.textContent.includes('공명'));
  assert.deepEqual(texts(agent, '.visually-hidden').filter((text) => text.includes('에이전트')).length, 1, agent.textContent);
  assert.equal(person.textContent.includes('에이전트'), false);
});

test('첨부 다시 보내기 줄: 크기를 알면 적고, 모르면 빼고 적는다', () => {
  const bar = (size) => draw({ room: { attachmentPending: { size, onRetry() {} } } }).querySelector('.resend-bar').textContent;
  assert.ok(bar(1_153_434).startsWith(`첨부 ${humanSize(1_153_434)}`), bar(1_153_434));
  assert.ok(bar(0).startsWith(strings.chat.resendTitle('')), bar(0));
  assert.equal(/0 ?B/.test(bar(0)), false, bar(0));
});

test('「내 기기」: 쓰고 있는 기기에는 상태를 적지 않고, 폐기된 기기에만 「폐기됨」', () => {
  const root = dom.document.createElement('div');
  dom.document.body.append(root);
  const device = (deviceId, extra = {}) => ({ deviceId, actor: 'owner', status: 'active', registrar: false, isSelf: false, grant: false, release: false, lastRegistrar: false, fingerprint: null, ...extra });
  openDevicesSheet(root, {
    view: { canSign: true, actor: 'owner', devices: [device(ME, { isSelf: true, registrar: true }), device('owner-iphone-4d5e6f'), device('owner-web-0f0f0f', { status: 'revoked' })] },
    onGrant() {}, onRelease() {}, onClose() {},
  });
  const pills = root.querySelectorAll('.device-row').map((row) => texts(row, '.pill'));
  assert.deepEqual(pills, [[strings.invite.thisDevice, '승인 담당'], [], ['폐기됨']]);
  root.remove();
});
