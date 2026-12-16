import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

// office 테마(웹 전용): 낮불과 같은 토큰을 빠짐없이 선언하고, 글자 대비를 지키며, 「시스템 따라가기」에는 끼어들지 않는다.
const here = dirname(fileURLToPath(import.meta.url));
const css = readFileSync(join(here, '..', 'styles.css'), 'utf8');
const ui = readFileSync(join(here, '..', 'ui.js'), 'utf8');
const strings = readFileSync(join(here, '..', 'strings.js'), 'utf8');

function block(selector) {
  const start = css.indexOf(`${selector} {`);
  assert.ok(start >= 0, `${selector} 블록이 있다`);
  return css.slice(start, css.indexOf('\n}\n', start));
}
// 한 줄에 여러 선언을 적은 토큰(`--ls-fg: …; --ls-fg-2: …;`)도 센다 — 줄 맨 앞만 보면 뒤의 선언을 놓친다(#1096 뒤 「내 마지막 말」 띠의 밤 값 누출).
const tokens = (text) => new Map([...text.replace(/\/\*[\s\S]*?\*\//g, '').matchAll(/(--[a-z0-9-]+)\s*:\s*([^;]+);/g)].map((m) => [m[1], m[2].trim()]));
const day = tokens(block('html[data-theme="day"]'));
const office = tokens(block('html[data-theme="office"]'));

test('office 는 낮불이 선언한 토큰을 전부 선언한다(밤 값이 새어 나오지 않게)', () => {
  const missing = [...day.keys()].filter((name) => !office.has(name));
  assert.deepEqual(missing, []);
  assert.match(block('html[data-theme="office"]'), /color-scheme: light;/);
});

function luminance(hex) {
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
    .map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}
const contrast = (a, b) => { const [x, y] = [luminance(a), luminance(b)].sort((m, n) => n - m); return (x + 0.05) / (y + 0.05); };

test('office 글자 대비 4.5:1 이상(본문 · 버튼 · 배지 · 경고 · 칩 · 목록 바탕 위 글자)', () => {
  const pairs = [['--text', '--bg'], ['--text-2', '--bg'], ['--text-3', '--bg'], ['--on-brand', '--brand'],
    ['--on-unread', '--unread'], ['--warn-text', '--bg'], ['--agent-text', '--bg'], ['--chip-on-fg', '--chip-on-bg'],
    ['--bubble-me-text', '--bubble-me'], ['--text', '--pane-list-bg'], ['--toast-fg', '--toast-bg'],
    ['--ls-fg', '--ls-bg'], ['--ls-fg-2', '--ls-bg'], ['--ls-fg-3', '--ls-bg'], ['--ls-accent-text', '--ls-bg'], ['--ls-fg', '--ls-chip']];
  for (const [fg, bg] of pairs) {
    const ratio = contrast(office.get(fg), office.get(bg));
    assert.ok(ratio >= 4.5, `${fg} on ${bg} = ${ratio.toFixed(2)}`);
  }
  assert.ok(contrast('#FFFFFF', '#1C75BC') >= 4.5, '목록 머리 상자 흰 글자');
});

test('office 는 설정에서 고를 때만 켜진다 — 「시스템 따라가기」 미디어 쿼리 안에는 없다', () => {
  const media = css.slice(css.indexOf('@media (prefers-color-scheme: light) {'));
  const autoBlock = media.slice(0, media.indexOf('\n}\n'));
  assert.ok(!autoBlock.includes('office'));
});

test('office 전용 규칙: 선택된 방 왼쪽 선 · 파란 목록 머리 상자 · 각진 말풍선', () => {
  assert.match(css, /html\[data-theme="office"\] \.room-item\[aria-current="true"\] \{[^}]*box-shadow: inset 3px 0 0 0 var\(--room-current-line\); \}/);
  assert.match(css, /html\[data-theme="office"\] \.pane-list \.appbar \{ background: #1C75BC; color: #FFFFFF; \}/);
  assert.equal(office.get('--bubble-radius'), '4px');
  assert.equal(office.get('--radius-l'), '4px', '카드 · 칩도 각지게');
  assert.match(css, /html\[data-theme="office"\] \.room-item \{ background: transparent; border-width: 0 0 1px;/, '목록은 평평한 줄');
  assert.match(css, /html\[data-theme="office"\] \.room-item\[aria-current="true"\] \{ background: var\(--brand-soft\);/, '선택된 방 바탕은 다시 지정');
  assert.equal(office.get('--shadow-1'), 'none');
});

test('설정 화면 칩: office 가 낮불과 시스템 사이에 있고 문구가 있다', () => {
  assert.match(ui, /\['day', t\.themeChipDay, t\.themeDayHint\], \['office', t\.themeChipOffice, t\.themeOfficeHint\], \['auto'/);
  assert.match(strings, /themeChipOffice: 'office'/);
  assert.match(strings, /themeOfficeHint: '/);
});
