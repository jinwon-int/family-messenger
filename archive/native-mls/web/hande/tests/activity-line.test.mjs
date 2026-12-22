// 리디자인 4차 1a 활동 줄(#954 조각 ⑥): 타임라인 맨 아래 보낸이마다 한 줄 — 사람 「입력 중」, 에이전트 「생각하는 중 → 작업 중 → 대기 중」.
// DOM 없는 CI 용 — 순수 함수와 소스 규칙만.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { activityLineOf } from '../status-v1.js';
import { strings, typingPeople } from '../strings.js';

test('activityLineOf: 도구 줄 없는 Working 은 생각하는 중, 도구 줄은 작업 중, 결과 대기는 대기 중', () => {
  assert.deepEqual(activityLineOf('⏳ Working — 5s'), { kind: 'thinking', detail: '' });
  assert.deepEqual(activityLineOf('⏳ Waiting for progress — 30s'), { kind: 'thinking', detail: '' });
  assert.deepEqual(activityLineOf('⏳ Working — 9s | Bash: xcodebuild test'), { kind: 'working', detail: 'Bash: xcodebuild test' });
  assert.deepEqual(activityLineOf('⏳ Waiting for results · PR #947 CI'), { kind: 'waiting', detail: 'PR #947 CI' });
  assert.equal(activityLineOf(''), null);
});

test('typingPeople: 내 기기·같은 사람의 둘째 기기는 빼고, 1:1 방에서도 이름을 준다', () => {
  const me = { device: 'owner-ios-aaaaaa', actor: 'owner' };
  const out = typingPeople(['owner-android-bbbbbb', 'jeong-ios-cccccc', 'jeong-pc-dddddd'], me);
  assert.equal(out.length, 1);
  assert.equal(out[0].sender, 'jeong-ios-cccccc');
  assert.deepEqual(typingPeople([], me), []);
  assert.deepEqual(typingPeople(null, me), []);
});

test('문구: 입력 중 · 생각하는 중 · 작업 중 · 대기 중', () => {
  assert.deepEqual(strings.chat.activity, { typing: '입력 중', thinking: '생각하는 중', working: '작업 중', waiting: '대기 중' });
});

const ui = readFileSync(new URL('../ui.js', import.meta.url), 'utf8');
const app = readFileSync(new URL('../app.js', import.meta.url), 'utf8');

test('타임라인 맨 아래: status 줄 다음 입력 중, status 가 있는 보낸이의 입력 중은 뺀다', () => {
  assert.match(ui, /activityRows\(room\.statuses, room\.typingPeople\)/);
  const fn = ui.slice(ui.indexOf('function activityRows('));
  assert.match(fn.slice(0, fn.indexOf('\n}\n')), /filter\(\(p\) => !busy\.has\(p\.sender\)\)/);
});

test('활동 줄은 transient — 캐럿 · 새 메시지 배지 · 안 읽음에서 빠진다, aria-live 끔', () => {
  const fn = ui.slice(ui.indexOf('function activityRow('));
  const body = fn.slice(0, fn.indexOf('\n}\n'));
  assert.match(body, /bubble kind-status activity-line transient/);
  assert.match(body, /'aria-live': 'off'/);
});

test('활동 줄은 가로 한 줄 — .bubble 의 세로 쌓기와 에이전트 말풍선의 폭 78% 를 되돌리고, 긴 내용은 말줄임', () => {
  const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
  const rule = (selector) => css.match(new RegExp(`^${selector.replaceAll('.', '\\.')} \\{([^}]*)\\}`, 'm'))?.[1] ?? '';
  assert.match(rule('.bubble'), /flex-direction: column;/, '말풍선은 이름 → 본문을 세로로 쌓는다');
  assert.match(rule('.bubble.kind-status.activity-line'), /max-width: 100%; display: flex; flex-direction: row;/);
  // 클래스 셋이라 .bubble.agent:not(.report)(셋)와 같은 무게 — 뒤에 있어야 이긴다.
  assert.ok(css.indexOf('.bubble.kind-status.activity-line {') > css.indexOf('.bubble.agent:not(.report) {'));
  for (const part of ['name', 'detail']) assert.match(rule(`.activity-line .activity-${part}`), /min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap;/, part);
});

test('입력 중은 머리글이 아니라 활동 줄에만', () => {
  assert.doesNotMatch(ui, /'data-testid': 'typing'/);
  assert.match(app, /typingPeople: typingPeople\(S\.typing, \{device: app\.device, actor: app\.actor\}\)/);
});
