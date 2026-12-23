// status-v1 (family-messenger#560, archive/native-mls/STATUS-V1.md §3) — 에이전트 작업 상태 말풍선.
//
// 봇은 매트릭스의 「⏳ Working — 10s | Bash: …」 한 줄을 `client_id = status-<uuid>` 인 application 메시지로
// 5초마다 새로 보낸다(한데에는 메시지 편집이 없다). 앱은 그 메시지를 **저장하지 않고** 보낸이별 임시 말풍선
// 하나로만 보인다: 새 status 가 오면 본문만 바뀌고, 그 보낸이의 다음 일반 메시지(답·첨부)가 오면 사라지며,
// 마지막 status 가 5분 넘게 갱신되지 않으면 사라진다. 안 읽음·방 목록 미리보기·첨부함·「내 마지막 말」 바에는
// 들어가지 않는다 — 타임라인 entries 밖(이 맵)에만 있으므로.
//
// 순수 함수(DOM·시계 전역 없음) — node --test 로 검증한다.

/** 바깥 client_id 모양(봇·릴레이·iOS 와 같은 규칙): `status-` + uuid v4 소문자 36자. 접두만 맞으면 일반 글. */
export const isStatusClient = id => /^status-[a-f0-9-]{36}$/.test(id ?? '');

/** 마지막 status 이후 이 시간 동안 새 status 도 답도 없으면 말풍선을 지운다(턴이 답 없이 끝난 경우의 안전망). */
export const STATUS_TTL_MS = 5 * 60 * 1000;

/**
 * 글 시각(epoch ms) — 공유 벡터 `messageTime`(family-messenger#1110): 릴레이 기록 시각 `created_at`(Unix **초**)이 양의 정수면 그것,
 * 아니면(없음 · 0 · 음수) `receivedAtMs`(이 기기가 받은 순간). iOS `RoomSyncEngine.messageTime` · Android `MessageSchema.messageTimeMs` 와 같다.
 * 타임라인 글의 `ts`(agent-choices §9.5 · §10 시작 시점 판정)와 status 만료 기준이 이 값을 쓴다.
 * @param {unknown} createdAt 릴레이 `created_at`
 * @param {number} receivedAtMs
 * @returns {number}
 */
export const messageTimeMs = (createdAt, receivedAtMs) =>
  Number.isSafeInteger(createdAt) && createdAt > 0 ? createdAt * 1000 : receivedAtMs;

/** 한 줄 상한 — 브리지는 8 KiB 까지 보낼 수 있지만 말풍선은 한 줄짜리다. */
const MAX_TEXT = 500;

/** 보낸이별 상태 맵 + 보낸이별 마지막 일반 메시지 seq(늦게 도착한 옛 status 가 답 뒤에 다시 뜨지 않게). */
export function createStatusBoard() {
  return {bySender: new Map(), lastSeq: new Map()};
}

/**
 * status 메시지 하나를 반영한다. 같은 보낸이의 일반 메시지보다 앞선(seq 가 작은) status 는 무시한다 —
 * 한 번의 동기화에 답과 그 앞의 status 가 같이 와도 순서와 상관없이 답이 이긴다.
 * @returns {boolean} 화면이 바뀌는지
 */
export function applyStatus(board, {sender, text, seq, ts}, now = Date.now()) {
  if (!sender || typeof text !== 'string') return false;
  const line = text.trim().slice(0, MAX_TEXT);
  if (!line) return false;
  const after = board.lastSeq.get(sender);
  if (Number.isSafeInteger(after) && Number.isSafeInteger(seq) && seq < after) return false;
  const prev = board.bySender.get(sender);
  if (prev && Number.isSafeInteger(prev.seq) && Number.isSafeInteger(seq) && seq < prev.seq) return false;
  // 만료 기준 시각: 릴레이 created_at 이 있으면 그것(밀린 이력을 한꺼번에 받아도 옛 status 는 바로 만료),
  // 단 이 기기 시계보다 미래로는 두지 않는다(시계가 뒤처진 기기에서 말풍선이 오래 남지 않게).
  const at = Number.isFinite(ts) ? Math.min(ts, now) : now;
  board.bySender.set(sender, {sender, text: line, seq: Number.isSafeInteger(seq) ? seq : null, at});
  return !prev || prev.text !== line;
}

/**
 * 같은 보낸이의 일반 메시지(글·첨부·해독 불가)가 왔다 — 그보다 앞선 status 를 지운다.
 * 이력 복원(seq 순서가 아닐 수 있음)에서도 쓰므로 seq 가 더 큰 status 는 남긴다.
 * @returns {boolean} 화면이 바뀌는지
 */
