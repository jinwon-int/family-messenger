// agent-choices-v1(#620) 테스트: node --test archive/native-mls/web/hande/tests/agent-choices.test.mjs
// 판정은 세 앱 공유 벡터(archive/native-mls/tests/fixtures/agent-choices-vectors.json)를 그대로 돌린다.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parseChoices, choiceReply, composeChoice, composeDismiss, choiceState, choiceKeyAction, choiceKeyInput, choiceToggle, choiceAnswer, roomAnswerNeeded, roomAskNeeded, openTurn, openTurns, turnQuestion, choiceStatesOf, isDismissReply, DISMISS_TEXT, STICKY_SINCE_MS } from '../agent-choices.js';
import { installShortcuts } from '../shortcuts.js';

const vectors = JSON.parse(readFileSync(new URL('../../../tests/fixtures/agent-choices-vectors.json', import.meta.url), 'utf8'));

test('공유 벡터가 실렸다', () => {
  assert.ok(vectors.parse.length > 20);
  assert.ok(vectors.reply.length > 10);
  assert.ok(vectors.compose.length > 0);
});

// §6(#671 PR D): 머리줄 없는 목록은 끝에 있고 단서어가 있어도 카드가 아니다 — 옛 v1 벡터는 모두 null.
for (const v of vectors.parse) {
  test(`parse: ${v.name}`, () => {
    assert.equal(v.expected, null);
    assert.deepEqual(parseChoices(v.text), v.expected);
  });
}

// agent-choices-v2(#671): 에이전트가 `[답변 필요]` 머리줄로 명시한 블록.
test('공유 벡터 explicit 이 실렸다', () => {
  assert.ok(vectors.explicit.length > 10);
});

for (const v of vectors.explicit) {
  test(`explicit: ${v.name}`, () => {
    const got = parseChoices(v.text);
    assert.deepEqual(got, v.expected);
    // §1.7: 권장 번호 모두 — 기대값이 있으면 언제나 실려 있다(오름차순·중복 없음, 없으면 []).
    if (v.expected) assert.deepEqual(got.recommendedNumbers, v.expected.recommendedNumbers);
  });
}

test('공유 벡터 explicit 의 recommendedNumbers: 접두 (권장) 여럿이 실렸고, 접두 없는 권장 글자는 빠진다(#876)', () => {
  const cases = vectors.explicit.filter((v) => v.expected);
  assert.ok(cases.every((v) => Array.isArray(v.expected.recommendedNumbers)));
  assert.ok(cases.some((v) => v.expected.recommendedNumbers.length >= 2));
  for (const v of cases) {
    const nums = v.expected.recommendedNumbers;
    assert.deepEqual(nums, [...new Set(nums)].sort((a, b) => a - b), v.name);
    // recommended 는 그대로(하위 호환): 있으면 recommendedNumbers 안에 있고, 없으면 recommendedNumbers 도 비었다.
    if (v.expected.recommended === null) assert.deepEqual(nums, [], v.name);
    else assert.ok(nums.includes(v.expected.recommended), v.name);
    // #876: 알약은 언제나 라벨 앞의 `(권장)` 과 같이 다닌다 — 기대값 자체가 접두 규칙과 같아야 한다.
    assert.deepEqual(nums, v.expected.items.filter((it) => it.label.startsWith('(권장)')).map((it) => it.number), v.name);
    assert.equal(v.expected.recommended, nums[0] ?? null, v.name);
  }
  // 접두 없이 `권장` 글자만 든 라벨(부정·다른 뜻·옛 접미)이 벡터에 있고, 그 항목은 권장이 아니다.
  const bare = cases.flatMap((v) => v.expected.items
    .filter((it) => it.label.includes('권장') && !it.label.startsWith('(권장)'))
    .map((it) => ({ name: v.name, number: it.number, nums: v.expected.recommendedNumbers })));
  assert.ok(bare.length >= 6);
  for (const b of bare) assert.ok(!b.nums.includes(b.number), `${b.name} #${b.number}`);
});

// #671 PR B: `one` 모드 — 행 탭은 바꿔 고르기, 답에 번호가 여럿이면 답이 아니다(closed).
test('공유 벡터 toggle·answer 가 실렸다', () => {
  assert.ok(vectors.toggle.length >= 8);
  assert.ok(vectors.answer.length >= 8);
});

for (const v of vectors.toggle) {
  test(`toggle: ${v.mode} ${JSON.stringify(v.selected)} + ${v.number}`, () => {
    assert.deepEqual(choiceToggle(v.selected, v.number, v.mode), v.expected);
  });
}

for (const v of vectors.answer) {
  test(`answer: ${v.name}`, () => {
    assert.deepEqual(choiceAnswer(parseChoices(v.text), v.reply), v.expected);
  });
}

test('choiceState: one 모드에서 번호 둘을 보낸 글은 답이 아니다 — 카드는 열린 채 남는다(§9.1)', () => {
  const entries = [
    {key: 'a', kind: 'text', isAgent: true, isMe: false, body: '**[답변 필요]** 하나만 선택\n1. A\n2. B'},
    {key: 'b', kind: 'text', isAgent: false, isMe: true, body: '1, 2'},
  ];
  assert.equal(choiceState(entries, 0).state, 'open');
  entries[1].body = '2';
  assert.deepEqual(choiceState(entries, 0).numbers, [2]);
});

