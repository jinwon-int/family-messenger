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

// ---- 둘레 표지(2026-12-22 「A 둘레」 · 2026-12-23 「불씨」, #1233) ----
// 방마다 앞에 붙는 표지다. 에이전트와 둘이 쓰는 방은 그 에이전트의 지금 상태를 모닥불로 보이고, 사람들이 있는 방은 둘러앉은 이를 점으로
// 찍고 가운데에 같은 그림을 작게 둔다. 색은 styles.css 의 `.ring …` 이 토큰으로 칠한다. 여기에는 모양만 있다.

/** 고리에 찍는 점의 최대 수. 더 많은 방의 정확한 수는 방 머리의 「멤버 N」이 말한다. */
export const RING_MAX = 5;
/** 큰 둘레 그림의 불(24 격자). */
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
 * 「불씨」 그림(44 격자): 답변 필요 = 물음표와 불씨 · 작업 중 = 속이 찬 불 · 다 말함(안 읽음) = 달아오른 숯과 연기 · 대기 중 = 속이 빈 불 ·
 * 다 말함(읽음) = 식어 가는 숯. 숯의 `mk-gap` 은 바탕색 선으로 겹치는 두 숯을 떼어 놓으므로 순서를 바꾸지 않는다. `mk-core` 는 낮불에서만 속을 비운다.
 */
const EMBER = {
  answer: [
    ['mk-ask', 'M14.6 14.8 c0.3 -4.3 3.5 -7.1 7.6 -7.1 4.3 0 7.5 2.8 7.5 6.6 0 5 -7.7 5.2 -7.7 10'],
    ['mk-seed', 'M22.22 27.41 C25.11 29.7 26.44 31.55 26.44 33.92 A4.44 4.44 0 0 1 17.56 33.92 c0 -1.48 0.67 -2.59 1.63 -3.55 0.3 0.67 0.74 1.04 1.33 1.18 C20.37 30 20.89 28.45 22.22 27.41 z'],
  ],
  work: [
    ['mk-flame', 'M22 5.51 c1.12 5.12 6.32 7.44 7.44 13.21 1.21 -0.93 1.86 -2.33 2.05 -4.28 2.42 2.79 3.72 6.04 3.72 9.67 C35.21 31.83 29.44 37.6 22 37.6 S8.79 31.83 8.79 24.2 c0 -3.72 1.4 -7.07 3.91 -9.77 0.19 1.95 0.84 3.44 2.05 4.37 C15.49 13.42 17.82 8.95 22 5.51 z'],
    ['mk-heart', 'M22.28 22.25 c3.26 2.7 5.12 5.02 5.12 7.91 a5.3 5.3 0 0 1 -10.7 0 c0 -1.86 0.74 -3.26 1.95 -4.56 0.47 1.02 1.02 1.58 1.86 1.77 -0.19 -1.95 0.37 -3.72 1.77 -5.12 z'],
  ],
  unread: [
    ['mk-smoke', 'M22 23 c-5.1 -3.06 -5.1 -5.78 0 -8.5 s5.1 -5.61 0 -8.5'],
    ['mk-hot', 'M11.8 28.4 L32.2 35.6'],
    ['mk-gap', 'M11.8 35.6 L32.2 28.4'],
    ['mk-hot', 'M11.8 35.6 L32.2 28.4'],
  ],
  wait: [
    ['mk-hollow', 'M22 7.07 c1.01 4.62 5.71 6.72 6.72 11.93 1.09 -0.84 1.68 -2.1 1.85 -3.86 2.18 2.52 3.36 5.46 3.36 8.74 C33.93 30.84 28.72 36.05 22 36.05 S10.07 30.84 10.07 23.95 c0 -3.36 1.26 -6.38 3.53 -8.82 0.17 1.76 0.76 3.11 1.85 3.95 C16.12 14.21 18.22 10.18 22 7.07 z'],
  ],
  read: [
    ['mk-cool', 'M12 22.3 L32 29.7'],
    ['mk-core', 'M12 22.3 L32 29.7'],
    ['mk-gap', 'M12 29.7 L32 22.3'],
    ['mk-cool', 'M12 29.7 L32 22.3'],
    ['mk-core', 'M12 29.7 L32 22.3'],
  ],
};
/** 사람들이 있는 방의 가운데에 두는 작은 그림. 답변 필요는 큰 그림을 쓰고, 읽은 방은 점만 둔다. */
const EMBER_SMALL = {
  work: [
    ['mk-flame', 'M22 15.08 c0.48 2.2 2.72 3.2 3.2 5.68 0.52 -0.4 0.8 -1 0.88 -1.84 1.04 1.2 1.6 2.6 1.6 4.16 C27.68 26.4 25.2 28.88 22 28.88 S16.32 26.4 16.32 23.12 c0 -1.6 0.6 -3.04 1.68 -4.2 0.08 0.84 0.36 1.48 0.88 1.88 C19.2 18.48 20.2 16.56 22 15.08 z'],
  ],
  unread: [
    ['mk-smoke', 'M22 22 c-2.64 -1.58 -2.64 -2.99 0 -4.4 s2.64 -2.9 0 -4.4'],
    ['mk-hot', 'M17.6 25.2 L26.4 27.8'],
    ['mk-gap', 'M17.6 27.8 L26.4 25.2'],
    ['mk-hot', 'M17.6 27.8 L26.4 25.2'],
  ],
  wait: [
    ['mk-hollow', 'M22 15.77 c0.43 1.98 2.45 2.88 2.88 5.11 0.47 -0.36 0.72 -0.9 0.79 -1.66 0.94 1.08 1.44 2.34 1.44 3.74 C27.11 25.96 24.88 28.19 22 28.19 S16.89 25.96 16.89 23.01 c0 -1.44 0.54 -2.74 1.51 -3.78 0.07 0.76 0.32 1.33 0.79 1.69 C19.48 18.83 20.38 17.1 22 15.77 z'],
  ],
};
/** 표지에 그리는 상태 — 앞서는 순서대로. */
export const RING_MARKS = Object.keys(EMBER);