export function clearStatusOnMessage(board, sender, seq) {
  if (!sender) return false;
  if (Number.isSafeInteger(seq)) board.lastSeq.set(sender, Math.max(seq, board.lastSeq.get(sender) ?? 0));
  const cur = board.bySender.get(sender);
  if (!cur) return false;
  if (Number.isSafeInteger(seq) && Number.isSafeInteger(cur.seq) && cur.seq > seq) return false;
  board.bySender.delete(sender);
  return true;
}

/** 지금 보일 말풍선들(만료된 것은 맵에서도 지운다) — 오래된 것부터, 타임라인 맨 아래에 이 순서로 붙인다. */
export function visibleStatuses(board, now = Date.now()) {
  for (const [sender, s] of board.bySender) if (now - s.at > STATUS_TTL_MS) board.bySender.delete(sender);
  return [...board.bySender.values()].sort((a, b) => (a.seq ?? 0) - (b.seq ?? 0));
}

/**
 * 방 목록 상태 열(리디자인 4차 1a · #954 조각 ⑤): status 글 → 「작업 중」·「대기 중」 + 미리보기에 둘 내용.
 *   `⏳ Working — 10s | Bash: ls`            → {kind: 'working', detail: 'Bash: ls'}
 *   `⏳ Working — 10s` · `⏳ Waiting for progress — 30s` → {kind: 'working', detail: ''}(진행 대기도 턴은 도는 중)
 *   `⏳ Waiting for results · PR #963 CI` · `⏳ 대기 중 · PR #870 CI` → {kind: 'waiting', detail: 'PR #963 CI'}
 *   `⏳ Running detached · job-a …` · `⏳ Running in background · task …` → {kind: 'waiting', detail: 'job-a …'}
 * 턴이 끝난 뒤의 대기 글은 대기 한 건당 한 줄이고, 방금 끝난 대기의 결과 줄(`✅ CI green → continuing · …`)이 앞에 올 수 있다
 * (ccc-node external_wait_status). 그래서 줄 단위로 본다(#996): 턴 줄(`Working`·`Waiting for progress`)이 하나라도 있으면
 * working, 없고 대기 줄이 있으면 waiting(내용은 그 첫 대기 줄), 그 밖의 모르는 모양은 working(내용 없음) — 원문은 타임라인에 있다.
 * 빈 글·문자열 아님 → null.
 * @param {unknown} text
 * @returns {null | {kind: 'working' | 'waiting', detail: string}}
 */
export function activityOf(text) {
  if (typeof text !== 'string') return null;
  const fold = (s) => s.replace(/^[\s⏳]+/u, '').replace(/[ \t\r\n]+/g, ' ').trim();
  const line = fold(text);
  if (!line) return null;
  const lines = text.split(/\r?\n/).map(fold).filter(Boolean);
  if (!lines.some((l) => TURN_LINE.test(l))) {
    const wait = lines.find((l) => WAIT_LINE.test(l));
    if (wait) { const i = wait.indexOf(' · '); return {kind: 'waiting', detail: i < 0 ? '' : wait.slice(i + 3).trim()}; }
  }
  const bar = line.lastIndexOf(' | ');
  return {kind: 'working', detail: bar < 0 ? '' : line.slice(bar + 3).trim()};
}
/** 턴이 도는 중인 줄(브리지 heartbeat) · 턴이 끝나고 결과를 기다리는 줄(브리지 external-wait status, #996). */
const TURN_LINE = /^(Working|Waiting for progress)/i;
const WAIT_LINE = /^(Waiting for results|대기 중|Running detached|Running in background)/i;
export function activityLineOf(text) {
  const a = activityOf(text);
  if (!a) return null;
  return a.kind === 'working' && !a.detail ? {kind: 'thinking', detail: ''} : a;
}

/**
 * 에이전트의 글 뒤 이만큼 「작업 중」이 다시 오지 않으면 말을 다 한 것으로 본다(#1233). 일하는 중간에 보낸 글은 그 보낸이의 status 를 지우고,
 * 봇은 곧바로(잰 값: 95% 2.2초, 99% 10초) 다시 보낸다. 마지막 글 뒤에는 오지 않는다.
 */
export const FIRE_SETTLE_MS = 10_000;

