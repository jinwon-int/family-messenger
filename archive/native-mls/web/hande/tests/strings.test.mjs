// 순수 도우미 테스트(node:test, DOM 없음): node --test archive/native-mls/web/hande/tests/strings.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  ACTOR, ROOM, DEVICE, AGENT_ACTORS, strings, allStringsFilled, peopleNames,
  formatTime, formatClock, dayLabel, dayKey, groupFingerprint, displayName, isAgentDevice, isServiceDevice, actorOf, isMine, relativeTime,
  participantOf, isOneToOne, participantCount, groupParticipants, typingNames, typingLabel, subjectParticle, objectParticle, ownedDeviceLabel,
  humanSize, previewLine, haltGuidance, roomLabel, agentNames, fingerprintRows, countWord, callableAgents,
  setNicknames, currentNicknames, setNicknameOwners, currentNicknameOwners,
} from '../strings.js';

test('ACTOR: 소문자 시작, 영문 소문자·숫자 2~16자', () => {
  for (const ok of ['mom', 'dad', 'jiyu', 'a1', 'abcdefghijklmnop']) assert.ok(ACTOR.test(ok), ok);
  for (const bad of ['', 'a', 'Mom', '1mom', 'mom-web', 'mom dad', 'abcdefghijklmnopq', 'bot_1']) assert.ok(!ACTOR.test(bad), bad);
});

test('ROOM: 소문자·숫자 시작, 하이픈 허용, 최대 48자', () => {
  for (const ok of ['family', 'f', '1room', 'a-b-c', 'a'.repeat(48)]) assert.ok(ROOM.test(ok), ok);
  for (const bad of ['', '-x', 'Family', 'a_b', 'a b', 'a'.repeat(49)]) assert.ok(!ROOM.test(bad), bad);
});

test('DEVICE: 영문·숫자·하이픈·밑줄 1~64자', () => {
  for (const ok of ['mom-web-1a2b3c', 'owner-iphone-27a879', 'bot-gongmyoung', 'A_b-1', 'x'.repeat(64)]) assert.ok(DEVICE.test(ok), ok);
  for (const bad of ['', 'mom web', 'mom.web', '한데', 'x'.repeat(65)]) assert.ok(!DEVICE.test(bad), bad);
});

test('formatTime / formatClock: 현지 시간 두 자리', () => {
  const ms = new Date(2026, 9, 19, 9, 5, 7).getTime();
  assert.equal(formatTime(ms), '09:05');
  assert.equal(formatClock(ms), '09:05:07');
  assert.equal(formatTime(new Date(2026, 9, 19, 23, 59).getTime()), '23:59');
  assert.equal(formatTime(null), '');
  assert.equal(formatTime(0), '');
  assert.equal(formatTime(NaN), '');
});

test('dayLabel / dayKey: 2026년 10월 18일 일요일', () => {
  const sunday = new Date(2026, 9, 18, 14, 0).getTime();
  assert.equal(dayLabel(sunday), '2026년 10월 18일 일요일');
  assert.equal(dayLabel(new Date(2026, 9, 19).getTime()), '2026년 10월 19일 월요일');
  assert.equal(dayLabel(new Date(2026, 0, 3).getTime()), '2026년 1월 3일 토요일');
  assert.equal(dayKey(sunday), '2026-10-18');
  assert.equal(dayKey(new Date(2026, 9, 18, 23, 59).getTime()), dayKey(sunday));
  assert.notEqual(dayKey(new Date(2026, 9, 19, 0, 0).getTime()), dayKey(sunday));
  assert.equal(dayLabel(undefined), '');
});

test('groupFingerprint: 4자리씩 띄움', () => {
  assert.equal(groupFingerprint('abcdefgh'), 'abcd efgh');
  assert.equal(groupFingerprint('abcdefghij'), 'abcd efgh ij');
  const hex = 'a'.repeat(64);
  const grouped = groupFingerprint(hex);
  assert.equal(grouped.split(' ').length, 16);
  assert.equal(grouped.replaceAll(' ', ''), hex);
  assert.equal(groupFingerprint('ab cd ef'), 'abcd ef');
  assert.equal(groupFingerprint(''), '');
  assert.equal(groupFingerprint(null), '');
});