for (const v of vectors.reply) {
  test(`reply: ${JSON.stringify(v.text)} / ${v.count}`, () => {
    assert.deepEqual(choiceReply(v.text, v.count), v.expected);
  });
}

for (const v of vectors.compose) {
  test(`compose: ${JSON.stringify(v.numbers)} / ${JSON.stringify(v.labels)}`, () => {
    assert.equal(composeChoice(v.numbers, v.labels), v.expected);
  });
}

test('reply: compose 결과는 답 판정 B 로 다시 같은 번호가 된다(왕복)', () => {
  for (const v of vectors.compose) {
    assert.deepEqual(choiceReply(composeChoice(v.numbers, v.labels), v.labels.length), [...new Set(v.numbers)].sort((a, b) => a - b));
  }
  // 파싱한 선택지 라벨로도 왕복한다 — 라벨 안의 `.`·`[ ]`·숫자가 A 를 흔들지 않는다.
  const choices = parseChoices(vectors.explicit.find((v) => v.name === 'header many-mode (no 하나만) at the end').text);
  const labels = choices.items.map((it) => it.label);
  for (const numbers of [[1], [2, 3], [3, 1, 2]]) {
    assert.deepEqual(choiceReply(composeChoice(numbers, labels), labels.length), [...numbers].sort((a, b) => a - b));
  }
});

test('compose: 라벨이 없거나 빈 번호는 (내용 없음)', () => {
  assert.equal(composeChoice([2, 1], ['A']), '1. A\n2. (내용 없음)');
  assert.equal(composeChoice([], ['A']), '');
});

test('reply: 문자열이 아니거나 공백·점뿐이면 null', () => {
  assert.equal(choiceReply(null, 3), null);
  assert.equal(choiceReply('', 3), null);
  assert.equal(choiceReply(' . ', 3), null);
  assert.equal(choiceReply('1..', 3), null);   // 끝 `.` 은 하나만 지운다
  assert.equal(choiceReply('1 -2', 3), null);
  assert.equal(choiceReply('\n \t\n', 3), null);   // B: 공백뿐인 줄만 남으면 null
  assert.deepEqual(choiceReply('1. A\r\n3. C\r\n', 3), [1, 3]);   // B: CRLF
});

test('parse: 문자열이 아니거나 빈 글은 null', () => {
  assert.equal(parseChoices(''), null);
  assert.equal(parseChoices(null), null);
  assert.equal(parseChoices(undefined), null);
});

// ---- 상태(규격 §2) — app.js R.entries 모양 ----

const ASK = '어떻게 할까요?\n**[답변 필요]** 여러 개 선택 가능\n1. 유지\n2. (권장) 롤백\n3. 보류';
const agent = (key, body = ASK) => ({ key, kind: 'text', isAgent: true, isMe: false, body });
const mine = (key, body) => ({ key, kind: 'text', isAgent: false, isMe: true, body });
const other = (key, body) => ({ key, kind: 'text', isAgent: false, isMe: false, body });

test('state: 뒤에 메시지가 없으면 open', () => {
  const s = choiceState([other('a', '안녕'), agent('b')], 1);
  assert.equal(s.state, 'open');
  assert.equal(s.choices.items.length, 3);
  assert.equal(s.choices.recommended, 2);
  assert.deepEqual(s.choices.recommendedNumbers, [2]);
});

test('state: 시스템 줄만 뒤에 있으면 여전히 open', () => {
  const s = choiceState([agent('b'), { key: 'sys-1', kind: 'system', body: '알림' }], 0);
  assert.equal(s.state, 'open');
});

test('state: 바로 다음이 내 `N` 이면 answered([N]) + 라벨', () => {
  for (const reply of ['2', ' 2번 ', '2.', '2 번.']) {
    const s = choiceState([agent('b'), mine('c', reply)], 0);
    assert.equal(s.state, 'answered', reply);
    assert.deepEqual(s.numbers, [2]);
    assert.deepEqual(s.labels, ['(권장) 롤백']);
  }
});

test('state: 내 답이 여러 번호면 answered(오름차순 목록) + 라벨들(#624)', () => {
  for (const reply of ['1, 3', '3,1', '1 3', '1번, 3번', '3 → 1', '1/3/1']) {
    const s = choiceState([agent('b'), mine('c', reply)], 0);
    assert.equal(s.state, 'answered', reply);
    assert.deepEqual(s.numbers, [1, 3], reply);
    assert.deepEqual(s.labels, ['유지', '보류'], reply);
  }
  assert.equal(choiceState([agent('b'), mine('c', '1, 4')], 0).state, 'open');   // 하나라도 범위 밖이면 답이 아니다 — 열린 채(§9.1)
  assert.equal(choiceState([agent('b'), mine('c', '1,')], 0).state, 'open');
});

