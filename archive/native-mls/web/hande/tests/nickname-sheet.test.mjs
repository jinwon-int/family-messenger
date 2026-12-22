// #1077 ui.js — 설정 「내 이름」 칸과 닉네임 바꾸기 시트를 가짜 DOM 에 그려 본다(검사·저장 로직은 app.js · nicknames.js 몫).
// node --test archive/native-mls/web/hande/tests/nickname-sheet.test.mjs
import test, {after} from 'node:test';
import assert from 'node:assert/strict';
import {openSettingsSheet, openNicknameSheet} from '../ui.js';
import {strings} from '../strings.js';
import {installFakeDom} from './_fakes.mjs';

const dom = installFakeDom();
after(() => dom.restore());
// 가짜 DOM 에 없는 <dialog> 모달·focus 만 덧붙인다.
const create = dom.document.createElement;
dom.document.createElement = (tag) => {
  const node = create(tag);
  if (tag === 'dialog') {
    node.open = false;
    node.showModal = () => { node.open = true; };
    node.close = () => { node.open = false; };
  }
  node.focus = () => {};
  return node;
};

const byId = (root, id) => root.querySelector(`[data-testid="${id}"]`);
const settle = () => new Promise((resolve) => setTimeout(resolve, 0));
const settingsProps = (extra) => ({deviceId: 'mom-web-1', actor: 'mom', fingerprint: 'ab'.repeat(32), onCopyRegistration: () => true, onWipe: () => {}, onClose: () => {}, ...extra});
const submit = (dialog) => {
  const form = dialog.querySelector('form');
  for (const fn of form.listeners.get('submit')) fn({type: 'submit', preventDefault() {}});
};

test('설정 「내 이름」: 지금 이름과 「바꾸기」 — 누르면 설정을 닫고 onEditNickname', () => {
  const root = dom.document.createElement('div');
  dom.document.body.append(root);
  let opened = 0;
  openSettingsSheet(root, settingsProps({nickname: {name: '엄마🍎', supported: true}, onEditNickname: () => { opened += 1; }}));
  assert.equal(byId(root, 'nickname-current').textContent, '엄마🍎');
  assert.ok(root.textContent.includes(strings.settings2.myName));
  assert.ok(root.textContent.includes(strings.settings2.nicknameHint));
  byId(root, 'nickname-edit').click();
  assert.equal(opened, 1);
  assert.equal(root.querySelector('dialog'), null, '설정 시트는 닫힌다');
});

test('설정 「내 이름」: 릴레이가 모르면 버튼 대신 안내, nickname 을 안 주면 칸이 없다(예전 호출 그대로)', () => {
  const root = dom.document.createElement('div');
  dom.document.body.append(root);
  openSettingsSheet(root, settingsProps({nickname: {name: 'mom', supported: false}, onEditNickname: () => {}}));
  assert.equal(byId(root, 'nickname-edit'), null);
  assert.ok(root.textContent.includes(strings.settings2.nicknameUnsupported));
  root.replaceChildren();
  openSettingsSheet(root, settingsProps({}));
  assert.equal(byId(root, 'settings-nickname'), null);
  assert.equal(root.querySelector(`section[aria-label="${strings.settings2.myName}"]`), null);
});

test('닉네임 시트: 기본 이름이면 빈 입력칸·되돌리기 없음, 저장은 앞뒤 공백을 걷어 onSave 로 — 끝나면 닫힌다', async () => {
  const root = dom.document.createElement('div');
  dom.document.body.append(root);
  const saved = [];
  openNicknameSheet(root, {current: 'mom', custom: false, onSave: async (v) => { saved.push(v); }, onReset: () => {}, onClose: () => {}});
  const dialog = root.querySelector('dialog');
  const input = byId(dialog, 'nickname-input');
  assert.equal(input.getAttribute('value'), null);
  assert.equal(byId(dialog, 'nickname-reset'), null);
  assert.ok(dialog.textContent.includes(strings.nickname.title));
  input.value = '  엄마🍎 ';
  submit(dialog);
  await settle();
  assert.deepEqual(saved, ['엄마🍎']);
  assert.equal(root.querySelector('dialog'), null);
});

