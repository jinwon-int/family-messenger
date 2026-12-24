// 한데 웹 — 디자인 확인용 장면 모음.
//
// 실제 렌더러(ui.js)와 실제 styles.css 에 지어낸 데이터를 넣어 그린다. 대화 · 사람 · 파일 · 주소는 전부 지어낸 것이다.
// 앱 코드는 고치지 않고 불러다 쓰기만 하므로, CSS 나 렌더러를 바꾸면 같은 장면이 바뀐 모습으로 나온다.
//
//   http://localhost:<포트>/__scenes__/scenes.html?scene=work&theme=night
//
// 장면 이름은 맨 아래 SCENES. 새 화면을 만들면 여기에 장면을 하나 더한다.
import * as ui from '/ui.js';
import {strings, setNicknames, setNicknameOwners, AGENT_ACTORS, agentNames, serviceNames, isAgentDevice, isServiceDevice, isOneToOne, callableAgents} from '/strings.js';
import {choiceStatesOf, openTurns, composeChoice, composeQuoted, DISMISS_TEXT} from '/agent-choices.js';
import {approvalStatesOf, composeApprovalReply} from '/agent-approval.js';
import {applyTheme} from '/theme.js';
import {linkSet, FALLBACK_SITES} from '/preview-sites.js';

const query = new URLSearchParams(location.search);
let theme = 'night';

// ---- 시각을 고정한다(찍을 때마다 같은 화면) ----
const T = (hh, mm, dayOffset = 0) => Date.UTC(2026, 11, 22 + dayOffset, hh - 9, mm);   // KST
const NOW = T(17, 5);
Date.now = () => NOW;

// 이름은 모두 지어낸 것이다. 앱의 고정 이름표에 없는 에이전트 · 알림 봇이라 여기서만 등록한다(이 페이지 안에서만 유효).
const AGENT_NAMES = {haram: '하람✴️', nuri: '누리✳️', daon: '다온✴️', raon: '라온✳️', maru: '마루✴️', saeron: '새론✴️'};
for (const actor of Object.keys(AGENT_NAMES)) AGENT_ACTORS.add(actor);
Object.assign(agentNames, AGENT_NAMES);   // 부른 이름 판정은 고정 이름표를 본다(strings.js callableAgents)
serviceNames.fleet = '🔔 서버 알림';   // 화면에 보이는 이름만 지어낸 것으로 바꾼다
setNicknames({owner: '오너', mom: '엄마', dad: '아빠', ...AGENT_NAMES});
setNicknameOwners(Object.fromEntries(Object.keys(AGENT_NAMES).map((actor) => [actor, 'owner'])));

// ---- 사람 · 에이전트 · 알림 봇 ----
const ME = {id: 'owner-web-1a2b3c', name: '나', me: true};
const MY_PHONE = {id: 'owner-iphone-4d5e6f', name: '나', me: true};
const MOM = {id: 'mom-iphone-7a8b9c', name: '엄마'};
const DAD = {id: 'dad-android-0d1e2f', name: '아빠'};
const A = {id: 'haram-mac', name: '하람✴️', agent: true};
const B = {id: 'nuri-server', name: '누리✳️', agent: true};
const ALERT = {id: 'fleet-bot', name: '🔔 서버 알림', service: true};   // alert-refs.js 가 이 ID 의 글을 보고서 카드로 그린다

let seq = 300;
const text = (hh, mm, who, body, extra = {}) => {
  seq += 1;
  const {day = 0, ...rest} = extra;
  return {key: `k${seq}`, seq, ts: T(hh, mm, day), kind: 'text', body, sender: who.id, senderName: who.name,
    isMe: Boolean(who.me), isAgent: Boolean(who.agent), isService: Boolean(who.service), ...rest};
};
const system = (hh, mm, body, extra = {}) => ({...text(hh, mm, MOM, body, extra), kind: 'system', isMe: false, isAgent: false});
const attach = (hh, mm, who, extra) => ({...text(hh, mm, who, ''), kind: 'attachment', size: 1_840_000, load: async () => null, ...extra});
const photo = (n, alt = '사진') => ({url: `/__scenes__/photo/${n}.svg`, alt});

// ---- 방 화면에 넘기는 값(app.js paint 와 같은 모양) ----
const noop = () => {};
const OPEN_LINKS = linkSet(FALLBACK_SITES, 'v2', {open: true});

function choicesFor(entries, roomId) {
  const out = new Map();
  const states = choiceStatesOf(entries);
  const turns = openTurns(entries, NOW);
  const multi = new Set(turns.filter((t) => t.multi).map((t) => t.key));
  entries.forEach((e, i) => {
    if (!(e.isAgent || e.isService) || e.kind !== 'text') return;
    const st = states.get(i);
    if (st) out.set(e.key, {...st, id: `${roomId}\u0000${e.key}`, sending: false, disabled: false, elsewhere: false, multi: multi.has(e.key), seq: e.seq});
  });
  for (const [i, st] of approvalStatesOf(entries)) {
    const e = entries[i];
    out.set(e.key, {state: 'approval', approval: st.request, approvalState: st.state, allowed: st.allowed, id: `${roomId}\u0000${e.key}`, sending: false, disabled: false});
  }
  for (const turn of turns) {
    if (turn.kind === 'ask' && !out.has(turn.key)) out.set(turn.key, {state: 'ask', ask: turn.ask, id: `${roomId}\u0000${turn.key}`, disabled: false, multi: turn.multi, seq: turn.seq});
  }
  return out;
}