test('fingerprintRows: 4자 묶음을 둘씩 짝지어 「xxxx xxxx」 — 64자 지문이면 8행, 짧으면 있는 만큼(디자인 2차-A §A1, iOS FingerprintRows)', () => {
  const hex = '0123456789abcdef'.repeat(4);
  const rows = fingerprintRows(hex);
  assert.equal(rows.length, 8);
  assert.equal(rows[0], '0123 4567');
  assert.equal(rows[7], '89ab cdef');
  assert.equal(rows.join(' ').replaceAll(' ', ''), hex, '행을 이으면 원래 지문');
  assert.deepEqual(rows, groupFingerprint(hex).split(' ').reduce((acc, g, i) => { if (i % 2 === 0) acc.push(g); else acc[acc.length - 1] += ` ${g}`; return acc; }, []), 'groupFingerprint 와 같은 묶음');
  assert.deepEqual(fingerprintRows('abcdefgh'), ['abcd efgh']);
  assert.deepEqual(fingerprintRows('abcdefghij'), ['abcd efgh', 'ij']);
  assert.deepEqual(fingerprintRows('ab cd ef gh'), ['abcd efgh'], '공백은 걷어 낸다');
  assert.deepEqual(fingerprintRows(''), []);
  assert.deepEqual(fingerprintRows(null), []);
  assert.equal(fingerprintRows(hex, 4).length, 4);
});

test('countWord: 한·두·세 번, 넷부터는 숫자(iOS Strings.countWord)', () => {
  assert.equal(countWord(0), '한 번');
  assert.equal(countWord(1), '한 번');
  assert.equal(countWord(2), '두 번');
  assert.equal(countWord(3), '세 번');
  assert.equal(countWord(4), '4번');
  assert.equal(countWord(12), '12번');
  assert.equal(countWord(undefined), '한 번');
  assert.equal(strings.notify2.inviteAutoFailed(2), '자동 수락이 두 번 안 됐습니다. 다시 해도 괜찮습니다.');
  assert.equal(strings.notify2.inviteAutoFailed(5), '자동 수락이 5번 안 됐습니다. 다시 해도 괜찮습니다.');
});

test('디자인 2차-A 문구: iOS Strings+Onboarding·Strings+Agent 와 같은 글, 기술값(403) 없음', () => {
  const o = strings.onboarding;
  assert.equal(o.declaration, '한데에는 회원가입이 없습니다. 가족 운영자가 등록해 줍니다.');
  assert.equal(o.actorTitle, '이 기기를 쓰는 분의 이름');
  assert.equal(o.actorHint, '한 번 정하면 바꿀 수 없어요', '접힌 줄의 이름이라 마침표가 없다');
  // #1021: 웹의 「이 기기 지우기」는 이름을 남긴다 — 「지우면 바꿀 수 있다」고 말하지 않고, 등록 전의 「이름 다시 입력」을 가리킨다.
  for (const line of [o.actorDetail, strings.actor.hint]) {
    assert.match(line, /「이름 다시 입력」/);
    assert.match(line, /「이 기기 지우기」를 해도 이름은 그대로/);
    assert.doesNotMatch(line, /지우고 새 기기로 다시 등록/);
  }
  assert.equal(strings.enroll.rechoose, strings.rechoose.title);
  // #1031: 이름 불일치 안내는 화면의 「이름 다시 입력」 버튼을 같은 글자로 가리키고, 두 이름을 모두 보여 준다.
  const mismatch = strings.enroll.actorMismatch('mom', ['dad', 'mother']);
  assert.ok(mismatch.includes(`「${strings.enroll.rechoose}」`));
  assert.match(mismatch, /지금 이름\(mom\)이 이미 쓰는 기기의 이름\(dad, mother\)과 다릅니다/);
  assert.equal(o.actorInvalid, '영문 소문자와 숫자 2~16자로 써 주세요');
  assert.equal(o.enrollTitle, '이 기기 등록');
  assert.equal(o.enrollWaitingOperator, '운영자 승인을 기다리는 중');
  assert.doesNotMatch(o.enrollWaitingOperator, /403|device_subject_mismatch/, '대기 문구에 기술값 없음');
  assert.equal(o.enrollWaitingSibling, '다른 기기의 승인을 기다리는 중');
  assert.equal(o.enrollUntil('21:40'), '21:40까지');
  assert.equal(o.step(2, 2), '2단계 중 2단계');
  assert.deepEqual(o.stepNames, ['이름', '등록'], '웹은 이름 · 등록 두 칸');
  assert.equal(o.fingerprintRowLabel(3, '1a2b 3c4d'), '3번, 1a2b 3c4d');
  assert.equal(o.fingerprintRowLabel(3, '1a2b 3c4d', false), '3번, 1a2b 3c4d, 맞춤 표시 안 됨');
  assert.equal(o.fingerprintRowLabel(3, '1a2b 3c4d', true), '3번, 1a2b 3c4d, 맞춤 표시 됨');
  const a = strings.approve2;
  assert.equal(a.times('21:10', '21:40'), '21:10에 요청했고 21:40에 끝납니다.');
  assert.equal(a.compareTitle, '새 기기 화면과 한 줄씩 맞춰 보고, 같은 줄을 누르세요.');
  assert.equal(a.progress(3, 8), '3 / 8');
  assert.equal(a.allMatched, '모두 맞췄습니다');
  assert.equal(a.disabled(8), '8줄을 모두 맞춰 보세요');
  assert.equal(a.disabledAccessibility(8), '8줄을 모두 맞춘 뒤 승인할 수 있습니다');
  assert.equal(a.warning, '한 줄이라도 다르면 승인하지 말고 운영자에게 알려 주세요.');
  assert.equal(a.mismatch, '다릅니다');
  assert.equal(a.later, '나중에');
  assert.equal(a.approvedTitle('jiyu-ipad'), 'jiyu-ipad 기기를 승인했습니다');
  assert.equal(a.approvedBody, '이 기기가 있는 대화방에 자동으로 초대합니다.');
  assert.equal(a.rejectedTitle, '승인하지 않았습니다');
  assert.equal(a.rejectedBody('jiyu-ipad'), 'jiyu-ipad 기기는 들어오지 못합니다. 운영자에게 지문이 달랐다고 알려 주세요.');
  assert.equal(a.copyDiagnostics, '진단 기록 복사');
  const s = strings.settings2;
  assert.deepEqual([s.server, s.screen, s.thisDevice, s.deviceManage, s.account, s.danger, s.about], ['서버', '화면', '이 기기', '기기 관리', '계정', '위험 구역', '정보']);
  assert.equal(s.operatorInfo, '운영자용 정보');
  assert.equal(s.wipeDangerBody, '이 기기의 키와 대화가 모두 지워집니다. 되돌릴 수 없습니다.');
  assert.equal(s.copied, '복사했습니다');
  const n = strings.notify2;
  assert.equal(n.empty, '새 알림이 없어요');
  assert.equal(n.emptyBody, '받은 초대와 새 기기 승인이 여기 모입니다.');
  assert.equal(n.hint, '수락이 안 되면 「기록 복사」로 운영자에게 보내 주세요. 비밀값은 들어가지 않습니다.');
  assert.equal(n.inviteTitle('할머니댁'), '「할머니댁」에 초대받았습니다');
  assert.equal(n.inviteFailedTitle('할머니댁'), '「할머니댁」에 들어가지 못했습니다');
  assert.equal(n.inviteBody, '운영자가 이 기기를 초대했습니다.');
  assert.equal(n.copyLogsShort, '기록 복사');
  assert.equal(strings.closed.title, '운영자가 이 대화방을 닫았습니다');
  assert.equal(strings.closed.body, '지난 글은 읽을 수 있습니다. 다시 열려면 운영자에게 말해 주세요.');
  // 웹은 보내기 대기열이 없다(#837) — 「이어서 보냅니다」가 아니라 받는 쪽만 말한다.
  assert.equal(`${strings.closed.offlineTitle} ${strings.closed.offlineBody}`, '연결이 끊겼습니다. 연결되면 새 글을 이어서 받습니다.');
  assert.equal(strings.empty.roomsHint, '운영자가 초대하면 여기에 자리가 생겨요.');
  assert.equal(strings.empty.invitesAbove, '위의 초대를 수락하면 여기에 자리가 생겨요.');
});