/**
 * 방 앞의 둘레 표지 <svg>(44 격자, 목록에서 42). 장식이라 화면 읽기에는 숨긴다 — 이름과 상태가 곁에 글자로 있다.
 * @param {{seats?: ('p'|'a')[], mark?: 'answer'|'work'|'unread'|'wait'|'read'|null, state?: 'joined'|'pending'|'out', kind?: 'person'|'agent'|'service', size?: number, doc?: Document}} options
 *   seats = 둘러앉은 이(나를 맨 앞에, strings.js ringSeats) · mark = 지금 상태. 상태를 보이지 않는 곳(순서 바꾸기 · 방 고르기)은 비운다 → 읽은 모습
 *   state = pending(초대 대기: 점선 고리, 점 없음) · out(멈춘 방 · 닫힌 방: 속이 빈 점, 그림 없음)
 *   kind = service(알림만 오는 방: 둥근 네모에 종. 새 글이나 답할 것이 있으면 종이 불색이다)
 */
export function ringMark({ seats = ['p'], mark = null, state = 'joined', kind = 'person', size = 42, doc = globalThis.document } = {}) {
  const attrs = { width: size, height: size, viewBox: '0 0 44 44', 'aria-hidden': 'true', focusable: 'false', 'data-kind': kind, 'data-state': state };
  if (kind === 'service') {
    const lit = state === 'joined' && (mark === 'unread' || mark === 'answer');
    return shape(doc, 'svg', { ...attrs, class: 'ring' },   // 둥근 네모 바탕은 styles.css 가 svg 상자에 칠한다
      shape(doc, 'g', { class: `ring-bell${lit ? ' lit' : ''}`, transform: 'translate(11 11) scale(.917)' }, LINE_BELL.map((d) => shape(doc, 'path', { d }))));
  }
  const name = state === 'joined' ? mark ?? 'read' : null;
  const full = name === 'answer' || (name !== null && kind === 'agent');
  const paths = full ? EMBER[name] : EMBER_SMALL[name];
  const drawing = paths ? shape(doc, 'g', { class: `mark mark-${name}${full ? '' : ' mark-small'}` }, paths.map(([cls, d]) => shape(doc, 'path', { class: cls, d }))) : null;
  const shown = full || state === 'pending' ? [] : seats.slice(0, RING_MAX);
  const points = ringPoints(shown.length);
  return shape(doc, 'svg', { ...attrs, class: 'ring', 'data-mark': name, 'data-seats': shown.join('') || null },
    shape(doc, 'circle', { class: `ring-bg${name === 'answer' ? ' ring-turn' : ''}`, cx: 22, cy: 22, r: 21 }),
    full ? null : shape(doc, 'circle', { class: 'ring-line', cx: 22, cy: 22, r: 14 }),
    shown.map((seat, i) => ringSeat(doc, seat, points[i], { r: 5.4, side: 8.4 })),
    drawing);
}

/**
 * 표지가 바뀐 그때 한 번만 움직인다(styles.css `.ring[data-from]`). 물러나는 그림을 잠깐 겹쳐 두었다가 끝나면 치운다.
 * 보이지 않는 줄, 순서 바꾸기를 여닫을 때(크기가 다르다), 낮불, 「움직임 줄이기」에서는 바로 바뀐다.
 * @param {SVGElement|null|undefined} old 바뀌기 전의 표지
 * @param {SVGElement|null|undefined} fresh 화면에 막 들어간 표지
 */
export function playMarkChange(old, fresh) {
  const from = old?.getAttribute('data-mark'), to = fresh?.getAttribute('data-mark');
  if (!from || !to || from === to || old.getAttribute('width') !== fresh.getAttribute('width') || typeof fresh.getAnimations !== 'function') return;
  const doc = fresh.ownerDocument, view = doc.defaultView;
  if (doc.documentElement.dataset.theme === 'day' || view.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  const box = fresh.getBoundingClientRect();
  if (box.height === 0 || box.bottom <= 0 || box.top >= view.innerHeight) return;
  const leaving = shape(doc, 'g', { class: `mark-leaving leaving-${from}` });
  if (to === 'answer') {   // 새 원이 가운데에서 차며 덮는다
    leaving.append(...[...old.childNodes].filter((node) => !node.classList.contains('mark-leaving')).map((node) => node.cloneNode(true)));
    fresh.prepend(leaving);
  } else if (from === 'answer') {   // 채운 색이 가운데로 줄며 새 그림이 드러난다
    leaving.append(shape(doc, 'circle', { class: 'ring-bg ring-turn', cx: 22, cy: 22, r: 21 }));
    fresh.append(leaving);
  } else {
    const flames = ['work', 'wait'];
    const drawing = flames.includes(from) && flames.includes(to) ? null : old.querySelector(':scope > .mark');   // 불에서 불로는 새 불만 선다
    if (drawing) { leaving.append(drawing.cloneNode(true)); fresh.querySelector('.ring-bg').after(leaving); }
  }
  fresh.setAttribute('data-from', from);
  Promise.allSettled(fresh.getAnimations({ subtree: true }).map((motion) => motion.finished)).then(() => { leaving.remove(); fresh.removeAttribute('data-from'); });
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