test('state: 카드가 보낸 줄 형식(compose)이 다음 내 글이면 answered(#624)', () => {
  const open = choiceState([agent('b')], 0);
  const sent = composeChoice([3, 1], open.choices.items.map((it) => it.label));
  assert.equal(sent, '1. 유지\n3. 보류');
  const s = choiceState([agent('b'), mine('c', sent)], 0);
  assert.equal(s.state, 'answered');
  assert.deepEqual(s.numbers, [1, 3]);
  assert.deepEqual(s.labels, ['유지', '보류']);
  // 라벨 글은 비교하지 않는다 — 손으로 친 `2. 아무 말` 도 answered([2]).
  assert.deepEqual(choiceState([agent('b'), mine('c', '2. 아무 말')], 0)?.numbers, [2]);
  assert.equal(choiceState([agent('b'), mine('c', '1. 유지\n그리고 빨리요')], 0).state, 'open');
});

test('state: 범위 밖 번호·다른 글·남의 글·첨부는 카드를 닫지 않는다(§9.1 — 옛 §2 는 closed)', () => {
  assert.equal(choiceState([agent('b'), mine('c', '4')], 0).state, 'open');
  assert.equal(choiceState([agent('b'), mine('c', '2번으로 할게')], 0).state, 'open');
  assert.equal(choiceState([agent('b'), other('c', '2')], 0).state, 'open');
  assert.equal(choiceState([agent('b'), { key: 'c', kind: 'attachment', isMe: true, body: '' }], 0).state, 'open');
});

test('state: 복호화 실패·시스템 줄은 건너뛴다(iOS 와 같다)', () => {
  assert.equal(choiceState([agent('b'), { key: 'c', kind: 'undecryptable', isMe: false, body: '' }], 0)?.state, 'open');
  assert.deepEqual(choiceState([agent('b'), { key: 's', kind: 'system', isMe: false, body: 'x' }, mine('c', '2')], 0)?.numbers, [2]);
});

test('state: 「바로 다음」이 아니어도 답이다 — 남의 글 뒤의 내 `N` 은 answered, by 는 그 글의 위치(§9.1)', () => {
  const s = choiceState([agent('b'), other('c', '저는 1'), mine('d', '1')], 0);
  assert.equal(s.state, 'answered');
  assert.deepEqual(s.numbers, [1]);
  assert.equal(s.by, 2);
});

test('state: 「답변 안 함」은 dismissed — 답과 가운데 먼저 온 것이 이긴다(§9.2)', () => {
  const s = choiceState([agent('b'), agent('x', '한 줄 더 보고합니다.'), mine('c', DISMISS_TEXT), mine('d', '1')], 0);
  assert.equal(s.state, 'dismissed');
  assert.equal(s.by, 2);
  assert.equal(s.choices.items.length, 3);
  assert.equal(choiceState([agent('b'), mine('c', '1'), mine('d', DISMISS_TEXT)], 0).state, 'answered');
  assert.equal(isDismissReply(DISMISS_TEXT), true);
  assert.equal(isDismissReply(undefined), false);
});

// §10 시작 시점 전(§9 시기)의 글 — 시각을 모르는 글은 §10 이다(§10.7).
const NINE = (e) => ({ ...e, ts: STICKY_SINCE_MS + 24 * 60 * 60 * 1000 });

test('state: 새 질문이 오면 앞 질문은 닫힌다 — 방에 열린 질문은 많아야 하나(§9.1, §10 시작 시점 전)', () => {
  const entries = [agent('a'), agent('p', '중간 보고'), agent('b', '**[답변 필요]** 하나만 선택\n1. 가\n2. 나')].map(NINE);
  assert.equal(choiceState(entries, 0), null);
  assert.equal(choiceState(entries, 2).state, 'open');
  assert.equal(openTurn(entries).key, 'b');
  assert.equal(choiceState([agent('a'), agent('q', '**[직접 답변]** 주소?')].map(NINE), 0), null);   // 직접 답변도 새 질문
});

test('state: §10 — 새 질문이 와도 앞 질문은 열려 있고, 도크·목록은 가장 오래된 것(§10.4 · §10.6)', () => {
  const entries = [agent('a'), agent('p', '중간 보고'), agent('b', '**[답변 필요]** 하나만 선택\n1. 가\n2. 나')];
  assert.equal(choiceState(entries, 0).state, 'open');
  assert.equal(choiceState(entries, 2).state, 'open');
  assert.equal(openTurn(entries).key, 'a');
  assert.deepEqual(openTurns(entries, 0).map((t) => t.key), ['a', 'b']);
  // 번호 없는 답은 가장 최근에 열린 질문(b)에 붙는다
  const answered = [...entries, mine('c', '2')];
  assert.equal(choiceState(answered, 0).state, 'open');
  assert.deepEqual(choiceState(answered, 2).numbers, [2]);
  const states = choiceStatesOf(answered);
  assert.equal(states.get(0).state, 'open');
  assert.equal(states.get(2).state, 'answered');
  assert.equal(states.has(1), false);
});

test('state: 시작 시점 전의 글은 옛 §2 그대로 — 바로 다음 글만 본다(§9.5)', () => {
  const old = { ...agent('a'), ts: STICKY_SINCE_MS - 1 };
  assert.equal(choiceState([old], 0).state, 'open');
  assert.equal(choiceState([old, agent('p', '한 줄 더')], 0), null);
  assert.equal(choiceState([old, mine('c', '잠깐'), mine('d', '1')], 0), null);
  assert.deepEqual(choiceState([old, mine('c', '2')], 0).numbers, [2]);
  assert.equal(choiceState([{ ...old, ts: STICKY_SINCE_MS }, agent('p', '한 줄 더')], 0).state, 'open');
  assert.equal(STICKY_SINCE_MS, Date.parse('2026-12-10T00:00:00+09:00'));
});