/** 방의 종류(app.js roomKind 와 같은 판정). */
const kindOf = (members) => (members.some(isServiceDevice) ? 'service' : members.some(isAgentDevice) && isOneToOne(members) ? 'agent' : 'person');
const roomOf = (roomId, name, timeline, {members = [ME.id, MY_PHONE.id, A.id], ...extra} = {}) => ({
  roomId, name, timeline, kind: kindOf(members), members, agents: callableAgents(members), boxOpen: false, joined: true, halted: null, draft: '',
  statuses: [], typingPeople: [], muted: false, notice: null, sending: false, syncing: false, offline: false, attachmentPending: null, consentRequired: false,
  choices: choicesFor(timeline, roomId), turns: openTurns(timeline, NOW), links: OPEN_LINKS,
  shareTargets: [{roomId: 'nuri', name: '누리✳️'}, {roomId: 'family', name: '🏠 가족'}],
  onSend: noop, onAttach: noop, onOpenAttachment: noop, onRetryPreview: noop, onRetrySend: noop, onDiscardSend: noop, onBack: noop, onOpenInvite: noop, onOpenMembers: noop,
  onOpenBox: noop, onOpenConsent: noop, onDraft: noop, onToggleMute: noop, onQuote: () => '', onShareReport: noop, onChoose: noop, onDismiss: noop, onApprove: noop, ...extra});

// ---- 방 목록 ----
const CHOICE_ANSWER = {kind: 'choice', mode: 'one', count: 3, number: 1, label: '(권장) 새 문구로 바꾸고 오늘 배포', total: 1, question: '로그인 화면 문구를 골라 주세요.'};
const ROWS = [
  {roomId: 'haram', name: '하람✴️', kind: 'agent', seats: ['p', 'a'], state: 'joined', preview: '로그인 화면 문구를 골라 주세요.', time: '방금', unread: true, answer: CHOICE_ANSWER, hasAgent: true, members: 3},
  {roomId: 'nuri', name: '누리✳️', kind: 'agent', seats: ['p', 'a'], state: 'joined', preview: '사진 정리를 시작했어요', time: '2분 전', working: '⏳ Working — 3m 10s | Bash: python3 sort_photos.py --year 2026', hasAgent: true, members: 3},
  {roomId: 'family', name: '🏠 가족', kind: 'person', seats: ['p', 'p', 'a', 'p'], state: 'joined', preview: '엄마: 고마워 👍 그럼 7시에 보자', time: '16:30', unread: true, members: 5},
  {roomId: 'daon', name: '다온✴️', kind: 'agent', seats: ['p', 'a'], state: 'joined', preview: '여행 일정표를 만들어 두었어요', time: '15:12', working: '⏳ Waiting for results · 예매 확인 메일', hasAgent: true, members: 3},
  {roomId: 'server-alerts', name: '🔔 서버 알림', kind: 'service', state: 'joined', preview: '[거실 서버] #k3m9x2 저장 공간 85%', time: '14:05', unread: true, members: 3},
  {roomId: 'ledger-alerts', name: '💳 가계부 알림', kind: 'service', state: 'joined', preview: '편의점 4,800원', time: '13:22', muted: true, members: 4},
  {roomId: 'raon', name: '라온✳️', kind: 'agent', seats: ['p', 'a'], state: 'joined', preview: '주간 가계부 요약을 올렸습니다', time: '11:40', hasAgent: true, members: 3},
  {roomId: 'trip', name: '겨울 여행 준비', kind: 'person', seats: ['p', 'p', 'p'], state: 'joined', preview: '아빠: 숙소는 바다 쪽으로 잡았어', time: '어제', members: 4},
  {roomId: 'maru', name: '마루✴️', kind: 'agent', seats: ['p', 'a'], state: 'joined', preview: '휴대폰 백업을 확인했어요', time: '어제', hasAgent: true, members: 3},
  {roomId: 'reading', name: '책 모임', kind: 'person', state: 'pending', preview: strings.rooms.pendingPreview, time: '', members: 0},
  {roomId: 'saeron', name: '새론✴️', kind: 'agent', seats: ['p', 'a'], state: 'halted', preview: '지난주 정리 글', time: '12.10.', hasAgent: true, members: 3},
];
/** 바쁜 목록: 작업 중 다섯 사이에서 답변 필요 하나가 먼저 보이는가(#1233). */
const BUSY = [
  ['하람✴️', '방금', {working: '⏳ Working — 41s | Bash: npm test'}], ['누리✳️', '방금', {working: '⏳ Working — 3m 10s | Bash: python3 sort_photos.py --year 2026'}],
  ['다온✴️', '16:52', {preview: '예매 확인 메일을 정리했습니다', unread: true}], ['라온✳️', '방금', {preview: '12월 영수증을 읽고 있습니다', working: '⏳ Working — 12s'}],
  ['마루✴️', '15:10', {preview: '휴대폰 백업을 확인했어요'}], ['가온✳️', '방금', {unread: true, answer: {...CHOICE_ANSWER, question: '숙소를 바다 쪽으로 바꿀까요?'}}],
  ['나래✴️', '방금', {working: '⏳ Working — 1m 2s | Bash: git log --since=yesterday'}], ['도담✳️', '14:31', {preview: '장보기 목록을 저장했습니다'}],
  ['미르✴️', '방금', {preview: '사진 312장을 날짜별로 나눕니다', working: '⏳ Working — 8s'}], ['아라✳️', '13:47', {preview: '내일 날씨와 옷차림을 적었습니다', unread: true}],
  ['한별✴️', '어제', {preview: '치과 예약을 옮겼습니다'}], ['이든✳️', '어제', {preview: '난방비를 지난달과 견주었습니다'}],
].map(([name, time, more], i) => ({roomId: `busy-${i}`, name, time, kind: 'agent', seats: ['p', 'a'], state: 'joined', preview: '', members: 2, ...more}));
/** 사람들이 있는 방의 다섯 상태. */
const GROUPS = [
  ['🏠 가족', {time: '16:30', preview: '엄마: 고마워 👍 그럼 7시에 보자'}], ['겨울 여행 준비', {time: '16:21', preview: '아빠: 숙소는 바다 쪽으로 잡았어', unread: true}],
  ['주말 장보기', {time: '방금', working: '⏳ Working — 20s | Bash: ls'}], ['영화 고르기', {time: '방금', working: '⏳ Waiting for results · 상영 시간표'}],
  ['생일 준비', {time: '방금', unread: true, answer: {...CHOICE_ANSWER, question: '케이크는 어느 것으로 할까요?'}}],
].map(([name, more], i) => ({roomId: `group-${i}`, name, kind: 'person', seats: ['p', 'p', 'a', 'p'], state: 'joined', preview: '', members: 4, ...more}));
const listOf = (extra = {}) => ({
  rooms: ROWS, currentRoomId: null, onSelect: noop, onOpenMenu: noop, onOpenBox: noop, onOpenCreate: noop, sync: {lastSyncAt: '17:05', offlineSince: null, reconnecting: false},
  notice: null, deviceLabel: ME.id, invites: [], candidates: [], notes: [], orderEditing: false, orderSynced: true, onToggleOrderEdit: noop, onMoveRoom: noop, onOpenNotify: noop, ...extra});

