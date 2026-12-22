import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// 부품 모양(「A 둘레」, HANDE-DESIGN-SYSTEM)의 회귀 검사 — 색은 토큰(theme-tokens.test.mjs), 여기는 부품이 그 토큰을 쓰는지.
const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
const ui = readFileSync(new URL('../ui.js', import.meta.url), 'utf8');
const strings = readFileSync(new URL('../strings.js', import.meta.url), 'utf8');
/** 토큰 구간과 @font-face 를 뺀 규칙(주석 없음). */
const rules = css.slice(css.indexOf('/* ===== 토큰 끝 ===== */')).replace(/\/\*[\s\S]*?\*\//g, '');

test('잉걸불은 밤의 목록 칸 아래 가장자리에만 — 파일 칸 · 바탕 · 다른 테마에는 없다', () => {
  assert.match(rules, /\n\.pane-list \{[^}]*background-image: var\(--edge-image\);[^}]*background-position: left bottom; background-size: 100% 64px; \}/, '폰');
  assert.match(rules, /@media \(min-width: 900px\) \{\s*\.pane-list \{[^}]*background-size: 100% 56px; \}/, 'PC');
  assert.equal(rules.match(/var\(--edge-image\)/g).length, 1, '쓰는 곳은 목록 칸 하나');
  const spec = JSON.parse(readFileSync(new URL('../../../../../docs/design/hande-tokens.json', import.meta.url), 'utf8'));
  for (const theme of ['day', 'sun', 'office']) assert.equal(spec.alias.except[theme].values['edge-image'], 'none', theme);
});

