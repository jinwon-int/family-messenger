// 사람 닉네임 — nickname v1(#1077). 앱 안에서 내 닉네임을 바꾸고, 가족 모두의 닉네임을 릴레이에서 받아 이름 표시에 쓴다.
// 계약(릴레이 server/nickname.go, server/DEVICES-V4.md 「사람 닉네임은 actor 단위」):
//   GET /v2/nicknames?device= → {nicknames: {actor: 닉네임}, updated_at}
//   PUT /v2/me/nickname {device, nickname} → 200 {actor, nickname, updated_at} ("" = 지움) · 400 bad_nickname · 404 = 옛 릴레이
// 클라이언트 규칙: (1) 목록을 불러올 때(최소 60초 간격) GET → 받은 표를 통째로 채택하고 이 브라우저에 저장(오프라인 시작용)
// (2) 내가 바꾸면 PUT 응답으로 바로 반영 (3) 사람에게만 쓴다 — 에이전트·알림 봇 이름은 strings.js 고정 표(strings.personName)
// (4) 404 → 이 세션은 기본 표만, 네트워크 오류 → 다음 주기에 다시.
// v1.1(봇 닉네임은 봇 주인이 — 릴레이 server/actor_owners.go): GET 에 `owners: {봇 actor: 주인 actor}` 가 붙으면 그 봇들의 이름은
// 주인이 정한 릴레이 값(strings.botName), 주인은 `PUT /v2/actors/{actor}/nickname {device, nickname}` 으로 바꾼다(403 not_owner =
// 주인 아님, 404 = 옛 릴레이). `owners` 가 없으면(v1 릴레이) 봇 이름은 고정 표 그대로.
// 문자 규칙은 릴레이 nicknameProblem 과 같다(바뀌면 둘을 함께 고친다). 아래 함수는 순수하고, createNicknameSync 는 전송·저장·시계를
// 주입받는다(tests/nicknames.test.mjs).
import {agentNames, peopleNames, serviceNames} from './strings.js';

/** 닉네임 최대 길이(코드포인트) — 릴레이 maxNicknameRunes. */
export const NICKNAME_MAX = 20;
/** GET 최소 간격 — 목록 새로고침·탭 복귀마다 묻지 않는다(room-order 와 같은 60초). */
export const NICKNAME_PULL_INTERVAL_MS = 60_000;
/** 이 브라우저에 둔 마지막 닉네임 표(릴레이 전체 공통이라 기기별 키가 아니다). */
export const NICKNAMES_KEY = 'hande:nicknames';
/** 이 브라우저에 둔 마지막 봇 주인 표(v1.1, 릴레이 `owners`) — 오프라인 시작에도 주인이 정한 봇 이름으로 그린다. */
export const NICKNAME_OWNERS_KEY = 'hande:nickname-owners';
/** actor 형식(릴레이 validIdentifier) — 이 밖의 키는 받은 표에서 버린다. */
const RELAY_IDENTIFIER = /^[A-Za-z0-9_-]{1,64}$/;

// 금지 문자(코드포인트 구간): C0/C1 제어, bidi 제어(FILE-V2 저장 이름 규칙과 같은 집합), 줄·문단 구분자, 보이지 않는 문자
// (zero width space · word joiner · BOM). ZWJ·ZWNJ·변형 선택자는 이모지에 필요해 허용한다.
const FORBIDDEN = [
  [0x00, 0x1f], [0x7f, 0x9f], [0x061c, 0x061c], [0x200b, 0x200b], [0x200e, 0x200f],
  [0x2028, 0x2029], [0x202a, 0x202e], [0x2060, 0x2060], [0x2066, 0x2069], [0xfeff, 0xfeff],
];
const VISIBLE = /[\p{L}\p{N}\p{S}\p{P}]/u;

/** 이 코드포인트를 닉네임에 쓸 수 없는가. */
export function nicknameCharForbidden(codePoint) {
  return FORBIDDEN.some(([lo, hi]) => codePoint >= lo && codePoint <= hi);
}

/**
 * 닉네임 검사(릴레이 nicknameProblem 과 같은 규칙). 맞으면 null, 아니면 이유 토큰:
 * 'empty' · 'space'(앞뒤 공백) · 'long'(20자 초과) · 'char'(금지 문자) · 'invisible'(보이는 글자 없음).
 * 입력칸 값은 normalizeNickname 으로 먼저 앞뒤 공백을 걷는다.
 * @param {unknown} name
 * @returns {null|'empty'|'space'|'long'|'char'|'invisible'}
 */
