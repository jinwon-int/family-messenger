// 한데 웹 — app state machine (iOS AppModel.Phase: starting → needsActor →
// needsEnrollment → ready / halted / fatal) wired to the screens in ui.js.
// Stage 4 (#431): one device identity (device.js, worker multi-store mode) and any
// number of rooms (room.js, one session per room) — the rooms the relay lists for
// this device, rooms created or requested here, and rooms a lobby Welcome opens
// (owner actors join automatically, family devices accept with one tap — iOS
// AppModel.discoverLobbyWelcomes / acceptInvite).
import * as screens from './ui.js';
import {strings, actorOf, alertRooms, callableAgents, displayName, isAgentDevice, isServiceDevice, isMine, isOneToOne, participantCount, ringSeats, roomLabel, previewLine, relativeTime, typingPeople, peopleNames, personName, setNicknames, setNicknameOwners, currentNicknameOwners, botName, botDefaultName, currentNicknames} from './strings.js';
import {createNicknameSync, readNicknames, writeNicknames, readNicknameOwners, writeNicknameOwners, ownedBots, nicknameProblem, nameTakenBy} from './nicknames.js';
import {splitSkills} from './agent-markdown.js';
import {orderRooms, moveRoom, readRoomOrder, writeRoomOrder, createRoomOrderSync} from './room-order.js';
import {readDraft, writeDraft} from './drafts.js';
import {readReadSeq, writeReadSeq, latestSeq, isUnread} from './read-seq.js';
import {readConsent, writeConsent, agentsIn, needsConsent} from './agent-consent.js';
import {isLocalOnlyRoom, forgetRoomKeys, welcomeReplacesRoom, canCloseRoom, isClosedRoom, listedRoomIds} from './local-room.js';
import {createStatusBoard, applyStatus, clearStatusOnMessage, visibleStatuses} from './status-v1.js';
import {choiceStatesOf, composeChoice, composeQuoted, DISMISS_TEXT, openTurns, turnQuestion} from './agent-choices.js';
import {approvalStatesOf, composeApprovalReply} from './agent-approval.js';
import {createWorkerBridge, EXPECTED_WORKER_BUILD} from './worker-bridge.js';
import {createRelay} from './relay.js';
import {createPreviewSites} from './preview-sites.js';
import {createIdentityStore, databaseFor, ROOM, IDENTITY_DATABASE, LOBBY_DATABASE, IDENTITY_UNLOCK_DATABASE, PASSPHRASE_IS_GENERATED} from './identity.js';
import {createRoomSession, nextDeviceId, clock, WORKER} from './room.js';
import {createSkipLogSummary} from './skip-log.js';
import {createDevice, LOBBY_TARGET, lobbyPrune} from './device.js';
import {createPreviewLoader} from './preview-loader.js';
import {mediaDims} from './attachment-view.js';
import {installSyncRecovery} from './sync-recovery.js';
import {fileboxConfig} from './filebox.js';
import {collectAttachments} from './attachments.js';
import {installShortcuts} from './shortcuts.js';
import {openRoomsLimited, currentFirst} from './room-open-pool.js';
import {createStartupTiming, startupLine, readStartupNetwork, startupNetworkLine} from './startup-timing.js';
import {createWatchLoop, DEFAULT_POLL_MS, SAFETY_POLL_MS} from './watch-loop.js';
import {
  canApprove, isSibling, candidatesFor, approvalArgs, approvalEvidence, policyLimit, rolesActions, nextRoles, rolesArgs, rolesEvidence, recordOf, canRechooseActor, enrollActorMismatch,
  siblingInviteRooms, enrollModeFrom, readSiblingQueue, writeSiblingQueue, enqueueSiblingInvites, splitSiblingQueue, isRetryableInviteError,
  siblingInviteTurn, SIBLING_INVITE_TTL_MS,
  siblingDevices, siblingRescanTurn, rescanDue, readRescanState, writeRescanState, rescanOff, setRescanOff,
  CANDIDATE_REPOST_MARGIN_MS,
} from './self-service.js';

const DEFAULT_ROOM = 'family';
const AUTO_JOIN_ACTORS = new Set(['owner']);   // iOS AppModel.autoJoinActors
const ADOPT_TRIES = 2;                      // a lobby Welcome gets one retry per page session (#517)
const TICK_MS = 8000;                       // device-level refresh (rooms list, lobby welcomes, replenish)
// #616: also replenish every this many ticks (≈ 1 min) — not only after a Welcome is adopted. A sibling may be
// consuming this device's lobby keys one room per tick (17 rooms vs a cap of 8), and a consumed package's secret
// is only pruned on a replenish after its grace (device.js LOBBY_CONSUMED_GRACE_MS).
const LOBBY_EVERY_TICKS = 8;
const ME_EVERY_TICKS = 4;                   // GET /v2/me (policy revision, my devices) every 4th tick (#574) — and right after any chain change

async function loadConfig() {
  try {
    const r = await fetch('./config.json', {credentials: 'same-origin'});
    if (r.status !== 200) return {};
    const v = await r.json();
    return v && typeof v === 'object' ? v : {};
  } catch (_) { return {}; }
}

