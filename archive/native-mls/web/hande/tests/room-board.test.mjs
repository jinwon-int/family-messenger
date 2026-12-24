// 목록 관제판(#954 조각 ⑤, 2026-12-22 「A 둘레」): 상태 한 칸 · 둘레 표지의 자리 · 내 차례 줄 · status 줄 나누기. 순수 함수와 소스 규칙만 — 그려진 모양은 list-round.test.mjs 가 본다.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { nextSpeechEnd, roomPreviewSlot, roomStatusKind } from '../ui.js';
import { activityOf, speechWait, SPEECH_SETTLE_MS } from '../status-v1.js';
import { ringSeats, strings } from '../strings.js';

test('activityOf: Working 은 작업 중 + 도구 줄, 결과 대기는 대기 중 + 대상', () => {
  assert.deepEqual(activityOf('⏳ Working — 10s | Bash: ls'), { kind: 'working', detail: 'Bash: ls' });
  assert.deepEqual(activityOf('⏳ Working — 5s'), { kind: 'working', detail: '' });
  assert.deepEqual(activityOf('⏳ Waiting for progress — 30s'), { kind: 'working', detail: '' });
  assert.deepEqual(activityOf('⏳ Waiting for results · PR #963 CI checks'), { kind: 'waiting', detail: 'PR #963 CI checks' });
  assert.deepEqual(activityOf('⏳ 대기 중 · PR #870 CI'), { kind: 'waiting', detail: 'PR #870 CI' });
  // #996: 턴이 끝난 뒤의 대기 글 — 분리 실행·백그라운드도 「대기 중」, 결과 줄이 앞에 와도 대기 줄을 찾는다.
  assert.deepEqual(activityOf('⏳ Running detached · fm-verify — 확인 (registered 20:42, up to 6h)'), { kind: 'waiting', detail: 'fm-verify — 확인 (registered 20:42, up to 6h)' });
  assert.deepEqual(activityOf('⏳ Running in background · task-1 (since 20:42; resumes automatically when done)'), { kind: 'waiting', detail: 'task-1 (since 20:42; resumes automatically when done)' });
  assert.deepEqual(activityOf('✅ CI green → continuing · PR #1351 CI (21:31)\n⏳ Waiting for results · PR #1351 merge queue'), { kind: 'waiting', detail: 'PR #1351 merge queue' });
  assert.deepEqual(activityOf('✅ detached job finished → continuing · a (20:37)\r\n⏳ Running detached · b'), { kind: 'waiting', detail: 'b' });
  assert.deepEqual(activityOf('⏳ Working — 3s | Bash: echo Waiting for results · x'), { kind: 'working', detail: 'Bash: echo Waiting for results · x' }, '턴 줄이 이긴다');
  assert.deepEqual(activityOf('⏳ Waiting for results · PR #1 CI\n⏳ Working — 3s | Read'), { kind: 'working', detail: 'Read' }, '턴 줄이 하나라도 있으면 작업 중');
  assert.deepEqual(activityOf('✅ CI green → continuing · X'), { kind: 'working', detail: '' }, '모르는 모양은 지금처럼 working');
  assert.equal(activityOf(''), null);
  assert.equal(activityOf('⏳ '), null);
  assert.equal(activityOf(null), null);
});

const slot = (room) => roomPreviewSlot({ preview: 'p', ...room });

test('roomStatusKind: 하나만 — 상태 알약 > 답변 필요 > 작업 중 > 새 글 > 대기 중 > 시각', () => {
  const answer = { mode: 'one', count: 2, number: 1, label: 'A' };
  const kind = (room) => roomStatusKind(room, slot(room));
  assert.equal(kind({ state: 'halted', unread: true, answer }), 'state');
  assert.equal(kind({ state: 'pending' }), 'state');
  assert.equal(kind({ state: 'joined', unread: true, answer, working: '⏳ Working' }), 'answer');
  assert.equal(kind({ state: 'joined', unread: true, working: '⏳ Working' }), 'working');
  assert.equal(kind({ state: 'joined', unread: true, working: '⏳ 대기 중 · PR #1 CI' }), 'unread');
  assert.equal(kind({ state: 'joined', unread: true }), 'unread');
  assert.equal(kind({ state: 'joined', working: '⏳ Working | Bash: ls' }), 'working');
  assert.equal(kind({ state: 'joined', working: '⏳ 대기 중 · PR #1 CI' }), 'waiting');
  assert.equal(kind({ state: 'joined', time: '방금' }), 'time');
});