const FINGERPRINT = '3f9a0c7e5b2d41a8c6e09f7d1b3a5c2e84d6f0a1927b3c5d6e8f0a2b4c6d8e1f';
const CANDIDATE = {deviceId: 'owner-android-7b8c9d', actor: 'owner', fingerprint: FINGERPRINT, createdAt: T(17, 1), expiresAt: T(17, 11), busy: false, message: null, onApprove: noop, onIgnore: noop};
const INVITES = [
  {room: 'reading', name: '책 모임', busy: false, message: null, failed: null, onAccept: noop, onIgnore: noop},
  {room: 'trip', name: '겨울 여행 준비', busy: false, message: null, failed: {tries: 2, reason: 'network'}, onAccept: noop, onIgnore: noop},
];
const FILES = [
  {roomId: 'family', key: 'f1', image: true, fileName: null, size: 1_840_000, roomName: '🏠 가족', senderName: '엄마', ts: T(16, 24), entry: {}},
  {roomId: 'haram', key: 'f2', image: false, fileName: '2026-12-가계부-요약.pdf', size: 412_000, roomName: '하람✴️', senderName: '하람✴️', ts: T(15, 40), entry: {}},
  {roomId: 'trip', key: 'f3', image: true, fileName: '숙소-바다쪽-창문.jpg', size: 2_310_000, roomName: '겨울 여행 준비', senderName: '아빠', ts: T(20, 11, -1), entry: {}},
  {roomId: 'daon', key: 'f4', image: false, fileName: '여행-일정표-초안-아주-긴-이름의-파일-2026년-12월판.xlsx', size: 88_000, roomName: '다온✴️', senderName: '다온✴️', ts: T(15, 12), entry: {}},
  {roomId: 'family', key: 'f5', image: true, fileName: null, size: 980_000, roomName: '🏠 가족', senderName: '나', ts: T(19, 2, -2), entry: {}},
];
const boxOf = (extra = {}) => ({open: false, tab: 'attachments', attachments: FILES, filebox: {url: 'https://files.example.com/', title: '파일보관함', refresh: 0},
  onToggle: noop, onTab: noop, onRefresh: noop, onOpen: noop, onDownload: noop, ...extra});

// ---- 대화 ----
const REPORT = `## 가계부 앱 정리 결과

세 가지를 끝냈고 하나는 남겼습니다.

| 항목 | 결과 | 메모 |
|---|---|---|
| 로그인 화면 문구 | 끝 | 세 줄을 한 줄로 줄임 |
| 월별 합계 오류 | 끝 | 말일에 하루가 빠지던 문제 |
| 사진 첨부 | 보류 | 용량 제한을 먼저 정해야 함 |

- 시험 214건이 모두 통과했습니다.
- 바뀐 파일은 네 개입니다.

\`\`\`js
export const LIMITS = {photoMb: 20, perMonth: 300};
export const THEMES = ['light', 'dark'];
\`\`\``;

