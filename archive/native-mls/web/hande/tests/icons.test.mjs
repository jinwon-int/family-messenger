// 한데 웹의 선 아이콘(icons.js) 테스트. 모양과 앱의 대조는 app-tokens.test.mjs, 둘레 표지는 list-round.test.mjs.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { LINE_ICON_IDS, lineIcon, lineIconSpec } from '../icons.js';
import { SHELL_ASSETS } from '../sw-policy.js';

const NS = 'http://www.w3.org/2000/svg';

test('선 아이콘: 24 격자의 장식 <svg>를 createElementNS 로만 만든다(innerHTML 없음), 방향을 가리키는 것은 굵다', () => {
  const made = [];
  const doc = { createElementNS(ns, tag) {
    const node = { ns, tag, attrs: {}, children: [], setAttribute(k, v) { this.attrs[k] = v; }, append(child) { this.children.push(child); } };
    made.push(node);
    return node;
  } };
  for (const id of LINE_ICON_IDS) {
    const svg = lineIcon(id, { doc, size: 24 });
    assert.deepEqual([svg.tag, svg.attrs.viewBox, svg.attrs.width, svg.attrs['aria-hidden'], svg.attrs.focusable], ['svg', '0 0 24 24', '24', 'true', 'false'], id);
    assert.deepEqual(svg.children.map((p) => p.attrs.d), [...lineIconSpec(id).paths], id);
  }
  assert.ok(made.every((n) => n.ns === NS));
  assert.equal(lineIcon('next', { doc }).attrs.class, 'ln ln-next ln-strong');
  assert.equal(lineIcon('bell', { doc }).attrs.class, 'ln ln-bell');
});

test('모르는 id 는 던진다(오타가 빈 단추로 조용히 지나가지 않게)', () => {
  assert.throws(() => lineIconSpec('nope'), /unknown line icon: nope/);
  assert.throws(() => lineIconSpec('toString'), /unknown line icon/);
});

test('icons.js 는 셸 프리캐시(SHELL_ASSETS)에 들어 있다 — build.sh 복사 목록과 함께', () => {
  assert.ok(SHELL_ASSETS.includes('./icons.js'));
  assert.match(readFileSync(new URL('../build.sh', import.meta.url), 'utf8'), /\bicons\.js\b/);
});
