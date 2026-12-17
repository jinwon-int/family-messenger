// status-v1 (#560, STATUS-V1.md §3): the web 한데 transient agent-status bubble — pure board logic.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {isStatusClient, createStatusBoard, applyStatus, clearStatusOnMessage, visibleStatuses, STATUS_TTL_MS, staleStatusSeqs, messageTimeMs} from '../status-v1.js';

const U = '0f3c2a9b-1d2e-4f5a-8b6c-7d8e9fa0b1c2';

test('isStatusClient: status-<uuid> only (the bot/relay/iOS shape)', () => {
  assert.equal(isStatusClient(`status-${U}`), true);
  assert.equal(isStatusClient(`status-${U.toUpperCase()}`), false, 'lowercase only');
  assert.equal(isStatusClient('status-'), false, 'prefix alone is a normal message');
  assert.equal(isStatusClient(`status-${U}x`), false);
  assert.equal(isStatusClient(`file-v2-${U}`), false);
  assert.equal(isStatusClient('dungae-bot-echo-3'), false);
  assert.equal(isStatusClient(undefined), false);
});

test('one bubble per sender, updated in place; newest status wins, older seq ignored', () => {
  const b = createStatusBoard();
  const now = 1_700_000_000_000;
  assert.equal(applyStatus(b, {sender: 'dungae-bot', text: '⏳ Working — 5s', seq: 10, ts: now}, now), true);
  assert.equal(applyStatus(b, {sender: 'dungae-bot', text: '⏳ Working — 10s | Bash: ls', seq: 11, ts: now}, now), true);
  assert.equal(applyStatus(b, {sender: 'dungae-bot', text: '⏳ Working — 10s | Bash: ls', seq: 12, ts: now}, now), false, 'same text → no repaint');
  assert.equal(applyStatus(b, {sender: 'dungae-bot', text: '⏳ old', seq: 9, ts: now}, now), false, 'an older status never replaces a newer one');
  applyStatus(b, {sender: 'seoseo-bot', text: '⏳ Working — 5s', seq: 13, ts: now}, now);
  assert.deepEqual(visibleStatuses(b, now).map(s => [s.sender, s.text]), [['dungae-bot', '⏳ Working — 10s | Bash: ls'], ['seoseo-bot', '⏳ Working — 5s']]);
});

test('the sender\'s next normal message clears its bubble; other senders keep theirs', () => {
  const b = createStatusBoard();
  const now = 1_700_000_000_000;
  applyStatus(b, {sender: 'dungae-bot', text: '⏳ a', seq: 10, ts: now}, now);
  applyStatus(b, {sender: 'seoseo-bot', text: '⏳ b', seq: 11, ts: now}, now);
  assert.equal(clearStatusOnMessage(b, 'dungae-bot', 12), true);
  assert.deepEqual(visibleStatuses(b, now).map(s => s.sender), ['seoseo-bot']);
  assert.equal(clearStatusOnMessage(b, 'owner-pc', 13), false, 'a human message touches nobody else');
});

test('a status older than the sender\'s reply (same sync batch, any order) never reappears', () => {
  const b = createStatusBoard();
  const now = 1_700_000_000_000;
  clearStatusOnMessage(b, 'dungae-bot', 20);           // the reply (seq 20) is processed first
  assert.equal(applyStatus(b, {sender: 'dungae-bot', text: '⏳ late', seq: 19, ts: now}, now), false);
  assert.deepEqual(visibleStatuses(b, now), []);
  assert.equal(applyStatus(b, {sender: 'dungae-bot', text: '⏳ next turn', seq: 21, ts: now}, now), true, 'the next turn shows again');
  // A history replay of an older message must not clear a newer status.
  assert.equal(clearStatusOnMessage(b, 'dungae-bot', 5), false);
  assert.equal(visibleStatuses(b, now).length, 1);
});

test('5 min without an update → gone (turn ended without a reply); relay time, capped at this clock', () => {
  const b = createStatusBoard();
  const now = 1_700_000_000_000;
  applyStatus(b, {sender: 'dungae-bot', text: '⏳ a', seq: 1, ts: now}, now);
  assert.equal(visibleStatuses(b, now + STATUS_TTL_MS).length, 1);
  assert.equal(visibleStatuses(b, now + STATUS_TTL_MS + 1).length, 0);
  assert.equal(b.bySender.size, 0, 'expired entries leave the board');
  // A backlog status from an hour ago is already expired on arrival.
  applyStatus(b, {sender: 'dungae-bot', text: '⏳ old', seq: 2, ts: now - 3_600_000}, now);
  assert.equal(visibleStatuses(b, now).length, 0);
  // A relay clock ahead of this device does not keep the bubble alive longer.
  applyStatus(b, {sender: 'dungae-bot', text: '⏳ future', seq: 3, ts: now + 3_600_000}, now);
  assert.equal(visibleStatuses(b, now + STATUS_TTL_MS + 1).length, 0);
});

