// mention.js (#940 · #790) — 봇 mention.rs · 안드로이드 MentionTest · iOS MentionTests 와 같은 공용 벡터.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { isMentioned } from '../mention.js';

const vectors = JSON.parse(readFileSync(new URL('../../../tests/fixtures/mention-vectors.json', import.meta.url), 'utf8'));

test('isMentioned: 공유 벡터 tests/fixtures/mention-vectors.json(봇·안드로이드·iOS 와 같은 답, #940)', () => {
  assert.equal(vectors.cases.length, 16);
  assert.deepEqual(vectors.wake_words, ['대교', 'daegyo']);
  for (const c of vectors.cases) assert.equal(isMentioned(c.text, vectors.wake_words), c.mentioned, `${c.text} — ${c.why}`);
});

test('isMentioned: 호출어가 없으면 누구도 지목하지 않는다', () => {
  assert.equal(isMentioned('대교야 이거 봐줘', []), false);
  assert.equal(isMentioned('대교야 이거 봐줘', undefined), false);
  assert.equal(isMentioned('대교야 이거 봐줘', ['']), false);
  assert.equal(isMentioned('', ['대교']), false);
  assert.equal(isMentioned(undefined, ['대교']), false);
});

test('isMentioned: 경계 — 앞뒤 글자·숫자, 조사 사슬, 이모지와 서로게이트', () => {
  const words = ['대교'];
  assert.equal(isMentioned('(대교)', words), true, '괄호');
  assert.equal(isMentioned('대교\n다음 줄', words), true, '줄바꿈');
  assert.equal(isMentioned('3대교', words), false, '앞에 숫자');
  assert.equal(isMentioned('대교2', words), false, '뒤에 숫자');
  assert.equal(isMentioned('대교한테도 물어봐', words), true, '조사 2개(한테 + 도)');
  assert.equal(isMentioned('대교한테도요 물어봐', words), false, '조사 3개');
  assert.equal(isMentioned('대교😀', words), true, 'BMP 밖 이모지는 비문자');
  assert.equal(isMentioned('😀대교', words), true, '앞의 이모지도 비문자');
  assert.equal(isMentioned('인대교 말고 대교야', words), true, '뒤쪽의 다른 자리에서 지목');
  assert.equal(isMentioned('DAEGYO, check', ['daegyo']), true, 'ASCII 대문자');
  assert.equal(isMentioned('daegyo', ['DAEGYO']), true, '호출어 쪽 대문자도 접는다');
});