test('actorOf / isAgentDevice', () => {
  assert.equal(actorOf('mom-web-1a2b3c'), 'mom');
  assert.equal(actorOf('dad'), 'dad');
  assert.ok(AGENT_ACTORS.has('bot'));
  assert.ok(isAgentDevice('bot-gongmyoung'));
  assert.ok(isAgentDevice('bot'));
  assert.ok(!isAgentDevice('botty-pc'));
  assert.ok(!isAgentDevice('mom-web-1a2b3c'));
});

test('displayName: 사람은 Matrix 닉네임 · 기기 종류, 봇은 Matrix 닉네임(🤖 접두 없음)', () => {
  assert.equal(displayName('owner-iphone-27a879'), '진원 · 아이폰');
  assert.equal(displayName('owner-pc'), '진원 · PC');
  assert.equal(displayName('mom-web-1a2b3c'), 'mom · PC');
  assert.equal(displayName('jungin-ipad-0f'), '쩡이🍎 · 아이패드');
  assert.equal(displayName('dad'), 'dad');
  assert.equal(displayName('mom-tablet-1'), 'mom');
  // 옛 봇 기기 bot-<node>
  assert.equal(displayName('bot-gongmyoung'), '공명✴️');
  assert.equal(displayName('bot-gongmyoung-2'), '공명✴️');
  assert.equal(displayName('bot-luna'), 'luna');
  assert.equal(displayName('bot'), '에이전트');
  // 새 봇 기기 <node>-<suffix>(#422) — actor 가 노드 이름
  assert.equal(displayName('dungae-bot'), '등애🎭');
  assert.equal(displayName('sogyo-bot'), '소교✴️');
  assert.equal(displayName('soonwook-bot'), '순욱✴️');
  assert.equal(displayName('gongmyoung-bot-1a2b'), '공명✴️');
  assert.equal(displayName(''), '');
  assert.equal(displayName(null), '');
});