export function nicknameProblem(name) {
  if (typeof name !== 'string' || name === '') return 'empty';
  if (name.trim() !== name) return 'space';
  const chars = [...name];
  if (chars.some((c) => nicknameCharForbidden(c.codePointAt(0)))) return 'char';
  if (chars.length > NICKNAME_MAX) return 'long';
  if (!VISIBLE.test(name)) return 'invisible';
  return null;
}

/** 입력칸 값 → 보낼 닉네임(앞뒤 공백 제거). */
export function normalizeNickname(input) {
  return String(input ?? '').trim();
}

/** {actor: actor} 표 거르기 — 양쪽이 actor 형식인 항목만, 자기 소유는 버린다. 객체가 아니면 null. */
export function parseOwners(raw) {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const owners = {};
  for (const [actor, owner] of Object.entries(raw)) {
    if (RELAY_IDENTIFIER.test(actor) && typeof owner === 'string' && RELAY_IDENTIFIER.test(owner) && owner !== actor) owners[actor] = owner;
  }
  return owners;
}

/**
 * 릴레이 응답 본문 → {nicknames, updatedAt, owners}. 형식이 아니면 null. actor 형식이 아니거나 규칙에 맞지 않는 값은 버린다
 * (릴레이가 이미 거른 값이지만, 화면에 그릴 문자열이라 한 번 더 막는다). owners 는 v1.1 릴레이만 준다 — 없으면 null.
 * @param {unknown} body
 * @returns {{nicknames: Record<string, string>, updatedAt: number, owners: Record<string, string>|null}|null}
 */
export function parseNicknames(body) {
  if (!body || typeof body !== 'object' || !body.nicknames || typeof body.nicknames !== 'object' || Array.isArray(body.nicknames)) return null;
  const nicknames = {};
  for (const [actor, name] of Object.entries(body.nicknames)) {
    if (RELAY_IDENTIFIER.test(actor) && nicknameProblem(name) === null) nicknames[actor] = name;
  }
  return {nicknames, updatedAt: Number.isSafeInteger(body.updated_at) ? body.updated_at : 0, owners: parseOwners(body.owners)};
}

/** 이 브라우저에 저장된 마지막 닉네임 표. 없거나 깨졌으면 {}. */
export function readNicknames(storage) {
  try {
    const raw = storage?.getItem(NICKNAMES_KEY);
    if (!raw) return {};
    return parseNicknames({nicknames: JSON.parse(raw)})?.nicknames ?? {};
  } catch (_) { return {}; }
}

/** 닉네임 표를 이 브라우저에 저장한다(저장소가 막혀도 조용히 넘어간다 — 다음 GET 이 다시 채운다). */
export function writeNicknames(storage, nicknames) {
  try { storage?.setItem(NICKNAMES_KEY, JSON.stringify(nicknames ?? {})); } catch (_) { /* 사파리 사생활 보호 모드 등 */ }
}

/** 이 브라우저에 저장된 마지막 봇 주인 표. 없거나 깨졌으면 {}. */
export function readNicknameOwners(storage) {
  try {
    const raw = storage?.getItem(NICKNAME_OWNERS_KEY);
    return raw ? parseOwners(JSON.parse(raw)) ?? {} : {};
  } catch (_) { return {}; }
}

/** 봇 주인 표를 이 브라우저에 저장한다. */
export function writeNicknameOwners(storage, owners) {
  try { storage?.setItem(NICKNAME_OWNERS_KEY, JSON.stringify(owners ?? {})); } catch (_) { /* 저장소 막힘 */ }
}

/** 주인 표에서 owner 가 주인인 봇 actor 목록(정렬). */
export function ownedBots(owners, owner) {
  if (!owner) return [];
  return Object.entries(owners ?? {}).filter(([, o]) => o === owner).map(([actor]) => actor).sort();
}

/** 비교용 모양: NFC · 소문자 · 변형 선택자 제거(「진군✳️」와 「진군✳」을 같은 이름으로 본다). */
function nameShape(name) {
  return String(name ?? '').normalize('NFC').toLowerCase().replace(/[\uFE0E\uFE0F]/g, '');
}

