// 한데(hande) 웹 화면 — 평범한 DOM(el 빌더), 프레임워크 없음. 문구는 전부 strings.js, 글은 텍스트 노드로만 넣는다.
// 패밀리챗 web/app/src/ui.js 의 구조(목록 pane | 방 pane, 같은 방 재렌더에서 작성창을 교체하지 않는 규칙)를 옮기고
// 모닥불 팔레트로 다시 입혔다. 업무 로직 없음: app.js 가 넘긴 props 를 그리고 콜백만 부른다.

import {
  strings, ACTOR, ROOM, DEVICE, formatTime, dayLabel, dayKey, groupFingerprint, fingerprintRows, displayName, isServiceDevice, humanSize, relativeTime,
  participantCount, participantOf, groupParticipants, deviceKind, deviceKinds, ownedDeviceLabel, subjectParticle,
} from './strings.js';
import {contentType, downloadSpec, mediaBoxStyle, mediaDims, pendingMedia, dimsAgree, PDF_TYPE} from './attachment-view.js';
import { pickTransferFile, transferHasFiles } from './composer-files.js';
import { lastSentView, collapsedKey, sentDayPrefix, createExpandState } from './last-sent.js';
import {fileboxRefreshUrl} from './filebox.js';
import {attachmentTitle} from './attachments.js';
import {parseBlocks, inlineSpans, hasMarkdown, splitSkills, isReport, foldsReports, MAX_SOURCE} from './agent-markdown.js';
import {linkParts, agentLinkParts} from './service-links.js';
import {parseAlertRefs, isFleetDevice, isNodeAlert, alertShareText} from './alert-refs.js';
import {previewTarget, createLinkPreviews} from './link-preview.js';
import {mentionRanges} from './mention.js';
import {FALLBACK_LINKS} from './preview-sites.js';
import {isCaretMode} from './timeline-caret.js';
import {outgoingText} from './keyboard.js';
import {lineIcon, ringMark, bigRing} from './icons.js';
import {choiceLayout, choiceToggle, questionAnswer, shownLabel, turnQuestion} from './agent-choices.js';
import {approvalReply} from './agent-approval.js';
import {activityOf, activityLineOf} from './status-v1.js';

// ---- DOM 도우미 ----

/** 같은 방 재렌더에서 바뀌지 않은 노드를 그대로 두기 위한 렌더 서명(패밀리챗 #194). */
const renderedSignature = new WeakMap();
const signed = (node, signature) => { renderedSignature.set(node, signature); return node; };
const signatureOf = (node) => (node ? renderedSignature.get(node) : undefined);
/** 유지되는 작성창·타임라인이 최신 콜백을 쓰게 하는 props 저장소. */
const liveProps = new WeakMap();

function el(tag, attrs = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(attrs)) {
    if (value == null || value === false) continue;
    if (key === 'class') node.className = value;
    else if (key.startsWith('on') && typeof value === 'function') node.addEventListener(key.slice(2), value);
    else node.setAttribute(key, value === true ? '' : String(value));
  }
  for (const child of children.flat(Infinity)) {
    if (child == null || child === false) continue;
    node.append(child.nodeType ? child : document.createTextNode(String(child)));
  }
  return node;
}

function setChildren(node, ...children) {
  node.replaceChildren(...children.flat(Infinity).filter((child) => child != null && child !== false));
}

/** 열린 시트(<dialog open>)와 상태 토스트는 남기고 화면을 비운다 — 시트는 떼었다 붙이면 top layer 에서 빠진다. */
function clearScreen(root) {
  for (const child of [...root.children]) {
    if (child.tagName === 'DIALOG' && child.open) continue;
    if (child.dataset?.testid === 'status') continue;
    child.remove();
  }
}

const brand = (size = 'l') => el('div', { class: `brand brand-${size}` },
  el('span', { class: 'wordmark', 'aria-label': strings.appName }, strings.wordmark));

const fact = (label, value, mono = false) => el('div', { class: 'fact' }, el('dt', {}, label), el('dd', { class: mono ? 'mono' : null }, value));

async function copyText(text) {
  try { await navigator.clipboard.writeText(text); return true; } catch { return false; }
}

/** 아이콘과 나란히 선 단추 글. 글을 바꿔도 아이콘이 지워지지 않게 따로 둔다. hidden 이면 화면에는 아이콘만 보이고 글은 접근성 이름이 된다. */
const toolText = (label, hidden = false) => el('span', { class: hidden ? 'tool-text visually-hidden' : 'tool-text' }, label);
const setToolText = (button, label) => { button.querySelector('.tool-text').textContent = label; };

/** 「복사」 버튼: 누르면 잠깐 "복사했습니다"로 바뀐다. copy 는 Promise<boolean>|void 를 돌려주는 함수. icon 을 주면 선 없는 도구 단추. */
function copyButton(copy, label = strings.copy, icon = null) {
  const button = el('button', { type: 'button', class: icon ? 'tool' : 'ghost small', onclick: async () => {
    const ok = await copy();
    setToolText(button, ok === false ? strings.app.copyFailed : strings.app.copied);
    setTimeout(() => setToolText(button, label), 1800);
  } }, icon ? lineIcon(icon, { size: 18 }) : null, toolText(label));
  return button;
}

/**
 * 보고서 머리의 「공유」(오너 2026-12-07): 시스템 공유 시트 대신 「어느 방에 보낼까요」 시트에서 내 한데 방을 하나 고른다.
 * 고른 방에 보고서 본문을 내 글로 보낸다 — 받는 쪽 사람 말풍선은 전달된 보고서 서식을 그대로 그린다.
 * 방 목록·보내기는 방 화면 props(shareTargets·onShareReport)에서 읽는다(「답 쓰기」의 onQuote 와 같은 길).
 * title 은 시트 안내에 넣을 보고서 제목(접힌 한 줄과 같은 글). iconOnly = 알림 카드의 제목 줄(좁다).
 */
function shareButton(text, title, iconOnly = false) {
  const label = strings.chat.reportShare;
  const button = el('button', { type: 'button', class: iconOnly ? 'icon tool report-share' : 'tool report-share', title: iconOnly ? label : null, 'data-testid': 'report-share', onclick: () => {
    const screen = button.closest('.room-screen');
    const props = screen ? liveProps.get(screen) : null;
    if (typeof props?.onShareReport !== 'function') return;
    openShareSheet(shellRoot ?? document.body, {
      title,
      targets: props.shareTargets ?? [],
      onPick: (roomId) => {
        const ok = props.onShareReport(roomId, text);
        setToolText(button, ok === false ? strings.chat.reportShareFailed : strings.chat.reportShared);
        setTimeout(() => setToolText(button, label), 1800);
      },
    });
  } }, lineIcon('share', { size: 18 }), toolText(label, iconOnly));
  return button;
}

const statusLine = (text, tone = 'info', extra = {}) => (text ? el('p', { class: `status ${tone}`, role: tone === 'danger' ? 'alert' : 'status', ...extra }, text) : null);

// ---- 디자인 2차-A 공용 조각(iOS OnboardingKit 과 같은 결) ----

/**
 * 자리 점: 사람 = 크림 ●(낮불 먹), 에이전트 = 파랑 ●(낮불 ◆). kinds = 'p' | 'a' 배열. 장식(aria-hidden).
 * 「…하는 중」 표시는 **정지된** 점 3개(움직임 없음, §A2·A5).
 */
const seatDots = (kinds = ['p', 'p', 'p'], extra = '') => el('span', { class: `seat-dots ${extra}`.trim(), 'aria-hidden': 'true' },
  kinds.map((kind) => el('span', { class: `seat-dot ${kind === 'a' ? 'agent' : 'person'}` })));

/** 상단 진행 막대(§A2): 3px · 반경 2 · 켜짐 = 불. 웹은 2칸(이름 · 등록). */
function stepBar(step, total = strings.onboarding.steps) {
  return el('div', { class: 'step-bar', role: 'img', 'aria-label': strings.onboarding.step(step, total) },
    Array.from({ length: total }, (_, index) => el('span', { class: index < step ? 'on' : null })));
}

/** 1줄 안내 + 「자세히」 → 접힌 카드(§2차-A 규칙: 설명은 1줄 + 자세히). detail 은 노드나 글. */
function moreLine(line, detail, { className = '' } = {}) {
  const card = el('div', { class: 'card more-card', hidden: true }, typeof detail === 'string' ? el('p', { class: 'hint' }, detail) : detail);
  const button = el('button', { type: 'button', class: 'more', 'aria-expanded': 'false', onclick: () => {
    const open = card.hidden;
    card.hidden = !open;
    button.textContent = open ? strings.onboarding.less : strings.onboarding.more;
    button.setAttribute('aria-expanded', open ? 'true' : 'false');
  } }, strings.onboarding.more);
  return el('div', { class: `more-line ${className}`.trim() }, el('p', { class: 'hint line' }, line, ' ', button), card);
}

/**
 * 지문 1열(§A1): 행 42px · 번호 13 · 값 모노 19 · (승인 쪽) 표시 원 22px. 등록 화면과 승인 시트가 같은 번호로 같은 행을 보인다.
 * ticks 가 Set 이면 행이 버튼(눌러 표시, aria-pressed), 아니면 그냥 행. onToggle(index) 는 호출자가 다시 그린다.
 * @param {string[]} rows fingerprintRows() 결과
 */
export function renderFingerprintRows(rows, { ticks = null, onToggle = null, label = strings.enroll.fingerprintLabel, ...attrs } = {}) {
  const interactive = ticks instanceof Set && typeof onToggle === 'function';
  return el('ol', { class: `fp-list${interactive ? ' ticking' : ''}`, 'aria-label': label, ...attrs },
    rows.map((value, index) => {
      const ticked = interactive ? ticks.has(index) : null;
      const number = el('span', { class: 'fp-n', 'aria-hidden': 'true' }, String(index + 1));
      const text = el('span', { class: 'fp-v mono', 'aria-hidden': 'true' }, value);
      if (!interactive) return el('li', { class: 'fp-row', 'aria-label': strings.onboarding.fingerprintRowLabel(index + 1, value) }, number, text);
      return el('li', { class: `fp-row${ticked ? ' ticked' : ''}` },
        el('button', { type: 'button', class: 'fp-tick-row', 'aria-pressed': ticked ? 'true' : 'false', 'aria-label': strings.onboarding.fingerprintRowLabel(index + 1, value, ticked), 'data-row': String(index), onclick: () => onToggle(index) },
          number, text, el('span', { class: 'fp-tick', 'aria-hidden': 'true' }, ticked ? '✓' : '')));
    }));
}

const TOAST_BRIEF_MS = 2000;
/** 시트 안 짧은 토스트 「복사했습니다」(2초, §A5) — 시트는 top layer 라 시트 안에 붙여야 보인다. */
function sheetToast(dialog, text) {
  dialog.querySelector(':scope > .toast-brief')?.remove();
  const toast = el('p', { class: 'toast-brief', role: 'status', 'aria-live': 'polite' }, text);
  dialog.append(toast);
  setTimeout(() => toast.remove(), TOAST_BRIEF_MS);
}

/** 「복사」 글자 버튼 + 시트 토스트. */
const copyLink = (dialog, copy, label = strings.settings2.copy) => el('button', { type: 'button', class: 'more', onclick: async () => {
  const ok = await copy();
  sheetToast(dialog, ok === false ? strings.app.copyFailed : strings.settings2.copied);
} }, label);

// ---- 시작·이름·치명 오류·등록 화면 ----

/**
 * ② 이름(디자인 2차-A §A2): 진행 막대 + 제목 + 「회원가입이 없습니다」 선언 카드 + 라벨·모노 칸 + 1줄 안내 + 「자세히」.
 * 형식이 틀리면 칸 선이 warn 으로 바뀌고 밑줄 자리에 한 줄(「영문 소문자와 숫자 2~16자로 써 주세요」).
 */
export function renderActorSetup(root, { onSubmit, error = null, busy = false }) {
  clearScreen(root);
  const t = strings.onboarding;
  const feedback = el('p', { class: 'feedback', role: 'alert', id: 'f-actor-feedback' }, error ?? '');
  const input = el('input', { id: 'f-actor', name: 'actor', class: 'mono', required: true, placeholder: t.actorPlaceholder, autocomplete: 'off', autocapitalize: 'none', autocorrect: 'off', spellcheck: 'false',
    inputmode: 'latin', maxlength: '16', disabled: busy || null, 'aria-describedby': 'f-actor-hint f-actor-feedback', 'aria-invalid': error ? 'true' : null, 'data-testid': 'actor-input',
    oninput: () => { if (fieldBox.classList.contains('invalid')) { fieldBox.classList.remove('invalid'); input.removeAttribute('aria-invalid'); feedback.textContent = ''; } } });
  const fieldBox = el('div', { class: `field onboarding-field${error ? ' invalid' : ''}` },
    el('label', { for: 'f-actor' }, t.actorLabel),
    input,
    moreLine(t.actorHint, t.actorDetail, { className: 'actor-more' }),
    feedback);
  fieldBox.querySelector('.more-line .hint.line').id = 'f-actor-hint';
  const form = el('form', { class: 'column onboarding-form', onsubmit: (event) => {
    event.preventDefault();
    const value = input.value.trim().toLowerCase();
    if (!ACTOR.test(value)) { fieldBox.classList.add('invalid'); input.setAttribute('aria-invalid', 'true'); feedback.textContent = t.actorInvalid; input.focus(); return; }
    fieldBox.classList.remove('invalid'); input.removeAttribute('aria-invalid'); feedback.textContent = '';
    onSubmit(value);
  } },
    fieldBox,
    el('div', { class: 'onboarding-footer' }, el('button', { type: 'submit', class: 'primary block', disabled: busy || null, 'data-testid': 'actor-submit' }, busy ? strings.actor.busy : strings.actor.button)));
  root.append(el('main', { class: 'center onboarding' }, el('section', { class: 'card hero onboarding-screen', 'aria-labelledby': 'actor-title' },
    stepBar(1),
    brand('s'),
    el('h1', { id: 'actor-title', class: 'onboarding-title' }, t.actorTitle),
    el('p', { class: 'declaration' }, t.declaration),
    form)));
  input.focus();
}

export function renderStarting(root, { message = strings.app.starting }) {
  clearScreen(root);
  root.append(el('main', { class: 'center' }, el('section', { class: 'card hero starting', role: 'status', 'aria-live': 'polite' },
    brand(), el('div', { class: 'spinner', 'aria-hidden': 'true' }), el('p', { class: 'hint' }, message))));
}

export function renderFatal(root, { title = strings.fatal.title, detail = '', onRetry = null, onWipe = null, wipeLabel = null }) {
  clearScreen(root);
  root.append(el('main', { class: 'center' }, el('section', { class: 'card hero', role: 'alert' },
    brand('s'), el('h1', {}, title), detail ? el('pre', { class: 'detail' }, detail) : null,
    el('div', { class: 'actions' },
      onRetry ? el('button', { type: 'button', class: 'primary', onclick: onRetry }, strings.fatal.retry) : null,
      onWipe ? el('button', { type: 'button', class: 'danger', 'data-testid': 'fatal-wipe', onclick: onWipe }, wipeLabel ?? strings.fatal.wipe) : null))));
}

/**
 * 기기 등록 화면. mode(#574):
 * - 'operator'(기존): 등록 JSON 을 운영자에게 전달하고 403 이 풀리기를 기다린다.
 * - 'sibling': 릴레이 우편함에 올라갔다 — 큰 지문과 「다른 기기에서 승인해 주세요」, 운영자 JSON 은 접힌 보조 경로.
 * - 'id-taken': 체인에 같은 ID 가 이미 있다(409) — 지우고 새 ID 로 시작하라는 안내. takenReason='fingerprint' 일 때만 「(지문이 다름)」.
 * - 'revoked'(#869): /v2/me 가 이 기기를 폐기(revoked)로 알린다 — 다시 승인될 수 없으니 승인 대기·주기 확인 없이 지우기 안내만.
 * statusText 가 오면 상태 줄 문구를 그것으로(없으면 waiting 에 따라 기존 문구).
 * onRechoose(#1021)가 오면 「이름 다시 입력」 버튼을 낸다 — 체인에 오른 적 없는 기기일 때만 app.js 가 넘긴다.
 * actorMismatch(#1031)가 오면(같은 로그인의 활성 기기 이름들) 「이름이 다르다」 안내 줄을 낸다 — onRechoose 와 같은 조건에서만 app.js 가 넘긴다.
 */
export function renderEnroll(root, { deviceId, actor, fingerprint, subject = null, registrationJson = '', waiting = false, lastCheckedAt = null, onCopy, onCheck, onOpenApprove = null, onWipe, onRechoose = null, actorMismatch = null, error = null, mode = 'operator', statusText = null, expiresAt = null, takenReason = null }) {
  const frame = JSON.stringify([deviceId, actor, fingerprint, subject, registrationJson, error, Boolean(onOpenApprove), mode, takenReason, actorMismatch?.join(',') ?? null, Boolean(onRechoose)]);
  const t = strings.onboarding;
  const sibling = mode === 'sibling';
  const taken = mode === 'id-taken';
  const revoked = mode === 'revoked';
  const stopped = taken || revoked;   // 승인을 기다리지 않는 상태(#869): 대기 점·「승인을 기다리는 중」·마지막 확인 없음
  // 대기 문구(§A2): 기술값 「(403 device_subject_mismatch)」는 화면에 내지 않는다 — 진단 기록 몫. 형제 모드는 만료 시각만(카운트다운 없음).
  const text = statusText ?? (stopped ? strings.enroll.notWaitingStopped : sibling
    ? (expiresAt ? t.enrollWaitingSiblingUntil(formatTime(expiresAt)) : t.enrollWaitingSibling)
    : waiting ? t.enrollWaitingOperator : strings.enroll.notWaiting);
  const tone = stopped ? 'danger' : 'waiting';
  const extra = lastCheckedAt && !stopped ? strings.enroll.lastChecked(lastCheckedAt) : '';
  const statusChildren = () => [stopped ? null : seatDots(['p', 'p', 'p'], 'thinking'), el('span', { class: 'text' }, text), extra ? el('span', { class: 'meta' }, extra) : null];
  const existing = root.querySelector('section.enroll');
  if (existing && signatureOf(existing) === frame) {
    // 폴링 재렌더: 선택한 지문·JSON 을 지키려고 상태 줄만 바꾼다.
    const line = existing.querySelector('.enroll-status');
    line.className = `status enroll-status ${tone}`;
    setChildren(line, statusChildren());
    liveProps.set(existing, { onCopy, onCheck, onOpenApprove, onWipe, onRechoose });
    return;
  }
  clearScreen(root);
  const card = el('section', { class: `card hero onboarding-screen enroll mode-${mode}`, 'aria-labelledby': 'enroll-title', 'data-testid': 'enroll', 'data-mode': mode });
  liveProps.set(card, { onCopy, onCheck, onOpenApprove, onWipe, onRechoose });
  const live = () => liveProps.get(card);
  // 운영자용 정보: 등록 JSON(복사) + 이름·로그인 주체 — 접힌 details(숨기지는 않는다).
  const operatorInfo = el('details', { class: 'operator-fallback section-card' },
    el('summary', {}, t.operatorInfo),
    el('p', { class: 'hint' }, sibling ? strings.enroll.operatorDetails : strings.enroll.body),
    el('dl', { class: 'facts' },
      fact(strings.enroll.actorLabel, actor),
      fact(strings.enroll.subjectLabel, subject || el('span', { class: 'meta' }, strings.enroll.subjectUnknown), Boolean(subject))),
    el('div', { class: 'json-block' },
      el('div', { class: 'row between' }, el('span', { class: 'label' }, strings.enroll.registrationLabel), copyButton(() => live().onCopy?.(), strings.enroll.copyRegistration)),
      el('pre', { class: 'json', tabindex: '0' }, registrationJson)));
  setChildren(card,
    stepBar(2),
    el('h1', { id: 'enroll-title', class: 'onboarding-title' }, t.enrollTitle),
    moreLine(t.enrollLine, sibling ? strings.enroll.siblingBody : strings.enroll.body),
    // 지문 1열(§A1): 승인하는 기기의 시트와 같은 번호·같은 행. 컨테이너에 testid 를 둔다.
    el('div', { class: 'fingerprint-hero' },
      el('span', { class: 'label' }, strings.enroll.fingerprintLabel),
      renderFingerprintRows(fingerprintRows(fingerprint), { 'data-testid': 'enroll-fingerprint', 'data-fingerprint': fingerprint }),
      el('p', { class: 'meta device-caption' }, el('span', { class: 'label' }, strings.enroll.deviceIdLabel, ' '), el('code', { class: 'mono' }, deviceId))),
    taken ? statusLine(takenReason === 'fingerprint' ? strings.enroll.idTakenFingerprint : strings.enroll.idTaken, 'danger', { 'data-testid': 'enroll-id-taken' }) : null,
    revoked ? statusLine(strings.enroll.revoked, 'danger', { 'data-testid': 'enroll-revoked' }) : null,
    // #1031: 같은 로그인의 활성 기기가 모두 다른 이름 — 그 기기들로는 승인할 수 없으니 이름을 확인하게 한다(「이름 다시 입력」과 함께).
    actorMismatch?.length ? statusLine(strings.enroll.actorMismatch(actor, actorMismatch), 'warn', { 'data-testid': 'enroll-actor-mismatch' }) : null,
    el('p', { class: `status enroll-status ${tone}`, role: 'status' }, statusChildren()),
    statusLine(error, 'danger'),
    el('div', { class: 'onboarding-footer column' },
      el('button', { type: 'button', class: 'secondary block', onclick: () => live().onCopy?.() }, t.shareRegistration),
      el('div', { class: 'row gap center-row' },
        el('button', { type: 'button', class: 'more', onclick: () => live().onCheck?.() }, strings.enroll.checkNow),
        onOpenApprove ? el('button', { type: 'button', class: 'more', onclick: () => live().onOpenApprove?.() }, strings.enroll.openApprove) : null,
        // #1021: 체인에 오른 적 없는 기기만(app.js canRechooseActor) — 잘못 넣은 이름을 등록 전에 고친다.
        onRechoose ? el('button', { type: 'button', class: 'more', 'data-testid': 'enroll-rechoose', onclick: () => live().onRechoose?.() }, strings.enroll.rechoose) : null,
        el('button', { type: 'button', class: 'more danger-text', onclick: () => live().onWipe?.() }, strings.enroll.wipe))),
    operatorInfo);
  root.append(el('main', { class: 'center onboarding' }, signed(card, frame)));
}

/** 항상 DOM 에 있는 상태 토스트([data-testid="status"]). 화면 교체에도 살아남는다(clearScreen). */
function ensureToast(root) {
  let toast = root.querySelector(':scope > [data-testid="status"]');
  if (!toast) {
    toast = el('p', { class: 'status toast', role: 'status', 'aria-live': 'polite', 'data-testid': 'status', hidden: true });
    root.append(toast);
  }
  return toast;
}
const TOAST_MS = 8000;
const toastTimers = new WeakMap();

/** 일시 상태줄(토스트). message 가 비면 지운다; 아니면 8초 뒤 스스로 지운다. */
export function setStatus(root, message, tone = 'info') {
  const toast = ensureToast(root);
  clearTimeout(toastTimers.get(toast));
  toast.className = `status toast ${tone}`;
  toast.textContent = message ?? '';
  toast.hidden = !message;
  if (message) toastTimers.set(toast, setTimeout(() => { toast.textContent = ''; toast.hidden = true; }, TOAST_MS));
}

// ---- 목록 pane ----

const STATE_LABEL = { pending: strings.rooms.pending, halted: strings.rooms.halted, closed: strings.rooms.closed };

/**
 * 방 행 미리보기 자리(#870, AGENT-CHOICES §7): 답변 필요 > status-v1 Working/Waiting 줄(#560) > 원래 미리보기.
 * 멈춘 방 · 닫힌 방은 늘 원래 미리보기다. 순수 함수 — DOM 없는 CI 테스트용.
 * 답변 필요인 방에는 질문 글이 온다(§7.3, 2026-12-22): 「하나만 선택 · 3개」 같은 설명은 쓰지 않는다. app.js 가 `answer.question` 으로 넘긴다.
 * @param {{state?: string, preview?: string, working?: string|null, answer?: {question?: string, kind?: string, number?: number, label?: string, ask?: string}|null}} room
 * @returns {{kind: 'answer'|'working'|'preview', text: string}}
 */
export function roomPreviewSlot(room) {
  const out = room.state === 'halted' || room.state === 'closed';
  const fallback = room.preview || (out ? strings.rooms.closedPreview : strings.rooms.noMessages);
  const question = out || !room.answer ? '' : room.answer.question || turnQuestion(room.answer);
  if (question) return { kind: 'answer', text: question };
  if (!out && room.answer?.kind === 'approval') return { kind: 'answer', text: strings.rooms.approvalPreview(room.answer) };   // 내용 없는 요청은 번호로 부른다
  // 4차 1a(#954 ⑤): status 줄은 상태 열(「작업 중」·「대기 중」)과 미리보기 내용(`Bash: ls` · `PR #963 CI`)으로 나눈다. 내용이 없으면 원래 미리보기.
  const activity = out ? null : activityOf(room.working);
  if (activity) return { kind: activity.kind, text: activity.detail || fallback };
  return { kind: 'preview', text: fallback };
}

/**
 * 방 행 첫 줄 끝의 상태(리디자인 4차 1a · #954 ⑤): 하나만 — 답변 필요(불 채움 알약) > 작업 중(파랑 ●) > 새 글(「새 글」과 시각) >
 * 대기 중(파랑 ○) > 시각. 작업 중에는 중간 말풍선이 계속 새 글로 들어와 「작업 중」을 가리므로 작업 중이 새 글보다 앞선다. 정지 · 닫힘 · 초대 대기는 그 말. 순수 함수 — DOM 없는 CI 테스트용.
 * @param {{state?: string, unread?: boolean, time?: string}} room
 * @param {{kind: string}} slot roomPreviewSlot 결과
 * @returns {'answer'|'unread'|'working'|'waiting'|'state'|'time'}
 */
