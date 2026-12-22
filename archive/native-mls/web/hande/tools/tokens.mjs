#!/usr/bin/env node
// styles.css 의 토큰 구간을 정본 docs/design/hande-tokens.json 에서 만든다. 색 · 반지름 · 글자 크기를 바꿀 때는 정본을 고치고 이것을 돌린다.
//
//   node archive/native-mls/web/hande/tools/tokens.mjs           # styles.css 를 고쳐 쓴다
//   node archive/native-mls/web/hande/tools/tokens.mjs --check   # 다르면 1 로 끝난다(tests/theme-tokens.test.mjs 도 같은 것을 본다)
//
// 배포본(build.sh)에는 들어가지 않는다.
import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

export const CSS_URL = new URL('../styles.css', import.meta.url);
export const SPEC_URL = new URL('../../../../../docs/design/hande-tokens.json', import.meta.url);
export const START = '/* ===== 토큰 시작';
export const END = '/* ===== 토큰 끝 ===== */';
export const THEMES = ['night', 'day', 'sun', 'office'];

/** 설정의 테마 축소판이 쓰는 변수 → 그 테마의 역할. */
export const THUMB = { bg: 'bg', pane: 'bg-pane', line: 'line', 'line-strong': 'line-strong', you: 'you', 'text-2': 'text-2', me: 'me', agent: 'agent', 'agent-soft': 'agent-soft', 'agent-line': 'agent-line', headbar: 'head-bg' };

const rows = (group) => Object.entries(group).filter(([name]) => !name.startsWith('$'));
const decl = (name, value, note) => {
  const line = `  --${name}: ${value};`;
  return note ? `${line.padEnd(34)} /* ${note} */` : line;
};

/** 정본에서 토큰 구간 전체를 만든다. */
export function render(spec) {
  const roles = [...rows(spec.role.color), ...rows(spec.role.shape)];
  const selector = (theme) => (theme === 'night' ? ':root' : `html[data-theme="${theme}"]`);
  const out = [];
  out.push(`${START} — tools/tokens.mjs 가 docs/design/hande-tokens.json 에서 만든다. 손으로 고치지 않는다. =====`);
  out.push(' * 1층 공통 — 글꼴 · 글자 크기 · 간격 · 폭. :root 한 곳에만 둔다.');
  out.push(` * 2층 테마 역할 ${roles.length}개(색 ${rows(spec.role.color).length} + 모양 ${rows(spec.role.shape).length}) — :root(= 밤, 기본) · 낮불 · 볕 · office 가 같은 이름을 빠짐없이 선언한다.`);
  out.push(' *   하나라도 빠지면 밤 값이 새어 나온다(#1099).');
  out.push(' * 3층 부품 별칭 — :root 한 곳에서 2층을 가리킨다. 테마마다 다른 것만 「3층 예외」에 이유와 함께 둔다.');
  out.push(' * 「시스템 따라가기」(auto)는 theme.js 가 밤 / 볕으로 풀어 data-theme 에 쓴다 — auto 블록은 없다. */');
  out.push(':root {', `  color-scheme: ${spec.themes.night.colorScheme};`, '  /* 1층 공통 */');
  for (const [name, t] of rows(spec.common)) out.push(decl(name, t.$value, t.$description));
  out.push(`  /* 2층 테마 역할 — 밤: ${spec.themes.night.$description} */`);
  for (const [name, row] of roles) out.push(decl(name, row.night, row.$description));
  out.push('  /* 3층 부품 별칭 */');
  for (const [name, value] of rows(spec.alias.default)) out.push(decl(name, value));
  out.push('}');
  for (const theme of THEMES.slice(1)) {
    out.push('', `/* 2층 — ${spec.themes[theme].label}: ${spec.themes[theme].$description} */`, `${selector(theme)} {`, `  color-scheme: ${spec.themes[theme].colorScheme};`);
    for (const [name, row] of roles) out.push(decl(name, row[theme]));
    out.push('}');
  }
  for (const theme of THEMES.slice(1)) {
    const except = spec.alias.except[theme];
    if (!except || !Object.keys(except.values).length) continue;
    out.push('', `/* 3층 예외 — ${except.why} */`, `${selector(theme)} {`);
    for (const [name, value] of Object.entries(except.values)) out.push(decl(name, value));
    out.push('}');
  }
  out.push('', '/* 테마 고르기 축소판 — 각 테마의 2층 값. 지금 테마와 상관없이 그 테마 색으로 그린다. */');
  for (const theme of THEMES) {
    out.push(`.theme-thumb[data-thumb="${theme}"] {`);
    for (const [name, role] of Object.entries(THUMB)) out.push(decl(`thumb-${name}`, spec.role.color[role][theme]));
    const diamond = spec.role.shape['agent-mark'][theme] === '1';
    out.push(decl('thumb-mark-radius', diamond ? '1px' : '50%'), decl('thumb-mark-rotate', diamond ? '45deg' : '0deg'));
    out.push(decl('thumb-radius', theme === 'office' ? '2px' : '5px'));
    const glow = spec.role.color['edge-glow'][theme];
    out.push(decl('thumb-glow', glow === 'none' ? 'transparent' : glow), '}');
  }
  out.push(END);
  return out.join('\n');
}

/** css 의 토큰 구간만 갈아 끼운 글을 돌려준다. */
export function apply(css, spec) {
  const from = css.indexOf(START); const to = css.indexOf(END);
  if (from < 0 || to < from) throw new Error('styles.css 에 토큰 구간 표시가 없습니다');
  return css.slice(0, from) + render(spec) + css.slice(to + END.length);
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const css = readFileSync(CSS_URL, 'utf8');
  const next = apply(css, JSON.parse(readFileSync(SPEC_URL, 'utf8')));
  if (process.argv.includes('--check')) {
    if (next !== css) { console.error('styles.css 의 토큰 구간이 정본과 다릅니다. tokens.mjs 를 다시 돌리세요.'); process.exit(1); }
    console.log('토큰 구간이 정본과 같습니다.');
  } else if (next !== css) {
    writeFileSync(CSS_URL, next);
    console.log('styles.css 의 토큰 구간을 고쳤습니다.');
  } else console.log('바뀐 것이 없습니다.');
}
