import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { LINE_ICON_IDS, lineIconSpec } from '../icons.js';

// 앱의 색과 모양 = 정본(「A 둘레」 #1174 2 · 3단계). 웹은 토큰 구간을 정본에서 만들어 내지만 앱은 값을 손으로 옮겨 적는다.
// 앱 CI 는 필수 검사가 아니므로, 늘 도는 이 웹 시험이 앱 소스를 글로 읽어 하나씩 대조한다 — 정본만 고쳐도, 앱만 고쳐도 여기서 걸린다.
// office 는 웹 전용이라 앱에 없다. 앞쪽이 iOS(Theme.swift), 뒤쪽이 Android(HandeTheme.kt)다.
const repo = (path) => new URL(`../../../../../${path}`, import.meta.url);
const spec = JSON.parse(readFileSync(repo('docs/design/hande-tokens.json'), 'utf8'));
const THEMES = ['night', 'day', 'sun'];
const APP = repo('archive/native-mls/ios/FamilyChat/');
const swift = readFileSync(new URL('Views/Theme.swift', APP), 'utf8').replace(/\/\/.*$/gm, '');

/** 정본 이름 → 앱 이름: bg-pane → bgPane, surface-2 → surface2. */
const camel = (name) => name.replace(/-([a-z0-9])/g, (_, c) => c.toUpperCase());

/** 여는 괄호로 끝나는 머리부터 짝이 맞는 닫는 괄호까지의 안쪽 글. */
function inside(head, source = swift) {
  const found = head.exec(source);
  assert.ok(found, `${head} 를 찾지 못했다`);
  const open = found[0].at(-1);
  const close = open === '(' ? ')' : '}';
  const start = found.index + found[0].length;
  for (let i = start, depth = 1; i < source.length; i++) {
    if (source[i] === open) depth++;
    else if (source[i] === close && --depth === 0) return source.slice(start, i);
  }
  return assert.fail(`${head} 가 닫히지 않는다`);
}