const work = () => [
  text(16, 40, ME, '어제 맡긴 가계부 앱 정리, 결과 알려 줘'),
  text(16, 42, A, REPORT),
  text(16, 50, ME, '사진 첨부는 왜 보류야?'),
  text(16, 51, A, '한 장에 **20MB**까지 받을지, 자동으로 줄여서 받을지 정해지지 않았습니다. 지금 코드는 `photoMb` 값 하나만 바꾸면 됩니다.\n\n📘 github-issue-evidence · web-routing'),
  text(17, 3, A, '로그인 화면 문구를 골라 주세요. 고르시면 바로 바꾸고 시험까지 돌립니다.\n\n**[답변 필요]** 하나만 선택\n1. (권장) 새 문구로 바꾸고 오늘 배포\n2. 새 문구로 바꾸되 배포는 내일\n3. 지금 문구를 그대로 둠'),
];

const questions = () => {
  const q1 = text(14, 2, A, '배포 시간을 정해 주세요.\n\n**[답변 필요]** 하나만 선택\n1. (권장) 오늘 밤 11시\n2. 내일 오전 9시');
  const q2 = text(14, 20, A, '정리할 폴더를 골라 주세요.\n\n**[답변 필요]** 여러 개 선택 가능\n1. 화면 캡처\n2. 내려받은 파일');
  const reply1 = text(14, 5, ME, composeQuoted({name: A.name, seq: q1.seq, question: {kind: 'choice', mode: 'one', count: 2}, body: composeChoice([1], ['(권장) 오늘 밤 11시', '내일 오전 9시'])}));
  const reply2 = text(14, 25, MY_PHONE, composeQuoted({name: A.name, seq: q2.seq, question: {kind: 'choice', mode: 'many', count: 2}, body: DISMISS_TEXT}));
  return [q1, reply1, q2, reply2,
    text(16, 58, A, '예약을 마무리하려면 하나가 더 필요합니다.\n\n**[직접 답변]** 숙소 예약 번호를 알려 주세요.'),
    text(17, 2, A, '여행 준비에서 이어서 할 일을 골라 주세요.\n\n**[답변 필요]** 여러 개 선택 가능\n1. (권장) 기차표 알림 켜기\n2. (권장) 숙소 근처 식당 세 곳 찾기\n3. 날씨가 나쁠 때의 일정도 만들기\n4. 짐 목록을 가족 방에 올리기'),
  ];
};

const approval = () => {
  const list = [
    text(15, 30, A, '⚠️ 승인 필요 #11: 새 기기를 가족 방에 초대\n대상: 방 가족 · 기기 dad-ipad-9c8b7a\n내용: 아빠의 새 아이패드를 방에 초대\n영향: 초대한 뒤부터 오는 글을 이 기기에서 읽을 수 있음\n답장: 「승인 11」 또는 「거절 11」 (owner 만)'),
    text(15, 31, ME, composeApprovalReply(11, true)),
    text(15, 31, A, '승인 #11: 허용했습니다.'),
    text(16, 58, ME, '지난달 사진 중에 흐린 것 지워 줘'),
    text(17, 1, A, '⚠️ 승인 필요 #12: 사진 38장을 휴지통으로 옮기기\n대상: 가족 사진첩 2026년 11월\n내용: 흐리게 찍힌 사진 38장을 휴지통으로 옮김\n영향: 30일 안에는 되돌릴 수 있고, 그 뒤에는 지워짐\n답장: 「승인 12」 또는 「거절 12」 (owner 만)'),
  ];
  return list;
};

const family = () => [
  system(19, 30, '엄마가 아빠를 초대했어요', {day: -1}),
  text(19, 34, MOM, '내일 저녁에 다 같이 밥 먹자', {day: -1}),
  text(19, 40, DAD, '좋아요. 장은 내가 봐 올게', {day: -1}),
  text(16, 10, MOM, '오늘 7시 괜찮지? 여기 어때\nhttps://table.example.com/dongnae-kalguksu'),
  text(16, 20, ME, '저는 7시 반쯤 도착해요'),
  text(16, 21, ME, '하람, 식당 근처 주차할 곳 알려 줘'),
  text(16, 22, A, '식당 건너편 공영주차장이 가장 가까워요. 걸어서 2분이고, 저녁 6시 이후에는 1시간 무료예요.'),
  attach(16, 24, MOM, {image: photo(1, '저녁 하늘 사진'), dims: {w: 1200, h: 800}}),
  text(16, 30, MOM, '고마워 👍 그럼 7시에 보자'),
];

const group = () => [
  text(16, 30, DAD, '이번 주말에 거실 전등 바꾸려는데 뭐부터 해야 하지'),
  text(16, 31, A, '차단기를 먼저 내리고, 지금 전등의 소켓 규격을 확인하세요. 규격은 전구 옆면에 `E26`처럼 적혀 있어요.'),
  text(16, 33, B, '집 재고 목록에는 `E26` LED 전구가 **세 개** 남아 있습니다.\n\n1. 거실 서랍에 두 개\n2. 창고 선반에 한 개'),
  text(16, 35, MOM, '그럼 새로 안 사도 되겠네 👍'),
  text(16, 40, ME, '하람은 작업 순서를 정리하고, 누리는 사다리 있는지 찾아 줘'),
];