export function roomStatusKind(room, slot) {
  if (STATE_LABEL[room.state]) return 'state';
  if (slot.kind === 'answer') return 'answer';
  if (slot.kind === 'working') return 'working';
  if (room.unread) return 'unread';
  if (slot.kind === 'waiting') return 'waiting';
  return 'time';
}

/** 첫 줄 끝의 상태 한 칸: 답변 필요 = 불 채움 알약 · 새 글 = 「새 글」과 시각 · 작업 중 = 파랑 ● 과 글자 · 대기 중 = 파랑 ○ 과 글자 · 그 밖 = 시각. */
function roomStatusCell(status, room) {
  const r = strings.rooms;
  const cell = (child, extra = {}) => el('span', { class: `room-status status-${status}`, 'data-testid': 'room-status', 'data-status': status, ...extra }, child);
  switch (status) {
    case 'state': return cell(el('span', { class: 'state-label' }, STATE_LABEL[room.state]));
    case 'answer': return cell([el('span', { class: 'answer-pill', 'data-testid': 'room-answer', 'aria-hidden': 'true' }, r.answerBadgeCount(room.answer?.total ?? 1)),
      el('span', { class: 'visually-hidden' }, r.answerLabel)], { title: r.answerLabel });
    case 'unread': return cell([el('span', { class: 'unread-label' }, r.unreadBadge), room.time ? el('span', { class: 'when' }, room.time) : null]);
    case 'working':
    case 'waiting': return cell([el('span', { class: 'activity-dot', 'aria-hidden': 'true' }), el('span', { class: 'activity-label' }, r[status])]);
    default: return room.time ? cell(el('span', { class: 'when' }, room.time)) : null;
  }
}

/**
 * 방 앞의 둘레 표지(icons.js ringMark): 누가 있는 방인가. 볼 것이 있으면(답변 필요 · 새 글) 가운데 불이 켜진다.
 * 불만으로 알리지 않는다 — 켜질 때는 오른쪽에 「답변 필요」나 「새 글」 글자가 늘 같이 있다. 그래서 「작업 중」이 보이는 방의 새 글에는 켜지 않는다.
 */
function roomRing(room, { kind, status, size }) {
  const state = room.state === 'pending' ? 'pending' : room.state === 'halted' || room.state === 'closed' ? 'out' : 'joined';
  return ringMark({ kind, state, size, lit: status === 'answer' || status === 'unread', seats: room.seats ?? (kind === 'agent' ? ['p', 'a'] : ['p']) });
}

/**
 * @param {object} room
 * @param {Function} onSelect
 * @param {boolean} active
 * @param {{index: number, count: number, onMove: (roomId: string, toIndex: number, focus?: 'up'|'down') => void}|null} order
 *   순서 바꾸기 중일 때만 — 미리보기와 상태를 숨기고 위아래 단추를 둔다. PC 에서는 줄을 끌어 옮길 수도 있다(패밀리챗 roomListItem, #480 A).
 */
function roomListItem(room, onSelect, active, order = null) {
  const out = room.state === 'halted' || room.state === 'closed';
  const kind = room.kind === 'agent' || room.kind === 'service' ? room.kind : 'person';
  const unread = Boolean(room.unread) && !out;
  const muted = Boolean(room.muted) && !out;
  // 미리보기 자리: 답변 필요(#870) > status-v1 「⏳ Working/대기 중」 줄(#560, 오너 2026-10-30) > 원래 미리보기.
  const slot = roomPreviewSlot(room);
  const answer = slot.kind === 'answer';
  const working = slot.kind === 'working' || slot.kind === 'waiting';
  const status = roomStatusKind({ ...room, unread }, slot);
  const signature = JSON.stringify([room.roomId, room.name, kind, room.seats ?? null, slot.kind, slot.text, status, room.answer?.total ?? null, room.time, unread, muted, room.state, room.members ?? 0, active, order ? [order.index, order.count] : null]);
  const classes = ['room-item', `state-${room.state}`, unread ? 'unread' : '', working ? 'working' : '', answer ? 'answer-needed' : ''].filter(Boolean).join(' ');
  const name = room.name || room.roomId;
  // 순서를 바꾸는 동안에는 상태 글자가 없으므로 불도 켜지 않는다(불만으로 알리지 않는다).
  const mark = roomRing(room, { kind, status: order ? null : status, size: order ? 36 : 42 });
  const kindLabel = el('span', { class: 'visually-hidden' }, strings.rooms.kindLabel[kind]);   // 표지는 장식이다 — 종류는 글로
  const content = order ? [lineIcon('grip', { size: 18 }), mark, kindLabel, el('span', { class: 'room-name' }, name)] : [
    mark,
    kindLabel,
    el('span', { class: 'texts' },
      el('span', { class: 'room-head' },
        // 이름과 알림 끔 표시를 한 묶음으로 둔다 — 긴 이름은 말줄임되고 표시는 이름 바로 옆에 늘 보인다.
        el('span', { class: 'room-title' },
          el('span', { class: 'room-name' }, name),
          muted ? el('span', { class: 'muted-mark', 'data-testid': 'room-muted', title: strings.rooms.mutedLabel },
            lineIcon('bell-off', { size: 15 }),
            el('span', { class: 'visually-hidden' }, strings.rooms.mutedLabel)) : null,
          // 새 글이 상태 칸에 안 보일 때(답변 필요 · 작업 중이 앞섬)도 보조기기에는 알린다.
          unread && status !== 'unread' ? el('span', { class: 'visually-hidden' }, strings.rooms.unreadLabel) : null),
        roomStatusCell(status, room)),
      answer ? el('span', { class: 'preview answer', 'data-testid': 'room-answer-preview' }, slot.text)
        : working ? el('span', { class: 'preview working', 'data-testid': 'room-working' }, slot.text)
        : el('span', { class: 'preview' }, slot.text)),
  ];
  const rowAttrs = { class: classes, 'data-room-id': room.roomId, 'data-testid': 'room-item', 'data-state': room.state, 'data-members': String(room.members ?? 0), 'aria-current': active ? 'true' : null };
  const dragAttrs = order ? {
    class: 'reorderable',
    draggable: 'true',
    ondragstart: (event) => {
      event.dataTransfer?.setData('text/plain', room.roomId);
      if (event.dataTransfer) event.dataTransfer.effectAllowed = 'move';
      event.currentTarget.classList.add('dragging');
    },
    ondragend: (event) => event.currentTarget.classList.remove('dragging'),
    ondragover: (event) => { event.preventDefault(); if (event.dataTransfer) event.dataTransfer.dropEffect = 'move'; },
    ondrop: (event) => {
      event.preventDefault();
      const dragged = event.dataTransfer?.getData('text/plain');
      if (dragged && dragged !== room.roomId) order.onMove(dragged, order.index);
    },
  } : {};
  return signed(el('li', { 'data-key': room.roomId, ...dragAttrs },
    // 순서 편집 중에는 행이 버튼이 아니다 — 눌러도 방이 열리지 않고, 행 자체를 끌 수 있게.
    order
      ? el('div', rowAttrs, ...content)
      : el('button', { type: 'button', ...rowAttrs, onclick: () => onSelect(room.roomId) }, ...content),
    order ? el('span', { class: 'order-tools' },
      el('button', { type: 'button', class: 'order-btn order-up', 'aria-label': strings.rooms.moveUp(name), disabled: order.index === 0 ? true : null, onclick: () => order.onMove(room.roomId, order.index - 1, 'up') }, lineIcon('up')),
      el('button', { type: 'button', class: 'order-btn order-down', 'aria-label': strings.rooms.moveDown(name), disabled: order.index === order.count - 1 ? true : null, onclick: () => order.onMove(room.roomId, order.index + 1, 'down') }, lineIcon('down'))) : null), signature);
}

/**
 * 방을 옮긴 뒤 같은 방의 같은 방향 버튼에 포커스를 돌려준다 — 행이 다시 그려져 포커스가 body 로 떨어지지 않게,
 * 키보드로 ▲를 연달아 누를 수 있게. 끝에 닿아 비활성이면 반대쪽으로(패밀리챗 focusRoomOrderControl).
 */
export function focusRoomOrderControl(root, roomId, direction) {
  const row = [...root.querySelectorAll('ul.rooms > li')].find((li) => li.dataset.key === roomId);
  if (!row) return;
  const wanted = row.querySelector(`.order-${direction}`);
  const other = row.querySelector(`.order-${direction === 'up' ? 'down' : 'up'}`);
  const target = wanted && !wanted.disabled ? wanted : other && !other.disabled ? other : null;
  target?.focus();
}

/** 머리 도구 버튼(아이콘 + 접근성 이름 + 툴팁). 바로 눌리게 팝오버 없이 둔다. */
const toolButton = (icon, label, testid, onClick, extraClass = '') => el('button', { type: 'button', class: `icon ghost tool ${extraClass}`.trim(), 'aria-label': label, title: label, 'data-testid': testid, onclick: () => onClick?.() }, icon);

function syncText(sync) {
  if (!sync) return '';
  if (sync.reconnecting) return strings.sync.reconnecting;
  if (sync.offlineSince) return strings.sync.offline(sync.offlineSince);
  if (sync.lastSyncAt) return strings.sync.synced(sync.lastSyncAt);
  return strings.sync.never;
}

/**
 * 동기화 줄(머리의 이름 아래). office 는 파란 머리에 「업무 연락」만 두므로 같은 글을 목록 맨 아래(`.sync-foot`)에 하나 더 두고,
 * styles.css 가 테마마다 하나만 보인다(display: none 이라 화면 읽기에도 하나만 있다).
 */
function syncLine(sync, className) {
  const tone = sync?.reconnecting ? 'warn' : sync?.offlineSince ? 'danger' : 'ok';
  return el('p', { class: `${className} ${tone}`, role: 'status' }, syncText(sync));
}

/** 알림함 단추(#521): 받은 알림이 있으면 점 하나(숫자 없음 — 수는 접근성 이름 「알림함, N건」으로만). */
function bellButton(count, onOpen) {
  const label = strings.notify.button(count);
  return el('button', { type: 'button', class: 'icon ghost tool bell', 'aria-label': label, title: label, 'data-testid': 'open-notify', 'data-count': String(count), onclick: () => onOpen?.() },
    lineIcon('bell'), count > 0 ? el('span', { class: 'bell-badge', 'aria-hidden': 'true' }) : null);
}
/** 「…하는 중」 줄(§A5): 정지된 크림 점 3 + 글자 — 버튼 자리를 대체한다. */
const thinkingLine = (text) => el('p', { class: 'thinking-line', role: 'status' }, seatDots(['p', 'p', 'p'], 'thinking'), el('span', {}, text));

/**
 * 알림 카드의 틀(2026-12-22): 제목 한 줄, 설명 한 줄, 단추 두 개. 새 기기 · 초대 · 짧은 알림이 같은 모양이고, 목록 위와 알림함 시트가 같이 쓴다.
 * 실패한 카드는 테두리와 느낌표를 같이 둔다(색만으로 알리지 않는다).
 */
const noticeCard = (attrs, { title, failed = false, body = null, feedback = null, busy = null }, ...actions) => el('li', attrs,
  el('div', { class: 'notice-text' },
    el('p', { class: 'body-line' }, failed ? lineIcon('alert', { size: 19 }) : null, title),
    body,
    feedback ? el('p', { class: 'feedback', role: 'alert' }, feedback) : null),
  busy ? thinkingLine(busy) : actions.length > 0 ? el('div', { class: 'actions' }, actions) : null);

/**
 * 로비 초대 카드(#431 4단계): 운영자/봇이 로비 키로 보낸 새 대화방 Welcome.
 * 상태 3 — 기본(수락 · 무시) · 수락하는 중(점 3 + 글자, 단추 자리 대체) · 실패(위험 테두리 + 사람 말 한 줄 + 다시 시도 · 무시).
 * 실패 횟수 숫자·기술 사유는 진단 기록(「기록 복사」)으로 — message 가 오면 아래 한 줄로.
 */
function inviteCard(invite) {
  const n = strings.notify2;
  const name = invite.name || invite.room;
  const failed = Boolean(invite.failed);
  return noticeCard({ class: `invite-item notice-card${failed ? ' failed' : ''}${invite.busy ? ' busy' : ''}`, 'data-testid': 'lobby-invite', 'data-room-id': invite.room, 'data-state': invite.busy ? 'busy' : failed ? 'failed' : 'new' },
    { title: failed ? n.inviteFailedTitle(name) : n.inviteTitle(name), failed, busy: invite.busy ? n.accepting : null, feedback: failed ? null : invite.message,
      body: failed ? el('p', { class: 'plain-fail', role: 'status' }, n.inviteAutoFailed(invite.failed.tries)) : el('p', { class: 'hint' }, n.inviteBody) },
    el('button', { type: 'button', class: failed ? 'secondary' : 'primary', 'data-testid': 'invite-accept', onclick: () => invite.onAccept?.() }, failed ? strings.notify.retry : strings.lobby.accept),
    el('button', { type: 'button', class: 'secondary', 'data-testid': 'invite-ignore', onclick: () => invite.onIgnore?.() }, strings.lobby.ignore));
}

/**
 * 새 기기 승인 카드(#574): 같은 사람의 새 기기가 릴레이 우편함에 올린 등록 요청.
 * 「누구의 무엇. 몇 시까지 승인할 수 있습니다.」(카운트다운 없음) · 「지문 맞춰 보기」 → 비교 시트(openApproveSheet relay — 기기 ID 도 거기서 본다) · 무시.
 * candidate = {deviceId, actor, fingerprint, createdAt(ms), expiresAt(ms), busy, message, onApprove, onIgnore}
 */
function candidateCard(candidate) {
  return noticeCard({ class: `invite-item notice-card candidate-item${candidate.busy ? ' busy' : ''}`, 'data-testid': 'device-candidate', 'data-device': candidate.deviceId },
    { title: strings.approve2.incoming, busy: candidate.busy ? strings.candidates.busy : null, feedback: candidate.message,
      body: el('p', { class: 'hint' }, strings.candidates.cardBody(ownedDeviceLabel(candidate.deviceId), candidate.expiresAt ? formatTime(candidate.expiresAt) : null)) },
    el('button', { type: 'button', class: 'primary', 'data-testid': 'candidate-approve', onclick: () => candidate.onApprove?.() }, strings.candidates.approve),
    el('button', { type: 'button', class: 'secondary', 'data-testid': 'candidate-ignore', onclick: () => candidate.onIgnore?.() }, strings.candidates.ignore));
}
/** 알림함의 짧은 알림 줄(형제 기기 초대 결과 등): 글 + 「확인」. note = {key, text, tone, onDismiss} */
function noteRow(note) {
  return el('li', { class: `invite-item notice-card note-item tone-${note.tone || 'info'}`, 'data-testid': 'notify-note', 'data-key': note.key },
    el('p', { class: 'body-line' }, note.text),
    note.onDismiss ? el('div', { class: 'actions' }, el('button', { type: 'button', class: 'secondary', onclick: () => note.onDismiss() }, strings.candidates.noteDismiss)) : null);
}

const candidateFrame = (candidates) => candidates.map((c) => [c.deviceId, c.fingerprint, c.createdAt ?? null, c.expiresAt ?? null, Boolean(c.busy), c.message ?? null]);

function buildRoomList({ rooms = [], currentRoomId = null, onSelect, onOpenMenu, onOpenBox = null, onOpenCreate = null, sync = null, notice = null, deviceLabel = '', invites = [], candidates = [], notes = [], orderEditing = false, orderSynced = false, onToggleOrderEdit = null, onMoveRoom = null, onOpenNotify = null }) {
  const r = strings.rooms;
  // 순서 편집은 방이 2개 이상이고 핸들러가 있을 때만(패밀리챗과 같음).
  const canReorder = rooms.length > 1 && typeof onMoveRoom === 'function' && typeof onToggleOrderEdit === 'function';
  const editing = canReorder && orderEditing;
  // 서명에서 동기화 줄은 뺀다 — 마지막 동기화 시각은 몇 초마다 바뀌어, 넣으면 pane 전체가
  // 동기화마다 교체돼 포커스·순서 편집이 끊긴다. 그 줄은 updateListPane 이 따로 갈아 끼운다.
  const frame = JSON.stringify([notice ? [notice.text, notice.tone] : null, rooms.length > 0, deviceLabel, Boolean(onOpenBox), Boolean(onOpenCreate), canReorder, editing, editing && Boolean(orderSynced), invites.map((i) => [i.room, i.name ?? null, i.message ?? null, Boolean(i.busy), i.failed ? [i.failed.tries, i.failed.reason ?? null] : null]), Boolean(onOpenNotify),
    candidateFrame(candidates), notes.map((n) => [n.key, n.text, n.tone ?? null])]);
  const bellCount = invites.length + candidates.length + notes.length;
  // 빈 목록: 점선 고리에 내 자리 하나 + 「아직 피운 모닥불이 없습니다」 + 「불 피우기」. 받은 초대가 있으면 바로 위의 초대 카드를 가리킨다.
  const body = rooms.length === 0
    ? el('div', { class: 'empty campfire-empty' }, bigRing({ seats: ['p'], lit: false, dashed: true, size: 132 }), el('p', { class: 'empty-title' }, r.empty), el('p', { class: 'hint' }, invites.length > 0 ? strings.empty.invitesAbove : strings.empty.roomsHint),
      onOpenCreate ? el('button', { type: 'button', class: 'secondary', 'data-testid': 'empty-create', onclick: () => onOpenCreate() }, r.create) : null)
    : el('ul', { class: 'rooms', 'aria-label': r.listLabel }, rooms.map((room, index) => roomListItem(room, onSelect, room.roomId === currentRoomId,
      editing ? { index, count: rooms.length, onMove: onMoveRoom } : null)));
  // 4차 1a(#954 ⑤): 맨 위 「내 차례」 — 답을 기다리는 방마다 바로 가는 한 줄. 목록 순서 그대로이고, 방 순서는 건드리지 않는다.
  const turnRooms = editing ? [] : rooms.filter((room) => roomPreviewSlot(room).kind === 'answer');
  return signed(el('aside', { class: `pane pane-list${editing ? ' ordering' : ''}`, 'aria-label': r.title, 'data-testid': 'room-list' },
    el('header', { class: 'appbar' },
      el('div', { class: 'list-title' },
        brand('s'),
        // office 목록 머리 A안(테마 리디자인 5차): 워드마크 대신 일반 제목. 다른 테마에서는 CSS 가 숨긴다.
        el('span', { class: 'office-title' }, r.officeTitle),
        syncLine(sync, 'sync-line')),
      el('div', { class: 'tools', role: 'group', 'aria-label': r.actions },
        // 순서 바꾸기: 편집 중에는 그 자리에 글자 「완료」 주 단추가 온다.
        canReorder ? el('button', { type: 'button', class: editing ? 'primary order-toggle' : 'icon ghost tool order-toggle', 'aria-pressed': editing ? 'true' : 'false', 'aria-label': editing ? r.orderDoneLabel : r.orderEditLabel, title: editing ? r.orderDoneLabel : r.orderEditLabel, 'data-testid': 'order-toggle', onclick: () => onToggleOrderEdit() },
          editing ? r.orderDone : lineIcon('order')) : null,
        onOpenNotify ? bellButton(bellCount, onOpenNotify) : null,
        // 참여 요청·방 만들기는 메뉴로(오너 2026-10-27): 머리에는 순서 · 알림함 · 파일 · 메뉴만.
        onOpenBox ? toolButton(lineIcon('files'), strings.box.toggle, 'open-box', onOpenBox) : null,
        toolButton(lineIcon('menu'), r.menu, 'open-menu', onOpenMenu))),
    editing ? el('p', { class: 'order-hint', role: 'status' }, r.orderHint(Boolean(orderSynced))) : null,
    notice ? el('div', { class: `list-notice tone-${notice.tone || 'info'}`, role: notice.tone === 'danger' ? 'alert' : 'status' },
      el('span', {}, notice.text),
      notice.onClose ? el('button', { type: 'button', class: 'icon ghost tool', 'aria-label': strings.close, onclick: notice.onClose }, lineIcon('close', { size: 18 })) : null) : null,
    // 새 기기 승인 카드(#574)가 초대 카드보다 위 — 같은 사람이 지금 기다리고 있는 일이다.
    candidates.length > 0 ? el('section', { class: 'invites candidates', 'aria-label': strings.candidates.sectionTitle, 'data-testid': 'candidate-section' },
      el('ul', { class: 'invite-list' }, candidates.map(candidateCard))) : null,
    invites.length > 0 ? el('section', { class: 'invites', 'aria-label': strings.lobby.inviteSectionTitle },
      el('ul', { class: 'invite-list' }, invites.map(inviteCard))) : null,
    turnRooms.length > 0 ? signed(el('nav', { class: 'turn-rooms', 'aria-label': r.turnTitle, 'data-testid': 'turn-rooms' },
      turnRooms.map((room) => { const name = room.name || room.roomId; return el('button', { type: 'button', class: 'turn-room', 'data-room-id': room.roomId,
        'aria-current': room.roomId === currentRoomId ? 'true' : null, onclick: () => onSelect(room.roomId) },
      el('span', { class: 'turn-pill' }, strings.choices.turn),
      el('span', { class: 'turn-text' }, name, el('span', { class: 'turn-wait' }, r.turnWait(subjectParticle(name)))),
      lineIcon('next', { size: 18 })); })),
    JSON.stringify(['turn-rooms', currentRoomId, turnRooms.map((room) => [room.roomId, room.name ?? null])])) : null,
    body,
    syncLine(sync, 'sync-foot'),
    // 이 기기의 ID — 시안의 목록에는 없다. 화면에는 설정 시트가 보여 주고, 여기 것은 화면 읽기와 시험만 읽는다.
    el('p', { class: 'visually-hidden' }, r.deviceLabel, ' ', el('span', { 'data-testid': 'device-label' }, deviceLabel))), frame);
}

/**
 * parent 의 자식을 desired(새로 만든, 미부착)와 같게 맞추되 key·서명이 같은 부착 노드는 옮기기만 한다.
 * @returns {Element[]} 부착된 순서대로
 */
function reconcileChildren(parent, desired, keyOf) {
  const mounted = new Map();
  for (const child of [...parent.children]) {
    const key = keyOf(child);
    if (key != null && !mounted.has(key)) mounted.set(key, child);
  }
  const next = desired.map((fresh) => {
    const old = mounted.get(keyOf(fresh));
    return old && signatureOf(old) !== undefined && signatureOf(old) === signatureOf(fresh) ? old : fresh;
  });
  let previous = null;
  for (const node of next) {
    const expected = previous ? previous.nextSibling : parent.firstChild;
    if (expected !== node) parent.insertBefore(node, expected);
    previous = node;
  }
  while (previous ? previous.nextSibling : parent.firstChild) (previous ? previous.nextSibling : parent.firstChild).remove();
  return next;
}

const keyOfRow = (node) => node.dataset?.key ?? null;

/**
 * 목록 갱신 전: 키 포커스(PageUp/Down 위치)가 있는 방 행의 roomId. 목록 밖이거나 방 행이 아니면 null.
 * @param {Element|null} pane  .pane-list
 * @param {Document|null} doc
 */
export function focusedRoomRowId(pane, doc) {
  const active = doc?.activeElement;
  if (!active || !pane?.contains?.(active)) return null;
  const row = active.closest?.('button.room-item');
  return row && pane.contains(row) ? (row.dataset?.roomId ?? null) : null;
}

/**
 * 목록 갱신이 포커스된 방 행을 새 노드로 바꿨으면(시간 라벨 「1분 전」→「2분 전」·미리보기·불 세기·안 읽음이
 * 바뀐 행, 또는 틀이 바뀐 pane 전체) 포커스가 body 로 떨어진다 — 하이라이트가 사라지고 Enter 가 먹지 않아
 * 「고른 뒤 빨리 Enter」해야 했다(2026-11-01 오너, 안드로이드 크롬). 패밀리챗 restoreRoomListFocus 와 같은
 * 규칙으로, 포커스가 떨어졌을 때만(body·null·문서에서 빠진 노드) 같은 방의 새 행으로 돌려준다.
 * 다른 곳(시트·작성창)으로 옮겨 간 포커스는 건드리지 않는다. 스크롤은 그대로 둔다(preventScroll).
 * @returns {boolean} 포커스를 돌려줬으면 true
 */
export function restoreRoomRowFocus(pane, roomId, doc) {
  if (!roomId || !pane) return false;
  const active = doc?.activeElement;
  if (active && active !== doc.body && active.isConnected !== false) return false;
  const row = Array.from(pane.querySelectorAll('button.room-item')).find((button) => button.dataset?.roomId === roomId);
  if (!row) return false;
  row.focus({ preventScroll: true });
  return true;
}

