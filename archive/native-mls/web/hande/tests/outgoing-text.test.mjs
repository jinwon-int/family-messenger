// 보낼 글 정리(#1047) 테스트: node --test archive/native-mls/web/hande/tests/outgoing-text.test.mjs
// 세 앱 공유 벡터(archive/native-mls/tests/fixtures/outgoing-text-vectors.json)를 그대로 돌린다 — iOS HardwareKeysTests ·
// Android HardwareKeysTest 와 같은 답(끝 공백·줄바꿈만 걷고 앞 들여쓰기는 남긴다, 비면 null).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { outgoingText } from '../keyboard.js';

const vectors = JSON.parse(readFileSync(new URL('../../../tests/fixtures/outgoing-text-vectors.json', import.meta.url), 'utf8'));

test('공유 벡터: 끝 공백·줄바꿈만 걷고 비면 null', () => {
  assert.ok(vectors.cases.length >= 10);
  for (const c of vectors.cases) assert.equal(outgoingText(c.draft), c.out, c.name);
});

test('문자열이 아닌 값은 빈 글처럼 null', () => {
  assert.equal(outgoingText(undefined), null);
  assert.equal(outgoingText(null), null);
});
