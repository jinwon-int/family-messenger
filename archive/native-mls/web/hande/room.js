// One room on this device: the relay-app.js flow (#243 2-a) as a session object the
// hande screens drive. The processing order is the one the bot (session.rs
// poll_room) and iOS (RoomSyncEngine) follow:
//   own commit echo → merge_pending (+ targeted Welcome) · Welcome before joining →
//   join · foreign commit → stage_commit → policy check ①~④ → merge_staged /
//   discard_staged + ⛔ halt (#261) · application → decrypt → sealed history (#370).
// Reads never move the relay cursor; an explicit ?ack= after everything up to seq is
// durably processed. Trust comes from the facade (AAD binding, pinned keys) and the
// relay (policy chain, JWT ↔ device subject); this module moves bytes and keeps the
// durable page state (#296: per room + device + database).
// #431 stage 4: the worker runs in multi-store mode (one worker `device`, room-scoped
// messages); this session owns one room store derived from the identity store (or the
// lobby store when the room's Welcome was built from a lobby key package).
import {parseStageReport, checkCommit, outerForCommit, resolveUncertainPending} from './commit-policy.js';
import {attachmentOutbox, isAttachment} from './relay-attachments.js';
import {isFileV2, parseDescriptor, decryptFile, safeFileName} from './file-v2.js';
import {fileV2Outbox, sendsFileV2} from './file-v2-outbox.js';
import {isStatusClient, staleStatusSeqs, messageTimeMs} from './status-v1.js';
import {createSkipLogSummary} from './skip-log.js';
import {strings} from './strings.js';
import {actorOf, DEVICE} from './identity.js';

export const WORKER = 'device';

const utf8 = new TextEncoder(), decoder = new TextDecoder();
export const b64 = bytes => {
  const view = new Uint8Array(bytes);
  let binary = '';
  for (let at = 0; at < view.length; at += 8192) binary += String.fromCharCode.apply(null, view.subarray(at, at + 8192));
  return btoa(binary);
};
export const unb64 = s => Uint8Array.from(atob(s), c => c.charCodeAt(0));
export const hex = bytes => Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('');
const genId = () => Date.now().toString(36) + '-' + Math.random().toString(36).slice(2, 10);
// A worker refusal names what refused it (durable worker `detail`, session-store.js
// rejectionDetail: a fixed reason string, error names, file:line frames — no values).
// Re-checked here so only that shape is ever shown; anything else is dropped.
const REASON = /^[A-Za-z ]{1,40}$/, NAME = /^[A-Za-z]{1,40}$/, AT = /^[A-Za-z0-9_.-]{1,64}\.m?js:\d{1,6}$/;
function rejectionPart(d) {
  if (!d || typeof d !== 'object' || typeof d.reason !== 'string' || !REASON.test(d.reason)) return '';
  let text = d.reason;
  if (typeof d.name === 'string' && NAME.test(d.name)) text += `/${d.name}`;
  if (typeof d.storage === 'string' && NAME.test(d.storage)) text += ` storage=${d.storage}`;
  if (Array.isArray(d.where)) { const at = d.where.filter(w => typeof w === 'string' && AT.test(w)).slice(0, 4); if (at.length) text += ` @ ${at.join(' < ')}`; }
  return text;
}
export function describeRejection(value) {
  const d = value?.detail, outer = rejectionPart(d);
  if (!outer) return '';
  const inner = rejectionPart(d.inner);
  return ` (${outer}${inner ? ` ⇐ ${inner}` : ''})`;
}
export const refused = (method, value) => new Error(`${method} 거부${describeRejection(value)}`);
/** One facade operation on a room store (ledger item acked unless transient / deferred). */
export async function op(worker, room, method, bytes = [], sequence = 0, {deferAck = false, onAckError = () => {}} = {}) {
  const id = genId();
  const value = await worker.call(WORKER, 'operation', {room, id, method, bytes: Array.from(bytes), sequence, fault: ''});
  if (!value.ok) throw refused(method, value);
  const result = value.result;
  const ack = async () => { try { const a = await worker.call(WORKER, 'ack', {room, ids: [id]}); if (!a.ok) onAckError(refused('ack', a)); } catch (error) { onAckError(error); } };
  if (!result.transient) { if (deferAck) result.ack = ack; else await ack(); }
  result.ack ??= async () => {};
  return result;
}
const two = n => String(n).padStart(2, '0');
export const clock = (seconds = false, d = new Date()) => `${two(d.getHours())}:${two(d.getMinutes())}` + (seconds ? `:${two(d.getSeconds())}` : '');

// Framed member list (u32 count, then u32 len ‖ identity ‖ 32-byte key).
export function parseMembers(framed) {
  const bytes = new Uint8Array(framed), view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const count = view.getUint32(0, true);
  let at = 4; const out = [];
  for (let i = 0; i < count; i++) {
    const n = view.getUint32(at, true); at += 4;
    out.push(decoder.decode(bytes.subarray(at, at + n))); at += n + 32;
  }
  return out;
}
// Same framing, keeping the 32-byte signature key: `remove_pending` addresses a
// member by that key (#289), never by the display identity alone.
export function parseMemberKeys(framed) {
  const bytes = new Uint8Array(framed), view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const count = view.getUint32(0, true);
  let at = 4; const out = new Map();
  for (let i = 0; i < count; i++) {
    const n = view.getUint32(at, true); at += 4;
    const id = decoder.decode(bytes.subarray(at, at + n)); at += n;
    out.set(id, bytes.slice(at, at + 32)); at += 32;
  }
  return out;
}
const membersWire = devices => devices.slice().sort().map(device => ({device, actor: actorOf(device)}));
// owner-web-1a2b3c → owner-web-1a2b3c-2 → …-3 (inside the relay identifier grammar).
export function nextDeviceId(dev) {
  const m = /^(.*)-(\d+)$/.exec(dev);
  const next = m ? `${m[1]}-${Number(m[2]) + 1}` : `${dev}-2`;
  return next.length <= 64 ? next : next.slice(0, 64);
}

/**
 * @param {object} deps
 * @param {string} deps.room  relay room id
 * @param {string} deps.device  this device id (actor = part before the first '-')
 * @param {string} deps.database  durable worker database name
 * @param {{spawn, call, stop}} deps.worker  worker bridge; the worker name is `room:<room>`
 * @param {{api, roomPath, describe}} deps.relay
 * @param {Storage} deps.storage  localStorage (page state, attachment outbox)
 * @param {object} deps.on  callbacks: change(), message(entry), log(text), notice(text, tone), synced(), offline(bool)
 *   status({sender, text, seq, ts}) — status-v1 (#560) live agent line, transient (never history)
 * @param {object} [deps.policy]  commit policy functions (injectable for tests)
 * @param {() => number} [deps.now]  clock for the typing throttle (injectable for tests)
 * @param {() => number} [deps.tick]  ms clock for the sync timing line (#978 PR0; performance.now in the browser, injectable for tests)
 * @param {{note: Function, flush: Function}} [deps.skipLog]  #1064 shared 「지난 상태줄 … 넘김」 summary (skip-log.js); default: one per session
 * log(text) lines carry no time — the receiver (app.js logLine) stamps them (#1064).
 */
/** 입력중이 보일 때 그 방을 다시 보는 간격 — 릴레이 typing TTL(6 s, server policy TypingTTLSeconds) + 1 s. */
export const TYPING_RECHECK_MS = 7000;

// #980: 한 방의 동기화가 조용히 멈추지 않게. 같은 seq 에서 복호화가 연속 STALL_SHOW_AFTER 번 실패하거나, sync 하나가
// SYNC_HUNG_MS 동안 이벤트를 하나도 처리하지 못하면 「멈춤」(S.stall)으로 보고 방 화면에 알린다(app.js notice). 멈춘 동안에는
// 앱 기록에 STALL_LOG_MS 마다 한 줄씩 다시 남긴다 — 오래 열어 둔 탭에서도 기록에서 밀려나지 않게. 저장하지 않는다.
export const STALL_SHOW_AFTER = 3;
export const STALL_LOG_MS = 10 * 60 * 1000;
export const SYNC_HUNG_MS = 2 * 60 * 1000;

