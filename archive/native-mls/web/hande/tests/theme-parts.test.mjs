import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// 테마 리디자인 2단계(부품 모양, HANDE-DESIGN-SYSTEM 5차-3)의 회귀 검사 — 색은 토큰(theme-tokens.test.mjs), 여기는 부품이 그 토큰을 쓰는지.
const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
const ui = readFileSync(new URL('../ui.js', import.meta.url), 'utf8');
const strings = readFileSync(new URL('../strings.js', import.meta.url), 'utf8');

test('잉걸불(밤) · 볕 불빛은 목록 칸과 파일 칸의 아래 가장자리에만 — 바탕 전체에는 없다', () => {
  assert.match(css, /\.pane-list, \.pane-box \{ background-image: var\(--edge-image\);[^}]*background-position: left bottom;/);
  assert.ok(!/background: var\(--bg\) var\(--/.test(css), '바탕(body)에 그라데이션을 얹지 않는다');
});

test('차례 표지(「내 차례」 · 「답변 필요」)는 --turn-* — 밤 · 볕 불, 낮불 먹, office 남색', () => {
  for (const name of ['answer-pill', 'turn-pill']) {
    assert.match(css, new RegExp(`\\.${name} \\{[^}]*background: var\\(--turn-bg\\); color: var\\(--turn-fg\\); border: 1px solid var\\(--turn-line\\);`), name);
  }
  assert.match(css, /\.unread-pill \{[^}]*background: transparent; color: var\(--unread\); border: var\(--line-w\) solid var\(--unread\);/, '새 글 = 선 알약');
});

test('목록 행: 밤 · 볕 평평한 줄(--room-bg · --room-line), 열린 방은 --room-current-*, 정지 알약은 점선', () => {
  assert.match(css, /\.room-item \{[^}]*background: var\(--room-bg\);\s*border: var\(--line-w\) solid var\(--room-line\);/);
  assert.match(css, /\.pill\.state-halted, \.pill\.state-closed \{[^}]*border-style: dashed;/);
  assert.match(css, /\.room-item \.room-status \.activity-dot \{[^}]*border-radius: var\(--agent-dot-radius\); transform: rotate\(var\(--agent-dot-rotate\)\);/, '작업 중 점 = 에이전트 표지 모양(● / ◆)');
  // 1차 디자인의 「에이전트가 있는 방 = 카드 + 불빛」은 없다 — 거의 모든 방이 카드가 되어 내 차례인 방이 묻혔다. 구분은 표지와 상태 열이 한다.
  assert.doesNotMatch(css, /\.room-item\.bright|--room-bright/);
  assert.doesNotMatch(ui, /'bright'/);
});

test('「내 차례」 상자 · 카드와 보고서는 토큰 선 · 면, 「내 마지막 말」은 평평한 한 줄', () => {
  assert.match(css, /\.turn-rooms \{[^}]*border: var\(--card-line-w\) solid var\(--turn-box-line\);\s*background: var\(--turn-box-bg\);/);
  assert.match(css, /\.bubble \.turn-card \{[^}]*border: var\(--card-line-w\) solid var\(--agent-line\); background: var\(--agent-soft\); \}/);
  assert.match(css, /\.turn-card \.choice-row\[aria-checked="true"\] \{ border-color: var\(--line\); background: var\(--agent-pick\); \}/);
  assert.match(css, /\.bubble\.report\.agent \.body \{ border-style: solid; border-color: var\(--report-line\); background: var\(--report-bg\); \}/);
  assert.match(css, /\.last-sent \{[^}]*margin: 0;\s*border: 0; border-bottom: var\(--line-w\) solid var\(--ls-line\); border-radius: 0;/);
  assert.match(css, /\.bubble\[data-me="true"\] \.body \{[^}]*border-color: var\(--me-line\);/);
});

test('반경은 토큰으로 — 숫자로 적은 큰 반경(10px 이상 · 999px)이 없다(office 는 2 / 3 / 4px)', () => {
  assert.deepEqual([...css.matchAll(/border-radius: (999px|[1-9][0-9]px)/g)].map((m) => m[1]), []);
});

