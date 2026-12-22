// 리디자인 4차-3 결정 1(#954, 방향안 1c): 에이전트의 긴 답 = 보고서 카드. 브라우저 없는 CI 용 — 순수 함수, 가짜 DOM(_fakes.mjs)에
// 실제 renderShell 로 그린 말풍선과 보고서 머리 · 「어느 방에 보낼까요」 시트(#1047 B-1: bubble() 은 내보내지 않으므로 방 화면째 그린다), 그리고 소스 규칙(CSS · app.js)을 본다.
import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { reportSummary, renderShell } from '../ui.js';
import { strings, formatTime } from '../strings.js';
import { installFakeDom } from './_fakes.mjs';

const dom = installFakeDom();
after(() => dom.restore());

const TS = new Date(2026, 11, 7, 9, 5).getTime();
const TIME = formatTime(TS);
const AGENT = 'gongmyoung-vps2';
const FLEET = 'fleet-bot';
const ME = 'owner-web-1a2b3c';

/**
 * 방 하나(timeline = entries, 기본 kind 'text' · 같은 시각)를 새 root 에 그리고 data-key → 말풍선 li 를 찾는 함수를 준다(`.root` 로 root).
 * roomProps 는 방 화면 props 에 더한다(shareTargets · onShareReport 등).
 * root 는 document 에 붙이지 않는다 — 링크 미리보기는 문서에 붙은 말풍선만 릴레이에 묻는다(watchPreview). 테스트가 네트워크로 나가지 않게.
 */
function renderBubbles(entries, roomProps = {}) {
  const root = dom.document.createElement('div');
  renderShell(root, {
    list: { rooms: [], onSelect() {}, onOpenMenu() {} },
    room: { roomId: 'r1', name: '방', joined: true, members: [], timeline: entries.map((entry) => ({ kind: 'text', ts: TS, isMe: false, isAgent: false, ...entry })), ...roomProps },
  });
  const at = (key) => {
    const li = root.querySelector(`li.bubble[data-key="${key}"]`);
    assert.ok(li, `말풍선 ${key} 가 그려진다`);
    return li;
  };
  at.root = root;
  return at;
}
/**
 * renderBubbles 와 같되 root 를 document 에 붙인다(테스트가 끝나면 뗀다) — 시트는 문서에 붙어 있어야 닫힐 때 떨어진다(openSheet 의 finish).
 * 링크 없는 글만 넣는다(위 watchPreview).
 */
function renderAttached(t, entries, roomProps) {
  const at = renderBubbles(entries, roomProps);
  dom.document.body.append(at.root);
  t.after(() => at.root.remove());
  return at;
}
const REPORT = '리뷰를 마쳤습니다.\n\n## #947 카메라 촬영 — 리뷰 결과\n본문\n\n```\nconst a = 1;\nconst b = 2;\n```';
const actionButtons = (li) => li.querySelectorAll('.report-head .report-actions button');
const shareSheet = (root) => root.querySelector('dialog.share');
// 노드를 null 과 비교하지 않고 개수로 본다 — 실패 때 assert 가 순환하는 가짜 DOM 트리를 통째로 펼쳐 멈추지 않게.
const dialogCount = (root) => root.querySelectorAll('dialog').length;
/** 말풍선의 보고서 갈래 클래스(report · fleet-report · me-report) 중 붙은 것. */
const flags = (li) => ['report', 'fleet-report', 'me-report'].filter((name) => li.classList.contains(name));
/** 보고서 머리의 「복사」를 눌렀을 때 클립보드에 쓰인 글. */
function copiedText(li) {
  const copy = [...li.querySelectorAll('.report-head .report-actions button')].find((button) => button.textContent === strings.copy);
  assert.ok(copy, '보고서 머리에 「복사」가 있다');
  const before = dom.copied.length;
  copy.click();
  assert.equal(dom.copied.length, before + 1);
  return dom.copied.at(-1);
}
const lines = (n, word) => Array.from({ length: n }, (_, i) => `${word} ${i + 1}`).join('\n');

