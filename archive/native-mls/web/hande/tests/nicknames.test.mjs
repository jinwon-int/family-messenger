// nickname v1(#1077) — 닉네임 규칙(릴레이 nicknameProblem 과 같음), 받은 표 거르기·저장, 사칭 겹침 검사, 동기화 상태 기계,
// 이름 표시 우선순위(strings.personName). node --test archive/native-mls/web/hande/tests/nicknames.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import {
  NICKNAME_MAX, NICKNAME_PULL_INTERVAL_MS, NICKNAMES_KEY, nicknameProblem, nicknameCharForbidden, normalizeNickname, parseNicknames,
  readNicknames, writeNicknames, nameTakenBy, createNicknameSync,
} from '../nicknames.js';
import {setNicknames, currentNicknames, personName, participantName, displayName, agentNames} from '../strings.js';
import {memStorage} from './_fakes.mjs';

// 보이지 않는 문자는 소스에 그대로 두지 않는다(편집기·리뷰에서 안 보인다) — 코드포인트로 만든다.
const cp = (n) => String.fromCodePoint(n);

test('nicknameProblem: 릴레이와 같은 규칙 — 허용', () => {
  for (const ok of ['a', '엄마', '쩡이🍎', `진군✳${cp(0xfe0f)}`, `👨${cp(0x200d)}👩${cp(0x200d)}👧`, '우리 엄마', 'Mom-2!', `e${cp(0x301)}`, '가'.repeat(NICKNAME_MAX), '🍎'.repeat(NICKNAME_MAX)]) {
    assert.equal(nicknameProblem(ok), null, ok);
  }
});

test('nicknameProblem: 릴레이와 같은 규칙 — 거부 이유', () => {
  const cases = [
    ['', 'empty'], [null, 'empty'], [7, 'empty'],
    [' 엄마', 'space'], ['엄마 ', 'space'], [`엄마${cp(0x3000)}`, 'space'], [`a${cp(0xa0)}`, 'space'], ['   ', 'space'],
    ['가'.repeat(NICKNAME_MAX + 1), 'long'], ['🍎'.repeat(NICKNAME_MAX + 1), 'long'],
    ['엄\n마', 'char'], ['엄\t마', 'char'], [`엄${cp(0x85)}마`, 'char'], [`a${cp(0x7f)}b`, 'char'],
    [`엄마${cp(0x202e)}`, 'char'], [`${cp(0x2066)}엄마`, 'char'], [`엄${cp(0x200f)}마`, 'char'], [`엄${cp(0x61c)}마`, 'char'],
    [`엄${cp(0x2028)}마`, 'char'], [`엄${cp(0x200b)}마`, 'char'], [`엄${cp(0x2060)}마`, 'char'], [`엄${cp(0xfeff)}마`, 'char'],
    [cp(0xfe0f), 'invisible'], [cp(0x301), 'invisible'], [cp(0x200d), 'invisible'],
  ];
  for (const [input, want] of cases) assert.equal(nicknameProblem(input), want, JSON.stringify(input));
  // 20자 셈은 UTF-16 단위가 아니라 코드포인트(이모지 하나 = 1자).
  assert.equal('🍎'.repeat(NICKNAME_MAX).length, NICKNAME_MAX * 2);
});

test('nicknameCharForbidden: 구간 경계', () => {
  for (const n of [0x00, 0x1f, 0x7f, 0x9f, 0x061c, 0x200b, 0x200e, 0x200f, 0x2028, 0x2029, 0x202a, 0x202e, 0x2060, 0x2066, 0x2069, 0xfeff]) assert.equal(nicknameCharForbidden(n), true, n.toString(16));
  for (const n of [0x20, 0x7e, 0xa1, 0x200c, 0x200d, 0x2030, 0x2065, 0x206a, 0xfe0f, 0xac00]) assert.equal(nicknameCharForbidden(n), false, n.toString(16));
});

test('normalizeNickname: 앞뒤 공백만 걷는다', () => {
  assert.equal(normalizeNickname('  우리 엄마 \n'), '우리 엄마');
  assert.equal(normalizeNickname(undefined), '');
});

test('parseNicknames: 형식이 아닌 응답은 null, 규칙·actor 형식에 안 맞는 항목은 버린다', () => {
  assert.equal(parseNicknames(null), null);
  assert.equal(parseNicknames({}), null);
  assert.equal(parseNicknames({nicknames: []}), null);
  assert.equal(parseNicknames({nicknames: 'x'}), null);
  const parsed = parseNicknames({nicknames: {mom: '엄마', 'bad actor': '아빠', dad: `아빠${cp(0x202e)}`, kid: 3, jiyu: '지유🌱'}, updated_at: 42});
  assert.deepEqual(parsed, {nicknames: {mom: '엄마', jiyu: '지유🌱'}, updatedAt: 42});
  assert.deepEqual(parseNicknames({nicknames: {}}), {nicknames: {}, updatedAt: 0});
});