test('그림자 · 빛남 · 흐림이 없고, 꺼진 것을 투명도로 흐리지 않는다', () => {
  assert.doesNotMatch(rules, /backdrop-filter|text-shadow|filter: blur/);
  // box-shadow 는 사방이 같은 안쪽 선(inset)과, 번짐 없는 테두리 선(포커스 · 오류)으로만 쓴다. 한쪽 막대(inset 3px 0 0)는 쓰지 않는다.
  for (const [, value] of rules.matchAll(/box-shadow: ([^;]+);/g)) assert.match(value, /^(none|inset 0 0 0 (\d+(\.\d+)?px|var\(--pane-edge-w\)) [^,]+|0 0 0 (calc\(2px - var\(--line-w\)\)|4px) [^,]+)$/, value);
  assert.match(rules, /button:disabled[^{]*\{ background: transparent; color: var\(--disabled-fg\); border: var\(--line-w\) dashed var\(--line-strong\);/);
  assert.match(rules, /input:disabled, textarea:disabled \{ background: transparent; border-style: dashed; color: var\(--disabled-fg\); opacity: 1; \}/);
});

test('글자 크기는 여섯 단계(토큰)뿐 — 토큰이 아닌 것은 글 속 코드(.9em) · 둘레를 따르는 글자 단추(inherit)만, 굵기는 400 · 600 · 700', () => {
  assert.deepEqual([...new Set([...rules.matchAll(/font-size: ([^;]+);/g)].map((m) => m[1]).filter((v) => !/^var\(--text-(xs|s|ms|m|l|xl|print)\)$/.test(v)))].sort(), ['0.9em', 'inherit']);
  assert.deepEqual([...new Set([...rules.matchAll(/font-weight: ([^;]+);/g)].map((m) => m[1]))].sort(), ['400', '600', '700']);
});

test('글꼴: Hande Sans 를 저장소 안에서만 부르고, 낱말 단위로 줄을 바꾼다', () => {
  assert.match(css, /@font-face \{\s*font-family: 'Hande Sans';\s*src: url\('\.\/fonts\/HandeSans-KS\.woff2'\) format\('woff2'\);\s*font-weight: 45 930;\s*font-style: normal;\s*font-display: swap;\s*\}/);
  assert.match(rules, /body \{[^}]*font-family: var\(--font-sans\);[^}]*word-break: keep-all;\s*overflow-wrap: break-word;/);
  // 글꼴의 문맥 바꿈(calt)은 「k3m9x2」를 「k3m9×2」로, 「->」를 화살표로 그린다. 알림에 답할 번호와 명령이 다른 글자로 보이므로 끈다.
  assert.match(rules, /body \{[^}]*font-variant-ligatures: no-contextual;/);
  assert.doesNotMatch(rules, /font-variant-ligatures: (?!no-contextual;)|font-feature-settings/, '다시 켜는 곳이 없다');
  assert.doesNotMatch(css, /url\(['"]?(https?:)?\/\//, '바깥 자원을 부르지 않는다');
});

test('불 색(--primary)은 보내기와 답 쓰기에만 — 다른 주 단추는 --accent(낮불에서 먹)', () => {
  const users = [...rules.matchAll(/([^{}]+)\{([^{}]*var\(--primary(?:-press|-line)?\)[^{}]*)\}/g)].map((m) => m[1].trim());
  assert.ok(users.length >= 4);
  for (const selector of users) assert.match(selector, /^(\.composer button\.primary|\.turn-card \.turn-action)/, selector);
  assert.match(rules, /button\.primary \{ background: var\(--accent\); color: var\(--on-accent\); font-weight: 700; \}/);
  assert.match(rules, /\.turn-card\.approval-card \.turn-action \{ background: var\(--accent\); color: var\(--on-accent\); border-color: transparent; \}/, '허락은 답 쓰기가 아니다');
});

test('단계 막대: 지난 칸과 지금 칸 4px, 남은 칸 2px(낮불 1.5) — 색이 비슷해도 굵기로 갈리고, 글자 높이는 나란하다', () => {
  const bar = (selector) => {
    const escaped = selector.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const [, pad, line] = new RegExp(`\\n${escaped} \\{ (?:flex: 1; )?padding-top: ([\\d.]+)px; border-top(?:-width)?: ([\\d.]+)px[ ;]`).exec(rules) ?? [];
    return [Number(line), Number(pad) + Number(line)];
  };
  assert.deepEqual(bar('.step-bar span'), [2, 12]);
  assert.deepEqual(bar('.step-bar span.on'), [4, 12]);
  assert.deepEqual(bar('html[data-theme="day"] .step-bar span:not(.on)'), [1.5, 12]);
  assert.match(rules, /\n\.step-bar span \{[^}]*solid var\(--line-strong\); color: var\(--text-2\); \}/);
  assert.match(rules, /\n\.step-bar span\.on \{[^}]*solid var\(--accent\); color: var\(--text\); \}/);
});

test('차례 표지(「내 차례」 · 「답변 필요」)는 --accent — 밤 · 볕 불, 낮불 먹, office 남색', () => {
  for (const name of ['answer-pill', 'turn-pill']) {
    assert.match(css, new RegExp(`\\.${name} \\{[^}]*background: var\\(--accent\\); color: var\\(--on-accent\\);`), name);
  }
  assert.match(css, /\.room-item \.unread-label \{ font-weight: 700; color: var\(--accent-text\); \}/, '새 글 = 굵은 글자와 시각 — 알약은 답변 필요 하나뿐이다');
  assert.doesNotMatch(css, /\.unread-pill/);
});

test('목록 행: 테두리 · 그림자 · 구분선이 없는 줄, 열린 방만 면(--sel)과 안쪽 선(--sel-line), 정지 알약은 점선', () => {
  assert.match(css, /\n\.room-item \{[^}]*border: 0; border-radius: 0; background: transparent;/);
  assert.match(css, /\n\.room-item\[aria-current="true"\] \{ background: var\(--sel\); \}/);
  assert.match(css, /\n\.room-item\[aria-current="true"\], \.turn-room \{ box-shadow: inset 0 0 0 1px var\(--sel-line\); \}/);
  assert.doesNotMatch(css, /--room-(bg|line|current-bg|current-line)\b/, '목록만의 색 별칭은 없다 — 역할 토큰을 바로 쓴다');
  // 폰은 줄이 화면 양 끝까지 닿고(68), PC 는 375 칸에서 양옆 8 을 띄운다(62).
  assert.match(css, /\n\.room-item \{[^}]*min-height: 68px; padding: 0 16px;/);
  assert.match(css, /\n  ul\.rooms \{ padding: 0 8px 72px; \}\n  \.room-item \{ min-height: 62px; padding: 0 12px; border-radius: var\(--radius-m\); \}/);
  assert.match(css, /\.pill\.state-halted, \.pill\.state-closed \{[^}]*border-style: dashed;/);
  assert.match(css, /\.room-item \.activity-dot \{[^}]*border-radius: var\(--agent-dot-radius\); transform: rotate\(var\(--agent-dot-rotate\)\); background: var\(--agent\); \}/, '작업 중 점 = 에이전트 표지 모양(● / ◆)');
  assert.match(css, /\.room-item \.status-waiting \.activity-dot \{[^}]*border: 2px solid var\(--agent\); background: transparent; \}/, '대기 중 = 속이 빈 점');
  // 1차 디자인의 「에이전트가 있는 방 = 카드 + 불빛」은 없다 — 거의 모든 방이 카드가 되어 내 차례인 방이 묻혔다. 구분은 표지와 상태 열이 한다.
  assert.doesNotMatch(css, /\.room-item\.bright|--room-bright/);
  assert.doesNotMatch(ui, /'bright'/);
});