test('participantOf / isOneToOne: 사람은 actor, 봇은 노드 단위로 세어 둘 이하면 1:1', () => {
  assert.equal(participantOf('owner-web-aaaaaa'), 'owner');
  assert.equal(participantOf('owner-iphone-27a879'), 'owner');
  assert.equal(participantOf('bot-gongmyoung'), 'agent:gongmyoung');
  assert.equal(participantOf('gongmyoung-bot-1a2b'), 'agent:gongmyoung');
  assert.equal(participantOf('bot-luna'), 'agent:luna');
  // 오너(PC·아이폰) ↔ 공명(옛·새 기기) = 1:1
  assert.equal(isOneToOne(['owner-web-aaaaaa', 'owner-iphone-27a879', 'bot-gongmyoung', 'gongmyoung-bot-1a2b']), true);
  assert.equal(isOneToOne(['owner-web-aaaaaa', 'jungin-iphone-0f']), true);
  assert.equal(isOneToOne(['owner-web-aaaaaa']), true);
  // 사람 셋 / 사람 둘 + 봇 / 서로 다른 옛 봇 둘 = 단체
  assert.equal(isOneToOne(['owner-web-aaaaaa', 'jungin-iphone-0f', 'mom-web-1']), false);
  assert.equal(isOneToOne(['owner-web-aaaaaa', 'jungin-iphone-0f', 'bot-gongmyoung']), false);
  assert.equal(isOneToOne(['owner-web-aaaaaa', 'bot-gongmyoung', 'bot-luna']), false);
  // roster 를 모르면 판정하지 않음(이름 유지)
  assert.equal(isOneToOne([]), false);
  assert.equal(isOneToOne(undefined), false);
});

test('isOneToOne: 기록 봇(archive-<host>, #1094)은 말하지 않는 관찰자라 세지 않는다 — 노드 방 미리보기에 「곽가: 」가 다시 붙던 회귀', () => {
  // 2026-12-16 기록 봇이 노드 방 19개에 들어간 뒤 오너 ↔ 곽가 방이 「3명」으로 세여 1:1 이 풀렸다(iOS 는 말한 사람으로 세어 그대로).
  assert.equal(isOneToOne(['owner-web-aaaaaa', 'owner-iphone-27a879', 'gwakga-bot-1a2b', 'archive-seoseo']), true);
  assert.equal(isOneToOne(['owner-web-aaaaaa', 'jungin-iphone-0f', 'archive-seoseo']), true);
  // 기록 봇을 빼도 셋 이상이면 그대로 단체, 기록 봇만 있으면 판정하지 않음
  assert.equal(isOneToOne(['owner-web-aaaaaa', 'jungin-iphone-0f', 'gwakga-bot-1a2b', 'archive-seoseo']), false);
  assert.equal(isOneToOne(['archive-seoseo']), false);
  // 참여자 수(멤버 시트 · 「N명」)는 명단 그대로 — 기록 봇이 방에 있다는 것은 보인다
  assert.equal(participantCount(['owner-web-aaaaaa', 'gwakga-bot-1a2b', 'archive-seoseo']), 3);
});

test('participantCount / groupParticipants: 멤버는 사람 단위 — 같은 사람의 PC·폰은 한 명, 기기는 그 아래(2026-10-28)', () => {
  const roster = ['owner-web-aaaaaa', 'jungin-iphone-0f', 'owner-iphone-27a879', 'bot-gongmyoung', 'gongmyoung-bot-1a2b'];
  assert.equal(participantCount(roster), 3);
  assert.equal(participantCount([]), 0);
  assert.equal(participantCount(undefined), 0);
  assert.equal(participantCount(['owner-web-aaaaaa', null, 'owner-pc']), 1);
  assert.deepEqual(groupParticipants(roster), [
    {key: 'owner', name: peopleNames.owner, devices: ['owner-web-aaaaaa', 'owner-iphone-27a879']},
    {key: 'jungin', name: '쩡이🍎', devices: ['jungin-iphone-0f']},
    {key: 'agent:gongmyoung', name: agentNames.gongmyoung, devices: ['bot-gongmyoung', 'gongmyoung-bot-1a2b']},
  ]);
  assert.deepEqual(groupParticipants([]), []);
  // 모르는 actor 는 이름이 actor 그대로
  assert.deepEqual(groupParticipants(['mom-web-1']), [{key: 'mom', name: 'mom', devices: ['mom-web-1']}]);
});

test('AGENT_ACTORS: 옛 bot + 12노드 + 상향 + PC 3(iOS FC_AGENT_ACTORS 와 같은 목록)', () => {
  const nodes = 'bangtong,daegyo,dungae,gongmyoung,gongyung,gwakga,jingun,nosuk,seoseo,sogyo,soonwook,yukson,sanghyang'.split(',');
  assert.deepEqual([...AGENT_ACTORS].sort(), ['bot', 'botpc', 'botpc2', 'botpc3', ...nodes].sort());
  for (const node of nodes) {
    assert.ok(isAgentDevice(`${node}-bot`), node);
    // 표식: ✳️·✴️ = Claude 플릿 계정, 🎭 = Venice AI(등애 2026-12-15, 오너. 소교는 2026-12-17~12-22)
    assert.match(agentNames[node], /^[가-힣]+(✳️|✴️|🎭)$/, node);
  }
  assert.ok(!isAgentDevice('owner-web-87576b'));
});

