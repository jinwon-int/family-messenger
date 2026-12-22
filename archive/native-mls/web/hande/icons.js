// 한데 고유 UI 아이콘 세트(디자인 2차-B §B2) — docs/design/icons/ui/*.svg 의 경로를 그대로 모듈에 심었다(네트워크 fetch 없음, CSP 인라인 스크립트 없음).
// 24 뷰박스 · 선 1.6 currentColor · 둥근 끝. 역할색 채움(data-role="ember|ember-deep|person|agent|ink")은 styles.css 가 테마 토큰으로 칠하고,
// 꺼진 불꽃 갈래(data-role="unlit")는 선만(밤 35% / 낮불 먹 선 100%). 낮불 `seat` 의 에이전트 점은 ◆(.seat-diamond) 로 바뀐다(.seat-circle 숨김).
// 순수 모듈: iconSpec()/iconMarkup() 은 DOM 없이 쓰고(테스트), icon() 만 document 로 요소를 만든다. 글은 넣지 않는다(aria-hidden 장식).

export const STROKE_WIDTH = '1.6';
export const VIEW_BOX = '0 0 24 24';

/** 불꽃 3갈래(왼쪽 · 가운데 · 오른쪽). 켜진 갈래 수 = 단계(1 = 가운데, 2 = 가운데+왼쪽, 3 = 모두). */
const FLAME_LEFT = 'M5.5 20.5c-1.7 0-2.7-1.2-2.7-2.8 0-1.9 1.6-3 2.7-5.2 1.1 2.2 2.7 3.3 2.7 5.2 0 1.6-1 2.8-2.7 2.8Z';
const FLAME_CENTER = 'M12 20.5c-2.1 0-3.4-1.6-3.4-3.7 0-2.9 2.2-4.8 3.4-8.8 1.2 4 3.4 5.9 3.4 8.8 0 2.1-1.3 3.7-3.4 3.7Z';
const FLAME_RIGHT = 'M18.5 20.5c-1.7 0-2.7-1.2-2.7-2.8 0-1.9 1.6-3 2.7-5.2 1.1 2.2 2.7 3.3 2.7 5.2 0 1.6-1 2.8-2.7 2.8Z';

const circle = (cx, cy, r) => `M${cx - r} ${cy}a${r} ${r} 0 1 0 ${r * 2} 0a${r} ${r} 0 1 0 ${-r * 2} 0Z`;
const diamond = (cx, cy, r) => `M${cx} ${cy - r}l${r} ${r}-${r} ${r}-${r}-${r}Z`;

const lit = (d, role) => ({ d, role, fill: true });
const unlit = (d) => ({ d, role: 'unlit' });
const stroke = (d) => ({ d });

/** 불 세기 1~3 → 갈래 셋(왼쪽 ember-deep · 가운데 ember · 오른쪽 ember-deep, 꺼진 갈래는 unlit). */
function flamePaths(level) {
  const n = Math.min(3, Math.max(1, Number(level) || 1));
  return [
    n >= 2 ? lit(FLAME_LEFT, 'ember-deep') : unlit(FLAME_LEFT),
    lit(FLAME_CENTER, 'ember'),
    n >= 3 ? lit(FLAME_RIGHT, 'ember-deep') : unlit(FLAME_RIGHT),
  ];
}

const DEVICE_PHONE = 'M8 3h8a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2Z';