test('reportSummary: 첫 제목, 없으면 첫 글줄 — 서식 기호를 걷어낸 한 줄', () => {
  assert.equal(reportSummary('리뷰를 마쳤습니다.\n\n## #947 카메라 촬영 — 리뷰 결과\n본문'), '#947 카메라 촬영 — 리뷰 결과');
  assert.equal(reportSummary('\n\n**확정 사실**\n- a'), '확정 사실');
  assert.equal(reportSummary('- 첫 항목\n- 둘째'), '첫 항목');
  assert.equal(reportSummary('x'.repeat(200)).length, 120);
});

test('문구: 보고서 · 접기 · 펼치기 · 코드 N줄', () => {
  assert.equal(strings.chat.reportLabel, '보고서');
  assert.equal(strings.chat.reportCollapse, '접기');
  assert.equal(strings.chat.reportExpand, '펼치기');
  assert.equal(strings.chat.reportCode(5), '코드 5줄');
  assert.equal(strings.chat.reportShare, '공유');
});

test('reportHead: 머리 버튼은 접기 · 복사 · 공유 순서 — 「공유」는 시스템 공유 시트가 있든 없든 늘 보인다(오너 2026-12-07)', (t) => {
  t.after(() => { delete navigator.share; });
  for (const share of [undefined, () => assert.fail('시스템 공유 시트를 부르지 않는다')]) {
    if (share) navigator.share = share;
    const li = renderBubbles([{ key: 'head-buttons', isAgent: true, sender: AGENT, body: REPORT }])('head-buttons');
    assert.deepEqual(flags(li), ['report']);
    const buttons = actionButtons(li);
    assert.deepEqual(buttons.map((button) => button.textContent), [strings.chat.reportCollapse, strings.copy, strings.chat.reportShare]);
    assert.deepEqual(buttons.map((button) => button.dataset.testid ?? null), ['report-toggle', null, 'report-share']);
  }
});

test('reportHead: 「접기」는 말풍선을 접고 「펼치기」로 바뀐다 — 다시 그려도 접힌 채', () => {
  const key = 'head-toggle';
  const draw = () => renderBubbles([{ key, isAgent: true, sender: AGENT, body: REPORT }])(key);
  const toggle = (li) => li.querySelector('.report-head [data-testid=report-toggle]');
  let li = draw();
  assert.ok(!li.classList.contains('collapsed'));
  assert.equal(toggle(li).getAttribute('aria-expanded'), 'true');
  toggle(li).click();
  assert.ok(li.classList.contains('collapsed'));
  assert.equal(toggle(li).textContent, strings.chat.reportExpand);
  assert.equal(toggle(li).getAttribute('aria-expanded'), 'false');
  // 방을 다시 그려도(새 말풍선) 접힌 채로 그린다.
  li = draw();
  assert.ok(li.classList.contains('collapsed'));
  assert.equal(toggle(li).textContent, strings.chat.reportExpand);
  assert.equal(toggle(li).getAttribute('aria-expanded'), 'false');
  // 펼치면 되돌아간다(다음 테스트에 접힌 상태를 남기지 않는다).
  toggle(li).click();
  assert.ok(!li.classList.contains('collapsed'));
  assert.equal(toggle(li).textContent, strings.chat.reportCollapse);
  assert.equal(toggle(li).getAttribute('aria-expanded'), 'true');
  assert.ok(!draw().classList.contains('collapsed'));
});