const alerts = () => [
  text(9, 0, ALERT, '#a1b2c3 어제 알림 요약\n\n- 저장 공간 85%: 한 번\n- 백업 완료: 세 번\n- 다시 시작: 없음'),
  text(13, 10, ALERT, '[부엌 태블릿] #p7q8r9 백업 완료\n사진 214장, 1.8GB를 올렸습니다.'),
  text(14, 5, ALERT, '[거실 서버] #k3m9x2 저장 공간 85%\n일주일 안에 가득 찰 수 있습니다. 가장 큰 폴더는 영상(212GB)입니다.\n\n[답변 필요] 하나만 선택\n1. ok k3m9x2\n2. hold k3m9x2'),
];

const digest = (title, day, hh) => text(hh, 0, B, `# ${title}\n\n## 눈에 띄는 글\n\n1. 겨울철 창문 결로를 줄이는 방법\n2. 집에서 만드는 귤잼\n\n| 분류 | 글 수 |\n|---|---|\n| 살림 | 12 |\n| 여행 | 7 |`, {day});
const news = () => [
  digest('12월 20일 아침 소식', -2, 8), digest('12월 21일 아침 소식', -1, 8), digest('12월 22일 아침 소식', 0, 8),
  text(8, 20, ME, '귤잼 글은 주소도 같이 보내 줘'),
  text(8, 21, B, '여기 있습니다. https://recipe.example.com/tangerine-jam'),
];

const states = () => [
  text(16, 30, MOM, '사진 잘 받았어?'),
  attach(16, 31, MOM, {image: null, previewFailed: true, size: 2_400_000, dims: {w: 1200, h: 800}}),
  attach(16, 33, DAD, {image: null, fileName: '숙소-예약-확인서.pdf', pdf: {url: '#'}, size: 318_000}),
  attach(16, 34, DAD, {image: null, fileName: '짐-목록.xlsx', size: 42_000}),
  {...text(16, 36, MOM, ''), kind: 'undecryptable'},
  text(16, 40, ME, '확인했어요', {}),
  text(17, 4, ME, '지금 지하철이라 잠깐 끊길 수 있어요', {state: 'failed'}),
  text(17, 5, ME, '도착하면 연락할게요', {state: 'sending'}),
];

const stress = () => [
  text(15, 0, MOM, '이름이아주길고띄어쓰기가전혀없는문장을그대로붙여넣으면말풍선밖으로넘치는지확인하려고만든글입니다그래서일부러길게씁니다'),
  text(15, 1, ME, 'https://maps.example.com/directions/seoul-station/gangneung-station?mode=train&date=2026-12-24&passengers=4&seat=window'),
  text(15, 5, A, '## 여섯 칸짜리 표와 긴 코드\n\n| 날짜 | 출발 | 도착 | 걸리는 시간 | 좌석 | 메모 |\n|---|---|---|---|---|---|\n| 12월 24일 | 서울 07:01 | 강릉 09:02 | 2시간 1분 | 5호차 12A, 12B, 13A, 13B | 창가 두 자리 |\n| 12월 26일 | 강릉 18:30 | 서울 20:31 | 2시간 1분 | 3호차 4C, 4D, 5C, 5D | 유아 동반 칸 |\n\n```bash\npython3 make_itinerary.py --from "서울" --to "강릉" --date 2026-12-24 --people 4 --seat window --output ~/Documents/2026-winter-trip/itinerary-final-v3.xlsx\n```\n\n> 표가 화면보다 넓으면 표만 옆으로 밀려야 합니다.\n\n### 다음에 할 일\n\n1. 좌석 확인\n2. 숙소에 도착 시간 알리기\n   - 전화\n   - 문자'),
];

// ---- 장면 ----
const root = document.getElementById('app');
const shell = (room = null, {list = {}, box = {}} = {}) => ui.renderShell(root, {list: listOf({currentRoomId: room?.roomId ?? null, ...list}), room, box: boxOf(box)});
const workRoom = (extra = {}) => roomOf('haram', '하람✴️', work(), {statuses: [{sender: A.id, senderName: A.name, text: '⏳ Working — 12s | Bash: npm test'}], ...extra});
const FAMILY_MEMBERS = [ME.id, MY_PHONE.id, MOM.id, DAD.id, A.id];
const familyRoom = (extra = {}) => roomOf('family', '🏠 가족', family(), {members: FAMILY_MEMBERS, seats: ['p', 'p', 'a', 'p'], typingPeople: [{sender: DAD.id, name: '아빠', isAgent: false}], ...extra});
const click = (selector) => document.querySelector(selector)?.click();
// 보고서는 접힌 채로 온다. 펼쳐 찍는 장면은 글의 키를 따로 써서, 펼친 선택(ui.js 가 키로 기억한다)이 다른 장면에 남지 않게 한다.
const opened = (entries) => entries.map((entry) => ({...entry, key: `open-${entry.key}`}));
const unfold = () => click('.bubble.agent.collapsed .report-toggle');
const DEVICES = {canSign: true, actor: 'owner', devices: [
  {deviceId: ME.id, actor: 'owner', status: 'active', registrar: true, isSelf: true, grant: false, release: false, lastRegistrar: true, fingerprint: FINGERPRINT},
  {deviceId: MY_PHONE.id, actor: 'owner', status: 'active', registrar: false, isSelf: false, grant: true, release: false, fingerprint: FINGERPRINT.split('').reverse().join('')},
  {deviceId: 'owner-pc-c0ffee', actor: 'owner', status: 'revoked', registrar: false, isSelf: false, grant: false, release: false, fingerprint: null},
]};
const enroll = (extra = {}) => ui.renderEnroll(root, {deviceId: 'owner-web-9f8e7d', actor: 'owner', fingerprint: FINGERPRINT, subject: 'owner@example.com',
  registrationJson: JSON.stringify({device_id: 'owner-web-9f8e7d', actor: 'owner', fingerprint: FINGERPRINT}, null, 1), waiting: true, lastCheckedAt: '17:05',
  onCopy: noop, onCheck: noop, onWipe: noop, onRechoose: noop, mode: 'sibling', expiresAt: T(17, 15), ...extra});

