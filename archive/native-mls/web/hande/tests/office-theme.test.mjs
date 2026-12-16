import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

// office 테마(웹 전용)의 부품 규칙과 설정 칩. 토큰 짝 · 값 · 대비는 theme-tokens.test.mjs(정본 hande-tokens.json v2)가 본다.
const here = dirname(fileURLToPath(import.meta.url));
const css = readFileSync(join(here, '..', 'styles.css'), 'utf8');
const ui = readFileSync(join(here, '..', 'ui.js'), 'utf8');
const strings = readFileSync(join(here, '..', 'strings.js'), 'utf8');

test('office 전용 규칙: 평평한 목록 줄 · 선택된 방 왼쪽 선 · 목록 머리 상자는 토큰(--head-bg · --on-head)으로', () => {
  assert.match(css, /html\[data-theme="office"\] \.room-item \{ background: transparent; border-width: 0 0 1px;[^}]*border-color: var\(--pane-line\);/, '목록은 평평한 줄');
  assert.match(css, /html\[data-theme="office"\] \.room-item\[aria-current="true"\] \{ background: var\(--accent-soft\); border-color: var\(--pane-line\); box-shadow: inset 3px 0 0 0 var\(--room-current-line\); \}/);
  assert.match(css, /html\[data-theme="office"\] \.pane-list \.appbar \{ background: var\(--head-bg\); color: var\(--on-head\); \}/);
  const officeRules = css.split('\n').filter((line) => line.startsWith('html[data-theme="office"] .') || line.startsWith('html[data-theme="office"] ul') || line.startsWith('html[data-theme="office"] button'));
  assert.ok(officeRules.length >= 8);
  for (const line of officeRules) assert.ok(!/#[0-9A-Fa-f]{3,8}\b|rgba?\(/.test(line), `office 규칙에 직접 적은 색이 없다: ${line.slice(0, 80)}`);
});

test('설정 화면 카드: 밤 · 낮불 · 볕 · office · 시스템 순서, office 는 「웹 전용」 표지, 문구가 있다', () => {
  assert.match(ui, /\['day', t\.themeChipDay, t\.themeDayDesc\], \['sun', t\.themeChipSun, t\.themeSunDesc\],\s*\['office', t\.themeChipOffice, t\.themeOfficeDesc\], \['auto'/);
  assert.match(ui, /value === 'office' \? el\('span', \{ class: 'theme-card-badge' \}, t\.themeOfficeBadge\)/);
  assert.match(strings, /themeChipOffice: 'office'/);
  assert.match(strings, /themeChipSun: '볕'/);
  assert.match(strings, /themeOfficeBadge: '웹 전용'/);
  assert.match(strings, /themeAutoDesc: 'OS가 라이트면 볕, 아니면 밤'/);
  assert.match(strings, /themeAutoHint: '시스템이 라이트 모드면 볕, 아니면 밤으로 바뀝니다\.'/);
});
