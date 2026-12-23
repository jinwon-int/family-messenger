// 한데 웹의 그림: 선 아이콘 한 벌, 방 앞의 둘레 표지, 큰 둘레 그림. 앱도 같은 모양을 쓴다(tests/app-tokens.test.mjs 가 대조).
// 모두 createElementNS 로 만든다(innerHTML 없음). 글은 넣지 않는다(aria-hidden 장식).

export const VIEW_BOX = '0 0 24 24';
const SVG_NS = 'http://www.w3.org/2000/svg';

const circle = (cx, cy, r) => `M${cx - r} ${cy}a${r} ${r} 0 1 0 ${r * 2} 0a${r} ${r} 0 1 0 ${-r * 2} 0Z`;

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
 *   seats = 둘러앉은 이(나를 맨 앞에, strings.js ringSeats) · lit = 답변 필요이거나 다 말한 새 글이 있다(status-v1.js fireWait) → 가운데 불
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
