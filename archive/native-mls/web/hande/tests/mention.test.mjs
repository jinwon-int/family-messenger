// mention.js (#940 · #790) — 봇 mention.rs · 안드로이드 MentionTest · iOS MentionTests 와 같은 공용 벡터.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { isMentioned, mentionRanges } from '../mention.js';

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

// 화면이 부른 이름에 표지를 붙이는 자리(「A 둘레」, #1174). 판정(isMentioned)이 이 함수를 쓰므로 위의 공유 벡터가 함께 지킨다.
const called = (text, words) => mentionRanges(text, words).map(({ start, end }) => text.slice(start, end));

test('mentionRanges: 부른 이름의 자리만 준다 — 조사와 뒤의 기호는 들지 않고, 여러 번 부르면 앞에서부터 모두', () => {
  assert.deepEqual(mentionRanges('하람은 이거, 누리한테도 줘. 하람!', ['하람', '누리']), [
    { start: 0, end: 2, word: '하람' }, { start: 8, end: 10, word: '누리' }, { start: 17, end: 19, word: '하람' },
  ]);
  assert.deepEqual(called('인하람 말고 하람산도 말고 하람아', ['하람']), ['하람'], '이름이 아닌 자리는 건너뛴다');
  assert.deepEqual(mentionRanges('아무도 안 불렀다', ['하람']), []);
});

test('mentionRanges: 위치는 문자열 인덱스다 — 앞에 이모지가 있어도 밀리지 않는다', () => {
  assert.deepEqual(mentionRanges('😀😀 하람✴️, 봐 줘', ['하람']), [{ start: 5, end: 7, word: '하람' }]);
  for (const c of vectors.cases.filter((v) => v.mentioned)) for (const name of called(c.text, vectors.wake_words)) assert.ok(vectors.wake_words.includes(name.toLowerCase()), `${c.text} → ${name}`);
});

test('mentionRanges: 같은 자리면 긴 호출어, 겹쳐 세지 않는다. word 는 넘겨받은 글자 그대로', () => {
  assert.deepEqual(called('누리아 봐 줘', ['누리', '누리아']), ['누리아'], '「아」는 조사로도 읽히지만 이름이 먼저다');
  assert.deepEqual(called('누리아 봐 줘', ['누리아', '누리']), ['누리아'], '넘긴 순서와 무관');
  assert.deepEqual(called('누리야 봐 줘', ['누리아', '누리']), ['누리']);
  assert.deepEqual(mentionRanges('HARAM, check', ['Haram']), [{ start: 0, end: 5, word: 'Haram' }]);
});
