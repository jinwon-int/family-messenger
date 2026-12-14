// 키보드 동작 규칙(순수 함수) — 패밀리챗 web/app/src/keyboard.js 이식(#478).
// 한데 웹 styles.css 는 900px 부터만 2분할이라(휴대폰 가로 분기 없음) 분할 판정 쿼리만 다르다.
// ui.js/shortcuts.js 의 이벤트 핸들러는 여기 판정만 받아 쓴다.

/**
 * 보낼 글(#1047, iOS `HardwareKeys.outgoingText` 와 같은 규칙): 끝의 공백·줄바꿈만 걷는다 — 앞 들여쓰기·앞 줄바꿈·가운데 빈 줄은
 * 그대로. 걷고 나서 비면 null(보내지 않는다). 세 앱 공유 벡터 `tests/fixtures/outgoing-text-vectors.json`.
 * @param {string} draft
 * @returns {string|null}
 */
export function outgoingText(draft) {
  const text = String(draft ?? '').trimEnd();
  return text.trim().length === 0 ? null : text;
}

/**
 * 작성창(textarea) keydown 판정.
 * Enter=전송, Shift+Enter=줄바꿈. 한글 등 IME 조합을 확정하는 Enter는 무시한다
 * (조합 중 전송은 글자가 잘리는 오전송이 된다).
 * @returns {'send'|'newline'|null}
 */
export function composerKeyAction({ key, shiftKey, isComposing } = {}) {
  if (key !== 'Enter') return null;
  if (shiftKey) return 'newline';
  if (isComposing) return null;
  return 'send';
}

// Enter 활성화가 의미 있는 대화형 요소 — 이 위의 Enter는 뺏지 않는다.
/**
 * 대화목록 Page Up/Page Down 판정. 방 목록에서 포커스를 한 항목씩 옮긴다(roving focus).
 * 포커스된 항목이 없거나 범위를 벗났으면 Page Down은 첫 항목, Page Up은 마지막 항목에서 시작한다.
 * @param {{key?: string, count?: number, currentIndex?: number}} input
 * @returns {number|null} 옮길 항목 index — Page Up/Page Down 키가 아니거나 목록이 비었으면 null
 */
export function listPageMove({ key, count, currentIndex = -1 } = {}) {
  if (key !== 'PageDown' && key !== 'PageUp') return null;
  if (!Number.isInteger(count) || count <= 0) return null;
  const delta = key === 'PageDown' ? 1 : -1;
  const from = Number.isInteger(currentIndex) && currentIndex >= 0 && currentIndex < count ? currentIndex : -1;
  if (from === -1) return delta > 0 ? 0 : count - 1;
  return Math.min(count - 1, Math.max(0, from + delta));
}

/**
 * Page Up/Down으로 옮겨간 방 행이 목록 스크롤 영역 밖에 있을 때만 필요한 스크롤량(px)을 돌려준다.
 * 보이는 행이면 0 — 화면이 튀지 않게 건드리지 않는다. 아래로 벗어나면 양수(아래 가장자리에 맞춤),
 * 위로 벗어나면 음수(위 가장자리에 맞춤). 행이 영역보다 크면 위 가장자리를 우선한다.
 * 좌표는 getBoundingClientRect 기준(행·스크롤 컨테이너 모두 뷰포트 좌표)이라 같은 기준끼리 비교한다.
 * @param {{itemTop?: number, itemBottom?: number, viewTop?: number, viewBottom?: number}} rects
 * @returns {number} container.scrollTop에 더할 값 — 보였거나 좌표가 없으면 0
 */
export function listRevealDelta({ itemTop, itemBottom, viewTop, viewBottom } = {}) {
  if (![itemTop, itemBottom, viewTop, viewBottom].every(Number.isFinite)) return 0;
  if (itemTop < viewTop) return itemTop - viewTop;
  if (itemBottom > viewBottom) return Math.min(itemBottom - viewBottom, itemTop - viewTop);
  return 0;
}

// styles.css 와 같은 미디어 쿼리 — 900px 부터 목록|대화 2열(한데는 휴대폰 가로 분기가 없다).
const SPLIT_WIDE = '(min-width: 900px)';