function updateListPane(shell, fresh) {
  const old = shell.querySelector(':scope > .pane-list');
  if (!old) { shell.prepend(fresh); return; }
  const doc = shell.ownerDocument;
  const focusedRoom = focusedRoomRowId(old, doc);
  if (signatureOf(old) !== signatureOf(fresh)) {
    // The list pane is the room list's scroll container — a plain replace would throw a
    // scrolled-down list back to the top (2026-10-26, #502). Keep the reader's position.
    const top = old.scrollTop;
    old.replaceWith(fresh);
    if (top > 0) fresh.scrollTop = top;
    restoreRoomRowFocus(fresh, focusedRoom, doc);
    return;
  }
  // Same frame: the sync line (last sync time — changes every few seconds) is left out of the
  // signature, so swap just that <p>. A fresh node, not an in-place text edit, keeps the
  // role="status" region from being re-announced on every sync, as the whole-pane swap did.
  // It sits in two places (header, and the list foot for the office theme); only one is displayed.
  for (const place of ['.sync-line', '.sync-foot']) {
    const oldLine = old.querySelector(place);
    const freshLine = fresh.querySelector(place);
    if (oldLine && freshLine && (oldLine.className !== freshLine.className || oldLine.textContent !== freshLine.textContent)) {
      oldLine.replaceWith(freshLine);
    }
  }
  // rooms.length > 0 is in the frame, so both panes have the list or both show the empty card.
  const oldRooms = old.querySelector('ul.rooms');
  const freshRooms = fresh.querySelector('ul.rooms');
  if (oldRooms && freshRooms) reconcileChildren(oldRooms, [...freshRooms.children], keyOfRow);
  // 「내 차례」 모음(4차 1a)은 틀 서명 밖 — 행처럼 따로 맞춘다(방에 답하면 빠지고, 새 질문이 오면 생긴다).
  const oldTurn = old.querySelector(':scope > .turn-rooms');
  const freshTurn = fresh.querySelector(':scope > .turn-rooms');
  if (oldTurn && !freshTurn) oldTurn.remove();
  else if (freshTurn && (!oldTurn || signatureOf(oldTurn) !== signatureOf(freshTurn))) {
    if (oldTurn) oldTurn.replaceWith(freshTurn);
    else old.querySelector(':scope > ul.rooms, :scope > .empty')?.before(freshTurn);
  }
  restoreRoomRowFocus(old, focusedRoom, doc);
}

// ---- 방 pane ----

const NEAR_BOTTOM_PX = 48;
const isNearBottom = (list) => list.scrollHeight - list.scrollTop - list.clientHeight <= NEAR_BOTTOM_PX;

function firstVisibleRow(list) {
  const top = list.scrollTop + list.offsetTop;
  for (const node of list.children) if (node.offsetTop + node.offsetHeight > top) return node;
  return null;
}

/** 첨부 본체를 받아 저장한다(blob 링크). 내용으로 판별된 이미지·PDF 는 attachment-<seq>.jpg·.pdf 등 + 그 MIME,
 *  나머지는 attachment-<seq>.bin + 불활성 MIME(attachment-view.js downloadSpec).
 *  단추에는 아이콘만 있다: 받는 동안은 눌리지 않고(점선) 접근성 이름이 바뀌며, 실패는 토스트로 알린다. */
async function downloadAttachment(entry, button, onOpenAttachment) {
  const label = button.getAttribute('aria-label');
  button.disabled = true;
  button.setAttribute('aria-label', strings.chat.downloading);
  try {
    const bytes = await onOpenAttachment(entry);
    const {name, type} = downloadSpec(entry.seq, entry.image?.type ?? (entry.pdf ? PDF_TYPE : contentType(bytes)), entry.fileName);
    const url = URL.createObjectURL(new Blob([bytes], { type }));
    const link = el('a', { href: url, download: name, hidden: true });
    document.body.append(link);
    link.click();
    link.remove();
    setTimeout(() => URL.revokeObjectURL(url), 10_000);
  } catch (error) {
    console.error('attachment download failed', error);
    setStatus(shellRoot ?? document.body, strings.chat.downloadFailed, 'warn');
  } finally {
    button.disabled = false;
    button.setAttribute('aria-label', label);
  }
}

/** 내려받기 단추(파일 칸의 줄 · 파일 말풍선). name 은 접근성 이름에 들어갈 파일 이름. */
const downloadButton = (entry, name, onOpenAttachment) => el('button', { type: 'button', class: 'icon ghost tool download', 'aria-label': strings.chat.downloadLabel(name), title: strings.chat.download,
  onclick: (event) => downloadAttachment(entry, event.currentTarget, onOpenAttachment) }, lineIcon('download'));

// ---- 에이전트 답장 마크다운(iOS #405 와 같은 블록 규칙) ----
// agent-markdown.js 가 돌려준 문자열을 el() 로만 넣는다 — 전부 텍스트 노드, innerHTML·원격 이미지 없음.
// 링크(오너 2026-11-16): `[글자](주소)` 조각과 글 속 http(s) 주소는 어떤 호스트든 <a>(service-links.js agentLinkParts). 코드 안은 글자 그대로.

const agentAnchor = (href, children) => el('a', { href, target: '_blank', rel: 'noopener noreferrer', class: 'service-link' }, children);
/** 에이전트 글 → 글자·<a> 조각(http·https 주소면 호스트와 상관없이). */
const agentLinkNodes = (text) => agentLinkParts(text).map((part) => (typeof part === 'string' ? part : agentAnchor(part.href, part.text)));

/**
 * 링크 규칙(마크다운 말풍선의 글 조각·`[글자](주소)` 조각을 무엇으로 그릴지): 어떤 호스트든 http·https 면 링크.
 * 에이전트 글(오너 2026-11-16)과 사람의 서식 글(전달·붙여넣은 보고서, #1033 오너 2026-12-11)이 같은 규칙이다.
 */
const AGENT_LINKS = { text: agentLinkNodes, link: (span) => [agentAnchor(span.href, span.text)] };

// 굵게·기울임·취소선 안쪽은 다시 나눈다(**`코드` 굵게**). 한 겹마다 기호 2자 이상이 줄어 깊이는 글 길이로 묶인다.
const inlineNodes = (text, links = AGENT_LINKS) => inlineSpans(text).flatMap((span) => {
  if (span.style === 'text') return links.text(span.text);
  if (span.style === 'link') return links.link(span);
  return [el(span.style, {}, span.style === 'code' ? span.text : inlineNodes(span.text, links))];
});

function markdownBlock(block, links = AGENT_LINKS) {
  const inline = (text) => inlineNodes(text, links);
  switch (block.type) {
    case 'heading': {
      const level = Math.min(block.level, 3);
      return el('p', { class: `md-h md-h${level}`, role: 'heading', 'aria-level': String(level + 2) }, inline(block.text));
    }
    case 'list':
      return el('ul', { class: 'md-list' }, block.items.map((item) => el('li', { class: `md-lvl-${item.level}` },
        el('span', { class: item.marker ? 'md-marker num' : 'md-marker', 'aria-hidden': 'true' }, item.marker ?? '•'),
        el('span', { class: 'md-item' }, inline(item.text)))));
    case 'table':
      // 네 칸이 넘는 표는 칸마다 폭을 지키고(styles.css .wide) 표만 옆으로 밀린다.
      return el('div', { class: block.header.length > 4 ? 'md-table wide' : 'md-table', style: block.header.length > 4 ? `--cols: ${block.header.length}` : null }, el('table', {},
        el('thead', {}, el('tr', {}, block.header.map((cell) => el('th', { scope: 'col' }, inline(cell))))),
        el('tbody', {}, block.rows.map((row) => el('tr', {}, row.map((cell) => el('td', {}, inline(cell))))))));
    case 'code':
      return el('pre', { class: 'md-code' }, el('code', {}, block.text));
    case 'quote':
      return el('blockquote', { class: 'md-quote' }, inline(block.text));
    case 'ask':
      // #913: 선택지 없는 필수 질문 — 라벨 + 질문(굵게 + 밑줄, styles.css .md-ask-q).
      // 라벨과 질문 사이는 여백이 아니라 실제 공백 글자다 — 복사·붙여넣기에서 「직접 답변바로…」처럼 붙지 않게(iOS·Android 와 같다).
      return el('p', { class: 'md-ask' },
        el('span', { class: 'md-ask-label' }, strings.chat.directAnswerLabel),
        ' ',
        el('span', { class: 'md-ask-q' }, inline(block.text)));
    case 'rule':
      return el('hr', { class: 'md-rule' });
    default:
      return el('p', { class: 'md-p' }, inline(block.text));
  }
}

/** 말풍선 글: 허용 링크만 <a>, 나머지는 글 그대로(service-links.js). 호스트 집합은 preview-sites.js 링크 집합에서 고른다. */
function serviceLinkNodes(text, hosts, alertRefs = false) {
  return linkParts(text, hosts).flatMap((part) => (typeof part === 'string'
    ? (alertRefs ? alertRefNodes(part) : [part])
    : [el('a', { href: part.href, target: '_blank', rel: 'noopener noreferrer', class: 'service-link' }, part.text)]));
}

// ---- 플릿 알림 `#번호` → 원래 알림으로 이동(alert-refs-v1, ALERT-REFS-V1.md) ----
// 참조만 링크(자기 번호는 글 그대로). 대상은 누를 때 화면에서 찾는다 — 말풍선은 서명이 같으면 다시 만들지 않으므로
// 그릴 때의 타임라인을 붙잡지 않는다. 대상 = 같은 타임라인의 플릿 알림 말풍선 중 data-alert-id 가 그 번호인 마지막 것(누른 글 제외).
const ALERT_MISSING_MS = 2500;
function alertRefNodes(text) {
  const { refs } = parseAlertRefs(text);
  if (refs.length === 0) return [text];
  const out = [];
  let at = 0;
  for (const ref of refs) {
    if (ref.start > at) out.push(text.slice(at, ref.start));
    out.push(el('a', { href: '#', class: 'alert-ref', 'data-alert-ref': ref.id, title: strings.chat.alertRefJump,
      onclick: (event) => { event.preventDefault(); jumpToAlert(event.currentTarget, ref.id); } }, text.slice(ref.start, ref.end)));
    at = ref.end;
  }
  if (at < text.length) out.push(text.slice(at));
  return out;
}
function jumpToAlert(anchor, id) {
  const list = anchor.closest('ul.timeline');
  const from = anchor.closest('li.bubble');
  const targets = list ? [...list.querySelectorAll(`li.bubble[data-alert-id="${CSS.escape(id)}"]`)].filter((li) => li !== from) : [];
  const target = targets.at(-1);
  if (target && jumpToBubble(list, target.dataset.key)) return;
  const body = anchor.closest('.body');
  if (!body || body.querySelector('.alert-ref-missing')) return;
  const hint = el('span', { class: 'alert-ref-missing', role: 'status' }, strings.chat.alertRefMissing);
  body.append(hint);
  setTimeout(() => hint.remove(), ALERT_MISSING_MS);
}

// ---- 링크 미리보기 카드(#683 2단계 「계약 v1」 → #690 「계약 v2」 → #1162 「open」 확장, link-preview.js · preview-sites.js) ----
// 사람·서비스 봇 말풍선에서 preview:true 사이트의 첫 링크(폴백 = 첫 x.com 글 주소, open 모드 = 평범한 호스트의 첫 https 링크)에만.
// 말풍선(.body)이 화면 근처에 오면 그때 /v2/preview 를 묻는다(lazy).
// 제목 아래에 응답의 사이트 이름(`site`)을 작게, 카드를 누르면 말풍선의 원 링크로 간다(응답 url 은 쓰지 않는다).
// 릴레이 라우트가 꺼져 있거나(404) 실패하면 카드 없이 링크만 — 조용히. 카드 글은 전부 텍스트 노드(innerHTML 없음).
// 이미지는 릴레이 상대 경로(/v2/preview/image?u=…, 같은 origin = CSP img-src 'self', Access 쿠키가 같이 실린다)를 그대로 쓴다.

const linkPreviews = createLinkPreviews();
/** 지켜보는 말풍선 본문 → 카드를 채울 자리. */
const previewSlots = new Map();
let previewObserver = null;

function linkCard(card) {
  const image = card.image && !linkPreviews.imageDead(card.image)
    ? el('img', { class: 'link-card-image', src: card.image, alt: '', loading: 'lazy', decoding: 'async', referrerpolicy: 'no-referrer',
        onload: (event) => keepBottom(event.currentTarget, event.currentTarget.offsetHeight),
        onerror: (event) => { linkPreviews.imageFailed(card.image); event.currentTarget.remove(); } })
    : null;
  return el('a', { class: 'link-card', href: card.url, target: '_blank', rel: 'noopener noreferrer', 'data-testid': 'link-card' },
    el('span', { class: 'icon-box' }, lineIcon('link', { size: 18 })),
    el('span', { class: 'link-card-texts' },
      card.title ? el('span', { class: 'link-card-title' }, card.title) : null,
      card.site ? el('span', { class: 'link-card-site' }, card.site) : null,
      card.description ? el('span', { class: 'link-card-desc' }, card.description) : null),
    image);
}

/** 맨 아래 근처에서 보던 타임라인이면, 카드·사진이 뒤늦게 붙어 늘어난 만큼 따라 내려간다. */
function keepBottom(node, grew = 0) {
  const list = node?.closest?.('.timeline');
  if (!list || isCaretMode(list)) return;
  if (list.scrollHeight - list.scrollTop - list.clientHeight <= NEAR_BOTTOM_PX + grew) list.scrollTop = list.scrollHeight;
}

function fillPreview(slot, card) {
  if (!card) { slot.remove(); return; }
  const node = linkCard(card);
  slot.replaceChildren(node);
  slot.hidden = false;
  keepBottom(slot, slot.offsetHeight);
}

function loadLinkPreview(anchor) {
  const slot = previewSlots.get(anchor);
  previewSlots.delete(anchor);
  previewObserver?.unobserve(anchor);
  if (!slot) return;
  linkPreviews.get(slot.dataset.target).then((card) => fillPreview(slot, card));
}

function watchPreview(anchor, slot) {
  // 재렌더는 새 행을 만든 뒤 서명이 같으면 버린다(reconcileChildren) — 붙은 행만 지켜본다.
  queueMicrotask(() => {
    if (!anchor.isConnected) return;
    previewSlots.set(anchor, slot);
    const Observer = globalThis.IntersectionObserver;
    if (typeof Observer !== 'function') { loadLinkPreview(anchor); return; }
    previewObserver ??= new Observer((entries) => {
      for (const entry of entries) if (entry.isIntersecting) loadLinkPreview(entry.target);
      for (const watched of [...previewSlots.keys()]) if (!watched.isConnected) { previewSlots.delete(watched); previewObserver.unobserve(watched); }
    }, { rootMargin: '200px 0px' });
    previewObserver.observe(anchor);
  });
}

/** 말풍선 안 맨 아래의 카드 자리. 이미 아는 결과면 바로 그리고(카드 없음이면 null), 모르면 숨긴 자리를 두고 본문이 보일 때 묻는다. */
function linkPreviewSlot(text, anchor, links) {
  const target = previewTarget(text, links);
  if (!target) return null;
  const known = linkPreviews.peek(target);
  if (known === null) return null;
  if (known) return el('div', { class: 'link-preview', 'data-testid': 'link-preview' }, linkCard(known));
  const slot = el('div', { class: 'link-preview', 'data-testid': 'link-preview', 'data-target': target, hidden: true });
  watchPreview(anchor, slot);
  return slot;
}

/**
 * 4차-3 결정 1(#954): 사용자가 직접 접거나(true) 펼친(false) 보고서 카드의 글 키 — 다시 그려도 그대로(이 탭이 열려 있는 동안만, 저장하지 않는다).
 * 손대지 않은 카드는 방의 기본값: 보통은 펼침, `foldsReports` 방(커뮤니티 뉴스, 오너 2026-12-21)은 접힘.
 */
const reportFoldChoice = new Map();

/** 이 보고서 카드가 지금 접혀 있는가 — 사용자의 선택, 없으면 방의 기본값. */
function reportCollapsed(entry, roomId) {
  return reportFoldChoice.get(entry.key) ?? foldsReports(roomId);
}

/** 보고서 카드의 코드(방향안 1c): 「코드 N줄」 머리 + 접힘이 기본. 펼치면 지금과 같은 코드 상자. */
function reportCodeBlock(block) {
  const lines = block.text === '' ? 0 : block.text.split('\n').length;
  return el('details', { class: 'md-code-block', 'data-testid': 'report-code' },
    el('summary', {}, lineIcon('next', { size: 16 }), strings.chat.reportCode(lines)),
    el('pre', { class: 'md-code' }, el('code', {}, block.text)));
}

/**
 * 보고서 카드의 제목과 본문. 첫 블록이 제목이면 카드 머리로 올리고 본문에서는 뺀다(같은 제목을 두 번 읽지 않게). 제목으로 시작하지 않으면
 * 머리에는 「보고서」라고만 적는다. 본문은 에이전트 서식 블록 그대로고 코드만 접힌다. 판정 상한을 넘는 긴 글은 평문(링크만).
 * asked = 「직접 답변」 줄은 아래 질문 카드가 보이므로 뺀다.
 */
function reportParts(text, asked = false) {
  const blocks = (text.length > MAX_SOURCE ? [] : parseBlocks(text)).filter((block) => !(asked && block.type === 'ask'));
  const heading = blocks[0]?.type === 'heading' ? blocks[0] : null;
  const rest = heading ? blocks.slice(1) : blocks;
  return {
    title: heading
      ? el('p', { class: 'report-title', role: 'heading', 'aria-level': String(Math.min(heading.level, 3) + 2) }, inlineNodes(heading.text))
      : el('span', { class: 'report-kind' }, strings.chat.reportLabel),
    body: el('div', { class: 'body md report-body', 'data-testid': 'agent-markdown' }, text.length > MAX_SOURCE
      ? el('p', { class: 'md-p' }, agentLinkNodes(text))
      : rest.map((block) => (block.type === 'code' ? reportCodeBlock(block) : markdownBlock(block)))),
  };
}

/**
 * 알림 카드의 본문: 글은 평문 그대로(오너 2026-12-07)고 첫 줄만 제목으로 굵게 보인다. 제목 뒤의 빈 줄은 제목 조각 안에 남겨 두어
 * (화면에는 안 보인다, styles.css .alert-title) 글자를 고르거나 읽을 때 원문이 바뀌지 않는다.
 */
function alertBody(text, hosts) {
  const title = [], rest = [];
  for (const node of serviceLinkNodes(text, hosts, true)) {
    const lineEnd = rest.length === 0 && typeof node === 'string' ? /\n+/.exec(node) : null;
    if (!lineEnd) { (rest.length === 0 ? title : rest).push(node); continue; }
    const at = lineEnd.index + lineEnd[0].length;
    title.push(node.slice(0, at));
    rest.push(node.slice(at));   // 비어 있어도 넣는다 — 제목이 끝났다는 표시다
  }
  return el('div', { class: 'body' }, el('span', { class: 'alert-title' }, title), rest);
}