test('닉네임 시트: 저장이 던지면 시트 안에 그 문구를 보이고 열어 둔다', async () => {
  const root = dom.document.createElement('div');
  dom.document.body.append(root);
  openNicknameSheet(root, {current: 'mom', custom: false, onSave: async () => { throw new Error(strings.nickname.problem.long); }, onClose: () => {}});
  const dialog = root.querySelector('dialog');
  byId(dialog, 'nickname-input').value = '가'.repeat(21);
  submit(dialog);
  await settle();
  assert.ok(root.querySelector('dialog'), '열려 있다');
  const status = dialog.querySelector('[role="status"]');
  assert.equal(status.textContent, strings.nickname.problem.long);
  assert.equal(status.hidden, false);
});

test('닉네임 시트: 닉네임이 있으면 지금 값이 채워지고 「기본 이름으로 되돌리기」 — 실패하면 문구, 성공하면 닫힘', async () => {
  const root = dom.document.createElement('div');
  dom.document.body.append(root);
  let fail = true;
  let resets = 0;
  openNicknameSheet(root, {current: '엄마🍎', custom: true, onSave: async () => {}, onReset: async () => { resets += 1; if (fail) throw new Error(strings.nickname.network); }, onClose: () => {}});
  const dialog = root.querySelector('dialog');
  assert.equal(byId(dialog, 'nickname-input').getAttribute('value'), '엄마🍎');
  const reset = byId(dialog, 'nickname-reset');
  assert.equal(reset.textContent, strings.nickname.reset);
  reset.click();
  await settle();
  assert.equal(resets, 1);
  assert.ok(root.querySelector('dialog'));
  assert.equal(dialog.querySelector('[role="status"]').textContent, strings.nickname.network);
  assert.equal(reset.disabled, false);
  assert.equal(reset.textContent, strings.nickname.reset);
  fail = false;
  reset.click();
  await settle();
  assert.equal(resets, 2);
  assert.equal(root.querySelector('dialog'), null);
});

test('설정 「내 봇」(v1.1): 내가 주인인 봇마다 이름과 「바꾸기」 — 누르면 설정을 닫고 onEditBot(actor), 없으면 칸이 없다', () => {
  const root = dom.document.createElement('div');
  dom.document.body.append(root);
  const edited = [];
  openSettingsSheet(root, settingsProps({bots: [{actor: 'dungae', name: '등애🎭'}, {actor: 'sogyo', name: '소교✴️'}], onEditBot: (a) => edited.push(a)}));
  assert.ok(root.textContent.includes(strings.settings2.myBots));
  assert.ok(root.textContent.includes(strings.settings2.myBotsHint));
  assert.equal(byId(root, 'bot-name-dungae').textContent, '등애🎭');
  assert.equal(byId(root, 'bot-name-sogyo').textContent, '소교✴️');
  byId(root, 'bot-edit-sogyo').click();
  assert.deepEqual(edited, ['sogyo']);
  assert.equal(root.querySelector('dialog'), null, '설정 시트는 닫힌다');
  root.replaceChildren();
  openSettingsSheet(root, settingsProps({bots: [], onEditBot: () => {}}));
  assert.ok(!root.textContent.includes(strings.settings2.myBots));
  root.replaceChildren();
  openSettingsSheet(root, settingsProps({bots: [{actor: 'dungae', name: '등애'}]}));
  assert.equal(byId(root, 'settings-bot-dungae'), null, 'onEditBot 이 없으면 칸이 없다');
});

test('닉네임 시트(v1.1): title·hint·placeholder 를 주면 봇 문구로 — 저장은 같은 경로', async () => {
  const root = dom.document.createElement('div');
  dom.document.body.append(root);
  const saved = [];
  openNicknameSheet(root, {current: '등애🎭', custom: true, onClose: () => {}, onSave: async (v) => { saved.push(v); },
    onReset: async () => {}, title: strings.nickname.botTitle('등애🎭'), hint: strings.nickname.botHint, placeholder: strings.nickname.botPlaceholder});
  assert.ok(root.textContent.includes('「등애🎭」 이름 바꾸기'));
  assert.ok(root.textContent.includes(strings.nickname.botHint));
  assert.ok(byId(root, 'nickname-reset'), '주인이 정한 값이 있으면 되돌리기');
  const input = byId(root, 'nickname-input');
  assert.equal(input.getAttribute('value'), '등애🎭', '주인이 정한 지금 이름이 입력칸에');
  assert.equal(input.getAttribute('placeholder'), strings.nickname.botPlaceholder);
  input.value = ' 등애🌊 ';
  submit(root.querySelector('dialog'));
  await settle();
  assert.deepEqual(saved, ['등애🌊']);
});