// #978 계측(PR0): sync 한 번이 이벤트를 SYNC_METRICS_MIN_EVENTS 건 이상 받았거나 처리에 SYNC_METRICS_MIN_MS 이상 걸렸으면 앱 기록에
// 건수와 소요 시간 한 줄을 남긴다(strings.room.syncMetrics) — 묶음 처리(B)가 필요한지, 어디가 큰지 보려는 것이다. 숫자만 싣는다:
// 본문·ID·seq·기기 이름은 싣지 않는다. 처리 순서·저장·ack 는 바꾸지 않는다. 평소의 한두 건짜리 sync 는 줄을 남기지 않는다.
export const SYNC_METRICS_MIN_EVENTS = 20;
export const SYNC_METRICS_MIN_MS = 1000;
// #978 계측 2: 위 구간 시간은 워커 호출 왕복이라 기다린 시간이 섞인다(12-14 실측: 1건 sync 가 1~3초, 따라잡기 때 건당 5 ms).
// 워커가 답장에 싣는 queue_ms·run_ms 를 구간 안에서만 더해 「워커 줄서기 · 워커 실행 · 그 밖(전달·페이지 쪽)」으로 나누고,
// sync 시작·끝의 탭 숨김 상태를 함께 적는다. 옛 워커(값 없음)나 document 가 없는 곳에서는 그 부분을 빼고 예전 줄 그대로다.
const visibility = () => { const v = globalThis.document?.visibilityState; return v === 'hidden' ? true : v === 'visible' ? false : null; };