test('말을 마쳤는가: 공유 벡터 speech-wait(iOS · Android 와 같다)', () => {
  const vectors = JSON.parse(readFileSync(new URL('../../../tests/fixtures/speech-wait-vectors.json', import.meta.url), 'utf8'));
  assert.equal(vectors.settle_ms, SPEECH_SETTLE_MS);
  assert.equal(vectors.cases.length, 11);
  const now = 1_800_000_000_000;
  for (const c of vectors.cases) assert.equal(speechWait({ agent: c.agent, waiting: c.waiting, at: c.age_ms === null ? null : now - c.age_ms }, now), c.wait_ms, c.name);
});

test('에이전트의 글 바로 뒤에는 아직 작업 중이다: 중간 글마다 상태가 바뀌었다 돌아오지 않는다', () => {
  const now = 1_800_000_000_000;
  const kind = (age, extra = {}) => { const room = { state: 'joined', unread: true, lastAgent: true, lastAt: now - age, ...extra }; return roomStatusKind(room, slot(room), now); };
  assert.equal(kind(2000), 'working');
  assert.equal(kind(2000, { unread: false }), 'working', '열어 둔 방도 같다');
  assert.equal(kind(10_000), 'unread');
  assert.equal(kind(10_000, { unread: false }), 'time');
  assert.equal(kind(2000, { working: '⏳ 대기 중 · PR #1 CI' }), 'unread', '대기 중이면 턴이 끝났다');
  assert.equal(kind(2000, { lastAgent: false }), 'unread', '사람의 글은 보내면 끝난 말이다');
  assert.equal(kind(2000, { answer: { mode: 'one', count: 2, number: 1, label: 'A' } }), 'answer');
  assert.equal(kind(2000, { state: 'halted' }), 'state');
});

test('nextSpeechEnd: 가장 먼저 말을 마칠 방까지, 말하는 방이 없으면 null', () => {
  const now = 1_800_000_000_000;
  const room = (age, extra = {}) => ({ state: 'joined', preview: 'p', unread: true, lastAgent: true, lastAt: now - age, ...extra });
  assert.equal(nextSpeechEnd([room(2000), room(7000), room(60_000)], now), 3000);
  assert.equal(nextSpeechEnd([room(2000, { lastAgent: false }), room(2000, { working: '⏳ 대기 중 · PR #1 CI' }), room(60_000)], now), null);
  assert.match(app, /const speechEnd = ui\.nextSpeechEnd\(rows\);\n\s+if \(speechEnd !== null\) app\.speechTimer = setTimeout\(render, speechEnd \+ 50\);/);
});

// 표지는 방 이름의 첫 글자가 아니라 「누가 있는 방인가」를 보인다. 사람 'p' · 에이전트 'a', 나는 늘 맨 앞(표지의 맨 아래 자리).
const ME = { device: 'owner-web-1a2b3c', actor: 'owner' };
const AGENTS = ['haram', 'nuri', 'daon', 'raon', 'maru', 'saeron'].map((name) => `bot-${name}`);   // 지어낸 이름
const PEOPLE = ['mom', 'dad', 'sis', 'bro', 'aunt'].map((name) => `${name}-iphone-1a2b3c`);

test('ringSeats: 나를 맨 앞에, 사람 · 에이전트 단위로(기기 단위가 아니다)', () => {
  assert.deepEqual(ringSeats([AGENTS[0], ME.device, 'owner-iphone-4d5e6f'], ME), ['p', 'a'], '내 PC 와 폰은 한 자리');
  assert.deepEqual(ringSeats([PEOPLE[0], 'mom-android-7a8b9c', ME.device], ME), ['p', 'p'], '가족의 기기 둘도 한 자리');
  assert.deepEqual(ringSeats([PEOPLE[0], ME.device, AGENTS[0], PEOPLE[1]], ME), ['p', 'p', 'a', 'p'], '나머지는 명단 순서');
  assert.deepEqual(ringSeats([], ME), ['p'], '명단을 아직 모르면 나만');
  assert.deepEqual(ringSeats(null), ['p']);
  assert.deepEqual(ringSeats(['archive-1', AGENTS[0], ME.device], ME), ['p', 'a'], '말하지 않는 기록 봇은 세지 않는다');
});

