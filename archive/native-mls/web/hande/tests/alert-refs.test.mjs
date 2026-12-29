// alert-refs-v1 테스트: node --test archive/native-mls/web/hande/tests/alert-refs.test.mjs — 세 앱 공유 벡터.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parseAlertRefs, isFleetDevice, isNodeAlert, alertShareText, alertCardId, alertReply, alertCloses } from '../alert-refs.js';

const vectors = JSON.parse(readFileSync(new URL('../../../tests/fixtures/alert-refs-vectors.json', import.meta.url), 'utf8'));

test('공유 벡터가 실렸다', () => assert.ok(vectors.parse.length >= 10));

for (const v of vectors.parse) {
  test(`parse: ${v.name}`, () => {
    const got = parseAlertRefs(v.text);
    assert.equal(got.self, v.self);
    assert.deepEqual(got.refs.map((r) => r.id), v.refs);
    for (const r of got.refs) assert.equal(v.text.slice(r.start, r.end), `#${r.id}`);
  });
}

test('isFleetDevice: actor fleet 만', () => {
  assert.equal(isFleetDevice('fleet-bot'), true);
  assert.equal(isFleetDevice('card-bot'), false);
  assert.equal(isFleetDevice('fleetx-bot'), false);
  assert.equal(isFleetDevice(null), false);
});

// ---- 플릿 알림 보고서 카드(오너 2026-12-07): 노드 알림 판정 · 공유 글 ----

test('isNodeAlert: `[노드 이름] #번호` 머리로 시작하는 글만', () => {
  assert.equal(isNodeAlert('[육손] #p3tw6n 🔔 ccc-node [SelfUpdate] · yukson\nself-update 완료'), true);
  assert.equal(isNodeAlert('[서서] #7pdo6k'), true);
  // 릴레이가 만든 글: 재통지 · 회신 확인 · 다이제스트는 라벨이 없다.
  assert.equal(isNodeAlert('#69pgri ⏰ 재통지 1/3 #6c9kzj (action, 15분 전 알림, 회신 없음)'), false);
  assert.equal(isNodeAlert('#a1b2c3 ✅ #7pdo6k ok 접수 11:15'), false);
  assert.equal(isNodeAlert('#d1g3st 📋 플릿 알림 다이제스트 2026-11-07 — info 2건 · 1종'), false);
  // 라벨만 있고 번호가 없거나 번호 꼴이 아니면 아니다.
  assert.equal(isNodeAlert('[육손] 번호 없는 글'), false);
  assert.equal(isNodeAlert('[육손] #P3TW6N 대문자'), false);
  assert.equal(isNodeAlert('앞 글 [육손] #p3tw6n'), false);
  assert.equal(isNodeAlert(''), false);
  assert.equal(isNodeAlert(null), false);
});

test('alertShareText: 끝의 ok/hold 선택지 블록만 뗀다', () => {
  const head = '[서서] #7pdo6k 🧪 테스트 알림(오너 요청) — 한데 ok/hold 카드 확인용입니다.';
  assert.equal(alertShareText(`${head}\n\n[답변 필요] 하나만 선택\n1. ok 7pdo6k\n2. hold 7pdo6k`), head);
  assert.equal(alertShareText(`${head}\n\n[답변 필요] 하나만 선택\n1. ok 7pdo6k\n2. hold 7pdo6k\n`), head);
  // 블록이 없으면 글 그대로.
  assert.equal(alertShareText(head), head);
  assert.equal(alertShareText(`${head}\n둘째 줄\n2026-12-07 09:00:00+0900`), `${head}\n둘째 줄\n2026-12-07 09:00:00+0900`);
  // 두 번호가 다르거나 블록이 글 끝이 아니면 떼지 않는다(본문에 든 비슷한 글을 지우지 않는다).
  const mixed = `${head}\n\n[답변 필요] 하나만 선택\n1. ok 7pdo6k\n2. hold aaaaaa`;
  assert.equal(alertShareText(mixed), mixed);
  const middle = `${head}\n\n[답변 필요] 하나만 선택\n1. ok 7pdo6k\n2. hold 7pdo6k\n뒤에 글`;
  assert.equal(alertShareText(middle), middle);
  // 블록뿐인 글은 그대로, 문자열이 아니면 빈 글.
  const only = '\n[답변 필요] 하나만 선택\n1. ok 7pdo6k\n2. hold 7pdo6k';
  assert.equal(alertShareText(only), only);
  assert.equal(alertShareText(undefined), '');
});

test('공유 벡터의 노드 알림: 판정과 공유 글이 서로 맞는다', () => {
  const original = vectors.parse.find((v) => v.name === 'original alert with sender label');
  assert.equal(isNodeAlert(original.text), true);
  assert.equal(alertShareText(original.text), '[서서] #7pdo6k 🧪 테스트 알림(오너 요청) — 한데 ok/hold 카드 확인용입니다.');
  assert.equal(parseAlertRefs(alertShareText(original.text)).self, original.self);
});

test('공유 벡터가 실렸다: nodeAlert · shareText', () => {
  assert.ok(vectors.nodeAlert.length >= 8);
  assert.ok(vectors.shareText.length >= 6);
});
for (const v of vectors.nodeAlert) test(`nodeAlert: ${v.name}`, () => assert.equal(isNodeAlert(v.text), v.expected));
for (const v of vectors.shareText) test(`shareText: ${v.name}`, () => assert.equal(alertShareText(v.text), v.expected));

// 카드(AGENT-CHOICES-V1 §11, #1269)
test('공유 벡터 cardId · reply · closes 가 실렸다', () => assert.ok(vectors.cardId.length >= 7 && vectors.reply.length >= 15 && vectors.closes.length >= 9));
for (const v of vectors.cardId) test(`cardId: ${v.name}`, () => assert.equal(alertCardId(v.text), v.expected));
for (const v of vectors.reply) test(`reply: ${JSON.stringify(v.text)}`, () => assert.deepEqual(alertReply(v.text), v.expected));
for (const v of vectors.closes) test(`closes: ${v.name}`, () => assert.deepEqual(alertCloses(v.text), v.expected));
