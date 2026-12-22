// 한데(hande) 웹 — 사용자 문구 단일 출처(패밀리챗 web/app strings.js 규칙 승계, iOS Strings*.swift 문구 재사용).
// 순수 모듈: DOM 없음. 검증 정규식·시간·지문·이름 도우미도 여기 둔다(tests/strings.test.mjs).

/** 사용자 이름(actor): 소문자로 시작, 영문 소문자·숫자 2~16자. */
export const ACTOR = /^[a-z][a-z0-9]{1,15}$/;
/** 대화방 ID: 영문 소문자·숫자로 시작, 소문자·숫자·하이픈 최대 48자. */
export const ROOM = /^[a-z0-9][a-z0-9-]{0,47}$/;
/** 기기 ID(릴레이 validIdentifier): 영문·숫자·`-`·`_` 1~64자. */
export const DEVICE = /^[A-Za-z0-9_-]{1,64}$/;

/**
 * 에이전트 노드 이름 → 보여 줄 이름 = **Matrix 닉네임과 동일**(결정 2026-10-19 ③, #422 — 한글 + 계정 마커).
 * 정본은 Matrix profile displayname(2026-10-21 실측). 바뀌면 iOS Strings.agentNames 와 함께 고친다.
 */
export const agentNames = {
  bangtong: '방통✳️', daegyo: '대교✴️', dungae: '등애🎭', gongmyoung: '공명✴️', gongyung: '공융✴️', gwakga: '곽가✳️',
  jingun: '진군✳️', nosuk: '노숙✳️', seoseo: '서서✴️', sogyo: '소교✴️', soonwook: '순욱✴️', yukson: '육손✳️',
  sanghyang: '상향✴️', // 정인 전용 에이전트(플릿 밖 가족 노드, 2026-12-05) — 공융과 같은 계정
};
/** 에이전트(봇) actor — 기기 ID 첫 마디. 옛 `bot-<node>` 와 새 `<node>-<suffix>`(#422) 둘 다(iOS FC_AGENT_ACTORS 와 같은 목록). */
export const AGENT_ACTORS = new Set(['bot', ...Object.keys(agentNames)]);
/** 사람 actor → 보여 줄 이름. 오너(관리자)는 「진원」(오너 결정 2026-10-21, Matrix `jinon86` 대신), 그 밖은 Matrix 닉네임(iOS Strings.peopleNames). */
export const peopleNames = { owner: '진원', jungin: '쩡이🍎' };
/**
 * 대화방 ID → 보여 줄 방 이름 = Matrix 방 이름과 동일. 노드 개인방(ID = 노드 이름)은 그 노드 닉네임.
 * `family-acc` 는 오너 ↔ 공명 에이전트 방(Matrix 의 공명 개인방).
 */
export const roomNames = { family: '🏠 가족', 'family-acc': '공명✴️', 'family-card': '💳 가족 카드 알림', 'fleet-alerts': '🔔 플릿 알림', 'bunjang-alerts': '⚡ 번개장터 알림', 'insta-news': '📷 인스타 새 글' };
/**
 * 알림 전용 서비스 봇 actor → 보여 줄 이름(사람도 에이전트도 아님 — 🤖 표시·에이전트 동작 없음, iOS Strings.serviceNames).
 * `card` = 카드 결제 알림 봇(기기 `card-bot`, 방 `family-card` — Matrix 「💳 가족 카드 알림」과 같은 알림).
 */
export const serviceNames = { card: '💳 카드 알림', fleet: '🔔 플릿 알림', bunjang: '⚡ 번개장터 알림', insta: '📷 인스타 알림' };
/**
 * 릴레이 닉네임(#1077 nickname v1): actor → 앱에서 정한 이름. nicknames.js 의 동기화가 setNicknames 로 넣는다.
 * 사람은 자기가 정한 값. 에이전트(agentNames)·알림 봇(serviceNames)은 **그 봇의 주인이 정한 값만** 쓴다(v1.1) — 릴레이 응답의
 * `owners`(봇 actor → 주인 actor, setNicknameOwners)에 있는 actor 만. `owners` 가 없는 v1 릴레이에서는 봇이 스스로 넣은 값일 수
 * 있으니 고정 이름 그대로(botName).
 */
let nicknames = {};
export function setNicknames(table) {
  nicknames = table && typeof table === 'object' ? { ...table } : {};
}
export function currentNicknames() {
  return { ...nicknames };
}
/** #1077 v1.1: 봇 actor → 주인 actor(릴레이 `owners`). 비어 있으면 봇 이름은 모두 고정 표. */
let nicknameOwners = {};
export function setNicknameOwners(table) {
  nicknameOwners = table && typeof table === 'object' ? { ...table } : {};
}
export function currentNicknameOwners() {
  return { ...nicknameOwners };
}
/** 봇의 기본 이름(고정 표): 에이전트 → 알림 봇 → actor. */
export function botDefaultName(actor) {
  const id = String(actor ?? '');
  if (Object.hasOwn(agentNames, id)) return agentNames[id];
  if (Object.hasOwn(serviceNames, id)) return serviceNames[id];
  return id;
}
/** 봇 actor → 보여 줄 이름: 주인이 정한 릴레이 닉네임(owners 에 있을 때만) → 고정 표 → actor. */
export function botName(actor) {
  const id = String(actor ?? '');
  if (Object.hasOwn(nicknameOwners, id) && Object.hasOwn(nicknames, id)) return nicknames[id];
  return botDefaultName(id);
}
/** 사람(또는 알림 봇) actor → 보여 줄 이름: 알림 봇은 botName, 사람은 릴레이 닉네임 → 기본 표(peopleNames) → actor. */
export function personName(actor) {
  const id = String(actor ?? '');
  if (Object.hasOwn(serviceNames, id)) return botName(id);
  if (Object.hasOwn(nicknames, id)) return nicknames[id];
  if (Object.hasOwn(peopleNames, id)) return peopleNames[id];
  return id;
}
// `fleet` = 플릿 알림 봇(기기 `fleet-bot`, 방 `fleet-alerts` — Matrix 「🔔 플릿 알림」과 같은 알림, 노드 알림을 relay host가 전달; ccc-node #2413 · #460).
// `bunjang` = 번개장터 새 매물 알림 봇(기기 `bunjang-bot`, 방 `bunjang-alerts` — Matrix 「⚡ 번개장터 알림」과 같은 알림, 곽가 bunjang 모니터가 전달; jinwon-int/bunjang#11).
// `insta` = 인스타그램 새 글 하루 요약 봇(기기 `insta-bot`, 방 `insta-news` — 매일 21:00, 게시물·릴스 링크; jinwon-int/insta-notify).
/** 기기 종류(기기 ID 둘째 마디) → 표시. 웹은 PC 판이므로 "PC". */
export const deviceKinds = { iphone: '아이폰', ipad: '아이패드', pc: 'PC', web: 'PC', android: '안드로이드', mac: '맥' };

export function actorOf(device) {
  const text = String(device ?? '');
  const dash = text.indexOf('-');
  return dash < 0 ? text : text.slice(0, dash);
}

export function isAgentDevice(device) {
  return AGENT_ACTORS.has(actorOf(device));
}

/** 알림 전용 서비스 봇 기기인가(`serviceNames` 의 actor). 이 말풍선만 허용 링크를 누를 수 있다(service-links.js). */
export function isServiceDevice(device) {
  return Object.hasOwn(serviceNames, actorOf(device));
}

/** 봇 기기 → 노드 이름. 옛 `bot-<node>` 는 둘째 마디, 새 `<node>-<suffix>` 는 actor. 노드를 모르면 ''. */
function agentNode(device) {
  const text = String(device ?? '');
  const actor = actorOf(text);
  if (actor !== 'bot') return actor;
  const rest = text.slice(actor.length + 1);
  return rest ? rest.split('-')[0] : '';
}

/** 참여자 열쇠: 사람은 actor(여러 기기도 한 명), 봇은 노드(옛·새 기기 ID 도 한 명). */
export function participantOf(device) {
  return isAgentDevice(device) ? `agent:${agentNode(device)}` : actorOf(device);
}

/** 참여자 수 — 기기가 아니라 사람·봇 단위(같은 사람의 PC·폰은 한 명). roster 를 모르면 0. */
export function participantCount(roster) {
  const devices = Array.isArray(roster) ? roster.filter(Boolean) : [];
  return new Set(devices.map(participantOf)).size;
}

/**
 * 멤버 명단을 사람·봇 단위로 묶는다(멤버 시트): `[{key, name, devices: [기기…]}]`, 명단 순서는 첫 기기가 나온 순서,
 * 기기 순서는 명단 그대로. MLS 좌석은 기기마다 하나라 roster 는 기기 목록이지만, 사람에게 보이는 「멤버」는 사람이다.
 */
export function groupParticipants(roster) {
  const devices = Array.isArray(roster) ? roster.filter(Boolean) : [];
  const groups = new Map();
  for (const device of devices) {
    const key = participantOf(device);
    if (!groups.has(key)) groups.set(key, {key, name: participantName(device), devices: []});
    groups.get(key).devices.push(device);
  }
  return [...groups.values()];
}

/**
 * 기록 봇 기기인가 — `archive-<host>`(bot/ARCHIVE.md, #1094). 방에 들어 있지만 말하지 않는 관찰자다.
 * 멤버 시트 · 「N명」에는 그대로 보이고, 1:1 판정에서만 세지 않는다.
 */
export function isArchiveDevice(device) {
  return actorOf(device) === 'archive';
}

/**
 * 1:1 대화방인가 — 참여자(사람·봇 노드)가 둘 이하. roster 를 아직 모르면(빈 목록) false.
 * 기록 봇은 세지 않는다: 2026-12-16 노드 방에 들어간 뒤 오너 ↔ 노드 방이 「3명」이 되어 목록 미리보기에 「곽가: 」가
 * 다시 붙었다(방 이름과 중복, 오너 2026-12-17). iOS 는 말한 사람으로 세어(`RoomGlance.isOneToOne`) 같은 답이다.
 */
export function isOneToOne(roster) {
  const n = participantCount(Array.isArray(roster) ? roster.filter((device) => !isArchiveDevice(device)) : roster);
  return n > 0 && n <= 2;
}

/**
 * 둘레 표지에 찍을 자리(2026-12-22 「A 둘레」, icons.js ringMark): 기기가 아니라 사람 · 에이전트 단위로, 사람 'p' · 에이전트 'a'.
 * 나는 늘 맨 앞(표지의 맨 아래)이고 나머지는 명단 순서다. 많아도 다섯 — 정확한 수는 방 머리의 「멤버 N」이 말한다.
 * 다섯에서 잘릴 때 사람이나 에이전트가 통째로 빠지면 마지막 자리를 그쪽에 준다(에이전트가 있는 방이 사람만 있는 방으로 보이지 않게).
 * 말하지 않는 기록 봇은 세지 않는다(isOneToOne 과 같다). 명단을 아직 모르는 방은 나만 찍는다.
 * @param {string[]} roster 기기 명단
 * @param {{device?: string|null, actor?: string|null}} me
 * @returns {('p'|'a')[]}
 */