export const SCENES = {
  // 대화
  work: ['업무방 — 접힌 보고서 · 질문 카드 · 작업 중', () => shell(workRoom())],
  questions: ['질문들 — 답한 질문 · 닫은 질문 · 직접 답변 · 여러 개 선택', () => shell(roomOf('haram', '하람✴️', questions()))],
  report: ['펼친 보고서 카드 — 표 · 코드 · 목록, 아래에는 「내 차례」 도크', () => {
    shell(roomOf('haram', '하람✴️', opened(work()))); unfold();
    const list = document.querySelector('.timeline'); list.scrollTop = 0; list.dispatchEvent(new Event('scroll'));
  }],
  approval: ['허락 카드 — 허락한 것 · 기다리는 것', () => shell(roomOf('haram', '하람✴️', approval()))],
  family: ['가족방 — 사진 · 링크 카드 · 입력 중 · 날짜', () => shell(familyRoom())],
  group: ['그룹방 — 사람 셋, 에이전트 둘', () => shell(roomOf('trip', '겨울 여행 준비', group(), {members: [...FAMILY_MEMBERS, B.id],
    statuses: [{sender: A.id, senderName: A.name, text: '⏳ Working — 8s | Read: 작업-순서.md'}, {sender: B.id, senderName: B.name, text: '⏳ Waiting for results · 창고 재고 확인'}]}))],
  alerts: ['알림 봇 방 — 알림 보고서 · 확인 질문', () => shell(roomOf('server-alerts', '🔔 서버 알림', alerts(), {members: [ME.id, MY_PHONE.id, ALERT.id]}))],
  news: ['소식 방 — 접힌 보고서', () => shell(roomOf('community-news', '아침 소식', news(), {members: [ME.id, B.id]}))],
  states: ['전송 상태와 연결 끊김 — 실패 · 보내는 중 · 못 읽는 글 · 파일', () => shell(familyRoom({timeline: states(), typingPeople: [], offline: true, attachmentPending: {size: 1_200_000, onRetry: noop}}),
    {list: {sync: {lastSyncAt: null, offlineSince: '17:03', reconnecting: false}}})],
  lastsent: ['「내 마지막 말」 펼침', () => { shell(workRoom()); click('[data-testid="last-sent-toggle"]'); }],
  stress: ['넘침 확인 — 긴 글 · 긴 주소 · 넓은 표 · 긴 코드', () => { shell(roomOf('trip', '겨울 여행 준비와 기차표 예매를 함께 하는 아주 긴 이름의 방', opened(stress()), {members: FAMILY_MEMBERS})); unfold(); }],
  halted: ['정지된 방 — 이 기기가 내보내짐', () => shell(familyRoom({halted: {reason: 'removed', removed: true, seq: 412, committer: MOM.id, at: '16:58'}, typingPeople: [], muted: null}))],
  closed: ['닫힌 방', () => shell(familyRoom({halted: {reason: 'room_closed'}, typingPeople: [], muted: null}))],
  gate: ['AI 동의 전 — 입력창 잠김', () => shell(familyRoom({consentRequired: true, typingPeople: []}))],
  emptyroom: ['글이 없는 새 방', () => shell(roomOf('reading', '책 모임', [], {members: [ME.id]}))],
  box: ['파일 칸 — 넓은 화면에서 세 번째 열', () => shell(familyRoom({boxOpen: true}), {box: {open: true}})],
  // 목록
  list: ['방 목록 — 상태가 다른 방들', () => shell(null)],
  listbusy: ['방 목록 — 작업 중 다섯과 답변 필요 하나', () => shell(null, {list: {rooms: BUSY}})],
  listgroups: ['방 목록 — 사람들이 있는 방의 다섯 상태', () => shell(null, {list: {rooms: GROUPS}})],
  listalerts: ['방 목록 — 새 기기 승인 · 초대 · 안내', () => shell(null, {list: {candidates: [CANDIDATE], invites: INVITES, notice: {text: '새 버전이 있어요. 새로고침하면 바뀝니다.', tone: 'info', onClose: noop}}})],
  listorder: ['방 목록 — 순서 바꾸기', () => shell(null, {list: {orderEditing: true}})],
  listempty: ['방 목록 — 아직 방이 없음', () => shell(null, {list: {rooms: [], invites: [INVITES[0]]}})],
  // 시트
  menu: ['메뉴', () => { shell(workRoom()); const m = strings.menu; ui.openMenuSheet(root, {items: [['join', m.join], ['plus', m.create], ['menu', m.settings], ['sync', m.sync]].map(([icon, label]) => ({icon, label, run: noop})), onClose: noop}); }],
  settings: ['설정', () => { shell(workRoom()); ui.openSettingsSheet(root, {deviceId: ME.id, actor: 'owner', fingerprint: FINGERPRINT, subject: 'owner@example.com', origin: 'hande.example.com', policyRevision: 42,
    onCopyRegistration: noop, onOpenApprove: noop, onOpenDevices: noop, onWipe: noop, onClose: noop, theme, onTheme: noop, rescan: true, onRescan: noop,
    nickname: {name: '오너', supported: true}, onEditNickname: noop, bots: [{actor: 'haram', name: '하람✴️'}, {actor: 'nuri', name: '누리✳️'}], onEditBot: noop}); }],
  notify: ['알림함', () => { shell(workRoom()); ui.openNotifySheet(root, {invites: INVITES, candidates: [CANDIDATE], notes: [{key: 'n1', text: '아빠의 새 아이패드를 방 세 곳에 초대했어요.', tone: 'info', onDismiss: noop}], onCopyLogs: async () => true, onClose: noop}); }],
  notifyempty: ['알림함 — 비어 있음', () => { shell(workRoom()); ui.openNotifySheet(root, {onCopyLogs: async () => true, onClose: noop}); }],
  members: ['멤버와 초대', () => { shell(familyRoom()); ui.openInviteSheet(root, {roomId: 'family', roomName: '🏠 가족', members: FAMILY_MEMBERS, selfDevice: ME.id, onInvite: noop, onRemove: noop, onClose: noop}); }],
  devices: ['내 기기', () => { shell(workRoom()); ui.openDevicesSheet(root, {view: DEVICES, onGrant: noop, onRelease: noop, onClose: noop}); }],
  approve: ['새 기기 승인 — 지문 비교(3줄 표시함)', () => { shell(workRoom()); ui.openApproveSheet(root, {mode: 'relay', candidate: CANDIDATE, onApprove: noop, onReject: noop, onClose: noop});
    for (const row of [0, 1, 2]) click(`dialog.approve [data-row="${row}"]`); }],
  nickname: ['내 이름 바꾸기', () => { shell(workRoom()); ui.openNicknameSheet(root, {current: '오너', custom: true, onSave: noop, onReset: noop, onClose: noop}); }],
  join: ['참여 요청', () => { shell(workRoom()); ui.openJoinSheet(root, {onSubmit: noop, onClose: noop}); }],
  create: ['방 만들기', () => { shell(workRoom()); ui.openCreateSheet(root, {onSubmit: noop, onClose: noop}); }],
  share: ['보고서를 보낼 방 고르기', () => { shell(workRoom()); ui.openShareSheet(root, {title: '가계부 앱 정리 결과', targets: [{roomId: 'nuri', name: '누리✳️', kind: 'agent', seats: ['p', 'a']}, {roomId: 'family', name: '🏠 가족', kind: 'person', seats: ['p', 'p', 'a', 'p']}, {roomId: 'trip', name: '겨울 여행 준비', kind: 'person', seats: ['p', 'p', 'p']}], onPick: noop, onClose: noop}); }],
  consent: ['AI 참여 안내와 동의', () => { shell(familyRoom({consentRequired: true})); ui.openConsentSheet(root, {agentNames: ['하람✴️'], onConsent: noop, onClose: noop}); }],
  wipe: ['되돌릴 수 없는 일 확인 — 이 기기 지우기', () => { shell(workRoom()); ui.openConfirmSheet(root, {title: strings.wipe.title, body: strings.wipe.warning, confirmLabel: strings.wipe.confirm, tone: 'danger', onConfirm: noop, onClose: noop}); }],
  // 시작
  name: ['처음 — 이름 정하기', () => ui.renderActorSetup(root, {onSubmit: noop})],
  nameerror: ['처음 — 이름이 규칙에 안 맞음', () => { ui.renderActorSetup(root, {onSubmit: noop}); const input = document.querySelector('#f-actor'); input.value = '엄마'; click('[data-testid="actor-submit"]'); }],
  enroll: ['처음 — 다른 기기에서 승인 기다리기', () => enroll()],
  enrollmismatch: ['처음 — 이름이 다르다는 안내', () => enroll({actor: 'ownr', deviceId: 'ownr-web-9f8e7d', actorMismatch: ['owner']})],
  enrolltaken: ['처음 — 이미 쓰는 기기 이름', () => enroll({mode: 'id-taken', takenReason: 'fingerprint', onRechoose: null})],
  starting: ['여는 중', () => ui.renderStarting(root, {})],
  fatal: ['열지 못함', () => ui.renderFatal(root, {detail: `${strings.app.storageUnavailable('방 저장소 응답 없음')}\n\n최근 기록:\n17:04:58 신원 열기: 빠른 길\n17:05:01 방 저장소 응답 없음\n기기 owner-web-1a2b3c`, onRetry: noop, onWipe: noop})],
};