test('state: 선택지 없는 글·사람 글·에이전트 첨부는 null', () => {
  assert.equal(choiceState([agent('b', '작업을 끝냈습니다.')], 0), null);
  assert.equal(choiceState([{ ...agent('b'), isAgent: false }], 0), null);
  assert.equal(choiceState([{ ...agent('b'), kind: 'attachment' }], 0), null);
  assert.equal(choiceState([], 0), null);
});

test('state: 머리줄 없는 끝 목록은 단서어가 있어도 카드가 없다(§6, #671 PR D)', () => {
  assert.equal(choiceState([agent('b', '어떻게 할까요? 권장: 2번\n1. 유지\n2. 롤백\n3. 보류')], 0), null);
  assert.equal(choiceState([agent('b', '다음 단계\n1. 병합\n2. 보류'), mine('c', '1')], 0), null);
});

test('state: isMine 판정을 바꿔 끼울 수 있다(같은 사람의 다른 기기)', () => {
  const entries = [agent('b'), { key: 'c', kind: 'text', isAgent: false, isMe: false, sender: 'mom-iphone-1', body: '3' }];
  assert.equal(choiceState(entries, 0).state, 'open');   // 남의 글은 답이 아니다 — 열린 채
  const s = choiceState(entries, 0, (e) => e.sender?.startsWith('mom-'));
  assert.equal(s.state, 'answered');
  assert.deepEqual(s.numbers, [3]);
});

test('state: 같은 entry 의 본문이 바뀌면 다시 판정한다(메모 무효화)', () => {
  const e = agent('b');
  assert.equal(choiceState([e], 0).state, 'open');
  e.body = '끝났습니다.';
  assert.equal(choiceState([e], 0), null);
});

// ---- 배포 목록(build.sh)과 서비스 워커 프리캐시(sw-policy.js)에 빠지지 않았는지 ----

test('agent-choices.js 가 build.sh 배포 목록과 SHELL_ASSETS 에 있다', async () => {
  const { SHELL_ASSETS } = await import('../sw-policy.js');
  assert.ok(SHELL_ASSETS.includes('./agent-choices.js'));
  const build = readFileSync(new URL('../build.sh', import.meta.url), 'utf8');
  assert.match(build, /\sagent-choices\.js\s/);
});

// ---- 키보드 단축키(#629, 규격 §3.1) ----

test('공유 벡터 keys 가 실렸다', () => {
  assert.equal(vectors.keys.length, 18);
});

for (const v of vectors.keys) {
  test(`keys: ${v.name}`, () => {
    assert.deepEqual(choiceKeyAction(v.input, v.card), v.expected);
  });
}

const OPEN3 = {count: 3, selected: [], enabled: true};
const base = {key: 'digit', digit: null, alt: false, ctrl: false, meta: false, shift: false, composing: false};

test('keys: KeyboardEvent → 입력 — Mac ⌥+1(key ¡)도 code Digit1 로 숫자 1', () => {
  assert.deepEqual(choiceKeyInput({code: 'Digit1', key: '¡', altKey: true}), {...base, digit: 1, alt: true});
  assert.deepEqual(choiceKeyAction(choiceKeyInput({code: 'Digit1', key: '¡', altKey: true}), OPEN3), {action: 'toggle', number: 1});
});

test('keys: KeyboardEvent → 입력 — Numpad3 · Digit0/Numpad0 은 숫자가 아니다', () => {
  assert.deepEqual(choiceKeyInput({code: 'Numpad3', key: '3', altKey: true}), {...base, digit: 3, alt: true});
  assert.equal(choiceKeyInput({code: 'Digit0', key: 'º', altKey: true}).key, 'other');
  assert.equal(choiceKeyInput({code: 'Numpad0', key: '0', altKey: true}).key, 'other');
  assert.equal(choiceKeyInput({code: 'KeyA', key: '1', altKey: true}).key, 'other');   // key 가 '1' 이어도 code 로 본다
});

test('keys: KeyboardEvent → 입력 — Enter·NumpadEnter 는 enter, 수정키는 그대로', () => {
  assert.deepEqual(choiceKeyInput({code: 'Enter', key: 'Enter', altKey: true}), {...base, key: 'enter', alt: true});
  assert.equal(choiceKeyInput({code: 'NumpadEnter', key: 'Enter'}).key, 'enter');
  assert.deepEqual(choiceKeyInput({code: 'Digit2', key: '@', altKey: true, ctrlKey: true, metaKey: true, shiftKey: true}),
    {...base, digit: 2, alt: true, ctrl: true, meta: true, shift: true});
});