test('내 차례 줄은 상자 없이 방마다 한 줄, 질문 카드의 테두리는 --accent, 말풍선은 주인의 색, 「내 마지막 말」은 평평한 한 줄', () => {
  assert.match(css, /\n\.turn-rooms \{ display: flex; flex-direction: column; gap: 8px; padding: 8px 16px 10px; \}/, '묶음에는 테두리도 바탕도 없다(상자는 한 겹)');
  assert.match(css, /\n\.turn-room \{[^}]*min-height: 48px;[^}]*border: 0; background: var\(--surface\);/);
  assert.match(css, /\.bubble \.turn-card \{[^}]*border: var\(--card-line-w\) solid var\(--accent\); background: var\(--agent-soft\); \}/);
  assert.match(css, /\.turn-card \.choice-row \{[^}]*border: 0; border-top: var\(--line-w\) solid var\(--agent-inner\); border-radius: 0; background: transparent;/, '선택지는 상자 없이 가로선만');
  assert.match(css, /\.turn-card \.choice-row\[aria-checked="true"\] \.choice-check \{ border-color: var\(--accent\); background: var\(--accent\); \}/, '고른 줄은 고르는 칸만 채운다');
  assert.match(css, /\.bubble\.agent \.body \{ background: var\(--agent-soft\); color: var\(--text\); border-color: var\(--agent-line\); \}/);
  assert.match(css, /\.bubble \.body \{[^}]*background: var\(--you\);\s*color: var\(--on-you\);\s*border: var\(--line-w\) solid var\(--you-line\);/);
  assert.match(css, /\.last-sent \{[^}]*margin: 0;\s*border: 0; border-bottom: var\(--line-w\) solid var\(--line\); border-radius: 0;/);
  assert.match(css, /\.bubble\[data-me="true"\] \.body \{[^}]*border-color: var\(--me-line\);/);
});

test('반경은 토큰으로 — 숫자로 적은 큰 반경(10px 이상 · 999px)이 없다(office 는 2 / 3 / 4px)', () => {
  assert.deepEqual([...css.matchAll(/border-radius: (999px|[1-9][0-9]px)/g)].map((m) => m[1]), []);
});