test('AGENT_ACTORS: 공유 벡터 tests/fixtures/agent-actors-vectors.json(봇·안드로이드·iOS 와 같은 답, #422)', () => {
  const vectors = JSON.parse(readFileSync(new URL('../../../tests/fixtures/agent-actors-vectors.json', import.meta.url), 'utf8'));
  assert.deepEqual([...AGENT_ACTORS].sort(), [...vectors.agent_actors].sort());
  assert.ok(vectors.cases.length >= 20);
  for (const c of vectors.cases) assert.equal(isAgentDevice(c.device), c.agent, c.device);
  // `bot*` 접두는 봇의 루프 방지 규칙일 뿐 — 클라이언트는 명시 목록만.
  for (const device of vectors.bot_prefix_only.devices) assert.equal(isAgentDevice(device), false, device);
});

test('callableAgents: 여럿이 쓰는 방의 에이전트와 봇이 알아듣는 이름 — 개인방 · 모르는 명단은 빈 목록, 닉네임은 보이는 이름만 바꾼다', (t) => {
  const made = { haram: '하람✴️', nuri: '누리✳️' }, before = [currentNicknames(), currentNicknameOwners()];
  for (const [actor, name] of Object.entries(made)) { AGENT_ACTORS.add(actor); agentNames[actor] = name; }
  t.after(() => { for (const actor of Object.keys(made)) { AGENT_ACTORS.delete(actor); delete agentNames[actor]; } setNicknames(before[0]); setNicknameOwners(before[1]); });
  const words = { haram: ['하람', 'haram'], nuri: ['누리', 'nuri'] };
  assert.deepEqual(callableAgents(['mom-web-1a2b3c', 'nuri-bot', 'dad-iphone-1a2b3c', 'bot-haram', 'haram-bot']), [{ name: '누리✳️', words: words.nuri }, { name: '하람✴️', words: words.haram }], '명단 순서, 옛 기기와 새 기기는 하나');
  assert.deepEqual(callableAgents(['mom-web-1a2b3c', 'mom-iphone-1a2b3c', 'haram-bot']), [], '개인방은 부르지 않아도 답한다');
  assert.deepEqual([callableAgents([]), callableAgents(null), callableAgents(['mom-web-1a2b3c', 'dad-web-1a2b3c', 'jiyu-web-1a2b3c'])], [[], [], []]);
  assert.deepEqual(callableAgents(['mom-web-1a2b3c', 'dad-web-1a2b3c', 'haram-bot', 'botpc-study']), [{ name: '하람✴️', words: words.haram }], 'PC 는 불러도 답하지 않는다 — 내 글의 「PC」 에 표지를 붙이지 않는다');
  setNicknames({ haram: '비서' });
  setNicknameOwners({ haram: 'mom' });
  assert.deepEqual(callableAgents(['mom-web-1a2b3c', 'dad-web-1a2b3c', 'haram-bot']), [{ name: '비서', words: words.haram }], '봇은 앱에서 바꾼 이름을 모른다');
});

test('roomLabel: Matrix 방 이름과 동일, 모르는 방은 ID', () => {
  assert.equal(roomLabel('family'), '🏠 가족');
  assert.equal(roomLabel('family-acc'), '공명✴️');
  assert.equal(roomLabel('dungae'), '등애🎭');
  assert.equal(roomLabel('sogyo'), '소교✴️');
  assert.equal(roomLabel('nosuk'), '노숙✳️');
  assert.equal(roomLabel('test-rs2'), 'test-rs2');
  assert.equal(roomLabel(''), '');
  assert.equal(roomLabel(undefined), '');
});

test('humanSize / previewLine', () => {
  assert.equal(humanSize(512), '512 B');
  assert.equal(humanSize(12_345), '12.1 KB');
  assert.equal(humanSize(5 * 1024 * 1024), '5.0 MB');
  assert.equal(humanSize(-1), '');
  assert.equal(previewLine('오너', '# 제목\n> 인용 **굵게** `코드`\n\n| 표'), '오너: 제목 인용 굵게 코드 표');
  assert.equal(previewLine('', 'hi'), 'hi');
});