test('커뮤니티 뉴스 방(오너 2026-12-21): 보고서 카드는 처음부터 접힌 채 — 펼치면 다시 그려도 펼친 채, 다른 방 · 보고서 아닌 글은 그대로', () => {
  const key = 'fold-room';
  const draw = (roomId) => renderBubbles([
    { key, isAgent: true, sender: AGENT, body: REPORT },
    { key: 'fold-room-short', isAgent: true, sender: AGENT, body: '짧은 답' },
  ], { roomId });
  const toggle = (li) => li.querySelector('.report-head [data-testid=report-toggle]');
  let at = draw('community-news');
  let li = at(key);
  assert.ok(li.classList.contains('collapsed'), '처음부터 접힘');
  assert.equal(toggle(li).textContent, strings.chat.reportExpand);
  assert.equal(toggle(li).getAttribute('aria-expanded'), 'false');
  assert.ok(li.querySelector('[data-testid=report-summary]'), '접힌 한 줄이 있다');
  assert.ok(!at('fold-room-short').classList.contains('collapsed'), '보고서가 아닌 말풍선은 접지 않는다');
  // 펼치면 그 선택을 기억한다 — 방을 다시 그려도 펼친 채.
  toggle(li).click();
  assert.ok(!li.classList.contains('collapsed'));
  assert.equal(toggle(li).textContent, strings.chat.reportCollapse);
  li = draw('community-news')(key);
  assert.ok(!li.classList.contains('collapsed'));
  // 다시 접으면 접힌 채(다음 테스트에 펼친 선택을 남기지 않는다).
  toggle(li).click();
  assert.ok(draw('community-news')(key).classList.contains('collapsed'));
  // 다른 방의 손대지 않은 보고서 카드는 지금처럼 펼친 채.
  const other = renderBubbles([{ key: 'fold-other-room', isAgent: true, sender: AGENT, body: REPORT }], { roomId: 'r1' })('fold-other-room');
  assert.ok(!other.classList.contains('collapsed'));
  assert.equal(toggle(other).textContent, strings.chat.reportCollapse);
});

test('공유: 「어느 방에 보낼까요」 시트에서 고른 방으로 방 화면 props 의 onShareReport(roomId, 본문) — 시스템 공유 시트(navigator.share)는 부르지 않는다', (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  navigator.share = () => assert.fail('시스템 공유 시트를 부르지 않는다');
  t.after(() => { delete navigator.share; });
  const sent = [];
  const at = renderAttached(t, [{ key: 'share', isAgent: true, sender: AGENT, body: `${REPORT}\n\n📘 code-review` }], {
    shareTargets: [{ roomId: 'r2', name: '가족' }, { roomId: 'r3', name: '업무' }],
    onShareReport: (roomId, text) => { sent.push([roomId, text]); return true; },
  });
  const button = at('share').querySelector('.report-head [data-testid=report-share]');
  button.click();
  const sheet = shareSheet(at.root);
  assert.ok(sheet?.open, '「어느 방에 보낼까요」 시트가 열린다');
  assert.equal(sheet.querySelector('h2').textContent, strings.chat.reportShareTitle);
  assert.equal(sheet.querySelector('.hint').textContent, strings.chat.reportShareHint(reportSummary(REPORT)), '무엇을 보내는지 보고서 제목으로 말한다');
  const rooms = sheet.querySelectorAll('[data-testid=report-share-room]');
  assert.deepEqual(rooms.map((room) => [room.dataset.roomId, room.textContent]), [['r2', '가족'], ['r3', '업무']]);
  assert.deepEqual(sent, [], '고르기 전에는 보내지 않는다');
  rooms[1].click();
  assert.deepEqual(sent, [['r3', REPORT]], '고른 방에 스킬 줄을 뗀 본문(「복사」와 같은 글)');
  assert.equal(dialogCount(at.root), 0, '고르면 시트가 닫힌다');
  assert.equal(button.textContent, strings.chat.reportShared);
  t.mock.timers.tick(1800);
  assert.equal(button.textContent, strings.chat.reportShare, '잠깐 뒤 「공유」로 돌아온다');
});