// theme: main.js 의 installTheme() 핸들({get, set}) — 설정 시트의 「화면」 행이 쓴다. 없으면(테스트) 행을 숨긴다.
// now: 「페이지를 연 순간」부터의 ms(시작 구간 계측, #766 I). 없으면(테스트·옛 브라우저) 0 — 계측 줄만 0 으로 남는다.
// perf: 브라우저 performance(Navigation/Resource Timing) — 첫 화면에서 한 번 읽어 「시작 네트워크」 줄을 만든다. 없으면 줄이 없다.
// ui·worker: 화면(ui.js)·워커 브리지 대역 — 테스트(tests/app-start.test.mjs)만 넣는다.
export function startApp(root, {storage = localStorage, fetch: fetchImpl = globalThis.fetch.bind(globalThis), theme = null,
  now = () => globalThis.performance?.now?.() ?? 0, perf = globalThis.performance, ui = screens, worker = createWorkerBridge()} = {}) {
  const timing = createStartupTiming({now});
  timing.mark('script');
  const app = {
    phase: 'starting', message: strings.app.starting, error: null, fatal: null,
    actor: null, device: null, subject: null, defaultRoom: DEFAULT_ROOM, dev: null,
    rooms: new Map(),          // roomId → {session, entries, entryKeys, readSeq, order, statuses}
    current: null, roomOpen: false, draft: new Map(),
    invites: [], adoptFailed: new Map(), dismissed: new Set(), lobbyDue: true, lobbyTick: 0, lobbyRetryAt: null, pendingWelcomeRefs: {set: new Set(), complete: true},
    filebox: null, boxOpen: false, boxTab: 'attachments', boxRefresh: 0, pendingJump: null,   // 오른쪽 파일 칸: 첨부 탭(#544 D) + 파일보관함 iframe(config.json filebox)
    consentPrompted: new Set(),                      // AI 참여 동의 시트를 이 페이지 세션에서 자동으로 띄운 방(#544 E)
    relayRooms: null,                                // 릴레이가 이 기기를 멤버라고 한 방 집합(GET /v2/rooms) — 로컬 전용 방 판정용, 받기 전엔 null
    roomOrder: [], orderEditing: false,              // 대화 목록 고정 순서(이 기기 localStorage, #480 A · 릴레이 room-order v1 동기화 #715)
    notice: null, logs: [], offlineAt: null, tick: null,
    stored: false,                                   // #766 B: 참여한 방이 이 기기에 저장돼 있다 — 릴레이 응답 전에 저장분으로 먼저 그린다
    // 기기 셀프서비스(#574 PR 2b): /v2/me 본문(정책 revision·내 기기), 등록 화면 모드, 승인할 후보, 🔔 메모.
    me: null, meTick: 0,
    enroll: {mode: 'operator', nextPostAt: 0, expiresAt: null},
    syncSuspended: false,   // #869: 403 동안 방별 폴링·/v2/watch 멈춤
    fatalWipe: false,       // #868: 시작 실패(init_multi 거부) 화면에 저장소 지우기 버튼
    candidates: [], candidateRevision: null, dismissedCandidates: new Set(), notes: [],
  };
  const identity = createIdentityStore({storage});
  const relay = createRelay({fetch: fetchImpl, onOffline: down => { app.offlineAt = down ? clock() : null; render(); }});
  // 미리보기 사이트 목록(#690 계약 v2): 세션당 한 번 GET /v2/preview/sites. 오기 전·실패면 폴백(v1 = x.com 링크·x status 카드).
  const previewSites = createPreviewSites({fetch: fetchImpl});
  // room-order v1(#715): 대화방 순서를 사람 단위로 릴레이와 맞춘다. 기기 ID 가 정해진 뒤(startDevice) 만든다.
  // 네트워크는 화면을 막지 않는다 — 채택으로 순서가 바뀌면 onChange 가 다시 그린다.
  let orderSync = null;
  const createOrderSync = () => createRoomOrderSync({
    transport: {get: () => relay.getRoomOrder(app.device), put: (rooms, base) => relay.putRoomOrder(app.device, rooms, base)},
    getLocal: () => app.roomOrder,
    setLocal: order => { app.roomOrder = order; writeRoomOrder(storage, app.device, order); },
    onChange: render, log: logLine,
  });
  // nickname v1(#1077): 사람 닉네임은 릴레이 전체 공통. 지난번 받은 표로 먼저 그리고(오프라인 시작), 기기 ID 가 정해진 뒤 동기화를 만든다.
  setNicknames(readNicknames(storage));
  setNicknameOwners(readNicknameOwners(storage)); // v1.1: 봇 주인 표 — 주인이 정한 봇 이름도 오프라인 시작부터
  let nicknameSync = null;
  const createNickSync = () => createNicknameSync({
    transport: {get: () => relay.getNicknames(app.device), put: nickname => relay.putNickname(app.device, nickname),
      putOwned: (actor, nickname) => relay.putActorNickname(app.device, actor, nickname)},
    getLocal: currentNicknames,
    setLocal: table => { setNicknames(table); writeNicknames(storage, table); },
    getOwners: currentNicknameOwners,
    setOwners: table => { setNicknameOwners(table); writeNicknameOwners(storage, table); },
    onChange: () => { renameSenders(); render(); }, log: logLine,
  });
  /**
   * 닉네임 표가 바뀌면 이미 받은 글의 보낸이 이름(글을 받을 때 한 번 계산해 둔 senderName)을 다시 계산한다 — 말풍선·목록 미리보기
   * 서명에 senderName 이 들어 있어 다음 그리기에서 그 행만 바뀐다(새로고침 없이).
   */
  function renameSenders() {
    for (const R of app.rooms.values()) for (const e of R.entries) if (e.sender) e.senderName = displayName(e.sender);
  }
  const knownKey = () => `hande:rooms:${app.device}`;
  const readKnown = () => { try { const v = JSON.parse(storage.getItem(knownKey()) || '[]'); return Array.isArray(v) ? v.filter(r => ROOM.test(r)) : []; } catch (_) { return []; } };
  const writeKnown = () => storage.setItem(knownKey(), JSON.stringify([...app.rooms.keys()]));
  const markerKey = () => `hande:fresh-marker:${IDENTITY_DATABASE}`;
  // console.info, not debug: DevTools hides debug by default and a field report then shows nothing (2026-10-19).
  const logLine = line => { app.logs.push(`${clock(true)} ${line}`); if (app.logs.length > 500) app.logs.shift(); console.info('[hande]', line); };
  // #1064: 모든 방이 같이 쓰는 「지난 상태줄 … 넘김」 요약 — 앱 전체에서 1분에 한 줄.
  const skipLog = createSkipLogSummary({log: logLine});

  // ---- rendering (coalesced); the phase is re-derived right before each paint ----
  let scheduled = false;
  /** 파일 칸 열고 닫기. 처음에는 닫혀 있다 — 폰은 화면 전체, PC 는 대화 위 오른쪽, 1280 부터는 세 번째 열(styles.css). */
  function toggleBox() { app.boxOpen = !app.boxOpen; render(); }
  /** 파일 칸 「첨부」 행 → 그 방을 열고 그 말풍선으로 스크롤(#544 D). 이동은 paint 뒤에 한다(pendingJump). */
  function openAttachmentFromBox(file) {
    if (!app.rooms.has(file.roomId)) return;
    app.pendingJump = {roomId: file.roomId, key: file.key};
    openRoomScreen(file.roomId);
  }

  function render() {
    if (scheduled) return;
    scheduled = true;
    queueMicrotask(() => { scheduled = false; updatePhase(); paint(); noteFirstScreen(); });
  }
  /** 시작 화면을 처음 벗어난 그리기에서 구간별 소요를 한 줄 남긴다(#766 I). 그 뒤의 그리기에서는 아무것도 하지 않는다. */
  function noteFirstScreen() {
    if (timing.finished || app.phase === 'starting') return;
    // #766 B: 방 목록(/v2/rooms) 응답 전에 그린 대화 화면은 저장분이다 — 줄에서 구분되게 화면 이름을 달리 남긴다.
    const summary = timing.finish(app.phase === 'ready' && app.dev?.state.enrolled !== true ? 'stored' : app.phase);
    if (!summary) return;
    app.startup = summary;
    logLine(startupLine(summary));
    // 「스크립트」 구간이 리다이렉트·HTML·파일 받기·실행 중 어디였는지 브라우저 타이밍으로 한 줄 더(여기서 한 번만 읽는다).
    // 읽지 못하면(옛 브라우저·API 없음) 줄을 남기지 않는다 — readStartupNetwork 는 던지지 않는다.
    app.startupNet = startupNetworkLine(readStartupNetwork({performance: perf, navigator: globalThis.navigator,
      scriptAt: summary.stages.find(s => s.name === 'script')?.at}));
    if (app.startupNet) logLine(app.startupNet);
  }
  function updatePhase() {
    if (app.phase === 'fatal' || app.phase === 'needsActor' || !app.dev?.state.started) return;
    const enrolled = app.dev.state.enrolled;
    app.phase = enrolled === false ? 'enroll' : (enrolled === true || relay.offline || app.stored) ? 'ready' : 'starting';
    if (app.phase === 'starting') app.message = strings.app.starting;
  }
  const status = (text, tone = 'info') => ui.setStatus(root, text, tone);
  /** 클립보드 복사. 시트 안에서는 ui 가 결과로 토스트(「복사했습니다」)를 띄우므로 성공 여부를 돌려준다. */
  async function copy(text) {
    try { await navigator.clipboard.writeText(text); status(strings.app.copied, 'ok'); return true; }
    catch (_) { status(strings.app.copyFailed, 'warn'); return false; }
  }
  /**
   * 방의 종류: 알림 방 목록(alertRooms)에 있거나 서비스 봇이 있으면 알림만 오는 방, 에이전트와 둘이 쓰면 에이전트 개인방, 그 밖(가족 · 사람끼리)은 사람 방.
   * 목록 행의 둘레 표지(알림만 오는 방은 종)와 방 머리의 부제가 같은 값을 쓴다.
   */
  const roomKind = (roomId, roster) => (alertRooms.has(roomId) || roster.some(isServiceDevice) ? 'service' : roster.some(isAgentDevice) && isOneToOne(roster) ? 'agent' : 'person');
  function roomRow(roomId) {
    const R = app.rooms.get(roomId), S = R.session.state;
    const halted = S.halted ? {...S.halted} : null;
    const last = R.entries.filter(e => e.kind === 'text' || e.kind === 'attachment').at(-1);
    // 미리보기: 마크다운 기호를 걷어낸 한 줄, 첨부는 [사진]/[파일](내용 판별 결과) — 패밀리챗 목록과 같은 모양(#480 A).
    // #834: 에이전트 답 끝의 스킬 줄(`📘 …`)은 미리보기에서 뺀다 — 말풍선에서도 본문이 아니라 칩이다.
    const body = last ? (last.kind === 'attachment' ? (last.image ? strings.rooms.photoPreview : strings.rooms.filePreview) : (last.isAgent ? splitSkills(last.body).body : last.body)) : '';
    // status-v1(#560): 에이전트가 일하는 중이면 그 최신 「⏳ Working …」 줄 — 목록에서 미리보기 자리에 보인다(오너 2026-10-30).
    // 안 읽음·정렬·미리보기 원본(entries)은 그대로다.
    const working = halted ? null : (visibleStatuses(R.statuses).at(-1)?.text ?? null);
    // #870: 열린 [답변 필요] 카드·「직접 답변」(§7 · §7.1)이 있으면 목록에 「답변 필요」 — Waiting/Working 줄보다 앞선다.
    // #1039(§10.6): 열린 질문이 여럿이면 「답변 필요 N」, 미리보기는 가장 오래된 것(묻힌 것이 먼저 보이게).
    // §7.3(2026-12-22): 미리보기 자리에는 「하나만 선택 · 3개」 같은 설명이 아니라 질문 글이 온다.
    const turns = halted ? [] : openTurns(R.entries);
    const answer = turns.length > 0 ? {...turns[0], total: turns.length, question: turnQuestion(turns[0], R.entries)} : null;
    const kind = roomKind(roomId, S.roster);
    return {roomId, name: roomLabel(roomId), working, answer,
      // 1:1 방은 상대가 한 명뿐이라 「이름: 」 접두를 빼고 내용만(2026-10-26 오너).
      preview: last ? previewLine(isOneToOne(S.roster) ? '' : last.senderName, body) : (S.joined ? strings.rooms.noMessages : strings.rooms.pendingPreview),
      time: last?.ts ? relativeTime(last.ts, Date.now()) : '', unread: isUnread(R.entries, R.readSeq) && !(app.roomOpen && app.current === roomId),
      // 에이전트가 말을 마쳤는지는 마지막 글의 시각으로 가늠한다(#1233). 알림 방의 글은 올라오면 끝난 말이다(#1244).
      lastAgent: last?.isAgent === true && kind !== 'service', lastAt: last?.ts ?? null,
      muted: S.muted === true,
      state: halted ? 'halted' : S.joined ? 'joined' : 'pending', members: participantCount(S.roster), order: R.order,
      // 둘레 표지(2026-12-22): 이 방에 둘러앉은 이들 — 나를 맨 앞에, 사람 · 에이전트 단위로 최대 다섯.
      kind, seats: ringSeats(S.roster, {device: app.device, actor: app.actor})};
  }
  /** 대화 목록에서 방 하나를 옮긴다 — 화면은 즉시, 저장은 이 기기 localStorage(패밀리챗 moveRoomInList) + 릴레이 PUT(#715, 백그라운드). */
  function moveRoomInList(roomId, toIndex, focus = null) {
    const visibleIds = orderRooms(listedRoomIds(app.rooms).map(roomRow), app.roomOrder).map(r => r.roomId);
    const next = moveRoom(visibleIds, roomId, toIndex, app.roomOrder);
    if (!next) return;
    app.roomOrder = next;
    writeRoomOrder(storage, app.device, next);
    orderSync?.changed().catch(() => {});   // 409 → 서버 순서 채택 후 onChange 로 다시 그린다
    render();
    if (focus) queueMicrotask(() => ui.focusRoomOrderControl(root, roomId, focus));
  }
  /** 방 알림 켜기/끄기 — 화면은 바로 바뀌고, 릴레이가 거절하면 되돌리며 알린다(iOS AppModel.setMuted 와 같은 결). */
  async function toggleMute(roomId) {
    const R = app.rooms.get(roomId);
    if (!R || typeof R.session.state.muted !== 'boolean') return;
    const next = !R.session.state.muted;
    const ok = await R.session.setMuted(next);
    status(ok ? (next ? strings.chat.mutedDone : strings.chat.unmutedDone) : strings.chat.muteFailed, ok ? 'ok' : 'warn');
  }
  /** #869: 409 device_exists 가 「같은 ID, 다른 지문」인지 — /v2/me 의 기록 지문이 이 기기 지문과 실제로 다를 때만 'fingerprint'. */
  function takenReason(fingerprint) {
    const norm = v => String(v ?? '').toLowerCase().replace(/[^0-9a-f]/g, '');
    const theirs = norm(recordOf(app.me, app.device)?.fingerprint), mine = norm(fingerprint);
    return theirs && mine && theirs !== mine ? 'fingerprint' : null;
  }
  function toggleOrderEdit() { app.orderEditing = !app.orderEditing; render(); }
  function paint() {
    const D = app.dev?.state;
    if (app.phase === 'fatal') {
      // The last log lines ride along so a screenshot is a complete field report (no DevTools).
      const tail = app.logs.slice(-6).join('\n');
      const record = tail || app.device ? `\n\n${tail ? `최근 기록:\n${tail}\n` : ''}기기 ${app.device ?? '?'}` : '';
      ui.renderFatal(root, {title: strings.app.fatalTitle, detail: app.fatal + record, onRetry: () => location.reload(),
        onWipe: D ? confirmWipe : app.fatalWipe ? confirmWipeStores : null, wipeLabel: D ? null : strings.fatal.wipeStores});
      return;
    }
    if (app.phase === 'needsActor') { ui.renderActorSetup(root, {onSubmit: chooseActor, error: app.error, busy: false}); return; }
    if (app.phase === 'starting' || !D) { ui.renderStarting(root, {message: app.message}); return; }
    if (app.phase === 'enroll') {
      const reg = app.dev.registration(app.subject);
      ui.renderEnroll(root, {deviceId: app.device, actor: app.actor, fingerprint: D.fingerprint, subject: app.subject,
        registrationJson: JSON.stringify(reg, null, 1), waiting: true, lastCheckedAt: app.lastCheckedAt ?? null,
        mode: app.enroll.mode, expiresAt: app.enroll.expiresAt, takenReason: takenReason(D.fingerprint),
        onCopy: () => copy(JSON.stringify(reg, null, 1)), onCheck: () => refresh().then(render),
        onOpenApprove: null, onWipe: confirmWipe, error: app.error,
        // #1021: 체인에 오른 적 없는 기기만 — 잘못 넣은 이름을 등록 전에 고친다.
        onRechoose: canRechooseActor(app.me, app.device, app.enroll.mode) ? confirmRechoose : null,
        actorMismatch: enrollActorMismatch(app.me, app.device, app.actor, app.enroll.mode)});
      return;
    }
    // 닫힌 방(room_closed)은 목록에서 뺀다(2026-12-07 오너) — 열려 있으면 방 화면은 그대로.
    const rows = orderRooms(listedRoomIds(app.rooms).map(roomRow), app.roomOrder);
    // #1233: 다른 일이 없어도 말을 마친 때에 상태가 바뀌게 그 순간에 한 번 다시 그린다.
    clearTimeout(app.speechTimer);
    const speechEnd = ui.nextSpeechEnd(rows);
    if (speechEnd !== null) app.speechTimer = setTimeout(render, speechEnd + 50);
    // #760 후속: watch 가 정상 응답한 시각(변화 없음 포함)도 「동기화」 시각이다 — 방별 폴링이 60 s 안전망일 때 줄이 멈춰 보이지 않게.
    const anySynced = [...[...app.rooms.values()].map(R => R.session.state.syncedAt), app.watchAliveAt].filter(Boolean).sort().at(-1) ?? app.lastCheckedAt ?? null;
    const list = {
      rooms: rows, currentRoomId: app.roomOpen ? app.current : null,
      onSelect: openRoomScreen, onOpenMenu: openMenu, onOpenJoin: openJoin, onOpenCreate: openCreate, onOpenBox: toggleBox,
      orderEditing: app.orderEditing, orderSynced: orderSync !== null && !orderSync.state.disabled, onToggleOrderEdit: toggleOrderEdit, onMoveRoom: moveRoomInList,
      sync: {lastSyncAt: anySynced, offlineSince: app.offlineAt, reconnecting: relay.offline},
      notice: app.notice, deviceLabel: app.device,
      invites: inviteRows(), candidates: candidateRows(), notes: noteRows(), onOpenNotify: openNotify,
    };
    const R = app.roomOpen && app.current ? app.rooms.get(app.current) : null;
    const room = R ? (() => {
      const S = R.session.state, roomId = app.current;
      return {roomId: app.current, name: roomLabel(app.current), kind: roomKind(app.current, S.roster), members: S.roster.slice(), agents: callableAgents(S.roster), joined: S.joined, halted: S.halted ? {...S.halted} : null,
        timeline: R.entries, draft: app.draft.get(app.current) ?? '', boxOpen: app.boxOpen,
        // status-v1(#560): 에이전트 「⏳ Working …」 임시 말풍선 — 타임라인 맨 아래, entries 밖(안 읽음·미리보기 제외).
        statuses: visibleStatuses(R.statuses).map(st => ({sender: st.sender, senderName: displayName(st.sender), text: st.text})), onSend: sendText, onAttach: sendAttachment, onOpenAttachment: e => e.load(), onRetryPreview: loadPreview,
        onBack: () => { app.roomOpen = false; render(); }, onOpenInvite: openInvite, onOpenMembers: openInvite, onOpenBox: toggleBox,
        consentRequired: consentRequired(R), onOpenConsent: () => openConsentSheet(app.current),
        // 입력 중 신호(#562): 글이 있으면 「입력 중」(3초에 한 번), 비우면 해제. 릴레이 응답은 보지 않는다.
        onDraft: text => { app.draft.set(app.current, text); writeDraft(storage, app.device, app.current, text); R.session.typing(text.trim().length === 0); },
        // 입력 중(#562) → 4차 1a(#954 ⑥) 활동 줄: 타임라인 맨 아래 「쩡이 입력 중」(에이전트는 「생각하는 중」). 머리글에는 없다.
        typingPeople: typingPeople(S.typing, {device: app.device, actor: app.actor}).map(p => ({...p, isAgent: isAgentDevice(p.sender)})),
        // 방별 알림(mute.go): 같은 사람의 모든 기기에 한 값. null(옛 릴레이·아직 모름)이면 방 머리에 단추가 없다.
        muted: S.joined && !S.halted ? S.muted : null, onToggleMute: () => toggleMute(app.current),
        // #837: 글 보내기는 작성창을 잠그지 않는다(말풍선이 「보내는 중」을 보인다) — 잠그는 것은 첨부 전송뿐.
        // #813: 릴레이와 어긋난 방(room.js S.diverged)은 머리 아래 안내를 둔다 — 알리기만 한다.
        // #980: 동기화가 멈춘 방(room.js S.stall.shown)도 같은 자리에 — 어긋남이 먼저.
        notice: S.diverged ? {text: strings.room.relayDiverged, tone: 'warn'} : S.stall?.shown ? {text: strings.room.syncStalled, tone: 'warn'} : null, sending: S.transferring, onRetrySend: entry => retrySend(roomId, entry), onDiscardSend: entry => discardSend(roomId, entry),
        // #766 B: 저장분으로 먼저 그린 방은 첫 sync 시도가 끝날 때까지 작성창·선택지를 잠근다(room.js S.live — 보내기 전제는 예전 그대로).
        syncing: S.joined && !S.halted && !S.live,
        // 에이전트 선택지(#620): open·answered 인 에이전트 글만. 카드의 [보내기]는 작성창과 같은 sendText 로 줄마다 `"N. 라벨"`(#624)을 보낸다
        // (보내는 중이거나 AI 동의 전이면 false — 카드는 선택을 지킨 채 다시 열린다).
        choices: choiceStates(app.current, R, {sending: S.transferring, disabled: !S.joined || Boolean(S.halted) || !S.live}),
        // 「내 차례」 도크(4차 1b · #954 ④): 열린 카드·직접 답변이 화면 밖일 때 입력창 위 한 줄. 정지된 방은 없다(목록 「답변 필요」와 같다).
        // #1039(§10.6): 열린 질문이 여럿이면 도크에 오래된 것부터 쌓는다.
        turns: S.halted ? [] : openTurns(R.entries),
        onQuote: quoteIntoDraft,
        // 보고서 「공유」(오너 2026-12-07): 시스템 공유 시트 대신 내 한데 방 중 하나에 보고서를 내 글로 보낸다. 지금 방과 보낼 수 없는 방은 뺀다.
        shareTargets: shareTargets(rows, roomId), onShareReport: shareReport,
        // 링크·미리보기 카드 대상(#690): 사이트 목록이 오면 링크 집합이 바뀌고(key), 링크가 있는 말풍선만 다시 그려진다.
        links: previewSites.current,
        // #1039(§10.3): §10 질문의 답은 답장 인용 v2(`> 이름 #seq: [답변 필요] …` + 빈 줄)로 어느 질문의 것인지 싣는다. §9 질문은 지금 글 그대로.
        onChoose: (numbers, labels, question) => sendText(composeQuoted({name: question?.name, seq: question?.multi ? question.seq : null,
          question: {kind: 'choice', mode: question?.mode, count: question?.count}, body: composeChoice(numbers, labels)})),
        // #1009(규격 §9.2): 카드의 [답변 안 함] — 질문 인용 줄 + `답변 안 함` 을 내 글로 보낸다(내 다른 기기에서도 같이 닫히고,
        // 에이전트는 어느 질문을 닫는지 글만으로 안다 — 인용 없이 나가면 지금 하던 일에 대한 말로 읽혔다).
        // #1039(§10.3): §10 질문이면 번호 붙은 인용, §9 질문이면 옛 인용 줄(composeDismiss — seq 가 없을 때 composeQuoted 가 대신 부른다).
        onDismiss: (question) => sendText(composeQuoted({name: question?.name, seq: question?.multi ? question.seq : null, question, body: DISMISS_TEXT})),
        // 허락 카드(#1058): 「허락」·「거절」은 손으로 치는 것과 같은 `승인 n`/`거절 n` 을 작성창과 같은 sendText 로 보낸다(봇 무변경).
        onApprove: (number, allow) => sendText(composeApprovalReply(number, allow)),
        // 연결 끊김 띠: 릴레이에 닿지 않는 동안 방 머리 아래에. 목록 머리에는 글자 한 줄만 있다(syncLine).
        offline: Boolean(relay.offline || app.offlineAt),
        attachmentPending: R.session.attachmentPending ? {size: 0, onRetry: () => sendAttachment(null)} : null};
    })() : null;
    // 파일 칸(#544 D): 「첨부」 탭은 항상, 파일보관함 탭은 config.json 이 있을 때만. 첨부 목록은 화면 타임라인에서 매 paint 다시 센다.
    const box = {
      open: app.boxOpen, tab: app.filebox ? app.boxTab : 'attachments',
      attachments: collectAttachments(app.rooms, {roomLabel}),
      filebox: app.filebox ? {url: app.filebox.url, title: app.filebox.title, refresh: app.boxRefresh} : null,
      onToggle: toggleBox, onTab: tab => { app.boxTab = tab === 'filebox' ? 'filebox' : 'attachments'; render(); },
      onRefresh: () => { app.boxRefresh += 1; render(); },
      onOpen: openAttachmentFromBox, onDownload: e => e.load(),
    };
    ui.renderShell(root, {list, room, box});
    // 파일 칸에서 고른 첨부로 이동 — 방 화면이 그려진 뒤에만(새 방이면 mount 가 맨 아래로 내린 뒤 덮어쓴다).
    if (app.pendingJump && app.roomOpen && app.current === app.pendingJump.roomId) {
      const {key} = app.pendingJump; app.pendingJump = null;
      if (!ui.jumpToEntry(root, key)) status(strings.chat.lastSent.notLoaded, 'warn');
    }
  }

  // ---- timeline per room ----
  /** entry 키 → 선택지 상태(agent-choices.js §2). 저장하지 않고 매 paint 타임라인에서 다시 센다. closed 는 넣지 않는다. */
  function choiceStates(roomId, R, {sending, disabled}) {
    const out = new Map();
    // #1039: 방 전체를 한 번 훑는다(§10.4) — 글마다 따로 부르면 훑기가 글 수만큼 돈다. §10 질문(multi)은 카드 머리에 `Q<seq>`, 답에 번호 인용.
    const states = choiceStatesOf(R.entries);
    const turns = openTurns(R.entries);
    const multi = new Set(turns.filter(t => t.multi).map(t => t.key));
    R.entries.forEach((e, i) => {
      if (!(e.isAgent || e.isService) || e.kind !== 'text') return;   // 서비스 봇(플릿 알림 ok/hold)도 명시 블록 카드(§6.1)
      const st = states.get(i) ?? null;
      // 4차 1b(#954 ④): 답(또는 「답변 안 함」)이 이 기기가 아닌 내 다른 기기에서 왔으면 접힌 줄에 「다른 기기에서 보냄」.
      // #1009: 답은 바로 다음 글이 아닐 수 있다 — choiceState 가 준 그 글의 위치(by)를 본다.
      const elsewhere = st?.state === 'answered' || st?.state === 'dismissed' ? sentElsewhere(R.entries[st.by]) : false;
      if (st) out.set(e.key, {...st, id: `${roomId}\u0000${e.key}`, sending, disabled, elsewhere, multi: multi.has(e.key), seq: e.seq ?? null});
    });
    // 허락 카드(#1058, iOS AgentApproval.states 와 같은 판정): 봇의 `⚠️ 승인 필요 #n` 글은 상태와 상관없이 카드로 그린다(닫힌 요청도 「더는 답할 수 없는 요청」).
    // 요청 글에는 선택지 블록이 없으므로 같은 키를 덮어써도 선택 카드를 잃지 않는다.
    for (const [i, st] of approvalStatesOf(R.entries)) {
      const e = R.entries[i];
      out.set(e.key, {state: 'approval', approval: st.request, approvalState: st.state, allowed: st.allowed, id: `${roomId}\u0000${e.key}`, sending, disabled});
    }
    // 직접 답변(§7.1 · §10): 선택 카드가 없는 에이전트·알림 봇 글의 열린 「직접 답변」 줄 → 「내 차례」 카드(답 쓰기). §10 에서는 여럿일 수 있다.
    if (!R.session.state.halted) {
      for (const turn of turns) {
        if (turn.kind === 'ask' && !out.has(turn.key)) out.set(turn.key, {state: 'ask', ask: turn.ask, id: `${roomId}\u0000${turn.key}`, disabled, multi: turn.multi, seq: turn.seq});
      }
    }
    return out;
  }
  /** 답으로 판정된 글(choiceState 의 by)을 이 기기가 아닌 곳에서 보냈는가. */
  function sentElsewhere(entry) {
    return Boolean(entry?.sender) && entry.sender !== app.device;
  }
  /**
   * 「답 쓰기」(4차 1b): 질문을 작성창 맨 앞에 인용한다 — 이미 있으면 두 번 넣지 않는다. 결과 글을 돌려준다.
   * #1039(§10.3 · §10.6): §10 질문이면 답장 인용 v2 `> 이름 #seq: [직접 답변] 질문` + 빈 줄(어느 질문의 답인지 번호가 따라간다), §9 질문이면 `> 질문` 한 줄.
   * @param {string | {ask: string, seq?: number|null, name?: string, multi?: boolean}} question
   */
  function quoteIntoDraft(question) {
    const q = typeof question === 'string' ? {ask: question} : (question ?? {});
    const quote = q.multi && q.seq
      ? composeQuoted({name: q.name, seq: q.seq, question: {kind: 'ask', ask: q.ask}, body: ''})
      : `> ${String(q.ask ?? '').replace(/[ \t\n]+/g, ' ').trim()}\n`;
    const draft = app.draft.get(app.current) ?? '';
    const next = draft.startsWith(quote) ? draft : `${quote}${draft}`;
    app.draft.set(app.current, next);
    writeDraft(storage, app.device, app.current, next);
    return next;
  }
  function addEntry(roomId, m) {
    const R = app.rooms.get(roomId);
    if (!R) return null;
    // status-v1(#560): 보낸이의 다음 일반 메시지(답·첨부)가 오면 그 보낸이의 작업 상태 말풍선은 끝난다.
    if (m.sender && m.kind !== 'system') clearStatusOnMessage(R.statuses, m.sender, m.seq);
    const key = m.key ?? (m.seq !== null && m.seq !== undefined ? `seq-${m.seq}` : `sys-${R.entries.length}`);
    // #837: 내 send 가 확정한 글(local 이 붙어 온다)은 새 줄을 만들지 않고 그 「보내는 중」 말풍선을 제자리에서 확정한다.
    if (m.local && !m.state && settleOutgoing(roomId, R, m, key)) return null;
    if (R.entryKeys.has(key)) return null;
    R.entryKeys.add(key);
    const entry = {key, kind: m.kind, seq: m.seq ?? null, sender: m.sender ?? '', senderName: m.sender ? displayName(m.sender) : '',
      isMe: isMine(m.sender, {device: app.device, actor: app.actor}), isAgent: m.sender ? isAgentDevice(m.sender) : false, isService: m.sender ? isServiceDevice(m.sender) : false, body: m.text ?? '', ts: m.ts ?? null,
      size: m.size ?? 0, image: null, replay: !!m.replay, load: m.load ?? null, fileName: m.fileName ?? null, dims: mediaDims(m.dims),
      previewFailed: false, previewBusy: false,
      // #837 전송 상태: 'sending'(릴레이 응답 대기) · 'failed'(전송 안 됨 — 다시 보내기). 확정된 글·남의 글은 null. 메모리에만 — 새로고침 뒤에는 없다.
      state: m.state ?? null, local: m.state ? m.local ?? null : null};
    R.entries.push(entry);
    R.entries.sort((a, b) => (a.seq ?? Infinity) - (b.seq ?? Infinity) || 0);
    // 안 읽음은 readSeq 로 판정한다(#541) — 새로고침 뒤 다시 들어오는 보관 이력이 N 배지를 켜지 않게. 열린 방이면 바로 본 것.
    if (app.roomOpen && app.current === roomId) markRoomRead(roomId);
    // 미리보기(attachment-view.js: 한도 안, 내용 판별만). 실패는 entry.previewFailed 로 남아 말풍선의 「다시 시도」가 다시 부른다(#544 B).
    loadPreview(entry);
    render();
    return entry;
  }
  /**
   * #837: 릴레이가 받은 내 글(m.local) → 같은 local 의 「보내는 중」 말풍선을 확정한다(키는 그대로 두어 화면 행이 제자리에 남는다).
   * 그 seq 가 이미 타임라인에 있으면(겹쳐 받음) 보내는 중 말풍선을 지운다 — 어느 쪽이든 말풍선은 하나. 짝이 없으면 false(보통 글로 넣는다).
   */
  function settleOutgoing(roomId, R, m, key) {
    const entry = R.entries.find(e => e.local === m.local && e.state === 'sending');
    if (!entry) return false;
    if (R.entryKeys.has(key)) removeEntry(R, entry);
    else {
      R.entryKeys.add(key);
      Object.assign(entry, {seq: m.seq ?? null, ts: m.ts ?? entry.ts, replay: !!m.replay, state: null, local: null});
      R.entries.sort((a, b) => (a.seq ?? Infinity) - (b.seq ?? Infinity) || 0);
      if (app.roomOpen && app.current === roomId) markRoomRead(roomId);
    }
    render();
    return true;
  }
  function removeEntry(R, entry) {
    const at = R.entries.indexOf(entry);
    if (at >= 0) R.entries.splice(at, 1);
    R.entryKeys.delete(entry.key);
  }
  const loadPreview = createPreviewLoader({createUrl: (bytes, type) => URL.createObjectURL(new Blob([bytes], {type})), onChange: render});

  // ---- rooms ----
  function newSession(roomId) {
    return createRoomSession({room: roomId, device: app.device, database: databaseFor(roomId), worker, relay, storage, on: {
      change: () => { mergeRelayRead(roomId); render(); },
      message: m => addEntry(roomId, m),
      status: m => { const R = app.rooms.get(roomId); if (R && applyStatus(R.statuses, m)) render(); },
      log: logLine,
      notice: (text, tone) => status(text, tone),
      synced: () => render(),
    }, skipLog});
  }
  /** Open (and remember) a room; `from`/`replace`/`startSeq` as room.js open(). */
  async function ensureRoom(roomId, opts = {}) {
    let R = app.rooms.get(roomId);
    if (R && !opts.replace) return R;
    if (R) { R.session.stop(); app.rooms.delete(roomId); }
    const session = newSession(roomId);
    R = {session, entries: [], entryKeys: new Set(), statuses: createStatusBoard(), readSeq: readReadSeq(storage, app.device, roomId), order: app.rooms.size,
      consented: readConsent(storage, app.device, roomId)};   // AI 참여 동의(#544 E) — 이 기기·이 방
    app.rooms.set(roomId, R); writeKnown();
    // 새로고침 뒤에도 쓰던 글이 남는다(#480 B) — 메모리 초안이 없을 때만 저장분을 올린다.
    if (!app.draft.has(roomId)) { const saved = readDraft(storage, app.device, roomId); if (saved) app.draft.set(roomId, saved); }
    try {
      if (app.watching) session.setPollInterval(SAFETY_POLL_MS);   // #755 2a: watch 가 도는 중에 열린 방
      await session.open(opts);
      await session.activate({connect: opts.connect !== false});
    } catch (error) { app.rooms.delete(roomId); writeKnown(); throw error; }
    render();
    return R;
  }
  function openRoomScreen(roomId) {
    if (!window.matchMedia?.('(min-width: 1280px)').matches) app.boxOpen = false;   // 파일 칸이 대화를 덮는 폭에서는 닫고 대화를 보인다. 세 열이면 그대로 둔다
    if (!app.rooms.has(roomId)) return;
    app.current = roomId; app.roomOpen = true; markRoomRead(roomId); render();
    promptConsentOnce(roomId);
  }
  // ---- AI 참여 동의(#544 E 선택지 3): 명단에 에이전트가 있고 이 기기의 동의 기록이 없으면 방을 처음 열 때 시트, 동의 전 작성창 잠금 ----
  const consentRequired = R => needsConsent({roster: R.session.state.roster, consented: R.consented});
  /** 페이지 세션에서 방마다 한 번만 자동으로 띄운다 — 「나중에」를 눌렀으면 게이트의 「안내 보기」로만 다시 연다. */
  function promptConsentOnce(roomId) {
    const R = app.rooms.get(roomId);
    if (!R || !consentRequired(R) || app.consentPrompted.has(roomId)) return;
    app.consentPrompted.add(roomId);
    openConsentSheet(roomId);
  }
  function openConsentSheet(roomId) {
    const R = app.rooms.get(roomId);
    if (!R) return;
    ui.openConsentSheet(root, {agentNames: agentsIn(R.session.state.roster).map(displayName), direct: isOneToOne(R.session.state.roster), onClose: () => {},
      onConsent: () => {
        R.consented = true;
        if (!writeConsent(storage, app.device, roomId)) logLine(`동의 저장 실패(${roomId}) — 이번 화면에서만 유효`);
        status(strings.consent.done, 'ok'); render();
      }});
  }
  /**
   * 이 방을 화면 타임라인의 마지막 seq 까지 봤다(iOS LocalPrefs.markRead — 줄어들지 않음, 이 기기 localStorage).
   * 릴레이에도 알린다(#571 B, `POST /read`) — 같은 사람의 다른 기기에서 N 배지가 꺼지도록.
   */
  function markRoomRead(roomId) {
    const R = app.rooms.get(roomId);
    if (!R) return;
    R.readSeq = writeReadSeq(storage, app.device, roomId, latestSeq(R.entries), R.readSeq);
    R.session.markRead(R.readSeq);
  }
  /** 릴레이가 아는 같은 사람(actor)의 읽음 위치(#571 B, `GET /events` read_seq)를 이 기기 값과 합친다 — 다른 기기에서 읽었으면 여기서도 배지가 꺼진다. */
  function mergeRelayRead(roomId) {
    const R = app.rooms.get(roomId);
    if (!R) return;
    const relaySeq = R.session.state.readSeq;
    if (Number.isSafeInteger(relaySeq) && relaySeq > R.readSeq) R.readSeq = writeReadSeq(storage, app.device, roomId, relaySeq, R.readSeq);
  }

  // ---- phases ----
  async function boot() {
    if (!globalThis.Worker || !globalThis.WebAssembly || !globalThis.indexedDB) { fatal(strings.app.workerUnavailable); return; }
    const config = await loadConfig();
    timing.mark('config');
    if (typeof config.defaultRoom === 'string' && ROOM.test(config.defaultRoom)) app.defaultRoom = config.defaultRoom;
    app.filebox = fileboxConfig(config.filebox, {defaultTitle: strings.box.tabFilebox});
    const id = identity.read();
    if (!id) { app.phase = 'needsActor'; render(); return; }
    await startDevice(id);
  }
  function fatal(detail) { app.phase = 'fatal'; app.fatal = detail; render(); }
  async function chooseActor(actor) {
    try {
      const id = identity.choose(actor.trim());
      app.error = null;
      await startDevice(id);
    } catch (error) { app.error = strings.actor?.invalid ?? error.message; render(); }
  }
  const dbExists = async name => { try { return (await indexedDB.databases()).some(d => d.name === name); } catch (_) { return false; } };
  const deleteDb = name => new Promise(resolve => { const r = indexedDB.deleteDatabase(name); r.onsuccess = r.onerror = r.onblocked = () => resolve(); });
  /** Identity + lobby stores only (never a room store): recreatable from the legacy room database or afresh. */
  async function wipeIdentityStores() {
    // The unlock cache (#766 C1) goes with the store it opens: wrapping key and wrapped keys together.
    for (const name of [IDENTITY_DATABASE, `${IDENTITY_DATABASE}-history`, IDENTITY_UNLOCK_DATABASE, LOBBY_DATABASE, `${LOBBY_DATABASE}-history`]) await deleteDb(name);
    storage.removeItem(markerKey());
    for (const k of Object.keys(storage)) if (k.startsWith('hande:lobby:')) storage.removeItem(k);
  }
  async function startDevice(id) {
    app.actor = id.actor; app.device = id.device;
    app.phase = 'starting'; app.message = strings.app.deriving; render();
    refreshMe().then(render);
    let dev = null;
    // 렌더는 기다리지 않는다 — 폴백으로 먼저 그리고, v2 목록이 오면 다시 그린다(타임라인 스크롤 규칙은 updateTimeline 그대로).
    previewSites.load().then(changed => { if (changed) { logLine(`미리보기 사이트 ${previewSites.current.sites.length}곳(v2${previewSites.current.open ? ' + open' : ''})`); render(); } });
    try {
      // Stage-2 install: the default room's single-store database holds the signer → migrate it.
      const legacy = {database: databaseFor(app.defaultRoom), room: app.defaultRoom};
      const legacyExists = await dbExists(legacy.database);
      logLine(`시작: 기기 ${app.device}, 레거시 DB ${legacy.database} ${legacyExists ? '있음' : '없음'}, 신원 DB 마커 ${storage.getItem(markerKey()) !== null ? '있음' : '없음'}`);
      dev = createDevice({device: app.device, worker, relay, storage, on: {log: logLine}});
      let opened;
      try {
        opened = await dev.start({passphrase: identity.passphrase(), identityDatabase: IDENTITY_DATABASE, legacy, unlockCache: PASSPHRASE_IS_GENERATED});
      } catch (error) {
        // Self-heal (2026-10-19 field failure, #431): the identity store was created under
        // another device id (an earlier run rotated the id while the stores stayed) →
        // `init_multi` is refused. The identity/lobby stores hold nothing a room needs
        // (the enrolled signer lives in the legacy room store or is re-derived), so drop
        // them, go back to the previous id when one is recorded, and start once more.
        if (!/^init_multi 거부/.test(error.message)) throw error;
        logLine(`신원 스토어 복구: ${error.message} — 신원·로비 스토어를 지우고 다시 시작`);
        dev.stop();
        await wipeIdentityStores();
        const prev = identity.restorePrevious();
        if (prev) { app.actor = prev.actor; app.device = prev.device; logLine(`기기 ID 복원: ${prev.restoredFrom} → ${prev.device}`); }
        dev = createDevice({device: app.device, worker, relay, storage, on: {log: logLine}});
        opened = await dev.start({passphrase: identity.passphrase(), identityDatabase: IDENTITY_DATABASE, legacy, unlockCache: PASSPHRASE_IS_GENERATED});
      }
      if (opened.fresh && !opened.migrated && !legacyExists && (storage.getItem(markerKey()) !== null || storage.getItem(`hande:fresh-marker:${legacy.database}`) !== null)) {
        // The stores are new but this browser used this id before (#290): the chain never
        // re-accepts the old id with a new fingerprint — start as a new device id. Only
        // when no legacy store exists: with one, a fresh unmigrated identity is a bug, not a wipe.
        dev.stop();
        await wipeIdentityStores();
        const rotated = identity.rotate();
        status(strings.room.freshStore(rotated.device), 'warn');
        app.actor = rotated.actor; app.device = rotated.device;
        for (const k of Object.keys(storage)) if (k.startsWith('hande:room:') || k.startsWith('hande:rooms:')) storage.removeItem(k);
        dev = createDevice({device: app.device, worker, relay, storage, on: {log: logLine}});
        opened = await dev.start({passphrase: identity.passphrase(), identityDatabase: IDENTITY_DATABASE, unlockCache: PASSPHRASE_IS_GENERATED});
      }
      if (opened.fresh && !opened.migrated && legacyExists) throw new Error(`신원 이전 실패: ${legacy.database}가 있는데 이전되지 않았습니다`);
      storage.setItem(markerKey(), '1');
      app.dev = dev;
      timing.mark('identity');
      app.roomOrder = readRoomOrder(storage, app.device);
      orderSync = createOrderSync();
      nicknameSync = createNickSync();
      if (opened.migrated) logLine(`신원 이전: ${legacy.database} → ${IDENTITY_DATABASE}`);
      // #766 C1: 금고를 어떻게 열었는지 — 값이 아니라 경로 이름만 남긴다.
      if (opened.unlock) logLine(strings.app.identityUnlock(opened.unlock));
      // #1060: 브라우저가 옛 워커 스크립트를 캐시에서 띄웠으면(페이지와 판이 다름) 한 줄 남긴다. 판을 알리지 않는
      // 대역(테스트)은 undefined 라 건너뛴다. 진단 요약의 worker: 줄은 복사 때의 값을 다시 읽는다.
      const workerBuild = worker.buildOf?.(WORKER);
      if (workerBuild !== undefined && workerBuild !== EXPECTED_WORKER_BUILD) logLine(strings.app.workerBuildMismatch(workerBuild, EXPECTED_WORKER_BUILD));
      app.roomOpen = false;
      // Known rooms open first (their own 4 s polling); the default room is always known.
      const known = new Set(readKnown()); if (opened.migrated || known.size === 0) known.add(app.defaultRoom);
      // #752: 방마다 릴레이 왕복이 직렬로 쌓이지 않게 동시성 상한 안에서 연다(시작 순서 = known 순서).
      const bootStarted = Date.now();
      // #766 B: 먼저 저장분만 연다(릴레이 왕복 없음). 참여한 방이 저장돼 있으면 그것으로 먼저 그리고, 방별 첫 sync 와 그 뒤의
      // refresh(/v2/me·/v2/rooms …)는 예전과 같은 순서로 뒤에서 돈다. 저장분이 없으면(첫 실행 등) 예전처럼 다 끝난 뒤에 그린다.
      const boot = await openRoomsLimited(known, roomId => ensureRoom(roomId, {connect: false}),
        {onError: (roomId, error) => logLine(`방 ${roomId} 열기 실패: ${error.message}`)});
      // #978 C: 넓은 화면에서 먼저 열린 방(app.current)은 혼자 먼저 연결한다 — 밀린 글이 많은 다른 방들과 워커를 나누지 않게.
      const connectRooms = () => currentFirst(app.rooms.values(), isCurrentRoom, R => R.session.connect());
      app.stored = [...app.rooms.values()].some(R => R.session.state.joined);
      if (!app.stored) await connectRooms();
      logLine(`방 ${boot.opened}개 열림(실패 ${boot.failed}) — ${Date.now() - bootStarted} ms`);
      timing.mark('rooms');
      if (window.matchMedia?.('(min-width: 900px)').matches && listedRoomIds(app.rooms).length) { app.current = listedRoomIds(app.rooms)[0]; app.roomOpen = true; markRoomRead(app.current); promptConsentOnce(app.current); }
      if (app.stored) {
        render();
        // 순서는 예전 그대로 둔다: 방별 첫 sync 가 끝나기 전에는 refresh(탭 복귀·「지금 동기화」)가 시작되지 않는다.
        connecting = true;
        await connectRooms();
        connecting = false;
        logLine(`저장분으로 먼저 그림 — 방 동기화까지 ${Math.round(now())} ms`);
        // 그 사이 명단에 에이전트가 들어왔으면(동의 필요) 보고 있는 방의 안내를 예전처럼 한 번 띄운다.
        if (app.roomOpen && app.current) promptConsentOnce(app.current);
      }
      await refresh();
      app.tick = setInterval(() => refresh().catch(() => {}), TICK_MS);
      // #755 2a: 방별 4초 폴링 대신 기기 단위 /v2/watch 대기 — 바뀐 방만 즉시 sync. 미지원·오류면 4초로 되돌린다(watch-loop.js).
      if (!app.watchLoop) {
        app.watchLoop = createWatchLoop({
          relay, device: () => app.device,
          targets: () => [...app.rooms.values()].filter(R => R.session.state.started && !R.session.state.halted)
            .map(R => ({room: R.session.room, after: R.session.state.relaySeq})),
          onChanged: rooms => syncRooms(rooms.map(id => app.rooms.get(id)).filter(Boolean)),
          onMode: on => {
            app.watching = on;
            for (const R of app.rooms.values()) R.session.setPollInterval(on ? SAFETY_POLL_MS : DEFAULT_POLL_MS);
            logLine(on ? '즉시 전달(/v2/watch) 사용 — 방별 폴링은 60초 안전망' : '방별 4초 폴링');
          },
          onAlive: () => { app.watchAliveAt = clock(true); render(); },
          log: logLine,
        });
        if (!app.syncSuspended) app.watchLoop.start();   // #869: 첫 refresh 가 403 이었으면 재개 때 시작한다
      }
      render();
    } catch (error) {
      // #868: 신원·레거시 스토어를 열지 못해 멈추면(init_multi 거부) app.dev 가 없어 「이 기기 지우기」도 없다 — 다시 시도해도
      // 같은 레거시를 다시 넘기므로 되풀이된다. 이 브라우저의 한데 저장소를 지우고 새 기기 ID 로 시작하는 길을 따로 준다.
      // legacy_* 단계는 브라우저 기능 문제가 아니라 예전 기기 저장소를 열 수 없는 것이라 문구를 나눈다.
      const refusedInit = /^init_multi 거부/.test(error.message);
      const stage = error.stage ?? (/^init_multi 거부: (\S+)/.exec(error.message)?.[1] ?? null);
      app.fatalWipe = refusedInit;
      if (refusedInit) { try { dev?.stop(); } catch (_) { /* 워커가 스토어를 쥐고 있으면 지우기(deleteDatabase)가 막힌다 */ } }
      const lead = refusedInit && /^legacy_/.test(stage ?? '') ? strings.app.legacyStoreUnavailable
        : /worker|boot|init_multi/.test(error.message) ? strings.app.workerUnavailable : strings.app.storageUnavailable(error.message);
      fatal(lead.includes(error.message) ? lead : `${lead}\n\n[${error.message}]`);   // 빈 줄 앞은 읽을 글, 뒤는 운영자에게 보낼 기록(ui.js renderFatal)
    }
  }
  /**
   * Device-level refresh (iOS AppModel.refresh): relay room list (403 = not enrolled yet →
   * enrollment screen), lobby Welcomes for rooms this device has not joined (auto-join or
   * invite card), lobby key replenish once enrolled.
   */
  let refreshing = false, connecting = false;   // connecting(#766 B): 저장분으로 먼저 그린 뒤 방별 첫 sync 가 도는 동안
  async function refresh() {
    if (refreshing || connecting || !app.dev?.state.started) return;
    // #869: 체인이 이 기기를 폐기했다 — 다시 승인될 수 없으니 릴레이에 더 묻지 않는다(「이 기기 지우기」만 남는다).
    if (app.enroll.mode === 'revoked') { render(); return; }
    refreshing = true;
    try {
      const meDue = app.meTick++ % ME_EVERY_TICKS === 0;
      if (meDue) await refreshMe();
      let listed;
      try { listed = await app.dev.rooms(); } catch (error) { logLine(`방 목록 실패: ${error.message}`); listed = undefined; }
      timing.mark('listing');   // 첫 번째 것만 남는다 — 저장분이 없으면 이 응답이 와야 시작 화면을 벗어난다(#766 B)
      app.lastCheckedAt = clock(true);
      if (listed === null) {
        // 403: not on the chain yet — post this device into the relay's candidate mailbox for a sibling to approve
        // (#574), or keep waiting for the operator. Returns the rooms list once the chain carries this device.
        // #869: 그동안 열린 방들의 폴링과 /v2/watch 는 멈춘다 — 폐기된 기기가 방마다 거부당하는 요청을 쏟지 않게.
        suspendRoomSync('체인에 활성 기기가 아님(403)');
        listed = await enrollTick(!meDue);
        if (!Array.isArray(listed)) { render(); return; }
      }
      if (Array.isArray(listed)) {
        await resumeRoomSync();
        app.relayRooms = new Set(listed.filter(r => r.member && ROOM.test(r.room)).map(r => r.room));
        const fresh = listed.filter(r => r.member && !r.closed && ROOM.test(r.room) && !app.rooms.has(r.room)).map(r => r.room);
        await openRoomsLimited(fresh, roomId => ensureRoom(roomId),
          {onError: (roomId, error) => logLine(`방 ${roomId} 열기 실패: ${error.message}`)});
        // 목록을 불러올 때(시작·로그인·탭 복귀·틱) 대화방 순서 GET — 최소 60초 간격, 기다리지 않는다(#715 규칙 1).
        orderSync?.pull().catch(() => {});
        // 닉네임 표도 같은 때(최소 60초 간격, 기다리지 않음 — #1077).
        nicknameSync?.pull().catch(() => {});
      }
      await discoverLobbyWelcomes();
      if (++app.lobbyTick % LOBBY_EVERY_TICKS === 0 || (app.lobbyRetryAt !== null && Date.now() >= app.lobbyRetryAt)) app.lobbyDue = true;
      if (app.lobbyDue) {
        // While a lobby Welcome is still unadopted, the package it was built from keeps its
        // secret (#517): precisely by `key_package_ref` when the relay reports it, otherwise
        // by not pruning at all while any Welcome without a ref is pending (#1134 — not only after a
        // failed adoption: a family device never auto-adopts). Minting is unaffected.
        const refs = app.pendingWelcomeRefs;
        try {
          const report = await app.dev.replenish(LOBBY_TARGET, {prune: lobbyPrune(refs), protect: refs.set});
          if (report) { app.lobbyDue = false; app.lobbyRetryAt = report.graceUntil ?? null; }   // #616: prune the graced ones once their grace ends
        }
        catch (error) { logLine(`로비 키 보충 실패: ${error.message}`); }
      }
      await discoverCandidates();
      try { await rescanSiblings(); } catch (error) { logLine(`빠진 방 재탐색 실패: ${error.message}`); }
      await processSiblingInvites();
    } finally { refreshing = false; render(); }
  }
  // ---- device self-service (#574 PR 2b) ----
  /** GET /v2/me → app.me (subject · policy_revision · my devices). An old relay gives only {subject}; 404 (access off) gives null. */
  async function refreshMe() {
    try {
      const info = await relay.meInfo();
      app.me = info;
      if (typeof info?.subject === 'string') app.subject = info.subject;
    } catch (error) { logLine(`/v2/me 실패: ${error.message}`); }
  }
  /**
   * #869: 실행 중에 403(체인에 활성 기기 아님 — 폐기·미등록)이 오면 열린 방의 폴링과 기기 단위 /v2/watch 를 멈춘다. 방 스토어와
   * 페이지 상태는 그대로 두고, 다시 활성이 되면(방 목록이 돌아오면) resumeRoomSync 가 방마다 connect()(첫 sync + 폴링)로 잇는다.
   */
  function suspendRoomSync(why) {
    if (app.syncSuspended) return;
    app.syncSuspended = true;
    app.watchLoop?.stop();
    for (const R of app.rooms.values()) R.session.pause();
    logLine(`방 동기화 멈춤 — ${why}`);
  }
  async function resumeRoomSync() {
    if (!app.syncSuspended) return;
    app.syncSuspended = false;
    logLine('방 동기화 재개 — 체인에 이 기기가 활성');
    await openRoomsLimited([...app.rooms.values()], R => R.session.connect());
    app.watchLoop?.start();
  }
  /**
   * Enrollment tick on the 403 path. Refreshes /v2/me (unless this tick already did) — when the chain now lists this
   * device as active, re-asks the rooms list and hands it back so the same refresh continues into the ready phase.
   * Otherwise (re-)posts the candidate: first time, and again ~5 min before the 10-min TTL runs out. 404 → the relay has
   * no self-service (old relay / access disabled): operator flow, never asked again. 409 device_exists → id-taken.
   * 403 first_device_out_of_band → operator flow, re-checked every few minutes in case a sibling got enrolled meanwhile.
   */
  async function enrollTick(refreshMeFirst) {
    const E = app.enroll, now = Date.now();
    if (refreshMeFirst) await refreshMe();
    const mine = recordOf(app.me, app.device);
    if (mine?.status === 'revoked') {
      // #869: 폐기된 기기 ID 는 다시 승인되지 않는다 — 후보를 올리지 않고 「승인 대기」·주기 확인도 하지 않는다.
      if (E.mode !== 'revoked') logLine('이 기기는 체인에서 폐기됨 — 후보 게시·승인 대기를 멈춘다(「이 기기 지우기」 뒤 새로 등록)');
      E.mode = 'revoked'; E.expiresAt = null; E.nextPostAt = Infinity;
      return null;
    }
    if (mine?.status === 'active') {
      try {
        const listed = await app.dev.rooms();
        if (Array.isArray(listed)) { logLine('체인에 이 기기가 올라왔다 — 대화 화면으로'); E.mode = 'operator'; E.expiresAt = null; return listed; }
      } catch (error) { logLine(`방 목록 실패: ${error.message}`); }
    }
    if (E.mode === 'id-taken' || app.dev.state.selfService.unsupported || now < E.nextPostAt) return null;
    let r;
    try { r = await app.dev.postCandidate(); } catch (error) { logLine(`후보 게시 실패: ${error.message}`); return null; }
    const mode = enrollModeFrom(r.status, r.body);
    if (mode !== E.mode) logLine(`등록 화면 모드 ${E.mode} → ${mode} (${relay.describe(r.status, r.body)})`);
    E.mode = mode;
    if (r.status === 201) {
      E.expiresAt = app.dev.state.selfService.posted?.expiresAt ?? null;
      E.nextPostAt = E.expiresAt ? E.expiresAt - CANDIDATE_REPOST_MARGIN_MS : now + CANDIDATE_REPOST_MARGIN_MS;
      logLine(`후보 게시: 다른 기기의 승인을 기다린다(정책 revision ${r.body?.policy_revision ?? '?'}, 만료 ${E.expiresAt ? clock(true, new Date(E.expiresAt)) : '?'})`);
    } else if (r.status === 409) { E.expiresAt = null; E.nextPostAt = Infinity; }
    else if (r.status === 404) { E.expiresAt = null; logLine('릴레이에 기기 셀프서비스 없음 — 운영자 등록 흐름'); }
    else { E.expiresAt = null; E.nextPostAt = now + CANDIDATE_REPOST_MARGIN_MS; }
    return null;
  }
  /** Candidate mailbox (every tick while this device may approve): same-actor rows only, minus the ones ignored this page session. */
  async function discoverCandidates() {
    if (!app.me || !canApprove(app.me, app.device)) { app.candidates = []; return; }
    let list;
    try { list = await app.dev.listCandidates(); } catch (error) { logLine(`기기 후보 조회 실패: ${error.message}`); return; }
    if (!list) { app.candidates = []; return; }
    app.candidateRevision = Number.isSafeInteger(list.policy_revision) ? list.policy_revision : null;
    const rows = candidatesFor(list, app.actor).filter(c => !app.dismissedCandidates.has(c.device_id));
    for (const c of rows) if (!app.candidates.some(x => x.device_id === c.device_id)) logLine(`새 기기 승인 요청: ${c.device_id} (지문 ${c.fingerprint.slice(0, 8)}…)`);
    app.candidates = rows.map(c => ({...(app.candidates.find(x => x.device_id === c.device_id) ?? {}), ...c}));
  }
  function candidateRows() {
    return app.candidates.map(c => ({deviceId: c.device_id, actor: c.actor, fingerprint: c.fingerprint, expiresAt: Number.isFinite(c.expires_at) ? c.expires_at * 1000 : null,
      createdAt: Number.isFinite(c.created_at) ? c.created_at * 1000 : null,
      busy: !!c.busy, message: c.message ?? null,
      onApprove: () => openRelayApprove(c.device_id),
      onIgnore: () => { app.dismissedCandidates.add(c.device_id); app.candidates = app.candidates.filter(x => x.device_id !== c.device_id); render(); }}));
  }
  /**
   * Approve a mailbox candidate: recompute the fingerprint locally from signing_key (policy_fingerprint) and refuse when it
   * differs from what the relay relayed, then the approve sheet's compare step (relay mode) → signApproval → POST.
   */
  async function openRelayApprove(deviceId) {
    const c = app.candidates.find(x => x.device_id === deviceId);
    if (!c || c.busy) return;
    let fingerprint;
    try { fingerprint = await app.dev.policyFingerprint(c.signing_key); }
    catch (error) { c.message = strings.candidates.signFailed(error.message); render(); return; }
    if (fingerprint !== c.fingerprint) {
      c.message = strings.candidates.mismatch;
      logLine(`후보 ${deviceId} 지문 불일치: 릴레이 ${c.fingerprint} ≠ 로컬 ${fingerprint} — 승인하지 않음`);
      render();
      return;
    }
    // 디자인 2차-A §A1: 기기 카드에 요청·만료 시각(카운트다운 없음). 「다릅니다」는 후보를 무시 목록에 넣고, 「진단 기록 복사」는 🔔 과 같은 보고서.
    ui.openApproveSheet(root, {mode: 'relay',
      candidate: {deviceId, fingerprint, createdAt: Number.isFinite(c.created_at) ? c.created_at * 1000 : null, expiresAt: Number.isFinite(c.expires_at) ? c.expires_at * 1000 : null},
      onApprove: () => approveViaRelay(c, fingerprint),
      onReject: () => { logLine(`후보 ${deviceId} 지문 다름(사용자 판단) — 승인하지 않음`); app.dismissedCandidates.add(deviceId); app.candidates = app.candidates.filter(x => x.device_id !== deviceId); render(); },
      onCopyDiagnostics: copyDiagnostics, onClose: () => {}});
  }
  async function approveViaRelay(c, fingerprint) {
    c.busy = true; c.message = null; render();
    try {
      let base = app.candidateRevision ?? app.me?.policy_revision ?? null;
      for (let attempt = 0; attempt < 2; attempt++) {
        if (!Number.isSafeInteger(base) || base < 1) throw new Error(strings.room.candidateMissing('base_revision'));
        const args = approvalArgs(c, base);
        let signature;
        try { signature = await app.dev.signApproval(JSON.stringify(args)); }
        catch (error) { throw new Error(strings.candidates.signFailed(error.message)); }
        const r = await app.dev.postApproval(approvalEvidence(args, signature, fingerprint, app.device));
        if (r.status === 201) {
          logLine(`${c.device_id} 승인 → 체인 revision ${r.body?.revision ?? '?'} (approved_by ${r.body?.approved_by ?? app.device})`);
          app.candidates = app.candidates.filter(x => x.device_id !== c.device_id);
          status(strings.candidates.approved(c.device_id), 'ok');
          await refreshMe();
          queueSiblingInvites(c.device_id);
          return;
        }
        if (r.status === 409 && r.body?.error === 'stale_revision' && attempt === 0) {
          logLine(`${strings.candidates.stale} (revision ${base} → ${r.body.revision ?? '?'})`);
          base = Number.isSafeInteger(r.body.revision) ? r.body.revision : null;
          if (base === null) { await refreshMe(); base = app.me?.policy_revision ?? null; }
          continue;
        }
        const limit = r.status === 400 ? policyLimit(r.body) : null;
        if (limit) throw new Error(strings.candidates.limit(limit.limit, limit.max));
        throw new Error(strings.candidates.rejected(r.body?.detail || relay.describe(r.status, r.body)));
      }
    } catch (error) { c.message = error.message; logLine(`${c.device_id} 승인 실패: ${error.message}`); throw error; }
    finally { c.busy = false; render(); }
  }
  const roomsView = () => [...app.rooms.entries()].map(([roomId, R]) => { const S = R.session.state; return {roomId, joined: S.joined, halted: S.halted, pending: S.pending, roster: S.roster, synced: S.syncedAt !== null}; });
  /** After approving a sibling: remember the rooms it should join; the queue is worked at the end of every refresh. */
  function queueSiblingInvites(target) {
    const rooms = siblingInviteRooms(roomsView(), target);
    if (!rooms.length) return;
    if (!writeSiblingQueue(storage, app.device, enqueueSiblingInvites(readSiblingQueue(storage, app.device), target, rooms, Date.now()))) logLine('형제 기기 초대 대기열 저장 실패 — 이번 화면에서만 시도');
    logLine(`형제 기기 ${target} 초대 대기열: ${rooms.join(', ')}`);
  }
  /**
   * #616 rescan (owner D1–D3): while the app is open, at most every 6 h, find the rooms my other *active* devices are
   * missing and feed them to the same queue (lobby-key budget, 24 h progress TTL). Rooms a device was removed from by
   * commit (relay `excluded_rooms`) are skipped; an older relay without that field turns the rescan off for that device.
   * One inviter per room: the lowest device ID of mine in it invites now, the others only if it is still missing 30 min on.
   */
  async function rescanSiblings() {
    if (rescanOff(storage, app.device)) return;
    const siblings = siblingDevices(app.me, app.device);
    if (!siblings.length) return;
    const state = readRescanState(storage, app.device);
    const now = Date.now();
    if (!rescanDue(state, now)) return;
    const excluded = new Map();
    for (const target of siblings) excluded.set(target, (await app.dev.lobbyStatusOf(target))?.excluded ?? null);
    const turn = siblingRescanTurn({rooms: roomsView(), device: app.device, siblings, excluded, state, now});
    if (!turn.ready) return;   // a joined room has not synced yet this session — its roster may be stale
    writeRescanState(storage, app.device, turn.state);
    const skipped = siblings.filter(t => excluded.get(t) === null);
    if (skipped.length) logLine(`빠진 방 재탐색: 릴레이가 제외 목록을 주지 않아 건너뜀 — ${skipped.join(', ')}`);
    if (!turn.enqueue.length) return;
    let queue = readSiblingQueue(storage, app.device);
    for (const {target, rooms} of turn.enqueue) {
      queue = enqueueSiblingInvites(queue, target, rooms, now, {origin: 'rescan'});
      logLine(`빠진 방 재탐색: ${target} → ${rooms.join(', ')}`);
    }
    if (!writeSiblingQueue(storage, app.device, queue)) logLine('형제 기기 초대 대기열 저장 실패 — 이번 화면에서만 시도');
  }
  /**
   * Sibling invites (#574): a freshly approved device publishes its lobby keys only on its next tick, so the first
   * invite usually fails with noKeyPackage — keep the room queued and retry next tick.
   * #616: each invite spends one of the sibling's lobby keys (cap 8), so a turn tries only as many rooms as the
   * sibling has keys live (`GET /v2/lobby/status`); with none it waits (`recheckAt`) instead of collecting 404s.
   * The queue gives up only after SIBLING_INVITE_TTL_MS without progress, with a 🔔 note.
   */
  async function processSiblingInvites() {
    const queue = readSiblingQueue(storage, app.device);
    if (!queue.length) return;
    const now = Date.now();
    const {live, expired} = splitSiblingQueue(queue, now);
    for (const e of expired) {
      logLine(`형제 기기 ${e.target} 초대 포기(진행 없이 ${Math.round(SIBLING_INVITE_TTL_MS / 3_600_000)}시간): ${e.rooms.join(', ')}`);
      if (e.origin !== 'rescan') addNote(`sibling-expired:${e.target}`, strings.candidates.siblingGaveUp(e.target, e.rooms.map(roomLabel).join(', ')), 'warn');   // #616: the rescan retries on its own
    }
    const next = [];
    const rescanned = {devices: new Set(), rooms: 0};
    const noKey = target => strings.room.noKeyPackage(target);
    for (const e of live) {
      const {entry, invited, failed} = await siblingInviteTurn(e, {
        now,
        lobbyStatus: () => app.dev.lobbyStatusOf(e.target),
        roomState: roomId => { const S = app.rooms.get(roomId)?.session.state; return S ? {joined: S.joined, halted: S.halted, pending: S.pending, roster: S.roster} : null; },
        invite: roomId => app.rooms.get(roomId).session.invite(e.target),
        retryable: [noKey(e.target), strings.room.pendingCommit, strings.room.commitRaced],
        noKey: noKey(e.target),
      });
      for (const roomId of invited) {
        logLine(strings.candidates.siblingInvited(e.target, roomId));
        status(strings.candidates.siblingInvited(e.target, roomLabel(roomId)), 'ok');
      }
      if (e.origin === 'rescan' && invited.length) { rescanned.devices.add(e.target); rescanned.rooms += invited.length; }
      for (const {roomId, error} of failed) {
        logLine(`형제 기기 ${e.target} 초대 실패(${roomId}, 포기): ${error.message}`);
        if (e.origin !== 'rescan') addNote(`sibling-failed:${e.target}:${roomId}`, strings.candidates.siblingFailed(e.target, roomLabel(roomId), error.message), 'danger');
      }
      if (entry && entry.recheckAt && entry.recheckAt !== e.recheckAt) logLine(`형제 기기 ${e.target} 초대용 키 없음 — ${entry.rooms.length}개 방은 키가 보충되면 이어서`);
      if (entry) next.push(entry);
    }
    writeSiblingQueue(storage, app.device, next);
    if (rescanned.rooms) addNote(`sibling-rescan:${now}`, strings.candidates.siblingRescanned(rescanned.devices.size, rescanned.rooms), 'info');
  }
  function addNote(key, text, tone = 'info') {
    if (app.notes.some(n => n.key === key)) return;
    app.notes.push({key, text, tone});
    render();
  }
  function noteRows() {
    return app.notes.map(n => ({key: n.key, text: n.text, tone: n.tone, onDismiss: () => { app.notes = app.notes.filter(x => x.key !== n.key); render(); }}));
  }
  /** 「내 기기」 sheet (#574 E5): my chain records + grant/release registrar via sign_roles → POST /v2/devices/roles. */
  const devicesView = () => (Array.isArray(app.me?.devices) ? rolesActions(app.me, app.device) : null);
  function openDevices() {
    ui.openDevicesSheet(root, {view: devicesView(), onGrant: id => setRoles(id, true), onRelease: id => setRoles(id, false), onClose: () => {}});
  }
  async function setRoles(targetId, grant) {
    let base = app.me?.policy_revision ?? null;
    for (let attempt = 0; attempt < 2; attempt++) {
      const target = recordOf(app.me, targetId);
      if (!target) throw new Error(strings.devices.empty);
      if (!Number.isSafeInteger(base) || base < 1) throw new Error(strings.room.candidateMissing('base_revision'));
      const args = rolesArgs(target, nextRoles(target.roles, grant), base);
      let signature;
      try { signature = await app.dev.signRoles(JSON.stringify(args)); }
      catch (error) { throw new Error(strings.candidates.signFailed(error.message)); }
      const r = await app.dev.postRoles(rolesEvidence(args, signature, app.device));
      if (r.status === 201) {
        logLine(`${targetId} roles=${JSON.stringify(args.roles)} → 체인 revision ${r.body?.revision ?? '?'}`);
        status(strings.devices.done(targetId, grant), 'ok');
        await refreshMe(); render();
        return devicesView();
      }
      if (r.status === 409 && r.body?.error === 'stale_revision' && attempt === 0) {
        logLine(`${strings.candidates.stale} (revision ${base} → ${r.body.revision ?? '?'})`);
        await refreshMe();   // the target's current roles may have moved too — re-read before re-signing
        base = Number.isSafeInteger(r.body.revision) ? r.body.revision : (app.me?.policy_revision ?? null);
        continue;
      }
      throw new Error(strings.devices.rejected(r.body?.detail || relay.describe(r.status, r.body)));
    }
    return devicesView();
  }
  /**
   * 탭·온라인·bfcache 복귀 직후 한 번(#544 A): ⚙ 「지금 동기화」와 같은 경로를 조용히 — 기기 refresh 뒤 방별 sync({quiet}).
   * refresh 의 `refreshing`·방의 `S.busy` 가드가 있어 폴링과 겹쳐도 안전하다. 시작 전·지운 뒤(dev.stop)에는 아무것도 하지 않는다.
   */
  async function resumeSync() {
    if (!app.dev?.state.started) return;
    logLine('복귀 동기화(탭·온라인·페이지 복귀)');
    // #616: a backgrounded tab's timers stop, so its lobby keys (consumed by a sibling's invites meanwhile) were
    // replenished only after the next adopted Welcome — 15 h later on 2026-10-30. Top up on every return.
    app.lobbyDue = true;
    // #978 C: 보고 있던 방은 기기 refresh(왕복 여러 번)를 기다리지 않고 먼저 혼자 따라잡는다(시작 때도 방별 sync 가 refresh 앞이다).
    const current = app.syncSuspended ? null : [...app.rooms.values()].find(isCurrentRoom);
    if (current) await current.session.sync({quiet: true}).catch(() => {});
    try { await refresh(); } catch (_) { /* refresh 가 자체 로그를 남긴다 */ }
    if (!app.syncSuspended) await syncRooms([...app.rooms.values()].filter(R => R !== current));
    render();
  }
  /** #978 C: 지금 보는 방인가(넓은 화면 첫 방·사용자가 연 방). 목록만 보고 있으면 없다. */
  function isCurrentRoom(R) { return Boolean(app.roomOpen && app.current && R?.session?.room === app.current); }
  /** #978 C: 방 여럿을 조용히 sync — 지금 보는 방이 끼어 있으면 그 방을 먼저 끝내고, 나머지는 예전처럼 한꺼번에. */
  function syncRooms(rooms) {
    return currentFirst(rooms, isCurrentRoom, R => R.session.sync({quiet: true}), {limit: Math.max(1, rooms.length)});
  }
  async function discoverLobbyWelcomes() {
    let welcomes;
    try { welcomes = await app.dev.welcomes(); } catch (error) { logLine(`로비 초대 조회 실패: ${error.message}`); return; }
    const invites = [];
    const refs = {set: new Set(), complete: true};
    // One room can hold several unread Welcomes for this device (the invite before a remove +
    // re-invite stays in the log until the cursor passes it). Only the newest is openable —
    // the older ones' lobby secrets are gone — so adopt per room from the highest seq (#530).
    const newest = new Map();
    for (const w of welcomes) if (ROOM.test(w.room) && Number.isSafeInteger(w.seq) && (!newest.has(w.room) || newest.get(w.room).seq < w.seq)) newest.set(w.room, w);
    for (const w of newest.values()) {
      const R = app.rooms.get(w.room);
      // joined already — the next ack drops it from the list. Not when that local room is an older membership
      // (stuck or halted before this Welcome — removed and re-invited meanwhile): adopt it in place (welcomeReplacesRoom).
      if (R && R.session.joined && !welcomeReplacesRoom(R.session.state, w.seq)) continue;
      if (typeof w.key_package_ref === 'string' && w.key_package_ref) refs.set.add(w.key_package_ref); else refs.complete = false;
      if (app.dismissed.has(w.room) || invites.some(i => i.room === w.room)) continue;
      // Owner devices auto-join, and so does any device whose Welcome came from its own sibling (same actor, active on
      // the chain — #574: the sibling that approved this device invites it into every room it was in).
      if (AUTO_JOIN_ACTORS.has(app.actor) || isSibling(w.from, app.me, app.actor, app.device)) {
        // A failure is not silent — the invite stays in the 🔔 list
        // (and the list card) with its state, where 「다시 시도」 resets the attempt count (#521).
        const failed = app.adoptFailed.get(w.room);
        const exhausted = failed && failed.seq === w.seq && failed.tries >= ADOPT_TRIES;
        if (!exhausted && await adoptWelcome(w)) continue;
        invites.push({room: w.room, seq: w.seq, failed: {...app.adoptFailed.get(w.room)}});
      } else invites.push({room: w.room, seq: w.seq});
    }
    // Keep busy/message state of cards still pending.
    app.invites = invites.map(i => ({...(app.invites.find(x => x.room === i.room) ?? {}), ...i}));
    app.pendingWelcomeRefs = refs;
  }
  function adoptFailed(w, reason = null) {
    const prev = app.adoptFailed.get(w.room);
    app.adoptFailed.set(w.room, {seq: w.seq, tries: (prev && prev.seq === w.seq ? prev.tries : 0) + 1, reason: reason ?? prev?.reason ?? null});
  }
  /**
   * Room state = lobby clone → cursor before the Welcome → sync that room (join). The lobby
   * store is opened first: until #517 only `replenish` opened it, so a Welcome discovered on
   * the first refresh of a page (every invite made while the tab was closed) was refused at
   * `open_room(from: 'lobby')`, and the replenish that followed deleted the secret it needed.
   */
  async function adoptWelcome(w) {
    try {
      await app.dev.openLobby();
      // A joined-but-superseded local room is discarded (MLS store + its sealed history) — its group can never read
      // past the remove that preceded this Welcome. Computed before ensureRoom replaces the session.
      const discard = welcomeReplacesRoom(app.rooms.get(w.room)?.session.state, w.seq);
      if (discard) logLine(`옛 멤버십 교체(${w.room}, 로컬 seq ${app.rooms.get(w.room).session.state.relaySeq} → Welcome seq ${w.seq})`);
      const R = await ensureRoom(w.room, {from: 'lobby', replace: true, startSeq: w.seq, discard});
      await R.session.sync({quiet: true});
      if (R.session.joined) { app.adoptFailed.delete(w.room); app.invites = app.invites.filter(i => i.room !== w.room); status(strings.lobby.joined(w.room), 'ok'); app.lobbyDue = true; return true; }
      adoptFailed(w, strings.room.notJoined);
      return false;
    } catch (error) { adoptFailed(w, error.message); logLine(`로비 초대 수락 실패(${w.room}, seq ${w.seq}, ${app.adoptFailed.get(w.room).tries}/${ADOPT_TRIES}): ${error.message}`); return false; }
  }
  /** 수락 / 다시 시도 (목록 카드·🔔 시트): a manual attempt always resets the per-session count. */
  async function acceptInvite(roomId) {
    const invite = app.invites.find(i => i.room === roomId);
    if (!invite || invite.busy) return;
    app.adoptFailed.delete(roomId);
    invite.busy = true; invite.message = null; invite.failed = null; render();
    const ok = await adoptWelcome(invite);
    invite.busy = false;
    if (ok) app.invites = app.invites.filter(i => i.room !== roomId);
    else { invite.failed = {...app.adoptFailed.get(roomId)}; invite.message = strings.lobby.acceptFailed(invite.failed.reason || strings.room.notJoined); }
    render();
  }
  function inviteRows() {
    return app.invites.filter(i => !app.dismissed.has(i.room)).map(i => ({room: i.room, name: roomLabel(i.room), busy: !!i.busy, message: i.message ?? null,
      failed: i.failed && i.failed.tries ? {tries: i.failed.tries, reason: i.failed.reason ?? null} : null,
      onAccept: () => acceptInvite(i.room), onIgnore: () => { app.dismissed.add(i.room); render(); }}));
  }
  /** 🔔 시트의 「진단 기록 복사」: 최근 기록 200줄 + 기기·방 상태 요약을 클립보드로 — DevTools 없이 원인 보고(#535). */
  function copyDiagnostics() {
    skipLog.flush({force: true});   // #1064: 아직 묶여 있는 건너뛴 수도 복사본에 들어가게
    const rooms = [...app.rooms.entries()].map(([id, R]) => { const S = R.session.state; return `${id}: joined=${S.joined} halted=${!!S.halted} relaySeq=${S.relaySeq} epoch=${S.epoch} pending=${S.pending}` +
      // #980: 멈춤 판정 — 방이 돌고 있는지(started·busy·live)와 멈춤 사유·seq·횟수.
      ` started=${!!S.started} busy=${!!S.busy} live=${!!S.live}` +
      (S.diverged ? ` diverged=${S.diverged.reason}(${S.diverged.relay_epoch}<${S.diverged.local_epoch})` : '') +
      (S.stall ? ` stall=${S.stall.reason}@${S.stall.seq}x${S.stall.count}` : ''); });
    const invites = app.invites.map(i => `${i.room}: seq ${i.seq} ${i.failed ? `failed ${i.failed.tries}x (${i.failed.reason ?? '-'})` : i.busy ? 'busy' : 'new'}`);
    const me = app.me ? `me: subject=${app.me.subject} policy_revision=${app.me.policy_revision ?? '-'} devices=${(app.me.devices ?? []).map(d => `${d.device_id}(${d.status}${d.roles?.length ? ',' + d.roles.join('+') : ''})`).join(' ') || '-'}` : 'me: -';
    const candidates = app.candidates.map(c => `${c.device_id}: fp ${c.fingerprint.slice(0, 8)}… ${c.busy ? 'busy' : c.message ? `error ${c.message}` : 'new'}`);
    // 시작 구간 줄은 기록이 200줄을 넘겨 밀려나도 요약에 남는다(#766 I).
    const startup = app.startup ? `startup: ${startupLine(app.startup)}` : 'startup: -';
    const lines = [`hande web diagnostics ${clock(true)} device=${app.device} actor=${app.actor} enroll=${app.enroll.mode}`, me, startup, 'rooms:', ...rooms, 'invites:', ...invites, 'candidates:', ...candidates, 'log:', ...app.logs.slice(-200)];
    // 「시작 네트워크」 줄은 startup: 바로 아래에 둔다(같은 이유 — 기록에서 밀려나도 요약에 남는다).
    lines.splice(lines.indexOf('rooms:'), 0, app.startupNet ? `startup-net: ${app.startupNet}` : 'startup-net: -');
    // #1060: 지금 도는 워커 판과 이 페이지가 기대하는 판 — 다르면 MISMATCH(강력 새로고침이 필요할 수 있다).
    lines.splice(lines.indexOf('rooms:'), 0, strings.app.workerBuildLine(worker.buildOf?.(WORKER), EXPECTED_WORKER_BUILD));
    return copy(lines.join('\n'));
  }
  function openNotify() { ui.openNotifySheet(root, {invites: inviteRows(), candidates: candidateRows(), notes: noteRows(), onCopyLogs: copyDiagnostics, onClose: () => {}}); }

  // ---- actions ----
  const cur = () => app.rooms.get(app.current)?.session;
  async function guard(run) {
    try { return await run(); }
    catch (error) { status(error.message, 'danger'); throw error; }
  }
  /**
   * 보내기(#837): 누르는 즉시 「보내는 중」 말풍선을 올리고 true — 작성창은 응답을 기다리지 않는다. 릴레이 왕복(sync → 암호화 → POST,
   * room.js send 의 순서 그대로)은 뒤에서 방마다 누른 순서대로 하나씩 돈다. 받으면 그 말풍선이 확정되고, 실패하면 「전송 안 됨」 + 다시 보내기.
   * 보낼 수 없는 방(첫 sync 전 #766 B · 정지 · 미참여 · AI 동의 전)은 말풍선 없이 false — 작성창이 글을 되살린다(예전 그대로).
   * 초안은 작성창이 보내기 직전에 이미 비웠다(ui.js onDraft('')) — 여기서 다시 비우지 않는다(다른 방 초안까지 지우지 않게).
   */
  async function sendText(text) {
    const s = cur();
    if (!s || !text) return false;
    const roomId = app.current, R = app.rooms.get(roomId);
    if (consentRequired(R)) { status(strings.consent.blocked, 'warn'); openConsentSheet(roomId); return false; }
    try { s.checkSend(); } catch (error) { status(error.message, 'danger'); return false; }
    queueSend(roomId, R, text);
    return true;
  }
  /** 「공유할 방」 후보(보고서 공유): 목록 순서 그대로, 지금 방·미참여·정지·첫 sync 전인 방은 뺀다. */
  function shareTargets(rows, currentId) {
    return rows.filter(row => {
      const S = row.roomId !== currentId ? app.rooms.get(row.roomId)?.session.state : null;
      return Boolean(S?.joined && !S.halted && S.live);
    }).map(row => ({roomId: row.roomId, name: row.name, kind: row.kind, seats: row.seats}));
  }
  /**
   * 보고서 「공유」(오너 2026-12-07): 고른 방에 보고서 본문을 내 글로 보낸다 — 작성창 보내기와 같은 queueSend(「보내는 중」 → 확정·「전송 안 됨」).
   * 보낼 수 없는 방(AI 동의 전 · 정지 · 미참여)은 보내지 않고 false. 지금 방에 머문다.
   */
  function shareReport(roomId, text) {
    const R = app.rooms.get(roomId);
    if (!R || !text) return false;
    if (consentRequired(R)) { status(strings.consent.blocked, 'warn'); return false; }
    try { R.session.checkSend(); } catch (error) { status(error.message, 'danger'); return false; }
    queueSend(roomId, R, text);
    status(strings.chat.reportSharedTo(roomLabel(roomId)), 'ok');
    return true;
  }
  let outgoingSeq = 0;
  function queueSend(roomId, R, text) {
    const local = `out-${++outgoingSeq}`;
    const entry = addEntry(roomId, {kind: 'text', key: local, local, state: 'sending', seq: null, sender: app.device, text, ts: Date.now()});
    if (!entry) return;
    // 같은 방의 글은 누른 순서대로 하나씩 — 앞 글의 sync·암호화·POST 가 끝나야 다음 글을 시작한다(순서가 뒤바뀌지 않게).
    R.sendChain = (R.sendChain ?? Promise.resolve()).then(() => deliver(roomId, R, entry));
  }
  async function deliver(roomId, R, entry) {
    if (entry.state !== 'sending' || !R.entries.includes(entry)) return;
    try {
      await R.session.send(entry.body, {local: entry.local});
      // 성공이면 room.js 가 그 글을 local 과 함께 내보내 settleOutgoing 이 확정했다. 그렇지 않으면 보내는 중으로 남기지 않는다.
      if (entry.state === 'sending') { entry.state = 'failed'; render(); }
      markRoomRead(roomId);
    } catch (error) {
      entry.state = 'failed';
      status(error.message, 'danger');
      render();
    }
  }
  /** 「다시 보내기」(#837, iOS AppModel.retry 와 같은 결): 실패한 말풍선을 지우고 같은 글을 새 보내는 글로 맨 아래에 올린다. */
  function retrySend(roomId, entry) {
    const R = app.rooms.get(roomId);
    if (!R || entry?.state !== 'failed' || !R.entries.includes(entry)) return;
    if (consentRequired(R)) { status(strings.consent.blocked, 'warn'); openConsentSheet(roomId); return; }
    try { R.session.checkSend(); } catch (error) { status(error.message, 'danger'); return; }
    removeEntry(R, entry);
    queueSend(roomId, R, entry.body);
  }
  /** 「삭제」(오너 요청 2026-12-07): 실패한 말풍선을 다시 보내지 않고 지운다. 웹의 실패 글은 메모리에만 있고 자동 재전송도 없어 목록에서 빼면 끝이다. */
  function discardSend(roomId, entry) {
    const R = app.rooms.get(roomId);
    if (!R || entry?.state !== 'failed' || !R.entries.includes(entry)) return;
    removeEntry(R, entry);
    render();
  }
  async function sendAttachment(file) {
    const s = cur();
    if (!s) return;
    if (consentRequired(app.rooms.get(app.current))) { status(strings.consent.blocked, 'warn'); openConsentSheet(app.current); return; }
    try {
      const result = await s.sendAttachment(file);
      status(strings.room.attachmentSent(result.seq, result.size), 'ok');
    } catch (error) { status(error.message, 'danger'); render(); }
  }
  /**
   * 메뉴 — 방 목록 머리에 없는 「행동」만 둔다(오너 2026-12-17 설정 메뉴 정리). 다른 곳에 이미 있는 것은 뺐다:
   * 기기 초대 · 멤버 → 방 머리 「멤버와 초대」, 새 기기 승인 · 내 기기 · 이 기기 지우기 → 설정 「기기」.
   * 앱(iOS · Android)의 같은 단추는 설정 화면을 바로 연다.
   */
  function openMenu() {
    ui.openMenuSheet(root, {items: [
      {label: strings.menu.join, icon: 'join', run: openJoin, testid: 'menu-join'},
      {label: strings.menu.create, icon: 'plus', run: openCreate, testid: 'menu-create'},
      {label: strings.menu.settings, icon: 'menu', run: openSettings, testid: 'menu-settings'},
      {label: strings.menu.sync, icon: 'sync', run: () => refresh().then(() => Promise.all([...app.rooms.values()].map(R => R.session.sync()))).then(render), testid: 'menu-sync'},
    ], onClose: () => {}});
  }
  function openSettings() {
    const reg = JSON.stringify(app.dev.registration(app.subject), null, 1);
    ui.openSettingsSheet(root, {deviceId: app.device, actor: app.actor, fingerprint: app.dev.state.fingerprint, subject: app.subject,
      origin: location.host, policyRevision: app.me?.policy_revision ?? null, onCopyRegistration: () => copy(reg), onOpenApprove: openApprove, onOpenDevices: devicesView() ? openDevices : null, onWipe: confirmWipe, onClose: () => {},
      theme: theme ? theme.get() : null, onTheme: theme ? value => theme.set(value) : null,
      rescan: devicesView() ? !rescanOff(storage, app.device) : null, onRescan: on => { setRescanOff(storage, app.device, !on); logLine(`빠진 방 재탐색 ${on ? '켬' : '끔'}`); },
      nickname: app.actor ? {name: personName(app.actor), supported: !nicknameSync?.disabled} : null, onEditNickname: openNickname,
      bots: nicknameSync && !nicknameSync.disabled ? ownedBots(currentNicknameOwners(), app.actor).map(actor => ({actor, name: botName(actor)})) : [],
      onEditBot: openBotNickname});
  }
  /** #1077 v1.1: 내가 주인인 봇의 이름 바꾸기 — 사람 닉네임과 같은 시트·규칙, 겹침 검사의 「자기」는 그 봇. */
  function openBotNickname(actor) {
    if (!nicknameSync || !app.actor) return;
    const custom = Object.hasOwn(currentNicknames(), actor);
    const failure = r => r.reason === 'not-owner' ? strings.nickname.notOwner
      : r.reason === 'unsupported' ? strings.nickname.unsupported
        : r.reason === 'network' ? strings.nickname.network
          : r.reason === 'invalid' ? strings.nickname.invalid(r.detail) : strings.nickname.rejected(r.detail);
    ui.openNicknameSheet(root, {current: botName(actor), custom, onClose: () => {},
      title: strings.nickname.botTitle(botDefaultName(actor)), hint: strings.nickname.botHint, placeholder: strings.nickname.botPlaceholder,
      onSave: async value => {
        const problem = nicknameProblem(value);
        if (problem) throw new Error(strings.nickname.problem[problem]);
        const taken = nameTakenBy(value, actor, currentNicknames());
        if (taken) throw new Error(strings.nickname.taken(taken));
        const r = await nicknameSync.saveOwned(actor, value);
        if (!r.ok) throw new Error(failure(r));
        status(strings.nickname.botSaved(value), 'ok');
      },
      onReset: async () => {
        const r = await nicknameSync.saveOwned(actor, '');
        if (!r.ok) throw new Error(failure(r));
        status(strings.nickname.resetDone(botDefaultName(actor)), 'ok');
      }});
  }
  /** #1077: 내 닉네임 바꾸기. 규칙·겹침 검사 뒤 PUT — 실패하면 시트 안에 이유를 보인다(던진 문구). */
  function openNickname() {
    if (!nicknameSync || !app.actor) return;
    const custom = Object.hasOwn(currentNicknames(), app.actor);
    const failure = r => r.reason === 'unsupported' ? strings.nickname.unsupported
      : r.reason === 'network' ? strings.nickname.network
        : r.reason === 'invalid' ? strings.nickname.invalid(r.detail) : strings.nickname.rejected(r.detail);
    ui.openNicknameSheet(root, {current: personName(app.actor), custom, onClose: () => {},
      onSave: async value => {
        const problem = nicknameProblem(value);
        if (problem) throw new Error(strings.nickname.problem[problem]);
        const taken = nameTakenBy(value, app.actor, currentNicknames());
        if (taken) throw new Error(strings.nickname.taken(taken));
        const r = await nicknameSync.save(value);
        if (!r.ok) throw new Error(failure(r));
        status(strings.nickname.saved(value), 'ok');
      },
      onReset: async () => {
        const r = await nicknameSync.save('');
        if (!r.ok) throw new Error(failure(r));
        status(strings.nickname.resetDone(Object.hasOwn(peopleNames, app.actor) ? peopleNames[app.actor] : app.actor), 'ok');
      }});
  }
  function openJoin() {
    ui.openJoinSheet(root, {defaultRoom: app.current ?? app.defaultRoom, busy: false, message: null, onClose: () => {}, onSubmit: async roomId => {
      const R = await guard(() => ensureRoom(roomId));
      await guard(() => R.session.publishKeyPackage());
      status(strings.room.keyPackagePublished, 'ok');
    }});
  }
  function openCreate() {
    ui.openCreateSheet(root, {defaultRoom: '', busy: false, message: null, onClose: () => {}, onSubmit: async roomId => {
      const R = await guard(() => ensureRoom(roomId));
      await guard(() => R.session.create());
      status(strings.room.created, 'ok');
      openRoomScreen(roomId);
    }});
  }
  function openInvite() {
    const s = cur();
    if (!s) return;
    const roomId = app.current;
    ui.openInviteSheet(root, {roomId, roomName: roomLabel(roomId), members: s.state.roster.slice(), selfDevice: app.device, busy: false, message: null, onClose: () => {},
      onInvite: async target => { await guard(() => s.invite(target)); status(strings.room.inviteDone(target), 'ok'); },
      onRemove: async target => { await guard(() => s.remove(target)); status(strings.room.removeDone(target), 'ok'); },
      // 릴레이에 없는 로컬 전용 방(참여 요청만·방금 만든 방)과 닫힌 방만 지울 수 있다 — 릴레이 멤버 방은 다음 refresh 에 다시 열리므로 버튼을 두지 않는다.
      onForget: canForget(roomId) ? () => guard(() => forgetRoom(roomId)) : null,
      // 「방 닫기」(2026-12-07): 나(같은 사람)의 기기만 있는 방만 — 닫고 이 기기 목록에서도 바로 지운다.
      onCloseRoom: canCloseRoom(s.state, app.actor, actorOf) ? () => guard(() => closeRoom(roomId)) : null});
  }
  /** 닫힌 방은 릴레이 목록(app.relayRooms)에 남지만 다시 열리지 않는다(refresh 가 closed 를 거른다) — 지워도 된다. */
  function canForget(roomId) {
    return isLocalOnlyRoom(roomId, app.relayRooms) || isClosedRoom(app.rooms.get(roomId)?.session.state);
  }
  async function closeRoom(roomId) {
    const R = app.rooms.get(roomId);
    if (!R || !canCloseRoom(R.session.state, app.actor, actorOf)) throw new Error(strings.closeRoom.hint);
    await R.session.close();
    logLine(`방 ${roomId} 을 닫음(릴레이 close)`);
    await forgetRoom(roomId);
    status(strings.closeRoom.done(roomLabel(roomId)), 'ok');
  }
  /** 로컬 전용 방을 이 기기에서 지운다: 워커 스토어 reset·close → localStorage 키·알려진 목록·순서 → IndexedDB(최선 노력) → 화면. */
  async function forgetRoom(roomId) {
    const R = app.rooms.get(roomId);
    if (!R || !canForget(roomId)) throw new Error(strings.forget.hint);
    const database = databaseFor(roomId);
    try { await R.session.wipe(); } catch (error) { logLine(`방 ${roomId} 스토어 초기화 실패(계속 진행): ${error.message}`); }
    R.session.stop();
    for (const e of R.entries) if (e.image) URL.revokeObjectURL(e.image.url);
    app.rooms.delete(roomId); writeKnown();
    app.draft.delete(roomId); app.consentPrompted.delete(roomId);
    app.roomOrder = app.roomOrder.filter(id => id !== roomId); writeRoomOrder(storage, app.device, app.roomOrder);
    forgetRoomKeys(storage, {device: app.device, room: roomId, database});
    if (app.current === roomId) { app.current = null; app.roomOpen = false; }
    render();
    for (const name of [database, `${database}-history`]) await deleteDb(name);   // close_room 뒤라 보통 바로 지워진다; 막히면 다음 시작에 비어 있는 채로 남는다
    logLine(`방 ${roomId} 을 이 기기에서 지움(${isLocalOnlyRoom(roomId, app.relayRooms) ? '로컬 전용' : '닫힌 방'})`);
    status(strings.forget.done(roomLabel(roomId)), 'ok');
  }
  function openApprove() {
    let candidate = null;
    ui.openApproveSheet(root, {
      onOffer: async json => {
        const c = JSON.parse(json);
        for (const k of ['device_id', 'actor', 'subject', 'signing_key']) if (!(k in c)) throw new Error(strings.room.candidateMissing(k));
        if (!/^[a-f0-9]{64}$/.test(c.signing_key)) throw new Error(strings.room.candidateKeyInvalid);
        // base_revision in the pasted JSON is optional since #574: the relay tells us the current policy revision (GET /v2/me).
        const base = c.base_revision ?? app.me?.policy_revision ?? null;
        if (base === null || base === undefined) throw new Error(strings.room.candidateMissing('base_revision'));
        const fingerprint = await app.dev.policyFingerprint(c.signing_key);
        candidate = {...c, base_revision: base, fingerprint};
        return {deviceId: c.device_id, fingerprint};
      },
      onApprove: async () => {
        if (!candidate) throw new Error('먼저 등록 JSON을 붙여 넣어 지문을 확인하세요');
        const args = approvalArgs(candidate, candidate.base_revision);
        let signature;
        try { signature = await app.dev.signApproval(JSON.stringify(args)); }
        catch (error) { throw new Error(strings.candidates.signFailed(error.message)); }
        const evidence = approvalEvidence(args, signature, candidate.fingerprint, app.device);
        candidate = null;
        logLine(strings.room.approvalSigned);
        return JSON.stringify(evidence, null, 1);
      },
      onClose: () => { candidate = null; },
    });
  }
  function confirmWipe() {
    ui.openConfirmSheet(root, {title: strings.wipe?.title ?? '이 기기 지우기', body: strings.wipe?.warning ?? '', confirmLabel: strings.wipe?.confirm ?? '지우기', tone: 'danger',
      onConfirm: wipeDevice, onClose: () => {}});
  }
  /** #1021: 등록 화면의 「이름 다시 입력」 — 확인 창을 거친다. */
  function confirmRechoose() {
    ui.openConfirmSheet(root, {title: strings.rechoose.title, body: strings.rechoose.warning(app.actor), confirmLabel: strings.rechoose.confirm, tone: 'danger',
      onConfirm: rechooseActor, onClose: () => {}});
  }
  /**
   * #1021: 등록 전 기기의 이름(actor) 다시 고르기. 「이 기기 지우기」는 이름을 남기고 ID 뒷자리만 바꾸므로(#290 rotate), 이름을
   * 잘못 넣으면 앱 안에서 고칠 길이 없었다. 이 기기 ID 가 체인에 오른 적이 없을 때만: 방·신원·로비 스토어와 `hande:*`(신원 포함,
   * 테마 제외)를 지우고 다시 열어 이름 화면으로 간다. 릴레이에는 아무것도 보내지 않는다 — 우편함의 후보는 TTL(10분)로 사라진다.
   * 누르는 순간 `/v2/me` 를 새로 받아 다시 판정하고(그 사이 승인됐을 수 있다), 받지 못하면 하지 않는다.
   */
  async function rechooseActor() {
    let me;
    try { me = await relay.meInfo(); } catch (error) { logLine(`이름 다시 입력 취소: /v2/me 실패 — ${error.message}`); status(strings.rechoose.unavailable, 'warn'); return; }
    app.me = me;
    if (!canRechooseActor(me, app.device, app.enroll.mode)) { logLine('이름 다시 입력 취소: 이 기기가 체인에 있거나 확인할 수 없음'); status(strings.rechoose.unavailable, 'warn'); render(); return; }
    try {
      if (app.tick) clearInterval(app.tick);
      for (const R of app.rooms.values()) { try { await R.session.wipe(); } catch (_) {} }
      app.dev.stop();
      await wipeIdentityStores();
      // 화면 테마(hande:theme)만 남긴다 — 신원(hande:identity)·저장소 암호까지 지워야 다음 시작이 이름 화면이다.
      for (const k of Object.keys(storage)) if (k.startsWith('hande:') && k !== 'hande:theme') storage.removeItem(k);
      identity.clear();
      status(strings.rechoose.done, 'warn');
      setTimeout(() => location.reload(), 1500);
    } catch (error) { status(error.message, 'danger'); }
  }
  /** #868: 시작 실패 화면(app.dev 없음)의 「이 브라우저의 한데 저장소 지우고 새 기기로 시작」 — 확인 창을 거친다. */
  function confirmWipeStores() {
    ui.openConfirmSheet(root, {title: strings.wipe.storesTitle, body: strings.wipe.storesWarning, confirmLabel: strings.wipe.confirm, tone: 'danger',
      onConfirm: wipeLocalStores, onClose: () => {}});
  }
  /**
   * #868: 신원·로비 스토어, 기본 방(레거시) 저장소, 알려진 방 저장소, 이름 규칙에 맞는 나머지 한데 저장소를 지우고 새 기기 ID 로
   * 돌린 뒤 다시 연다. 릴레이에는 아무것도 보내지 않는다(이 기기 ID 는 체인에서 이미 폐기됐거나 다시 쓰지 않는다).
   */
  async function wipeLocalStores() {
    try {
      await wipeIdentityStores();
      const rooms = new Set([...readKnown(), app.defaultRoom].filter(r => ROOM.test(r)));
      for (const r of rooms) { const db = databaseFor(r); for (const name of [db, `${db}-history`]) await deleteDb(name); }
      try { for (const d of await indexedDB.databases()) if (d?.name?.startsWith('family-mls-synthetic-hande-')) await deleteDb(d.name); } catch (_) { /* databases() 없는 브라우저: 위 목록만 */ }
      for (const k of Object.keys(storage)) if (k.startsWith('hande:') && k !== 'hande:identity' && k !== 'hande:theme') storage.removeItem(k);
      const next = identity.rotate(); identity.forgetPassphrase();
      logLine(`이 브라우저의 한데 저장소를 지움 — 다음 시작은 새 기기 ID ${next?.device ?? '?'}`);
      status(strings.room.wipeDone(next?.device ?? '?'), 'warn');
      setTimeout(() => location.reload(), 1500);
    } catch (error) { status(error.message, 'danger'); }
  }
  /** 이 기기 지우기 (iOS §9-5): every store of this identity, the lobby keys on the relay, local state. */
  async function wipeDevice() {
    try {
      const next = nextDeviceId(app.device);
      if (app.tick) clearInterval(app.tick);
      try { await relay.api('DELETE', `/v2/lobby/keypackages?device=${encodeURIComponent(app.device)}`); } catch (_) { /* best effort */ }
      for (const R of app.rooms.values()) { try { await R.session.wipe(); } catch (_) {} }
      app.dev.stop();
      await wipeIdentityStores();
      // 화면 테마(hande:theme)는 암호화 상태·기록·기기 ID 가 아니라 이 화면의 보기 설정이라 남긴다.
      for (const k of Object.keys(storage)) if (k.startsWith('hande:') && k !== 'hande:identity' && k !== 'hande:theme') storage.removeItem(k);
      identity.rotate(); identity.forgetPassphrase();
      status(strings.room.wipeDone(next), 'warn');
      setTimeout(() => location.reload(), 1500);
    } catch (error) { status(error.message, 'danger'); }
  }

  window.addEventListener('beforeunload', () => { for (const R of app.rooms.values()) for (const e of R.entries) if (e.image) URL.revokeObjectURL(e.image.url); });
  // 패밀리챗과 같은 전역 단축키(#478): PageUp/Down 방 이동 · Home 목록 · 작성창 Esc/End → 대화 내용 ·
  // 대화 내용 ↑/↓ 스크롤·Esc·End 캐럿 모드 · 대화형 요소 밖 Enter → 작성창. 초안은 app.draft(방별)가 지킨다.
  installShortcuts(root, {
    openRoom: openRoomScreen,
    openRooms: () => { app.roomOpen = false; render(); },
    currentRoomId: () => (app.roomOpen && app.phase === 'ready' ? app.current : null),
    orderEditing: () => app.orderEditing,
    // 선택지 카드 ⌥1~9 체크 · ⌥Enter 보내기(#629): 열린 방의 open 카드(행 탭·[보내기]와 같은 경로).
    openChoiceCard: () => ui.openChoiceCard(root),
  });
  // 탭·온라인·bfcache 복귀 즉시 동기화(#544 A, 패밀리챗 installSyncRecovery): 백그라운드 탭의 늦춰진 타이머를 기다리지 않는다.
  installSyncRecovery({document, window, resume: () => { resumeSync().catch(() => {}); }});
  boot().catch(error => fatal(error.message));
  return {get state() { return app; }};
}