/** id → 경로 목록. {d, role?, fill?, cls?} — fill 이면 fill=currentColor stroke=none(역할색 채움), 아니면 선. */
const ICONS = {
  'flame-1': () => flamePaths(1),
  'flame-2': () => flamePaths(2),
  'flame-3': () => flamePaths(3),
  'embers-out': () => [
    stroke('M3.5 19.5L20.5 14.5'),
    stroke('M3.5 14.5L20.5 19.5'),
    stroke(circle(3.5, 19.5, 1.4)),
    stroke(circle(20.5, 14.5, 1.4)),
    stroke('M12 11.5c-1.4-1.4 1.4-2.8 0-4.2'),
    stroke('M15 10c-.9-.9.9-1.8 0-2.7'),
  ],
  keeper: () => [
    stroke(circle(10, 8, 3.2)),
    stroke('M4 20.5c0-3.7 2.7-6.2 6-6.2s6 2.5 6 6.2'),
    lit('M18.5 3.5l2 2-2 2-2-2Z', 'agent'),
  ],
  'fingerprint-rows': () => [
    stroke('M5 3.5h14a1.5 1.5 0 0 1 1.5 1.5v14a1.5 1.5 0 0 1-1.5 1.5H5A1.5 1.5 0 0 1 3.5 19V5A1.5 1.5 0 0 1 5 3.5Z'),
    stroke('M7 7.5h4M13 7.5h4M7 10.5h4M13 10.5h4M7 13.5h4M13 13.5h4M7 16.5h4M13 16.5h4'),
  ],
  'device-iphone': () => [stroke(DEVICE_PHONE), stroke('M10.5 5.5h3')],
  'device-android': () => [stroke(DEVICE_PHONE), stroke('M10 18.5h4'), lit(circle(12, 6, 0.9), 'ink')],
  'device-pc': () => [
    stroke('M5 4.5h14a1.5 1.5 0 0 1 1.5 1.5v8.5a1.5 1.5 0 0 1-1.5 1.5H5a1.5 1.5 0 0 1-1.5-1.5V6A1.5 1.5 0 0 1 5 4.5Z'),
    stroke('M12 16v3.5M8.5 19.5h7'),
  ],
  'device-web': () => [
    stroke('M5 4.5h14a1.5 1.5 0 0 1 1.5 1.5v12a1.5 1.5 0 0 1-1.5 1.5H5A1.5 1.5 0 0 1 3.5 18V6A1.5 1.5 0 0 1 5 4.5Z'),
    stroke('M3.5 8.5h17'),
    stroke('M6.5 6.5h.01M9 6.5h.01'),
  ],
  // 자리: 작은 불 + 둘러앉은 점 5(사람 ● · 에이전트 ● / 낮불 ◆). 에이전트 점은 원·마름모를 둘 다 두고 CSS 가 테마별로 하나만 보인다.
  seat: () => [
    stroke('M12 14.5c-1.3 0-2.1-.9-2.1-2.1 0-1.5 1.3-2.5 2.1-4.6.8 2.1 2.1 3.1 2.1 4.6 0 1.2-.8 2.1-2.1 2.1Z'),
    lit(circle(4, 13.5, 1.4), 'person'),
    { ...lit(circle(6.6, 18.5, 1.4), 'agent'), cls: 'seat-circle' },
    { ...lit(diamond(6.6, 18.5, 1.7), 'agent'), cls: 'seat-diamond' },
    lit(circle(12, 20.5, 1.4), 'person'),
    { ...lit(circle(17.4, 18.5, 1.4), 'agent'), cls: 'seat-circle' },
    { ...lit(diamond(17.4, 18.5, 1.7), 'agent'), cls: 'seat-diamond' },
    lit(circle(20, 13.5, 1.4), 'person'),
  ],
  'invite-bell': () => [stroke('M6 10a6 6 0 0 1 12 0v4l1.5 2.5h-15L6 14Z'), stroke('M10 19.5a2 2 0 0 0 4 0')],
  reorder: () => [stroke('M4 7h10M4 12h10M4 17h10'), stroke('M19 5v14'), stroke('M17 7l2-2 2 2M17 17l2 2 2-2')],
  cover: () => [
    stroke('M4 16a8 8 0 0 1 16 0Z'),
    stroke('M3 19h18'),
    stroke('M12 8V6.5'),
    stroke('M12 14c-.8 0-1.3-.5-1.3-1.2 0-.9.8-1.5 1.3-2.8.5 1.3 1.3 1.9 1.3 2.8 0 .7-.5 1.2-1.3 1.2Z'),
  ],
};