/** 접힌 보고서의 한 줄: 첫 제목, 없으면 첫 글줄(서식 기호는 걷어낸다). */
export function reportSummary(text) {
  const blocks = text.length > MAX_SOURCE ? [] : parseBlocks(text);
  const heading = blocks.find((block) => block.type === 'heading');
  const line = String(text).split('\n').find((l) => l.trim() !== '') ?? '';
  // 첫 글줄의 줄머리 표시(`# ` · `> ` · `- ` · `* ` · `1. `)만 뗀다 — 제목 글 안의 `#947` 같은 글자는 그대로.
  const raw = heading ? heading.text : line.replace(/^[ \t]*(?:#{1,6}[ \t]+|>[ \t]?|[-*+][ \t]+|[0-9]{1,3}[.)][ \t]+)/, '');
  const plain = raw.replaceAll('**', '').replaceAll('__', '').replaceAll('`', '').replace(/[ \t]+/g, ' ').trim();
  return plain.length > 120 ? `${plain.slice(0, 119)}…` : plain;
}

/** 보고서 카드를 접거나 편다. 고른 대로 기억해 다시 그려도 그대로다. */
function foldReport(row, key, fold) {
  row.classList.toggle('collapsed', fold);
  reportFoldChoice.set(key, fold);
  const toggle = row.querySelector('.report-toggle');
  setToolText(toggle, fold ? strings.chat.reportExpand : strings.chat.reportCollapse);
  toggle.setAttribute('aria-expanded', fold ? 'false' : 'true');
  // 알림 카드는 펼치면 「펼치기」가, 접으면 ⋯ 가 화면에서 빠진다 — 포커스가 사라지지 않게 남은 단추로 옮긴다.
  row.querySelector(fold ? '.report-toggle' : '.report-more')?.focus({ preventScroll: true });
}

/** 알림 카드의 ⋯: 접기와 복사. 제목 줄에는 공유와 이것만 있다. */
function alertMoreButton(entry, text, title) {
  const more = el('button', { type: 'button', class: 'icon tool report-more', 'data-testid': 'report-more', 'aria-label': strings.chat.alertMore, title: strings.chat.alertMore, 'aria-haspopup': 'dialog',
    onclick: () => openMenuSheet(shellRoot ?? document.body, { title, items: [
      { label: strings.chat.reportCollapse, testid: 'report-more-fold', run: () => foldReport(more.closest('li.bubble'), entry.key, true) },
      { label: strings.copy, testid: 'report-more-copy', run: async () => {
        const ok = await copyText(text);
        setStatus(shellRoot ?? document.body, ok ? strings.app.copied : strings.app.copyFailed, ok ? 'ok' : 'warn');
      } },
    ] }) }, lineIcon('more', { size: 18 }));
  return more;
}

/**
 * 보고서 카드의 머리. 접히면 한 줄 「종이 · 제목 · 시각 · 펼치기」(줄 전체가 「펼치기」로 눌린다), 펼치면 제목과 접기 · 복사 · 공유.
 * 두 모양을 함께 그려 두고 li 의 .collapsed 로 하나만 보인다. 「복사」는 스킬 줄을 뗀 본문 그대로다.
 * 알림 카드(alert)는 제목이 본문의 첫 줄이라 머리에는 단추만 있다: 공유와 ⋯(접기, 복사).
 */
function reportHead(entry, { text, summary, title, when, collapsed, alert }) {
  const toggle = el('button', { type: 'button', class: 'tool report-toggle', 'data-testid': 'report-toggle', 'aria-expanded': collapsed ? 'false' : 'true',
    onclick: () => { const row = toggle.closest('li.bubble'); foldReport(row, entry.key, !row.classList.contains('collapsed')); },
  }, lineIcon('down', { size: 18 }), toolText(collapsed ? strings.chat.reportExpand : strings.chat.reportCollapse));
  return el('div', { class: 'report-head', 'data-testid': 'report-head' },
    lineIcon('doc'),
    el('p', { class: 'report-summary', 'data-testid': 'report-summary' }, summary),
    when ? el('span', { class: 'report-time' }, when) : null,
    title,
    el('span', { class: 'report-actions' }, toggle,
      alert ? [shareButton(text, summary, true), alertMoreButton(entry, text, summary)] : [copyButton(() => copyText(text), strings.copy, 'copy'), shareButton(text, summary)]));
}

function agentMarkdownBody(text) {
  return el('div', { class: 'body md', 'data-testid': 'agent-markdown' }, parseBlocks(text).map((block) => markdownBlock(block)));
}

/** 사람 말풍선의 서식 글(에이전트 보고서를 전달·붙여넣은 글 등): 에이전트 글과 같은 블록으로 그리되 글 조각은 links 의 규칙(부른 이름 표지). */
function personMarkdownBody(text, links = AGENT_LINKS) {
  return el('div', { class: 'body md', 'data-testid': 'person-markdown' }, parseBlocks(text).map((block) => markdownBlock(block, links)));
}

// ---- 부른 에이전트(2026-12-22 「A 둘레」) ----
// 여럿이 쓰는 방에서는 이름을 부른 에이전트만 답한다. 누구를 부른 글인지 내 말풍선에 보인다: 글 속 이름은 굵게 앞에 점을 찍고
// (조사는 그대로), 말풍선 아래에 「하람✴️에게」. 판정은 봇과 같은 mention.js, 부를 수 있는 이름은 strings.js callableAgents.

const NO_AGENTS = { agents: [], words: [], key: '' };
const callableOf = (agents) => (agents?.length ? { agents, words: agents.flatMap((agent) => agent.words), key: JSON.stringify(agents) } : NO_AGENTS);

/** 내 글 → 부른 에이전트. 방을 다시 그릴 때마다 긴 글을 다시 훑지 않게 글마다 기억한다. */
const calledIn = new WeakMap();
/** 내 글이 부른 에이전트의 보여 줄 이름(부른 차례대로). 개인방은 부를 이름이 없어 늘 비어 있다. */
function calledNames(entry, { agents, words, key }) {
  if (!entry.isMe || entry.kind !== 'text' || words.length === 0) return [];
  const known = calledIn.get(entry);
  if (known?.key === key && known.body === entry.body) return known.names;
  const names = [...new Set(mentionRanges(entry.body, words).map(({ word }) => agents.find((agent) => agent.words.includes(word)).name))];
  calledIn.set(entry, { key, body: entry.body, names });
  return names;
}

/** 글 조각에서 부른 이름만 따로 감싼다. */
function mentionNodes(text, words) {
  const out = [];
  let at = 0;
  for (const { start, end } of mentionRanges(text, words)) {
    if (start > at) out.push(text.slice(at, start));
    out.push(el('span', { class: 'mention' }, text.slice(start, end)));
    at = end;
  }
  if (at < text.length) out.push(text.slice(at));
  return out;
}
const mentionLinks = (words) => ({ ...AGENT_LINKS, text: (text) => agentLinkNodes(text).flatMap((node) => (typeof node === 'string' ? mentionNodes(node, words) : [node])) });

/** 「다시 불러오기」(#544 B). 다시 부르는 동안은 버튼을 잠그고 문구만 바꾼다. */
function previewRetry(entry, onRetryPreview) {
  if (!entry.previewFailed || !onRetryPreview) return null;
  const busy = Boolean(entry.previewBusy);
  return el('button', { type: 'button', class: 'ghost small retry-preview', 'data-testid': 'retry-preview', disabled: busy ? true : null, onclick: () => onRetryPreview(entry) },
    busy ? strings.chat.previewRetrying : strings.chat.previewRetry);
}

/** 불러오지 못한 첨부가 사진인 줄 아는가: 보낸 쪽이 적은 크기(w · h)나 사진 확장자. 내용은 받아 봐야 아니 그 밖은 사진이라고 하지 않는다. */
const looksLikePhoto = (entry) => mediaDims(entry.dims) !== null || /\.(?:jpe?g|png|gif|webp|heic|heif|avif)$/i.test(entry.fileName ?? '');

/**
 * 파일 말풍선 한 줄: 종이(사진) 그림 · 이름과 크기 · 단추들. 파일명(#544 C)은 file-v2 수신분은 보낸 쪽 이름(file-v2.js safeFileName 으로 줄인 것),
 * file-v1 은 와이어에 이름이 없어 「파일」.
 * PDF(#697, 내용 `%PDF-` 판별)는 줄을 누르면 새 탭의 브라우저 PDF 뷰어로 연다 — 한데 CSP(frame-src·object-src)는 그대로, 페이지 안 끼워 넣기 없이
 * 같은 출처 blob URL 을 새 탭으로(Chromium 151 에서 실측). 「열기」가 그 링크고 줄 전체로 넓혀 둔다(styles.css .pdf-open). 저장은 내려받기 단추.
 * 불러오지 못했으면(#544 B) 그 말과 「다시 불러오기」. 사진이면 내려받기는 두지 않는다(오너 요청 2026-10-27 — 다시 불러와 크게 본 뒤 저장한다).
 */
function fileBody(entry, onOpenAttachment, onRetryPreview) {
  const c = strings.chat;
  const retry = previewRetry(entry, onRetryPreview);
  const lostPhoto = Boolean(entry.previewFailed) && looksLikePhoto(entry);
  const known = entry.fileName || (entry.pdf ? c.pdfUnnamed : null);
  const name = lostPhoto ? c.photoFailed : known ?? (entry.previewFailed ? c.previewFailed : c.fileUnnamed);
  const size = humanSize(entry.size ?? 0);
  return el('div', { class: `body file${entry.pdf ? ' pdf' : ''}${lostPhoto ? ' lost-photo' : entry.previewFailed ? ' lost-file' : ''}` },
    lostPhoto ? lineIcon('photo', { size: 26 }) : el('span', { class: 'icon-box' }, lineIcon('doc', { size: 20 })),
    el('span', { class: 'file-texts', role: entry.previewFailed ? 'status' : null },
      el('span', { class: 'file-label' }, name), ' ',
      el('span', { class: 'meta' }, entry.previewFailed && !lostPhoto && known ? `${c.previewFailed} · ${size}` : size)),
    retry,
    entry.pdf ? el('a', { class: 'pdf-open', href: entry.pdf.url, target: '_blank', rel: 'noopener', 'data-testid': 'pdf-open', title: c.pdfOpen, 'aria-label': c.fileOpenLabel(name) }, c.fileOpen) : null,
    onOpenAttachment && !lostPhoto ? downloadButton(entry, entry.fileName || strings.box.file, onOpenAttachment) : null);
}

/** 보낸 이: 이름만 적는다. 에이전트인지는 점(CSS ::before, 사람 크림 · 에이전트 파랑)이 말하고, 점을 못 보는 보조기기에는 글로 알린다. */
const senderLabel = (name, isAgent) => (isAgent && name ? [name, el('span', { class: 'visually-hidden' }, ` ${strings.chat.agentSpoken}`)] : name);

// ---- 에이전트 선택지 카드(#620, AGENT-CHOICES-V1.md §3) ----
// 상태(open/answered/dismissed)는 app.js 가 타임라인에서 계산해 넘긴다(agent-choices.js choiceState). 고른 번호(Set, 복수 선택 #624)는
// 이 화면만의 상태라 서명에 넣지 않는다: 같은 서명이면 붙어 있는 노드(그 DOM 의 선택)를 그대로 두고, 보내는 중 잠금·방 전환으로 다시 그려질 때는
// 아래 맵(choice.id = 방 + entry 키)에서 되살린다. 답이 오거나 카드가 닫히면 지운다.
const choiceSelection = new Map();
// 열린 카드 노드 → 단축키(#629, §3.1)가 쓰는 조작: 행 탭·[보내기]와 같은 toggle/submit 을 그대로 부른다.
const choiceControls = new WeakMap();
/** 하드웨어 키보드가 있다고 볼 수 있을 때만(웹: `(pointer: fine)`) 열린 카드 아래 단축키 안내를 붙인다. */
const finePointer = () => typeof window !== 'undefined' && typeof window.matchMedia === 'function' && Boolean(window.matchMedia('(pointer: fine)')?.matches);

/** 허락 카드(#1058) 서명 — 요청 줄 · 상태 · open 일 때만 잠금. */
const approvalSignature = (choice) => ['approval', choice.approvalState ?? null, choice.allowed ?? null, choice.approval ?? null,
  choice.approvalState === 'open' ? [Boolean(choice.sending), Boolean(choice.disabled)] : null];

/** 말풍선 서명에 더할 카드 서명 — 선택은 빼고, open 일 때만 잠금(보내는 중·쓸 수 없는 방)을 넣는다. */
const choiceSignature = (choice) => (choice?.state === 'approval' ? approvalSignature(choice) : choice
  ? [choice.state, choice.numbers ?? null, choice.labels ?? null, choice.choices?.items ?? null, choice.choices?.recommended ?? null, choice.choices?.recommendedNumbers ?? null, choice.choices?.mode ?? 'many',
    choice.state === 'open' ? Boolean(choice.sending) : null, choice.state === 'open' || choice.state === 'ask' ? Boolean(choice.disabled) : null,
    Boolean(choice.elsewhere), choice.ask ?? null, Boolean(choice.multi), choice.seq ?? null]
  : null);

/** 질문 번호 `Q<seq>`(#1039 §10.6, 릴레이 seq — 세 앱이 같다). 번호로 답하는 질문(§10)에만 있다 — §9 질문이거나 번호를 모르면 null. */
const questionNumber = ({ multi, seq }) => (multi && Number.isSafeInteger(seq) && seq > 0 ? strings.choices.qLabel(seq) : null);

/** 카드 머리 한 줄: 차례 알약 · 종류 · 번호. */
const turnHead = (kind, number) => el('div', { class: 'turn-head' },
  el('span', { class: 'turn-pill', 'data-testid': 'turn-pill' }, strings.choices.turn),
  el('span', { class: 'turn-kind' }, kind),
  number ? el('span', { class: 'turn-q', 'data-testid': 'turn-q' }, number) : null);

/** 카드 안의 글을 그리는 법: 에이전트 글은 서식 블록, 알림 봇 글은 평문(허용 링크와 플릿 알림의 `#번호` 만 누를 수 있다). */
const agentVoice = { blocks: (text) => parseBlocks(text).map((block) => markdownBlock(block)), inline: (text) => inlineNodes(text) };
const serviceVoice = (hosts, alertRefs) => {
  const inline = (text) => serviceLinkNodes(text, hosts, alertRefs);
  return { inline, blocks: (text) => (text ? [el('p', { class: 'md-p' }, inline(text))] : []) };
};

/** 카드 안의 글 한 덩이. 질문(.turn-question)은 굵고 덧붙인 글은 조용하다. */
const turnBody = (nodes, kind = '') => (nodes.length ? el('div', { class: `turn-body body md${kind}`, 'data-testid': 'agent-markdown' }, nodes) : null);
const questionLine = (nodes) => el('p', { class: 'turn-question' }, nodes);
/** 선택 카드의 질문 글(agent-choices.js choiceLayout). above = 질문 위의 글까지 함께 — 보고서면 그 글은 카드 밖에 있다. */
const choiceBody = (layout, voice, above) => turnBody([...(above ? voice.blocks(layout.above) : []),
  ...layout.parts.map(({ text, main }) => (main ? questionLine(voice.inline(text)) : el('p', { class: 'md-p' }, voice.inline(text))))]);
/** 직접 답변 카드의 질문 글: 「직접 답변」 줄은 모두 질문이다. only = 다른 글은 카드 밖(보고서)에 있다. */
const askBody = (text, only) => turnBody(parseBlocks(text).filter((block) => !only || block.type === 'ask')
  .map((block) => (block.type === 'ask' ? questionLine(inlineNodes(block.text)) : markdownBlock(block))));

/** 카드가 보낼 글에 실을 질문 정보(#1039 §10.3): 종류·개수(또는 질문 한 줄) + 번호·이름. 선택지 라벨은 싣지 않는다(§9.2). */
const questionOf = (choice, entry, kindFields) => ({ ...kindFields, seq: choice.seq ?? null, name: entry?.senderName || displayName(entry?.sender ?? ''), multi: Boolean(choice.multi) });

/**
 * [답변 안 함] 버튼(#1009, 규격 §9.2): 평소 전송 경로(app.js onDismiss → sendText)로 질문 인용 줄 + `답변 안 함` 을 보낸다. 보낸 글이 타임라인에 오면
 * 카드는 dismissed(선택 카드) 또는 닫힘(직접 답변)이 된다. lock(true/false)은 보내는 동안 카드를 잠그고 실패하면 푸는 호출 쪽 손잡이다.
 */
function dismissButton(lock, isLocked, question) {
  const t = strings.choices;
  const button = el('button', { type: 'button', class: 'turn-skip', 'data-testid': 'turn-dismiss', 'aria-label': t.dismissLabel, title: t.dismissLabel, onclick: () => {
    if (isLocked()) return;
    const screen = button.closest('.room-screen');
    const onDismiss = screen ? liveProps.get(screen)?.onDismiss : null;
    if (typeof onDismiss !== 'function') return;
    lock(true);
    const unlock = () => lock(false);
    // 어느 질문을 닫는지 함께 넘긴다 — app.js 가 인용 줄을 붙여 보낸다(composeDismiss, §9.2).
    Promise.resolve(onDismiss(question)).then((ok) => { if (ok === false) unlock(); }, unlock);
  } }, t.dismiss);
  return button;
}

/** 직접 답변 카드(§8 「직접 답변」 줄): 질문 글과 「답 쓰기」 — 작성창에 질문을 인용하고 커서를 둔다. */
function askCard(choice, entry, body) {
  const t = strings.choices;
  const number = questionNumber(choice);
  const write = el('button', { type: 'button', class: 'primary turn-action', 'data-testid': 'ask-write', title: t.askHint, disabled: choice.disabled ? true : null, onclick: () => {
    const screen = write.closest('.room-screen');
    const props = screen ? liveProps.get(screen) : null;
    const textarea = screen?.querySelector('.composer textarea[name=body]');
    if (!textarea || textarea.disabled || typeof props?.onQuote !== 'function') return;
    textarea.value = props.onQuote(questionOf(choice, entry, { ask: choice.ask }));
    autosize(textarea);
    textarea.focus();
    textarea.setSelectionRange(textarea.value.length, textarea.value.length);
  } }, t.askWrite);
  let busy = false;   // [답변 안 함]을 누른 뒤 app 의 결과가 올 때까지
  const skip = dismissButton((on) => { busy = on; if (card.isConnected !== false) paint(); }, () => busy || Boolean(choice.disabled),
    questionOf(choice, entry, { kind: 'ask', ask: choice.ask }));
  const card = el('div', { class: 'turn-card', 'data-testid': 'ask-card', 'data-turn': 'open', 'data-asker': entry?.isService ? 'service' : 'agent', role: 'group', 'aria-label': [number, t.askKind].filter(Boolean).join(' ') },
    turnHead(t.askKind, number), body ?? turnBody([questionLine(choice.ask)]),
    el('div', { class: 'turn-actions' }, write, skip));
  const paint = () => { const locked = busy || Boolean(choice.disabled); write.disabled = locked; skip.disabled = locked; };
  paint();
  return card;
}

/** 허락 요청의 세 줄 — 늘 모두 보인다. 봇이 방 명령에만 보내고, 그 밖의 요청은 제목뿐이다. */
function approvalLines(req) {
  if (!req.structured) return null;
  const t = strings.approval;
  // 머리말 칸과 값 사이는 실제 공백 글자 — 복사 · 화면 낭독기에서 「대상방 …」처럼 붙지 않게.
  const row = (label, value) => (value ? el('div', { class: 'approval-row', 'data-testid': 'approval-row' }, el('dt', {}, label), ' ', el('dd', {}, value)) : null);
  return el('dl', { class: 'approval-lines' }, row(t.target, req.target), row(t.summary, req.detail ?? req.summary), row(t.impact, req.impact));
}

/**
 * 답을 기다리는 허락 요청(#1058) 카드: 머리 → 요청 → 대상 · 내용 · 영향 → [허락] [거절]. 버튼은 평소 전송 경로(app.js onApprove → sendText)로
 * `승인 n`/`거절 n` 을 보낸다. 보내는 동안은 카드가 잠기고, 실패하면(false) 풀린다. 보낸 글이 타임라인에 오면 approvalRecord 가 된다.
 */
function approvalCard(choice) {
  const t = strings.approval;
  const req = choice.approval;
  if (!req || choice.approvalState !== 'open') return null;
  let pressed = null;   // 누른 단추(true 허락 · false 거절) — app 의 결과가 올 때까지
  const isLocked = () => pressed !== null || Boolean(choice.sending) || Boolean(choice.disabled);
  const decide = (allow) => {
    if (isLocked()) return;
    const screen = card.closest('.room-screen');
    const onApprove = screen ? liveProps.get(screen)?.onApprove : null;
    if (typeof onApprove !== 'function') return;
    pressed = allow; paint();
    const unlock = () => { pressed = null; if (card.isConnected) paint(); };
    Promise.resolve(onApprove(req.number, allow)).then((ok) => { if (ok === false) unlock(); }, unlock);
  };
  const allow = el('button', { type: 'button', class: 'primary turn-action approval-allow', 'data-testid': 'approval-allow', 'aria-label': t.allowLabel(req.number), onclick: () => decide(true) }, t.allow);
  const deny = el('button', { type: 'button', class: 'turn-skip approval-deny', 'data-testid': 'approval-deny', 'aria-label': t.denyLabel(req.number), onclick: () => decide(false) }, t.deny);
  const card = el('div', { class: 'turn-card approval-card', 'data-testid': 'approval-card', 'data-turn': 'open', 'data-approval': 'open', 'data-asker': 'agent', role: 'group', 'aria-label': `${t.region} ${t.number(req.number)}` },
    turnHead(t.kind, t.number(req.number)),
    req.summary ? el('p', { class: 'approval-title' }, req.summary) : null, approvalLines(req),
    el('div', { class: 'turn-actions' }, allow, deny));
  const paint = () => {
    const locked = isLocked();
    allow.disabled = locked;
    deny.disabled = locked;
    allow.textContent = pressed === true ? strings.choices.sending : t.allow;
    deny.textContent = pressed === false ? strings.choices.sending : t.deny;
    card.dataset.sending = pressed !== null || choice.sending ? 'true' : 'false';
  };
  paint();
  return card;
}

/** 답했거나 더는 답할 수 없는 허락 요청: 테두리와 단추가 없는 보통 말풍선. 봇의 처리 글을 받기 전에는 성공처럼 그리지 않는다(「처리 기다리는 중」). */
function approvalRecord({ approval: req, approvalState: state = 'closed' }) {
  const t = strings.approval;
  return el('div', { class: 'body approval-record', 'data-testid': 'approval-card', 'data-turn': 'done', 'data-approval': state },
    el('p', { class: 'approval-status', 'data-testid': 'approval-status', 'data-state': state },
      el('span', {}, state === 'answered' ? t.sending : state === 'allowed' ? t.allowed : state === 'denied' ? t.denied : t.closed), ' ', el('span', {}, t.number(req.number))),
    req.summary ? el('p', { class: 'approval-title' }, req.summary) : null, approvalLines(req));
}

/**
 * 글에 붙는 카드. body = 카드 안의 질문 글(choiceBody · askBody, 알림이면 머리까지 든 보고서 카드), more = 번호 → 그 선택지에 딸린 글, below = 선택지 아래의 글,
 * voice = 글을 그리는 법. 답했거나 「답변 안 함」으로 닫은 질문은 카드가 아니라 말풍선 아래의 조용한 한 줄이다.
 */
function choiceCard(choice, entry = null, { body = null, more = null, below = '', voice = agentVoice } = {}) {
  if (!choice) return null;
  const t = strings.choices;
  if (choice.state === 'approval') return approvalCard(choice);
  if (choice.state === 'ask') return askCard(choice, entry, body);
  if (choice.state === 'answered') {
    choiceSelection.delete(choice.id);
    // 내 다른 기기에서 답했으면 꼬리말.
    const line = t.answered(choice.numbers, choice.labels.map(shownLabel));
    return el('div', { class: 'choices-done', 'data-testid': 'choice-done' },
      el('p', { class: 'choices-answered', 'data-testid': 'choice-answered', title: line }, line),
      choice.elsewhere ? el('p', { class: 'choices-elsewhere', 'data-testid': 'choice-elsewhere' }, t.elsewhere) : null);
  }
  if (choice.state === 'dismissed') {
    choiceSelection.delete(choice.id);
    // 「답변 안 함」으로 닫음(#1009, §9.2) — 답한 카드처럼 한 줄로 접힌다.
    return el('div', { class: 'choices-done', 'data-testid': 'choice-done' },
      el('p', { class: 'choices-answered choices-dismissed', 'data-testid': 'choice-dismissed' }, t.dismissed),
      choice.elsewhere ? el('p', { class: 'choices-elsewhere', 'data-testid': 'choice-elsewhere' }, t.elsewhere) : null);
  }
  if (choice.state !== 'open') { choiceSelection.delete(choice.id); return null; }
  const { items } = choice.choices;
  // 권장 알약은 권장 번호 **모두**에(§1.7 recommendedNumbers — 여러 항목이 `(권장)` 일 수 있다). 옛 모양이면 recommended 하나.
  const recommended = new Set(choice.choices.recommendedNumbers ?? (choice.choices.recommended == null ? [] : [choice.choices.recommended]));
  // #671 PR B: 「하나만」 블록(mode one)은 라디오 — 행 탭은 바꿔 고르기, 보내는 것도 하나다.
  const one = choice.choices.mode === 'one';
  const remembered = choiceSelection.get(choice.id);
  let selected = new Set(items.filter((item) => remembered?.has(item.number)).map((item) => item.number));
  if (one && selected.size > 1) selected = new Set();   // 옛 복수 선택 기억은 버린다
  const picked = () => [...selected].sort((a, b) => a - b);
  let busy = false;   // 보내기를 누른 뒤 app 의 결과가 올 때까지(sendText false 면 풀린다)
  const rows = [], list = [];
  for (const { number, label } of items) {
    const nodes = voice.inline(shownLabel(label));   // 보내는 글은 라벨 그대로다(submit)
    const shown = nodes.map((node) => (typeof node === 'string' ? node : node.textContent)).join('');
    const row = el('button', {
      type: 'button', role: one ? 'radio' : 'checkbox', class: 'choice-row', 'data-testid': 'choice-row', 'data-number': String(number),
      'aria-label': t.row(number, shown, recommended.has(number)),
      onclick: () => toggle(number),   // many: 행마다 켜고 끈다(#624) · one: 그 행으로 바꾼다(#671 PR B)
    }, el('span', { class: 'choice-check', 'aria-hidden': 'true' }),
    el('span', { class: 'choice-num', 'aria-hidden': 'true' }, String(number)),
    el('span', { class: 'choice-label', 'aria-hidden': 'true' }, shown),
    recommended.has(number) ? el('span', { class: 'pill choice-recommended', 'aria-hidden': 'true' }, t.recommended) : null);
    // 단추 안에서는 누를 수 없는 라벨 속 링크와, 라벨에 들지 않는 들여쓴 줄은 그 행 아래에 둔다.
    const links = nodes.filter((node) => node.tagName === 'A');
    rows.push(row);
    list.push(row, turnBody([...(links.length ? [el('p', { class: 'md-p' }, links.flatMap((link, i) => (i ? [' · ', link] : [link])))] : []), ...voice.blocks(more?.get(number) ?? '')], ' choice-more'));
  }
  const send = el('button', { type: 'button', class: 'primary choice-send turn-action', 'data-testid': 'choice-send', onclick: () => submit() }, t.sendIdle);
  const isLocked = () => busy || Boolean(choice.sending) || Boolean(choice.disabled);
  // #1009: 고르지 않고 닫는 길 — [보내기] 옆 [답변 안 함]. 보내는 동안은 카드 전체가 잠긴다.
  const question = questionOf(choice, entry, { kind: 'choice', mode: one ? 'one' : 'many', count: items.length });
  const skip = dismissButton((on) => { busy = on; if (card.isConnected !== false) paint(); }, isLocked, question);
  const service = Boolean(entry?.isService);
  const mode = one ? t.kindOne : t.kindMany;
  const kind = service ? t.alertKind : mode;   // 알림 봇의 질문은 「알림 확인」
  const number = questionNumber(choice);
  const card = el('div', { class: 'choices turn-card', role: 'group', 'aria-label': [number, kind].filter(Boolean).join(' '), 'data-testid': 'agent-choices', 'data-mode': one ? 'one' : 'many',
    'data-turn': 'open', 'data-asker': service ? 'service' : 'agent' },
    turnHead(kind, number), body,
    el('div', { class: 'choice-list', role: one ? 'radiogroup' : 'group', 'aria-label': mode }, list),
    turnBody(voice.blocks(below)),
    el('div', { class: 'choice-actions turn-actions' }, send, skip),
    finePointer() ? el('p', { class: 'choice-hint', 'data-testid': 'choice-hint' }, t.keysHint) : null);
  const paint = () => {
    const locked = isLocked();
    card.dataset.locked = locked ? 'true' : 'false';
    for (const row of rows) {
      const on = selected.has(Number(row.dataset.number));
      row.setAttribute('aria-checked', on ? 'true' : 'false');
      row.disabled = locked;
    }
    send.disabled = locked || selected.size === 0;
    skip.disabled = locked;
    // 고르기 전 「고른 뒤 보내기」(점선) → 「이 답 보내기」 · 「2개 보내기」 → 보내는 중엔 카드 전체 잠김 + 「보내는 중…」.
    const label = busy || choice.sending ? t.sending : selected.size === 0 ? t.sendIdle : t.sendPicked(selected.size);
    if (send.textContent !== label) send.textContent = label;
    card.dataset.sending = busy || choice.sending ? 'true' : 'false';
  };
  const toggle = (number) => {
    selected = new Set(choiceToggle(picked(), number, one ? 'one' : 'many'));
    if (selected.size === 0) choiceSelection.delete(choice.id); else choiceSelection.set(choice.id, new Set(selected));
    paint();
  };
  // 평소 전송 경로(app.js sendText)로 compose 결과(줄마다 `"N. 라벨"`)를 보낸다. 보낸 글이 타임라인에 오면 answered 가 된다.
  const submit = () => {
    if (selected.size === 0 || send.disabled) return;
    const screen = card.closest('.room-screen');
    const onChoose = screen ? liveProps.get(screen)?.onChoose : null;
    if (typeof onChoose !== 'function') return;
    busy = true; paint();
    const unlock = () => { busy = false; if (card.isConnected) paint(); };
    Promise.resolve(onChoose(picked(), items.map((item) => item.label), question)).then((ok) => { if (ok === false) unlock(); }, unlock);
  };
  paint();
  choiceControls.set(card, {
    card: () => ({ count: items.length, selected: picked(), enabled: !isLocked() }),
    toggle: (number) => { if (!isLocked() && items.some((item) => item.number === number)) toggle(number); },
    submit,
  });
  return card;
}

/**
 * 질문이나 허락 요청에 답한 글(사람 글) → 말풍선 첫 줄 to(「Q301」 · 「#11 새 기기를 가족 방에 초대」)와 고른 답 picks. 손으로 쓴 답은 picks 가 null 이고
 * text(인용을 뗀 글)를 보인다. 답이 아니면 null. request = 「승인 11」이 답한 요청(timelineRows).
 */
function answerOf(entry, request) {
  const reply = request ? approvalReply(entry.body) : null;
  if (reply) return { to: [strings.approval.number(reply.number), request.summary].filter(Boolean).join(' '), picks: [reply.allowed ? strings.approval.allow : strings.approval.deny], text: '' };
  const answer = questionAnswer(entry.body);
  return answer && { to: strings.choices.qLabel(answer.seq), picks: answer.picks, text: answer.body };
}

/**
 * 지금 열린 방의 open 선택지 카드 조작(#629) — open 은 방의 가장 최근 질문에만 생기므로 많아야 하나다(§9.1). 없으면 null.
 * @returns {null | {card: () => {count: number, selected: number[], enabled: boolean}, toggle: (n: number) => void, submit: () => void}}
 */
export function openChoiceCard(root) {
  const cards = root?.querySelectorAll?.('.room-screen .choices[data-testid="agent-choices"]') ?? [];
  const node = cards.length > 0 ? cards[cards.length - 1] : null;
  return node && node.isConnected !== false ? choiceControls.get(node) ?? null : null;
}

/**
 * 미리보기 카드 · 링크가 사이트 목록에 따라 달라지는 말풍선(사람 글의 카드 · 서비스 봇 글의 링크와 카드, https 주소가 있을 때)만
 * 링크 집합 키를 서명에 넣는다 — 사이트 목록(v2, open 이면 키가 `v2+open:…`, #1162)이 뒤늦게 오면 그 말풍선만 다시 그려진다(#690).
 * 사진·에이전트 마크다운 행은 그대로 둔다.
 */
const linksSignature = (entry, links) => (entry.kind === 'text' && (isServiceDevice(entry.sender) || !entry.isAgent) && String(entry.body ?? '').includes('https://')
  ? links.key : null);

/** #834: 답이 쓴 스킬 칩 줄(없으면 null) — 말풍선 안 맨 아래. 이름은 splitSkills 가 거른 식별자뿐 — 텍스트 노드로만 넣는다. */
function skillChips(skills) {
  if (!skills || skills.length === 0) return null;
  return el('div', { class: 'skill-chips', 'data-testid': 'skill-chips', 'aria-label': strings.chat.skillsLabel },
    skills.map((name) => el('span', { class: 'skill-chip', title: name }, lineIcon('book', { size: 15 }), el('span', {}, name))));
}

/** 답을 기다리는 글인가(선택지 · 직접 답변 · 허락 요청) — 말풍선이 아니라 카드로 보인다. */
const isAsking = (choice) => choice?.state === 'open' || choice?.state === 'ask' || (choice?.state === 'approval' && choice.approvalState === 'open');

/**
 * 말풍선 하나. 이름 줄 → 말풍선(.body)과 그 옆의 시각(.bubble-line) → 부른 에이전트 순서다. 상자는 한 겹이라 스킬 칩과 링크 카드는 말풍선 안에 들어간다.
 * 답을 기다리는 질문은 말풍선 대신 카드(choiceCard) 한 장이고, 질문이 든 보고서는 보고서 카드 아래에 질문 카드가 온다.
 * 보고서 · 질문 카드 · 보내지 못한 글의 시각은 아래 줄에 있다.
 * callable = 이 방에서 부를 수 있는 에이전트(callableOf) · follows = 바로 앞 글에 이어 쓴 글(이름을 다시 보이지 않고 붙여 그린다) · request = 이 글이 답한 허락 요청.
 */
function bubble(entry, onOpenAttachment, onRetryPreview = null, choice = null, links = FALLBACK_LINKS, onRetrySend = null, onDiscardSend = null, roomId = null, callable = NO_AGENTS, follows = false, request = null) {
  const time = formatTime(entry.ts);
  const called = calledNames(entry, callable);
  // 전송 상태(2차-B B3): entry.state 'sending'(보내는 중, #837) · 'queued'(연결되면 보냄) · 'failed'(보내지 못함) 가 오면 내 말풍선의 면·선과
  // 시각 자리가 바뀐다. app.js 는 누르는 즉시 'sending' 말풍선을 올리고, 실패하면 'failed' + 「다시 보내기」(onRetrySend). 웹 글 보내기에는 대기열이 없어 'queued' 는 오지 않는다.
  const sendState = entry.isMe && (entry.state === 'sending' || entry.state === 'queued' || entry.state === 'failed') ? entry.state : null;
  const signature = JSON.stringify([entry.key, entry.kind, Boolean(entry.isMe), Boolean(entry.isAgent), entry.senderName ?? null, entry.body ?? '', time, entry.size ?? null, entry.image?.url ?? null, Boolean(entry.replay), entry.seq ?? null,
    entry.fileName ?? null, Boolean(entry.previewFailed), Boolean(entry.previewFailed) && Boolean(entry.previewBusy), choiceSignature(choice), sendState,
    entry.dims ? [entry.dims.w, entry.dims.h] : null, pendingMedia(entry), linksSignature(entry, links), entry.pdf?.url ?? null, foldsReports(roomId),
    follows, called.length ? [called, callable.key] : null, request?.summary ?? null]);
  if (entry.kind === 'system') {
    return signed(el('li', { class: 'system', 'data-key': entry.key, 'data-testid': 'system-row' }, el('span', { class: 'body' }, entry.body), time ? el('span', { class: 'foot' }, time) : null), signature);
  }
  // #834: 에이전트 답 끝의 `📘 a · b` 줄은 본문에서 떼어 말풍선 안 맨 아래에 칩으로 그린다.
  const skillSplit = entry.isAgent && entry.kind === 'text' ? splitSkills(entry.body) : null;
  const agentText = skillSplit ? skillSplit.body : entry.body;
  const service = isServiceDevice(entry.sender), fleet = isFleetDevice(entry.sender);
  // 선택지가 든 글: 답을 기다리는 동안은 질문과 선택지가 카드로 가고 나머지(around)만 남는다. 답했거나 닫혔으면 카드 머리줄만 뺀 보통 글(plain)이다.
  const asking = isAsking(choice);
  const layout = entry.kind === 'text' && choice && choice.state !== 'ask' && choice.state !== 'approval' ? choiceLayout(agentText) : null;
  const around = layout ? [layout.above, layout.below].filter(Boolean).join('\n\n') : agentText;
  const shown = layout ? (asking ? around : layout.plain) : agentText;
  // 4차-3 결정 1(#954, 방향안 1c): 에이전트의 긴 답(제목·표·코드 또는 12줄 초과)은 말풍선 대신 보고서 카드. 사람·서비스 봇 글은 말풍선 그대로.
  // 질문은 따로 보이므로 나머지 글로만 정한다. 허락 요청은 카드가 다 말하므로 싸지 않는다.
  const agentReport = entry.isAgent && entry.kind === 'text' && !service && choice?.state !== 'approval' && isReport(around);
  // 플릿 알림도 보고서 카드(오너 2026-12-07 — 「공유」로 노드 방에 바로 보낸다): 노드 알림(`[노드] #번호` 머리)은 길이와 상관없이,
  // 릴레이 글은 긴 것(다이제스트)만. 본문은 서비스 봇 평문 그대로(허용 링크 · `#번호` 이동), 회신 확인 · 재통지는 말풍선 그대로.
  const fleetReport = entry.kind === 'text' && fleet && (isNodeAlert(entry.body) || isReport(entry.body));
  const report = agentReport || fleetReport;
  // 보고서가 아닌 질문은 글이 모두 카드 안에 있다.
  const inCard = asking && !report && (layout !== null || choice.state === 'approval' || (choice.state === 'ask' && Boolean(entry.isAgent)));
  // 접힘: 사용자가 손댄 카드는 그 선택, 아니면 방의 기본값(커뮤니티 뉴스 방은 처음부터 접힘 — 오너 2026-12-21).
  const collapsed = report && reportCollapsed(entry, roomId);
  // 머리의 「복사」·「공유」 글: 플릿 알림은 끝의 ok/hold 선택지 블록을 뗀다(alert-refs.js alertShareText).
  const reportText = fleetReport ? alertShareText(entry.body) : agentText;
  const reportTitle = report ? reportSummary(fleetReport ? reportText.split('\n', 1)[0] : reportText) : '';
  // 사람이 질문에 답한 글: 인용 줄 대신 「Q301」 한 줄, 그 아래에 고른 답.
  const answer = entry.kind === 'text' && !entry.isAgent && !service ? answerOf(entry, request) : null;
  const said = answer ? answer.text : entry.body;
  // 내가 공유·붙여넣은 긴 보고서(#987 「공유」 등): 먹·불 덩어리 대신 종이 면으로 그린다(styles.css .me-report, 오너 2026-12-07).
  const meReport = !report && entry.isMe && !entry.isAgent && entry.kind === 'text' && !answer?.picks && hasMarkdown(said) && isReport(said);
  const reportCard = agentReport ? reportParts(shown, choice?.state === 'ask') : null;
  const textLinks = called.length ? mentionLinks(callable.words) : AGENT_LINKS;   // 내 글이 에이전트를 불렀으면 그 이름에 표지를 붙인다
  let body;
  if (inCard) body = null;   // 글은 모두 아래 카드에 있다
  else if (reportCard) body = reportCard.body;
  else if (fleetReport) body = alertBody(layout ? (asking ? layout.rest : layout.plain) : entry.body, links.serviceHosts);
  else if (choice?.state === 'approval') body = approvalRecord(choice);
  else if (answer?.picks) body = el('div', { class: 'body' }, answer.picks.map((pick) => el('p', { class: 'answer-pick' }, pick)));
  else if (entry.kind === 'undecryptable') body = el('div', { class: 'body' }, strings.chat.undecryptable);
  else if (entry.kind === 'attachment') {
    // 사진에는 「내려받기」 버튼을 두지 않는다(오너 요청 2026-10-27) — 크게 보기에서 길게 누르기·우클릭으로 저장된다.
    // 사진이 아닌 파일은 버튼이 유일한 받기 경로라 남긴다(fileBody).
    // #647 ①: 설명자 w/h 가 있으면 사진 상자 크기를 처음부터 정한다(mediaBoxStyle) — 불러오는 중 자리와 img 가 같은 크기라 행 높이가 안 바뀐다.
    // 디코드한 사진의 비가 힌트와 다르면(틀린 힌트) img 의 고정 크기를 풀어 사진 고유 크기로 돌아간다.
    const box = mediaBoxStyle(entry.dims);
    body = entry.image
      ? el('div', { class: 'body media' },
          el('button', { type: 'button', class: 'media-open', title: strings.chat.viewImage, 'aria-label': strings.chat.viewImage, onclick: () => openImageViewer(entry) },
            el('img', { src: entry.image.url, alt: entry.image.alt || strings.chat.image, loading: 'lazy', style: box,
              onload: box ? (event) => { const img = event.currentTarget; if (!dimsAgree(entry.dims, img.naturalWidth, img.naturalHeight)) img.removeAttribute('style'); } : null })))
      : pendingMedia(entry)
      ? el('div', { class: 'body media' },
          el('span', { class: 'media-placeholder', role: 'img', 'aria-label': strings.chat.image, 'aria-busy': 'true', 'data-testid': 'media-placeholder', style: box }))
      : fileBody(entry, onOpenAttachment, onRetryPreview);
  } else if (entry.isAgent && entry.kind === 'text' && hasMarkdown(shown)) body = agentMarkdownBody(shown);
  // 서비스 봇: 사이트 hosts 합집합 + 인스타그램(#690, 폴백 = v1 linkHosts 와 같음). open 모드(#1162)면 평범한 호스트의 https 링크 모두.
  else if (entry.kind === 'text' && service) body = el('div', { class: 'body' }, serviceLinkNodes(layout ? shown : entry.body, links.serviceHosts, fleet));
  // 사람 말풍선의 서식 글(전달·붙여넣은 에이전트 보고서): 에이전트 글과 같은 블록 · 같은 링크 규칙.
  else if (entry.kind === 'text' && !entry.isAgent && hasMarkdown(said)) body = personMarkdownBody(said, textLinks);
  // 사람 말풍선(내 글 포함): http·https 주소면 어떤 호스트든 링크(#1033 오너 2026-12-11 「가족끼리 쓰는 채팅」 — 에이전트 말풍선과 같은 규칙).
  // 미리보기 카드는 아래 linkPreviewSlot 이 사이트 목록으로만 고른다(릴레이가 받아 오는 주소라 넓히지 않는다) — 릴레이가 목록에
  // `open: true`(#1162)를 줄 때만 평범한 호스트의 첫 https 링크로 넓힌다.
  else if (entry.kind === 'text' && !entry.isAgent) body = el('div', { class: 'body' }, textLinks.text(said));
  // 에이전트 말풍선(서식 없는 글): http·https 주소면 어떤 호스트든 링크(오너 2026-11-16, iOS·Android 와 같은 규칙). 미리보기 카드는 없다.
  else if (entry.kind === 'text' && entry.isAgent) body = el('div', { class: 'body' }, agentLinkNodes(shown));
  else body = el('div', { class: 'body' }, entry.body);
  if (answer) body.prepend(el('p', { class: 'answer-to' }, answer.to));
  const voice = entry.isAgent && !service ? agentVoice : serviceVoice(links.serviceHosts, fleet);
  const question = !asking ? null : layout ? choiceBody(layout, voice, inCard) : choice.state === 'ask' && entry.isAgent ? askBody(agentText, report) : null;
  // 사람·서비스 봇 말풍선의 첫 미리보기 사이트 링크(open 모드 = 첫 링크) → 미리보기 카드(#683 2단계 · #690 · #1162). 에이전트 말풍선은 대상이 아니다.
  const preview = (body ?? question) && entry.kind === 'text' && (service || !entry.isAgent) && !(entry.isAgent && hasMarkdown(agentText))
    ? linkPreviewSlot(entry.body, body ?? question, links) : null;
  // 시각 자리: 보내는 중이면 그 말만, 보내지 못했으면 그 말과 시각(이어서 「다시 보내기」와 「삭제」).
  const when = [entry.replay ? strings.chat.replay : null, time].filter(Boolean).join(' · ');
  const state = sendState ? el('span', { class: 'send-state' }, strings.chat.sendState[sendState]) : null;
  const stamp = when && (!sendState || sendState === 'failed') ? el('span', { class: 'time' }, when) : null;
  const foot = state || stamp ? el('span', { class: 'foot' }, state, state && stamp ? ' ' : null, stamp) : null;
  const retrySend = sendState === 'failed' && onRetrySend
    ? el('button', { type: 'button', class: 'ghost small retry-send', 'data-testid': 'retry-send', onclick: () => onRetrySend(entry) }, strings.chat.retrySend)
    : null;
  // 「삭제」(오너 요청 2026-12-07, iOS AppModel.discard 와 같은 결): 실패한 말풍선을 다시 보내지 않고 버린다. 웹의 실패 글은 메모리에만 있다.
  const discardSend = sendState === 'failed' && onDiscardSend
    ? el('button', { type: 'button', class: 'ghost small discard-send', 'data-testid': 'discard-send', onclick: () => onDiscardSend(entry) }, strings.chat.discardSend)
    : null;
  const alertId = entry.kind === 'text' && fleet ? parseAlertRefs(entry.body).self : null;   // alert-refs-v1 이동 대상 표시
  const chips = skillChips(skillSplit?.skills);
  const reportBox = report ? el('div', { class: 'report-card' }, reportHead(entry, { text: reportText, summary: reportTitle, title: reportCard?.title ?? null, when, collapsed, alert: fleetReport }), body, chips, preview) : null;
  // 알림의 질문은 알림 글까지 카드 한 장이다(에이전트 보고서는 한 열을 다 쓰는 카드라 질문 카드를 그 아래에 둔다).
  const alertAsks = fleetReport && asking && layout !== null;
  const card = choiceCard(choice, entry, { body: alertAsks ? reportBox : inCard ? [question, preview] : question, more: layout?.more, below: inCard ? layout?.below : '', voice });
  if (inCard && chips) card.append(chips);
  if (body && !report) body.append(...[chips, preview].filter(Boolean));
  const beside = Boolean(body) && !report && !asking && sendState !== 'failed';   // 시각을 말풍선 옆에 두는가
  const flags = { agent: entry.isAgent, service, report, 'fleet-report': fleetReport, 'me-report': meReport, collapsed, joined: follows && !report && !asking };
  return signed(el('li', { class: ['bubble', `kind-${entry.kind}`, ...Object.keys(flags).filter((name) => flags[name]), sendState].filter(Boolean).join(' '), 'data-key': entry.key, 'data-alert-id': alertId, 'data-me': entry.isMe ? 'true' : 'false', 'data-testid': entry.kind === 'undecryptable' ? 'system-row' : 'bubble' },
    entry.isMe ? null : el('span', { class: 'who' }, senderLabel(entry.senderName || displayName(entry.sender), entry.isAgent)),
    alertAsks ? null : reportBox ?? (body ? el('div', { class: 'bubble-line' }, body, beside ? foot : null) : null),
    called.length ? el('span', { class: 'called', 'data-testid': 'called' }, strings.chat.calledTo(called.join(', '))) : null,
    asking ? card : null,
    beside ? null : foot,
    asking ? null : card,   // 답한 뒤의 한 줄은 시각 다음에 온다
    retrySend, discardSend), signature);
}

/**
 * status-v1(#560) 임시 말풍선: 에이전트의 「⏳ Working — 10s | Bash: …」 한 줄. 보낸이마다 하나, 키가 보낸이라서
 * 새 status 가 오면 같은 자리(맨 아래)의 본문만 바뀐다. `transient` 는 캐럿 이동·새 메시지 배지에서 빠진다.
 * 매 5초 갱신이 화면 낭독기로 계속 읽히지 않게 aria-live 는 끈다.
 */
function statusRow(st) {
  // 4차 1a(#954 ⑥): 말풍선 대신 활동 줄 한 줄 — 「하람 작업 중 · Bash: npm test」. 모르는 모양은 원문 그대로.
  const line = activityLineOf(st.text);
  const name = st.senderName || displayName(st.sender);
  return signed(activityRow(`status:${st.sender}`, 'agent', name, line ? strings.chat.activity[line.kind] : null, line ? line.detail : st.text, line?.kind ?? 'working', 'status-bubble'),
    JSON.stringify(['status', st.sender, st.senderName ?? '', st.text]));
}

/**
 * 활동 줄 한 줄(4차 1a): 점(에이전트 파랑 · 사람 크림, 대기 중은 빈 점) · 이름 · 상태 · 내용. 보낸이마다 하나, 키가 보낸이라서 같은 자리에서
 * 글만 바뀐다. `bubble transient` 는 그대로 — 캐럿 이동 · 새 메시지 배지 · 안 읽음에서 빠진다. 5초마다 바뀌므로 aria-live 는 끈다.
 */
function activityRow(key, who, name, label, detail, kind, testid) {
  return el('li', { class: `bubble kind-status activity-line transient${who === 'agent' ? ' agent' : ''}`, 'data-key': key, 'data-me': 'false', 'data-testid': testid, 'data-activity': kind, 'aria-live': 'off' },
    el('span', { class: 'activity-dot', 'aria-hidden': 'true' }),
    // 칸 사이는 실제 공백 글자 — 복사 · 화면 낭독기에서 「mom입력 중」처럼 붙지 않게(직접 답변 라벨과 같은 규칙).
    el('span', { class: 'activity-name' }, name),
    label ? ' ' : null, label ? el('span', { class: 'activity-state' }, label) : null,
    detail ? ' ' : null, detail ? el('span', { class: 'activity-detail', title: detail }, detail) : null);
}

/** 사람(또는 아직 status 를 안 보낸 에이전트)의 입력 중 → 활동 줄. 에이전트는 「생각하는 중」. */
function typingRow(person) {
  const kind = person.isAgent ? 'thinking' : 'typing';
  return signed(activityRow(`typing:${person.sender}`, person.isAgent ? 'agent' : 'person', person.name, strings.chat.activity[kind], '', kind, 'typing-line'),
    JSON.stringify(['typing', person.sender, person.name, kind]));
}

/** 타임라인 맨 아래 활동 줄들: status 줄(오래된 것부터) 다음 입력 중 — status 가 있는 보낸이의 입력 중은 겹치지 않게 뺀다. */
function activityRows(statuses, typing) {
  const list = Array.isArray(statuses) ? statuses : [];
  const busy = new Set(list.map((st) => st.sender));
  return [...list.map(statusRow), ...(Array.isArray(typing) ? typing : []).filter((p) => !busy.has(p.sender)).map(typingRow)];
}

/** 이어 쓴 글로 볼 사이(10분). 넘으면 이름을 다시 보인다. */
const FOLLOW_MS = 10 * 60 * 1000;
/** entry 가 바로 앞 글(prev)에 이어 쓴 글인가 — 보이는 이름과 쪽(나 · 사람 · 에이전트)이 같고 사이가 짧을 때. 내 글은 이름이 보이지 않으니 어느 기기에서 썼든 이어진다. */
const followsUp = (prev, entry) => Boolean(prev) && entry.kind !== 'system' && Boolean(prev.isMe) === Boolean(entry.isMe) && Boolean(prev.isAgent) === Boolean(entry.isAgent)
  && (entry.isMe || (prev.senderName || displayName(prev.sender)) === (entry.senderName || displayName(entry.sender))) && entry.ts >= prev.ts && entry.ts - prev.ts <= FOLLOW_MS;

/**
 * choices: entry 키 → 선택지 상태(#620, app.js 가 open·answered 인 에이전트 글만 넣는다).
 * links: preview-sites.js 링크 집합(#690) — 없으면 폴백(v1).
 * agents: 이 방에서 부를 수 있는 에이전트(strings.js callableAgents) — 내 글이 부른 이름을 보인다.
 */
function timelineRows(timeline, onOpenAttachment, onRetryPreview = null, choices = null, links = FALLBACK_LINKS, onRetrySend = null, onDiscardSend = null, roomId = null, agents = null) {
  const rows = [];
  const callable = callableOf(agents);
  const requests = new Map();   // 허락 요청 번호 → 요청. 그 뒤의 「승인 11」이 무엇에 답했는지 보인다
  let day = '';
  let prev = null;   // 바로 앞 말풍선의 글. 날짜줄 · 안내 줄 · 보고서 · 질문 카드 · 보내지 못한 글(단추 줄이 붙는다)이 끼면 끊긴다.
  for (const entry of timeline) {
    const key = dayKey(entry.ts);
    if (key && key !== day) {
      day = key;
      prev = null;
      rows.push(signed(el('li', { class: 'day-divider', 'data-key': `day:${key}`, role: 'separator' }, el('span', {}, dayLabel(entry.ts))), key));
    }
    const choice = choices?.get(entry.key) ?? null;
    if (choice?.state === 'approval') requests.set(choice.approval.number, choice.approval);
    const request = requests.size > 0 && entry.kind === 'text' && !entry.isAgent ? requests.get(approvalReply(entry.body)?.number) ?? null : null;
    const row = bubble(entry, onOpenAttachment, onRetryPreview, choice, links, onRetrySend, onDiscardSend, roomId, callable, followsUp(prev, entry), request);
    prev = entry.kind === 'system' || entry.state === 'failed' || choice || row.classList.contains('report') ? null : entry;
    rows.push(row);
  }
  return rows;
}

/** 같은 방, 유지된 스크롤러: 행만 맞추고 스크롤 규칙(내 글 → 맨 아래, 아래 근처 → 따라감, 위에서 읽는 중 → 자리 유지 + 배지)을 적용. */
function updateTimeline(oldWrap, freshWrap) {
  const list = oldWrap.querySelector('.timeline');
  const freshList = freshWrap.querySelector('.timeline');
  const badge = oldWrap.querySelector('.new-messages');
  // 캐럿 모드(#284·#478)에서는 맨 아래에 있어도 새 메시지로 끌어내리지 않는다 — 선택하던 자리를 지킨다(패밀리챗 ui.js 와 같음, #541).
  const near = isNearBottom(list) && !isCaretMode(list);
  const top = list.scrollTop;
  const height = list.scrollHeight;
  const anchor = near ? null : firstVisibleRow(list);
  const anchorOffset = anchor ? anchor.offsetTop : 0;
  const before = new Set(list.children);
  reconcileChildren(list, [...freshList.children], keyOfRow);
  const added = [...list.children].filter((node) => !before.has(node));
  const ownAdded = added.some((node) => node.dataset.me === 'true');
  if (ownAdded) list.scrollTop = list.scrollHeight;
  else if (near) list.scrollTop = top + (list.scrollHeight - height);
  else if (anchor?.isConnected) list.scrollTop = top + (anchor.offsetTop - anchorOffset);
  else list.scrollTop = top;
  if (!near && !ownAdded && added.some((node) => node.classList.contains('bubble') && !node.classList.contains('transient')) && badge) badge.hidden = false;
}

function snapshotRoomPane(root) {
  const textarea = root.querySelector('.composer textarea[name=body]');
  return {
    roomId: root.querySelector('.room-screen')?.dataset.roomId ?? null,
    hadFocus: textarea != null && document.activeElement === textarea,
  };
}

const isWide = () => typeof window.matchMedia === 'function' && window.matchMedia('(min-width: 900px)').matches;

/** 작성창 활성 상태를 제자리에서 맞춘다 — textarea 를 바꾸지 않는다(한글 IME). */
function applyComposerState(form, { enabled, sending }) {
  const textarea = form.querySelector('textarea');
  const placeholder = enabled ? strings.chat.placeholder : strings.chat.placeholderDisabled;
  if (textarea.disabled !== !enabled) textarea.disabled = !enabled;
  if (textarea.placeholder !== placeholder) { textarea.placeholder = placeholder; textarea.setAttribute('aria-label', placeholder); }
  form.querySelector('.attach').disabled = !enabled;
  const send = form.querySelector('.send');
  send.disabled = !enabled || Boolean(sending);
  // Enter 의 requestSubmit() 은 비활성 보내기 버튼을 거치지 않으므로 submit 핸들러가 이 표식을 본다(#478).
  if (sending) form.dataset.sending = 'true'; else delete form.dataset.sending;
  // 화살표 아이콘은 그대로 두고 숨긴 글자(접근성 이름)만 바꾼다.
  const text = send.querySelector('.visually-hidden');
  const label = sending ? strings.chat.sending : strings.chat.send;
  if (text.textContent !== label) text.textContent = label;
}

/** 작성창 높이를 내용에 맞춘다(최대 160px). scrollHeight 에는 위아래 선이 없어서 그만큼 더한다 — 빼먹으면 한 줄에도 스크롤이 생긴다. */
function autosize(textarea) {
  textarea.style.height = 'auto';
  textarea.style.height = `${Math.min(textarea.scrollHeight + textarea.offsetHeight - textarea.clientHeight, 160)}px`;
}

function buildComposer(room) {
  const fileInput = el('input', { type: 'file', hidden: true, tabindex: '-1', 'aria-hidden': 'true', onchange: () => {
    const file = fileInput.files?.[0];
    if (file) liveProps.get(form)?.onAttach?.(file);
    fileInput.value = '';
  } });
  const textarea = el('textarea', {
    name: 'body', rows: '1', autocomplete: 'off', enterkeyhint: 'send', placeholder: strings.chat.placeholder, 'aria-label': strings.chat.placeholder, 'data-testid': 'composer',
    onkeydown: (event) => {
      // Enter 전송, Shift+Enter 줄바꿈. IME 조합을 확정하는 Enter(isComposing / keyCode 229)는 그대로 둔다.
      // 이미 가로챈 키(선택지 ⌥Enter #629 — shortcuts.js 캡처 단계)는 다시 보내지 않는다.
      if (event.defaultPrevented || event.key !== 'Enter' || event.shiftKey || event.isComposing || event.keyCode === 229) return;
      event.preventDefault();
      form.requestSubmit();
    },
    oninput: (event) => {
      autosize(textarea);
      if (event.isTrusted) liveProps.get(form)?.onDraft?.(textarea.value);
    },
    // 클립보드의 파일(스크린샷 등)은 첨부로 보낸다(#480 B). 글자만 있으면 브라우저 기본 붙여넣기.
    onpaste: (event) => {
      const file = pickTransferFile(event.clipboardData);
      if (!file || textarea.disabled) return;
      event.preventDefault();
      liveProps.get(form)?.onAttach?.(file);
    },
  });
  const form = el('form', { class: 'composer', onsubmit: (event) => {
    event.preventDefault();
    // #1047: iOS · Android 와 같은 규칙 — 끝 공백·줄바꿈만 걷고 앞 들여쓰기는 남긴다(예전에는 그대로 보냈다). 비면 보내지 않는다.
    const text = outgoingText(textarea.value);
    if (textarea.disabled || text == null) { textarea.focus(); return; }
    // 보내는 중의 Enter 는 글을 그대로 둔다 — 예전에는 먼저 비운 뒤 app 의 sending 가드에 걸려 글이 사라졌다(#478).
    if (form.dataset.sending === 'true') { textarea.focus(); return; }
    // 먼저 비우고 보낸다 — onSend 가 동기 재렌더를 일으켜도 초안이 되살아나지 않게(패밀리챗 2026-09-17).
    textarea.value = '';
    textarea.style.height = '';
    const props = liveProps.get(form);
    props?.onDraft?.('');
    const result = props?.onSend?.(text);
    textarea.focus();
    // 전송이 거절·실패(false)하면 글을 되살린다(room.js send 계약: 실패하면 호출자가 초안을 지킨다).
    // 그 사이 더 쓴 글이 있으면 보낸 글 뒤에 이어 붙인다.
    Promise.resolve(result).then((ok) => {
      if (ok !== false || !textarea.isConnected) return;
      const typed = textarea.value;
      textarea.value = typed ? `${text}\n${typed}` : text;
      autosize(textarea);
      liveProps.get(form)?.onDraft?.(textarea.value);
    }).catch(() => {});
  } },
    el('button', { type: 'button', class: 'icon ghost attach', 'aria-label': strings.chat.attach, title: strings.chat.attachHint, onclick: () => fileInput.click() }, lineIcon('attach', { size: 22 })),
    fileInput, textarea,
    el('button', { type: 'submit', class: 'primary send' }, lineIcon('send', { size: 22 }), el('span', { class: 'visually-hidden' }, strings.chat.send)));
  liveProps.set(form, room);
  return form;
}

/** 방 머리 아래의 띠(연결 끊김 · 안내 · 멈춘 방 · 아직 참여하지 않은 방): 칸 전체 폭의 면과 아래 선, 느낌표와 글. 색만으로 알리지 않는다. */
const roomStrip = (attrs, ...children) => el('div', { class: 'room-strip', role: 'status', ...attrs }, lineIcon('alert', { size: 21 }), el('div', { class: 'strip-text' }, ...children));

/** 입력줄 자리의 안내(닫힌 방 · AI 동의 전): 굵은 한 줄과 설명, 할 일이 있으면 오른쪽에 단추. 작성창은 남기고 CSS 로 숨긴다(한글 IME · 초안). */
const composerNote = (attrs, title, text, button = null) => el('div', { class: 'composer-note', role: 'status', ...attrs },
  el('div', { class: 'texts' }, el('strong', {}, title), el('p', {}, text)), button);

/** 멈춘 방 > 아직 참여하지 않은 방의 띠. 까닭 코드와 seq 는 「자세히」를 눌러야 보인다. */
function gateStrip(room) {
  const halted = room.halted;
  const h = strings.halt;
  // 운영자가 닫은 방(§A6)은 입력줄 자리의 안내가 설명한다 — 띠도 까닭 코드도 두지 않는다(진단 기록 몫).
  if (halted && halted.reason === 'room_closed' && !halted.removed) return null;
  if (halted) {
    return signed(roomStrip({ role: 'alert', 'data-part': 'gate' },
      el('strong', {}, h.title),
      el('p', {}, h.bannerBody(halted.reason, { removed: Boolean(halted.removed) })),
      el('details', {}, el('summary', {}, lineIcon('next', { size: 16 }), h.more), el('div', { class: 'codes' }, h.codeLines(halted).map((line) => el('div', {}, line))))),
    JSON.stringify(['halt', halted]));
  }
  return room.joined ? null : signed(roomStrip({ 'data-part': 'gate' }, strings.chat.notJoined), 'not-joined');
}

function resendBar(pending) {
  if (!pending) return null;
  const size = pending.size > 0 ? humanSize(pending.size) : '';   // 크기를 모르면(0) 적지 않는다
  return signed(el('div', { class: 'resend-bar', role: 'status', 'data-part': 'resend' },
    el('span', {}, el('strong', {}, strings.chat.resendTitle(size)), ' ', strings.chat.resendBody),
    el('button', { type: 'button', class: 'secondary', onclick: () => pending.onRetry?.() }, strings.chat.resend)), `resend:${size}`);
}

// ---- 「내 마지막 말」(패밀리챗 #300 이식, #480 C · 2026-12-22 「A 둘레」) ----
// 내 마지막 글이 화면 위로 지나갔을 때만 방 머리 아래에 한 줄로 나온다. 화면에 보이거나 그보다 위를 읽고 있으면 나오지 않는다(syncLastSent).
// 높이 0 인 자리 위에 띄운다 — 나오고 사라질 때 읽던 줄이 움직이지 않는다. 같은 방 재렌더에서는 서명이 같으면 붙어 있는 노드를 그대로 둔다.
// 누르면 펼쳐지고(최근 내 글이 한 줄씩, 맨 위가 가장 최근) 줄을 누르면 그 글로 가서 잠깐 밝힌다. 펼침은 열려 있는 방 화면 안에서만
// 유지한다(#819 — iOS #818과 같게): 접기를 누르거나, 목록으로 나갔다 오거나, 다른 방으로 옮기거나, 새로고침하면 접힌다(renderShell 의 leave).
// 사진 보기는 방 화면 위의 dialog 라 펼침이 남는다.
/** 접힌 띠의 높이(styles.css .last-sent-head). 이동할 때 글이 띠에 가리지 않게 이만큼 띄운다. */
const LAST_SENT_PX = 44;
const FLASH_MS = 1600;
const lastSentExpand = createExpandState();
/** 예전에 저장한 펼침 값(#480 C)을 지운다 — 지금은 저장하지 않는다. */
function dropLegacyCollapsed(roomId) {
  try { globalThis.localStorage?.removeItem(collapsedKey(roomId)); } catch (_) { /* 저장소가 막혀 있으면 지울 것도 없다 */ }
}
/** 타임라인에서 그 말풍선(data-key)을 찾아 보이게 하고 잠깐 밝힌다. 없으면 false. */
export function jumpToBubble(list, key) {
  if (!list || typeof key !== 'string') return false;
  const bubble = list.querySelector(`li.bubble[data-key="${CSS.escape(key)}"]`);
  if (!bubble) return false;
  const bar = list.closest('.room-screen')?.querySelector('.last-sent');
  const cover = Math.max(LAST_SENT_PX, bar && !bar.hidden ? bar.offsetHeight : 0);
  list.scrollTop = Math.max(0, bubble.offsetTop - list.offsetTop - cover - 8);
  bubble.classList.remove('flash');
  void bubble.offsetWidth; // 같은 말풍선을 연달아 누르면 애니메이션을 다시 시작한다
  bubble.classList.add('flash');
  setTimeout(() => bubble.classList.remove('flash'), FLASH_MS);
  return true;
}
/**
 * 입력창 위 「내 차례」 도크(리디자인 4차 1b · #954 ④ · #1039 §10.6): 방에 열린 차례(app.js openTurns — 오래된 것 먼저)가 있을 때만 만든다.
 * 차례마다 한 줄: 열린 질문이 여럿이면 `Q<seq>` · 7일이 지나면 「오래됨」 · 질문 글(목록의 미리보기와 같은 turnQuestion) · 「질문으로 가기」.
 * 처음엔 숨기고, syncTurnDock 이 그 카드가 타임라인 화면 밖인 줄만 보인다.
 * 「질문으로 가기」는 그 카드로 스크롤하고 첫 조작(행 · 답 쓰기 · 허락)에 포커스를 둔다.
 */
function turnDock(turns, timeline) {
  const list = Array.isArray(turns) ? turns.filter(Boolean) : [];
  if (list.length === 0) return null;
  const t = strings.choices;
  const texts = list.map((turn) => turnQuestion(turn, timeline) || strings.rooms.approvalPreview(turn));
  const rows = list.map((turn, i) => {
    const q = list.length > 1 ? questionNumber(turn) : null;
    const row = el('div', { class: 'turn-dock-row', 'data-testid': 'turn-dock-row', 'data-turn-key': turn.key, hidden: true },
      q || turn.stale ? el('span', { class: 'turn-dock-mark' }, q ? el('span', { class: 'turn-q', 'data-testid': 'turn-dock-q' }, q) : null,
        turn.stale ? el('span', { class: 'turn-stale', 'data-testid': 'turn-stale' }, t.stale) : null) : null,
      el('span', { class: 'turn-dock-text', title: texts[i] }, texts[i]),
      el('button', { type: 'button', class: 'primary turn-dock-jump', 'data-testid': 'turn-dock-jump', onclick: () => {
        const card = turnCardOf(row.closest('.room-screen'), turn.key);
        if (!card) return;
        card.scrollIntoView({ block: 'center', behavior: 'smooth' });
        [...card.querySelectorAll('.choice-row'), ...card.querySelectorAll('.turn-action')].find((button) => !button.disabled)?.focus({ preventScroll: true });
      } }, t.dockJump));
    return row;
  });
  const dock = el('div', { class: 'turn-dock', 'data-part': 'dock', 'data-testid': 'turn-dock', 'data-turn-key': list[0].key, role: 'region', 'aria-label': t.turn, hidden: true },
    el('span', { class: 'turn-pill' }, t.turn),
    el('div', { class: 'turn-dock-rows' }, rows));
  return signed(dock, JSON.stringify(['dock', list, texts]));
}

/** 방 화면에서 그 글(key)의 열린 「내 차례」 카드 노드 — 아직 안 그려졌으면 null. */
function turnCardOf(screen, key) {
  const row = screen ? [...screen.querySelectorAll('.timeline > .bubble')].find((node) => node.dataset.key === key) : null;
  return row?.querySelector('.turn-card[data-turn="open"]') ?? null;
}

/** 도크 보이기: 줄마다 그 카드가 타임라인 보이는 칸과 겹치면(8px 여유)·카드가 없으면(다른 날 목록·안 그려짐) 숨긴다. 보이는 줄이 없으면 도크를 숨긴다. */
function syncTurnDock(screen) {
  const dock = screen?.querySelector(':scope > [data-part="dock"]');
  if (!dock) return;
  const list = screen.querySelector('.timeline');
  const l = list ? list.getBoundingClientRect() : null;
  let any = false;
  for (const row of dock.querySelectorAll('.turn-dock-row')) {
    const card = turnCardOf(screen, row.dataset.turnKey);
    let hide = true;
    if (card && l) {
      const r = card.getBoundingClientRect();
      hide = r.bottom > l.top + 8 && r.top < l.bottom - 8;
    }
    if (row.hidden !== hide) row.hidden = hide;
    any ||= !hide;
  }
  if (dock.hidden !== !any) dock.hidden = !any;
}

function lastSentBar(room) {
  const t = strings.chat.lastSent;
  const { lastSent, earlierSent } = lastSentView(room.timeline, { labels: { photo: t.photo, file: t.file, question: strings.choices.qLabel } });
  if (!lastSent) return null;
  const roomId = room.roomId;
  const items = [lastSent, ...earlierSent];
  const signatureFor = (collapsed) => JSON.stringify([items.map((item) => [item.key, item.text, item.replies, item.ts]), collapsed, roomId]);
  const replies = (item) => el('span', { class: 'replies' }, t.replies(item.replies ?? 0));
  const when = (item) => (item.ts ? el('span', { class: 'when' }, [sentDayPrefix(item.ts, { yesterday: t.yesterday }), formatTime(item.ts)].filter(Boolean).join(' ')) : null);
  const missing = el('p', { class: 'missing', role: 'status', hidden: true }, t.notLoaded);
  const goTo = (key) => { missing.hidden = jumpToBubble(slot.closest('.room-screen')?.querySelector('.timeline'), key); };
  // 머리 줄: 접혀 있으면 가장 최근 글과 답장 수, 펼쳐 있으면 안내(styles.css 가 data-collapsed 로 하나만 보인다).
  const toggle = el('button', { type: 'button', class: 'last-sent-head', 'data-testid': 'last-sent-toggle', onclick: () => setCollapsed(bar.dataset.collapsed !== 'true') },
    el('span', { class: 'label' }, t.label), el('span', { class: 'text' }, lastSent.text), replies(lastSent), el('span', { class: 'guide' }, t.guide),
    lineIcon('down', { size: 18 }), lineIcon('up', { size: 18 }));
  const bar = el('div', { class: 'last-sent', 'data-testid': 'last-sent', 'data-key': lastSent.key ?? null, hidden: true }, toggle,
    el('ul', { class: 'last-sent-list', 'aria-label': t.listLabel }, items.map((item) => el('li', {},
      el('button', { type: 'button', class: 'last-sent-item', title: t.jump, 'data-testid': 'last-sent-jump', 'data-key': item.key ?? null, onclick: () => goTo(item.key) },
        el('span', { class: 'text' }, item.text), replies(item), when(item))))),
    missing);
  const slot = el('div', { class: 'last-sent-slot', 'data-part': 'lastSent' }, bar);
  const paint = (collapsed) => {
    bar.dataset.collapsed = collapsed ? 'true' : 'false';
    toggle.setAttribute('aria-expanded', collapsed ? 'false' : 'true');
    signed(slot, signatureFor(collapsed));   // 다음 재렌더가 같은 상태를 유지하게
  };
  const setCollapsed = (next) => {
    lastSentExpand.set(roomId, next);
    paint(next);
    syncLastSent(slot.closest('.room-screen'));   // 접었는데 내 마지막 글이 이미 보이면 띠도 물러난다
  };
  paint(lastSentExpand.isCollapsed(roomId));
  return slot;
}

/** 띠 보이기: 펼쳐 두었거나, 내 마지막 글의 아래 끝이 대화 칸 위 끝보다 위로 지나갔으면 보인다. */
function syncLastSent(screen) {
  const bar = screen?.querySelector('.last-sent');
  const list = screen?.querySelector('.timeline');
  if (!bar || !list) return;
  let row = list.lastElementChild;
  while (row && row.dataset.key !== bar.dataset.key) row = row.previousElementSibling;
  const passed = Boolean(row) && row.offsetTop + row.offsetHeight <= list.offsetTop + list.scrollTop;
  const hide = bar.dataset.collapsed === 'true' && !passed;
  if (bar.hidden === hide) return;
  // 사라지는 띠에 포커스가 있었으면 대화 내용으로 옮긴다(body 로 떨어지면 키보드로 읽던 자리를 잃는다).
  if (hide && bar.contains(document.activeElement)) list.focus({ preventScroll: true });
  bar.hidden = hide;
}

/**
 * 방 머리의 부제: 닫힌 방 · 멈춘 방 > 방의 종류(「알림만 오는 방」 · 「에이전트 · 개인방」) > 「멤버 N」.
 * 멤버 수는 사람 단위(같은 사람의 PC·폰 = 한 명, 2026-10-28 오너) — 멤버 시트의 사람 묶음과 같은 수.
 */
export function roomSubtitle({ halted = null, kind = null, members = [] }) {
  if (halted) return halted.reason === 'room_closed' ? strings.closed.subtitle : strings.halt.subtitle;
  if (kind === 'service') return strings.chat.kindService;
  if (kind === 'agent') return strings.chat.kindAgent;
  return strings.chat.members(participantCount(members));
}

/** 방 화면의 조각(위에서 아래로). 같은 방 재렌더에서 조각마다 따로 맞춘다(patchRoomScreen). 동의 안내는 입력줄 자리라 styles.css 가 도크 아래에 둔다. */
const PART_ORDER = ['header', 'banner', 'notice', 'gate', 'lastSent', 'timeline', 'resend', 'consent', 'closed', 'dock', 'composer'];

/** 폰 방 머리의 ⋯: PC 에서는 머리에 나와 있는 알림과 멤버를 메뉴로 연다. */
function openRoomMenu(room) {
  if (!room) return;
  const c = strings.chat;
  openMenuSheet(shellRoot ?? document.body, { title: room.name || room.roomId, items: [
    typeof room.muted === 'boolean' ? { label: room.muted ? c.unmuteButton : c.muteButton, testid: 'menu-mute', run: () => room.onToggleMute?.() } : null,
    { label: c.membersInvite, testid: 'menu-members', run: () => room.onOpenMembers?.() },
  ].filter(Boolean) });
}

/**
 * 방 머리: (폰) 뒤로 · 둘레 표지와 이름 · 부제 · 도구. 이름을 누르면 멤버와 초대가 열린다.
 * PC 는 「파일」 「멤버와 초대」 알림, 폰은 「파일」과 ⋯ — 어느 쪽이 보일지는 styles.css 가 폭으로 정한다(.narrow-only · .wide-only).
 * 입력 중(#562)은 여기가 아니라 타임라인 맨 아래 활동 줄에 있다(4차 1a · #954 ⑥).
 */
function roomHeader(room, live) {
  const c = strings.chat;
  const name = room.name || room.roomId;
  const subtitle = roomSubtitle({ halted: room.halted, kind: room.kind, members: Array.isArray(room.members) ? room.members : [] });
  const kind = room.kind === 'agent' || room.kind === 'service' ? room.kind : 'person';
  const state = room.halted ? 'halted' : room.joined ? 'joined' : 'pending';
  const muted = typeof room.muted === 'boolean' ? room.muted : null;   // 방별 알림(mute.go): 옛 릴레이 · 미참여 · 멈춘 방은 단추가 없다
  const muteLabel = muted ? c.unmuteButton : c.muteButton;
  return signed(el('header', { class: 'appbar room-bar', 'data-part': 'header' },
    el('button', { type: 'button', class: 'icon ghost tool back narrow-only', 'aria-label': c.back, title: c.back, onclick: () => live()?.onBack?.() }, lineIcon('back', { size: 24 })),
    el('h2', { class: 'titles' }, el('button', { type: 'button', class: 'room-who', 'data-testid': 'open-members', title: c.membersInvite, onclick: () => live()?.onOpenMembers?.() },
      roomRing({ state, seats: room.seats }, { kind, status: null, size: 40 }),
      el('span', { class: 'texts' }, el('span', { class: 'room-name' }, name), ' ', el('span', { class: 'subtitle' }, subtitle)),
      el('span', { class: 'visually-hidden' }, ' ', c.membersInvite))),
    el('div', { class: 'tools' },
      room.onOpenBox ? el('button', { type: 'button', class: 'ghost tool box-toggle', 'data-testid': 'open-box', title: strings.box.toggle, 'aria-expanded': room.boxOpen ? 'true' : 'false', onclick: () => live()?.onOpenBox?.() },
        lineIcon('files'), el('span', { class: 'label' }, strings.box.toggle)) : null,
      el('button', { type: 'button', class: 'ghost tool wide-only', 'data-testid': 'open-invite', onclick: () => live()?.onOpenInvite?.() }, lineIcon('members'), c.membersInvite),
      muted === null ? null : el('button', { type: 'button', class: 'icon ghost tool wide-only', 'data-testid': 'room-mute', 'aria-pressed': muted ? 'true' : 'false', 'aria-label': muteLabel, title: muteLabel,
        onclick: () => live()?.onToggleMute?.() }, lineIcon(muted ? 'bell-off' : 'bell')),
      el('button', { type: 'button', class: 'icon ghost tool narrow-only', 'data-testid': 'room-more', 'aria-label': c.more, title: c.more, onclick: () => openRoomMenu(live()) }, lineIcon('more')))),
  JSON.stringify([name, kind, state, room.seats ?? null, subtitle, Boolean(room.onOpenBox), Boolean(room.boxOpen), muted]));
}

/** 방 화면의 상태 속성: 닫힌 방 · 동의 전은 작성창을 숨기고, 잠긴 방(멈춤 · 미참여)은 붙이기와 보내기를 숨겨 점선 입력칸만 남긴다(styles.css). */
function applyScreenState(screen, room, parts) {
  const states = { halted: Boolean(room.halted), closed: Boolean(parts.closed), consent: Boolean(parts.consent), locked: Boolean(room.halted) || !room.joined };
  for (const [name, on] of Object.entries(states)) if (on) screen.dataset[name] = 'true'; else delete screen.dataset[name];
}

/** 방 pane. */
function buildRoom(room) {
  // AI 동의 전에는 작성창을 잠근다(#544 E) — 읽기·내려받기는 그대로. 저장분으로 먼저 그린 방은 첫 동기화까지도 잠근다(#766 B, syncing).
  const canCompose = Boolean(room.joined) && !room.halted && !room.consentRequired && !room.syncing;
  const live = () => liveProps.get(screen);
  const notice = room.notice?.text ? signed(roomStrip({ 'data-part': 'notice', 'data-tone': room.notice.tone || 'info' }, room.notice.text), JSON.stringify(room.notice)) : null;
  const list = el('ul', { class: 'timeline', tabindex: '-1', 'aria-live': 'polite', 'aria-label': strings.chat.timelineLabel, 'data-testid': 'timeline' },
    room.timeline.length === 0
      ? signed(el('li', { class: 'empty room-empty', 'data-key': 'empty' }, bigRing({ seats: ['p'], lit: false, dashed: true, size: 148 }), el('p', {}, strings.chat.empty, el('br'), strings.chat.emptyHint)), 'empty')
      : timelineRows(room.timeline, room.onOpenAttachment, room.onRetryPreview ?? null, room.choices ?? null, room.links ?? FALLBACK_LINKS, (entry) => liveProps.get(screen)?.onRetrySend?.(entry), (entry) => liveProps.get(screen)?.onDiscardSend?.(entry), room.roomId, room.agents ?? null),
    activityRows(room.statuses, room.typingPeople));
  const badge = el('button', { type: 'button', class: 'new-messages', hidden: true, onclick: () => { list.scrollTop = list.scrollHeight; badge.hidden = true; } }, strings.chat.newMessages);
  list.addEventListener('scroll', () => { if (isNearBottom(list)) badge.hidden = true; syncTurnDock(list.closest('.room-screen')); syncLastSent(list.closest('.room-screen')); }, { passive: true });
  const timelineWrap = el('div', { class: 'timeline-wrap', 'data-part': 'timeline' }, list, badge);
  const composer = buildComposer(room);
  applyComposerState(composer, { enabled: canCompose, sending: room.sending });
  const composerWrap = el('div', { class: 'composer-wrap', 'data-part': 'composer' }, composer);
  // 닫힌 방(§A6, 운영자가 닫은 방)과 AI 동의 전(#544 E): 입력줄 자리에 안내. 「안내 보기」는 동의 시트를 다시 연다.
  const closed = room.halted?.reason === 'room_closed' ? signed(composerNote({ 'data-part': 'closed' }, strings.closed.title, strings.closed.body), 'closed') : null;
  const consent = room.joined && !room.halted && room.consentRequired
    ? signed(composerNote({ 'data-part': 'consent', 'data-testid': 'consent-gate' }, strings.consent.title, strings.consent.gateBody,
      el('button', { type: 'button', class: 'primary', 'data-testid': 'consent-open', onclick: () => live()?.onOpenConsent?.() }, strings.consent.gateButton)), 'consent')
    : null;
  // 연결 끊김(§A4): 릴레이에 닿지 않을 때만(app.js 가 offline 을 준다).
  const banner = room.offline ? signed(roomStrip({ 'data-part': 'banner' }, el('strong', {}, strings.closed.offlineTitle), ' ', strings.closed.offlineBody), 'offline') : null;
  const parts = { header: roomHeader(room, live), banner, notice, gate: gateStrip(room), lastSent: lastSentBar(room), timeline: timelineWrap, dock: closed ? null : turnDock(room.turns ?? [], room.timeline),
    resend: resendBar(room.attachmentPending), closed, consent, composer: composerWrap };
  const screen = el('section', { class: 'room-screen', 'data-room-id': room.roomId,
    // 방 화면 어디에나 파일을 끌어다 놓으면 첨부로 보낸다(#480 B). 글자 선택을 끌 때는 표시도 켜지 않는다.
    ondragenter: (event) => { if (transferHasFiles(event.dataTransfer)) { event.preventDefault(); screen.dataset.drop = 'over'; } },
    ondragover: (event) => { if (transferHasFiles(event.dataTransfer)) { event.preventDefault(); if (event.dataTransfer) event.dataTransfer.dropEffect = 'copy'; screen.dataset.drop = 'over'; } },
    ondragleave: (event) => { if (!event.relatedTarget || !screen.contains(event.relatedTarget)) delete screen.dataset.drop; },
    ondrop: (event) => {
      delete screen.dataset.drop;
      const file = pickTransferFile(event.dataTransfer);
      if (!file) return;
      event.preventDefault();
      const current = live();
      if (current && current.joined && !current.halted && !current.consentRequired && !current.syncing) current.onAttach?.(file);
    },
  }, PART_ORDER.map((name) => parts[name]));
  applyScreenState(screen, room, parts);
  liveProps.set(screen, room);
  const mount = ({ focus }) => {
    const textarea = composer.querySelector('textarea');
    textarea.value = room.draft ?? '';
    if (textarea.value) autosize(textarea);
    list.scrollTop = list.scrollHeight;
    syncTurnDock(screen); syncLastSent(screen);
    if (focus && canCompose) { textarea.focus(); textarea.setSelectionRange(textarea.value.length, textarea.value.length); }
  };
  return { screen, parts, mount, canCompose };
}

/** 조각을 갈아 끼운다. 그 안의 단추에 포커스가 있었으면(「파일」을 누른 키보드 사용자) 새 조각의 같은 단추로 돌려준다. */
function replacePart(old, fresh) {
  const active = document.activeElement;
  const testid = active && old.contains(active) ? active.dataset?.testid : null;
  old.replaceWith(fresh);
  if (testid) fresh.querySelector(`[data-testid="${testid}"]`)?.focus({ preventScroll: true });
}

/** 같은 방 재렌더: 작성창은 절대 교체하지 않고(IME), 타임라인은 행만 맞추고, 나머지는 서명이 바뀐 것만 교체. */
function patchRoomScreen(screen, built, room) {
  const wasSyncing = Boolean(liveProps.get(screen)?.syncing);
  liveProps.set(screen, room);
  applyScreenState(screen, room, built.parts);
  for (const name of PART_ORDER) {
    const fresh = built.parts[name];
    const old = screen.querySelector(`:scope > [data-part="${name}"]`);
    if (name === 'timeline' && old) { updateTimeline(old, fresh); continue; }
    if (name === 'composer' && old) {
      const form = old.querySelector('form.composer');
      liveProps.set(form, room);
      applyComposerState(form, { enabled: built.canCompose, sending: room.sending });
      // #766 B: 첫 동기화가 끝나 작성창이 열리면 넓은 화면에서는 방을 열 때(mount)처럼 커서를 둔다 — 그 사이 다른 곳을 골랐으면 두지 않는다.
      if (wasSyncing && built.canCompose && isWide() && document.activeElement === document.body) {
        const textarea = form.querySelector('textarea');
        textarea.focus(); textarea.setSelectionRange(textarea.value.length, textarea.value.length);
      }
      continue;
    }
    if (!fresh && !old) continue;
    if (fresh && old && signatureOf(old) === signatureOf(fresh)) continue;
    if (!fresh) { old.remove(); continue; }
    if (old) { replacePart(old, fresh); continue; }
    const after = PART_ORDER.slice(PART_ORDER.indexOf(name) + 1).map((n) => screen.querySelector(`:scope > [data-part="${n}"]`)).find(Boolean);
    screen.insertBefore(fresh, after ?? null);
  }
  syncTurnDock(screen); syncLastSent(screen);   // 새로 그려졌거나 타임라인 행이 바뀌었을 수 있다
}

/** 방을 고르지 않은 PC 의 오른쪽 칸: 큰 둘레 그림과 한 줄 안내. 방이 하나도 없으면 왼쪽의 빈 목록이 말하므로 비워 둔다. */
const emptyPane = (hasRooms) => el('div', { class: 'pane-empty', 'data-rooms': hasRooms ? 'true' : 'false' }, hasRooms ? [bigRing(), el('p', { class: 'empty' }, strings.rooms.selectHint)] : null);

/** 목록 pane + 방 pane. 휴대폰은 data-view 로 하나씩, 900px 부터 나란히. room 이 null 이면 안내 자리. */
export function renderShell(root, { list, room, box = null }) {
  shellRoot = root;
  const snap = snapshotRoomPane(root);
  const view = room ? 'room' : 'list';
  const listPane = buildRoomList({ ...list, currentRoomId: room?.roomId ?? list.currentRoomId ?? null });
  const hasRooms = (list.rooms ?? []).length > 0;
  const existingShell = root.querySelector('main.shell');
  const existingScreen = existingShell?.querySelector('.room-screen') ?? null;
  const sameRoom = Boolean(room && existingScreen && existingScreen.dataset.roomId === room.roomId);
  const patchesRoom = Boolean(existingShell && sameRoom && existingScreen.querySelector('form.composer'));
  // 방 화면을 새로 만들면(목록으로 나갔다 옴·다른 방·새로고침) 「내 마지막 말」은 접힌 채로 시작한다(#819).
  if (!patchesRoom) {
    lastSentExpand.leave();
    if (room) dropLegacyCollapsed(room.roomId);
  }
  if (patchesRoom) {
    updateListPane(existingShell, listPane);
    patchRoomScreen(existingScreen, buildRoom(room), room);
    existingShell.dataset.view = view;
    updateBoxPane(existingShell, box);
    return;
  }
  if (existingShell && !room && !existingScreen) {
    updateListPane(existingShell, listPane);
    const oldEmpty = existingShell.querySelector('.pane-empty');   // 첫 방이 생기거나 마지막 방이 사라지면 안내 자리도 바뀐다
    if (oldEmpty && oldEmpty.dataset.rooms !== String(hasRooms)) oldEmpty.replaceWith(emptyPane(hasRooms));
    existingShell.dataset.view = view;
    updateBoxPane(existingShell, box);
    return;
  }
  let roomPane;
  let mount = null;
  if (room) {
    const built = buildRoom(room);
    roomPane = el('section', { class: 'pane pane-room' }, built.screen);
    mount = () => built.mount({ focus: snap.hadFocus || isWide() });
  } else {
    roomPane = el('section', { class: 'pane pane-room' }, emptyPane(hasRooms));
  }
  if (existingShell) {
    updateListPane(existingShell, listPane);
    const oldRoomPane = existingShell.querySelector(':scope > .pane-room');
    if (oldRoomPane) oldRoomPane.replaceWith(roomPane); else existingShell.insertBefore(roomPane, existingShell.querySelector(':scope > .pane-box'));
    existingShell.dataset.view = view;
    updateBoxPane(existingShell, box);
  } else {
    clearScreen(root);
    const shell = el('main', { class: 'shell', 'data-view': view }, listPane, roomPane);
    root.prepend(shell);
    updateBoxPane(shell, box);
  }
  mount?.();
}

// ---- 오른쪽 파일 칸 (패밀리챗 web/app buildBox 와 같은 탭 2개: 「첨부」 + 파일보관함 임베드, #544 D) ----

/** 방 화면의 타임라인에서 그 말풍선(data-key)으로 스크롤·강조. 방 화면이 없거나 행이 없으면 false. */
export function jumpToEntry(root, key) {
  return jumpToBubble(root.querySelector('.room-screen .timeline'), key);
}

/** 긴 파일 이름은 가운데를 줄인다: 앞은 말줄임되고 뒤 아홉 글자(확장자와 그 앞)는 늘 보인다. */
const NAME_TAIL = 9;
function fileName(name) {
  const chars = Array.from(name);
  const split = chars.length > NAME_TAIL ? chars.length - NAME_TAIL : chars.length;
  return el('span', { class: 'file-name', title: name }, el('span', { class: 'head' }, chars.slice(0, split).join('')), el('span', { class: 'tail' }, chars.slice(split).join('')));
}

/** 「첨부」 줄: 종류 아이콘 + 이름 + 「방, 보낸 사람, 시각, 크기」, 누르면 그 방의 그 말풍선으로. 내려받기는 따로. */
function fileRow(file, onOpen, onDownload) {
  const title = attachmentTitle(file, { photo: strings.box.photo, file: strings.box.file });
  const from = file.senderName !== file.roomName ? file.senderName : null;   // 에이전트 방은 방 이름이 곧 보낸이다
  const meta = [file.roomName, from, file.ts ? relativeTime(file.ts, Date.now()) : null, file.size ? humanSize(file.size) : null].filter(Boolean).join(', ');
  return el('li', { 'data-key': `${file.roomId}:${file.key}`, 'data-testid': 'box-file' },
    el('button', { type: 'button', class: 'file-item', title: strings.box.open, 'aria-label': `${title}, ${meta}`, 'data-room-id': file.roomId, onclick: () => onOpen?.(file) },
      el('span', { class: 'icon-box' }, lineIcon(file.image ? 'photo' : 'doc')),
      el('span', { class: 'texts' }, fileName(title), el('span', { class: 'meta' }, meta))),
    onDownload ? downloadButton(file.entry, title, onDownload) : null);
}

/**
 * 파일 칸. 파일보관함 탭 본체는 iframe 이라 다시 만들면 다시 로드된다 — 그 탭이 보일 때는 서명에서 첨부 목록을 빼
 * 새 첨부가 와도 pane 을 유지한다(패밀리챗 #194). 새로고침은 app.js 가 url 의 refresh 카운터를 올려 교체를 일으킨다.
 */
function buildBox({ open, tab = 'attachments', attachments = [], filebox = null, onToggle, onTab, onRefresh, onOpen, onDownload }) {
  const showFilebox = tab === 'filebox' && filebox;
  const url = filebox ? fileboxRefreshUrl(filebox.url, filebox.refresh ?? 0) : null;
  const signature = JSON.stringify([
    showFilebox ? 'filebox' : 'attachments', filebox ? [url, filebox.url, filebox.title] : null,
    showFilebox ? null : attachments.map((f) => [f.roomId, f.key, f.image, f.fileName, f.size, f.roomName, f.senderName, f.ts ? relativeTime(f.ts, Date.now()) : '']),
  ]);
  const tabs = filebox
    ? el('div', { class: 'box-tabs', role: 'tablist' },
        el('button', { type: 'button', role: 'tab', 'data-testid': 'box-tab-attachments', 'aria-selected': showFilebox ? 'false' : 'true', onclick: () => onTab?.('attachments') }, strings.box.tabAttachments),
        el('button', { type: 'button', role: 'tab', 'data-testid': 'box-tab-filebox', 'aria-selected': showFilebox ? 'true' : 'false', onclick: () => onTab?.('filebox') }, filebox.title))
    : null;
  const body = showFilebox
    ? el('div', { class: 'box-body filebox' },
        el('div', { class: 'filebox-tools' },
          el('button', { type: 'button', class: 'secondary small', onclick: onRefresh }, strings.box.refresh),
          el('a', { class: 'button ghost small', href: filebox.url, target: '_blank', rel: 'noopener noreferrer' }, strings.box.newWindow)),
        el('p', { class: 'hint' }, strings.box.loginHint),
        el('div', { class: 'filebox-frame' },
          el('iframe', { src: url, title: filebox.title, loading: 'lazy', referrerpolicy: 'strict-origin-when-cross-origin' })))
    : el('div', { class: 'box-body attachments' },
        attachments.length === 0
          ? el('p', { class: 'empty', 'data-testid': 'box-empty' }, strings.box.empty)
          : el('ul', { class: 'files', 'aria-label': strings.box.tabAttachments }, attachments.map((f) => fileRow(f, onOpen, onDownload))),
        el('p', { class: 'hint' }, strings.box.scopeHint));
  return signed(el('section', { class: 'pane pane-box', 'aria-label': strings.box.title, 'data-testid': 'box-pane', 'data-tab': showFilebox ? 'filebox' : 'attachments' },
    // 폰은 화면 전체라 왼쪽 위의 뒤로, PC 는 대화 옆이라 오른쪽 위의 ✕ — 같은 일을 하고 styles.css 가 폭으로 하나만 보인다.
    el('header', { class: 'appbar' },
      el('button', { type: 'button', class: 'icon ghost tool narrow-only', 'aria-label': strings.box.back, title: strings.box.back, onclick: onToggle }, lineIcon('back', { size: 24 })),
      el('h2', { class: 'titles' }, strings.box.title),
      el('button', { type: 'button', class: 'icon ghost tool wide-only', 'data-testid': 'box-close', 'aria-label': strings.box.close, title: strings.box.close, onclick: onToggle }, lineIcon('close'))),
    tabs, body), signature);
}

/** shell 의 파일 칸을 box(없으면 제거)에 맞춘다. 서명이 같으면(특히 iframe 탭) 노드를 건드리지 않는다. */
function updateBoxPane(shell, box) {
  const old = shell.querySelector(':scope > .pane-box');
  if (!box) { old?.remove(); delete shell.dataset.box; return; }
  const fresh = buildBox(box);
  // 칸 안에서 닫으면 그 단추가 사라진다 — 포커스를 칸을 연 단추(방 머리, 목록이면 목록 머리)로 돌려준다.
  const leaving = !box.open && old?.contains(document.activeElement);
  if (!old) shell.append(fresh);
  else if (signatureOf(old) !== signatureOf(fresh)) replacePart(old, fresh);
  shell.dataset.box = box.open ? 'open' : 'closed';
  if (leaving) shell.querySelector(`${shell.dataset.view === 'room' ? '.room-screen' : '.pane-list'} [data-testid="open-box"]`)?.focus({ preventScroll: true });
}

// ---- 사진 크게 보기 ----

/** 마지막으로 그린 shell 의 root — 뷰어 dialog 를 같은 top layer 에 붙인다(renderShell 이 갱신). */
let shellRoot = null;

/** 미리보기를 누르면 사진을 화면 가득 보여 주고, 아무 곳이나 한 번 더 누르거나 Esc 로 대화로 돌아간다. */
function openImageViewer(entry) {
  const root = shellRoot ?? document.body;
  if (root.querySelector('dialog.viewer[open]')) return;
  const dialog = el('dialog', { class: 'viewer', 'aria-label': entry.image?.alt || strings.chat.image, 'data-testid': 'image-viewer' },
    el('img', { src: entry.image.url, alt: entry.image.alt || strings.chat.image }),
    el('span', { class: 'viewer-hint' }, strings.chat.closeImage));
  const finish = () => { if (dialog.isConnected) dialog.remove(); };
  dialog.addEventListener('click', () => { if (dialog.open) dialog.close(); finish(); });   // 사진·여백 어디든 한 번
  dialog.addEventListener('close', finish);   // Esc(cancel→close)
  root.append(dialog);
  dialog.showModal();
}

// ---- 시트 ----

function openSheet(root, { className = '', labelledBy, onClose }) {
  const dialog = el('dialog', { class: `sheet ${className}`.trim(), 'aria-labelledby': labelledBy });
  // close 이벤트는 비동기로 온다 — 코드로 닫을 때는 바로 떼고, Esc(cancel→close)도 같은 finish 로(한 번만).
  const finish = () => { if (!dialog.isConnected) return; dialog.remove(); onClose?.(); };
  const close = () => { if (dialog.open) dialog.close(); finish(); };
  dialog.addEventListener('close', finish);
  root.append(dialog);
  dialog.showModal();
  return { dialog, close };
}

const closeRow = (close, ...extra) => el('div', { class: 'row end gap' }, ...extra, el('button', { type: 'button', class: 'ghost close', onclick: close }, strings.close));

/** 메뉴 시트(목록의 메뉴 · 폰 방 머리의 ⋯): items [{label, run, tone}]. 누르면 닫고 run(). */
export function openMenuSheet(root, { title = strings.menu.title, items, onClose }) {
  const { dialog, close } = openSheet(root, { className: 'menu', labelledBy: 'menu-title', onClose });
  setChildren(dialog,
    el('h2', { id: 'menu-title' }, title),
    el('div', { class: 'menu-items' }, items.map((item) => el('button', { type: 'button', class: item.tone === 'danger' ? 'danger block' : 'block', 'data-testid': item.testid ?? null, onclick: () => { close(); item.run?.(); } }, item.label))),
    closeRow(close));
  return { close };
}

/**
 * 「어느 방에 보낼까요」 시트(보고서 「공유」, 오너 2026-12-07): targets [{roomId, name}] 중 하나를 누르면 닫고 onPick(roomId).
 * title 은 보낼 보고서의 제목. 보낼 수 있는 방이 없으면 안내 한 줄과 닫기만 둔다.
 */
export function openShareSheet(root, { title = '', targets = [], onPick, onClose }) {
  const { dialog, close } = openSheet(root, { className: 'menu share', labelledBy: 'share-title', onClose });
  const c = strings.chat;
  setChildren(dialog,
    el('h2', { id: 'share-title' }, c.reportShareTitle),
    el('p', { class: 'hint' }, targets.length ? c.reportShareHint(title) : c.reportShareEmpty),
    targets.length ? el('div', { class: 'menu-items' }, targets.map((target) => el('button', {
      type: 'button', class: 'block', 'data-testid': 'report-share-room', 'data-room-id': target.roomId,
      onclick: () => { close(); onPick?.(target.roomId); },
    }, target.name ?? target.roomId))) : null,
    closeRow(close));
  return { close };
}

/**
 * 🔔 알림 시트(#521 → 디자인 2차-A 2e): 머리 「알림」 + 오른쪽 위 글자 버튼 「기록 복사」(토스트 「복사했습니다」).
 * 카드 = 새 기기 승인(2a 기기 카드) → 새 대화방 초대(3상태) → 짧은 알림. 빈 상태 = 흐린 자리 점 3 + 「새 알림이 없어요」 + 한 줄.
 * 수락·승인·무시는 닫고 처리한다(결과는 목록·배지에 반영).
 */
export function openNotifySheet(root, { invites = [], candidates = [], notes = [], onCopyLogs = null, onClose }) {
  const { dialog, close } = openSheet(root, { className: 'notify', labelledBy: 'notify-title', onClose });
  const n = strings.notify2;
  const wrapped = invites.map((i) => ({ ...i, onAccept: () => { close(); i.onAccept?.(); }, onIgnore: () => { close(); i.onIgnore?.(); } }));
  const wrappedCandidates = candidates.map((c) => ({ ...c, onApprove: () => { close(); c.onApprove?.(); }, onIgnore: () => { close(); c.onIgnore?.(); } }));
  const wrappedNotes = notes.map((nt) => ({ ...nt, onDismiss: nt.onDismiss ? () => { close(); nt.onDismiss(); } : null }));
  const empty = wrapped.length === 0 && wrappedCandidates.length === 0 && wrappedNotes.length === 0;
  const copyLogs = onCopyLogs
    ? el('button', { type: 'button', class: 'more sheet-action', 'data-testid': 'notify-copy-logs', 'aria-label': strings.notify.copyLogs, title: strings.notify.copyLogs, onclick: async () => {
      const ok = await onCopyLogs();
      sheetToast(dialog, ok === false ? strings.app.copyFailed : n.copied);
    } }, n.copyLogsShort)
    : null;
  setChildren(dialog,
    el('div', { class: 'sheet-head' },
      el('button', { type: 'button', class: 'icon ghost close', 'aria-label': strings.close, title: strings.close, onclick: close }, '✕'),
      el('h2', { id: 'notify-title' }, strings.notify.title),
      copyLogs ?? el('span', { class: 'sheet-action-space', 'aria-hidden': 'true' })),
    empty
      ? el('div', { class: 'empty notify-empty', 'data-testid': 'notify-empty' }, seatDots(['p', 'p', 'a'], 'dim'), el('p', { class: 'empty-title' }, n.empty), el('p', { class: 'hint' }, n.emptyBody))
      : null,
    wrappedCandidates.length ? el('ul', { class: 'invite-list', 'aria-label': strings.notify.candidateNew }, wrappedCandidates.map(candidateCard)) : null,
    wrapped.length ? el('ul', { class: 'invite-list', 'aria-label': strings.notify.inviteNew }, wrapped.map(inviteCard)) : null,
    wrappedNotes.length ? el('ul', { class: 'invite-list', 'aria-label': strings.notify.notes }, wrappedNotes.map(noteRow)) : null,
    empty ? null : el('p', { class: 'hint notify-hint' }, n.hint));
  return { close };
}

/**
 * 설정 「화면」(한데 디자인 1차 → 2차-A 칩 탭): 밤 · 낮불 · office · 시스템 — 라디오를 칩 탭(높이 36·반경 10)으로 입힌다. 고르면 바로 적용(theme.js).
 * testid theme-row · theme-night/day/office/auto. 아래 힌트는 고른 테마 설명 한 줄.
 */
function themeRow(theme, onTheme) {
  // 테마 리디자인 3단계(5차-3 「테마 고르기」): 이름 칩 대신 미리보기 카드 — 그림은 각 테마의 실제 2층 값으로 그린 목록 + 대화 축소판.
  // 고른 표시는 굵은 테두리 + 라디오 + 「사용 중」 글자(색만 쓰지 않는다). 키보드는 기본 라디오 그대로(방향키로 옮기고 Space 로 고른다).
  const t = strings.settings2;
  const options = [['night', t.themeChipNight, t.themeNightDesc], ['day', t.themeChipDay, t.themeDayDesc], ['sun', t.themeChipSun, t.themeSunDesc],
    ['office', t.themeChipOffice, t.themeOfficeDesc], ['auto', t.themeChipAuto, t.themeAutoDesc]];
  return el('fieldset', { class: 'theme-row theme-cards', 'data-testid': 'theme-row' },
    el('legend', { class: 'visually-hidden' }, strings.settings.theme),
    el('div', { class: 'theme-card-grid', role: 'radiogroup', 'aria-label': strings.settings.theme },
      options.map(([value, label, desc]) => el('label', { class: 'theme-card', 'data-value': value },
        themeThumb(value),
        el('span', { class: 'theme-card-head' },
          el('input', { type: 'radio', name: 'theme', value, checked: theme === value ? true : null, 'data-testid': `theme-${value}`, onchange: () => onTheme(value) }),
          el('span', { class: 'theme-card-name' }, label),
          value === 'office' ? el('span', { class: 'theme-card-badge' }, t.themeOfficeBadge) : null,
          el('span', { class: 'theme-card-current' }, t.themeCurrent)),
        el('span', { class: 'theme-card-desc' }, desc)))),
    el('p', { class: 'hint theme-hint' }, t.themeCardsHint));
}

/** 테마 축소판(장식): 목록 칸(머리 막대 · 표지 + 줄 3) + 대화(남 · 에이전트 · 내 말풍선 · 입력창). 「시스템」은 반은 밤, 반은 볕. 색은 styles.css .theme-thumb[data-thumb]. */
function themeThumb(value) {
  const pane = (theme) => el('span', { class: 'theme-thumb', 'data-thumb': theme, 'aria-hidden': 'true' },
    el('span', { class: 'tt-list' }, el('span', { class: 'tt-head' }), el('span', { class: 'tt-row' }), el('span', { class: 'tt-row' }), el('span', { class: 'tt-row' })),
    el('span', { class: 'tt-chat' }, el('span', { class: 'tt-b other' }), el('span', { class: 'tt-b agent' }), el('span', { class: 'tt-b me' }), el('span', { class: 'tt-input' })));
  if (value !== 'auto') return pane(value);
  return el('span', { class: 'theme-thumb-split', 'aria-hidden': 'true' }, pane('night'), pane('sun'));
}

/** #616: 「빠진 방 다시 찾기」 켜고 끄기(기본 켜짐). */
function rescanRow(on, onRescan) {
  const t = strings.settings2;
  return el('label', { class: 'section-row rescan-row', 'data-testid': 'rescan-row' },
    el('span', { class: 'texts' }, el('span', {}, t.rescanTitle), el('span', { class: 'hint' }, t.rescanHint)),
    el('input', { type: 'checkbox', checked: on ? true : null, 'aria-label': t.rescanLabel, 'data-testid': 'rescan-toggle', onchange: (event) => onRescan(Boolean(event.target.checked)) }));
}

/** 설정 칸: 머리 13/600 + 카드(행 48). tone 'danger' 면 머리가 warn 색. */
const section = (title, body, tone = null) => el('section', { class: `section${tone ? ` ${tone}` : ''}`, 'aria-label': title },
  el('h3', { class: 'section-title' }, title), body);
const sectionRow = (main, aside = null, attrs = {}) => el('div', { class: 'section-row', ...attrs }, el('div', { class: 'texts' }, main), aside);

/**
 * 설정 시트(디자인 2차-A §A5, 순서 = 자주 → 드물게 → 위험): 서버 → 화면 → 이 기기(ID + 복사 · 「운영자용 정보」 접힘) →
 * 기기 관리 → 위험 구역(「이 기기 지우기」 하나만). 웹에는 서버 바꾸기·로그아웃·버전이 없어 계정·정보 칸은 없다.
 * 운영자용 정보: 지문(묶음) · 이름 · 로그인 주체 · 정책 revision · 등록 정보 복사 · 신뢰 기기 승인(붙여넣기).
 */
/**
 * 설정 「내 이름」(#1077): 지금 보이는 내 이름 + 「바꾸기」. 릴레이가 닉네임을 모르면(404) 버튼 대신 안내 한 줄.
 * @param {{name: string, supported: boolean}} nickname
 */
/**
 * 설정 「내 봇」(#1077 v1.1): 내가 주인인 봇(릴레이 owners)마다 지금 이름 + 「바꾸기」. 없으면 칸이 없다.
 * @param {{actor: string, name: string}[]} bots
 */
function botsSection(close, bots, onEditBot) {
  const t = strings.settings2;
  return section(t.myBots, el('div', { class: 'section-card' },
    ...bots.map(({ actor, name }) => sectionRow([el('strong', { 'data-testid': `bot-name-${actor}` }, name)],
      el('button', { type: 'button', class: 'more', 'data-testid': `bot-edit-${actor}`, onclick: () => { close(); onEditBot(actor); } }, t.nicknameEdit),
      { 'data-testid': `settings-bot-${actor}` })),
    el('p', { class: 'hint nickname-hint' }, t.myBotsHint)));
}

function nicknameSection(dialog, close, nickname, onEditNickname) {
  const t = strings.settings2;
  const edit = nickname.supported && typeof onEditNickname === 'function'
    ? el('button', { type: 'button', class: 'more', 'data-testid': 'nickname-edit', onclick: () => { close(); onEditNickname(); } }, t.nicknameEdit)
    : null;
  return section(t.myName, el('div', { class: 'section-card' },
    sectionRow([el('span', { class: 'meta' }, t.nicknameLabel), el('strong', { 'data-testid': 'nickname-current' }, nickname.name)], edit, { 'data-testid': 'settings-nickname' }),
    el('p', { class: 'hint nickname-hint' }, nickname.supported ? t.nicknameHint : t.nicknameUnsupported)));
}

export function openSettingsSheet(root, { deviceId, actor, fingerprint, subject = null, origin = '', policyRevision = null, onCopyRegistration, onOpenApprove = null, onOpenDevices = null, onWipe, onClose, theme = null, onTheme = null, rescan = null, onRescan = null, nickname = null, onEditNickname = null, bots = [], onEditBot = null }) {
  const { dialog, close } = openSheet(root, { className: 'settings', labelledBy: 'settings-title', onClose });
  const t = strings.settings2;
  const operatorInfo = el('details', { class: 'operator-info' },
    el('summary', { class: 'section-row' }, el('span', {}, t.operatorInfo), el('span', { class: 'chevron', 'aria-hidden': 'true' }, '▸')),
    el('div', { class: 'operator-body' },
      el('dl', { class: 'facts' },
        fact(strings.settings.fingerprintLabel, el('code', { class: 'mono fingerprint-inline', 'aria-label': strings.settings.fingerprintLabel }, groupFingerprint(fingerprint))),
        fact(strings.settings.actorLabel, actor),
        fact(strings.settings.subjectLabel, subject || el('span', { class: 'meta' }, strings.enroll.subjectUnknown), Boolean(subject)),
        policyRevision != null ? fact(t.policyRevision, String(policyRevision), true) : null),
      el('p', { class: 'hint' }, t.lobbyHint),
      el('div', { class: 'menu-items' },
        el('button', { type: 'button', class: 'secondary block', onclick: async () => { const ok = await onCopyRegistration?.(); sheetToast(dialog, ok === false ? strings.app.copyFailed : t.copied); } }, strings.settings.copyRegistration),
        onOpenApprove ? el('button', { type: 'button', class: 'secondary block', onclick: () => { close(); onOpenApprove(); } }, strings.settings.openApprove) : null)));
  setChildren(dialog,
    el('h2', { id: 'settings-title' }, strings.settings.title),
    nickname ? nicknameSection(dialog, close, nickname, onEditNickname) : null,
    Array.isArray(bots) && bots.length && typeof onEditBot === 'function' ? botsSection(close, bots, onEditBot) : null,
    origin ? section(t.server, el('div', { class: 'section-card' }, sectionRow([el('span', {}, strings.settings.originLabel), el('code', { class: 'mono meta' }, origin)]))) : null,
    typeof onTheme === 'function' ? section(t.screen, el('div', { class: 'section-card padded' }, themeRow(theme ?? 'night', onTheme))) : null,
    section(t.thisDevice, el('div', { class: 'section-card' },
      sectionRow([el('span', { class: 'meta' }, strings.settings.deviceIdLabel), el('code', { class: 'mono' }, deviceId)], copyLink(dialog, () => copyText(deviceId)), { 'data-testid': 'settings-device-id' }),
      operatorInfo)),
    onOpenDevices ? section(t.deviceManage, el('div', { class: 'section-card' },
      el('button', { type: 'button', class: 'section-row link-row', 'data-testid': 'open-devices', onclick: () => { close(); onOpenDevices(); } }, el('span', {}, strings.settings.openDevices), el('span', { class: 'chevron', 'aria-hidden': 'true' }, '›')),
      typeof rescan === 'boolean' && typeof onRescan === 'function' ? rescanRow(rescan, onRescan) : null)) : null,
    section(t.danger, el('div', { class: 'danger-zone' },
      el('p', { class: 'hint' }, t.wipeDangerBody),
      el('button', { type: 'button', class: 'btn-danger block', onclick: () => { close(); onWipe?.(); } }, strings.settings.wipe)), 'danger'),
    closeRow(close));
  return { close };
}

/**
 * 한 칸 입력 시트(참여 요청·방 만들기·초대 공용). onSubmit(value) 가 Promise 를 돌려주면 끝날 때까지 busy,
 * 문자열로 풀리면 그 문구를, 던지면 error.message 를 보여 준다. 돌려주는 update({busy, message, tone}) 로도 바꿀 수 있다.
 * hint 는 무엇을 적는지, more 는 누르면 무엇이 되는지(둘째 줄, 없어도 된다).
 */
function openIdSheet(root, { className, title, hint, more = null, fieldLabel, fieldName, placeholder, defaultValue = '', pattern, invalidText, submitLabel, busyLabel, onSubmit, onClose, busy = false, message = null, before = [], after = [], testid = {} }) {
  const { dialog, close } = openSheet(root, { className, labelledBy: `${className}-title`, onClose });
  const status = el('p', { class: 'status info', role: 'status', hidden: true });
  const button = el('button', { type: 'submit', class: 'primary block', 'data-testid': testid.submit ?? null }, submitLabel);
  const input = el('input', { id: `f-${fieldName}`, name: fieldName, required: true, placeholder, value: defaultValue || null, autocomplete: 'off', autocapitalize: 'none', autocorrect: 'off', spellcheck: 'false', 'aria-describedby': `${className}-hint`, 'data-testid': testid.input ?? null });
  const update = (patch = {}) => {
    if ('busy' in patch) { busy = Boolean(patch.busy); button.disabled = busy; button.textContent = busy ? busyLabel : submitLabel; input.disabled = busy; }
    if ('message' in patch) {
      message = patch.message;
      status.hidden = !message;
      status.className = `status ${patch.tone || 'info'}`;
      status.textContent = message ?? '';
    }
  };
  const form = el('form', { class: 'column', onsubmit: async (event) => {
    event.preventDefault();
    if (busy) return;
    const value = input.value.trim();
    if (pattern && !pattern.test(value)) { update({ message: invalidText, tone: 'danger' }); input.focus(); return; }
    update({ busy: true, message: null });
    try {
      await onSubmit(value);
      close(); // 성공하면 닫는다 — 결과 문구는 app.js 가 setStatus 로 띄운다.
    } catch (error) {
      update({ busy: false, message: error?.message || strings.errors.generic, tone: 'danger' });
    }
  } },
    el('div', { class: 'field' }, el('label', { for: input.id }, fieldLabel), input, el('p', { class: 'hint', id: `${className}-hint` }, hint)),
    more ? el('p', { class: 'hint' }, more) : null,
    status, button);
  setChildren(dialog, el('h2', { id: `${className}-title` }, title), before, form, after, closeRow(close));
  update({ busy, message });
  input.focus();
  return { close, update, dialog };
}

/**
 * 닉네임 바꾸기 시트(#1077). onSave(value) 는 저장하거나 이유 문구로 던진다(검사·저장은 app.js). custom 이면(지금 릴레이 닉네임이
 * 있으면) 「기본 이름으로 되돌리기」 — onReset() 도 같은 규칙. 성공하면 닫고 결과 문구는 app.js 가 상태줄에 띄운다.
 * title·hint·placeholder 를 주면 그 문구로(v1.1 봇 이름 바꾸기 — 같은 시트), 안 주면 사람 닉네임 문구.
 */
export function openNicknameSheet(root, { current = '', custom = false, onSave, onReset = null, onClose, title = null, hint = null, placeholder = null }) {
  const n = strings.nickname;
  let sheet = null;
  const reset = custom && typeof onReset === 'function'
    ? el('button', { type: 'button', class: 'secondary block', 'data-testid': 'nickname-reset', onclick: async (event) => {
      const button = event.currentTarget;
      button.disabled = true; button.textContent = n.resetBusy;
      sheet?.update({ busy: true, message: null });
      try { await onReset(); sheet?.close(); } catch (error) {
        sheet?.update({ busy: false, message: error?.message || strings.errors.generic, tone: 'danger' });
        button.disabled = false; button.textContent = n.reset;
      }
    } }, n.reset)
    : null;
  sheet = openIdSheet(root, {
    className: 'nickname', title: title ?? n.title, hint: hint ?? n.hint, fieldLabel: n.field, fieldName: 'nickname', placeholder: placeholder ?? n.placeholder,
    defaultValue: custom ? current : '', pattern: null, submitLabel: n.save, busyLabel: n.busy,
    onSubmit: onSave, onClose, after: reset ? [reset] : [], testid: { input: 'nickname-input', submit: 'nickname-submit' },
  });
  return sheet;
}

export function openJoinSheet(root, { defaultRoom = '', onSubmit, onClose, busy = false, message = null }) {
  return openIdSheet(root, {
    className: 'join', title: strings.join.title, hint: strings.join.hint, more: strings.join.more, fieldLabel: strings.join.field, fieldName: 'room', placeholder: 'family',
    defaultValue: defaultRoom, pattern: ROOM, invalidText: strings.join.invalid, submitLabel: strings.join.button, busyLabel: strings.join.busy,
    onSubmit, onClose, busy, message, testid: { input: 'join-room', submit: 'join-submit' },
  });
}

export function openCreateSheet(root, { defaultRoom = '', onSubmit, onClose, busy = false, message = null }) {
  return openIdSheet(root, {
    className: 'create', title: strings.create.title, hint: strings.create.hint, more: strings.create.more, fieldLabel: strings.create.field, fieldName: 'newroom', placeholder: 'family',
    defaultValue: defaultRoom, pattern: ROOM, invalidText: strings.create.invalid, submitLabel: strings.create.button, busyLabel: strings.create.busy,
    onSubmit: (value) => onSubmit(value.toLowerCase()), onClose, busy, message, testid: { input: 'create-room', submit: 'create-submit' },
  });
}

/**
 * 초대 + 멤버 목록(+ onRemove 가 있으면 멤버 제거 — 정책 체인에서 이미 폐기된 기기용).
 * 멤버는 **사람 단위**로 묶어 보인다(2026-10-28 오너): 같은 사람의 PC·폰이 「두 명」으로 서지 않고, 한 사람 행 아래에
 * 기기 줄(종류 · ID · 「이 기기」 · 제거)이 붙는다. MLS 좌석과 릴레이 명단은 그대로 기기 단위다.
 */
export function openInviteSheet(root, { roomId, roomName = roomId, members = [], onInvite, onRemove = null, onForget = null, onCloseRoom = null, onClose, busy = false, message = null, selfDevice = null }) {
  const selfKey = selfDevice ? participantOf(selfDevice) : null;
  const deviceRow = (device) => el('li', { class: 'device', 'data-device': device },
    el('span', { class: 'texts' },
      el('span', { class: 'kind' }, deviceKinds[deviceKind(device)] ?? deviceKind(device) ?? '', device === selfDevice ? el('span', { class: 'pill you' }, strings.invite.thisDevice) : null),
      el('code', { class: 'meta' }, device)),
    onRemove && device !== selfDevice
      ? el('button', { type: 'button', class: 'ghost small danger-text', onclick: () => openConfirmSheet(root, {
          title: strings.invite.remove, body: strings.invite.removeConfirm(device), confirmLabel: strings.invite.remove, tone: 'danger',
          onConfirm: () => onRemove(device),
        }) }, strings.invite.remove)
      : null);
  const memberRow = (group) => el('li', { class: 'member', 'data-participant': group.key },
    el('span', { class: 'texts' },
      el('span', { class: 'name' }, group.name, group.key === selfKey ? el('span', { class: 'pill you' }, strings.invite.you) : null,
        el('span', { class: 'pill' }, strings.invite.deviceCount(group.devices.length))),
      el('ul', { class: 'devices' }, group.devices.map(deviceRow))));
  const groups = groupParticipants(members);
  const sheet = openIdSheet(root, {
    className: 'invite', title: strings.invite.title(roomName), hint: strings.invite.hint, fieldLabel: strings.invite.field, fieldName: 'device', placeholder: strings.invite.placeholder,
    pattern: DEVICE, invalidText: strings.invite.invalid, submitLabel: strings.invite.button, busyLabel: strings.invite.busy,
    onSubmit: (value) => {
      if (selfDevice && value === selfDevice) throw new Error(strings.invite.self);
      return onInvite(value);
    },
    onClose, busy, message, testid: { input: 'invite-device', submit: 'invite-submit' },
    after: [el('section', { class: 'members-section', 'aria-label': strings.invite.membersTitle },
      el('h3', {}, strings.invite.membersTitle, ' ', el('span', { class: 'pill' }, String(groups.length))),
      groups.length === 0 ? el('p', { class: 'hint' }, strings.invite.membersEmpty) : el('ul', { class: 'members' }, groups.map(memberRow))),
    // 릴레이에 없는 로컬 전용 방만(app.js 가 onForget 을 준다): 확인 시트 → 지우고 이 시트도 닫는다.
    onForget ? el('section', { class: 'members-section forget-section' },
      el('button', { type: 'button', class: 'danger block', 'data-testid': 'forget-room', onclick: () => openConfirmSheet(root, {
        title: strings.forget.title, body: strings.forget.body(roomName), confirmLabel: strings.forget.confirm, tone: 'danger',
        onConfirm: async () => { await onForget(); sheet.close(); },
      }) }, strings.forget.button),
      el('p', { class: 'hint' }, strings.forget.hint)) : null,
    // 「방 닫기」(2026-12-07): app.js 가 나만 있는 방에만 onCloseRoom 을 준다. 되돌릴 수 없으므로 확인 시트를 거친다.
    onCloseRoom ? el('section', { class: 'members-section close-room-section' },
      el('button', { type: 'button', class: 'danger block', 'data-testid': 'close-room', onclick: () => openConfirmSheet(root, {
        title: strings.closeRoom.title, body: strings.closeRoom.body(roomName), confirmLabel: strings.closeRoom.confirm, tone: 'danger',
        onConfirm: async () => { await onCloseRoom(); sheet.close(); },
      }) }, strings.closeRoom.button),
      el('p', { class: 'hint' }, strings.closeRoom.hint)) : null],
  });
  return sheet;
}

/**
 * 신뢰 기기 승인(E2). mode 'paste'(기존): 등록 JSON → 지문 보기 → 비교 → 승인 서명 → 증거 JSON 복사(운영자에게 전달).
 * mode 'relay'(#574): 우편함 후보 `candidate = {deviceId, fingerprint}` 로 비교 단계부터 시작, onApprove() 가 릴레이에 올리고 끝나면 완료 문구(JSON 없음).
 */
export function openApproveSheet(root, { onOffer = null, onApprove, onReject = null, onCopyDiagnostics = null, onClose, mode = 'paste', candidate: initial = null }) {
  const { dialog, close } = openSheet(root, { className: 'approve', labelledBy: 'approve-title', onClose });
  const a = strings.approve2;
  const relay = mode === 'relay';
  let step = relay && initial ? 'compare' : 'input';
  let candidate = relay ? initial : null;
  let evidence = '';
  let error = null;
  let busy = false;
  // 지문 대조 게이트(§A1): 행마다 직접 눌러 표시해야 하고, 전부 표시되기 전까지 「승인」은 꺼짐. 후보가 바뀌면 표시를 비운다.
  let ticks = new Set();
  let rejected = null;   // 「다릅니다」를 누른 기기 — 결과 화면 문구용
  const textarea = el('textarea', { id: 'f-candidate', name: 'candidate', rows: '8', placeholder: strings.approve.placeholder, 'aria-label': strings.approve.field, spellcheck: 'false' });
  const run = async (action) => {
    busy = true; error = null; render();
    try { await action(); } catch (e) { error = e?.message || strings.errors.generic; }
    busy = false; render();
  };
  const offer = () => run(async () => {
    const json = textarea.value.trim();
    if (!json) throw new Error(strings.room.candidateMissing('device_id'));
    candidate = await onOffer(json);
    ticks = new Set();
    step = 'compare';
  });
  const approve = () => run(async () => { evidence = await onApprove(); step = 'done'; });
  const reject = () => {
    rejected = candidate;
    step = 'rejected'; candidate = null; ticks = new Set();
    render();
    onReject?.(rejected);
  };
  const copyDiagnostics = () => (onCopyDiagnostics ? onCopyDiagnostics() : copyText(`${rejected?.deviceId ?? ''}\n${groupFingerprint(rejected?.fingerprint ?? '')}`));
  const compareBody = () => {
    const rows = fingerprintRows(candidate.fingerprint);
    const total = rows.length;
    const done = ticks.size >= total && total > 0;
    const times = candidate.createdAt && candidate.expiresAt ? a.times(formatTime(candidate.createdAt), formatTime(candidate.expiresAt)) : candidate.expiresAt ? a.expiresOnly(formatTime(candidate.expiresAt)) : null;
    const approveButton = el('button', { type: 'button', class: 'primary block tall', 'data-testid': 'approve-accept', disabled: busy || !done ? true : null,
      'aria-describedby': done ? null : 'approve-gate-hint', onclick: approve }, busy ? a.signing : done ? a.approve : a.disabled(total));
    return [
      el('div', { class: 'card device-card' },
        el('span', { class: 'hint' }, a.incoming),
        el('code', { class: 'mono big-id' }, candidate.deviceId),
        times ? el('span', { class: 'meta' }, times) : null),
      el('p', { class: 'compare' }, a.compareTitle),
      renderFingerprintRows(rows, { ticks, onToggle: (index) => { if (busy) return; if (ticks.has(index)) ticks.delete(index); else ticks.add(index); render(); }, label: strings.approve.fingerprint, 'data-testid': 'approve-fingerprint' }),
      el('p', { class: 'hint progress-line', role: 'status', 'data-testid': 'approve-progress' }, done ? a.allMatched : a.progress(ticks.size, total)),
      el('div', { class: 'warn-box', role: 'note' }, el('span', { class: 'warn-dot', 'aria-hidden': 'true' }), el('span', {}, a.warning)),
      el('span', { id: 'approve-gate-hint', class: 'visually-hidden' }, a.disabledAccessibility(total)),
      el('div', { class: 'column approve-actions' },
        approveButton,
        el('div', { class: 'actions' },
          el('button', { type: 'button', class: 'btn-danger', 'data-testid': 'approve-reject', disabled: busy || null, onclick: reject }, a.mismatch),
          el('button', { type: 'button', class: 'secondary', 'data-testid': 'approve-later', disabled: busy || null, onclick: close }, a.later))),
    ];
  };
  const render = () => {
    const body = step === 'input'
      ? [el('p', { class: 'hint' }, strings.approve.intro),
        el('div', { class: 'field' }, el('label', { for: 'f-candidate' }, strings.approve.field), textarea),
        el('button', { type: 'button', class: 'primary block', disabled: busy || null, onclick: offer }, busy ? strings.approve.checking : strings.approve.show)]
      : step === 'compare'
        ? compareBody()
        : step === 'done'
          ? relay
            // 성공 표시는 글자로만(체크 배지 없음): 크림 점 3 + 「○○ 기기를 승인했습니다」 + 자동 초대 안내.
            ? [el('div', { class: 'result-state', role: 'status', 'data-testid': 'approve-done' },
                seatDots(['p', 'p', 'p']),
                el('p', { class: 'result-title' }, a.approvedTitle(initial?.deviceId ?? '')),
                el('p', { class: 'hint' }, a.approvedBody)),
              el('button', { type: 'button', class: 'primary block', onclick: close }, a.confirm)]
            : [statusLine(strings.room.approvalSigned, 'ok'),
              el('div', { class: 'json-block' },
                el('div', { class: 'row between' }, el('span', { class: 'label' }, strings.approve.evidenceTitle), copyButton(() => copyText(evidence))),
                el('pre', { class: 'json', tabindex: '0' }, evidence)),
              el('p', { class: 'hint' }, strings.approve.evidenceHint)]
          : [el('div', { class: 'result-state', role: 'status', 'data-testid': 'approve-rejected' },
              el('span', { class: 'seat-dot ash', 'aria-hidden': 'true' }),
              el('p', { class: 'result-title' }, a.rejectedTitle),
              el('p', { class: 'hint' }, a.rejectedBody(rejected?.deviceId ?? ''))),
            el('button', { type: 'button', class: 'secondary block', onclick: async () => { const ok = await copyDiagnostics(); sheetToast(dialog, ok === false ? strings.app.copyFailed : strings.settings2.copied); } }, a.copyDiagnostics),
            relay ? null : el('button', { type: 'button', class: 'block', onclick: () => { step = 'input'; render(); textarea.focus(); } }, strings.retry)];
    // 비교 단계는 「나중에」가, 릴레이 승인 완료는 「확인」이 닫는다 — 그 밖은 「닫기」 행.
    const hasOwnClose = step === 'compare' || (step === 'done' && relay);
    setChildren(dialog,
      el('h2', { id: 'approve-title' }, relay ? a.title : strings.approve.title),
      body,
      statusLine(error, 'danger'),
      hasOwnClose ? null : closeRow(close));
  };
  render();
  if (step === 'input') textarea.focus();
  return { close };
}

/**
 * 「내 기기」 시트(#574 E5): 체인에 있는 내 subject 의 기기(self-service.js rolesActions 결과)와 registrar 부여·해제.
 * onGrant(deviceId) / onRelease(deviceId) 는 끝나면 새 행 목록을 돌려준다(또는 던진다) — 시트는 제자리에서 다시 그린다.
 * view = {canSign, actor, devices:[{deviceId, actor, status, registrar, isSelf, grant, release, lastRegistrar}]} · null 이면 옛 릴레이.
 */
export function openDevicesSheet(root, { view, onGrant, onRelease, onClose }) {
  const { dialog, close } = openSheet(root, { className: 'devices', labelledBy: 'devices-title', onClose });
  let current = view;
  let busyId = null;
  let error = null;
  const act = async (deviceId, grant) => {
    busyId = deviceId; error = null; render();
    try { const next = await (grant ? onGrant : onRelease)(deviceId); if (next) current = next; }
    catch (e) { error = e?.message || strings.errors.generic; }
    busyId = null; render();
  };
  const row = (d) => {
    const busy = busyId === d.deviceId;
    const button = d.grant || d.release
      ? el('button', { type: 'button', class: d.release ? 'ghost small danger-text' : 'secondary small', 'data-testid': d.release ? 'device-release' : 'device-grant', disabled: busyId ? true : null, onclick: () => act(d.deviceId, d.grant) }, busy ? strings.devices.busy : d.grant ? strings.devices.grant : strings.devices.release)
      : null;
    return el('li', { class: `member device-row status-${d.status}`, 'data-device': d.deviceId, 'data-registrar': d.registrar ? 'true' : 'false' },
      el('span', { class: 'texts' },
        el('span', { class: 'name' }, displayName(d.deviceId),
          d.isSelf ? el('span', { class: 'pill you' }, strings.invite.thisDevice) : null,
          d.status === 'active' ? null : el('span', { class: 'pill state-closed' }, strings.devices.revoked),
          d.registrar ? el('span', { class: 'pill registrar' }, strings.devices.registrar) : null),
        el('code', { class: 'meta' }, d.deviceId),
        d.fingerprint ? el('code', { class: 'meta fingerprint-inline' }, groupFingerprint(d.fingerprint)) : null,
        d.lastRegistrar ? el('span', { class: 'meta' }, strings.devices.lastRegistrar) : null),
      button);
  };
  const render = () => {
    const devices = current?.devices ?? [];
    setChildren(dialog,
      el('h2', { id: 'devices-title' }, strings.devices.title),
      el('p', { class: 'hint' }, strings.devices.hint),
      current === null
        ? el('p', { class: 'status warn', role: 'status' }, strings.devices.unsupported)
        : devices.length === 0
          ? el('p', { class: 'hint', 'data-testid': 'devices-empty' }, strings.devices.empty)
          : el('ul', { class: 'members devices-list', 'aria-label': strings.devices.title }, devices.map(row)),
      current && devices.length && !current.canSign ? el('p', { class: 'meta', role: 'status' }, strings.devices.cannotSign) : null,
      statusLine(error, 'danger'),
      closeRow(close));
  };
  render();
  return { close, update: (next) => { current = next; render(); } };
}

/**
 * AI 참여 동의 시트(#544 E, 패밀리챗 초대 카드의 동의 블록과 같은 문구): 안내 + 참여자 + 체크 → 「동의하고 대화하기」.
 * 「나중에」는 동의 없이 닫는다(작성창은 잠긴 채, 게이트의 「안내 보기」로 다시 연다).
 * direct 는 에이전트와 둘이 쓰는 방인가 — 그 방의 에이전트는 이름을 부르지 않아도 답하므로 안내가 다르다.
 */
export function openConsentSheet(root, { roomName, agentNames = [], direct = false, onConsent, onClose }) {
  const { dialog, close } = openSheet(root, { className: 'consent', labelledBy: 'consent-title', onClose });
  const hint = el('p', { class: 'hint', role: 'status' }, strings.consent.required);
  const button = el('button', { type: 'button', class: 'primary', disabled: true, 'data-testid': 'consent-confirm', onclick: () => { close(); onConsent?.(); } }, strings.consent.confirm);
  const check = el('input', { type: 'checkbox', 'data-testid': 'consent-check', onchange: (event) => { button.disabled = !event.target.checked; hint.hidden = event.target.checked; } });
  setChildren(dialog,
    el('h2', { id: 'consent-title' }, strings.consent.title),
    el('p', { class: 'meta' }, roomName),
    el('p', { class: 'confirm-body' }, strings.consent.body(direct)),
    agentNames.length ? el('p', { class: 'consent-agents' }, strings.consent.agents(agentNames.join(', '))) : null,
    el('label', { class: 'consent-check' }, check, el('span', {}, strings.consent.label)),
    hint,
    el('div', { class: 'row end gap' }, el('button', { type: 'button', class: 'ghost', 'data-testid': 'consent-later', onclick: close }, strings.consent.later), button));
  check.focus();
  return { close };
}

/** 확인 시트. onConfirm 이 Promise 면 끝날 때까지 busy, 던지면 문구를 보이고 남는다; 끝나면 닫는다. */
export function openConfirmSheet(root, { title, body = '', confirmLabel = strings.confirm, tone = null, onConfirm, onClose }) {
  const { dialog, close } = openSheet(root, { className: 'confirm', labelledBy: 'confirm-title', onClose });
  const feedback = el('p', { class: 'feedback', role: 'alert' });
  const button = el('button', { type: 'button', class: tone === 'danger' ? 'danger' : 'primary', onclick: async () => {
    button.disabled = true;
    try { await onConfirm?.(); close(); } catch (error) { feedback.textContent = error?.message || strings.errors.generic; button.disabled = false; }
  } }, confirmLabel);
  setChildren(dialog,
    el('h2', { id: 'confirm-title' }, title),
    body ? el('p', { class: 'confirm-body' }, body) : null,
    feedback,
    el('div', { class: 'row end gap' }, el('button', { type: 'button', class: 'ghost', onclick: close }, strings.cancel), button));
  button.focus();
  return { close };
}