test('공유: 보낼 방이 없으면 안내 한 줄과 닫기만 · 보내기에 실패하면 「보내지 못했습니다」 · 방 화면에 onShareReport 가 없으면 열지 않는다', (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const shareOf = (at, key) => at(key).querySelector('.report-head [data-testid=report-share]');
  // 보낼 방 없음: 안내 「보고서를 보낼 수 있는 다른 방이 없습니다.」 + 닫기, 방 버튼 없음.
  const sent = [];
  const empty = renderAttached(t, [{ key: 'share-empty', isAgent: true, sender: AGENT, body: REPORT }], {
    shareTargets: [], onShareReport: (...args) => { sent.push(args); return true; },
  });
  shareOf(empty, 'share-empty').click();
  const sheet = shareSheet(empty.root);
  assert.ok(sheet?.open);
  assert.equal(sheet.querySelector('.hint').textContent, strings.chat.reportShareEmpty);
  assert.equal(sheet.querySelectorAll('[data-testid=report-share-room]').length, 0);
  sheet.querySelector('button.close').click();
  assert.equal(dialogCount(empty.root), 0, '닫기로 닫힌다');
  assert.deepEqual(sent, []);
  // 보내기 실패(onShareReport 가 false): 버튼 글이 「보내지 못했습니다」였다가 돌아온다.
  const failed = renderAttached(t, [{ key: 'share-failed', isAgent: true, sender: AGENT, body: REPORT }], {
    shareTargets: [{ roomId: 'r2', name: '가족' }], onShareReport: () => false,
  });
  const button = shareOf(failed, 'share-failed');
  button.click();
  shareSheet(failed.root).querySelector('[data-testid=report-share-room]').click();
  assert.equal(dialogCount(failed.root), 0);
  assert.equal(button.textContent, strings.chat.reportShareFailed);
  t.mock.timers.tick(1800);
  assert.equal(button.textContent, strings.chat.reportShare);
  // 방 화면 props 에 onShareReport 가 없으면 시트를 열지 않는다.
  const none = renderAttached(t, [{ key: 'share-none', isAgent: true, sender: AGENT, body: REPORT }], { shareTargets: [{ roomId: 'r2', name: '가족' }] });
  shareOf(none, 'share-none').click();
  assert.equal(dialogCount(none.root), 0);
});

test('app: 공유 후보는 지금 방·미참여·정지·첫 sync 전인 방을 빼고, 보내기는 작성창과 같은 queueSend', () => {
  const source = readFileSync(new URL('../app.js', import.meta.url), 'utf8');
  assert.match(source, /shareTargets: shareTargets\(rows, roomId\), onShareReport: shareReport,/);
  const t = source.slice(source.indexOf('function shareTargets('));
  assert.match(t.slice(0, t.indexOf('\n  }\n')), /row\.roomId !== currentId/);
  assert.match(t.slice(0, t.indexOf('\n  }\n')), /S\?\.joined && !S\.halted && S\.live/);
  const r = source.slice(source.indexOf('function shareReport('));
  const body = r.slice(0, r.indexOf('\n  }\n'));
  assert.match(body, /consentRequired\(R\)/);
  assert.match(body, /R\.session\.checkSend\(\)/);
  assert.match(body, /queueSend\(roomId, R, text\)/);
});

test('문구: 어느 방에 보낼까요 · 안내 · 빈 상태 · 결과', () => {
  assert.equal(strings.chat.reportShareTitle, '어느 방에 보낼까요');
  assert.equal(strings.chat.reportShareEmpty, '보고서를 보낼 수 있는 다른 방이 없습니다.');
  assert.equal(strings.chat.reportShared, '보냈습니다');
  assert.equal(strings.chat.reportShareFailed, '보내지 못했습니다');
  assert.equal(strings.chat.reportSharedTo('가족'), '「가족」에 보고서를 보냈습니다');
});

