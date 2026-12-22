// 화면 테마(「A 둘레」 2026-12-22, docs/design/HANDE-DESIGN-SYSTEM.md): 밤(기본·고정) · 낮불(e-ink) · 볕(밝은 곳 일반) ·
// office(사무용 업무 화면, 웹 전용) · 시스템 따라가기. 밤이 기본이고 시스템 라이트 모드를 따라가지 않는다 — 「시스템 따라가기」를 골랐을 때만
// prefers-color-scheme 을 본다(라이트 → 볕, 그 밖 → 밤. 낮불은 e-ink 전용이라 고를 때만 켜진다).
// 순수 모듈(DOM 은 applyTheme 에서만, 인자로 받는다): localStorage `hande:theme` = night | day | sun | office | auto, 없으면 night.
// <html data-theme> 에는 실제로 그릴 테마(night | day | sun | office)를, data-theme-choice 에는 고른 값(auto 포함)을 쓴다 —
// CSS 에는 auto 블록이 없다(styles.css 토큰 세 층).

export const THEME_KEY = 'hande:theme';
export const THEMES = ['night', 'day', 'sun', 'office', 'auto'];
export const DEFAULT_THEME = 'night';
/** <meta name="theme-color"> — 각 테마 맨 위의 면 색(hande-tokens.json v3 themes.*.meta). */
export const THEME_COLORS = { night: '#161B28', day: '#FFFFFF', sun: '#F6F9FC', office: '#FFFFFF' };

/** 저장된 선택을 읽는다. 모르는 값·막힌 저장소는 기본(밤). */
export function readTheme(storage) {
  try {
    const value = storage?.getItem?.(THEME_KEY);
    return THEMES.includes(value) ? value : DEFAULT_THEME;
  } catch (_) { return DEFAULT_THEME; }
}

/** 선택을 저장한다. 기본(밤)은 키를 지운다 — 「이 기기 지우기」와 같은 hande:* 정리와 결이 맞게. */
export function writeTheme(storage, value) {
  const next = THEMES.includes(value) ? value : DEFAULT_THEME;
  try {
    if (next === DEFAULT_THEME) storage?.removeItem?.(THEME_KEY);
    else storage?.setItem?.(THEME_KEY, next);
  } catch (_) { /* 저장소가 막혀 있어도 이번 화면에는 적용된다 */ }
  return next;
}

/** 실제로 그릴 테마: auto 는 시스템 라이트면 sun(볕), 아니면 night. day · sun · office 는 그대로. */
export function resolveTheme(value, systemLight = false) {
  if (value === 'day' || value === 'sun' || value === 'office') return value;
  if (value === 'auto') return systemLight ? 'sun' : 'night';
  return 'night';
}

/**
 * <html data-theme> 에 실제로 그릴 테마를, data-theme-choice 에 고른 값을 쓰고 theme-color 메타를 맞춘다.
 * auto 는 지금 시스템 값으로 풀어 쓰고, 시스템이 바뀌면 installTheme 이 다시 부른다.
 * @param {string} value night|day|sun|office|auto
 * @param {{documentElement: {dataset: object}, querySelector: Function}} doc document
 * @param {boolean} systemLight matchMedia('(prefers-color-scheme: light)').matches
 */
export function applyTheme(value, doc, systemLight = false) {
  const theme = THEMES.includes(value) ? value : DEFAULT_THEME;
  const drawn = resolveTheme(theme, systemLight);
  doc.documentElement.dataset.theme = drawn;
  doc.documentElement.dataset.themeChoice = theme;
  const meta = doc.querySelector?.('meta[name="theme-color"]');
  if (meta) meta.setAttribute('content', THEME_COLORS[drawn]);
  return theme;
}

/**
 * 시작 때 한 번: 저장된 선택을 적용하고, 「시스템 따라가기」면 시스템이 바뀔 때 밤 ↔ 볕을 다시 고른다.
 * 돌려주는 set(value) 로 설정 시트가 바꾼다. 브라우저 전용(window·document).
 */
export function installTheme({ storage = globalThis.localStorage, doc = globalThis.document, win = globalThis.window } = {}) {
  const media = typeof win?.matchMedia === 'function' ? win.matchMedia('(prefers-color-scheme: light)') : null;
  const systemLight = () => Boolean(media?.matches);
  let current = readTheme(storage);
  applyTheme(current, doc, systemLight());
  media?.addEventListener?.('change', () => { if (current === 'auto') applyTheme(current, doc, systemLight()); });
  return {
    get: () => current,
    set: (value) => { current = writeTheme(storage, value); applyTheme(current, doc, systemLight()); return current; },
  };
}
