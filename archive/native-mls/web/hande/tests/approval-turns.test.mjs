// 허락 요청 공유 벡터(archive/native-mls/tests/fixtures/agent-approval-vectors.json — Android AgentApprovalTest 와 같은 묶음):
// 판정(요청·처리 글·답장·답장 글)과 #954 4번 「내 차례」(방 목록 「답변 필요」·도크)의 허락 요청. DOM 없는 CI 용.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { approvalLabel, approvalReply, approvalRequest, approvalResolution, composeApprovalReply } from '../agent-approval.js';
import { openTurn, openTurns } from '../agent-choices.js';
import { roomPreviewSlot } from '../ui.js';
import { strings } from '../strings.js';

const vectors = JSON.parse(readFileSync(new URL('../../../tests/fixtures/agent-approval-vectors.json', import.meta.url), 'utf8'));
// 벡터 entry 에 key 를 붙인다(openTurns 가 돌려주는 key).
const withKeys = (entries) => entries.map((e, i) => ({ ...e, key: `k${i}` }));
const turnShape = (t) => (t === null || t === undefined ? null
  : t.kind === 'approval' ? { kind: 'approval', index: t.index, number: t.number, label: t.label } : { kind: t.kind, index: t.index });

test('공유 벡터: 요청 · 처리 글 · 답장 파서', () => {
  assert.ok(vectors.request.length >= 5 && vectors.resolution.length >= 3 && vectors.reply.length >= 5);
  for (const c of vectors.request) assert.deepEqual(approvalRequest(c.body), c.expected, c.name);
  for (const c of vectors.resolution) assert.deepEqual(approvalResolution(c.body), c.expected, c.name);
  for (const c of vectors.reply) assert.deepEqual(approvalReply(c.body), c.expected, c.name);
  for (const c of vectors.compose) assert.equal(composeApprovalReply(c.number, c.allow), c.expected);
});

test('공유 벡터 turns: 열린 허락 요청이 「내 차례」에 들고, 가장 오래된 차례가 먼저다(#954 4번)', () => {
  assert.ok(vectors.turns.length >= 12);
  for (const c of vectors.turns) {
    const turns = openTurns(withKeys(c.entries), 0);
    assert.deepEqual(turnShape(turns[0] ?? null), c.expected.first, `[${c.name}] first`);
    assert.deepEqual(turns.filter((t) => t.kind === 'approval').map(turnShape), c.expected.approvals, `[${c.name}] approvals`);
    for (const t of turns.filter((x) => x.kind === 'approval')) {
      assert.equal(t.key, `k${t.index}`, `[${c.name}] key`);
      assert.equal(t.multi, false, `[${c.name}] approvals are never §10 questions`);
    }
  }
});

test('openTurn: 허락 요청이 가장 오래된 차례면 {kind: approval, key, number, label}', () => {
  const c = vectors.turns.find((x) => x.name.startsWith('single open request'));
  assert.deepEqual(openTurn(withKeys(c.entries)), { kind: 'approval', key: 'k0', number: 3, label: '기기를 방에 초대' });
});

test('approvalLabel: 3줄이면 내용, 아니면 머리줄 요약', () => {
  assert.equal(approvalLabel(approvalRequest(vectors.request[1].body)), '기기를 방에 초대');
  assert.equal(approvalLabel(approvalRequest(vectors.request[0].body)), '방 명령 room_create · mode=silent · room=test-rs');
  assert.equal(approvalLabel(null), '');
});

test('방 목록 미리보기 자리: 허락 요청은 「답변 필요」 자리에 요청 글(내용이 없으면 번호, 꺼진 자리는 원래 미리보기)', () => {
  const answer = { kind: 'approval', number: 3, label: '기기를 방에 초대', total: 1 };
  assert.deepEqual(roomPreviewSlot({ state: 'joined', preview: 'x', working: '⏳ Working — 10s', answer }),
    { kind: 'answer', text: '기기를 방에 초대' });
  assert.deepEqual(roomPreviewSlot({ state: 'joined', preview: 'x', working: null, answer: { ...answer, label: '' } }), { kind: 'answer', text: '허락 요청 #3' });
  assert.equal(roomPreviewSlot({ state: 'closed', preview: 'x', working: null, answer }).kind, 'preview');
  assert.equal(roomPreviewSlot({ state: 'halted', preview: 'x', working: null, answer }).kind, 'preview');
  assert.equal(strings.rooms.approvalPreview({ number: 12, label: '' }), '허락 요청 #12');
});

test('도크 한 줄: 목록의 미리보기와 같은 글(turnQuestion), 글이 없는 요청만 「허락 요청 #n」(소스 규칙)', () => {
  const ui = readFileSync(new URL('../ui.js', import.meta.url), 'utf8');
  assert.match(ui, /list\.map\(\(turn\) => turnQuestion\(turn, timeline\) \|\| strings\.rooms\.approvalPreview\(turn\)\)/);
});