test('bubble: 에이전트 글(서비스 봇 제외)과 플릿 알림만 보고서 카드, 시각은 카드 아래', () => {
  const report = '리뷰를 마쳤습니다.\n\n## #947 카메라 촬영 — 리뷰 결과\n본문\n\n```\nconst a = 1;\nconst b = 2;\n```';
  const at = renderBubbles([
    { key: 'agent-report', isAgent: true, sender: AGENT, body: `${report}\n\n📘 code-review · tdd` },
    { key: 'agent-short', isAgent: true, sender: AGENT, body: '확인했어요.' },
    // 판정은 스킬 줄(#834)을 뗀 글로: 떼기 전 13줄 · 뗀 뒤 12줄(문턱 이하) — 보고서가 아니다.
    { key: 'agent-skill-lines', isAgent: true, sender: AGENT, body: `${lines(12, '줄')}\n\n📘 code-review` },
    { key: 'agent-service', isAgent: true, sender: 'card-bot', body: report },
    { key: 'agent-undecryptable', kind: 'undecryptable', isAgent: true, sender: AGENT, body: report },
    { key: 'person', sender: 'mom-web-bbbbbb', body: report },
    { key: 'fleet-alert', sender: FLEET, body: '[서서] #a1b2c3 디스크 92%' },
  ]);
  // 에이전트 보고서: 카드 + 머리(제목으로 시작하지 않는 글은 「보고서」) + 접었을 때의 한 줄(요약 · 시각), 본문은 보고서 블록(코드는 「코드 N줄」 접힘),
  // 스킬 줄은 본문에서 떼어 칩으로.
  const agent = at('agent-report');
  assert.deepEqual(flags(agent), ['report']);
  assert.equal(agent.querySelector('.report-head .report-kind').textContent, strings.chat.reportLabel);
  assert.equal(agent.querySelector('.report-summary').textContent, '#947 카메라 촬영 — 리뷰 결과');
  assert.equal(agent.querySelector('.report-head .report-time').textContent, TIME);
  const body = agent.querySelector('.body');
  assert.equal(body.className, 'body md report-body');
  assert.equal(body.querySelector('details[data-testid=report-code] summary').textContent, strings.chat.reportCode(2));
  assert.ok(!body.textContent.includes('📘'), '스킬 줄은 본문에 없다');
  assert.equal(agent.querySelectorAll('.skill-chips .skill-chip').length, 2);
  assert.equal(copiedText(agent), report, '「복사」는 스킬 줄을 뗀 본문');
  // 시각은 카드 아래 줄에 한 번.
  assert.equal(agent.querySelector('.foot').textContent, TIME);
  assert.ok(agent.querySelector('.foot').parentElement === agent, '카드 밖, 말풍선 줄의 자식');
  // 보고서가 아닌 말풍선: 머리·요약 없음, 시각은 말풍선 옆.
  for (const key of ['agent-short', 'agent-skill-lines', 'agent-service', 'agent-undecryptable', 'person']) {
    const li = at(key);
    assert.deepEqual(flags(li), [], key);
    assert.equal(li.querySelector('.report-head'), null, key);
    assert.equal(li.querySelector('.report-summary'), null, key);
    assert.equal(li.querySelector('.foot').textContent, TIME, key);
  }
  assert.equal(at('agent-skill-lines').querySelectorAll('.skill-chip').length, 1, '스킬 줄은 떼어 칩으로');
  // 플릿 알림도 보고서 카드(규칙은 아래 테스트).
  assert.deepEqual(flags(at('fleet-alert')), ['report', 'fleet-report']);
  assert.equal(at('fleet-alert').querySelector('.foot').textContent, TIME);
});