test('keys: KeyboardEvent → 입력 — isComposing / keyCode 229 는 조합 중(null)', () => {
  assert.equal(choiceKeyInput({code: 'Digit1', key: '1', altKey: true, isComposing: true}).composing, true);
  assert.equal(choiceKeyInput({code: 'Digit1', key: 'Process', altKey: true, keyCode: 229}).composing, true);
  assert.equal(choiceKeyAction(choiceKeyInput({code: 'Digit1', key: '1', altKey: true, keyCode: 229}), OPEN3), null);
  assert.equal(choiceKeyInput({}).key, 'other');
});

/** document 캡처 단계 리스너를 흉내 낸다 — 캡처 리스너가 stopPropagation 하면 대상(작성창)·버블 리스너는 돌지 않는다. */
function fakeDoc() {
  const listeners = [];
  return {
    listeners,
    defaultView: null, activeElement: null,
    addEventListener: (type, fn, capture) => listeners.push({type, fn, capture: Boolean(capture)}),
    removeEventListener: (type, fn, capture) => {
      const i = listeners.findIndex((l) => l.type === type && l.fn === fn && l.capture === Boolean(capture));
      if (i >= 0) listeners.splice(i, 1);
    },
    dispatch(init, targetHandler) {
      const event = {defaultPrevented: false, stopped: false, target: {tagName: 'TEXTAREA'}, ...init,
        preventDefault() { this.defaultPrevented = true; }, stopPropagation() { this.stopped = true; }};
      for (const l of listeners.filter((x) => x.type === 'keydown' && x.capture)) { l.fn(event); if (event.stopped) return event; }
      targetHandler?.(event);
      if (event.stopped) return event;
      for (const l of listeners.filter((x) => x.type === 'keydown' && !x.capture)) l.fn(event);
      return event;
    },
  };
}

function shortcutHarness({card = {count: 3, selected: [], enabled: true}, roomId = 'r1'} = {}) {
  const doc = fakeDoc();
  const root = {ownerDocument: doc, querySelector: () => null, querySelectorAll: () => []};
  const calls = [];
  const state = {card};
  const uninstall = installShortcuts(root, {
    document: doc, matchMedia: () => ({matches: false}),
    openRoom: () => {}, openRooms: () => {}, currentRoomId: () => roomId,
    openChoiceCard: () => (state.card ? {
      card: () => state.card,
      toggle: (n) => calls.push(['toggle', n]),
      submit: () => calls.push(['send']),
    } : null),
  });
  // 작성창(ui.js buildComposer)의 Enter 전송 — defaultPrevented 면 건너뛴다.
  const composer = (event) => {
    if (event.defaultPrevented || event.key !== 'Enter' || event.shiftKey || event.isComposing || event.keyCode === 229) return;
    event.preventDefault();
    calls.push(['composer-send']);
  };
  return {doc, calls, state, uninstall, press: (init) => doc.dispatch(init, composer)};
}

test('shortcuts: ⌥1 은 카드 토글 — preventDefault, 작성창으로 가지 않는다', () => {
  const h = shortcutHarness();
  const event = h.press({key: '¡', code: 'Digit1', altKey: true});
  assert.deepEqual(h.calls, [['toggle', 1]]);
  assert.equal(event.defaultPrevented, true);
});

test('shortcuts: ⌥Enter(체크 있음)는 카드 보내기만 — 작성창 Enter 전송은 돌지 않는다', () => {
  const h = shortcutHarness({card: {count: 3, selected: [2], enabled: true}});
  const event = h.press({key: 'Enter', code: 'Enter', altKey: true});
  assert.deepEqual(h.calls, [['send']]);
  assert.equal(event.defaultPrevented, true);
});

test('shortcuts: ⌥Enter(체크 없음)·Enter·⌥4(k=3)·카드 없음은 가로채지 않는다(기존 동작)', () => {
  const h = shortcutHarness();
  assert.equal(h.press({key: 'Enter', code: 'Enter', altKey: true}).defaultPrevented, true);   // 작성창이 평소처럼 보냄
  assert.deepEqual(h.calls, [['composer-send']]);
  h.calls.length = 0;
  h.press({key: 'Enter', code: 'Enter'});
  assert.deepEqual(h.calls, [['composer-send']]);
  h.calls.length = 0;
  assert.equal(h.press({key: '¢', code: 'Digit4', altKey: true}).defaultPrevented, false);
  h.state.card = null;
  assert.equal(h.press({key: '¡', code: 'Digit1', altKey: true}).defaultPrevented, false);
  assert.deepEqual(h.calls, []);
});

test('shortcuts: 조합 중·AltGr(Ctrl+Alt)·잠긴 카드·방 없음은 가로채지 않는다', () => {
  const h = shortcutHarness();
  assert.equal(h.press({key: '1', code: 'Digit1', altKey: true, isComposing: true}).defaultPrevented, false);
  assert.equal(h.press({key: '1', code: 'Digit1', altKey: true, ctrlKey: true}).defaultPrevented, false);
  h.state.card = {count: 3, selected: [1], enabled: false};
  assert.equal(h.press({key: '1', code: 'Digit1', altKey: true}).defaultPrevented, false);
  assert.deepEqual(h.calls, []);
  const none = shortcutHarness({roomId: null});
  assert.equal(none.press({key: '1', code: 'Digit1', altKey: true}).defaultPrevented, false);
  assert.deepEqual(none.calls, []);
});