test('office 목록 머리 A안 「업무 연락」 — 다른 테마에서는 숨김 · 「대화 | 상태」 머리줄은 뺐다(오너 2026-12-21)', () => {
  assert.match(ui, /el\('span', \{ class: 'office-title' \}, strings\.rooms\.officeTitle\)/);
  assert.doesNotMatch(ui, /rooms-columns/);
  assert.doesNotMatch(strings, /columnRoom|columnStatus/);
  assert.doesNotMatch(css, /rooms-columns/);
  assert.match(strings, /officeTitle: '업무 연락'/);
  assert.match(css, /\.office-title \{ display: none; \}/);
  assert.match(css, /html\[data-theme="office"\] \.pane-list \.appbar \.brand \{ display: none; \}/);
  assert.match(css, /html\[data-theme="office"\] \.pane-list \.appbar \.office-title \{ display: block;/);
  // 도구 아이콘은 오른쪽 끝(오너 2026-12-17) — 숨긴 워드마크(.brand { flex: 1 }) 대신 제목이 남는 폭을 차지한다.
  assert.match(css, /html\[data-theme="office"\] \.pane-list \.appbar \.office-title \{ display: block; flex: 1; min-width: 0;/);
});

test('테마 고르기 카드(3단계): 축소판 · 라디오 · 「사용 중」 · 한 줄 설명, 「시스템」은 밤 | 볕 반반, 고른 카드는 굵은 테두리', () => {
  assert.match(ui, /el\('label', \{ class: 'theme-card', 'data-value': value \},\s*themeThumb\(value\),/);
  assert.match(ui, /el\('input', \{ type: 'radio', name: 'theme', value, checked: theme === value \? true : null, 'data-testid': `theme-\$\{value\}`, onchange: \(\) => onTheme\(value\) \}\)/);
  assert.match(ui, /el\('span', \{ class: 'theme-card-current' \}, t\.themeCurrent\)/);
  assert.match(ui, /return el\('span', \{ class: 'theme-thumb-split', 'aria-hidden': 'true' \}, pane\('night'\), pane\('sun'\)\);/);
  assert.match(strings, /themeCurrent: '사용 중'/);
  assert.match(css, /\.theme-card:has\(input:checked\) \{ border-color: var\(--focus\); box-shadow: inset 0 0 0 1px var\(--focus\); background: var\(--accent-soft\); \}/);
  assert.match(css, /\.theme-card:has\(input:checked\) \.theme-card-current \{ display: inline; \}/);
});

test('축소판 색 = 각 테마의 2층 값(정본 hande-tokens.json v2) — 손으로 다시 적지 않는다', () => {
  const spec = JSON.parse(readFileSync(new URL('../../../../../docs/design/hande-tokens.json', import.meta.url), 'utf8'));
  const map = { bg: 'bg', pane: 'bg-pane', line: 'line', 'line-strong': 'line-strong', surface: 'surface', 'text-2': 'text-2', me: 'me', agent: 'agent', 'agent-soft': 'agent-soft', 'agent-line': 'agent-line' };
  for (const theme of ['night', 'day', 'sun', 'office']) {
    const start = css.indexOf(`.theme-thumb[data-thumb="${theme}"] {`);
    assert.ok(start >= 0, theme);
    const body = css.slice(start, css.indexOf('}', start));
    for (const [thumb, role] of Object.entries(map)) {
      assert.ok(body.includes(`--thumb-${thumb}: ${spec.role.color[role][theme]};`), `${theme} ${thumb}`);
    }
    assert.ok(body.includes(`--thumb-agent-style: ${spec.role.shape['agent-border-style'][theme]};`), `${theme} agent style`);
    assert.ok(body.includes(`--thumb-mark-rotate: ${spec.role.shape['agent-mark'][theme] === '1' ? '45deg' : '0deg'};`), `${theme} mark`);
  }
});

