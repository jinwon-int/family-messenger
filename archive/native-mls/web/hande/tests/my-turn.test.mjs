// 리디자인 4차 1b 「내 차례」(#954 조각 ④): 카드 가족 · 직접 답변 카드 · 입력창 위 도크. DOM 없는 CI 용 — 순수 함수와 소스 규칙만 본다.
// (jsdom 렌더 확인은 PR 본문에 기록.)
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { openTurn } from '../agent-choices.js';
import { strings } from '../strings.js';

const agent = (key, body) => ({ key, kind: 'text', body, isAgent: true, isService: false, isMe: false });
const mine = (key, body) => ({ key, kind: 'text', body, isAgent: false, isService: false, isMe: true });
const CARD = '고르세요\n\n**[답변 필요]** 하나만 선택\n1. 앱 먼저\n2. (권장) 웹부터 구현';
const ASK = '정리했습니다.\n\n**[직접 답변]** 정부24 신청내역의 처리 상태를 알려 주세요.';

test('openTurn: 열린 선택 카드 — 대표 항목은 첫 권장', () => {
  assert.deepEqual(openTurn([agent('a', CARD)]), { kind: 'choice', key: 'a', mode: 'one', count: 2, number: 2, label: '(권장) 웹부터 구현' });
});

test('openTurn: 직접 답변 줄 — 첫 질문 한 줄', () => {
  assert.deepEqual(openTurn([agent('a', ASK)]), { kind: 'ask', key: 'a', ask: '정부24 신청내역의 처리 상태를 알려 주세요.' });
});

test('openTurn: 카드와 직접 답변이 함께 있으면 카드가 앞선다(§7.1)', () => {
  assert.equal(openTurn([agent('a', `${ASK}\n\n${CARD}`)]).kind, 'choice');
});

test('openTurn: 답했거나(다음 글이 있음) 사람 글·내 글·빈 목록이면 null', () => {
  assert.equal(openTurn([agent('a', CARD), mine('b', '2')]), null);
  assert.equal(openTurn([agent('a', ASK), mine('b', '처리 중이에요')]), null);
  assert.equal(openTurn([{ ...agent('a', ASK), isAgent: false }]), null);
  assert.equal(openTurn([{ ...agent('a', ASK), isMe: true }]), null);
  assert.equal(openTurn([]), null);
  assert.equal(openTurn(null), null);
});

test('openTurn: 시스템 줄은 건너뛰고 마지막 저장 글의 키를 준다', () => {
  const turn = openTurn([agent('a', ASK), { key: 's', kind: 'system', body: '입장' }]);
  assert.equal(turn.key, 'a');
});

test('문구: 내 차례 머리 · 보내기 · 직접 답변 · 도크', () => {
  const t = strings.choices;
  assert.equal(t.turn, '내 차례');
  assert.equal(t.kindOne, '하나만 선택');
  assert.equal(t.kindMany, '여러 개 선택');
  assert.equal(t.chooseWho('서서'), '서서가 선택을 기다립니다');
  assert.equal(t.askWho('순욱'), '순욱이 답을 기다립니다');
  assert.equal(t.confirmWho('플릿 알림'), '플릿 알림이 확인을 기다립니다');
  assert.equal(t.sendIdle, '고른 뒤 보내기');
  assert.equal(t.sendNumber([1]), '1번 보내기');
  assert.equal(t.askWrite, '답 쓰기');
  assert.equal(t.elsewhere, '다른 기기에서 보냄');
  assert.equal(t.dockChoice({ mode: 'one', number: 1, label: '(권장) 웹부터 구현' }), '하나만 선택 · 1. (권장) 웹부터 구현');
  assert.equal(t.dockJump, '질문으로 가기');
});

const ui = readFileSync(new URL('../ui.js', import.meta.url), 'utf8');
const app = readFileSync(new URL('../app.js', import.meta.url), 'utf8');
const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');

test('도크는 입력창 바로 위 part — 꺼진 방에는 없다', () => {
  assert.match(ui, /const PART_ORDER = \[[^\]]*'closed', 'dock', 'composer'\];/);
  assert.match(ui, /dock: closed \? null : turnDock\(room\.turns \?\? \[\]\)/);
  // #1039(§10.6): 열린 질문마다 한 줄 — 카드가 보이는 줄은 숨기고, 보이는 줄이 없으면 도크를 숨긴다.
  assert.match(ui, /'data-testid': 'turn-dock-row', 'data-turn-key': turn\.key, hidden: true/);
  assert.match(ui, /if \(dock\.hidden !== !any\) dock\.hidden = !any;/);
  assert.match(css, /\.turn-dock \.turn-dock-row\[hidden\] \{ display: none; \}/);
  assert.match(css, /\.turn-dock\[hidden\] \{ display: none; \}/);
});