/** 화면 갱신을 두 번 기다린다. 가려진 탭에서는 갱신 신호가 오지 않으므로 시간으로도 끝낸다. */
const settle = () => Promise.race([new Promise((ok) => requestAnimationFrame(() => requestAnimationFrame(ok))), new Promise((ok) => setTimeout(ok, 150))]);
const pictures = () => Promise.all([...document.images].filter((img) => !img.complete).map((img) => new Promise((ok) => { img.addEventListener('load', ok); img.addEventListener('error', ok); setTimeout(ok, 1500); })));

/** 장면 하나를 테마 하나로 그린다. 끝나면 null, 문제가 있으면 그 글을 돌려준다(shoot.mjs 가 부른다). */
globalThis.handeShow = async (name, nextTheme) => {
  try {
    const scene = SCENES[name];
    if (!scene) throw new Error(`장면이 없습니다: ${name}`);
    theme = nextTheme;
    seq = 300;
    applyTheme(theme, document, matchMedia('(prefers-color-scheme: light)').matches);
    root.replaceChildren();
    scene[1]();
    document.title = `한데 — ${scene[0]}`;
    await document.fonts.ready;
    await new Promise((ok) => setTimeout(ok, 40));   // 링크 카드가 붙을 시간
    await pictures();
    const list = document.querySelector('.timeline');
    if (list && name !== 'report') { list.scrollTop = list.scrollHeight; list.dispatchEvent(new Event('scroll')); }
    await settle();
    return null;
  } catch (error) { return String(error?.stack ?? error); }
};