export function createRoomSession({room, device, database, worker, relay, storage, on, policy = {parseStageReport, checkCommit, outerForCommit, resolveUncertainPending}, pollMs = 4000, setInterval: setI = globalThis.setInterval, clearInterval: clearI = globalThis.clearInterval, setTimeout: setT = globalThis.setTimeout, clearTimeout: clearT = globalThis.clearTimeout, now = Date.now,
  tick = () => globalThis.performance?.now?.() ?? Date.now(), hidden = visibility, skipLog: sharedSkipLog = null}) {
  let typingTimer = null;   // #760 후속: 입력중 재확인 타이머(scheduleTypingRecheck)
    const S = {started: false, joined: false, pending: false,
    // #562: other devices the relay reports as typing (last GET /events `typing`, never this device). Not persisted.
    typing: [],
    // #571 B: the relay's actor-wide read position (last GET /events `read_seq` — the highest seq any of my devices
    // reported as shown; old relays send no key → 0). Not persisted; app.js merges it into this device's readSeq.
    readSeq: 0,
    // Per-room notification setting (server/mute.go): the relay's actor-wide `muted` from the last GET /events.
    // null = not known yet or an old relay without the key (the UI hides the toggle). Not persisted.
    muted: null,
    // #295 F4: epoch an invite/remove commit was built on when its POST outcome is unknown (else null).
    pendingUncertain: null,
    expectedRoster: null, pendingWelcome: null, relaySeq: 0, epoch: 0, wcursor: 0, roster: [], timer: null, busy: false,
    // #261: a refused commit halts this device (durable, operator decides); retriedSeq remembers one merge retry per relay seq.
    halted: null, retriedSeq: 0, failedSeq: 0, transferring: false,
    // #766 B: 이 방을 연 뒤 sync 시도가 한 번이라도 끝났다(성공·실패 무관 — 예전에 activate 가 끝난 시점). 저장분으로 먼저
    // 그린 방은 그 전까지 보내기·초대·제거·키 게시를 받지 않는다(requireOpen). 저장하지 않는다.
    live: false,
    // #813 1단계: 이 기기 그룹의 MLS epoch(워커 결과 `epoch`, 그룹 없음 = null)와 「릴레이와 어긋남」 판정
    // {reason: 'epoch_regressed'|'not_a_member', relay_epoch, local_epoch} 또는 null. 알리기만 한다. 저장하지 않는다(다음 sync 가 다시 판정).
    mlsEpoch: null, diverged: null,
    // #978 A: 기기별 「복호화하지 않고 연속으로 건너뛴 status 수」(status-v1.js staleStatusSeqs). relaySeq 와 함께 저장한다 —
    // 새로고침을 넘어 이어 세야 MLS 앞으로 건너뛰기 한도(1000 세대) 아래를 지킨다.
    statusRuns: {},
    // #980: {reason: 'decrypt_failed'|'sync_hung', seq, since(ms), count, loggedAt(ms), shown} 또는 null. 저장하지 않는다.
    // busySince·progressAt: 지금 도는 sync 의 시작 시각과 마지막으로 이벤트 하나를 처리한 시각(ms) — 멈춤 판정용.
    // workingSeq: 지금 처리 중인 이벤트 seq(아직 GET 응답 전이면 null) — 응답 없음이 릴레이 대기인지 이벤트 처리인지 가른다.
    stall: null, busySince: 0, progressAt: 0, workingSeq: null,
    waiting403: false, syncedAt: null, fingerprint: '', publicKey: '', revision: 0, historyOn: false};
  let attachments = null;
  let fileV2s = null;   // file-v2 송신 보관함(#499 3단계) — SEND_FILE_V2 또는 시험용 덮어쓰기일 때만 새 파일을 보낸다
  const stateKey = () => `hande:room:${room}:${device}:${database}`;
  // #1064: 시각은 받는 쪽(app.js logLine)이 붙인다 — 여기서도 붙이면 방에서 온 줄만 「14:38:14 14:38:14 …」처럼 두 번 찍혔다.
  // device.js 와 같은 약속이다.
  const log = (...parts) => on.log?.(parts.join(' '));
  // #1064: 「지난 상태줄 … 넘김」은 1분에 한 줄로 묶는다(skip-log.js). app.js 는 모든 방이 같이 쓰는 것 하나를 넘긴다.
  const skipLog = sharedSkipLog ?? createSkipLogSummary({log: line => log(line), now});
  const notify = (text, tone = 'info') => on.notice?.(text, tone);
  const changed = () => on.change?.();

  function save() {
    storage.setItem(stateKey(), JSON.stringify({joined: S.joined, pending: S.pending, expectedRoster: S.expectedRoster,
      pendingWelcome: S.pendingWelcome, pendingUncertain: S.pendingUncertain ?? null,
      relaySeq: S.relaySeq, epoch: S.epoch, roster: S.roster, halted: S.halted, statusRuns: S.statusRuns}));
  }
  function load() {
    try { const v = JSON.parse(storage.getItem(stateKey()) || 'null'); if (v) Object.assign(S, v); } catch (_) { /* ignore */ }
  }
  function resetState() {
    Object.assign(S, {joined: false, pending: false, pendingUncertain: null, relaySeq: 0, roster: [], expectedRoster: null, pendingWelcome: null, halted: null, epoch: 0, typing: [], readSeq: 0, muted: null, mlsEpoch: null, diverged: null, statusRuns: {}, stall: null});
  }

  // ---- worker (multi-store: every message carries this room) ----
  // #978 계측 2: 이 방이 roomOp·callWorker 로 받은 답장의 queue_ms·run_ms 합. sync 는 구간 앞뒤 차이만 쓴다.
  const workerTime = {queue: 0, run: 0, replies: 0};
  const timedWorker = {call: async (...args) => {
    const value = await worker.call(...args);
    const q = value?.queue_ms, r = value?.run_ms;
    if (Number.isFinite(q) && Number.isFinite(r) && q >= 0 && r >= 0) { workerTime.queue += q; workerTime.run += r; workerTime.replies++; }
    return value;
  }};
  async function callWorker(method, argument) {
    const value = await timedWorker.call(WORKER, method, {room, ...argument});
    if (!value.ok) throw refused(method, value);
    return value.result;
  }
  async function roomOp(method, bytes = [], sequence = 0, {deferAck = false} = {}) {
    // A transient operation (stage_commit, #261) has no ledger item to ack. A decrypt
    // (#370) acks only after its row is in the local history.
    const result = await op(timedWorker, room, method, bytes, sequence, {deferAck, onAckError: error => log('ledger ack 실패:', error.message)});
    S.wcursor = result.cursor;
    if (typeof result.epoch === 'string') S.mlsEpoch = /^\d{1,15}$/.test(result.epoch) ? Number(result.epoch) : null;
    return result;
  }
  let historyWarned = false;
  async function remember(row) {
    if (!S.historyOn) return;
    try { await callWorker('history_put', row); }
    catch (error) { if (!historyWarned) { historyWarned = true; log('대화 보관 실패 — 이 메시지는 새로고침 뒤 다시 보이지 않는다:', error.message); } }
  }
  async function restoreHistory() {
    if (!S.historyOn) return 0;
    let rows;
    try { rows = await callWorker('history_list', {limit: 500}); }
    catch (error) { log('보관된 대화를 읽지 못했다:', error.message); return 0; }
    for (const r of rows) {
      // #943: the relay's posting time when the row carries it — a backlog fetched at once shares one
      // received_at, which put a 01:00 alert at 09:47. Rows stored before #943 fall back to received_at.
      const ts = Number.isSafeInteger(r.posted_at) ? r.posted_at : Number.isSafeInteger(r.received_at) ? r.received_at : null;
      if (r.kind === 'attachment') emitAttachment(r.sender, r.size, r.seq, ts, async () => new Uint8Array((await callWorker('history_get', {seq: r.seq})).bytes));
      else if (r.kind === 'file-v2') {
        const d = descriptorOf(r.text);
        if (d) emitFileV2(r.sender, d, r.seq, ts);
        else emitUndecryptable({seq: r.seq, device: r.sender, created_at: Number.isSafeInteger(ts) ? Math.floor(ts / 1000) : undefined});
      } else emitText(r.sender, r.client, r.text, r.seq, ts, false);
    }
    return rows.length;
  }
  // local(#837): 이 기기 화면이 「보내는 중」 말풍선에 붙인 ID — 내 send 가 확정한 글에만 실려 그 말풍선과 맞춘다(와이어에는 없다).
  function emitText(sender, client, text, seq, ts, replay, local = null) {
    const m = {kind: 'text', seq, sender, client: client ?? '', text, ts, replay: !!replay};
    if (local) m.local = local;
    on.message?.(m);
  }
  // dims(#647): file-v2 설명자 w/h 힌트 {w, h} — 화면이 사진을 디코드하기 전에 말풍선 자리를 최종 크기로 잡는다. 없으면 null.
  function emitAttachment(sender, size, seq, ts, loadBytes, fileName = null, dims = null) {
    on.message?.({kind: 'attachment', seq, sender, client: '', text: '', size, ts, load: loadBytes, fileName, dims});
  }
  // ---- file-v2 (#499, FILE-V2.md): the MLS message carries only the descriptor ----
  function descriptorOf(text) {
    try { return parseDescriptor(text); } catch (_) { return null; }
  }
  /** A file-v2 attachment entry: the blob is fetched, verified and decrypted only when the
   *  timeline asks (preview or download). A failure rejects that load and is retried on the next
   *  ask; success is cached for this entry. */
  function emitFileV2(sender, d, seq, ts) {
    let pending = null;
    const load = () => {
      pending ??= (async () => decryptFile(await relay.blob(room, d.blob, device), d))();
      return pending.catch(error => { pending = null; log(strings.room.fileV2Failed(seq), error.message); throw error; });
    };
    emitAttachment(sender, d.size, seq, ts, load, safeFileName(d.name), descriptorDims(d));
  }
  /** 설명자의 w/h 힌트(둘 다 있을 때만, parseDescriptor 가 범위를 검증했다). */
  function descriptorDims(d) {
    return d && Number.isSafeInteger(d.w) && Number.isSafeInteger(d.h) ? {w: d.w, h: d.h} : null;
  }
  function emitSystem(text, key) { on.message?.({kind: 'system', seq: null, text, key}); }

  // ---- relay ----
  const path = suffix => relay.roomPath(room, suffix);
  const describe = relay.describe;
  async function postEvent(kind, bytes, {targets, members, epoch} = {}) {
    const payload = {device, client_id: `${device}-${genId()}`, kind, epoch: epoch ?? S.epoch, bytes: b64(bytes)};
    if (targets) payload.targets = targets;
    if (members) payload.members = members;
    return relay.api('POST', path('events'), payload);
  }
  // #295 F4: POST an invite/remove commit whose answer may be lost — keep it pending
  // (marked uncertain, durable); the next sync decides (echo → merge, foreign commit
  // wins → forget, room still at this epoch → drop).
  async function postUncertain(commit, expected, pendingWelcome) {
    try {
      return await postEvent('commit', commit, {members: membersWire(expected)});
    } catch (error) {
      S.pending = true; S.pendingUncertain = S.epoch; S.expectedRoster = expected; S.pendingWelcome = pendingWelcome; save(); changed();
      log(`commit 게시 결과를 확인하지 못했다(${error.message}) — 다음 동기화가 반영 여부를 판정한다`);
      await sync({quiet: true});
      return null;
    }
  }

  // ---- sync (the smoke's Device.sync, in the browser) ----
  async function sync({quiet = false} = {}) {
    if (!S.started || S.transferring || S.halted) return undefined;
    // #760 후속: 진행 중에 들어온 요청(기기 단위 watch 의 「바뀜」 등)은 버리지 않고 끝난 뒤 한 번 더 돈다 — typing 해제·읽음처럼
    // 행이 생기지 않는 변화는 다음 watch 가 다시 알려 주지 않으므로, 버리면 60 s 안전망까지 화면이 멈춘다. 몰려도 추가 실행은 한 번.
    if (S.busy) {
      S.syncAgain = true;
      // #980: 앞선 sync 가 SYNC_HUNG_MS 동안 이벤트 하나도 처리하지 못했다(워커·릴레이 응답 없음) — 조용히 기다리지 않는다.
      if (now() - S.progressAt >= SYNC_HUNG_MS) noteStall('sync_hung', S.workingSeq);
      return undefined;
    }
    S.busy = true; S.busySince = now(); S.progressAt = S.busySince; S.workingSeq = null;
    // #813 S1 은 GET 을 보내기 전의 MLS epoch 와 견준다 — 그 뒤 merge 는 이 페이지가 아니라 릴레이가 이미 받은 commit 의 것이다.
    const localEpoch = S.joined ? S.mlsEpoch : null;
    try {
      const {status, body} = await relay.api('GET', path(`events?device=${encodeURIComponent(device)}&after=${S.relaySeq}`));
      if (status === 404 && body && body.error === 'no_such_room') { S.waiting403 = false; markSynced(); if (!quiet) log(strings.room.noRoomYet); return undefined; }
      if (status === 410) { markClosed('relay'); return undefined; }   // room closed (§3.4 B1) — by any member, maybe another device
      if (status === 403) {   // not on the policy chain yet (#251 A-3): the enrollment screen waits
        if (!S.waiting403) log(`릴레이가 이 기기를 받지 않는다(${describe(status, body)}) — 운영자 등록 대기`);
        S.waiting403 = true; S.syncedAt = clock(true); changed();
        return undefined;
      }
      if (status !== 200) { if (!quiet) log('동기화 실패:', describe(status, body)); return undefined; }
      if (S.waiting403) { S.waiting403 = false; log('릴레이가 이 기기를 받아들였다(등록 완료)'); }
      // #562: who else is typing right now (old relays send no key → nobody). Shown by the next changed().
      S.typing = Array.isArray(body.typing) ? body.typing : [];
      // #760 후속: 입력중이 보이는 동안 릴레이 TTL(6 s)+1 s 뒤 이 방을 한 번 더 본다. 기기 단위 watch 는 요청 사이 빈틈에 온
      // typing 해제를 놓칠 수 있어(행이 생기지 않아 다음 watch 가 알려 주지 않음) 방별 폴링이 60 s 안전망이면 표시가 오래 남는다.
      if (S.typing.length > 0) scheduleTypingRecheck();
      // #571 B: where the same person (any device) has read up to — only ever grows within a session.
      if (Number.isSafeInteger(body.read_seq) && body.read_seq > S.readSeq) S.readSeq = body.read_seq;
      // Notification setting (mute.go): a GET that started before our own POST /mute answered must not undo it.
      if (typeof body.muted === 'boolean' && !muteBusy) S.muted = body.muted;
      if (body.first_seq > S.relaySeq + 1 && S.relaySeq > 0) notify(strings.room.historyGap(S.relaySeq + 1, body.first_seq - 1), 'warn');
      noteEpoch(body.epoch, localEpoch);
      // #978 A: 이미 밀려났거나 만료된 status 는 복호화·저장 없이 seq 만 넘긴다(월요일 따라잡기의 큰 몫). 판정은 바깥
      // client_id·created_at 만 보고, 기기별 연속 건너뛰기 수가 한도에 닿으면 한 건은 복호화한다(MLS forward distance).
      if (!S.statusRuns || typeof S.statusRuns !== 'object') S.statusRuns = {};
      const stale = staleStatusSeqs(body.events, {self: device, nowMs: now(), runs: S.statusRuns});
      let skippedStatus = 0;
      // #978 계측(PR0): 이 페이지의 복호화·보관·ack 소요(ms)와 복호화 건수. 기다리는 호출을 감싸 시간만 잰다.
      const spent = {decrypt: 0, history: 0, ack: 0}, startedAt = tick(), hiddenAtStart = hidden();
      let decrypted = 0;
      // #978 계측 2: 구간 안에서 받은 워커 답장의 줄서기·실행 시간(구간 밖 워커 호출은 넣지 않는다).
      const inWorker = {queue: 0, run: 0, replies: 0};
      const timed = async (part, run) => {
        const t = tick(), q = workerTime.queue, r = workerTime.run, n = workerTime.replies;
        try { return await run(); } finally {
          spent[part] += tick() - t;
          inWorker.queue += workerTime.queue - q; inWorker.run += workerTime.run - r; inWorker.replies += workerTime.replies - n;
        }
      };
      for (const ev of body.events) {
        S.progressAt = now(); S.workingSeq = ev.seq;
        const seqBefore = S.relaySeq;
        S.relaySeq = Math.max(S.relaySeq, ev.seq);
        if (ev.device === device) {
          if (ev.kind === 'commit' && S.pending) {
            await roomOp('merge_pending');
            S.pending = false; S.pendingUncertain = null;
            S.roster = S.expectedRoster || S.roster; S.expectedRoster = null;
            S.epoch = ev.epoch + 1; changed();
            log(`내 commit 반영(seq ${ev.seq}) — epoch 전진`);
            if (S.pendingWelcome) {
              const {target, welcome} = S.pendingWelcome; S.pendingWelcome = null;
              const r = await postEvent('welcome', unb64(welcome), {targets: [target], epoch: ev.epoch + 1});
              log(r.status === 201 ? `${target}에게 Welcome 전송` : `Welcome 전송 실패: ${describe(r.status, r.body)}`);
            }
          }
          continue;
        }
        const data = unb64(ev.bytes);
        if (!S.joined) {
          if (ev.kind === 'welcome') {
            // A Welcome this store cannot open (built from a lobby key whose secret is gone —
            // e.g. the invite before a remove + re-invite, #517/#530) must not end the sync:
            // the re-invite's Welcome follows later in the same log. Skip it and read on.
            try { await roomOp('join', data); }
            catch (error) { log(strings.room.welcomeSkipped(ev.seq) + `: ${error.message}`); continue; }
            S.joined = true; S.roster = parseMembers((await roomOp('members')).output); changed();
            log(`참여 완료(seq ${ev.seq}) — 멤버 ${S.roster.join(', ')}`);
          }
          continue;  // anything before our Welcome is not ours to read
        }
        if (ev.kind === 'welcome') { log(`무시: 이미 참여한 기기에 온 Welcome(seq ${ev.seq})`); continue; }
        if (ev.kind === 'commit') {
          // #261 two-step application: stage (authenticate + roster delta report), check
          // the delta against this device's roster and — when this commit is the latest
          // epoch — against the relay's enforced roster (#295), then merge; a refusal
          // discards (epoch unchanged) and halts this device.
          let report;
          try { report = policy.parseStageReport((await roomOp('stage_commit', data)).output); }
          catch (error) { log(`commit 거부(seq ${ev.seq}, ${ev.device}): ${error.message} — 이 기기는 방에서 빠졌을 수 있다`); continue; }
          const removesMe = report.removes.some(m => m.id === device);
          const outer = policy.outerForCommit({report, self: device, eventEpoch: ev.epoch, roomEpoch: body.epoch, members: body.members});
          const verdict = policy.checkCommit({report, roster: S.roster, committer: ev.device, outer});
          if (!verdict.ok) {
            try { await roomOp('discard_staged'); } catch (error) { log(`discard 실패: ${error.message}`); }
            halt(ev.seq, ev.device, verdict);
            break;
          }
          try { await roomOp('merge_staged'); } catch (error) {
            // The resident worker session was most likely rebuilt between stage and merge
            // (another tab wrote, worker restarted): fetch this seq again once.
            if (S.retriedSeq !== ev.seq) {
              S.retriedSeq = ev.seq; S.relaySeq = seqBefore;
              log(`commit 적용 실패(seq ${ev.seq}): ${error.message} — 다시 가져와 1회 재시도`);
              break;
            }
            log(`commit 거부(seq ${ev.seq}, ${ev.device}): ${error.message} — 이 기기는 방에서 빠졌을 수 있다`);
            continue;
          }
          if (removesMe) {   // #289: applied, not refused — this device is out
            halt(ev.seq, ev.device, {reason: 'removed_from_room', detail: ''});
            break;
          }
          if (S.pending) {
            // #295 F4: a foreign commit won the epoch our (uncertain) commit was built on;
            // merging it consumed our pending commit (OpenMLS, #239) — ours never landed.
            S.pending = false; S.pendingUncertain = null; S.expectedRoster = null; S.pendingWelcome = null;
            log(`내 commit은 반영되지 않았다(seq ${ev.seq} ${ev.device}의 commit이 먼저) — 필요하면 다시 시도`);
            notify(strings.room.commitRaced, 'warn');
          }
          S.roster = parseMembers((await roomOp('members')).output); changed();
          log(`commit 검증·적용(seq ${ev.seq}, ${ev.device}) — +${report.adds.map(m => m.id).join(',') || '없음'} −${report.removes.map(m => m.id).join(',') || '없음'}` +
            `${outer ? ' · 릴레이 로스터 일치' : ' · (이전 epoch: 내부 검사만)'} — 멤버 ${S.roster.join(', ')}`);
          continue;
        }
        if (stale.skip.has(ev.seq)) {   // #978 A: 지난 status — 복호화하지 않는다(키는 ratchet 이 버린다, 다시 풀 일 없음)
          S.statusRuns[ev.device] = (S.statusRuns[ev.device] ?? 0) + 1;
          skippedStatus++;
          continue;
        }
        // The durable worker binds the room itself (bindDecrypt from its own init).
        let out;
        try { out = await timed('decrypt', () => roomOp('decrypt', data, S.wcursor + 1, {deferAck: true})); }
        catch (error) {
          // A worker refusal (ledger capacity, store/session inconsistency, timeout) is
          // not a facade verdict: the store rolled back, the ciphertext is still readable.
          // Keep relaySeq at the last applied event so the quiet poll never acks past it
          // (2026-10-15 seq 127: a 1.27 MB photo was acked away unseen).
          S.relaySeq = seqBefore;
          if (S.failedSeq !== ev.seq) { S.failedSeq = ev.seq; log(strings.room.decryptFailed(ev.seq, ev.device) + `: ${error.message}`); }
          noteStall('decrypt_failed', ev.seq, error.message);   // #980: 같은 seq 에서 되풀이되면 화면·기록에 알린다
          break;
        }
        decrypted++;
        if (out.rejected === true) { await timed('ack', () => out.ack()); log(`해독 거부 → 건너뜀(seq ${ev.seq}, ${ev.device})`); emitUndecryptable(ev); continue; }
        delete S.statusRuns[ev.device];   // #978 A: 복호화됐다 — 이 기기의 ratchet head 가 여기로 왔다
        const sender = out.sender ?? ev.device, client = out.client ?? '';
        // #1110: 글 시각 = 릴레이 기록 시각, 릴레이가 주지 않았을 때만(없음 · 0) 지금 — 공유 벡터 `messageTime`.
        const ts = messageTimeMs(ev.created_at, Date.now());
        // #943: keep the relay's posting time with the stored row (only when the relay gave one).
        const posted = Number.isSafeInteger(ev.created_at) && ev.created_at > 0 ? {posted_at: ev.created_at * 1000} : {};
        if (isStatusClient(ev.client_id)) {
          // status-v1 (#560): the agent's live 「⏳ Working …」 line — a transient bubble, never history, never a
          // timeline entry (so no unread badge, no list preview). Undecodable bytes are simply dropped.
          let text = null;
          try { text = decoder.decode(new Uint8Array(out.output)); } catch (_) { text = null; }
          if (text !== null) on.status?.({sender, text, seq: ev.seq, ts});
        } else if (isAttachment(ev.client_id)) {
          const bytes = new Uint8Array(out.output);
          emitAttachment(sender, bytes.length, ev.seq, ts, async () => bytes);
          await timed('history', () => remember({seq: ev.seq, sender, client, kind: 'attachment', text: '', bytes: Array.from(bytes), ...posted}));
        } else if (isFileV2(ev.client_id)) {
          // Never shown as text: a descriptor that does not validate is an unopenable message.
          let text = null, d = null;
          try { text = decoder.decode(new Uint8Array(out.output)); d = descriptorOf(text); } catch (_) { d = null; }
          if (d) {
            emitFileV2(sender, d, ev.seq, ts);
            await timed('history', () => remember({seq: ev.seq, sender, client, kind: 'file-v2', text, bytes: [], ...posted}));
          } else {
            log(strings.room.fileV2Invalid(ev.seq, ev.device));
            emitUndecryptable(ev);
          }
        } else {
          const text = decoder.decode(new Uint8Array(out.output));
          emitText(sender, out.client, text, ev.seq, ts, out.replay);
          await timed('history', () => remember({seq: ev.seq, sender, client, kind: 'text', text, bytes: [], ...posted}));
        }
        await timed('ack', () => out.ack());
      }
      skipLog.note(room, skippedStatus);   // #1064: 0 이어도 부른다 — 창이 지난 남은 수를 내는 자리
      const tookMs = tick() - startedAt;
      if (body.events.length >= SYNC_METRICS_MIN_EVENTS || tookMs >= SYNC_METRICS_MIN_MS) {
        const partsMs = spent.decrypt + spent.history + spent.ack;
        const workerSplit = inWorker.replies > 0
          ? {queueMs: inWorker.queue, runMs: inWorker.run, otherMs: Math.max(0, partsMs - inWorker.queue - inWorker.run)} : null;
        log(strings.room.syncMetrics({events: body.events.length, decrypted, skipped: skippedStatus, ms: tookMs, decryptMs: spent.decrypt, historyMs: spent.history, ackMs: spent.ack,
          worker: workerSplit, tab: strings.room.tabState(hiddenAtStart, hidden())}));
      }
      S.epoch = body.epoch;
      if (S.pending && policy.resolveUncertainPending({pendingEpoch: S.pendingUncertain, roomEpoch: body.epoch}) === 'drop') {
        // #295 F4: the POST whose answer we lost never reached the relay.
        await roomOp('clear_pending');
        S.pending = false; S.pendingUncertain = null; S.expectedRoster = null; S.pendingWelcome = null;
        log('게시 결과를 몰랐던 내 commit은 릴레이에 없다 — 버렸다. 다시 시도하면 된다.');
      }
      if (S.joined && S.relaySeq > 0 && body.cursor < S.relaySeq) {
        const ack = await relay.api('GET', path(`events?device=${encodeURIComponent(device)}&after=${S.relaySeq}&ack=${S.relaySeq}`));
        if (ack.status === 403 && ack.body?.error === 'not_a_member') noteRefusal();   // #813 S3 — 이 페이지까지 읽은 뒤의 판정
        else if (ack.status !== 200 && !quiet) log('ack 실패:', describe(ack.status, ack.body));
      }
      // #980: 멈췄던 seq 를 지났다(또는 응답 없던 sync 가 끝났다) — 알림을 내린다.
      if (S.stall && (S.stall.reason !== 'decrypt_failed' || S.relaySeq >= S.stall.seq)) clearStall();
      save(); markSynced(); changed();
      return undefined;
    } catch (error) { if (!quiet) log('동기화 오류:', error.message); return error; }   // quiet polling: status line only
    finally {
      S.busy = false; S.live = true; S.workingSeq = null;
      if (S.stall?.reason === 'sync_hung') clearStall();   // #980: 응답 없던 sync 가 (성공·실패 무관) 끝났다
      if (S.syncAgain) { S.syncAgain = false; Promise.resolve().then(() => sync({quiet: true})).catch(() => {}); }
    }
  }
  function emitUndecryptable(ev) {
    on.message?.({kind: 'undecryptable', seq: ev.seq, sender: ev.device, client: '', text: '', ts: Number.isSafeInteger(ev.created_at) ? ev.created_at * 1000 : Date.now()});
  }
  // ---- #980: 조용한 멈춤을 드러낸다 ----
  function noteStall(reason, seq, detail = '') {
    const t = now();
    const same = S.stall && S.stall.reason === reason && S.stall.seq === seq;
    const st = same ? {...S.stall, count: S.stall.count + 1} : {reason, seq, since: reason === 'sync_hung' ? S.busySince || t : t, count: 1, loggedAt: 0, shown: false};
    const show = reason === 'sync_hung' || st.count >= STALL_SHOW_AFTER;
    if (show && t - st.loggedAt >= STALL_LOG_MS) {
      log(strings.room.stallLog(reason, seq, st.count, Math.floor((t - st.since) / 60000)) + (detail ? `: ${detail}` : ''));
      st.loggedAt = t;
    }
    const becameShown = show && !st.shown;
    st.shown = show;
    S.stall = st;
    if (becameShown) changed();
  }
  function clearStall() {
    const was = S.stall;
    if (!was) return;
    S.stall = null;
    if (was.shown) { log(strings.room.stallCleared(was.seq, was.count)); changed(); }
  }
  function markSynced() { S.syncedAt = clock(true); on.synced?.(S.syncedAt); }
  // ---- #813 1단계: 릴레이가 이 기기보다 뒤에 있다(오래된 스냅샷으로 복원) — host-core room.rs 와 같은 규칙, 알리기만 한다 ----
  function setDiverged(next) {
    if ((next?.reason ?? null) === (S.diverged?.reason ?? null)) { S.diverged = next; return; }
    S.diverged = next;
    log(next ? `릴레이와 어긋남(${next.reason}): 릴레이 epoch ${next.relay_epoch} · 이 기기 epoch ${next.local_epoch}` : '릴레이와 다시 맞음');
    changed();
  }
  // S1: 릴레이 방 epoch < 이 기기 MLS epoch. 릴레이는 commit 하나에 epoch 를 하나만 올리고(CAS), 이 기기는 릴레이가 받은 commit 만
  // merge 한다(남의 commit 은 로그에서 읽고, 내 commit 은 201 뒤 echo 에서 merge_pending — 409 면 clear_pending 으로 그대로). 그래서
  // 정상 운영에서는 릴레이가 같거나 앞서고, 뒤에 있으면 저장된 commit 을 잃은 것이다.
  function noteEpoch(relayEpoch, localEpoch) {
    if (!Number.isSafeInteger(relayEpoch)) return;
    if (localEpoch !== null && relayEpoch < localEpoch) setDiverged({reason: 'epoch_regressed', relay_epoch: relayEpoch, local_epoch: localEpoch});
    else if (S.diverged?.reason === 'epoch_regressed') setDiverged(null);
  }
  // S3: 릴레이가 403 not_a_member 인데, 릴레이 로그를 따라잡은 이 기기 그룹은 아직 나를 멤버로 안다(사라진 commit 으로 들어온 기기).
  // 그 사이 나를 뺀 commit 을 읽었으면 정지(removed_from_room)했거나 명단에 내가 없다 — 그것은 어긋남이 아니다. S1 이 먼저면 그대로 둔다.
  function noteRefusal() {
    if (!S.joined || S.halted || !S.roster.includes(device)) return false;
    if (!S.diverged) setDiverged({reason: 'not_a_member', relay_epoch: S.epoch, local_epoch: S.mlsEpoch});
    return true;
  }
  // #261: a commit this device refuses to merge — loud, durable, final for this device.
  function halt(seq, committer, verdict) {
    S.halted = {seq, committer, reason: verdict.reason, detail: verdict.detail ?? '', at: clock(), removed: verdict.reason === 'removed_from_room'};
    save();
    stopPolling();
    const h = S.halted;
    emitSystem(h.removed ? strings.room.haltRemoved(seq, committer) : strings.room.haltRefused(seq, committer, h.reason + (h.detail ? ` (${h.detail})` : '')), `halt-${seq}`);
    log(h.removed ? `방에서 제거됨(seq ${seq}, ${committer}) — 이 기기는 더 읽지 않는다` : `⛔ commit 거부(seq ${seq}, ${committer}): ${h.reason}${h.detail ? ` — ${h.detail}` : ''}`);
    changed();
  }
  function stopPolling() { if (S.timer) { clearI(S.timer); S.timer = null; } }
  /**
   * 방별 폴링 간격 바꾸기(#755 2a): 기기 단위 `/v2/watch` 가 돌면 앱이 안전망 간격(60 s)으로 늦추고, 미지원·오류면 기본(4 s)으로
   * 되돌린다. 같은 값이면 아무것도 안 하고, 아직 시작 전(activate 전)이면 다음 activate 가 이 간격을 쓴다.
   */
  function setPollInterval(ms) {
    if (!Number.isSafeInteger(ms) || ms <= 0 || ms === pollMs) return;
    pollMs = ms;
    if (S.timer) { clearI(S.timer); S.timer = setI(() => sync({quiet: true}), pollMs); }
  }

  // ---- start / resume ----
  /**
   * Open this room's store in the (already started) multi-store worker. `from` picks the
   * clone source for a NEW store: 'identity' (group-less — create / room key package) or
   * 'lobby' (the lobby store's unused key package secrets, so the Welcome a lobby key
   * package produced can be joined). `replace` drops an existing group-less store first
   * (iOS LobbyKeyring.adoptRoom overwrites a state that never joined). `startSeq` rewinds
   * the relay cursor so that Welcome (seq) is read on the next sync. Resolves {fresh}.
   */
  async function open({from = 'identity', replace = false, startSeq = null, discard = false} = {}) {
    if (S.transferring) throw new Error('첨부 전송 중');
    stopPolling();
    S.syncedAt = null; S.live = false;
    load();
    // `discard`(app.js welcomeReplacesRoom): a joined room superseded by a newer Welcome is reset like a never-joined one.
    if (replace && (!S.joined || discard)) {
      const r = await worker.call(WORKER, 'reset_room', {room, database});
      if (!r.ok) throw refused('reset_room', r);
      resetState(); storage.removeItem(stateKey());
    }
    const opened = await worker.call(WORKER, 'open_room', {room, database, from});
    if (!opened.ok) throw refused('open_room', opened);
    S.historyOn = opened.result.history === true; historyWarned = false;
    S.publicKey = hex(Uint8Array.from(opened.result.public_key)); S.revision = opened.result.revision;
    S.fingerprint = hex(new Uint8Array(await crypto.subtle.digest('SHA-256', Uint8Array.from(opened.result.public_key))));
    S.wcursor = opened.result.cursor;
    if (opened.result.fresh) resetState();
    // A device that is not (or no longer) joined reads from just before its Welcome: everything earlier is not its to
    // read, and starting at 0 made the relay page from this device's old ack cursor — 500 events per sync, so an
    // adoption after a long stall (2026-12-07 gongyung: 47797 → Welcome 53158) failed before reaching the Welcome.
    if (startSeq !== null && (S.relaySeq >= startSeq || !S.joined)) { S.relaySeq = startSeq - 1; S.joined = false; save(); }
    return {fresh: opened.result.fresh === true};
  }
  /** `connect: false`(#766 B) 는 저장분(명단·보관된 대화)까지만 올리고 돌아온다 — 릴레이 왕복은 호출자가 뒤에 connect() 로. */
  async function activate({connect: now = true} = {}) {
    attachments = attachmentOutbox({storage, key: `hande:attachment:${database}:${room}:${device}`,
      device, encrypt: async bytes => (await roomOp('encrypt', bytes)).output,
      post: payload => relay.api('POST', path('events'), payload)});
    fileV2s = fileV2Outbox({storage, key: `hande:attachment-v2:${database}:${room}:${device}`,
      device, encrypt: async bytes => (await roomOp('encrypt', bytes)).output,
      post: payload => relay.api('POST', path('events'), payload),
      upload: ciphertext => relay.postBlob(room, device, ciphertext)});
    S.started = true;
    let members = null;
    try { members = parseMembers((await roomOp('members')).output); } catch (_) { /* no group yet */ }
    if (S.joined && members) S.roster = members;
    if (!S.joined && !S.halted && members && members.includes(device)) {
      // #296: the worker still holds the group but the page state was lost. Trust the
      // worker; resume from the relay's acked cursor for this device — never from 0.
      const probe = await relay.api('GET', path(`events?device=${encodeURIComponent(device)}&after=0&limit=1`));
      if (probe.status === 200 && Number.isSafeInteger(probe.body?.cursor)) {
        S.joined = true; S.roster = members; S.pending = false; S.expectedRoster = null; S.pendingWelcome = null;
        S.relaySeq = Math.max(S.relaySeq, probe.body.cursor); S.epoch = probe.body.epoch ?? S.epoch; save();
        log(strings.room.resumed(members.join(', '), S.relaySeq));
      } else {
        log(`참여 상태를 복구하지 못했다(릴레이 ${describe(probe.status, probe.body)}) — 동기화 뒤 다시 시작`);
      }
    }
    log(`워커 시작: ${device} @ ${database} (relay seq ${S.relaySeq}, joined=${S.joined}, pending=${S.pending})`);
    // Resume: earlier rows come back only from this browser's sealed history (#370).
    // 오너 결정(2026-10-20): 타임라인의 시스템 행으로는 띄우지 않고 화면 로그에만 남긴다.
    if (S.joined && S.relaySeq > 0) {
      const restored = await restoreHistory();
      log(restored > 0 ? strings.room.historyRestored(restored, S.relaySeq) : strings.room.historyNone(S.relaySeq));
    }
    changed();
    if (S.halted) { emitSystem(S.halted.removed ? strings.room.haltRemoved(S.halted.seq, S.halted.committer) : strings.room.haltRefused(S.halted.seq, S.halted.committer, S.halted.reason), `halt-${S.halted.seq}`); return; }
    if (now) await connect();
  }
  /** 첫 sync 와 방별 폴링 시작 — activate 의 뒷부분. activate({connect: false}) 로 연 방에 한 번 부른다(#766 B). */
  async function connect() {
    if (!S.started || S.halted || S.timer) return;
    await sync({quiet: true});
    S.timer = setI(() => sync({quiet: true}), pollMs);
  }

  // ---- room actions ----
  function requireOpen() { if (!S.started || S.halted || S.transferring || !S.live) throw new Error(S.halted ? strings.room.haltBody : '대화방이 준비되지 않았습니다'); }
  async function create() {
    requireOpen();
    if (S.joined) throw new Error(strings.room.alreadyInRoom);
    await roomOp('create');
    S.joined = true; S.roster = [device]; S.epoch = 0; save(); changed();
    log('방(그룹) 생성 — 이제 다른 기기의 키 패키지로 초대할 수 있다');
  }
  /** 참여 요청: publish one key package to this room (iOS JoinRequestView). */
  async function publishKeyPackage() {
    requireOpen();
    const out = await roomOp('key_package');
    const ref = hex(new Uint8Array(await crypto.subtle.digest('SHA-256', new Uint8Array(out.output))));
    const r = await relay.api('POST', path('keypackages'), {device, packages: [{ref, bytes: b64(out.output)}]});
    if (r.status !== 201 && r.status !== 200) throw new Error(`키 패키지 게시 실패: ${describe(r.status, r.body)}`);
    log(`키 패키지 게시(${r.body?.stored ? '저장' : '중복'}) — 상대 기기가 "초대"로 이 기기를 넣을 수 있다`);
  }
  async function invite(target) {
    requireOpen();
    if (!DEVICE.test(target)) throw new Error(strings.room.noKeyPackage(target));
    if (!S.joined) throw new Error(strings.room.notJoined);
    if (S.pending) throw new Error(strings.room.pendingCommit);
    await sync();
    let kp = await relay.api('GET', path(`keypackages?device=${encodeURIComponent(target)}&consumer=${encodeURIComponent(device)}`));
    if (kp.status === 404) {   // #380: no room key package → the target's lobby key (consumed for this room)
      kp = await relay.api('GET', `/v2/lobby/keypackages?device=${encodeURIComponent(target)}&consumer=${encodeURIComponent(device)}&room=${encodeURIComponent(room)}`);
    }
    if (kp.status !== 200) throw new Error(`${strings.room.noKeyPackage(target)} (${describe(kp.status, kp.body)})`);
    const framed = new Uint8Array((await roomOp('invite_with_commit', unb64(kp.body.bytes))).output);
    const n = new DataView(framed.buffer, framed.byteOffset, framed.byteLength).getUint32(0, true);
    const commit = framed.subarray(4, 4 + n), welcome = framed.subarray(4 + n);
    const expected = parseMembers((await roomOp('members_after_pending')).output);
    const r = await postUncertain(commit, expected, {target, welcome: b64(welcome)});
    if (!r) return;
    if (r.status === 409) { await roomOp('clear_pending'); log(`commit 거절(${describe(r.status, r.body)}) — 방이 먼저 바뀌었다`); await sync(); throw new Error(strings.room.commitRaced); }
    if (r.status !== 201) { await roomOp('clear_pending'); throw new Error(strings.room.commitRefused(describe(r.status, r.body))); }
    S.pending = true; S.expectedRoster = expected; S.pendingWelcome = {target, welcome: b64(welcome)}; save(); changed();
    log(`${target} 추가 commit 게시(seq ${r.body.seq}) — 반영되면 Welcome을 보낸다`);
    await sync();
  }
  // #289: a trusted device removes a member the operator already revoked on the chain.
  async function remove(target) {
    requireOpen();
    if (!DEVICE.test(target)) throw new Error(strings.room.notMember(target, S.roster.join(', ')));
    if (target === device) throw new Error(strings.room.removeSelf);
    if (!S.joined) throw new Error(strings.room.notJoined);
    if (S.pending) throw new Error(strings.room.pendingCommit);
    await sync();
    const key = parseMemberKeys((await roomOp('members')).output).get(target);
    if (!key) throw new Error(strings.room.notMember(target, S.roster.join(', ')));
    const commit = new Uint8Array((await roomOp('remove_pending', key)).output);   // bare commit, no Welcome
    const expected = parseMembers((await roomOp('members_after_pending')).output);
    const r = await postUncertain(commit, expected, null);
    if (!r) return;
    if (r.status === 409) { await roomOp('clear_pending'); await sync(); throw new Error(strings.room.commitRaced); }
    if (r.status !== 201) { await roomOp('clear_pending'); throw new Error(strings.room.commitRefused(describe(r.status, r.body))); }
    S.pending = true; S.expectedRoster = expected; S.pendingWelcome = null; save(); changed();
    log(`${target} 제거 commit 게시(seq ${r.body.seq}) — 반영되면 epoch 전진`);
    await sync();
  }
  /**
   * 「방 닫기」(2026-12-07): 릴레이 §3.4 B1 — 방을 닫으면(tombstone) 모든 멤버가 410 을 받는다. 되돌릴 수 없다.
   * 앱은 나만 있는 방에만 버튼을 준다(local-room.js canCloseRoom). 이미 닫혔으면(410) 같은 결과로 본다.
   */
  async function close() {
    requireOpen();
    if (!S.joined) throw new Error(strings.room.notJoined);
    if (S.pending) throw new Error(strings.room.pendingCommit);
    const r = await relay.api('POST', `${path('close')}?device=${encodeURIComponent(device)}`);
    if (r.status !== 200 && r.status !== 410) throw new Error(strings.closeRoom.refused(describe(r.status, r.body)));
    markClosed('self');
  }
  function markClosed(by) {
    if (S.halted?.reason === 'room_closed') return;
    S.halted = {seq: S.relaySeq, committer: by === 'self' ? device : '', reason: 'room_closed', detail: '', at: clock(), removed: false};
    save();
    stopPolling();
    log(by === 'self' ? `방을 닫음(${room}) — 릴레이가 이후 410 을 준다` : `릴레이가 이 방을 닫았다고 알림(410, ${room}) — 더 읽지 않는다`);
    changed();
  }
  /** 지금 보낼 수 있나(#837) — send 가 릴레이·워커에 닿기 전에 하는 검사만 동기로. 안 되면 send 와 같은 오류를 던진다. */
  function checkSend() {
    requireOpen();
    if (!S.joined) throw new Error(strings.room.notJoined);
  }
  /**
   * Returns the seq of the stored message; the caller keeps the draft on any throw (#251 A-2).
   * `local`(#837): the caller's id for its 「보내는 중」 bubble — carried on the emitted message only, never on the wire.
   */
  async function send(text, {local = null} = {}) {
    requireOpen();
    if (!text) return null;
    if (!S.joined) throw new Error(strings.room.notJoined);
    const problem = await sync({quiet: true});
    if (problem && problem.network) throw problem;   // relay unreachable: say so before spending a ratchet step
    for (let attempt = 0; attempt < 2; attempt++) {
      const out = await roomOp('encrypt', utf8.encode(text));
      const r = await postEvent('application', new Uint8Array(out.output));
      if (r.status === 201) {
        S.epoch = r.body.epoch; save();
        if (S.diverged?.reason === 'not_a_member') setDiverged(null);   // #813: 릴레이가 다시 멤버로 받았다
        typingSentAt = 0;   // #562: the relay dropped our typing signal when it stored this event — nothing to clear
        const ts = Date.now();
        emitText(device, device, text, r.body.seq, ts, false, local);
        await remember({seq: r.body.seq, sender: device, client: device, kind: 'text', text, bytes: []});   // MLS cannot decrypt our own messages
        return r.body.seq;
      }
      if (r.status === 409 && r.body && r.body.error === 'cas_mismatch' && attempt === 0) { log(strings.room.epochChanged); await sync(); continue; }
      // #1006: 다시 맞춘 뒤에도 409 인데 이 방이 릴레이와 어긋나 있다 — 「동기화 뒤 다시 시도」로는 풀리지 않으므로 방 위 안내와 같은 원인을 말한다.
      if (r.status === 409 && r.body?.error === 'cas_mismatch' && S.diverged) throw new Error(strings.room.relayDiverged);
      // #813 S3: 「동기화 뒤 다시 시도」는 이 경우 풀리지 않는다 — 동기화로 나를 뺀 commit 이 없는지 확인한 뒤에도 멤버면 어긋남으로 알린다.
      if (r.status === 403 && r.body?.error === 'not_a_member') {
        await sync({quiet: true});
        if (noteRefusal()) throw new Error(strings.room.relayDiverged);
      }
      throw new Error(strings.room.sendFailed(describe(r.status, r.body)));
    }
    return null;
  }
  // ---- typing indicator (#562) ----
  // Fire-and-forget: POST /typing is a hint, never awaited, every answer ignored (an old relay
  // says 404). At most one "still typing" POST per TYPING_MS (relay TTL 6 s); a clear goes out
  // only when a signal may still be live. A sent message resets the throttle (see send()).
  const TYPING_MS = 3000;
  let typingSentAt = 0;
  function typing(clear = false) {
    if (!S.started || !S.joined || S.halted) return;
    const at = now();
    if (clear ? typingSentAt === 0 : at - typingSentAt < TYPING_MS) return;
    typingSentAt = clear ? 0 : at;
    relay.api('POST', path('typing'), {device, clear}).catch(() => {});
  }
  // ---- shared read position (#571 B) ----
  // Fire-and-forget like typing: POST /read {device, seq} tells the relay this person has seen the room up to seq
  // (relay keeps one value per actor, never shrinking). Posted once per new seq, skipped when the relay already
  // knows a value at least that high. Every answer is ignored except a 200 whose read_seq lifts S.readSeq
  // (another device got there first); an old relay says 404.
  let readSentSeq = 0;
  // ---- per-room notification setting (server/mute.go) ----
  // POST /mute {device, muted} sets it for every device of this person (the relay skips their APNs alerts for
  // this room). Optimistic: the state flips at once, a 200 settles it, anything else restores the old value and
  // resolves false (the caller shows the failure). muteBusy keeps an in-flight GET from overwriting the flip.
  let muteBusy = 0;
  async function setMuted(muted) {
    if (!S.started || !S.joined || S.halted || typeof muted !== 'boolean') return false;
    const before = S.muted;
    S.muted = muted; changed();
    muteBusy += 1;
    try {
      const r = await relay.api('POST', path('mute'), {device, muted});
      if (r.status === 200 && typeof r.body?.muted === 'boolean') { S.muted = r.body.muted; changed(); return true; }
      log('알림 설정 실패:', describe(r.status, r.body));
    } catch (error) {
      log('알림 설정 실패:', error?.message ?? String(error));
    } finally {
      muteBusy -= 1;
    }
    S.muted = before; changed();
    return false;
  }
  function markRead(seq) {
    if (!S.started || !S.joined || S.halted) return;
    if (!Number.isSafeInteger(seq) || seq <= 0 || seq <= readSentSeq || seq <= S.readSeq) return;
    readSentSeq = seq;
    relay.api('POST', path('read'), {device, seq}).then(r => {
      if (r.status === 200 && Number.isSafeInteger(r.body?.read_seq) && r.body.read_seq > S.readSeq) { S.readSeq = r.body.read_seq; changed(); }
    }).catch(() => {});
  }
  async function sendAttachment(file) {
    requireOpen();
    if (!S.joined || S.pending) throw new Error(S.joined ? strings.room.pendingCommit : strings.room.notJoined);
    if (S.busy) throw new Error('동기화 중입니다. 잠시 뒤 다시 보내 주세요.');
    S.transferring = true; changed();
    try {
      // 보류 중인 전송이 있으면 그 형식으로 먼저 끝낸다(재시도는 같은 바이트만). 없으면 스위치대로 v2 또는 v1.
      const v2 = fileV2s?.pending || !attachments?.pending && sendsFileV2(storage);
      const result = await (v2 ? fileV2s : attachments).send(file, S.epoch);
      log(`첨부 전송 확인(${v2 ? 'file-v2, ' : ''}seq ${result.seq}, ${result.size}바이트${result.duplicate ? ', 중복 없이 확인' : ''})`);
      const bytes = file ? new Uint8Array(await file.arrayBuffer()) : null;
      if (v2) {
        // 내 v2 첨부: 화면은 가진 바이트로 바로(다시 받지 않는다), 이력에는 설명자만(FILE-V2.md §4-2 — 파일 바이트는 보관하지 않음).
        // 새로고침 뒤 재시도로 끝난 경우 설명자가 없다(보관함은 MLS 암호문만 둔다) — v1 과 같이 내 쪽 행을 남기지 않는다.
        if (bytes && result.descriptor) {
          emitAttachment(device, bytes.length, result.seq, Date.now(), async () => bytes, safeFileName(file?.name), descriptorDims(descriptorOf(result.descriptor)));
          await remember({seq: result.seq, sender: device, client: result.client_id, kind: 'file-v2', text: result.descriptor, bytes: []});
        }
      } else if (bytes) { emitAttachment(device, bytes.length, result.seq, Date.now(), async () => bytes); await remember({seq: result.seq, sender: device, client: device, kind: 'attachment', text: '', bytes: Array.from(bytes)}); }
      const {descriptor: _secret, ...shown} = result;   // 설명자(파일 키)는 호출자에게 돌려주지 않는다
      return shown;
    } finally { S.transferring = false; changed(); }
  }

  // E2 approval lives on the identity store (device.js policyFingerprint / signApproval / signRoles, app.js openApprove) —
  // the per-room copies that used to sit here were dead since stage 4 (#431) and were removed in #574 PR 2b.

  // ---- forget this room's store (⛔ 정지 해제 = 상태를 버리고 재초대를 기다림, iOS §3.5) ----
  async function wipe() {
    stopPolling();
    const r = await worker.call(WORKER, 'reset_room', {room, database});
    if (!r.ok) throw refused('reset_room', r);
    storage.removeItem(stateKey());
    storage.removeItem(`hande:attachment:${database}:${room}:${device}`);
    storage.removeItem(`hande:attachment-v2:${database}:${room}:${device}`);
    S.started = false; resetState(); changed();
    log(`방 상태 삭제(${room}) — 재초대를 기다린다`);
  }
  function scheduleTypingRecheck() {
    if (typingTimer) return;
    typingTimer = setT(() => { typingTimer = null; sync({quiet: true}).catch(() => {}); }, TYPING_RECHECK_MS);
  }
  function stop() {
    stopPolling();
    if (typingTimer) { clearT(typingTimer); typingTimer = null; }
    worker.call(WORKER, 'close_room', {room}).catch(() => {}); S.started = false;
  }

  function registration(subject) {
    return {device_id: device, actor: actorOf(device), subject: subject || strings.app.subjectUnknown, signing_key: S.publicKey, fingerprint: S.fingerprint};
  }
  return {
    room, device, database,
    get state() { return S; },
    get attachmentPending() { return !!attachments?.pending || !!fileV2s?.pending; },
    get joined() { return S.joined; },
    open, activate, connect, sync, create, publishKeyPackage, invite, remove, close, checkSend, send, sendAttachment, typing, markRead, setMuted,
    wipe, stop, registration, setPollInterval,
    // #869: 기기가 체인에서 빠지면(403) 앱이 방별 폴링만 멈춘다 — 스토어·상태는 그대로, 재개는 connect().
    pause: stopPolling,
    get pollMs() { return pollMs; },
  };
}