export function ringSeats(roster, { device = null, actor = null } = {}, max = 5) {
  const seats = groupParticipants(roster).filter((group) => !isArchiveDevice(group.devices[0]));
  const others = seats.filter((group) => !group.devices.some((d) => isMine(d, { device, actor })))
    .map((group) => (isAgentDevice(group.devices[0]) ? 'a' : 'p'));
  const shown = others.slice(0, max - 1);
  const missing = others.find((kind) => !shown.includes(kind));
  if (missing && shown.length > 0) shown[shown.length - 1] = missing;
  return ['p', ...shown];
}

/** 봇이 알아듣는 이름: 고정 이름표에서 앞뒤 이모지 · 계정 마커를 뗀 것(`하람✳️` → `하람`)과 노드 이름. */
const callWords = (node) => [...new Set([
  Object.hasOwn(agentNames, node) ? agentNames[node].replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu, '') : '', node])].filter(Boolean);

/**
 * 이 방에서 이름을 불러 말을 걸 수 있는 에이전트 — `[{name: 보여 줄 이름, words: 호출어}]`, 명단 순서.
 * 개인방(1:1)은 부르지 않아도 답하므로 빈 목록이다. 앱에서 바꾼 닉네임은 호출어에 넣지 않는다: 봇은 노드에 적힌 이름만 듣고
 * (bot/STEWARD.md 「그룹방」의 wake 파일) 닉네임은 모르니, 답하지 않을 이름에 표지를 붙이지 않는다.
 * @param {string[]} roster 기기 명단
 */
export function callableAgents(roster) {
  if (isOneToOne(roster)) return [];
  return groupParticipants(roster).filter((group) => isAgentDevice(group.devices[0]))
    .map((group) => ({ name: group.name, words: callWords(agentNode(group.devices[0])) }))
    .filter((agent) => agent.words.length > 0);
}

/** 내 글인가 — 같은 사람(actor)이면 다른 기기에서 보낸 글도 내 글(iOS MessageRecord.isMine). actor 를 아직 모르면 기기 일치로. */
export function isMine(sender, {device, actor}) {
  if (!sender) return false;
  if (actor) return actorOf(sender) === actor;
  return Boolean(device) && sender === device;
}

/** 기기 종류(둘째 마디, 소문자). 없으면 null. */
export function deviceKind(device) {
  const parts = String(device ?? '').split('-');
  if (parts.length < 2) return null;
  const kind = parts[1].toLowerCase();
  return kind ? kind : null;
}

/** 대화방 ID → 보여 줄 방 이름(Matrix 방 이름과 동일). 모르는 방은 ID 그대로. */
export function roomLabel(room) {
  const id = String(room ?? '');
  if (Object.hasOwn(roomNames, id)) return roomNames[id];
  return Object.hasOwn(agentNames, id) ? botName(id) : id;
}

/**
 * 보여 줄 이름: 사람은 「진원 · PC」(닉네임 + 기기 종류), 봇은 「등애🎭」(노드 닉네임, 🤖 접두 없음 — 2026-10-26 오너). 모르는 actor 는 그대로.
 * 옛 봇 기기 `bot-<node>` 는 둘째 마디, 새 봇 기기 `<node>-<suffix>` 는 actor 가 노드 이름.
 * iOS AgentRoster.displayName + Strings.senderLabel 과 같은 결.
 */
export function displayName(device) {
  const text = String(device ?? '');
  if (!text) return '';
  const name = participantName(text);
  if (isAgentDevice(text)) return name;
  const kind = deviceKind(text);
  const kindLabel = kind ? deviceKinds[kind] : null;
  return kindLabel ? `${name} · ${kindLabel}` : name;
}

/** 참여자 이름(기기 종류 없이): 사람은 닉네임, 봇은 노드 닉네임 — 「입력중」처럼 기기가 아니라 사람을 가리킬 때. */
/** 새 기기 카드의 「누구의 무엇」: 「오너의 안드로이드」. 종류를 모르면 「오너의 새 기기」. */
export function ownedDeviceLabel(device) {
  const text = String(device ?? '');
  if (!text) return '';
  return `${participantName(text)}의 ${deviceKinds[deviceKind(text)] ?? '새 기기'}`;
}

export function participantName(device) {
  const text = String(device ?? '');
  if (!text) return '';
  if (isAgentDevice(text)) {
    const node = agentNode(text);
    return node ? botName(node) : '에이전트';
  }
  return personName(actorOf(text));
}

/**
 * 입력 중인 참여자 이름(#562): 릴레이 `typing` 기기 목록에서 내 기기(같은 actor)를 빼고 한 사람의 여러 기기를
 * 하나로 묶는다. 1:1 방이면 이름이 군더더기라 `[]`(문구는 「입력중…」만). 아무도 없으면 `[]`.
 * @param {string[]} devices 릴레이가 준 기기 ID 목록
 * @param {{device: string, actor: string, roster: string[]}} me 내 기기·actor·방 로스터
 */
export function typingNames(devices, { device, actor, roster }) {
  const list = Array.isArray(devices) ? devices.filter(Boolean) : [];
  const others = list.filter((d) => !isMine(d, { device, actor }));
  if (others.length === 0 || isOneToOne(roster)) return [];
  const seen = new Set();
  const names = [];
  for (const d of others) {
    const who = participantOf(d);
    if (seen.has(who)) continue;
    seen.add(who);
    names.push(participantName(d));
  }
  return names;
}

/**
 * 주격 조사 이/가: 마지막 한글 음절의 받침으로 고른다. 이름 끝의 이모지·계정 마커(✳️·🍎)는 건너뛰고 본다.
 * 한글이 없으면(영문 ID 등) 「이」(디자인 표기 「정인이 타닥타닥…」을 따른다).
 */
export function subjectParticle(name) {
  return endsWithoutFinal(name) ? '가' : '이';
}

/** 「」로 감싼 이름 뒤의 목적격 조사: 받침이 없으면 「를」, 있거나 한글이 없으면 「을」. */
export function objectParticle(name) {
  return endsWithoutFinal(name) ? '를' : '을';
}

/** 마지막 한글 글자에 받침이 없는가(끝의 이모지·마커·숫자·영문은 건너뛴다). 한글이 없으면 false. */
function endsWithoutFinal(name) {
  const text = String(name ?? '');
  for (let i = text.length - 1; i >= 0; i -= 1) {
    const code = text.charCodeAt(i);
    if (code >= 0xac00 && code <= 0xd7a3) return (code - 0xac00) % 28 === 0;
  }
  return false;
}

/** 방 머리글의 입력 중 문구: 다른 사람이 아무도 입력 중이 아니면 ''(표시 없음). */
/**
 * 활동 줄의 입력 중(리디자인 4차 1a · #954 ⑥): 내 것이 아닌 입력 중 기기 → 사람 단위 [{sender, name}](같은 사람의 PC·폰은 하나).
 * 1:1 방에서도 이름을 준다 — 활동 줄은 「쩡이 입력 중」처럼 누가인지 늘 쓴다(머리글 typingLabel 과 다름).
 * @param {string[]} devices
 * @param {{device: string, actor: string}} me
 * @returns {{sender: string, name: string}[]}
 */
export function typingPeople(devices, me) {
  const list = Array.isArray(devices) ? devices.filter(Boolean) : [];
  const seen = new Set();
  const out = [];
  for (const d of list) {
    if (isMine(d, me)) continue;
    const who = participantOf(d);
    if (seen.has(who)) continue;
    seen.add(who);
    out.push({sender: d, name: participantName(d)});
  }
  return out;
}

export function typingLabel(devices, me) {
  const list = Array.isArray(devices) ? devices.filter(Boolean) : [];
  if (!list.some((d) => !isMine(d, me))) return '';
  return strings.chat.typing(typingNames(list, me));
}

const pad2 = (n) => String(n).padStart(2, '0');

/** 말풍선 시각 HH:MM(현지 시간). 모르면 빈 문자열. */
export function formatTime(ms) {
  if (!Number.isFinite(ms) || ms <= 0) return '';
  const d = new Date(ms);
  return `${pad2(d.getHours())}:${pad2(d.getMinutes())}`;
}

/**
 * 목록 행의 거친 상대 시각: 방금 / N분 전 / N시간 전 / 어제 / M.D. — 패밀리챗 rooms.js relativeTime 이식(#480 A).
 * 한 시간 아래는 분 단위라 8초 틱이 실제 분 경계에서만 라벨을 바꾼다.
 * @param {number|null|undefined} ts epoch ms
 * @param {number} now epoch ms
 */
export function relativeTime(ts, now, labels = strings.rooms) {
  if (!Number.isFinite(ts) || ts <= 0) return '';
  const diff = Math.max(0, now - ts);
  const minute = 60_000;
  if (diff < minute) return labels.justNow;
  if (diff < 60 * minute) return labels.minutesAgo(Math.floor(diff / minute));
  if (diff < 24 * 60 * minute) return labels.hoursAgo(Math.floor(diff / (60 * minute)));
  const d = new Date(ts);
  const n = new Date(now);
  const startOfToday = new Date(n.getFullYear(), n.getMonth(), n.getDate()).getTime();
  if (ts >= startOfToday - 24 * 60 * minute) return labels.yesterday;
  return `${d.getMonth() + 1}.${d.getDate()}.`;
}

/** 동기화 상태줄 HH:MM:SS. */
export function formatClock(ms) {
  if (!Number.isFinite(ms) || ms <= 0) return '';
  const d = new Date(ms);
  return `${pad2(d.getHours())}:${pad2(d.getMinutes())}:${pad2(d.getSeconds())}`;
}

const WEEKDAYS = ['일', '월', '화', '수', '목', '금', '토'];

/** 날짜 구분선: "2026년 10월 19일 월요일". */
export function dayLabel(ms) {
  if (!Number.isFinite(ms) || ms <= 0) return '';
  const d = new Date(ms);
  return `${d.getFullYear()}년 ${d.getMonth() + 1}월 ${d.getDate()}일 ${WEEKDAYS[d.getDay()]}요일`;
}