/**
 * 다른 참여자와 겹치는 이름인가 — 에이전트·알림 봇·다른 사람(기본 표 또는 지금 닉네임) 이름과 같으면 그 이름, 아니면 null.
 * 자기 자신(selfActor — 사람이면 나, 봇 이름을 바꿀 때는 그 봇)의 기본 이름·닉네임은 겹침이 아니다. 클라이언트에서만 막는다(사칭
 * 방지 — 릴레이는 이름을 모른다).
 * @param {string} name
 * @param {string} selfActor
 * @param {Record<string, string>} nicknames 지금 닉네임 표
 */
export function nameTakenBy(name, selfActor, nicknames = {}) {
  const shape = nameShape(name);
  const others = [
    ...Object.entries(agentNames).filter(([actor]) => actor !== selfActor).map(([, n]) => n),
    ...Object.entries(serviceNames).filter(([actor]) => actor !== selfActor).map(([, n]) => n),
    ...Object.entries(peopleNames).filter(([actor]) => actor !== selfActor).map(([, n]) => n),
    ...Object.entries(nicknames).filter(([actor]) => actor !== selfActor).map(([, n]) => n),
  ];
  return others.find((other) => nameShape(other) === shape) ?? null;
}

const sameTable = (a, b) => {
  const ka = Object.keys(a), kb = Object.keys(b);
  return ka.length === kb.length && ka.every((k) => b[k] === a[k]);
};

/**
 * 닉네임 동기화. 네트워크는 transport 로만 하고 화면을 막지 않는다. GET 과 PUT 은 한 줄로 이어 실행한다 — 늦게 온 GET 이
 * 방금 바꾼 내 닉네임을 덮지 않게.
 *
 * @param {object} deps
 * @param {{get: () => Promise<{status: number, body: any}>, put: (nickname: string) => Promise<{status: number, body: any}>,
 *   putOwned?: (actor: string, nickname: string) => Promise<{status: number, body: any}>}} deps.transport
 *   네트워크 실패는 throw(relay.api 와 같다). 그 밖의 HTTP 상태는 {status, body}. putOwned = v1.1 봇 주인 저장.
 * @param {() => Record<string, string>} deps.getLocal  지금 표
 * @param {(nicknames: Record<string, string>) => void} deps.setLocal  새 표 채택(저장 + 이름 표시 반영)
 * @param {() => Record<string, string>} [deps.getOwners]  지금 봇 주인 표(v1.1)
 * @param {(owners: Record<string, string>) => void} [deps.setOwners]  새 봇 주인 표 채택 — owners 없는 응답(v1 릴레이)은 {}
 * @param {() => void} [deps.onChange]  표가 바뀌었을 때(다시 그리기)
 * @param {(line: string) => void} [deps.log]
 * @param {() => number} [deps.now]
 * @param {number} [deps.intervalMs]
 */