/**
 * 목록|대화가 나란히 보이는 2분할인지. 휴대폰 세로(한 pane)에서는 Page Up/Down이
 * 방을 바로 열면 목록이 가려지므로 미리보기를 켜지 않는다.
 * @param {(query: string) => {matches?: boolean}|null|undefined} matchMedia
 */
export function isSplitLayout(matchMedia) {
  if (typeof matchMedia !== 'function') return false;
  return Boolean(matchMedia(SPLIT_WIDE)?.matches);
}

/**
 * Page Up/Page Down 전역 판정.
 * 2분할이면 방을 오른쪽에 바로 연다(방을 열면 항상 작성창에 커서 — main.js openRoom).
 * 단일 pane 목록에서는 포커스만 옮긴다(작성 중이면 가로채지 않는다).
 * 단일 pane 방 화면(휴대폰 세로)에서는 목록 순서대로 이전/다음 방으로 바로 넘어간다 —
 * 목록이 가려져 있어도 대화 상대를 바꿀 수 있게. 작성 중이어도 넘어간다(초안은 방별로 보존).
 * @returns {'preview'|'navigate'|'switch'|null}
 */
export function listPageNavAction({ key, split, view, composerFocused } = {}) {
  if (key !== 'PageDown' && key !== 'PageUp') return null;
  if (split && (view === 'list' || view === 'room')) return 'preview';
  if (!split && view === 'list' && !composerFocused) return 'navigate';
  if (!split && view === 'room') return 'switch';
  return null;
}

/** 대화 내용에서 ↑/↓ 한 번에 스크롤하는 거리(px). 브라우저 기본 한 줄 스크롤과 비슷하게. */
export const TIMELINE_ARROW_STEP_PX = 60;

/**
 * 대화 내용 읽기 판정.
 * 수정키 없는 End는 어디서나 Esc와 같다(오너 2026-11-17 — 예전 대화 내용 End 「맨 아래로」는 없앴다).
 * 수정키가 붙은 End(Shift+End 선택, Ctrl/⌘+End 글 끝으로)는 편집 동작이라 뺏지 않는다.
 * 작성창에서 Esc 또는 End = 대화 내용(타임라인)으로 포커스를 옮긴다 — 작성 중인 글은 그대로 두고 위 대화를 읽기 위해.
 * 대화 내용에 포커스가 있으면 ↑/↓ = 위/아래 스크롤. 돌아가기는 기존 Enter(작성창)·Home(목록).
 * 대화 내용에서 Esc·End = 캐럿 모드(#284, timeline-caret.js) — 캐럿을 두고 Shift+방향키로 글자를 선택한다.
 * 캐럿 모드에서는 Esc·End = 스크롤 모드로 복귀, Enter = 작성창, 나머지 키(방향키·Home·Page Up/Down
 * ·Shift 조합)는 모두 브라우저 기본(캐럿 이동·선택) — 호출부는 null이어도 다른 단축키로 넘기지 않는다.
 * IME 조합 중 Esc는 조합 취소라 뺏지 않는다(호출부가 isComposing을 거른다).
 * @param {{key?: string, inComposer?: boolean, onTimeline?: boolean, caretMode?: boolean, shiftKey?: boolean, ctrlKey?: boolean, altKey?: boolean, metaKey?: boolean}} input
 * @returns {'focus-timeline'|'scroll-up'|'scroll-down'|'enter-caret'|'exit-caret'|'focus-composer'|null}
 */
export function timelineKeyAction({
  key, inComposer = false, onTimeline = false, caretMode = false, shiftKey = false, ctrlKey = false, altKey = false, metaKey = false,
} = {}) {
  const modified = shiftKey || ctrlKey || altKey || metaKey;
  const escLike = key === 'Escape' || (key === 'End' && !modified);
  if (onTimeline && caretMode) {
    if (escLike) return 'exit-caret';
    if (key === 'Enter' && !modified) return 'focus-composer';
    return null;
  }
  if (escLike) {
    if (inComposer) return 'focus-timeline';
    return onTimeline ? 'enter-caret' : null;
  }
  if (!onTimeline) return null;
  if (key === 'ArrowUp') return 'scroll-up';
  if (key === 'ArrowDown') return 'scroll-down';
  return null;
}

