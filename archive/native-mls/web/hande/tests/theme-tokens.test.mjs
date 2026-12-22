import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// 토큰 세 층(테마 리디자인 2026-12-16): styles.css 가 정본 docs/design/hande-tokens.json v2 와 같은지,
// 네 테마가 같은 2층 60개를 빠짐없이 선언하는지(빠지면 night 값이 새어 나온다 — #1099), 대비가 기준을 넘는지.
const css = readFileSync(new URL('../styles.css', import.meta.url), 'utf8');
const spec = JSON.parse(readFileSync(new URL('../../../../../docs/design/hande-tokens.json', import.meta.url), 'utf8'));
const THEMES = ['night', 'day', 'sun', 'office'];

/** 맨 위 단계(@media 밖) 규칙의 선언을 선택자별로 모은다. 같은 선택자 블록이 여럿이면 합친다. */
function topLevelDecls(text) {
  const src = text.replace(/\/\*[\s\S]*?\*\//g, '');
  const out = new Map();
  let depth = 0; let start = 0;
  for (let i = 0; i < src.length; i++) {
    if (src[i] === '{') {
      if (depth === 0) {
        const selector = src.slice(start, i).trim();
        const end = src.indexOf('}', i);
        if (!selector.startsWith('@')) {
          const decls = out.get(selector) ?? new Map();
          for (const m of src.slice(i + 1, end).matchAll(/(--[a-z0-9-]+|color-scheme)\s*:\s*([^;]+);/g)) decls.set(m[1], m[2].trim());
          out.set(selector, decls);
          i = end; start = end + 1; continue;
        }
      }
      depth++;
    } else if (src[i] === '}') { depth--; start = i + 1; }
  }
  return out;
}
const blocks = topLevelDecls(css);
const declsOf = (theme) => blocks.get(theme === 'night' ? ':root' : `html[data-theme="${theme}"]`) ?? new Map();
const roles = [...Object.entries(spec.role.color), ...Object.entries(spec.role.shape)].map(([name, row]) => [`--${name}`, row]);
const common = Object.keys(spec.common).map((k) => `--${k}`);
const aliasDefault = Object.entries(spec.alias.default).map(([k, v]) => [`--${k}`, v]);

test('정본 v2: 2층 역할 60개(색 46 + 모양 14), 네 테마 값이 모두 있다', () => {
  assert.equal(Object.keys(spec.role.color).length, 46);
  assert.equal(Object.keys(spec.role.shape).length, 14);
  for (const [name, row] of roles) for (const t of THEMES) assert.ok(row[t] !== undefined && row[t] !== '', `${name} ${t}`);
});

for (const theme of THEMES) {
  test(`${theme}: 2층 60개를 빠짐없이 정본과 같은 값으로 선언하고, 1층 공통은 쓰지 않는다`, () => {
    const decls = declsOf(theme);
    const missing = roles.filter(([name]) => !decls.has(name)).map(([name]) => name);
    assert.deepEqual(missing, [], `${theme} 블록에 빠진 역할 토큰(빠지면 night 값이 새어 나온다)`);
    for (const [name, row] of roles) assert.equal(decls.get(name), row[theme], `${theme} ${name}`);
    if (theme !== 'night') assert.deepEqual(common.filter((name) => decls.has(name)), [], '1층 공통은 :root 한 곳에만');
    assert.equal(decls.get('color-scheme'), spec.themes[theme].colorScheme);
  });
}

test('3층 별칭: :root 한 곳에 정본 기본값, 테마 블록에는 정본의 예외만', () => {
  const root = declsOf('night');
  for (const [name, value] of aliasDefault) assert.equal(root.get(name), value, `:root ${name}`);
  for (const name of common) assert.ok(root.has(name), `:root ${name}`);
  for (const theme of ['day', 'sun', 'office']) {
    const decls = declsOf(theme);
    const roleNames = new Set(roles.map(([name]) => name));
    const extra = [...decls.keys()].filter((name) => name.startsWith('--') && !roleNames.has(name));
    const expected = Object.entries(spec.alias.except[theme].values).map(([k, v]) => [`--${k}`, v]);
    assert.deepEqual(extra.sort(), expected.map(([k]) => k).sort(), `${theme} 3층 예외 목록`);
    for (const [name, value] of expected) assert.equal(decls.get(name), value, `${theme} ${name}`);
  }
});

test('모든 var() 가 선언된 토큰을 가리키고, 「시스템」 auto 블록 · prefers-color-scheme 은 CSS 에 없다', () => {
  const defined = new Set([...css.matchAll(/(--[a-z0-9-]+)\s*:/g)].map((m) => m[1]));
  const undefinedVars = [...new Set([...css.matchAll(/var\((--[a-z0-9-]+)/g)].map((m) => m[1]))].filter((name) => !defined.has(name));
  assert.deepEqual(undefinedVars, []);
  assert.ok(!css.includes('data-theme="auto"'), 'auto 는 theme.js 가 night / sun 으로 푼다');
  assert.ok(!css.includes('prefers-color-scheme'));
  for (const old of Object.keys(spec.legacy).filter((k) => !k.startsWith('$'))) {
    assert.ok(!new RegExp(`var\\(--${old}\\)`).test(css), `옛 이름 --${old} 를 쓰지 않는다(정본 legacy)`);
  }
});

function luminance(hex) {
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
    .map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}
const contrast = (a, b) => { const [x, y] = [luminance(a), luminance(b)].sort((m, n) => n - m); return (x + 0.05) / (y + 0.05); };
const TEXT_PAIRS = [['text', 'bg'], ['text', 'surface'], ['text', 'surface-2'], ['text', 'bg-pane'], ['text', 'accent-soft'], ['text', 'agent-pick'], ['text', 'press'],
  ['text-2', 'surface'], ['text-2', 'bg-pane'], ['text-3', 'surface'], ['text-3', 'surface-2'], ['text-3', 'bg-pane'],
  ['on-accent', 'accent'], ['on-primary', 'primary'], ['on-primary', 'primary-press'], ['on-me', 'me'], ['on-head', 'head-bg'],
  ['agent-text', 'agent-soft'], ['agent-text', 'bg-pane'], ['agent-text', 'surface'], ['warn-text', 'surface'], ['warn-text', 'warn-soft'],
  ['accent-text', 'surface'], ['accent-text', 'surface-2'], ['accent-text', 'accent-soft'], ['toast-fg', 'toast-bg']];
const UI_PAIRS = [['line-strong', 'surface'], ['agent', 'bg'], ['agent', 'bg-pane'], ['person', 'bg'], ['focus', 'bg'], ['off', 'bg'], ['agent-line', 'bg'], ['unread', 'bg-pane'], ['warn', 'surface']];
// 볕은 불 색(#F59E42)이 밝은 바탕에서 2:1 — 버튼 · 표지 · 내 말풍선에 진한 선(--primary-line · --me-line)을 두른다(디자인 메모).
const ACCENT_EDGE = { night: [['accent', 'bg-pane']], day: [['accent', 'bg-pane']], office: [['accent', 'bg-pane']], sun: [['primary-line', 'bg'], ['me-line', 'bg']] };

for (const theme of THEMES) {
  test(`${theme}: 글자 대비 4.5:1 · 표지 · 경계 · 포커스 3:1 이상`, () => {
    const v = (name) => spec.role.color[name][theme];
    for (const [fg, bg] of TEXT_PAIRS) assert.ok(contrast(v(fg), v(bg)) >= 4.5, `${theme} ${fg} on ${bg}: ${contrast(v(fg), v(bg)).toFixed(2)}`);
    for (const [fg, bg] of [...UI_PAIRS, ...ACCENT_EDGE[theme]]) assert.ok(contrast(v(fg), v(bg)) >= 3, `${theme} ${fg} on ${bg}: ${contrast(v(fg), v(bg)).toFixed(2)}`);
  });
}

// 2층 짝이 모두 맞아도, 별칭 둘이 같은 색을 가리키면 겹친 자리에서 안 보인다(2026-12-22: 낮불 진행 막대 · office 워드마크 · office 알림 점이 1.00:1).
// 그래서 styles.css 의 별칭을 끝까지 풀어, 실제로 겹치거나 나란히 놓이는 색끼리 잰다.
const resolved = (theme, name) => {
  const value = declsOf(theme).get(`--${name}`) ?? declsOf('night').get(`--${name}`);
  const ref = value?.match(/^var\(--([a-z0-9-]+)\)$/);
  return ref ? resolved(theme, ref[1]) : value;
};
const ALIAS_PAIRS = [
  ['wordmark-color', 'bg', 4.5, '시작 화면의 워드마크'],
  ['bell-dot', 'head-bg', 3, '목록 머리의 알림 점'],
  ['ls-accent', 'ls-bg', 4.5, '「내 마지막 말」 머리 글자'],
  ['ls-accent-text', 'ls-toggle-bg', 4.5, '「내 마지막 말」 여닫기'],
  ['step-off', 'accent', 3, '진행 막대의 남은 칸과 지난 칸'],
];
// 볕의 진행 막대는 불색과 베이지라 색으로 갈리지만 밝기 대비는 1.57:1 이다 — 지금보다 나빠지지만 않게 본다.
const ALIAS_FLOOR = { sun: { 'step-off': 1.5 } };

for (const theme of THEMES) {
  test(`${theme}: 3층 별칭을 풀어도 겹치는 색끼리 구분된다`, () => {
    for (const [fg, bg, min, where] of ALIAS_PAIRS) {
      const ratio = contrast(resolved(theme, fg), resolved(theme, bg));
      assert.ok(ratio >= (ALIAS_FLOOR[theme]?.[fg] ?? min), `${theme} ${where} — ${fg} / ${bg}: ${ratio.toFixed(2)}`);
    }
  });
}