/** 지금 화면의 뼈대를 글자로. 시트가 열려 있으면 null(시트는 늘 새로 그린다). */
const markup = () => {
  const main = root.querySelector('main.shell');
  if (!main || document.querySelector('dialog[open]')) return null;
  const copy = main.cloneNode(true);
  copy.querySelectorAll('.link-preview').forEach((n) => n.replaceWith('링크 카드'));   // 늦게 붙으므로 비교에서 뺀다
  copy.querySelectorAll('form.composer').forEach((n) => { for (const t of n.querySelectorAll('textarea')) t.removeAttribute('style'); });   // 작성창 높이는 일부러 남겨 둔다
  const lines = [];
  const walk = (node, depth) => {
    if (node.nodeType === 3) { if (node.data.trim()) lines.push(`${'  '.repeat(depth)}${node.data.trim()}`); return; }
    const attrs = [...node.attributes].map((a) => `${a.name}="${a.value}"`).sort().join(' ');
    lines.push(`${'  '.repeat(depth)}<${node.tagName.toLowerCase()}${attrs ? ` ${attrs}` : ''}>`);
    for (const child of node.childNodes) walk(child, depth + 1);
  };
  walk(copy, 0);
  return {room: main.querySelector('.room-screen')?.dataset.roomId ?? '', lines};
};

/**
 * 고쳐 그리기 확인(shoot.mjs patch 가 부른다). 앱은 처음 한 번만 전부 그리고 그 뒤에는 바뀐 칸만 갈아 끼운다.
 * 같은 방의 장면 from 위에 to 를 이어 그린 결과가 to 를 새로 그린 결과와 같아야 한다.
 */
globalThis.handePatch = async (nextTheme) => {
  const fresh = {}, problems = [];
  const draw = async (name) => { seq = 300; SCENES[name][1](); for (const motion of document.getAnimations()) { try { motion.finish(); } catch { /* 끝이 없는 움직임 */ } } await settle(); };
  theme = nextTheme;
  applyTheme(theme, document, false);
  for (const name of Object.keys(SCENES)) { root.replaceChildren(); await draw(name); fresh[name] = markup(); }
  // 펼친 「내 마지막 말」과 위로 올린 스크롤은 같은 방에서 일부러 유지되므로 그 두 장면은 뺀다.
  const names = Object.keys(fresh).filter((name) => fresh[name] && !['lastsent', 'report'].includes(name));
  let pairs = 0;
  for (const from of names) {
    for (const to of names) {
      if (from === to || fresh[from].room !== fresh[to].room) continue;
      root.replaceChildren(); await draw(from); await draw(to);
      pairs += 1;
      const got = markup().lines, want = fresh[to].lines, at = want.findIndex((line, i) => line !== got[i]);
      if (at >= 0 || got.length !== want.length) { const i = at < 0 ? want.length : at; problems.push({from, to, want: (want[i] ?? '(없음)').trim().slice(0, 160), got: (got[i] ?? '(없음)').trim().slice(0, 160)}); }
    }
  }
  return {pairs, problems};
};

const error = await handeShow(query.get('scene') || 'work', query.get('theme') || 'night');
if (error) document.body.dataset.error = error;
document.body.dataset.captions = JSON.stringify(Object.fromEntries(Object.entries(SCENES).map(([key, [caption]]) => [key, caption])));
document.body.dataset.ready = '1';
