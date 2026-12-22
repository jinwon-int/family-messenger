// 「A 둘레」 시트(2026-12-22, #1174) — 시트가 모두 같은 틀을 쓰는지, 그 안에서 하던 일이 그대로 되는지 실제 ui.js 로 가짜 DOM 에 그려 본다.
// 새 기기 승인의 「여덟 줄을 모두 눌러야 켜진다」와 「경고 · 다릅니다는 늘 보인다」는 대충 승인하는 것을 막는 장치라 줄이지 않는다.
// 이름 바꾸기 시트는 nickname-sheet, 테마 그림의 모양과 색은 theme-parts 가 본다.
import test, { after, mock } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import * as ui from '../ui.js';
import { strings, fingerprintRows } from '../strings.js';
import { installFakeDom } from './_fakes.mjs';

const dom = installFakeDom();
after(() => dom.restore());

const read = (name) => readFileSync(new URL(`../${name}`, import.meta.url), 'utf8');
const css = read('styles.css');
const rules = css.slice(css.indexOf('/* ===== 토큰 끝 ===== */')).replace(/\/\*[\s\S]*?\*\//g, '');

const noop = () => {};
const FINGERPRINT = '3f9a0c7e5b2d41a8c6e09f7d1b3a5c2e84d6f0a1927b3c5d6e8f0a2b4c6d8e1f';
const ME = 'owner-web-1a2b3c', NEW = 'owner-android-7b8c9d';
const host = () => { const root = dom.document.createElement('div'); dom.document.body.replaceChildren(root); return root; };
const byId = (node, id) => node.querySelector(`[data-testid="${id}"]`);
/** 없는지 본다. assert.equal(node, null) 은 틀렸을 때 가짜 DOM 을 통째로 찍느라 멈춘다. */
const absent = (node, message) => assert.ok(node === null, message ?? '없어야 할 것이 있다');
const labelled = (node, label) => node.querySelectorAll('button').find((button) => button.getAttribute('aria-label') === label);
const top = (root) => root.querySelectorAll('dialog').at(-1);
const texts = (nodes) => nodes.map((node) => node.textContent);
const settle = () => new Promise((resolve) => setImmediate(resolve));
const submit = (dialog) => { for (const fn of dialog.querySelector('form').listeners.get('submit')) fn({ type: 'submit', preventDefault: noop }); };
const change = (input, patch) => { Object.assign(input, patch); for (const fn of input.listeners.get('change')) fn({ type: 'change', target: input }); };

const settingsProps = (more = {}) => ({ deviceId: ME, actor: 'owner', fingerprint: FINGERPRINT, subject: 'owner@example.com', origin: 'hande.example.com', policyRevision: 42,
  onCopyRegistration: noop, onOpenApprove: noop, onOpenDevices: noop, onWipe: noop, theme: 'night', onTheme: noop, rescan: true, onRescan: noop,
  nickname: { name: '오너', supported: true }, onEditNickname: noop, bots: [{ actor: 'haram', name: '하람✴️' }], onEditBot: noop, ...more });
const candidate = (more = {}) => ({ deviceId: NEW, fingerprint: FINGERPRINT, createdAt: 1_797_000_000_000, expiresAt: 1_797_000_600_000, ...more });
const approveProps = (more = {}) => ({ mode: 'relay', candidate: candidate(), onApprove: noop, onReject: noop, ...more });
const device = (deviceId, more = {}) => ({ deviceId, actor: 'owner', status: 'active', registrar: false, isSelf: false, fingerprint: FINGERPRINT, grant: false, release: false, lastRegistrar: false, ...more });

const SHEETS = {
  menu: (root, onClose) => ui.openMenuSheet(root, { items: [{ label: strings.menu.settings, icon: 'menu', run: noop }], onClose }),
  share: (root, onClose) => ui.openShareSheet(root, { title: '정리 결과', targets: [{ roomId: 'nuri', name: '누리✳️', kind: 'agent', seats: ['p', 'a'] }], onPick: noop, onClose }),
  notify: (root, onClose) => ui.openNotifySheet(root, { onCopyLogs: noop, onClose }),
  settings: (root, onClose) => ui.openSettingsSheet(root, settingsProps({ onClose })),
  nickname: (root, onClose) => ui.openNicknameSheet(root, { current: '오너', custom: true, onSave: noop, onReset: noop, onClose }),
  join: (root, onClose) => ui.openJoinSheet(root, { onSubmit: noop, onClose }),
  create: (root, onClose) => ui.openCreateSheet(root, { onSubmit: noop, onClose }),
  invite: (root, onClose) => ui.openInviteSheet(root, { roomId: 'family', roomName: '🏠 가족', members: [ME, 'mom-iphone-7a8b9c'], selfDevice: ME, onInvite: noop, onRemove: noop, onClose }),
  approve: (root, onClose) => ui.openApproveSheet(root, approveProps({ onClose })),
  'approve(paste)': (root, onClose) => ui.openApproveSheet(root, { onOffer: noop, onApprove: noop, onClose }),
  devices: (root, onClose) => ui.openDevicesSheet(root, { view: { canSign: true, actor: 'owner', devices: [device(ME)] }, onGrant: noop, onRelease: noop, onClose }),
  consent: (root, onClose) => ui.openConsentSheet(root, { agentNames: ['하람✴️'], onConsent: noop, onClose }),
  confirm: (root, onClose) => ui.openConfirmSheet(root, { title: strings.wipe.title, body: strings.wipe.warning, confirmLabel: strings.wipe.confirm, tone: 'danger', onConfirm: noop, onClose }),
};

test('시트는 모두 같은 틀이다: 머리(제목 · ✕) → 본문 → 맨 아래 단추 줄, 아래에 「닫기」 단추가 없다', () => {
  for (const [name, open] of Object.entries(SHEETS)) {
    const root = host();
    open(root, noop);
    const dialog = root.querySelector('dialog');
    assert.ok(dialog.open, `${name}: 모달로 열린다`);
    const frame = dialog.querySelector('form') ?? dialog;
    const [head] = dialog.children;
    assert.ok(head.matches('header.sheet-head'), `${name}: 머리가 맨 위`);
    assert.deepEqual(frame.children.filter((node) => node !== head).map((node) => node.className), ['sheet-body', 'sheet-foot'], `${name}: 본문 다음이 단추 줄`);
    assert.equal(head.querySelectorAll('h2').length, 1, name);
    assert.equal(head.querySelector('h2').getAttribute('id'), dialog.getAttribute('aria-labelledby'), `${name}: 읽어 주는 이름이 제목이다`);
    assert.equal(head.querySelectorAll(`[aria-label="${strings.close}"]`).length, 1, `${name}: ✕`);
    assert.equal(texts(dialog.querySelectorAll('button')).filter((text) => text.trim() === strings.close).length, 0, `${name}: 글자로 된 「닫기」가 없다`);
  }
});

test('✕ 와 Esc 로 닫히고, 닫힘은 한 번만 알린다', () => {
  for (const [name, open] of Object.entries(SHEETS)) {
    for (const way of ['✕', 'Esc']) {
      const root = host();
      let closed = 0;
      open(root, () => { closed += 1; });
      const dialog = root.querySelector('dialog');
      if (way === '✕') dialog.querySelector(`.sheet-head [aria-label="${strings.close}"]`).click(); else dialog.close();   // 브라우저는 Esc 에 dialog.close() 와 같은 close 이벤트를 낸다
      absent(root.querySelector('dialog'), `${name} ${way}`);
      assert.equal(closed, 1, `${name} ${way}`);
    }
  }
});

test('메뉴: 글자에 이모지가 없고 줄마다 아이콘이 선다. 누르면 먼저 닫고 나서 실행한다(포커스를 돌려준 뒤 다음 시트가 뜬다)', () => {
  const root = host();
  const order = [];
  ui.openMenuSheet(root, { onClose: () => order.push('close'), items: [
    { label: strings.menu.join, icon: 'join', testid: 'menu-join', run: () => order.push('run') }, { label: strings.menu.create, icon: 'plus', run: noop },
    { label: strings.menu.settings, icon: 'menu', run: noop }, { label: strings.menu.sync, icon: 'sync', run: noop }] });
  const items = root.querySelectorAll('.menu-items > button');
  assert.deepEqual(texts(items), ['참여 요청', '새 대화방', '설정', '지금 동기화']);
  for (const item of items) assert.equal(item.querySelectorAll('svg').length, 1, item.textContent);
  for (const [key, value] of Object.entries(strings.menu)) assert.doesNotMatch(value, /\p{Extended_Pictographic}/u, key);
  byId(root, 'menu-join').click();
  assert.deepEqual(order, ['close', 'run']);
});

test('창 밖을 누르면 메뉴만 닫힌다 — 쓰던 글이나 지문 대조가 든 다른 시트는 그대로다', () => {
  for (const [name, open] of Object.entries(SHEETS)) {
    const root = host();
    open(root, noop);
    root.querySelector('dialog').click();   // 창 밖(::backdrop)을 누르면 target 이 dialog 자신이다
    assert.equal(root.querySelector('dialog') === null, name === 'menu', name);
  }
  // 안쪽을 누른 것은 밖이 아니다.
  const root = host();
  SHEETS.menu(root, noop);
  const dialog = root.querySelector('dialog');
  for (const fn of dialog.listeners.get('click')) fn({ type: 'click', target: dialog.querySelector('.sheet-body') });
  assert.ok(root.querySelector('dialog'));
});

test('어느 방에 보낼까요: 방마다 고리 · 이름 · 〉 한 줄, 누르면 닫고 그 방을 고른다. 보낼 방이 없으면 안내만', () => {
  const root = host();
  const picked = [];
  ui.openShareSheet(root, { title: '정리 결과', onPick: (id) => picked.push(id), onClose: () => picked.push('close'),
    targets: [{ roomId: 'nuri', name: '누리✳️', kind: 'agent', seats: ['p', 'a'] }, { roomId: 'trip', name: '여행', kind: 'person', seats: ['p', 'p', 'p'] }] });
  assert.ok(root.textContent.includes(strings.chat.reportShareHint('정리 결과')));
  const rows = root.querySelectorAll('[data-testid="report-share-room"]');
  assert.deepEqual(rows.map((row) => row.dataset.roomId), ['nuri', 'trip']);
  rows[1].click();
  assert.deepEqual(picked, ['close', 'trip']);
  const none = host();
  ui.openShareSheet(none, { title: '정리 결과', targets: [], onPick: noop, onClose: noop });
  assert.ok(none.textContent.includes(strings.chat.reportShareEmpty));
  absent(none.querySelector('.room-picks'));
});

test('알림: 새 기기 → 초대 → 짧은 알림 순서, 「기록 복사」 안내는 수락이 안 됐을 때만. 비었으면 빈 화면 글', () => {
  const root = host();
  const ran = [];
  const invite = { room: 'trip', name: '여행', onAccept: () => ran.push('accept'), onIgnore: noop };
  const all = { candidates: [{ ...candidate(), onApprove: () => ran.push('approve'), onIgnore: noop }], notes: [{ key: 'n1', text: '새 기기를 초대했습니다.', onDismiss: () => ran.push('dismiss') }], onCopyLogs: noop, onClose: () => ran.push('close') };
  ui.openNotifySheet(root, { ...all, invites: [invite] });
  assert.deepEqual(root.querySelectorAll('.sheet-body > ul').map((list) => list.getAttribute('aria-label')), [strings.notify.candidateNew, strings.notify.inviteNew, strings.notify.notes]);
  assert.ok(!root.textContent.includes(strings.notify2.hint), '잘되고 있으면 진단 안내를 꺼내지 않는다');
  byId(root, 'notify-note').querySelector('button').click();
  assert.deepEqual(ran, ['close', 'dismiss'], '닫고 나서 지운다');
  ui.openNotifySheet(root, { ...all, invites: [{ ...invite, failed: { tries: 2 } }] });
  assert.ok(root.textContent.includes(strings.notify2.hint));
  assert.ok(byId(root, 'notify-copy-logs').closest('.sheet-head'), '「기록 복사」는 ✕ 옆');
  const empty = host();
  ui.openNotifySheet(empty, { onClose: noop });
  assert.ok(byId(empty, 'notify-empty').textContent.includes(strings.notify2.empty));
  absent(byId(empty, 'notify-copy-logs'));
});

test('알림의 「기록 복사」: 복사했다고 시트 안에서 알리고 시트는 그대로 둔다. 못 했으면 못 했다고 한다', async () => {
  mock.timers.enable({ apis: ['setTimeout'] });
  try {
    for (const [result, text] of [[true, strings.notify2.copied], [false, strings.app.copyFailed]]) {
      const root = host();
      ui.openNotifySheet(root, { onCopyLogs: async () => result, onClose: noop });
      byId(root, 'notify-copy-logs').click();
      await Promise.resolve(); await Promise.resolve();
      assert.equal(root.querySelector('dialog > .toast-brief').textContent, text);
    }
  } finally { mock.timers.reset(); }
});

test('설정: 이름 → 화면 → 기기 순서. 있던 일은 모두 남아 있고 기술 정보는 접혀 있다', () => {
  const root = host();
  const ran = [];
  const log = (name) => () => ran.push(name);
  const open = () => ui.openSettingsSheet(root, settingsProps({ onOpenApprove: log('approve'), onOpenDevices: log('devices'), onWipe: log('wipe'), onClose: log('close') }));
  open();
  const t = strings.settings2, s = strings.settings;
  assert.deepEqual(root.querySelectorAll('.sheet-body > section').map((node) => node.getAttribute('aria-label')), [t.myName, t.screen, t.device]);
  const device = root.querySelectorAll('.sheet-body > section')[2];
  const rows = device.querySelectorAll('.sheet-card > .sheet-row');
  assert.deepEqual(rows.map((row) => row.querySelector('.texts').childNodes[0].textContent), [s.openApprove, s.openDevices, t.rescanTitle, s.deviceIdLabel, s.originLabel, s.wipe]);
  assert.equal(rows[4].querySelector('code').textContent, 'hande.example.com');
  const more = device.querySelector('details');
  assert.equal(more.open, false);
  for (const word of [t.operatorInfo, s.fingerprintLabel, s.actorLabel, s.subjectLabel, 'owner@example.com', t.policyRevision, '42', t.lobbyHint, s.copyRegistration]) assert.ok(more.textContent.includes(word), word);
  // 다른 시트로 넘어가는 일은 설정을 닫고 나서 한다.
  for (const [label, name] of [[s.openLabel(s.openApprove), 'approve'], [s.openLabel(s.openDevices), 'devices'], [s.wipe, 'wipe']]) {
    if (!root.querySelector('dialog')) open();
    ran.length = 0;
    labelled(root, label).click();
    assert.deepEqual(ran, ['close', name]);
  }
  open();
  root.querySelector('[data-testid="settings-device-id"] button').click();
  assert.equal(dom.copied.at(-1), ME, '기기 이름 복사');
});

test('설정: 줄 것이 없는 줄은 서지 않는다 — 기기 승인 · 내 기기 · 빠진 방 다시 찾기 · 서버 · 화면', () => {
  const root = host();
  ui.openSettingsSheet(root, settingsProps({ onOpenApprove: null, onOpenDevices: null, rescan: null, origin: '', onTheme: null, nickname: null, bots: [], policyRevision: null, subject: null }));
  const { deviceIdLabel, wipe } = strings.settings;
  assert.deepEqual(root.querySelectorAll('.sheet-card > .sheet-row').map((row) => row.querySelector('.texts').childNodes[0].textContent), [deviceIdLabel, wipe]);
  absent(byId(root, 'theme-row'));
  assert.ok(root.querySelector('details').textContent.includes(strings.enroll.subjectUnknown));
});

test('설정의 스위치와 테마: 바꾼 값을 그대로 알리고, 테마 설명은 고른 것 하나만 그 자리에서 바뀐다', () => {
  const root = host();
  const got = [];
  ui.openSettingsSheet(root, settingsProps({ onRescan: (on) => got.push(on), onTheme: (value) => got.push(value) }));
  change(byId(root, 'rescan-toggle'), { checked: false });
  const t = strings.settings2;
  const hint = byId(root, 'theme-row').parentNode.querySelector(':scope > .hint');
  assert.equal(hint.textContent, `${t.themeNightDesc}. ${t.themeCardsHint}`);
  assert.deepEqual(root.querySelectorAll('.theme-pick').map((pick) => pick.dataset.value), ['night', 'sun', 'day', 'office', 'auto']);
  assert.equal(root.querySelectorAll('.theme-pick input[checked]').length, 1);
  change(byId(root, 'theme-office'), {});
  assert.equal(hint.textContent, `${t.themeOfficeDesc}. ${t.themeOfficeBadge}. ${t.themeCardsHint}`);
  change(byId(root, 'theme-day'), {});
  assert.equal(hint.textContent, `${t.themeDayDesc}. ${t.themeCardsHint}`);
  assert.deepEqual(got, [false, 'office', 'day']);
  assert.ok(root.querySelector('dialog'), '테마를 골라도 설정은 열려 있다');
});

test('참여 요청 · 새 대화방: 틀린 이름은 단추 위에 알리고 보내지 않는다. 보내는 동안 잠그고, 성공하면 닫고, 실패하면 남는다', async () => {
  const root = host();
  let fail = true;
  const sent = [];
  ui.openJoinSheet(root, { onClose: noop, onSubmit: async (room) => { sent.push(room); if (fail) throw new Error('요청하지 못했습니다'); } });
  const dialog = root.querySelector('dialog');
  const input = byId(root, 'join-room'), button = byId(root, 'join-submit'), status = dialog.querySelector('.sheet-foot > [role="status"]');
  assert.ok(dom.document.activeElement === input, '열면 바로 적을 수 있다');
  assert.equal(dialog.querySelector('details').open, false, '「요청하면 무엇이 가나요」는 접혀 있다');
  input.value = 'Family Room';
  submit(dialog);
  assert.equal(status.textContent, strings.join.invalid);
  assert.deepEqual(sent, []);
  input.value = ' family ';
  submit(dialog);
  assert.ok(button.disabled && input.disabled);
  assert.equal(button.textContent, strings.join.busy);
  await settle();
  assert.equal(status.textContent, '요청하지 못했습니다');
  assert.ok(status.classList.contains('danger') && !button.disabled && !input.disabled);
  fail = false;
  submit(dialog);
  await settle();
  absent(root.querySelector('dialog'));
  assert.deepEqual(sent, ['family', 'family']);
  const made = [];
  ui.openCreateSheet(root, { onClose: noop, onSubmit: (room) => { made.push(room); } });
  byId(root, 'create-room').value = 'trip-2027';
  submit(root.querySelector('dialog'));
  await settle();
  assert.deepEqual(made, ['trip-2027']);
});

test('멤버와 초대: 멤버가 먼저, 사람마다 그 사람의 기기. 이 기기에는 「내보내기」가 없고, 열 때 입력 칸으로 가지 않는다', async () => {
  const root = host();
  const removed = [], invited = [];
  ui.openInviteSheet(root, { roomId: 'family', roomName: '🏠 가족', members: [ME, 'owner-iphone-4d5e6f', 'mom-iphone-7a8b9c', 'bot-haram'], selfDevice: ME,
    onInvite: (id) => { invited.push(id); }, onRemove: (id) => { removed.push(id); }, onClose: noop });
  const [first, second] = root.querySelector('.sheet-body').children;
  assert.ok(first.matches('ul.sheet-card') && second.matches('.field'), '멤버 → 초대 칸');
  const input = byId(root, 'invite-device');
  assert.ok(dom.document.activeElement !== input, '멤버를 보러 왔는데 자판이 올라오지 않는다');
  const people = root.querySelectorAll('.member');
  assert.equal(people.length, 3);
  assert.deepEqual(people[0].querySelectorAll('.devices > li').map((li) => li.dataset.device), [ME, 'owner-iphone-4d5e6f']);
  absent(people[0].querySelector(`[data-device="${ME}"] button`));
  assert.equal(people[0].querySelector(`[data-device="${ME}"] .pill`).textContent, strings.invite.thisDevice);
  assert.equal(root.querySelectorAll('.member .seat-dot.agent').length, 1, '에이전트 표지');
  // 내보내기는 확인을 한 번 거친다.
  people[0].querySelector('[data-device="owner-iphone-4d5e6f"] button').click();
  assert.deepEqual(removed, []);
  const ask = top(root);
  assert.ok(ask.classList.contains('confirm') && ask.textContent.includes(strings.invite.removeConfirm('owner-iphone-4d5e6f')));
  ask.querySelector('button.danger').click();
  await settle();
  assert.deepEqual(removed, ['owner-iphone-4d5e6f']);
  assert.equal(root.querySelectorAll('dialog').length, 1, '확인만 닫히고 멤버 시트는 남는다');
  // 자기 기기를 적으면 보내지 않는다.
  input.value = ME;
  submit(root.querySelector('dialog'));
  await settle();
  assert.equal(root.querySelector('.sheet-foot > [role="status"]').textContent, strings.invite.self);
  assert.deepEqual(invited, []);
});

test('멤버 시트의 방 닫기 · 이 기기에서 지우기: 쓸 수 있을 때만 서고, 확인한 뒤에 하고, 끝나면 시트도 닫는다', async () => {
  const root = host();
  SHEETS.invite(root, noop);
  absent(byId(root, 'close-room'));
  absent(byId(root, 'forget-room'));
  for (const [id, key, words] of [['close-room', 'onCloseRoom', strings.closeRoom], ['forget-room', 'onForget', strings.forget]]) {
    const page = host();
    const ran = [];
    ui.openInviteSheet(page, { roomId: 'trip', roomName: '여행', members: [ME], selfDevice: ME, onInvite: noop, onClose: () => ran.push('close'), [key]: async () => { ran.push(id); } });
    assert.equal(byId(page, id).getAttribute('aria-label'), words.button);
    byId(page, id).click();
    assert.deepEqual(ran, [], '확인 전에는 하지 않는다');
    assert.ok(top(page).textContent.includes(words.title) && top(page).querySelector('.warn-box'), words.title);
    top(page).querySelector('button.danger').click();
    await settle();
    assert.deepEqual(ran, [id, 'close']);
    absent(page.querySelector('dialog'));
  }
});

test('새 기기 승인: 여덟 줄을 모두 눌러야 「승인」이 켜지고, 하나라도 풀면 다시 꺼진다', () => {
  const root = host();
  let approved = 0;
  ui.openApproveSheet(root, approveProps({ onApprove: () => { approved += 1; }, onClose: noop }));
  const rows = root.querySelectorAll('.fp-tick-row'), accept = byId(root, 'approve-accept'), progress = byId(root, 'approve-progress');
  assert.equal(rows.length, 8);
  assert.deepEqual(rows.map((row) => row.querySelector('.fp-v').textContent), fingerprintRows(FINGERPRINT), '지문 그대로 여덟 줄');
  for (const [index, row] of rows.entries()) {
    assert.ok(accept.disabled, `${index}줄까지는 꺼져 있다`);
    assert.equal(accept.textContent, strings.approve2.disabled(8), '왜 꺼졌는지 단추에 적는다');
    assert.equal(progress.textContent, strings.approve2.progress(index, 8));
    assert.equal(row.getAttribute('aria-pressed'), 'false');
    row.click();
    assert.equal(row.getAttribute('aria-pressed'), 'true');
  }
  assert.ok(!accept.disabled);
  assert.equal(accept.textContent, strings.approve2.approve);
  assert.equal(accept.hasAttribute('aria-describedby'), false);
  assert.equal(progress.textContent, strings.approve2.allMatched);
  rows[4].click();
  assert.ok(accept.disabled);
  assert.equal(progress.textContent, strings.approve2.progress(7, 8));
  assert.equal(approved, 0);
  // 누를 때 다시 그리지 않는다 — 포커스와 지문 칸의 스크롤 자리가 남는다.
  assert.ok(root.querySelectorAll('.fp-tick-row').every((row, index) => row === rows[index]) && byId(root, 'approve-accept') === accept);
});

test('새 기기 승인: 경고와 「다릅니다」는 밀리는 본문이 아니라 맨 아래 단추 줄에 있다 — 서명하는 중에도, 실패한 뒤에도', async () => {
  const root = host();
  let answer;
  ui.openApproveSheet(root, approveProps({ onApprove: () => new Promise((resolve, reject) => { answer = { resolve, reject }; }), onClose: noop }));
  const always = (when) => {
    const foot = root.querySelector('.sheet-foot');
    assert.equal(foot.children[0].className, 'warn-box', when);
    assert.equal(foot.children[0].textContent, strings.approve2.warning, when);
    assert.equal(byId(foot, 'approve-reject').textContent, strings.approve2.mismatch, when);
    absent(root.querySelector('.sheet-body .warn-box'), when);
    return foot;
  };
  always('처음');
  for (const row of root.querySelectorAll('.fp-tick-row')) row.click();
  always('모두 누른 뒤');
  byId(root, 'approve-accept').click();
  let foot = always('서명하는 중');
  assert.ok(foot.querySelectorAll('button').every((button) => button.disabled));
  assert.equal(byId(foot, 'approve-accept').textContent, strings.approve2.signing);
  const [pressed] = root.querySelectorAll('.fp-tick-row');
  pressed.click();
  assert.equal(pressed.getAttribute('aria-pressed'), 'true', '서명하는 중에는 표시가 바뀌지 않는다');
  answer.reject(new Error('서버가 거절했습니다'));
  await settle();
  foot = always('실패한 뒤');
  assert.ok(foot.textContent.includes('서버가 거절했습니다'));
  assert.ok(!byId(foot, 'approve-accept').disabled, '맞춘 표시가 남아 다시 누를 수 있다');
  byId(foot, 'approve-accept').click();
  answer.resolve();
  await settle();
  assert.ok(byId(root, 'approve-done').textContent.includes(strings.approve2.approvedTitle(NEW)));
  absent(root.querySelector('.warn-box'));
});

test('새 기기 승인: 「다릅니다」는 승인하지 않고 그 기기를 알리고, 「나중에」는 아무것도 하지 않고 닫는다', () => {
  const root = host();
  const got = [];
  const props = approveProps({ onApprove: () => got.push('approve'), onReject: (c) => got.push(['reject', c.deviceId]), onClose: () => got.push('close') });
  ui.openApproveSheet(root, props);
  byId(root, 'approve-reject').click();
  assert.deepEqual(got, [['reject', NEW]]);
  assert.ok(byId(root, 'approve-rejected').textContent.includes(strings.approve2.rejectedBody(NEW)));
  absent(byId(root, 'approve-accept'));
  root.replaceChildren(); got.length = 0;
  ui.openApproveSheet(root, props);
  byId(root, 'approve-later').click();
  assert.deepEqual(got, ['close']);
});

test('등록 정보를 붙여 넣어 승인하기: 지문을 확인한 뒤에만 승인하고, 끝나면 운영자에게 보낼 증거를 보인다', async () => {
  const root = host();
  ui.openApproveSheet(root, { onOffer: async (json) => { assert.equal(json, '{"device":1}'); return candidate(); }, onApprove: async () => '{"evidence":1}', onClose: noop });
  const next = () => root.querySelector('.sheet-foot > .primary');
  root.querySelector('textarea').value = '';
  next().click();
  await settle();
  assert.ok(root.querySelector('.sheet-foot').textContent.includes(strings.room.candidateMissing('device_id')), '비어 있으면 넘어가지 않는다');
  root.querySelector('textarea').value = ' {"device":1} ';
  next().click();
  await settle();
  assert.ok(byId(root, 'approve-accept').disabled);
  for (const row of root.querySelectorAll('.fp-tick-row')) row.click();
  byId(root, 'approve-accept').click();
  await settle();
  assert.equal(root.querySelector('pre').textContent, '{"evidence":1}');
  assert.equal(root.querySelector('.sheet-foot').children.length, 0);
});

test('내 기기: 종류와 표지 · 기기 이름 · 접힌 지문. 다른 사람 기기가 섞이면 이름까지 적는다', () => {
  const root = host();
  ui.openDevicesSheet(root, { onGrant: noop, onRelease: noop, onClose: noop, view: { canSign: true, actor: 'owner', devices: [
    device(ME, { isSelf: true, registrar: true, lastRegistrar: true }), device('owner-iphone-4d5e6f', { grant: true }), device('owner-android-0f1e2d', { status: 'revoked' }), device('mom-iphone-7a8b9c', { actor: 'mom' })] } });
  const rows = root.querySelectorAll('.device-row');
  const kinds = rows.map((row) => row.querySelector('strong').textContent);
  assert.deepEqual(kinds.slice(0, 3), ['PC', '아이폰', '안드로이드']);
  assert.ok(kinds[3].length > '아이폰'.length && kinds[3].includes('아이폰'), `누구 것인지: ${kinds[3]}`);
  assert.deepEqual(texts(rows[0].querySelectorAll('.pill')), [strings.invite.thisDevice, strings.devices.registrar]);
  assert.deepEqual(texts(rows[2].querySelectorAll('.pill')), [strings.devices.revoked]);
  assert.ok(rows.every((row) => row.querySelector('details').open === false && row.querySelector('details').textContent.includes(strings.devices.showFingerprint)));
  assert.ok(root.textContent.includes(strings.devices.lastRegistrar));
});

test('내 기기: 승인 담당 지정은 하는 동안 다른 단추도 잠그고, 새 목록으로 다시 그린다. 실패하면 이유를 남긴다', async () => {
  const root = host();
  let fail = true;
  const before = [device(ME, { isSelf: true, registrar: true, release: true }), device('owner-iphone-4d5e6f', { grant: true })];
  const next = { canSign: true, actor: 'owner', devices: [device(ME, { isSelf: true, registrar: true, release: true }), device('owner-iphone-4d5e6f', { registrar: true, release: true })] };
  ui.openDevicesSheet(root, { view: { canSign: true, actor: 'owner', devices: before }, onRelease: noop, onClose: noop, onGrant: async (id) => { assert.equal(id, 'owner-iphone-4d5e6f'); if (fail) throw new Error('서명하지 못했습니다'); return next; } });
  byId(root, 'device-grant').click();
  assert.ok(byId(root, 'device-grant').disabled && byId(root, 'device-release').disabled);
  assert.equal(byId(root, 'device-grant').textContent, strings.devices.busy);
  await settle();
  assert.ok(root.querySelector('.sheet-foot').textContent.includes('서명하지 못했습니다'));
  assert.ok(!byId(root, 'device-grant').disabled);
  fail = false;
  byId(root, 'device-grant').click();
  await settle();
  absent(byId(root, 'device-grant'));
  assert.equal(root.querySelectorAll('[data-registrar="true"]').length, 2);
  assert.equal(root.querySelector('.sheet-foot').children.length, 0, '실패 글이 남지 않는다');
});

test('AI 참여 동의: 에이전트를 줄로 보이고, 체크해야 동의할 수 있다. 「나중에」는 동의가 아니다', () => {
  const root = host();
  const got = [];
  const open = () => ui.openConsentSheet(root, { agentNames: ['하람✴️', '누리✳️'], direct: false, onConsent: () => got.push('consent'), onClose: () => got.push('close') });
  open();
  const button = byId(root, 'consent-confirm'), check = byId(root, 'consent-check');
  assert.deepEqual(texts(root.querySelectorAll('ul.sheet-card > li')), ['하람✴️', '누리✳️']);
  assert.deepEqual(texts(root.querySelectorAll('.bullets > li')), strings.consent.body(false).split('\n'), '안내 글은 한 줄도 빠지지 않는다');
  assert.ok(button.disabled && check.closest('label'), '글자를 눌러도 체크된다');
  assert.equal(root.querySelector(`[id="${check.getAttribute('aria-describedby')}"]`).textContent, strings.consent.required, '왜 꺼졌는지 읽어 준다');
  change(check, { checked: true });
  assert.ok(!button.disabled);
  change(check, { checked: false });
  assert.ok(button.disabled);
  byId(root, 'consent-later').click();
  assert.deepEqual(got, ['close']);
  open(); got.length = 0;
  change(byId(root, 'consent-check'), { checked: true });
  byId(root, 'consent-confirm').click();
  assert.deepEqual(got, ['close', 'consent']);
});

test('확인: 위험한 일은 첫 문단이 경고 상자, 나머지는 목록. 하는 동안 잠그고, 안 되면 이유를 남긴다', async () => {
  const root = host();
  let fail = true;
  ui.openConfirmSheet(root, { title: strings.wipe.title, body: strings.wipe.warning, confirmLabel: strings.wipe.confirm, tone: 'danger', onClose: noop, onConfirm: async () => { if (fail) throw new Error('지우지 못했습니다'); } });
  const [lead, ...lines] = strings.wipe.warning.split('\n• ');
  assert.equal(root.querySelector('.warn-box').textContent, lead);
  assert.equal(root.querySelector('.warn-box strong').textContent, strings.irreversible, '되돌릴 수 없다는 말은 굵게');
  assert.deepEqual(texts(root.querySelectorAll('.bullets > li')), lines);
  const [cancel, go] = root.querySelectorAll('.sheet-foot > button');
  assert.deepEqual([cancel.textContent, go.textContent, go.className], [strings.cancel, strings.wipe.confirm, 'danger']);
  go.click();
  assert.ok(go.disabled);
  await settle();
  assert.equal(root.querySelector('[role="alert"]').textContent, '지우지 못했습니다');
  assert.ok(!go.disabled);
  fail = false;
  go.click();
  await settle();
  absent(root.querySelector('dialog'));
  // 위험하지 않은 확인은 경고 상자 없이 글로.
  ui.openConfirmSheet(root, { title: '확인', body: '계속할까요?', onConfirm: noop, onClose: noop });
  absent(root.querySelector('.warn-box'));
  assert.equal(root.querySelector('.sheet-body > p').textContent, '계속할까요?');
  assert.ok(root.querySelector('.sheet-foot > .primary'));
});

test('모양: 폰은 아래에서, PC 는 가운데 520(설정 560). 단추 줄은 밀리지 않고 주 단추는 48', () => {
  assert.match(rules, /\ndialog\.sheet \{[^}]*max-height: min\(792px, calc\(100dvh - 52px\)\);\s*margin: auto 0 0;[^}]*border-radius: var\(--radius-l\) var\(--radius-l\) 0 0;/);
  assert.match(rules, /\ndialog\.sheet::backdrop \{ background: var\(--backdrop\); \}/, '뒤를 가리는 정도는 테마가 정한다(낮불은 가리지 않는다)');
  assert.match(rules, /html\[data-theme="day"\] dialog\.sheet \{ border-width: 2px; \}/, '가리지 않는 대신 굵은 선');
  assert.match(rules, /@media \(min-width: 720px\) \{\s*dialog\.sheet \{ width: min\(92vw, 520px\);[^}]*margin: auto;[^}]*\}\s*dialog\.sheet\.settings \{ width: min\(92vw, 560px\); \}/);
  assert.match(rules, /\n\.sheet-body \{ flex: 1 1 auto; min-height: 0;[^}]*overflow-y: auto;/);
  assert.match(rules, /\n\.sheet-foot \{ flex: none;/);
  assert.match(rules, /\n\.sheet-foot > button \{ flex: 1; min-height: 48px;/);
  // PC 의 메뉴만 작은 창. 자리는 목록 폭에서 정한다.
  assert.match(rules, /dialog\.sheet\.menu \{ width: 232px;/);
  assert.match(rules, /@media \(min-width: 900px\) \{ dialog\.sheet\.menu \{ margin: 62px auto auto calc\(var\(--list-width\) - 229px\); \} \}/);
});

test('모양: 글자 단추와 접힌 줄도 누르는 자리는 44, 지문 줄은 줄 전체가 눌린다', () => {
  assert.match(rules, /\nbutton\.more \{/);
  assert.doesNotMatch(rules, /button\.more[^{,]*\{[^}]*min-height/, '글자 단추도 단추의 기본 높이(--touch) 그대로');
  assert.match(rules, /\n\.fold > summary \{[^}]*min-height: var\(--touch\);/);
  assert.match(rules, /\n\.device-name > button \{ min-height: var\(--touch\);/);
  assert.match(rules, /\n\.fp-tick-row \{ width: 100%;/);
  assert.doesNotMatch(rules, /\.fp-tick-row[^{,]*\{[^}]*min-height/, '단추의 기본 높이(--touch)를 줄이지 않는다');
  assert.match(rules, /\nbutton \{[^}]*min-height: var\(--touch\);/);
});

test('모양: 새 기기 승인은 화면이 낮으면 지문 칸만 밀리고, 더 낮아도 경고와 단추 줄은 남는다', () => {
  assert.match(rules, /\n\.sheet\.approve \.fp-list \{ flex: 0 1 auto; min-height: 136px; overflow-y: auto; \}/);
  const low = rules.slice(rules.indexOf('@media (max-height: 620px) {'));
  assert.match(low, /^@media \(max-height: 620px\) \{\s*\.sheet\.approve \.fp-list \{ flex: none; \}/, '칸 안에서 또 밀지 않고 본문과 함께');
  assert.doesNotMatch(rules, /\.warn-box[^{]*\{[^}]*display: none/);
  assert.doesNotMatch(rules, /\.sheet-foot(?!:empty)[^{]*\{[^}]*display: none/);
});

test('옛 시트의 모양은 남아 있지 않다', () => {
  for (const gone of ['theme-card', 'sheet-action', 'danger-zone', 'note-item', 'fingerprint-inline', 'btn-danger', '.seat-dots.dim', 'consent-block']) {
    assert.ok(!rules.includes(gone), `styles.css: ${gone}`);
    assert.ok(!read('ui.js').includes(gone.replace('.seat-dots.dim', 'seat-dots dim')), `ui.js: ${gone}`);
  }
});