/**
 * 둘레 표지의 가운데 불(#1233, 오너 2026-12-23): 답변 필요이거나, 새 글이고 상대가 말을 다 했을 때 켠다. 사람의 글은 보내면 끝난 말이다.
 * 이 기기 시계가 글 시각보다 10초 넘게 늦으면 잴 수 없으므로 기다리지 않는다. iOS · Android `RoomBoard` 와 같은 판정(공유 벡터 `room-fire`).
 * @param {{status: string, agent?: boolean, waiting?: boolean, at?: number|null}} room 상태 한 칸 · 마지막 글이 에이전트의 글인가 · 「대기 중」 줄이 보이는가 · 그 글의 시각(ms)
 * @returns {number|null} 0 = 켠다 · 양수 = 그만큼(ms) 뒤에 켠다 · null = 켜지 않는다
 */
export function fireWait({status, agent = false, waiting = false, at = null}, now = Date.now()) {
  if (status === 'answer') return 0;
  if (status !== 'unread') return null;
  if (!agent || waiting || !Number.isFinite(at)) return 0;
  const wait = at + FIRE_SETTLE_MS - now;
  return wait > 2 * FIRE_SETTLE_MS ? 0 : Math.max(0, wait);
}

/**
 * 밀린 status 건너뛰기(#978 A): 한 번에 받은 이벤트 페이지에서 **복호화하지 않아도 되는** status 의 seq 를 고른다.
 * 주말처럼 오래 닫혀 있던 기기는 에이전트가 5초마다 보낸 status(턴당 최대 720건)를 한꺼번에 받는데, 화면에는
 * 보낸이별 가장 새 status 하나만, 그것도 5분 안의 것만 보인다(위 applyStatus·STATUS_TTL_MS). 나머지를 하나씩
 * 복호화·봉인 저장하는 비용이 월요일 따라잡기의 큰 몫이었다.
 *
 * 건너뛰는 status(바깥 client_id 만 본다 — 본문은 열지 않는다):
 *   - 같은 페이지에 **같은 기기의 더 뒤 application 이벤트**가 있다(새 status 나 답이 어차피 이긴다), 또는
 *   - 릴레이 `created_at` 이 `now - ttlMs` 보다 오래됐다(받아 봐야 applyStatus 가 곧바로 만료시킨다).
 * 그래도 MLS 를 지킨다: OpenMLS 0.9 기본 sender ratchet 은 보낸이·epoch 별로 마지막으로 복호화한 세대에서
 * 1000 세대(`maximum_forward_distance`)보다 멀리 건너뛰면 다음 글을 풀지 못한다(`TooDistantInTheFuture`).
 * 그래서 기기별 「연속으로 건너뛴 수」(`runs`, 호출자가 페이지를 넘어 보관)가 `maxRun` 에 닿으면 그 status 는
 * 건너뛰지 않는다(복호화해 ratchet head 를 당긴다). 기본 500 = 한도의 절반.
 *
 * 순수 함수: 입력을 바꾸지 않고 새 runs 를 돌려준다. 이 기기 자신의 이벤트·Welcome·commit·일반 글은 건드리지 않는다.
 * 일반 application(답·첨부 등)을 복호화하면 그 기기의 run 은 0 으로 돌아간다.
 * @param {Array<{seq: number, device: string, kind: string, client_id?: string, created_at?: number}>} events 페이지(seq 오름차순)
 * @param {{self: string, nowMs: number, runs?: Record<string, number>, ttlMs?: number, maxRun?: number}} opts
 * @returns {{skip: Set<number>, runs: Record<string, number>}}
 */
export function staleStatusSeqs(events, {self, nowMs, runs = {}, ttlMs = STATUS_TTL_MS, maxRun = 500}) {
  const next = {...runs};
  const skip = new Set();
  if (!Array.isArray(events)) return {skip, runs: next};
  // 기기별 마지막 application 이벤트의 seq — 그보다 앞선 status 는 같은 페이지 안에서 이미 밀려났다.
  const lastApp = new Map();
  for (const ev of events) {
    if (ev?.kind === 'application' && Number.isSafeInteger(ev.seq)) lastApp.set(ev.device, Math.max(ev.seq, lastApp.get(ev.device) ?? 0));
  }
  for (const ev of events) {
    if (ev?.kind !== 'application' || ev.device === self || !Number.isSafeInteger(ev.seq)) continue;
    const run = next[ev.device] ?? 0;
    if (!isStatusClient(ev.client_id)) { next[ev.device] = 0; continue; }   // 일반 글은 복호화된다 → head 전진
    const superseded = lastApp.get(ev.device) > ev.seq;
    const expired = Number.isSafeInteger(ev.created_at) && ev.created_at > 0 && ev.created_at * 1000 < nowMs - ttlMs;
    if ((superseded || expired) && run < maxRun) { skip.add(ev.seq); next[ev.device] = run + 1; }
    else next[ev.device] = 0;   // 이 status 는 복호화된다
  }
  return {skip, runs: next};
}