test('shortcuts: 해제하면 캡처 리스너도 떨어진다', () => {
  const h = shortcutHarness();
  assert.ok(h.doc.listeners.some((l) => l.capture));
  h.uninstall();
  assert.equal(h.doc.listeners.length, 0);
});

// §6.1(ccc-node#2700): 알림 전용 서비스 봇(플릿 알림) 글의 명시 블록도 카드 — ok/hold 를 눌러 고른다.
const FLEET = '#69pgri ⏰ 재통지 1/3 #6c9kzj (action, 15분 전 알림, 회신 없음) — 아래에서 고르거나 `ok 6c9kzj` 또는 `hold 6c9kzj`로 답하면 멈춥니다(남은 재통지 2회). 상세: 릴레이 호스트 fleet_alerts_receipt.py --queue <큐> 6c9kzj\n\n[답변 필요] 하나만 선택\n1. ok 6c9kzj\n2. hold 6c9kzj';
const fleet = (key, body = FLEET) => ({ key, kind: 'text', isAgent: false, isService: true, isMe: false, body });

test('state: 서비스 봇의 명시 블록(플릿 ok/hold)은 하나만 카드, 카드가 보내는 줄로 answered', () => {
  const s = choiceState([fleet('a')], 0);
  assert.equal(s.state, 'open');
  assert.equal(s.choices.mode, 'one');
  assert.deepEqual(s.choices.items.map((it) => it.label), ['ok 6c9kzj', 'hold 6c9kzj']);
  const sent = composeChoice([2], s.choices.items.map((it) => it.label));
  assert.equal(sent, '2. hold 6c9kzj');
  assert.deepEqual(choiceState([fleet('a'), mine('b', sent)], 0).numbers, [2]);
});

test('state: 서비스 봇이라도 머리줄 없는 목록·사람 글은 카드가 없다', () => {
  assert.equal(choiceState([fleet('a', '알림입니다\n1. 하나\n2. 둘')], 0), null);
  assert.equal(choiceState([{ ...fleet('a'), isService: false }], 0), null);   // 사람 글
});

// ---- #1009 「답변 안 함」 판정(규격 §9.2) — 공유 벡터 dismiss ----
test('공유 벡터 dismiss 가 실렸다', () => {
  assert.ok(vectors.dismiss.length >= 18);
  assert.ok(vectors.dismiss.some((v) => v.expected === true) && vectors.dismiss.some((v) => v.expected === false));
  assert.equal(vectors.stickySince, STICKY_SINCE_MS);
});

for (const v of vectors.dismiss) {
  test(`dismiss: ${JSON.stringify(v.text)} → ${v.expected}`, () => {
    assert.equal(isDismissReply(v.text), v.expected);
  });
}

// ---- #1009 「답변 안 함」 보낼 글(규격 §9.2) — 공유 벡터 dismissCompose ----
test('공유 벡터 dismissCompose 가 실렸다', () => {
  assert.ok(vectors.dismissCompose.length >= 6);
  assert.ok(vectors.dismissCompose.some((v) => v.question?.kind === 'choice') && vectors.dismissCompose.some((v) => v.question?.kind === 'ask'));
});

for (const v of vectors.dismissCompose) {
  test(`dismissCompose: ${v.name}`, () => {
    const sent = composeDismiss(v.question);
    assert.equal(sent, v.expected);
    assert.equal(isDismissReply(sent), true, '보낸 글은 다시 「답변 안 함」으로 판정된다(왕복)');
  });
}

test('dismissCompose: 선택 카드의 인용 줄에는 선택지 라벨이 실리지 않는다 — 승인 문구가 내 글에 들어가지 않게', () => {
  const body = '**[답변 필요]** 하나만 선택\n1. (권장) #39 relay 머지\n2. 보류';
  const choices = parseChoices(body);
  const sent = composeDismiss({kind: 'choice', mode: choices.mode, count: choices.items.length});
  assert.equal(sent, '> [답변 필요] 하나만 선택 · 2개\n답변 안 함');
  for (const item of choices.items) assert.equal(sent.includes(item.label), false, item.label);
  assert.equal(sent.includes('relay 머지'), false);
  // 인용 꼴로 보낸 글이 카드를 dismissed 로 닫는다 — 답 판정(번호)으로 읽히지 않는다.
  const st = choiceState([agent('a', body), agent('p', '중간 보고'), mine('d', sent)], 0);
  assert.equal(st.state, 'dismissed');
  assert.equal(st.by, 2);
  assert.equal(choiceAnswer(choices, sent), null);
});

test('dismissCompose: 직접 답변을 인용 꼴로 닫으면 방의 차례가 사라진다', () => {
  const ask = '**[직접 답변]** 서버 주소를 알려 주세요.';
  const sent = composeDismiss({kind: 'ask', ask: '서버 주소를 알려 주세요.'});
  assert.equal(openTurn([agent('a', ask), agent('p', '중간 보고'), mine('d', sent)]), null);
  assert.equal(composeDismiss(undefined), DISMISS_TEXT);
});