/** 앱의 색(Swift · Kotlin) → 정본에 적는 꼴. */
function token(expr) {
  if (expr === '.clear' || expr === 'Color.Transparent') return 'transparent';
  if (expr === 'nil' || expr === 'null') return 'none';
  const [, hex, alpha] = expr.match(/^Color\((?:hande: 0x|0xFF)([0-9A-F]{6})\)(?:\.(?:opacity\(|copy\(alpha = )0?(\.\d+)f?\))?$/) ?? assert.fail(`읽을 수 없는 색: ${expr}`);
  if (!alpha) return `#${hex}`;
  return `rgba(${[0, 2, 4].map((i) => parseInt(hex.slice(i, i + 2), 16)).join(', ')}, ${alpha})`;
}

/** 팔레트 한 벌의 인자: 이름 → 글. */
const palette = (theme) => Object.fromEntries(inside(new RegExp(`static let ${theme} = HandePalette\\(`)).split(',')
  .map((arg) => { const at = arg.indexOf(':'); return [arg.slice(0, at).trim(), arg.slice(at + 1).trim()]; }));

for (const theme of THEMES) {
  test(`iOS ${theme}: 색 56개의 이름과 값이 정본과 같다`, () => {
    const { isDay, ...colors } = palette(theme);
    const expected = Object.entries(spec.role.color).map(([name, row]) => [camel(name), row[theme]]);
    assert.equal(expected.length, 56);
    assert.deepEqual(Object.fromEntries(Object.entries(colors).map(([name, expr]) => [name, token(expr)])), Object.fromEntries(expected));
    // 낮불의 모양 규칙(◆ · 움직임 0)을 켜는 스위치.
    assert.equal(isDay, String(spec.role.shape['agent-mark'][theme] === '1'), '에이전트 표지 ◆');
    assert.equal(isDay, String(spec.role.shape.motion[theme] === '0'), '움직임 끔');
  });
}

const px = (value) => { assert.match(value, /^[\d.]+px$/); return parseFloat(value); };
const shape = (theme, name) => px(spec.role.shape[name][theme]);
const alias = (theme, name) => spec.alias.except[theme]?.values[name] ?? spec.alias.default[name];
/** 별칭이 가리키는 역할 이름. 치수를 바로 적었으면 undefined. */
const target = (value) => value.match(/^var\(--([a-z0-9-]+)\)$/)?.[1];
const width = (theme, name) => { const value = alias(theme, name); return target(value) ? shape(theme, target(value)) : px(value); };

test('iOS: 선 굵기, 위험 선, 묶음 테두리, 주 단추 눌림이 정본과 같다', () => {
  const body = inside(/struct HandePalette\b[^{]*\{/);
  for (const theme of THEMES) {
    /** `var 이름: 형 { isDay ? 낮불 : 나머지 }` 에서 이 테마의 쪽. */
    const drawn = (name) => {
      const [, day, rest] = body.match(new RegExp(`var ${name}: \\w+ \\{ isDay \\? (\\S+) : (\\S+) \\}`)) ?? assert.fail(`HandePalette.${name}`);
      return palette(theme).isDay === 'true' ? day : rest;
    };
    assert.equal(Number(drawn('lineWidth')), shape(theme, 'line-w'), `${theme} line-w`);
    assert.equal(Number(drawn('cardLineWidth')), shape(theme, 'card-line-w'), `${theme} card-line-w`);
    assert.equal(Number(drawn('warnLineWidth')), width(theme, 'warn-w'), `${theme} warn-w`);
    assert.equal(Number(drawn('iconWidth')), Number(spec.role.shape['icon-w'][theme]), `${theme} icon-w`);
    assert.equal(drawn('paneEdge'), width(theme, 'pane-edge-w') > 0 ? 'line' : '.clear', `${theme} pane-edge-w`);
    assert.equal(drawn('accentPress'), camel(target(alias(theme, 'accent-press'))), `${theme} accent-press`);
  }
});

const RADII = { radiusS: 'radius-s', radiusM: 'radius-m', radius: 'radius', radiusL: 'radius-l', bubbleRadius: 'bubble-radius', bubbleTail: 'bubble-tail' };
/** 앱에 값으로 없는 모양: 알약은 Capsule 이라 옮길 값이 없다. */
const SHAPES = ['pill-radius'];

test('iOS: 반지름이 정본과 같고, 대조하지 않는 모양은 까닭을 적어 둔 것뿐이다', () => {
  const sizes = inside(/enum Hande \{/);
  for (const [name, role] of Object.entries(RADII)) {
    const value = sizes.match(new RegExp(`static let ${name}: CGFloat = ([\\d.]+)\\s`))?.[1];
    for (const theme of THEMES) assert.equal(`${value}px`, spec.role.shape[role][theme], `${theme} ${name}`);
  }
  assert.deepEqual([...Object.values(RADII), 'line-w', 'card-line-w', 'icon-w', 'agent-mark', 'motion', ...SHAPES].sort(), Object.keys(spec.role.shape).sort());
});

/** 둘레 표지 가운데의 불. 웹에서도 내보내지 않으므로 소스를 글로 읽는다. */
const RING_FIRE = readFileSync(new URL('../icons.js', import.meta.url), 'utf8').match(/const RING_FIRE = '([^']+)'/)[1];
/** 웹에 아직 없는 선 아이콘(웹은 시트 묶음의 메뉴에서 쓴다). 웹에 생기면 웹 것과 대조하고, 이 줄은 지운다. */
const AHEAD = { plus: { paths: ['M12 5v14M5 12h14'], strong: false } };
/** iOS 에만 있는 기능의 아이콘: 「내 마지막 말」을 여는 단추, 밀어서 답장. */
const ONLY_IOS = ['last-said', 'reply'];

test('iOS: 선 아이콘과 둘레 표지의 불은 웹과 같은 그림이다', () => {
  const source = readFileSync(new URL('Views/HandeLineIcon.swift', APP), 'utf8');
  const names = [...source.match(/enum HandeLine: CaseIterable \{\s*case ([^\n]+)/)[1].matchAll(/\w+/g)].map(([name]) => name);
  const drawn = Object.fromEntries([...source.matchAll(/case \.(\w+): return \[("[^\]]+")\]/g)].map(([, name, list]) => [name, [...list.matchAll(/"([^"]+)"/g)].map(([, d]) => d)]));
  const strong = [...source.match(/var strong: Bool \{[\s\S]*?case ([^:]+): return true/)[1].matchAll(/\w+/g)].map(([name]) => name);
  assert.deepEqual(Object.keys(drawn).sort(), [...names].sort(), '이름마다 그림이 하나씩 있다');
  for (const name of names) {
    const id = name.replace(/[A-Z]/g, (letter) => `-${letter.toLowerCase()}`);
    if (ONLY_IOS.includes(id)) { assert.ok(!LINE_ICON_IDS.includes(id), `${id} 는 이제 웹에도 있다 — 대조한다`); continue; }
    const web = LINE_ICON_IDS.includes(id) ? lineIconSpec(id) : AHEAD[id] ?? assert.fail(`웹에 없는 아이콘: ${id}`);
    assert.deepEqual(drawn[name], web.paths, id);
    assert.equal(strong.includes(name), web.strong, `${id} 굵기`);
  }
  assert.equal(readFileSync(new URL('Views/RoomRingMark.swift', APP), 'utf8').match(/static let fire = "([^"]+)"/)[1], RING_FIRE);
});

test('iOS: 화면 코드는 색 값을 직접 적지 않고 Theme.swift 의 역할 이름만 쓴다', () => {
  const files = readdirSync(APP, { recursive: true }).filter((file) => file.endsWith('.swift'));
  const direct = files.filter((file) => /Color\(hande:/.test(readFileSync(new URL(file, APP), 'utf8')));
  assert.deepEqual(direct, ['Views/Theme.swift']);
});

// ---- Android(HandeTheme.kt) ----

const DROID = repo('archive/native-mls/android/app/src/main/');
const THEME_KT = 'com/seoyoon_family/hande/ui/theme/HandeTheme.kt';
const kotlin = readFileSync(new URL(`kotlin/${THEME_KT}`, DROID), 'utf8').replace(/\/\*[\s\S]*?\*\/|\/\/.*$/gm, '');

/** 색 한 벌의 인자: 이름 → 글. */
const droidPalette = (theme) => Object.fromEntries(inside(new RegExp(`val ${theme[0].toUpperCase()}${theme.slice(1)} = HandeColors\\(`), kotlin).split(',')
  .map((arg) => arg.trim()).filter(Boolean).map((arg) => { const at = arg.indexOf('='); return [arg.slice(0, at).trim(), arg.slice(at + 1).trim()]; }));

for (const theme of THEMES) {
  test(`Android ${theme}: 색 56개의 이름과 값이 정본과 같다`, () => {
    const { isDay, ...colors } = droidPalette(theme);
    assert.deepEqual(
      Object.fromEntries(Object.entries(colors).map(([name, expr]) => [name, token(expr)])),
      Object.fromEntries(Object.entries(spec.role.color).map(([name, row]) => [camel(name), row[theme]])),
    );
    assert.equal(isDay, String(spec.role.shape['agent-mark'][theme] === '1'), '에이전트 표지 ◆');
    assert.equal(isDay, String(spec.role.shape.motion[theme] === '0'), '움직임 끔');
  });
}

test('Android: 선 굵기, 위험 선, 묶음 테두리, 주 단추 눌림, 반지름이 정본과 같다', () => {
  const body = inside(/data class HandeColors\([^)]*\) \{/, kotlin);
  for (const theme of THEMES) {
    /** `val 이름: 형 get() = if (isDay) 낮불 else 나머지` 에서 이 테마의 쪽. */
    const drawn = (name) => {
      const [, day, rest] = body.match(new RegExp(`val ${name}: \\w+ get\\(\\) = if \\(isDay\\) (\\S+) else (\\S+)`)) ?? assert.fail(`HandeColors.${name}`);
      return droidPalette(theme).isDay === 'true' ? day : rest;
    };
    const dp = (name) => { assert.match(drawn(name), /^[\d.]+\.dp$/); return parseFloat(drawn(name)); };
    assert.equal(dp('lineWidth'), shape(theme, 'line-w'), `${theme} line-w`);
    assert.equal(dp('cardLineWidth'), shape(theme, 'card-line-w'), `${theme} card-line-w`);
    assert.equal(dp('warnLineWidth'), width(theme, 'warn-w'), `${theme} warn-w`);
    assert.equal(parseFloat(drawn('iconWidth')), Number(spec.role.shape['icon-w'][theme]), `${theme} icon-w`);
    assert.equal(drawn('paneEdge'), width(theme, 'pane-edge-w') > 0 ? 'line' : 'Color.Transparent', `${theme} pane-edge-w`);
    assert.equal(drawn('accentPress'), camel(target(alias(theme, 'accent-press'))), `${theme} accent-press`);
    for (const [name, role] of Object.entries({ radiusS: 'radius-s', radiusM: 'radius-m', radius: 'radius', radiusL: 'radius-l' })) {
      const value = inside(/object Hande \{/, kotlin).match(new RegExp(`val ${name}: Dp = ([\\d.]+)\\.dp`))?.[1];
      assert.equal(`${value}px`, spec.role.shape[role][theme], `${theme} ${name}`);
    }
  }
});

test('Android: 선 아이콘과 둘레 표지의 불은 웹과 같은 그림이다', () => {
  const ui = (file) => readFileSync(new URL(`kotlin/com/seoyoon_family/hande/ui/${file}`, DROID), 'utf8');
  /** 한 줄에 하나: `NAME("그림", "그림", strong = true),` */
  const rows = ui('theme/HandeLineIcon.kt').match(/enum class HandeLine\([^{]*\{\n([\s\S]*?)\n {4};/)[1].split('\n')
    .map((line) => line.match(/^ {4}([A-Z_]+)\((".*")(, strong = true)?\),$/) ?? assert.fail(`읽을 수 없는 줄: ${line}`));
  for (const [, name, list, strong] of rows) {
    if (['PIN', 'REPLY', 'SELECT'].includes(name)) continue; // 「맨 위로 고정」의 핀 · 답장 · 「선택해서 복사」는 웹에 없다(그 기능이 앱에만 있다).
    const web = lineIconSpec(name.toLowerCase().replaceAll('_', '-')); // 웹에 없는 이름이면 던진다.
    assert.deepEqual([...list.matchAll(/"([^"]+)"/g)].map(([, d]) => d), web.paths, name);
    assert.equal(Boolean(strong), web.strong, `${name} 굵기`);
  }
  assert.equal(ui('RoomRingMark.kt').match(/const val RING_FIRE = "([^"]+)"/)[1], RING_FIRE);
});

// ---- 둘레 표지 「불씨」(#1233) ----

/** 상태 → [칠하는 몫, 그림] 목록. 먼저 적은 것이 아래에 그려지므로 차례까지 견준다. 읽는 법은 셋이 같고 적는 꼴만 다르다. */
function embers(source, block, row) {
  const body = source.match(block)?.[1] ?? assert.fail(`${block} 를 찾지 못했다`);
  const drawn = {};
  let mark;
  for (const [, name, ink, d] of body.matchAll(row)) {
    if (name) drawn[mark = name.toLowerCase()] = [];
    else drawn[mark].push([ink.toLowerCase(), d]);
  }
  return drawn;
}

test('iOS · Android: 「불씨」의 그림은 웹과 같은 도형을 같은 차례로 그린다', () => {
  const web = readFileSync(new URL('../icons.js', import.meta.url), 'utf8');
  const ios = readFileSync(new URL('Views/RoomRingMark.swift', APP), 'utf8');
  const droid = readFileSync(new URL('kotlin/com/seoyoon_family/hande/ui/RoomRingMark.kt', DROID), 'utf8');
  for (const [size, webName, iosName, marks, count] of [
    ['큰 그림', 'EMBER', 'full', ['answer', 'work', 'unread', 'wait', 'read'], 14],
    ['작은 그림', 'EMBER_SMALL', 'small', ['work', 'unread', 'wait'], 6],
  ]) {
    const expected = embers(web, new RegExp(`const ${webName} = \\{\\n([\\s\\S]*?)\\n\\};`), /^ {2}(\w+): \[|\['mk-(\w+)', '([^']+)'\]/gm);
    // 읽는 식이 헛돌아 빈 것끼리 같다고 하지 않게 개수를 못박는다.
    assert.deepEqual(Object.keys(expected), marks, `웹 ${size}의 상태`);
    assert.equal(Object.values(expected).flat().length, count, `웹 ${size}의 도형 수`);
    assert.deepEqual(embers(ios, new RegExp(`static let ${iosName}: [^=]+= \\[\\n([\\s\\S]*?)\\n {4}\\]`), /^ {8}\.(\w+): \[|Stroke\(\.(\w+), "([^"]+)"\)/gm), expected, `iOS ${size}`);
    assert.deepEqual(embers(droid, new RegExp(`private val ${webName} by lazy \\{\\n([\\s\\S]*?)\\n\\}`), /RoomBoard\.Mark\.(\w+) to listOf\(|EmberStroke\(Ink\.(\w+), "([^"]+)"\)/g), expected, `Android ${size}`);
  }
});

test('Android: 화면 코드는 색 값을 직접 적지 않고, 앱이 뜨기 전의 창 바탕은 밤의 바탕이다', () => {
  const root = new URL('kotlin/', DROID);
  const files = readdirSync(root, { recursive: true }).filter((file) => file.endsWith('.kt'));
  assert.deepEqual(files.filter((file) => /Color\(0x/.test(readFileSync(new URL(file, root), 'utf8'))), [THEME_KT]);
  for (const [folder, count] of [['values', 1], ['values-v31', 2]]) {
    const xml = readFileSync(new URL(`res/${folder}/styles.xml`, DROID), 'utf8');
    const windows = [...xml.matchAll(/<item name="android:window\w*Background">([^<]+)</g)].map(([, color]) => color);
    assert.deepEqual(windows, Array(count).fill(spec.role.color.bg.night), folder);
  }
});