test('첨부의 말: 이름이 없으면(file-v1) 「파일」 · 「PDF 파일」, 단추는 「열기」, 불러오지 못했으면 사진인 줄 알 때만 「사진」', () => {
  const c = strings.chat;
  assert.deepEqual([c.fileUnnamed, c.pdfUnnamed, c.fileOpen, c.fileOpenLabel('확인서.pdf')], ['파일', 'PDF 파일', '열기', '확인서.pdf 열기']);
  assert.deepEqual([c.photoFailed, c.previewFailed, c.previewRetry], ['사진을 불러오지 못했습니다', '첨부를 불러오지 못했습니다', '다시 불러오기']);
  assert.ok(c.previewRetrying.length > 0);
});

test('haltGuidance: 토큰별 안내, removed 우선', () => {
  assert.match(haltGuidance('history_gap').what, /지웠습니다/);
  assert.match(haltGuidance('room_closed').what, /닫았습니다/);
  assert.match(haltGuidance('whatever', { removed: true }).what, /내보냈습니다/);
  assert.match(haltGuidance('policy_violation').what, /규칙에 어긋나/);
  assert.match(strings.halt.bannerBody('room_closed'), /지난 글은 읽을 수 있습니다/);
});

test('strings: 모든 문구가 채워져 있고 코디네이터 키가 있다', () => {
  assert.ok(allStringsFilled());
  assert.equal(strings.appName, '한데');
  assert.equal(strings.wordmark, 'hande');
  assert.equal(strings.room.waitingOperator, strings.enroll.waiting);
  assert.notEqual(strings.enroll.waitingSibling, strings.enroll.waiting, '#574: 형제 승인 대기는 운영자 대기와 다른 문구');
  for (const key of ['siblingTitle', 'siblingBody', 'idTaken']) assert.ok(strings.enroll[key].length > 0, key);
  assert.equal(typeof strings.candidates.cardBody('x'), 'string');
  assert.equal(typeof strings.devices.done('x', true), 'string');
  assert.equal(strings.room.notJoined, strings.chat.notJoined);
  assert.equal(typeof strings.room.haltRefused(1, 'x', 'y'), 'string');
  assert.equal(strings.app.starting, '불을 피우는 중…');
  assert.equal(typeof strings.relay.unauthorized, 'string');
});

test('isMine: 같은 사람이면 다른 기기도 내 글, actor 를 모르면 기기 일치로', () => {
  const me = {device: 'owner-web-87576b', actor: 'owner'};
  assert.equal(isMine('owner-web-87576b', me), true);
  assert.equal(isMine('owner-iphone-27a879', me), true);
  assert.equal(isMine('owner-pc', me), true);
  assert.equal(isMine('jungin-iphone-1b89e3', me), false);
  assert.equal(isMine('soonwook-bot', me), false);
  assert.equal(isMine('', me), false);
  assert.equal(isMine('owner-iphone-27a879', {device: 'owner-web-87576b', actor: null}), false);
  assert.equal(isMine('owner-web-87576b', {device: 'owner-web-87576b', actor: null}), true);
  assert.equal(isMine('owner-web-87576b', {device: '', actor: null}), false);
});

test('relativeTime: 방금 / N분 전 / N시간 전 / 어제 / M.D. — 패밀리챗 목록과 같은 라벨(#480 A)', () => {
  const now = new Date(2026, 9, 21, 15, 0, 0).getTime();
  assert.equal(relativeTime(now - 30_000, now), '방금');
  assert.equal(relativeTime(now - 5 * 60_000, now), '5분 전');
  assert.equal(relativeTime(now - 3 * 3_600_000, now), '3시간 전');
  assert.equal(relativeTime(new Date(2026, 9, 20, 23, 0).getTime(), now), '16시간 전', '24시간 안은 시간 단위');
  assert.equal(relativeTime(new Date(2026, 9, 20, 10, 0).getTime(), now), '어제');
  assert.equal(relativeTime(new Date(2026, 9, 18, 9, 0).getTime(), now), '10.18.');
  assert.equal(relativeTime(null, now), '');
  assert.equal(relativeTime(0, now), '');
  assert.equal(relativeTime(now + 60_000, now), '방금', '미래 시각은 방금으로');
});

test('서비스 봇(카드 알림): 이름표·방 이름, 에이전트가 아님', () => {
  assert.equal(displayName('card-bot'), '💳 카드 알림');
  assert.equal(isAgentDevice('card-bot'), false);
  assert.equal(roomLabel('family-card'), '💳 가족 카드 알림');
});

test('서비스 봇(플릿 알림): 이름표·방 이름, 에이전트가 아님 (#460)', () => {
  assert.equal(displayName('fleet-bot'), '🔔 플릿 알림');
  assert.equal(isAgentDevice('fleet-bot'), false);
  assert.equal(roomLabel('fleet-alerts'), '🔔 플릿 알림');
});

test('서비스 봇(번개장터 알림): 이름표·방 이름, 에이전트가 아님 (bunjang#11)', () => {
  assert.equal(displayName('bunjang-bot'), '⚡ 번개장터 알림');
  assert.equal(isAgentDevice('bunjang-bot'), false);
  assert.equal(roomLabel('bunjang-alerts'), '⚡ 번개장터 알림');
});

