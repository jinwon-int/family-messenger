// #640: 낮불 대화 목록에서 열린 방과 키보드 위치(PageUp/PageDown · Tab)가 눈에 띄는가의 회귀 검사.
// 「A 둘레」(2026-12-22, #1174)부터 줄에는 테두리가 없다 — 선이 있는 줄은 열린 방과 키보드 위치뿐이다.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
// 오너 2026-11-01 "더 얇게, 테두리만 구분이 가면 돼": 막대 없이 안쪽 선 하나(전에는 테두리 1.5 + 링 1, 지금은 테두리 없는 줄에 2).
const RING = 'box-shadow: inset 0 0 0 2px var(--sel-line);';
// 오너 2026-11-22 "어떤 방을 선택하고 있는지 잘 안 보여"(고7): 키보드 위치는 더 굵게(4.5px, 그때와 같은 굵기). 막대는 여전히 없음.
const KEY_RING = 'outline-width: 4.5px; outline-offset: -4.5px;';

/** 줄 첫머리부터 선택자 목록 전체가 `selector` 인 규칙의 본문(첫 일치). 없으면 null.
 *  (선택자 목록의 꼬리만 같은 규칙 — `a, b {` 의 `b {` — 을 잘못 집지 않게 줄 시작에 고정한다.) */
function ruleBody(selector) {
  const escaped = selector.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const match = new RegExp(`^[ \\t]*${escaped} \\{([^}]*)\\}`, 'm').exec(css);
  return match ? match[1].trim() : null;
}

// 「시스템 따라가기」는 theme.js 가 night / sun 으로 풀어 data-theme 에 쓰므로(토큰 세 층, 2026-12-16) auto 전용 규칙은 없다 — 낮불만 본다.
for (const theme of ['day']) {
  test(`${theme}: 열린 방 = 안쪽 선 2px, 왼쪽 막대 없음`, () => {
    assert.equal(ruleBody(`html[data-theme="${theme}"] .room-item[aria-current="true"], html[data-theme="${theme}"] .turn-room`), RING);
    assert.doesNotMatch(css, /inset [1-9]\d*(?:\.\d+)?px 0 0/, '왼쪽 막대는 쓰지 않는다');
  });

  test(`${theme}: 키보드 위치 = 안쪽 4.5px 선 — 열린 방보다 굵고, 면 · 막대 · 이중선이 없다`, () => {
    const body = ruleBody(`html[data-theme="${theme}"] .room-item:focus-visible`);
    assert.equal(body, KEY_RING);
    assert.ok(!/background|box-shadow/.test(body), '키보드 위치는 면을 쓰지 않는다 — 열린 방(면)과 구분');
    // 같은 줄이 열린 방이면서 키보드 위치일 때: 바깥에서 같은 자리를 덮으므로 굵은 선 하나로 보인다.
    assert.ok(Number(/outline-width: ([\d.]+)px/.exec(body)[1]) > Number(/0 0 0 ([\d.]+)px/.exec(RING)[1]));
    assert.equal(/outline-width: ([\d.]+)px/.exec(body)[1], /outline-offset: -([\d.]+)px/.exec(body)[1], '선 전체가 줄 안쪽에 있다');
  });
}

test('auto 전용 규칙 · 라이트 미디어 쿼리는 없다 — 볕은 밤 규칙을 그대로 쓴다', () => {
  assert.ok(!css.includes('data-theme="auto"'));
  assert.ok(!css.includes('prefers-color-scheme'));
});

test('기본 규칙(밤 · 볕 · office): 열린 방 = 면(--sel)과 안쪽 선 1px(--sel-line — 밤 · 볕은 투명), 키보드 위치는 전역 3px 선을 줄 안쪽으로', () => {
  assert.equal(ruleBody('.room-item[aria-current="true"]'), 'background: var(--sel);');
  assert.equal(ruleBody('.room-item[aria-current="true"], .turn-room'), 'box-shadow: inset 0 0 0 1px var(--sel-line);');
  assert.match(css, /^:focus-visible \{ outline: 3px solid var\(--focus\); outline-offset: 2px; \}/m);
  assert.equal(ruleBody('.room-item:focus-visible'), 'outline-offset: -3px;', '줄이 화면 끝까지 닿아 바깥 선은 잘린다');
  const { role } = JSON.parse(readFileSync(new URL('../../../../../docs/design/hande-tokens.json', import.meta.url), 'utf8'));
  for (const theme of ['night', 'sun']) assert.equal(role.color['sel-line'][theme], 'transparent', theme);
  assert.equal(role.color['sel-line'].day, role.color.text.day, '낮불은 먹');
});