// ---- #1009 답할 때까지 열림(규격 §9.1) — 공유 벡터 stickyState: {state, numbers?, by?} 만 비교한다 ----
test('공유 벡터 stickyState 가 실렸다', () => {
  assert.ok(vectors.stickyState.length >= 35);
  for (const state of ['open', 'answered', 'dismissed']) assert.ok(vectors.stickyState.some((v) => v.expected?.state === state), state);
  assert.ok(vectors.stickyState.some((v) => v.expected === null));
  assert.ok(vectors.stickyState.some((v) => v.entries.some((e) => typeof e.ts === 'number' && e.ts < STICKY_SINCE_MS)));
});

for (const v of vectors.stickyState) {
  test(`stickyState: ${v.name}`, () => {
    const st = choiceState(v.entries, v.index);
    const got = st === null ? null : {state: st.state, ...(st.numbers ? {numbers: st.numbers} : {}), ...(st.by === undefined ? {} : {by: st.by})};
    assert.deepEqual(got, v.expected);
  });
}

// ---- #870 방 목록 「답변 필요」(규격 §7 · §9.4) — 공유 벡터 stickyRoomList ----
// 옛 묶음 roomList·roomListAsk 는 iOS·Android 가 §9 로 옮겨 올 때까지 그 두 앱이 쓴다(#1009) — 웹은 더 돌리지 않는다.
test('공유 벡터 stickyRoomList 가 실렸다', () => {
  assert.ok(vectors.stickyRoomList.length >= 20);
  assert.ok(vectors.stickyRoomList.some((v) => v.expected === null));
  assert.ok(vectors.stickyRoomList.some((v) => v.expected && v.expected.mode === 'many'));
});

for (const v of vectors.stickyRoomList) {
  test(`stickyRoomList: ${v.name}`, () => {
    assert.deepEqual(roomAnswerNeeded(v.entries), v.expected);
  });
}

test('roomAnswerNeeded: 배열이 아니면 null', () => {
  assert.equal(roomAnswerNeeded(undefined), null);
  assert.equal(roomAnswerNeeded(null), null);
});

// ---- 4차-3 결정 4(#954) 방 목록 「답변 필요」 — 직접 답변(규격 §7.1 · §9.3) — 공유 벡터 stickyRoomListAsk ----
test('공유 벡터 stickyRoomListAsk 가 실렸다', () => {
  assert.ok(vectors.stickyRoomListAsk.length >= 15);
  assert.ok(vectors.stickyRoomListAsk.some((v) => v.expected === null));
  assert.ok(vectors.stickyRoomListAsk.some((v) => v.expected && typeof v.expected.ask === 'string'));
});

for (const v of vectors.stickyRoomListAsk) {
  test(`stickyRoomListAsk: ${v.name}`, () => {
    assert.deepEqual(roomAskNeeded(v.entries), v.expected);
  });
}

// 옛 묶음의 「질문 글 하나만 있는 방」 사례는 §9 에서도 같은 답이다 — 판정(머리줄·표시 줄 읽기)이 바뀌지 않았는지 지킨다.
for (const v of vectors.roomListAsk.filter((x) => x.entries.length <= 1)) {
  test(`roomListAsk(한 글짜리): ${v.name}`, () => {
    assert.deepEqual(roomAskNeeded(v.entries), v.expected);
  });
}

test('roomAskNeeded: 배열이 아니면 null, 같은 글은 다시 훑지 않아도 같은 답', () => {
  assert.equal(roomAskNeeded(undefined), null);
  assert.equal(roomAskNeeded(null), null);
  const entries = [{kind: 'text', body: '**[직접 답변]** 주소?', isAgent: true, isService: false, isMe: false}];
  assert.deepEqual(roomAskNeeded(entries), {ask: '주소?'});
  assert.deepEqual(roomAskNeeded(entries), {ask: '주소?'});
  entries[0].body = '이제 질문 없음';
  assert.equal(roomAskNeeded(entries), null, 'cache follows an edited body');
});

test('열린 카드가 있으면 카드가 앞선다(호출 쪽 순서 — app.js roomRow)', () => {
  const entries = [{kind: 'text', body: '**[직접 답변]** 주소?\n\n**[답변 필요]** 하나만 선택\n1. A\n2. B', isAgent: true, isService: false, isMe: false, ts: STICKY_SINCE_MS + 1}];
  assert.equal(roomAnswerNeeded(entries)?.label, 'A');
  assert.deepEqual(roomAskNeeded(entries), {ask: '주소?'});
});

// ---- #1039 질문 관리번호 · 여러 질문 열림(규격 §10) — 공유 벡터 multiState · multiRoomList · quoteRef · quoteCompose · supersede ----
import { questionStates, roomQuestions, quoteRef, composeQuoted, supersedeOf, ALERT_SINCE_MS, MULTI_SINCE_MS, STALE_MS } from '../agent-choices.js';

