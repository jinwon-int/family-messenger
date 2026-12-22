import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { render, START, END } from '../tools/tokens.mjs';

// 토큰 세 층(「A 둘레」 2026-12-22, #1174): styles.css 의 토큰 구간이 정본 docs/design/hande-tokens.json v3 에서 만든 것과 같은지,
// 네 테마가 같은 2층 역할을 빠짐없이 선언하는지(빠지면 night 값이 새어 나온다 — #1099), 대비가 기준을 넘는지.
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

test('정본 v3: 2층 역할 67개(색 55 + 모양 12), 네 테마 값이 모두 있다', () => {
  assert.equal(Object.keys(spec.role.color).length, 55);
  assert.equal(Object.keys(spec.role.shape).length, 12);
  for (const [name, row] of roles) for (const t of THEMES) assert.ok(row[t] !== undefined && row[t] !== '', `${name} ${t}`);
});

test('styles.css 의 토큰 구간 = 정본에서 만든 것 — 손으로 고치면 여기서 걸린다(tools/tokens.mjs 를 다시 돌린다)', () => {
  assert.equal(css.split(START).length, 2, '시작 표시는 하나');
  assert.equal(css.split(END).length, 2, '끝 표시는 하나');
  assert.equal(css.slice(css.indexOf(START), css.indexOf(END) + END.length), render(spec));
});

for (const theme of THEMES) {
  test(`${theme}: 2층 역할을 빠짐없이 정본과 같은 값으로 선언하고, 1층 공통은 쓰지 않는다`, () => {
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
const pairs = (table) => Object.entries(table).flatMap(([fg, backs]) => backs.split(' ').map((bg) => [fg, bg]));
/** 글자(4.5:1)와, 그 글자가 실제로 놓이는 바탕. */
const TEXT_PAIRS = pairs({
  text: 'bg bg-pane surface surface-2 surface-raised group field-bg code-bg link-bg agent-soft accent-soft press sel chip-bg warn-soft',
  'text-2': 'bg bg-pane surface surface-2 surface-raised group field-bg link-bg agent-soft press sel you warn-soft',
  'disabled-fg': 'bg bg-pane surface surface-raised group agent-soft field-bg',
  'on-accent': 'accent', 'on-primary': 'primary primary-press', 'on-me': 'me', 'on-you': 'you', 'mention-text': 'me', 'on-head': 'head-bg', 'rec-text': 'accent-soft', 'toast-fg': 'toast-bg',
  'agent-text': 'bg bg-pane surface surface-raised group chip-bg link-bg agent-soft sel you press',
  'accent-text': 'bg bg-pane surface surface-raised group sel agent-soft',
  'warn-text': 'bg bg-pane surface surface-raised group warn-soft agent-soft press',
});
/** 표지 · 고르는 칸 · 포커스 · 누를 것의 테두리(3:1). 칸 사이 선(line) · 묶음 속 줄 · 둘레 고리는 장식이라 넣지 않는다. */
const UI_PAIRS = pairs({
  'line-strong': 'bg bg-pane surface surface-raised group agent-soft field-bg you',
  agent: 'bg bg-pane ring-bg agent-soft surface-raised group sel', person: 'bg bg-pane ring-bg surface-raised group sel', flame: 'ring-bg bg-pane', 'mention-mark': 'me',
  focus: 'bg bg-pane surface surface-raised group agent-soft sel you', accent: 'bg bg-pane surface surface-raised group agent-soft', primary: 'bg surface agent-soft', warn: 'bg surface surface-raised warn-soft',
});
/** 바탕 없는(transparent) 역할은 그 뒤에 깔리는 면으로 잰다 — 낮불의 묶음 · 알약, 테두리 없는 선. */
const UNDER = { 'accent-soft': 'surface-raised', 'chip-bg': 'agent-soft', 'link-bg': 'agent-soft', group: 'surface-raised' };

for (const theme of THEMES) {
  test(`${theme}: 글자 대비 4.5:1 · 표지 · 경계 · 포커스 3:1 이상`, () => {
    const v = (name) => { const value = spec.role.color[name][theme]; return value === 'transparent' && UNDER[name] ? v(UNDER[name]) : value; };
    for (const [list, min] of [[TEXT_PAIRS, 4.5], [UI_PAIRS, 3]]) {
      for (const [fg, bg] of list) {
        assert.match(v(fg) + v(bg), /^#[0-9A-F]{6}#[0-9A-F]{6}$/, `${theme} ${fg} on ${bg}: 재려면 색이어야 한다`);
        assert.ok(contrast(v(fg), v(bg)) >= min, `${theme} ${fg} on ${bg}: ${contrast(v(fg), v(bg)).toFixed(2)}`);
      }
    }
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
  ['bell-dot', 'head-bg', 3, '목록 머리의 알림 점'],
  ['on-accent', 'accent-press', 4.5, '누르고 있는 주 단추의 글자'],
];

for (const theme of THEMES) {
  test(`${theme}: 3층 별칭을 풀어도 겹치는 색끼리 구분된다`, () => {
    for (const [fg, bg, min, where] of ALIAS_PAIRS) {
      const ratio = contrast(resolved(theme, fg), resolved(theme, bg));
      assert.ok(ratio >= min, `${theme} ${where} — ${fg} / ${bg}: ${ratio.toFixed(2)}`);
    }
  });
}
