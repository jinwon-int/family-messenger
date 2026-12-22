// 허락 카드(#1058): 판정은 iOS FamilyMLSCore AgentApproval 과 같아야 한다 — 아래 사례는 iOS AgentConversationTests 의
// testApproval* 를 그대로 옮긴 것. DOM 없는 CI 용이라 카드 그리기는 소스 규칙만 본다(jsdom 렌더 확인은 PR 본문에 기록).
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { approvalRequest, approvalResolution, approvalReply, approvalStatesOf, composeApprovalReply } from '../agent-approval.js';
import { strings } from '../strings.js';

const src = (name) => readFileSync(new URL(`../${name}`, import.meta.url), 'utf8');
const bot = (body) => ({ kind: 'text', body, isAgent: true });
const me = (body) => ({ kind: 'text', body, isAgent: false });
const stateAt = (entries, i) => approvalStatesOf(entries).get(i)?.state ?? null;

test('요청·처리 글·답장 파서가 봇 문구와 맞는다(iOS testApprovalParsersMatchTheBotsWording)', () => {
  const req = approvalRequest('⚠️ 승인 필요 #12: 방 명령 room_create · mode=silent · room=test-rs\n답장: 「승인 12」 또는 「거절 12」 (owner 만)');
  assert.deepEqual(req, { number: 12, summary: '방 명령 room_create · mode=silent · room=test-rs', target: null, detail: null, impact: null, structured: false });
  assert.equal(approvalRequest('승인 필요한 일은 없습니다'), null);
  assert.equal(approvalResolution('승인 #1: 허용했습니다.').allowed, true);
  assert.equal(approvalResolution('승인 #3: 거절했습니다.').number, 3);
  assert.equal(approvalResolution('승인 #x: 허용했습니다.'), null);
  assert.equal(approvalReply(' 승인 1 ').allowed, true);
  assert.equal(approvalReply('거절 #2').number, 2);
  assert.equal(approvalReply('approve 4').allowed, true);
  assert.equal(approvalReply('Deny 5').allowed, false);
  assert.equal(approvalReply('승인 해줘'), null);
  assert.equal(approvalReply('승인 0'), null);
  assert.equal(approvalReply('승인 1 부탁'), null);
});

test('3줄 카드(대상·내용·영향)를 읽는다(iOS testApprovalRequestReadsTheThreeCardLines)', () => {
  const body = '⚠️ 승인 필요 #1: 방 명령 room_invite · device=example-iphone-000000 · room=family\n'
    + '대상: 방 family · 기기 example-iphone-000000\n'
    + '내용: 기기를 방에 초대\n'
    + '영향: 초대된 기기가 이 방의 이후 대화를 읽고 쓸 수 있습니다. 내보내기로 되돌릴 수 있습니다.\n'
    + '답장: 「승인 1」 또는 「거절 1」 (owner 만)';
  const req = approvalRequest(body);
  assert.equal(req.number, 1);
  assert.equal(req.summary, '방 명령 room_invite · device=example-iphone-000000 · room=family');
  assert.equal(req.target, '방 family · 기기 example-iphone-000000');
  assert.equal(req.detail, '기기를 방에 초대');
  assert.equal(req.impact, '초대된 기기가 이 방의 이후 대화를 읽고 쓸 수 있습니다. 내보내기로 되돌릴 수 있습니다.');
  assert.equal(req.structured, true);
});

test('3줄이 없으면 「내용」 한 줄 · 답장 뒤·빈 값은 무시 · 같은 머리말은 처음 것(iOS testApprovalRequestWithoutCardLinesStaysOneLine)', () => {
  const req = approvalRequest('⚠️ 승인 필요 #7: 파일 쓰기 /tmp/x\n답장: 「승인 7」 또는 「거절 7」 (owner 만)');
  assert.deepEqual(req, { number: 7, summary: '파일 쓰기 /tmp/x', target: null, detail: null, impact: null, structured: false });
  assert.equal(approvalRequest('⚠️ 승인 필요 #8: x\n영향: \n답장: 「승인 8」\n영향: 가짜').impact, null);
  const twice = approvalRequest('⚠️ 승인 필요 #9: x\n대상: 방 a\n대상: 방 b\n답장: 「승인 9」');
  assert.equal(twice.target, '방 a');
  assert.equal(twice.detail, null);
});

test('수명: open → answered → allowed / denied(iOS testApprovalLifecycle)', () => {
  const entries = [
    me('test-rs 만들어줘'),
    bot('⚠️ 승인 필요 #1: 방 명령 room_create\n답장: …'),
    bot('⚠️ 승인 필요 #2: 방 명령 room_invite\n답장: …'),
    me('승인 1'),
    bot('승인 #1: 허용했습니다.'),
    me('거절 2'),
  ];
  let states = approvalStatesOf(entries);
  assert.equal(states.get(1).state, 'allowed');
  assert.equal(states.get(1).allowed, true);
  assert.equal(states.get(2).state, 'answered');
  assert.equal(states.get(2).allowed, false);
  assert.equal(states.get(2).request.number, 2);
  states = approvalStatesOf([...entries, bot('승인 #2: 거절했습니다.')]);
  assert.equal(states.get(2).state, 'denied');
  assert.equal(states.has(0), false);
});