// 작성창에서 IME 조합 중에도 받는 이동 키. 조합 중 keydown 은 key 가 실제 키 대신
// 'Process'(PC 크롬·윈도 IME) 나 'Unidentified'(안드로이드 크롬) 로 오기도 해서 물리 키(code)로 보완한다.
const COMPOSING_EXIT_KEYS = new Set(['End', 'Escape', 'Home']);
const PLACEHOLDER_KEYS = new Set(['Process', 'Unidentified', '']);

/**
 * 작성창에서 **IME 조합 중**에 눌린 키 판정(안드로이드 한데 웹, 2026-11-07 오너 「End·Esc 가 잘 안 된다」).
 * 안드로이드 키보드(Gboard·삼성)는 마지막 한글 음절뿐 아니라 영어 단어도 조합 상태로 붙잡아 두므로,
 * 글을 쓰다 바로 누른 End·Esc·Home 이 늘 조합 중(isComposing / keyCode 229)으로 와서 예전에는 모두 버려졌다.
 * End·Esc = 대화 내용으로, Home = 방 목록으로 — 조합 아닐 때(timelineKeyAction·viewKeyAction)와 같은 뜻.
 * 수정키 조합(Shift+End 선택 등)은 편집 동작이라 뺏지 않는다. 다른 키(글자·Enter 등)는 null — 조합을 건드리지 않는다.
 * 실제 이동은 호출부가 조합이 끝난 뒤(다음 태스크, 포커스를 빼서 조합 확정)에 한다.
 * @param {{key?: string, code?: string, shiftKey?: boolean, ctrlKey?: boolean, altKey?: boolean, metaKey?: boolean}} input
 * @returns {'focus-timeline'|'back'|null}
 */
export function composingComposerKeyAction({
  key, code, shiftKey = false, ctrlKey = false, altKey = false, metaKey = false,
} = {}) {
  if (shiftKey || ctrlKey || altKey || metaKey) return null;
  let name = null;
  if (COMPOSING_EXIT_KEYS.has(key)) name = key;
  else if (PLACEHOLDER_KEYS.has(key ?? '') && COMPOSING_EXIT_KEYS.has(code)) name = code;
  if (name === 'End' || name === 'Escape') return 'focus-timeline';
  if (name === 'Home') return 'back';
  return null;
}

const COMPOSING_PAGE_KEYS = new Set(['PageUp', 'PageDown']);

/**
 * 작성창 **IME 조합 중** Page Up/Down 판정 — composingComposerKeyAction 의 짝(#722 후속).
 * 조합 중 keydown 이 isComposing / keyCode 229 로 와서 onListNav 가드에 버려지던 방 넘기기를 살린다.
 * key 가 'Process'/'Unidentified' 면 물리 키(code)로 판정. 수정키 조합(Shift+Page Up 선택 등)은 편집 동작이라 null.
 * 방을 넘길지(preview/switch)는 호출부가 listPageNavAction 으로 정하고, 이동은 조합이 끝난 뒤(다음 태스크)에 한다.
 * @param {{key?: string, code?: string, shiftKey?: boolean, ctrlKey?: boolean, altKey?: boolean, metaKey?: boolean}} input
 * @returns {'PageUp'|'PageDown'|null}
 */
export function composingPageKey({
  key, code, shiftKey = false, ctrlKey = false, altKey = false, metaKey = false,
} = {}) {
  if (shiftKey || ctrlKey || altKey || metaKey) return null;
  if (COMPOSING_PAGE_KEYS.has(key)) return key;
  if (PLACEHOLDER_KEYS.has(key ?? '') && COMPOSING_PAGE_KEYS.has(code)) return code;
  return null;
}

const INTERACTIVE = new Set(['INPUT', 'TEXTAREA', 'BUTTON', 'A', 'SELECT', 'LABEL', 'SUMMARY']);

/**
 * 방 화면 전역 keydown 판정.
 * 대화형 요소 밖 Enter=작성창으로 커서 이동, Home=방 목록으로 뒤로가기.
 * @returns {'focus-composer'|'back'|null}
 */
export function viewKeyAction({ key, target } = {}) {
  if (key === 'Home') return 'back';
  if (key !== 'Enter') return null;
  const tag = target?.tagName ?? '';
  if (INTERACTIVE.has(tag) || target?.isContentEditable === true) return null;
  return 'focus-composer';
}