test('blank / non-string text is ignored; long lines are bounded', () => {
  const b = createStatusBoard();
  assert.equal(applyStatus(b, {sender: 'dungae-bot', text: '   ', seq: 1}), false);
  assert.equal(applyStatus(b, {sender: 'dungae-bot', text: null, seq: 1}), false);
  assert.equal(applyStatus(b, {sender: '', text: '⏳', seq: 1}), false);
  applyStatus(b, {sender: 'dungae-bot', text: '⏳ ' + 'x'.repeat(5000), seq: 2});
  assert.equal(visibleStatuses(b)[0].text.length, 500);
});

// ---- #978 A: staleStatusSeqs — which status lines a catch-up page need not decrypt ----
const sid = n => `status-${String(n).padStart(8, '0')}-1d2e-4f5a-8b6c-7d8e9fa0b1c2`;
const st = (seq, created, device = 'bot') => ({seq, device, kind: 'application', client_id: sid(seq), created_at: created});
const msg = (seq, created, device = 'bot') => ({seq, device, kind: 'application', client_id: `${device}-m-${seq}`, created_at: created});
const NOW = 1_700_000_600_000;   // created_at 1_700_000_600 = now

test('staleStatusSeqs: superseded by a later event of the same device, or older than the TTL', () => {
  const {skip, runs} = staleStatusSeqs([st(1, 1_700_000_590), msg(2, 1_700_000_591), st(3, 1_700_000_592), st(4, 1_700_000_593)], {self: 'me', nowMs: NOW});
  assert.deepEqual([...skip], [1, 3], '4 is the newest and fresh — decrypted and shown');
  assert.deepEqual(runs, {bot: 0});
  const old = staleStatusSeqs([st(5, 1_700_000_000)], {self: 'me', nowMs: NOW});
  assert.deepEqual([...old.skip], [5], 'alone in the page but 10 min old');
});

test('staleStatusSeqs: another device does not supersede; self, commits, Welcomes and plain messages are never skipped', () => {
  const page = [st(1, 1_700_000_595, 'bot-a'), st(2, 1_700_000_596, 'bot-b'), msg(3, 1_700_000_597, 'mom'),
    {seq: 4, device: 'bot-a', kind: 'commit', created_at: 1_700_000_598}, {seq: 5, device: 'me', kind: 'application', client_id: sid(5), created_at: 1}];
  const {skip} = staleStatusSeqs(page, {self: 'me', nowMs: NOW});
  assert.deepEqual([...skip], [], 'a commit is not an application event; own events are never skipped');
  const plain = staleStatusSeqs([{seq: 1, device: 'bot', kind: 'application', client_id: 'status-report', created_at: 1}], {self: 'me', nowMs: NOW});
  assert.deepEqual([...plain.skip], [], '`status-` without the uuid tail is a normal message');
});

test('staleStatusSeqs: the run cap forces one decrypt (MLS maximum_forward_distance), and runs carry over without mutating input', () => {
  const runs0 = {bot: 1};
  const page = [st(1, 1), st(2, 2), st(3, 3), st(4, 4), st(5, 5)];
  const {skip, runs} = staleStatusSeqs(page, {self: 'me', nowMs: NOW, runs: runs0, maxRun: 2});
  assert.deepEqual([...skip], [1, 3, 4], 'run 1→2 (skip 1), cap → decrypt 2, then 3·4 skipped, cap → decrypt 5');
  assert.deepEqual(runs, {bot: 0});
  assert.deepEqual(runs0, {bot: 1}, 'input runs untouched');
  assert.deepEqual([...staleStatusSeqs(null, {self: 'me', nowMs: NOW}).skip], []);
});

// #1110: 글 시각 — 세 앱 공유 벡터 messageTime(웹 room.js · iOS RoomSyncEngine.messageTime · Android MessageSchema.messageTimeMs 가 같은 답).
const vectors = JSON.parse(readFileSync(new URL('../../../tests/fixtures/agent-choices-vectors.json', import.meta.url), 'utf8'));
test('공유 벡터 messageTime 이 실렸다', () => {
  assert.ok(vectors.messageTime.length >= 5);
  assert.ok(vectors.messageTime.some((v) => !('createdAt' in v)), 'created_at 없는 사례');
});
for (const v of vectors.messageTime) {
  test(`messageTime: ${v.name}`, () => {
    assert.equal(messageTimeMs(v.createdAt, v.receivedAtMs), v.expectedMs);
  });
}