test('readNicknames/writeNicknames: 왕복, 없거나 깨진 값은 {}', () => {
  const storage = memStorage();
  assert.deepEqual(readNicknames(storage), {});
  writeNicknames(storage, {mom: '엄마'});
  assert.equal(storage.getItem(NICKNAMES_KEY), '{"mom":"엄마"}');
  assert.deepEqual(readNicknames(storage), {mom: '엄마'});
  storage.setItem(NICKNAMES_KEY, '{not json');
  assert.deepEqual(readNicknames(storage), {});
  storage.setItem(NICKNAMES_KEY, JSON.stringify({mom: `엄마${cp(0x202e)}`, dad: '아빠'}));
  assert.deepEqual(readNicknames(storage), {dad: '아빠'});
  // 저장소가 막혀도 던지지 않는다.
  writeNicknames({setItem: () => { throw new Error('QuotaExceeded'); }}, {mom: '엄마'});
  assert.deepEqual(readNicknames({getItem: () => { throw new Error('SecurityError'); }}), {});
});

test('nameTakenBy: 에이전트·알림 봇·다른 사람 이름과 겹치면 그 이름 — 변형 선택자·대소문자는 무시, 내 이름은 겹침 아님', () => {
  assert.equal(nameTakenBy(agentNames.jingun, 'mom'), agentNames.jingun);
  assert.equal(nameTakenBy('진군✳', 'mom'), agentNames.jingun);              // ✳️ 의 변형 선택자 없이
  assert.equal(nameTakenBy('💳 카드 알림', 'mom'), '💳 카드 알림');
  assert.equal(nameTakenBy('진원', 'jungin'), '진원');                       // 오너 기본 이름
  assert.equal(nameTakenBy('진원', 'owner'), null);                          // 오너 자신
  assert.equal(nameTakenBy('MOM', 'dad', {mom: 'Mom'}), 'Mom');               // 다른 사람의 지금 닉네임
  assert.equal(nameTakenBy('Mom', 'mom', {mom: 'Mom'}), null);               // 내 지금 닉네임
  assert.equal(nameTakenBy('엄마', 'mom', {dad: '아빠'}), null);
});

// ---- 동기화 ----

function harness({responses = [], putResponses = [], now = () => 1_000_000} = {}) {
  const calls = [];
  let table = {};
  let changes = 0;
  const logs = [];
  const sync = createNicknameSync({
    transport: {
      get: async () => { calls.push(['get']); const r = responses.shift(); if (r instanceof Error) throw r; return r; },
      put: async (nickname) => { calls.push(['put', nickname]); const r = putResponses.shift(); if (r instanceof Error) throw r; return r; },
    },
    getLocal: () => table, setLocal: (t) => { table = t; }, onChange: () => { changes += 1; }, log: (l) => logs.push(l), now,
  });
  return {sync, calls, logs, get table() { return table; }, get changes() { return changes; }};
}

test('sync.pull: 받은 표를 통째로 채택, 같으면 onChange 없음, 60초 안은 skipped, force 는 즉시', async () => {
  let t = 1_000_000;
  const h = harness({now: () => t, responses: [
    {status: 200, body: {nicknames: {mom: '엄마'}, updated_at: 5}},
    {status: 200, body: {nicknames: {mom: '엄마'}, updated_at: 5}},
    {status: 200, body: {nicknames: {}, updated_at: 6}},
  ]});
  assert.equal(await h.sync.pull(), 'adopted');
  assert.deepEqual(h.table, {mom: '엄마'});
  assert.equal(h.changes, 1);
  t += NICKNAME_PULL_INTERVAL_MS - 1;
  assert.equal(await h.sync.pull(), 'skipped');
  assert.equal(await h.sync.pull({force: true}), 'same');
  assert.equal(h.changes, 1);
  t += NICKNAME_PULL_INTERVAL_MS;
  assert.equal(await h.sync.pull(), 'adopted');   // 다른 기기에서 지움 → 빈 표
  assert.deepEqual(h.table, {});
  assert.equal(h.changes, 2);
});

test('sync.pull: 404 는 이 세션 동안 끔, 네트워크 오류·이상한 응답은 표 그대로', async () => {
  const off = harness({responses: [{status: 404, body: {error: 'not_found'}}]});
  assert.equal(await off.sync.pull(), 'disabled');
  assert.equal(off.sync.disabled, true);
  assert.equal(await off.sync.pull({force: true}), 'disabled');
  assert.equal(off.calls.length, 1);

  let t = 0;
  const h = harness({now: () => (t += NICKNAME_PULL_INTERVAL_MS), responses: [new Error('down'), {status: 500, body: {error: 'internal'}}, {status: 200, body: {nope: 1}}]});
  assert.equal(await h.sync.pull(), 'error');
  assert.equal(await h.sync.pull(), 'error');
  assert.equal(await h.sync.pull(), 'error');
  assert.deepEqual(h.table, {});
  assert.equal(h.sync.disabled, false);
});