test('서비스 봇(인스타 알림): 이름표·방 이름, 에이전트가 아님, 서비스 봇 판정', () => {
  assert.equal(displayName('insta-bot'), '📷 인스타 알림');
  assert.equal(isAgentDevice('insta-bot'), false);
  assert.equal(isServiceDevice('insta-bot'), true);
  assert.equal(isServiceDevice('card-bot'), true);
  assert.equal(isServiceDevice('jungin-iphone-1a2b3c'), false);
  assert.equal(roomLabel('insta-news'), '📷 인스타 새 글');
});

test('typingNames / typingLabel: 내 기기 제외, 한 사람의 여러 기기는 하나, 1:1 은 이름 없이 (#562)', () => {
  const me = {device: 'owner-web-aaaaaa', actor: 'owner', roster: ['owner-web-aaaaaa', 'owner-iphone-27a879', 'jungin-iphone-0f', 'gongmyoung-bot-1a2b']};
  assert.deepEqual(typingNames(['owner-iphone-27a879'], me), [], '내 다른 기기는 입력중이 아님');
  assert.deepEqual(typingNames(['jungin-iphone-0f', 'jungin-web-aa', 'owner-iphone-27a879'], me), ['쩡이🍎'], '두 기기 = 한 사람, 기기 종류 없음');
  assert.deepEqual(typingNames(['bot-gongmyoung', 'gongmyoung-bot-1a2b', 'jungin-web-aa'], me), ['공명✴️', '쩡이🍎'], '옛·새 봇 기기 = 한 노드');
  assert.deepEqual(typingNames(['jungin-web-aa'], {...me, roster: ['owner-web-aaaaaa', 'jungin-web-aa']}), [], '1:1 방은 이름 생략');
  assert.deepEqual(typingNames([], me), []);
  assert.deepEqual(typingNames(undefined, me), []);
  // 용어(2026-12-05 오너): 「타닥타닥…」 → 「입력 중」. 활동 줄(「쩡이🍎 입력 중」)과 같은 모양이라 조사를 붙이지 않는다.
  assert.equal(strings.chat.typing([]), '입력 중');
  assert.equal(strings.chat.typing(['쩡이🍎']), '쩡이🍎 입력 중');
  assert.equal(strings.chat.typing(['정인']), '정인 입력 중');
  assert.equal(strings.chat.typing(['공명✴️', '정인']), '공명✴️, 정인 입력 중');
  assert.equal(typingLabel([], me), '', '아무도 없으면 표시 없음');
  assert.equal(typingLabel(['owner-iphone-27a879'], me), '', '내 기기만이면 표시 없음');
  assert.equal(typingLabel(['jungin-iphone-0f'], me), '쩡이🍎 입력 중');
  assert.equal(typingLabel(['jungin-iphone-0f'], {...me, roster: ['owner-web-aaaaaa', 'jungin-iphone-0f']}), '입력 중', '1:1 은 문구만');
});

test('subjectParticle: 받침 있으면 이, 없으면 가, 끝의 이모지·마커는 건너뛰고, 한글이 없으면 이', () => {
  assert.equal(subjectParticle('정인'), '이');
  assert.equal(subjectParticle('쩡이🍎'), '가');
  assert.equal(subjectParticle('공명✴️'), '이');
  assert.equal(subjectParticle('서서✴️'), '가');
  assert.equal(subjectParticle('mom'), '이');
  assert.equal(subjectParticle(''), '이');
});

test('objectParticle: 받침 없으면 를, 있거나 한글이 없으면 을 — 끝의 이모지·마커·숫자는 건너뛴다', () => {
  assert.equal(objectParticle('가계부 앱 정리 결과'), '를');
  assert.equal(objectParticle('야간 반영'), '을');
  assert.equal(objectParticle('서서✴️'), '를');
  assert.equal(objectParticle('report 12'), '을');
  assert.equal(objectParticle(''), '을');
  assert.equal(strings.chat.reportShareHint('가계부 앱 정리 결과'), '「가계부 앱 정리 결과」를 내 글로 보냅니다.');
  assert.equal(strings.chat.reportShareHint('야간 반영'), '「야간 반영」을 내 글로 보냅니다.');
  assert.equal(strings.chat.reportShareHint(''), '이 보고서를 내 글로 보냅니다.', '제목을 못 찾은 보고서');
});

test('ownedDeviceLabel: 새 기기 카드의 「누구의 무엇」 — 종류를 모르면 「새 기기」', () => {
  assert.equal(ownedDeviceLabel('owner-android-91c2'), `${peopleNames.owner}의 안드로이드`);
  assert.equal(ownedDeviceLabel('jungin-iphone-0f'), '쩡이🍎의 아이폰');
  assert.equal(ownedDeviceLabel('mom-web-1a2b3c'), 'mom의 PC');
  assert.equal(ownedDeviceLabel('mom-tablet-1'), 'mom의 새 기기');
  assert.equal(ownedDeviceLabel(''), '');
  assert.equal(strings.candidates.cardBody('mom의 PC', '17:11'), 'mom의 PC. 17:11까지 승인할 수 있습니다.');
  assert.equal(strings.candidates.cardBody('mom의 PC'), 'mom의 PC. 지문이 같을 때만 승인하세요.', '끝나는 시각을 모르면 지어내지 않는다');
});