test('bubble: 플릿 알림 보고서 — 노드 알림은 길이와 상관없이, 릴레이 글은 긴 것만. 본문은 평문 그대로(오너 2026-12-07)', () => {
  const alert = '[서서] #a1b2c3 디스크 92% — #d4e5f6 이어서';
  const replyBlock = '\n\n[답변 필요] 디스크를 비울까요?\n1. ok a1b2c3\n2. hold a1b2c3';
  const digest = ['#c3d4e5 다이제스트 — 지난 1시간', '## 요약', lines(11, '- 알림'), 'https://x.com/hande/status/1'].join('\n');
  const at = renderBubbles([
    { key: 'node-alert', sender: FLEET, body: `${alert}${replyBlock}` },
    { key: 'relay-short', sender: FLEET, body: '#a1b2c3 회신 확인 — ok' },
    { key: 'relay-long', sender: FLEET, body: digest },
    // 플릿 알림 봇 글에만 — 카드·번개장터 같은 다른 서비스 봇은 노드 알림 모양이든 길든 말풍선 그대로.
    { key: 'card', sender: 'card-bot', body: `[카드] #a1b2c3 승인 — #d4e5f6\n${lines(12, '내역')}` },
  ]);
  // 노드 알림(`[노드] #번호` 머리)은 짧아도 보고서.
  const node = at('node-alert');
  assert.deepEqual(flags(node), ['report', 'fleet-report']);
  // 제목은 본문의 첫 줄(.alert-title)이라 머리에 따로 적지 않는다. 접힌 한 줄은 ok/hold 블록을 뗀 글의 첫 줄이고 시각이 붙는다.
  assert.equal(node.querySelectorAll('.report-kind').length + node.querySelectorAll('.report-title').length, 0);
  assert.equal(node.querySelector('.report-summary').textContent, alert);
  assert.equal(node.querySelector('.report-head .report-time').textContent, TIME);
  // 본문은 서비스 봇 평문 가지 그대로 — 마크다운 블록 없이 글(선택지 블록 포함)과 `#번호` 이동 링크(자기 번호는 글 그대로)만. 첫 줄만 제목 칸에 들어간다.
  const nodeBody = node.querySelector('.body');
  assert.equal(nodeBody.className, 'body');
  assert.equal(nodeBody.textContent, `${alert}${replyBlock}`);
  assert.deepEqual(nodeBody.children.map((child) => [child.tagName, child.className]), [['SPAN', 'alert-title']]);
  assert.equal(nodeBody.querySelector('.alert-title').textContent.trim(), alert);
  assert.deepEqual(nodeBody.querySelectorAll('a').map((link) => [link.className, link.dataset.alertRef]), [['alert-ref', 'd4e5f6']]);
  // 릴레이 글: 짧으면 말풍선, 긴 것(다이제스트)만 보고서.
  assert.deepEqual(flags(at('relay-short')), []);
  assert.equal(at('relay-short').querySelector('.report-head'), null);
  const relay = at('relay-long');
  assert.deepEqual(flags(relay), ['report', 'fleet-report']);
  assert.equal(relay.querySelector('.report-summary').textContent, '#c3d4e5 다이제스트 — 지난 1시간', '첫 줄 — 아래 「## 요약」 제목이 아니다');
  const relayBody = relay.querySelector('.body');
  assert.equal(relayBody.className, 'body');
  assert.equal(relayBody.textContent, digest, '「## 요약」도 글자 그대로');
  assert.deepEqual(relayBody.children.map((child) => [child.tagName, child.className]), [['SPAN', 'alert-title'], ['A', 'service-link']]);
  assert.deepEqual(relayBody.querySelectorAll('a').map((link) => link.getAttribute('href')), ['https://x.com/hande/status/1'], '허용 링크만 링크');
  // 다른 서비스 봇: 보고서 아님, `#번호` 이동 링크도 없다.
  const card = at('card');
  assert.deepEqual(flags(card), []);
  assert.equal(card.querySelector('a.alert-ref'), null);
});