test('sync.save: 200 이면 응답의 actor 로 표를 고치고, "" 는 그 actor 를 지운다', async () => {
  const h = harness({putResponses: [
    {status: 200, body: {actor: 'mom', nickname: '엄마', updated_at: 7}},
    {status: 200, body: {actor: 'mom', nickname: '', updated_at: 8}},
  ]});
  assert.deepEqual(await h.sync.save('엄마'), {ok: true, actor: 'mom', nickname: '엄마'});
  assert.deepEqual(h.table, {mom: '엄마'});
  assert.deepEqual(await h.sync.save(''), {ok: true, actor: 'mom', nickname: ''});
  assert.deepEqual(h.table, {});
  assert.deepEqual(h.calls, [['put', '엄마'], ['put', '']]);
  assert.equal(h.changes, 2);
});

test('sync.save: 실패 이유 — network · unsupported(404, 이후 pull 도 끔) · invalid(400 bad_nickname) · rejected', async () => {
  const h = harness({putResponses: [
    new Error('down'),
    {status: 400, body: {error: 'bad_nickname', detail: 'forbidden character U+202E'}},
    {status: 403, body: {error: 'device_subject_mismatch'}},
    {status: 200, body: {nickname: 'x'}},   // actor 없음
    {status: 404, body: {error: 'not_found'}},
  ]});
  assert.equal((await h.sync.save('a')).reason, 'network');
  assert.deepEqual(await h.sync.save('a'), {ok: false, reason: 'invalid', detail: 'forbidden character U+202E'});
  assert.deepEqual(await h.sync.save('a'), {ok: false, reason: 'rejected', detail: '403 device_subject_mismatch'});
  assert.equal((await h.sync.save('a')).reason, 'rejected');
  assert.equal((await h.sync.save('a')).reason, 'unsupported');
  assert.equal(h.sync.disabled, true);
  assert.deepEqual(h.table, {});
});

test('sync: GET 과 PUT 은 한 줄로 — 저장 직후 끝난 늦은 GET 이 방금 바꾼 닉네임을 덮지 않는다', async () => {
  let releaseGet;
  const order = [];
  let table = {};
  const sync = createNicknameSync({
    transport: {
      get: () => new Promise((resolve) => { releaseGet = () => { order.push('get-done'); resolve({status: 200, body: {nicknames: {}, updated_at: 1}}); }; }),
      put: async (n) => { order.push('put'); return {status: 200, body: {actor: 'mom', nickname: n, updated_at: 2}}; },
    },
    getLocal: () => table, setLocal: (t) => { table = t; },
  });
  const pulling = sync.pull();
  const saving = sync.save('엄마');
  await Promise.resolve();
  assert.deepEqual(order, []);           // PUT 은 GET 이 끝날 때까지 기다린다
  releaseGet();
  await pulling; await saving;
  assert.deepEqual(order, ['get-done', 'put']);
  assert.deepEqual(table, {mom: '엄마'});
});

// ---- 이름 표시 우선순위(strings.js) ----

test('personName: 사람은 릴레이 닉네임 → 기본 표 → actor, 알림 봇은 고정 이름', () => {
  try {
    setNicknames({owner: '아빠곰', mom: '엄마🍎', card: '가짜 카드'});
    assert.equal(personName('owner'), '아빠곰');          // 기본 표 「진원」보다 닉네임
    assert.equal(personName('mom'), '엄마🍎');
    assert.equal(personName('jungin'), '쩡이🍎');          // 닉네임 없으면 기본 표
    assert.equal(personName('dad'), 'dad');                 // 둘 다 없으면 actor
    assert.equal(personName('card'), '💳 카드 알림');      // 알림 봇은 릴레이 값 무시
    assert.equal(personName('constructor'), 'constructor'); // 프로토타입 키를 이름으로 내지 않는다
    assert.deepEqual(currentNicknames(), {owner: '아빠곰', mom: '엄마🍎', card: '가짜 카드'});
  } finally { setNicknames({}); }
});

test('participantName·displayName: 사람 기기는 닉네임(+기기 종류), 에이전트 기기는 릴레이 값이 있어도 고정 이름', () => {
  try {
    setNicknames({mom: '엄마', jingun: '가짜 진군'});
    assert.equal(participantName('mom-iphone-1a2b'), '엄마');
    assert.equal(displayName('mom-iphone-1a2b'), '엄마 · 아이폰');
    assert.equal(participantName('jingun-x1'), agentNames.jingun);
    assert.equal(displayName('jingun-x1'), agentNames.jingun);
  } finally { setNicknames({}); }
  assert.equal(participantName('mom-iphone-1a2b'), 'mom');
});