export const ICON_IDS = Object.freeze(Object.keys(ICONS));

/** 'flame' + level → 'flame-N'. 그 밖은 그대로. */
export function resolveIconId(id, level) {
  if (id === 'flame') return `flame-${Math.min(3, Math.max(1, Number(level) || 1))}`;
  return id;
}

/**
 * 아이콘 명세(DOM 없음): {id, size, paths:[{d, role?, fill?, cls?}]}. 모르는 id 는 던진다(오타가 조용히 빈 자리가 되지 않게).
 * @param {string} id ICON_IDS 중 하나, 또는 'flame'(+ level)
 * @param {{size?: number, level?: number}} [options]
 */
export function iconSpec(id, { size = 24, level = 1 } = {}) {
  const key = resolveIconId(id, level);
  const build = ICONS[key];
  if (!build) throw new Error(`unknown icon: ${id}`);
  return { id: key, size: Number(size) || 24, paths: build() };
}

const pathAttrs = (p) => ({
  d: p.d,
  ...(p.role ? { 'data-role': p.role } : {}),
  ...(p.fill ? { fill: 'currentColor', stroke: 'none' } : {}),
  ...(p.role === 'unlit' ? { 'stroke-opacity': '.35' } : {}),
  ...(p.cls ? { class: p.cls } : {}),
});

const svgAttrs = (spec) => ({
  class: `ic ic-${spec.id}`,
  width: String(spec.size),
  height: String(spec.size),
  viewBox: VIEW_BOX,
  fill: 'none',
  stroke: 'currentColor',
  'stroke-width': STROKE_WIDTH,
  'stroke-linecap': 'round',
  'stroke-linejoin': 'round',
  'aria-hidden': 'true',
  focusable: 'false',
});

const escapeAttr = (value) => String(value).replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;');
const attrString = (attrs) => Object.entries(attrs).map(([k, v]) => ` ${k}="${escapeAttr(v)}"`).join('');

/** 인라인 <svg> 문자열(테스트·정적 문서용). 앱은 icon() 으로 요소를 만든다 — innerHTML 을 쓰지 않는다. */
export function iconMarkup(id, options) {
  const spec = iconSpec(id, options);
  return `<svg${attrString(svgAttrs(spec))}>${spec.paths.map((p) => `<path${attrString(pathAttrs(p))}/>`).join('')}</svg>`;
}

const SVG_NS = 'http://www.w3.org/2000/svg';

/**
 * 인라인 <svg> 요소. 장식(aria-hidden) — 뜻은 곁의 글이나 버튼의 aria-label 이 맡는다.
 * @param {string} id
 * @param {{size?: number, level?: number, doc?: Document}} [options]
 */
export function icon(id, { doc = globalThis.document, ...options } = {}) {
  const spec = iconSpec(id, options);
  const svg = doc.createElementNS(SVG_NS, 'svg');
  for (const [k, v] of Object.entries(svgAttrs(spec))) svg.setAttribute(k, v);
  for (const p of spec.paths) {
    const path = doc.createElementNS(SVG_NS, 'path');
    for (const [k, v] of Object.entries(pathAttrs(p))) path.setAttribute(k, v);
    svg.append(path);
  }
  return svg;
}

// ---- 「A 둘레」 선 아이콘 한 벌(2026-12-22) ----
// 단추와 줄에 쓰던 이모지 · 기호 글자(🔕 🗂 ⚙ ✕ ▲ ▼) 대신 그린다. 24 격자 · 선만 · currentColor.
// 굵기는 styles.css 의 `.ln`(--icon-w: 1.75, 낮불 2)이 정하고, 방향을 가리키는 것(꺾쇠 · 손잡이)은 늘 2 다(`.ln-strong`).

