import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

// office 테마(웹 전용)의 부품 규칙과 설정 칩. 토큰 짝 · 값 · 대비는 theme-tokens.test.mjs(정본 hande-tokens.json v3)가 본다.
const here = dirname(fileURLToPath(import.meta.url));
const css = readFileSync(join(here, '..', 'styles.css'), 'utf8');
const ui = readFileSync(join(here, '..', 'ui.js'), 'utf8');
const strings = readFileSync(join(here, '..', 'strings.js'), 'utf8');

test('office 목록: 줄은 네 테마가 같은 모양(「A 둘레」), 머리 색은 토큰(--head-bg · --on-head) — 파란 머리 위의 단추만 따로 맞춘다', () => {
  assert.doesNotMatch(css, /html\[data-theme="office"\] \.room-item/, '구분선 · 왼쪽 막대로 따로 그리지 않는다 — 열린 방은 --sel · --sel-line 이 가른다');
  assert.match(css, /\n\.pane-list \.appbar \{[^}]*background: var\(--head-bg\); color: var\(--on-head\); \}/);
  // 밝은 면(--press)과 파란 주 단추는 파란 머리에 묻힌다: 가리킨 단추는 짙은 파랑, 「완료」는 흰 바탕.
  assert.match(css, /html\[data-theme="office"\] \.pane-list \.appbar \.tool:hover \{ background: var\(--accent\); \}/);
  assert.match(css, /html\[data-theme="office"\] \.pane-list \.order-toggle\.primary \{ background: var\(--on-head\); color: var\(--accent\); \}/);
  const officeRules = css.split('\n').filter((line) => line.startsWith('html[data-theme="office"] .') || line.startsWith('html[data-theme="office"] ul') || line.startsWith('html[data-theme="office"] button'));
  assert.ok(officeRules.length >= 8);
  for (const line of officeRules) assert.ok(!/#[0-9A-Fa-f]{3,8}\b|rgba?\(/.test(line), `office 규칙에 직접 적은 색이 없다: ${line.slice(0, 80)}`);
});

test('설정의 테마 다섯: 밤 · 볕 · 낮불 · office · 시스템 순서, office 는 설명에 「웹 전용」을 함께 적고, 문구가 있다', () => {
  assert.match(ui, /\[\['night', t\.themeChipNight, t\.themeNightDesc\], \['sun', t\.themeChipSun, t\.themeSunDesc\], \['day', t\.themeChipDay, t\.themeDayDesc\],\s*\['office', t\.themeChipOffice, `\$\{t\.themeOfficeDesc\}\. \$\{t\.themeOfficeBadge\}`\], \['auto', t\.themeChipAuto, t\.themeAutoDesc\]\];/);
  assert.match(strings, /themeChipOffice: 'office'/);
  assert.match(strings, /themeChipSun: '볕'/);
  assert.match(strings, /themeOfficeBadge: '웹 전용'/);
  assert.match(strings, /themeAutoDesc: 'OS가 라이트면 볕, 아니면 밤'/);
  assert.match(strings, /themeAutoHint: '시스템이 라이트 모드면 볕, 아니면 밤으로 바뀝니다\.'/);
});
