import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { THEME_KEY, THEMES, DEFAULT_THEME, THEME_COLORS, readTheme, writeTheme, resolveTheme, applyTheme } from '../theme.js';
import { memStorage as fakeStorage } from './_fakes.mjs';

const fakeDoc = () => {
  const meta = { attrs: {}, setAttribute(k, v) { this.attrs[k] = v; } };
  return { documentElement: { dataset: {} }, querySelector: (sel) => (sel === 'meta[name="theme-color"]' ? meta : null), meta };
};

test('readTheme: 기본은 밤 — 저장값 없음·모르는 값·막힌 저장소 모두 night (시스템 라이트를 따라가지 않는다)', () => {
  assert.equal(DEFAULT_THEME, 'night');
  assert.deepEqual(THEMES, ['night', 'day', 'sun', 'office', 'auto']);
  assert.equal(THEME_KEY, 'hande:theme');
  assert.equal(readTheme(fakeStorage()), 'night');
  assert.equal(readTheme(fakeStorage({ [THEME_KEY]: 'light' })), 'night');
  assert.equal(readTheme({ getItem() { throw new Error('blocked'); } }), 'night');
  assert.equal(readTheme(null), 'night');
  assert.equal(readTheme(fakeStorage({ [THEME_KEY]: 'day' })), 'day');
  assert.equal(readTheme(fakeStorage({ [THEME_KEY]: 'auto' })), 'auto');
  assert.equal(readTheme(fakeStorage({ [THEME_KEY]: 'office' })), 'office');
  assert.equal(readTheme(fakeStorage({ [THEME_KEY]: 'sun' })), 'sun');
});

test('writeTheme: day/auto 는 저장, night(기본)는 키를 지운다, 모르는 값은 night', () => {
  const storage = fakeStorage();
  assert.equal(writeTheme(storage, 'day'), 'day');
  assert.equal(storage.getItem(THEME_KEY), 'day');
  assert.equal(writeTheme(storage, 'auto'), 'auto');
  assert.equal(storage.getItem(THEME_KEY), 'auto');
  assert.equal(writeTheme(storage, 'office'), 'office');
  assert.equal(storage.getItem(THEME_KEY), 'office');
  assert.equal(writeTheme(storage, 'sun'), 'sun');
  assert.equal(storage.getItem(THEME_KEY), 'sun');
  assert.equal(writeTheme(storage, 'night'), 'night');
  assert.equal(storage.getItem(THEME_KEY), null);
  assert.equal(writeTheme(storage, 'bogus'), 'night');
  assert.equal(storage.getItem(THEME_KEY), null);
  assert.equal(writeTheme({ setItem() { throw new Error('blocked'); }, removeItem() {} }, 'day'), 'day', '저장 실패해도 값은 돌려준다');
});

test('resolveTheme: auto 만 시스템을 본다 — 라이트면 볕(낮불은 e-ink 전용이라 고를 때만)', () => {
  assert.equal(resolveTheme('night', true), 'night');
  assert.equal(resolveTheme('day', false), 'day');
  assert.equal(resolveTheme('sun', false), 'sun');
  assert.equal(resolveTheme('auto', true), 'sun');
  assert.equal(resolveTheme('auto', false), 'night');
  assert.equal(resolveTheme(undefined, true), 'night');
  assert.equal(resolveTheme('office', true), 'office', 'office 는 시스템 라이트와 무관하게 office');
  assert.equal(resolveTheme('office', false), 'office');
});

test('applyTheme: html[data-theme] = 그릴 테마, data-theme-choice = 고른 값, theme-color 메타 = 그 테마의 맨 위 면 색', () => {
  const doc = fakeDoc();
  assert.equal(applyTheme('day', doc), 'day');
  assert.equal(doc.documentElement.dataset.theme, 'day');
  assert.equal(doc.documentElement.dataset.themeChoice, 'day');
  assert.equal(doc.meta.attrs.content, THEME_COLORS.day);
  const spec = JSON.parse(readFileSync(new URL('../../../../../docs/design/hande-tokens.json', import.meta.url), 'utf8'));
  for (const [name, row] of Object.entries(spec.themes)) assert.equal(THEME_COLORS[name], row.meta, `${name} 탭 색 = 정본`);
  assert.equal(THEME_COLORS.day, '#FFFFFF');
  applyTheme('night', doc, true);
  assert.equal(doc.documentElement.dataset.theme, 'night');
  assert.equal(doc.meta.attrs.content, '#161B28');
  applyTheme('auto', doc, true);
  assert.equal(doc.documentElement.dataset.theme, 'sun', '시스템 라이트 → 볕을 그린다(CSS 에 auto 블록 없음)');
  assert.equal(doc.documentElement.dataset.themeChoice, 'auto', '고른 값은 그대로 남긴다');
  assert.equal(doc.meta.attrs.content, '#F6F9FC');
  applyTheme('auto', doc, false);
  assert.equal(doc.documentElement.dataset.theme, 'night');
  assert.equal(doc.documentElement.dataset.themeChoice, 'auto');
  assert.equal(doc.meta.attrs.content, '#161B28');
  applyTheme('sun', doc, false);
  assert.equal(doc.documentElement.dataset.theme, 'sun');
  assert.equal(doc.meta.attrs.content, '#F6F9FC', '볕 탭 색');
  applyTheme('office', doc, false);
  assert.equal(doc.documentElement.dataset.theme, 'office');
  assert.equal(doc.meta.attrs.content, '#FFFFFF', 'office 탭 색은 흰 바탕');
  applyTheme('weird', doc);
  assert.equal(doc.documentElement.dataset.theme, 'night');
  assert.doesNotThrow(() => applyTheme('day', { documentElement: { dataset: {} }, querySelector: () => null }), '메타가 없어도 된다');
});