test('공유 벡터 §10 묶음이 실렸고 상수가 같다', () => {
  assert.equal(vectors.multiSince, MULTI_SINCE_MS);
  assert.equal(vectors.multiStaleMs, STALE_MS);
  assert.ok(vectors.multiState.length >= 40);
  assert.ok(vectors.multiRoomList.length >= 8);
  assert.ok(vectors.quoteRef.length >= 15);
  assert.ok(vectors.quoteCompose.length >= 10);
  assert.ok(vectors.supersede.length >= 20);
  for (const state of ['open', 'answered', 'dismissed', 'superseded', 'closed']) {
    assert.ok(vectors.multiState.some((v) => v.expected.some((s) => s.state === state)), state);
  }
  // §9 묶음은 §10 시작 시점 전의 글이어야 §9 기대값으로 남는다(§10.7)
  for (const group of ['stickyState', 'stickyRoomList', 'stickyRoomListAsk']) {
    for (const v of vectors[group]) for (const e of v.entries) assert.ok(typeof e.ts === 'number' && e.ts < MULTI_SINCE_MS, `${group}: ${v.name}`);
  }
});

for (const v of vectors.multiState) {
  test(`multiState: ${v.name}`, () => {
    assert.deepEqual(questionStates(v.entries), v.expected);
    // choiceState 도 같은 답(선택 카드만 — closed·superseded 는 null)
    for (const s of v.expected) {
      const st = choiceState(v.entries, s.index);
      if (st === null) { assert.ok(s.state === 'closed' || s.state === 'superseded' || !parseChoices(v.entries[s.index].body), `${s.index} ${s.state}`); continue; }
      assert.equal(st.state, s.state);
      if (s.numbers) assert.deepEqual(st.numbers, s.numbers);
      if ('by' in s) assert.equal(st.by, s.by);
    }
  });
}

for (const v of vectors.multiRoomList) {
  test(`multiRoomList: ${v.name}`, () => {
    assert.deepEqual(roomQuestions(v.entries, v.now), v.expected);
  });
}

// ---- #1269 플릿 알림 카드: 알림 번호마다 따로 열림(규격 §11) — 공유 벡터 alertState · alertRoomList ----
test('공유 벡터 §11 묶음이 실렸고 시작 시점이 같다', () => {
  assert.equal(vectors.alertSince, ALERT_SINCE_MS);
  assert.ok(vectors.alertState.length >= 20);
});
for (const v of vectors.alertState) {
  test(`alertState: ${v.name}`, () => {
    assert.deepEqual(questionStates(v.entries), v.expected);
    const cards = choiceStatesOf(v.entries);
    for (const s of v.expected) if (parseChoices(v.entries[s.index].body)) assert.equal(cards.get(s.index)?.state, s.state === 'closed' ? undefined : s.state);
  });
}
for (const v of vectors.alertRoomList) test(`alertRoomList: ${v.name}`, () => assert.deepEqual(roomQuestions(v.entries, v.now), v.expected));

for (const v of vectors.quoteRef) {
  test(`quoteRef: ${JSON.stringify(v.text)}`, () => {
    assert.deepEqual(quoteRef(v.text), v.expected);
  });
}

for (const v of vectors.quoteCompose) {
  test(`quoteCompose: ${v.name}`, () => {
    const got = composeQuoted({ name: v.sender, seq: v.seq, question: v.question, body: v.body });
    assert.equal(got, v.expected);
    if (v.seq != null) assert.deepEqual(quoteRef(got), { seq: v.seq, body: v.body });   // 왕복(§10.3)
  });
}

for (const v of vectors.supersede) {
  test(`supersede: ${JSON.stringify(v.text)}`, () => {
    assert.deepEqual(supersedeOf(v.text), v.expected);
  });
}

// §7.3(#1174): 「내 차례」 하나를 화면에서 부르는 한 줄 — 고르는 방식과 개수가 아니라 질문 글. 목록 미리보기가 쓴다.
test('공유 벡터 turnQuestion 이 실렸다', () => {
  assert.ok(vectors.turnQuestion.length >= 17);
  for (const start of ['direct answer', 'approval', 'choice:']) assert.ok(vectors.turnQuestion.some((v) => v.name.startsWith(start)), start);
  for (const v of vectors.turnQuestion) assert.doesNotMatch(v.expected, /답변 필요|하나만|여러 개|\(권장\)/, v.name);
});

for (const v of vectors.turnQuestion) {
  test(`turnQuestion: ${v.name}`, () => {
    const [turn] = openTurns(v.entries);
    assert.ok(turn, '열린 차례가 있는 벡터');
    assert.equal(turnQuestion(turn, v.entries), v.expected);
    assert.equal(turnQuestion(turn, v.entries), v.expected, '두 번째는 기억해 둔 값 — 같은 답');
  });
}

test('turnQuestion: 글이 고쳐지면(같은 entry, 다른 body) 다시 읽는다 · 차례가 없거나 글을 모르면 던지지 않는다', () => {
  const v = vectors.turnQuestion.find((x) => x.name.startsWith('choice: request in the paragraph above'));
  const entries = structuredClone(v.entries);
  const [turn] = openTurns(entries);
  assert.equal(turnQuestion(turn, entries), v.expected);
  entries[turn.index].body = entries[turn.index].body.replace(v.expected, '아이콘을 골라 주세요.');
  assert.equal(turnQuestion(turn, entries), '아이콘을 골라 주세요.');
  assert.equal(turnQuestion(null, entries), '');
  assert.equal(turnQuestion({ kind: 'approval' }), '');
  assert.equal(turnQuestion(turn), turn.label.replace('(권장) ', ''), '글 목록을 못 받으면 대표 선택지');
});