const LINE_ICONS = {
  order: { d: ['M4 7h9M4 12h6M4 17h9', 'M18 5v14M15 8l3-3 3 3M15 16l3 3 3-3'] },
  bell: { d: ['M6 16v-5a6 6 0 0 1 12 0v5l1.5 2h-15z', 'M10 21h4'] },
  'bell-off': { d: ['M8.5 6.1A6 6 0 0 1 18 11v4M6 11v5l-1.5 2H16M10 21h4M4 4l16 16'] },
  files: { d: ['M4 6.5a1.5 1.5 0 0 1 1.5-1.5H10l2 2.5h6.5A1.5 1.5 0 0 1 20 9v8.5a1.5 1.5 0 0 1-1.5 1.5h-13A1.5 1.5 0 0 1 4 17.5z'] },
  menu: { d: ['M4 7h9M17 7h3M4 17h3M11 17h9', circle(15, 7, 2), circle(9, 17, 2)] },
  close: { d: ['M6 6l12 12M18 6L6 18'] },
  alert: { d: [circle(12, 12, 8.5), 'M12 7.5v5.5M12 16.2v.1'], strong: true },
  next: { d: ['M9 5l7 7-7 7'], strong: true },
  up: { d: ['M6 15l6-6 6 6'], strong: true },
  down: { d: ['M6 9l6 6 6-6'], strong: true },
  grip: { d: ['M5 9h14M5 15h14'], strong: true },
  // 방 화면(1ㄹ): 머리와 입력줄, 파일 칸, 말풍선 속 단추.
  back: { d: ['M15 5l-7 7 7 7'] },
  more: { d: [circle(5, 12, 1.2), circle(12, 12, 1.2), circle(19, 12, 1.2)] },
  members: { d: [circle(9, 8.5, 3.2), 'M3 19c.6-3.2 3-5 6-5s5.4 1.8 6 5M16 5.6a3 3 0 0 1 0 5.8M18 14.4c1.7.8 2.7 2.4 3 4.6'] },
  attach: { d: ['M19 11.5l-7.2 7.2a4.5 4.5 0 0 1-6.4-6.4l7.7-7.7a3 3 0 0 1 4.3 4.3l-7.6 7.6a1.5 1.5 0 0 1-2.2-2.1l6.7-6.7'] },
  send: { d: ['M12 19V5M6 11l6-6 6 6'] },
  photo: { d: ['M6 5h12a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2z', 'M4.5 16.5l4.5-4.5 3.5 3.5 2.5-2.5 4.5 4', circle(15.5, 9.5, 1.3)] },
  doc: { d: ['M6 3.5h8l4 4V20.5H6z', 'M9 11h6M9 14.5h6'] },
  download: { d: ['M12 4v11M7.5 11l4.5 4.5L16.5 11M5 19.5h14'] },
  book: { d: ['M5 5a2 2 0 0 1 2-2h12v15H7a2 2 0 0 0-2 2z', 'M5 20a2 2 0 0 0 2 1.5h12V18'] },
  copy: { d: ['M10 8h7a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-7a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2z', 'M16 8V6a2 2 0 0 0-2-2H7a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h1'] },
  share: { d: ['M12 15V4M8 7.5L12 4l4 3.5M5 13v5a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-5'] },
  link: { d: ['M10 14a4 4 0 0 0 5.7 0l3-3A4 4 0 0 0 13 5.3l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1'] },
  // 메뉴(1ㅂ): 참여 요청 · 새 대화방 · 지금 동기화. 설정은 menu 를 쓴다.
  join: { d: ['M13 4h5a1.5 1.5 0 0 1 1.5 1.5v13A1.5 1.5 0 0 1 18 20h-5', 'M4 12h10M10.5 8l4 4-4 4'] },
  plus: { d: ['M12 5v14M5 12h14'] },
  sync: { d: ['M19 11a7 7 0 0 0-12.5-3.5L4.5 10M5 13a7 7 0 0 0 12.5 3.5L19.5 14', 'M4.5 5.5V10H9M19.5 18.5V14H15'] },
};