/** 같은 현지 날짜인가 — 구분선을 넣을지 판단. */
export function dayKey(ms) {
  if (!Number.isFinite(ms) || ms <= 0) return '';
  const d = new Date(ms);
  return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())}`;
}

/** 지문 hex 를 4자리씩 띄운다: "abcd efgh …". */
export function groupFingerprint(hex) {
  const clean = String(hex ?? '').replace(/\s+/g, '');
  return clean.match(/.{1,4}/g)?.join(' ') ?? '';
}

/**
 * 지문 hex → 화면 행(디자인 2차-A §A1, iOS FingerprintRows): 4자 묶음을 둘씩 짝지어 「xxxx xxxx」 — 64자 지문이면 8행.
 * 등록 화면과 승인 시트가 같은 행을 같은 번호로 보여 한 줄씩 맞추게 한다. 짧은 입력은 있는 만큼만.
 */
export function fingerprintRows(hex, perRow = 2) {
  const groups = groupFingerprint(hex).split(' ').filter(Boolean);
  const rows = [];
  for (let i = 0; i < groups.length; i += perRow) rows.push(groups.slice(i, i + perRow).join(' '));
  return rows;
}

/** 횟수를 사람 말로(iOS Strings.countWord): 한·두·세 번, 넷부터는 숫자. */
export function countWord(n) {
  const count = Number(n);
  if (!Number.isFinite(count) || count <= 1) return '한 번';
  if (count === 2) return '두 번';
  if (count === 3) return '세 번';
  return `${count}번`;
}

/** 사람이 읽는 크기: 1,234 B · 12.3 KB · 1.2 MB. */
export function humanSize(bytes) {
  if (!Number.isFinite(bytes) || bytes < 0) return '';
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

/** 목록 미리보기 한 줄: 줄바꿈·마크다운 기호(**, `, 줄 앞 #·>·|)는 걷어 낸다(iOS previewLine). */
export function previewLine(name, body) {
  const lines = String(body ?? '')
    .split('\n')
    .map((line) => line.trim().replace(/^[#>|\s]+/, '').trim())
    .filter(Boolean);
  const flat = lines.join(' ').replaceAll('**', '').replaceAll('`', '');
  return name ? `${name}: ${flat}` : flat;
}

/** ⛔ 정지 사유 토큰 → 쉬운 설명·다음 행동(iOS Strings+Halt haltGuidance). */
export function haltGuidance(reason, { removed = false } = {}) {
  const token = removed ? 'removed_from_room' : String(reason ?? '');
  switch (token) {
    case 'history_gap':
      return {
        what: '이 기기가 아직 읽지 않은 글을 서버가 지웠습니다. 앱을 오래 열지 않았거나 기기가 오래 꺼져 있었을 때 생깁니다. 그 사이의 글은 되찾을 수 없습니다.',
        next: '운영자나 다른 가족 기기에서 이 기기를 다시 초대하면 그때부터 새 글을 받습니다.',
      };
    case 'removed_from_room':
      return {
        what: '다른 기기가 이 기기를 내보냈습니다.',
        next: '의도한 일인지 운영자에게 확인하세요. 다시 들어가려면 「이 기기 지우기」로 지우고 새 기기로 시작한 뒤, 운영자 등록과 재초대를 받아야 합니다.',
      };
    case 'room_closed':
      return {
        what: '운영자가 이 대화방을 닫았습니다.',
        next: '이 대화방은 더 쓸 수 없습니다. 새 대화방은 운영자가 만들고 초대합니다.',
      };
    case 'report_format':
    case 'roster_unavailable':
      return {
        what: '암호화 모듈이 예상과 다르게 응답했습니다. 앱 결함일 수 있습니다.',
        next: '페이지를 새로고침하고 운영자에게 알려 주세요. 그래도 같으면 다시 초대받아야 합니다.',
      };
    default:
      return {
        what: '다른 기기가 올린 대화방 변경(초대·내보내기)이 규칙에 어긋나, 이 기기가 받아들이지 않고 안전을 위해 멈췄습니다.',
        next: '운영자에게 알려 원인을 확인받으세요. 운영자가 정리한 뒤 이 기기를 다시 초대하면 돌아갑니다. 이 기기가 그 변경을 받아들이는 방법은 없습니다.',
      };
  }
}

export const strings = {
  appName: '한데',
  wordmark: 'hande',
  close: '닫기',
  copy: '복사',
  confirm: '확인',
  cancel: '취소',
  retry: '다시 시도',

  actor: {
    title: '이 기기 사용자',
    field: '이름(영문 소문자)',
    hint: '가족 운영자가 정해 준 영문 이름을 입력하세요(예: mom, dad, jiyu). 소문자로 시작하는 영문 소문자·숫자 2~16자입니다. 기기 이름은 이 영문 이름으로 시작합니다. 잘못 넣었으면 등록되기 전까지는 다음 화면의 「이름 다시 입력」으로 고칠 수 있고, 등록된 뒤에는 바꿀 수 없습니다(「이 기기 지우기」를 해도 이름은 그대로입니다).',
    button: '확인',
    invalid: '이름이 맞지 않습니다. 영문 소문자로 시작해 소문자와 숫자로 2~16자까지 적습니다(하이픈·공백 불가).',
    busy: '만드는 중…',
  },

  fatal: {
    title: '앱을 시작할 수 없습니다',
    retry: '다시 시도',
    wipe: '이 기기 지우기',
    // #868: 신원·레거시 스토어를 열지 못해 app.dev 가 없을 때의 지우기(이 브라우저의 한데 저장소 전체).
    wipeStores: '한데 저장소 지우고 새로 시작',
  },

  enroll: {
    title: '이 기기 등록',
    body: '아래 지문과 등록 정보를 가족 운영자에게 보내면 운영자가 이 기기를 등록합니다. 이미 쓰는 기기가 있으면 그 기기의 「새 기기 승인」에서 지문을 맞춰 보고 승인합니다.',
    fingerprintLabel: '이 기기의 지문',
    deviceIdLabel: '기기 이름',
    actorLabel: '이름',
    subjectLabel: '로그인 주체(sub)',
    subjectUnknown: '아직 모릅니다. 운영자가 CF Access sub로 채웁니다.',
    registrationLabel: '등록 정보(운영자에게 전달)',
    copyRegistration: '등록 정보 복사',
    waiting: '운영자 등록 대기 중 (403 device_subject_mismatch)',
    notWaiting: '서버 확인 중…',
    lastChecked: (t) => `마지막 확인 ${t}`,
    checkNow: '지금 확인',
    openApprove: '새 기기 승인',
    wipe: '이 기기 지우기',
    // #1021: 체인에 오른 적 없는 기기의 등록 화면에만 — 잘못 넣은 이름을 고친다.
    rechoose: '이름 다시 입력',
    // #1031: 같은 로그인의 활성 기기가 모두 다른 이름일 때(그 기기들로는 승인할 수 없다) — 「이름 다시 입력」이 함께 보일 때만.
    actorMismatch: (actor, names) => `지금 이름(${actor})이 이미 쓰는 기기의 이름(${names.join(', ')})과 다릅니다. 이름이 같아야 승인할 수 있습니다. 틀렸으면 「이름 다시 입력」을 누르세요.`,
    // 셀프서비스(#574): 이미 가진 기기가 있으면 릴레이 우편함에 올리고 그 기기의 승인을 기다린다.
    siblingTitle: '다른 기기에서 승인해 주세요',
    siblingBody: '이미 쓰고 있는 한데 기기(폰·PC)를 열면 「새 기기 승인」 카드가 뜹니다. 그 화면의 지문을 아래 여덟 줄과 한 줄씩 맞춰 보고 승인하세요. 승인되면 이 화면이 저절로 넘어갑니다.',
    waitingSibling: '다른 기기의 승인 대기 중',
    siblingExpires: (t) => `승인 요청 유효 ${t}까지 (만료 전에 자동 갱신)`,
    operatorDetails: '다른 기기가 없나요? 운영자 등록 정보',
    // #869: 「다른 기기가 이미 썼습니다」는 /v2/me 의 기록 지문이 이 기기 지문과 실제로 다를 때만(app.js takenReason).
    idTaken: '이 기기 이름은 이미 등록되어 있습니다. 한 번 쓴 이름은 다시 쓸 수 없으니, 이 기기를 지우고 새로 시작하세요.',
    idTakenFingerprint: '이 기기 이름은 다른 기기가 이미 썼습니다. 한 번 쓴 이름은 다시 쓸 수 없으니, 이 기기를 지우고 새로 시작하세요.',
    revoked: '이 기기는 폐기됐습니다. 폐기된 기기 이름은 다시 승인되지 않으니, 이 기기를 지우고 새로 시작하세요.',
    // 폐기·ID 충돌: 승인을 기다리지 않는다(주기 확인·대기 점 없음).
    notWaitingStopped: '승인을 기다리지 않습니다',
  },

  // 오른쪽 「파일」 칸(#544 D, 패밀리챗과 같은 탭 2개): 「첨부」(모든 방 첨부 최신순) + 파일보관함 iframe(config.json 이 있을 때만).
  box: {
    title: '파일',
    toggle: '파일',
    close: '파일 닫기',
    back: '뒤로',
    tabAttachments: '첨부',
    tabFilebox: '파일보관함',
    empty: '아직 화면에 올라온 첨부가 없습니다. 대화에서 주고받은 사진·파일이 여기 모입니다.',
    scopeHint: '이 기기에 남아 있는 최근 대화의 첨부만 보입니다.',
    // 이름 없이 온 첨부의 이름.
    photo: '사진',
    file: '파일',
    open: '이 대화로 이동',
    refresh: '새로고침',
    newWindow: '새 창에서 열기',
    loginHint: '처음이면 새 창에서 로그인한 뒤 새로고침하세요.',
  },
  // 용어(2026-12-05 · 12-22 오너): 대화방 · 닫힌 방 · 새 대화방. 모닥불 말은 빈 목록과 「불을 피우는 중…」에만 남긴다.
  rooms: {
    officeTitle: '업무 연락',
    title: '대화방',
    empty: '아직 피운 모닥불이 없습니다',
    noRooms: '아직 대화방이 없습니다. 메뉴에서 참여를 요청하고, 운영자가 초대하면 여기 나타납니다.',
    closedPreview: '닫힌 방 · 운영자가 닫음',
    noMessages: '아직 아무도 말하지 않았어요',
    selectHint: '왼쪽 목록에서 모닥불을 고르세요.',
    // 새 글이 온 방: 첫 줄 끝에 「새 글」과 시각(네 테마 모두 글자로 — 2026-12-22). 답변 필요 · 작업 중에 가려질 때는 보조기기만 unreadLabel 을 읽는다.
    unreadBadge: '새 글',
    unreadLabel: '새 메시지',
    // 알림을 끈 방(mute.go): 이름 옆 종 아이콘. 보조기기에는 mutedLabel 을 읽는다.
    mutedLabel: '알림 꺼짐',
    // #870(AGENT-CHOICES §7): 답할 질문이 열린 방 — 첫 줄 끝의 알약 + 미리보기 자리에 질문 글(§7.3, agent-choices.js turnQuestion).
    answerBadge: '답변 필요',
    // #1039(§10.6): 열린 질문이 여럿이면 「답변 필요 N」.
    answerBadgeCount: (n) => (n >= 2 ? `답변 필요 ${n}` : '답변 필요'),
    answerLabel: '답변이 필요한 질문이 있음',
    // §7.1(#954): 도크 한 줄의 직접 답변 — 「직접 답변 · 정부24 신청내역의 처리 상태를 알려 주세요.」
    askPreview: (question) => `직접 답변 · ${question}`,
    // #954 4번 · #1058: 도크 한 줄의 허락 요청 — 「허락 요청 #3 · 기기를 방에 초대」(3줄 요청이면 `내용:` 줄, 아니면 머리줄 요약). 목록은 내용이 없는 요청만 이 글(번호)로 부른다.
    approvalPreview: ({number, label}) => (label ? `허락 요청 #${number} · ${label}` : `허락 요청 #${number}`),
    // 4차 1a(#954 ⑤): 첫 줄 끝의 상태 · 맨 위 「내 차례」 줄 · 방 종류(보조기기용).
    working: '작업 중',
    waiting: '대기 중',
    turnTitle: '내 차례, 답을 기다리는 방',
    turnWait: (particle) => `${particle} 답을 기다립니다`,   // 방 이름에 붙는다: 「하람✴️」 + 「이 답을 기다립니다」
    kindLabel: { agent: '에이전트 방', person: '대화방', service: '알림만 오는 방' },
    justNow: '방금',
    minutesAgo: (n) => `${n}분 전`,
    hoursAgo: (n) => `${n}시간 전`,
    yesterday: '어제',
    photoPreview: '[사진]',
    filePreview: '[파일]',
    orderEditIcon: '↕',
    orderEdit: '순서',
    orderEditLabel: '순서 바꾸기',
    orderDone: '완료',
    orderDoneLabel: '순서 바꾸기 완료',
    // synced: 순서를 사람 단위로 서버에 맞추고 있는가(#715 room-order v1). 서버가 모르면(404) 이 기기에만 남는다.
    orderHint: (synced) => `단추로 옮기세요. PC에서는 끌어도 됩니다. ${synced ? '내 다른 기기에도 같은 순서로 보입니다.' : '이 기기에만 저장됩니다.'}`,
    moveUp: (name) => `${name} 위로`,
    moveDown: (name) => `${name} 아래로`,
    pending: '초대 대기',
    pendingPreview: '아직 들어가지 않은 대화방',
    halted: '정지',
    closed: '닫힘',
    actions: '대화방',
    join: '참여 요청',
    create: '불 피우기',
    menu: '메뉴',
    listLabel: '대화방 목록',
    deviceLabel: '이 기기',
  },

  sync: {
    synced: (t) => `동기화 ${t}`,
    offline: (t) => `연결 끊김 ${t}`,
    reconnecting: '연결 중…',
    never: '아직 동기화하지 않았습니다',
  },

  chat: {
    placeholder: '메시지 입력',
    placeholderDisabled: '지금은 보낼 수 없습니다',
    send: '보내기',
    sending: '보내는 중…',
    // 내 말풍선 아래 전송 상태(#837 — iOS Strings.outgoing* 와 같은 말). 'queued' 는 웹 글 보내기에 대기열이 없어 지금은 쓰지 않는다.
    sendState: { sending: '보내는 중', queued: '연결되면 보냅니다', failed: '보내지 못함' },
    retrySend: '다시 보내기',
    discardSend: '삭제',
    // #913: 에이전트 「직접 답변」 줄(선택지 없는 필수 질문) 앞 라벨 — iOS Strings.directAnswerLabel · Android Strings.directAnswerLabel 과 같은 말.
    directAnswerLabel: '직접 답변',
    back: '대화 목록으로',
    attach: '파일 붙이기',
    lastSent: {
      label: '내 마지막 말',
      guide: '눌러서 그 자리로',
      listLabel: '최근에 내가 한 말, 누르면 그 글로 이동',
      jump: '이 글로 이동',
      replies: (n) => (n > 0 ? `답장 ${n}` : '아직 답 없음'),
      yesterday: '어제',
      notLoaded: '화면에 불러온 대화 밖입니다',
      photo: '[사진]',
      file: '[파일]',
    },
    // file-v2(#499): 50 MiB 까지, 파일 이름과 종류도 함께 간다.
    attachHint: '사진과 파일을 보냅니다. 50 MiB까지 됩니다.',
    empty: '아직 아무도 말하지 않았어요.',
    emptyHint: '첫 인사를 보내 보세요.',
    newMessages: '새 메시지 ↓',
    timelineLabel: '대화 내용',
    undecryptable: '이 글은 이 기기에서 읽을 수 없습니다',
    notJoined: '아직 이 대화방에 참여하지 않았습니다. 초대를 기다려 주세요.',
    members: (n) => `멤버 ${n}`,
    // 방 머리: 이름을 누르거나(폰 · PC) 이 단추를 누르면(PC) 멤버와 초대 시트가 열린다. 폰은 알림과 함께 ⋯ 안에 있다.
    membersInvite: '멤버와 초대',
    more: '알림, 멤버, 초대',
    // 방별 알림 설정(mute.go): 방 머리의 종 단추. 같은 사람의 PC·폰에 함께 적용된다(릴레이가 그 사람 기기 알림을 건너뛴다).
    muteButton: '이 방 알림 끄기',
    unmuteButton: '이 방 알림 켜기',
    mutedDone: '이 방 알림을 껐습니다 (내 모든 기기)',
    unmutedDone: '이 방 알림을 켰습니다',
    muteFailed: '알림 설정을 바꾸지 못했습니다. 잠시 뒤 다시 시도해 주세요.',
    // 입력 중 표시(#562): 단체방은 「쩡이 입력 중」, 1:1 방은 문구만. 화면은 아래 활동 줄(activity)을 쓴다.
    typing: (names) => (names.length ? `${names.join(', ')} 입력 중` : '입력 중'),
    // 활동 줄(4차 1a · #954 ⑥): 타임라인 맨 아래 보낸이마다 한 줄 — 사람 「입력 중」, 에이전트 「생각하는 중 → 작업 중 → 대기 중」.
    activity: { typing: '입력 중', thinking: '생각하는 중', working: '작업 중', waiting: '대기 중' },
    activityRegion: '활동',
    // 방 머리의 종류(1e): 말풍선 위에는 이름만, 에이전트인지 아닌지는 여기서 한 번만 말한다.
    kindAgent: '에이전트 · 개인방',
    kindService: '알림만 오는 방',
    // 말풍선 이름 옆의 점(모양 · 색)을 못 보는 화면 낭독기에만 들리는 말.
    agentSpoken: '에이전트',
    skillsLabel: '사용한 스킬',   // #834 답 끝의 스킬 칩 줄
    // 여럿이 쓰는 방에서 내 글이 부른 에이전트(2026-12-22 「A 둘레」): 말풍선 아래 「하람✳️에게」. 여럿이면 쉼표로 이은 이름이 온다.
    calledTo: (names) => `${names}에게`,
    // 4차-3 결정 1(#954, 방향안 1c): 에이전트의 긴 답 = 보고서 카드.
    reportLabel: '보고서',
    reportCollapse: '접기',
    reportExpand: '펼치기',
    /** 보고서 머리의 「공유」(오너 2026-12-07): 시스템 공유 시트가 아니라 내 한데 방 중 하나에 보고서를 내 글로 보낸다. */
    reportShare: '공유',
    reportShareTitle: '어느 방에 보낼까요',
    reportShareHint: (title) => (title ? `「${title}」${objectParticle(title)} 내 글로 보냅니다.` : '이 보고서를 내 글로 보냅니다.'),
    reportShareEmpty: '보고서를 보낼 수 있는 다른 방이 없습니다.',
    reportShared: '보냈습니다',
    reportShareFailed: '보내지 못했습니다',
    reportSharedTo: (room) => `「${room}」에 보고서를 보냈습니다`,
    reportCode: (lines) => `코드 ${lines}줄`,
    // 알림 봇 카드: 제목 줄에는 공유와 ⋯ 만 두고 접기 · 복사는 ⋯ 안에 둔다.
    alertMore: '접기, 복사',
    image: '사진',
    viewImage: '크게 보기',
    closeImage: '저장: 사진을 길게 누르거나 우클릭 · 닫기: 아무 곳이나 누르세요',
    // 파일 줄(#544 C · #697): 종이 그림 · 이름 · 크기. file-v1 은 와이어에 이름이 없어 종류만 적는다.
    fileUnnamed: '파일',
    pdfUnnamed: 'PDF 파일',
    fileOpen: '열기',
    fileOpenLabel: (name) => `${name} 열기`,
    pdfOpen: 'PDF 보기(새 탭)',
    // alert-refs-v1(ALERT-REFS-V1.md): 플릿 알림의 `#번호` 링크.
    alertRefJump: '원래 알림으로 이동',
    alertRefMissing: '원래 알림이 이 화면에 없습니다',
    // 불러오기 실패(#544 B): 누르면 같은 load() 를 다시 부른다. 사진인 줄 아는 첨부만 사진이라고 적는다(내용을 받아 봐야 종류를 안다).
    photoFailed: '사진을 불러오지 못했습니다',
    previewFailed: '첨부를 불러오지 못했습니다',
    previewRetry: '다시 불러오기',
    previewRetrying: '불러오는 중…',
    download: '내려받기',
    downloadLabel: (name) => `${name} 내려받기`,
    downloading: '불러오는 중…',
    downloadFailed: '첨부를 가져오지 못했습니다. 다시 시도하세요.',
    replay: '다시 받음',
    // 다시 보내기는 보관한 같은 바이트를 같은 client_id 로 다시 올린다 — 릴레이가 이미 받았으면 새 글을 만들지 않는다.
    resendTitle: (size) => (size ? `첨부 ${size}가 갔는지 확인하지 못했습니다.` : '첨부가 갔는지 확인하지 못했습니다.'),
    resendBody: '다시 보내도 두 번 가지 않습니다.',
    resend: '다시 보내기',
    me: '나',
  },

  halt: {
    title: '이 기기의 대화가 멈췄습니다',
    // 방 머리의 부제: 「멈춘 방」(운영자가 닫은 방은 closed.subtitle).
    subtitle: '멈춘 방',
    bannerBody: (reason, opts) => `${haltGuidance(reason, opts).what} 지난 글은 읽을 수 있습니다.`,
    // 「자세히」 안의 줄: 까닭 코드와 seq / 그 변경을 올린 기기와 시각 / 릴레이나 워커가 남긴 말. 운영자에게 그대로 보낼 값이라 번역하지 않는다.
    more: '자세히',
    codeLines: ({ reason, removed = false, seq = null, committer = '', at = '', detail = '' }) => [
      [removed ? 'removed_from_room' : reason || '—', seq != null ? `seq ${seq}` : null], [committer, at], [detail],
    ].map((line) => line.filter(Boolean).join(', ')).filter(Boolean),
  },

  join: {
    title: '참여 요청',
    field: '대화방 영문 이름',
    hint: '운영자가 알려 준 영문을 그대로 적으세요. 가족 대화방은 보통 family입니다.',
    // 요청하면 무엇이 가나요.
    more: '이 기기를 알아볼 공개 정보만 갑니다. 메시지나 비밀키는 보내지 않습니다. 운영자가 다른 기기에서 초대하면 대화가 시작됩니다.',
    button: '참여 요청',
    busy: '요청하는 중…',
    done: '참여를 요청했습니다. 운영자의 초대를 기다려 주세요.',
    failed: (reason) => `참여 요청에 실패했습니다: ${reason}`,
    invalid: '대화방 영문 이름이 맞지 않습니다. 영문 소문자나 숫자로 시작해, 소문자·숫자·하이픈으로 48자까지 적습니다.',
  },

  create: {
    title: '새 대화방',
    field: '대화방 영문 이름',
    hint: '영문 소문자, 숫자, 하이픈으로 48자까지 적습니다.',
    more: '만든 뒤 방에 들어가 다른 기기를 초대하세요. 다른 기기에는 초대한 뒤부터 보입니다.',
    button: '만들기',
    busy: '만드는 중…',
    done: '대화방을 만들었습니다. 방에 들어가 다른 기기를 초대하세요.',
    invalid: '대화방 영문 이름이 맞지 않습니다. 영문 소문자나 숫자로 시작해, 소문자·숫자·하이픈으로 48자까지 적습니다.',
  },

  invite: {
    title: (room) => `${room}, 멤버와 초대`,
    field: '초대할 기기 이름',
    // 방 키 패키지(참여 요청)가 없으면 그 기기가 앱을 열 때 올려 둔 로비 키로 초대한다(30일).
    hint: '상대 기기의 설정에 있는 기기 이름을 적으세요. 상대가 그 기기에서 한데를 최근에 열었어야 초대할 수 있습니다.',
    placeholder: '예: mom-iphone-1a2b3c',
    button: '초대',
    busy: '초대하는 중…',
    done: (device) => `${device} 기기를 초대했습니다. 상대 앱에서 목록을 새로고침하면 대화가 열립니다.`,
    self: '자기 자신은 초대할 수 없습니다.',
    invalid: '기기 이름이 맞지 않습니다. 영문·숫자·하이픈·밑줄로 64자까지 적습니다.',
    membersTitle: '멤버',
    membersEmpty: '아직 멤버가 없습니다.',
    // 멤버는 사람 단위, 기기는 그 사람 아래 줄 — 같은 사람의 PC·폰이 「두 명」으로 보이지 않게(2026-10-28 오너).
    deviceCount: (n) => `기기 ${n}대`,
    you: '나',
    remove: '내보내기',
    removeConfirm: (device) => `${device} 기기를 이 대화방에서 내보냅니다. 운영자가 이미 폐기한 기기만 내보낼 수 있습니다. 계속할까요?`,
    thisDevice: '이 기기',
  },

  settings: {
    title: '설정',
    deviceIdLabel: '기기 이름',
    actorLabel: '이름',
    fingerprintLabel: '이 기기의 지문',
    subjectLabel: '로그인 주체(sub)',
    originLabel: '서버',
    copyRegistration: '등록 정보 복사',
    openApprove: '새 기기 승인',
    openDevices: '내 기기',
    wipe: '이 기기 지우기',
    wipeHint: '이 기기의 암호화 상태(서명키)·대화 기록·기기 이름을 모두 지우고 새 기기가 됩니다.',
    // 화면 테마(theme.js, 디자인 1차): 밤이 기본·고정, 낮불은 e-ink·밝은 곳용, 「시스템 따라가기」만 OS 라이트 모드를 본다.
    theme: '화면',
    themeNight: '밤 (기본)',
    themeDay: '낮불 (e-ink·밝은 곳)',
    themeAuto: '시스템 따라가기',
  },

  // 「내 기기」 시트(#574 E5): 체인에 있는 내 subject 의 기기와 registrar(새 기기 승인 권한) 부여·해제.
  devices: {
    title: '내 기기',
    hint: '새 기기는 승인 담당 기기에서만 들일 수 있습니다. 담당을 정하지 않았으면 쓰고 있는 기기 어디서나 됩니다.',
    empty: '아직 등록된 기기가 없습니다.',
    unsupported: '이 서버는 기기 목록을 주지 않습니다(옛 서버이거나 접근 인증이 꺼져 있음).',
    // registrar 역할의 화면 이름. 쓰고 있는 기기에는 상태를 적지 않고, 폐기된 기기에만 「폐기됨」을 붙인다.
    registrar: '승인 담당',
    revoked: '폐기됨',
    grant: '승인 담당으로 지정',
    release: '승인 담당 해제',
    busy: '서명하는 중…',
    lastRegistrar: '하나뿐인 승인 담당이라 해제할 수 없습니다. 다른 기기를 먼저 지정하세요.',
    cannotSign: '이 기기에서는 승인 담당을 바꿀 수 없습니다. 승인 담당이 아니거나 폐기된 기기입니다.',
    done: (device, grant) => `${device} 기기를 승인 담당${grant ? '으로 지정했습니다' : '에서 해제했습니다'}.`,
    rejected: (detail) => `서버가 승인 담당 변경을 거절했습니다: ${detail}`,
  },

  // 새 기기 승인 카드·흐름(#574 E2 셀프서비스): 우편함의 후보 → 지문 비교 → 서명 → 릴레이가 체인에 올린다.
  candidates: {
    sectionTitle: '새 기기 승인',
    /** 「오너의 안드로이드. 17:11까지 승인할 수 있습니다.」 who = ownedDeviceLabel(deviceId). */
    cardBody: (who, until = null) => (until ? `${who}. ${until}까지 승인할 수 있습니다.` : `${who}. 지문이 같을 때만 승인하세요.`),
    fingerprintLabel: '그 기기의 지문',
    expires: (t) => `${t} 만료`,
    approve: '지문 맞춰 보기',
    ignore: '무시',
    busy: '승인하는 중…',
    mismatch: '서버가 전한 지문이 서명키와 맞지 않아 승인하지 않았습니다. 그 기기에서 다시 요청하게 하세요.',
    approved: (device) => `${device} 기기를 등록했습니다. 참여 중인 대화방에 자동으로 초대합니다.`,
    rejected: (detail) => `서버가 승인을 거절했습니다: ${detail}`,
    // 400 bad_candidate + limit(#1054): 정책 크기 한도. 앱에는 기기 폐기 화면이 없어 운영자에게 정리를 부탁한다.
    // iOS Strings.candidateLimit · Android Strings.candidateLimit 과 같은 문장.
    limit: (limit, max) => ({
      active_devices: `가족 전체 기기 수가 한도(최대 ${max}대)에 닿아 승인하지 못했습니다. 쓰지 않는 기기를 정리해 달라고 운영자에게 요청하세요.`,
      active_per_actor: `한 사람이 쓸 수 있는 기기 수(최대 ${max}대)가 다 차서 승인하지 못했습니다. 쓰지 않는 기기를 폐기해 달라고 운영자에게 요청하세요.`,
      device_records: `기기 기록 수가 한도(최대 ${max}건)에 닿아 승인하지 못했습니다. 운영자에게 알려 주세요.`,
    })[limit] ?? `서버의 기기 한도(${limit}, 최대 ${max})에 닿아 승인하지 못했습니다. 운영자에게 알려 주세요.`,
    stale: '그사이 다른 변경이 있어 다시 서명합니다…',
    signFailed: (detail) => `서명을 만들지 못했습니다: ${detail}`,
    siblingInvited: (device, room) => `${device} 기기를 「${room}」 대화방에 초대했습니다.`,
    siblingGaveUp: (device, rooms) => `${device} 기기를 ${rooms} 대화방에 초대하지 못했습니다(하루 동안 그 기기의 초대용 키가 없음). 그 기기에서 앱을 연 뒤 「초대」로 직접 초대하세요.`,
    siblingFailed: (device, room, reason) => `${device} 기기를 「${room}」 대화방에 초대하지 못했습니다: ${reason}`,
    siblingRescanned: (devices, rooms) => `내 다른 기기 ${devices}대를 대화방 ${rooms}개에 다시 넣었습니다.`,
    noteDismiss: '확인',
  },

  // 로컬 전용 방 「이 기기에서 지우기」(2026-10-28 오너 요청): 릴레이에 없는 방(참여 요청만·방금 만든 방)만 — 다른 기기 무관.
  forget: {
    button: '이 기기에서 지우기',
    title: '이 방을 이 기기에서 지우기',
    body: (name) => `「${name}」은 서버에 없는 이 기기만의 방입니다(참여 요청만 했거나 방금 만든 방). 이 기기의 방 상태·초안·기록을 지우고 목록에서 뺍니다. 다른 기기에는 영향이 없습니다.`,
    confirm: '지우기',
    done: (name) => `「${name}」을 이 기기에서 지웠습니다.`,
    hint: '서버가 멤버로 알고 있는 방은 여기서 지울 수 없습니다. 다음 동기화에 다시 열립니다.',
  },
  closeRoom: {
    button: '방 닫기',
    title: '이 방 닫기',
    body: (name) => `「${name}」을 닫습니다. 모든 기기에서 더는 이 방에 쓸 수 없고, 다시 열 수 없습니다. 지난 대화는 각 기기에 남은 만큼만 보입니다. 이 기기 목록에서는 바로 지웁니다.`,
    confirm: '닫기',
    hint: '내 기기만 있는 방만 닫을 수 있습니다. 에이전트나 가족이 있는 방은 운영자에게 요청하세요.',
    done: (name) => `「${name}」을 닫고 이 기기에서 지웠습니다.`,
    refused: (why) => `방을 닫지 못했습니다: ${why}`,
  },
  wipe: {
    title: '이 기기를 지울까요',
    warning: '되돌릴 수 없습니다. 이 기기의 대화 기록은 복구할 수 없습니다.\n• 지금 기기 이름은 다시 쓸 수 없습니다. 운영자가 옛 이름을 폐기하고 새 이름을 등록해야 합니다.\n• 모든 대화방에 다시 초대받아야 합니다.\n• 다른 기기의 기록은 그대로 남습니다.',
    confirm: '지우고 새로 시작',
    storesTitle: '한데 저장소를 지울까요',
    storesWarning: '이 브라우저에 남은 한데 저장소(신원·대화방·예전 기기 저장소)를 모두 지우고 새 기기 이름으로 시작합니다. 되돌릴 수 없습니다. 이 브라우저의 대화 기록은 복구할 수 없습니다.\n• 새 기기로 등록 승인을 받고 대화방에 다시 초대받아야 합니다.\n• 다른 기기의 기록은 그대로 남습니다.',
    done: '지웠습니다. 새 기기로 시작한 뒤 등록 정보를 운영자에게 다시 보내세요.',
    failed: (reason) => `지우지 못했습니다: ${reason}. 탭을 모두 닫은 뒤 다시 시도하세요.`,
  },

  // #1021: 등록 전 「이름 다시 입력」 확인 창. 「이 기기 지우기」와 달리 이름까지 지운다 — 체인에 오른 적 없는 기기만.
  rechoose: {
    title: '이름 다시 입력',
    warning: (actor) => `지금 이름(${actor})을 지우고 이름 입력 화면으로 돌아갑니다.\n• 이 기기는 아직 등록되지 않아 잃는 대화가 없습니다.\n• 기기 이름과 지문이 새로 만들어집니다. 운영자에게 등록 정보를 이미 보냈다면 새 등록 정보를 다시 보내세요.`,
    confirm: '지우고 이름 다시 입력',
    done: '지웠습니다. 이름 입력 화면으로 돌아갑니다.',
    unavailable: '지금은 이름을 다시 입력할 수 없습니다. 이 기기가 이미 등록됐거나 등록 여부를 확인하지 못했습니다. 잠시 뒤 다시 시도하세요.',
  },

  approve: {
    title: '새 기기 승인',
    intro: '새 기기의 등록 정보(JSON)를 붙여 넣고 지문을 그 기기 화면과 한 줄씩 맞춰 보세요. 같을 때만 승인합니다.',
    field: '새 기기의 등록 정보(JSON)',
    placeholder: '{ "device_id": "...", "signing_key": "..." }',
    show: '지문 보기',
    checking: '확인하는 중…',
    candidate: '승인할 기기',
    fingerprint: '그 기기의 지문',
    compare: '그 기기 화면의 지문과 한 자리씩 비교하세요.',
    accept: '이 지문이 맞습니다',
    reject: '거부',
    signing: '서명하는 중…',
    evidenceTitle: '승인 증거(운영자에게 전달)',
    evidenceHint: '아래 JSON을 운영자에게 보내면 운영자가 그 기기를 등록합니다. 비밀키는 들어 있지 않습니다.',
    rejected: '승인하지 않았습니다. 그 기기의 등록 정보를 다시 확인하세요.',
    // 릴레이 모드(#574): 붙여넣기 없이 우편함 후보를 비교·서명하고 릴레이가 바로 체인에 올린다.
    relayCompare: '새 기기 화면의 지문과 한 줄씩 맞춰 보세요. 같을 때만 승인합니다. 승인은 되돌릴 수 없습니다.',
    relayDone: (device) => `${device} 기기를 승인했습니다. 그 기기 화면이 곧 대화로 넘어갑니다.`,
  },

  // ⚙ 메뉴(오너 2026-12-17 정리): 행동 네 개만. 제목이 「설정」이면 안의 「설정」 항목과 겹쳐 「메뉴」.
  menu: {
    title: '메뉴',
    open: '설정',
    join: '🔑 참여 요청',
    create: '🔥 새 대화방',
    settings: '⚙ 설정',
    sync: '🔄 지금 동기화',
  },
  // 로비 초대(#380 P5-3, iOS와 동일): 운영자/봇이 로비 키로 보낸 새 대화방 Welcome.
  lobby: {
    inviteSectionTitle: '새 대화방 초대',
    inviteBody: (room) => `운영자가 「${room}」 대화방에 이 기기를 초대했습니다. 수락하면 대화에 들어갑니다.`,
    accept: '수락',
    ignore: '무시',
    acceptFailed: (reason) => `초대를 받아들이지 못했습니다: ${reason}`,
    joined: (room) => `새 대화방 「${room}」에 들어왔습니다.`,
    keysLabel: '로비 키',
    keys: (live) => (live === null || live === undefined ? '확인 전' : `${live}개`),
    hint: '로비 키는 이 기기의 공개 키 패키지입니다. 운영자가 steward 봇에게 지시하면 이 키로 새 대화방에 초대됩니다(오너 기기는 자동 가입, 가족 기기는 수락 1탭). 앱을 열 때마다 모자란 만큼 채웁니다.',
  },
  // AI 참여 동의(#544 E 선택지 3): 참여 뒤 명단에 에이전트가 있으면 방을 처음 열 때 — 동의 전에는 작성창 잠금. 문구는 패밀리챗 invite.aiConsent*·README 범위 안내.
  consent: {
    title: '이 방에는 AI 에이전트가 있습니다',
    // direct = 에이전트와 둘이 쓰는 개인방. 개인방에서는 부르지 않아도 답하므로 마지막 줄을 뺀다.
    body: (direct) => ['이 방의 대화를 읽을 수 있습니다.', '답하는 데 필요한 내용이 AI 제공업체에 전달될 수 있습니다.',
      ...(direct ? [] : ['부르지 않아도 읽을 수는 있습니다. 답은 이름을 불렀을 때 합니다.'])].join('\n'),
    agents: (names) => `AI 에이전트: ${names}`,
    label: '이해했으며 동의합니다',
    required: '위 안내에 체크해야 동의할 수 있습니다.',
    confirm: '동의하고 대화하기',
    later: '나중에',
    // 입력줄 자리의 안내: 제목은 title 과 같고, 이것은 그 아래 줄이다.
    gateBody: '안내를 읽고 동의하면 글을 쓸 수 있습니다. 읽기는 그대로 됩니다.',
    gateButton: '안내 보기',
    blocked: '안내를 읽고 먼저 동의해 주세요.',
    done: '동의를 이 기기에 기록했습니다. 「이 기기 지우기」로 함께 지워집니다.',
  },
  // 에이전트 선택지 탭 선택(#620, AGENT-CHOICES-V1.md §3): 보내는 글은 줄마다 `N. 라벨`(복수 선택 #624).
  // sendNumber·answered 는 오름차순 번호 목록을 받는다 — 하나면 「2번」, 여럿이면 「1, 3번」.
  choices: {
    region: '선택지',
    send: '보내기',
    sending: '보내는 중…',
    sendNumber: (numbers) => `${numbers.join(', ')}번 보내기`,
    recommended: '권장',
    row: (n, label, recommended) => `${n}번: ${label}${recommended ? ' (권장)' : ''}`,
    answered: (numbers, labels) => `✓ ${numbers.join(', ')}번 선택 — ${labels.join(' · ')}`,
    keysHint: '⌥1~9 체크 · ⌥Enter 보내기',   // 단축키 안내(#629 §3.1) — `(pointer: fine)` 일 때만 열린 카드 아래
    // 「내 차례」 가족(리디자인 4차 1b · #954 ④): 카드 머리 · 도크 · 직접 답변 카드 · 접힌 줄 꼬리말.
    turn: '내 차례',
    kindOne: '하나만 선택',
    kindMany: '여러 개 선택',
    alertKind: '알림 확인',
    chooseWho: (name) => `${name}${subjectParticle(name)} 선택을 기다립니다`,
    confirmWho: (name) => `${name}${subjectParticle(name)} 확인을 기다립니다`,
    sendIdle: '고른 뒤 보내기',
    askKind: '직접 답변',
    askWho: (name) => `${name}${subjectParticle(name)} 답을 기다립니다`,
    askHint: '입력창에 이 질문을 인용해 둡니다. 답은 평소처럼 씁니다.',
    askWrite: '답 쓰기',
    elsewhere: '다른 기기에서 보냄',
    // 「답변 안 함」(#1009, 규격 §9.2): 열린 카드·직접 답변 카드의 둘째 버튼 — `답변 안 함` 한 줄을 내 글로 보내 질문을 닫는다.
    dismiss: '답변 안 함',
    dismissLabel: '답하지 않고 이 질문 닫기',
    dismissed: '— 답변 안 함',
    // 도크 한 줄: 「하나만 선택 · 1. (권장) 웹부터 구현」(방향안 1b) — 개수는 카드에 있으니 뺀다.
    dockChoice: ({mode, number, label}) => `${mode === 'many' ? '여러 개 선택' : '하나만 선택'} · ${number}. ${label}`,
    dockJump: '질문으로 가기',
    // #1039(§10.1 · §10.6): 질문 관리번호(릴레이 seq) · 7일 넘게 열린 질문 표시(자동으로 닫지 않는다).
    qLabel: (seq) => `Q${seq}`,
    stale: '오래됨',
  },
  // 허락 카드(#1058, iOS Strings.approval* 와 같은 문구): 에이전트 봇의 `⚠️ 승인 필요 #n` 요청. 버튼은 「승인 n」/「거절 n」 글을 보낸다.
  approval: {
    region: '허락 요청',
    title: (name) => (name ? `${name}${subjectParticle(name)} 허락을 구합니다` : '허락을 구합니다'),
    number: (n) => `#${n}`,
    target: '대상',
    summary: '내용',
    impact: '영향',
    allow: '허락',
    deny: '거절',
    allowLabel: (n) => `허락, 「승인 ${n}」 보내기`,
    denyLabel: (n) => `거절, 「거절 ${n}」 보내기`,
    sending: '답을 보냈습니다 · 처리 기다리는 중',
    allowed: '허락했습니다',
    denied: '거절했습니다',
    closed: '더는 답할 수 없는 요청입니다',
  },
  // 🔔 알림(#521): 받은 초대와 그 처리 상태 — 오너 기기의 자동 참여가 실패해도 로그가 아니라 여기 남는다.
  notify: {
    title: '알림',
    button: (count) => (count > 0 ? `알림함, ${count}건` : '알림함'),
    empty: '새 알림이 없습니다. 받은 초대와 수락 상태, 새 기기 승인 요청이 여기 모입니다.',
    inviteNew: '새 대화방 초대',
    candidateNew: '새 기기 승인 요청',
    notes: '알림',
    inviteBusy: '수락하는 중…',
    inviteFailed: (tries, reason) => `자동 수락 실패 ${tries}회${reason ? ` — ${reason}` : ''}`,
    hint: '수락은 이 기기의 로비 키로 보낸 Welcome 을 읽어 대화방에 들어가는 일입니다. 실패해도 키는 지워지지 않으니 「다시 시도」할 수 있습니다.',
    retry: '다시 시도',
    copyLogs: '진단 기록 복사',
  },

  // 디자인 2차-A(2026-10-31) 온보딩 — iOS Strings+Onboarding 문구 그대로. 웹은 서버 선택·Google 로그인 단계가 없어 ② 이름 → ④ 이 기기 등록 두 칸.
  // 규칙(§A2): 설명은 1줄 + 「자세히」, 성공 표시는 글자로만, 숫자 카운트다운 없음, 기술값(403…)은 화면에서 뺀다.
  onboarding: {
    more: '자세히',
    less: '접기',
    back: '뒤로',
    steps: 2,
    stepNames: ['이름', '등록'],
    step: (step, total) => `${total}단계 중 ${step}단계`,
    /** 지문 행 보조기기 이름: 「3번, 1a2b 3c4d, 맞춤 표시 안 됨」 — ticked 가 null 이면 표시 없이. */
    fingerprintRowLabel: (number, value, ticked = null) => (ticked === null ? `${number}번, ${value}` : `${number}번, ${value}, 맞춤 표시 ${ticked ? '됨' : '안 됨'}`),
    declaration: '한데에는 회원가입이 없습니다. 가족 운영자가 등록해 줍니다.',
    // ② 이름
    actorTitle: '이 기기를 쓰는 분의 이름',
    actorLabel: '운영자가 정해 준 영문 이름',
    actorPlaceholder: '영문 이름',
    actorHint: '한 번 정하면 바꿀 수 없어요.',
    actorDetail: '이 이름은 기기를 구별하는 데 씁니다. 가족에게 보이는 이름은 설정에서 언제든 바꿀 수 있습니다. 영문 소문자로 시작해 소문자와 숫자로 2~16자까지 적습니다(예: mom, dad, jiyu). 잘못 넣었으면 등록되기 전까지는 다음 화면의 「이름 다시 입력」으로 고칠 수 있습니다. 등록된 뒤에는 바꿀 수 없습니다(「이 기기 지우기」를 해도 이름은 그대로입니다).',
    actorInvalid: '영문 소문자와 숫자 2~16자로 써 주세요',
    // ④ 이 기기 등록
    enrollTitle: '이 기기 등록',
    enrollLine: '이미 쓰는 내 기기나 운영자가 아래 여덟 줄을 맞춰 보고 승인합니다.',
    enrollWaitingOperator: '운영자 승인을 기다리는 중',
    enrollWaitingSibling: '다른 기기의 승인을 기다리는 중',
    enrollWaitingSiblingUntil: (t) => `다른 기기의 승인을 기다리는 중 · ${t}까지`,
    shareRegistration: '등록 정보 공유',
    operatorInfo: '운영자용 정보',
    kindlingTitle: '불을 피우는 중…',
    kindlingBody: '암호 키를 만들고 있어요',
  },
  // 새 기기 승인(2a) — 「대충 승인」을 막는 세 겹(§A1): 같은 1열·같은 번호, 행마다 눌러 표시, 전부 표시 전 「승인」 꺼짐.
  approve2: {
    title: '새 기기 승인',
    incoming: '새 기기가 들어오려고 합니다',
    times: (created, expires) => `${created}에 요청했고 ${expires}에 끝납니다.`,
    expiresOnly: (expires) => `${expires}에 끝납니다.`,
    compareTitle: '새 기기 화면과 한 줄씩 맞춰 보고, 같은 줄을 누르세요.',
    progress: (ticked, total) => `${ticked} / ${total}`,
    allMatched: '모두 맞췄습니다',
    warning: '한 줄이라도 다르면 승인하지 말고 운영자에게 알려 주세요.',
    approve: '승인',
    disabled: (total) => `${total}줄을 모두 맞춰 보세요`,
    disabledAccessibility: (total) => `${total}줄을 모두 맞춘 뒤 승인할 수 있습니다`,
    mismatch: '다릅니다',
    later: '나중에',
    approvedTitle: (device) => `${device} 기기를 승인했습니다`,
    approvedBody: '이 기기가 있는 대화방에 자동으로 초대합니다.',
    confirm: '확인',
    rejectedTitle: '승인하지 않았습니다',
    rejectedBody: (device) => `${device} 기기는 들어오지 못합니다. 운영자에게 지문이 달랐다고 알려 주세요.`,
    copyDiagnostics: '진단 기록 복사',
    signing: '서명하는 중…',
  },
  // 설정(2e, §A5): 순서 = 자주 → 드물게 → 위험. 웹에는 서버 바꾸기·로그아웃·버전이 없어 그 칸은 비운다.
  settings2: {
    server: '서버',
    screen: '화면',
    thisDevice: '이 기기',
    deviceManage: '기기 관리',
    account: '계정',
    danger: '위험 구역',
    about: '정보',
    themeChipNight: '밤',
    themeChipDay: '낮불',
    themeChipSun: '볕',
    themeChipOffice: 'office',
    themeChipAuto: '시스템',
    themeNightHint: '밤이 기본이에요. 시스템 다크/라이트를 따르지 않습니다.',
    themeDayHint: 'e-ink·강한 햇빛용. 종이 바탕에 먹 글자, 고대비에 움직임이 꺼집니다.',
    themeSunHint: '밝은 곳의 일반 화면. 부드러운 종이 색에 불 색은 밤과 같아요.',
    themeOfficeHint: '흰 바탕 · 파란 머리줄 · 회색 목록의 차분한 사무용 화면이에요.',
    themeAutoHint: '시스템이 라이트 모드면 볕, 아니면 밤으로 바뀝니다.',
    // 테마 고르기 카드(테마 리디자인 3단계) — 카드 한 줄 설명 · 표지 · 아래 안내.
    themeNightDesc: '기본. 오래 읽어도 편한 어두운 화면',
    themeDayDesc: 'e-ink·강한 햇빛. 고대비, 움직임 없음',
    themeSunDesc: '밝은 곳의 일반 화면. 부드러운 종이 색',
    themeOfficeDesc: '사무실 PC. 평평한 업무 화면',
    themeAutoDesc: 'OS가 라이트면 볕, 아니면 밤',
    themeOfficeBadge: '웹 전용',
    themeCurrent: '사용 중',
    themeCardsHint: '고르면 바로 바뀌고 이 브라우저에만 저장됩니다. 방향키로 옮기고 Space로 고릅니다.',
    rescanTitle: '빠진 방 다시 찾기',
    rescanLabel: '내 다른 기기가 빠진 대화방에 자동으로 다시 초대',
    rescanHint: '앱을 열 때, 최소 6시간 간격으로 확인합니다. 일부러 내보낸 방은 건너뜁니다.',
    copy: '복사',
    copied: '복사했습니다',
    operatorInfo: '운영자용 정보',
    relay: '서버',
    policyRevision: '정책 revision',
    lobbyHint: '로비 키는 이 기기의 공개 키 묶음입니다. 앱을 열 때마다 채웁니다.',
    wipeDangerBody: '이 기기의 키와 대화가 모두 지워집니다. 되돌릴 수 없습니다.',
    // #1077: 「이름」 칸 — 앱 안에서 바꾸는 내 이름(nickname v1, 가족 모두에게 보임).
    myName: '이름',
    nicknameLabel: '가족에게 보이는 이름',
    nicknameEdit: '이름 바꾸기',
    nicknameHint: '가족 모두에게 이 이름으로 보입니다.',
    nicknameUnsupported: '이 서버는 아직 이름 바꾸기를 지원하지 않습니다.',
    // #1077 v1.1: 「내 에이전트」 칸 — 내가 주인인 에이전트(릴레이 owners)의 이름 바꾸기.
    myBots: '내 에이전트',
    myBotsHint: '내가 주인인 에이전트입니다. 가족 모두에게 이 이름으로 보입니다.',
  },
  // #1077 이름 바꾸기 시트. 규칙은 nicknames.js nicknameProblem(릴레이와 같은 규칙).
  nickname: {
    title: '이름 바꾸기',
    field: '가족에게 보이는 이름',
    hint: '1~20자. 한글, 영문, 이모지를 쓸 수 있습니다. 영문 이름과 기기 이름은 바뀌지 않습니다.',
    placeholder: '예: 엄마🍎',
    save: '저장',
    busy: '저장하는 중…',
    reset: '기본 이름으로',
    resetBusy: '되돌리는 중…',
    saved: (name) => `이름을 바꿨습니다: ${name}`,
    resetDone: (name) => `기본 이름으로 되돌렸습니다: ${name}`,
    problem: {
      empty: '이름을 입력하세요.',
      space: '앞뒤 공백은 쓸 수 없습니다.',
      long: '이름은 20자까지 쓸 수 있습니다.',
      char: '쓸 수 없는 문자(제어 문자·글자 방향 바꿈·보이지 않는 문자)가 들어 있습니다.',
      invisible: '보이는 글자가 하나는 있어야 합니다.',
    },
    taken: (name) => `「${name}」은(는) 다른 참여자의 이름입니다. 헷갈리지 않게 다른 이름을 골라 주세요.`,
    unsupported: '이 서버는 아직 이름 바꾸기를 지원하지 않습니다. 운영자에게 서버 업데이트를 요청하세요.',
    network: '서버에 연결하지 못했습니다. 잠시 뒤 다시 시도해 주세요.',
    invalid: (detail) => `서버가 이 이름을 받지 않았습니다${detail ? `: ${detail}` : ''}.`,
    rejected: (detail) => `서버가 이름을 저장하지 않았습니다${detail ? `: ${detail}` : ''}.`,
    // #1077 v1.1: 내 에이전트 이름 바꾸기(주인만). 같은 시트를 에이전트 문구로 연다.
    botTitle: (name) => `「${name}」 이름 바꾸기`,
    botHint: '1~20자. 한글, 영문, 이모지를 쓸 수 있습니다. 가족 모두에게 이 이름으로 보이고, 에이전트의 영문 이름은 바뀌지 않습니다.',
    botPlaceholder: '예: 등애🎭',
    botSaved: (name) => `에이전트 이름을 바꿨습니다: ${name}`,
    notOwner: '이 에이전트의 주인만 이름을 바꿀 수 있습니다.',
  },
  // 알림함(2e)과 목록 위의 카드: 기본 / 수락하는 중(점 3) / 실패(위험 테두리 + 사람 말 1줄). 오른쪽 위 「기록 복사」. 카드의 머리말 줄은 없앴다(2026-12-22).
  notify2: {
    copyLogsShort: '기록 복사',
    copied: '복사했습니다',
    empty: '새 알림이 없어요',
    emptyBody: '받은 초대와 새 기기 승인이 여기 모입니다.',
    hint: '수락이 안 되면 「기록 복사」로 운영자에게 보내 주세요. 비밀값은 들어가지 않습니다.',
    inviteTitle: (room) => `「${room}」에 초대받았습니다`,
    inviteBody: '운영자가 이 기기를 초대했습니다.',
    inviteFailedTitle: (room) => `「${room}」에 들어가지 못했습니다`,
    inviteAutoFailed: (tries) => `자동 수락이 ${countWord(tries)} 안 됐습니다. 다시 해도 괜찮습니다.`,
    accepting: '수락하는 중…',
  },
  // 닫힌 방(2f, §A6): 입력창 자리를 안내 상자로 교체. 대화방 상태(2d, §A4) 배너.
  closed: {
    title: '운영자가 이 대화방을 닫았습니다',
    body: '지난 글은 읽을 수 있습니다. 다시 열려면 운영자에게 말해 주세요.',
    subtitle: '닫힌 방',
    // 웹에는 보내기 대기열이 없다(끊긴 동안 보낸 글은 바로 「보내지 못함」이 된다) — 앱처럼 「이어서 보냅니다」라고 쓰지 않는다.
    offlineTitle: '연결이 끊겼습니다.',
    offlineBody: '연결되면 새 글을 이어서 받습니다.',
  },
  // 대화 목록 빈 상태(2c, §A3): 점선 고리에 내 자리 하나. 받은 초대가 있으면 목록 위의 초대 카드를 가리킨다.
  empty: {
    roomsHint: '운영자가 초대하면 여기에 자리가 생겨요.',
    invitesAbove: '위의 초대를 수락하면 여기에 자리가 생겨요.',
  },

  errors: {
    generic: '문제가 생겼습니다. 잠시 후 다시 시도하세요.',
  },

  // 핵심 모듈(relay.js / room.js / app.js)이 쓰는 문구 — 코디네이터 지정.
  relay: {
    networkFailed: '연결하지 못했습니다. 페이지를 새로고침하고(필요하면 Cloudflare Access 로그인) 다시 시도해 주세요.',
    unauthorized: '로그인이 필요합니다(401). 페이지를 새로고침해 Cloudflare Access 로그인을 다시 해 주세요.',
  },
  room: {
    waitingOperator: '운영자 등록 대기 중 (403 device_subject_mismatch)',
    noRoomYet: '대화방이 아직 없습니다. 첫 기기가 「새 대화방」으로 만들고 초대해야 합니다.',
    notJoined: '아직 이 대화방에 참여하지 않았습니다. 초대를 기다려 주세요.',
    welcomeSkipped: (seq) => `열 수 없는 Welcome(seq ${seq}) 은 건너뛴다 — 재초대 전의 것이면 뒤에 새 Welcome 이 온다`,
    pendingCommit: '내 변경이 아직 반영되지 않았습니다. 동기화 뒤 다시 시도해 주세요.',
    alreadyInRoom: '이 기기는 이미 대화방(그룹)에 있습니다.',
    created: '대화방을 만들었습니다. 방에 들어가 다른 기기를 초대하세요.',
    keyPackagePublished: '참여를 요청했습니다. 운영자의 초대를 기다려 주세요.',
    noKeyPackage: (device) => `${device} 기기를 아직 초대할 수 없습니다. 그 기기에서 한데를 한 번 열거나 「참여 요청」을 한 뒤 다시 초대하세요.`,
    inviteDone: (device) => `${device} 기기를 초대했습니다. 반영되면 그 기기에 대화가 열립니다.`,
    removeDone: (device) => `${device} 기기를 내보냈습니다.`,
    notMember: (device, members) => `${device} 기기는 현재 멤버가 아닙니다 (멤버: ${members || '—'})`,
    removeSelf: '자기 자신은 내보낼 수 없습니다. 다른 기기에서 내보내거나 「이 기기 지우기」를 쓰세요.',
    commitRaced: '대화방이 먼저 바뀌어 반영하지 못했습니다. 동기화 뒤 다시 시도해 주세요.',
    commitRefused: (reason) => `변경이 거절되었습니다: ${reason}`,
    sendFailed: (reason) => `보내지 못했습니다(${reason}). 동기화 뒤 다시 시도해 주세요.`,
    // #813 1단계: 릴레이가 이 기기보다 뒤에 있다(복원) — 방 위 안내, 403 not_a_member 로 못 보낸 글의 안내.
    // #1006: 어긋난 방에서 409 cas_mismatch 가 재시도 뒤에도 난 글의 안내에도 쓴다.
    relayDiverged: '이 방은 서버와 어긋났습니다. 운영자에게 알려 주세요.',
    // #980: 한 방의 동기화가 멈췄다 — 방 위 안내와 앱 기록 줄(멈춘 동안 10분마다).
    syncStalled: '이 방의 동기화가 멈춰 새 글을 받지 못하고 있습니다. 알림의 「진단 기록 복사」로 운영자에게 보내 주세요.',
    stallLog: (reason, seq, count, minutes) => reason === 'sync_hung'
      ? `동기화 멈춤: 응답 없음(${seq === null ? '릴레이 응답 대기' : `seq ${seq} 처리 중`}) — ${minutes}분째`
      : `동기화 멈춤: seq ${seq} 해독이 ${count}회 연속 실패 — ${minutes}분째, 이 방은 여기서 더 나아가지 못합니다`,
    stallCleared: (seq, count) => `동기화 다시 진행(seq ${seq}, ${count}회 멈춘 뒤)`,
    // #978 계측(PR0): 밀린 글을 따라잡는 sync 의 건수·소요 시간 — 앱 기록 한 줄, 숫자만(본문·ID·seq·기기 이름 없음).
    // #978 계측 2: 워커가 시간을 실어 보내면 세 구간 합을 「워커 줄서기 · 워커 실행 · 그 밖(전달·페이지 쪽)」으로 나누고, 탭 숨김 상태를 붙인다.
    syncMetrics: ({events, decrypted, skipped, ms, decryptMs, historyMs, ackMs, worker = null, tab = ''}) =>
      `동기화 계측: 받은 ${events}건 · 복호화 ${decrypted} · 건너뜀 ${skipped} · 처리 ${Math.round(ms)}ms(복호화 ${Math.round(decryptMs)} · 보관 ${Math.round(historyMs)} · ack ${Math.round(ackMs)})` +
      (worker ? ` · 워커 줄서기 ${Math.round(worker.queueMs)} · 워커 실행 ${Math.round(worker.runMs)} · 그 밖 ${Math.round(worker.otherMs)}` : '') +
      (tab ? ` · ${tab}` : ''),
    // sync 시작·끝의 탭 숨김 상태(true = 숨김). 둘 다 알 때만 적는다 — document 가 없거나 모르는 상태면 ''.
    tabState: (start, end) => {
      if (typeof start !== 'boolean' || typeof end !== 'boolean') return '';
      const word = h => (h ? '숨김' : '보임');
      return start === end ? `탭 ${word(start)}` : `탭 ${word(start)}→${word(end)}`;
    },
    epochChanged: '암호화 키가 바뀌어 다시 암호화합니다.',
    haltRefused: (seq, committer, reason) => `seq ${seq} ${committer}의 변경을 거부했습니다: ${reason}`,
    haltRemoved: (seq, committer) => `seq ${seq} ${committer}이(가) 이 기기를 대화방에서 내보냈습니다`,
    haltBody: '이 기기는 그 변경을 적용하지 않았고 더 읽지 않습니다. 운영자에게 알리고 재초대/재등록을 기다려 주세요.',
    removedBody: '더 읽지 않습니다. 다시 들어오려면 「이 기기 지우기」 → 새 기기로 시작 → 운영자 등록 → 신뢰 기기의 재초대가 필요합니다.',
    historyRestored: (n, seq) => `[이 브라우저에 봉인 보관된 최근 ${n}건(seq ${seq}까지) — 릴레이는 평문을 보관하지 않습니다. 이 기기에서만 보이고 「이 기기 지우기」로 함께 지워집니다]`,
    historyNone: (seq) => `[seq ${seq}까지의 이전 대화는 이 브라우저에 보관 기록이 없어 다시 표시되지 않습니다. 새로 도착하는 메시지만 아래에 쌓입니다]`,
    historyGap: (from, to) => `서버가 seq ${from}~${to}를 이미 지웠습니다. 다시 초대받아야 할 수 있습니다.`,
    resumed: (members, seq) => `참여 상태 복구 — 멤버 ${members}, 릴레이 커서 ${seq}부터 이어 읽습니다`,
    decryptFailed: (seq, device) => `해독 실패(seq ${seq}, ${device}) — 건너뛰지 않고 다음 동기화에서 다시 시도합니다`,
    fileV2Failed: (seq) => `첨부(seq ${seq})를 열 수 없음 — 다시 누르면 다시 받습니다:`,
    fileV2Invalid: (seq, device) => `첨부 정보가 올바르지 않아 열 수 없음(seq ${seq}, ${device})`,
    attachmentUnknown: '첨부가 갔는지 확인하지 못했습니다. 「다시 보내기」를 눌러도 두 번 가지 않습니다.',
    attachmentSent: (seq, size) => `첨부를 보냈습니다(seq ${seq}, ${size.toLocaleString()}바이트)`,
    freshStore: (next) => `저장소가 비어 있어 새 기기(새 지문)로 시작합니다. 한 번 쓴 기기 이름은 다시 쓸 수 없어 새 이름(${next})으로 바꿉니다. 운영자 등록과 재초대가 다시 필요합니다.`,
    wipeDone: (next) => `이 기기의 저장소를 지웠습니다. 다음에는 새 기기 이름(${next})으로 시작합니다. 운영자 등록과 재초대가 다시 필요합니다.`,
    candidateMissing: (key) => `등록 JSON에 ${key}가 없습니다`,
    candidateKeyInvalid: 'signing_key는 64자리 hex여야 합니다',
    approvalSigned: '승인 서명을 만들었습니다. 아래 증거를 운영자에게 전달하세요(-add-device -input).',
  },
  app: {
    starting: '불을 피우는 중…',
    deriving: '저장된 대화를 여는 중입니다. 처음에는 몇 초 걸릴 수 있습니다.',
    identityUnlock: by => `신원 열기: ${by === 'cache' ? '빠른 길(저장된 키)' : by === 'fresh' ? '새 금고' : '비밀번호 계산(scrypt)'}`,
    // #1060: 브라우저가 옛 워커 스크립트를 캐시에서 띄웠을 때(페이지와 워커 판이 다름) — 앱 기록 한 줄과 진단 요약 한 줄.
    workerBuildMismatch: (running, expected) =>
      `워커 판이 이 페이지와 다릅니다(실행 중 ${running ?? '표시 없음(옛 워커)'} · 이 페이지 ${expected}) — 강력 새로고침(Ctrl+Shift+R, Mac은 Cmd+Shift+R)이 필요할 수 있습니다`,
    workerBuildLine: (running, expected) =>
      `worker: build=${running === undefined ? '-' : running ?? 'none'} expected=${expected}${running !== undefined && running !== expected ? ' MISMATCH' : ''}`,
    fatalTitle: '앱을 시작할 수 없습니다',
    storageUnavailable: (detail) => `이 기기에 저장된 대화를 열지 못했습니다. 다시 시도해도 안 되면 아래 기록을 운영자에게 보내 주세요.\n\n원인: ${detail}`,
    workerUnavailable: '이 브라우저에서 암호화 워커를 시작하지 못했습니다(Web Worker · WebAssembly · IndexedDB 필요). PC 크롬에서 열어 주세요.',
    // #868: init_multi 가 legacy_open·legacy_unlock·legacy_export 단계에서 거부 — 브라우저 기능이 아니라 예전 기기 저장소 문제.
    legacyStoreUnavailable: '이 브라우저에 남은 예전 기기 저장소를 열 수 없습니다. 아래 「한데 저장소 지우고 새로 시작」을 누르면 새 기기 이름으로 시작합니다. 이 브라우저의 예전 대화 기록은 지워집니다.',
    subjectUnknown: '<운영자가 CF Access sub로 채움>',
    copied: '복사했습니다',
    copyFailed: '복사하지 못했습니다. 직접 선택해 복사해 주세요.',
  },
};

/** 표의 모든 잎이 비어 있지 않은가(테스트용). */
export function allStringsFilled(node = strings) {
  if (typeof node === 'string') return node.length > 0;
  if (typeof node === 'function') return true;
  return Object.values(node).every(allStringsFilled);
}