test('office 목록 머리 A안 「업무 연락」 — 다른 테마에서는 숨김 · 「대화 | 상태」 머리줄은 뺐다(오너 2026-12-21)', () => {
  assert.match(ui, /el\('span', \{ class: 'office-title' \}, r\.officeTitle\)/);
  assert.doesNotMatch(ui, /rooms-columns/);
  assert.doesNotMatch(strings, /columnRoom|columnStatus/);
  assert.doesNotMatch(css, /rooms-columns/);
  assert.match(strings, /officeTitle: '업무 연락'/);
  // 파란 머리에는 「업무 연락」만 둔다. 동기화 줄은 같은 글을 목록 맨 아래(.sync-foot)에 하나 더 그려 두고, 테마마다 하나만 보인다.
  assert.match(css, /\n\.office-title, \.sync-foot \{ display: none; \}/);
  assert.match(css, /html\[data-theme="office"\] \.list-title \.brand, html\[data-theme="office"\] \.list-title \.sync-line \{ display: none; \}/);
  assert.match(css, /html\[data-theme="office"\] \.office-title \{ display: block;[^}]*font-size: var\(--text-l\); font-weight: 700;/);
  assert.match(css, /html\[data-theme="office"\] \.sync-foot \{ display: block; position: sticky; bottom: 0; margin-top: auto;/, '방이 적어도 칸 맨 아래에 붙는다');
  // 도구 아이콘은 오른쪽 끝(오너 2026-12-17) — 이름과 동기화 줄을 담은 묶음이 남는 폭을 차지한다.
  assert.match(css, /\n\.list-title \{ flex: 1; min-width: 0;/);
});

test('테마 고르기: 그림 · 라디오 · 이름 다섯이 한 줄에, 「시스템」은 볕 | 밤 반반, 고른 것은 굵은 테두리와 굵은 이름', () => {
  assert.match(ui, /el\('label', \{ class: 'theme-pick', 'data-value': value \},\s*themeThumb\(value\),/);
  assert.match(ui, /el\('input', \{ type: 'radio', name: 'theme', value, checked: theme === value \? true : null, 'data-testid': `theme-\$\{value\}`, onchange: /);
  assert.match(ui, /value === 'auto'\s*\? \[pane\('sun'\), pane\('night'\)\]/);
  assert.match(rules, /\n\.theme-row \{ display: flex; gap: 8px; \}/, '접히지 않는 한 줄');
  assert.match(rules, /\n\.theme-pick \{ flex: 1 1 0; min-width: 0; /, '다섯이 같은 폭');
  assert.match(rules, /\n\.theme-pick:has\(input:checked\) \{ font-weight: 700; \}/);
  assert.match(rules, /\n\.theme-pick:has\(input:checked\) \.theme-frame \{ border: 2px solid var\(--accent\); \}/);
  assert.match(rules, /html\[data-theme="office"\] \.theme-pick:has\(input:checked\) \.theme-frame \{ border-color: var\(--text\); \}/, 'office 의 파랑은 단추와 링크에만');
  // 키보드 위치 선은 작은 라디오가 아니라 그림과 이름을 함께 두른다.
  assert.match(rules, /\n\.theme-pick:has\(input:focus-visible\) \{ outline: 3px solid var\(--focus\);/);
});

test('축소판 색 = 각 테마의 2층 값(정본 hande-tokens.json v3) — 손으로 다시 적지 않는다', () => {
  const spec = JSON.parse(readFileSync(new URL('../../../../../docs/design/hande-tokens.json', import.meta.url), 'utf8'));
  // 그림의 네 부분(바탕 · 목록 칸 · 에이전트 말풍선 · 내 말풍선)이 그 테마의 어느 토큰인지. 흰 바탕의 낮불 · office 는 목록 칸이 보이도록 고른 줄 · 머리 색을 쓴다.
  const base = { bg: 'bg', pane: 'bg-pane', agent: 'agent-soft', me: 'me' };
  const map = { night: base, sun: base, day: { ...base, pane: 'sel', 'agent-line': 'agent-line' }, office: { ...base, pane: 'head-bg', agent: 'chip-bg', me: 'me-line' } };
  for (const [theme, parts] of Object.entries(map)) {
    const start = css.indexOf(`.theme-thumb[data-thumb="${theme}"] {`);
    assert.ok(start >= 0, theme);
    const body = css.slice(start, css.indexOf('}', start));
    assert.equal(body.match(/--thumb-/g).length, Object.keys(parts).length, `${theme}: 쓰지 않는 축소판 색이 없다`);
    for (const [thumb, role] of Object.entries(parts)) {
      assert.ok(body.includes(`--thumb-${thumb}: ${spec.role.color[role][theme]};`), `${theme} ${thumb}`);
    }
  }
});