export const LINE_ICON_IDS = Object.freeze(Object.keys(LINE_ICONS));

/** 선 아이콘 명세(DOM 없음). 모르는 id 는 던진다(오타가 빈 단추로 조용히 지나가지 않게). */
export function lineIconSpec(id, { size = 20 } = {}) {
  const found = Object.hasOwn(LINE_ICONS, id) ? LINE_ICONS[id] : null;
  if (!found) throw new Error(`unknown line icon: ${id}`);
  return { id, size: Number(size) || 20, strong: Boolean(found.strong), paths: found.d };
}

function shape(doc, tag, attrs, ...children) {
  const node = doc.createElementNS(SVG_NS, tag);
  for (const [k, v] of Object.entries(attrs)) if (v != null) node.setAttribute(k, String(v));
  for (const child of children.flat(Infinity)) if (child) node.append(child);
  return node;
}

/** 선 아이콘 <svg>. 장식(aria-hidden) — 뜻은 단추의 aria-label 이나 곁의 글이 맡는다. */
export function lineIcon(id, { doc = globalThis.document, ...options } = {}) {
  const spec = lineIconSpec(id, options);
  return shape(doc, 'svg', { class: `ln ln-${spec.id}${spec.strong ? ' ln-strong' : ''}`, width: spec.size, height: spec.size, viewBox: VIEW_BOX, 'aria-hidden': 'true', focusable: 'false' },
    spec.paths.map((d) => shape(doc, 'path', { d })));
}

// ---- 둘레 표지(2026-12-22 「A 둘레」) ----
// 방마다 앞에 붙는 표지다. 불을 둘러앉은 모양으로 「누가 있는 방인가」를 보인다. 첫 글자를 딴 표지와 불꽃 원을 대신한다.
// 색은 styles.css 의 `.ring …` 이 토큰(--ring-bg · --ring-line · --person · --agent · --flame)으로 칠한다. 여기에는 모양만 있다.

/** 고리에 찍는 점의 최대 수. 더 많은 방의 정확한 수는 방 머리의 「멤버 N」이 말한다. */
export const RING_MAX = 5;
/** 가운데 불(24 격자). 둘레 표지와 큰 둘레 그림이 같이 쓴다. */
const RING_FIRE = 'M12 2.5c4.3 4 6.6 7.2 6.6 11a6.6 6.6 0 0 1-13.2 0c0-2.4 1.1-4.2 2.6-5.8.5 1.3 1.2 2 2.1 2.3-.4-2.9.2-5.4 1.9-7.5z';
const LINE_BELL = LINE_ICONS.bell.d;

const round2 = (n) => Math.round(n * 100) / 100;

/** 둘레에 n 명이 같은 간격으로 앉는 자리. 첫 자리(나)는 늘 맨 아래고, 거기서 왼쪽 · 위 · 오른쪽으로 돈다. */
export function ringPoints(count, { center = 22, radius = 14 } = {}) {
  return Array.from({ length: count }, (_, i) => {
    const angle = Math.PI / 2 + (i * 2 * Math.PI) / count;
    return { x: round2(center + radius * Math.cos(angle)), y: round2(center + radius * Math.sin(angle)) };
  });
}

/** 점 하나: 사람 ●, 에이전트는 ●(밤 · 볕)와 ◆(낮불 · office)를 둘 다 두고 styles.css 가 테마마다 하나만 보인다. */
function ringSeat(doc, kind, { x, y }, { r, side }) {
  if (kind !== 'a') return shape(doc, 'circle', { class: 'ring-seat person', cx: x, cy: y, r });
  const half = side / 2;
  return [
    shape(doc, 'circle', { class: 'ring-seat agent seat-circle', cx: x, cy: y, r }),
    shape(doc, 'rect', { class: 'ring-seat agent seat-diamond', x: round2(x - half), y: round2(y - half), width: side, height: side, transform: `rotate(45 ${x} ${y})` }),
  ];
}