test('ringSeats: 많아도 다섯, 잘려도 사람이나 에이전트가 통째로 빠지지 않는다', () => {
  assert.deepEqual(ringSeats([ME.device, ...PEOPLE], ME), ['p', 'p', 'p', 'p', 'p']);
  assert.deepEqual(ringSeats([ME.device, ...PEOPLE, AGENTS[0]], ME), ['p', 'p', 'p', 'p', 'a'], '에이전트가 있는 방이 사람만 있는 방으로 보이지 않는다');
  assert.deepEqual(ringSeats([ME.device, ...AGENTS, PEOPLE[0]], ME), ['p', 'a', 'a', 'a', 'p'], '다른 사람이 있는 방이 나와 에이전트만 있는 방으로 보이지 않는다');
  assert.deepEqual(ringSeats([ME.device, AGENTS[0], ...PEOPLE], ME), ['p', 'a', 'p', 'p', 'p'], '이미 보이면 순서를 바꾸지 않는다');
});

test('문구: 작업 중 · 대기 중 · 내 차례 모음 · 표지 종류', () => {
  assert.equal(strings.rooms.working, '작업 중');
  assert.equal(strings.rooms.waiting, '대기 중');
  assert.equal(strings.rooms.turnTitle, '내 차례, 답을 기다리는 방');
  assert.equal(strings.rooms.turnWait('이'), '이 답을 기다립니다', '방 이름 뒤에 조사로 붙는다');
  assert.deepEqual(Object.keys(strings.rooms.kindLabel).sort(), ['agent', 'person', 'service']);
});

const ui = readFileSync(new URL('../ui.js', import.meta.url), 'utf8');
const app = readFileSync(new URL('../app.js', import.meta.url), 'utf8');

test('행: 왼쪽은 둘레 표지(불 세기 아님), 첫 줄 끝은 상태 한 칸', () => {
  const start = ui.indexOf('function roomListItem(');
  const body = ui.slice(start, ui.indexOf('\n}\n', start));
  assert.match(body, /const mark = roomRing\(room, \{ kind, status: order \? null : status, size: order \? 36 : 42 \}\);/, '순서를 바꾸는 동안에는 상태 글자가 없으므로 그림으로도 보이지 않는다');
  assert.doesNotMatch(body, /fireMark\(/, '오늘의 불 세기는 목록 행에서 뺀다(1e)');
  assert.match(body, /roomStatusCell\(status, room\)/);
});

test('「내 차례」 모음: 답변 필요 방만, 순서 편집 중에는 없음, 틀 서명 밖이라 따로 맞춘다', () => {
  assert.match(ui, /const turnRooms = editing \? \[\] : rooms\.filter\(\(room\) => roomPreviewSlot\(room\)\.kind === 'answer'\);/);
  const update = ui.slice(ui.indexOf('function updateListPane('));
  assert.match(update.slice(0, update.indexOf('\n}\n')), /querySelector\(':scope > \.turn-rooms'\)/);
});

test('app.js: 방 종류 — 알림 방 목록 · 서비스 봇 방 · 에이전트 1:1 · 그 밖', () => {
  assert.match(app, /const roomKind = \(roomId, roster\) => \(alertRooms\.has\(roomId\) \|\| roster\.some\(isServiceDevice\) \? 'service' : roster\.some\(isAgentDevice\) && isOneToOne\(roster\) \? 'agent' : 'person'\);/);
  assert.match(app, /const kind = roomKind\(roomId, S\.roster\);/, '목록 행의 표지');
  assert.match(app, /kind: roomKind\(app\.current, S\.roster\)/, '방 머리의 부제도 같은 판정을 쓴다');
  assert.match(app, /lastAgent: last\?\.isAgent === true && kind !== 'service'/, '에이전트가 올린 알림 뒤에 「작업 중」을 띄우지 않는다(#1244)');
  assert.match(app, /seats: ringSeats\(S\.roster, \{device: app\.device, actor: app\.actor\}\)/, '둘레의 자리는 방 명단에서 — 새로 묻거나 저장하지 않는다');
});
