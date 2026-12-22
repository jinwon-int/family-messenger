// 답장 인용 v2(#1047 B-6) 테스트: node --test archive/native-mls/web/hande/tests/reply-quote.test.mjs
// 네 구현 공유 벡터(archive/native-mls/tests/fixtures/reply-quote-vectors.json)를 그대로 돌린다 — iOS ReplyQuoteTests · Android ReplyQuoteTest ·
// 봇 reply_quote.rs 와 같은 답. 웹은 답장 상자를 그리지 않고 어느 질문의 답인지만 보므로(quoteRef) 번호를 맞춰 본다.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { quoteRef } from '../agent-choices.js';

const vectors = JSON.parse(readFileSync(new URL('../../../tests/fixtures/reply-quote-vectors.json', import.meta.url), 'utf8'));

test('공유 벡터가 실렸다', () => {
  assert.equal(vectors.line_breaks.length, 7);
  assert.ok(vectors.parse.length >= 49);
  assert.ok(vectors.compose.length >= 10);
  assert.ok(vectors.parse.some((v) => v.expected === null) && vectors.parse.some((v) => v.expected?.seq > 0));
});

for (const v of vectors.parse) {
  test(`parse: ${v.name}`, () => {
    assert.equal(quoteRef(v.body).seq, v.expected?.seq ?? null);
  });
}

// 앱이 보낸 답장은 같은 번호와 같은 본문으로 읽힌다(0 이하 = 번호 없음).
for (const v of vectors.compose) {
  test(`compose: ${v.name}`, () => {
    assert.deepEqual(quoteRef(v.expected), {seq: v.seq > 0 ? v.seq : null, body: v.reply});
  });
}