const ringFire = (doc, transform) => shape(doc, 'path', { class: 'ring-fire', d: RING_FIRE, transform });

/**
 * 방 앞의 둘레 표지 <svg>(44 격자, 목록에서 42). 장식이라 화면 읽기에는 숨긴다 — 이름과 상태가 곁에 글자로 있다.
 * @param {{seats?: ('p'|'a')[], lit?: boolean, state?: 'joined'|'pending'|'out', kind?: 'person'|'agent'|'service', size?: number, doc?: Document}} options
 *   seats = 둘러앉은 이(나를 맨 앞에, strings.js ringSeats) · lit = 볼 것이 있다(답변 필요 · 새 글) → 가운데 불
 *   state = pending(초대 대기: 점선 고리, 점 없음) · out(멈춘 방 · 닫힌 방: 속이 빈 점, 불 없음)
 *   kind = service(알림만 오는 방: 둥근 네모에 종)
 */
export function ringMark({ seats = ['p'], lit = false, state = 'joined', kind = 'person', size = 42, doc = globalThis.document } = {}) {
  const attrs = { width: size, height: size, viewBox: '0 0 44 44', 'aria-hidden': 'true', focusable: 'false', 'data-kind': kind, 'data-state': state };
  if (kind === 'service') {
    return shape(doc, 'svg', { ...attrs, class: 'ring' },   // 둥근 네모 바탕은 styles.css 가 svg 상자에 칠한다
      shape(doc, 'g', { class: 'ring-bell', transform: 'translate(11 11) scale(.917)' }, LINE_BELL.map((d) => shape(doc, 'path', { d }))));
  }
  const shown = state === 'pending' ? [] : seats.slice(0, RING_MAX);
  const points = ringPoints(shown.length);
  const fire = lit && state === 'joined';
  return shape(doc, 'svg', { ...attrs, class: 'ring', 'data-lit': fire ? 'true' : null, 'data-seats': shown.join('') || null },
    shape(doc, 'circle', { class: 'ring-bg', cx: 22, cy: 22, r: 21 }),
    shape(doc, 'circle', { class: 'ring-line', cx: 22, cy: 22, r: 14 }),
    fire ? ringFire(doc, 'translate(14.2 13.4) scale(.65)') : null,
    shown.map((seat, i) => ringSeat(doc, seat, points[i], { r: 5.4, side: 8.4 })));
}

/**
 * 큰 둘레 그림 <svg>(220 격자): 방을 고르지 않은 PC 화면(여섯 자리 + 불)과 빈 목록(점선 고리 + 내 점 하나).
 * @param {{seats?: ('p'|'a')[], lit?: boolean, dashed?: boolean, size?: number, doc?: Document}} options
 */
export function bigRing({ seats = ['p', 'a', 'p', 'a', 'p', 'p'], lit = true, dashed = false, size = 220, doc = globalThis.document } = {}) {
  const points = ringPoints(seats.length, { center: 110, radius: 78 });
  const trim = size < 220 ? 10 : 0;   // 작은 그림은 둘레 여백 10 을 잘라 고리를 그만큼 크게 보인다
  return shape(doc, 'svg', { class: `ring ring-big${dashed ? ' dashed' : ''}`, width: size, height: size, viewBox: `${trim} ${trim} ${220 - 2 * trim} ${220 - 2 * trim}`, 'aria-hidden': 'true', focusable: 'false' },
    shape(doc, 'circle', { class: 'ring-line', cx: 110, cy: 110, r: 78 }),
    lit ? ringFire(doc, 'translate(74 70) scale(3)') : null,
    seats.map((seat, i) => ringSeat(doc, seat, points[i], { r: 11, side: 18 })));
}