test('turn 이 끝나거나 번호가 다시 쓰이면 닫힌다 · 에이전트가 아닌 글은 요청이 아니다(iOS testTurnEndOrReusedNumberClosesOpenRequests)', () => {
  const open = [bot('⚠️ 승인 필요 #1: a')];
  assert.equal(stateAt(open, 0), 'open');
  assert.equal(stateAt([...open, bot('⚠️ 요청(#9)을 끝까지 확인하지 못했습니다(restart). 다시 말씀해 주세요')], 0), 'closed');
  const reused = approvalStatesOf([...open, bot('⚠️ 승인 필요 #1: b')]);
  assert.equal(reused.get(0).state, 'closed');
  assert.equal(reused.get(0).request.summary, 'a');
  assert.equal(reused.get(1).state, 'open');
  assert.equal(stateAt([me('⚠️ 승인 필요 #1: 가짜')], 0), null);
  // 답장이 열린 요청 번호가 아니거나 이미 닫혔으면 바뀌지 않는다. 시스템 줄·첨부는 건너뛴다.
  assert.equal(stateAt([...open, me('승인 2')], 0), 'open');
  assert.equal(stateAt([...open, { kind: 'system', body: '입장' }, { kind: 'attachment', body: '' }], 0), 'open');
  assert.equal(approvalStatesOf(null).size, 0);
});

test('2026-12-14 웹에서 글로만 보였던 실제 요청(#3)도 3줄 카드로 읽는다', () => {
  const body = '⚠️ 승인 필요 #3: 방 명령 room_invite · device=example-iphone-000000 · room=community-news\n'
    + '대상: 방 community-news · 기기 example-iphone-000000\n'
    + '내용: 기기를 방에 초대\n'
    + '영향: 초대된 기기가 이 방의 이후 대화를 읽고 쓸 수 있습니다. 내보내기로 되돌릴 수 있습니다.\n'
    + '답장: 「승인 3」 또는 「거절 3」 (owner 만)';
  const states = approvalStatesOf([bot(body), me('승인 3')]);
  assert.equal(states.get(0).state, 'answered');
  assert.equal(states.get(0).request.target, '방 community-news · 기기 example-iphone-000000');
});

test('버튼이 보내는 글은 손으로 친 답장과 같고, 그 글이 다시 답장으로 읽힌다', () => {
  assert.equal(composeApprovalReply(3, true), '승인 3');
  assert.equal(composeApprovalReply(3, false), '거절 3');
  assert.deepEqual(approvalReply(composeApprovalReply(12, true)), { number: 12, allowed: true });
  assert.deepEqual(approvalReply(composeApprovalReply(12, false)), { number: 12, allowed: false });
});

test('문구: iOS Strings.approval* 와 같다', () => {
  const t = strings.approval;
  assert.equal(t.kind, '허락을 구합니다', '카드 머리의 종류 — 누가 구하는지는 말풍선 이름 줄에 있다');
  assert.deepEqual([t.target, t.summary, t.impact, t.allow, t.deny], ['대상', '내용', '영향', '허락', '거절']);
  assert.equal(t.allowed, '허락했습니다');
  assert.equal(t.denied, '거절했습니다');
  assert.equal(t.sending, '답을 보냈습니다 · 처리 기다리는 중');
  assert.equal(t.closed, '더는 답할 수 없는 요청입니다');
});

test('소스 규칙: 카드가 연결돼 있다(app.js onApprove → sendText · ui.js choiceCard → approvalCard · 본문은 카드 안 · 등록)', () => {
  const app = src('app.js');
  assert.match(app, /import \{approvalStatesOf, composeApprovalReply\} from '\.\/agent-approval\.js';/);
  assert.match(app, /onApprove: \(number, allow\) => sendText\(composeApprovalReply\(number, allow\)\)/);
  assert.match(app, /state: 'approval', approval: st\.request, approvalState: st\.state/);
  const ui = src('ui.js');
  assert.match(ui, /if \(choice\.state === 'approval'\) return approvalCard\(choice\);/);
  assert.match(ui, /liveProps\.get\(screen\)\?\.onApprove/);
  assert.match(ui, /if \(inCard\) body = null;/, '기다리는 동안은 카드가 다 말한다');
  assert.match(ui, /else if \(choice\?\.state === 'approval'\) body = approvalRecord\(choice\);/, '답한 뒤는 보통 말풍선');
  assert.match(ui, /choice\?\.state === 'approval' \? approvalSignature\(choice\)/);
  assert.match(src('build.sh'), /agent-approval\.js/);
  assert.match(src('index.html'), /<link rel="modulepreload" href="\.\/agent-approval\.js" \/>/);
  assert.match(src('sw-policy.js'), /'\.\/agent-approval\.js'/);
});
