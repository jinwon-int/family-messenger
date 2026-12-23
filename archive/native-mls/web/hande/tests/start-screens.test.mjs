// 「A 둘레」 시작 화면(2026-12-22, #1174) — 이름 · 등록 · 여는 중 · 열지 못함을 실제 ui.js 로 가짜 DOM 에 그려 본다.
// 등록의 지문 여덟 줄은 승인하는 기기와 한 줄씩 맞춰 보는 곳이라, 두 화면이 같은 번호로 같은 값을 보여야 한다.
// 「이름 다시 입력」(#1021)과 이름 불일치 안내(#1031)를 언제 넘기는지는 app-start 가 보고, 받으면 어떻게 보이는지는 여기서 본다.
import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import * as ui from '../ui.js';
import { strings, fingerprintRows, formatTime } from '../strings.js';
import { installFakeDom } from './_fakes.mjs';

const dom = installFakeDom();
after(() => dom.restore());

const read = (name) => readFileSync(new URL(`../${name}`, import.meta.url), 'utf8');
const css = read('styles.css');
const rules = css.slice(css.indexOf('/* ===== 토큰 끝 ===== */')).replace(/\/\*[\s\S]*?\*\//g, '');

const noop = () => {};
const FINGERPRINT = '3f9a0c7e5b2d41a8c6e09f7d1b3a5c2e84d6f0a1927b3c5d6e8f0a2b4c6d8e1f';
const UNTIL = Date.parse('2026-12-22T08:15:00Z');
const host = () => { const root = dom.document.createElement('div'); dom.document.body.replaceChildren(root); return root; };
const byId = (node, id) => node.querySelector(`[data-testid="${id}"]`);
/** 없는지 본다. assert.equal(node, null) 은 틀렸을 때 가짜 DOM 을 통째로 찍느라 멈춘다. */
const absent = (node, message) => assert.ok(node === null, message ?? '없어야 할 것이 있다');
const texts = (nodes) => nodes.map((node) => node.textContent);
const fire = (node, type) => { for (const fn of node.listeners.get(type) ?? []) fn({ type, target: node, preventDefault: noop }); };
const classes = (node) => (node.getAttribute('class') ?? '').split(/\s+/).filter(Boolean);

const nameScreen = (props = {}) => { const root = host(); ui.renderActorSetup(root, { onSubmit: noop, ...props }); return root; };
const enrollProps = (more = {}) => ({ deviceId: 'owner-web-9f8e7d', actor: 'owner', fingerprint: FINGERPRINT, subject: 'owner@example.com', registrationJson: '{"device_id":"owner-web-9f8e7d"}',
  waiting: true, lastCheckedAt: '17:05', onCopy: noop, onCheck: noop, onWipe: noop, onRechoose: noop, mode: 'sibling', expiresAt: UNTIL, ...more });
const enroll = (more = {}, root = host()) => { ui.renderEnroll(root, enrollProps(more)); return root; };
/** 맨 아래 단추들: 주 단추 · 옆 단추 · 그 아래 글자 단추. */
const foot = (root) => {
  const row = root.querySelector('.start-foot');
  const own = row.childNodes.filter((node) => node.tagName === 'BUTTON');
  return { main: texts(own.filter((node) => classes(node).includes('primary'))), side: texts(own.filter((node) => classes(node).includes('aside'))), more: texts(row.querySelectorAll('.start-more > button')) };
};
const press = (root, label) => {
  const found = root.querySelectorAll('.start-foot button').filter((node) => node.textContent === label);
  assert.equal(found.length, 1, `「${label}」 단추는 하나`);
  found[0].click();
};

test('네 화면은 같은 틀이다: 화면 하나에 머리 → 내용 → 맨 아래 단추 줄, 이름 · 등록 · 오류 화면에는 hande 를 쓰지 않는다', () => {
  const screens = {
    name: nameScreen(),
    enroll: enroll(),
    fatal: (() => { const root = host(); ui.renderFatal(root, { detail: '까닭\n\n기록', onRetry: noop, onWipe: noop }); return root; })(),
  };
  for (const [name, root] of Object.entries(screens)) {
    const main = root.querySelectorAll('main');
    assert.equal(main.length, 1, name);
    assert.deepEqual(classes(main[0]), ['start'], name);
    const screen = main[0].childNodes[0];
    assert.ok(classes(screen).includes('start-screen'), name);
    assert.equal(screen.querySelectorAll('h1').length, 1, `${name}: 제목 하나`);
    assert.equal(screen.getAttribute('aria-labelledby'), screen.querySelector('h1').getAttribute('id'), `${name}: 제목이 화면 이름`);
    assert.ok(classes(screen.childNodes.at(-1)).includes('start-foot'), `${name}: 단추 줄이 맨 아래`);
    absent(root.querySelector('.wordmark'), name);
    assert.ok(!root.textContent.includes(strings.wordmark), name);
  }
});

test('단계 막대: 「1 이름」 「2 등록」 — 지난 칸과 지금 칸만 켜지고, 화면 읽기에는 한 문장으로 들린다', () => {
  for (const [root, on, label] of [[nameScreen(), [true, false], '2단계 중 1단계'], [enroll(), [true, true], '2단계 중 2단계']]) {
    const bar = root.querySelector('.step-bar');
    assert.equal(bar.getAttribute('role'), 'img');
    assert.equal(bar.getAttribute('aria-label'), label);
    assert.deepEqual(texts(bar.querySelectorAll('span')), ['1 이름', '2 등록']);
    assert.deepEqual(bar.querySelectorAll('span').map((span) => classes(span).includes('on')), on);
  }
});

// ---- 이름 ----

test('이름: 틀리면 칸과 까닭을 함께 켜고 커서를 돌려준다. 다시 적으면 거둔다', () => {
  const sent = [];
  const root = nameScreen({ onSubmit: (actor) => sent.push(actor) });
  const form = root.querySelector('form'), input = byId(root, 'actor-input'), field = root.querySelector('.field'), feedback = root.querySelector('.feedback');
  assert.ok(dom.document.activeElement === input, '열리면 바로 적는다');
  assert.equal(field.classList.contains('invalid'), false);
  assert.equal(input.getAttribute('aria-invalid'), null);
  assert.equal(feedback.childNodes.length, 0);
  for (const wrong of ['엄마', 'a', '1mom', 'mom!', 'm'.repeat(17), '', 'two words']) {
    input.value = wrong; dom.document.activeElement = null;
    fire(form, 'submit');
    assert.deepEqual(sent, [], wrong);
    assert.equal(field.classList.contains('invalid'), true, wrong);
    assert.equal(input.getAttribute('aria-invalid'), 'true');
    assert.equal(feedback.textContent, strings.onboarding.actorInvalid);
    assert.equal(feedback.getAttribute('role'), 'alert');
    assert.ok(feedback.querySelector('svg'), '색만이 아니라 느낌표로도 알린다');
    assert.ok(dom.document.activeElement === input, '고칠 칸으로 돌아간다');
    fire(input, 'input');
    assert.equal(field.classList.contains('invalid'), false, '다시 적으면 거둔다');
    assert.equal(input.getAttribute('aria-invalid'), null);
    assert.equal(feedback.childNodes.length, 0);
  }
});

test('이름: 앞뒤 빈칸을 떼고 소문자로 넘긴다. 처음부터 온 까닭도 같은 자리에 보이고, 처리 중에는 칸과 단추가 꺼진다', () => {
  const sent = [];
  const root = nameScreen({ onSubmit: (actor) => sent.push(actor) });
  for (const value of [' Mom ', 'JIYU2', 'ab', 'm'.repeat(16)]) { byId(root, 'actor-input').value = value; fire(root.querySelector('form'), 'submit'); }
  assert.deepEqual(sent, ['mom', 'jiyu2', 'ab', 'm'.repeat(16)]);
  assert.equal(byId(root, 'actor-submit').textContent, strings.actor.button);

  const failed = nameScreen({ error: '이름을 저장하지 못했습니다.' });
  assert.equal(failed.querySelector('.field').classList.contains('invalid'), true);
  assert.equal(failed.querySelector('.feedback').textContent, '이름을 저장하지 못했습니다.');

  const busy = nameScreen({ busy: true });
  assert.equal(byId(busy, 'actor-input').disabled, true);
  assert.equal(byId(busy, 'actor-submit').disabled, true);
  assert.equal(byId(busy, 'actor-submit').textContent, strings.actor.busy);
});

test('이름: 「한 번 정하면 바꿀 수 없어요」는 늘 보이고 긴 설명은 접혀 있다. 칸은 그 줄과 까닭을 함께 읽어 준다', () => {
  const root = nameScreen();
  const fold = root.querySelector('details');
  assert.ok(!fold.open, '접힌 채');
  assert.equal(fold.querySelector('summary').textContent, strings.onboarding.actorHint);
  assert.equal(fold.querySelector('.fold-body').textContent, strings.onboarding.actorDetail);
  const input = byId(root, 'actor-input');
  const described = input.getAttribute('aria-describedby').split(' ');
  assert.deepEqual(described, [fold.querySelector('summary').getAttribute('id'), root.querySelector('.feedback').getAttribute('id')]);
  assert.equal(root.querySelector('label').getAttribute('for'), input.getAttribute('id'));
  assert.ok(root.textContent.includes(strings.onboarding.declaration));
  assert.deepEqual(foot(root), { main: [strings.actor.button], side: [], more: [] });
});

// ---- 여는 중 · 열지 못함 ----

test('여는 중: 큰 둘레 그림과 hande, 한 줄. 도는 그림도 움직임도 없다', () => {
  for (const [props, line] of [[{}, strings.app.starting], [{ message: strings.app.deriving }, strings.app.deriving]]) {
    const root = host();
    ui.renderStarting(root, props);
    const main = root.querySelector('main');
    assert.deepEqual(classes(main), ['start', 'opening']);
    assert.ok(main.querySelector('svg.ring-big'));
    assert.equal(main.querySelector('.wordmark').textContent, strings.wordmark);
    assert.equal(main.querySelector('.wordmark').getAttribute('aria-label'), strings.appName);
    assert.equal(main.querySelector('p').textContent, line);
    assert.equal(main.querySelector('p').getAttribute('role'), 'status');
    absent(main.querySelector('button'));
  }
  assert.doesNotMatch(rules, /\.(opening|start)[^{}]*\{[^}]*\b(animation|transition):/);
  assert.doesNotMatch(rules, /spinner|@keyframes spin\b/);
});

test('열지 못함: 첫 문단은 읽을 글, 빈 줄 뒤는 보낼 기록. 「다시 시도」가 주 단추이고 지우기는 그 옆에 위험 단추로', () => {
  const draw = (props) => { const root = host(); ui.renderFatal(root, props); return root; };
  const root = draw({ detail: `${strings.app.storageUnavailable('응답 없음')}\n\n최근 기록:\n17:05:01 저장소 응답 없음\n기기 owner-web-1a2b3c`, onRetry: noop, onWipe: noop });
  assert.equal(root.querySelector('h1').textContent, strings.fatal.title);
  assert.equal(root.querySelector('.start-head p').textContent, '이 기기에 저장된 대화를 열지 못했습니다. 다시 시도해도 안 되면 아래 기록을 운영자에게 보내 주세요.');
  assert.equal(root.querySelector('pre').textContent, '원인: 응답 없음\n\n최근 기록:\n17:05:01 저장소 응답 없음\n기기 owner-web-1a2b3c', '기록은 한 글자도 버리지 않는다');
  assert.equal(root.querySelector('section').getAttribute('role'), 'alert');
  assert.deepEqual(foot(root), { main: [strings.fatal.retry], side: [strings.fatal.wipe], more: [] });
  assert.ok(classes(byId(root, 'fatal-wipe')).includes('danger'));

  const calls = [];
  const both = draw({ detail: '까닭', onRetry: () => calls.push('retry'), onWipe: () => calls.push('wipe'), wipeLabel: strings.fatal.wipeStores });
  absent(both.querySelector('pre'), '기록이 없으면 빈 칸을 그리지 않는다');
  press(both, strings.fatal.retry); press(both, strings.fatal.wipeStores);
  assert.deepEqual(calls, ['retry', 'wipe']);

  assert.deepEqual(foot(draw({ detail: '까닭', onRetry: noop })), { main: [strings.fatal.retry], side: [], more: [] }, '지울 수 없는 경우에는 단추도 없다');
  absent(draw({ onRetry: noop }).querySelector('.start-head p'), '까닭이 없으면 빈 줄도 없다');
});

// ---- 등록 ----

test('등록: 지문 여덟 줄이 한 칸에, 승인하는 기기의 시트와 같은 번호 · 같은 값으로 나온다', () => {
  const lines = (root) => root.querySelectorAll('.fp-list .fp-row').map((row) => [row.querySelector('.fp-n').textContent, row.querySelector('.fp-v').textContent]);
  const root = enroll();
  const list = byId(root, 'enroll-fingerprint');
  assert.equal(list.getAttribute('data-fingerprint'), FINGERPRINT);
  assert.equal(root.querySelectorAll('.fp-list').length, 1);
  assert.equal(lines(root).length, 8);
  assert.deepEqual(lines(root), fingerprintRows(FINGERPRINT).map((value, index) => [String(index + 1), value]));
  absent(list.querySelector('button'), '이 화면에서는 읽기만 한다');
  assert.equal(root.querySelector('.device-caption code').textContent, 'owner-web-9f8e7d', '지문 아래의 기기 이름(접힌 등록 정보에도 같은 글자가 있다)');

  const approve = host();
  ui.openApproveSheet(approve, { mode: 'relay', candidate: { deviceId: 'owner-web-9f8e7d', fingerprint: FINGERPRINT, createdAt: UNTIL - 600_000, expiresAt: UNTIL }, onApprove: noop, onReject: noop, onClose: noop });
  assert.deepEqual(lines(approve), lines(root));
});

test('등록: 지금 문제를 푸는 일이 주 단추다 — 상태마다 단추의 자리와 하는 일', () => {
  const s = strings.enroll, t = strings.onboarding, startOver = strings.wipe.confirm;
  const states = {
    '다른 기기의 승인을 기다림': [{ onOpenApprove: noop }, { main: [s.checkNow], side: [t.shareRegistration], more: [s.openApprove, s.rechoose, s.wipe] }],
    '운영자의 승인을 기다림': [{ mode: 'operator', expiresAt: null, onRechoose: null }, { main: [s.checkNow], side: [t.shareRegistration], more: [s.wipe] }],
    '이름이 다름': [{ actor: 'ownr', actorMismatch: ['owner'], onOpenApprove: noop }, { main: [s.rechoose], side: [s.checkNow], more: [t.shareRegistration, s.openApprove, s.wipe] }],
    '이름이 다른데 고칠 수 없음': [{ actor: 'ownr', actorMismatch: ['owner'], onRechoose: null }, { main: [s.checkNow], side: [t.shareRegistration], more: [s.wipe] }],
    '이미 쓴 기기 이름': [{ mode: 'id-taken', onRechoose: null }, { main: [startOver], side: [t.shareRegistration], more: [s.checkNow] }],
    '폐기된 기기': [{ mode: 'revoked', onRechoose: null }, { main: [startOver], side: [t.shareRegistration], more: [] }],
  };
  const does = { [s.checkNow]: 'check', [t.shareRegistration]: 'copy', [s.openApprove]: 'approve', [s.rechoose]: 'rechoose', [s.wipe]: 'wipe', [startOver]: 'wipe' };
  for (const [state, [props, expected]] of Object.entries(states)) {
    const calls = [];
    const record = { onCheck: () => calls.push('check'), onCopy: () => calls.push('copy'), onWipe: () => calls.push('wipe'),
      onOpenApprove: props.onOpenApprove ? () => calls.push('approve') : null, onRechoose: props.onRechoose === null ? null : () => calls.push('rechoose') };
    const root = enroll({ ...props, ...record });
    assert.deepEqual(foot(root), expected, state);
    for (const label of Object.values(expected).flat()) { calls.length = 0; press(root, label); assert.deepEqual(calls, [does[label]], `${state}: ${label}`); }
    const danger = root.querySelectorAll('.start-more > button').filter((node) => classes(node).includes('danger-text'));
    assert.deepEqual(texts(danger), expected.more.filter((label) => label === s.wipe), `${state}: 지우기만 위험색`);
  }
});

test('등록: 기다리는 동안에는 무엇을 기다리는지와 언제까지 · 마지막 확인을 적고, 멈춘 상태에는 기다린다고 하지 않는다', () => {
  const line = (props) => enroll(props).querySelector('.enroll-status');
  const t = strings.onboarding, until = `${formatTime(UNTIL)}까지`;
  assert.equal(line({}).querySelector('strong').textContent, t.enrollWaitingSibling);
  assert.equal(line({}).querySelector('.sub').textContent, `${until}. 마지막 확인 17:05`);
  assert.equal(line({}).getAttribute('role'), 'status');
  assert.equal(line({ lastCheckedAt: null }).querySelector('.sub').textContent, until);
  assert.equal(line({ mode: 'operator' }).querySelector('strong').textContent, t.enrollWaitingOperator);
  assert.equal(line({ mode: 'operator' }).querySelector('.sub').textContent, '마지막 확인 17:05', '운영자를 기다릴 때는 끝나는 시각이 없다');
  assert.equal(line({ mode: 'operator', waiting: false }).querySelector('strong').textContent, strings.enroll.notWaiting);
  absent(line({ mode: 'operator', lastCheckedAt: null }).querySelector('.sub'), '적을 것이 없으면 빈 줄도 없다');
  assert.equal(line({}).querySelectorAll('.seat-dot').length, 3);
  for (const mode of ['id-taken', 'revoked']) {
    const root = enroll({ mode, onRechoose: null });
    absent(root.querySelector('.enroll-status'), mode);
    absent(root.querySelector('.seat-dots'), mode);
    assert.ok(!/기다리는 중|마지막 확인/.test(root.textContent), mode);
  }
});

test('#869 등록: 폐기 · 이미 쓴 이름은 까닭을 안내 상자로 알린다. 폐기된 기기에는 「승인합니다」라고 하지 않는다', () => {
  const s = strings.enroll;
  const taken = (reason) => byId(enroll({ mode: 'id-taken', takenReason: reason, onRechoose: null }), 'enroll-id-taken');
  assert.equal(taken(null).textContent, s.idTaken);
  assert.equal(taken('fingerprint').textContent, s.idTakenFingerprint);
  assert.equal(taken(null).getAttribute('role'), 'alert');
  const revoked = enroll({ mode: 'revoked', onRechoose: null });
  assert.equal(byId(revoked, 'enroll-revoked').textContent, s.revoked);
  assert.equal(byId(revoked, 'enroll-revoked').getAttribute('role'), 'alert');
  assert.ok(!revoked.textContent.includes(strings.onboarding.enrollLine));
  for (const props of [{}, { mode: 'operator' }]) {
    const root = enroll(props);
    assert.ok(root.textContent.includes(strings.onboarding.enrollLine));
    absent(root.querySelector('.warn-box'));
  }
  for (const [mode, own] of [['id-taken', 'enroll-id-taken'], ['revoked', 'enroll-revoked']]) {
    const root = enroll({ mode, onRechoose: null });
    assert.deepEqual(root.querySelectorAll('.warn-box').map((box) => box.getAttribute('data-testid')), [own]);
    assert.equal(byId(root, 'enroll').getAttribute('data-mode'), mode);
  }
  assert.equal(enroll({ error: '서버가 답하지 않습니다.' }).querySelector('.warn-box').textContent, '서버가 답하지 않습니다.');
});

test('#1031 등록: 이름 불일치 안내는 이름들이 올 때만 — 두 이름을 굵게, 기다리는 줄 대신, 마지막 확인은 기기 이름 옆에', () => {
  const s = strings.enroll;
  absent(byId(enroll(), 'enroll-actor-mismatch'), '기본은 안내 없음');
  absent(byId(enroll({ actorMismatch: [] }), 'enroll-actor-mismatch'), '이름이 없으면 안내도 없다');
  const root = enroll({ actor: 'mom', actorMismatch: ['dad', 'mother'] });
  const box = byId(root, 'enroll-actor-mismatch');
  assert.equal(box.textContent, s.actorMismatch('mom', ['dad', 'mother']));
  assert.deepEqual(texts(box.querySelectorAll('strong')), ['mom', 'dad, mother']);
  assert.equal(box.getAttribute('role'), 'status');
  absent(root.querySelector('.start-wait'), '내 기기로는 승인할 수 없으니 기다린다고 하지 않는다');
  assert.equal(root.querySelector('.device-caption .enroll-status').textContent, '마지막 확인 17:05');
});

test('#1021 · #1031 등록: 되풀이 확인은 확인 시각만 고치고, 「이름 다시 입력」이나 안내가 뒤늦게 와도 나타난다', () => {
  const root = enroll({ onRechoose: null });
  const card = byId(root, 'enroll'), fold = root.querySelector('details');
  fold.open = true;
  const share = root.querySelector('.start-foot .aside');
  share.focus();
  enroll({ onRechoose: null, lastCheckedAt: '17:06', expiresAt: UNTIL + 60_000 }, root);
  assert.ok(byId(root, 'enroll') === card, '같은 화면을 그대로 쓴다');
  assert.ok(fold.open, '펼친 줄이 접히지 않는다');
  assert.ok(dom.document.activeElement === share, '포커스가 남는다');
  assert.equal(root.querySelector('.enroll-status .sub').textContent, `${formatTime(UNTIL + 60_000)}까지. 마지막 확인 17:06`);

  absent(byId(root, 'enroll-rechoose'), '넘겨받지 않으면 단추도 없다');
  enroll({ lastCheckedAt: '17:07' }, root);
  assert.ok(byId(root, 'enroll') !== card);
  assert.equal(byId(root, 'enroll-rechoose').textContent, strings.enroll.rechoose);
  enroll({ actorMismatch: ['mother'] }, root);
  assert.ok(byId(root, 'enroll-actor-mismatch'));
  const wrong = byId(root, 'enroll');
  enroll({ actorMismatch: ['mother'], lastCheckedAt: '17:09' }, root);
  assert.ok(byId(root, 'enroll') === wrong);
  assert.equal(root.querySelector('.enroll-status').textContent, '마지막 확인 17:09');
  enroll({ actorMismatch: ['mother', 'dad'] }, root);
  assert.ok(byId(root, 'enroll-actor-mismatch').textContent.includes('mother, dad'), '이름이 바뀌면 다시 그린다');
  assert.equal(root.querySelectorAll('main').length, 1, '화면은 늘 하나');
});

test('등록: 되풀이 확인 뒤에도 단추는 가장 최근에 받은 일을 한다', () => {
  const calls = [];
  const from = (tag) => ({ onCopy: () => calls.push(`${tag} copy`), onCheck: () => calls.push(`${tag} check`), onOpenApprove: () => calls.push(`${tag} approve`), onRechoose: () => calls.push(`${tag} rechoose`), onWipe: () => calls.push(`${tag} wipe`) });
  const root = enroll(from('처음'));
  const card = byId(root, 'enroll');
  enroll({ ...from('다음'), lastCheckedAt: '17:06' }, root);
  assert.ok(byId(root, 'enroll') === card);
  for (const button of root.querySelectorAll('.start-foot button')) button.click();
  assert.deepEqual(calls.sort(), ['다음 approve', '다음 check', '다음 copy', '다음 rechoose', '다음 wipe']);
});

test('등록: 접힌 「자세히」 하나에 승인받는 법과 운영자용 정보가 모두 있고, 복사가 안 되면 직접 고를 수 있다', async () => {
  const s = strings.enroll;
  for (const [mode, body, title] of [['sibling', s.siblingBody, s.operatorDetails], ['operator', s.body, strings.onboarding.operatorInfo], ['id-taken', s.body, strings.onboarding.operatorInfo], ['revoked', s.body, strings.onboarding.operatorInfo]]) {
    const root = enroll({ mode });
    assert.equal(root.querySelectorAll('details').length, 1, mode);
    const fold = root.querySelector('details');
    assert.ok(!fold.open);
    assert.equal(fold.querySelector('summary').textContent, strings.onboarding.more);
    assert.equal(fold.querySelector('.fold-body > p').textContent, body);
    assert.equal(fold.querySelector('h2').textContent, title);
    assert.deepEqual(fold.querySelectorAll('.fact').map((row) => texts(row.childNodes)), [[s.actorLabel, 'owner'], [s.subjectLabel, 'owner@example.com']]);
    assert.equal(fold.querySelector('pre').textContent, '{"device_id":"owner-web-9f8e7d"}');
    assert.equal(fold.querySelector('pre').getAttribute('tabindex'), '0', '키보드로도 고른다');
  }
  assert.ok(enroll({ subject: null }).textContent.includes(s.subjectUnknown));
  let copied = 0;
  const button = enroll({ onCopy: async () => { copied += 1; return false; } }).querySelector('.json-block button');
  assert.equal(button.textContent, s.copyRegistration);
  button.click();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(copied, 1);
  assert.equal(button.textContent, strings.app.copyFailed, '복사하지 못하면 그 자리에서 알린다');
});

test('화면에는 기술값(403 …)을 내지 않는다', () => {
  for (const props of [{}, { mode: 'operator' }, { mode: 'operator', waiting: false }, { mode: 'id-taken' }, { mode: 'revoked' }, { actorMismatch: ['mother'] }]) {
    assert.doesNotMatch(enroll(props).textContent, /403|device_subject_mismatch/);
  }
});

// ---- 모양(styles.css) ----

test('모양: 폰은 화면 전체를 쓰고 단추가 맨 아래, PC 는 가운데 520 카드', () => {
  assert.match(rules, /\n\.start-screen \{ flex: 1; display: flex; flex-direction: column;/);
  assert.match(rules, /\n\.start-foot \{[^}]*margin-top: auto; \}/);
  assert.match(rules, /@media \(min-width: 720px\) \{\s*main\.start \{ align-items: center; justify-content: center;[^}]*\}\s*\.start-screen \{ flex: none; width: min\(100%, 520px\);[^}]*border-radius: var\(--radius-l\); background: var\(--surface-raised\); \}/);
  assert.match(rules, /#app:has\(> main\.start\) > \.status\.toast \{ top: [^;]+; bottom: auto; \}/, '맨 아래 단추를 토스트가 가리지 않는다');
});

test('모양: 공용 입력칸 규칙은 우선순위가 낮다 — 높이 50, 포커스, 오류, 꺼짐이 모두 이긴다', () => {
  // 선택자에 :not([type=…]) 셋을 그대로 쓰면 (0,3,1) 이 되어 뒤의 규칙이 모두 졌다: 포커스가 빠진 오류 칸이 보통 칸처럼 보였다.
  assert.match(rules, /\ninput:where\(:not\(\[type="checkbox"\], \[type="radio"\], \[type="file"\]\)\), textarea \{\s*width: 100%;/);
  assert.doesNotMatch(rules, /input:not\([^)]*\):not\(/);
  const at = (rule) => { const index = rules.indexOf(rule); assert.ok(index > 0, rule); return index; };
  const base = at('\ninput:where(');
  for (const rule of ['\n.field > input[name] { min-height: 50px; }', '\ninput:disabled, textarea:disabled {', '\n.field.invalid input, .field.invalid input:focus { border-color: var(--warn);']) assert.ok(at(rule) > base, rule);
});

test('index.html: 스크립트가 오기 전의 한 줄은 여는 중 화면과 같은 글이고, 스크립트가 꺼진 안내도 그 자리에 있다', () => {
  const html = read('index.html');
  const app = html.slice(html.indexOf('<div id="app"'), html.indexOf('</body>'));
  assert.ok(app.includes(`>${strings.app.starting}</p>`));
  assert.match(app, /^<div id="app"[^>]*>[\s\S]*<noscript>[\s\S]*<\/noscript>[\s\S]*<\/div>/);
});