test('도크 보이기는 스크롤·방 열기·같은 방 재렌더마다 다시 맞춘다', () => {
  assert.match(ui, /list\.addEventListener\('scroll', \(\) => \{[^\n]*syncTurnDock\(/);
  const mount = ui.slice(ui.indexOf('const mount = ({ focus }) => {'));
  assert.match(mount.slice(0, mount.indexOf('};')), /syncTurnDock\(screen\);/);
  const patch = ui.slice(ui.indexOf('function patchRoomScreen('));
  assert.match(patch.slice(0, patch.indexOf('\n}\n')), /syncTurnDock\(screen\);/);
});

test('app.js: 도크 차례·직접 답변 카드·인용·다른 기기 표시를 넘긴다', () => {
  assert.match(app, /turns: S\.halted \? \[\] : openTurns\(R\.entries\),/);
  assert.match(app, /onQuote: quoteIntoDraft,/);
  assert.match(app, /out\.set\(turn\.key, \{state: 'ask', ask: turn\.ask,/);
  // #1039(§10.3): §10 질문의 「답 쓰기」는 번호 붙은 답장 인용 v2 — §9 질문은 `> 질문` 한 줄 그대로.
  assert.match(app, /composeQuoted\(\{name: q\.name, seq: q\.seq, question: \{kind: 'ask', ask: q\.ask\}, body: ''\}\)/);
  assert.match(app, /const next = draft\.startsWith\(quote\) \? draft : `\$\{quote\}\$\{draft\}`;/, '같은 인용을 두 번 넣지 않는다');
  // #1009: 답은 바로 다음 글이 아닐 수 있다 — choiceState 가 준 위치(by)의 글로 「다른 기기에서 보냄」을 정한다.
  assert.match(app, /sentElsewhere\(R\.entries\[st\.by\]\)/);
  assert.match(app, /return Boolean\(entry\?\.sender\) && entry\.sender !== app\.device;/);
});

test('#1009 「답변 안 함」: 카드·직접 답변 카드의 둘째 버튼이 평소 전송 경로로 한 줄을 보낸다', () => {
  assert.equal(strings.choices.dismiss, '답변 안 함');
  assert.equal(strings.choices.dismissed, '— 답변 안 함');
  assert.ok(strings.choices.dismissLabel.length > 0);
  // 어느 질문을 닫는지 인용 줄로 싣는다(§9.2 보낼 글) — 인용 없이 나가면 에이전트가 지금 하던 일에 대한 말로 읽었다.
  // #1039(§10.3): §10 질문이면 번호 붙은 인용(`> 이름 #seq: …` + 빈 줄), §9 질문이면 옛 인용 줄(seq 없음 → composeDismiss).
  assert.match(app, /onDismiss: \(question\) => sendText\(composeQuoted\(\{name: question\?\.name, seq: question\?\.multi \? question\.seq : null, question, body: DISMISS_TEXT\}\)\),/);
  assert.match(app, /onChoose: \(numbers, labels, question\) => sendText\(composeQuoted\(/);
  assert.match(ui, /questionOf\(choice, entry, \{ kind: 'choice', mode: one \? 'one' : 'many', count: items\.length \}\)/, '선택 카드: 종류·개수만 넘긴다(라벨 없음)');
  assert.match(ui, /questionOf\(choice, entry, \{ kind: 'ask', ask: choice\.ask \}\)/, '직접 답변 카드: 질문 한 줄');
  assert.match(ui, /onChoose\(picked\(\), items\.map\(\(item\) => item\.label\), question\)/);
  assert.match(ui, /onDismiss\(question\)/);
  assert.match(ui, /'data-testid': 'turn-dismiss'/);
  assert.match(ui, /class: 'choice-actions turn-actions' \}, send, skip\)/, '선택 카드: [보내기] 옆');
  assert.match(ui, /class: 'turn-actions' \}, write, skip\)/, '직접 답변 카드: [답 쓰기] 옆');
  assert.match(ui, /if \(choice\.state === 'dismissed'\) \{/, '닫힌 뒤 한 줄로 접힌다');
  assert.match(ui, /skip\.disabled = locked;/, '보내는 중·쓸 수 없는 방에서는 잠긴다');
  assert.match(css, /\.turn-card \.turn-skip \{/);
});

test('#1009 열린 차례는 마지막 글이 아니어도 남는다 — 도크·카드의 키는 질문 글이다', () => {
  const later = [agent('a', CARD), agent('p', '중간 보고입니다.'), mine('m', '잠깐만요')];
  assert.deepEqual(openTurn(later), { kind: 'choice', key: 'a', mode: 'one', count: 2, number: 2, label: '(권장) 웹부터 구현' });
  assert.deepEqual(openTurn([agent('a', ASK), agent('p', '중간 보고입니다.')]), { kind: 'ask', key: 'a', ask: '정부24 신청내역의 처리 상태를 알려 주세요.' });
  assert.equal(openTurn([...later, mine('d', '답변 안 함')]), null);
  assert.equal(openTurn([agent('a', ASK), agent('p', '중간 보고입니다.'), mine('d', '답변 안 함')]), null);
});

test('직접 답변 카드가 열린 동안 본문의 같은 줄은 숨긴다(복사 글은 그대로)', () => {
  assert.match(css, /\.bubble\.turn-ask-open \.body\.md \.md-ask \{ display: none; \}/);
  assert.match(ui, /if \(askOpen && entry\.isAgent && !preview && askOnly\(agentText\)\) body = null;/);
});


test('#1039 관리번호: 카드 머리·도크의 Q<seq>, 목록 「답변 필요 N」, 7일 「오래됨」', () => {
  const t = strings.choices;
  assert.equal(t.qLabel(4821), 'Q4821');
  assert.equal(t.stale, '오래됨');
  assert.equal(strings.rooms.answerBadgeCount(1), '답변 필요');
  assert.equal(strings.rooms.answerBadgeCount(2), '답변 필요 2');
  assert.match(ui, /'data-testid': 'turn-q'/);
  assert.match(ui, /r\.answerBadgeCount\(room\.answer\?\.total \?\? 1\)/);
  assert.match(ui, /room\.answer\?\.total \?\? null, room\.time/, '개수가 바뀌면 행을 다시 그린다');
  assert.match(app, /const answer = turns\.length > 0 \? \{\.\.\.turns\[0\], total: turns\.length, question: turnQuestion\(turns\[0\], R\.entries\)\} : null;/, '미리보기는 가장 오래된 열린 질문의 글(§7.3)');
});