test('상황에 따라 달라지는 안내: 순서(서버에 맞추는가) · 다시 보내기(크기를 아는가) · AI 동의(개인방인가)', () => {
  assert.match(strings.rooms.orderHint(true), /내 다른 기기에도 같은 순서로 보입니다\.$/);
  assert.match(strings.rooms.orderHint(false), /이 기기에만 저장됩니다\.$/);
  assert.equal(strings.chat.resendTitle('2.4 MB'), '첨부 2.4 MB가 갔는지 확인하지 못했습니다.');
  assert.equal(strings.chat.resendTitle(''), '첨부가 갔는지 확인하지 못했습니다.');
  // 개인방의 에이전트는 이름을 부르지 않아도 답한다 — 「이름을 불렀을 때」 줄은 여럿이 쓰는 방에만.
  assert.match(strings.consent.body(false), /답은 이름을 불렀을 때 합니다/);
  assert.doesNotMatch(strings.consent.body(true), /이름을 불렀을 때/);
  for (const direct of [true, false]) assert.match(strings.consent.body(direct), /이 방의 대화를 읽을 수 있습니다\.\n답하는 데 필요한 내용이 AI 제공업체에 전달될 수 있습니다\./);
});

test('용어(2026-12-05 · 2026-12-22 오너): 화면 글에 옛 말이 없고, 모닥불 말은 빈 화면과 시작 화면에만 있다', () => {
  const args = { 'enroll.actorMismatch': ['mom', ['dad']], 'chat.typing': [['mom']], 'choices.answered': [[1], ['가']] };
  const texts = {};
  const walk = (node, path) => {
    for (const [key, value] of Object.entries(node)) {
      const at = path ? `${path}.${key}` : key;
      if (value && typeof value === 'object') walk(value, at);
      else texts[at] = typeof value === 'function' ? String(value(...(args[at] ?? ['가', '나', 3, 4]))) : value;
    }
  };
  walk(strings, '');
  const using = (pattern) => Object.keys(texts).filter((key) => pattern.test(texts[key])).sort();
  // 진단 기록에만 쓰는 두 글은 내부 말(릴레이)을 그대로 쓴다.
  assert.deepEqual(using(/불지기|타닥|꺼진 자리|새 자리|(?<!파일)보관함|릴레이|기기 ID/), ['room.historyRestored', 'room.resumed']);
  assert.deepEqual(using(/모닥불|불 피우|불을 피|자리가/), ['app.starting', 'empty.invitesAbove', 'empty.roomsHint', 'onboarding.kindlingTitle', 'rooms.create', 'rooms.empty', 'rooms.selectHint']);
});

test('#980 stall lines: decrypt repeat · hung on an event · hung waiting for the relay · cleared', () => {
  assert.equal(strings.room.stallLog('decrypt_failed', 6, 3, 1), '동기화 멈춤: seq 6 해독이 3회 연속 실패 — 1분째, 이 방은 여기서 더 나아가지 못합니다');
  assert.equal(strings.room.stallLog('sync_hung', 6, 1, 2), '동기화 멈춤: 응답 없음(seq 6 처리 중) — 2분째');
  assert.equal(strings.room.stallLog('sync_hung', null, 1, 3), '동기화 멈춤: 응답 없음(릴레이 응답 대기) — 3분째');
  assert.equal(strings.room.stallCleared(6, 5), '동기화 다시 진행(seq 6, 5회 멈춘 뒤)');
  assert.ok(strings.room.syncStalled.includes('진단 기록 복사'));
});

test('candidates.limit: 한도 이름마다 다른 문장, 모르는 이름은 일반 문장 — 모두 운영자 안내(#1054)', () => {
  const total = strings.candidates.limit('active_devices', 48);
  const perActor = strings.candidates.limit('active_per_actor', 6);
  const records = strings.candidates.limit('device_records', 96);
  assert.match(total, /가족 전체 기기 수가 한도\(최대 48대\)/);
  assert.match(perActor, /한 사람이 쓸 수 있는 기기 수\(최대 6대\)/);
  assert.match(records, /기기 기록 수가 한도\(최대 96건\)/);
  assert.match(strings.candidates.limit('policy_bytes', 65536), /기기 한도\(policy_bytes, 최대 65536\)/);
  for (const m of [total, perActor, records]) assert.match(m, /운영자/);
  assert.equal(new Set([total, perActor, records]).size, 3);
});