test('알림 카드의 머리: 공유와 ⋯ 둘뿐 — ⋯ 를 누르면 「접기」와 「복사」(ok/hold 블록을 뗀 글)가 나온다', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  // 결과까지 보려고, 끝나지 않는 가짜 대신 바로 끝나는 클립보드를 쓴다.
  const { clipboard } = navigator, { writeText } = clipboard;
  clipboard.writeText = async (text) => { dom.copied.push(text); };
  t.after(() => { clipboard.writeText = writeText; });
  const alert = '[거실] #a1b2c3 저장 공간 85%\n일주일 안에 가득 찹니다.';
  const at = renderAttached(t, [{ key: 'alert-more', sender: FLEET, body: `${alert}\n\n[답변 필요] 비울까요?\n1. ok a1b2c3\n2. hold a1b2c3` }]);
  const li = at('alert-more');
  assert.deepEqual(actionButtons(li).map((button) => button.dataset.testid), ['report-toggle', 'report-share', 'report-more']);
  assert.equal(li.querySelector('[data-testid=report-share]').textContent, strings.chat.reportShare, '그림뿐인 단추도 읽을 이름이 있다');
  const more = li.querySelector('[data-testid=report-more]');
  assert.equal(more.getAttribute('aria-label'), strings.chat.alertMore);
  const item = (name) => { more.click(); return at.root.querySelector(`dialog [data-testid=${name}]`); };
  // 복사: 시트가 닫히고 글이 클립보드에 간다. 결과는 아래 알림 줄로 말한다.
  const before = dom.copied.length;
  item('report-more-copy').click();
  await new Promise((done) => setImmediate(done));
  assert.equal(dom.copied.length, before + 1);
  assert.equal(dom.copied.at(-1), alert);
  assert.equal(dialogCount(at.root), 0);
  assert.equal(at.root.querySelector('[data-testid=status]').textContent, strings.app.copied);
  // 접기: 한 줄로 접히고, 포커스는 화면에서 사라진 ⋯ 대신 「펼치기」로 간다. 펼치면 다시 ⋯ 로.
  item('report-more-fold').click();
  assert.ok(li.classList.contains('collapsed'));
  const toggle = li.querySelector('[data-testid=report-toggle]');
  assert.equal(toggle.textContent, strings.chat.reportExpand);
  assert.ok(dom.document.activeElement === toggle, '접으면 「펼치기」에 포커스');
  toggle.click();
  assert.ok(!li.classList.contains('collapsed'));
  assert.ok(dom.document.activeElement === more, '펼치면 ⋯ 에 포커스');
});

test('CSS: 플릿 알림 보고서 본문은 한 단계 작은 글, 접히면 미리보기 카드도 숨김', () => {
  const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
  assert.match(css, /^\.fleet-report \.report-card \.body \{ font-size: var\(--text-ms\); \}/m, '알림 글만 — 카드 안의 질문은 보통 크기');
  assert.match(css, /\.bubble\.fleet-report\.collapsed \.link-preview \{ display: none; \}/);
});

test('CSS: 보고서는 대화 한 열을 다 쓰고 알림 카드는 580 까지 · 접히면 본문 숨김', () => {
  const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
  assert.match(css, /^\.bubble\.report \{ align-self: stretch; \}/m);
  assert.match(css, /^\.bubble\.fleet-report \{ align-self: flex-start; width: 580px; \}/m);
  assert.match(css, /^\.bubble\.collapsed \.report-card \.body, \.bubble\.collapsed \.report-card \.skill-chips \{ display: none; \}/m, '접어도 아래 질문 카드의 글은 남는다');
});

test('CSS: 표 칸은 글자 단위로 쪼개지지 않는다 — 긴 코드 · 주소만 칸 안에서 끊고, 그래도 넘치면 표가 옆으로 밀린다', () => {
  const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
  assert.match(css, /^\.body\.md td, \.body\.md th \{[^}]*word-break: keep-all; overflow-wrap: break-word;/m);
  assert.match(css, /^\.body\.md td code \{ overflow-wrap: anywhere; \}/m, '64자 SHA 하나가 표 전체를 밀지 않는다');
  assert.match(css, /^\.body\.md td:has\(code, a\) \{ min-width: 7em; \}/m, '짧은 SHA · 번호 링크는 쪼개지지 않는다');
  assert.match(css, /^\.body\.md \.md-table \{ overflow-x: auto; max-width: 100%; \}/m);
  // anywhere 를 칸 자체에 걸면 칸의 최소 폭이 한 글자가 된다 — 「결과」가 두 줄이 되고 여섯 칸 표는 한 글자씩 세로로 섰다.
  const cellRules = [...css.matchAll(/^([^{}\n]+)\{([^}]*)\}/gm)].filter(([, selector]) => selector.split(',').some((part) => /\bt[dh]$/.test(part.trim())));
  assert.ok(cellRules.length >= 2);
  for (const [, selector, body] of cellRules) assert.doesNotMatch(body, /anywhere|break-all/, selector.trim());
});

