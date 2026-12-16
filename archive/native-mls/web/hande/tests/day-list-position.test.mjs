// #640: 낮불 대화 목록에서 PageUp/PageDown 위치(열린 방·키 포커스)가 먹 테두리에 묻히지 않게 하는 규칙의 회귀 검사.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
// 오너 2026-11-01 "더 얇게, 테두리만 구분이 가면 돼": 막대 없이 안쪽 링 1px 로 테두리만 2.5px(다른 행 1.5).
const RING = 'box-shadow: inset 0 0 0 1px var(--room-current-line);';
// 오너 2026-11-22 "어떤 방을 선택하고 있는지 잘 안 보여"(고7): 키 위치만 안쪽 링 3px(테두리 4.5px). 막대·면은 여전히 없음.
const KEY_RING = 'outline: none; box-shadow: inset 0 0 0 3px var(--room-current-line);';

/** 줄 첫머리부터 선택자 목록 전체가 `selector` 인 규칙의 본문(첫 일치). 없으면 null.
 *  (선택자 목록의 꼬리만 같은 규칙 — `a, b {` 의 `b {` — 을 잘못 집지 않게 줄 시작에 고정한다.) */
function ruleBody(selector) {
  const escaped = selector.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const match = new RegExp(`^[ \\t]*${escaped} \\{([^}]*)\\}`, 'm').exec(css);
  return match ? match[1].trim() : null;
}

// 「시스템 따라가기」는 theme.js 가 night / sun 으로 풀어 data-theme 에 쓰므로(토큰 세 층, 2026-12-16) auto 전용 규칙은 없다 — 낮불만 본다.
for (const theme of ['day']) {
  test(`${theme}: 열린 방과 키 포커스 행 = 안쪽 링 1px(테두리 2.5px), 막대 없음`, () => {
    const selector = `html[data-theme="${theme}"] .room-item[aria-current="true"], html[data-theme="${theme}"] .room-item:focus-visible`;
    assert.equal(ruleBody(selector), RING);
    assert.ok(!css.includes('inset 8px 0 0'), '왼쪽 막대는 쓰지 않는다');
  });

  test(`${theme}: 키 포커스는 전역 3px 외곽선을 끄고 굵은 안쪽 링 3px 만 쓴다(이중선·막대·면 없음)`, () => {
    const body = ruleBody(`html[data-theme="${theme}"] .room-item:focus-visible`);
    assert.equal(body, KEY_RING);
    assert.ok(!/background/.test(body), '키 위치는 면을 쓰지 않는다 — 열린 방(면)과 구분');
    // 열린 방 규칙보다 뒤에 있어야 같은 행이 열린 방이면서 키 위치일 때도 굵은 링이 이긴다.
    const shared = css.indexOf(`html[data-theme="${theme}"] .room-item[aria-current="true"], html[data-theme="${theme}"] .room-item:focus-visible {`);
    const keyOnly = css.search(new RegExp(`^[ \\t]*html\\[data-theme="${theme}"\\] \\.room-item:focus-visible \\{`, 'm'));
    assert.ok(shared >= 0 && keyOnly > shared, '키 포커스 규칙이 공용 규칙 뒤에 와야 한다');
  });
}

test('auto 전용 규칙 · 라이트 미디어 쿼리는 없다 — 볕은 밤 규칙을 그대로 쓴다', () => {
  assert.ok(!css.includes('data-theme="auto"'));
  assert.ok(!css.includes('prefers-color-scheme'));
});

test('밤 · 볕(기본 규칙): 열린 방 = 크림(포커스색) 테두리 + 안쪽 선 1px, 면은 --room-current-bg (테마 리디자인 5차)', () => {
  assert.equal(ruleBody('.room-item[aria-current="true"]'), 'border-color: var(--room-current-line); background: var(--room-current-bg); box-shadow: inset 0 0 0 1px var(--room-current-line);');
  assert.ok(!/^\.room-item:focus-visible\s*\{/m.test(css), '밤 키 포커스는 전역 :focus-visible(크림 3px)을 그대로 쓴다');
});