export function createNicknameSync({transport, getLocal, setLocal, getOwners = () => ({}), setOwners = () => {}, onChange = () => {}, log = () => {}, now = Date.now, intervalMs = NICKNAME_PULL_INTERVAL_MS}) {
  const state = {disabled: false, lastPullAt: 0};
  let chain = Promise.resolve();
  const run = (fn) => { const p = chain.then(fn, fn); chain = p.catch(() => {}); return p; };

  function adopt(next, owners = null) {
    const nickSame = sameTable(next, getLocal());
    const ownersSame = owners === null || sameTable(owners, getOwners());
    if (nickSame && ownersSame) return 'same';
    if (!nickSame) setLocal(next);
    if (!ownersSame) setOwners(owners);
    onChange();
    return 'adopted';
  }
  function disable(where) {
    if (!state.disabled) log(`닉네임: 릴레이에 nickname 없음(${where} 404) — 이 세션은 기본 이름만`);
    state.disabled = true;
    return 'disabled';
  }
  async function pullNow() {
    let r;
    try { r = await transport.get(); } catch (error) {
      log(`닉네임 조회 실패(다음 주기에 다시): ${error?.message ?? error}`);
      return 'error';
    }
    if (r.status === 404) return disable('GET');
    const parsed = r.status === 200 ? parseNicknames(r.body) : null;
    if (!parsed) { log(`닉네임 조회 거절: ${r.status} ${r.body?.error ?? ''}`.trim()); return 'error'; }
    return adopt(parsed.nicknames, parsed.owners ?? {});
  }
  async function saveNow(nickname) {
    let r;
    try { r = await transport.put(nickname); } catch (error) {
      return {ok: false, reason: 'network', detail: error?.message ?? String(error)};
    }
    if (r.status === 404) { disable('PUT'); return {ok: false, reason: 'unsupported'}; }
    if (r.status === 400 && r.body?.error === 'bad_nickname') return {ok: false, reason: 'invalid', detail: r.body?.detail ?? ''};
    const actor = r.body?.actor;
    if (r.status !== 200 || typeof actor !== 'string' || !RELAY_IDENTIFIER.test(actor)) {
      return {ok: false, reason: 'rejected', detail: `${r.status} ${r.body?.error ?? ''}`.trim()};
    }
    const next = {...getLocal()};
    if (nickname === '') delete next[actor]; else next[actor] = nickname;
    adopt(next);
    log(nickname === '' ? '닉네임: 기본 이름으로 되돌림' : '닉네임 저장');
    return {ok: true, actor, nickname};
  }
  async function saveOwnedNow(target, nickname) {
    if (typeof transport.putOwned !== 'function') return {ok: false, reason: 'unsupported'};
    let r;
    try { r = await transport.putOwned(target, nickname); } catch (error) {
      return {ok: false, reason: 'network', detail: error?.message ?? String(error)};
    }
    // 404 = 주인 경로가 없는 릴레이(v1 또는 -actor-owners 없음) — 사람 닉네임 동기화는 그대로 둔다.
    if (r.status === 404) return {ok: false, reason: 'unsupported'};
    if (r.status === 403 && r.body?.error === 'not_owner') return {ok: false, reason: 'not-owner', detail: r.body?.detail ?? ''};
    if (r.status === 400 && r.body?.error === 'bad_nickname') return {ok: false, reason: 'invalid', detail: r.body?.detail ?? ''};
    if (r.status !== 200 || r.body?.actor !== target) {
      return {ok: false, reason: 'rejected', detail: `${r.status} ${r.body?.error ?? ''}`.trim()};
    }
    const next = {...getLocal()};
    if (nickname === '') delete next[target]; else next[target] = nickname;
    adopt(next);
    log(nickname === '' ? `봇 이름: ${target} 기본 이름으로 되돌림` : `봇 이름 저장: ${target}`);
    return {ok: true, actor: target, nickname};
  }

  return {
    /**
     * 목록을 불러올 때(시작·탭 복귀·새로고침). 최소 intervalMs 간격 — 그 안이면 'skipped'.
     * @param {{force?: boolean}} [opts]
     * @returns {Promise<'skipped'|'disabled'|'adopted'|'same'|'error'>}
     */
    pull({force = false} = {}) {
      if (state.disabled) return Promise.resolve('disabled');
      const t = now();
      if (!force && state.lastPullAt && t - state.lastPullAt < intervalMs) return Promise.resolve('skipped');
      state.lastPullAt = t;
      return run(pullNow);
    },
    /**
     * 내 닉네임 저장(""=기본 이름으로). 규칙 검사는 부르는 쪽이 먼저 한다(nicknameProblem·nameTakenBy).
     * @param {string} nickname
     * @returns {Promise<{ok: true, actor: string, nickname: string}|{ok: false, reason: 'network'|'unsupported'|'invalid'|'rejected', detail?: string}>}
     */
    save(nickname) { return run(() => saveNow(nickname)); },
    /**
     * v1.1: 내가 주인인 봇의 이름 저장(""=기본 이름으로). 규칙·겹침 검사는 부르는 쪽이 먼저(nameTakenBy 의 selfActor = 그 봇).
     * @param {string} actor 봇 actor
     * @param {string} nickname
     * @returns {Promise<{ok: true, actor: string, nickname: string}|{ok: false, reason: 'network'|'unsupported'|'not-owner'|'invalid'|'rejected', detail?: string}>}
     */
    saveOwned(actor, nickname) { return run(() => saveOwnedNow(actor, nickname)); },
    /** 릴레이가 닉네임을 모르는가(404 를 본 뒤). */
    get disabled() { return state.disabled; },
  };
}