test('bubble: 내가 공유·붙여넣은 긴 보고서(isReport)는 me-report — 에이전트 보고서와 겹치지 않는다(오너 2026-12-07)', () => {
  const shared = '## #947 카메라 촬영 — 리뷰 결과\n- 확정 사실\n- 남은 일';
  const at = renderBubbles([
    { key: 'me-report', isMe: true, sender: ME, body: shared },
    { key: 'me-short-md', isMe: true, sender: ME, body: '**굵게** 한 줄' },   // 서식은 있지만 보고서가 아니다
    { key: 'me-long-plain', isMe: true, sender: ME, body: lines(13, '줄') },   // 길지만 서식이 없다
    { key: 'me-undecryptable', kind: 'undecryptable', isMe: true, sender: ME, body: shared },
    { key: 'person-report', sender: 'mom-web-bbbbbb', body: shared },   // 남의 글
    { key: 'me-agent', isMe: true, isAgent: true, sender: AGENT, body: shared },   // 에이전트 보고서가 먼저 — 둘이 겹치지 않는다
    // 실제로는 오지 않는 조합으로 두 조건(보고서 카드가 아님 · 에이전트 글이 아님)을 따로 지킨다.
    { key: 'me-fleet', isMe: true, sender: FLEET, body: `[서서] #a1b2c3 디스크\n\n${shared}` },
    { key: 'me-agent-service', isMe: true, isAgent: true, sender: 'card-bot', body: shared },
  ]);
  const mine = at('me-report');
  assert.deepEqual(flags(mine), ['me-report']);
  assert.equal(mine.querySelector('.report-head'), null, '보고서 카드 머리 없음 — 종이 면 말풍선');
  assert.equal(mine.querySelector('.foot').textContent, TIME);
  for (const key of ['me-short-md', 'me-long-plain', 'me-undecryptable', 'person-report', 'me-agent-service']) assert.deepEqual(flags(at(key)), [], key);
  assert.deepEqual(flags(at('me-agent')), ['report']);
  assert.deepEqual(flags(at('me-fleet')), ['report', 'fleet-report']);
});

test('CSS: 말풍선은 대화 열 밖으로, 본문은 말풍선 밖으로 나가지 않는다 · 내 긴 보고서는 면 + 사람 색 줄, 전송 상태 규칙이 뒤에서 덮는다', () => {
  const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
  assert.match(css, /^\.bubble \{[^}]*max-width: calc\(100% - 2 \* var\(--col\)\);/m);
  assert.match(css, /^\.bubble-line \{[^}]*max-width: 100%;/m);
  assert.match(css, /^\.bubble \.body \{\n  min-width: 0;\n  max-width: 100%;/m, '넓은 표와 코드가 말풍선을 벌리지 않는다 — 제 칸 안에서 옆으로 밀린다');
  const meReport = css.indexOf('.bubble[data-me="true"].me-report .body {');
  assert.ok(meReport > 0);
  assert.match(css.slice(meReport, css.indexOf('\n', meReport)), /background: var\(--surface\); color: var\(--text\);.*border-right: 4px solid var\(--person\)/);
  // queued·failed 표시가 보고서 면에 가려지지 않게: 전송 상태 규칙이 같은 특이도로 뒤에 온다.
  assert.ok(css.indexOf('.bubble[data-me="true"].failed .body {') > meReport);
  assert.ok(css.indexOf('.bubble[data-me="true"].queued .body, .bubble[data-me="true"].sending .body {') > meReport);
});
